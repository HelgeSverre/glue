/// Harness bridge backing the Glue Web UI (`glue web`).
///
/// One [WebSessionBridge] lives for the lifetime of a `glue web` process and
/// coordinates the live [AgentCore], [SessionManager] (persisting transcripts
/// to `~/.glue/sessions/` just like the TUI), [ConversationSettingsController],
/// [WebTurnRunner], [WebSlashCommandHandler], and [WebProviderAuthController].
///
/// Each WebSocket client obtains a lightweight [WebServerDelegate] via
/// [createConnectionDelegate] so refreshing the browser or opening a second tab
/// seamlessly reattaches to the live session without dropping state or racing
/// on advisory session locks.
library;

import 'dart:async';
import 'dart:io';

import 'package:glue/src/extensions/token_format.dart';
import 'package:glue/src/services/conversation_settings_controller.dart';
import 'package:glue/src/web/web_provider_auth.dart';
import 'package:glue/src/web/web_session_view.dart';
import 'package:glue/src/web/web_slash_commands.dart';
import 'package:glue/src/web/web_turn_runner.dart';
import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:glue_server/glue_server.dart';
import 'package:path/path.dart' as p;

/// Stateful workspace controller driving one or more attached Web UI tabs.
class WebSessionBridge implements WebServerDelegate {
  WebSessionBridge({
    required this.services,
    SessionManager? sessionManager,
    this.clientBuilder,
  }) : _config = services.config,
       _approvalMode = services.config.approvalMode,
       _autoApprovedTools = {
         ...ToolPermissions.defaultTrustedTools,
         ...services.trustedTools,
       },
       _sessionManager =
           sessionManager ??
           SessionManager(
             environment: services.environment,
             sessionStore: services.sessionStore,
             observability: services.obs,
           ) {
    _bindSessionControllers();
    services.manager.configProvider = () => _config;
    services.manager.onPersistEvent = (type, data) {
      _sessionManager.logEvent(type, data);
    };
    services.manager.onSubagentUsageDetailed = (stats, modelRef, subagentId) {
      _sessionManager.recordUsage(
        stats,
        role: 'subagent',
        modelRef: modelRef,
        subagentId: subagentId,
      );
    };

    _providerAuth = WebProviderAuthController(
      configGetter: () => _config,
      onAuthChanged: (id) => _settings.refreshActiveProvider(id),
      notify: _broadcast,
    );
    _turnRunner = WebTurnRunner(
      services: services,
      sessionManagerGetter: () => _sessionManager,
      approvalModeGetter: () => _approvalMode,
      approvalModeSetter: (mode) => _approvalMode = mode,
      autoApprovedTools: _autoApprovedTools,
      liveMessages: _liveMessages,
      touchedFiles: _touchedFiles,
      usageStatsGetter: () => _sessionUsage,
      usagePayloadBuilder: _usagePayload,
      contextBreakdownBuilder: _contextBreakdownPayload,
      ensureSessionStore: _ensureSessionStore,
      onInitialPrompt: (text) {
        if (!_sessionManager.titleInitialRequested &&
            !_sessionManager.titleManuallyOverridden) {
          _sessionManager.titleInitialRequested = true;
          unawaited(_slashCommands.generateInitialTitle(text));
        }
      },
      onTurnComplete: () => unawaited(_slashCommands.reevaluateTitle()),
      broadcast: _broadcast,
    );
    _slashCommands = WebSlashCommandHandler(
      services: services,
      configGetter: () => _config,
      settingsGetter: () => _settings,
      sessionManagerGetter: () => _sessionManager,
      providerAuth: _providerAuth,
      usageStatsGetter: () => _sessionUsage,
      usagePayloadBuilder: _usagePayload,
      contextBreakdownBuilder: _contextBreakdownPayload,
      isBusyGetter: () => _turnRunner.isBusy,
      ensureSessionStore: _ensureSessionStore,
      listSkills: listSkills,
      activateSkill: activateSkill,
      broadcast: _broadcast,
    );
  }

  final AppServices services;
  final ConversationClientBuilder? clientBuilder;

  SessionManager _sessionManager;
  SessionManager get sessionManager => _sessionManager;

  late ConversationSettingsController _settings;
  late final WebProviderAuthController _providerAuth;
  late final WebTurnRunner _turnRunner;
  late final WebSlashCommandHandler _slashCommands;

  GlueConfig _config;
  ApprovalMode _approvalMode;
  final Set<String> _autoApprovedTools;

  final Set<WebNotifyFn> _notifiers = {};
  final List<Map<String, Object?>> _liveMessages = [];
  final List<String> _touchedFiles = [];
  UsageStats _sessionUsage = UsageStats();

  void _bindSessionControllers() {
    _settings = ConversationSettingsController(
      configGetter: () => _config,
      configSetter: (value) => _config = value,
      modelIdSetter: (_) {},
      agent: services.agent,
      session: _sessionManager,
      systemPrompt: services.systemPrompt,
      configWriter: ConversationConfigWriter(
        services.environment.configYamlPath,
      ),
      ensureSession: _ensureSessionStore,
      clientBuilder: clientBuilder,
    );

    final cm = services.agent.contextManager;
    if (cm != null) {
      final priorOnCompacted = cm.onCompacted;
      cm.onCompacted = (record) {
        priorOnCompacted?.call(record);
        final before = formatCompactTokens(record.tokensBefore);
        final after = formatCompactTokens(record.tokensAfter);
        final freed = formatCompactTokens(record.removedTokens);
        final summary =
            'Compacted context: ~$before → ~$after tokens (freed ~$freed).';
        _liveMessages.add({
          'role': 'notice',
          'text': summary,
          'isError': false,
        });
        _broadcast(WebNotification.turnCompacted, {
          'summary': summary,
          'usage': _usagePayload(),
          'contextBreakdown': _contextBreakdownPayload(),
        });
      };
    }
  }

  Future<void> _resetSessionManager() async {
    await _sessionManager.closeCurrent();
    _sessionManager = SessionManager(
      environment: services.environment,
      observability: services.obs,
    );
    _bindSessionControllers();
  }

  /// Returns a per-WebSocket [WebServerDelegate] sharing this bridge's live
  /// workspace state so browser reloads keep conversation state intact.
  WebServerDelegate createConnectionDelegate() => _WebConnectionAdapter(this);

  void _addNotifier(WebNotifyFn fn) => _notifiers.add(fn);
  void _removeNotifier(WebNotifyFn fn) => _notifiers.remove(fn);

  void _broadcast(String method, Map<String, Object?> params) {
    for (final fn in _notifiers.toList()) {
      try {
        fn(method, params);
      } on Object {
        // Ignore a closed/errored listener; it will detach on disconnect.
      }
    }
  }

  @override
  void attachNotifier(WebNotifyFn notify) => _addNotifier(notify);

  @override
  Future<void> dispose() => shutdown();

  /// Shuts down the bridge on `glue web` exit: cancels active turns/auth flows,
  /// denies pending approvals, and closes the active session store.
  Future<void> shutdown() async {
    await _turnRunner.cancel(broadcastDone: false);
    await _providerAuth.dispose();
    await _sessionManager.closeCurrent();
    _notifiers.clear();
  }

  @override
  Future<Map<String, Object?>> handleRequest(
    String method,
    Map<String, Object?> params,
  ) async {
    return switch (method) {
      WebMethod.bootstrap => _handleBootstrap(),
      WebMethod.sessionList => _handleSessionList(),
      WebMethod.sessionCreate => await _handleSessionCreate(),
      WebMethod.sessionLoad => _handleSessionLoad(params),
      WebMethod.sessionDelete => await _handleSessionDelete(params),
      WebMethod.sessionRename => await _handleSessionRename(params),
      WebMethod.turnSend => _turnRunner.startTurn(params),
      WebMethod.turnCancel => {
        'cancelled': await _turnRunner.cancel(broadcastDone: true),
      },
      WebMethod.permissionReply => _turnRunner.replyPermission(params),
      WebMethod.commandRun => await _slashCommands.run(params),
      WebMethod.filesSearch => await _handleFilesSearch(params),
      WebMethod.skillsList => listSkills(),
      WebMethod.skillsActivate => await activateSkill(
        params['name'] as String? ?? '',
      ),
      WebMethod.providerList => _providerAuth.list(),
      WebMethod.providerAuthStart => await _providerAuth.startAuth(params),
      WebMethod.providerAuthSubmit => _providerAuth.submitApiKey(params),
      WebMethod.providerAuthCancel => await _providerAuth.cancelAuth(params),
      WebMethod.providerRemove => _providerAuth.remove(params),
      WebMethod.providerTest => _providerAuth.testProvider(params),
      _ => throw WebRpcException(
        JsonRpcErrorCode.methodNotFound,
        'Unknown method: $method',
      ),
    };
  }

  Map<String, Object?> _handleBootstrap() {
    final cwd = services.environment.cwd;
    final skillsData = listSkills(refresh: false);
    return {
      'cwd': cwd,
      'workspaceName': cwd.isEmpty ? 'workspace' : p.basename(cwd),
      'runtime': _config.effectiveRuntime,
      'activeModel': _config.activeModel.toString(),
      'reasoningEffort': _config.reasoning.effort.name,
      'supportedEfforts': serializeSupportedEfforts(_config),
      'providerConnected': _providerAuth.isActiveProviderConnected(),
      'approvalMode': _approvalMode == ApprovalMode.auto ? 'auto' : 'confirm',
      'models': serializeCatalogModels(_config.catalogData),
      'providers': _providerAuth.buildProviderList(),
      'skills': skillsData['skills'],
      'skillDiagnostics': {
        'diagnostics': skillsData['diagnostics'],
        'errorCount': skillsData['errorCount'],
        'warningCount': skillsData['warningCount'],
      },
      'sessions': _serializedSessions(),
      'usage': _usagePayload(),
      'contextBreakdown': _contextBreakdownPayload(),
      'activeSessionId': _sessionManager.currentSessionId?.value,
      'messages': List<Map<String, Object?>>.from(_liveMessages),
      'touchedFiles': List<String>.from(_touchedFiles),
    };
  }

  /// Refreshes (by default) and returns discovered skills plus cause-grouped
  /// diagnostics for the Web UI `/skills` browser.
  Map<String, Object?> listSkills({bool refresh = true}) {
    final registry = refresh
        ? services.skillRuntime.refresh()
        : services.skillRuntime.registry;
    return serializeSkillsPayload(
      skills: registry.list(),
      diagnostics: registry.diagnostics(),
      environment: services.environment,
    );
  }

  /// Activates [name] into the active agent conversation, logs the synthetic
  /// `tool_call`/`tool_result` session events, and broadcasts a clean 1-line
  /// `✓ skill ...` meta notice.
  Future<Map<String, Object?>> activateSkill(String name) async {
    final cleanName = name.trim();
    if (cleanName.isEmpty) {
      throw const WebRpcException(
        JsonRpcErrorCode.invalidParams,
        'Skill name is required.',
      );
    }
    if (_turnRunner.isBusy) {
      throw const WebRpcException(
        JsonRpcErrorCode.invalidRequest,
        'Wait for the current turn to finish before activating a skill.',
      );
    }

    services.skillRuntime.refresh();
    final SkillActivationResult activation;
    try {
      activation = await activateSkillIntoConversation(
        agent: services.agent,
        skillName: cleanName,
      );
    } on SkillActivationError catch (e) {
      throw WebRpcException(JsonRpcErrorCode.invalidParams, e.message);
    }

    _ensureSessionStore();
    _sessionManager.logEvent('tool_call', {
      'id': activation.callId.value,
      'name': 'skill',
      'arguments': {'name': cleanName},
    });
    _sessionManager.logEvent('tool_result', {
      'call_id': activation.callId.value,
      'name': 'skill',
      'content': activation.content,
      'success': true,
    });

    final meta = services.skillRuntime.findByName(cleanName);
    final resCount = meta?.resources.length ?? 0;
    final resSuffix = resCount > 0
        ? ' · $resCount resource${resCount == 1 ? '' : 's'}'
        : '';
    final message = '✓ skill  $cleanName  (activated$resSuffix)';

    _liveMessages.add({'role': 'notice', 'text': message, 'isError': false});

    final sessions = _serializedSessions();
    final usage = _usagePayload();
    final contextBreakdown = _contextBreakdownPayload();
    final sessionId = _sessionManager.currentSessionId?.value;
    _broadcast(WebNotification.turnNotice, {
      'message': message,
      'kind': 'info',
    });
    _broadcast(WebNotification.sessionUpdated, {
      'sessionId': sessionId,
      'sessions': sessions,
      'usage': usage,
      'contextBreakdown': contextBreakdown,
    });

    return {
      'ok': true,
      'skillName': cleanName,
      'resourceCount': resCount,
      'message': message,
      'notified': true,
      'sessionId': sessionId,
      'sessions': sessions,
      'usage': usage,
      'contextBreakdown': contextBreakdown,
    };
  }

  Map<String, Object?> _handleSessionList() => {
    'sessions': _serializedSessions(),
  };

  Future<Map<String, Object?>> _handleSessionCreate() async {
    if (_turnRunner.isBusy) {
      throw const WebRpcException(
        JsonRpcErrorCode.invalidRequest,
        'Cannot start a new session while a turn is running.',
      );
    }
    await _resetSessionManager();
    services.agent.clearConversation();
    _liveMessages.clear();
    _touchedFiles.clear();
    _turnRunner.resetTransientState();
    _sessionUsage = UsageStats();

    final sessions = _serializedSessions();
    final usage = _usagePayload();
    final contextBreakdown = _contextBreakdownPayload();
    _broadcast(WebNotification.sessionUpdated, {
      'sessionId': null,
      'sessions': sessions,
      'usage': usage,
      'contextBreakdown': contextBreakdown,
    });
    return {
      'sessionId': null,
      'usage': usage,
      'contextBreakdown': contextBreakdown,
      'sessions': sessions,
    };
  }

  Map<String, Object?> _handleSessionLoad(Map<String, Object?> params) {
    if (_turnRunner.isBusy) {
      throw const WebRpcException(
        JsonRpcErrorCode.invalidRequest,
        'Cannot switch sessions while a turn is running.',
      );
    }
    final sessionId = (params['sessionId'] as String? ?? '').trim();
    if (sessionId.isEmpty) {
      throw const WebRpcException(
        JsonRpcErrorCode.invalidParams,
        'sessionId is required',
      );
    }
    final meta = SessionStore.findSession(
      services.environment.sessionsDir,
      sessionId,
    );
    if (meta == null) {
      throw WebRpcException(
        JsonRpcErrorCode.invalidParams,
        'Session "$sessionId" not found.',
      );
    }

    final resumed = _settings.resume(meta);
    final result = resumed.sessionResult;
    if (result.status == SessionResumeStatus.locked) {
      throw WebRpcException(JsonRpcErrorCode.invalidRequest, result.message);
    }

    _sessionManager
      ..titleInitialRequested = meta.title != null
      ..titleReevaluationRequested =
          meta.titleState == SessionTitleState.stable ||
          meta.titleGenerationCount >= 2
      ..titleManuallyOverridden = meta.titleSource == SessionTitleSource.user;

    final rawEvents = SessionStore.loadConversation(
      services.environment.sessionDir(meta.id),
    );
    final projected = projectPersistedEvents(
      rawEvents,
      cwd: services.environment.cwd,
    );

    _liveMessages
      ..clear()
      ..addAll(projected.messages);
    for (final warning in resumed.warnings) {
      _liveMessages.add({
        'role': 'notice',
        'text': 'Warning: $warning',
        'isError': false,
      });
    }
    _touchedFiles
      ..clear()
      ..addAll(projected.touchedFiles);
    _turnRunner.resetTransientState();

    final report = result.replay.totalUsage;
    _sessionUsage = UsageStats(
      inputTokens: report.totalInput,
      outputTokens: report.totalOutput,
      cacheReadTokens: report.totalCacheRead,
      cacheCreationTokens: report.totalCacheWrite,
      turnCount: report.totalCalls,
    );

    return {
      'sessionId': meta.id.value,
      'activeModel': _config.activeModel.toString(),
      'reasoningEffort': _config.reasoning.effort.name,
      'supportedEfforts': serializeSupportedEfforts(_config),
      'providerConnected': _providerAuth.isActiveProviderConnected(),
      'messages': List<Map<String, Object?>>.from(_liveMessages),
      'usage': _usagePayload(),
      'contextBreakdown': _contextBreakdownPayload(),
      'touchedFiles': List<String>.from(_touchedFiles),
    };
  }

  Future<Map<String, Object?>> _handleSessionDelete(
    Map<String, Object?> params,
  ) async {
    if (_turnRunner.isBusy) {
      throw const WebRpcException(
        JsonRpcErrorCode.invalidRequest,
        'Cannot delete a session while a turn is running.',
      );
    }
    final sessionId = (params['sessionId'] as String? ?? '').trim();
    if (sessionId.isEmpty) {
      throw const WebRpcException(
        JsonRpcErrorCode.invalidParams,
        'sessionId is required',
      );
    }
    if (_sessionManager.currentSessionId?.value == sessionId) {
      await _resetSessionManager();
      services.agent.clearConversation();
      _liveMessages.clear();
      _touchedFiles.clear();
      _sessionUsage = UsageStats();
    }
    final dir = Directory(
      services.environment.sessionDir(SessionId(sessionId)),
    );
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
    final sessions = _serializedSessions();
    final contextBreakdown = _contextBreakdownPayload();
    _broadcast(WebNotification.sessionUpdated, {
      'sessions': sessions,
      'usage': _usagePayload(),
      'contextBreakdown': contextBreakdown,
    });
    return {
      'deleted': true,
      'sessions': sessions,
      'contextBreakdown': contextBreakdown,
    };
  }

  Future<Map<String, Object?>> _handleSessionRename(
    Map<String, Object?> params,
  ) async {
    final title = (params['title'] as String? ?? '').trim();
    if (title.isEmpty) {
      throw const WebRpcException(
        JsonRpcErrorCode.invalidParams,
        'title cannot be empty',
      );
    }
    final requestedId = (params['sessionId'] as String? ?? '').trim();
    final activeId = _sessionManager.currentSessionId?.value;
    final targetId = requestedId.isNotEmpty ? requestedId : activeId;
    if (targetId == null || targetId.isEmpty) {
      throw const WebRpcException(
        JsonRpcErrorCode.invalidRequest,
        'No active session to rename yet.',
      );
    }

    if (targetId == activeId && _sessionManager.currentStore != null) {
      _sessionManager.markManuallyRenamed();
      await _sessionManager.renameTitle(title);
    } else {
      final meta = SessionStore.findSession(
        services.environment.sessionsDir,
        targetId,
      );
      if (meta == null) {
        throw WebRpcException(
          JsonRpcErrorCode.invalidParams,
          'Session "$targetId" not found.',
        );
      }
      final store = SessionStore(
        sessionDir: services.environment.sessionDir(meta.id),
        meta: meta,
      );
      store.setTitle(
        title,
        source: SessionTitleSource.user,
        state: SessionTitleState.stable,
        renamedAt: DateTime.now().toUtc(),
      );
    }

    final sessions = _serializedSessions();
    _broadcast(WebNotification.sessionUpdated, {'sessions': sessions});
    return {'sessionId': targetId, 'title': title, 'sessions': sessions};
  }

  List<Map<String, Object?>> _serializedSessions() => serializeSessionList(
    _sessionManager.listSessions(),
    sessionsDir: services.environment.sessionsDir,
  );

  Future<Map<String, Object?>> _handleFilesSearch(
    Map<String, Object?> params,
  ) async {
    final query = (params['query'] as String? ?? '').trim();
    final files = await searchWorkspaceFiles(
      services.environment.cwd,
      query: query,
    );
    return {'files': files};
  }

  void _ensureSessionStore() {
    _sessionManager.ensureSessionStore(
      cwd: services.environment.cwd,
      modelRef: _config.activeModel.toString(),
    );
    _sessionManager.updateSessionReasoning(
      effort: _config.reasoning.effort,
      showThoughts: _config.reasoning.showThoughts,
    );
  }

  Map<String, Object?> _usagePayload() => serializeUsageSnapshot(
    usage: _sessionUsage,
    agent: services.agent,
    config: _config,
  );

  Map<String, Object?> _contextBreakdownPayload() =>
      serializeContextBreakdown(services: services, config: _config);
}

/// Thin per-WebSocket adapter that attaches and detaches one client notifier
/// against the shared [WebSessionBridge] without tearing down the live session.
class _WebConnectionAdapter implements WebServerDelegate {
  _WebConnectionAdapter(this._bridge);

  final WebSessionBridge _bridge;
  WebNotifyFn? _notifier;

  @override
  void attachNotifier(WebNotifyFn notify) {
    _notifier = notify;
    _bridge._addNotifier(notify);
  }

  @override
  Future<Map<String, Object?>> handleRequest(
    String method,
    Map<String, Object?> params,
  ) => _bridge.handleRequest(method, params);

  @override
  Future<void> dispose() async {
    final fn = _notifier;
    if (fn != null) {
      _bridge._removeNotifier(fn);
      _notifier = null;
    }
  }
}
