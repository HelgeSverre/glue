import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:glue/src/terminal/capabilities.dart';
import 'package:glue/src/terminal/osc_helpers.dart';
import 'package:glue/src/terminal/styled.dart';
import 'package:glue/src/terminal/terminal.dart';
import 'package:test/test.dart';

/// Test terminal that captures written sequences and optionally replies to
/// capability probes with scripted chunks.
class _ScriptedTerminal extends Terminal {
  final List<String> writes = [];
  final void Function(_ScriptedTerminal term, String written)? onWrite;

  _ScriptedTerminal({this.onWrite});

  @override
  void writeRaw(String s) {
    writes.add(s);
    onWrite?.call(this, s);
  }
}

/// Complete Helge Terminal reply transcript covering all 9 queries + DA1 fence.
final _helgeReplyTranscript = [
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

void main() {
  group('TerminalCapabilityProbe & Helge Terminal transcript', () {
    test('buildProbeSequence includes every query fenced by DA1', () {
      final probe = TerminalCapabilityProbe.buildProbeSequence();
      expect(probe, contains('\x1b[>q'));
      expect(probe, contains('\x1b_Gi=31,s=1,v=1,a=q,t=d,f=24;AAAA\x1b\\'));
      expect(probe, contains('\x1b[?u'));
      expect(probe, contains('\x1b[?2026\$p'));
      expect(probe, contains('\x1b[?2048\$p'));
      expect(probe, contains('\x1b[?2031\$p'));
      expect(probe, contains('\x1b[?5522\$p'));
      expect(probe, contains('\x1b[?996n'));
      expect(probe, contains('\x1b]99;p=?;\x1b\\'));
      expect(probe, contains('\x1b]22;?pointer,text,default\x1b\\'));
      expect(probe, contains('\x1b]7771;?;61563;57504;61787\x1b\\'));
      expect(probe, contains('\x1bP+q536d756c78;536574756c63\x1b\\'));
      expect(probe, endsWith('\x1b[c'));
    });

    test(
      'full Helge Terminal transcript resolves every capability flag',
      () async {
        final term = _ScriptedTerminal(
          onWrite: (t, s) {
            if (s.endsWith('\x1b[c')) {
              // Deliver transcript in uneven chunks to exercise framing too.
              final bytes = utf8.encode(_helgeReplyTranscript);
              for (var i = 0; i < bytes.length; i += 13) {
                final end = (i + 13 < bytes.length) ? i + 13 : bytes.length;
                t.feedInputBytes(bytes.sublist(i, end));
              }
            }
          },
        );
        addTearDown(term.dispose);

        final caps = await term.probeCapabilities(
          timeout: const Duration(milliseconds: 200),
          environment: const {},
        );

        expect(caps.probed, isTrue);
        expect(caps.terminalName, 'HelgeTerminal');
        expect(caps.terminalVersion, '0.8.0');
        expect(caps.isHelgeTerminal, isTrue);
        expect(caps.trueColor, isTrue);
        expect(caps.kittyGraphics, isTrue);
        expect(caps.kittyPlaceholders, isTrue);
        expect(caps.bestGraphics, TerminalGraphicsProtocol.kittyPlaceholders);
        expect(caps.sixel, isTrue);
        expect(caps.kittyKeyboard, isTrue);
        expect(caps.syncOutput, isTrue);
        expect(caps.inBandResize, isTrue);
        expect(caps.colorSchemeReporting, isTrue);
        expect(caps.kittyPasteEvents, isTrue);
        expect(caps.osc99Notifications, isTrue);
        expect(caps.osc52Clipboard, isTrue);
        expect(caps.osc8Hyperlinks, isTrue);
        expect(caps.pointerShapes, isTrue);
        expect(caps.styledUnderlines, isTrue);
        expect(caps.textSizing, isTrue);
        expect(caps.iterm2Downloads, isTrue);
        expect(caps.iterm2Images, isTrue);
        expect(caps.themeScheme, TerminalThemeScheme.dark);
        expect(caps.hasGlyph(0xF07B), isTrue);
        expect(caps.hasGlyph(0xE0A0, fallback: true), isFalse);
        expect(caps.hasGlyph(0xF15B), isTrue);
        expect(caps.hasGlyph(0x1234, fallback: true), isTrue);
        expect(caps.hasGlyph(0x1234), isFalse);
        expect(caps.toSummary(), contains('HelgeTerminal 0.8.0'));
        expect(caps.toSummary(), contains('graphics=kittyPlaceholders'));
        expect(caps.toSummary(), contains('scheme=dark'));
      },
    );

    test('DECRQM unsupported (0/4) and XTGETTCAP 0+r disable flags', () async {
      final term = _ScriptedTerminal(
        onWrite: (t, s) {
          if (s.endsWith('\x1b[c')) {
            t.feedInput(
              '\x1bP>|XTerm(388)\x1b\\'
              '\x1b[?2026;0\$y'
              '\x1b[?2048;4\$y'
              '\x1b[?2031;0\$y'
              '\x1b[?5522;4\$y'
              '\x1b]22;0,0,0\x1b\\'
              '\x1bP0+r\x1b\\'
              '\x1b[?62;22c',
            );
          }
        },
      );
      addTearDown(term.dispose);

      final caps = await term.probeCapabilities(
        timeout: const Duration(milliseconds: 200),
        environment: const {'TERM': 'xterm-256color'},
      );

      expect(caps.probed, isTrue);
      expect(caps.terminalName, 'XTerm');
      expect(caps.terminalVersion, '388');
      expect(caps.isHelgeTerminal, isFalse);
      expect(caps.kittyGraphics, isFalse);
      expect(caps.kittyPlaceholders, isFalse);
      expect(caps.sixel, isFalse);
      expect(caps.bestGraphics, TerminalGraphicsProtocol.none);
      expect(caps.kittyKeyboard, isFalse);
      expect(caps.syncOutput, isFalse);
      expect(caps.inBandResize, isFalse);
      expect(caps.colorSchemeReporting, isFalse);
      expect(caps.kittyPasteEvents, isFalse);
      expect(caps.osc99Notifications, isFalse);
      expect(caps.osc52Clipboard, isFalse);
      expect(caps.pointerShapes, isFalse);
      expect(caps.styledUnderlines, isFalse);
      expect(caps.textSizing, isFalse);
      expect(caps.iterm2Downloads, isFalse);
    });
  });

  group('Dumb terminal, timeout fallback & environment heuristics', () {
    test(
      'dumb terminal returns empty capabilities without writing probes',
      () async {
        final term = _ScriptedTerminal();
        addTearDown(term.dispose);

        final caps = await term.probeCapabilities(
          timeout: const Duration(milliseconds: 20),
          environment: const {'TERM': 'dumb', 'COLORTERM': 'truecolor'},
        );

        expect(term.writes, isEmpty);
        expect(caps.probed, isFalse);
        expect(caps.trueColor, isFalse);
        expect(caps.osc8Hyperlinks, isFalse);
        expect(caps.bestGraphics, TerminalGraphicsProtocol.none);
      },
    );

    test(
      'times out cleanly and returns environment baseline when silent',
      () async {
        final term = _ScriptedTerminal();
        addTearDown(term.dispose);

        final caps = await term.probeCapabilities(
          timeout: const Duration(milliseconds: 25),
          environment: const {
            'TERM': 'xterm-256color',
            'COLORTERM': 'truecolor',
            'TERM_PROGRAM': 'HelgeTerminal',
            'TERM_PROGRAM_VERSION': '0.8.0',
          },
        );

        expect(term.writes, hasLength(1));
        expect(caps.probed, isFalse);
        expect(caps.isHelgeTerminal, isTrue);
        expect(caps.trueColor, isTrue);
        expect(caps.kittyPlaceholders, isTrue);
        expect(caps.textSizing, isTrue);
        expect(caps.iterm2Downloads, isTrue);
        expect(caps.iterm2Images, isTrue);
        expect(caps.syncOutput, isTrue);
        // Active input protocols stay off when unprobed.
        expect(caps.kittyKeyboard, isFalse);
        expect(caps.inBandResize, isFalse);
        expect(caps.kittyPasteEvents, isFalse);
        expect(caps.osc99Notifications, isFalse);
      },
    );

    test(
      'environment heuristics cover Kitty versions, WezTerm, iTerm2, tmux',
      () {
        final kittyOld = TerminalCapabilities.fromEnvironment(const {
          'TERM': 'xterm-kitty',
          'TERM_PROGRAM': 'kitty',
          'TERM_PROGRAM_VERSION': '0.39.1',
        });
        expect(kittyOld.isKitty, isTrue);
        expect(kittyOld.kittyPlaceholders, isTrue);
        expect(kittyOld.textSizing, isFalse);
        expect(kittyOld.iterm2Downloads, isFalse);

        final kittyNew = TerminalCapabilities.fromEnvironment(const {
          'TERM': 'xterm-kitty',
          'TERM_PROGRAM': 'kitty',
          'TERM_PROGRAM_VERSION': '0.40.2',
        });
        expect(kittyNew.textSizing, isTrue);

        final iterm = TerminalCapabilities.fromEnvironment(const {
          'TERM': 'xterm-256color',
          'TERM_PROGRAM': 'iTerm.app',
        });
        expect(iterm.isIterm2, isTrue);
        expect(iterm.bestGraphics, TerminalGraphicsProtocol.iterm2);
        expect(iterm.iterm2Downloads, isTrue);
        expect(iterm.kittyPlaceholders, isFalse);

        final tmux = TerminalCapabilities.fromEnvironment(const {
          'TERM': 'tmux-256color',
          'TMUX': '/tmp/tmux-1000/default,123,0',
          'TERM_PROGRAM': 'HelgeTerminal',
        });
        expect(tmux.kittyGraphics, isFalse);
        expect(tmux.textSizing, isFalse);
        expect(tmux.iterm2Downloads, isFalse);
        expect(tmux.bestGraphics, TerminalGraphicsProtocol.none);

        final apple = TerminalCapabilities.fromEnvironment(const {
          'TERM': 'xterm-256color',
          'TERM_PROGRAM': 'Apple_Terminal',
        });
        expect(apple.osc8Hyperlinks, isFalse);
        expect(apple.trueColor, isFalse);
      },
    );

    test('bestGraphics priority order and copyWith', () {
      const base = TerminalCapabilities();
      expect(base.bestGraphics, TerminalGraphicsProtocol.none);
      expect(
        base.copyWith(sixel: true).bestGraphics,
        TerminalGraphicsProtocol.sixel,
      );
      expect(
        base.copyWith(sixel: true, iterm2Images: true).bestGraphics,
        TerminalGraphicsProtocol.iterm2,
      );
      expect(
        base
            .copyWith(sixel: true, iterm2Images: true, kittyGraphics: true)
            .bestGraphics,
        TerminalGraphicsProtocol.kittyDirect,
      );
      final full = base.copyWith(
        kittyGraphics: true,
        kittyPlaceholders: true,
        cellPixelWidth: 10,
        cellPixelHeight: 20,
      );
      expect(full.bestGraphics, TerminalGraphicsProtocol.kittyPlaceholders);
      expect(full.cellPixelWidth, 10);
      expect(full.cellPixelHeight, 20);
      expect(full.toSummary(), contains('cell=10x20'));
    });
  });

  group('OSC 5522 paste & chunked binary reassembly', () {
    test(
      'reassembles paste announcement with MIME list and password',
      () async {
        final term = _ScriptedTerminal();
        final events = <TerminalEvent>[];
        final sub = term.events.listen(events.add);
        addTearDown(() async {
          await sub.cancel();
          term.dispose();
        });

        final pwB64 = base64Encode(utf8.encode('pw-token-123'));
        final mimesB64 = base64Encode(utf8.encode('image/png text/plain'));

        term.feedInput('\x1b]5522;type=read:status=OK:pw=$pwB64\x1b\\');
        term.feedInput(
          '\x1b]5522;type=read:status=DATA:mime=Lg==:pw=$pwB64;$mimesB64\x1b\\',
        );
        term.feedInput('\x1b]5522;type=read:status=DONE:pw=$pwB64\x1b\\');
        await Future<void>.delayed(Duration.zero);

        expect(events, hasLength(1));
        final paste = events.single as Osc5522PasteEvent;
        expect(paste.mimeTypes, ['image/png', 'text/plain']);
        expect(paste.password, 'pw-token-123');
      },
    );

    test('requestOsc5522Read encodes client name, password, and MIME type', () {
      final term = _ScriptedTerminal();
      addTearDown(term.dispose);

      term.requestOsc5522Read(mimeType: 'image/png', password: 'secret');
      expect(
        term.writes.single,
        '\x1b]5522;type=read:name=Z2x1ZQ==:pw=c2VjcmV0;aW1hZ2UvcG5n\x1b\\',
      );
    });

    test('reassembles multi-chunk binary PNG DATA payload', () async {
      final term = _ScriptedTerminal();
      final events = <TerminalEvent>[];
      final sub = term.events.listen(events.add);
      addTearDown(() async {
        await sub.cancel();
        term.dispose();
      });

      final pngBytes = Uint8List.fromList([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // PNG signature
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, // IHDR chunk
        0xFF, 0xFE, 0x01, 0x02, 0x03, 0x04,
      ]);
      final chunk1 = base64Encode(pngBytes.sublist(0, 10));
      final chunk2 = base64Encode(pngBytes.sublist(10));
      final mimeB64 = base64Encode(utf8.encode('image/png'));
      final pwB64 = base64Encode(utf8.encode('secret'));

      term.feedInput(
        '\x1b]5522;type=read:status=OK:pw=$pwB64\x1b\\'
        '\x1b]5522;type=read:status=DATA:mime=$mimeB64:pw=$pwB64;$chunk1\x1b\\'
        '\x1b]5522;type=read:status=DATA:mime=$mimeB64:pw=$pwB64;$chunk2\x1b\\'
        '\x1b]5522;type=read:status=DONE:pw=$pwB64\x1b\\',
      );
      await Future<void>.delayed(Duration.zero);

      expect(events, hasLength(1));
      final data = events.single as Osc5522DataEvent;
      expect(data.isError, isFalse);
      expect(data.mimeType, 'image/png');
      expect(data.password, 'secret');
      expect(data.bytes, equals(pngBytes));
    });

    test('surfaces OSC 5522 errors and enforces 2 MiB safety cap', () async {
      final term = _ScriptedTerminal();
      final events = <TerminalEvent>[];
      final sub = term.events.listen(events.add);
      addTearDown(() async {
        await sub.cancel();
        term.dispose();
      });

      term.feedInput('\x1b]5522;type=read:status=EPERM\x1b\\');

      // Exceed 2 MiB across three 1 MiB chunks.
      final oneMibB64 = base64Encode(Uint8List(1024 * 1024));
      final mimeB64 = base64Encode(utf8.encode('image/png'));
      term.feedInput('\x1b]5522;type=read:status=OK\x1b\\');
      term.feedInput(
        '\x1b]5522;type=read:status=DATA:mime=$mimeB64;$oneMibB64\x1b\\',
      );
      term.feedInput(
        '\x1b]5522;type=read:status=DATA:mime=$mimeB64;$oneMibB64\x1b\\',
      );
      term.feedInput(
        '\x1b]5522;type=read:status=DATA:mime=$mimeB64;AAAA\x1b\\',
      );
      term.feedInput('\x1b]5522;type=read:status=DONE\x1b\\');
      await Future<void>.delayed(Duration.zero);

      expect(events, hasLength(2));
      final denied = events[0] as Osc5522DataEvent;
      expect(denied.isError, isTrue);
      expect(denied.errorStatus, 'EPERM');

      final tooBig = events[1] as Osc5522DataEvent;
      expect(tooBig.isError, isTrue);
      expect(tooBig.errorStatus, 'EFBIG');
      expect(tooBig.bytes, isEmpty);
    });
  });

  group('Extended terminal events, chunk splitting & progressive modes', () {
    test('parses FocusEvent, PixelResizeEvent, and ColorSchemeEvent', () async {
      final term = _ScriptedTerminal();
      final events = <TerminalEvent>[];
      final sub = term.events.listen(events.add);
      addTearDown(() async {
        await sub.cancel();
        term.dispose();
      });

      term.feedInput(
        '\x1b[I'
        '\x1b[O'
        '\x1b[48;40;120;800;1200t'
        '\x1b[?997;1n'
        '\x1b[?997;2n',
      );
      await Future<void>.delayed(Duration.zero);

      expect(events, hasLength(5));
      expect((events[0] as FocusEvent).focused, isTrue);
      expect((events[1] as FocusEvent).focused, isFalse);

      final resize = events[2] as PixelResizeEvent;
      expect(resize.rows, 40);
      expect(resize.cols, 120);
      expect(resize.heightPx, 800);
      expect(resize.widthPx, 1200);
      expect(resize.cellPixelWidth, 10);
      expect(resize.cellPixelHeight, 20);

      expect((events[3] as ColorSchemeEvent).scheme, TerminalThemeScheme.dark);
      expect((events[4] as ColorSchemeEvent).scheme, TerminalThemeScheme.light);
    });

    test(
      'buffers incomplete OSC, DCS, APC, and DECRQM across chunks',
      () async {
        final term = _ScriptedTerminal();
        final events = <TerminalEvent>[];
        final sub = term.events.listen(events.add);
        addTearDown(() async {
          await sub.cancel();
          term.dispose();
        });

        // Split right inside ST (`\x1b` | `\`), BEL-terminated OSC, DCS, APC, DECRQM.
        term.feedInput('\x1b]99;p=?;a=foc');
        term.feedInput('us\x1b');
        term.feedInput('\\');
        term.feedInput('\x1b]22;1,0');
        term.feedInput(',1\x07');
        term.feedInput('\x1bP');
        term.feedInput('>|kitty(0.41.0)\x1b');
        term.feedInput('\\');
        term.feedInput('\x1b_Gi=31;');
        term.feedInput('OK\x1b\\');
        term.feedInput('\x1b[?2026;1\$');
        term.feedInput('y');
        // Followed immediately by ordinary typing, mouse, and bracketed paste.
        term.feedInput('a\x1b[<0;5;7M\x1b[200~hello\x1b[201~\x1b[99;6u');
        await Future<void>.delayed(Duration.zero);

        expect(events, hasLength(9));
        expect((events[0] as Osc99Reply).capabilities['a'], ['focus']);
        expect((events[1] as Osc22Reply).supported, [true, false, true]);
        final ver = events[2] as XtVersionReply;
        expect(ver.name, 'kitty');
        expect(ver.version, '0.41.0');
        expect((events[3] as KittyGraphicsReply).ok, isTrue);
        final decrqm = events[4] as DecrqmReply;
        expect(decrqm.mode, 2026);
        expect(decrqm.isSupported, isTrue);
        expect(decrqm.isEnabled, isTrue);
        expect((events[5] as CharEvent).char, 'a');
        final mouse = events[6] as MouseEvent;
        expect(mouse.x, 5);
        expect(mouse.y, 7);
        expect((events[7] as PasteEvent).content, 'hello');
        expect((events[8] as KeyEvent).key, Key.ctrlShiftC);
      },
    );

    test('standalone Escape still emits after 50ms timeout', () async {
      final term = _ScriptedTerminal();
      final events = <TerminalEvent>[];
      final sub = term.events.listen(events.add);
      addTearDown(() async {
        await sub.cancel();
        term.dispose();
      });

      term.feedInputBytes([0x1b]);
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(events, hasLength(1));
      expect((events.single as KeyEvent).key, Key.escape);
    });

    test(
      'progressive mode toggles are idempotent and restored in LIFO order',
      () {
        final term = _ScriptedTerminal();
        addTearDown(term.dispose);

        term.enableKittyKeyboard();
        term.enableKittyKeyboard(); // duplicate ignored
        term.enableFocusReporting();
        term.enableInBandResize();
        term.enableColorSchemeReporting();
        term.enableKittyPasteEvents();
        term.setCursorShape(CursorShape.steadyBar);
        term.setPointerShape('pointer');

        expect(term.writes, [
          '\x1b[>1u',
          '\x1b[?1004h',
          '\x1b[?2048h',
          '\x1b[?2031h',
          '\x1b[?5522h',
          '\x1b[6 q',
          '\x1b]22;pointer\x1b\\',
        ]);

        term.writes.clear();
        term.restoreProgressiveModes();
        expect(term.writes, [
          '\x1b[?5522l',
          '\x1b[?2031l',
          '\x1b[?2048l',
          '\x1b[?1004l',
          '\x1b[<u',
          '\x1b[0 q',
          '\x1b]22;\x1b\\',
        ]);

        // Second restore is a no-op.
        term.writes.clear();
        term.restoreProgressiveModes();
        expect(term.writes, isEmpty);
      },
    );
  });

  group('OSC helper encoders', () {
    test(
      'Osc99Notifier builds title+body, title-only, dismiss & sanitizes',
      () {
        final twoChunk = Osc99Notifier.notify(
          title: 'Build done',
          body: 'All tests passed',
          id: 'turn-1',
          urgency: 2,
        );
        expect(
          twoChunk,
          [
            '\x1b]99;i=turn-1:d=0:o=unfocused:u=2:a=focus:p=title;Build done\x1b\\',
            '\x1b]99;i=turn-1:d=1:p=body;All tests passed\x1b\\',
          ].join(),
        );

        final titleOnly = Osc99Notifier.notify(
          title: 'Ping',
          urgency: 9, // clamped to 2
          occasion: 'bogus', // fallback to unfocused
          focus: false,
        );
        expect(
          titleOnly,
          '\x1b]99;d=1:o=unfocused:u=2:a=-focus:p=title;Ping\x1b\\',
        );

        final sanitized = Osc99Notifier.notify(
          title: 'Hi\x1b[31m;\x07\nthere\r!',
          body: 'a;b\x1b\\c',
          id: 'id\x1b;bad_1',
        );
        expect(sanitized, isNot(contains('\x07')));
        expect(sanitized, isNot(contains('\n')));
        expect(sanitized, isNot(contains('\r')));
        expect(sanitized, contains('i=idbad_1:'));
        expect(sanitized, contains(';Hi[31m there !\x1b\\'));
        expect(sanitized, contains(';ab\\c\x1b\\'));

        expect(
          Osc99Notifier.dismiss('turn-1'),
          '\x1b]99;i=turn-1:p=close;\x1b\\',
        );
        expect(Osc99Notifier.dismiss('0'), isEmpty);
        expect(Osc99Notifier.notify(title: '\x1b\x07;'), isEmpty);
      },
    );

    test(
      'Osc66TextSizing encodes scale, halfSize, fixedWidth & guards disabled',
      () {
        expect(Osc66TextSizing.scale('Hello', enabled: false), 'Hello');
        expect(Osc66TextSizing.halfSize('Note', enabled: false), 'Note');
        expect(Osc66TextSizing.fixedWidth('→', enabled: false), '→');

        expect(
          Osc66TextSizing.scale('Hi', scale: 2, enabled: true),
          '\x1b]66;s=2;Hi\x1b\\',
        );
        expect(
          Osc66TextSizing.scale('Big', scale: 99, enabled: true),
          '\x1b]66;s=7;Big\x1b\\',
        );
        expect(
          Osc66TextSizing.scale('Normal', scale: 1, enabled: true),
          'Normal',
        );
        expect(
          Osc66TextSizing.halfSize('sub', enabled: true),
          '\x1b]66;n=1:d=2;sub\x1b\\',
        );
        expect(
          Osc66TextSizing.fixedWidth('🐈', width: 2, enabled: true),
          '\x1b]66;w=2;🐈\x1b\\',
        );
        expect(
          Osc66TextSizing.fixedWidth('x\x1b\x07', width: 9, enabled: true),
          '\x1b]66;w=7;x\x1b\\',
        );
      },
    );

    test(
      'Osc1337Download encodes file download, sanitizes name & enforces cap',
      () {
        final bytes = utf8.encode('hello world');
        final seq = Osc1337Download.buildFileDownload(
          filename: '../../dir/report:final\x1b\u202e.txt',
          bytes: bytes,
        );
        expect(seq, isNotNull);
        final expectedName = base64Encode(utf8.encode('report_final.txt'));
        final expectedPayload = base64Encode(bytes);
        expect(
          seq,
          '\x1b]1337;File=name=$expectedName;size=${bytes.length};'
          'inline=0:$expectedPayload\x1b\\',
        );

        expect(Osc1337Download.sanitizeFilename('..'), 'download');
        expect(Osc1337Download.sanitizeFilename('\x00\x07'), 'download');

        // Exceeding 32 MiB returns null.
        final oversized = Uint8List(Osc1337Download.maxBytes + 1);
        expect(
          Osc1337Download.buildFileDownload(
            filename: 'huge.bin',
            bytes: oversized,
          ),
          isNull,
        );
      },
    );
  });

  group('Styled underline extensions', () {
    test('curly, dotted, dashed underlines and RGB underline color', () {
      expect('err'.styled.curlyUnderline.toString(), '\x1b[4:3merr\x1b[4:0m');
      expect(
        'warn'.styled.dottedUnderline.toString(),
        '\x1b[4:4mwarn\x1b[4:0m',
      );
      expect(
        'hint'.styled.dashedUnderline.toString(),
        '\x1b[4:5mhint\x1b[4:0m',
      );
      expect(
        'err'.styled.curlyUnderline.underlineRgb(255, 80, 90).toString(),
        '\x1b[4:3m\x1b[58:2::255:80:90merr\x1b[59m\x1b[4:0m',
      );
    });
  });
}
