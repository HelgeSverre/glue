import 'dart:io';
import 'dart:math' as math;

import 'package:glue/src/rendering/ansi_utils.dart';
import 'package:glue/src/ui/surface_palette.dart';
import 'package:glue_strategies/glue_strategies.dart';
import 'package:path/path.dart' as p;

/// A single image attachment pinned to the prompt area before sending.
class PromptAttachmentItem {
  const PromptAttachmentItem({
    required this.label,
    required this.bytes,
    this.dimensionsLabel,
    this.isFromPromptRef = false,
    this.thumbnailRows = const [],
  });

  final String label;
  final int bytes;

  /// Optional pixel dimensions string, e.g. `800×500`.
  final String? dimensionsLabel;

  /// True when derived live from an `@image.png` token in the prompt text
  /// rather than a pasted attachment in `_pendingImages`.
  final bool isFromPromptRef;

  /// Optional 2-row Kitty Unicode placeholder thumbnail lines (no indent).
  final List<String> thumbnailRows;

  String get sizeLabel {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${math.max(1, (bytes / 1024).round())} KB';
  }
}

/// Renders pending image attachments pinned directly above the prompt input
/// (between the input hairline divider and the `❯` prompt line) so attachments
/// stay visible and removable without polluting the chat transcript before send.
class PromptAttachmentStrip {
  PromptAttachmentStrip._();

  /// Renders pinned attachment rows fitted to [width]. Returns `const []` when
  /// [items] is empty so the prompt layout occupies zero extra rows.
  static List<String> render(
    List<PromptAttachmentItem> items, {
    required int width,
    SurfacePalette? palette,
  }) {
    if (items.isEmpty || width <= 0) return const [];
    final pal = palette ?? SurfacePalette.active;
    final hasAnyPasted = items.any((i) => !i.isFromPromptRef);
    final hintText = hasAnyPasted
        ? 'Esc remove · /paste clear'
        : '@ref · sends on Enter';
    final hintStyled = pal.fgMuted(hintText);
    final hintWidth = visibleLength(hintStyled);

    final hasThumbnails =
        width >= 44 && items.any((i) => i.thumbnailRows.length == 2);
    if (hasThumbnails) {
      return _renderThumbnailRows(
        items,
        width: width,
        pal: pal,
        hintStyled: hintStyled,
        hintWidth: hintWidth,
      );
    }
    return _renderChipRow(
      items,
      width: width,
      pal: pal,
      hintStyled: hintStyled,
      hintWidth: hintWidth,
    );
  }

  static List<String> _renderChipRow(
    List<PromptAttachmentItem> items, {
    required int width,
    required SurfacePalette pal,
    required String hintStyled,
    required int hintWidth,
  }) {
    final showHint = width >= hintWidth + 24;
    final budget = showHint ? width - hintWidth - 3 : width - 2;
    final buf = StringBuffer('  ');
    var used = 2;
    var rendered = 0;

    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final chip = _formatChip(item, index: i + 1, pal: pal);
      final chipW = visibleLength(chip);
      final sep = rendered > 0 ? '  ' : '';
      final sepW = sep.length;
      final remainingAfter = items.length - (i + 1);
      final overflowReserve = remainingAfter > 0 ? 10 : 0;

      if (rendered > 0 && used + sepW + chipW + overflowReserve > budget) {
        final more = pal.fgMuted('  +${items.length - rendered} more');
        if (used + visibleLength(more) <= budget + overflowReserve) {
          buf.write(more);
          used += visibleLength(more);
        }
        break;
      }
      buf
        ..write(sep)
        ..write(chip);
      used += sepW + chipW;
      rendered++;
    }

    if (showHint) {
      final gap = width - used - hintWidth - 1;
      if (gap >= 1) {
        buf
          ..write(' ' * gap)
          ..write(hintStyled)
          ..write(' ');
      }
    }

    return [ansiFit(buf.toString(), width)];
  }

  static List<String> _renderThumbnailRows(
    List<PromptAttachmentItem> items, {
    required int width,
    required SurfacePalette pal,
    required String hintStyled,
    required int hintWidth,
  }) {
    final showHint = width >= hintWidth + 32;
    final budget = showHint ? width - hintWidth - 3 : width - 2;

    final row0 = StringBuffer('  ');
    final row1 = StringBuffer('  ');
    var used0 = 2;
    var rendered = 0;

    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final hasThumb = item.thumbnailRows.length == 2;
      final thumb0 = hasThumb ? item.thumbnailRows[0] : '';
      final thumb1 = hasThumb ? item.thumbnailRows[1] : '';
      final thumbW = hasThumb ? visibleLength(thumb0) : 0;

      final labelClip = ansiTruncate(item.label, 18);
      final tag = pal.accentGlyph('[${i + 1}]');
      final metaTop = '$tag ${pal.fgPrimary(labelClip)}';
      final subParts = <String>[
        item.sizeLabel,
        if (item.dimensionsLabel != null) item.dimensionsLabel!,
        if (item.isFromPromptRef) '@ref',
      ];
      final metaBot = pal.fgMuted(subParts.join(' · '));

      final textW = math.max(visibleLength(metaTop), visibleLength(metaBot));
      final blockW = (hasThumb ? thumbW + 1 : 0) + textW;
      final sep = rendered > 0 ? '   ' : '';
      final remainingAfter = items.length - (i + 1);
      final overflowReserve = remainingAfter > 0 ? 10 : 0;

      if (rendered > 0 &&
          used0 + sep.length + blockW + overflowReserve > budget) {
        final more = pal.fgMuted('  +${items.length - rendered} more');
        row0.write(more);
        used0 += visibleLength(more);
        break;
      }

      row0.write(sep);
      row1.write(sep);
      if (hasThumb) {
        row0
          ..write(thumb0)
          ..write(' ');
        row1
          ..write(thumb1)
          ..write(' ');
      }
      final topPad = textW - visibleLength(metaTop);
      final botPad = textW - visibleLength(metaBot);
      row0
        ..write(metaTop)
        ..write(topPad > 0 ? ' ' * topPad : '');
      row1
        ..write(metaBot)
        ..write(botPad > 0 ? ' ' * botPad : '');
      used0 += sep.length + blockW;
      rendered++;
    }

    if (showHint) {
      final gap = width - used0 - hintWidth - 1;
      if (gap >= 1) {
        row0
          ..write(' ' * gap)
          ..write(hintStyled)
          ..write(' ');
      }
    }

    return [ansiFit(row0.toString(), width), ansiFit(row1.toString(), width)];
  }

  static String _formatChip(
    PromptAttachmentItem item, {
    required int index,
    required SurfacePalette pal,
  }) {
    final label = ansiTruncate(item.label, 22);
    final dims = item.dimensionsLabel != null ? ' ${item.dimensionsLabel}' : '';
    final refTag = item.isFromPromptRef ? ' @ref' : '';
    final inner =
        ' ${pal.accentGlyph('[$index]')} ${pal.fgPrimary(label)} '
        '${pal.fgMuted('${item.sizeLabel}$dims$refTag')} ';
    return '${pal.bgChipCode}$inner\x1b[49m';
  }
}

final _inlineImageRefPattern = RegExp(
  r'''(?:^|(?<=\s))@(?:"([^"]+)"|'([^']+)'|([^\s@]+))''',
);
const _supportedImageExtensions = {'.png', '.jpg', '.jpeg', '.webp', '.gif'};
const _maxInlineRefBytes = 10 * 1024 * 1024;

/// Lightweight inspector that detects valid `@path/to/image.{png,jpg,jpeg,webp,gif}`
/// tokens currently typed in the prompt editor so they appear in the pinned
/// attachment strip before the user hits Enter.
List<({String rawPath, String resolvedPath, String label, int bytes})>
discoverInlineImageRefs(String editorText, {required String cwd}) {
  if (!editorText.contains('@')) return const [];
  final results =
      <({String rawPath, String resolvedPath, String label, int bytes})>[];
  final seen = <String>{};

  for (final match in _inlineImageRefPattern.allMatches(editorText)) {
    final quoted = match.group(1) ?? match.group(2);
    final clean =
        quoted ?? match.group(3)!.replaceFirst(RegExp(r'[.,;:!?)]+$'), '');
    if (clean.isEmpty) continue;
    final ext = p.extension(clean).toLowerCase();
    if (!_supportedImageExtensions.contains(ext)) continue;

    final expanded = expandUserPath(clean);
    final resolved = p.isAbsolute(expanded) ? expanded : p.join(cwd, expanded);
    final normalized = p.normalize(resolved);
    if (!seen.add(normalized)) continue;

    final file = File(normalized);
    if (!file.existsSync()) continue;
    final len = file.lengthSync();
    if (len <= 0 || len > _maxInlineRefBytes) continue;

    results.add((
      rawPath: clean,
      resolvedPath: normalized,
      label: p.basename(normalized),
      bytes: len,
    ));
  }
  return results;
}
