import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:glue/src/web/web_diff.dart';
import 'package:glue/src/web/web_session_bridge.dart';
import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:glue_server/glue_server.dart';
import 'package:glue_strategies/glue_strategies.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

class _QueuedLlmClient extends LlmClient {
  final List<List<LlmChunk>> responses = [];
  final List<List<Message>> capturedMessages = [];

  @override
  Stream<LlmChunk> stream(List<Message> messages, {List<Tool>? tools}) async* {
    capturedMessages.add(List<Message>.from(messages));
    if (responses.isEmpty) return;
    for (final chunk in responses.removeAt(0)) {
      yield chunk;
    }
  }
}

class _FakeDeviceAuthAdapter extends ProviderAdapter {
  _FakeDeviceAuthAdapter({
    required this.adapterId,
    required this.progressController,
  });

  @override
  final String adapterId;

  final StreamController<AuthFlowProgress> progressController;

  @override
  LlmClient createClient({
    required ResolvedProvider provider,
    required ResolvedModel model,
    required String systemPrompt,
  }) => _QueuedLlmClient();

  @override
  ProviderHealth validate(ResolvedProvider provider) => ProviderHealth.ok;

  @override
  bool isConnected(ProviderDef provider, CredentialStore store) =>
      store.getField(provider.id, 'oauth_token') != null;

  @override
  Future<AuthFlow?> beginInteractiveAuth({
    required ProviderDef provider,
    required CredentialStore store,
  }) async => DeviceCodeFlow(
    providerId: provider.id,
    providerName: provider.name,
    verificationUri: 'https://github.com/login/device',
    userCode: 'GLUE-4583',
    pollInterval: const Duration(seconds: 1),
    expiresAt: DateTime.now().add(const Duration(minutes: 10)),
    progress: progressController.stream,
  );
}

class _FakeMutatingDeferredTool extends Tool {
  _FakeMutatingDeferredTool(this.name);

  @override
  final String name;

  @override
  String get description => 'Fake mutating deferred tool for permission tests.';

  @override
  ToolTrust get trust => ToolTrust.command;

  @override
  List<ToolParameter> get parameters => const [
    ToolParameter(name: 'command', type: 'string', description: 'Command'),
  ];

  Map<String, dynamic>? lastArgs;

  @override
  Future<ToolResult> execute(Map<String, dynamic> args) async {
    lastArgs = args;
    return ToolResult(
      content: 'ran ${args['command'] ?? ''}',
      summary: 'deployed',
    );
  }
}

Future<(AppServices, Directory)> _createTestServices({
  Map<String, String> envVars = const {},
}) async {
  final tempDir = Directory.systemTemp.createTempSync('glue_web_bridge_');
  final workspaceDir = Directory(p.join(tempDir.path, 'repo'))..createSync();
  File(p.join(workspaceDir.path, 'README.md')).writeAsStringSync('hello\n');
  File(p.join(workspaceDir.path, 'lib_main.dart'))
      .writeAsStringSync('void main() {\n  print("old");\n}\n');

  final env = Environment.test(
    home: tempDir.path,
    cwd: workspaceDir.path,
    vars: envVars,
  );
  env.ensureDirectories();

  final services = await ServiceLocator.create(
    environment: env,
    requireCredentials: false,
  );
  return (services, tempDir);
}

void main() {
  group('web_diff', () {
    test('computeUnifiedDiffLines builds hunks with add/del/ctx lines', () {
      final diff = computeUnifiedDiffLines(
        oldText: 'line1\nold line\nline3',
        newText: 'line1\nnew line\nline3',
      );
      expect(diff.first['t'], 'hunk');
      expect(diff.any((l) => l['t'] == 'del' && l['s'] == '-old line'), isTrue);
      expect(diff.any((l) => l['t'] == 'add' && l['s'] == '+new line'), isTrue);
      expect(diff.any((l) => l['t'] == 'ctx' && l['s'] == ' line1'), isTrue);
    });

    test('formatToolSummary formats tool_search and unwraps call_tool', () {
      expect(
        formatToolSummary('tool_search', {'query': 'github issue'}),
        '"github issue"',
      );
      expect(
        formatToolSummary('tool_search', {
          'query': 'issue',
          'server': 'github',
        }),
        '"issue" · mcp:github',
      );
      expect(
        formatToolSummary('tool_search', {'server': 'linear'}),
        'mcp:linear',
      );
      expect(formatToolSummary('tool_search', const {}), 'list deferred tools');
      expect(
        formatToolSummary('call_tool', {
          'name': 'web_fetch',
          'arguments': {'url': 'https://dart.dev'},
        }),
        'web_fetch · https://dart.dev',
      );
      expect(
        formatToolSummary('call_tool', {'name': 'github__list_repos'}),
        'github__list_repos',
      );
      expect(
        extractToolFilePath('call_tool', {
          'name': 'edit_file',
          'arguments': {'path': '/repo/lib/main.dart'},
        }, cwd: '/repo'),
        'lib/main.dart',
      );
    });
  });

  group('WebSessionBridge', () {
    test(
      'streams thinking, tool permission + diff, persists session, and reloads',
      () async {
        final (services, tempDir) = await _createTestServices(
          envVars: const {'ANTHROPIC_API_KEY': 'sk-ant-test'},
        );
        addTearDown(() async {
          await services.obs.close();
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        });

        final llm = _QueuedLlmClient()
          ..responses.add([
            ThinkingDelta('Inspecting main file'),
            ToolCallComplete(
              ToolCall(
                id: const ToolCallId('tc-edit-1'),
                name: 'edit_file',
                arguments: {
                  'path': p.join(services.environment.cwd, 'lib_main.dart'),
                  'old_string': 'print("old");',
                  'new_string': 'print("new");',
                },
              ),
            ),
            UsageInfo(inputTokens: 120, outputTokens: 45, cacheReadTokens: 60),
          ])
          ..responses.add([
            TextDelta('Updated `lib_main.dart` cleanly.'),
            UsageInfo(inputTokens: 200, outputTokens: 20),
          ]);
        services.agent.llm = llm;

        final bridge = WebSessionBridge(
          services: services,
          clientBuilder: (_, _) => llm,
        );
        addTearDown(bridge.shutdown);

        final notifications = <(String, Map<String, Object?>)>[];
        final doneCompleter = Completer<Map<String, Object?>>();
        final permCompleter = Completer<String>();
        bridge.attachNotifier((method, params) {
          notifications.add((method, params));
          if (method == WebNotification.turnPermissionRequest &&
              !permCompleter.isCompleted) {
            permCompleter.complete(params['requestId']! as String);
          }
          if (method == WebNotification.turnDone &&
              !doneCompleter.isCompleted) {
            doneCompleter.complete(params);
          }
        });

        final boot = await bridge.handleRequest(WebMethod.bootstrap, const {});
        expect(boot['workspaceName'], 'repo');
        expect(boot['providerConnected'], isTrue);
        expect(boot['models']! as List, isNotEmpty);

        // Kick off turn in confirm mode — edit_file should trigger approval.
        final sendRes = await bridge.handleRequest(WebMethod.turnSend, {
          'text': 'Update print statement',
          'approvalMode': 'confirm',
        });
        expect(sendRes['accepted'], isTrue);
        final sessionId = sendRes['sessionId']! as String;
        expect(sessionId, isNotEmpty);

        final reqId = await permCompleter.future.timeout(
          const Duration(seconds: 5),
        );
        await bridge.handleRequest(WebMethod.permissionReply, {
          'requestId': reqId,
          'decision': 'allow',
        });

        final donePayload = await doneCompleter.future.timeout(
          const Duration(seconds: 5),
        );
        expect(donePayload['sessionId'], sessionId);

        // Verify notifications included thinking, tool_result with diff, text, usage.
        expect(
          notifications.any((n) => n.$1 == WebNotification.turnThinking),
          isTrue,
        );
        final toolResultNotif = notifications.firstWhere(
          (n) => n.$1 == WebNotification.turnToolResult,
        );
        expect(toolResultNotif.$2['success'], isTrue);
        final diff = toolResultNotif.$2['diff']! as List;
        expect(diff, isNotEmpty);
        expect(
          File(p.join(services.environment.cwd, 'lib_main.dart'))
              .readAsStringSync(),
          contains('print("new");'),
        );

        // Session must be persisted on disk and reloadable after creating a new session.
        final sessions = SessionStore.listSessions(
          services.environment.sessionsDir,
        );
        expect(sessions.map((s) => s.id.value), contains(sessionId));

        await bridge.handleRequest(WebMethod.sessionCreate, const {});
        expect(bridge.sessionManager.currentSessionId, isNull);

        final loaded = await bridge.handleRequest(WebMethod.sessionLoad, {
          'sessionId': sessionId,
        });
        expect(loaded['sessionId'], sessionId);
        final loadedMsgs = (loaded['messages']! as List)
            .cast<Map<String, Object?>>();
        expect(loadedMsgs.any((m) => m['role'] == 'user'), isTrue);
        final assistantMsg = loadedMsgs.firstWhere(
          (m) => m['role'] == 'assistant',
        );
        expect(assistantMsg['thought'], contains('Inspecting main file'));
        expect(assistantMsg['text'], contains('Updated `lib_main.dart`'));
        final reloadedTools = (assistantMsg['tools']! as List)
            .cast<Map<String, Object?>>();
        expect(reloadedTools.single['diff'], isNotNull);
      },
    );

    test('supports API key submission, OAuth device-code polling, and slash commands', () async {
      final (services, tempDir) = await _createTestServices();
      addTearDown(() async {
        await services.obs.close();
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      // Swap the copilot adapter to a controllable fake DeviceCodeFlow.
      final deviceProgress = StreamController<AuthFlowProgress>.broadcast();
      addTearDown(deviceProgress.close);
      final copilotProvider = services.config.catalogData.providers['copilot'];
      expect(copilotProvider, isNotNull);
      final existing = [
        for (final id in services.config.adapters.registered)
          if (id != copilotProvider!.adapter)
            services.config.adapters.lookup(id)!,
      ];
      services.config.adapters = AdapterRegistry([
        ...existing,
        _FakeDeviceAuthAdapter(
          adapterId: copilotProvider!.adapter,
          progressController: deviceProgress,
        ),
      ]);

      final llm = _QueuedLlmClient();
      final bridge = WebSessionBridge(
        services: services,
        clientBuilder: (_, _) => llm,
      );
      addTearDown(bridge.shutdown);

      final authEvents = <Map<String, Object?>>[];
      bridge.attachNotifier((method, params) {
        if (method == WebNotification.providerAuthProgress) {
          authEvents.add(params);
        }
      });

      // 1. Masked API key flow (Anthropic).
      final apiStart = await bridge.handleRequest(WebMethod.providerAuthStart, {
        'providerId': 'anthropic',
      });
      expect(apiStart['kind'], 'api_key');

      final apiSubmit = await bridge.handleRequest(
        WebMethod.providerAuthSubmit,
        {'providerId': 'anthropic', 'apiKey': 'sk-ant-web-test-123'},
      );
      expect(apiSubmit['ok'], isTrue);
      expect(
        services.config.credentials.getField('anthropic', 'api_key'),
        'sk-ant-web-test-123',
      );

      // 2. OAuth Device Code flow (Copilot).
      final oauthStart = await bridge.handleRequest(
        WebMethod.providerAuthStart,
        {'providerId': 'copilot'},
      );
      expect(oauthStart['kind'], 'device_code');
      expect(oauthStart['userCode'], 'GLUE-4583');
      expect(oauthStart['verificationUri'], 'https://github.com/login/device');

      deviceProgress.add(const AuthFlowPolling());
      deviceProgress.add(
        const AuthFlowSucceeded(fields: {'oauth_token': 'ghu_test_token'}),
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(authEvents.any((e) => e['status'] == 'polling'), isTrue);
      expect(authEvents.any((e) => e['status'] == 'succeeded'), isTrue);
      expect(
        services.config.credentials.getField('copilot', 'oauth_token'),
        'ghu_test_token',
      );

      // 3. Slash commands (/model and /reasoning) + workspace @file search.
      final modelRes = await bridge.handleRequest(WebMethod.commandRun, {
        'command': '/model anthropic/claude-sonnet-5-6',
      });
      expect(modelRes['ok'], isTrue);
      expect(modelRes['activeModel'], 'anthropic/claude-sonnet-5-6');

      final reasonRes = await bridge.handleRequest(WebMethod.commandRun, {
        'command': '/reasoning high',
      });
      expect(reasonRes['ok'], isTrue);
      expect(reasonRes['reasoningEffort'], 'high');

      final filesRes = await bridge.handleRequest(WebMethod.filesSearch, {
        'query': 'main',
      });
      expect(filesRes['files'], contains('lib_main.dart'));
    });

    test('renames active and inactive sessions, runs /rename, and projects untitled preview', () async {
      final (services, tempDir) = await _createTestServices();
      addTearDown(() async {
        await services.obs.close();
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      // Create two saved sessions on disk: one untitled with a user prompt, one active.
      const s1Id = SessionId('1798517000001-1111-alpha1');
      final s1 = SessionStore(
        sessionDir: services.environment.sessionDir(s1Id),
        meta: SessionMeta(
          id: s1Id,
          cwd: services.environment.cwd,
          modelRef: 'anthropic/claude-sonnet-5-6',
          startTime: DateTime.utc(2026, 12, 29, 3, 0),
        ),
      );
      s1.logEvent('user_message', {
        'text': 'Compare Gemma4 vs Qwen4 benchmarks',
      });

      const s2Id = SessionId('1798517000002-2222-beta2');
      final s2 = SessionStore(
        sessionDir: services.environment.sessionDir(s2Id),
        meta: SessionMeta(
          id: s2Id,
          cwd: services.environment.cwd,
          modelRef: 'anthropic/claude-sonnet-5-6',
          startTime: DateTime.utc(2026, 12, 29, 4, 0),
        ),
      );
      s2.logEvent('user_message', {'text': 'Build sidebar treeview'});

      final llm = _QueuedLlmClient();
      final bridge = WebSessionBridge(
        services: services,
        clientBuilder: (_, _) => llm,
      );
      addTearDown(bridge.shutdown);

      // Bootstrap should expose null title + extracted first-prompt preview.
      final boot = await bridge.handleRequest(WebMethod.bootstrap, const {});
      final bootSessions = (boot['sessions']! as List)
          .cast<Map<String, Object?>>();
      final s1Row = bootSessions.firstWhere((r) => r['id'] == s1Id.value);
      expect(s1Row['title'], isNull);
      expect(s1Row['preview'], 'Compare Gemma4 vs Qwen4 benchmarks');

      // Load s2 as active session, then rename INACTIVE s1 by explicit sessionId.
      await bridge.handleRequest(WebMethod.sessionLoad, {
        'sessionId': s2Id.value,
      });
      final renameInactive = await bridge.handleRequest(
        WebMethod.sessionRename,
        {'sessionId': s1Id.value, 'title': 'Model benchmark notes'},
      );
      expect(renameInactive['sessionId'], s1Id.value);
      expect(renameInactive['title'], 'Model benchmark notes');
      final persistedS1 = SessionStore.findSession(
        services.environment.sessionsDir,
        s1Id.value,
      );
      expect(persistedS1?.title, 'Model benchmark notes');
      expect(persistedS1?.titleSource, SessionTitleSource.user);

      // Rename active session via /rename slash command.
      final slashRename = await bridge.handleRequest(WebMethod.commandRun, {
        'command': '/rename Sidebar Treeview Polish',
      });
      expect(slashRename['ok'], isTrue);
      final persistedS2 = SessionStore.findSession(
        services.environment.sessionsDir,
        s2Id.value,
      );
      expect(persistedS2?.title, 'Sidebar Treeview Polish');

      // Delete inactive s1.
      final delRes = await bridge.handleRequest(WebMethod.sessionDelete, {
        'sessionId': s1Id.value,
      });
      expect(delRes['deleted'], isTrue);
      expect(
        SessionStore.findSession(services.environment.sessionsDir, s1Id.value),
        isNull,
      );
    });

    test('lists skills with grouped diagnostics, activates skills, and handles /skills commands', () async {
      final (services, tempDir) = await _createTestServices();
      addTearDown(() async {
        await services.obs.close();
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final cwd = services.environment.cwd;
      final home = services.environment.home;

      // 1. Project skill with full metadata + 2 resources.
      final reviewDir = Directory(p.join(cwd, '.glue', 'skills', 'code-review'))
        ..createSync(recursive: true);
      File(p.join(reviewDir.path, 'SKILL.md')).writeAsStringSync('''
---
name: code-review
description: Thorough pull request review checklist.
license: MIT
compatibility: git >= 2.30
argument-hint: <branch>
allowed-tools: read_file, grep
disable-model-invocation: true
metadata:
  author: helge
---
# Code Review Instructions
Check tests and edge cases.
''');
      final scriptsDir = Directory(p.join(reviewDir.path, 'scripts'))
        ..createSync(recursive: true);
      File(p.join(scriptsDir.path, 'lint.sh')).writeAsStringSync('#!/bin/sh\n');
      final refsDir = Directory(p.join(reviewDir.path, 'references'))
        ..createSync(recursive: true);
      File(p.join(refsDir.path, 'style.md')).writeAsStringSync('# Style\n');

      // 2. User-agents skill with 0 resources (tests ~/ shortening & no-resource suffix).
      final noteDir = Directory(p.join(home, '.agents', 'skills', 'quick-note'))
        ..createSync(recursive: true);
      File(p.join(noteDir.path, 'SKILL.md')).writeAsStringSync('''
---
name: quick-note
description: Capture a terse scratch note.
---
Write concisely.
''');

      // 3. Two broken skills with identical error -> grouped into one cause (count: 2).
      for (final badName in const ['broken-a', 'broken-b']) {
        final badDir = Directory(p.join(cwd, '.glue', 'skills', badName))
          ..createSync(recursive: true);
        File(p.join(badDir.path, 'SKILL.md'))
            .writeAsStringSync('not frontmatter');
      }

      // 4. Warning diagnostic: skill name does not match directory under ~/.agents/skills.
      final warnDir = Directory(
        p.join(home, '.agents', 'skills', 'dir-mismatch'),
      )..createSync(recursive: true);
      File(p.join(warnDir.path, 'SKILL.md')).writeAsStringSync('''
---
name: renamed-skill
description: Valid skill whose name differs from its directory.
---
Body.
''');

      final llm = _QueuedLlmClient();
      final bridge = WebSessionBridge(
        services: services,
        clientBuilder: (_, _) => llm,
      );
      addTearDown(bridge.shutdown);

      final notices = <Map<String, Object?>>[];
      bridge.attachNotifier((method, params) {
        if (method == WebNotification.turnNotice) {
          notices.add(params);
        }
      });

      // skills.list refreshes from disk and returns structured skills + grouped diagnostics.
      final listRes = await bridge.handleRequest(
        WebMethod.skillsList,
        const {},
      );
      final skills = (listRes['skills']! as List).cast<Map<String, Object?>>();
      final reviewSkill = skills.firstWhere((s) => s['name'] == 'code-review');
      expect(reviewSkill['source'], 'project');
      expect(reviewSkill['skillDir'], '~/repo/.glue/skills/code-review');
      expect(reviewSkill['argumentHint'], '<branch>');
      expect(reviewSkill['allowedTools'], ['read_file', 'grep']);
      expect(reviewSkill['license'], 'MIT');
      expect(reviewSkill['compatibility'], 'git >= 2.30');
      expect(reviewSkill['disableModelInvocation'], isTrue);
      expect(reviewSkill['metadata'], {'author': 'helge'});
      final reviewResources = reviewSkill['resources']! as Map<String, Object?>;
      expect(reviewResources['count'], 2);
      expect(
        reviewResources['paths'],
        containsAll(['references/style.md', 'scripts/lint.sh']),
      );

      final noteSkill = skills.firstWhere((s) => s['name'] == 'quick-note');
      expect(noteSkill['source'], 'user-agents');
      expect(noteSkill['skillDir'], '~/.agents/skills/quick-note');

      expect(listRes['errorCount'], 2);
      expect(listRes['warningCount'], 1);
      final diagGroups = (listRes['diagnostics']! as List)
          .cast<Map<String, Object?>>();
      // Errors ordered before warnings; broken-a & broken-b grouped into 1 cause.
      expect(diagGroups.length, 2);
      expect(diagGroups[0]['severity'], 'error');
      expect(diagGroups[0]['code'], 'invalid-skill');
      expect(diagGroups[0]['count'], 2);
      final errItems = (diagGroups[0]['items']! as List)
          .cast<Map<String, Object?>>();
      expect(errItems.map((i) => i['skillName']), ['broken-a', 'broken-b']);
      expect(errItems.first['path'], '~/repo/.glue/skills/broken-a/SKILL.md');

      expect(diagGroups[1]['severity'], 'warning');
      expect(diagGroups[1]['code'], 'skill-name-mismatch');
      expect(diagGroups[1]['count'], 1);
      final warnItems = (diagGroups[1]['items']! as List)
          .cast<Map<String, Object?>>();
      expect(warnItems.single['skillName'], 'renamed-skill');
      expect(
        warnItems.single['path'],
        '~/.agents/skills/dir-mismatch/SKILL.md',
      );

      // skills.activate injects into conversation, logs tool_call + tool_result,
      // and emits the exact 1-line meta row with resource count.
      final actRes = await bridge.handleRequest(WebMethod.skillsActivate, {
        'name': 'code-review',
      });
      expect(actRes['ok'], isTrue);
      expect(actRes['skillName'], 'code-review');
      expect(actRes['resourceCount'], 2);
      expect(
        actRes['message'],
        '✓ skill  code-review  (activated · 2 resources)',
      );
      expect(
        notices.any(
          (n) =>
              n['message'] == '✓ skill  code-review  (activated · 2 resources)',
        ),
        isTrue,
      );
      expect(services.agent.conversation.length, 2);

      final activeSessionId = bridge.sessionManager.currentSessionId!;
      final persisted = SessionStore.loadConversation(
        services.environment.sessionDir(activeSessionId),
      );
      expect(
        persisted.any(
          (e) =>
              e['type'] == 'tool_call' &&
              e['name'] == 'skill' &&
              (e['arguments'] as Map)['name'] == 'code-review',
        ),
        isTrue,
      );
      expect(
        persisted.any(
          (e) =>
              e['type'] == 'tool_result' &&
              (e['content'] as String).contains('# Code Review Instructions'),
        ),
        isTrue,
      );

      // Unknown skill fails cleanly.
      await expectLater(
        bridge.handleRequest(WebMethod.skillsActivate, {'name': 'missing'}),
        throwsA(isA<WebRpcException>()),
      );

      // Slash command `/skills` returns open_skills_modal action + fresh payload.
      final slashOpen = await bridge.handleRequest(WebMethod.commandRun, {
        'command': '/skills',
      });
      expect(slashOpen['ok'], isTrue);
      expect(slashOpen['action'], 'open_skills_modal');
      expect((slashOpen['skills']! as List).length, greaterThanOrEqualTo(3));

      // Slash command `/skills <name>` activates directly without resource suffix when 0 resources.
      final slashActivate = await bridge.handleRequest(WebMethod.commandRun, {
        'command': '/skills quick-note',
      });
      expect(slashActivate['ok'], isTrue);
      expect(slashActivate['message'], '✓ skill  quick-note  (activated)');
      expect(
        notices.any((n) => n['message'] == '✓ skill  quick-note  (activated)'),
        isTrue,
      );

      // Slash command `/skills diagnostics` and `/skills diag` return compact grouped meta block.
      for (final cmd in const ['/skills diagnostics', '/skills diag']) {
        final diagRes = await bridge.handleRequest(WebMethod.commandRun, {
          'command': cmd,
        });
        expect(diagRes['ok'], isTrue);
        expect(diagRes['errorCount'], 2);
        expect(diagRes['warningCount'], 1);
        final msg = diagRes['message']! as String;
        expect(msg, contains('! Skill diagnostics'));
        expect(msg, contains('✗ invalid-skill'));
        expect(msg, contains('(×2)'));
        expect(msg, contains('! skill-name-mismatch'));
      }
    });

    test('exposes live contextBreakdown in bootstrap/session.updated and handles /context', () async {
      final (services, tempDir) = await _createTestServices(
        envVars: const {'ANTHROPIC_API_KEY': 'sk-ant-test'},
      );
      addTearDown(() async {
        await services.obs.close();
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      // Register a deferred tool so deferred counts & savings are non-zero.
      services.deferredTools!.register(
        _FakeMutatingDeferredTool('demo__deploy'),
      );

      final llm = _QueuedLlmClient();
      final bridge = WebSessionBridge(
        services: services,
        clientBuilder: (_, _) => llm,
      );
      addTearDown(bridge.shutdown);

      final sessionUpdates = <Map<String, Object?>>[];
      bridge.attachNotifier((method, params) {
        if (method == WebNotification.sessionUpdated) {
          sessionUpdates.add(params);
        }
      });

      final boot = await bridge.handleRequest(WebMethod.bootstrap, const {});
      final breakdown = boot['contextBreakdown']! as Map<String, Object?>;
      expect(breakdown['baseSystem'], isA<int>());
      expect(breakdown['baseSystem']! as int, greaterThan(0));
      expect(breakdown['guidance'], isA<int>());
      expect(breakdown['skills'], isA<int>());
      expect(breakdown['tools'], isA<int>());
      expect(breakdown['conversation'], 0);
      expect(breakdown['deferredToolCount'], greaterThanOrEqualTo(1));
      expect(breakdown['deferredToolsSaved']! as int, greaterThan(0));
      expect(breakdown['totalSaved']! as int, greaterThan(0));
      expect(breakdown['contextWindow']! as int, greaterThan(0));

      // `/context` returns formatted structured meta notice + live JSON breakdown.
      final ctxRes = await bridge.handleRequest(WebMethod.commandRun, {
        'command': '/context',
      });
      expect(ctxRes['ok'], isTrue);
      final msg = ctxRes['message']! as String;
      expect(msg, contains('Context breakdown'));
      expect(msg, contains('System'));
      expect(msg, contains('Guidance'));
      expect(msg, contains('Skills'));
      expect(msg, contains('Tools'));
      expect(msg, contains('Conversation'));
      expect(msg, contains('✓ Lazy context saved'));
      expect(ctxRes['contextBreakdown'], isA<Map<String, Object?>>());

      // `session.updated` carries contextBreakdown after session.create and /model.
      await bridge.handleRequest(WebMethod.sessionCreate, const {});
      expect(sessionUpdates.any((u) => u['contextBreakdown'] is Map), isTrue);

      sessionUpdates.clear();
      await bridge.handleRequest(WebMethod.commandRun, {
        'command': '/model anthropic/claude-sonnet-5-6',
      });
      expect(sessionUpdates.any((u) => u['contextBreakdown'] is Map), isTrue);
    });

    test('unwraps call_tool target name/arguments in permission prompts and tool summaries', () async {
      final (services, tempDir) = await _createTestServices(
        envVars: const {'ANTHROPIC_API_KEY': 'sk-ant-test'},
      );
      addTearDown(() async {
        await services.obs.close();
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final deferredTool = _FakeMutatingDeferredTool('demo__deploy');
      final catalog = services.deferredTools!;
      catalog.register(deferredTool);
      services.agent.tools['tool_search'] = ToolSearchTool(catalog);
      services.agent.tools['call_tool'] = CallTool(catalog);

      final llm = _QueuedLlmClient()
        ..responses.add([
          ToolCallComplete(
            ToolCall(
              id: const ToolCallId('tc-search-1'),
              name: 'tool_search',
              arguments: const {'query': 'deploy'},
            ),
          ),
          ToolCallComplete(
            ToolCall(
              id: const ToolCallId('tc-call-1'),
              name: 'call_tool',
              arguments: const {
                'name': 'demo__deploy',
                'arguments': {'command': 'deploy prod'},
              },
            ),
          ),
          UsageInfo(inputTokens: 150, outputTokens: 30),
        ])
        ..responses.add([
          TextDelta('Deployment completed.'),
          UsageInfo(inputTokens: 210, outputTokens: 15),
        ]);
      services.agent.llm = llm;

      final bridge = WebSessionBridge(
        services: services,
        clientBuilder: (_, _) => llm,
      );
      addTearDown(bridge.shutdown);

      final notifications = <(String, Map<String, Object?>)>[];
      final permCompleter = Completer<Map<String, Object?>>();
      final doneCompleter = Completer<Map<String, Object?>>();
      bridge.attachNotifier((method, params) {
        notifications.add((method, params));
        if (method == WebNotification.turnPermissionRequest &&
            !permCompleter.isCompleted) {
          permCompleter.complete(params);
        }
        if (method == WebNotification.turnDone && !doneCompleter.isCompleted) {
          doneCompleter.complete(params);
        }
      });

      final sendRes = await bridge.handleRequest(WebMethod.turnSend, {
        'text': 'Deploy to prod',
        'approvalMode': 'confirm',
      });
      final sessionId = sendRes['sessionId']! as String;

      // Only call_tool(demo__deploy) should prompt (tool_search is safe),
      // and the prompt must expose the real target tool name + inner args.
      final permReq = await permCompleter.future.timeout(
        const Duration(seconds: 5),
      );
      expect(permReq['name'], 'demo__deploy');
      expect(permReq['summary'], 'deploy prod');
      expect(permReq['arguments'], {'command': 'deploy prod'});

      await bridge.handleRequest(WebMethod.permissionReply, {
        'requestId': permReq['requestId']! as String,
        'decision': 'allow',
      });

      final donePayload = await doneCompleter.future.timeout(
        const Duration(seconds: 5),
      );
      expect(donePayload['contextBreakdown'], isA<Map<String, Object?>>());
      expect(deferredTool.lastArgs, {'command': 'deploy prod'});

      final toolStarts = notifications
          .where((n) => n.$1 == WebNotification.turnToolStart)
          .map((n) => n.$2)
          .toList();
      final searchStart = toolStarts.firstWhere(
        (t) => t['callId'] == 'tc-search-1',
      );
      expect(searchStart['name'], 'tool_search');
      expect(searchStart['summary'], '"deploy"');

      final callStart = toolStarts.firstWhere(
        (t) => t['callId'] == 'tc-call-1',
      );
      expect(callStart['name'], 'call_tool');
      expect(callStart['targetName'], 'demo__deploy');
      expect(callStart['targetSummary'], 'deploy prod');
      expect(callStart['summary'], 'demo__deploy · deploy prod');

      // Persisted transcript reload preserves targetName + targetSummary.
      await bridge.handleRequest(WebMethod.sessionCreate, const {});
      final loaded = await bridge.handleRequest(WebMethod.sessionLoad, {
        'sessionId': sessionId,
      });
      expect(loaded['contextBreakdown'], isA<Map<String, Object?>>());
      final loadedMsgs = (loaded['messages']! as List)
          .cast<Map<String, Object?>>();
      final assistantMsg = loadedMsgs.firstWhere(
        (m) => m['role'] == 'assistant',
      );
      final replayedTools = (assistantMsg['tools']! as List)
          .cast<Map<String, Object?>>();
      final replayedCall = replayedTools.firstWhere(
        (t) => t['id'] == 'tc-call-1',
      );
      expect(replayedCall['targetName'], 'demo__deploy');
      expect(replayedCall['targetSummary'], 'deploy prod');
      expect(replayedCall['arg'], 'demo__deploy · deploy prod');
    });

    test('turn.send decodes multimodal base64 images into ImageParts, stores lightweight metadata, and rejects invalid/oversized payloads', () async {
      final (services, tempDir) = await _createTestServices(
        envVars: const {'ANTHROPIC_API_KEY': 'sk-ant-test'},
      );
      addTearDown(() async {
        await services.obs.close();
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final llm = _QueuedLlmClient()
        ..responses.add([
          TextDelta('I see a 1x1 PNG screenshot.'),
          UsageInfo(inputTokens: 90, outputTokens: 15),
        ]);
      services.agent.llm = llm;

      final bridge = WebSessionBridge(
        services: services,
        clientBuilder: (_, _) => llm,
      );
      addTearDown(bridge.shutdown);

      final doneCompleter = Completer<Map<String, Object?>>();
      bridge.attachNotifier((method, params) {
        if (method == WebNotification.turnDone && !doneCompleter.isCompleted) {
          doneCompleter.complete(params);
        }
      });

      // 1. Reject unsupported MIME type cleanly.
      await expectLater(
        bridge.handleRequest(WebMethod.turnSend, {
          'text': 'Check this file',
          'images': [
            {
              'mimeType': 'image/svg+xml',
              'data': base64Encode(utf8.encode('<svg/>')),
              'name': 'bad.svg',
            },
          ],
        }),
        throwsA(
          isA<WebRpcException>().having(
            (e) => e.message,
            'message',
            contains('Unsupported image MIME type'),
          ),
        ),
      );

      // 2. Reject >4 images cleanly.
      final tinyPng = <int>[137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 0];
      final tinyPngB64 = base64Encode(tinyPng);
      await expectLater(
        bridge.handleRequest(WebMethod.turnSend, {
          'text': 'Too many images',
          'images': [
            for (var i = 0; i < 5; i++)
              {'mimeType': 'image/png', 'data': tinyPngB64, 'name': '$i.png'},
          ],
        }),
        throwsA(
          isA<WebRpcException>().having(
            (e) => e.message,
            'message',
            contains('At most 4 images'),
          ),
        ),
      );

      // 3. Reject oversized (>10 MB) image payload cleanly.
      final oversizedB64 = 'A' * (((10 * 1024 * 1024 + 2) ~/ 3) * 4 + 256);
      await expectLater(
        bridge.handleRequest(WebMethod.turnSend, {
          'text': 'Huge image',
          'images': [
            {'mimeType': 'image/png', 'data': oversizedB64, 'name': 'huge.png'},
          ],
        }),
        throwsA(
          isA<WebRpcException>().having(
            (e) => e.message,
            'message',
            contains('10 MB'),
          ),
        ),
      );

      // 4. Valid multimodal turn forwards [TextPart, ImagePart] to AgentCore
      // and records lightweight metadata (without raw base64) in JSONL + live state.
      final sendRes = await bridge.handleRequest(WebMethod.turnSend, {
        'text': 'Describe this mockup',
        'images': [
          {'mimeType': 'image/png', 'data': tinyPngB64, 'name': 'mockup.png'},
        ],
      });
      expect(sendRes['accepted'], isTrue);
      expect(sendRes['userMessageIndex'], 0);
      final sessionId = sendRes['sessionId']! as String;

      await doneCompleter.future.timeout(const Duration(seconds: 5));

      expect(llm.capturedMessages, isNotEmpty);
      final sentUserMsg = llm.capturedMessages.first.firstWhere(
        (m) => m.role == Role.user,
      );
      expect(sentUserMsg.contentParts, isNotNull);
      expect(sentUserMsg.contentParts!.length, 2);
      expect(sentUserMsg.contentParts![0], isA<TextPart>());
      expect(
        (sentUserMsg.contentParts![0] as TextPart).text,
        'Describe this mockup',
      );
      expect(sentUserMsg.contentParts![1], isA<ImagePart>());
      final imgPart = sentUserMsg.contentParts![1] as ImagePart;
      expect(imgPart.mimeType, 'image/png');
      expect(imgPart.bytes, tinyPng);

      // Persisted JSONL has canonical lightweight metadata + sidecar blob path (no raw base64).
      final sessionDir = services.environment.sessionDir(SessionId(sessionId));
      final rawEvents = SessionStore.loadConversation(sessionDir);
      final userEvent = rawEvents.firstWhere(
        (e) => e['type'] == 'user_message',
      );
      final persistedImages = (userEvent['images']! as List)
          .cast<Map<String, dynamic>>();
      expect(persistedImages.single['name'], 'mockup.png');
      expect(persistedImages.single['mime_type'], 'image/png');
      expect(persistedImages.single['bytes'], tinyPng.length);
      expect(persistedImages.single['path'], startsWith('attachments/'));
      expect(persistedImages.single.containsKey('data'), isFalse);

      // Attachment blob is persisted on disk with exact bytes.
      final blobFile = File(
        p.join(sessionDir, persistedImages.single['path']! as String),
      );
      expect(blobFile.existsSync(), isTrue);
      expect(blobFile.readAsBytesSync(), tinyPng);

      // turn.send response, bootstrap, and reloaded transcript all include the authenticated URL.
      final sendImgs = (sendRes['images']! as List)
          .cast<Map<String, Object?>>();
      expect(
        sendImgs.single['url'],
        startsWith('/sessions/$sessionId/attachments/'),
      );

      final boot = await bridge.handleRequest(WebMethod.bootstrap, const {});
      final bootUser = (boot['messages']! as List)
          .cast<Map<String, Object?>>()
          .firstWhere((m) => m['role'] == 'user');
      expect(bootUser['userMessageIndex'], 0);
      final bootImgs = (bootUser['images']! as List)
          .cast<Map<String, Object?>>();
      expect(bootImgs, hasLength(1));
      expect(bootImgs.single['url'], sendImgs.single['url']);

      await bridge.handleRequest(WebMethod.sessionCreate, const {});
      final reloaded = await bridge.handleRequest(WebMethod.sessionLoad, {
        'sessionId': sessionId,
      });
      final reloadedUser = (reloaded['messages']! as List)
          .cast<Map<String, Object?>>()
          .firstWhere((m) => m['role'] == 'user');
      expect(reloadedUser['userMessageIndex'], 0);
      final reloadedImgs = (reloadedUser['images']! as List)
          .cast<Map<String, Object?>>();
      expect(reloadedImgs.single['name'], 'mockup.png');
      expect(reloadedImgs.single['bytes'], tinyPng.length);
      expect(reloadedImgs.single['url'], sendImgs.single['url']);

      // Reloaded agent conversation rehydrated the actual ImagePart.
      final rehydratedUser = services.agent.conversation.firstWhere(
        (m) => m.role == Role.user,
      );
      expect(
        rehydratedUser.contentParts?.whereType<ImagePart>().single.bytes,
        tinyPng,
      );
    });

    test('session.fork branches at userMessageIndex, updates state, and preserves source session', () async {
      final (services, tempDir) = await _createTestServices(
        envVars: const {'ANTHROPIC_API_KEY': 'sk-ant-test'},
      );
      addTearDown(() async {
        await services.obs.close();
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final llm = _QueuedLlmClient()
        ..responses.add([
          TextDelta('First reply.'),
          UsageInfo(inputTokens: 50, outputTokens: 10),
        ])
        ..responses.add([
          TextDelta('Second reply.'),
          UsageInfo(inputTokens: 80, outputTokens: 12),
        ]);
      services.agent.llm = llm;

      final bridge = WebSessionBridge(
        services: services,
        clientBuilder: (_, _) => llm,
      );
      addTearDown(bridge.shutdown);

      Completer<Map<String, Object?>> doneCompleter = Completer();
      final sessionUpdates = <Map<String, Object?>>[];
      bridge.attachNotifier((method, params) {
        if (method == WebNotification.turnDone && !doneCompleter.isCompleted) {
          doneCompleter.complete(params);
        }
        if (method == WebNotification.sessionUpdated) {
          sessionUpdates.add(params);
        }
      });

      // Turn 0
      final firstSend = await bridge.handleRequest(WebMethod.turnSend, {
        'text': 'First question',
      });
      final origSessionId = firstSend['sessionId']! as String;
      await doneCompleter.future.timeout(const Duration(seconds: 5));

      // Turn 1
      doneCompleter = Completer();
      await bridge.handleRequest(WebMethod.turnSend, {
        'text': 'Second question to branch from',
      });
      await doneCompleter.future.timeout(const Duration(seconds: 5));

      // Fork from userMessageIndex 1 (keeps turn 0, returns turn 1 as draftText).
      sessionUpdates.clear();
      final forked = await bridge.handleRequest(WebMethod.sessionFork, {
        'userMessageIndex': 1,
      });
      final forkedId = forked['sessionId']! as String;
      expect(forkedId, isNot(origSessionId));
      expect(forked['forkedFrom'], origSessionId);
      expect(forked['draftText'], 'Second question to branch from');
      expect((forked['session']! as Map)['id'], forkedId);
      expect(forked['checkpoints'], isA<List<Object?>>());
      expect(forked['contextBreakdown'], isA<Map<String, Object?>>());

      final forkedMsgs = (forked['messages']! as List)
          .cast<Map<String, Object?>>();
      final userMsgs = forkedMsgs.where((m) => m['role'] == 'user').toList();
      expect(userMsgs.length, 1);
      expect(userMsgs.single['text'], 'First question');
      expect(userMsgs.single['userMessageIndex'], 0);
      expect(
        forkedMsgs.any(
          (m) => m['role'] == 'assistant' && m['text'] == 'First reply.',
        ),
        isTrue,
      );
      expect(forkedMsgs.any((m) => m['text'] == 'Second reply.'), isFalse);

      // Broadcast session.updated included the forked session and sessions list.
      expect(sessionUpdates.any((u) => u['sessionId'] == forkedId), isTrue);

      // Original session remains untouched on disk with both turns.
      final origEvents = SessionStore.loadConversation(
        services.environment.sessionDir(SessionId(origSessionId)),
      );
      expect(origEvents.where((e) => e['type'] == 'user_message').length, 2);

      // Out-of-range userMessageIndex fails cleanly.
      await expectLater(
        bridge.handleRequest(WebMethod.sessionFork, {'userMessageIndex': 9}),
        throwsA(isA<WebRpcException>()),
      );
    });

    test('session.list with query matches persisted transcript text and returns matchSnippet', () async {
      final (services, tempDir) = await _createTestServices();
      addTearDown(() async {
        await services.obs.close();
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      const s1Id = SessionId('1798517100001-1111-find01');
      final s1 = SessionStore(
        sessionDir: services.environment.sessionDir(s1Id),
        meta: SessionMeta(
          id: s1Id,
          cwd: services.environment.cwd,
          modelRef: 'anthropic/claude-sonnet-5-6',
          title: 'Database Migration Notes',
          startTime: DateTime.utc(2026, 12, 29, 5, 0),
        ),
      );
      s1.logEvent('user_message', {
        'text': 'How do we handle connection pooling?',
      });
      s1.logEvent('assistant_message', {
        'text': 'Enable PgBouncer transaction pooling with statement_cache_size set to zero.',
      });

      const s2Id = SessionId('1798517100002-2222-find02');
      final s2 = SessionStore(
        sessionDir: services.environment.sessionDir(s2Id),
        meta: SessionMeta(
          id: s2Id,
          cwd: services.environment.cwd,
          modelRef: 'anthropic/claude-sonnet-5-6',
          title: 'CSS Layout Polish',
          startTime: DateTime.utc(2026, 12, 29, 6, 0),
        ),
      );
      s2.logEvent('user_message', {'text': 'Tighten sidebar spacing'});
      s2.logEvent('assistant_message', {'text': 'Updated padding tokens.'});

      final bridge = WebSessionBridge(
        services: services,
        clientBuilder: (_, _) => _QueuedLlmClient(),
      );
      addTearDown(bridge.shutdown);

      // Search for phrase appearing ONLY inside assistant_message of s1.
      final res = await bridge.handleRequest(WebMethod.sessionList, {
        'query': 'pgbouncer',
      });
      final matches = (res['sessions']! as List).cast<Map<String, Object?>>();
      expect(matches.length, 1);
      expect(matches.single['id'], s1Id.value);
      expect(
        matches.single['matchSnippet'],
        contains('PgBouncer transaction pooling'),
      );

      // Metadata match by title still works without reading unrelated sessions.
      final metaRes = await bridge.handleRequest(WebMethod.sessionList, {
        'query': 'CSS Layout',
      });
      final metaMatches = (metaRes['sessions']! as List)
          .cast<Map<String, Object?>>();
      expect(metaMatches.map((m) => m['id']), [s2Id.value]);
    });

    test('turn.rewind and /rewind restore workspace files via TurnCheckpointTracker and update checkpoints', () async {
      final (services, tempDir) = await _createTestServices(
        envVars: const {'ANTHROPIC_API_KEY': 'sk-ant-test'},
      );
      addTearDown(() async {
        await services.obs.close();
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final mainPath = p.join(services.environment.cwd, 'lib_main.dart');
      final createdPath = p.join(services.environment.cwd, 'created.txt');

      final llm = _QueuedLlmClient()
        // Turn 1: edit lib_main.dart ("old" -> "v1")
        ..responses.add([
          ToolCallComplete(
            ToolCall(
              id: const ToolCallId('tc-cp-1'),
              name: 'edit_file',
              arguments: {
                'path': mainPath,
                'old_string': 'print("old");',
                'new_string': 'print("v1");',
              },
            ),
          ),
          UsageInfo(inputTokens: 100, outputTokens: 20),
        ])
        ..responses.add([
          TextDelta('Applied v1 edit.'),
          UsageInfo(inputTokens: 120, outputTokens: 10),
        ])
        // Turn 2: edit lib_main.dart ("v1" -> "v2") and create created.txt
        ..responses.add([
          ToolCallComplete(
            ToolCall(
              id: const ToolCallId('tc-cp-2'),
              name: 'edit_file',
              arguments: {
                'path': mainPath,
                'old_string': 'print("v1");',
                'new_string': 'print("v2");',
              },
            ),
          ),
          ToolCallComplete(
            ToolCall(
              id: const ToolCallId('tc-cp-3'),
              name: 'write_file',
              arguments: {'path': createdPath, 'content': 'fresh file\n'},
            ),
          ),
          UsageInfo(inputTokens: 150, outputTokens: 25),
        ])
        ..responses.add([
          TextDelta('Applied v2 and created file.'),
          UsageInfo(inputTokens: 180, outputTokens: 10),
        ]);
      services.agent.llm = llm;

      final bridge = WebSessionBridge(
        services: services,
        clientBuilder: (_, _) => llm,
      );
      addTearDown(bridge.shutdown);

      Completer<Map<String, Object?>> doneCompleter = Completer();
      final notices = <Map<String, Object?>>[];
      final sessionUpdates = <Map<String, Object?>>[];
      bridge.attachNotifier((method, params) {
        if (method == WebNotification.turnDone && !doneCompleter.isCompleted) {
          doneCompleter.complete(params);
        }
        if (method == WebNotification.turnNotice) notices.add(params);
        if (method == WebNotification.sessionUpdated) {
          sessionUpdates.add(params);
        }
      });

      // Execute Turn 1 (auto approval) -> checkpoint #1.
      await bridge.handleRequest(WebMethod.turnSend, {
        'text': 'Change to v1',
        'approvalMode': 'auto',
      });
      final done1 = await doneCompleter.future.timeout(
        const Duration(seconds: 5),
      );
      final cps1 = (done1['checkpoints']! as List).cast<Map<String, Object?>>();
      expect(cps1.length, 1);
      expect(cps1.single['id'], 1);
      expect(File(mainPath).readAsStringSync(), contains('print("v1");'));

      // Execute Turn 2 (auto approval) -> checkpoint #2.
      doneCompleter = Completer();
      await bridge.handleRequest(WebMethod.turnSend, {
        'text': 'Change to v2 and add created.txt',
        'approvalMode': 'auto',
      });
      final done2 = await doneCompleter.future.timeout(
        const Duration(seconds: 5),
      );
      final cps2 = (done2['checkpoints']! as List).cast<Map<String, Object?>>();
      expect(cps2.length, 2);
      expect(File(mainPath).readAsStringSync(), contains('print("v2");'));
      expect(File(createdPath).existsSync(), isTrue);

      // `/rewind list` lists both checkpoints cleanly.
      final listCmd = await bridge.handleRequest(WebMethod.commandRun, {
        'command': '/rewind list',
      });
      expect(listCmd['ok'], isTrue);
      expect(listCmd['message']! as String, contains('#2'));
      expect(listCmd['message']! as String, contains('#1'));

      // `turn.rewind` without checkpointId rewinds latest (#2):
      // restores lib_main.dart to v1 and deletes created.txt.
      notices.clear();
      sessionUpdates.clear();
      final rewindLatest = await bridge.handleRequest(
        WebMethod.turnRewind,
        const {},
      );
      expect(rewindLatest['ok'], isTrue);
      expect(rewindLatest['checkpointId'], 2);
      expect(File(mainPath).readAsStringSync(), contains('print("v1");'));
      expect(File(createdPath).existsSync(), isFalse);
      final remainingAfterFirst = (rewindLatest['checkpoints']! as List)
          .cast<Map<String, Object?>>();
      expect(remainingAfterFirst.length, 1);
      expect(remainingAfterFirst.single['id'], 1);
      expect(
        notices.any(
          (n) => (n['message'] as String).contains('Rewound to checkpoint #2'),
        ),
        isTrue,
      );
      expect(
        sessionUpdates.any((u) => (u['checkpoints'] as List?)?.length == 1),
        isTrue,
      );

      // `/rewind 1` rewinds checkpoint #1 back to "old" and clears checkpoints.
      final slashRewind = await bridge.handleRequest(WebMethod.commandRun, {
        'command': '/rewind 1',
      });
      expect(slashRewind['ok'], isTrue);
      expect(File(mainPath).readAsStringSync(), contains('print("old");'));
      expect(slashRewind['checkpoints']! as List, isEmpty);

      // Bootstrap reflects empty checkpoints now.
      final bootAfter = await bridge.handleRequest(
        WebMethod.bootstrap,
        const {},
      );
      expect(bootAfter['checkpoints']! as List, isEmpty);

      // `/rewind` when empty returns a clean failure message.
      final emptyRewind = await bridge.handleRequest(WebMethod.commandRun, {
        'command': '/rewind',
      });
      expect(emptyRewind['ok'], isFalse);
      expect(
        emptyRewind['message']! as String,
        contains('No file-edit checkpoints'),
      );
    });
  });
}
