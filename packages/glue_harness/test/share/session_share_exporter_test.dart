import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:test/test.dart';

void main() {
  group('SessionShareExporter', () {
    late Directory tempDir;
    late String sessionDir;
    late SessionStore store;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync(
        'session_share_exporter_test_',
      );
      sessionDir = '${tempDir.path}/session-1';
      store = SessionStore(
        sessionDir: sessionDir,
        meta: SessionMeta(
          id: const SessionId('session-1'),
          cwd: '/tmp/project',
          modelRef: 'anthropic/claude-sonnet-4.6',
          startTime: DateTime.parse('2026-04-22T04:00:00Z'),
          title: 'Glue',
        ),
      );
    });

    tearDown(() {
      tempDir.deleteSync(recursive: true);
    });

    test('writes only html by default for a session', () async {
      final exporter = SessionShareExporter();
      store.logEvent('user_message', {'text': 'hello'});
      store.logEvent('assistant_message', {'text': 'hi'});

      final result = await exporter.export(
        store: store,
        outputDir: tempDir.path,
        exportedAt: DateTime.parse('2026-04-22T04:20:00Z'),
      );

      expect(result.htmlPath, isNotNull);
      expect(result.markdownPath, isNull);
      expect(File(result.htmlPath!).existsSync(), isTrue);
      expect(
        File(result.htmlPath!).readAsStringSync(),
        contains('<!DOCTYPE html>'),
      );
      expect(result.htmlPath, endsWith('glue-session-session-1.html'));
    });

    test('writes only requested markdown format', () async {
      final exporter = SessionShareExporter();
      store.logEvent('user_message', {'text': 'hello'});

      final result = await exporter.export(
        store: store,
        outputDir: tempDir.path,
        format: ShareFormat.markdown,
      );

      expect(result.markdownPath, isNotNull);
      expect(result.htmlPath, isNull);
      expect(File(result.markdownPath!).existsSync(), isTrue);
    });

    test('writes only requested html format', () async {
      final exporter = SessionShareExporter();
      store.logEvent('user_message', {'text': 'hello'});

      final result = await exporter.export(
        store: store,
        outputDir: tempDir.path,
        format: ShareFormat.html,
      );

      expect(result.htmlPath, isNotNull);
      expect(result.markdownPath, isNull);
      expect(File(result.htmlPath!).existsSync(), isTrue);
    });

    test('fails when there is no conversation data', () async {
      final exporter = SessionShareExporter();

      expect(
        () => exporter.export(store: store, outputDir: tempDir.path),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'Current session has no conversation data.',
          ),
        ),
      );
    });

    test('inlines persisted user images as base64 data URIs in HTML and notes them in Markdown', () async {
      final png = BytesBuilder()
        ..add(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        ..add(const [0x00, 0x00, 0x00, 0x0D])
        ..add(const [0x49, 0x48, 0x44, 0x52])
        ..add(const [0x00, 0x00, 0x03, 0x20, 0x00, 0x00, 0x01, 0xF4])
        ..add(const [8, 6, 0, 0, 0, 0, 0, 0, 0]);
      final pngBytes = png.toBytes();
      final saved = store.saveImageAttachment(
        bytes: pngBytes,
        mimeType: 'image/png',
        name: 'clipboard.png',
      )!;
      store.logEvent('user_message', {
        'text': 'what is shown here?',
        'images': [
          saved.toJson(),
          {'name': 'missing.png', 'mime_type': 'image/png', 'bytes': 2048},
        ],
      });
      store.logEvent('assistant_message', {'text': 'Looks like Glue.'});

      final exporter = SessionShareExporter();
      final htmlRes = await exporter.export(
        store: store,
        outputDir: tempDir.path,
        format: ShareFormat.html,
      );
      final html = File(htmlRes.htmlPath!).readAsStringSync();
      expect(html, contains('data:image/png;base64,${base64Encode(pngBytes)}'));
      expect(html, contains('class="share-image-card"'));
      expect(html, contains('clipboard.png'));
      expect(html, contains('800×500'));
      // Missing blob degrades to metadata chip instead of broken <img>.
      expect(html, contains('class="share-image-chip"'));
      expect(html, contains('missing.png'));

      final mdRes = await exporter.export(
        store: store,
        outputDir: tempDir.path,
        format: ShareFormat.markdown,
      );
      final md = File(mdRes.markdownPath!).readAsStringSync();
      expect(md, contains('> Attached image: `clipboard.png`'));
      expect(md, contains('800×500'));
      expect(md, isNot(contains('data:image/png;base64,')));
    });
  });
}
