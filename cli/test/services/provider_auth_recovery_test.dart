import 'dart:io';

import 'package:glue/glue.dart';
import 'package:glue/src/app/startup_banner.dart';
import 'package:glue/src/services/conversation_settings_controller.dart';
import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:glue_strategies/glue_strategies.dart';
import 'package:test/test.dart';

class _LiveStubLlm implements LlmClient {
  _LiveStubLlm(this.apiKeySnapshot);
  final String? apiKeySnapshot;

  @override
  Stream<LlmChunk> stream(List<Message> messages, {List<Tool>? tools}) async* {
    yield TextDelta('ok:$apiKeySnapshot');
  }
}

void main() {
  group('Interactive missing/expired credential recovery', () {
    late Directory tmpDir;
    late Environment env;

    setUp(() {
      tmpDir = Directory.systemTemp.createTempSync('glue_auth_recovery_');
      env = Environment.test(home: tmpDir.path, cwd: tmpDir.path)
        ..ensureDirectories();
    });

    tearDown(() => tmpDir.deleteSync(recursive: true));

    test('ServiceLocator boots with UnconfiguredLlmClient when requireCredentials is false', () async {
      File(env.configYamlPath)
          .writeAsStringSync('active_model: openai/gpt-5.6-sol\n');

      // Headless/strict still fails fast with ConfigError.
      await expectLater(
        ServiceLocator.create(environment: env, requireCredentials: true),
        throwsA(isA<ConfigError>()),
      );

      // Interactive mode boots cleanly without crashing.
      final services = await ServiceLocator.create(
        environment: env,
        requireCredentials: false,
      );
      addTearDown(() async => services.obs.close());

      expect(services.agent.llm, isA<UnconfiguredLlmClient>());
      final unconfigured = services.agent.llm as UnconfiguredLlmClient;
      expect(unconfigured.providerId, 'openai');
      expect(unconfigured.envVar, 'OPENAI_API_KEY');
      expect(unconfigured.connectedProviders, contains('ollama'));

      final banner = buildStartupBanner(
        modelId: services.config.activeModel.modelId,
        shortenedCwd: '~/project',
        config: services.config,
        llm: services.agent.llm,
      );
      expect(banner, contains('Not connected to "openai"'));
      expect(banner, contains('/provider add openai'));
      expect(banner, contains('ollama'));

      // Sending a prompt before connecting yields a clean AgentError without
      // hitting the network.
      final events = await services.agent.run('hello').toList();
      final err = events.whereType<AgentError>().single;
      expect(err.error, isA<ProviderAuthException>());
      expect(err.error.toString(), contains('/provider add openai'));
    });

    test('refreshActiveProvider hot-reloads agent.llm on connect, key rotation, and disconnect', () {
      final creds = CredentialStore(path: env.credentialsPath, env: const {});
      var cfg = GlueConfig(
        activeModel: ModelRef.parse('openai/gpt-5.6-sol'),
        catalogData: bundledCatalog,
        credentials: creds,
        adapters: buildProviderAdapters(credentialStore: creds),
      );
      final agent = AgentCore(
        llm: cfg.buildUnconfiguredClient(),
        tools: const {},
        modelId: cfg.activeModel.modelId,
      );
      final session = SessionManager(environment: env);
      final controller = ConversationSettingsController(
        configGetter: () => cfg,
        configSetter: (next) => cfg = next,
        modelIdSetter: (_) {},
        agent: agent,
        session: session,
        systemPrompt: 'sys',
        configWriter: ConversationConfigWriter(env.configYamlPath),
        clientBuilder: (config, _) =>
            _LiveStubLlm(config.resolveProvider(config.activeModel).apiKey),
      );

      expect(agent.llm, isA<UnconfiguredLlmClient>());

      // 1. User runs `/provider add openai` -> agent.llm swaps to live client!
      creds.setFields('openai', {'api_key': 'sk-first'});
      final connectMsg = controller.refreshActiveProvider('openai');
      expect(connectMsg, contains('ready'));
      expect(agent.llm, isA<_LiveStubLlm>());
      expect((agent.llm as _LiveStubLlm).apiKeySnapshot, 'sk-first');

      // 2. Key expires -> user re-runs `/provider add openai` with new key.
      creds.setFields('openai', {'api_key': 'sk-rotated'});
      controller.refreshActiveProvider('openai');
      expect((agent.llm as _LiveStubLlm).apiKeySnapshot, 'sk-rotated');

      // 3. User runs `/provider remove openai` -> falls back to UnconfiguredLlmClient.
      creds.remove('openai');
      final disconnectMsg = controller.refreshActiveProvider('openai');
      expect(disconnectMsg, contains('disconnected'));
      expect(agent.llm, isA<UnconfiguredLlmClient>());

      // 4. Unrelated provider changes leave active client untouched.
      expect(controller.refreshActiveProvider('anthropic'), isEmpty);
    });
  });
}
