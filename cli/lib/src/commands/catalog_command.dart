/// Top-level `glue catalog …` subcommands.
///
/// `refresh` fetches the canonical model catalog into the user's cache so
/// `~/.glue/cache/models.yaml` overlays the bundled snapshot on next start.
/// `show` prints the active merged catalog. `path` reports where each layer
/// is resolved from. `open` opens the canonical URL in a browser. `edit`
/// opens the cached `models.yaml` in `$EDITOR`.
///
/// The `/model` slash command remains the interactive surface inside a
/// running session; this CLI surface is for scripted setup and diagnostics.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:glue/src/commands/command_helpers.dart';
import 'package:glue/src/terminal/brand.dart';
import 'package:glue/src/terminal/tty_style.dart';
import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';

const _jsonEncoder = JsonEncoder.withIndent('  ');

/// Returns [map]'s values sorted by their id, ascending. Both `show` and
/// `--json` render providers and their models in this stable order.
List<T> _sortedById<T>(Map<String, T> map, String Function(T) id) =>
    map.values.toList()..sort((a, b) => id(a).compareTo(id(b)));

/// Default sources tried by `glue catalog refresh` when the user has not set
/// `catalog.remote_url`. Points at the canonical copy in the GitHub repo;
/// the marketing site does not publish a `models.yaml` artifact.
const defaultCatalogUrls = <String>[
  'https://raw.githubusercontent.com/helgesverre/glue/main/docs/reference/models.yaml',
];

/// Outcome of [refreshCatalog]. Exposed so the CLI surface and tests can
/// inspect what happened without scraping stdout.
sealed class RefreshOutcome {
  const RefreshOutcome();
}

class RefreshWrote extends RefreshOutcome {
  const RefreshWrote({required this.uri, required this.bytes});
  final Uri uri;
  final int bytes;
}

class RefreshNotModified extends RefreshOutcome {
  const RefreshNotModified({required this.uri});
  final Uri uri;
}

class RefreshAllFailed extends RefreshOutcome {
  const RefreshAllFailed({required this.failures});

  /// Pairs of (uri, reason) in the order they were attempted.
  final List<({Uri uri, String reason})> failures;
}

/// Tries [candidates] in order. Stops on the first [FetchUpdated] or
/// [FetchNotModified]; collects [FetchFailed] reasons otherwise. The
/// optional [onAttempt] callback fires with each URL before the fetch, so
/// the CLI surface can render progress without `refreshCatalog` taking on
/// presentation concerns.
Future<RefreshOutcome> refreshCatalog({
  required List<Uri> candidates,
  required String cachePath,
  required RemoteCatalogFetcher fetcher,
  void Function(Uri uri)? onAttempt,
}) async {
  final failures = <({Uri uri, String reason})>[];
  for (final uri in candidates) {
    onAttempt?.call(uri);
    final result = await fetcher.fetch(uri);
    switch (result) {
      case FetchUpdated(:final yaml):
        // Validate BEFORE committing the cache file (H5). A corrupt body
        // must never overwrite a good `~/.glue/cache/models.yaml` and brick
        // every subsequent `glue` run. `parseCatalogYaml` throws on both
        // malformed YAML and an invalid catalog shape.
        String? invalid;
        try {
          parseCatalogYaml(yaml);
        } on Exception catch (e) {
          invalid = '$e';
        }
        if (invalid != null) {
          failures.add((uri: uri, reason: 'invalid catalog: $invalid'));
        } else {
          final file = File(cachePath);
          atomicWrite(file, yaml);
          return RefreshWrote(uri: uri, bytes: file.lengthSync());
        }
      case FetchNotModified():
        return RefreshNotModified(uri: uri);
      case FetchFailed(:final reason):
        failures.add((uri: uri, reason: reason));
    }
  }
  return RefreshAllFailed(failures: failures);
}

class CatalogCommand extends Command<int> {
  CatalogCommand() {
    addSubcommand(CatalogRefreshCommand());
    addSubcommand(CatalogShowCommand());
    addSubcommand(CatalogPathCommand());
    addSubcommand(CatalogOpenCommand());
    addSubcommand(CatalogEditCommand());
  }

  @override
  String get name => 'catalog';

  @override
  String get description => 'Inspect and refresh the bundled model catalog.';
}

class CatalogRefreshCommand extends Command<int> {
  CatalogRefreshCommand({this._fetcher}) {
    argParser
      ..addOption(
        'url',
        help:
            'Override the source URL for this run. Tried before the '
            'configured `catalog.remote_url` and the built-in defaults.',
      )
      ..addFlag(
        'json',
        negatable: false,
        help:
            'Emit the refresh outcome as JSON instead of styled text. '
            'Suppresses progress lines so output is a single document.',
      );
  }

  final RemoteCatalogFetcher? _fetcher;

  @override
  String get name => 'refresh';

  @override
  String get description =>
      'Download the latest model catalog into ~/.glue/cache/models.yaml.';

  @override
  String get invocation => 'glue catalog refresh [--url <url>] [--json]';

  @override
  Future<int> run() async {
    final env = Environment.detect();
    final config = safeLoadConfig();
    if (config == null) return 1;

    final asJson = argResults!.flag('json');
    final flagUrl = argResults!.option('url');
    final candidates = <Uri>[
      if (flagUrl != null) Uri.parse(flagUrl),
      if (config.catalog.remoteUrl != null) config.catalog.remoteUrl!,
      for (final raw in defaultCatalogUrls) Uri.parse(raw),
    ];

    final cachePath = env.catalogCachePath;

    if (!asJson) {
      stdout.writeln(
        '$brandDot ${styledOrPlain('Refreshing catalog', (s) => s.bold)}',
      );
    }

    final outcome = await refreshCatalog(
      candidates: candidates,
      cachePath: cachePath,
      fetcher: _fetcher ?? RemoteCatalogFetcher(),
      onAttempt: asJson
          ? null
          : (uri) => stdout.writeln(
              '  $markerInfo ${styledOrPlain(uri.toString(), (s) => s.gray)}',
            ),
    );

    if (asJson) {
      stdout.writeln(_jsonEncoder.convert(_refreshJson(outcome, cachePath)));
      return outcome is RefreshAllFailed ? 1 : 0;
    }

    switch (outcome) {
      case RefreshWrote(:final bytes):
        stdout.writeln(
          '  $markerOk ${styledOrPlain('wrote', (s) => s.green)} $cachePath  '
          '${styledOrPlain('($bytes bytes)', (s) => s.gray)}',
        );
        return 0;
      case RefreshNotModified():
        stdout.writeln(
          '  $markerOk ${styledOrPlain('up to date', (s) => s.green)} '
          '${styledOrPlain('(304 Not Modified)', (s) => s.gray)}',
        );
        return 0;
      case RefreshAllFailed(:final failures):
        for (final f in failures) {
          stderr.writeln(
            '  $markerError ${styledOrPlain(f.uri.host, (s) => s.red)}  '
            '${styledOrPlain(f.reason, (s) => s.gray)}',
          );
        }
        stderr.writeln();
        stderr.writeln(
          '  ${styledOrPlain('Failed to refresh catalog.', (s) => s.red)}',
        );
        return 1;
    }
  }
}

Map<String, dynamic> _refreshJson(RefreshOutcome outcome, String cachePath) {
  return switch (outcome) {
    RefreshWrote(:final uri, :final bytes) => {
      'outcome': 'wrote',
      'url': uri.toString(),
      'cachePath': cachePath,
      'bytes': bytes,
    },
    RefreshNotModified(:final uri) => {
      'outcome': 'notModified',
      'url': uri.toString(),
      'cachePath': cachePath,
    },
    RefreshAllFailed(:final failures) => {
      'outcome': 'failed',
      'cachePath': cachePath,
      'attempts': failures
          .map((f) => {'url': f.uri.toString(), 'reason': f.reason})
          .toList(),
    },
  };
}

/// Ordered reasoning scale used to collapse contiguous effort ranges into
/// compact `low..max` notation for `glue catalog show`.
const _reasoningOrder = <ReasoningEffort>[
  ReasoningEffort.off,
  ReasoningEffort.minimal,
  ReasoningEffort.low,
  ReasoningEffort.medium,
  ReasoningEffort.high,
  ReasoningEffort.xhigh,
  ReasoningEffort.max,
];

String _shortEffort(ReasoningEffort effort) => switch (effort) {
  ReasoningEffort.minimal => 'min',
  _ => effort.name,
};

/// Formats a model's context window as a compact human label (`1M`, `1.05M`,
/// `256K`, `64K`, or `—` when unknown).
String formatContextWindow(int? tokens) {
  if (tokens == null || tokens <= 0) return '—';
  // Common binary sizes (1,048,576 = 1M; 131,072 = 128K; 65,536 = 64K; …).
  if (tokens == 1048576) return '1M';
  if (tokens >= 1000000) {
    final millions = tokens / 1000000;
    if (tokens % 1000000 == 0) return '${tokens ~/ 1000000}M';
    final rounded = millions.toStringAsFixed(2);
    return '${rounded.replaceFirst(RegExp(r'\.?0+$'), '')}M';
  }
  if (tokens >= 1000 && tokens % 1000 == 0) {
    return '${tokens ~/ 1000}K';
  }
  if (tokens >= 1024 && tokens % 1024 == 0) {
    return '${tokens ~/ 1024}K';
  }
  if (tokens >= 1000) {
    return '${(tokens / 1000).round()}K';
  }
  return '$tokens';
}

/// Formats a model's reasoning efforts concisely (`low..max`, `min..xhigh`,
/// `low/high/max`, `off/auto`, or `—` when non-reasoning).
String formatReasoningEfforts(ModelReasoningDef? reasoning) {
  if (reasoning == null) return '—';
  final explicit = [
    for (final effort in _reasoningOrder)
      if (reasoning.efforts.contains(effort)) effort,
  ];
  if (explicit.isEmpty) return 'auto';
  if (explicit.length == 1) {
    return explicit.first == ReasoningEffort.off
        ? 'off/auto'
        : _shortEffort(explicit.first);
  }
  // Most providers skip `minimal` between `off` and `low`; treat a scale
  // without `minimal` as contiguous so `off, low, medium, high, xhigh, max`
  // compacts cleanly to `off..max`.
  final scale = explicit.contains(ReasoningEffort.minimal)
      ? _reasoningOrder
      : _reasoningOrder
            .where((effort) => effort != ReasoningEffort.minimal)
            .toList();
  final firstIdx = scale.indexOf(explicit.first);
  final lastIdx = scale.indexOf(explicit.last);
  final contiguous = lastIdx - firstIdx + 1 == explicit.length;
  if (contiguous && explicit.length >= 3) {
    return '${_shortEffort(explicit.first)}..${_shortEffort(explicit.last)}';
  }
  return explicit.map(_shortEffort).join('/');
}

/// Live connection state shown in the `AUTH` column of `glue catalog show`.
enum CatalogAuthState {
  ready('ready'),
  local('local'),
  apiKey('api key'),
  oauth('oauth'),
  disabled('disabled');

  const CatalogAuthState(this.label);
  final String label;
}

CatalogAuthState _providerAuthState(ProviderDef provider, GlueConfig config) {
  if (!provider.enabled) return CatalogAuthState.disabled;
  if (provider.auth.kind == AuthKind.none) return CatalogAuthState.local;
  final adapter = config.adapters.lookup(provider.adapter);
  if (adapter != null && adapter.isConnected(provider, config.credentials)) {
    return CatalogAuthState.ready;
  }
  return switch (provider.auth.kind) {
    AuthKind.oauth => CatalogAuthState.oauth,
    AuthKind.apiKey => CatalogAuthState.apiKey,
    AuthKind.none => CatalogAuthState.local,
  };
}

/// Renders the flat, globally aligned, copy-pasteable catalog table for
/// `glue catalog show`.
///
/// Every row begins with `<provider>/<model>` so entries can be copied
/// directly into `glue -m <ref>` or piped through `grep`. Column widths are
/// measured globally across every provider so columns never zig-zag.
String formatCatalogTable(
  ModelCatalog catalog, {
  Map<String, CatalogAuthState> authStates = const {},
}) {
  final defaults = catalog.defaults;
  final providers = _sortedById(catalog.providers, (p) => p.id);

  final groups =
      <
        List<
          ({
            String providerId,
            String modelId,
            String ctx,
            String reasoning,
            CatalogAuthState auth,
            List<({String text, String Function(String)? style})> roles,
          })
        >
      >[];

  for (final provider in providers) {
    final models = provider.models.values.toList()
      ..sort((a, b) {
        if (a.isDefault != b.isDefault) return a.isDefault ? -1 : 1;
        if (a.recommended != b.recommended) return a.recommended ? -1 : 1;
        return a.id.compareTo(b.id);
      });
    if (models.isEmpty) continue;

    final auth =
        authStates[provider.id] ??
        (!provider.enabled
            ? CatalogAuthState.disabled
            : provider.auth.kind == AuthKind.none
            ? CatalogAuthState.local
            : provider.auth.kind == AuthKind.oauth
            ? CatalogAuthState.oauth
            : CatalogAuthState.apiKey);

    final rows =
        <
          ({
            String providerId,
            String modelId,
            String ctx,
            String reasoning,
            CatalogAuthState auth,
            List<({String text, String Function(String)? style})> roles,
          })
        >[];

    for (final model in models) {
      final ref = '${provider.id}/${model.id}';
      final roles = <({String text, String Function(String)? style})>[];
      if (model.isDefault || ref == defaults.model) {
        roles.add((
          text: 'default',
          style: (s) => styledOrPlain(s, (st) => st.green),
        ));
      }
      if (ref == defaults.smallModel) {
        roles.add((
          text: 'small',
          style: (s) => styledOrPlain(s, (st) => st.gray),
        ));
      }
      if (ref == defaults.localModel && !model.isDefault) {
        roles.add((
          text: 'local',
          style: (s) => styledOrPlain(s, (st) => st.green),
        ));
      }
      if (model.recommended) {
        roles.add((
          text: 'recommended',
          style: (s) => styledOrPlain(s, (st) => st.gray),
        ));
      }
      if (!model.enabled) {
        roles.add((
          text: 'disabled',
          style: (s) => styledOrPlain(s, (st) => st.yellow),
        ));
      }

      rows.add((
        providerId: provider.id,
        modelId: model.id,
        ctx: formatContextWindow(model.contextWindow),
        reasoning: formatReasoningEfforts(model.reasoning),
        auth: auth,
        roles: roles,
      ));
    }
    groups.add(rows);
  }

  var modelW = 'MODEL'.length;
  var ctxW = 'CTX'.length;
  var reasoningW = 'REASONING'.length;
  var authW = 'AUTH'.length;
  var roleW = 'ROLE'.length;

  for (final group in groups) {
    for (final row in group) {
      final refLen = row.providerId.length + 1 + row.modelId.length;
      if (refLen > modelW) modelW = refLen;
      if (row.ctx.length > ctxW) ctxW = row.ctx.length;
      if (row.reasoning.length > reasoningW) reasoningW = row.reasoning.length;
      if (row.auth.label.length > authW) authW = row.auth.label.length;
      final rolePlain = row.roles.map((r) => r.text).join(' · ');
      if (rolePlain.length > roleW) roleW = rolePlain.length;
    }
  }

  final out = StringBuffer();
  final meta = [
    'v${catalog.version}',
    if (catalog.updatedAt.isNotEmpty) catalog.updatedAt,
  ].join(' · ');
  out.writeln(
    '$brandDot ${styledOrPlain('Glue Catalog', (s) => s.bold)}  '
    '${styledOrPlain(meta, (s) => s.gray)}',
  );
  out.writeln();

  final header =
      '  ${'MODEL'.padRight(modelW)}  ${'CTX'.padLeft(ctxW)}  '
      '${'REASONING'.padRight(reasoningW)}  ${'AUTH'.padRight(authW)}  ROLE';
  out.writeln(styledOrPlain(header, (s) => s.dim));

  final ruleWidth = modelW + ctxW + reasoningW + authW + roleW + 8;
  out.writeln('  ${styledOrPlain('─' * ruleWidth, (s) => s.dim)}');

  String styleAuth(CatalogAuthState state, String padded) => switch (state) {
    CatalogAuthState.ready ||
    CatalogAuthState.local => styledOrPlain(padded, (s) => s.green),
    CatalogAuthState.disabled => styledOrPlain(padded, (s) => s.dim.red),
    CatalogAuthState.apiKey ||
    CatalogAuthState.oauth => styledOrPlain(padded, (s) => s.dim),
  };

  for (var i = 0; i < groups.length; i++) {
    if (i > 0) out.writeln();
    for (final row in groups[i]) {
      final refLen = row.providerId.length + 1 + row.modelId.length;
      final refPad = ' ' * (modelW - refLen);
      final refStyled =
          '${styledOrPlain('${row.providerId}/', (s) => s.gray)}${row.modelId}$refPad';
      final ctxCell = row.ctx.padLeft(ctxW);
      final reasoningCell = styledOrPlain(
        row.reasoning.padRight(reasoningW),
        (s) => s.dim,
      );
      final authCell = styleAuth(row.auth, row.auth.label.padRight(authW));
      final roleCell = row.roles
          .map((r) => r.style != null ? r.style!(r.text) : r.text)
          .join(styledOrPlain(' · ', (s) => s.dim));

      final line = roleCell.isEmpty
          ? '  $refStyled  $ctxCell  $reasoningCell  $authCell'.trimRight()
          : '  $refStyled  $ctxCell  $reasoningCell  $authCell  $roleCell';
      out.writeln(line);
    }
  }

  return out.toString().trimRight();
}

class CatalogShowCommand extends Command<int> {
  CatalogShowCommand() {
    argParser.addFlag(
      'json',
      negatable: false,
      help:
          'Emit the catalog as JSON instead of styled text. Suppresses '
          'all brand styling and headers so the output is pipe-safe.',
    );
  }

  @override
  String get name => 'show';

  @override
  String get description =>
      'Print the merged model catalog (bundled + cache + overrides).';

  @override
  Future<int> run() async {
    final config = safeLoadConfig();
    if (config == null) return 1;

    final catalog = config.catalogData;

    if (argResults!.flag('json')) {
      stdout.writeln(_jsonEncoder.convert(_catalogJson(catalog)));
      return 0;
    }

    final authStates = <String, CatalogAuthState>{
      for (final provider in catalog.providers.values)
        provider.id: _providerAuthState(provider, config),
    };
    stdout.writeln(formatCatalogTable(catalog, authStates: authStates));
    return 0;
  }
}

Map<String, dynamic> _catalogJson(ModelCatalog catalog) {
  return {
    'version': catalog.version,
    'updatedAt': catalog.updatedAt,
    'defaults': {
      'model': catalog.defaults.model,
      if (catalog.defaults.smallModel != null)
        'smallModel': catalog.defaults.smallModel,
      if (catalog.defaults.localModel != null)
        'localModel': catalog.defaults.localModel,
    },
    'providers': _sortedById(catalog.providers, (p) => p.id)
        .map(
          (p) => {
            'id': p.id,
            'name': p.name,
            'enabled': p.enabled,
            'models': _sortedById(p.models, (m) => m.id)
                .map(
                  (m) => {
                    'id': m.id,
                    'name': m.name,
                    'default': m.isDefault,
                    'recommended': m.recommended,
                    'enabled': m.enabled,
                  },
                )
                .toList(),
          },
        )
        .toList(),
  };
}

class CatalogPathCommand extends Command<int> {
  CatalogPathCommand() {
    argParser.addFlag(
      'json',
      negatable: false,
      help: 'Emit the path layers as JSON instead of styled text.',
    );
  }

  @override
  String get name => 'path';

  @override
  String get description =>
      'Print the filesystem paths the catalog is loaded from.';

  @override
  Future<int> run() async {
    final env = Environment.detect();
    final cachePath = env.catalogCachePath;
    final overridePath = env.modelsYamlPath;
    final cachePresent = File(cachePath).existsSync();
    final overridePresent = File(overridePath).existsSync();

    if (argResults!.flag('json')) {
      stdout.writeln(
        _jsonEncoder.convert({
          'bundled': 'compiled into binary',
          'cachedRemote': {'path': cachePath, 'present': cachePresent},
          'localOverride': {'path': overridePath, 'present': overridePresent},
          'mergeOrder': ['bundled', 'cachedRemote', 'localOverride'],
        }),
      );
      return 0;
    }

    String status(bool present) => present
        ? '$markerOk ${styledOrPlain('present', (s) => s.green)}'
        : '$markerWarn ${styledOrPlain('missing', (s) => s.yellow)}';

    stdout.writeln(
      '$brandDot ${styledOrPlain('Catalog paths', (s) => s.bold)}',
    );
    stdout.writeln();
    stdout.writeln(
      '  ${styledOrPlain('bundled       ', (s) => s.bold)} '
      '${styledOrPlain('compiled into binary', (s) => s.gray)}',
    );
    stdout.writeln(
      '  ${styledOrPlain('cached remote ', (s) => s.bold)} '
      '${styledOrPlain(cachePath, (s) => s.gray)}  ${status(cachePresent)}',
    );
    stdout.writeln(
      '  ${styledOrPlain('local override', (s) => s.bold)} '
      '${styledOrPlain(overridePath, (s) => s.gray)}  ${status(overridePresent)}',
    );
    stdout.writeln();
    stdout.writeln(
      '  ${styledOrPlain('merge order: bundled → cached remote → local override', (s) => s.dim)}',
    );
    return 0;
  }
}

class CatalogOpenCommand extends Command<int> {
  CatalogOpenCommand() {
    argParser.addFlag(
      'print',
      negatable: false,
      help:
          'Print the URL instead of launching a browser. Useful for '
          'piping into other tools or running in headless shells.',
    );
  }

  @override
  String get name => 'open';

  @override
  String get description =>
      'Open the canonical models.yaml URL in your default browser.';

  @override
  String get invocation => 'glue catalog open [--print]';

  @override
  Future<int> run() async {
    final config = safeLoadConfig();
    if (config == null) return 1;

    final url =
        config.catalog.remoteUrl?.toString() ?? defaultCatalogUrls.first;
    final printOnly = argResults!.flag('print');

    if (printOnly) {
      stdout.writeln(url);
      return 0;
    }

    stdout.writeln(
      '$brandDot ${styledOrPlain('Opening catalog', (s) => s.bold)}',
    );
    stdout.writeln('  $markerInfo ${styledOrPlain(url, (s) => s.gray)}');

    final launched = await openInBrowser(url);
    if (!launched) {
      stderr.writeln(
        '  $markerWarn ${styledOrPlain('no browser launcher available on this platform', (s) => s.yellow)}',
      );
      stderr.writeln(
        '  ${styledOrPlain('Copy the URL above to open it manually.', (s) => s.gray)}',
      );
      return 1;
    }
    return 0;
  }
}

class CatalogEditCommand extends Command<int> {
  @override
  String get name => 'edit';

  @override
  String get description => r'Open the cached models.yaml in $EDITOR.';

  @override
  String get invocation => 'glue catalog edit';

  @override
  Future<int> run() async {
    final env = Environment.detect();
    final cachePath = env.catalogCachePath;

    if (!File(cachePath).existsSync()) {
      stderr.writeln(
        '$brandDot ${styledOrPlain('Edit catalog', (s) => s.bold)}',
      );
      stderr.writeln(
        '  $markerWarn ${styledOrPlain('no cached catalog at', (s) => s.yellow)} '
        '${styledOrPlain(cachePath, (s) => s.gray)}',
      );
      stderr.writeln();
      stderr.writeln(
        '  ${styledOrPlain('Run', (s) => s.gray)} '
        '${styledOrPlain('glue catalog refresh', (s) => s.bold)} '
        '${styledOrPlain('to download the latest catalog.', (s) => s.gray)}',
      );
      return 1;
    }

    final editor = Environment.detect().vars['EDITOR']?.trim();
    if (editor == null || editor.isEmpty) {
      stderr.writeln(
        '$brandDot ${styledOrPlain('Edit catalog', (s) => s.bold)}',
      );
      stderr.writeln(
        '  $markerError ${styledOrPlain(r'$EDITOR is not set', (s) => s.red)}',
      );
      stderr.writeln(
        '  ${styledOrPlain(r'Set $EDITOR to your preferred editor (e.g. vim, nano, code).', (s) => s.gray)}',
      );
      return 1;
    }

    stdout.writeln(
      '$brandDot ${styledOrPlain('Editing catalog', (s) => s.bold)}',
    );
    stdout.writeln(
      '  $markerInfo ${styledOrPlain(editor, (s) => s.gray)} ${styledOrPlain(cachePath, (s) => s.gray)}',
    );

    final result = await Process.start(
      editor,
      [cachePath],
      mode: ProcessStartMode.inheritStdio,
      runInShell: true,
    );
    return result.exitCode;
  }
}
