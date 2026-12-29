import 'dart:math' as math;

import 'package:glue/src/commands/slash_command_context.dart';
import 'package:glue/src/commands/slash_commands.dart';

/// `/paste` — attach a clipboard image to the next prompt, or clear pending
/// attachments (`/paste clear`).
class PasteCommand extends SlashCommand {
  PasteCommand(this.ctx);

  final SlashCommandContext ctx;

  @override
  String get name => 'paste';

  @override
  String get description =>
      'Attach an image from the clipboard to your next prompt';

  @override
  SlashArgCompleter get argCompleter => (priorArgs, partial) {
    if (priorArgs.isNotEmpty) return const [];
    const sub = SlashArgCandidate(
      value: 'clear',
      description: 'Drop pending attached images',
    );
    return sub.value.startsWith(partial) ? const [sub] : const [];
  };

  @override
  String execute(List<String> args) {
    if (args.isNotEmpty) {
      if (args.length == 1 && args.first.toLowerCase() == 'clear') {
        final count = ctx.pendingImageCount;
        if (count == 0) {
          return '· No attached images to clear.';
        }
        ctx.clearPendingImages();
        return '✓ Cleared $count attached image${count == 1 ? '' : 's'}.';
      }
      return 'Usage: /paste [clear]';
    }

    ctx
        .readClipboardImage()
        .then((image) {
          if (image == null) {
            ctx.conversation.notify('! No image found in clipboard.');
            return;
          }
          ctx.attachImage(image.part, label: image.label);
          final kb = math.max(1, (image.bytes / 1024).round());
          ctx.conversation.notify(
            '✓ Attached clipboard image ($kb KB) — send a prompt to include it.',
          );
        })
        .catchError((Object e) {
          ctx.conversation.notify('! Failed to read clipboard image: $e');
        });
    return '';
  }
}
