import 'dart:convert';

import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/src/context/context_estimator.dart';
import 'package:glue_harness/src/tools/keyword_search.dart';
import 'package:glue_strategies/glue_strategies.dart';

/// Live registry of deferred tools whose full JSON schemas are NOT injected
/// into the top-level `tools[]` array sent on every LLM request.
///
/// Keeping deferred tools (MCP server tools and optional heavy built-ins on
/// smaller context windows) behind [ToolSearchTool] + [CallTool] preserves
/// two critical invariants:
/// 1. **Zero schema bloat:** 50+ MCP tools cost ~0 prompt tokens upfront
///    instead of 10K–25K tokens on every turn.
/// 2. **Strict prefix-cache stability:** connecting/disconnecting MCP servers
///    or discovering tools mid-session NEVER mutates `tools[]` or
///    `systemPrompt`, so Anthropic prompt caches and local KV caches (e.g.
///    Malm) stay 100% warm.
class DeferredToolCatalog {
  final Map<String, Tool> _tools = <String, Tool>{};

  /// All currently registered deferred tools, sorted by name.
  List<Tool> get all {
    final list = _tools.values.toList(growable: false)
      ..sort((a, b) => a.name.compareTo(b.name));
    return list;
  }

  bool get isEmpty => _tools.isEmpty;
  bool get isNotEmpty => _tools.isNotEmpty;
  int get length => _tools.length;

  /// Looks up a deferred tool by exact [name].
  Tool? find(String name) => _tools[name];

  /// Registers or updates a deferred [tool].
  void register(Tool tool) {
    _tools[tool.name] = tool;
  }

  /// Registers all [tools] into the catalog.
  void registerAll(Iterable<Tool> tools) {
    for (final tool in tools) {
      _tools[tool.name] = tool;
    }
  }

  /// Removes deferred tools matching [test].
  void removeWhere(bool Function(String name, Tool tool) test) {
    _tools.removeWhere(test);
  }

  /// Distinct MCP server IDs currently represented in the catalog, sorted.
  List<String> get mcpServerIds {
    final ids = <String>{};
    for (final tool in _tools.values) {
      if (tool is McpTool) ids.add(tool.serverId);
    }
    return ids.toList(growable: false)..sort();
  }

  /// Estimated tokens saved by keeping these tools deferred instead of
  /// serializing their JSON schemas on every request.
  int estimatedSchemaTokens([ContextEstimator? estimator]) {
    if (_tools.isEmpty) return 0;
    return (estimator ?? ContextEstimator()).estimateToolSchemas(all);
  }

  /// Searches deferred tools by [query] (or filters by MCP [server]).
  List<Tool> search(String query, {String? server, int limit = 8}) {
    Iterable<Tool> pool = all;
    final serverFilter = server?.trim();
    if (serverFilter != null && serverFilter.isNotEmpty) {
      pool = pool.where(
        (t) =>
            t is McpTool &&
            t.serverId.toLowerCase() == serverFilter.toLowerCase(),
      );
    }

    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return pool.take(limit).toList(growable: false);
    }

    return KeywordSearch.rank<Tool>(
      items: pool,
      query: trimmed,
      primaryName: (t) => t.name,
      fields: (t) => [
        WeightedField(t.name, weight: 3.0),
        if (t is McpTool) WeightedField(t.serverId, weight: 2.5),
        if (t is McpTool) WeightedField(t.bareName, weight: 3.0),
        WeightedField(t.description, weight: 1.5),
        for (final p in t.parameters)
          WeightedField('${p.name} ${p.description}', weight: 1.0),
      ],
      limit: limit,
    );
  }
}

/// Cache-safe discovery tool that returns full JSON parameter schemas for
/// deferred/MCP tools on demand in a normal append-only `tool_result`.
class ToolSearchTool extends Tool {
  final DeferredToolCatalog catalog;

  /// Optional predicate restricting which deferred tools are visible (e.g.
  /// read-only tools for subagents).
  final bool Function(Tool tool)? visibilityFilter;

  ToolSearchTool(this.catalog, {this.visibilityFilter});

  @override
  String get name => 'tool_search';

  @override
  ToolTrust get trust => ToolTrust.safe;

  @override
  String get description =>
      'Search deferred built-in and MCP tools to inspect their parameter '
      'schemas before invoking them with call_tool. Omit query to list '
      'available deferred tool names.';

  @override
  List<ToolParameter> get parameters => const [
    ToolParameter(
      name: 'query',
      type: 'string',
      description:
          'Keywords describing the capability or tool name to search for. '
          'Omit to list all available deferred tools.',
      required: false,
    ),
    ToolParameter(
      name: 'server',
      type: 'string',
      description: 'Optional MCP server id to restrict results to.',
      required: false,
    ),
    ToolParameter(
      name: 'limit',
      type: 'integer',
      description: 'Maximum number of matching tools to return (default 8).',
      required: false,
    ),
  ];

  @override
  Future<ToolResult> execute(Map<String, dynamic> args) async {
    final query = (args['query'] as String?)?.trim() ?? '';
    final server = (args['server'] as String?)?.trim();
    final rawLimit = args['limit'];
    final limit = rawLimit is num ? rawLimit.toInt().clamp(1, 25) : 8;

    final visibleAll = _visibleTools();
    if (visibleAll.isEmpty) {
      return ToolResult(
        content: 'No deferred tools are currently registered.',
        summary: 'No deferred tools available',
        metadata: const {'match_count': 0, 'total_deferred': 0},
      );
    }

    if (query.isEmpty && (server == null || server.isEmpty)) {
      return _listSummary(visibleAll);
    }

    final hits = catalog
        .search(query, server: server, limit: limit * 2)
        .where((t) => visibilityFilter == null || visibilityFilter!(t))
        .take(limit)
        .toList(growable: false);

    if (hits.isEmpty) {
      final names = visibleAll.take(20).map((t) => t.name).join(', ');
      return ToolResult(
        content:
            'No deferred tools matched "$query"'
            '${server != null && server.isNotEmpty ? ' on server "$server"' : ''}.\n'
            'Available deferred tools (${visibleAll.length}): $names'
            '${visibleAll.length > 20 ? ', …' : ''}',
        summary: 'No matching deferred tools for "$query"',
        metadata: {
          'query': query,
          'match_count': 0,
          'total_deferred': visibleAll.length,
        },
      );
    }

    final buf = StringBuffer()
      ..writeln(
        'Matched ${hits.length} deferred tool${hits.length == 1 ? '' : 's'} '
        '(of ${visibleAll.length} total):',
      )
      ..writeln();
    for (final tool in hits) {
      final schemaJson = const JsonEncoder.withIndent('  ')
          .convert(tool.toSchema()['input_schema']);
      final sourceTag = tool is McpTool ? ' [mcp:${tool.serverId}]' : '';
      buf
        ..writeln('### ${tool.name}$sourceTag')
        ..writeln(tool.description)
        ..writeln('Schema:')
        ..writeln(schemaJson)
        ..writeln();
    }
    buf.write(
      'Invoke any tool above with call_tool(name: "<tool_name>", arguments: {...}).',
    );

    return ToolResult(
      content: buf.toString(),
      summary:
          'Found ${hits.length} tool${hits.length == 1 ? '' : 's'}'
          '${query.isEmpty ? '' : ' for "$query"'}',
      metadata: {
        'query': query,
        if (server != null && server.isNotEmpty) 'server': server,
        'match_count': hits.length,
        'total_deferred': visibleAll.length,
        'matches': hits.map((t) => t.name).toList(growable: false),
      },
    );
  }

  List<Tool> _visibleTools() {
    final filter = visibilityFilter;
    if (filter == null) return catalog.all;
    return catalog.all.where(filter).toList(growable: false);
  }

  ToolResult _listSummary(List<Tool> visible) {
    final grouped = <String, List<Tool>>{};
    for (final tool in visible) {
      final group = tool is McpTool ? 'mcp:${tool.serverId}' : 'built-in';
      (grouped[group] ??= <Tool>[]).add(tool);
    }
    final keys = grouped.keys.toList(growable: false)..sort();
    final buf = StringBuffer()
      ..writeln('Available deferred tools (${visible.length}):')
      ..writeln();
    for (final key in keys) {
      final list = grouped[key]!;
      buf.writeln('[$key] (${list.length})');
      for (final tool in list) {
        final brief = _firstSentence(tool.description, maxChars: 96);
        buf.writeln('  ${tool.name}${brief.isEmpty ? '' : ' — $brief'}');
      }
      buf.writeln();
    }
    buf.write(
      'Call tool_search(query: "<keywords>") to inspect full parameter schemas, '
      'then call_tool(name: "<tool_name>", arguments: {...}) to run.',
    );
    return ToolResult(
      content: buf.toString(),
      summary: 'Listed ${visible.length} deferred tools',
      metadata: {
        'match_count': visible.length,
        'total_deferred': visible.length,
      },
    );
  }
}

/// Dispatcher that executes a deferred tool from [DeferredToolCatalog] while
/// preserving full permission-gate inspection of the real target tool.
class CallTool extends Tool {
  final DeferredToolCatalog catalog;

  /// Optional predicate gating execution (e.g. restricting subagents to safe
  /// deferred tools).
  final bool Function(Tool tool)? allowFilter;

  CallTool(this.catalog, {this.allowFilter});

  @override
  String get name => 'call_tool';

  /// Conservative fallback trust; [PermissionGate] resolves the real target
  /// tool via [resolveTarget] so safe targets auto-approve and mutating
  /// targets prompt with the real target tool name.
  @override
  ToolTrust get trust => ToolTrust.command;

  @override
  String get description =>
      'Invoke a deferred built-in or MCP tool by exact name after inspecting '
      'its schema via tool_search.';

  @override
  List<ToolParameter> get parameters => const [
    ToolParameter(
      name: 'name',
      type: 'string',
      description: 'Exact name of the deferred tool to invoke.',
    ),
    ToolParameter(
      name: 'arguments',
      type: 'object',
      description: 'JSON object of arguments matching the target tool schema.',
      required: false,
    ),
  ];

  /// Extracts the target deferred tool name from raw `call_tool` [args].
  static String? targetNameFromArgs(Map<String, dynamic> args) {
    final raw = args['name'];
    if (raw is String && raw.trim().isNotEmpty) return raw.trim();
    return null;
  }

  /// Resolves the concrete target [Tool] for [PermissionGate] and renderers.
  Tool? resolveTarget(Map<String, dynamic> args) {
    final targetName = targetNameFromArgs(args);
    if (targetName == null) return null;
    final tool = catalog.find(targetName);
    if (tool == null) return null;
    if (allowFilter != null && !allowFilter!(tool)) return null;
    return tool;
  }

  @override
  Future<ToolResult> execute(Map<String, dynamic> args) async {
    final targetName = targetNameFromArgs(args);
    if (targetName == null) {
      return ToolResult(
        success: false,
        content: 'Error: call_tool requires a non-empty "name" parameter.',
      );
    }

    final tool = catalog.find(targetName);
    if (tool == null) {
      return ToolResult(
        success: false,
        content:
            'Error: deferred tool "$targetName" not found. '
            'Run tool_search first to list available deferred tools.',
        metadata: {'deferred.target': targetName},
      );
    }
    if (allowFilter != null && !allowFilter!(tool)) {
      return ToolResult(
        success: false,
        content: 'Error: tool "$targetName" is not allowed in this context.',
        metadata: {'deferred.target': targetName},
      );
    }

    final rawTargetArgs = args['arguments'];
    final Map<String, dynamic> targetArgs;
    if (rawTargetArgs == null) {
      targetArgs = const <String, dynamic>{};
    } else if (rawTargetArgs is Map<String, dynamic>) {
      targetArgs = rawTargetArgs;
    } else if (rawTargetArgs is Map) {
      targetArgs = rawTargetArgs.map((k, v) => MapEntry(k.toString(), v));
    } else {
      return ToolResult(
        success: false,
        content: 'Error: "arguments" for "$targetName" must be a JSON object.',
        metadata: {'deferred.target': targetName},
      );
    }

    final result = await tool.execute(targetArgs);
    return ToolResult(
      callId: result.callId,
      success: result.success,
      content: result.content,
      summary: result.summary,
      contentParts: result.contentParts,
      metadata: {
        ...result.metadata,
        'deferred.target': targetName,
        if (tool is McpTool) 'mcp.server': tool.serverId,
        if (tool is McpTool) 'mcp.tool': tool.bareName,
      },
    );
  }
}

String _firstSentence(String text, {int maxChars = 96}) {
  final singleLine = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (singleLine.isEmpty) return '';
  final dotIdx = singleLine.indexOf('. ');
  final candidate = (dotIdx > 0 && dotIdx <= maxChars)
      ? singleLine.substring(0, dotIdx + 1)
      : singleLine;
  if (candidate.length <= maxChars) return candidate;
  return '${candidate.substring(0, maxChars - 1).trimRight()}…';
}
