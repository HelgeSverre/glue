import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/src/agent/agent_core.dart';
import 'package:glue_harness/src/agent/agent_manager.dart';
import 'package:glue_harness/src/agent/prompts.dart';
import 'package:glue_harness/src/agent/tool_registry.dart';
import 'package:glue_harness/src/config/glue_config.dart';
import 'package:glue_harness/src/context/compaction_prompt.dart';
import 'package:glue_harness/src/context/context_budget.dart';
import 'package:glue_harness/src/context/context_manager.dart';
import 'package:glue_harness/src/context/turn_checkpoint.dart';
import 'package:glue_harness/src/core/environment.dart';
import 'package:glue_harness/src/agent/llm_factory.dart';
import 'package:glue_harness/src/observability/debug_controller.dart';
import 'package:glue_harness/src/observability/jsonl_file_sink.dart';
import 'package:glue_harness/src/observability/logging_http_client.dart';
import 'package:glue_harness/src/observability/observability.dart';
import 'package:glue_harness/src/observability/otlp_http_trace_sink.dart';
import 'package:glue_strategies/glue_strategies.dart';
import 'package:glue_harness/src/agent/shell_job_manager.dart';
import 'package:glue_harness/src/skills/skill_runtime.dart';
import 'package:glue_harness/src/skills/skill_tool.dart';
import 'package:glue_harness/src/storage/config_store.dart';
import 'package:glue_harness/src/storage/session_store.dart';
import 'package:glue_harness/src/tools/deferred_tool_catalog.dart';
import 'package:glue_harness/src/tools/subagent_tools.dart';
import 'package:glue_harness/src/tools/web_browser_tool.dart';
import 'package:glue_harness/src/tools/web_fetch_tool.dart';
import 'package:glue_harness/src/tools/web_search_tool.dart';
import 'package:http/http.dart' as http;

class ServiceLocator {
  static Future<AppServices> create({
    String? model,
    String? reasoning,
    bool debug = false,
    bool requireCredentials = true,
    Environment? environment,
  }) async {
    final resolvedEnv = environment ?? Environment.detect();
    final config = GlueConfig.load(
      cliModel: model,
      cliReasoning: reasoning,
      environment: resolvedEnv,
    );
    final ProviderHealth initialHealth;
    if (requireCredentials) {
      config.validate();
      initialHealth = ProviderHealth.ok;
    } else {
      initialHealth = config.validateStructure();
    }

    final skillRuntime = SkillRuntime(
      cwd: resolvedEnv.cwd,
      extraPathsProvider: () => config.skillPaths,
      environment: resolvedEnv,
    );

    final activeModelDef = config
        .catalogData
        .providers[config.activeModel.providerId]
        ?.models[config.activeModel.modelId];

    final lazyToolsMode = config.contextConfig.lazyTools;
    final useDeferredCatalog = lazyToolsMode != LazyToolsMode.never;
    final catalogWindow = activeModelDef?.contextWindow;
    final deferHeavyBuiltins =
        lazyToolsMode == LazyToolsMode.always ||
        (lazyToolsMode == LazyToolsMode.auto &&
            catalogWindow != null &&
            catalogWindow <= ContextConfig.defaultSmallWindowLazyCeiling);

    final enabledMcpServerIds =
        config.mcp.servers
            .where((s) => s.enabled)
            .map((s) => s.id)
            .toList(growable: false)
          ..sort();

    final deferredToolHints = <String>[
      if (deferHeavyBuiltins) ...['web_search', 'web_fetch', 'web_browser'],
      if (useDeferredCatalog)
        for (final id in enabledMcpServerIds) 'mcp:$id',
    ];

    final promptResult = Prompts.buildDetailed(
      cwd: resolvedEnv.cwd,
      homeDir: resolvedEnv.home,
      skills: skillRuntime.list(),
      skillPromptMode: config.contextConfig.skillPromptMode,
      compactSkillThreshold: config.contextConfig.compactSkillThreshold,
      deferredToolHints: deferredToolHints,
    );
    final systemPrompt = promptResult.prompt;

    // Slimmer prompt for subagents: omits `<available_skills>` so spawned
    // read-only subagents don't pay the parent's skill index overhead.
    final subagentSystemPrompt = Prompts.build(
      cwd: resolvedEnv.cwd,
      homeDir: resolvedEnv.home,
      skills: const [],
      deferredToolHints: deferHeavyBuiltins
          ? const ['web_search', 'web_fetch', 'web_browser']
          : const [],
    );

    final debugController = DebugController(
      enabled: debug || config.observability.debug,
    );
    final obs = Observability(debugController: debugController);

    resolvedEnv.ensureDirectories();

    // Placeholder id used only for wiring subsystems (docker browser
    // container naming) at startup. The real session store is created
    // lazily by SessionManager either when resuming an existing session
    // or when the user sends their first message — see BUG-002.
    final startupSessionId =
        '${DateTime.now().millisecondsSinceEpoch}-'
        '${DateTime.now().microsecond.toRadixString(36)}';

    obs.addSink(JsonlFileSink(logsDir: resolvedEnv.logsDir, prefix: 'spans'));
    if (config.observability.otel.isConfigured) {
      obs.addSink(OtlpHttpTraceSink(config: config.observability.otel));
      obs.startAutoFlush(const Duration(seconds: 5));
    }
    if (debugController.enabled) {
      obs.addSink(
        JsonlFileSink(
          logsDir: resolvedEnv.logsDir,
          prefix: 'http',
          include: (span) => span.kind.startsWith('http'),
        ),
      );
    }

    // When debug is on, wrap every outbound HTTP call in a LoggingHttpClient
    // so request/response bodies and timings land in the http trace log. When
    // off, producers use a plain http.Client with zero overhead.
    http.Client mkHttp(String spanKind) => debugController.enabled
        ? LoggingHttpClient(
            inner: http.Client(),
            observability: obs,
            spanKind: spanKind,
            maxBodyBytes: config.observability.maxBodyBytes,
          )
        : http.Client();

    // Rebuild the adapter registry with HTTP client factories routed through
    // observability. GlueConfig.load constructed plain adapters before obs
    // existed; we swap them here now that we can wrap.
    config.adapters = buildProviderAdapters(
      credentialStore: config.credentials,
      httpClientFactory: mkHttp,
      anthropicPromptCacheEnabled: config.anthropicPromptCache,
    );

    final llmFactory = LlmClientFactory(config);
    final llm = initialHealth == ProviderHealth.ok
        ? llmFactory.createFromConfig(systemPrompt: systemPrompt)
        : config.buildUnconfiguredClient();

    final configStore = ConfigStore(resolvedEnv.configPath);

    final runtimeSession = await RuntimeFactory.create(
      runtime: config.effectiveRuntime,
      shellConfig: config.shellConfig,
      dockerConfig: config.dockerConfig,
      cwd: resolvedEnv.cwd,
      runtimeOptions: config.runtimeOptions,
    );
    final executor = runtimeSession.executor;
    final workspace = runtimeSession.workspace;

    SearchRouter? searchRouter;
    SearchRouter getSearchRouter() => searchRouter ??= SearchRouter([
      BraveSearchProvider(
        apiKey: config.webConfig.search.braveApiKey,
        client: mkHttp('search.brave'),
      ),
      TavilySearchProvider(
        apiKey: config.webConfig.search.tavilyApiKey,
        client: mkHttp('search.tavily'),
      ),
      FirecrawlSearchProvider(
        apiKey: config.webConfig.search.firecrawlApiKey,
        baseUrl:
            config.webConfig.search.firecrawlBaseUrl ??
            'https://api.firecrawl.dev',
        client: mkHttp('search.firecrawl'),
      ),
      DuckDuckGoSearchProvider(client: mkHttp('search.duckduckgo')),
    ]);

    BrowserManager? browserManager;
    BrowserManager getBrowserManager() => browserManager ??= BrowserManager(
      provider: switch (config.webConfig.browser.backend) {
        BrowserBackend.local => LocalProvider(config.webConfig.browser),
        BrowserBackend.docker => DockerBrowserProvider(
          image: config.webConfig.browser.dockerImage,
          port: config.webConfig.browser.dockerPort,
          sessionId: startupSessionId,
        ),
        BrowserBackend.steel => SteelProvider(
          apiKey: config.webConfig.browser.steelApiKey,
          client: mkHttp('browser.steel'),
        ),
        BrowserBackend.browserbase => BrowserbaseProvider(
          apiKey: config.webConfig.browser.browserbaseApiKey,
          projectId: config.webConfig.browser.browserbaseProjectId,
          client: mkHttp('browser.browserbase'),
        ),
        BrowserBackend.browserless => BrowserlessProvider(
          apiKey: config.webConfig.browser.browserlessApiKey,
          baseUrl: config.webConfig.browser.browserlessBaseUrl ?? '',
        ),
        BrowserBackend.anchor => AnchorProvider(
          apiKey: config.webConfig.browser.anchorApiKey,
          client: mkHttp('browser.anchor'),
        ),
        BrowserBackend.hyperbrowser => HyperbrowserProvider(
          apiKey: config.webConfig.browser.hyperbrowserApiKey,
          client: mkHttp('browser.hyperbrowser'),
        ),
      },
    );

    final deferredTools = DeferredToolCatalog();
    final webFetchTool = WebFetchTool(
      config.webConfig.fetch,
      pdfConfig: config.webConfig.pdf,
      httpClient: mkHttp('fetch.web'),
    );
    final webSearchTool = WebSearchTool.lazy(getSearchRouter);
    final webBrowserTool = WebBrowserTool.lazy(getBrowserManager);

    final tools = <String, Tool>{
      ...buildCoreTools(workspace: workspace, executor: executor),
      if (!deferHeavyBuiltins) ...{
        'web_fetch': webFetchTool,
        'web_search': webSearchTool,
        'web_browser': webBrowserTool,
      },
      'skill': SkillTool(skillRuntime),
    };

    if (deferHeavyBuiltins) {
      deferredTools.registerAll([webFetchTool, webSearchTool, webBrowserTool]);
    }
    if (useDeferredCatalog &&
        (deferHeavyBuiltins ||
            enabledMcpServerIds.isNotEmpty ||
            lazyToolsMode == LazyToolsMode.always)) {
      tools['tool_search'] = ToolSearchTool(deferredTools);
      tools['call_tool'] = CallTool(deferredTools);
    }

    final checkpointTracker = TurnCheckpointTracker();
    final agent = AgentCore(
      llm: llm,
      tools: tools,
      modelId: config.activeModel.modelId,
      providerId: config.activeModel.providerId,
      obs: obs,
      checkpointTracker: checkpointTracker,
    );

    if (config.localCatalogError != null) {
      agent.addStartupNotice(
        'Failed to parse ${resolvedEnv.modelsYamlPath}: '
        '${config.localCatalogError} (using bundled catalog).',
        kind: 'warning',
      );
    }

    // Boot-time tool-capability preflight. Catalog is already loaded —
    // a single Set lookup, no I/O. When the active model is catalogued
    // and explicitly lacks the `tools` capability, start the agent in
    // chat-only mode and queue a one-shot notice so the user knows.
    // Uncatalogued models fall through to the runtime catch in
    // AgentCore (ToolsNotSupportedException → same end state).

    // Wire durable context-window management onto the agent. Uses cache-safe
    // in-place compaction on the active model by default, with an optional
    // override from `context.compaction_model` and standalone fallback.
    final initialBudget = ContextBudget.resolve(
      modelDef: activeModelDef,
      discoveredContextWindow: llm is ContextWindowAware
          ? (llm as ContextWindowAware).contextWindow
          : null,
      config: config.contextConfig,
    );
    final overrideRefStr = config.contextConfig.compactionModel?.trim();
    ModelRef? overrideCompactionRef;
    if (overrideRefStr != null && overrideRefStr.isNotEmpty) {
      overrideCompactionRef = ModelRef.tryParse(overrideRefStr);
    }
    agent.contextManager = ContextManager.standard(
      budget: initialBudget,
      config: config.contextConfig,
      overrideClientFactory: overrideCompactionRef == null
          ? null
          : () {
              try {
                return LlmClientFactory(
                  config.copyWith(reasoning: const ReasoningConfig()),
                ).createFor(
                  overrideCompactionRef!,
                  systemPrompt: CompactionPrompt.standaloneSystemPrompt,
                );
              } on ConfigError {
                // Fall back to active model if override model is misconfigured.
                return null;
              }
            },
      standaloneClientFactory: () {
        try {
          return LlmClientFactory(
            config.copyWith(reasoning: const ReasoningConfig()),
          ).createFor(
            config.activeModel,
            systemPrompt: CompactionPrompt.standaloneSystemPrompt,
          );
        } on ConfigError {
          return null;
        }
      },
      obs: obs,
      systemPrompt: systemPrompt,
    );

    if (activeModelDef != null &&
        activeModelDef.capabilities.isNotEmpty &&
        !activeModelDef.capabilities.contains('tools')) {
      agent.toolFilter = (_) => false;
      agent.addStartupNotice(
        'Model "${config.activeModel}" does not support tool calling — '
        'starting in chat-only mode for this session. '
        'Use /model to switch to a tool-capable model.',
        kind: 'warning',
      );
    }

    final manager = AgentManager(
      tools: tools,
      configProvider: () => config,
      systemPrompt: systemPrompt,
      subagentSystemPrompt: subagentSystemPrompt,
      deferredTools: deferredTools,
      obs: obs,
    );
    tools['spawn_subagent'] = SpawnSubagentTool(manager);
    tools['spawn_parallel_subagents'] = SpawnParallelSubagentsTool(manager);

    // MCP pool — eager non-blocking connect. When `useDeferredCatalog` is on
    // (default), connected MCP tools populate [deferredTools] instead of
    // mutating `agent.tools` so top-level `tools[]` stays static and prefix
    // caches remain warm. Under `lazy_tools: never`, preserves legacy eager
    // registration directly into `agent.tools`.
    final reservedNames = {
      ...tools.keys,
      ...deferredTools.all.map((t) => t.name),
      'tool_search',
      'call_tool',
    };
    final mcpPool = McpClientPool(
      config: config.mcp,
      credentials: config.credentials,
      reservedToolNames: reservedNames,
    );
    mcpPool.events.listen((event) {
      switch (event) {
        case McpPoolServerConnectedEvent(:final serverId):
          final server = mcpPool.server(serverId);
          if (server == null) return;
          if (useDeferredCatalog) {
            deferredTools.registerAll(server.tools);
            if (server.tools.isNotEmpty) {
              tools.putIfAbsent(
                'tool_search',
                () => ToolSearchTool(deferredTools),
              );
              tools.putIfAbsent('call_tool', () => CallTool(deferredTools));
            }
          } else {
            for (final tool in server.tools) {
              tools[tool.name] = tool;
            }
          }
        case McpPoolServerDisconnectedEvent(:final serverId):
          if (useDeferredCatalog) {
            deferredTools.removeWhere(
              (_, t) => t is McpTool && t.serverId == serverId,
            );
          } else {
            tools.removeWhere((_, t) => t is McpTool && t.serverId == serverId);
          }
        case McpPoolToolListChangedEvent(:final serverId):
          final server = mcpPool.server(serverId);
          if (useDeferredCatalog) {
            deferredTools.removeWhere(
              (_, t) => t is McpTool && t.serverId == serverId,
            );
            if (server != null) {
              deferredTools.registerAll(server.tools);
              if (server.tools.isNotEmpty) {
                tools.putIfAbsent(
                  'tool_search',
                  () => ToolSearchTool(deferredTools),
                );
                tools.putIfAbsent('call_tool', () => CallTool(deferredTools));
              }
            }
          } else {
            tools.removeWhere((_, t) => t is McpTool && t.serverId == serverId);
            if (server != null) {
              for (final tool in server.tools) {
                tools[tool.name] = tool;
              }
            }
          }
        case McpPoolServerErrorEvent():
        case McpPoolServerAuthRequiredEvent():
          // Surface concerns — App listens to the same stream to render
          // system messages. The harness side just keeps the tool registries
          // honest.
          break;
      }
    });
    if (config.mcp.hasAnyServer) {
      mcpPool.connectAll();
    }

    return AppServices(
      environment: resolvedEnv,
      config: config,
      agent: agent,
      manager: manager,
      llmFactory: llmFactory,
      systemPrompt: systemPrompt,
      promptBreakdown: promptResult,
      deferredTools: deferredTools,
      checkpointTracker: checkpointTracker,
      trustedTools: configStore.trustedTools.toSet(),
      executor: executor,
      workspace: workspace,
      runtimeSession: runtimeSession,
      jobManager: ShellJobManager(executor, obs: obs),
      obs: obs,
      debugController: debugController,
      skillRuntime: skillRuntime,
      mcpPool: mcpPool,
    );
  }
}

/// Harness-layer services constructed by [ServiceLocator].
///
/// Surface concerns (terminal, layout, line editor) are not bundled here —
/// the surface (e.g. `App.create`) constructs those itself. Keeping
/// [AppServices] surface-free is what lets `core/` stay below `surface/`
/// in the layered architecture (see `tool/check_layers.dart`).
class AppServices {
  final Environment environment;
  final GlueConfig config;
  final AgentCore agent;
  final AgentManager manager;
  final LlmClientFactory llmFactory;
  final String systemPrompt;
  final PromptBuildResult? promptBreakdown;
  final DeferredToolCatalog? deferredTools;
  final TurnCheckpointTracker? checkpointTracker;
  final Set<String> trustedTools;

  /// Null on startup. SessionManager creates the concrete store lazily —
  /// either on resume, or when the user sends their first message.
  final SessionStore? sessionStore;
  final CommandExecutor executor;

  /// Filesystem handle for file tools. Routes through `dart:io` for
  /// host/Docker (where the host filesystem is authoritative) and
  /// through the runtime's FS API for cloud runtimes.
  final Workspace workspace;

  /// The active runtime session. Surfaces call [RuntimeSession.close]
  /// on session shutdown so cloud sandboxes don't leak; the slash
  /// command + doctor read [RuntimeSession.sandboxId] /
  /// [RuntimeSession.bootstrapSha] for display.
  final RuntimeSession runtimeSession;

  final ShellJobManager jobManager;
  final Observability obs;
  final DebugController debugController;
  final SkillRuntime skillRuntime;

  /// Pool of connected MCP servers. Always present (empty when no
  /// servers are configured). App subscribes to [McpClientPool.events]
  /// for status messages; commands call into it for `/mcp list` etc.
  final McpClientPool mcpPool;

  const AppServices({
    required this.environment,
    required this.config,
    required this.agent,
    required this.manager,
    required this.llmFactory,
    required this.systemPrompt,
    this.promptBreakdown,
    this.deferredTools,
    this.checkpointTracker,
    required this.trustedTools,
    this.sessionStore,
    required this.executor,
    required this.workspace,
    required this.runtimeSession,
    required this.jobManager,
    required this.obs,
    required this.debugController,
    required this.skillRuntime,
    required this.mcpPool,
  });
}
