import 'dart:io';

import 'package:glue/src/input/file_expander.dart' show maxImageAttachmentBytes;
import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart' show ProcessRunner;
import 'package:path/path.dart' as p;

/// A PNG image read from the host clipboard.
class ClipboardImageResult {
  const ClipboardImageResult({
    required this.part,
    required this.label,
    required this.bytes,
  });

  /// Ready-to-send multimodal image part (`image/png`).
  final ImagePart part;

  /// Display label for transcript/metadata references (e.g. `'clipboard.png'`).
  final String label;

  /// Raw image payload length in bytes.
  final int bytes;
}

const _osascriptClipboardPng = '''
on run argv
  set pngPath to item 1 of argv
  set tiffPath to item 2 of argv
  try
    set imgData to the clipboard as «class PNGf»
    set f to open for access POSIX file pngPath with write permission
    try
      set eof f to 0
      write imgData to f
    on error errMsg
      close access f
      error errMsg
    end try
    close access f
    return "png"
  on error
    set imgData to the clipboard as TIFF picture
    set f to open for access POSIX file tiffPath with write permission
    try
      set eof f to 0
      write imgData to f
    on error errMsg
      close access f
      error errMsg
    end try
    close access f
    do shell script "/usr/bin/sips -s format png " & quoted form of tiffPath & " --out " & quoted form of pngPath
    return "tiff"
  end try
end run
''';

/// Reads a PNG image from the host system clipboard, or returns `null` if the
/// clipboard does not contain an image or the platform is unsupported.
///
/// On macOS, tries `pngpaste -` first (fast, no temp files) and falls back to
/// `osascript` reading `«class PNGf»` / `TIFF picture` into a temp PNG file
/// whose containing directory is always removed in `finally`.
///
/// Pass [runner] (and optionally [operatingSystem]) in tests to avoid spawning
/// real clipboard processes.
Future<ClipboardImageResult?> readClipboardImage({
  ProcessRunner? runner,
  Map<String, String>? environment,
  String? operatingSystem,
}) async {
  final os = operatingSystem ?? Platform.operatingSystem;
  if (os != 'macos') return null;

  final run = runner ?? _defaultBinaryRunner(environment);

  final pngpasteBytes = await _tryPngpaste(run);
  if (pngpasteBytes != null) {
    return ClipboardImageResult(
      part: ImagePart(bytes: pngpasteBytes, mimeType: 'image/png'),
      label: 'clipboard.png',
      bytes: pngpasteBytes.length,
    );
  }

  final osascriptBytes = await _tryOsascript(run);
  if (osascriptBytes != null) {
    return ClipboardImageResult(
      part: ImagePart(bytes: osascriptBytes, mimeType: 'image/png'),
      label: 'clipboard.png',
      bytes: osascriptBytes.length,
    );
  }

  return null;
}

ProcessRunner _defaultBinaryRunner(Map<String, String>? environment) {
  return (executable, arguments) => Process.run(
    executable,
    arguments,
    environment: environment,
    stdoutEncoding: null,
  );
}

Future<List<int>?> _tryPngpaste(ProcessRunner run) async {
  try {
    final result = await run('pngpaste', const ['-']);
    if (result.exitCode != 0) return null;
    final bytes = _extractBytes(result.stdout);
    if (bytes == null ||
        bytes.isEmpty ||
        bytes.length > maxImageAttachmentBytes) {
      return null;
    }
    return bytes;
  } on Object {
    // pngpaste may not be installed or clipboard may not hold an image;
    // fall through to the osascript fallback.
    return null;
  }
}

Future<List<int>?> _tryOsascript(ProcessRunner run) async {
  final tempDir = Directory.systemTemp.createTempSync('glue_clip_');
  try {
    final pngPath = p.join(tempDir.path, 'clipboard.png');
    final tiffPath = p.join(tempDir.path, 'clipboard.tiff');
    final result = await run('osascript', [
      '-e',
      _osascriptClipboardPng,
      pngPath,
      tiffPath,
    ]);
    if (result.exitCode != 0) return null;
    final file = File(pngPath);
    if (!file.existsSync()) return null;
    final stat = file.statSync();
    if (stat.size <= 0 || stat.size > maxImageAttachmentBytes) return null;
    final bytes = file.readAsBytesSync();
    return bytes.isEmpty ? null : bytes;
  } on Object {
    // Clipboard does not contain a readable image or osascript failed.
    return null;
  } finally {
    bestEffortSync(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });
  }
}

List<int>? _extractBytes(Object? raw) {
  if (raw is List<int>) return raw;
  if (raw is String && raw.isNotEmpty) return raw.codeUnits;
  return null;
}
