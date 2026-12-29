import 'dart:io';

import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:test/test.dart';

void main() {
  group('ServiceLocator.create', () {
    test('BUG-002: does not create an empty session directory on startup '
        '(so --resume does not leave a stale empty session behind)', () async {
      final tempDir = Directory.systemTemp.createTempSync(
        'service_locator_bug002_',
      );
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final env = Environment.test(
        home: tempDir.path,
        cwd: tempDir.path,
        vars: {'ANTHROPIC_API_KEY': 'sk-test-fake-for-validation'},
      );
      env.ensureDirectories();

      // Represents the user's real work they want to resume.
      final realMeta = SessionMeta(
        id: const SessionId('pre-existing-session'),
        cwd: env.cwd,
        modelRef: 'anthropic/claude-sonnet-4-6',
        startTime: DateTime.now().subtract(const Duration(hours: 1)),
      );
      final realStore = SessionStore(
        sessionDir: env.sessionDir(realMeta.id),
        meta: realMeta,
      );
      realStore.logEvent('user_message', {'text': 'real user work'});

      expect(SessionStore.listSessions(env.sessionsDir).map((s) => s.id), [
        'pre-existing-session',
      ]);

      final services = await ServiceLocator.create(environment: env);
      addTearDown(() async => services.obs.close());

      // After ServiceLocator.create(), no new session directory should
      // have been written to disk. The SessionStore should be created
      // lazily — either when the user resumes an existing session or
      // when they send their first message in a new session.
      expect(
        SessionStore.listSessions(env.sessionsDir).map((s) => s.id).toList(),
        ['pre-existing-session'],
        reason:
            'ServiceLocator must not eagerly persist an empty session; '
            'doing so makes --continue pick up the empty session instead '
            'of the real one when --resume is used.',
      );
      expect(services.obs.sinkCount, 1);
      expect(services.obs.autoFlushEnabled, isFalse);
    });

    test(
      'installs OTEL exporter and enables auto-flush when configured',
      () async {
        final tempDir = Directory.systemTemp.createTempSync(
          'service_locator_otel_',
        );
        addTearDown(() => tempDir.deleteSync(recursive: true));

        final env = Environment.test(
          home: tempDir.path,
          cwd: tempDir.path,
          vars: {
            'ANTHROPIC_API_KEY': 'sk-test-fake-for-validation',
            'OTEL_EXPORTER_OTLP_ENDPOINT':
                'https://collector.example.test/root',
            'OTEL_EXPORTER_OTLP_HEADERS': 'Authorization=Bearer%20sink-test',
            'OTEL_SERVICE_NAME': 'glue-service-locator-test',
            'OTEL_RESOURCE_ATTRIBUTES': 'deployment.environment=test,openinference.project.name=service-locator',
          },
        );
        env.ensureDirectories();

        final services = await ServiceLocator.create(environment: env);
        addTearDown(() async => services.obs.close());

        // FileSink is always present; OTEL adds a second sink and turns on the
        // background flush timer so completed spans get exported periodically.
        expect(services.obs.sinkCount, 2);
        expect(services.obs.autoFlushEnabled, isTrue);
      },
    );

    test(
      'queues a startup warning notice when local models.yaml fails to parse',
      () async {
        final tempDir = Directory.systemTemp.createTempSync(
          'service_locator_bad_models_',
        );
        addTearDown(() => tempDir.deleteSync(recursive: true));

        final env = Environment.test(
          home: tempDir.path,
          cwd: tempDir.path,
          vars: {'ANTHROPIC_API_KEY': 'sk-test-fake-for-validation'},
        );
        env.ensureDirectories();
        File(env.modelsYamlPath).writeAsStringSync('''
providers:
  malm:
    base_url: http://127.0.0.1:7420/v1
''');

        final services = await ServiceLocator.create(environment: env);
        addTearDown(() async => services.obs.close());

        expect(
          services.config.localCatalogError,
          contains('adapter is required'),
        );
        // Replace LLM with a stub so run() drains startup notices without
        // hitting the network.
        services.agent.llm = _EmptyLlm();
        final events = await services.agent.run('hi').toList();
        final notices = events.whereType<AgentNotice>().toList();
        expect(notices, hasLength(1));
        expect(notices.single.kind, 'warning');
        expect(notices.single.message, contains('adapter is required'));
      },
    );
  });
}

class _EmptyLlm implements LlmClient {
  @override
  Stream<LlmChunk> stream(List<Message> messages, {List<Tool>? tools}) async* {}
}
