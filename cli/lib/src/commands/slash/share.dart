import 'dart:io';

import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:path/path.dart' as p;

import 'package:glue/src/commands/arg_completers.dart' as arg_completers;
import 'package:glue/src/commands/slash_command_context.dart';
import 'package:glue/src/commands/slash_commands.dart';

/// `/share` — export the current session as html, markdown, gist, or download.
class ShareCommand extends SlashCommand {
  ShareCommand(this.ctx);

  static const _usage = 'Usage: /share [html|md|gist|download [html|md]]';

  final SlashCommandContext ctx;
  final SessionShareExporter _exporter = SessionShareExporter();
  final SessionGistPublisher _gistPublisher = SessionGistPublisher();

  @override
  String get name => 'share';

  @override
  String get description =>
      'Export the current session as html, markdown, gist, or download';

  @override
  SlashArgCompleter? get argCompleter => arg_completers.shareArgCandidates;

  @override
  String execute(List<String> args) {
    if (!ctx.isIdle) {
      return 'Wait for the current turn to finish before sharing.';
    }
    final store = ctx.session.currentStore;
    if (store == null) return 'No active session yet — nothing to share.';

    final normalized = args
        .map((e) => e.trim().toLowerCase())
        .where((e) => e.isNotEmpty)
        .toList();
    final isDownload = normalized.isNotEmpty && normalized.first == 'download';
    if (isDownload && normalized.length > 2) return _usage;
    if (!isDownload && normalized.length > 1) return _usage;

    final format = isDownload
        ? (normalized.length == 2 ? normalized[1] : 'html')
        : (normalized.isEmpty ? 'html' : normalized.first);
    final allowed = isDownload
        ? const {'html', 'md', 'markdown'}
        : const {'html', 'md', 'markdown', 'gist'};
    if (!allowed.contains(format)) return _usage;

    final outputDir = ctx.cwd;
    final publishGist = !isDownload && format == 'gist';
    final shareFormat = switch (format) {
      'html' => ShareFormat.html,
      'gist' => ShareFormat.markdown,
      'md' || 'markdown' => ShareFormat.markdown,
      _ => ShareFormat.html,
    };

    () async {
      try {
        if (isDownload) {
          await _exportForDownload(store: store, shareFormat: shareFormat);
          return;
        }
        final result = await _exporter.export(
          store: store,
          outputDir: outputDir,
          format: shareFormat,
        );
        if (publishGist) {
          final markdownPath = result.markdownPath!;
          try {
            final gist = await _gistPublisher.publish(
              filePath: markdownPath,
              description: _gistDescription(store.meta),
            );
            final opened = await openInBrowser(gist.url);
            ctx.conversation.notify(
              'Exported markdown transcript to $markdownPath\n'
              'Published gist: ${gist.url}'
              '${opened ? '\nOpened gist in browser.' : '\nCould not open gist in browser automatically.'}',
            );
          } on GistPublishError catch (e) {
            ctx.conversation.notify(
              'Exported markdown transcript to $markdownPath\n'
              'Gist publish failed: ${e.message}',
            );
          }
          return;
        }
        final openedHtml = result.htmlPath != null
            ? await openLocalFileInBrowser(result.htmlPath!)
            : null;
        final message = switch (format) {
          'html' => 'Exported HTML transcript to ${result.htmlPath!}',
          'md' || 'markdown' =>
            'Exported markdown transcript to ${result.markdownPath!}',
          _ => 'Exported HTML transcript to ${result.htmlPath!}',
        };
        final openNote = openedHtml == null
            ? ''
            : openedHtml
            ? '\nOpened HTML transcript in browser.'
            : '\nCould not open HTML transcript automatically.';
        ctx.conversation.notify('$message$openNote');
      } on StateError catch (e) {
        ctx.conversation.notify(e.message.toString());
      } catch (e) {
        ctx.conversation.notify('Share failed: $e');
      }
    }();

    return '';
  }

  Future<void> _exportForDownload({
    required SessionStore store,
    required ShareFormat shareFormat,
  }) async {
    final tempDir = await Directory.systemTemp.createTemp('glue_share_');
    try {
      final result = await _exporter.export(
        store: store,
        outputDir: tempDir.path,
        format: shareFormat,
      );
      final exportedPath = shareFormat == ShareFormat.markdown
          ? result.markdownPath!
          : result.htmlPath!;
      final filename = p.basename(exportedPath);
      final bytes = await File(exportedPath).readAsBytes();
      if (ctx.offerTerminalDownload(filename, bytes)) {
        ctx.conversation.notify(
          '✓ Offered $filename for download via terminal save dialog.',
        );
        return;
      }
      final fallbackPath = p.join(ctx.cwd, filename);
      await File(fallbackPath).writeAsBytes(bytes);
      ctx.conversation.notify(
        'Exported transcript to $fallbackPath '
        '(terminal download unavailable).',
      );
    } finally {
      await bestEffort(() => tempDir.delete(recursive: true));
    }
  }

  String _gistDescription(SessionMeta meta) {
    final title = (meta.title ?? '').trim();
    if (title.isNotEmpty) return 'Glue session: $title (${meta.id})';
    return 'Glue session ${meta.id}';
  }
}
