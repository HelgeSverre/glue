/// Read-only view projections for the Glue Web UI: serializes sessions,
/// catalog models, context/usage snapshots, persisted transcripts, and
/// workspace file search results into JSON payloads consumed by `app.js`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:glue/src/extensions/time_ago.dart';
import 'package:glue/src/extensions/token_format.dart';
import 'package:glue/src/ui/skills_docked_panel.dart';
import 'package:glue/src/web/web_diff.dart';
import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:path/path.dart' as p;

/// Directories skipped by `@file` workspace autocomplete search.
const Set<String> _ignoredFileSearchDirs = {
  '.git',
  '.dart_tool',
  '.idea',
  '.vscode',
  'node_modules',
  'build',
  'dist',
  'target',
  '.next',
  '.cache',
};

/// Serializes persisted sessions for the left sidebar.
///
/// When [sessionsDir] is provided, untitled sessions include a bounded
/// `preview` snippet extracted from the first `user_message` in
/// `conversation.jsonl` so the sidebar can show a readable fallback instead of
/// a raw session id.
///
/// When [query] is non-empty, filters sessions against metadata (`title`, `id`,
/// `cwd`, `workspace`, `modelRef`, `preview`) **and** persisted transcript
/// `user_message` / `assistant_message` text (bounded safely per session).
/// Matches discovered inside the transcript include a contextual `matchSnippet`.
List<Map<String, Object?>> serializeSessionList(
  List<SessionMeta> sessions, {
  String? sessionsDir,
  String? query,
  int limit = 120,
  int maxTranscriptBytesPerSession = 256 * 1024,
  int maxSearchScanSessions = 300,
}) {
  final needle = (query ?? '').trim().toLowerCase();
  if (needle.isEmpty) {
    return [
      for (final s in sessions.take(limit))
        _serializeSessionRow(
          s,
          preview: s.title == null && sessionsDir != null
              ? _readFirstUserPreview(
                  p.join(sessionsDir, s.id.value, 'conversation.jsonl'),
                )
              : null,
        ),
    ];
  }

  final results = <Map<String, Object?>>[];
  for (final s in sessions.take(maxSearchScanSessions)) {
    if (results.length >= limit) break;

    final workspace = s.cwd.isEmpty ? 'workspace' : p.basename(s.cwd);
    final preview = s.title == null && sessionsDir != null
        ? _readFirstUserPreview(
            p.join(sessionsDir, s.id.value, 'conversation.jsonl'),
          )
        : null;

    final metadataMatch =
        (s.title?.toLowerCase().contains(needle) ?? false) ||
        s.id.value.toLowerCase().contains(needle) ||
        s.cwd.toLowerCase().contains(needle) ||
        workspace.toLowerCase().contains(needle) ||
        s.modelRef.toLowerCase().contains(needle);

    if (metadataMatch) {
      results.add(_serializeSessionRow(s, preview: preview));
      continue;
    }

    String? matchSnippet;
    if (sessionsDir != null) {
      matchSnippet = _searchTranscriptSnippet(
        p.join(sessionsDir, s.id.value, 'conversation.jsonl'),
        needle,
        maxBytes: maxTranscriptBytesPerSession,
      );
    }

    final previewMatch = preview?.toLowerCase().contains(needle) ?? false;
    if (matchSnippet != null || previewMatch) {
      results.add(
        _serializeSessionRow(
          s,
          preview: preview,
          matchSnippet: matchSnippet ?? preview,
        ),
      );
    }
  }
  return results;
}

Map<String, Object?> _serializeSessionRow(
  SessionMeta s, {
  String? preview,
  String? matchSnippet,
}) => {
  'id': s.id.value,
  'title': s.title,
  'preview': preview,
  'matchSnippet': ?matchSnippet,
  'workspace': s.cwd.isEmpty ? 'workspace' : p.basename(s.cwd),
  'cwd': s.cwd,
  'modelRef': s.modelRef,
  'relativeTime': s.startTime.timeAgo,
  'startTime': s.startTime.toUtc().toIso8601String(),
};

/// Scans at most [maxBytes] of `conversation.jsonl` for a case-insensitive
/// substring match of [needle] in `user_message` or `assistant_message` text,
/// returning a bounded contextual snippet on the first match.
String? _searchTranscriptSnippet(
  String conversationPath,
  String needle, {
  int maxBytes = 256 * 1024,
}) {
  final file = File(conversationPath);
  if (!file.existsSync()) return null;
  RandomAccessFile? raf;
  try {
    raf = file.openSync();
    final bytes = raf.readSync(maxBytes);
    if (bytes.isEmpty) return null;
    final chunk = utf8.decode(bytes, allowMalformed: true);
    for (final line in chunk.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty || !trimmed.startsWith('{')) continue;
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is! Map) continue;
        final type = decoded['type'];
        if (type != 'user_message' && type != 'assistant_message') continue;
        final rawText = decoded['text'];
        if (rawText is! String || rawText.isEmpty) continue;
        final collapsed = rawText.replaceAll(RegExp(r'\s+'), ' ').trim();
        if (collapsed.isEmpty) continue;
        final idx = collapsed.toLowerCase().indexOf(needle);
        if (idx < 0) continue;
        return _extractSnippetAround(collapsed, idx, needle.length);
      } on FormatException {
        // Ignore truncated trailing line at the bounded read boundary.
      }
    }
  } on FileSystemException {
    return null;
  } finally {
    raf?.closeSync();
  }
  return null;
}

String _extractSnippetAround(String text, int matchIndex, int matchLength) {
  const maxLen = 92;
  if (text.length <= maxLen) return text;
  const leadContext = 28;
  var start = matchIndex - leadContext;
  if (start < 0) start = 0;
  var end = start + maxLen;
  if (end > text.length) {
    end = text.length;
    start = (end - maxLen).clamp(0, text.length);
  }
  final prefix = start > 0 ? '…' : '';
  final suffix = end < text.length ? '…' : '';
  return '$prefix${text.substring(start, end).trim()}$suffix';
}

/// Reads at most the first 16 KiB of a session transcript to extract a single
/// line snippet from the first non-empty `user_message`.
String? _readFirstUserPreview(String conversationPath) {
  final file = File(conversationPath);
  if (!file.existsSync()) return null;
  RandomAccessFile? raf;
  try {
    raf = file.openSync();
    final bytes = raf.readSync(16 * 1024);
    if (bytes.isEmpty) return null;
    final chunk = utf8.decode(bytes, allowMalformed: true);
    for (final line in chunk.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty || !trimmed.startsWith('{')) continue;
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map && decoded['type'] == 'user_message') {
          final text = (decoded['text'] as String? ?? '')
              .replaceAll(RegExp(r'\s+'), ' ')
              .trim();
          if (text.isEmpty) continue;
          return text.length <= 80 ? text : '${text.substring(0, 79)}…';
        }
      } on FormatException {
        // Ignore truncated trailing line inside the 16 KiB window.
      }
    }
  } on FileSystemException {
    return null;
  } finally {
    raf?.closeSync();
  }
  return null;
}

/// Serializes catalog models for `/model` autocomplete.
List<Map<String, Object?>> serializeCatalogModels(ModelCatalog catalog) {
  final rows = <Map<String, Object?>>[];
  for (final provider in catalog.providers.values) {
    if (!provider.enabled) continue;
    for (final model in provider.models.values) {
      rows.add({
        'ref': '${provider.id}/${model.id}',
        'name': model.name,
        'ctx': model.contextWindow ?? 0,
        'recommended': model.recommended,
      });
    }
  }
  return rows;
}

/// Lists supported reasoning effort names for the active model (`auto` first).
List<String> serializeSupportedEfforts(GlueConfig config) {
  final def = config.resolveModel(config.activeModel).def;
  final supported = def.reasoning?.efforts ?? const <ReasoningEffort>{};
  return [
    for (final effort in ReasoningEffort.values)
      if (effort == ReasoningEffort.auto || supported.contains(effort))
        effort.name,
  ];
}

/// Serializes token usage and context-window occupancy for the right-hand card.
Map<String, Object?> serializeUsageSnapshot({
  required UsageStats usage,
  required AgentCore agent,
  required GlueConfig config,
}) {
  final cm = agent.contextManager;
  final budget = cm?.budget;
  final ctxLimit =
      budget?.contextWindowTokens ?? _catalogContextWindow(config) ?? 0;

  var ctxUsed = agent.lastTurnInputTokens;
  if (ctxUsed <= 0 && cm != null && agent.conversation.isNotEmpty) {
    ctxUsed = cm.estimateActiveTokens(
      agent.conversation,
      tools: agent.allowedTools,
    );
  }

  final thresholdPct = budget != null && budget.contextWindowTokens > 0
      ? ((budget.compactAt / budget.contextWindowTokens) * 100).round().clamp(
          1,
          99,
        )
      : ((1 - defaultReserveShare) * 100).round().clamp(1, 99);

  return {
    'input': usage.inputTokens,
    'output': usage.outputTokens,
    'cacheRead': usage.cacheReadTokens,
    'reasoning': usage.reasoningTokens,
    'turns': usage.turnCount,
    'ctxUsed': ctxUsed,
    'ctxLimit': ctxLimit,
    'thresholdPct': thresholdPct,
  };
}

int? _catalogContextWindow(GlueConfig config) {
  final def = config
      .catalogData
      .providers[config.activeModel.providerId]
      ?.models[config.activeModel.modelId];
  return def?.contextWindow;
}

/// Builds a live [ContextBreakdown] for the active Web UI session, passing
/// through [AppServices.promptBreakdown] and [AppServices.deferredTools].
ContextBreakdown buildWebContextBreakdown({
  required AppServices services,
  required GlueConfig config,
}) {
  final activeModelDef = config
      .catalogData
      .providers[config.activeModel.providerId]
      ?.models[config.activeModel.modelId];
  final fallbackBudget = ContextBudget.resolve(
    modelDef: activeModelDef,
    config: config.contextConfig,
  );
  return buildContextBreakdown(
    conversation: services.agent.conversation,
    eagerTools: services.agent.allowedTools,
    promptBreakdown: services.promptBreakdown,
    fallbackSystemPrompt: services.systemPrompt,
    deferredTools: services.deferredTools,
    contextManager: services.agent.contextManager,
    fallbackBudget: fallbackBudget,
  );
}

/// Serializes the live [ContextBreakdown] payload for `bootstrap`,
/// `session.updated`, and turn telemetry updates.
Map<String, Object?> serializeContextBreakdown({
  required AppServices services,
  required GlueConfig config,
}) => buildWebContextBreakdown(services: services, config: config).toJson();

/// Result of projecting persisted JSONL events into Web UI transcript messages.
class WebTranscriptProjection {
  const WebTranscriptProjection({
    required this.messages,
    required this.touchedFiles,
  });

  final List<Map<String, Object?>> messages;
  final List<String> touchedFiles;
}

/// Rebuilds the Web UI message list (user turns, assistant turns with thoughts,
/// tool calls, unified diffs, and notices) from persisted `conversation.jsonl`
/// records.
WebTranscriptProjection projectPersistedEvents(
  List<Map<String, dynamic>> rawEvents, {
  String? cwd,
  String? sessionId,
}) {
  final messages = <Map<String, Object?>>[];
  final touchedFiles = <String>[];
  final touchedSet = <String>{};

  Map<String, Object?>? currentAssistant;
  final toolsById = <String, Map<String, Object?>>{};
  var userMessageIndex = 0;

  Map<String, Object?> ensureAssistant() {
    if (currentAssistant != null) return currentAssistant!;
    final msg = <String, Object?>{
      'role': 'assistant',
      'text': '',
      'thought': '',
      'thoughtDuration': '',
      'tools': <Map<String, Object?>>[],
      'streaming': false,
    };
    messages.add(msg);
    currentAssistant = msg;
    return msg;
  }

  void trackFile(String? filePath) {
    if (filePath == null || filePath.isEmpty) return;
    if (touchedSet.add(filePath)) touchedFiles.add(filePath);
  }

  for (final event in rawEvents) {
    final type = event['type'] as String? ?? '';
    switch (type) {
      case 'user_message':
        final idx = userMessageIndex++;
        final text = event['text'] as String? ?? '';
        final images = _extractImageMetas(
          event['images'],
          sessionId: sessionId,
        );
        if (text.isEmpty && images.isEmpty) continue;
        currentAssistant = null;
        messages.add({
          'role': 'user',
          'text': text,
          'userMessageIndex': idx,
          if (images.isNotEmpty) 'images': images,
        });

      case 'assistant_thinking':
        final text = event['text'] as String? ?? '';
        if (text.isEmpty) continue;
        final a = ensureAssistant();
        final prev = a['thought'] as String? ?? '';
        a['thought'] = prev.isEmpty ? text : '$prev\n$text';

      case 'tool_call':
        final name = (event['name'] as String? ?? '').trim();
        if (name.isEmpty) continue;
        final id = (event['id'] as String?) ?? 'replay_${toolsById.length + 1}';
        final rawArgs = event['arguments'];
        final args = rawArgs is Map
            ? rawArgs.map((k, v) => MapEntry('$k', v))
            : const <String, dynamic>{};
        final targetName = name == 'call_tool'
            ? extractCallToolTargetName(args)
            : null;
        final targetSummary = targetName != null
            ? formatToolSummary(targetName, extractCallToolArguments(args))
            : null;
        final a = ensureAssistant();
        final tools = a['tools']! as List<Map<String, Object?>>;
        final toolEntry = <String, Object?>{
          'id': id,
          'name': name,
          'arg': formatToolSummary(name, args),
          'targetName': ?targetName,
          if (targetSummary != null && targetSummary.isNotEmpty)
            'targetSummary': targetSummary,
          'status': 'ok',
          'output': '',
          'diff': null,
        };
        tools.add(toolEntry);
        toolsById[id] = toolEntry;
        trackFile(extractToolFilePath(name, args, cwd: cwd));

      case 'tool_result':
        final callId = event['call_id'] as String?;
        final success = event['success'] as bool? ?? true;
        final content = event['content'] as String? ?? '';
        final summary = event['summary'] as String?;
        final metadata = event['metadata'] is Map
            ? (event['metadata'] as Map).map((k, v) => MapEntry('$k', v))
            : const <String, dynamic>{};

        List<Map<String, String>>? diffLines;
        final rawDiff = metadata['diff'];
        if (rawDiff is Map) {
          final oldText = rawDiff['old_text'] as String?;
          final newText = rawDiff['new_text'] as String?;
          if (oldText != null || newText != null) {
            diffLines = computeUnifiedDiffLines(
              oldText: oldText ?? '',
              newText: newText ?? '',
              path: rawDiff['path'] as String?,
            );
          }
        }
        if (metadata['path'] is String) {
          trackFile(
            extractToolFilePath('', const {}, metadata: metadata, cwd: cwd),
          );
        }

        final target = callId != null ? toolsById[callId] : null;
        if (target != null) {
          target['status'] = success ? 'ok' : 'err';
          target['output'] = content.isNotEmpty ? content : (summary ?? '');
          if (diffLines != null && diffLines.isNotEmpty) {
            target['diff'] = diffLines;
          }
        }

      case 'assistant_message':
        final text = event['text'] as String? ?? '';
        if (text.isEmpty) continue;
        final a = ensureAssistant();
        final prev = a['text'] as String? ?? '';
        a['text'] = prev.isEmpty ? text : '$prev\n\n$text';

      case 'compaction':
        currentAssistant = null;
        final record = CompactionRecord.tryFromJson(event);
        if (record != null) {
          final before = formatCompactTokens(record.tokensBefore);
          final after = formatCompactTokens(record.tokensAfter);
          messages.add({
            'role': 'notice',
            'text': 'Compacted context: ~$before → ~$after tokens.',
            'isError': false,
          });
        }

      case 'agent_notice':
        final msg = event['message'] as String? ?? '';
        if (msg.isEmpty) continue;
        final kind = event['kind'] as String? ?? 'info';
        messages.add({
          'role': 'notice',
          'text': msg,
          'isError': kind == 'error',
        });
    }
  }

  return WebTranscriptProjection(
    messages: messages,
    touchedFiles: touchedFiles,
  );
}

/// Builds the authenticated Web UI HTTP URL for a persisted attachment blob.
String? buildWebAttachmentUrl({
  required String? sessionId,
  required SessionImageAttachment attachment,
}) {
  final fn = attachment.filename;
  if (sessionId == null || sessionId.isEmpty || fn == null) return null;
  return '/sessions/${Uri.encodeComponent(sessionId)}/attachments/$fn';
}

/// Serializes a [SessionImageAttachment] for the Web UI frontend (preserving
/// camelCase `mimeType` plus optional dimensions and authenticated `url`).
Map<String, Object?> serializeWebImageAttachment(
  SessionImageAttachment attachment, {
  String? sessionId,
}) {
  final url = buildWebAttachmentUrl(
    sessionId: sessionId,
    attachment: attachment,
  );
  return {
    'name': attachment.name,
    'mimeType': attachment.mimeType,
    if (attachment.bytes != null) 'bytes': attachment.bytes,
    if (attachment.width != null) 'width': attachment.width,
    if (attachment.height != null) 'height': attachment.height,
    'url': ?url,
  };
}

List<Map<String, Object?>> _extractImageMetas(
  Object? raw, {
  String? sessionId,
}) {
  final parsed = SessionImageAttachment.listFromEvent(raw);
  if (parsed.isEmpty) return const [];
  return [
    for (final att in parsed)
      serializeWebImageAttachment(att, sessionId: sessionId),
  ];
}

/// Bounded workspace file search for `@file` autocomplete.
Future<List<String>> searchWorkspaceFiles(
  String rootDir, {
  String query = '',
  int limit = 25,
  int maxScanned = 4000,
}) async {
  final dir = Directory(rootDir);
  if (!dir.existsSync()) return const [];

  final needle = query.trim().toLowerCase();
  final exactPrefix = <String>[];
  final contains = <String>[];
  var scanned = 0;

  final queue = <Directory>[dir];
  while (queue.isNotEmpty && scanned < maxScanned) {
    final current = queue.removeAt(0);
    List<FileSystemEntity> entries;
    try {
      entries = current.listSync(followLinks: false);
    } on FileSystemException {
      // Skip unreadable directories without aborting autocomplete.
      continue;
    }

    for (final entity in entries) {
      if (scanned >= maxScanned) break;
      final base = p.basename(entity.path);
      if (entity is Directory) {
        if (_ignoredFileSearchDirs.contains(base)) continue;
        queue.add(entity);
        continue;
      }
      if (entity is! File) continue;
      scanned++;

      final rel = p.posix.joinAll(
        p.split(p.relative(entity.path, from: rootDir)),
      );
      final lower = rel.toLowerCase();
      if (needle.isEmpty) {
        exactPrefix.add(rel);
      } else if (lower.startsWith(needle) ||
          base.toLowerCase().startsWith(needle)) {
        exactPrefix.add(rel);
      } else if (lower.contains(needle)) {
        contains.add(rel);
      }
      if (exactPrefix.length >= limit && needle.isEmpty) break;
    }
  }

  exactPrefix.sort();
  contains.sort();
  return [...exactPrefix, ...contains].take(limit).toList();
}

/// Serializes discovered skills and cause-grouped diagnostics for the Web UI
/// `/skills` browser (`skills.list` and `/skills`).
Map<String, Object?> serializeSkillsPayload({
  required List<SkillMeta> skills,
  required List<SkillDiagnostic> diagnostics,
  required Environment environment,
  int maxResourcePreview = 20,
}) {
  final groups = groupSkillDiagnostics(diagnostics);
  final errorCount = diagnostics
      .where((d) => d.severity == SkillDiagnosticSeverity.error)
      .length;
  final warningCount = diagnostics.length - errorCount;

  return {
    'skills': [
      for (final skill in skills)
        {
          'name': skill.name,
          'description': skill.description,
          'source': skill.source.label,
          'skillDir': environment.shortenPath(skill.skillDir),
          'argumentHint': skill.argumentHint,
          'allowedTools': List<String>.from(skill.allowedTools),
          'resources': {
            'count': skill.resources.length,
            'paths': [
              for (final r in skill.resources.take(maxResourcePreview))
                r.relativePath,
            ],
          },
          'license': skill.license,
          'compatibility': skill.compatibility,
          'metadata': Map<String, String>.from(skill.metadata),
          'disableModelInvocation': skill.disableModelInvocation,
        },
    ],
    'diagnostics': [
      for (final group in groups)
        {
          'severity': group.severity.name,
          'code': group.code,
          'message': group.message,
          'count': group.count,
          'items': [
            for (final item in group.items)
              {
                'skillName': item.skillName,
                'path': item.path == null
                    ? null
                    : environment.shortenPath(item.path!),
              },
          ],
        },
    ],
    'errorCount': errorCount,
    'warningCount': warningCount,
  };
}
