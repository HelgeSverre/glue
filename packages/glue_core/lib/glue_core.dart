/// Pure-data type vocabulary shared across Glue's harness, strategies,
/// and surfaces.
///
/// This package stays intentionally low-dependency. Anything that needs
/// HTTP, file I/O, or a runtime service belongs in a higher layer (see
/// `docs/plans/2026-04-29-harness-layers.md`). The catalog data types are
/// the current exception: they use `dart_mappable` so the bundled model
/// snapshot and the runtime types share one serialization shape.
///
/// Re-exports:
///
/// - Identity types ([SessionId], [ProjectId], …)
/// - Glue's on-disk locations ([resolveGlueDir] and friends)
/// - POSIX shell quoting ([shQuote], [shQuotePath])
/// - [bestEffort] for the cleanup paths that must not mask a failure
/// - Conversation messages and tool-call vocabulary ([Message],
///   [ToolCall], [LlmChunk], [Tool], [ToolResult])
/// - The agent event vocabulary ([AgentEvent] and variants) — the single
///   event model shared by the harness and every surface
/// - Catalog data types ([ModelRef], [ModelCatalog], [ProviderDef])
/// - [AppConstants] (timeouts, defaults, package version)
library;

export 'package:glue_core/src/agent_event.dart';
export 'package:glue_core/src/app_constants.dart';
export 'package:glue_core/src/best_effort.dart';
export 'package:glue_core/src/content_part.dart';
export 'package:glue_core/src/context_config.dart';
export 'package:glue_core/src/glue_home.dart';
export 'package:glue_core/src/ids.dart';
export 'package:glue_core/src/llm_client.dart';
export 'package:glue_core/src/message.dart';
export 'package:glue_core/src/model_catalog.dart';
export 'package:glue_core/src/model_ref.dart';
export 'package:glue_core/src/running_command_handle.dart';
export 'package:glue_core/src/runtime_event.dart';
export 'package:glue_core/src/shell_quote.dart';
export 'package:glue_core/src/tool.dart';
export 'package:glue_core/src/usage_report.dart';
export 'package:glue_core/src/usage_stats.dart';
export 'package:glue_core/src/workspace_mapping.dart';
