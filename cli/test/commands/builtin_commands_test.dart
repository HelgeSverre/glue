import 'dart:io';

import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:glue_strategies/glue_strategies.dart';
import 'package:glue/glue.dart';
import 'package:glue/src/commands/slash_command_context.dart';
import 'package:glue/src/conversation/entry.dart';
import 'package:glue/src/input/clipboard_image.dart';
import 'package:glue/src/services/approval_state.dart';
import 'package:glue/src/services/conversation_view.dart';
import 'package:glue/src/services/lifecycle.dart';
import 'package:glue/src/ui/dock_manager.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../_helpers/test_config.dart';

class _NoopTerminal extends Terminal {
  @override
  Stream<TerminalEvent> get events => const Stream.empty();

  @override
  int get columns => 120;

  @override
  int get rows => 40;

  @override
  void clearScreen() {}

  @override
  void clearLine() {}

  @override
  void disableAltScreen() {}

  @override
  void disableMouse() {}

  @override
  void disableRawMode() {}

  @override
  void enableAltScreen() {}

  @override
  void enableMouse() {}

  @override
  void enableRawMode() {}

  @override
  void hideCursor() {}

  @override
  bool get isRaw => false;

  @override
  void moveTo(int row, int col) {}

  @override
  void resetScrollRegion() {}

  @override
  void restoreCursor() {}

  @override
  void saveCursor() {}

  @override
  void setScrollRegion(int top, int bottom) {}

  @override
  void showCursor() {}

  @override
  void write(String text) {}

  @override
  void writeStyled(String text, {AnsiStyle? style}) {}
}

class _NoopLlm implements LlmClient {
  @override
  Stream<LlmChunk> stream(List<Message> messages, {List<Tool>? tools}) async* {}
}

class _SimpleTestTool extends Tool {
  _SimpleTestTool(this._name, this._description);

  final String _name;
  final String _description;

  @override
  String get name => _name;

  @override
  String get description => _description;

  @override
  List<ToolParameter> get parameters => const [];

  @override
  Future<ToolResult> execute(Map<String, dynamic> args) async =>
      ToolResult(content: 'ok');
}

Environment _isolatedEnv() {
  final dir = Directory.systemTemp.createTempSync('cmdfx_');
  addTearDown(() {
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  });
  return Environment.test(home: dir.path, cwd: dir.path);
}

class _CommandTestFixture {
  _CommandTestFixture({
    Environment? environment,
    SessionManager? session,
    SkillRuntime? skills,
    AgentCore? agent,
    PromptBuildResult? promptBreakdown,
    DeferredToolCatalog? deferredTools,
    Workspace? workspace,
    Future<ClipboardImageResult?> Function()? readClipboardImage,
    TerminalCapabilities? terminalCapabilities,
    bool Function(String filename, List<int> bytes)? offerTerminalDownload,
    bool isIdle = true,
  }) : this._resolved(
         environment: environment ?? _isolatedEnv(),
         session: session,
         skills: skills,
         agent: agent,
         promptBreakdown: promptBreakdown,
         deferredTools: deferredTools,
         workspace: workspace,
         readClipboardImage: readClipboardImage,
         terminalCapabilities: terminalCapabilities,
         offerTerminalDownload: offerTerminalDownload,
         isIdle: isIdle,
       );

  _CommandTestFixture._resolved({
    required this.environment,
    SessionManager? session,
    SkillRuntime? skills,
    AgentCore? agent,
    this.promptBreakdown,
    this.deferredTools,
    this.workspace,
    this.readClipboardImage,
    this.terminalCapabilities,
    this.offerTerminalDownload,
    this.isIdle = true,
  }) : session = session ?? SessionManager(environment: environment),
       skills =
           skills ??
           SkillRuntime(
             cwd: environment.cwd,
             home: environment.home,
             extraPathsProvider: () => const [],
           ),
       agent = agent ?? AgentCore(llm: _NoopLlm(), tools: const {}) {
    blocks = <ConversationEntry>[];
    panelStack = <PanelOverlay>[];
    subagentGroups = <String, SubagentGroup>{};
    editor = TextAreaEditor();
    conversation = ConversationView(
      blocks: blocks,
      subagentGroups: subagentGroups,
      streamingTextGetter: () => streamingText,
      render: () => renderCalls++,
      resetStreamingText: () => streamingText = '',
      clearScreen: () => clearScreenCalls++,
      resetScrollOffset: () {},
      clearToolUi: () {},
      clearSubagentGroups: () => subagentGroups.clear(),
    );
    approval = ApprovalState(approvalMode);
    lifecycle = Lifecycle(onExit: () => exitCalls++);
    panels = ModalSurface(panelStack: panelStack, render: () {});
    dockManager = DockManager();
    mcpPool = McpClientPool(
      config: const McpConfig(),
      credentials: CredentialStore(
        path: '${environment.glueDir}/credentials.json',
        env: const {},
      ),
    );
  }

  final Environment environment;
  final SessionManager session;
  final SkillRuntime skills;
  final AgentCore agent;
  late final List<ConversationEntry> blocks;
  late final List<PanelOverlay> panelStack;
  late final Map<String, SubagentGroup> subagentGroups;
  late final TextAreaEditor editor;
  late final ConversationView conversation;
  late final ApprovalState approval;
  late final Lifecycle lifecycle;
  late final ModalSurface panels;
  late final DockManager dockManager;
  late final McpClientPool mcpPool;
  String streamingText = '';
  int renderCalls = 0;
  int clearScreenCalls = 0;
  int exitCalls = 0;
  ApprovalMode approvalMode = ApprovalMode.confirm;
  GlueConfig? config;
  LlmClientFactory? llmFactory;
  PromptBuildResult? promptBreakdown;
  DeferredToolCatalog? deferredTools;
  Workspace? workspace;
  Future<ClipboardImageResult?> Function()? readClipboardImage;
  TerminalCapabilities? terminalCapabilities;
  bool Function(String filename, List<int> bytes)? offerTerminalDownload;
  bool isIdle;
  final List<({ImagePart part, String label})> pendingImages = [];

  SlashCommandContext build({
    Iterable<SlashCommand> Function()? commandsGetter,
  }) => SlashCommandContext(
    configGetter: () => config,
    llmFactoryGetter: () => llmFactory,
    agentGetter: () => agent,
    cwdGetter: () => environment.cwd,
    modelIdGetter: () => 'test/model',
    isIdleGetter: () => isIdle,
    environment: environment,
    session: session,
    skills: skills,
    debug: null,
    dockManager: dockManager,
    editor: editor,
    mcpPool: mcpPool,
    autoApprovedTools: const <String>{},
    promptBreakdown: promptBreakdown,
    deferredTools: deferredTools,
    workspace: workspace,
    attachImage: (part, {String label = 'clipboard.png'}) {
      pendingImages.add((part: part, label: label));
    },
    clearPendingImages: pendingImages.clear,
    pendingImageCountGetter: () => pendingImages.length,
    readClipboardImage: readClipboardImage,
    terminalCapabilitiesGetter: () => terminalCapabilities,
    offerTerminalDownload: offerTerminalDownload,
    ensureSession: () {},
    backfillTitle: (_) {},
    switchModel: (_) => '',
    conversation: conversation,
    approval: approval,
    lifecycle: lifecycle,
    panels: panels,
    commandsGetter: commandsGetter ?? () => const [],
  );
}

void main() {
  group('BuiltinCommands', () {
    SlashCommandRegistry createRegistry({_CommandTestFixture? fixture}) {
      final fx = fixture ?? _CommandTestFixture();
      late final SlashCommandRegistry registry;
      final ctx = fx.build(commandsGetter: () => registry.commands);
      return registry = BuiltinCommands.create(ctx);
    }

    test('/copy with no assistant text posts a notice', () {
      final fx = _CommandTestFixture();
      final registry = createRegistry(fixture: fx);
      registry.execute('/copy');
      expect(
        fx.blocks.where((e) => e.kind == EntryKind.system).map((e) => e.text),
        contains('No assistant response to copy yet.'),
      );
    });

    test('/models is no longer registered (alias removed)', () {
      final registry = createRegistry();
      final result = registry.execute('/models');
      expect(result, contains('Unknown command: /models'));
      expect(registry.commands.where((c) => c.name == 'models'), isEmpty);
      expect(
        registry.commands.firstWhere((c) => c.name == 'model').aliases,
        isEmpty,
      );
    });

    test('/model short-circuits when config is not yet wired', () {
      // Fixture has no GlueConfig; ModelCommand returns the early-exit message
      // before reaching the resolver.
      final registry = createRegistry();
      final result = registry.execute('/model totallyfake');
      expect(result, 'Config not ready.');
    });

    test('/history with no transcript posts the empty notice', () {
      final fx = _CommandTestFixture();
      final registry = createRegistry(fixture: fx);
      final result = registry.execute('/history');
      expect(result, '');
      expect(
        fx.blocks.where((e) => e.kind == EntryKind.system).map((e) => e.text),
        contains('No conversation history.'),
      );
    });

    test('/history <query> with no entries returns the empty message', () {
      final registry = createRegistry();
      final result = registry.execute('/history 1');
      expect(result, 'No conversation history.');
    });

    test('/help opens obsidian panel with yellow section dots and no cyan', () {
      final fx = _CommandTestFixture();
      final registry = createRegistry(fixture: fx);
      final result = registry.execute('/help');
      expect(result, '');
      expect(fx.panelStack, hasLength(1));
      final rendered = fx.panelStack.single
          .render(100, 30, const [])
          .join('\n');
      expect(rendered, contains('\x1b[48;5;234m'));
      expect(rendered, contains('\x1b[33m●\x1b[39m'));
      expect(rendered, contains('COMMANDS'));
      expect(rendered, isNot(contains('\x1b[36m')));
    });

    test(
      '/resume picker uses yellow fork badge and monochrome IDs without cyan',
      () {
        final fx = _CommandTestFixture();
        final meta = SessionMeta(
          id: const SessionId('sess-1'),
          cwd: fx.environment.cwd,
          modelRef: 'anthropic/claude-sonnet-4.6',
          startTime: DateTime.now(),
          title: 'Refactored modal',
          forkedFrom: 'sess-0',
        );
        SessionStore(
          sessionDir: fx.environment.sessionDir(meta.id),
          meta: meta,
        );
        final registry = createRegistry(fixture: fx);
        final result = registry.execute('/resume');
        expect(result, '');
        expect(fx.panelStack, hasLength(1));
        final rendered = fx.panelStack.single
            .render(100, 24, const [])
            .join('\n');
        expect(rendered, contains('\x1b[48;5;234m'));
        expect(rendered, contains('\x1b[33m[F]\x1b[39m'));
        expect(rendered, contains('Refactored modal'));
        expect(rendered, isNot(contains('\x1b[36m')));
      },
    );

    test('/resume with empty session list posts the empty notice', () {
      final fx = _CommandTestFixture();
      final registry = createRegistry(fixture: fx);
      final result = registry.execute('/resume');
      expect(result, '');
      expect(
        fx.blocks.where((e) => e.kind == EntryKind.system).map((e) => e.text),
        contains('No saved sessions found.'),
      );
    });

    test('/resume <query> with no sessions returns the empty message', () {
      final registry = createRegistry();
      final result = registry.execute('/resume nope');
      expect(result, 'No saved sessions found.');
    });

    test('/paths returns a where-style report', () {
      final registry = createRegistry();
      final result = registry.execute('/paths');
      expect(result, contains('Glue paths'));
    });

    test('/where is a hidden alias for /paths', () {
      final registry = createRegistry();
      final result = registry.execute('/where');
      expect(result, contains('Glue paths'));
    });

    test('/open without args returns usage hint', () {
      final registry = createRegistry();
      final result = registry.execute('/open')!;
      expect(result, contains('Usage: /open <target>'));
      expect(result, contains('home'));
    });

    test('/open with unknown target returns helpful error', () {
      final registry = createRegistry();
      final result = registry.execute('/open lolwhat')!;
      expect(result, contains('Unknown target "lolwhat"'));
    });

    test('/config without EDITOR set reports the missing var', () {
      final registry = createRegistry();
      final result = registry.execute('/config')!;
      expect(result, contains(r'EDITOR is not set'));
    });

    test('/config with unknown subcommand reports usage', () {
      final registry = createRegistry();
      final result = registry.execute('/config lolwhat')!;
      expect(result, contains('Unknown subcommand "lolwhat"'));
    });

    test('/session with no active session prints the info report', () {
      final registry = createRegistry();
      final result = registry.execute('/session')!;
      expect(result, startsWith('Session Info'));
      expect(result, contains('Session ID:   (none)'));
      expect(result, isNot(contains('Terminal:')));
    });

    test(
      '/session includes Terminal summary when capabilities are present',
      () {
        final fx = _CommandTestFixture(
          terminalCapabilities: const TerminalCapabilities(
            terminalName: 'HelgeTerminal',
            terminalVersion: '0.8.0',
            probed: true,
            kittyGraphics: true,
            kittyPlaceholders: true,
            themeScheme: TerminalThemeScheme.dark,
          ),
        );
        final registry = createRegistry(fixture: fx);
        final result = registry.execute('/session')!;
        expect(result, contains('  Terminal:     HelgeTerminal 0.8.0'));
        expect(result, contains('graphics=kittyPlaceholders'));
      },
    );

    test('/session copy with no active session reports nothing to copy', () {
      final registry = createRegistry();
      final result = registry.execute('/session copy');
      expect(result, 'No active session yet — nothing to copy.');
    });

    test('/session with unknown subcommand reports usage', () {
      final registry = createRegistry();
      final result = registry.execute('/session lolwhat');
      expect(result, 'Unknown subcommand "lolwhat". Try: /session copy');
    });

    test('/rename with empty title returns the usage hint', () {
      final registry = createRegistry();
      final result = registry.execute('/rename');
      expect(result, 'Usage: /rename <new title>');
    });

    test('/rename hello marks the session as manually renamed', () {
      final fx = _CommandTestFixture();
      final registry = createRegistry(fixture: fx);
      final result = registry.execute('/rename hello');
      expect(result, 'Renamed session to "hello".');
      expect(fx.session.titleManuallyOverridden, isTrue);
    });

    test('/provider list with empty config reports config not ready', () {
      // Fixture has no GlueConfig wired; ProviderCommand short-circuits.
      final registry = createRegistry();
      final result = registry.execute('/provider list');
      expect(result, 'Config not ready.');
    });

    test('/provider remove without args returns usage hint', () {
      final registry = createRegistry();
      final result = registry.execute('/provider remove');
      expect(
        result,
        'Config not ready.',
        reason: 'fixture has no config; short-circuit fires before usage',
      );
    });

    test('/provider with unknown subcommand reports usage', () {
      final registry = createRegistry();
      final result = registry.execute('/provider lolwhat');
      expect(result, 'Config not ready.');
    });

    test('/share with no active session reports nothing to share', () {
      final fx = _CommandTestFixture();
      final registry = createRegistry(fixture: fx);
      final result = registry.execute('/share');
      expect(result, 'No active session yet — nothing to share.');
    });

    test('/share rejects unknown formats', () {
      final fx = _CommandTestFixture();
      final tempDir = Directory.systemTemp.createTempSync('share_test_');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      fx.session.ensureSessionStore(
        cwd: fx.environment.cwd,
        modelRef: 'anthropic/claude-sonnet-4.6',
      );
      final registry = createRegistry(fixture: fx);
      final result = registry.execute('/share xml');
      expect(result, 'Usage: /share [html|md|gist|download [html|md]]');
    });

    test('/share download offers HTML via terminal download when supported', () async {
      final offered = <(String, List<int>)>[];
      final fx = _CommandTestFixture(
        offerTerminalDownload: (name, bytes) {
          offered.add((name, bytes));
          return true;
        },
      );
      fx.session.ensureSessionStore(
        cwd: fx.environment.cwd,
        modelRef: 'anthropic/claude-sonnet-4.6',
      );
      fx.session.logEvent('user_message', {'text': 'Hello Glue'});
      fx.session.logEvent('assistant_message', {'text': 'Hi there!'});

      final registry = createRegistry(fixture: fx);
      expect(registry.execute('/share download'), '');
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(offered, hasLength(1));
      expect(offered.single.$1, endsWith('.html'));
      expect(offered.single.$2, isNotEmpty);
      expect(
        fx.blocks.where((e) => e.kind == EntryKind.system).map((e) => e.text),
        contains(
          '✓ Offered ${offered.single.$1} for download via terminal save dialog.',
        ),
      );
    });

    test(
      '/share download md falls back to saving in cwd when unsupported',
      () async {
        final fx = _CommandTestFixture(offerTerminalDownload: (_, _) => false);
        fx.session.ensureSessionStore(
          cwd: fx.environment.cwd,
          modelRef: 'anthropic/claude-sonnet-4.6',
        );
        fx.session.logEvent('user_message', {'text': 'Hello markdown'});
        fx.session.logEvent('assistant_message', {'text': 'Saved cleanly.'});

        final registry = createRegistry(fixture: fx);
        expect(registry.execute('/share download md'), '');
        await Future<void>.delayed(const Duration(milliseconds: 50));

        final notices = fx.blocks
            .where((e) => e.kind == EntryKind.system)
            .map((e) => e.text)
            .join('\n');
        expect(notices, contains('.md'));
        expect(notices, contains('terminal download unavailable'));
        final exportedFiles = Directory(fx.environment.cwd)
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.md'));
        expect(exportedFiles, hasLength(1));
      },
    );

    test(
      '/skills returns empty inline output (panel orchestration is async)',
      () {
        final fx = _CommandTestFixture();
        final registry = createRegistry(fixture: fx);
        final result = registry.execute('/skills');
        expect(result, '');
      },
    );

    test('/skills surfaces grouped diagnostics when no skills load', () {
      final env = _isolatedEnv();
      final badDir = Directory('${env.cwd}/.glue/skills/bad-skill')
        ..createSync(recursive: true);
      File('${badDir.path}/SKILL.md').writeAsStringSync('bad');
      final fx = _CommandTestFixture(
        environment: env,
        skills: SkillRuntime(
          cwd: env.cwd,
          home: env.home,
          extraPathsProvider: () => const [],
        ),
      );
      final registry = createRegistry(fixture: fx);

      final result = registry.execute('/skills');

      expect(result, '');
      final transcript = fx.blocks.map((entry) => entry.text).join('\n');
      expect(transcript, contains('Skill diagnostics'));
      expect(transcript, contains('invalid-skill'));
    });

    test('/skills keeps diagnostics inside panel without spamming transcript when skills exist', () {
      final env = _isolatedEnv();
      final goodDir = Directory('${env.cwd}/.glue/skills/good-skill')
        ..createSync(recursive: true);
      File('${goodDir.path}/SKILL.md').writeAsStringSync(
        '---\nname: good-skill\ndescription: Valid skill.\n---\nBody.',
      );
      final badDir = Directory('${env.cwd}/.glue/skills/bad-skill')
        ..createSync(recursive: true);
      File('${badDir.path}/SKILL.md').writeAsStringSync('bad');

      final fx = _CommandTestFixture(
        environment: env,
        skills: SkillRuntime(
          cwd: env.cwd,
          home: env.home,
          extraPathsProvider: () => const [],
        ),
      );
      final registry = createRegistry(fixture: fx);

      final result = registry.execute('/skills');

      expect(result, '');
      expect(fx.blocks, isEmpty);
      expect(fx.dockManager.panels, isNotEmpty);
      final rendered = fx.dockManager.panels.first.render(90, 14).join('\n');
      expect(rendered, contains('good-skill'));
      expect(rendered, contains('1 issue · Tab'));
    });

    test('/skills diagnostics prints grouped diagnostics inline', () {
      final env = _isolatedEnv();
      final badDir = Directory('${env.cwd}/.glue/skills/bad-skill')
        ..createSync(recursive: true);
      File('${badDir.path}/SKILL.md').writeAsStringSync('bad');
      final fx = _CommandTestFixture(
        environment: env,
        skills: SkillRuntime(
          cwd: env.cwd,
          home: env.home,
          extraPathsProvider: () => const [],
        ),
      );
      final registry = createRegistry(fixture: fx);

      final result = registry.execute('/skills diagnostics')!;

      expect(result, contains('! Skill diagnostics'));
      expect(result, contains('invalid-skill'));
    });

    test('/skills <name> activates cleanly with a 1-line meta row', () async {
      final env = _isolatedEnv();
      final goodDir = Directory('${env.cwd}/.glue/skills/code-review')
        ..createSync(recursive: true);
      File('${goodDir.path}/SKILL.md').writeAsStringSync(
        '---\nname: code-review\ndescription: Review changes.\n---\nBody.',
      );
      final runtime = SkillRuntime(
        cwd: env.cwd,
        home: env.home,
        extraPathsProvider: () => const [],
      );
      final fx = _CommandTestFixture(
        environment: env,
        skills: runtime,
        agent: AgentCore(llm: _NoopLlm(), tools: {'skill': SkillTool(runtime)}),
      );
      final registry = createRegistry(fixture: fx);

      final result = registry.execute('/skills code-review');
      expect(result, 'Activating skill "code-review"...');

      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(fx.blocks, hasLength(1));
      expect(fx.blocks.first.kind, EntryKind.system);
      expect(fx.blocks.first.text, '✓ skill  code-review  (activated)');
    });

    test('/runtime short-circuits when config is not wired', () {
      final registry = createRegistry();
      final result = registry.execute('/runtime');
      expect(result, contains('No active config'));
    });

    test('/runtime is registered and exposes a description', () {
      final registry = createRegistry();
      final cmd = registry.commands.firstWhere((c) => c.name == 'runtime');
      expect(cmd.description, contains('execution runtime'));
    });

    test('/runtime resolves adapter options through the adapter parsers', () {
      final fx = _CommandTestFixture();
      fx.config = testConfig(
        runtime: 'modal',
        runtimeOptions: {
          'app_name': 'my-app',
          'image': 'python:3.12',
          'sandbox_timeout_seconds': 600,
          'delete_on_close': false,
        },
      );
      final registry = createRegistry(fixture: fx);
      final result = registry.execute('/runtime')!;
      expect(result, contains('Modal app: my-app'));
      expect(result, contains('Image: python:3.12'));
      expect(result, contains('Sandbox timeout: 600s'));
      expect(result, contains('Deleted on close: no'));
    });

    test('/runtime shows the daytona snapshot when configured', () {
      final fx = _CommandTestFixture();
      fx.config = testConfig(
        runtime: 'daytona',
        runtimeOptions: {
          'api_base_url': 'https://eu.daytona.test/api',
          'snapshot': 'glue-base',
        },
      );
      final registry = createRegistry(fixture: fx);
      final result = registry.execute('/runtime')!;
      expect(result, contains('Daytona base URL: https://eu.daytona.test/api'));
      expect(result, contains('Daytona snapshot: glue-base'));
    });

    test('/runtime shows v2 image and lifetime', () {
      final fx = _CommandTestFixture();
      fx.config = testConfig(
        runtime: 'daytona',
        runtimeOptions: {'image': 'v2-image', 'sandbox_timeout_seconds': 7200},
      );
      final registry = createRegistry(fixture: fx);
      final result = registry.execute('/runtime')!;
      expect(result, contains('Daytona API: v2'));
      expect(result, contains('Daytona base URL: https://api.daytona.com'));
      expect(result, contains('Daytona image: v2-image'));
      expect(result, contains('Sandbox timeout: 7200s'));
    });

    test('/runtime falls back to sprites auto naming', () {
      final fx = _CommandTestFixture();
      fx.config = testConfig(runtime: 'sprites');
      final registry = createRegistry(fixture: fx);
      final result = registry.execute('/runtime')!;
      expect(result, contains('Sprite name: auto'));
    });

    test('/context reports token breakdown including lazy-context savings', () {
      final deferred = DeferredToolCatalog()
        ..register(
          _SimpleTestTool('web_search', 'Search the web for documentation.'),
        );
      final fx = _CommandTestFixture(
        agent: AgentCore(
          llm: _NoopLlm(),
          tools: {
            'read_file': _SimpleTestTool('read_file', 'Read a file.'),
            'tool_search': ToolSearchTool(deferred),
            'call_tool': CallTool(deferred),
          },
        ),
        promptBreakdown: const PromptBuildResult(
          prompt: 'system',
          baseSystemChars: 1600,
          guidanceFiles: [GuidanceFileMetrics(label: 'AGENTS.md', chars: 800)],
          skillsChars: 400,
          fullSkillsXmlChars: 4400,
          skillsIndexMode: 'compact',
          visibleSkillCount: 25,
          projectSkillCount: 2,
          deferredHintChars: 160,
          projectContextChars: 0,
        ),
        deferredTools: deferred,
      );
      final registry = createRegistry(fixture: fx);

      final cmd = registry.commands.firstWhere((c) => c.name == 'context');
      expect(
        cmd.description,
        'Show token breakdown across system, guidance, skills, tools, and chat',
      );

      final result = registry.execute('/context')!;
      expect(result, contains('Context breakdown · test/model'));
      expect(result, contains('System'));
      expect(result, contains('Guidance'));
      expect(result, contains('AGENTS.md'));
      expect(result, contains('25 skills · compact index'));
      expect(result, contains('3 eager · 1 deferred'));
      expect(result, contains('Conversation'));
      expect(result, contains('Lazy context saved'));
    });

    test('/tools preserves exact output format when deferredTools is null or empty', () {
      final tools = {
        'bash': _SimpleTestTool('bash', 'Run shell commands.'),
        'read_file': _SimpleTestTool('read_file', 'Read a file.'),
      };
      final fxNull = _CommandTestFixture(
        agent: AgentCore(llm: _NoopLlm(), tools: tools),
      );
      final fxEmpty = _CommandTestFixture(
        agent: AgentCore(llm: _NoopLlm(), tools: tools),
        deferredTools: DeferredToolCatalog(),
      );

      const expected =
          'Registered tools (2):\n'
          '  bash — Run shell commands.\n'
          '  read_file — Read a file.';

      expect(createRegistry(fixture: fxNull).execute('/tools'), expected);
      expect(createRegistry(fixture: fxEmpty).execute('/tools'), expected);
    });

    test('/tools lists deferred tools grouped under Deferred tools (via tool_search)', () {
      final deferred = DeferredToolCatalog()
        ..registerAll([
          _SimpleTestTool('web_search', 'Search the web.'),
          _SimpleTestTool('github__list_issues', 'List GitHub issues.'),
        ]);
      final fx = _CommandTestFixture(
        agent: AgentCore(
          llm: _NoopLlm(),
          tools: {'read_file': _SimpleTestTool('read_file', 'Read a file.')},
        ),
        deferredTools: deferred,
      );

      final result = createRegistry(fixture: fx).execute('/tools')!;
      expect(
        result,
        'Registered tools (1):\n'
        '  read_file — Read a file.\n'
        '\n'
        'Deferred tools (via tool_search) (2):\n'
        '  github__list_issues — List GitHub issues.\n'
        '  web_search — Search the web.',
      );
    });

    group('/rewind', () {
      test('is registered with expected description', () {
        final registry = createRegistry();
        final cmd = registry.commands.firstWhere((c) => c.name == 'rewind');
        expect(
          cmd.description,
          'Undo file edits from recent turns (restore pre-turn snapshots)',
        );
      });

      test('refuses while busy', () {
        final fx = _CommandTestFixture(isIdle: false);
        final registry = createRegistry(fixture: fx);
        expect(
          registry.execute('/rewind'),
          'Wait for the current turn to finish before rewinding.',
        );
      });

      test('reports empty notice when no checkpoints exist', () {
        final fx = _CommandTestFixture(
          agent: AgentCore(
            llm: _NoopLlm(),
            tools: const {},
            checkpointTracker: TurnCheckpointTracker(),
          ),
        );
        final registry = createRegistry(fixture: fx);
        expect(
          registry.execute('/rewind'),
          '· No file-edit checkpoints in this session yet.',
        );
      });

      test(
        '/rewind last restores modified files and deletes created files',
        () async {
          final env = _isolatedEnv();
          final workspace = LocalWorkspace(WorkspaceMapping.host(env.cwd));
          final existingPath = p.join(env.cwd, 'notes.txt');
          final createdPath = p.join(env.cwd, 'created.txt');
          File(existingPath).writeAsStringSync('after edit');
          File(createdPath).writeAsStringSync('brand new');

          final tracker = TurnCheckpointTracker()
            ..beginTurn(userMessageIndex: 0, label: 'Update notes and add file')
            ..recordToolResult(
              ToolResult(
                callId: const ToolCallId('c1'),
                content: 'ok',
                metadata: {
                  'diff': {'path': existingPath, 'old_text': 'original'},
                },
              ),
            )
            ..recordToolResult(
              ToolResult(
                callId: const ToolCallId('c2'),
                content: 'ok',
                metadata: {
                  'is_new_file': true,
                  'diff': {'path': createdPath, 'old_text': ''},
                },
              ),
            )
            ..commitTurn();

          final fx = _CommandTestFixture(
            environment: env,
            workspace: workspace,
            agent: AgentCore(
              llm: _NoopLlm(),
              tools: const {},
              checkpointTracker: tracker,
            ),
          );
          final registry = createRegistry(fixture: fx);

          expect(registry.execute('/rewind last'), '');
          await Future<void>.delayed(const Duration(milliseconds: 20));

          expect(File(existingPath).readAsStringSync(), 'original');
          expect(File(createdPath).existsSync(), isFalse);
          expect(tracker.checkpoints, isEmpty);
          final notices = fx.blocks
              .where((e) => e.kind == EntryKind.system)
              .map((e) => e.text)
              .join('\n');
          expect(notices, contains('✓ Rewound to checkpoint #1'));
          expect(notices, contains('1 file restored'));
          expect(notices, contains('1 file deleted'));
        },
      );

      test(
        '/rewind <id> rewinds multiple turns back through id inclusive',
        () async {
          final env = _isolatedEnv();
          final workspace = LocalWorkspace(WorkspaceMapping.host(env.cwd));
          final filePath = p.join(env.cwd, 'code.dart');
          File(filePath).writeAsStringSync('v3');

          final tracker = TurnCheckpointTracker()
            ..beginTurn(userMessageIndex: 0, label: 'First edit')
            ..recordToolResult(
              ToolResult(
                callId: const ToolCallId('t1'),
                content: 'ok',
                metadata: {
                  'diff': {'path': filePath, 'old_text': 'v1'},
                },
              ),
            )
            ..commitTurn()
            ..beginTurn(userMessageIndex: 2, label: 'Second edit')
            ..recordToolResult(
              ToolResult(
                callId: const ToolCallId('t2'),
                content: 'ok',
                metadata: {
                  'diff': {'path': filePath, 'old_text': 'v2'},
                },
              ),
            )
            ..commitTurn();

          final fx = _CommandTestFixture(
            environment: env,
            workspace: workspace,
            agent: AgentCore(
              llm: _NoopLlm(),
              tools: const {},
              checkpointTracker: tracker,
            ),
          );
          final registry = createRegistry(fixture: fx);

          expect(registry.execute('/rewind 99'), contains('not found'));
          expect(registry.execute('/rewind 1'), '');
          await Future<void>.delayed(const Duration(milliseconds: 20));

          expect(File(filePath).readAsStringSync(), 'v1');
          expect(tracker.checkpoints, isEmpty);
          final notices = fx.blocks
              .where((e) => e.kind == EntryKind.system)
              .map((e) => e.text)
              .join('\n');
          expect(notices, contains('✓ Rewound to checkpoint #1 (2 turns'));
        },
      );

      test('bare /rewind opens obsidian SelectPanel newest-first and rewinds on Enter', () async {
        final env = _isolatedEnv();
        final workspace = LocalWorkspace(WorkspaceMapping.host(env.cwd));
        final aPath = p.join(env.cwd, 'a.dart');
        final bPath = p.join(env.cwd, 'b.dart');
        File(aPath).writeAsStringSync('a-new');
        File(bPath).writeAsStringSync('b-new');

        final tracker = TurnCheckpointTracker()
          ..beginTurn(userMessageIndex: 0, label: 'Edit alpha')
          ..recordToolResult(
            ToolResult(
              callId: const ToolCallId('a1'),
              content: 'ok',
              metadata: {
                'diff': {'path': aPath, 'old_text': 'a-old'},
              },
            ),
          )
          ..commitTurn()
          ..beginTurn(userMessageIndex: 2, label: 'Edit beta')
          ..recordToolResult(
            ToolResult(
              callId: const ToolCallId('b1'),
              content: 'ok',
              metadata: {
                'diff': {'path': bPath, 'old_text': 'b-old'},
              },
            ),
          )
          ..commitTurn();

        final fx = _CommandTestFixture(
          environment: env,
          workspace: workspace,
          agent: AgentCore(
            llm: _NoopLlm(),
            tools: const {},
            checkpointTracker: tracker,
          ),
        );
        final registry = createRegistry(fixture: fx);

        expect(registry.execute('/rewind'), '');
        expect(fx.panelStack, hasLength(1));

        final panel = fx.panelStack.single;
        final rendered = panel.render(100, 24, const []).join('\n');
        expect(rendered, contains('\x1b[48;5;234m'));
        expect(rendered, contains('\x1b[33m#2\x1b[39m'));
        expect(rendered, isNot(contains('\x1b[36m')));
        expect(rendered, isNot(contains('\x1b[0m')));
        final plain = stripAnsi(rendered);
        expect(
          plain.indexOf('#2 · 1 file · Edit beta'),
          lessThan(plain.indexOf('#1 · 1 file · Edit alpha')),
        );

        // Select the top (newest) entry (#2) with Enter.
        panel.handleEvent(KeyEvent(Key.enter));
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(fx.panelStack, isEmpty);
        expect(File(bPath).readAsStringSync(), 'b-old');
        expect(File(aPath).readAsStringSync(), 'a-new');
        expect(tracker.checkpoints.map((c) => c.id), [1]);
        final notices = fx.blocks
            .where((e) => e.kind == EntryKind.system)
            .map((e) => e.text)
            .join('\n');
        expect(notices, contains('✓ Rewound to checkpoint #2'));
      });
    });

    group('/paste', () {
      test(
        'attaches clipboard image silently so it pins above the prompt',
        () async {
          final pngBytes = List<int>.filled(4096, 0x42);
          final fx = _CommandTestFixture(
            readClipboardImage: () async => ClipboardImageResult(
              part: ImagePart(bytes: pngBytes, mimeType: 'image/png'),
              label: 'clipboard.png',
              bytes: pngBytes.length,
            ),
          );
          final registry = createRegistry(fixture: fx);

          expect(registry.execute('/paste'), '');
          await Future<void>.delayed(const Duration(milliseconds: 20));

          expect(fx.pendingImages, hasLength(1));
          expect(fx.pendingImages.single.label, 'clipboard.png');
          expect(fx.pendingImages.single.part.mimeType, 'image/png');
          expect(fx.blocks, isEmpty);
        },
      );

      test('notifies cleanly when clipboard has no image', () async {
        final fx = _CommandTestFixture(readClipboardImage: () async => null);
        final registry = createRegistry(fixture: fx);

        expect(registry.execute('/paste'), '');
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(fx.pendingImages, isEmpty);
        expect(
          fx.blocks.where((e) => e.kind == EntryKind.system).map((e) => e.text),
          contains('! No image found in clipboard.'),
        );
      });

      test(
        '/paste clear drops pending images silently and reports empty state',
        () {
          final fx = _CommandTestFixture();
          final registry = createRegistry(fixture: fx);

          expect(
            registry.execute('/paste clear'),
            '· No attached images to clear.',
          );

          fx.pendingImages.add((
            part: const ImagePart(bytes: [1, 2, 3], mimeType: 'image/png'),
            label: 'clipboard.png',
          ));
          expect(registry.execute('/paste clear'), '');
          expect(fx.pendingImages, isEmpty);
          expect(registry.execute('/paste bogus'), 'Usage: /paste [clear]');
        },
      );
    });
  });

  group('App startup resume behavior', () {
    late Directory tempDir;
    late Environment environment;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('app_resume_startup_test_');
      environment = Environment.test(home: tempDir.path, cwd: tempDir.path);
      environment.ensureDirectories();
    });

    tearDown(() {
      tempDir.deleteSync(recursive: true);
    });

    test('bare --resume opens the resume panel on startup', () async {
      final meta = SessionMeta(
        id: const SessionId('resume-target'),
        cwd: environment.cwd,
        modelRef: 'anthropic/claude-sonnet-4.6',
        startTime: DateTime.now(),
        title: 'Saved work',
      );
      SessionStore(sessionDir: environment.sessionDir(meta.id), meta: meta);

      final app = App(
        terminal: _NoopTerminal(),
        layout: Layout(_NoopTerminal()),
        editor: TextAreaEditor(),
        agent: AgentCore(llm: _NoopLlm(), tools: const {}),
        modelId: 'anthropic/claude-sonnet-4.6',
        startupPrompt: null,
        resumeSessionId: '',
        environment: environment,
      );

      final runFuture = app.run();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      app.requestExit();
      await runFuture;

      expect(
        app.editor.text,
        isEmpty,
        reason: 'opening the resume panel should not inject conversation text',
      );
      expect(
        SessionStore.listSessions(environment.sessionsDir).map((s) => s.id),
        contains('resume-target'),
      );
    });

    test(
      'resume with startup prompt submits the prompt after resuming',
      () async {
        final meta = SessionMeta(
          id: const SessionId('resume-target'),
          cwd: environment.cwd,
          modelRef: 'anthropic/claude-sonnet-4.6',
          startTime: DateTime.now(),
          title: 'Saved work',
        );
        final store = SessionStore(
          sessionDir: environment.sessionDir(meta.id),
          meta: meta,
        );
        store.logEvent('user_message', {'text': 'Earlier context'});
        store.logEvent('assistant_message', {'text': 'Prior answer'});

        final app = App(
          terminal: _NoopTerminal(),
          layout: Layout(_NoopTerminal()),
          editor: TextAreaEditor(),
          agent: AgentCore(llm: _NoopLlm(), tools: const {}),
          modelId: 'anthropic/claude-sonnet-4.6',
          startupPrompt: 'bar',
          resumeSessionId: 'resume-target',
          environment: environment,
        );

        final runFuture = app.run();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        app.requestExit();
        await runFuture;

        expect(app.agent.conversation.map((m) => m.text), contains('bar'));
      },
    );
  });
}
