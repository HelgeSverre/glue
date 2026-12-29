import 'dart:io';

import 'package:glue_core/glue_core.dart';
import 'package:glue_strategies/glue_strategies.dart';

import 'package:path/path.dart' as p;

final _refPattern = RegExp(
  r'''(?:^|(?<=\s))@(?:"([^"]+)"|'([^']+)'|([\w./\-~]+))''',
);

const _langTags = <String, String>{
  '.dart': 'dart',
  '.json': 'json',
  '.yaml': 'yaml',
  '.yml': 'yaml',
  '.md': 'markdown',
  '.sh': 'sh',
  '.ts': 'typescript',
  '.js': 'javascript',
  '.py': 'python',
  '.html': 'html',
  '.css': 'css',
  '.sql': 'sql',
  '.rs': 'rust',
  '.go': 'go',
};

/// Maximum binary image attachment size accepted via `@file` expansion (10 MB).
const int maxImageAttachmentBytes = 10 * 1024 * 1024;

const _imageMimeTypes = <String, String>{
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.webp': 'image/webp',
  '.gif': 'image/gif',
};

/// Result of expanding `@file` references (text files and binary images) and
/// combining them with any out-of-band pending image attachments (e.g. from
/// `/paste`).
class PromptExpansion {
  const PromptExpansion({
    required this.text,
    this.contentParts = const [],
    this.attachedImages = const [],
  });

  /// Prompt text with text `@file` references inlined and image `@file`
  /// references replaced with concise `[attached image: <path>]` markers.
  final String text;

  /// Multimodal content parts (`[TextPart(text), ...imageParts]`) when at least
  /// one image was attached, or empty when the prompt is text-only so existing
  /// text-only flows remain untouched.
  final List<ContentPart> contentParts;

  /// Labels/paths for every attached image (both `@image` refs and
  /// `extraImages`), in attachment order.
  final List<String> attachedImages;

  bool get hasImages => attachedImages.isNotEmpty;
}

List<String> extractFileRefs(String input) {
  return _refPattern.allMatches(input).map((m) {
    return m.group(1) ?? m.group(2) ?? m.group(3)!;
  }).toList();
}

String expandFileRefs(String input, {String? cwd}) {
  return input.replaceAllMapped(_refPattern, (m) {
    final fullMatch = m.group(0)!;
    final filePath = m.group(1) ?? m.group(2) ?? m.group(3)!;
    final expanded = expandUserPath(filePath);
    final resolved = cwd != null ? p.join(cwd, expanded) : expanded;
    final file = File(resolved);

    if (!file.existsSync()) {
      return '$fullMatch [not found]';
    }

    final stat = file.statSync();
    if (stat.size > AppConstants.maxFileExpansionBytes) {
      final kb = (stat.size / 1024).round();
      return '$fullMatch [too large: $kb KB]';
    }

    final contents = file.readAsStringSync();
    final ext = p.extension(filePath);
    final lang = _langTags[ext] ?? '';
    final fence = _computeFence(contents);

    return '\n\n[$filePath]\n$fence$lang\n$contents\n$fence';
  });
}

/// Expands `@file` references in [input] for both text files and supported
/// image files (`.png`, `.jpg`, `.jpeg`, `.webp`, `.gif` up to 10 MB), then
/// appends any [extraImages] (such as clipboard screenshots from `/paste`).
///
/// When no images are attached, [PromptExpansion.contentParts] is empty so
/// text-only prompts keep the exact legacy string-only flow.
PromptExpansion expandPromptInput(
  String input, {
  String? cwd,
  List<({ImagePart part, String label})> extraImages = const [],
}) {
  final images = <ImagePart>[];
  final attachedLabels = <String>[];

  final expandedText = input.replaceAllMapped(_refPattern, (m) {
    final fullMatch = m.group(0)!;
    final filePath = m.group(1) ?? m.group(2) ?? m.group(3)!;
    final expanded = expandUserPath(filePath);
    final resolved = cwd != null ? p.join(cwd, expanded) : expanded;
    final file = File(resolved);

    if (!file.existsSync()) {
      return '$fullMatch [not found]';
    }

    final ext = p.extension(filePath).toLowerCase();
    final mimeType = _imageMimeTypes[ext];
    final stat = file.statSync();

    if (mimeType != null) {
      if (stat.size > maxImageAttachmentBytes) {
        final mb = (stat.size / (1024 * 1024)).toStringAsFixed(1);
        return '$fullMatch [image too large: $mb MB]';
      }
      final bytes = file.readAsBytesSync();
      images.add(ImagePart(bytes: bytes, mimeType: mimeType));
      attachedLabels.add(filePath);
      return '[attached image: $filePath]';
    }

    if (stat.size > AppConstants.maxFileExpansionBytes) {
      final kb = (stat.size / 1024).round();
      return '$fullMatch [too large: $kb KB]';
    }

    final contents = file.readAsStringSync();
    final lang = _langTags[ext] ?? '';
    final fence = _computeFence(contents);

    return '\n\n[$filePath]\n$fence$lang\n$contents\n$fence';
  });

  for (final extra in extraImages) {
    images.add(extra.part);
    attachedLabels.add(extra.label);
  }

  final finalText = expandedText.trim().isEmpty && attachedLabels.isNotEmpty
      ? attachedLabels.map((l) => '[attached image: $l]').join(' ')
      : expandedText;

  final contentParts = images.isEmpty
      ? const <ContentPart>[]
      : <ContentPart>[TextPart(finalText), ...images];

  return PromptExpansion(
    text: finalText,
    contentParts: List<ContentPart>.unmodifiable(contentParts),
    attachedImages: List<String>.unmodifiable(attachedLabels),
  );
}

String _computeFence(String contents) {
  var maxRun = 0;
  var current = 0;
  for (final ch in contents.codeUnits) {
    if (ch == 0x60) {
      current++;
      if (current > maxRun) maxRun = current;
    } else {
      current = 0;
    }
  }
  final needed = maxRun >= 3 ? maxRun + 1 : 3;
  return '`' * needed;
}
