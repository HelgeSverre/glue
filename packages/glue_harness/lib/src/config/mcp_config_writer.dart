/// Mutates the `mcp.servers.*` block of `config.yaml` while preserving
/// the user's comments, formatting, and key order.
///
/// Backed by `package:yaml_edit`, which performs surgical edits on the
/// original YAML source. The read–edit–validate–write mechanics (including
/// the symlink guard and the atomic replace) live in [ConfigYamlWriter]; this
/// class owns only the `mcp.servers` semantics and re-parses every result
/// through [parseMcpConfig] before committing.
library;

import 'dart:io';

import 'package:glue_harness/src/config/config_yaml_writer.dart';
import 'package:glue_harness/src/config/mcp_config.dart';
import 'package:glue_harness/src/core/environment.dart';
import 'package:yaml/yaml.dart';
import 'package:yaml_edit/yaml_edit.dart';

class McpConfigWriter {
  McpConfigWriter(String configPath, {Environment? environment})
    : _writer = ConfigYamlWriter(
        path: configPath,
        validate: (source) => _validateMcp(
          source,
          environment?.vars ?? Platform.environment,
        ),
      );

  final ConfigYamlWriter _writer;

  /// Absolute path to the user's `config.yaml` (symlinks resolved).
  String get configPath => _writer.path;

  /// Returns true if `mcp.servers.<id>` exists in the on-disk YAML.
  bool hasServer(String id) {
    final root = _writer.readRoot();
    final mcp = root?['mcp'];
    final servers = mcp is Map ? mcp['servers'] : null;
    return servers is Map && servers.containsKey(id);
  }

  /// Writes a server entry under `mcp.servers.<id>`. Creates the `mcp:`
  /// and `mcp.servers:` blocks if missing. Throws if [spec.id] already
  /// exists and [overwrite] is `false`.
  ///
  /// Every path is a *scoped* edit of the `mcp.servers` subtree only. We
  /// never re-render or replace the whole `mcp:` block, so sibling keys
  /// (e.g. `mcp.tool_policy` — a security deny-list) and user comments are
  /// preserved. See the C2 regression tests in `mcp_config_writer_test.dart`.
  void addServer(McpServerSpec spec, {bool overwrite = false}) {
    final specMap = _specToYaml(spec);
    final root = _writer.readRoot();
    if (root == null) {
      // Empty or comments-only root: yaml_edit cannot add a key to a
      // non-map, so append a freshly rendered block instead.
      _writer.replace(_renderServerBlock(_writer.read(), spec, specMap));
      return;
    }

    final mcp = root['mcp'];
    final servers = mcp is Map ? mcp['servers'] : null;

    if (servers is Map && servers.containsKey(spec.id) && !overwrite) {
      throw ConfigWriteError(
        "Server '${spec.id}' already exists. Pass --force to overwrite.",
      );
    }

    _writer.mutate((editor, _) {
      // Case A — `mcp.servers` already has a block-styled entry: splice the
      // new entry in beside it.
      if (servers is Map && servers.isNotEmpty) {
        editor.update([
          'mcp',
          'servers',
          spec.id,
        ], wrapAsYamlNode(specMap, collectionStyle: CollectionStyle.BLOCK));
        return;
      }

      // Case B — `mcp:` exists but `servers` is empty (`{}`), null, or the
      // key is absent: set the whole `servers` value in ONE update. This
      // touches only `mcp.servers`, leaving sibling `mcp.*` keys and
      // comments untouched (C2).
      if (mcp is Map) {
        editor.update(
          ['mcp', 'servers'],
          wrapAsYamlNode({
            spec.id: specMap,
          }, collectionStyle: CollectionStyle.BLOCK),
        );
        return;
      }

      // Case C — no `mcp:` block at all: add the whole subtree.
      editor.update(
        ['mcp'],
        wrapAsYamlNode({
          'servers': {spec.id: specMap},
        }, collectionStyle: CollectionStyle.BLOCK),
      );
    });
  }

  /// Renders [original] plus a `mcp.servers.<id>` block.
  ///
  /// Rendering goes through a throwaway [YamlEditor] so scalar quoting and
  /// escaping match the incremental path exactly — a value containing a
  /// newline is quoted (the L4 fix), not splattered across lines.
  String _renderServerBlock(
    String original,
    McpServerSpec spec,
    Map<String, dynamic> specMap,
  ) {
    final gen = YamlEditor('mcp:\n  servers:\n');
    gen.update(
      ['mcp', 'servers'],
      wrapAsYamlNode({
        spec.id: specMap,
      }, collectionStyle: CollectionStyle.BLOCK),
    );
    final block = gen.toString();

    final suffix = original.isEmpty || original.endsWith('\n') ? '' : '\n';
    final sep = original.trim().isEmpty ? '' : '\n';
    return '$original$suffix$sep$block';
  }

  /// Domain validation: the edited document must still parse as MCP config.
  static void _validateMcp(String yamlSource, Map<String, String> vars) {
    final parsed = loadYaml(yamlSource);
    final mcpSection = parsed is YamlMap ? parsed['mcp'] : null;
    parseMcpConfig(mcpSection, vars);
  }

  /// Removes `mcp.servers.<id>`. Throws if the id is not present.
  void removeServer(String id) {
    if (!hasServer(id)) {
      throw ConfigWriteError("Server '$id' is not in config.yaml.");
    }
    _writer.mutate((editor, _) => editor.remove(['mcp', 'servers', id]));
  }

  /// Sets `mcp.servers.<id>.enabled`. Throws if the id is not present.
  void setEnabled(String id, bool enabled) {
    if (!hasServer(id)) {
      throw ConfigWriteError("Server '$id' is not in config.yaml.");
    }
    _writer.mutate(
      (editor, _) => editor.update(['mcp', 'servers', id, 'enabled'], enabled),
    );
  }

  /// Updates a server's `auth`, `resource_metadata_url`, and
  /// `authorization_server` keys atomically. Used after a successful
  /// OAuth flow to (a) write back `auth: {kind: oauth}` when previously
  /// `none` and (b) cache the discovered URLs to skip rediscovery next
  /// session.
  ///
  /// Idempotent — re-running with the same arguments is a no-op modulo
  /// the file mtime.
  void updateAuth(
    String id, {
    required McpAuthSpec auth,
    Uri? resourceMetadataUrl,
    Uri? authorizationServer,
  }) {
    if (!hasServer(id)) {
      throw ConfigWriteError("Server '$id' is not in config.yaml.");
    }
    _writer.mutate((editor, _) {
      final authMap = _authToYaml(auth);
      if (authMap != null) {
        editor.update(['mcp', 'servers', id, 'auth'], authMap);
      } else {
        // McpNoAuth — remove any existing auth key. Safe if absent.
        try {
          editor.remove(['mcp', 'servers', id, 'auth']);
        } catch (_) {
          // No key to remove; that's fine.
        }
      }
      if (resourceMetadataUrl != null) {
        editor.update([
          'mcp',
          'servers',
          id,
          'resource_metadata_url',
        ], resourceMetadataUrl.toString());
      }
      if (authorizationServer != null) {
        editor.update([
          'mcp',
          'servers',
          id,
          'authorization_server',
        ], authorizationServer.toString());
      }
    });
  }

  // ─── internals ───────────────────────────────────────────────────────────

  /// Converts a typed [McpServerSpec] into the YAML-shaped map the parser
  /// expects. Used by yaml_edit on the incremental-add path (when the
  /// `mcp.servers` block already has at least one block-styled entry).
  /// First-server bootstraps use [_renderServerEntry] instead so we
  /// control the emitted style.
  Map<String, dynamic> _specToYaml(McpServerSpec spec) {
    final out = <String, dynamic>{};
    switch (spec) {
      case McpStdioServerSpec(
        :final command,
        :final args,
        :final env,
        :final workingDirectory,
      ):
        out['command'] = command;
        if (args.isNotEmpty) out['args'] = args;
        if (env.isNotEmpty) out['env'] = env;
        if (workingDirectory != null) {
          out['working_directory'] = workingDirectory;
        }
      case McpUrlServerSpec(
        :final url,
        :final auth,
        :final resourceMetadataUrl,
        :final authorizationServer,
      ):
        out['url'] = url.toString();
        final authMap = _authToYaml(auth);
        if (authMap != null) out['auth'] = authMap;
        if (resourceMetadataUrl != null) {
          out['resource_metadata_url'] = resourceMetadataUrl.toString();
        }
        if (authorizationServer != null) {
          out['authorization_server'] = authorizationServer.toString();
        }
    }
    if (!spec.enabled) out['enabled'] = false;
    if (spec.callTimeoutSeconds != null) {
      out['call_timeout_seconds'] = spec.callTimeoutSeconds;
    }
    return out;
  }

  Map<String, dynamic>? _authToYaml(McpAuthSpec auth) {
    return switch (auth) {
      McpNoAuth() => null,
      McpBearerAuth(:final token) => {'kind': 'bearer', 'token': ?token},
      McpOAuthAuth() => {'kind': 'oauth'},
    };
  }
}
