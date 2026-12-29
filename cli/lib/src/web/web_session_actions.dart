part of 'web_session_bridge.dart';

extension _WebSessionBridgeActions on WebSessionBridge {
  Map<String, Object?> _handleSessionFork(Map<String, Object?> params) {
    if (_turnRunner.isBusy) {
      throw const WebRpcException(
        JsonRpcErrorCode.invalidRequest,
        'Cannot fork a session while a turn is running.',
      );
    }
    final currentStore = _sessionManager.currentStore;
    if (currentStore == null) {
      throw const WebRpcException(
        JsonRpcErrorCode.invalidRequest,
        'No active session to fork.',
      );
    }
    final rawIndex = params['userMessageIndex'];
    final userMessageIndex = rawIndex is int ? rawIndex : null;
    if (userMessageIndex == null || userMessageIndex < 0) {
      throw const WebRpcException(
        JsonRpcErrorCode.invalidParams,
        'userMessageIndex must be a non-negative integer.',
      );
    }

    final existingEvents = SessionStore.loadConversation(
      currentStore.sessionDir,
    );
    final userEvents = [
      for (final e in existingEvents)
        if (e['type'] == 'user_message') e,
    ];
    if (userMessageIndex >= userEvents.length) {
      throw WebRpcException(
        JsonRpcErrorCode.invalidParams,
        'User message index $userMessageIndex out of range.',
      );
    }

    final persistedText = userEvents[userMessageIndex]['text'] as String? ?? '';
    final messageText = (params['messageText'] as String?) ?? persistedText;

    final forkResult = _sessionManager.forkSession(
      userMessageIndex: userMessageIndex,
      messageText: messageText,
      agent: services.agent,
    );
    if (forkResult == null) {
      throw const WebRpcException(
        JsonRpcErrorCode.invalidRequest,
        'Could not fork active session.',
      );
    }

    _sessionManager
      ..titleInitialRequested = false
      ..titleReevaluationRequested = false
      ..titleManuallyOverridden = false;

    final newStore = _sessionManager.currentStore!;
    final newMeta = newStore.meta;
    final newEvents = SessionStore.loadConversation(newStore.sessionDir);
    final projected = projectPersistedEvents(
      newEvents,
      cwd: services.environment.cwd,
      sessionId: newMeta.id.value,
    );

    _liveMessages
      ..clear()
      ..addAll(projected.messages);
    _touchedFiles
      ..clear()
      ..addAll(projected.touchedFiles);
    _turnRunner.resetTransientState();

    final report = forkResult.replay.totalUsage;
    _sessionUsage = UsageStats(
      inputTokens: report.totalInput,
      outputTokens: report.totalOutput,
      cacheReadTokens: report.totalCacheRead,
      cacheCreationTokens: report.totalCacheWrite,
      turnCount: report.totalCalls,
    );

    final sessions = _serializedSessions();
    final sessionSummary = sessions.firstWhere(
      (s) => s['id'] == newMeta.id.value,
      orElse: () => serializeSessionList([
        newMeta,
      ], sessionsDir: services.environment.sessionsDir).first,
    );
    final usage = _usagePayload();
    final contextBreakdown = _contextBreakdownPayload();
    final checkpoints = _checkpointsPayload();
    final messages = List<Map<String, Object?>>.from(_liveMessages);
    final touchedFiles = List<String>.from(_touchedFiles);

    _broadcast(WebNotification.sessionUpdated, {
      'sessionId': newMeta.id.value,
      'sessions': sessions,
      'usage': usage,
      'contextBreakdown': contextBreakdown,
      'checkpoints': checkpoints,
    });

    return {
      'sessionId': newMeta.id.value,
      'session': sessionSummary,
      'forkedFrom': newMeta.forkedFrom,
      'userMessageIndex': userMessageIndex,
      'draftText': forkResult.draftText,
      'message': forkResult.message,
      'activeModel': _config.activeModel.toString(),
      'reasoningEffort': _config.reasoning.effort.name,
      'supportedEfforts': serializeSupportedEfforts(_config),
      'providerConnected': _providerAuth.isActiveProviderConnected(),
      'sessions': sessions,
      'messages': messages,
      'usage': usage,
      'contextBreakdown': contextBreakdown,
      'checkpoints': checkpoints,
      'touchedFiles': touchedFiles,
    };
  }

  Future<Map<String, Object?>> _handleTurnRewind(Map<String, Object?> params) {
    final rawId = params['checkpointId'];
    int? checkpointId;
    if (rawId != null) {
      if (rawId is int) {
        checkpointId = rawId;
      } else if (rawId is String) {
        checkpointId = int.tryParse(rawId.trim().replaceFirst('#', ''));
        if (checkpointId == null) {
          throw WebRpcException(
            JsonRpcErrorCode.invalidParams,
            'Invalid checkpointId: "$rawId"',
          );
        }
      } else {
        throw const WebRpcException(
          JsonRpcErrorCode.invalidParams,
          'checkpointId must be an integer.',
        );
      }
    }
    return _rewindTurnImpl(checkpointId: checkpointId);
  }

  Future<Map<String, Object?>> _rewindTurnImpl({int? checkpointId}) async {
    if (_turnRunner.isBusy) {
      throw const WebRpcException(
        JsonRpcErrorCode.invalidRequest,
        'Cannot rewind file edits while a turn is running.',
      );
    }
    final tracker =
        services.agent.checkpointTracker ?? services.checkpointTracker;
    if (tracker == null) {
      throw const WebRpcException(
        JsonRpcErrorCode.invalidRequest,
        'File checkpoints are unavailable in this session.',
      );
    }
    if (tracker.isEmpty) {
      throw const WebRpcException(
        JsonRpcErrorCode.invalidRequest,
        'No file-edit checkpoints available to rewind.',
      );
    }

    final RewindResult? result;
    if (checkpointId != null) {
      if (tracker.findById(checkpointId) == null) {
        throw WebRpcException(
          JsonRpcErrorCode.invalidParams,
          'Checkpoint #$checkpointId not found.',
        );
      }
      result = await tracker.rewindToCheckpoint(
        checkpointId,
        services.workspace,
      );
    } else {
      result = await tracker.rewindLast(services.workspace);
    }

    if (result == null) {
      throw const WebRpcException(
        JsonRpcErrorCode.invalidRequest,
        'No file-edit checkpoints available to rewind.',
      );
    }

    final summary = result.formatSummary();
    final checkpoints = _checkpointsPayload();
    _liveMessages.add({
      'role': 'notice',
      'text': summary,
      'isError': result.hasErrors,
    });
    if (_sessionManager.currentStore != null) {
      _sessionManager.logEvent('agent_notice', {
        'kind': result.hasErrors ? 'error' : 'info',
        'message': summary,
      });
    }
    _broadcast(WebNotification.turnNotice, {
      'message': summary,
      'kind': result.hasErrors ? 'error' : 'info',
    });
    _broadcast(WebNotification.sessionUpdated, {
      'sessionId': _sessionManager.currentSessionId?.value,
      'checkpoints': checkpoints,
    });

    return {
      'ok': !result.hasErrors,
      'checkpointId': result.targetCheckpoint.id,
      'checkpointsRewound': result.checkpointsRewound,
      'restoredFiles': result.restoredFiles,
      'deletedFiles': result.deletedFiles,
      'errors': result.errors,
      'message': summary,
      'notified': true,
      'checkpoints': checkpoints,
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
    final checkpoints = _checkpointsPayload();
    _broadcast(WebNotification.sessionUpdated, {
      'sessions': sessions,
      'usage': _usagePayload(),
      'contextBreakdown': contextBreakdown,
      'checkpoints': checkpoints,
    });
    return {
      'deleted': true,
      'sessions': sessions,
      'contextBreakdown': contextBreakdown,
      'checkpoints': checkpoints,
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

  List<Map<String, Object?>> _checkpointsPayload() {
    final tracker =
        services.agent.checkpointTracker ?? services.checkpointTracker;
    if (tracker == null) return const [];
    return [for (final c in tracker.checkpoints) c.toJson()];
  }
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
