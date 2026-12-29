import 'dart:async';

import 'package:glue_harness/glue_harness.dart';
import 'package:glue_strategies/glue_strategies.dart';
import 'package:test/test.dart';

class _StubTool extends Tool {
  _StubTool(
    this._name, {
    String? description,
    this._parameters = const [],
    this._trust = ToolTrust.safe,
  }) : _description = description ?? 'Stub tool $_name.';

  final String _name;
  final String _description;
  final List<ToolParameter> _parameters;
  final ToolTrust _trust;

  int executionCount = 0;
  Map<String, dynamic>? lastArgs;

  @override
  String get name => _name;

  @override
  String get description => _description;

  @override
  List<ToolParameter> get parameters => _parameters;

  @override
  ToolTrust get trust => _trust;

  @override
  Future<ToolResult> execute(Map<String, dynamic> args) async {
    executionCount++;
    lastArgs = Map<String, dynamic>.from(args);
    return ToolResult(
      content: 'ran $_name',
      summary: 'Summary for $_name',
      metadata: {'inner.ran': true},
    );
  }
}

class _FakeMcpClient implements McpClient {
  _FakeMcpClient(this._handler);

  final Future<McpToolCallResult> Function(
    String name,
    Map<String, dynamic> args,
  )
  _handler;

  @override
  Future<McpToolCallResult> callTool(
    String name,
    Map<String, dynamic> arguments, {
    Duration? timeout,
  }) => _handler(name, arguments);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

McpTool _mcpTool({
  required String serverId,
  required String bareName,
  required String description,
  Map<String, dynamic> inputSchema = const {
    'type': 'object',
    'properties': {
      'query': {'type': 'string', 'description': 'Search query'},
    },
  },
  Future<McpToolCallResult> Function(String, Map<String, dynamic>)? onCall,
}) {
  final client = _FakeMcpClient(
    onCall ??
        (name, args) async => McpToolCallResult(
          content: [McpTextContent('mcp:$serverId:$name:${args['query']}')],
        ),
  );
  return McpTool(
    client: client,
    serverId: serverId,
    bareName: bareName,
    descriptor: McpToolDescriptor(
      name: bareName,
      description: description,
      inputSchema: inputSchema,
    ),
  );
}

void main() {
  group('KeywordSearch', () {
    test('tokenize splits camelCase, snake_case, kebab-case, and symbols', () {
      expect(KeywordSearch.tokenize(''), isEmpty);
      expect(KeywordSearch.tokenize('createPullRequest'), [
        'create',
        'pull',
        'request',
      ]);
      expect(KeywordSearch.tokenize('list_open_issues'), [
        'list',
        'open',
        'issues',
      ]);
      expect(KeywordSearch.tokenize('code-review/v2:fast.mode'), [
        'code',
        'review',
        'v2',
        'fast',
        'mode',
      ]);
    });

    test('returns empty list for blank query or empty items', () {
      expect(
        KeywordSearch.rank<String>(
          items: const ['alpha', 'beta'],
          query: '   ',
          primaryName: (s) => s,
          fields: (s) => [WeightedField(s)],
        ),
        isEmpty,
      );
      expect(
        KeywordSearch.rank<String>(
          items: const [],
          query: 'alpha',
          primaryName: (s) => s,
          fields: (s) => [WeightedField(s)],
        ),
        isEmpty,
      );
    });

    test('ranks exact match > prefix match > substring match > body match', () {
      final items = [
        (name: 'notes_helper', desc: 'mentions deploy in description'),
        (name: 'auto_deploy_job', desc: 'runs pipeline'),
        (name: 'deploy_preview', desc: 'creates preview'),
        (name: 'deploy', desc: 'ship artifact'),
      ];

      final ranked = KeywordSearch.rank(
        items: items,
        query: 'deploy',
        primaryName: (i) => i.name,
        fields: (i) => [
          WeightedField(i.name, weight: 3.0),
          WeightedField(i.desc, weight: 1.0),
        ],
      );

      expect(ranked.map((i) => i.name).toList(), [
        'deploy',
        'deploy_preview',
        'auto_deploy_job',
        'notes_helper',
      ]);
    });

    test(
      'IDF weights rare discriminating terms above common generic words',
      () {
        final items = [
          (name: 'alpha_tool', desc: 'generic tool helper'),
          (name: 'beta_tool', desc: 'generic tool helper'),
          (name: 'gamma_tool', desc: 'generic tool helper'),
          (name: 'delta_tool', desc: 'generic tool helper'),
          (name: 'zeta_helper', desc: 'manages kubernetes ingress'),
        ];

        final ranked = KeywordSearch.rank(
          items: items,
          query: 'tool kubernetes',
          primaryName: (i) => i.name,
          fields: (i) => [
            WeightedField(i.name, weight: 2.0),
            WeightedField(i.desc, weight: 2.0),
          ],
        );

        expect(ranked.first.name, 'zeta_helper');
      },
    );

    test('multi-token AND bonus promotes items matching every query term', () {
      final items = [
        (name: 'issue_viewer', desc: 'read linear issue'),
        (name: 'linear_sync', desc: 'sync linear projects'),
        (name: 'linear_issue_create', desc: 'create a linear issue'),
      ];

      final ranked = KeywordSearch.rank(
        items: items,
        query: 'linear issue create',
        primaryName: (i) => i.name,
        fields: (i) => [
          WeightedField(i.name, weight: 3.0),
          WeightedField(i.desc, weight: 1.5),
        ],
      );

      expect(ranked.first.name, 'linear_issue_create');
    });

    test('breaks ties deterministically by name and respects limit', () {
      final items = [
        (name: 'charlie', desc: 'shared token'),
        (name: 'alpha', desc: 'shared token'),
        (name: 'bravo', desc: 'shared token'),
      ];

      final ranked = KeywordSearch.rank(
        items: items,
        query: 'shared',
        primaryName: (i) => i.name,
        fields: (i) => [WeightedField(i.desc)],
        limit: 2,
      );

      expect(ranked.map((i) => i.name).toList(), ['alpha', 'bravo']);
    });
  });

  group('DeferredToolCatalog', () {
    test('registers, sorts, finds, removes, and tracks MCP server ids', () {
      final catalog = DeferredToolCatalog();
      expect(catalog.isEmpty, isTrue);
      expect(catalog.isNotEmpty, isFalse);
      expect(catalog.length, 0);
      expect(catalog.estimatedSchemaTokens(), 0);

      final webSearch = _StubTool(
        'web_search',
        description: 'Search the web for current documentation.',
        parameters: const [
          ToolParameter(
            name: 'query',
            type: 'string',
            description: 'Search query string.',
          ),
        ],
      );
      final ghIssues = _mcpTool(
        serverId: 'github',
        bareName: 'list_issues',
        description: 'List GitHub issues in a repository.',
      );
      final linearIssues = _mcpTool(
        serverId: 'linear',
        bareName: 'search_issues',
        description: 'Search Linear issues by query.',
      );

      catalog.registerAll([webSearch, linearIssues, ghIssues]);
      expect(catalog.isNotEmpty, isTrue);
      expect(catalog.length, 3);
      expect(catalog.all.map((t) => t.name).toList(), [
        'github__list_issues',
        'linear__search_issues',
        'web_search',
      ]);
      expect(catalog.find('web_search'), same(webSearch));
      expect(catalog.find('missing'), isNull);
      expect(catalog.mcpServerIds, ['github', 'linear']);

      final estimator = ContextEstimator();
      expect(
        catalog.estimatedSchemaTokens(estimator),
        estimator.estimateToolSchemas(catalog.all),
      );
      expect(catalog.estimatedSchemaTokens(), greaterThan(0));

      catalog.removeWhere((_, t) => t is McpTool && t.serverId == 'github');
      expect(catalog.length, 2);
      expect(catalog.mcpServerIds, ['linear']);
      expect(catalog.find('github__list_issues'), isNull);
    });

    test('search filters by MCP server case-insensitively and ranks hits', () {
      final catalog = DeferredToolCatalog()
        ..registerAll([
          _StubTool('web_fetch', description: 'Fetch a web URL as markdown.'),
          _mcpTool(
            serverId: 'github',
            bareName: 'create_pull_request',
            description: 'Open a new pull request on GitHub.',
          ),
          _mcpTool(
            serverId: 'github',
            bareName: 'list_issues',
            description: 'List open issues in a GitHub repo.',
          ),
          _mcpTool(
            serverId: 'linear',
            bareName: 'list_issues',
            description: 'List open issues in Linear.',
          ),
        ]);

      final serverOnly = catalog.search('', server: 'GITHUB');
      expect(serverOnly.map((t) => t.name).toList(), [
        'github__create_pull_request',
        'github__list_issues',
      ]);

      final filteredQuery = catalog.search('issues', server: 'linear');
      expect(filteredQuery.map((t) => t.name).toList(), [
        'linear__list_issues',
      ]);

      final prHit = catalog.search('pull request');
      expect(prHit.first.name, 'github__create_pull_request');
    });
  });

  group('ToolSearchTool', () {
    test('handles empty catalog cleanly', () async {
      final tool = ToolSearchTool(DeferredToolCatalog());
      expect(tool.name, 'tool_search');
      expect(tool.trust, ToolTrust.safe);

      final result = await tool.execute(const {});
      expect(result.success, isTrue);
      expect(result.content, contains('No deferred tools'));
      expect(result.metadata['match_count'], 0);
      expect(result.metadata['total_deferred'], 0);
    });

    test(
      'omitted query lists tools grouped by built-in and MCP server',
      () async {
        final catalog = DeferredToolCatalog()
          ..registerAll([
            _StubTool(
              'web_search',
              description: 'Search the web. Returns ranked snippets.',
            ),
            _mcpTool(
              serverId: 'linear',
              bareName: 'list_issues',
              description: 'List Linear issues.',
            ),
          ]);

        final tool = ToolSearchTool(catalog);
        final result = await tool.execute(const {});
        expect(result.success, isTrue);
        expect(result.content, contains('[built-in] (1)'));
        expect(result.content, contains('[mcp:linear] (1)'));
        expect(result.content, contains('web_search — Search the web.'));
        expect(result.content, contains('linear__list_issues'));
        expect(result.metadata['match_count'], 2);
        expect(result.metadata['total_deferred'], 2);
      },
    );

    test(
      'search returns full JSON schemas and respects server + limit',
      () async {
        final catalog = DeferredToolCatalog()
          ..registerAll([
            _StubTool(
              'web_fetch',
              description: 'Fetch a URL.',
              parameters: const [
                ToolParameter(
                  name: 'url',
                  type: 'string',
                  description: 'HTTP URL to fetch.',
                ),
              ],
            ),
            _mcpTool(
              serverId: 'github',
              bareName: 'list_issues',
              description: 'List issues on GitHub.',
            ),
            _mcpTool(
              serverId: 'github',
              bareName: 'create_issue',
              description: 'Create a new issue on GitHub.',
            ),
          ]);

        final tool = ToolSearchTool(catalog);
        final result = await tool.execute({
          'query': 'issue',
          'server': 'github',
          'limit': 1,
        });

        expect(result.success, isTrue);
        expect(result.content, contains('[mcp:github]'));
        expect(result.content, contains('Schema:'));
        expect(result.content, contains('call_tool'));
        expect(result.metadata['match_count'], 1);
        expect(result.metadata['server'], 'github');
        expect((result.metadata['matches'] as List).length, 1);
      },
    );

    test('returns helpful fallback when no tools match', () async {
      final catalog = DeferredToolCatalog()
        ..register(_StubTool('web_search', description: 'Search the web.'));
      final tool = ToolSearchTool(catalog);

      final result = await tool.execute({'query': 'zzzz_nonexistent'});
      expect(result.success, isTrue);
      expect(result.content, contains('No deferred tools matched'));
      expect(result.content, contains('web_search'));
      expect(result.metadata['match_count'], 0);
    });

    test(
      'visibilityFilter hides disallowed tools from list and search',
      () async {
        final catalog = DeferredToolCatalog()
          ..registerAll([
            _StubTool(
              'web_search',
              description: 'Search safely.',
              trust: ToolTrust.safe,
            ),
            _StubTool(
              'web_browser',
              description: 'Interactive mutating browser.',
              trust: ToolTrust.command,
            ),
          ]);

        final tool = ToolSearchTool(
          catalog,
          visibilityFilter: (t) => !t.isMutating,
        );

        final listed = await tool.execute(const {});
        expect(listed.content, contains('web_search'));
        expect(listed.content, isNot(contains('web_browser')));
        expect(listed.metadata['total_deferred'], 1);

        final searched = await tool.execute({'query': 'browser'});
        expect(searched.metadata['match_count'], 0);
        expect(searched.content, isNot(contains('web_browser')));
      },
    );
  });

  group('CallTool', () {
    test(
      'executes target tool and forwards result + deferred metadata',
      () async {
        final target = _StubTool(
          'web_search',
          description: 'Search the web.',
          trust: ToolTrust.safe,
        );
        final catalog = DeferredToolCatalog()..register(target);
        final caller = CallTool(catalog);

        expect(caller.name, 'call_tool');
        expect(caller.trust, ToolTrust.command);
        expect(
          CallTool.targetNameFromArgs({'name': ' web_search '}),
          'web_search',
        );
        expect(CallTool.targetNameFromArgs({'name': '   '}), isNull);
        expect(caller.resolveTarget({'name': 'web_search'}), same(target));

        final result = await caller.execute({
          'name': 'web_search',
          'arguments': {'query': 'dart'},
        });

        expect(result.success, isTrue);
        expect(result.content, 'ran web_search');
        expect(result.summary, 'Summary for web_search');
        expect(target.executionCount, 1);
        expect(target.lastArgs, {'query': 'dart'});
        expect(result.metadata['inner.ran'], isTrue);
        expect(result.metadata['deferred.target'], 'web_search');
      },
    );

    test(
      'defaults omitted arguments to empty map and rejects non-map args',
      () async {
        final target = _StubTool('ping', trust: ToolTrust.safe);
        final catalog = DeferredToolCatalog()..register(target);
        final caller = CallTool(catalog);

        final ok = await caller.execute({'name': 'ping'});
        expect(ok.success, isTrue);
        expect(target.lastArgs, isEmpty);

        final bad = await caller.execute({'name': 'ping', 'arguments': 'nope'});
        expect(bad.success, isFalse);
        expect(bad.content, contains('must be a JSON object'));
      },
    );

    test('returns clear error for missing or unknown deferred tool', () async {
      final caller = CallTool(DeferredToolCatalog());

      final missing = await caller.execute(const {});
      expect(missing.success, isFalse);
      expect(missing.content, contains('non-empty "name"'));

      final unknown = await caller.execute({'name': 'does_not_exist'});
      expect(unknown.success, isFalse);
      expect(unknown.content, contains('not found'));
      expect(unknown.content, contains('tool_search'));
      expect(unknown.metadata['deferred.target'], 'does_not_exist');
    });

    test(
      'allowFilter blocks execution and hides target from resolveTarget',
      () async {
        final mutating = _StubTool('danger_write', trust: ToolTrust.command);
        final catalog = DeferredToolCatalog()..register(mutating);
        final caller = CallTool(catalog, allowFilter: (t) => !t.isMutating);

        expect(caller.resolveTarget({'name': 'danger_write'}), isNull);
        final res = await caller.execute({
          'name': 'danger_write',
          'arguments': {'x': 1},
        });
        expect(res.success, isFalse);
        expect(res.content, contains('not allowed'));
        expect(res.metadata['deferred.target'], 'danger_write');
        expect(mutating.executionCount, 0);
      },
    );

    test('forwards MCP metadata when executing a deferred McpTool', () async {
      final mcp = _mcpTool(
        serverId: 'linear',
        bareName: 'list_issues',
        description: 'List issues from Linear.',
      );
      final catalog = DeferredToolCatalog()..register(mcp);
      final caller = CallTool(catalog);

      final res = await caller.execute({
        'name': 'linear__list_issues',
        'arguments': {'query': 'bug'},
      });

      expect(res.success, isTrue);
      expect(res.content, 'mcp:linear:list_issues:bug');
      expect(res.metadata['deferred.target'], 'linear__list_issues');
      expect(res.metadata['mcp.server'], 'linear');
      expect(res.metadata['mcp.server_id'], 'linear');
      expect(res.metadata['mcp.tool'], 'list_issues');
    });
  });
}
