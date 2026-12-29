/// Unit tests for `glue catalog refresh`'s candidate-URL fallback. We bypass
/// the [Command] surface and exercise [refreshCatalog] directly so we can
/// inject a stub fetcher and a scratch cache path without depending on
/// `Platform.environment` or the real network.
library;

import 'dart:io';

import 'package:glue/src/commands/catalog_command.dart';
import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:test/test.dart';

class _StubFetcher implements RemoteCatalogFetcher {
  _StubFetcher(this._fn);

  final Future<FetchResult> Function(Uri) _fn;

  @override
  Future<FetchResult> fetch(
    Uri uri, {
    String? ifModifiedSince,
    Duration timeout = const Duration(seconds: 10),
  }) => _fn(uri);
}

Directory _scratch() =>
    Directory.systemTemp.createTempSync('glue_catalog_cmd_test_');

/// A minimal body that survives `parseCatalogYaml` (H5 validates the fetched
/// body before writing it to the cache, so fixtures must be real catalogs).
const _validCatalog =
    'version: 1\n'
    'defaults:\n'
    '  model: anthropic/claude\n'
    'providers: {}\n';

void main() {
  group('refreshCatalog', () {
    test('writes cache from first successful candidate and stops', () async {
      final dir = _scratch();
      addTearDown(() => dir.deleteSync(recursive: true));
      final cachePath = '${dir.path}/models.yaml';

      final attempted = <Uri>[];
      final outcome = await refreshCatalog(
        candidates: [
          Uri.parse('https://example.invalid/a.yaml'),
          Uri.parse('https://example.invalid/b.yaml'),
        ],
        cachePath: cachePath,
        fetcher: _StubFetcher((uri) async {
          attempted.add(uri);
          return const FetchUpdated(yaml: _validCatalog);
        }),
      );

      expect(outcome, isA<RefreshWrote>());
      expect(
        attempted,
        hasLength(1),
        reason: 'fallback should not run after success',
      );
      expect(File(cachePath).readAsStringSync(), contains('version'));
    });

    test('falls back to next candidate when primary fails', () async {
      final dir = _scratch();
      addTearDown(() => dir.deleteSync(recursive: true));
      final cachePath = '${dir.path}/models.yaml';

      final attempted = <Uri>[];
      final outcome = await refreshCatalog(
        candidates: [
          Uri.parse('https://primary.invalid/m.yaml'),
          Uri.parse('https://fallback.invalid/m.yaml'),
        ],
        cachePath: cachePath,
        fetcher: _StubFetcher((uri) async {
          attempted.add(uri);
          if (uri.host == 'primary.invalid') {
            return const FetchFailed(reason: 'connection refused');
          }
          return const FetchUpdated(yaml: _validCatalog);
        }),
      );

      expect(outcome, isA<RefreshWrote>());
      expect(attempted.map((u) => u.host), [
        'primary.invalid',
        'fallback.invalid',
      ]);
      expect(File(cachePath).existsSync(), isTrue);
    });

    test(
      'returns RefreshAllFailed with each reason when nothing works',
      () async {
        final dir = _scratch();
        addTearDown(() => dir.deleteSync(recursive: true));
        final cachePath = '${dir.path}/models.yaml';

        final outcome = await refreshCatalog(
          candidates: [
            Uri.parse('https://a.invalid/m.yaml'),
            Uri.parse('https://b.invalid/m.yaml'),
          ],
          cachePath: cachePath,
          fetcher: _StubFetcher(
            (uri) async => FetchFailed(reason: 'dns: ${uri.host}'),
          ),
        );

        expect(outcome, isA<RefreshAllFailed>());
        final failures = (outcome as RefreshAllFailed).failures;
        expect(failures, hasLength(2));
        expect(failures[0].reason, 'dns: a.invalid');
        expect(failures[1].reason, 'dns: b.invalid');
        expect(
          File(cachePath).existsSync(),
          isFalse,
          reason: 'cache must not be created on total failure',
        );
      },
    );

    test('rejects a fetched body that is not a valid catalog and does not '
        'overwrite an existing cache (H5)', () async {
      final dir = _scratch();
      addTearDown(() => dir.deleteSync(recursive: true));
      final cachePath = '${dir.path}/models.yaml';
      // A previously-good cache the refresh must not clobber.
      File(cachePath).writeAsStringSync('version: 1\nproviders: {}\n');

      final outcome = await refreshCatalog(
        candidates: [Uri.parse('https://a.invalid/m.yaml')],
        cachePath: cachePath,
        fetcher: _StubFetcher(
          (_) async => const FetchUpdated(yaml: ': not : valid : yaml ['),
        ),
      );

      expect(
        outcome,
        isA<RefreshAllFailed>(),
        reason: 'invalid catalog must not count as a successful write',
      );
      expect(
        File(cachePath).readAsStringSync(),
        'version: 1\nproviders: {}\n',
        reason: 'the good cache must be preserved untouched',
      );
    });

    test(
      'falls back to the next candidate when a body fails validation (H5)',
      () async {
        final dir = _scratch();
        addTearDown(() => dir.deleteSync(recursive: true));
        final cachePath = '${dir.path}/models.yaml';

        final attempted = <Uri>[];
        final outcome = await refreshCatalog(
          candidates: [
            Uri.parse('https://primary.invalid/m.yaml'),
            Uri.parse('https://fallback.invalid/m.yaml'),
          ],
          cachePath: cachePath,
          fetcher: _StubFetcher((uri) async {
            attempted.add(uri);
            if (uri.host == 'primary.invalid') {
              return const FetchUpdated(yaml: 'garbage: [unterminated');
            }
            return const FetchUpdated(yaml: _validCatalog);
          }),
        );

        expect(outcome, isA<RefreshWrote>());
        expect(attempted.map((u) => u.host), [
          'primary.invalid',
          'fallback.invalid',
        ]);
        expect(File(cachePath).readAsStringSync(), contains('version'));
      },
    );

    test(
      'treats FetchNotModified as success without rewriting cache',
      () async {
        final dir = _scratch();
        addTearDown(() => dir.deleteSync(recursive: true));
        final cachePath = '${dir.path}/models.yaml';
        File(cachePath).writeAsStringSync('existing');

        final outcome = await refreshCatalog(
          candidates: [Uri.parse('https://a.invalid/m.yaml')],
          cachePath: cachePath,
          fetcher: _StubFetcher((_) async => const FetchNotModified()),
        );

        expect(outcome, isA<RefreshNotModified>());
        expect(File(cachePath).readAsStringSync(), 'existing');
      },
    );
  });

  group('defaultCatalogUrls', () {
    test('points at the canonical GitHub raw URL', () {
      expect(defaultCatalogUrls, hasLength(1));
      expect(defaultCatalogUrls.single, contains('raw.githubusercontent.com'));
      expect(
        defaultCatalogUrls.single,
        endsWith('/docs/reference/models.yaml'),
      );
    });
  });

  group('formatCatalogTable (flat copy-pasteable layout)', () {
    test('formatContextWindow formats binary, decimal, and null values', () {
      expect(formatContextWindow(1048576), '1M');
      expect(formatContextWindow(1000000), '1M');
      expect(formatContextWindow(1050000), '1.05M');
      expect(formatContextWindow(256000), '256K');
      expect(formatContextWindow(131072), '128K');
      expect(formatContextWindow(65536), '64K');
      expect(formatContextWindow(null), '—');
    });

    test('formatReasoningEfforts collapses contiguous ranges cleanly', () {
      expect(formatReasoningEfforts(null), '—');
      expect(
        formatReasoningEfforts(
          const ModelReasoningDef(
            efforts: {
              ReasoningEffort.auto,
              ReasoningEffort.low,
              ReasoningEffort.medium,
              ReasoningEffort.high,
              ReasoningEffort.xhigh,
              ReasoningEffort.max,
            },
          ),
        ),
        'low..max',
      );
      expect(
        formatReasoningEfforts(
          const ModelReasoningDef(
            efforts: {
              ReasoningEffort.auto,
              ReasoningEffort.minimal,
              ReasoningEffort.low,
              ReasoningEffort.medium,
              ReasoningEffort.high,
              ReasoningEffort.xhigh,
            },
          ),
        ),
        'min..xhigh',
      );
      expect(
        formatReasoningEfforts(
          const ModelReasoningDef(
            efforts: {
              ReasoningEffort.auto,
              ReasoningEffort.low,
              ReasoningEffort.high,
              ReasoningEffort.max,
            },
          ),
        ),
        'low/high/max',
      );
      expect(
        formatReasoningEfforts(
          const ModelReasoningDef(
            efforts: {ReasoningEffort.auto, ReasoningEffort.off},
          ),
        ),
        'off/auto',
      );
    });

    test(
      'aligns columns globally across providers with copy-pasteable refs',
      () {
        final catalog = parseCatalogYaml('''
version: 1
updated_at: 2026-12-29
defaults:
  model: anthropic/claude-sonnet-5-6
  small_model: openai/gpt-6-luna
providers:
  anthropic:
    name: Anthropic
    adapter: anthropic
    auth: {api_key: env:ANTHROPIC_API_KEY}
    models:
      claude-sonnet-5-6:
        name: Claude Sonnet 5.6
        default: true
        recommended: true
        context_window: 1000000
        reasoning: {efforts: [low, medium, high, xhigh, max]}
  opencode-go:
    name: OpenCode Go
    adapter: openai
    base_url: https://opencode.ai/inference/go/openai/v1
    auth: {api_key: env:OPENCODE_API_KEY}
    models:
      deepseek-v4.1-flash:
        name: DeepSeek V4.1 Flash
        default: true
        recommended: true
        context_window: 1000000
        reasoning: {efforts: [low, high, max]}
  openai:
    name: OpenAI
    adapter: openai
    base_url: https://api.openai.com/v1
    auth: {api_key: env:OPENAI_API_KEY}
    models:
      gpt-6-luna:
        name: GPT-6 Luna
        recommended: true
        context_window: 1050000
        reasoning: {efforts: [off, low, medium, high, xhigh, max]}
''');

        final rendered = formatCatalogTable(
          catalog,
          authStates: const {
            'anthropic': CatalogAuthState.ready,
            'openai': CatalogAuthState.apiKey,
            'opencode-go': CatalogAuthState.apiKey,
          },
        );

        final lines = rendered.split('\n');
        final anthropicRow = lines.firstWhere(
          (l) => l.contains('anthropic/claude-sonnet-5-6'),
        );
        final openAiRow = lines.firstWhere(
          (l) => l.contains('openai/gpt-6-luna'),
        );
        final goRow = lines.firstWhere(
          (l) => l.contains('opencode-go/deepseek-v4.1-flash'),
        );

        // Global alignment: CTX, REASONING, AUTH start at identical column indices.
        expect(anthropicRow.indexOf('low..max'), openAiRow.indexOf('off..max'));
        expect(anthropicRow.indexOf('low..max'), goRow.indexOf('low/high/max'));
        expect(anthropicRow.indexOf('ready'), openAiRow.indexOf('api key'));
        expect(anthropicRow, contains('default · recommended'));
        expect(openAiRow, contains('small · recommended'));
      },
    );
  });
}
