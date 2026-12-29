/// Abstract LLM client interface — wraps any provider (Anthropic, OpenAI, …).
///
/// **Status:** part of the proposed core data model — see
/// `docs/plans/2026-04-29-harness-layers.md`. Originally lived in
/// `agent/agent_core.dart`; relocated so strategies (LLM clients,
/// providers) can implement this contract without crossing the harness
/// boundary.
library;

import 'package:glue_core/src/message.dart';
import 'package:glue_core/src/tool.dart';

/// Abstract LLM client — wraps any provider (Anthropic, OpenAI, etc.).
///
/// Implementations stream [LlmChunk]s for a given conversation and optional
/// tool definitions.
abstract class LlmClient {
  /// Streams a response for the given [messages].
  ///
  /// If [tools] are provided the model may emit [ToolCallComplete] chunks.
  Stream<LlmChunk> stream(List<Message> messages, {List<Tool>? tools});
}

/// Optional capability for an [LlmClient] that knows its model's effective
/// context window. Kept separate from [LlmClient] (rather than a member with
/// a default) because clients use `implements LlmClient`, which would force
/// every client to redeclare the member. Only clients that can resolve a
/// window — today just Ollama — opt in; the context-occupancy gauge
/// type-checks for this and uses the catalog window otherwise.
abstract interface class ContextWindowAware {
  /// The model's effective context window in tokens, or `null` when not yet
  /// resolved / unknown.
  int? get contextWindow;
}

/// Thrown by an [LlmClient] when the underlying model rejects a request
/// for trying to use tool calling on a model that doesn't support it.
///
/// Today Ollama is the only provider that exposes models lacking tool
/// calling — its `/api/chat` endpoint returns
/// `400 {"error":"<model> does not support tools"}` on the first turn
/// that includes a `tools` array. `OllamaClient` recognises that exact
/// shape and rethrows this typed exception. Other adapters may grow
/// the same throw if they ever expose tool-less models.
///
/// `AgentCore` catches this, sets its [Tool] filter to reject everything,
/// emits a one-time notice, and retries the turn in chat-only mode —
/// the user keeps their session rather than crashing on turn one.
class ToolsNotSupportedException implements Exception {
  const ToolsNotSupportedException(this.modelId);

  /// The API id of the model that rejected tools — e.g. `qwen2.5:7b`.
  final String modelId;

  @override
  String toString() =>
      'ToolsNotSupportedException: model "$modelId" does not support '
      'tool calling';
}

/// Thrown when a provider's credentials are missing, invalid, expired, or
/// rejected (HTTP 401/403).
///
/// Never retried by `retryStream`. Surfaces an actionable remediation message
/// pointing the user to `/provider add <id>` or `/model`.
class ProviderAuthException implements Exception {
  const ProviderAuthException({
    required this.providerId,
    required this.message,
    this.statusCode,
    this.envVar,
  });

  final String providerId;
  final String message;
  final int? statusCode;
  final String? envVar;

  @override
  String toString() => message;
}

/// Placeholder [LlmClient] installed when interactive Glue boots (or switches
/// to a model) whose provider has no credentials configured yet.
///
/// Lets the TUI open cleanly so the user can run `/provider add <id>` or
/// `/model` instead of crashing before launch. Any attempt to stream a prompt
/// fails immediately with [ProviderAuthException] without making a doomed
/// network request.
class UnconfiguredLlmClient implements LlmClient {
  const UnconfiguredLlmClient({
    required this.providerId,
    required this.modelRef,
    this.envVar,
    this.connectedProviders = const [],
  });

  final String providerId;
  final String modelRef;
  final String? envVar;
  final List<String> connectedProviders;

  String get remediationMessage {
    final envHint = envVar != null && envVar!.isNotEmpty
        ? ' or set \$$envVar'
        : '';
    final connectedHint = connectedProviders.isNotEmpty
        ? ' (connected: ${connectedProviders.join(', ')})'
        : '';
    return 'Not connected to "$providerId" (active model: $modelRef). '
        'Run /provider add $providerId$envHint, or /model to switch$connectedHint.';
  }

  @override
  Stream<LlmChunk> stream(List<Message> messages, {List<Tool>? tools}) async* {
    throw ProviderAuthException(
      providerId: providerId,
      message: remediationMessage,
      envVar: envVar,
    );
  }
}
