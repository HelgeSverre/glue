/// Top-level `glue catalog …` subcommands.
///
/// `refresh` fetches the canonical model catalog into the user's cache so
/// `~/.glue/cache/models.yaml` overlays the bundled snapshot on next start.
/// `show` prints the active merged catalog. `path` reports where each layer
/// is resolved from. `open` opens the canonical URL in a browser. `edit`
/// opens the cached `models.yaml` in `$EDITOR`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:glue/src/commands/command_helpers.dart';
import 'package:glue/src/rendering/columns.dart';
import 'package:glue/src/terminal/brand.dart';
import 'package:glue/src/terminal/tty_style.dart';
import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';

const _jsonEncoder = JsonEncoder.withIndent('  ');

List<T> _sortedById<T>(Map<String, T> map, String Function(T) id) =>
    map.values.toList()..sort((a, b) => id(a).compareTo(id(b)));

const defaultCatalogUrls = <String>[
  'https://raw.githubusercontent.com/helgesverre/glue/main/docs/reference/models.yaml',
];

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
  final List<({Uri uri, String reason})> failures;
}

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
    final asJson = argResults!.flag('json');
    final env = Environment.detect();
    final config = safeLoadConfig(asJson: asJson);
    if (config == null) return 1;

    final flagUrl = argResults!.option('url');
    final candidates = <Uri>[
      if (flagUrl != null) Uri.parse(flagUrl),
      if (config.catalog.remoteUrl != null) config.catalog.remoteUrl!,
      for (final raw in defaultCatalogUrls) Uri.parse(raw),
    ];

    final cachePath = env.catalogCachePath;

    if (!asJson) {
      stdout.writeln(cliHeader('Catalog refresh'));
      stdout.writeln();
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
          '  $markerOk ${styledOrPlain('Wrote', (s) => s.green)} $cachePath  '
          '${styledOrPlain('($bytes bytes)', (s) => s.gray)}',
        );
        return 0;
      case RefreshNotModified():
        stdout.writeln(
          '  $markerOk ${styledOrPlain('Up to date', (s) => s.green)}  '
          '${styledOrPlain('(304 Not Modified)', (s) => s.gray)}',
        );
        return 0;
      case RefreshAllFailed(:final failures):
        final errAnsi = stderrSupportsAnsi();
        for (final f in failures) {
          stderr.writeln(
            '  ${markerErrorFor(ansiEnabled: errAnsi)} '
            '${styledOrPlain(f.uri.host, (s) => s.red, ansiEnabled: errAnsi)}  '
            '${styledOrPlain(f.reason, (s) => s.gray, ansiEnabled: errAnsi)}',
          );
        }
        stderr.writeln();
        stderr.writeln(
          '  ${styledOrPlain('Failed to refresh catalog.', (s) => s.red, ansiEnabled: errAnsi)}',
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
      'cache_path': cachePath,
      'bytes': bytes,
    },
    RefreshNotModified(:final uri) => {
      'outcome': 'not_modified',
      'url': uri.toString(),
      'cache_path': cachePath,
    },
    RefreshAllFailed(:final failures) => {
      'outcome': 'failed',
      'cache_path': cachePath,
      'error': 'Failed to refresh catalog.',
      'attempts': failures
          .map((f) => {'url': f.uri.toString(), 'reason': f.reason})
          .toList(),
    },
  };
}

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

String formatContextWindow(int? tokens) {
  if (tokens == null || tokens <= 0) return '—';
  if (tokens == 1048576) return '1M';
  if (tokens >= 1000000) {
    final millions = tokens / 1000000;
    if (tokens % 1000000 == 0) return '${tokens ~/ 1000000}M';
    final rounded = millions.toStringAsFixed(2);
    return '${rounded.replaceFirst(RegExp(r'\.?0+$'), '')}M';
  }
  if (tokens >= 1000 && tokens % 1000 == 0) return '${tokens ~/ 1000}K';
  if (tokens >= 1024 && tokens % 1024 == 0) return '${tokens ~/ 1024}K';
  if (tokens >= 1000) return '${(tokens / 1000).round()}K';
  return '$tokens';
}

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
String formatCatalogTable(
  ModelCatalog catalog, {
  Map<String, CatalogAuthState> authStates = const {},
  bool? ansiEnabled,
}) {
  final ansi = ansiEnabled ?? stdoutSupportsAnsi();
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
          style: (s) => styledOrPlain(s, (st) => st.green, ansiEnabled: ansi),
        ));
      }
      if (ref == defaults.smallModel) {
        roles.add((
          text: 'small',
          style: (s) => styledOrPlain(s, (st) => st.gray, ansiEnabled: ansi),
        ));
      }
      if (ref == defaults.localModel && !model.isDefault) {
        roles.add((
          text: 'local',
          style: (s) => styledOrPlain(s, (st) => st.green, ansiEnabled: ansi),
        ));
      }
      if (model.recommended) {
        roles.add((
          text: 'recommended',
          style: (s) => styledOrPlain(s, (st) => st.gray, ansiEnabled: ansi),
        ));
      }
      if (!model.enabled) {
        roles.add((
          text: 'disabled',
          style: (s) => styledOrPlain(s, (st) => st.gray, ansiEnabled: ansi),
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
  out.writeln(cliHeader('Glue catalog', meta: meta, ansiEnabled: ansi));
  out.writeln();

  final header =
      '  ${'MODEL'.padRight(modelW)}  ${'CTX'.padLeft(ctxW)}  '
      '${'REASONING'.padRight(reasoningW)}  ${'AUTH'.padRight(authW)}  ROLE';
  out.writeln(styledOrPlain(header, (s) => s.gray, ansiEnabled: ansi));

  final ruleWidth = modelW + ctxW + reasoningW + authW + roleW + 8;
  out.writeln(
    '  ${styledOrPlain('─' * ruleWidth, (s) => s.dim, ansiEnabled: ansi)}',
  );

  String styleAuth(CatalogAuthState state, String text) => switch (state) {
    CatalogAuthState.ready || CatalogAuthState.local => styledOrPlain(
      text,
      (s) => s.green,
      ansiEnabled: ansi,
    ),
    CatalogAuthState.disabled ||
    CatalogAuthState.apiKey ||
    CatalogAuthState.oauth => styledOrPlain(
      text,
      (s) => s.gray,
      ansiEnabled: ansi,
    ),
  };

  for (var i = 0; i < groups.length; i++) {
    if (i > 0) out.writeln();
    for (final row in groups[i]) {
      final refLen = row.providerId.length + 1 + row.modelId.length;
      final refPad = ' ' * (modelW - refLen);
      final refStyled =
          '${styledOrPlain('${row.providerId}/', (s) => s.gray, ansiEnabled: ansi)}${row.modelId}$refPad';
      final ctxCell = row.ctx.padLeft(ctxW);
      final reasoningPad = ' ' * (reasoningW - row.reasoning.length);
      final reasoningCell =
          '${styledOrPlain(row.reasoning, (s) => s.gray, ansiEnabled: ansi)}$reasoningPad';
      final authPad = ' ' * (authW - row.auth.label.length);
      final authStyled = styleAuth(row.auth, row.auth.label);
      final roleCell = row.roles
          .map((r) => r.style != null ? r.style!(r.text) : r.text)
          .join(styledOrPlain(' · ', (s) => s.gray, ansiEnabled: ansi));

      final line = roleCell.isEmpty
          ? '  $refStyled  $ctxCell  $reasoningCell  $authStyled'
          : '  $refStyled  $ctxCell  $reasoningCell  $authStyled$authPad  $roleCell';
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
    final asJson = argResults!.flag('json');
    final config = safeLoadConfig(asJson: asJson);
    if (config == null) return 1;

    final catalog = config.catalogData;
    final authStates = <String, CatalogAuthState>{
      for (final provider in catalog.providers.values)
        provider.id: _providerAuthState(provider, config),
    };

    if (asJson) {
      stdout.writeln(
        _jsonEncoder.convert(_catalogJson(catalog, authStates: authStates)),
      );
      return 0;
    }

    stdout.writeln(formatCatalogTable(catalog, authStates: authStates));
    return 0;
  }
}

Map<String, dynamic> _catalogJson(
  ModelCatalog catalog, {
  Map<String, CatalogAuthState> authStates = const {},
}) {
  return {
    'version': catalog.version,
    'updated_at': catalog.updatedAt,
    'defaults': {
      'model': catalog.defaults.model,
      if (catalog.defaults.smallModel != null)
        'small_model': catalog.defaults.smallModel,
      if (catalog.defaults.localModel != null)
        'local_model': catalog.defaults.localModel,
    },
    'providers': _sortedById(catalog.providers, (p) => p.id)
        .map(
          (p) => {
            'id': p.id,
            'name': p.name,
            'enabled': p.enabled,
            'auth_state': (authStates[p.id] ?? CatalogAuthState.apiKey).label,
            'models': _sortedById(p.models, (m) => m.id)
                .map(
                  (m) => {
                    'id': m.id,
                    'ref': '${p.id}/${m.id}',
                    'name': m.name,
                    'context_window': m.contextWindow,
                    'reasoning_efforts': m.reasoning == null
                        ? const <String>[]
                        : [
                            for (final e in _reasoningOrder)
                              if (m.reasoning!.efforts.contains(e)) e.name,
                          ],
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
          'cached_remote': {'path': cachePath, 'present': cachePresent},
          'local_override': {'path': overridePath, 'present': overridePresent},
          'merge_order': ['bundled', 'cached_remote', 'local_override'],
        }),
      );
      return 0;
    }

    String status(bool present) => present
        ? '$markerOk ${styledOrPlain('present', (s) => s.green)}'
        : '$markerWarn ${styledOrPlain('missing', (s) => s.yellow)}';

    stdout.writeln(cliHeader('Catalog paths'));
    stdout.writeln();
    stdout.writeln(
      formatColumns(
        [
          [
            'bundled',
            'compiled into binary',
            '$markerInfo ${styledOrPlain('built-in', (s) => s.gray)}',
          ],
          ['cached remote', cachePath, status(cachePresent)],
          ['local override', overridePath, status(overridePresent)],
        ],
        styles: [
          (s) => styledOrPlain(s, (st) => st.bold),
          (s) => styledOrPlain(s, (st) => st.gray),
        ],
      ),
    );
    stdout.writeln();
    stdout.writeln(
      cliHint('Merge order: bundled → cached remote → local override'),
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

    stdout.writeln(cliHeader('Catalog open'));
    stdout.writeln();
    stdout.writeln('  $markerInfo ${styledOrPlain(url, (s) => s.gray)}');

    final launched = await openInBrowser(url);
    if (!launched) {
      final errAnsi = stderrSupportsAnsi();
      stderr.writeln(
        '  ${markerWarnFor(ansiEnabled: errAnsi)} '
        '${styledOrPlain('No browser launcher available on this platform', (s) => s.yellow, ansiEnabled: errAnsi)}',
      );
      stderr.writeln(
        cliHint(
          'Copy the URL above to open it manually.',
          ansiEnabled: errAnsi,
        ),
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
      final errAnsi = stderrSupportsAnsi();
      stderr.writeln(cliHeader('Catalog edit', ansiEnabled: errAnsi));
      stderr.writeln();
      stderr.writeln(
        '  ${markerWarnFor(ansiEnabled: errAnsi)} '
        '${styledOrPlain('No cached catalog at', (s) => s.yellow, ansiEnabled: errAnsi)} '
        '${styledOrPlain(cachePath, (s) => s.gray, ansiEnabled: errAnsi)}',
      );
      stderr.writeln(
        '  ${styledOrPlain('Run', (s) => s.gray, ansiEnabled: errAnsi)} '
        '${styledOrPlain('glue catalog refresh', (s) => s.bold, ansiEnabled: errAnsi)} '
        '${styledOrPlain('to download the latest catalog.', (s) => s.gray, ansiEnabled: errAnsi)}',
      );
      return 1;
    }

    final editor = Environment.detect().vars['EDITOR']?.trim();
    if (editor == null || editor.isEmpty) {
      final errAnsi = stderrSupportsAnsi();
      stderr.writeln(cliHeader('Catalog edit', ansiEnabled: errAnsi));
      stderr.writeln();
      stderr.writeln(
        '  ${markerErrorFor(ansiEnabled: errAnsi)} '
        '${styledOrPlain(r'$EDITOR is not set', (s) => s.red, ansiEnabled: errAnsi)}',
      );
      stderr.writeln(
        cliHint(
          r'Set $EDITOR to your preferred editor (e.g. vim, nano, code).',
          ansiEnabled: errAnsi,
        ),
      );
      return 1;
    }

    stdout.writeln(cliHeader('Catalog edit'));
    stdout.writeln();
    stdout.writeln(
      '  $markerInfo ${styledOrPlain('$editor $cachePath', (s) => s.gray)}',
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
