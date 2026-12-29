import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:glue/src/app/terminal_enhancements.dart';
import 'package:glue/src/rendering/ansi_utils.dart';
import 'package:glue/src/rendering/terminal_graphics.dart';
import 'package:glue/src/terminal/capabilities.dart';
import 'package:glue/src/terminal/terminal.dart';
import 'package:glue/src/ui/autocomplete_overlay.dart';
import 'package:glue/src/ui/surface_palette.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:test/test.dart';

class _ScriptedTerminal extends Terminal {
  _ScriptedTerminal({this.raw = true, this.onWrite});

  final bool raw;
  final List<String> writes = [];
  final void Function(_ScriptedTerminal term, String written)? onWrite;

  @override
  bool get isRaw => raw;

  @override
  void writeRaw(String s) {
    writes.add(s);
    onWrite?.call(this, s);
  }
}

/// Complete Helge Terminal reply transcript covering all capability queries + DA1.
final _helgeDarkReply = [
  '\x1bP>|HelgeTerminal 0.8.0\x1b\\',
  '\x1b_Gi=31;OK\x1b\\',
  '\x1b[?0u',
  '\x1b[?2026;2\$y',
  '\x1b[?2048;2\$y',
  '\x1b[?2031;1\$y',
  '\x1b[?5522;2\$y',
  '\x1b[?997;1n',
  '\x1b]99;p=?;a=focus,report:o=always,unfocused,invisible:p=title,body,?,close:u=0,1,2\x1b\\',
  '\x1b]22;1,1,1\x1b\\',
  '\x1b]7771;!;61563;;61787\x1b\\',
  '\x1bP1+r536d756c78=1b5b343a25703125646d;536574756c63=1b5b35383a323a3a\x1b\\',
  '\x1b[?62;4;22;52c',
].join();

/// Minimal valid PNG header with an IHDR chunk of [width]×[height].
Uint8List _fakePng(int width, int height, {int extraBytes = 0}) {
  final out = BytesBuilder()
    ..add(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    ..add(const [0x00, 0x00, 0x00, 0x0D])
    ..add(const [0x49, 0x48, 0x44, 0x52]);
  final dims = ByteData(8)
    ..setUint32(0, width, Endian.big)
    ..setUint32(4, height, Endian.big);
  out
    ..add(dims.buffer.asUint8List())
    ..add(const [8, 6, 0, 0, 0])
    ..add(const [0, 0, 0, 0]);
  if (extraBytes > 0) out.add(Uint8List(extraBytes));
  return out.toBytes();
}

void main() {
  tearDown(() {
    SurfacePalette.active = SurfacePalette.dark;
    AutocompleteOverlay.useTextSizingWidthLock = false;
  });

  group('probeAndApply', () {
    test('full Helge Terminal probe enables progressive modes, palette, width-lock, and Nerd Font', () async {
      final term = _ScriptedTerminal(
        onWrite: (t, s) {
          if (s.endsWith('\x1b[c')) {
            t.feedInput(_helgeDarkReply);
          }
        },
      );
      addTearDown(term.dispose);

      final enhancements = TerminalEnhancements(envVars: const {});
      final caps = await enhancements.probeAndApply(
        term,
        environment: const {},
        timeout: const Duration(milliseconds: 200),
      );

      expect(caps.probed, isTrue);
      expect(caps.isHelgeTerminal, isTrue);
      expect(caps.kittyKeyboard, isTrue);
      expect(caps.inBandResize, isTrue);
      expect(caps.colorSchemeReporting, isTrue);
      expect(caps.kittyPasteEvents, isTrue);
      expect(caps.osc99Notifications, isTrue);
      expect(caps.osc99Close, isTrue);
      expect(caps.decscusr, isTrue);
      expect(caps.pointerShapes, isTrue);
      expect(caps.styledUnderlines, isTrue);
      expect(caps.textSizing, isTrue);

      // Probe + 5 progressive mode activations in expected order.
      expect(term.writes.skip(1).toList(), [
        '\x1b[>1u',
        '\x1b[?1004h',
        '\x1b[?2048h',
        '\x1b[?2031h',
        '\x1b[?5522h',
      ]);
      expect(SurfacePalette.active.isLight, isFalse);
      expect(AutocompleteOverlay.useTextSizingWidthLock, isTrue);
      // Probed OSC 7771 confirmed U+F07B even with empty env.
      expect(enhancements.effectiveNerdFont, isTrue);

      // LIFO restore tears down all 5 modes cleanly.
      term.writes.clear();
      term.restoreProgressiveModes();
      expect(term.writes, [
        '\x1b[?5522l',
        '\x1b[?2031l',
        '\x1b[?2048l',
        '\x1b[?1004l',
        '\x1b[<u',
      ]);
    });

    test(
      'probing light color scheme activates SurfacePalette.light immediately',
      () async {
        final lightReply = _helgeDarkReply.replaceFirst(
          '\x1b[?997;1n',
          '\x1b[?997;2n',
        );
        final term = _ScriptedTerminal(
          onWrite: (t, s) {
            if (s.endsWith('\x1b[c')) t.feedInput(lightReply);
          },
        );
        addTearDown(term.dispose);

        final enhancements = TerminalEnhancements();
        await enhancements.probeAndApply(term, environment: const {});
        expect(
          enhancements.capabilities.themeScheme,
          TerminalThemeScheme.light,
        );
        expect(SurfacePalette.active.isLight, isTrue);
      },
    );

    test(
      'non-raw terminal skips probing and preserves dark default palette',
      () async {
        final term = _ScriptedTerminal(raw: false);
        addTearDown(term.dispose);

        final enhancements = TerminalEnhancements(
          envVars: const {'TERM': 'xterm-256color'},
        );
        final caps = await enhancements.probeAndApply(
          term,
          environment: const {'TERM': 'xterm-256color'},
        );

        expect(term.writes, isEmpty);
        expect(caps.probed, isFalse);
        expect(SurfacePalette.active.isLight, isFalse);
        expect(AutocompleteOverlay.useTextSizingWidthLock, isFalse);
      },
    );
  });

  group('handleEvent', () {
    test('ColorSchemeEvent flips SurfacePalette dark <-> light and calls onThemeChanged', () {
      final term = _ScriptedTerminal();
      addTearDown(term.dispose);
      final enhancements = TerminalEnhancements();
      var themeChanges = 0;

      final handledLight = enhancements.handleEvent(
        ColorSchemeEvent(TerminalThemeScheme.light),
        terminal: term,
        onResize: (_, _) {},
        onThemeChanged: () => themeChanges++,
        onPasteText: (_) {},
        onPasteImage: (_, _) {},
      );
      expect(handledLight, isTrue);
      expect(themeChanges, 1);
      expect(SurfacePalette.active.isLight, isTrue);
      expect(enhancements.capabilities.themeScheme, TerminalThemeScheme.light);

      final handledDark = enhancements.handleEvent(
        ColorSchemeEvent(TerminalThemeScheme.dark),
        terminal: term,
        onResize: (_, _) {},
        onThemeChanged: () => themeChanges++,
        onPasteText: (_) {},
        onPasteImage: (_, _) {},
      );
      expect(handledDark, isTrue);
      expect(themeChanges, 2);
      expect(SurfacePalette.active.isLight, isFalse);
      expect(enhancements.capabilities.themeScheme, TerminalThemeScheme.dark);
    });

    test(
      'PixelResizeEvent updates cell pixel metrics and invokes onResize',
      () {
        final term = _ScriptedTerminal();
        addTearDown(term.dispose);
        final enhancements = TerminalEnhancements();
        (int, int)? resized;

        final handled = enhancements.handleEvent(
          PixelResizeEvent(cols: 120, rows: 40, widthPx: 1200, heightPx: 880),
          terminal: term,
          onResize: (c, r) => resized = (c, r),
          onThemeChanged: () {},
          onPasteText: (_) {},
          onPasteImage: (_, _) {},
        );

        expect(handled, isTrue);
        expect(resized, (120, 40));
        expect(enhancements.capabilities.cellPixelWidth, 10);
        expect(enhancements.capabilities.cellPixelHeight, 22);
      },
    );

    test('Osc5522PasteEvent prefers image/png over text/plain and requests read with pw', () {
      final term = _ScriptedTerminal();
      addTearDown(term.dispose);
      final enhancements = TerminalEnhancements();

      final handledImg = enhancements.handleEvent(
        Osc5522PasteEvent(
          mimeTypes: const ['text/plain', 'image/jpeg', 'image/png'],
          password: 'secret',
        ),
        terminal: term,
        onResize: (_, _) {},
        onThemeChanged: () {},
        onPasteText: (_) {},
        onPasteImage: (_, _) {},
      );
      expect(handledImg, isTrue);
      expect(
        term.writes.single,
        '\x1b]5522;type=read:name=${base64Encode(utf8.encode('glue'))}'
        ':pw=${base64Encode(utf8.encode('secret'))};'
        '${base64Encode(utf8.encode('image/png'))}\x1b\\',
      );

      term.writes.clear();
      enhancements.handleEvent(
        Osc5522PasteEvent(
          mimeTypes: const ['text/html', 'text/plain'],
          password: 'pw2',
        ),
        terminal: term,
        onResize: (_, _) {},
        onThemeChanged: () {},
        onPasteText: (_) {},
        onPasteImage: (_, _) {},
      );
      expect(
        term.writes.single,
        contains(';${base64Encode(utf8.encode('text/plain'))}\x1b\\'),
      );
    });

    test('Osc5522DataEvent delivers ImagePart, text/plain, and ignores errors cleanly', () {
      final term = _ScriptedTerminal();
      addTearDown(term.dispose);
      final enhancements = TerminalEnhancements();
      final texts = <String>[];
      final images = <(ImagePart, String)>[];

      final png = _fakePng(64, 64);
      enhancements.handleEvent(
        Osc5522DataEvent(mimeType: 'image/png', bytes: png),
        terminal: term,
        onResize: (_, _) {},
        onThemeChanged: () {},
        onPasteText: texts.add,
        onPasteImage: (part, label) => images.add((part, label)),
      );
      expect(images, hasLength(1));
      expect(images.single.$1.mimeType, 'image/png');
      expect(images.single.$1.bytes, equals(png));
      expect(images.single.$2, 'clipboard.png');

      enhancements.handleEvent(
        Osc5522DataEvent(
          mimeType: 'text/plain;charset=utf-8',
          bytes: Uint8List.fromList(utf8.encode('hello paste')),
        ),
        terminal: term,
        onResize: (_, _) {},
        onThemeChanged: () {},
        onPasteText: texts.add,
        onPasteImage: (part, label) => images.add((part, label)),
      );
      expect(texts, ['hello paste']);

      final handledErr = enhancements.handleEvent(
        Osc5522DataEvent(
          mimeType: '',
          bytes: Uint8List(0),
          errorStatus: 'EPERM',
        ),
        terminal: term,
        onResize: (_, _) {},
        onThemeChanged: () {},
        onPasteText: texts.add,
        onPasteImage: (part, label) => images.add((part, label)),
      );
      expect(handledErr, isTrue);
      expect(texts, hasLength(1));
      expect(images, hasLength(1));

      // Unhandled regular key event returns false; ProtocolReplyEvent returns true.
      expect(
        enhancements.handleEvent(
          KittyKeyboardReply(1),
          terminal: term,
          onResize: (_, _) {},
          onThemeChanged: () {},
          onPasteText: (_) {},
          onPasteImage: (_, _) {},
        ),
        isTrue,
      );
      expect(
        enhancements.handleEvent(
          CharEvent('a'),
          terminal: term,
          onResize: (_, _) {},
          onThemeChanged: () {},
          onPasteText: (_) {},
          onPasteImage: (_, _) {},
        ),
        isFalse,
      );
    });
  });

  group('OSC 99 notifications & FocusEvent', () {
    test('unfocused approval notifies and dismiss emits p=close once', () {
      final term = _ScriptedTerminal();
      addTearDown(term.dispose);
      final enhancements = TerminalEnhancements()
        ..capabilities = const TerminalCapabilities(
          osc99Notifications: true,
          osc99Close: true,
        );

      // Focused: no notification emitted.
      enhancements.notifyApprovalNeeded(term, 'bash');
      expect(term.writes, isEmpty);

      // Lose focus -> approval notification fires with urgency=2.
      enhancements.handleEvent(
        FocusEvent(false),
        terminal: term,
        onResize: (_, _) {},
        onThemeChanged: () {},
        onPasteText: (_) {},
        onPasteImage: (_, _) {},
      );
      expect(enhancements.isFocused, isFalse);

      enhancements.notifyApprovalNeeded(term, 'bash');
      expect(term.writes, hasLength(1));
      expect(
        term.writes.single,
        contains('i=glue-approval:d=0:o=unfocused:u=2:a=focus:p=title;'),
      );
      expect(term.writes.single, contains('Glue · Approval required'));
      expect(term.writes.single, contains('p=body;bash'));

      // Dismiss emits p=close once; second dismiss is a no-op.
      term.writes.clear();
      enhancements.dismissApprovalNotification(term);
      expect(term.writes, ['\x1b]99;i=glue-approval:p=close;\x1b\\']);
      term.writes.clear();
      enhancements.dismissApprovalNotification(term);
      expect(term.writes, isEmpty);
    });

    test('turn-complete notifies only when unfocused and elapsed >= 3s', () {
      final term = _ScriptedTerminal();
      addTearDown(term.dispose);
      final enhancements = TerminalEnhancements()
        ..capabilities = const TerminalCapabilities(osc99Notifications: true)
        ..isFocused = false;

      // Short turn (< 3s) skipped.
      enhancements.notifyTurnComplete(
        term,
        elapsed: const Duration(milliseconds: 2900),
        preview: 'Quick reply',
      );
      expect(term.writes, isEmpty);

      // Long turn (>= 3s) while focused skipped.
      enhancements.isFocused = true;
      enhancements.notifyTurnComplete(
        term,
        elapsed: const Duration(seconds: 5),
        preview: 'Focused reply',
      );
      expect(term.writes, isEmpty);

      // Long turn while unfocused emits urgency=1 notification.
      enhancements.isFocused = false;
      enhancements.notifyTurnComplete(
        term,
        elapsed: const Duration(seconds: 4),
        preview: 'All tests passed!\nReady to ship.',
      );
      expect(term.writes, hasLength(1));
      expect(
        term.writes.single,
        contains('i=glue-turn:d=0:o=unfocused:u=1:a=focus:p=title;'),
      );
      expect(term.writes.single, contains('Glue · Turn complete'));
      expect(
        term.writes.single,
        contains('p=body;All tests passed! Ready to ship.'),
      );
    });
  });

  group('Inline Kitty graphics & clearGraphics', () {
    test(
      'registers PNG, flushes upload, and clearGraphics frees d=I + d=a',
      () {
        final term = _ScriptedTerminal();
        addTearDown(term.dispose);
        final enhancements = TerminalEnhancements()
          ..capabilities = const TerminalCapabilities(
            kittyGraphics: true,
            kittyPlaceholders: true,
            cellPixelWidth: 10,
            cellPixelHeight: 20,
          );

        final png = _fakePng(400, 200);
        final lines = enhancements.createInlineImageLines(
          png,
          mimeType: 'image/png',
          label: 'shot.png',
          maxCols: 44,
          maxRows: 10,
        );
        expect(lines, isNotEmpty);
        expect(lines.first, contains(KittyPlaceholderGraphics.placeholderChar));
        expect(visibleLength(lines.first), equals(3 + 40));

        enhancements.flushPendingGraphics(term);
        expect(term.writes, hasLength(1));
        expect(term.writes.single, contains('a=T,f=100,U=1,i=1,p=1'));

        // Flushing again emits nothing.
        term.writes.clear();
        enhancements.flushPendingGraphics(term);
        expect(term.writes, isEmpty);

        // clearGraphics emits per-image d=I before d=a.
        enhancements.clearGraphics(term);
        expect(term.writes, [
          '\x1b_Ga=d,d=I,i=1,q=2;\x1b\\',
          '\x1b_Ga=d,d=a,q=2;\x1b\\',
        ]);

        // Second clearGraphics is a no-op.
        term.writes.clear();
        enhancements.clearGraphics(term);
        expect(term.writes, isEmpty);
      },
    );

    test('plain terminal returns empty inline image lines without writes', () {
      final term = _ScriptedTerminal();
      addTearDown(term.dispose);
      final enhancements = TerminalEnhancements();

      final lines = enhancements.createInlineImageLines(
        _fakePng(200, 100),
        mimeType: 'image/png',
        label: 'shot.png',
        maxCols: 40,
        maxRows: 10,
      );
      expect(lines, isEmpty);
      enhancements.flushPendingGraphics(term);
      enhancements.clearGraphics(term);
      expect(term.writes, isEmpty);
    });

    test('pinned prompt thumbnails cache per ImagePart and clear without disturbing transcript images', () {
      final term = _ScriptedTerminal();
      addTearDown(term.dispose);
      final enhancements = TerminalEnhancements()
        ..capabilities = const TerminalCapabilities(
          kittyGraphics: true,
          kittyPlaceholders: true,
          cellPixelWidth: 10,
          cellPixelHeight: 20,
        );

      // Register an already-sent inline transcript image first.
      final sentLines = enhancements.createInlineImageLines(
        _fakePng(400, 200),
        mimeType: 'image/png',
        label: 'sent.png',
        maxCols: 40,
        maxRows: 10,
      );
      expect(sentLines, isNotEmpty);
      enhancements.flushPendingGraphics(term);
      term.writes.clear();
      expect(enhancements.imageStore.length, 1);

      // Pin a pasted PNG above the prompt — registers once and returns 2 rows.
      final part = ImagePart(bytes: _fakePng(800, 500), mimeType: 'image/png');
      final firstRows = enhancements.prepareFrame(
        term,
        isEditingPrompt: true,
        pendingImages: [(part: part, label: 'clipboard.png')],
        editorText: 'describe this',
        width: 96,
      );
      expect(firstRows, hasLength(2));
      expect(firstRows[0], contains(KittyPlaceholderGraphics.placeholderChar));
      expect(stripAnsi(firstRows[1]), contains('800×500'));
      expect(enhancements.imageStore.length, 2);
      expect(
        term.writes.where((w) => w.contains('a=T,f=100,U=1')),
        hasLength(1),
      );

      // Subsequent keystroke frame with same ImagePart emits ZERO re-uploads.
      term.writes.clear();
      final secondRows = enhancements.prepareFrame(
        term,
        isEditingPrompt: true,
        pendingImages: [(part: part, label: 'clipboard.png')],
        editorText: 'describe this screenshot',
        width: 96,
      );
      expect(secondRows, equals(firstRows));
      expect(term.writes, isEmpty);

      // Clearing pinned previews frees ONLY the temporary prompt thumbnail,
      // leaving the already-sent transcript image intact in imageStore.
      enhancements.clearPinnedPreviews(term);
      expect(enhancements.imageStore.length, 1);
      expect(term.writes, ['\x1b_Ga=d,d=i,i=2,q=2;\x1b\\']);
    });

    test('wide panoramic PNG pads thumbnail to 2 rows and releasePinnedPreview frees single item', () {
      final term = _ScriptedTerminal();
      addTearDown(term.dispose);
      final enhancements = TerminalEnhancements()
        ..capabilities = const TerminalCapabilities(
          kittyGraphics: true,
          kittyPlaceholders: true,
          cellPixelWidth: 10,
          cellPixelHeight: 20,
        );

      final wide = ImagePart(bytes: _fakePng(1200, 80), mimeType: 'image/png');
      final rows = enhancements.prepareFrame(
        term,
        isEditingPrompt: true,
        pendingImages: [(part: wide, label: 'banner.png')],
        width: 96,
      );
      expect(rows, hasLength(2));
      expect(rows[0], contains(KittyPlaceholderGraphics.placeholderChar));
      expect(stripAnsi(rows[1]), contains('1200×80'));

      term.writes.clear();
      enhancements.releasePinnedPreview(wide, term);
      expect(enhancements.imageStore.length, 0);
      expect(term.writes, ['\x1b_Ga=d,d=i,i=1,q=2;\x1b\\']);
    });

    test(
      'plain terminal builds 1-row chip strip with zero graphics writes',
      () {
        final term = _ScriptedTerminal();
        addTearDown(term.dispose);
        final enhancements = TerminalEnhancements();
        final part = ImagePart(
          bytes: _fakePng(640, 480),
          mimeType: 'image/png',
        );

        final rows = enhancements.prepareFrame(
          term,
          isEditingPrompt: true,
          pendingImages: [(part: part, label: 'clipboard.png')],
          width: 90,
        );
        expect(rows, hasLength(1));
        expect(stripAnsi(rows.single), contains('[1] clipboard.png'));
        expect(stripAnsi(rows.single), contains('640×480'));
        expect(term.writes, isEmpty);
      },
    );

    test('replayImageEntries re-renders persisted PNG sidecars as Kitty inline entries', () {
      final tmp = Directory.systemTemp.createTempSync('replay_img_entries_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final png = _fakePng(400, 200);
      final saved = SessionAttachmentStore.save(
        sessionDir: tmp.path,
        bytes: png,
        mimeType: 'image/png',
        name: 'resumed.png',
      )!;

      final enhancements = TerminalEnhancements()
        ..capabilities = const TerminalCapabilities(
          kittyGraphics: true,
          kittyPlaceholders: true,
          cellPixelWidth: 10,
          cellPixelHeight: 20,
        );

      final entries = enhancements.replayImageEntries(tmp.path, [
        saved,
      ], outputWidth: 80);
      expect(entries, hasLength(1));
      expect(entries.single.text, 'resumed.png');
      expect(entries.single.preRenderedLines, isNotEmpty);
      expect(
        entries.single.preRenderedLines!.first,
        contains(KittyPlaceholderGraphics.placeholderChar),
      );
    });
  });

  group('DECSCUSR cursor & OSC 22 pointer deduplication', () {
    test('deduplicates cursor and pointer shape writes', () {
      final term = _ScriptedTerminal();
      addTearDown(term.dispose);
      final enhancements = TerminalEnhancements()
        ..capabilities = const TerminalCapabilities(
          decscusr: true,
          pointerShapes: true,
        );

      enhancements.syncCursorShape(term, isEditingPrompt: true);
      enhancements.syncCursorShape(term, isEditingPrompt: true);
      enhancements.syncCursorShape(term, isEditingPrompt: false);
      enhancements.syncCursorShape(term, isEditingPrompt: false);
      expect(term.writes, ['\x1b[6 q', '\x1b[2 q']);

      term.writes.clear();
      // Default '' initially -> no redundant write on neutral hover.
      enhancements.syncPointerShape(term, '');
      expect(term.writes, isEmpty);

      enhancements.updatePointerForMouse(
        term,
        y: 10,
        hasActiveOverlay: false,
        inputTop: 20,
        inputBottom: 22,
        rowHasLink: true,
      );
      enhancements.updatePointerForMouse(
        term,
        y: 10,
        hasActiveOverlay: false,
        inputTop: 20,
        inputBottom: 22,
        rowHasLink: true,
      );
      enhancements.updatePointerForMouse(
        term,
        y: 21,
        hasActiveOverlay: false,
        inputTop: 20,
        inputBottom: 22,
        rowHasLink: false,
      );
      enhancements.updatePointerForMouse(
        term,
        y: 5,
        hasActiveOverlay: false,
        inputTop: 20,
        inputBottom: 22,
        rowHasLink: false,
      );

      expect(term.writes, [
        '\x1b]22;pointer\x1b\\',
        '\x1b]22;text\x1b\\',
        '\x1b]22;\x1b\\',
      ]);
    });

    test('skips DECSCUSR and OSC 22 when unsupported', () {
      final term = _ScriptedTerminal();
      addTearDown(term.dispose);
      final enhancements = TerminalEnhancements()
        ..capabilities = const TerminalCapabilities();

      enhancements.syncCursorShape(term, isEditingPrompt: true);
      enhancements.syncPointerShape(term, 'pointer');
      expect(term.writes, isEmpty);
    });
  });

  group('offerDownload', () {
    test(
      'writes OSC 1337 download when supported and returns false otherwise',
      () {
        final term = _ScriptedTerminal();
        addTearDown(term.dispose);
        final bytes = utf8.encode('<html>hi</html>');

        final unsupported = TerminalEnhancements();
        expect(
          unsupported.offerDownload(term, filename: 'chat.html', bytes: bytes),
          isFalse,
        );
        expect(term.writes, isEmpty);

        final supported = TerminalEnhancements()
          ..capabilities = const TerminalCapabilities(iterm2Downloads: true);
        expect(
          supported.offerDownload(term, filename: 'chat.html', bytes: bytes),
          isTrue,
        );
        expect(term.writes, hasLength(1));
        expect(term.writes.single, startsWith('\x1b]1337;File=name='));
        expect(term.writes.single, contains(';inline=0:'));
      },
    );
  });
}
