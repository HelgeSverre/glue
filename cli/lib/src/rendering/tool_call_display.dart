/// Per-tool display extraction and deferred `call_tool` unwrapping for
/// [renderToolCallRow].
library;

import 'package:glue/src/rendering/ansi_utils.dart';
import 'package:glue/src/rendering/block_renderer.dart';

/// Link target type for OSC 8 hyperlink wrapping in a tool-call row.
enum ToolLinkKind { none, file, url }

/// Extracts the kind label, argument display string, and optional OSC 8 link
/// for a tool-call row.
(String kind, String arg, ToolLinkKind linkKind, String? linkTarget)
extractToolDisplay(ToolCallRenderState state) {
  final args = state.args ?? const <String, dynamic>{};
  final meta = state.resultMetadata;

  if (state.phase == ToolCallPhase.preparing && args.isEmpty) {
    return (
      _shortKindName(state.name, meta),
      '(preparing…)',
      ToolLinkKind.none,
      null,
    );
  }

  // Deferred tool dispatcher (`call_tool`) unwraps target name + inner args
  // before the MCP fallback check so MCP metadata forwarded on the result
  // renders cleanly as `call <server>:<bare> <primaryArg>`.
  if (state.name == 'call_tool') {
    return _extractCallToolDisplay(state);
  }

  // MCP tools (`<serverId>__<bareName>` or `mcp.server_id` metadata).
  final mcpServer = meta['mcp.server_id'] as String?;
  final mcpTool = meta['mcp.tool'] as String?;
  if (mcpServer != null && mcpTool != null) {
    final argSnippet = _compactArgs(args);
    final label = argSnippet.isEmpty
        ? '$mcpServer · $mcpTool'
        : '$mcpServer · $mcpTool  $argSnippet';
    return ('mcp', label, ToolLinkKind.none, null);
  }
  final splitIdx = state.name.indexOf('__');
  if (splitIdx > 0 && splitIdx < state.name.length - 2) {
    final server = state.name.substring(0, splitIdx);
    final tool = state.name.substring(splitIdx + 2);
    final argSnippet = _compactArgs(args);
    final label = argSnippet.isEmpty
        ? '$server · $tool'
        : '$server · $tool  $argSnippet';
    return ('mcp', label, ToolLinkKind.none, null);
  }

  switch (state.name) {
    case 'read_file':
      final path = (args['path'] ?? meta['path'] ?? '').toString();
      final display = _formatReadDisplay(path, args, meta);
      return (
        'read',
        display,
        path.isNotEmpty ? ToolLinkKind.file : ToolLinkKind.none,
        path,
      );

    case 'list_directory' || 'edit_file' || 'write_file':
      final fallback = state.name == 'list_directory' ? '.' : '';
      final path = (args['path'] ?? meta['path'] ?? fallback).toString();
      return (
        _shortKindName(state.name, meta),
        path,
        path.isNotEmpty ? ToolLinkKind.file : ToolLinkKind.none,
        path,
      );

    case 'bash':
      final cmd = (args['command'] ?? meta['command'] ?? '').toString();
      return ('bash', cmd, ToolLinkKind.none, null);

    case 'grep':
      final pattern = (args['pattern'] ?? meta['pattern'] ?? '').toString();
      final dir = (args['path'] ?? meta['path'] ?? '').toString();
      final glob = (args['glob'] ?? meta['glob'] ?? '').toString().trim();
      final filesOnly =
          args['files_only'] == true || meta['files_only'] == true;
      final buf = StringBuffer('"$pattern"');
      if (dir.isNotEmpty && dir != '.') buf.write(' in $dir');
      if (glob.isNotEmpty) buf.write(' ($glob)');
      if (filesOnly) buf.write(' [files]');
      return ('grep', buf.toString(), ToolLinkKind.none, null);

    case 'glob':
      final pattern = (args['pattern'] ?? meta['pattern'] ?? '').toString();
      final dir = (args['path'] ?? meta['path'] ?? '').toString();
      final display = dir.isNotEmpty && dir != '.'
          ? '$pattern in $dir'
          : pattern;
      return ('glob', display, ToolLinkKind.none, null);

    case 'web_search':
      final query = (args['query'] ?? meta['query'] ?? '').toString();
      return ('search', '"$query"', ToolLinkKind.none, null);

    case 'web_fetch':
      final url = (args['url'] ?? meta['url'] ?? '').toString();
      return (
        'fetch',
        url,
        url.isNotEmpty ? ToolLinkKind.url : ToolLinkKind.none,
        url,
      );

    case 'web_browser':
      final action = (args['action'] ?? meta['action'] ?? '').toString();
      final target = (args['url'] ?? args['selector'] ?? args['text'] ?? '')
          .toString();
      final display = target.isEmpty ? action : '$action  $target';
      final isUrl = args['url'] is String && (args['url'] as String).isNotEmpty;
      return (
        'browser',
        display,
        isUrl ? ToolLinkKind.url : ToolLinkKind.none,
        isUrl ? target : null,
      );

    case 'tool_search':
      final query = (args['query'] ?? meta['query'] ?? '').toString().trim();
      final server = (args['server'] ?? meta['server'] ?? '').toString().trim();
      final base = query.isEmpty ? 'list all' : '"$query"';
      final display = server.isEmpty ? base : '$base  server:$server';
      return ('tool search', display, ToolLinkKind.none, null);

    case 'skill':
      final name = (args['name'] ?? meta['skill_name'] ?? '').toString().trim();
      final query = (args['query'] ?? meta['query'] ?? '').toString().trim();
      if (name.isEmpty && query.isNotEmpty) {
        return ('skill search', '"$query"', ToolLinkKind.none, null);
      }
      return ('skill', name.isEmpty ? '(list)' : name, ToolLinkKind.none, null);

    case 'spawn_subagent':
      final task = (args['task'] ?? meta['task'] ?? '').toString();
      return ('subagent', task, ToolLinkKind.none, null);

    case 'spawn_parallel_subagents':
      final tasks = args['tasks'];
      final label = tasks is List && tasks.isNotEmpty
          ? '${tasks.first}'
          : '${meta['task_count'] ?? ''} tasks'.trim();
      return ('subagent', label, ToolLinkKind.none, null);

    default:
      final path = args['path']?.toString();
      if (path != null && path.isNotEmpty && args.length == 1) {
        return (state.name, path, ToolLinkKind.file, path);
      }
      final url = args['url']?.toString();
      if (url != null && url.isNotEmpty && args.length == 1) {
        return (state.name, url, ToolLinkKind.url, url);
      }
      return (state.name, _compactArgs(args), ToolLinkKind.none, null);
  }
}

/// Projects a `call_tool` [ToolCallRenderState] onto its concrete deferred
/// target tool so settled metadata and detail renderers (diffs, errors, MCP
/// auth hints) delegate cleanly.
ToolCallRenderState unwrapCallToolState(ToolCallRenderState state) {
  if (state.name != 'call_tool') return state;
  final target = _callToolTargetName(state);
  if (target == null) return state;
  return ToolCallRenderState(
    name: target,
    args: _callToolInnerArgs(state),
    phase: state.phase,
    startedAt: state.startedAt,
    duration: state.duration,
    resultSuccess: state.resultSuccess,
    resultSummary: state.resultSummary,
    resultContent: state.resultContent,
    resultMetadata: state.resultMetadata,
  );
}

String _shortKindName(String name, Map<String, dynamic> meta) {
  if (name == 'call_tool') return 'call';
  if (name == 'tool_search') return 'tool search';
  if (meta.containsKey('mcp.server_id') || name.contains('__')) return 'mcp';
  return switch (name) {
    'read_file' => 'read',
    'list_directory' => 'list',
    'edit_file' => 'edit',
    'write_file' => 'write',
    'web_search' => 'search',
    'web_fetch' => 'fetch',
    'web_browser' => 'browser',
    'spawn_subagent' || 'spawn_parallel_subagents' => 'subagent',
    _ => name,
  };
}

String? _callToolTargetName(ToolCallRenderState state) {
  final raw = state.args?['name'];
  if (raw is String && raw.trim().isNotEmpty) return raw.trim();
  final fromMeta = state.resultMetadata['deferred.target'];
  if (fromMeta is String && fromMeta.trim().isNotEmpty) return fromMeta.trim();
  return null;
}

Map<String, dynamic> _callToolInnerArgs(ToolCallRenderState state) {
  final raw = state.args?['arguments'];
  if (raw is Map<String, dynamic>) return raw;
  if (raw is Map) return raw.map((k, v) => MapEntry(k.toString(), v));
  return const <String, dynamic>{};
}

String _formatDeferredTargetLabel(
  String targetName,
  Map<String, dynamic> meta,
) {
  final server = (meta['mcp.server'] ?? meta['mcp.server_id']) as String?;
  final bare = meta['mcp.tool'] as String?;
  if (server != null && bare != null) return '$server:$bare';
  final splitIdx = targetName.indexOf('__');
  if (splitIdx > 0 && splitIdx < targetName.length - 2) {
    return '${targetName.substring(0, splitIdx)}:${targetName.substring(splitIdx + 2)}';
  }
  return targetName;
}

(String kind, String arg, ToolLinkKind linkKind, String? linkTarget)
_extractCallToolDisplay(ToolCallRenderState state) {
  final targetName = _callToolTargetName(state);
  if (targetName == null) {
    return ('call', '(missing target)', ToolLinkKind.none, null);
  }
  final meta = state.resultMetadata;
  final innerArgs = _callToolInnerArgs(state);
  final targetLabel = _formatDeferredTargetLabel(targetName, meta);
  final isMcp = targetLabel.contains(':');

  final (
    String innerArg,
    ToolLinkKind linkKind,
    String? linkTarget,
  ) = (!isMcp && targetName != 'call_tool' && innerArgs.isNotEmpty)
      ? _extractInnerBuiltinOrPrimary(state, targetName, innerArgs)
      : _extractPrimaryArg(innerArgs);
  final display = innerArg.isEmpty ? targetLabel : '$targetLabel  $innerArg';
  return ('call', display, linkKind, linkTarget);
}

(String arg, ToolLinkKind linkKind, String? linkTarget)
_extractInnerBuiltinOrPrimary(
  ToolCallRenderState state,
  String targetName,
  Map<String, dynamic> innerArgs,
) {
  const knownBuiltins = {
    'read_file',
    'list_directory',
    'edit_file',
    'write_file',
    'bash',
    'grep',
    'glob',
    'web_search',
    'web_fetch',
    'web_browser',
    'skill',
  };
  if (knownBuiltins.contains(targetName)) {
    final (_, arg, linkKind, linkTarget) = extractToolDisplay(
      unwrapCallToolState(state),
    );
    return (arg, linkKind, linkTarget);
  }
  return _extractPrimaryArg(innerArgs);
}

(String arg, ToolLinkKind linkKind, String? linkTarget) _extractPrimaryArg(
  Map<String, dynamic> innerArgs,
) {
  if (innerArgs.isEmpty) return ('', ToolLinkKind.none, null);
  for (final key in const ['query', 'url', 'path']) {
    final val = innerArgs[key];
    if (val is String && val.trim().isNotEmpty) {
      final v = val.trim();
      return switch (key) {
        'query' => ('"$v"', ToolLinkKind.none, null),
        'url' => (v, ToolLinkKind.url, v),
        _ => (v, ToolLinkKind.file, v),
      };
    }
  }
  return (_compactArgs(innerArgs), ToolLinkKind.none, null);
}

String _compactArgs(Map<String, dynamic> args) {
  if (args.isEmpty) return '';
  return args.entries
      .take(3)
      .map((e) {
        final v = stripControlChars('${e.value}')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
        final clipped = v.length > 48 ? '${v.substring(0, 47)}…' : v;
        return '${e.key}=$clipped';
      })
      .join(', ');
}

String _formatReadDisplay(
  String path,
  Map<String, dynamic> args,
  Map<String, dynamic> meta,
) {
  if (path.isEmpty) return path;
  final argStart = _asInt(args['start_line']);
  final argEnd = _asInt(args['end_line']);
  if (argStart != null || argEnd != null) {
    final start = argStart ?? 1;
    final end = argEnd ?? _asInt(meta['end_line']);
    return end != null ? '$path:$start-$end' : '$path:$start+';
  }
  final metaStart = _asInt(meta['start_line']);
  final metaEnd = _asInt(meta['end_line']);
  final total = _asInt(meta['line_count']);
  if (metaStart != null &&
      metaEnd != null &&
      total != null &&
      metaStart >= 1 &&
      metaEnd >= metaStart &&
      (metaStart > 1 || metaEnd < total)) {
    return '$path:$metaStart-$metaEnd';
  }
  return path;
}

int? _asInt(Object? value) => value is num ? value.toInt() : null;
