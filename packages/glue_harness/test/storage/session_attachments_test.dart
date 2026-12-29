import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:glue_harness/glue_harness.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

class _NoopLlm implements LlmClient {
  @override
  Stream<LlmChunk> stream(List<Message> messages, {List<Tool>? tools}) async* {}
}

Uint8List _fakePng(int width, int height, {List<int> tail = const []}) {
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
    ..add(const [0, 0, 0, 0])
    ..add(tail);
  return out.toBytes();
}

void main() {
  group('SessionAttachmentStore', () {
    late Directory tempDir;
    late String sessionDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('session_attachments_');
      sessionDir = p.join(tempDir.path, 'session-a');
      Directory(sessionDir).createSync(recursive: true);
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test('saves PNG sidecar by sha256, sniffs dimensions, deduplicates, and builds data URI', () {
      final png = _fakePng(640, 480);

      final first = SessionAttachmentStore.save(
        sessionDir: sessionDir,
        bytes: png,
        mimeType: 'image/png',
        name: 'clipboard.png',
      );
      expect(first, isNotNull);
      expect(first!.name, 'clipboard.png');
      expect(first.mimeType, 'image/png');
      expect(first.bytes, png.length);
      expect(first.width, 640);
      expect(first.height, 480);
      expect(first.id, hasLength(64));
      expect(first.path, 'attachments/${first.id}.png');
      expect(first.filename, '${first.id}.png');

      final onDisk = File(p.join(sessionDir, first.path));
      expect(onDisk.existsSync(), isTrue);
      expect(onDisk.readAsBytesSync(), png);

      // Saving identical bytes reuses the exact same blob path without duplicating.
      final second = SessionAttachmentStore.save(
        sessionDir: sessionDir,
        bytes: png,
        mimeType: 'image/png',
        name: 'duplicate.png',
      );
      expect(second!.path, first.path);
      expect(
        Directory(p.join(sessionDir, 'attachments')).listSync(),
        hasLength(1),
      );

      final dataUri = SessionAttachmentStore.toDataUri(
        sessionDir: sessionDir,
        attachment: first,
      );
      expect(dataUri, 'data:image/png;base64,${base64Encode(png)}');
    });

    test(
      'rejects disallowed MIME types, empty payloads, and path traversal',
      () {
        final svg = utf8.encode(
          '<svg xmlns="http://www.w3.org/2000/svg"></svg>',
        );
        expect(
          SessionAttachmentStore.save(
            sessionDir: sessionDir,
            bytes: svg,
            mimeType: 'image/svg+xml',
            name: 'xss.svg',
          ),
          isNull,
        );
        expect(
          SessionAttachmentStore.save(
            sessionDir: sessionDir,
            bytes: const [],
            mimeType: 'image/png',
          ),
          isNull,
        );
        expect(SessionAttachmentStore.isSafeFilename('../secret.png'), isFalse);
        expect(
          SessionAttachmentStore.isValidRelativePath(
            'attachments/../meta.json',
          ),
          isFalse,
        );
        expect(
          SessionAttachmentStore.readBytes(
            sessionDir: sessionDir,
            relativePath: '../meta.json',
          ),
          isNull,
        );
      },
    );

    test(
      'parses both canonical mime_type and legacy camelCase mimeType rows',
      () {
        final parsed = SessionImageAttachment.listFromEvent([
          {'name': 'legacy.png', 'mimeType': 'image/png', 'bytes': 1234},
          {
            'id': 'a' * 64,
            'path': 'attachments/${'a' * 64}.jpg',
            'name': 'photo.jpg',
            'mime_type': 'image/jpg',
            'bytes': 5678,
            'width': 800,
            'height': 600,
          },
        ]);

        expect(parsed, hasLength(2));
        expect(parsed[0].name, 'legacy.png');
        expect(parsed[0].mimeType, 'image/png');
        expect(parsed[0].path, isNull);
        expect(parsed[1].name, 'photo.jpg');
        expect(parsed[1].mimeType, 'image/jpeg');
        expect(parsed[1].filename, '${'a' * 64}.jpg');
        expect(parsed[1].width, 800);
        expect(parsed[1].height, 600);
      },
    );

    test('copies referenced attachments on session fork and rehydrates ImageParts on replay', () {
      final env = Environment.test(home: tempDir.path, cwd: tempDir.path);
      final manager = SessionManager(environment: env);
      manager.ensureSessionStore(
        cwd: tempDir.path,
        modelRef: 'malm/qwen4-35b-a3b',
      );

      final store = manager.currentStore!;
      final png = _fakePng(320, 200, tail: const [1, 2, 3]);
      final saved = store.saveImageAttachment(
        bytes: png,
        mimeType: 'image/png',
        name: 'ui.png',
      )!;
      manager.logEvent('user_message', {
        'text': 'what is shown here?',
        'images': [saved.toJson()],
      });
      manager.logEvent('assistant_message', {'text': 'A terminal window.'});
      manager.logEvent('user_message', {'text': 'second turn'});

      // Fork before turn 2 -> turn 1's attachment blob must be copied into fork dir.
      final agent = AgentCore(llm: _NoopLlm(), tools: const {});
      final forked = manager.forkSession(
        userMessageIndex: 1,
        messageText: 'second turn',
        agent: agent,
      );
      expect(forked, isNotNull);

      final forkedDir = manager.currentStore!.sessionDir;
      expect(File(p.join(forkedDir, saved.path)).existsSync(), isTrue);

      // Replayed agent history carries the multimodal ImagePart from turn 1.
      final userMsg = agent.conversation.firstWhere((m) => m.role == Role.user);
      expect(userMsg.text, 'what is shown here?');
      expect(userMsg.contentParts, isNotNull);
      final images = userMsg.contentParts!.whereType<ImagePart>().toList();
      expect(images, hasLength(1));
      expect(images.single.mimeType, 'image/png');
      expect(images.single.bytes, png);
    });

    test('normalizer and replay preserve image-only user messages even with empty text', () {
      final png = _fakePng(100, 100);
      final saved = SessionAttachmentStore.save(
        sessionDir: sessionDir,
        bytes: png,
        mimeType: 'image/png',
        name: 'only.png',
      )!;
      final events = [
        {
          'type': 'user_message',
          'text': '',
          'images': [saved.toJson()],
        },
      ];

      final agent = AgentCore(llm: _NoopLlm(), tools: const {});
      final replay = replayEventsIntoAgent(
        events,
        agent,
        sessionDir: sessionDir,
      );
      expect(replay.userCount, 1);
      expect(replay.entries, hasLength(1));
      expect(replay.entries.single.images, hasLength(1));
      expect(agent.conversation.single.text, '[attached image: only.png]');
      expect(
        agent.conversation.single.contentParts!.whereType<ImagePart>(),
        hasLength(1),
      );
    });
  });
}
