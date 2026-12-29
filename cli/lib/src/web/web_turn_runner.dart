/// Executes a single streaming agent turn for the Glue Web UI, bridging
/// [AgentCore] events, [PermissionGate] approval prompts, unified diffs, and
/// [SessionManager] transcript persistence.
library;

import 'dart:async';

import 'package:glue/src/web/web_diff.dart';
import 'package:glue/src/web/web_session_view.dart';
import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:glue_server/glue_server.dart';

/// Drives live agent turns and tool approval prompts for [WebSessionBridge].
class WebTurnRunner {
  WebTurnRunner({
    required this.services,
    required this.sessionManagerGetter,
    required this.approvalModeGetter,
    required this.approvalModeSetter,
    required this.autoApprovedTools,
    required this.liveMessages,
    required this.touchedFiles,
    required this.usageStatsGetter,
    required this.usagePayloadBuilder,
    this.contextBreakdownBuilder,
    required this.ensureSessionStore,
    required this.onInitialPrompt,
    required this.onTurnComplete,
    required this.broadcast,
  });

  final AppServices services;
  final SessionManager Function() sessionManagerGetter;
  final ApprovalMode Function() approvalModeGetter;
  final void Function(ApprovalMode mode) approvalModeSetter;
  final Set<String> autoApprovedTools;
  final List<Map<String, Object?>> liveMessages;
  final List<String> touchedFiles;
  final UsageStats Function() usageStatsGetter;
  final Map<String, Object?> Function() usagePayloadBuilder;
  final Map<String, Object?> Function()? contextBreakdownBuilder;
  final void Function() ensureSessionStore;
  final void Function(String userText) onInitialPrompt;
  final void Function() onTurnComplete;
  final void Function(String method, Map<String, Object?> params) broadcast;

  bool _busy = false;
  bool get isBusy => _busy;

  StreamSubscription<AgentEvent>? _activeTurnSub;
  final Map<String, Completer<String>> _pendingPermissions = {};
  int _permissionCounter = 0;

  Map<String, Object?>? _activeAssistantMsg;
  final Map<String, Map<String, Object?>> _activeTools = {};
  StringBuffer _turnText = StringBuffer();
  StringBuffer _turnThinking = StringBuffer();

  void resetTransientState() {
    _activeTools.clear();
    _activeAssistantMsg = null;
  }

  Map<String, Object?> startTurn(Map<String, Object?> params) {
    if (_busy) {
      throw const WebRpcException(
        JsonRpcErrorCode.invalidRequest,
        'A turn is already in progress.',
      );
    }
    final text = (params['text'] as String? ?? '').trim();
    if (text.isEmpty) {
      throw const WebRpcException(
        JsonRpcErrorCode.invalidParams,
        'text cannot be empty',
      );
    }
    final modeArg = params['approvalMode'] as String?;
    if (modeArg == 'auto') {
      approvalModeSetter(ApprovalMode.auto);
    } else if (modeArg == 'confirm') {
      approvalModeSetter(ApprovalMode.confirm);
    }

    ensureSessionStore();
    final sessionManager = sessionManagerGetter();
    sessionManager.logEvent('user_message', {'text': text});
    liveMessages.add({'role': 'user', 'text': text});
    onInitialPrompt(text);

    _busy = true;
    _activeAssistantMsg = null;
    _activeTools.clear();
    _turnText = StringBuffer();
    _turnThinking = StringBuffer();

    final stream = services.agent.run(text);
    _activeTurnSub = stream.listen(
      _onAgentEvent,
      onError: _onAgentStreamError,
      onDone: _onAgentStreamDone,
      cancelOnError: true,
    );

    return {
      'accepted': true,
      'sessionId': sessionManager.currentSessionId?.value,
    };
  }

  Map<String, Object?> replyPermission(Map<String, Object?> params) {
    final requestId = (params['requestId'] as String? ?? '').trim();
    final decision = (params['decision'] as String? ?? 'deny').trim();
    final completer = _pendingPermissions.remove(requestId);
    if (completer == null) {
      throw WebRpcException(
        JsonRpcErrorCode.invalidParams,
        'Unknown or expired permission request: $requestId',
      );
    }
    if (!completer.isCompleted) {
      completer.complete(decision);
    }
    return {'ok': true};
  }

  Future<bool> cancel({required bool broadcastDone}) async {
    if (!_busy && _pendingPermissions.isEmpty) return false;
    for (final c in _pendingPermissions.values.toList()) {
      if (!c.isCompleted) c.complete('deny');
    }
    _pendingPermissions.clear();
    services.agent.abort();
    await _activeTurnSub?.cancel();
    _activeTurnSub = null;
    services.agent.ensureToolResultsComplete();
    _flushThinking();
    _flushText();
    if (_activeAssistantMsg != null) {
      _activeAssistantMsg!['streaming'] = false;
      _activeAssistantMsg = null;
    }
    _busy = false;
    if (broadcastDone) {
      final sessionManager = sessionManagerGetter();
      broadcast(WebNotification.turnNotice, {
        'message': 'Turn cancelled.',
        'kind': 'info',
      });
      broadcast(WebNotification.turnDone, {
        'sessionId': sessionManager.currentSessionId?.value,
        'usage': usagePayloadBuilder(),
        if (contextBreakdownBuilder != null)
          'contextBreakdown': contextBreakdownBuilder!(),
        'sessions': serializeSessionList(
          sessionManager.listSessions(),
          sessionsDir: services.environment.sessionsDir,
        ),
      });
    }
    return true;
  }

  Map<String, Object?> _ensureActiveAssistant() {
    if (_activeAssistantMsg != null) return _activeAssistantMsg!;
    final msg = <String, Object?>{
      'role': 'assistant',
      'text': '',
      'thought': '',
      'thoughtDuration': '',
      'tools': <Map<String, Object?>>[],
      'streaming': true,
    };
    liveMessages.add(msg);
    _activeAssistantMsg = msg;
    return msg;
  }

  void _flushThinking() {
    if (_turnThinking.isEmpty) return;
    sessionManagerGetter().logEvent('assistant_thinking', {
      'text': _turnThinking.toString(),
    });
    _turnThinking = StringBuffer();
  }

  void _flushText() {
    if (_turnText.isEmpty) return;
    sessionManagerGetter().logEvent('assistant_message', {
      'text': _turnText.toString(),
    });
    _turnText = StringBuffer();
  }

  void _onAgentEvent(AgentEvent event) {
    final sessionManager = sessionManagerGetter();
    switch (event) {
      case AgentThinkingDelta(:final delta):
        _turnThinking.write(delta);
        final a = _ensureActiveAssistant();
        a['thought'] = '${a['thought'] ?? ''}$delta';
        broadcast(WebNotification.turnThinking, {'text': delta});

      case AgentTextDelta(:final delta):
        _flushThinking();
        _turnText.write(delta);
        final a = _ensureActiveAssistant();
        a['text'] = '${a['text'] ?? ''}$delta';
        broadcast(WebNotification.turnText, {'text': delta});

      case AgentToolCallPending(:final id, :final name):
        _flushThinking();
        final a = _ensureActiveAssistant();
        final tools = a['tools']! as List<Map<String, Object?>>;
        _activeTools.putIfAbsent(id.value, () {
          final entry = <String, Object?>{
            'id': id.value,
            'name': name,
            'arg': '',
            'status': 'pending',
            'output': '',
            'diff': null,
          };
          tools.add(entry);
          return entry;
        });
        broadcast(WebNotification.turnToolPending, {
          'callId': id.value,
          'name': name,
        });

      case AgentToolCall(:final call):
        _flushThinking();
        _flushText();
        final targetName = call.name == 'call_tool'
            ? (CallTool.targetNameFromArgs(call.arguments) ??
                  extractCallToolTargetName(call.arguments))
            : null;
        final innerArgs = targetName != null
            ? extractCallToolArguments(call.arguments)
            : const <String, dynamic>{};
        final summary = formatToolSummary(call.name, call.arguments);
        final targetSummary = targetName != null
            ? formatToolSummary(targetName, innerArgs)
            : null;
        final filePath = extractToolFilePath(
          call.name,
          call.arguments,
          cwd: services.environment.cwd,
        );
        if (filePath != null && !touchedFiles.contains(filePath)) {
          touchedFiles.add(filePath);
        }
        final a = _ensureActiveAssistant();
        final tools = a['tools']! as List<Map<String, Object?>>;
        final entry = _activeTools.putIfAbsent(call.id.value, () {
          final created = <String, Object?>{
            'id': call.id.value,
            'name': call.name,
            'arg': summary,
            'targetName': ?targetName,
            if (targetSummary != null && targetSummary.isNotEmpty)
              'targetSummary': targetSummary,
            'status': 'running',
            'output': '',
            'diff': null,
          };
          tools.add(created);
          return created;
        });
        entry['arg'] = summary;
        if (targetName != null) entry['targetName'] = targetName;
        if (targetSummary != null && targetSummary.isNotEmpty) {
          entry['targetSummary'] = targetSummary;
        }
        entry['status'] = 'running';

        sessionManager.logEvent('tool_call', {
          'id': call.id.value,
          'name': call.name,
          'arguments': call.arguments,
        });
        broadcast(WebNotification.turnToolStart, {
          'callId': call.id.value,
          'name': call.name,
          'summary': summary,
          'targetName': ?targetName,
          if (targetSummary != null && targetSummary.isNotEmpty)
            'targetSummary': targetSummary,
          'filePath': ?filePath,
        });
        unawaited(_resolveAndExecuteTool(call, summary));

      case AgentToolResult(:final result):
        final diffLines = buildToolDiffLines(result);
        final entry = _activeTools[result.callId.value];
        if (entry != null) {
          entry['status'] = result.success ? 'ok' : 'err';
          entry['output'] = result.content;
          if (diffLines != null && diffLines.isNotEmpty) {
            entry['diff'] = diffLines;
          }
        }
        sessionManager.logEvent('tool_result', {
          'call_id': result.callId.value,
          'content': result.content,
          'success': result.success,
          'status': result.success ? 'completed' : 'failed',
          'summary': ?result.summary,
          if (result.metadata.isNotEmpty) 'metadata': result.metadata,
        });
        broadcast(WebNotification.turnToolResult, {
          'callId': result.callId.value,
          'name': entry?['name'] ?? 'tool',
          'success': result.success,
          'content': result.content,
          if (diffLines != null && diffLines.isNotEmpty) 'diff': diffLines,
        });

      case AgentUsage(:final usage):
        usageStatsGetter().record(usage);
        sessionManager.recordUsage(UsageStats()..record(usage), role: 'main');
        broadcast(WebNotification.turnUsage, {
          ...usagePayloadBuilder(),
          if (contextBreakdownBuilder != null)
            'contextBreakdown': contextBreakdownBuilder!(),
        });

      case AgentNotice(:final message, :final kind):
        sessionManager.logEvent('agent_notice', {
          'kind': kind,
          'message': message,
        });
        liveMessages.add({
          'role': 'notice',
          'text': message,
          'isError': kind == 'error',
        });
        broadcast(WebNotification.turnNotice, {
          'message': message,
          'kind': kind,
        });

      case AgentError(:final error):
        _finishWithError(error);

      case AgentDone():
        _finishSuccess();
    }
  }

  Future<void> _resolveAndExecuteTool(ToolCall call, String summary) async {
    final gate = PermissionGate(
      approvalMode: approvalModeGetter(),
      trustedTools: autoApprovedTools,
      tools: services.agent.tools,
      cwd: services.environment.cwd,
    );

    bool granted;
    try {
      switch (gate.resolve(call)) {
        case PermissionDecision.allow:
          granted = true;
        case PermissionDecision.deny:
          granted = false;
        case PermissionDecision.ask:
          final effectiveName = gate.effectiveToolName(call);
          final isDeferredTarget =
              services.agent.tools[call.name] is CallTool &&
              effectiveName != call.name;
          final promptArgs = isDeferredTarget
              ? extractCallToolArguments(call.arguments)
              : call.arguments;
          final promptSummary = isDeferredTarget
              ? formatToolSummary(effectiveName, promptArgs)
              : summary;
          final requestId = 'perm-${++_permissionCounter}';
          final completer = Completer<String>();
          _pendingPermissions[requestId] = completer;
          broadcast(WebNotification.turnPermissionRequest, {
            'requestId': requestId,
            'callId': call.id.value,
            'name': effectiveName,
            'summary': promptSummary.isNotEmpty ? promptSummary : effectiveName,
            'arguments': promptArgs,
          });
          final decision = await completer.future;
          _pendingPermissions.remove(requestId);
          if (decision == 'always') {
            approvalModeSetter(ApprovalMode.auto);
            granted = true;
          } else if (decision == 'trust') {
            if (effectiveName != 'call_tool') {
              autoApprovedTools.add(effectiveName);
            }
            granted = true;
          } else {
            granted = decision == 'allow';
          }
      }
    } on Object {
      granted = false;
    }

    if (!_busy) return;
    try {
      final result = granted
          ? await services.agent.executeTool(call)
          : ToolResult.denied(call.id);
      services.agent.completeToolCall(result.withCallId(call.id));
    } on Object catch (e) {
      services.agent.completeToolCall(
        ToolResult(callId: call.id, success: false, content: 'Tool error: $e'),
      );
    }
  }

  void _finishSuccess() {
    if (!_busy) return;
    _flushThinking();
    _flushText();
    if (_activeAssistantMsg != null) {
      _activeAssistantMsg!['streaming'] = false;
      _activeAssistantMsg = null;
    }
    _busy = false;
    _activeTurnSub = null;
    onTurnComplete();
    final sessionManager = sessionManagerGetter();
    broadcast(WebNotification.turnDone, {
      'sessionId': sessionManager.currentSessionId?.value,
      'usage': usagePayloadBuilder(),
      if (contextBreakdownBuilder != null)
        'contextBreakdown': contextBreakdownBuilder!(),
      'sessions': serializeSessionList(
        sessionManager.listSessions(),
        sessionsDir: services.environment.sessionsDir,
      ),
    });
  }

  void _finishWithError(Object error) {
    _flushThinking();
    _flushText();
    if (_activeAssistantMsg != null) {
      _activeAssistantMsg!['streaming'] = false;
      _activeAssistantMsg = null;
    }
    _busy = false;
    _activeTurnSub = null;
    final authError = error is ProviderAuthException ? error : null;
    final message = error.toString();
    liveMessages.add({'role': 'notice', 'text': message, 'isError': true});
    broadcast(WebNotification.turnError, {
      'message': message,
      if (authError != null) 'authRequired': true,
      'providerId': ?authError?.providerId,
    });
  }

  void _onAgentStreamError(Object error, StackTrace _) {
    if (_busy) _finishWithError(error);
  }

  void _onAgentStreamDone() {
    if (_busy) _finishSuccess();
  }
}
