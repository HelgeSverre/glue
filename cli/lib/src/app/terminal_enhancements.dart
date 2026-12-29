/// Progressive terminal enhancements controller for the interactive TUI.
///
/// Coordinates startup capability probing, adaptive dark/light surface
/// palettes, Kitty keyboard / focus / in-band pixel resize / color scheme /
/// OSC 5522 paste events, deduplicated DECSCUSR cursor shapes & OSC 22 pointer
/// shapes, OSC 99 unfocused notifications with auto-dismiss, Kitty Unicode
/// placeholder inline images, and OSC 1337 file downloads.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:glue/src/conversation/entry.dart';
import 'package:glue/src/rendering/terminal_graphics.dart';
import 'package:glue/src/terminal/capabilities.dart';
import 'package:glue/src/terminal/osc_helpers.dart';
import 'package:glue/src/terminal/terminal.dart';
import 'package:glue/src/ui/autocomplete_overlay.dart';
import 'package:glue/src/ui/prompt_attachment_strip.dart';
import 'package:glue/src/ui/surface_palette.dart';
import 'package:glue_harness/glue_harness.dart';

/// Owns runtime progressive terminal capabilities and stateful protocol helpers
/// for an interactive [App] session.
class TerminalEnhancements {
  TerminalEnhancements({
    Map<String, String> envVars = const {},
    InlineImageStore? imageStore,
  }) : _envVars = Map<String, String>.unmodifiable(envVars),
       capabilities = TerminalCapabilities.fromEnvironment(envVars),
       imageStore = imageStore ?? InlineImageStore();

  static const int _nerdFolderCodePoint = 0xF07B;
  static const Duration _turnNotifyThreshold = Duration(seconds: 3);
  static const List<String> _preferredImageMimes = [
    'image/png',
    'image/jpeg',
    'image/webp',
    'image/gif',
  ];

  final Map<String, String> _envVars;

  /// Latest known terminal capabilities (starts from environment baseline and
  /// upgrades once [probeAndApply] completes).
  TerminalCapabilities capabilities;

  /// Bounded LRU store for active Kitty virtual-placement inline images.
  final InlineImageStore imageStore;

  /// Whether the host terminal window currently has focus.
  bool isFocused = true;

  CursorShape? _lastCursorShape;
  String _lastPointerShape = '';
  bool _approvalNotified = false;
  final Map<ImagePart, ({int? imageId, List<String> rows, String? dims})>
  _pinnedPreviewCache = Map.identity();

  /// Whether Nerd Font icons should be used, preferring OSC 7771 probed glyph
  /// coverage for `U+F07B` over static environment heuristics.
  bool get effectiveNerdFont => capabilities.hasGlyph(
    _nerdFolderCodePoint,
    fallback: supportsNerdFont(_envVars),
  );

  /// Probes [terminal] capabilities (when raw and non-dumb), enables supported
  /// progressive protocol modes, and syncs global palette + text-sizing flags.
  Future<TerminalCapabilities> probeAndApply(
    Terminal terminal, {
    Map<String, String>? environment,
    Duration timeout = const Duration(milliseconds: 80),
  }) async {
    final env = environment ?? _envVars;
    final isDumb = (env['TERM'] ?? '').trim().toLowerCase() == 'dumb';

    if (terminal.isRaw && !isDumb) {
      capabilities = await terminal.probeCapabilities(
        environment: env,
        timeout: timeout,
      );
      if (capabilities.kittyKeyboard) terminal.enableKittyKeyboard();
      terminal.enableFocusReporting();
      if (capabilities.inBandResize) terminal.enableInBandResize();
      if (capabilities.colorSchemeReporting) {
        terminal.enableColorSchemeReporting();
      }
      if (capabilities.kittyPasteEvents) terminal.enableKittyPasteEvents();
    } else {
      capabilities = TerminalCapabilities.fromEnvironment(env);
    }

    SurfacePalette.active = SurfacePalette.forIsDark(
      capabilities.themeScheme != TerminalThemeScheme.light,
    );
    AutocompleteOverlay.useTextSizingWidthLock = capabilities.textSizing;
    return capabilities;
  }

  /// Handles progressive terminal events (`FocusEvent`, `PixelResizeEvent`,
  /// `ColorSchemeEvent`, `Osc5522PasteEvent`, `Osc5522DataEvent`, and
  /// `ProtocolReplyEvent`).
  ///
  /// Returns `true` when [event] was consumed.
  bool handleEvent(
    TerminalEvent event, {
    required Terminal terminal,
    required void Function(int cols, int rows) onResize,
    required void Function() onThemeChanged,
    required void Function(String text) onPasteText,
    required void Function(ImagePart part, String label) onPasteImage,
  }) {
    switch (event) {
      case FocusEvent(:final focused):
        isFocused = focused;
        return true;

      case PixelResizeEvent(
        :final cols,
        :final rows,
        :final cellPixelWidth,
        :final cellPixelHeight,
      ):
        capabilities = capabilities.copyWith(
          cellPixelWidth: cellPixelWidth,
          cellPixelHeight: cellPixelHeight,
        );
        onResize(cols, rows);
        return true;

      case ColorSchemeEvent(:final scheme):
        final isDark = scheme == TerminalThemeScheme.dark;
        capabilities = capabilities.copyWith(themeScheme: scheme);
        SurfacePalette.active = SurfacePalette.forIsDark(isDark);
        onThemeChanged();
        return true;

      case Osc5522PasteEvent(:final mimeTypes, :final password):
        final chosen = _pickBestPasteMime(mimeTypes);
        terminal.requestOsc5522Read(mimeType: chosen, password: password);
        return true;

      case Osc5522DataEvent(:final isError, :final mimeType, :final bytes):
        if (isError) return true;
        final normalizedMime = mimeType.split(';').first.trim().toLowerCase();
        if (normalizedMime == 'text/plain') {
          final text = utf8.decode(bytes, allowMalformed: true);
          if (text.isNotEmpty) onPasteText(text);
        } else if (normalizedMime.startsWith('image/') && bytes.isNotEmpty) {
          onPasteImage(
            ImagePart(
              bytes: Uint8List.fromList(bytes),
              mimeType: normalizedMime,
            ),
            'clipboard.${_extForMime(normalizedMime)}',
          );
        }
        return true;

      case ProtocolReplyEvent():
        return true;

      default:
        return false;
    }
  }

  /// Builds pinned prompt attachment lines, flushes pending Kitty graphics
  /// control sequences (including any newly uploaded prompt thumbnails), and
  /// syncs DECSCUSR cursor shape for the upcoming frame.
  List<String> prepareFrame(
    Terminal terminal, {
    required bool isEditingPrompt,
    List<({ImagePart part, String label})> pendingImages = const [],
    String editorText = '',
    String? cwd,
    int width = 0,
  }) {
    final attachmentLines = width > 0
        ? buildPromptAttachmentLines(
            pendingImages: pendingImages,
            editorText: editorText,
            cwd: cwd,
            width: width,
          )
        : const <String>[];
    flushPendingGraphics(terminal);
    syncCursorShape(terminal, isEditingPrompt: isEditingPrompt);
    return attachmentLines;
  }

  /// Renders pinned prompt attachment rows for [pendingImages] plus any valid
  /// `@image.{png,jpg,jpeg,webp,gif}` references typed in [editorText].
  ///
  /// On Kitty placeholder-capable terminals, PNG pasted images are registered
  /// once per [ImagePart] identity as compact `6×2` thumbnails and cached so
  /// keystrokes never re-upload PNG payloads.
  List<String> buildPromptAttachmentLines({
    required List<({ImagePart part, String label})> pendingImages,
    required String editorText,
    String? cwd,
    required int width,
  }) {
    if (width <= 0 || (pendingImages.isEmpty && !editorText.contains('@'))) {
      return const [];
    }

    final items = <PromptAttachmentItem>[];
    for (final pending in pendingImages) {
      final cached = _resolvePinnedPreview(pending.part, pending.label);
      items.add(
        PromptAttachmentItem(
          label: pending.label,
          bytes: pending.part.bytes.length,
          dimensionsLabel: cached.dims,
          thumbnailRows: cached.rows,
        ),
      );
    }

    if (cwd != null && editorText.contains('@')) {
      for (final ref in discoverInlineImageRefs(editorText, cwd: cwd)) {
        items.add(
          PromptAttachmentItem(
            label: ref.label,
            bytes: ref.bytes,
            isFromPromptRef: true,
          ),
        );
      }
    }

    return PromptAttachmentStrip.render(items, width: width);
  }

  /// Releases the cached Kitty prompt thumbnail for a single removed [part].
  void releasePinnedPreview(ImagePart part, Terminal terminal) {
    final cached = _pinnedPreviewCache.remove(part);
    final imageId = cached?.imageId;
    if (imageId == null) return;
    if (imageStore.remove(imageId)) {
      flushPendingGraphics(terminal);
    }
  }

  /// Releases all temporary Kitty prompt thumbnails (e.g. on send or
  /// `/paste clear`) without disturbing already-sent inline transcript images.
  void clearPinnedPreviews(Terminal terminal) {
    if (_pinnedPreviewCache.isEmpty) return;
    var removedAny = false;
    for (final cached in _pinnedPreviewCache.values) {
      final id = cached.imageId;
      if (id != null && imageStore.remove(id)) {
        removedAny = true;
      }
    }
    _pinnedPreviewCache.clear();
    if (removedAny) flushPendingGraphics(terminal);
  }

  ({int? imageId, List<String> rows, String? dims}) _resolvePinnedPreview(
    ImagePart part,
    String label,
  ) {
    final existing = _pinnedPreviewCache[part];
    if (existing != null &&
        (existing.imageId == null ||
            imageStore.get(existing.imageId!) != null)) {
      return existing;
    }

    final dims = sniffImageDimensions(part.bytes, mimeType: part.mimeType);
    final dimsLabel = dims != null ? '${dims.width}×${dims.height}' : null;

    if (capabilities.kittyPlaceholders &&
        dims != null &&
        dims.format == 'png') {
      final entry = imageStore.registerPng(
        bytes: part.bytes,
        label: label,
        maxCols: 6,
        maxRows: 2,
        cellPixelWidth: (capabilities.cellPixelWidth ?? 9).toDouble(),
        cellPixelHeight: (capabilities.cellPixelHeight ?? 18).toDouble(),
      );
      final rawRows = entry.placeholderLines(indent: '');
      final rows = rawRows.length == 1
          ? <String>[rawRows.first, ' ' * entry.cols]
          : rawRows;
      final cached = (imageId: entry.imageId, rows: rows, dims: dimsLabel);
      _pinnedPreviewCache[part] = cached;
      return cached;
    }

    final cached = (imageId: null, rows: const <String>[], dims: dimsLabel);
    _pinnedPreviewCache[part] = cached;
    return cached;
  }

  /// Syncs DECSCUSR cursor shape (`steadyBar` while editing the prompt,
  /// `steadyBlock` while a modal/panel holds focus), deduplicated to avoid
  /// per-frame escape spam.
  void syncCursorShape(Terminal terminal, {required bool isEditingPrompt}) {
    if (!capabilities.decscusr) return;
    final next = isEditingPrompt
        ? CursorShape.steadyBar
        : CursorShape.steadyBlock;
    if (_lastCursorShape == next) return;
    _lastCursorShape = next;
    terminal.setCursorShape(next);
  }

  /// Syncs Kitty mouse pointer shape (`OSC 22`), deduplicated across motion
  /// events.
  void syncPointerShape(Terminal terminal, String shape) {
    if (!capabilities.pointerShapes) return;
    if (_lastPointerShape == shape) return;
    _lastPointerShape = shape;
    terminal.setPointerShape(shape);
  }

  /// Resolves the appropriate mouse pointer shape for screen row [y] and emits
  /// `OSC 22` only on transitions.
  void updatePointerForMouse(
    Terminal terminal, {
    required int y,
    required bool hasActiveOverlay,
    required int inputTop,
    required int inputBottom,
    required bool rowHasLink,
  }) {
    final shape = hasActiveOverlay || rowHasLink
        ? 'pointer'
        : (y >= inputTop && y <= inputBottom)
        ? 'text'
        : '';
    syncPointerShape(terminal, shape);
  }

  /// Emits an urgent OSC 99 notification when a tool approval modal opens
  /// while the terminal window is unfocused.
  void notifyApprovalNeeded(Terminal terminal, String toolLabel) {
    if (isFocused || !capabilities.osc99Notifications) return;
    final seq = Osc99Notifier.notify(
      id: 'glue-approval',
      urgency: 2,
      occasion: 'unfocused',
      title: 'Glue · Approval required',
      body: toolLabel,
    );
    if (seq.isEmpty) return;
    terminal.write(seq);
    _approvalNotified = true;
  }

  /// Dismisses any outstanding approval notification via `OSC 99 p=close`.
  void dismissApprovalNotification(Terminal terminal) {
    if (!_approvalNotified) return;
    _approvalNotified = false;
    if (!capabilities.osc99Close) return;
    final seq = Osc99Notifier.dismiss('glue-approval');
    if (seq.isNotEmpty) terminal.write(seq);
  }

  /// Emits a normal-urgency OSC 99 notification when an unfocused turn takes
  /// at least 3 seconds to complete.
  void notifyTurnComplete(
    Terminal terminal, {
    required Duration elapsed,
    String preview = '',
  }) {
    if (isFocused ||
        !capabilities.osc99Notifications ||
        elapsed < _turnNotifyThreshold) {
      return;
    }
    final clean = preview.replaceAll(RegExp(r'\s+'), ' ').trim();
    final body = clean.length > 120 ? '${clean.substring(0, 119)}…' : clean;
    final seq = Osc99Notifier.notify(
      id: 'glue-turn',
      urgency: 1,
      occasion: 'unfocused',
      title: 'Glue · Turn complete',
      body: body,
    );
    if (seq.isNotEmpty) terminal.write(seq);
  }

  /// Convenience wrapper computing elapsed time from [startedAt] before
  /// delegating to [notifyTurnComplete].
  void notifyTurnDone(
    Terminal terminal, {
    required DateTime? startedAt,
    String preview = '',
  }) {
    if (startedAt == null) return;
    notifyTurnComplete(
      terminal,
      elapsed: DateTime.now().difference(startedAt),
      preview: preview,
    );
  }

  /// Registers a PNG image in [imageStore] using live cell pixel metrics and
  /// returns Kitty `U+10EEEE` placeholder rows, or an empty list on terminals
  /// without Kitty virtual-placement support or non-PNG inputs.
  List<String> createInlineImageLines(
    List<int> imageBytes, {
    required String mimeType,
    required String label,
    required int maxCols,
    required int maxRows,
  }) {
    if (!capabilities.kittyPlaceholders) return const [];
    final dims = sniffImageDimensions(imageBytes, mimeType: mimeType);
    if (dims == null || dims.format != 'png') return const [];
    final entry = imageStore.registerPng(
      bytes: imageBytes,
      label: label,
      maxCols: maxCols,
      maxRows: maxRows,
      cellPixelWidth: (capabilities.cellPixelWidth ?? 9).toDouble(),
      cellPixelHeight: (capabilities.cellPixelHeight ?? 18).toDouble(),
    );
    return entry.placeholderLines(indent: '   ');
  }

  /// Builds [ConversationEntry.inlineImage] entries for all PNG [ImagePart]s
  /// inside [parts], returning an empty list when unsupported.
  List<ConversationEntry> inlineImageEntriesForParts(
    List<ContentPart>? parts, {
    List<String> labels = const [],
    String fallbackLabel = 'screenshot.png',
    required int outputWidth,
    int maxRows = 10,
  }) {
    if (parts == null || parts.isEmpty || !capabilities.kittyPlaceholders) {
      return const [];
    }
    final maxCols = (outputWidth - 6).clamp(8, 60);
    final entries = <ConversationEntry>[];
    var imageIndex = 0;
    for (final part in parts) {
      if (part is! ImagePart) continue;
      final label = imageIndex < labels.length
          ? labels[imageIndex]
          : fallbackLabel;
      imageIndex++;
      final lines = createInlineImageLines(
        part.bytes,
        mimeType: part.mimeType,
        label: label,
        maxCols: maxCols,
        maxRows: maxRows,
      );
      if (lines.isNotEmpty) {
        entries.add(ConversationEntry.inlineImage(label, lines));
      }
    }
    return entries;
  }

  /// Loads persisted PNG [attachments] from [sessionDir] and builds inline
  /// Kitty placeholder entries for TUI session replay (`--resume` / `/resume`).
  List<ConversationEntry> replayImageEntries(
    String sessionDir,
    List<SessionImageAttachment> attachments, {
    required int outputWidth,
    int maxRows = 10,
  }) {
    if (attachments.isEmpty || !capabilities.kittyPlaceholders) {
      return const [];
    }
    final maxCols = (outputWidth - 6).clamp(8, 60);
    final entries = <ConversationEntry>[];
    for (final att in attachments) {
      final rel = att.path;
      if (rel == null) continue;
      final bytes = SessionAttachmentStore.readBytes(
        sessionDir: sessionDir,
        relativePath: rel,
      );
      if (bytes == null) continue;
      final lines = createInlineImageLines(
        bytes,
        mimeType: att.mimeType,
        label: att.name,
        maxCols: maxCols,
        maxRows: maxRows,
      );
      if (lines.isNotEmpty) {
        entries.add(ConversationEntry.inlineImage(att.name, lines));
      }
    }
    return entries;
  }

  /// Drains queued Kitty upload/delete control sequences into [terminal].
  void flushPendingGraphics(Terminal terminal) {
    for (final seq in imageStore.drainPendingControlSequences()) {
      terminal.write(seq);
    }
  }

  /// Clears all active Kitty inline images (`d=I` per image + `d=a`) and
  /// flushes them to [terminal]. No-op when no inline images are active.
  void clearGraphics(Terminal terminal) {
    _pinnedPreviewCache.clear();
    if (imageStore.length == 0 && !imageStore.hasPendingControlSequences) {
      return;
    }
    imageStore.clear();
    flushPendingGraphics(terminal);
  }

  /// Offers [bytes] for download via iTerm2 / Helge Terminal `OSC 1337 File=`
  /// (`inline=0`), returning `true` when supported and emitted.
  bool offerDownload(
    Terminal terminal, {
    required String filename,
    required List<int> bytes,
  }) {
    if (!capabilities.iterm2Downloads) return false;
    final seq = Osc1337Download.buildFileDownload(
      filename: filename,
      bytes: bytes,
    );
    if (seq == null) return false;
    terminal.write(seq);
    return true;
  }

  static String _pickBestPasteMime(List<String> mimeTypes) {
    final lower = mimeTypes
        .map((m) => m.split(';').first.trim().toLowerCase())
        .toSet();
    for (final pref in _preferredImageMimes) {
      if (lower.contains(pref)) return pref;
    }
    return 'text/plain';
  }

  static String _extForMime(String mimeType) => switch (mimeType) {
    'image/png' => 'png',
    'image/jpeg' || 'image/jpg' => 'jpg',
    'image/webp' => 'webp',
    'image/gif' => 'gif',
    _ => 'bin',
  };
}
