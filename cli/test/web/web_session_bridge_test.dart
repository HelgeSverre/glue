import 'dart:async';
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

  @override
  Stream<LlmChunk> stream(List<Message> messages, {List<Tool>? tools}) async* {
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
  });
}
