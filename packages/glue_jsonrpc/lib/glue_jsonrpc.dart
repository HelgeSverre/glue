/// JSON-RPC 2.0 wire vocabulary and transports.
///
/// Shared by both protocol clients in the monorepo:
///
/// - `glue_server` speaks ACP (Agent Client Protocol) to editors.
/// - `glue_strategies` speaks MCP (Model Context Protocol) to tool servers.
///
/// Pure protocol: no knowledge of agents, tools, or ACP/MCP semantics.
/// Keeping it below both consumers is what stops the strategies layer from
/// depending on a surface adapter package.
library;

export 'package:glue_jsonrpc/src/codec.dart';
export 'package:glue_jsonrpc/src/messages.dart';
export 'package:glue_jsonrpc/src/transport.dart';
export 'package:glue_jsonrpc/src/websocket_transport.dart';
