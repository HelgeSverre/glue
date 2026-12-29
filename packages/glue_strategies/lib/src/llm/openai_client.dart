import 'dart:async';

import 'package:http/http.dart' as http;

import 'package:glue_core/glue_core.dart';
import 'package:glue_strategies/src/llm/message_mapper.dart';
import 'package:glue_strategies/src/llm/retry.dart';
import 'package:glue_strategies/src/llm/sse.dart';
import 'package:glue_strategies/src/llm/stream_request.dart';
import 'package:glue_strategies/src/llm/tool_args.dart';
import 'package:glue_strategies/src/llm/tool_schema.dart';
import 'package:glue_strategies/src/providers/compatibility_profile.dart';

/// LLM client for OpenAI Chat Completions API with streaming.
///
/// Compatibility quirks of OpenAI-shaped endpoints (Groq, Ollama, OpenRouter,
/// vLLM, Mistral) are handled by the injected [CompatibilityProfile] — this
/// client stays protocol-shaped and does not branch on vendor id.
///
/// {@category LLM Providers}
class OpenAiClient implements LlmClient {
  final http.Client Function() _requestClientFactory;
  final String apiKey;
  final String model;
  final String systemPrompt;
  final String baseUrl;
  final CompatibilityProfile profile;
  final Map<String, String> extraHeaders;
  final Uri _baseUri;
  final ReasoningConfig reasoning;
  final int? maxOutputTokens;
  final String? promptCacheKey;

  OpenAiClient({
    required this.apiKey,
    required this.model,
    required this.systemPrompt,
    required this.baseUrl,
    this.profile = CompatibilityProfile.openai,
    this.extraHeaders = const {},
    this.reasoning = const ReasoningConfig(),
    this.maxOutputTokens,
    this.promptCacheKey,
    http.Client Function()? requestClientFactory,
  }) : _requestClientFactory = requestClientFactory ?? http.Client.new,
       _baseUri = Uri.parse(baseUrl);

  @override
  Stream<LlmChunk> stream(List<Message> messages, {List<Tool>? tools}) {
    const mapper = OpenAiMessageMapper();
    final mapped = mapper.mapMessages(messages, systemPrompt: systemPrompt);

    final body = <String, dynamic>{
      'model': model,
      'stream': true,
      'stream_options': {'include_usage': true},
      'messages': mapped.messages,
      if (maxOutputTokens != null) profile.maxTokensField: maxOutputTokens,
      if (promptCacheKey != null &&
          promptCacheKey!.isNotEmpty &&
          profile == CompatibilityProfile.openai)
        'prompt_cache_key': promptCacheKey,
    };

    if (tools != null && tools.isNotEmpty) {
      body['tools'] = const OpenAiToolEncoder().encodeAll(tools);
    }

    if (reasoning.effort != ReasoningEffort.auto) {
      final wireEffort = reasoning.effort == ReasoningEffort.off
          ? 'none'
          : reasoning.effort.name;
      if (profile == CompatibilityProfile.openrouter) {
        body['reasoning'] = {
          'effort': wireEffort,
          'exclude': !reasoning.showThoughts,
        };
      } else {
        body['reasoning_effort'] = wireEffort;
        if (profile == CompatibilityProfile.groq) {
          // Groq's openai/gpt-oss-* models use `include_reasoning` and reject
          // `reasoning_format`, whereas Qwen models require
          // `reasoning_format: "parsed"` alongside tool calling.
          if (model.startsWith('openai/gpt-oss')) {
            body['include_reasoning'] = reasoning.showThoughts;
          } else {
            body['reasoning_format'] = 'parsed';
          }
        }
      }
    }

    profile.mutateBody(body);

    final endpointBase = _baseUri.path.endsWith('/')
        ? _baseUri
        : _baseUri.replace(path: '${_baseUri.path}/');

    return retryStream(
      () => sendAndStream(
        requestClientFactory: _requestClientFactory,
        uri: endpointBase.resolve('chat/completions'),
        headers: {
          'Content-Type': 'application/json',
          if (apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey',
          ...extraHeaders,
        },
        body: body,
        providerName: 'OpenAI',
        parse: (bytes) => parseStreamEvents(
          decodeSseJson(bytes),
          showThoughts: reasoning.showThoughts,
        ),
      ),
    );
  }

  /// Parse OpenAI streaming chunks into [LlmChunk]s.
  ///
  /// Exposed as static for testability.
  static Stream<LlmChunk> parseStreamEvents(
    Stream<Map<String, dynamic>> events, {
    bool showThoughts = true,
  }) async* {
    // Accumulate streamed tool call arguments.
    final toolBuilders = <int, ToolArgsBuffer<ToolCallId>>{};

    await for (final event in events) {
      // A provider that fails mid-stream (OpenRouter, most gateways) sends
      // an `error` frame and closes. It carries no `choices`, so without
      // this check it falls through to `continue` and a truncated turn is
      // committed as a clean success.
      if (event['error'] case final error?) {
        throw Exception('OpenAI stream error: $error');
      }

      // Usage may come in a final chunk.
      final usageRaw = event['usage'] as Map?;
      final usage = usageRaw?.cast<String, dynamic>();

      final choices = event['choices'] as List?;
      if (choices == null || choices.isEmpty) {
        // Usage-only chunk (stream_options.include_usage).
        if (usage != null) {
          yield _usageInfoFromOpenAi(usage);
        }
        continue;
      }

      final choice = (choices.first as Map).cast<String, dynamic>();
      final delta =
          (choice['delta'] as Map?)?.cast<String, dynamic>() ??
          <String, dynamic>{};
      final finishReason = choice['finish_reason'] as String?;

      // Reasoning ("thinking") content. GPT-5 / o-series put it on
      // `delta.reasoning`; some gateways and DeepSeek use
      // `delta.reasoning_content`. A single delta object can carry both
      // reasoning and content, so this branch precedes the content check.
      final reasoning = delta['reasoning'] ?? delta['reasoning_content'];
      if (reasoning is String && reasoning.isNotEmpty) {
        if (showThoughts) yield ThinkingDelta(reasoning);
      }

      final reasoningDetails = delta['reasoning_details'];
      if (reasoningDetails is List) {
        for (final detail
            in reasoningDetails.whereType<Map<Object?, Object?>>()) {
          yield ReasoningArtifactChunk({
            'type': 'openrouter_reasoning_detail',
            'detail': Map<String, dynamic>.from(detail),
          });
        }
      }

      // Text content.
      final content = delta['content'];
      if (content is String && content.isNotEmpty) {
        yield TextDelta(content);
      } else if (content is List) {
        for (final chunkRaw in content.whereType<Map<Object?, Object?>>()) {
          final chunk = Map<String, dynamic>.from(chunkRaw);
          if (chunk['type'] == 'thinking') {
            yield ReasoningArtifactChunk({
              'type': 'mistral_thinking',
              'chunk': chunk,
            });
            final thinking = chunk['thinking'];
            if (thinking is List) {
              for (final part in thinking.whereType<Map<Object?, Object?>>()) {
                final text = part['text'];
                if (text is String && text.isNotEmpty) {
                  if (showThoughts) yield ThinkingDelta(text);
                }
              }
            }
          } else {
            final text = chunk['text'];
            if (text is String && text.isNotEmpty) yield TextDelta(text);
          }
        }
      }

      // Tool calls (streamed incrementally).
      final toolCalls = delta['tool_calls'] as List?;
      if (toolCalls != null) {
        for (final tc in toolCalls) {
          final tcMap = (tc as Map).cast<String, dynamic>();
          // Some OpenAI-compatible servers omit `index` on tool-call deltas
          // (they only ever stream one tool call). Default it to 0 rather
          // than throwing on the cast.
          final index = tcMap['index'] as int? ?? 0;
          final fn = (tcMap['function'] as Map?)?.cast<String, dynamic>();

          if (!toolBuilders.containsKey(index)) {
            final id = ToolCallId((tcMap['id'] as String?) ?? 'call_$index');
            final name = fn?['name'] as String? ?? '';
            toolBuilders[index] = ToolArgsBuffer(id: id, name: name);
            yield ToolCallStart(id: id, name: name);
          }

          final args = fn?['arguments'] as String?;
          if (args != null) {
            toolBuilders[index]!.write(args);
          }
        }
      }

      // On finish, emit completed tool calls — unless output hit the token
      // ceiling (`finish_reason == 'length'`), which leaves partial tool
      // arguments truncated and text incomplete.
      if (finishReason == 'length') {
        if (toolBuilders.isNotEmpty) {
          toolBuilders.clear();
          throw Exception(
            'OpenAI stream truncated mid-tool-call (finish_reason=length); '
            'increase max_output_tokens.',
          );
        }
        yield LlmNoticeChunk(
          'Response truncated at max output tokens (finish_reason=length).',
        );
      } else if (finishReason != null && toolBuilders.isNotEmpty) {
        for (final builder in toolBuilders.values) {
          yield ToolCallComplete(
            ToolCall(
              id: builder.id,
              name: builder.name,
              arguments: builder.finalizeArguments(),
            ),
          );
        }
        toolBuilders.clear();
      }

      // Usage in final chunk.
      if (usage != null) {
        yield _usageInfoFromOpenAi(usage);
      }
    }

    // The stream ended (`[DONE]` sentinel or a disconnect) without a chunk
    // carrying `finish_reason` — some OpenAI-compatible servers close right
    // after the last argument delta. Flush any accumulated tool calls so they
    // are not silently dropped.
    if (toolBuilders.isNotEmpty) {
      for (final builder in toolBuilders.values) {
        yield ToolCallComplete(
          ToolCall(
            id: builder.id,
            name: builder.name,
            arguments: builder.finalizeArguments(),
          ),
        );
      }
      toolBuilders.clear();
    }
  }
}

/// Parses a Chat Completions / OpenRouter `usage` object into [UsageInfo].
///
/// Handles three shapes encountered in practice:
///
/// - **Native OpenAI**: `prompt_tokens`, `completion_tokens`, optional
///   `prompt_tokens_details.cached_tokens` for hit count. No equivalent
///   of `cache_creation_input_tokens` — OpenAI's cache is fully managed
///   server-side.
/// - **OpenRouter (any upstream)**: same as above, plus a top-level
///   `cache_write_tokens` populated when the upstream is Anthropic and a
///   write occurred. Kept null on OpenAI upstream where caching is fully
///   automatic.
/// - **Proxies that forward Anthropic shape**: surface
///   `cache_creation_input_tokens` / `cache_read_input_tokens` if seen,
///   but the OpenAI-shaped path is the primary expectation.
UsageInfo _usageInfoFromOpenAi(Map<String, dynamic> usage) {
  final promptDetails = (usage['prompt_tokens_details'] as Map?)
      ?.cast<String, dynamic>();
  final cachedTokens = promptDetails?['cached_tokens'] as int?;
  final cacheWriteOpenRouter = usage['cache_write_tokens'] as int?;
  final cacheCreateAnthropic = usage['cache_creation_input_tokens'] as int?;
  final promptTokens = (usage['prompt_tokens'] as int?) ?? 0;
  // OpenAI's `cached_tokens` is a SUBSET of `prompt_tokens` (unlike Anthropic,
  // whose `input_tokens` already excludes cache reads). The `UsageInfo`
  // contract requires `inputTokens` to be uncached-only, so subtract the cache
  // reads here or they double-count against the context gauge and billing.
  return UsageInfo(
    inputTokens: (promptTokens - (cachedTokens ?? 0)).clamp(0, promptTokens),
    outputTokens: (usage['completion_tokens'] as int?) ?? 0,
    cacheReadTokens: cachedTokens ?? (usage['cache_read_input_tokens'] as int?),
    cacheCreationTokens: cacheWriteOpenRouter ?? cacheCreateAnthropic,
    reasoningTokens:
        (usage['completion_tokens_details'] as Map?)?['reasoning_tokens']
            as int?,
  );
}
