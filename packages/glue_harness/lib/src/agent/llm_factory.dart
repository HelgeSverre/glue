import 'dart:math';

import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/src/config/glue_config.dart';
import 'package:glue_strategies/glue_strategies.dart' show ResolvedModel;

final _cacheKeyRandom = Random.secure();

/// Generates a stable, opaque per-session cache routing key (`glue-<uuid-v4>`)
/// for providers that support prompt-cache affinity (such as OpenAI's
/// `prompt_cache_key`).
String _generatePromptCacheKey() {
  final bytes = List<int>.generate(16, (_) => _cacheKeyRandom.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40; // RFC 4122 version 4
  bytes[8] = (bytes[8] & 0x3f) | 0x80; // RFC 4122 variant 1
  String hex(int start, int end) => bytes
      .sublist(start, end)
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join();
  return 'glue-${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
}

/// Creates [LlmClient] instances from a [ModelRef] via the adapter registry.
///
/// The legacy provider-enum switch is gone — every client flows through
/// `catalog → resolved provider + model → adapter.createClient`.
class LlmClientFactory {
  LlmClientFactory(this._config, {String? promptCacheKey})
    : _promptCacheKey = (promptCacheKey != null && promptCacheKey.isNotEmpty)
          ? promptCacheKey
          : _generatePromptCacheKey();

  final GlueConfig _config;
  final String _promptCacheKey;

  /// Build an [LlmClient] for [ref]. Resolves the provider (credentials
  /// included), looks up the adapter by wire protocol, and delegates.
  ///
  /// When [promptCacheKey] is omitted or empty, defaults to this factory's
  /// stable per-session key so OpenAI requests automatically route to the
  /// same prompt cache shard across turns.
  ///
  /// Throws [ConfigError] when the provider is unknown or the adapter has
  /// not been registered.
  LlmClient createFor(
    ModelRef ref, {
    required String systemPrompt,
    String? promptCacheKey,
  }) {
    final provider = _config.resolveProvider(ref);
    final resolved = _config.resolveModel(ref);
    final selectedReasoning = _config.reasoning;
    final support = resolved.def.reasoning;
    if (selectedReasoning.effort != ReasoningEffort.auto &&
        (support == null || !support.supports(selectedReasoning.effort))) {
      final allowed = support?.efforts.map((effort) => effort.name).join(', ');
      throw ConfigError(
        'Reasoning effort "${selectedReasoning.effort.name}" is not supported '
        'by "$ref". Supported: ${allowed?.isNotEmpty == true ? allowed : 'auto'}.',
      );
    }
    final effectivePromptCacheKey =
        (promptCacheKey != null && promptCacheKey.isNotEmpty)
        ? promptCacheKey
        : _promptCacheKey;
    final model = ResolvedModel(
      def: resolved.def,
      provider: resolved.provider,
      reasoning: selectedReasoning,
      promptCacheKey: effectivePromptCacheKey,
    );
    final adapter = _config.adapters.lookup(provider.adapter);
    if (adapter == null) {
      throw ConfigError(
        'no adapter registered for wire protocol "${provider.adapter}" '
        '(provider "${provider.id}").',
      );
    }
    return adapter.createClient(
      provider: provider,
      model: model,
      systemPrompt: systemPrompt,
    );
  }

  /// Shortcut: use the config's [GlueConfig.activeModel].
  LlmClient createFromConfig({
    required String systemPrompt,
    String? promptCacheKey,
  }) => createFor(
    _config.activeModel,
    systemPrompt: systemPrompt,
    promptCacheKey: promptCacheKey,
  );

  /// Client for the configured small model — titles, recaps, and anything
  /// else cheap and out-of-band.
  ///
  /// Reasoning is forced back to auto: the small model usually doesn't
  /// support whatever effort the user picked for the main model, and
  /// [createFor] would throw [ConfigError] rather than fall back. Thinking
  /// on a one-line summary is wasted latency and spend regardless.
  LlmClient createSmall({required String systemPrompt}) =>
      LlmClientFactory(
        _config.copyWith(reasoning: const ReasoningConfig()),
        promptCacheKey: _promptCacheKey,
      ).createFor(
        _config.smallModel ?? _config.activeModel,
        systemPrompt: systemPrompt,
      );
}
