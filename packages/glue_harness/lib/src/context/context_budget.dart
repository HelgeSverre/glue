import 'dart:math' as math;

import 'package:glue_core/glue_core.dart';

/// Fallback context window when a model has no catalog entry and the client
/// is not [ContextWindowAware].
const int defaultContextWindow = 32768;

/// Default maximum output tokens assumed when uncatalogued.
const int defaultMaxOutputTokens = 8192;

/// Minimum reserve floor for models with context windows >= 32K tokens
/// (aligned with `pi` 16,384 and `opencode` V2 16,000).
const int defaultMinReserveTokens = 16000;

/// Fraction of context window reserved for output + cache-safe compaction
/// headroom when `ContextConfig.reserveTokens` is unset (15%).
const double defaultReserveShare = 0.15;

/// Default cap on verbatim kept tail tokens after compaction (20K tokens).
const int defaultMaxKeepRecentTokens = 20000;

/// Fraction of context window targeted for the kept recent tail when
/// `ContextConfig.keepRecentTokens` is unset (25%, capped at 20K).
const double defaultKeepRecentShare = 0.25;

/// Token budget arithmetic for a given model and [ContextConfig].
///
/// Auto-compaction fires at [compactAt] = `contextWindowTokens - reserveTokens`,
/// leaving enough headroom for both normal output generation and an in-place
/// cache-safe compaction call without overflowing the provider's window.
class ContextBudget {
  const ContextBudget({
    required this.contextWindowTokens,
    required this.maxOutputTokens,
    required this.reserveTokens,
    required this.keepRecentTokens,
  });

  /// Total context window supported by the active model.
  final int contextWindowTokens;

  /// Maximum output tokens the active model can emit in a single turn.
  final int maxOutputTokens;

  /// Headroom held back below [contextWindowTokens] before auto-compacting.
  final int reserveTokens;

  /// Target token budget of newest conversation messages kept verbatim after
  /// compaction.
  final int keepRecentTokens;

  /// Context occupancy threshold at which automatic compaction fires.
  int get compactAt => math.max(1, contextWindowTokens - reserveTokens);

  /// Target ceiling for the flattened fallback summarization prompt so
  /// summary output still fits inside [contextWindowTokens].
  int get summarizerInputCeiling {
    final outputRoom = math.min(
      math.max(maxOutputTokens, 2048),
      (contextWindowTokens * 0.35).floor(),
    );
    return math.max(512, contextWindowTokens - outputRoom);
  }

  /// Resolves a [ContextBudget] from an optional catalog [ModelDef], optional
  /// runtime-discovered [discoveredContextWindow] (e.g. Ollama `/api/show`),
  /// and [ContextConfig].
  ///
  /// Guarantees positive [compactAt] and non-negative [keepRecentTokens] even
  /// for small local models (4K–8K context windows).
  factory ContextBudget.resolve({
    ModelDef? modelDef,
    int? discoveredContextWindow,
    ContextConfig config = const ContextConfig(),
  }) {
    final rawWindow =
        modelDef?.contextWindow ??
        discoveredContextWindow ??
        defaultContextWindow;
    final contextWindow = rawWindow > 0 ? rawWindow : defaultContextWindow;

    final rawMaxOut = modelDef?.maxOutputTokens ?? defaultMaxOutputTokens;
    final maxOutput = rawMaxOut > 0 ? rawMaxOut : defaultMaxOutputTokens;

    final int reserve;
    if (config.reserveTokens != null && config.reserveTokens! > 0) {
      reserve = config.reserveTokens!.clamp(1, math.max(1, contextWindow - 1));
    } else {
      final share = (contextWindow * defaultReserveShare).floor();
      final minFloor = contextWindow >= 32768
          ? defaultMinReserveTokens
          : math.min(maxOutput, contextWindow ~/ 3);
      final maxAllowed = math.max(1, (contextWindow * 0.40).floor());
      reserve = math.min(math.max(share, minFloor), maxAllowed);
    }

    final int keepRecent;
    if (config.keepRecentTokens != null && config.keepRecentTokens! >= 0) {
      keepRecent = config.keepRecentTokens!.clamp(
        0,
        math.max(0, contextWindow - reserve),
      );
    } else {
      final proportional = (contextWindow * defaultKeepRecentShare).round();
      final usable = math.max(0, contextWindow - reserve);
      keepRecent = math.min(
        math.min(defaultMaxKeepRecentTokens, proportional),
        (usable * 0.60).floor(),
      );
    }

    return ContextBudget(
      contextWindowTokens: contextWindow,
      maxOutputTokens: maxOutput,
      reserveTokens: reserve,
      keepRecentTokens: keepRecent,
    );
  }
}
