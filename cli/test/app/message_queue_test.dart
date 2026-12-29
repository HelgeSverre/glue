import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:glue/glue.dart';
import 'package:glue/src/app/message_queue.dart';
import 'package:glue/src/terminal/terminal.dart' show Osc5522DataEvent;
import 'package:glue_harness/glue_harness.dart'
    show SessionAttachmentStore, SessionImageAttachment;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

class _ControlledTerminal extends Terminal {
  final _events = StreamController<TerminalEvent>.broadcast(sync: true);
  final List<String> writes = [];

  void send(TerminalEvent event) => _events.add(event);

  Future<void> closeEvents() => _events.close();

  @override
  Stream<TerminalEvent> get events => _events.stream;

  @override
  int get columns => 120;

  @override
  int get rows => 40;

  @override
  void clearScreen() {}
  @override
  void clearLine() {}
  @override
  void disableAltScreen() {}
  @override
  void disableMouse() {}
  @override
  void disableRawMode() {}
  @override
  void enableAltScreen() {}
  @override
  void enableMouse() {}
  @override
  void enableRawMode() {}
  @override
  void hideCursor() {}
  @override
  bool get isRaw => false;
  @override
  void moveTo(int row, int col) {}
  @override
  void resetScrollRegion() {}
  @override
  void restoreCursor() {}
  @override
  void saveCursor() {}
  @override
  void setScrollRegion(int top, int bottom) {}
  @override
  void showCursor() {}
  @override
  void write(String text) => writes.add(text);
  @override
  void writeStyled(String text, {AnsiStyle? style}) => writes.add(text);
}

/// Scriptable LLM where each turn waits on an external completer so tests can
/// interact with the TUI while streaming is in flight.
class _GatedLlm implements LlmClient {
  final List<List<Message>> recordedCalls = [];
  final List<Completer<void>> _gates = [];
  final List<Completer<void>> _started = [];

  Completer<void> addGate() {
    final gate = Completer<void>();
    _gates.add(gate);
    _started.add(Completer<void>());
    return gate;
  }

  Future<void> waitForCall(int index) => _started[index].future;

  @override
  Stream<LlmChunk> stream(List<Message> messages, {List<Tool>? tools}) async* {
    final idx = recordedCalls.length;
    recordedCalls.add(List<Message>.from(messages));
    if (idx < _started.length && !_started[idx].isCompleted) {
      _started[idx].complete();
    }
    yield TextDelta('reply #$idx');
    if (idx < _gates.length) {
      await _gates[idx].future;
    }
  }
}

void _typeText(_ControlledTerminal term, String text) {
  for (var i = 0; i < text.length; i++) {
    term.send(CharEvent(text[i]));
  }
}

void main() {
  group('FollowUpQueue', () {
    test('starts empty and returns null on dequeue/removeLast', () {
      final queue = FollowUpQueue();
      expect(queue.isEmpty, isTrue);
      expect(queue.isNotEmpty, isFalse);
      expect(queue.length, 0);
      expect(queue.items, isEmpty);
      expect(queue.dequeue(), isNull);
      expect(queue.removeLast(), isNull);
    });

    test('enqueues and dequeues messages in FIFO order with images', () {
      final queue = FollowUpQueue();
      const img = ImagePart(
        bytes: [0x89, 0x50, 0x4E, 0x47],
        mimeType: 'image/png',
      );
      const first = QueuedMessage(
        text: 'first follow-up',
        images: [img],
        imageLabels: ['clipboard.png'],
      );
      const second = QueuedMessage(text: 'second follow-up');

      queue.enqueue(first);
      queue.enqueue(second);

      expect(queue.length, 2);
      expect(queue.isNotEmpty, isTrue);
      expect(queue.items.map((m) => m.text), [
        'first follow-up',
        'second follow-up',
      ]);
      expect(() => queue.items.add(second), throwsUnsupportedError);

      final out1 = queue.dequeue();
      expect(out1?.text, 'first follow-up');
      expect(out1?.images, hasLength(1));
      expect(out1?.imageLabels, ['clipboard.png']);
      expect(queue.length, 1);

      final out2 = queue.dequeue();
      expect(out2?.text, 'second follow-up');
      expect(queue.isEmpty, isTrue);
      expect(queue.dequeue(), isNull);
    });

    test('removeLast pops newest entry while preserving older entries', () {
      final queue = FollowUpQueue()
        ..enqueue(const QueuedMessage(text: 'one'))
        ..enqueue(const QueuedMessage(text: 'two'))
        ..enqueue(const QueuedMessage(text: 'three'));

      expect(queue.removeLast()?.text, 'three');
      expect(queue.length, 2);
      expect(queue.dequeue()?.text, 'one');
      expect(queue.dequeue()?.text, 'two');
    });

    test('clear drops all pending items', () {
      final queue = FollowUpQueue()
        ..enqueue(const QueuedMessage(text: 'a'))
        ..enqueue(const QueuedMessage(text: 'b'));

      queue.clear();
      expect(queue.isEmpty, isTrue);
      expect(queue.length, 0);
    });

    test('formatQueuedNotice formats pending count, preview, and images', () {
      final queue = FollowUpQueue();
      const img = ImagePart(bytes: [1, 2, 3], mimeType: 'image/png');
      const msg = QueuedMessage(
        text: 'fix\n  the failing   tests',
        images: [img],
        imageLabels: ['clipboard.png'],
      );
      queue.enqueue(msg);

      expect(
        queue.formatQueuedNotice(msg),
        '· Queued follow-up (1 pending): fix the failing tests (+1 img)',
      );

      final longMsg = QueuedMessage(text: 'a' * 80);
      queue.enqueue(longMsg);
      final longNotice = queue.formatQueuedNotice();
      expect(longNotice, startsWith('· Queued follow-up (2 pending): '));
      expect(longNotice, endsWith('…'));
    });
  });

  group('App streaming follow-up queueing & image submission', () {
    late Directory tempDir;
    late Environment env;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('app_queue_test_');
      env = Environment.test(home: tempDir.path, cwd: tempDir.path);
      env.ensureDirectories();
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test(
      'queues follow-ups while streaming and drains FIFO on completion',
      () async {
        final term = _ControlledTerminal();
        final llm = _GatedLlm();
        final gate0 = llm.addGate();
        final gate1 = llm.addGate();
        final gate2 = llm.addGate();

        final app = App(
          terminal: term,
          layout: Layout(term),
          editor: TextAreaEditor(),
          agent: AgentCore(llm: llm, tools: const {}),
          modelId: 'test/model',
          startupPrompt: 'turn zero',
          environment: env,
        );

        final runFuture = app.run();
        await llm.waitForCall(0);

        // Type and enqueue two follow-up prompts while turn 0 is streaming.
        _typeText(term, 'turn one');
        expect(app.editor.text, 'turn one');
        term.send(KeyEvent(Key.enter));
        expect(app.editor.text, isEmpty);

        _typeText(term, 'turn two');
        expect(app.editor.text, 'turn two');
        term.send(KeyEvent(Key.enter));
        expect(app.editor.text, isEmpty);

        // Still only turn 0 has reached the LLM.
        expect(llm.recordedCalls, hasLength(1));

        // Complete turn 0 -> turn 1 starts automatically.
        gate0.complete();
        await llm.waitForCall(1);
        expect(llm.recordedCalls[1].last.text, 'turn one');

        // Complete turn 1 -> turn 2 starts automatically.
        gate1.complete();
        await llm.waitForCall(2);
        expect(llm.recordedCalls[2].last.text, 'turn two');

        gate2.complete();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        app.requestExit();
        await runFuture;
        await term.closeEvents();
      },
    );

    test(
      'cancelling a streaming turn clears pending queued follow-ups',
      () async {
        final term = _ControlledTerminal();
        final llm = _GatedLlm();
        final gate0 = llm.addGate();

        final app = App(
          terminal: term,
          layout: Layout(term),
          editor: TextAreaEditor(),
          agent: AgentCore(llm: llm, tools: const {}),
          modelId: 'test/model',
          startupPrompt: 'turn zero',
          environment: env,
        );

        final runFuture = app.run();
        await llm.waitForCall(0);

        _typeText(term, 'do not run after cancel');
        expect(app.editor.text, 'do not run after cancel');
        term.send(KeyEvent(Key.enter));
        expect(app.editor.text, isEmpty);
        expect(llm.recordedCalls, hasLength(1));

        // Cancel via Escape while turn 0 is streaming.
        term.send(KeyEvent(Key.escape));
        gate0.complete();
        await Future<void>.delayed(const Duration(milliseconds: 30));

        // Queued message must NOT have started a second LLM call.
        expect(llm.recordedCalls, hasLength(1));

        app.requestExit();
        await runFuture;
        await term.closeEvents();
      },
    );

    test(
      'submitting @image.png forwards ImagePart in userContentParts',
      () async {
        final pngBytes = <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
        File(p.join(env.cwd, 'shot.png')).writeAsBytesSync(pngBytes);

        final term = _ControlledTerminal();
        final llm = _GatedLlm();
        final gate0 = llm.addGate();

        final app = App(
          terminal: term,
          layout: Layout(term),
          editor: TextAreaEditor(),
          agent: AgentCore(llm: llm, tools: const {}),
          modelId: 'test/model',
          startupPrompt: 'inspect @shot.png please',
          environment: env,
        );

        final runFuture = app.run();
        await llm.waitForCall(0);

        final userMsg = llm.recordedCalls.first.last;
        expect(userMsg.text, 'inspect [attached image: shot.png] please');
        expect(userMsg.contentParts, isNotNull);
        final images = userMsg.contentParts!.whereType<ImagePart>().toList();
        expect(images, hasLength(1));
        expect(images.single.mimeType, 'image/png');
        expect(images.single.bytes, pngBytes);

        gate0.complete();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        app.requestExit();
        await runFuture;
        await term.closeEvents();
      },
    );

    test('OSC 5522 pasted images stay pinned above prompt, Esc removes last, and Enter sends image-only prompt', () async {
      final png1 = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 4]);
      final png2 = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 5, 6, 7, 8]);

      final term = _ControlledTerminal();
      final llm = _GatedLlm();
      final gate0 = llm.addGate();

      final app = App(
        terminal: term,
        layout: Layout(term),
        editor: TextAreaEditor(),
        agent: AgentCore(llm: llm, tools: const {}),
        modelId: 'test/model',
        environment: env,
      );

      final runFuture = app.run();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      // Paste two images via OSC 5522 — neither should pollute the transcript.
      expect(app.layout.attachmentHeight, 0);
      term.send(Osc5522DataEvent(mimeType: 'image/png', bytes: png1));
      term.send(Osc5522DataEvent(mimeType: 'image/png', bytes: png2));
      await Future<void>.delayed(const Duration(milliseconds: 25));
      expect(llm.recordedCalls, isEmpty);
      expect(app.layout.attachmentHeight, 1);
      final renderedBeforeSend = term.writes.join();
      expect(renderedBeforeSend, contains('clipboard.png'));
      expect(renderedBeforeSend, isNot(contains('Pasted image')));

      // Esc in idle mode removes the second pasted image cleanly.
      term.send(KeyEvent(Key.escape));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(app.layout.attachmentHeight, 1);

      // Pressing Enter with empty prompt submits the remaining pinned image
      // and collapses the pinned prompt strip back to 0 rows.
      term.send(KeyEvent(Key.enter));
      await llm.waitForCall(0);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(app.layout.attachmentHeight, 0);

      final userMsg = llm.recordedCalls.first.last;
      expect(userMsg.text, '[attached image: clipboard.png]');
      final images = userMsg.contentParts!.whereType<ImagePart>().toList();
      expect(images, hasLength(1));
      expect(images.single.bytes, png1);

      // Persisted session transcript contains canonical image reference + sidecar blob.
      final sessions = SessionStore.listSessions(env.sessionsDir);
      expect(sessions, hasLength(1));
      final sessDir = env.sessionDir(sessions.single.id);
      final persistedEvents = SessionStore.loadConversation(sessDir);
      final userEvent = persistedEvents.firstWhere(
        (e) => e['type'] == 'user_message',
      );
      final persistedImages = SessionImageAttachment.listFromEvent(
        userEvent['images'],
      );
      expect(persistedImages, hasLength(1));
      expect(persistedImages.single.name, 'clipboard.png');
      expect(persistedImages.single.mimeType, 'image/png');
      expect(
        SessionAttachmentStore.readBytes(
          sessionDir: sessDir,
          relativePath: persistedImages.single.path!,
        ),
        png1,
      );

      gate0.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      app.requestExit();
      await runFuture;
      await term.closeEvents();
    });
  });
}
