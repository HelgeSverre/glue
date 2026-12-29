import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:glue_strategies/glue_strategies.dart';

import 'package:glue/src/commands/slash_commands.dart';
import 'package:glue/src/input/clipboard_image.dart' as clipboard_image;
import 'package:glue/src/input/text_area_editor.dart';
import 'package:glue/src/services/approval_state.dart';
import 'package:glue/src/services/conversation_view.dart';
import 'package:glue/src/services/conversation_settings_controller.dart';
import 'package:glue/src/services/lifecycle.dart';
import 'package:glue/src/terminal/capabilities.dart';
import 'package:glue/src/ui/dock_manager.dart';
import 'package:glue/src/ui/model_panel_formatter.dart' show CatalogRow;
import 'package:glue/src/ui/modal_surface.dart';

/// Single dependency surface every slash command receives.
///
/// Exposes runtime objects (live readers for things that may be `null` or
/// `late` on `App` at construction time) and the small set of generic
/// services the command system relies on. Commands take only this; no
/// bespoke per-command callbacks.
class SlashCommandContext {
  SlashCommandContext({
    // Runtime — live readers
    required GlueConfig? Function() configGetter,
    required LlmClientFactory? Function() llmFactoryGetter,
    required AgentCore Function() agentGetter,
    required String Function() cwdGetter,
    required String Function() modelIdGetter,
    required bool Function() isIdleGetter,
    // Runtime — stable
    required this.environment,
    required this.session,
    required this.skills,
    required this.debug,
    required this.dockManager,
    required this.editor,
    required this.mcpPool,
    required this.autoApprovedTools,
    this.promptBreakdown,
    this.deferredTools,
    this.workspace,
    void Function(ImagePart part, {String label})? attachImage,
    void Function()? clearPendingImages,
    int Function()? pendingImageCountGetter,
    Future<clipboard_image.ClipboardImageResult?> Function()?
    readClipboardImage,
    TerminalCapabilities? Function()? terminalCapabilitiesGetter,
    bool Function(String filename, List<int> bytes)? offerTerminalDownload,
    required this.ensureSession,
    required this.backfillTitle,
    ConversationSessionResumeResult Function(SessionMeta meta)? resumeSession,
    required this.switchModel,
    String Function(ReasoningConfig reasoning)? setReasoning,
    String Function(String providerId)? onProviderAuthChanged,
    // Services
    required this.conversation,
    required this.approval,
    required this.lifecycle,
    required this.panels,
    // Self-reference for /help-style enumeration
    required Iterable<SlashCommand> Function() commandsGetter,
  }) : _config = configGetter,
       _llmFactory = llmFactoryGetter,
       _agent = agentGetter,
       _cwd = cwdGetter,
       _modelId = modelIdGetter,
       _isIdle = isIdleGetter,
       _commands = commandsGetter,
       _resumeSession =
           resumeSession ??
           ((meta) => ConversationSessionResumeResult(
             sessionResult: session.resumeSession(
               session: meta,
               agent: agentGetter(),
             ),
           )),
       _setReasoning = setReasoning ?? ((_) => 'Reasoning is unavailable.'),
       _onProviderAuthChanged = onProviderAuthChanged ?? ((_) => ''),
       _attachImage = attachImage ?? ((_, {String label = 'clipboard.png'}) {}),
       _clearPendingImages = clearPendingImages ?? (() {}),
       _pendingImageCount = pendingImageCountGetter ?? (() => 0),
       _readClipboardImage =
           readClipboardImage ??
           (() => clipboard_image.readClipboardImage(
             environment: environment.vars,
           )),
       _terminalCapabilities = terminalCapabilitiesGetter ?? (() => null),
       _offerTerminalDownload = offerTerminalDownload ?? ((_, _) => false);

  /// Currently-active config, if any. May be `null` until startup completes.
  GlueConfig? get config => _config();

  /// Live LLM client factory. May be `null` if no provider is configured.
  LlmClientFactory? get llmFactory => _llmFactory();

  /// Live agent core (always present once the app is running).
  AgentCore get agent => _agent();

  /// Current working directory.
  String get cwd => _cwd();

  /// Live identifier of the active model. Mutates when `/model` switches.
  String get modelId => _modelId();

  /// True when the agent loop is idle (no streaming, tool, or bash command in
  /// flight). Commands that mutate session state should gate on this.
  bool get isIdle => _isIdle();

  /// All registered slash commands. Used by `/help` to enumerate.
  Iterable<SlashCommand> get commands => _commands();

  final Environment environment;
  final SessionManager session;
  final SkillRuntime skills;
  final DebugController? debug;
  final DockManager dockManager;

  /// The textarea backing the input prompt. Commands that seed the prompt
  /// (e.g., `/history` after a fork) write to this directly.
  final TextAreaEditor editor;

  /// Pool of connected MCP servers. Always present (empty when no
  /// servers configured). Used by `/mcp …` slash commands.
  final McpClientPool mcpPool;

  /// Live reference to the auto-approved tool name set. Contents may be
  /// mutated by approval flows; readers see the current set on each access.
  final Set<String> autoApprovedTools;

  /// Per-section prompt breakdown metrics from [Prompts.buildDetailed], used
  /// by `/context` to attribute system prompt, guidance, and skill overhead.
  final PromptBuildResult? promptBreakdown;

  /// Live catalog of deferred built-in and MCP tools behind `tool_search` /
  /// `call_tool`, used by `/tools` and `/context`.
  final DeferredToolCatalog? deferredTools;

  /// Active workspace for file operations such as `/rewind`. May be `null` in
  /// lightweight fixtures, in which case commands fall back to a host
  /// [LocalWorkspace] anchored at [cwd].
  final Workspace? workspace;

  /// Attaches [part] to the pending next prompt (e.g. from `/paste`).
  void attachImage(ImagePart part, {String label = 'clipboard.png'}) =>
      _attachImage(part, label: label);

  /// Clears all pending image attachments waiting for the next prompt.
  void clearPendingImages() => _clearPendingImages();

  /// Number of pending image attachments waiting for the next prompt.
  int get pendingImageCount => _pendingImageCount();

  /// Reads an image from the host clipboard, or `null` if unavailable.
  Future<clipboard_image.ClipboardImageResult?> readClipboardImage() =>
      _readClipboardImage();

  /// Active terminal capabilities snapshot, if available.
  TerminalCapabilities? get terminalCapabilities => _terminalCapabilities();

  /// Offers [bytes] via terminal download (`OSC 1337 File=`), returning `true`
  /// when supported and written to the terminal.
  bool offerTerminalDownload(String filename, List<int> bytes) =>
      _offerTerminalDownload(filename, bytes);

  /// Ensures the current session has a backing store (creates one if needed).
  /// Commands that log events or persist state should call this before
  /// touching `session.logEvent` / `session.currentStore`.
  final void Function() ensureSession;

  /// Asynchronously generate a title for the current session given an early
  /// user message. Used by `/resume` to backfill titles for sessions that
  /// were saved before titling existed.
  final void Function(String firstUserMessage) backfillTitle;

  ConversationSessionResumeResult resumeSession(SessionMeta meta) =>
      _resumeSession(meta);

  /// Apply a model switch: handles the Ollama pull-confirm flow (interactive
  /// `ConfirmModal`) when needed and otherwise mutates `agent.llm`,
  /// `config.activeModel`, the cached model id, and persists the active
  /// model on the session store. Returns an inline result message for
  /// synchronous switches; returns `''` when an async confirm is pending.
  ///
  /// Temporary seam: the Ollama confirm flow couples to App-mode state
  /// (`_mode = AppMode.confirming`, `_activeModal`). Decomposing it requires
  /// a larger design pass — left as a callback for now.
  final String Function(CatalogRow row) switchModel;
  String setReasoning(ReasoningConfig reasoning) => _setReasoning(reasoning);

  /// Notifies the active runtime that credentials for [providerId] changed
  /// (added, updated, or removed) so `agent.llm` can be rebuilt immediately
  /// without restarting Glue.
  String onProviderAuthChanged(String providerId) =>
      _onProviderAuthChanged(providerId);

  final ConversationView conversation;
  final ApprovalState approval;
  final Lifecycle lifecycle;

  /// The existing TUI panel host. Today this still carries domain-specific
  /// openers (`openHelp`, `openModel`, etc.). Long-term plan is to slim it
  /// down to generic primitives and move panel-assembly into commands.
  final ModalSurface panels;

  final GlueConfig? Function() _config;
  final LlmClientFactory? Function() _llmFactory;
  final AgentCore Function() _agent;
  final String Function() _cwd;
  final String Function() _modelId;
  final bool Function() _isIdle;
  final Iterable<SlashCommand> Function() _commands;
  final ConversationSessionResumeResult Function(SessionMeta meta)
  _resumeSession;
  final String Function(ReasoningConfig reasoning) _setReasoning;
  final String Function(String providerId) _onProviderAuthChanged;
  final void Function(ImagePart part, {String label}) _attachImage;
  final void Function() _clearPendingImages;
  final int Function() _pendingImageCount;
  final Future<clipboard_image.ClipboardImageResult?> Function()
  _readClipboardImage;
  final TerminalCapabilities? Function() _terminalCapabilities;
  final bool Function(String filename, List<int> bytes) _offerTerminalDownload;
}
