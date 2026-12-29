/// Surface adapters that expose Glue's harness over external protocols.
///
/// Today: ACP (Agent Client Protocol). Planned: MCP (Model Context
/// Protocol). See `docs/plans/2026-02-27-acp-webui.md` and
/// `docs/plans/2026-04-29-mcp-client.md`.
///
/// This package depends only on `glue_core` for typed messages — it has
/// **no** runtime dependency on `glue_harness` or `glue_strategies`.
/// The harness feeds the server `AgentEvent`s and the server maps them to
/// ACP `session/update` notifications. That keeps the protocol surface
/// independent of which harness/runtime is on the other side.
library;

export 'package:glue_server/src/acp/agent_event_mapping.dart';
export 'package:glue_server/src/acp/content.dart';
export 'package:glue_server/src/acp/http_host.dart';
export 'package:glue_server/src/acp/messages.dart';
export 'package:glue_server/src/acp/server.dart';
export 'package:glue_server/src/web/web_host.dart';
export 'package:glue_server/src/web/web_protocol.dart';
export 'package:glue_server/src/web/web_server.dart';
// JSON-RPC framing is a shared protocol library, not an ACP concern.
// Re-exported so `package:glue_server/glue_server.dart` stays a complete
// import for ACP consumers.
export 'package:glue_jsonrpc/glue_jsonrpc.dart';
