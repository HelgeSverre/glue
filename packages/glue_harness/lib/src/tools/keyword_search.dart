import 'dart:math' as math;

/// A weighted searchable text field for lightweight local keyword ranking.
class WeightedField {
  const WeightedField(this.text, {this.weight = 1.0});

  final String text;
  final double weight;
}

/// Deterministic, zero-dependency BM25-inspired keyword + prefix/substring
/// scorer shared by lazy skill search (`skill(query: ...)`) and deferred tool
/// search (`tool_search(query: ...)`).
///
/// Designed for small-to-medium local catalogs (tens to hundreds of tools or
/// skills) where exact identifier matches, prefix hits, and multi-token
/// coverage matter more than corpus-wide TF-IDF heavy machinery.
class KeywordSearch {
  KeywordSearch._();

  static final _splitPattern = RegExp(r'[^a-z0-9]+');

  /// Tokenizes [text] into lowercase alphanumeric terms, splitting camelCase,
  /// snake_case, kebab-case, and punctuation.
  static List<String> tokenize(String text) {
    if (text.isEmpty) return const [];
    final expanded = text.replaceAllMapped(
      RegExp(r'([a-z0-9])([A-Z])'),
      (m) => '${m.group(1)} ${m.group(2)}',
    );
    return expanded
        .toLowerCase()
        .split(_splitPattern)
        .where((t) => t.isNotEmpty)
        .toList(growable: false);
  }

  /// Ranks [items] against [query], returning up to [limit] positive-scoring
  /// items ordered best-first (with deterministic tie-breaking by [tieBreaker]).
  static List<T> rank<T>({
    required Iterable<T> items,
    required String query,
    required String Function(T item) primaryName,
    required List<WeightedField> Function(T item) fields,
    int limit = 8,
  }) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    final queryLower = trimmed.toLowerCase();
    final queryTokens = tokenize(trimmed).toSet().toList(growable: false);
    if (queryTokens.isEmpty) return const [];

    final itemList = items.toList(growable: false);
    if (itemList.isEmpty) return const [];

    // Compute document frequency across items so rare, discriminating terms
    // outweigh generic words like "file" or "tool".
    final df = <String, int>{};
    final perItemFields =
        <List<({double weight, String lower, Set<String> tokens})>>[];
    for (final item in itemList) {
      final prepared = fields(item)
          .map(
            (f) => (
              weight: f.weight,
              lower: f.text.toLowerCase(),
              tokens: tokenize(f.text).toSet(),
            ),
          )
          .toList(growable: false);
      perItemFields.add(prepared);

      final seenInDoc = <String>{};
      for (final f in prepared) {
        seenInDoc.addAll(f.tokens);
      }
      for (final tok in queryTokens) {
        if (seenInDoc.contains(tok) ||
            prepared.any((f) => f.lower.contains(tok))) {
          df[tok] = (df[tok] ?? 0) + 1;
        }
      }
    }

    final docCount = itemList.length;
    final scored = <({T item, double score, String name})>[];

    for (var i = 0; i < itemList.length; i++) {
      final item = itemList[i];
      final name = primaryName(item);
      final nameLower = name.toLowerCase();
      final prepared = perItemFields[i];

      var score = 0.0;
      var matchedTokens = 0;

      // Strong boost for exact or prefix name matches.
      if (nameLower == queryLower) {
        score += 50.0;
      } else if (nameLower.startsWith(queryLower)) {
        score += 24.0;
      } else if (nameLower.contains(queryLower)) {
        score += 14.0;
      }

      for (final tok in queryTokens) {
        final idf = math.log((docCount + 1.0) / ((df[tok] ?? 0) + 0.5)) + 1.0;
        var bestForToken = 0.0;
        for (final f in prepared) {
          if (f.tokens.contains(tok)) {
            bestForToken = math.max(bestForToken, 4.0 * f.weight * idf);
          } else if (f.tokens.any((t) => t.startsWith(tok))) {
            bestForToken = math.max(bestForToken, 2.5 * f.weight * idf);
          } else if (tok.length >= 3 && f.lower.contains(tok)) {
            bestForToken = math.max(bestForToken, 1.5 * f.weight * idf);
          }
        }
        if (bestForToken > 0) {
          matchedTokens++;
          score += bestForToken;
        }
      }

      // Bonus for matching all query terms (AND semantics preferred over OR).
      if (queryTokens.length > 1 && matchedTokens == queryTokens.length) {
        score *= 1.35;
      }

      if (score > 0) {
        scored.add((item: item, score: score, name: name));
      }
    }

    scored.sort((a, b) {
      final cmp = b.score.compareTo(a.score);
      if (cmp != 0) return cmp;
      return a.name.compareTo(b.name);
    });

    return scored
        .take(math.max(1, limit))
        .map((e) => e.item)
        .toList(growable: false);
  }
}
