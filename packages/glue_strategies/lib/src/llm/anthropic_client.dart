import 'dart:async';

import 'package:http/http.dart' as http;

import 'package:glue_core/glue_core.dart';
import 'package:glue_strategies/src/llm/message_mapper.dart';
import 'package:glue_strategies/src/llm/retry.dart';
import 'package:glue_strategies/src/llm/sse.dart';
import 'package:glue_strategies/src/llm/stream_request.dart';
import 'package:glue_strategies/src/llm/tool_args.dart';
import 'package:glue_strategies/src/llm/tool_schema.dart';

/// LLM client for the Anthropic Messages API with streaming.
///
/// Prompt caching: when [promptCacheEnabled] is true (default), the
/// request body includes a top-level `cache_control: {type: "ephemeral"}`
/// directive. Anthropic's auto-caching advances the cache breakpoint to
/// the last cacheable block on each turn, so a growing conversation
/// accumulates cache hits without the client tracking breakpoint
/// placement explicitly. Caching is GA on Claude 4.x — no beta header
/// needed. Older models silently ignore the directive.
///
/// {@category LLM Providers}
class AnthropicClient implements LlmClient {
  final http.Client Function() _requestClientFactory;
  final String apiKey;
  final String model;
  final String systemPrompt;
  final Uri _baseUri;
  final bool promptCacheEnabled;
  final ReasoningConfig reasoning;

  static const _apiVersion = '2023-06-01';
  static const _defaultBaseUrl = 'https://api.anthropic.com';
  static const _preservedThinkingModels = <String>{
    'claude-haiku-5-5',
    'claude-sonnet-5-6',
    'claude-opus-5-6',
    'claude-fable-5-2',
  };

  /// Claude models that enforce strict cryptographic prefix checks on
  /// preserved thinking blocks across `system`, `tools`, and message history.
  static bool _usesPreservedThinkingBinding(String model) =>
      _preservedThinkingModels.contains(model);

  AnthropicClient({
    required this.apiKey,
    required this.model,
    required this.systemPrompt,
    String baseUrl = _defaultBaseUrl,
    http.Client Function()? requestClientFactory,
    this.promptCacheEnabled = true,
    this.reasoning = const ReasoningConfig(),
    this.maxOutputTokens,
    this.extraHeaders = const {},
  }) : _requestClientFactory = requestClientFactory ?? http.Client.new,
       _baseUri = Uri.parse(baseUrl);

  /// Output cap for a turn. Comes from the catalog's `max_output_tokens`;
  /// the 8192 fallback is only for models the catalog doesn't describe.
  final int? maxOutputTokens;

  /// Extra request headers declared by the provider (`request_headers:` in
  /// the catalog) — proxies and gateways fronting Anthropic need these.
  final Map<String, String> extraHeaders;

  @override
  Stream<LlmChunk> stream(List<Message> messages, {List<Tool>? tools}) {
    const mapper = AnthropicMessageMapper();
    final mapped = mapper.mapMessages(messages, systemPrompt: systemPrompt);

    final body = <String, dynamic>{
      'model': model,
      'max_tokens': maxOutputTokens ?? 8192,
      'stream': true,
      'system': mapped.systemPrompt,
      'messages': mapped.messages,
    };

    if (tools != null && tools.isNotEmpty) {
      body['tools'] = const AnthropicToolEncoder().encodeAll(tools);
    }

    if (promptCacheEnabled) {
      // Top-level auto-caching: Anthropic advances the cache breakpoint
      // to the last cacheable block (system → tools → messages) so the
      // largest stable prefix accrues cache hits across turns. No
      // mapper changes needed; older models that don't support caching
      // silently ignore this field.
      body['cache_control'] = {'type': 'ephemeral'};
    }

    if (reasoning.effort != ReasoningEffort.auto) {
      if (reasoning.effort == ReasoningEffort.off) {
        body['thinking'] = {'type': 'disabled'};
      } else {
        body['output_config'] = {'effort': reasoning.effort.name};
        body['thinking'] = {'type': 'adaptive'};
      }
    }

    final headers = <String, String>{
      'content-type': 'application/json',
      'x-api-key': apiKey,
      'anthropic-version': _apiVersion,
      ...extraHeaders.map((key, value) => MapEntry(key.toLowerCase(), value)),
    };
    if (_usesPreservedThinkingBinding(model)) {
      if (reasoning.effort == ReasoningEffort.off) {
        // Binding controls cannot accompany disabled thinking. Old reasoning
        // may be invalid after a resume, compaction, or tool-set change.
        for (final message in mapped.messages) {
          if (message['role'] != 'assistant') continue;
          (message['content'] as List<Map<String, dynamic>>).removeWhere(
            (block) =>
                block['type'] == 'thinking' ||
                block['type'] == 'redacted_thinking',
          );
        }
        mapped.messages.removeWhere(
          (message) => (message['content'] as List).isEmpty,
        );
      } else {
        body['thinking'] = {
          'type': 'adaptive',
          'display': reasoning.showThoughts ? 'summarized' : 'omitted',
          // Glue can edit history and rebuild system prompts between turns.
          // Let the API discard only the reasoning invalidated by those edits.
          'block_binding': {'prefix_mismatch_behavior': 'drop_block'},
        };
        headers['anthropic-beta'] = [
          if (headers['anthropic-beta'] case final String betas) betas,
          'thinking-binding-controls-2026-08-01',
        ].join(',');
      }
    }

    return retryStream(
      () => sendAndStream(
        requestClientFactory: _requestClientFactory,
        uri: _baseUri.resolve('/v1/messages'),
        headers: headers,
        body: body,
        providerName: 'Anthropic',
        parse: (bytes) => parseStreamEvents(
          decodeSseJson(bytes),
          showThoughts: reasoning.showThoughts,
        ),
      ),
    );
  }

  /// Parse Anthropic SSE event payloads into [LlmChunk]s.
  ///
  /// Exposed as static for testability (can feed synthetic events).
  static Stream<LlmChunk> parseStreamEvents(
    Stream<Map<String, dynamic>> events, {
    bool showThoughts = true,
  }) async* {
    // Buffer for accumulating partial tool use input JSON.
    final toolBuffers = <int, ToolArgsBuffer<ToolCallId>>{};
    final thinkingBlocks = <int, Map<String, dynamic>>{};
    int inputTokens = 0;
    int outputTokens = 0;
    int? cacheReadTokens;
    int? cacheCreationTokens;
    int? reasoningTokens;

    await for (final event in events) {
      final type = event['type'] as String?;

      switch (type) {
        case 'message_start':
          final usage = (event['message'] as Map?)?['usage'] as Map?;
          if (usage != null) {
            inputTokens = (usage['input_tokens'] as int?) ?? 0;
            // Per current Anthropic docs, the message_start usage block
            // carries cache statistics. Both fields may be absent on a
            // cold cache or on providers that proxy without forwarding
            // them — leave the locals null in that case so UsageInfo
            // distinguishes "not reported" from "zero".
            final cacheRead = usage['cache_read_input_tokens'];
            if (cacheRead is int) cacheReadTokens = cacheRead;
            final cacheCreate = usage['cache_creation_input_tokens'];
            if (cacheCreate is int) cacheCreationTokens = cacheCreate;
          }

        case 'content_block_start':
          final index = event['index'] as int;
          final block = event['content_block'] as Map<String, dynamic>;
          if (block['type'] == 'tool_use') {
            final id = ToolCallId(block['id'] as String);
            final name = block['name'] as String;
            toolBuffers[index] = ToolArgsBuffer(id: id, name: name);
            yield ToolCallStart(id: id, name: name);
          } else if (block['type'] == 'thinking' ||
              block['type'] == 'redacted_thinking') {
            thinkingBlocks[index] = Map<String, dynamic>.from(block);
          }

        case 'content_block_delta':
          final index = event['index'] as int;
          final delta = event['delta'] as Map<String, dynamic>;
          final deltaType = delta['type'] as String?;

          if (deltaType == 'text_delta') {
            yield TextDelta(delta['text'] as String);
          } else if (deltaType == 'thinking_delta') {
            // Extended-thinking blocks. `redacted_thinking` blocks (base64
            // signed payloads for safety-sensitive reasoning) carry no
            // human-readable content and are intentionally ignored here.
            final thinking = delta['thinking'];
            if (thinking is String && thinking.isNotEmpty) {
              if (showThoughts) yield ThinkingDelta(thinking);
              final block = thinkingBlocks[index];
              if (block != null) {
                block['thinking'] = '${block['thinking'] ?? ''}$thinking';
              }
            }
          } else if (deltaType == 'signature_delta') {
            final block = thinkingBlocks[index];
            if (block != null) {
              block['signature'] =
                  '${block['signature'] ?? ''}${delta['signature']}';
            }
          } else if (deltaType == 'input_json_delta') {
            toolBuffers[index]?.write(delta['partial_json'] as String);
          }

        case 'content_block_stop':
          final index = event['index'] as int;
          final buf = toolBuffers.remove(index);
          if (buf != null) {
            yield ToolCallComplete(
              ToolCall(
                id: buf.id,
                name: buf.name,
                arguments: buf.finalizeArguments(),
              ),
            );
          }
          final thinking = thinkingBlocks.remove(index);
          if (thinking != null) yield ReasoningArtifactChunk(thinking);

        case 'message_delta':
          if ((event['delta'] as Map?)?['stop_reason'] == 'refusal') {
            throw Exception('Anthropic refused this request (refusal).');
          }
          final usage = event['usage'] as Map?;
          if (usage != null) {
            outputTokens = (usage['output_tokens'] as int?) ?? 0;
            reasoningTokens =
                (usage['output_tokens_details'] as Map?)?['thinking_tokens']
                    as int?;
          }

        case 'message_stop':
          yield UsageInfo(
            inputTokens: inputTokens,
            outputTokens: outputTokens,
            cacheReadTokens: cacheReadTokens,
            cacheCreationTokens: cacheCreationTokens,
            reasoningTokens: reasoningTokens,
          );

        case 'error':
          // Anthropic streams `{"type":"error","error":{...}}` then closes the
          // connection (e.g. `overloaded_error`, `api_error`). Without this the
          // parser would swallow the event and a truncated turn would look like
          // a clean success. Throw so the agent loop surfaces an AgentError
          // instead of committing a partial assistant turn.
          final err = (event['error'] as Map?)?.cast<String, dynamic>();
          final errType = err?['type'] as String?;
          final message = err?['message'] as String? ?? 'unknown error';
          throw Exception(
            'Anthropic stream error'
            '${errType != null ? ' ($errType)' : ''}: $message',
          );
      }
    }
  }
}
