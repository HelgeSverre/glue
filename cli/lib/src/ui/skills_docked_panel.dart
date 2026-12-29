import 'dart:async';
import 'dart:math';

import 'package:glue/src/rendering/ansi_utils.dart';
import 'package:glue/src/terminal/styled.dart';
import 'package:glue/src/terminal/terminal.dart';
import 'package:glue/src/ui/docked_panel.dart';
import 'package:glue/src/ui/surface_palette.dart';
import 'package:glue_harness/glue_harness.dart';

/// A deduplicated group of skill discovery diagnostics sharing the same
/// severity, code, and message.
class SkillDiagnosticGroup {
  const SkillDiagnosticGroup({
    required this.severity,
    required this.code,
    required this.message,
    required this.items,
  });

  final SkillDiagnosticSeverity severity;
  final String code;
  final String message;
  final List<SkillDiagnostic> items;

  int get count => items.length;
}

/// Groups raw [diagnostics] by `(severity, code, message)` with errors ordered
/// before warnings and largest groups first.
List<SkillDiagnosticGroup> groupSkillDiagnostics(
  List<SkillDiagnostic> diagnostics,
) {
  final buckets = <String, List<SkillDiagnostic>>{};
  for (final d in diagnostics) {
    final key = '${d.severity.name}|${d.code}|${d.message}';
    (buckets[key] ??= <SkillDiagnostic>[]).add(d);
  }
  final groups = buckets.values
      .map(
        (items) => SkillDiagnosticGroup(
          severity: items.first.severity,
          code: items.first.code,
          message: items.first.message,
          items: List.unmodifiable(items),
        ),
      )
      .toList(growable: false);

  groups.sort((a, b) {
    if (a.severity != b.severity) {
      return a.severity == SkillDiagnosticSeverity.error ? -1 : 1;
    }
    final countCmp = b.count.compareTo(a.count);
    if (countCmp != 0) return countCmp;
    return a.code.compareTo(b.code);
  });
  return groups;
}

/// Formats skill discovery diagnostics as a compact, cause-grouped meta block
/// suitable for the transcript (instead of repeating identical errors line by
/// line).
String formatGroupedSkillDiagnostics(
  List<SkillDiagnostic> diagnostics, {
  String homeDir = '',
  int maxGroups = 6,
  int maxNamesPerGroup = 4,
}) {
  if (diagnostics.isEmpty) return '· No skill discovery diagnostics.';
  final groups = groupSkillDiagnostics(diagnostics);
  final errors = diagnostics
      .where((d) => d.severity == SkillDiagnosticSeverity.error)
      .length;
  final warnings = diagnostics.length - errors;
  final summaryParts = <String>[
    if (errors > 0) '$errors ${errors == 1 ? 'error' : 'errors'}',
    if (warnings > 0) '$warnings ${warnings == 1 ? 'warning' : 'warnings'}',
  ];

  final lines = <String>[
    '! Skill diagnostics · ${summaryParts.join(', ')} (${groups.length} ${groups.length == 1 ? 'cause' : 'causes'})',
  ];

  for (final group in groups.take(maxGroups)) {
    final glyph = group.severity == SkillDiagnosticSeverity.error ? '✗' : '!';
    final countSuffix = group.count > 1 ? ' (×${group.count})' : '';
    lines.add('  $glyph ${group.code}  ${group.message}$countSuffix');

    final labels = <String>[];
    for (final item in group.items.take(maxNamesPerGroup)) {
      final name = item.skillName;
      if (name != null && name.isNotEmpty) {
        labels.add(name);
      } else if (item.path != null && item.path!.isNotEmpty) {
        labels.add(_shortenHome(item.path!, homeDir));
      }
    }
    if (labels.isNotEmpty) {
      final extra = group.count - labels.length;
      final tail = extra > 0 ? ', +$extra more' : '';
      lines.add('    ${labels.join(', ')}$tail');
    }
  }

  if (groups.length > maxGroups) {
    lines.add('  · +${groups.length - maxGroups} more diagnostic groups');
  }
  lines.add('  · Open /skills and press Tab to inspect full paths');
  return lines.join('\n');
}

String _shortenHome(String path, String homeDir) {
  if (homeDir.isEmpty) return path;
  if (path == homeDir) return '~';
  if (path.startsWith('$homeDir/')) return '~${path.substring(homeDir.length)}';
  return path;
}

/// Bottom floating obsidian sheet for browsing and activating Agent Skills,
/// with an inline `Tab` grouped diagnostics view so warnings/errors never spam
/// the chat transcript.
class SkillsDockedPanel extends DockedPanel {
  final List<SkillMeta> _skills = [];
  final List<SkillDiagnostic> _diagnostics = [];
  final String homeDir;

  @override
  DockEdge edge;

  @override
  DockMode mode;

  @override
  final int extent;

  bool _visible;
  bool _diagnosticsMode = false;
  int _scrollOffset = 0;
  int _selectedIndex = 0;
  int _diagScrollOffset = 0;
  int _diagSelectedIndex = 0;
  int _lastVisibleHeight = 0;
  String _query = '';
  Completer<String?> _selectionCompleter = Completer<String?>();

  SkillsDockedPanel({
    required List<SkillMeta> skills,
    List<SkillDiagnostic> diagnostics = const [],
    this.homeDir = '',
    this.edge = DockEdge.bottom,
    this.mode = DockMode.floating,
    this.extent = 14,
    this._visible = false,
  }) {
    updateSkills(skills, diagnostics: diagnostics);
  }

  Future<String?> get selection => _selectionCompleter.future;

  /// Whether the inline grouped diagnostics tab is currently active.
  bool get showingDiagnostics => _diagnosticsMode;

  void updateSkills(
    List<SkillMeta> skills, {
    List<SkillDiagnostic>? diagnostics,
  }) {
    _skills
      ..clear()
      ..addAll(skills);
    if (diagnostics != null) {
      _diagnostics
        ..clear()
        ..addAll(diagnostics);
    }
    if (_diagnostics.isEmpty) _diagnosticsMode = false;
    final maxIndex = max(0, _skills.length - 1);
    _selectedIndex = _selectedIndex.clamp(0, maxIndex);
    _normalizeSelectionForQuery();
  }

  @override
  bool get visible => _visible;

  @override
  bool get hasFocus => _visible;

  @override
  void show() {
    _visible = true;
    _diagnosticsMode = false;
    _query = '';
    _scrollOffset = 0;
    _diagScrollOffset = 0;
    _diagSelectedIndex = 0;
    _normalizeSelectionForQuery();
    if (_selectionCompleter.isCompleted) {
      _selectionCompleter = Completer<String?>();
    }
  }

  @override
  void dismiss() {
    _visible = false;
    _diagnosticsMode = false;
    if (!_selectionCompleter.isCompleted) {
      _selectionCompleter.complete(null);
    }
  }

  @override
  bool handleEvent(TerminalEvent event) {
    if (!_visible) return false;

    if (_diagnosticsMode) {
      return _handleDiagnosticsEvent(event);
    }

    final filtered = _filteredIndices();
    final visibleHeight = _visibleListHeight;
    final maxScroll = max(0, filtered.length - visibleHeight);

    switch (event) {
      case KeyEvent(key: Key.escape):
        dismiss();
        return true;
      case KeyEvent(key: Key.backspace):
        if (_query.isNotEmpty) {
          _query = _query.substring(0, _query.length - 1);
          _scrollOffset = 0;
          _normalizeSelectionForQuery();
        }
        return true;
      case KeyEvent(key: Key.ctrlU):
        _query = '';
        _scrollOffset = 0;
        _normalizeSelectionForQuery();
        return true;
      case KeyEvent(key: Key.enter):
        if (filtered.isEmpty) {
          dismiss();
          return true;
        }
        final selectedIndex = _selectedIndexForFiltered(filtered);
        final selected = _skills[selectedIndex].name;
        if (!_selectionCompleter.isCompleted) {
          _selectionCompleter.complete(selected);
        }
        _visible = false;
        return true;
      case KeyEvent(key: Key.up):
        if (filtered.isEmpty) return true;
        final selectedPos = _selectedPosition(filtered);
        final nextPos = max(0, selectedPos - 1);
        _selectedIndex = filtered[nextPos];
        if (nextPos < _scrollOffset) _scrollOffset = nextPos;
        return true;
      case KeyEvent(key: Key.down):
        if (filtered.isEmpty) return true;
        final selectedPos = _selectedPosition(filtered);
        final nextPos = min(max(0, filtered.length - 1), selectedPos + 1);
        _selectedIndex = filtered[nextPos];
        if (nextPos >= _scrollOffset + visibleHeight) {
          _scrollOffset = nextPos - visibleHeight + 1;
        }
        return true;
      case KeyEvent(key: Key.pageUp):
        if (filtered.isEmpty) return true;
        final selectedPos = _selectedPosition(filtered);
        final nextPos = max(0, selectedPos - visibleHeight);
        _selectedIndex = filtered[nextPos];
        _scrollOffset = max(0, _scrollOffset - visibleHeight);
        return true;
      case KeyEvent(key: Key.pageDown):
        if (filtered.isEmpty) return true;
        final selectedPos = _selectedPosition(filtered);
        final nextPos = min(
          max(0, filtered.length - 1),
          selectedPos + visibleHeight,
        );
        _selectedIndex = filtered[nextPos];
        _scrollOffset = min(maxScroll, _scrollOffset + visibleHeight);
        return true;
      case KeyEvent(key: Key.tab) || KeyEvent(key: Key.ctrlD)
          when _diagnostics.isNotEmpty:
        _diagnosticsMode = true;
        _diagSelectedIndex = 0;
        _diagScrollOffset = 0;
        return true;
      case CharEvent(:final char, alt: false) when _isSearchChar(char):
        _query += char.toLowerCase();
        _scrollOffset = 0;
        _normalizeSelectionForQuery();
        return true;
      default:
        return true;
    }
  }

  bool _handleDiagnosticsEvent(TerminalEvent event) {
    final groups = groupSkillDiagnostics(_diagnostics);
    final visibleHeight = _visibleListHeight;
    final maxScroll = max(0, groups.length - visibleHeight);

    switch (event) {
      case KeyEvent(key: Key.escape) ||
          KeyEvent(key: Key.enter) ||
          KeyEvent(key: Key.tab) ||
          KeyEvent(key: Key.ctrlD):
        _diagnosticsMode = false;
        return true;
      case KeyEvent(key: Key.up):
        if (groups.isEmpty) return true;
        _diagSelectedIndex = max(0, _diagSelectedIndex - 1);
        if (_diagSelectedIndex < _diagScrollOffset) {
          _diagScrollOffset = _diagSelectedIndex;
        }
        return true;
      case KeyEvent(key: Key.down):
        if (groups.isEmpty) return true;
        _diagSelectedIndex = min(groups.length - 1, _diagSelectedIndex + 1);
        if (_diagSelectedIndex >= _diagScrollOffset + visibleHeight) {
          _diagScrollOffset = _diagSelectedIndex - visibleHeight + 1;
        }
        return true;
      case KeyEvent(key: Key.pageUp):
        if (groups.isEmpty) return true;
        _diagSelectedIndex = max(0, _diagSelectedIndex - visibleHeight);
        _diagScrollOffset = max(0, _diagScrollOffset - visibleHeight);
        return true;
      case KeyEvent(key: Key.pageDown):
        if (groups.isEmpty) return true;
        _diagSelectedIndex = min(
          groups.length - 1,
          _diagSelectedIndex + visibleHeight,
        );
        _diagScrollOffset = min(maxScroll, _diagScrollOffset + visibleHeight);
        return true;
      default:
        return true;
    }
  }

  @override
  List<String> render(int width, int height) {
    final safeW = max(12, width);
    final safeH = max(4, height);
    // Reserve 3 rows: top hairline, header bar, sub-hairline divider.
    final listH = max(1, safeH - 3);
    _lastVisibleHeight = listH;

    if (_diagnosticsMode && _diagnostics.isNotEmpty) {
      return _renderDiagnosticsSheet(safeW, safeH, listH);
    }
    return _renderSkillsSheet(safeW, safeH, listH);
  }

  List<String> _renderSkillsSheet(int width, int height, int listH) {
    final p = SurfacePalette.active;
    final leftW = width > 52
        ? (width * 0.36).floor().clamp(24, width - 26)
        : (width ~/ 2).clamp(6, width - 6);
    final rightW = max(4, width - leftW - 1);

    final filtered = _filteredIndices();
    _normalizeSelectionForQuery();

    final maxScroll = max(0, filtered.length - listH);
    _scrollOffset = _scrollOffset.clamp(0, maxScroll);
    final selectedIndex = _selectedIndexForFiltered(filtered);
    final detailLines = _buildDetail(selectedIndex, rightW);

    final totalPages = max(1, (filtered.length + listH - 1) ~/ listH);
    final currentPage = (_scrollOffset ~/ listH) + 1;

    final rows = <String>[];
    // Row 0: dim top hairline separating floating sheet from chat.
    rows.add(p.fgBorder('─' * width));

    // Row 1: header bar on active surface.
    final queryPart = _query.isEmpty
        ? '  ${p.fgMuted('/ filter (${_skills.length})')}'
        : '  ${p.fgPrimary('/$_query')} ${p.fgMuted('(${filtered.length}/${_skills.length})')}';
    final diagBadge = _diagnostics.isEmpty
        ? ''
        : '  ${' ! ${_diagnostics.length} ${_diagNoun()} · Tab '.styled.fg256(p.warningFg).bg256(p.chipBg)}${p.bgSurfaceCode}';
    final hLeft =
        ' ${p.accentGlyph('●')} ${p.titleText('Skills')}$queryPart$diagBadge';
    final pageSuffix = filtered.length > listH
        ? '  ${p.fgSecondary('$currentPage/$totalPages')}'
        : '';
    final hRight =
        '${p.fgMuted('↑↓ navigate · Enter activate · Esc close')}$pageSuffix ';
    rows.add(_justifyOnObsidian(hLeft, hRight, width));

    // Row 2: sub-divider with ┬ joining vertical pane split.
    rows.add(
      '${'─' * leftW}┬${'─' * rightW}'.styled
          .fg256(p.borderFg)
          .bg256(p.surfaceBg)
          .toString(),
    );

    // Rows 3..height-1: left list │ right detail.
    for (var r = 0; r < listH; r++) {
      final listPos = _scrollOffset + r;
      final String leftCell;
      if (filtered.isEmpty && r == 0) {
        final msg = _skills.isEmpty
            ? '   No skills found'
            : '   No matching skills';
        leftCell = ansiFit(
          p.fgMuted(msg),
          leftW,
        ).styled.bg256(p.surfaceBg).toString();
      } else if (listPos < filtered.length) {
        final skillIdx = filtered[listPos];
        final skill = _skills[skillIdx];
        final isSel = skillIdx == selectedIndex;
        leftCell = _renderSkillRow(skill, leftW, selected: isSel);
      } else {
        leftCell = (' ' * leftW).styled.bg256(p.surfaceBg).toString();
      }

      final detailRaw = r < detailLines.length ? detailLines[r] : '';
      final rightCell = ansiFit(
        detailRaw,
        rightW,
      ).styled.bg256(p.surfaceBg).toString();
      final sep = '│'.styled.fg256(p.borderFg).bg256(p.surfaceBg).toString();
      rows.add('$leftCell$sep$rightCell');
    }

    return rows;
  }

  List<String> _renderDiagnosticsSheet(int width, int height, int listH) {
    final p = SurfacePalette.active;
    final groups = groupSkillDiagnostics(_diagnostics);
    final leftW = width > 56
        ? (width * 0.44).floor().clamp(26, width - 26)
        : (width ~/ 2).clamp(6, width - 6);
    final rightW = max(4, width - leftW - 1);

    final maxSel = max(0, groups.length - 1);
    _diagSelectedIndex = _diagSelectedIndex.clamp(0, maxSel);
    final maxScroll = max(0, groups.length - listH);
    _diagScrollOffset = _diagScrollOffset.clamp(0, maxScroll);

    final activeGroup = groups.isNotEmpty ? groups[_diagSelectedIndex] : null;
    final detailLines = activeGroup == null
        ? <String>[]
        : _buildDiagnosticDetail(activeGroup, rightW);

    final rows = <String>[
      p.fgBorder('─' * width),
      _justifyOnObsidian(
        ' ${p.fgWarning('!')} ${p.titleText('Skill diagnostics')}  ${p.fgMuted('(${_diagnostics.length} in ${groups.length} ${groups.length == 1 ? 'cause' : 'causes'})')}',
        '${p.fgMuted('↑↓ inspect · ')}${p.fgPrimary('Tab')}${p.fgMuted(' skills · Esc back ')}',
        width,
      ),
      '${'─' * leftW}┬${'─' * rightW}'.styled
          .fg256(p.borderFg)
          .bg256(p.surfaceBg)
          .toString(),
    ];

    for (var r = 0; r < listH; r++) {
      final pos = _diagScrollOffset + r;
      final String leftCell;
      if (pos < groups.length) {
        final g = groups[pos];
        final isSel = pos == _diagSelectedIndex;
        final bg = isSel ? p.bgSelectionCode : p.bgSurfaceCode;
        final lead = isSel ? ' ${p.accentGlyph('▸')} ' : '   ';
        final glyph = g.severity == SkillDiagnosticSeverity.error
            ? p.fgDanger('✗')
            : p.fgWarning('!');
        final countTag = p.fgMuted('×${g.count} ');
        final availMsg = max(6, leftW - 6 - visibleLength(countTag));
        final msgCut = ansiTruncate(stripControlChars(g.message), availMsg);
        final styledMsg = isSel ? p.titleText(msgCut) : p.fgPrimary(msgCut);
        final left = '$lead$glyph $styledMsg';
        final gap = max(
          1,
          leftW - visibleLength(left) - visibleLength(countTag),
        );
        final fitted = ansiFit('$left${' ' * gap}$countTag', leftW);
        leftCell = '$bg$fitted\x1b[49m';
      } else {
        leftCell = (' ' * leftW).styled.bg256(p.surfaceBg).toString();
      }

      final detailRaw = r < detailLines.length ? detailLines[r] : '';
      final rightCell = ansiFit(
        detailRaw,
        rightW,
      ).styled.bg256(p.surfaceBg).toString();
      final sep = '│'.styled.fg256(p.borderFg).bg256(p.surfaceBg).toString();
      rows.add('$leftCell$sep$rightCell');
    }

    return rows;
  }

  String _renderSkillRow(SkillMeta skill, int width, {required bool selected}) {
    final p = SurfacePalette.active;
    final bg = selected ? p.bgSelectionCode : p.bgSurfaceCode;
    final lead = selected ? ' ${p.accentGlyph('▸')} ' : '   ';
    final srcText = '${skill.source.label} ';
    final srcStyled = _isProjectSource(skill.source)
        ? p.fgSuccess(srcText)
        : (selected ? p.fgSecondary(srcText) : p.fgMuted(srcText));
    final availName = max(4, width - 4 - visibleLength(srcText));
    final nameCut = ansiTruncate(stripControlChars(skill.name), availName);
    final nameStyled = selected ? p.titleText(nameCut) : p.fgPrimary(nameCut);
    final left = '$lead$nameStyled';
    final gap = max(1, width - visibleLength(left) - visibleLength(srcStyled));
    final fitted = ansiFit('$left${' ' * gap}$srcStyled', width);
    return '$bg$fitted\x1b[49m';
  }

  List<String> _buildDetail(int index, int width) {
    final p = SurfacePalette.active;
    if (_skills.isEmpty || index < 0 || index >= _skills.length) {
      return ['  ${p.fgMuted('No skills found.')}'];
    }
    final skill = _skills[index];
    final lines = <String>[];

    // Title + subtle source badge aligned to the right.
    final badgeText = ' ${skill.source.label} ';
    final badgeStyled = _isProjectSource(skill.source)
        ? '${badgeText.styled.fg256(p.successFg).bg256(p.chipBg)}${p.bgSurfaceCode} '
        : '${badgeText.styled.fg256(p.textSecondary).bg256(p.chipBg)}${p.bgSurfaceCode} ';
    final maxTitleW = max(4, width - visibleLength(badgeStyled) - 3);
    final clippedTitle = ansiTruncate(stripControlChars(skill.name), maxTitleW);
    final titleLeft = '  ${p.titleText(clippedTitle)}';
    final titleGap = max(
      1,
      width - visibleLength(titleLeft) - visibleLength(badgeStyled),
    );
    lines.add('$titleLeft${' ' * titleGap}$badgeStyled');
    lines.add('');

    // Wrapped description with 2-column horizontal padding.
    final wrapW = max(10, width - 4);
    for (final line in _wrapText(stripControlChars(skill.description), wrapW)) {
      lines.add('  ${p.fgBody(line)}');
    }
    lines.add('');

    void addMeta(String key, String value) {
      final cleanVal = stripControlChars(value)
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      final clipped = ansiTruncate(cleanVal, max(8, width - 15));
      lines.add('  ${p.fgMuted(key.padRight(10))} ${p.fgSecondary(clipped)}');
    }

    addMeta('Source', _shortenHome(skill.skillDir, homeDir));
    if (skill.argumentHint != null && skill.argumentHint!.isNotEmpty) {
      addMeta('Args', skill.argumentHint!);
    }
    if (skill.allowedTools.isNotEmpty) {
      addMeta('Tools', skill.allowedTools.join(', '));
    }
    if (skill.resources.isNotEmpty) {
      addMeta('Resources', _resourceSummary(skill.resources.length));
    }
    if (skill.license != null) {
      addMeta('License', skill.license!);
    }
    if (skill.compatibility != null) {
      addMeta('Requires', skill.compatibility!);
    }
    for (final entry in skill.metadata.entries) {
      final key = entry.key.isEmpty
          ? entry.key
          : '${entry.key[0].toUpperCase()}${entry.key.substring(1)}';
      addMeta(key, entry.value);
    }
    return lines;
  }

  List<String> _buildDiagnosticDetail(SkillDiagnosticGroup group, int width) {
    final p = SurfacePalette.active;
    final glyph = group.severity == SkillDiagnosticSeverity.error
        ? p.fgDanger('✗')
        : p.fgWarning('!');
    final lines = <String>[
      '  $glyph ${p.titleText(group.code)}  ${p.fgMuted('(${group.count} affected)')}',
    ];
    for (final w in _wrapText(
      stripControlChars(group.message),
      max(10, width - 4),
    )) {
      lines.add('  ${p.fgBody(w)}');
    }
    lines.add('');
    lines.add('  ${p.fgMuted('Affected skills')}');
    for (final item in group.items.take(6)) {
      final label = item.skillName ?? 'skill';
      lines.add('  ${p.fgPrimary(stripControlChars(label))}');
      if (item.path != null && item.path!.isNotEmpty) {
        final pShort = ansiTruncate(
          stripControlChars(_shortenHome(item.path!, homeDir)),
          max(10, width - 6),
        );
        lines.add('    ${p.fgMuted(pShort)}');
      }
    }
    if (group.items.length > 6) {
      lines.add('  ${p.fgMuted('… +${group.items.length - 6} more')}');
    }
    return lines;
  }

  String _justifyOnObsidian(String left, String right, int width) {
    final lv = visibleLength(left);
    final rv = visibleLength(right);
    final gap = width - lv - rv;
    final combined = gap >= 1
        ? '$left${' ' * gap}$right'
        : ansiFit(left, width);
    return '${SurfacePalette.active.bgSurfaceCode}${ansiFit(combined, width)}\x1b[49m';
  }

  String _diagNoun() {
    final hasErrors = _diagnostics.any(
      (d) => d.severity == SkillDiagnosticSeverity.error,
    );
    final singular = _diagnostics.length == 1;
    if (hasErrors) return singular ? 'issue' : 'issues';
    return singular ? 'warning' : 'warnings';
  }

  bool _isProjectSource(SkillSource source) =>
      source == SkillSource.project ||
      source == SkillSource.projectAgents ||
      source == SkillSource.projectClaude;

  String _resourceSummary(int count) =>
      '$count resource file${count == 1 ? '' : 's'}';

  int get _visibleListHeight => max(1, _lastVisibleHeight);

  List<int> _filteredIndices() {
    if (_skills.isEmpty) return const [];
    final query = _query.trim();
    if (query.isEmpty) {
      return List<int>.generate(_skills.length, (i) => i, growable: false);
    }
    final terms = query
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .toList(growable: false);
    return List<int>.generate(_skills.length, (i) => i)
        .where((i) {
          final haystack = _skillSearchText(_skills[i]);
          for (final term in terms) {
            if (!haystack.contains(term)) return false;
          }
          return true;
        })
        .toList(growable: false);
  }

  int _selectedPosition(List<int> filtered) {
    final idx = filtered.indexOf(_selectedIndex);
    return idx >= 0 ? idx : 0;
  }

  int _selectedIndexForFiltered(List<int> filtered) {
    if (filtered.isEmpty) return -1;
    if (!filtered.contains(_selectedIndex)) return filtered.first;
    return _selectedIndex;
  }

  void _normalizeSelectionForQuery() {
    final filtered = _filteredIndices();
    if (filtered.isEmpty) {
      _scrollOffset = 0;
      return;
    }
    final selectedIndex = _selectedIndexForFiltered(filtered);
    _selectedIndex = selectedIndex;

    final selectedPos = _selectedPosition(filtered);
    final visibleHeight = _visibleListHeight;
    final maxScroll = max(0, filtered.length - visibleHeight);
    if (selectedPos < _scrollOffset) {
      _scrollOffset = selectedPos;
    } else if (selectedPos >= _scrollOffset + visibleHeight) {
      _scrollOffset = selectedPos - visibleHeight + 1;
    }
    _scrollOffset = _scrollOffset.clamp(0, maxScroll);
  }

  bool _isSearchChar(String char) {
    if (char.isEmpty) return false;
    final rune = char.runes.first;
    return rune >= 0x20 && rune != 0x7f;
  }

  String _skillSearchText(SkillMeta skill) {
    final metadata = skill.metadata.entries
        .map((entry) => '${entry.key} ${entry.value}')
        .join(' ');
    return '${skill.name} ${skill.description} ${skill.source.label} '
            '${skill.skillDir} $metadata'
        .toLowerCase();
  }

  List<String> _wrapText(String text, int width) {
    if (width <= 0) return <String>[text];
    final words = text.replaceAll(RegExp(r'\s+'), ' ').trim().split(' ');
    final lines = <String>[];
    var current = '';
    for (final word in words) {
      if (word.isEmpty) continue;
      if (current.isEmpty) {
        current = word;
      } else if (current.length + 1 + word.length <= width) {
        current = '$current $word';
      } else {
        lines.add(current);
        current = word;
      }
    }
    if (current.isNotEmpty) lines.add(current);
    return lines;
  }
}
