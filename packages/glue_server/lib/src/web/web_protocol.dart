/// Wire protocol constants and delegate contract for the Glue Web UI server.
///
/// The Web UI speaks JSON-RPC 2.0 over a same-origin WebSocket (`/ws`).
/// Keeping this contract inside `glue_server` (adapter layer) keeps the HTTP
/// and WebSocket transport independent of `glue_harness` so tests can exercise
/// the transport and protocol without booting a full harness.
library;

/// Client → server JSON-RPC request methods.
abstract final class WebMethod {
  static const String bootstrap = 'bootstrap';
  static const String sessionList = 'session.list';
  static const String sessionCreate = 'session.create';
  static const String sessionLoad = 'session.load';
  static const String sessionDelete = 'session.delete';
  static const String sessionRename = 'session.rename';
  static const String sessionFork = 'session.fork';
  static const String turnSend = 'turn.send';
  static const String turnCancel = 'turn.cancel';
  static const String turnRewind = 'turn.rewind';
  static const String permissionReply = 'permission.reply';
  static const String commandRun = 'command.run';
  static const String filesSearch = 'files.search';
  static const String skillsList = 'skills.list';
  static const String skillsActivate = 'skills.activate';
  static const String providerList = 'provider.list';
  static const String providerAuthStart = 'provider.auth.start';
  static const String providerAuthSubmit = 'provider.auth.submit';
  static const String providerAuthCancel = 'provider.auth.cancel';
  static const String providerRemove = 'provider.remove';
  static const String providerTest = 'provider.test';
}

/// Server → client JSON-RPC notification methods.
abstract final class WebNotification {
  static const String turnText = 'turn.text';
  static const String turnThinking = 'turn.thinking';
  static const String turnToolPending = 'turn.tool_pending';
  static const String turnToolStart = 'turn.tool_start';
  static const String turnToolResult = 'turn.tool_result';
  static const String turnPermissionRequest = 'turn.permission_request';
  static const String turnUsage = 'turn.usage';
  static const String turnCompacted = 'turn.compacted';
  static const String turnNotice = 'turn.notice';
  static const String turnDone = 'turn.done';
  static const String turnError = 'turn.error';
  static const String sessionUpdated = 'session.updated';
  static const String providerAuthProgress = 'provider.auth.progress';
}

/// Server → client notification callback bound to one WebSocket connection.
typedef WebNotifyFn = void Function(String method, Map<String, Object?> params);

/// Adapter implemented by the CLI surface (`cli/lib/src/web/`) to bind the
/// Web UI JSON-RPC server onto the Glue harness (`ServiceLocator`,
/// `SessionManager`, `AgentCore`, `ContextManager`, `PermissionGate`).
abstract class WebServerDelegate {
  /// Called once when the WebSocket connection attaches so the delegate can
  /// emit streaming notifications (`turn.*`, `provider.auth.progress`, …).
  void attachNotifier(WebNotifyFn notify);

  /// Dispatch a client JSON-RPC request and return its JSON result object.
  Future<Map<String, Object?>> handleRequest(
    String method,
    Map<String, Object?> params,
  );

  /// Clean up per-connection state (cancel active turns, pending permissions,
  /// active OAuth device-code polls, and release session locks if appropriate).
  Future<void> dispose();
}
