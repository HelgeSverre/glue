/// Slash command dispatch (`/model`, `/reasoning`, `/skills`, `/context`,
/// `/compact`, `/rewind`, `/rename`, `/provider`) and background session title
/// generation for the Glue Web UI.
library;

import 'package:glue/src/services/conversation_settings_controller.dart';
import 'package:glue/src/ui/skills_docked_panel.dart';
import 'package:glue/src/web/web_provider_auth.dart';
import 'package:glue/src/web/web_session_view.dart';
import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:glue_server/glue_server.dart';
import 'package:path/path.dart' as p;

/// Executes Web UI slash commands against the live harness state.
class WebSlashCommandHandler {
  WebSlashCommandHandler({
    required this.services,
    required this.configGetter,
    required this.settingsGetter,
    required this.sessionManagerGetter,
    required this.providerAuth,
    required this.usageStatsGetter,
    required this.usagePayloadBuilder,
    this.contextBreakdownBuilder,
    required this.isBusyGetter,
    required this.ensureSessionStore,
    required this.listSkills,
    required this.activateSkill,
    required this.rewindTurn,
    required this.broadcast,
  });

  final AppServices services;
  final GlueConfig Function() configGetter;
  final ConversationSettingsController Function() settingsGetter;
  final SessionManager Function() sessionManagerGetter;
  final WebProviderAuthController providerAuth;
  final UsageStats Function() usageStatsGetter;
  final Map<String, Object?> Function() usagePayloadBuilder;
  final Map<String, Object?> Function()? contextBreakdownBuilder;
  final bool Function() isBusyGetter;
  final void Function() ensureSessionStore;
  final Map<String, Object?> Function() listSkills;
  final Future<Map<String, Object?>> Function(String name) activateSkill;
  final Future<Map<String, Object?>> Function({int? checkpointId}) rewindTurn;
  final void Function(String method, Map<String, Object?> params) broadcast;

  Future<Map<String, Object?>> run(Map<String, Object?> params) async {
    final raw = (params['command'] as String? ?? '').trim();
    if (!raw.startsWith('/')) {
      throw const WebRpcException(
        JsonRpcErrorCode.invalidParams,
        'Command must start with /',
      );
    }
    final parts = raw.substring(1).trim().split(RegExp(r'\s+'));
    final cmd = parts.first.toLowerCase();
    final args = parts.length > 1 ? parts.sublist(1) : const <String>[];

    switch (cmd) {
      case 'model':
        return _runModel(args);
      case 'reasoning':
        return _runReasoning(args);
      case 'context':
        return _runContext();
      case 'compact':
        return _runCompact(args);
      case 'rewind':
        return _runRewind(args);
      case 'provider':
        return _runProvider(args);
      case 'rename':
        return _runRename(args);
      case 'skills':
        return _runSkills(args);
      default:
        return {
          'ok': false,
          'message':
              'Unknown command "/$cmd". Try /model, /reasoning, /skills, /context, /compact, /rewind, /rename, or /provider.',
        };
    }
  }

  Map<String, Object?> _contextBreakdownPayload() =>
      contextBreakdownBuilder?.call() ??
      serializeContextBreakdown(services: services, config: configGetter());

  Map<String, Object?> _runContext() {
    final config = configGetter();
    final breakdown = buildWebContextBreakdown(
      services: services,
      config: config,
    );
    final message = formatContextBreakdown(
      breakdown,
      modelLabel: config.activeModel.toString(),
    );
    return {
      'ok': true,
      'message': message,
      'contextBreakdown': breakdown.toJson(),
      'usage': usagePayloadBuilder(),
    };
  }

  Future<Map<String, Object?>> _runSkills(List<String> args) async {
    final target = args.join(' ').trim();
    if (target.isEmpty) {
      final payload = listSkills();
      return {'ok': true, 'action': 'open_skills_modal', ...payload};
    }
    final lower = target.toLowerCase();
    if (lower == 'diagnostics' || lower == 'diag') {
      final payload = listSkills();
      final message = formatGroupedSkillDiagnostics(
        services.skillRuntime.registry.diagnostics(),
        homeDir: services.environment.home,
      );
      return {
        'ok': true,
        'message': message,
        'diagnostics': payload['diagnostics'],
        'errorCount': payload['errorCount'],
        'warningCount': payload['warningCount'],
      };
    }
    try {
      return await activateSkill(target);
    } on WebRpcException catch (e) {
      return {'ok': false, 'message': '! ${e.message}'};
    }
  }

  Future<Map<String, Object?>> _runRename(List<String> args) async {
    final title = args.join(' ').trim();
    if (title.isEmpty) {
      return {'ok': false, 'message': 'Usage: /rename <new title>'};
    }
    final sessionManager = sessionManagerGetter();
    if (sessionManager.currentStore == null) {
      return {
        'ok': false,
        'message': 'Start a conversation before renaming the session.',
      };
    }
    sessionManager.markManuallyRenamed();
    await sessionManager.renameTitle(title);
    final sessions = serializeSessionList(
      sessionManager.listSessions(),
      sessionsDir: services.environment.sessionsDir,
    );
    broadcast(WebNotification.sessionUpdated, {'sessions': sessions});
    return {
      'ok': true,
      'message': 'Renamed session to "$title".',
      'sessions': sessions,
    };
  }

  Map<String, Object?> _runModel(List<String> args) {
    if (isBusyGetter()) {
      return {
        'ok': false,
        'message':
            'Wait for the current turn to finish before switching models.',
      };
    }
    final config = configGetter();
    if (args.isEmpty) {
      return {
        'ok': true,
        'message': 'Active model: ${config.activeModel}',
        'activeModel': config.activeModel.toString(),
      };
    }
    final query = args.join(' ');
    final outcome = resolveModelInput(query, config.catalogData);
    switch (outcome) {
      case ResolvedExact():
        final res = settingsGetter().selectModel(
          outcome.ref,
          origin: SettingsChangeOrigin.user,
          displayName: outcome.def.name,
        );
        return _settingsResponse(res);
      case ResolvedPassthrough():
        if (!outcome.providerKnown) {
          return {
            'ok': false,
            'message': 'Unknown provider "${outcome.ref.providerId}".',
          };
        }
        final res = settingsGetter().selectModel(
          outcome.ref,
          origin: SettingsChangeOrigin.user,
          displayName: outcome.ref.modelId,
        );
        return _settingsResponse(res);
      case AmbiguousBareInput():
        final candidates = outcome.candidates.map((c) => c.ref).join(', ');
        return {
          'ok': false,
          'message': 'Model "$query" is ambiguous: $candidates',
        };
      case UnknownBareInput():
        return {
          'ok': false,
          'message': 'Unknown model "$query". Use <provider>/<model>.',
        };
    }
  }

  Map<String, Object?> _runReasoning(List<String> args) {
    if (isBusyGetter()) {
      return {
        'ok': false,
        'message': 'Wait for the current turn to finish first.',
      };
    }
    final config = configGetter();
    if (args.isEmpty) {
      return {
        'ok': true,
        'message': 'Reasoning effort: ${config.reasoning.effort.name}',
        'reasoningEffort': config.reasoning.effort.name,
      };
    }
    final matches = ReasoningEffort.values.where((e) => e.name == args.first);
    if (matches.isEmpty) {
      return {
        'ok': false,
        'message':
            'Usage: /reasoning <${ReasoningEffort.values.map((e) => e.name).join('|')}>',
      };
    }
    final res = settingsGetter().setReasoning(
      config.reasoning.copyWith(effort: matches.first),
      origin: SettingsChangeOrigin.user,
    );
    return _settingsResponse(res);
  }

  Future<Map<String, Object?>> _runCompact(List<String> args) async {
    if (isBusyGetter()) {
      return {
        'ok': false,
        'message': 'Cannot compact while a turn is running.',
      };
    }
    final cm = services.agent.contextManager;
    if (cm == null) {
      return {
        'ok': false,
        'message': 'Context compaction is unavailable in this session.',
      };
    }
    if (services.agent.conversation.length < 2) {
      return {
        'ok': false,
        'message': 'Not enough conversation yet to compact.',
      };
    }
    final focus = args.isEmpty ? null : args.join(' ').trim();
    ensureSessionStore();
    final sessionManager = sessionManagerGetter();
    final sessionDir = sessionManager.currentStore?.sessionDir;
    final transcriptPath = sessionDir != null
        ? p.join(sessionDir, 'conversation.jsonl')
        : null;

    final result = await cm.compact(
      services.agent.conversation.toList(),
      activeClient: services.agent.llm,
      tools: services.agent.allowedTools,
      reason: 'manual',
      customInstructions: focus,
      force: true,
      transcriptPath: transcriptPath,
    );

    if (result.usage != null) {
      services.agent.stats.record(result.usage!);
      usageStatsGetter().record(result.usage!);
      sessionManager.recordUsage(
        UsageStats()..record(result.usage!),
        role: 'compaction',
      );
    }

    if (result.compacted) {
      services.agent.lastTurnInputTokens = 0;
      return {
        'ok': true,
        'usage': usagePayloadBuilder(),
        'contextBreakdown': _contextBreakdownPayload(),
      };
    }
    return {
      'ok': true,
      'message': result.skippedReason ?? 'Conversation already fits cleanly.',
      'usage': usagePayloadBuilder(),
      'contextBreakdown': _contextBreakdownPayload(),
    };
  }

  Future<Map<String, Object?>> _runRewind(List<String> args) async {
    final arg = args.isEmpty ? '' : args.first.trim().toLowerCase();
    if (arg == 'list' || arg == 'ls') {
      final tracker =
          services.agent.checkpointTracker ?? services.checkpointTracker;
      final checkpoints = tracker?.checkpoints ?? const <TurnCheckpoint>[];
      if (checkpoints.isEmpty) {
        return {
          'ok': true,
          'message': '· No file-edit checkpoints recorded in this session.',
          'checkpoints': const <Map<String, Object?>>[],
        };
      }
      final lines = <String>[
        '· File-edit checkpoints (${checkpoints.length})',
        for (final cp in checkpoints.reversed)
          '  · #${cp.id}  ${cp.fileCount} ${cp.fileCount == 1 ? 'file' : 'files'}  ${cp.label}',
      ];
      return {
        'ok': true,
        'message': lines.join('\n'),
        'checkpoints': [for (final cp in checkpoints) cp.toJson()],
      };
    }

    int? checkpointId;
    if (arg.isNotEmpty && arg != 'last') {
      checkpointId = int.tryParse(arg.replaceFirst('#', ''));
      if (checkpointId == null) {
        return {'ok': false, 'message': 'Usage: /rewind [last | list | <id>]'};
      }
    }

    try {
      return await rewindTurn(checkpointId: checkpointId);
    } on WebRpcException catch (e) {
      return {'ok': false, 'message': '! ${e.message}'};
    }
  }

  Map<String, Object?> _runProvider(List<String> args) {
    final sub = args.isEmpty ? 'list' : args.first.toLowerCase();
    final target = args.length > 1 ? args[1] : '';
    switch (sub) {
      case 'remove':
      case 'rm':
        if (target.isEmpty) {
          return {'ok': false, 'message': 'Usage: /provider remove <id>'};
        }
        return providerAuth.remove({'providerId': target});
      case 'test':
        if (target.isEmpty) {
          return {'ok': false, 'message': 'Usage: /provider test <id>'};
        }
        return providerAuth.testProvider({'providerId': target});
      default:
        return {'ok': true, 'providers': providerAuth.buildProviderList()};
    }
  }

  Map<String, Object?> _settingsResponse(SettingsChangeResult res) {
    final config = configGetter();
    final contextBreakdown = _contextBreakdownPayload();
    final payload = <String, Object?>{
      'ok': res.applied,
      'message': res.message,
      'activeModel': config.activeModel.toString(),
      'reasoningEffort': config.reasoning.effort.name,
      'supportedEfforts': serializeSupportedEfforts(config),
      'providerConnected': providerAuth.isActiveProviderConnected(),
      'usage': usagePayloadBuilder(),
      'contextBreakdown': contextBreakdown,
    };
    if (res.applied) {
      broadcast(WebNotification.sessionUpdated, {
        'activeModel': payload['activeModel'],
        'reasoningEffort': payload['reasoningEffort'],
        'supportedEfforts': payload['supportedEfforts'],
        'providerConnected': payload['providerConnected'],
        'usage': payload['usage'],
        'contextBreakdown': contextBreakdown,
      });
    }
    return payload;
  }

  /// Generates an initial background title on the first prompt of a session.
  Future<void> generateInitialTitle(String userMessage) async {
    final llm = _createTitleClient();
    if (llm == null) return;
    final sessionManager = sessionManagerGetter();
    try {
      final generator = TitleGenerator(
        llmClient: llm,
        onUsage: (usage) => sessionManager.recordUsage(
          UsageStats()..record(usage),
          role: 'title',
        ),
      );
      await sessionManager.generateTitle(
        userMessage: userMessage,
        generate: generator.generate,
      );
      broadcast(WebNotification.sessionUpdated, {
        'sessions': serializeSessionList(
          sessionManager.listSessions(),
          sessionsDir: services.environment.sessionsDir,
        ),
      });
    } on Object {
      // Title generation is best-effort and must never disturb the active turn.
    }
  }

  /// Refines a provisional session title once assistant replies/tools exist.
  Future<void> reevaluateTitle() async {
    final sessionManager = sessionManagerGetter();
    if (sessionManager.titleReevaluationRequested ||
        sessionManager.titleManuallyOverridden) {
      return;
    }
    final meta = sessionManager.currentStore?.meta;
    if (meta == null ||
        meta.titleSource != SessionTitleSource.auto ||
        meta.titleState != SessionTitleState.provisional ||
        meta.titleGenerationCount >= 2) {
      return;
    }
    final llm = _createTitleClient();
    if (llm == null) return;
    sessionManager.titleReevaluationRequested = true;
    try {
      final context = TitleContext.fromConversation(
        services.agent.conversation,
        cwdBasename: p.basename(services.environment.cwd),
      );
      final generator = TitleGenerator(
        llmClient: llm,
        onUsage: (usage) => sessionManager.recordUsage(
          UsageStats()..record(usage),
          role: 'title',
        ),
      );
      await sessionManager.reevaluateTitle(
        context: context,
        generate: generator.generateFromContext,
      );
      broadcast(WebNotification.sessionUpdated, {
        'sessions': serializeSessionList(
          sessionManager.listSessions(),
          sessionsDir: services.environment.sessionsDir,
        ),
      });
    } on Object {
      // Best-effort background title refinement.
    }
  }

  LlmClient? _createTitleClient() {
    if (!configGetter().titleGenerationEnabled) return null;
    try {
      return services.llmFactory.createSmall(
        systemPrompt: TitleGenerator.systemPrompt,
      );
    } on ConfigError {
      return null;
    }
  }
}
