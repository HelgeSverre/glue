import 'dart:convert';
import 'dart:io';

import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:test/test.dart';

class _NoopLlm implements LlmClient {
  @override
  Stream<LlmChunk> stream(List<Message> messages, {List<Tool>? tools}) async* {
    yield TextDelta('ok');
    yield UsageInfo(inputTokens: 1, outputTokens: 1);
  }
}

class _RecordingSink extends ObservabilitySink {
  final List<ObservabilitySpan> spans = [];

  @override
  void onSpan(ObservabilitySpan span) => spans.add(span);

  @override
  Future<void> flush() async {}

  @override
  Future<void> close() async {}
}

void main() {
  late Directory tempDir;
  late Environment environment;
  late AgentCore agent;
  late Observability obs;
  late _RecordingSink sink;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('session_manager_test_');
    environment = Environment.test(home: tempDir.path, cwd: tempDir.path);
    environment.ensureDirectories();
    agent = AgentCore(llm: _NoopLlm(), tools: const {});
    sink = _RecordingSink();
    obs = Observability(debugController: DebugController());
    obs.addSink(sink);
  });

  tearDown(() {
    tempDir.deleteSync(recursive: true);
  });

  test('ensureSessionStore lazily creates and reuses session store', () {
    final manager = SessionManager(
      environment: environment,
      observability: obs,
    );

    final first = manager.ensureSessionStore(
      cwd: environment.cwd,
      modelRef: 'anthropic/claude-sonnet-4.6',
    );
    final second = manager.ensureSessionStore(
      cwd: environment.cwd,
      modelRef: 'openai/gpt-4.1',
    );

    expect(identical(first, second), isTrue);
    expect(Directory(first.sessionDir).existsSync(), isTrue);
    expect(
      sink.spans.where((span) => span.name == 'session.create'),
      hasLength(1),
    );
  });

  test('resumeSession restores agent conversation and replay entries', () {
    final manager = SessionManager(
      environment: environment,
      observability: obs,
    );
    final meta = SessionMeta(
      id: const SessionId('resume-1'),
      cwd: environment.cwd,
      modelRef: 'anthropic/claude-sonnet-4.6',
      startTime: DateTime.now(),
    );
    final store = SessionStore(
      sessionDir: environment.sessionDir(meta.id),
      meta: meta,
    );
    store.logEvent('user_message', {'text': 'hello'});
    store.logEvent('assistant_message', {'text': 'hi'});
    store.logEvent('tool_call', {
      'id': 'c1',
      'name': 'read_file',
      'arguments': {'path': 'README.md'},
    });
    store.logEvent('tool_result', {'call_id': 'c1', 'content': 'file content'});

    final result = manager.resumeSession(session: meta, agent: agent);

    expect(result.status, SessionResumeStatus.resumed);
    expect(result.hasConversation, isTrue);
    expect(result.message, contains('Restored 1 user + 1 assistant messages.'));
    expect(result.replay.entries, hasLength(4));
    expect(result.replay.firstUserMessage, 'hello');
    expect(agent.conversation.map((m) => m.role), [
      Role.user,
      Role.assistant,
      Role.toolResult,
    ]);
    expect(manager.currentSessionId, 'resume-1');
    final span = sink.spans.lastWhere((span) => span.name == 'session.resume');
    expect(span.attributes['session.event_count'], 4);
    expect(span.attributes['session.has_conversation'], isTrue);
    expect(span.attributes['session.user_count'], 1);
  });

  test('resumeSession replays a tool-only assistant turn (H1)', () {
    final manager = SessionManager(
      environment: environment,
      observability: obs,
    );
    final meta = SessionMeta(
      id: const SessionId('resume-tool-only'),
      cwd: environment.cwd,
      modelRef: 'anthropic/claude-sonnet-4.6',
      startTime: DateTime.now(),
    );
    final store = SessionStore(
      sessionDir: environment.sessionDir(meta.id),
      meta: meta,
    );
    // Model went straight to a tool call — no assistant_message event.
    store.logEvent('user_message', {'text': 'read the file'});
    store.logEvent('tool_call', {
      'id': 'c1',
      'name': 'read_file',
      'arguments': {'path': 'README.md'},
    });
    store.logEvent('tool_result', {'call_id': 'c1', 'content': 'file content'});

    final result = manager.resumeSession(session: meta, agent: agent);

    expect(result.hasConversation, isTrue);
    // The assistant turn carrying the tool_use block must survive replay,
    // followed by its tool_result — otherwise the next request loses context.
    expect(agent.conversation.map((m) => m.role), [
      Role.user,
      Role.assistant,
      Role.toolResult,
    ]);
    final assistant = agent.conversation[1];
    expect(assistant.toolCalls, hasLength(1));
    expect(assistant.toolCalls.single.name, 'read_file');
    expect((assistant.text ?? '').isEmpty, isTrue);
    expect(agent.conversation.last.text, 'file content');
  });

  test('resumeSession repairs a dangling tool_use with no result (H2)', () {
    final manager = SessionManager(
      environment: environment,
      observability: obs,
    );
    final meta = SessionMeta(
      id: const SessionId('resume-dangling'),
      cwd: environment.cwd,
      modelRef: 'anthropic/claude-sonnet-4.6',
      startTime: DateTime.now(),
    );
    final store = SessionStore(
      sessionDir: environment.sessionDir(meta.id),
      meta: meta,
    );
    // Session crashed after the tool_call was logged but before its result.
    store.logEvent('user_message', {'text': 'run it'});
    store.logEvent('assistant_message', {'text': 'on it'});
    store.logEvent('tool_call', {
      'id': 'c1',
      'name': 'bash',
      'arguments': {'command': 'ls'},
    });

    final result = manager.resumeSession(session: meta, agent: agent);

    expect(result.hasConversation, isTrue);
    // A synthetic tool_result must be injected so the next provider call
    // does not 400 on the unmatched tool_use block.
    final last = agent.conversation.last;
    expect(last.role, Role.toolResult);
    expect(last.toolCallId, 'c1');
    expect(last.text, contains('cancelled'));
  });

  test('resumeSession reuses summary-first tool result text for replay UI', () {
    final manager = SessionManager(
      environment: environment,
      observability: obs,
    );
    final meta = SessionMeta(
      id: const SessionId('resume-summary'),
      cwd: environment.cwd,
      modelRef: 'anthropic/claude-sonnet-4.6',
      startTime: DateTime.now(),
    );
    final store = SessionStore(
      sessionDir: environment.sessionDir(meta.id),
      meta: meta,
    );
    store.logEvent('assistant_message', {'text': 'checking'});
    store.logEvent('tool_call', {
      'id': 'c1',
      'name': 'bash',
      'arguments': {'command': 'git status'},
    });
    store.logEvent('tool_result', {
      'call_id': 'c1',
      'summary': 'clean worktree',
      'content': 'On branch main\nnothing to commit, working tree clean',
    });

    final result = manager.resumeSession(session: meta, agent: agent);

    final toolResultEntry = result.replay.entries.singleWhere(
      (entry) => entry.kind == NormalizedSessionEventKind.toolResult,
    );
    // Replay entries carry both: the summary is what surfaces display, the
    // raw content is what the LLM gets on resume.
    expect(toolResultEntry.visibleText, 'clean worktree');
    expect(
      toolResultEntry.text,
      'On branch main\nnothing to commit, working tree clean',
    );
    expect(agent.conversation.last.role, Role.toolResult);
    expect(
      agent.conversation.last.text,
      'On branch main\nnothing to commit, working tree clean',
    );
  });

  test('resumeSession on empty conversation does not create extra session', () {
    final manager = SessionManager(
      environment: environment,
      observability: obs,
    );
    final meta = SessionMeta(
      id: const SessionId('resume-empty'),
      cwd: environment.cwd,
      modelRef: 'anthropic/claude-sonnet-4.6',
      startTime: DateTime.now(),
    );
    SessionStore(sessionDir: environment.sessionDir(meta.id), meta: meta);

    final result = manager.resumeSession(session: meta, agent: agent);

    expect(result.status, SessionResumeStatus.empty);
    expect(result.hasConversation, isFalse);
    expect(result.message, contains('no conversation data'));
    final dirs = Directory(environment.sessionsDir)
        .listSync()
        .whereType<Directory>()
        .toList();
    expect(dirs, hasLength(1));
    expect(manager.currentSessionId, 'resume-empty');
    final span = sink.spans.lastWhere((span) => span.name == 'session.resume');
    expect(span.attributes['session.has_conversation'], isFalse);
  });

  test('forkSession creates new session and replays truncated history', () {
    final manager = SessionManager(
      environment: environment,
      observability: obs,
    );
    final oldStore = manager.ensureSessionStore(
      cwd: environment.cwd,
      modelRef: 'anthropic/claude-sonnet-4.6',
    );
    oldStore.logEvent('user_message', {'text': 'first question'});
    oldStore.logEvent('assistant_message', {'text': 'first answer'});
    oldStore.logEvent('user_message', {'text': 'second question'});
    final oldId = oldStore.meta.id;

    // Fork at the *second* user message: everything before it is replayed and
    // the message itself becomes the draft (never replayed — see M14).
    final result = manager.forkSession(
      userMessageIndex: 1,
      messageText: 'second question',
      agent: agent,
    );

    expect(result, isNotNull);
    expect(result!.message, contains('Forked from session'));
    expect(result.draftText, 'second question');
    expect(manager.currentSessionId, isNot(oldId));
    expect(manager.currentStore!.meta.forkedFrom, oldId);

    final events = SessionStore.loadConversation(
      manager.currentStore!.sessionDir,
    );
    // Only the first user message is replayed; the fork-point one is not.
    expect(events.where((e) => e['type'] == 'user_message'), hasLength(1));
    expect(events.first['text'], 'first question');
    expect(agent.conversation.map((m) => m.role), [Role.user, Role.assistant]);
    final span = sink.spans.lastWhere((span) => span.name == 'session.fork');
    expect(span.attributes['session.fork.source_session_id'], oldId);
    expect(span.attributes['session.replay.entry_count'], 2);
  });

  test('forkSession does not duplicate the fork-point user message (M14)', () {
    final manager = SessionManager(
      environment: environment,
      observability: obs,
    );
    final oldStore = manager.ensureSessionStore(
      cwd: environment.cwd,
      modelRef: 'anthropic/claude-sonnet-4.6',
    );
    oldStore.logEvent('user_message', {'text': 'first question'});
    oldStore.logEvent('assistant_message', {'text': 'first answer'});

    final result = manager.forkSession(
      userMessageIndex: 0,
      messageText: 'first question',
      agent: agent,
    );

    expect(result, isNotNull);
    // The fork point rewinds to before the first user message: it lives only
    // in the draft, so the replayed history must not contain it.
    expect(result!.draftText, 'first question');
    final events = SessionStore.loadConversation(
      manager.currentStore!.sessionDir,
    );
    expect(events.where((e) => e['type'] == 'user_message'), isEmpty);
    expect(agent.conversation, isEmpty);
  });

  test('new session ids include a pid + random suffix and are unique (L5)', () {
    final ids = <String>{};
    for (var i = 0; i < 200; i++) {
      final manager = SessionManager(environment: environment);
      final store = manager.ensureSessionStore(
        cwd: environment.cwd,
        modelRef: 'anthropic/claude-sonnet-4.6',
      );
      final id = store.meta.id.value;
      // <epoch>-<pid>-<rand>: three hyphen-delimited components.
      expect(id.split('-'), hasLength(3));
      ids.add(id);
    }
    // Time-only ids collided within a millisecond; the pid+random suffix
    // makes rapid successive ids distinct.
    expect(ids, hasLength(200));
  });

  test('resumeSession refuses a session locked by another process (M11)', () {
    SessionLock.debugIsProcessAliveOverride = (holder) => holder == 999999;
    addTearDown(() => SessionLock.debugIsProcessAliveOverride = null);
    final manager = SessionManager(
      environment: environment,
      observability: obs,
    );
    final meta = SessionMeta(
      id: const SessionId('locked-1'),
      cwd: environment.cwd,
      modelRef: 'anthropic/claude-sonnet-4.6',
      startTime: DateTime.now(),
    );
    final store = SessionStore(
      sessionDir: environment.sessionDir(meta.id),
      meta: meta,
    );
    store.logEvent('user_message', {'text': 'hello'});
    // A foreign, still-running process holds the advisory lock.
    File('${environment.sessionDir(meta.id)}/.lock')
        .writeAsStringSync('999999\n');

    final result = manager.resumeSession(session: meta, agent: agent);

    expect(result.status, SessionResumeStatus.locked);
    expect(result.hasConversation, isFalse);
    expect(result.message, contains('already open'));
    // The agent conversation must be left untouched — no interleaving.
    expect(agent.conversation, isEmpty);
  });

  test('resumeSession reclaims a stale lock left by a dead process', () async {
    final manager = SessionManager(
      environment: environment,
      observability: obs,
    );
    final meta = SessionMeta(
      id: const SessionId('stale-lock-1'),
      cwd: environment.cwd,
      modelRef: 'anthropic/claude-sonnet-4.6',
      startTime: DateTime.now(),
    );
    final store = SessionStore(
      sessionDir: environment.sessionDir(meta.id),
      meta: meta,
    );
    store.logEvent('user_message', {'text': 'after crash'});
    final deadPid = await () async {
      if (Platform.isWindows) {
        SessionLock.debugIsProcessAliveOverride = (_) => false;
        addTearDown(() => SessionLock.debugIsProcessAliveOverride = null);
        return 999999;
      }
      final proc = await Process.start('true', const []);
      await proc.exitCode;
      return proc.pid;
    }();
    final lockFile = File('${environment.sessionDir(meta.id)}/.lock')
      ..writeAsStringSync('$deadPid\n');

    final result = manager.resumeSession(session: meta, agent: agent);

    expect(result.hasConversation, isTrue);
    expect(lockFile.readAsStringSync().trim(), '$pid');
    await manager.closeCurrent();
    expect(lockFile.existsSync(), isFalse);
  });

  test('SessionLock reports active session to HELGE_TERMINAL_RESUME_FILE across create, switch, fork, and close', () async {
    final resumeFilePath = '${tempDir.path}/pane.resume';
    final hookedEnv = Environment.test(
      home: tempDir.path,
      cwd: '/tmp/project',
      vars: {'HELGE_TERMINAL_RESUME_FILE': resumeFilePath},
    );
    final manager = SessionManager(environment: hookedEnv, observability: obs);
    final resumeFile = File(resumeFilePath);

    final first = manager.ensureSessionStore(
      cwd: hookedEnv.cwd,
      modelRef: 'anthropic/claude-sonnet-4.6',
    );
    first.logEvent('user_message', {'text': 'first turn'});
    expect(resumeFile.existsSync(), isTrue);
    expect(jsonDecode(resumeFile.readAsStringSync()), {
      'rule': 'glue',
      'session': first.meta.id.value,
    });

    final otherMeta = SessionMeta(
      id: const SessionId('1798512158819-39502-lor4ky'),
      cwd: hookedEnv.cwd,
      modelRef: 'anthropic/claude-sonnet-4.6',
      startTime: DateTime.now(),
    );
    SessionStore(
      sessionDir: hookedEnv.sessionDir(otherMeta.id),
      meta: otherMeta,
    ).logEvent('user_message', {'text': 'other turn'});

    final resumed = manager.resumeSession(session: otherMeta, agent: agent);
    expect(resumed.hasConversation, isTrue);
    expect(resumeFile.existsSync(), isTrue);
    expect(jsonDecode(resumeFile.readAsStringSync()), {
      'rule': 'glue',
      'session': otherMeta.id.value,
    });

    final forked = manager.forkSession(
      userMessageIndex: 0,
      messageText: 'forked draft',
      agent: agent,
    );
    expect(forked, isNotNull);
    final forkedId = manager.currentSessionId!.value;
    expect(forkedId, isNot(otherMeta.id.value));
    expect(jsonDecode(resumeFile.readAsStringSync()), {
      'rule': 'glue',
      'session': forkedId,
    });

    await manager.closeCurrent();
    expect(resumeFile.existsSync(), isFalse);
  });

  test('resumeSession allows a session locked by our own pid (M11)', () {
    final manager = SessionManager(
      environment: environment,
      observability: obs,
    );
    final meta = SessionMeta(
      id: const SessionId('locked-self'),
      cwd: environment.cwd,
      modelRef: 'anthropic/claude-sonnet-4.6',
      startTime: DateTime.now(),
    );
    final store = SessionStore(
      sessionDir: environment.sessionDir(meta.id),
      meta: meta,
    );
    store.logEvent('user_message', {'text': 'hi'});
    File('${environment.sessionDir(meta.id)}/.lock')
        .writeAsStringSync('$pid\n');

    final result = manager.resumeSession(session: meta, agent: agent);

    // Same-process re-entry is allowed.
    expect(result.hasConversation, isTrue);
  });

  test(
    'ensureSessionStore writes and releases an advisory lock (M11)',
    () async {
      final manager = SessionManager(
        environment: environment,
        observability: obs,
      );
      final store = manager.ensureSessionStore(
        cwd: environment.cwd,
        modelRef: 'anthropic/claude-sonnet-4.6',
      );
      final lockFile = File('${store.sessionDir}/.lock');
      expect(lockFile.existsSync(), isTrue);
      expect(lockFile.readAsStringSync().trim(), '$pid');

      await manager.closeCurrent();
      expect(lockFile.existsSync(), isFalse);
    },
  );

  test('updateSessionModel persists modelRef to meta.json', () {
    final manager = SessionManager(
      environment: environment,
      observability: obs,
    );
    final store = manager.ensureSessionStore(
      cwd: environment.cwd,
      modelRef: 'anthropic/claude-sonnet-4.6',
    );

    manager.updateSessionModel(modelRef: 'openai/gpt-4.1');

    final metaJson = jsonDecode(
      File('${store.sessionDir}/meta.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    expect(metaJson['model_ref'], 'openai/gpt-4.1');
  });

  test('generateTitle sets provisional auto title and logs event', () async {
    final manager = SessionManager(
      environment: environment,
      observability: obs,
    );
    final store = manager.ensureSessionStore(
      cwd: environment.cwd,
      modelRef: 'anthropic/claude-sonnet-4.6',
    );

    await manager.generateTitle(
      userMessage: 'Summarize this bug',
      generate: (_) async => 'Fix flaky docker test',
    );

    expect(store.meta.title, 'Fix flaky docker test');
    expect(store.meta.titleSource, SessionTitleSource.auto);
    expect(store.meta.titleState, SessionTitleState.provisional);
    expect(store.meta.titleGenerationCount, 1);
    final events = SessionStore.loadConversation(store.sessionDir);
    expect(events.last['type'], 'title_generated');
    expect(events.last['title'], 'Fix flaky docker test');
    final span = sink.spans.lastWhere(
      (span) => span.name == 'session.title.generate',
    );
    expect(span.attributes['title.generated'], isTrue);
    expect(
      span.attributes['title.output_length'],
      'Fix flaky docker test'.length,
    );
  });

  test('renameTitle marks title as user-owned and stable', () async {
    final manager = SessionManager(
      environment: environment,
      observability: obs,
    );
    final store = manager.ensureSessionStore(
      cwd: environment.cwd,
      modelRef: 'anthropic/claude-sonnet-4.6',
    );

    await manager.renameTitle('Manual title');

    expect(store.meta.title, 'Manual title');
    expect(store.meta.titleSource, SessionTitleSource.user);
    expect(store.meta.titleState, SessionTitleState.stable);
    expect(store.meta.titleRenamedAt, isNotNull);
    final span = sink.spans.lastWhere(
      (span) => span.name == 'session.title.rename',
    );
    expect(span.attributes['title.renamed'], isTrue);
  });

  test(
    'recordUsage updates SessionMeta totals and writes a usage row',
    () async {
      final manager = SessionManager(
        environment: environment,
        observability: obs,
      );
      final store = manager.ensureSessionStore(
        cwd: environment.cwd,
        modelRef: 'anthropic/claude-sonnet-4.6',
      );

      manager.recordUsage(
        UsageStats(
          inputTokens: 100,
          outputTokens: 50,
          cacheReadTokens: 800,
          cacheCreationTokens: 200,
          turnCount: 1,
        ),
        role: 'main',
      );
      manager.recordUsage(
        UsageStats(inputTokens: 5, outputTokens: 3, turnCount: 1),
        role: 'subagent',
      );
      manager.recordUsage(
        UsageStats(inputTokens: 30, outputTokens: 6, turnCount: 1),
        role: 'title',
      );

      // Totals fold every billable bucket on the meta.
      expect(store.meta.tokenCount, 100 + 50 + 800 + 200 + 5 + 3 + 30 + 6);
      expect(store.meta.cacheReadTokens, 800);
      expect(store.meta.cacheCreationTokens, 200);

      // The conversation log records per-role usage rows.
      final convPath =
          '${environment.sessionDir(store.meta.id)}/conversation.jsonl';
      final lines = await File(convPath).readAsLines();
      final usageEvents = lines
          .map((l) => jsonDecode(l) as Map<String, dynamic>)
          .where((e) => e['type'] == 'usage')
          .toList();
      expect(usageEvents.map((e) => e['role']), ['main', 'subagent', 'title']);
      expect(usageEvents.first['cache_read_tokens'], 800);
    },
  );

  test('recordUsage is a no-op when no session store is active', () {
    final manager = SessionManager(
      environment: environment,
      observability: obs,
    );
    expect(
      () => manager.recordUsage(
        UsageStats(inputTokens: 1, outputTokens: 1, turnCount: 1),
        role: 'main',
      ),
      returnsNormally,
    );
  });

  test('recordUsage skips empty stats', () {
    final manager = SessionManager(
      environment: environment,
      observability: obs,
    );
    final store = manager.ensureSessionStore(
      cwd: environment.cwd,
      modelRef: 'anthropic/claude-sonnet-4.6',
    );
    manager.recordUsage(UsageStats(), role: 'main');
    expect(store.meta.tokenCount, isNull);
  });

  test('reevaluateTitle promotes provisional auto title to stable', () async {
    final manager = SessionManager(
      environment: environment,
      observability: obs,
    );
    final store = manager.ensureSessionStore(
      cwd: environment.cwd,
      modelRef: 'anthropic/claude-sonnet-4.6',
    );
    await manager.generateTitle(
      userMessage: 'help debug this',
      generate: (_) async => 'Help debug this',
    );

    await manager.reevaluateTitle(
      context: const TitleContext(
        firstUserMessage: 'help debug this',
        latestAssistantMessage: 'The Docker resume tests are flaky in CI.',
        toolNames: ['read_file'],
      ),
      generate: (_) async => 'Docker resume test flakiness',
    );

    expect(store.meta.title, 'Docker resume test flakiness');
    expect(store.meta.titleState, SessionTitleState.stable);
    expect(store.meta.titleGenerationCount, 2);
    final span = sink.spans.lastWhere(
      (span) => span.name == 'session.title.reevaluate',
    );
    expect(span.attributes['title.generated'], isTrue);
    expect(span.attributes['title.replaced'], isTrue);
  });
}
