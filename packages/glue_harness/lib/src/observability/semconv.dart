import 'dart:convert';

import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/src/observability/redaction.dart';

/// Maps a Glue provider ID (e.g. `anthropic`, `gemini`, `mistral`, `malm`)
/// to its canonical OpenTelemetry GenAI `gen_ai.provider.name` value.
///
/// Well-known values follow the OTel GenAI semantic conventions
/// (`anthropic`, `openai`, `gcp.gemini`, `mistral_ai`, `groq`, etc.), which
/// are recognized by LLMFlow, Arize Phoenix, Jaeger, and other collectors.
String? normalizeGenAiProvider(String? providerId) {
  final raw = providerId?.trim().toLowerCase();
  if (raw == null || raw.isEmpty) return null;
  return switch (raw) {
    'anthropic' => 'anthropic',
    'openai' => 'openai',
    'gemini' || 'google' || 'google-ai' => 'gcp.gemini',
    'mistral' || 'mistral_ai' => 'mistral_ai',
    'groq' => 'groq',
    'ollama' => 'ollama',
    'openrouter' => 'openrouter',
    'copilot' || 'github-copilot' => 'github_copilot',
    'opencode' => 'opencode',
    _ => raw,
  };
}

/// Splits a Glue model identifier (either bare `claude-haiku-5-5` or qualified
/// `anthropic/claude-haiku-5-5`) plus an optional explicit [providerId] into
/// normalized `(provider, model)` values suitable for `gen_ai.provider.name`
/// and `gen_ai.request.model`.
({String? provider, String model}) resolveGenAiModel(
  String modelId, {
  String? providerId,
}) {
  final trimmed = modelId.trim();
  String? inferredProvider = providerId;
  var bareModel = trimmed;
  final slash = trimmed.indexOf('/');
  if (slash > 0 && slash < trimmed.length - 1) {
    inferredProvider ??= trimmed.substring(0, slash);
    bareModel = trimmed.substring(slash + 1);
  }
  return (provider: normalizeGenAiProvider(inferredProvider), model: bareModel);
}

/// Serializes Glue [Message] history into the OpenTelemetry GenAI semantic
/// convention `gen_ai.input.messages` JSON shape.
String encodeGenAiInputMessages(List<Message> messages) {
  final out = <Map<String, dynamic>>[];
  for (final message in messages) {
    final parts = <Map<String, dynamic>>[];
    if (message.role == Role.toolResult) {
      parts.add({
        'type': 'tool_call_response',
        if (message.toolCallId != null) 'id': message.toolCallId,
        if (message.toolName != null) 'name': message.toolName,
        'response': message.text ?? '',
      });
      out.add({'role': 'tool', 'parts': parts});
      continue;
    }

    if (message.text != null && message.text!.isNotEmpty) {
      parts.add({'type': 'text', 'content': message.text});
    }
    for (final call in message.toolCalls) {
      parts.add({
        'type': 'tool_call',
        'id': call.id.value,
        'name': call.name,
        'arguments': call.arguments,
      });
    }
    if (parts.isEmpty) {
      parts.add({'type': 'text', 'content': ''});
    }
    out.add({'role': message.role.name, 'parts': parts});
  }
  return jsonEncode(out);
}

/// Serializes a streamed assistant response into the OpenTelemetry GenAI
/// semantic convention `gen_ai.output.messages` JSON shape.
String encodeGenAiOutputMessages(String text, List<ToolCall> toolCalls) {
  final parts = <Map<String, dynamic>>[];
  if (text.isNotEmpty) {
    parts.add({'type': 'text', 'content': text});
  }
  for (final call in toolCalls) {
    parts.add({
      'type': 'tool_call',
      'id': call.id.value,
      'name': call.name,
      'arguments': call.arguments,
    });
  }
  return jsonEncode([
    {
      'role': 'assistant',
      'parts': parts,
      'finish_reason': toolCalls.isNotEmpty ? 'tool_calls' : 'stop',
    },
  ]);
}

/// Dual OTel GenAI + OpenInference span attributes for a root `agent.turn`.
Map<String, dynamic> buildAgentTurnAttributes({
  required String modelId,
  String? providerId,
  String? sessionId,
  required String command,
  required String input,
  required int messageLength,
  String agentName = 'glue',
}) {
  final resolved = resolveGenAiModel(modelId, providerId: providerId);
  final sid = sessionId ?? '';
  return {
    'openinference.span.kind': 'AGENT',
    'gen_ai.operation.name': 'invoke_agent',
    'gen_ai.agent.name': agentName,
    if (resolved.provider != null) 'gen_ai.provider.name': resolved.provider,
    'gen_ai.request.model': resolved.model,
    if (sid.isNotEmpty) ...{'session.id': sid, 'gen_ai.conversation.id': sid},
    'llm.model_name': resolved.model,
    'process.command': command,
    'user.message_length': messageLength,
    'input.value': redactBody(input),
  };
}

/// Dual OTel GenAI + OpenInference span attributes for `agent.iteration`.
Map<String, dynamic> buildAgentIterationAttributes({
  required ({String? provider, String model}) resolvedModel,
  required String agentName,
  required int messageCount,
  required int toolCount,
}) => {
  'openinference.span.kind': 'AGENT',
  'gen_ai.operation.name': 'invoke_agent',
  'gen_ai.agent.name': agentName,
  if (resolvedModel.provider != null)
    'gen_ai.provider.name': resolvedModel.provider,
  'gen_ai.request.model': resolvedModel.model,
  'llm.message_count': messageCount,
  'llm.tool_count': toolCount,
  'llm.model_name': resolvedModel.model,
};

/// Dual OTel GenAI + OpenInference start attributes for `llm.stream`.
Map<String, dynamic> buildLlmStreamStartAttributes({
  required ({String? provider, String model}) resolvedModel,
  required String agentName,
  required List<Message> messages,
  required int toolCount,
}) => {
  'openinference.span.kind': 'LLM',
  'gen_ai.operation.name': 'chat',
  'gen_ai.agent.name': agentName,
  if (resolvedModel.provider != null) ...{
    'gen_ai.provider.name': resolvedModel.provider,
    'llm.provider': resolvedModel.provider,
  },
  'gen_ai.request.model': resolvedModel.model,
  'llm.model_name': resolvedModel.model,
  'llm.input_messages.count': messages.length,
  'llm.tools.count': toolCount,
  'input.value': redactBody(_conversationSummary(messages), maxBytes: 65536),
  'input.mime_type': 'application/json',
  'gen_ai.input.messages': redactBody(
    encodeGenAiInputMessages(messages),
    maxBytes: 65536,
  ),
};

/// Dual OTel GenAI + OpenInference completion attributes for `llm.stream`.
Map<String, dynamic> buildLlmStreamEndAttributes({
  required ({String? provider, String model}) resolvedModel,
  required String assistantText,
  required List<ToolCall> toolCalls,
  required int inputTokens,
  required int outputTokens,
  required int cacheReadTokens,
  required int cacheCreationTokens,
  required int reasoningTokens,
  required bool sawCacheStats,
  Object? error,
  StackTrace? stackTrace,
}) {
  final billableInput = inputTokens + cacheReadTokens;
  final cacheSavingsPct = (sawCacheStats && billableInput > 0)
      ? (cacheReadTokens * 100 / billableInput)
      : 0.0;
  final openInferencePromptTokens =
      inputTokens + cacheReadTokens + cacheCreationTokens;
  final hasOnlyToolCalls = assistantText.isEmpty && toolCalls.isNotEmpty;
  final openInferenceOutputValue = hasOnlyToolCalls
      ? jsonEncode([
          for (final call in toolCalls)
            {
              'id': call.id.value,
              'name': call.name,
              'arguments': call.arguments,
            },
        ])
      : assistantText;

  return {
    'gen_ai.response.model': resolvedModel.model,
    'gen_ai.usage.input_tokens': inputTokens,
    'gen_ai.usage.output_tokens': outputTokens,
    'llm.token_count.prompt': openInferencePromptTokens,
    'llm.token_count.completion': outputTokens,
    'llm.token_count.total': openInferencePromptTokens + outputTokens,
    'llm.output_messages.count': 1,
    'llm.output_text.length': assistantText.length,
    'llm.tool_call_count': toolCalls.length,
    if (sawCacheStats) ...{
      'gen_ai.usage.cache_read.input_tokens': cacheReadTokens,
      'gen_ai.usage.cache_creation.input_tokens': cacheCreationTokens,
      'llm.token_count.prompt_details.cache_read': cacheReadTokens,
      'llm.token_count.prompt_details.cache_write': cacheCreationTokens,
      'llm.cache_read_tokens': cacheReadTokens,
      'llm.cache_creation_tokens': cacheCreationTokens,
      'llm.cache_savings_pct': double.parse(cacheSavingsPct.toStringAsFixed(1)),
    },
    if (reasoningTokens > 0) ...{
      'gen_ai.usage.reasoning.output_tokens': reasoningTokens,
      'llm.token_count.completion_details.reasoning': reasoningTokens,
    },
    'output.value': redactBody(openInferenceOutputValue, maxBytes: 65536),
    'output.mime_type': hasOnlyToolCalls ? 'application/json' : 'text/plain',
    'gen_ai.output.messages': redactBody(
      encodeGenAiOutputMessages(assistantText, toolCalls),
      maxBytes: 65536,
    ),
    if (error != null) ...buildErrorSpanAttributes(error, stackTrace),
  };
}

/// Dual OTel GenAI + OpenInference start attributes for `tool.<name>`.
Map<String, dynamic> buildToolStartAttributes(
  ToolCall call, {
  required String encodedArgs,
  required String redactedArgs,
}) => {
  'openinference.span.kind': 'TOOL',
  'gen_ai.operation.name': 'execute_tool',
  'gen_ai.tool.name': call.name,
  'gen_ai.tool.call.id': call.id.value,
  'gen_ai.tool.type': 'function',
  'gen_ai.tool.call.arguments': redactedArgs,
  'tool_call.id': call.id.value,
  'tool.name': call.name,
  'tool.parameters': redactedArgs,
  'tool.input_size': encodedArgs.length,
  'tool.input': redactedArgs,
  'input.value': redactedArgs,
  'input.mime_type': 'application/json',
};

/// Dual OTel GenAI + OpenInference end attributes for `tool.<name>`.
Map<String, dynamic> buildToolEndAttributes(
  ToolResult result, {
  required int durationMs,
}) {
  final redactedOutput = redactBody(result.content, maxBytes: 65536);
  return {
    'tool.duration_ms': durationMs,
    'tool.success': result.success,
    'tool.output': redactedOutput,
    'output.value': redactedOutput,
    'output.mime_type': 'text/plain',
    'gen_ai.tool.call.result': redactedOutput,
    if (!result.success) ...{'error': true, 'error.message': redactedOutput},
    if (result.summary != null) 'tool.summary': result.summary,
    if (result.metadata.isNotEmpty)
      'tool.metadata': jsonEncode(result.metadata),
  };
}

/// Standard OTel error attributes for failed spans.
Map<String, dynamic> buildErrorSpanAttributes(
  Object error, [
  StackTrace? stackTrace,
]) => {
  'error': true,
  'error.type': error.runtimeType.toString(),
  'error.message': error.toString(),
  if (stackTrace != null) 'error.stack': stackTrace.toString(),
};

String _conversationSummary(List<Message> messages) {
  final out = <Map<String, dynamic>>[];
  for (final message in messages) {
    out.add({
      'role': message.role.name,
      if (message.text != null) 'text': message.text,
      if (message.toolCalls.isNotEmpty)
        'tool_calls': [
          for (final call in message.toolCalls)
            {'id': call.id, 'name': call.name, 'arguments': call.arguments},
        ],
      if (message.toolCallId != null) 'tool_call_id': message.toolCallId,
      if (message.toolName != null) 'tool_name': message.toolName,
    });
  }
  return jsonEncode(out);
}
