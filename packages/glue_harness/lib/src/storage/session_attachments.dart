/// Content-addressed sidecar storage for binary session image attachments.
///
/// Images attached to `user_message` turns (from TUI `/paste` / `⌘V` / `@image`
/// or Web UI paste / drop / picker) are written once under
/// `<sessionDir>/attachments/<sha256>.<ext>` with owner-only permissions, while
/// `conversation.jsonl` keeps lightweight metadata + relative path references.
///
/// Keeping blobs out of `conversation.jsonl` keeps session listing, full-text
/// search, and replay fast while letting:
/// - `glue web` serve attachments over authenticated HTTP,
/// - `glue --resume` / fork rehydrate `ImagePart`s into LLM history + TUI previews,
/// - `/share` inline attachments as self-contained base64 `data:` URIs in HTML.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/src/storage/file_utils.dart';
import 'package:path/path.dart' as p;

/// Strict allow-list of raster image MIME types accepted for storage, Web UI
/// serving, and `/share` HTML embedding. SVG is deliberately excluded to avoid
/// active script payloads in shared HTML transcripts.
const Set<String> sessionAllowedImageMimeTypes = {
  'image/png',
  'image/jpeg',
  'image/webp',
  'image/gif',
};

/// Maximum single image attachment size persisted per session (10 MiB).
const int sessionMaxImageAttachmentBytes = 10 * 1024 * 1024;

/// Relative subdirectory inside a session folder holding image blobs.
const String sessionAttachmentsDirName = 'attachments';

final RegExp _safeAttachmentFilenameRe = RegExp(
  r'^[0-9a-f]{64}\.(png|jpg|webp|gif)$',
);

/// Canonicalises an image MIME type string (lower-cased, parameter-stripped,
/// `image/jpg` mapped to `image/jpeg`).
String normalizeSessionImageMimeType(String mimeType) {
  final clean = mimeType.split(';').first.trim().toLowerCase();
  return clean == 'image/jpg' ? 'image/jpeg' : clean;
}

/// File extension (`png`, `jpg`, `webp`, `gif`) for an allow-listed MIME type,
/// or `null` if unsupported.
String? extensionForSessionImageMime(String mimeType) =>
    switch (normalizeSessionImageMimeType(mimeType)) {
      'image/png' => 'png',
      'image/jpeg' => 'jpg',
      'image/webp' => 'webp',
      'image/gif' => 'gif',
      _ => null,
    };

/// MIME type inferred from a validated attachment filename (`<sha256>.<ext>`),
/// or `null` when [filename] is not a valid attachment filename.
String? mimeTypeForAttachmentFilename(String filename) {
  if (!SessionAttachmentStore.isSafeFilename(filename)) return null;
  final ext = p.extension(filename).toLowerCase();
  return switch (ext) {
    '.png' => 'image/png',
    '.jpg' => 'image/jpeg',
    '.webp' => 'image/webp',
    '.gif' => 'image/gif',
    _ => null,
  };
}

/// Persisted metadata and relative blob pointer for one image attached to a
/// `user_message` event in `conversation.jsonl`.
class SessionImageAttachment {
  const SessionImageAttachment({
    required this.name,
    required this.mimeType,
    this.id,
    this.path,
    this.bytes,
    this.width,
    this.height,
  });

  /// Display filename (e.g. `'clipboard.png'`, `'screenshot.png'`).
  final String name;

  /// Canonical MIME type (e.g. `'image/png'`).
  final String mimeType;

  /// Lowercase 64-character SHA-256 hex digest when backed by a sidecar blob.
  final String? id;

  /// Session-relative POSIX path (`attachments/<sha256>.<ext>`), or `null` for
  /// legacy metadata-only rows that predate blob persistence.
  final String? path;

  /// Byte size of the raw image payload.
  final int? bytes;

  /// Pixel width sniffed from the image header, if available.
  final int? width;

  /// Pixel height sniffed from the image header, if available.
  final int? height;

  /// Safe `<sha256>.<ext>` basename when [path] is a valid sidecar reference,
  /// or `null` otherwise.
  String? get filename {
    final rel = path;
    if (rel == null || !SessionAttachmentStore.isValidRelativePath(rel)) {
      return null;
    }
    return rel.substring(sessionAttachmentsDirName.length + 1);
  }

  /// Serialises to canonical `conversation.jsonl` v1 format (snake_case).
  Map<String, Object?> toJson() => {
    if (id != null && id!.isNotEmpty) 'id': id,
    if (path != null && path!.isNotEmpty) 'path': path,
    'name': name,
    if (mimeType.isNotEmpty) 'mime_type': mimeType,
    if (bytes != null && bytes! >= 0) 'bytes': bytes,
    if (width != null && width! > 0) 'width': width,
    if (height != null && height! > 0) 'height': height,
  };

  /// Parses an entry from `conversation.jsonl`, supporting both canonical
  /// `mime_type` and legacy Web UI camelCase `mimeType`.
  static SessionImageAttachment? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final rawName = (raw['name'] as String? ?? '').trim();
    final rawMime = ((raw['mime_type'] ?? raw['mimeType']) as String? ?? '')
        .trim();
    final normalizedMime = rawMime.isEmpty
        ? ''
        : normalizeSessionImageMimeType(rawMime);
    if (rawName.isEmpty && normalizedMime.isEmpty) return null;

    final rawPath = (raw['path'] as String? ?? '').trim();
    final validPath = SessionAttachmentStore.isValidRelativePath(rawPath)
        ? rawPath
        : null;
    final rawId = (raw['id'] as String? ?? '').trim().toLowerCase();
    final validId = RegExp(r'^[0-9a-f]{64}$').hasMatch(rawId) ? rawId : null;

    final bytes = raw['bytes'] is int && (raw['bytes'] as int) >= 0
        ? raw['bytes'] as int
        : null;
    final width = raw['width'] is int && (raw['width'] as int) > 0
        ? raw['width'] as int
        : null;
    final height = raw['height'] is int && (raw['height'] as int) > 0
        ? raw['height'] as int
        : null;

    return SessionImageAttachment(
      name: rawName.isNotEmpty ? rawName : 'image',
      mimeType: normalizedMime,
      id: validId,
      path: validPath,
      bytes: bytes,
      width: width,
      height: height,
    );
  }

  /// Parses a list of attachments from an event's `images` field.
  static List<SessionImageAttachment> listFromEvent(Object? raw) {
    if (raw is! List) return const [];
    final out = <SessionImageAttachment>[];
    for (final item in raw) {
      final parsed = tryFromJson(item);
      if (parsed != null) out.add(parsed);
    }
    return out;
  }
}

/// Read/write operations for content-addressed image sidecars under
/// `<sessionDir>/attachments/`.
abstract final class SessionAttachmentStore {
  /// Whether [filename] is a strict `<64-hex-sha256>.<ext>` attachment name.
  static bool isSafeFilename(String filename) =>
      _safeAttachmentFilenameRe.hasMatch(filename);

  /// Whether [relativePath] is a safe `attachments/<sha256>.<ext>` pointer.
  static bool isValidRelativePath(String relativePath) {
    const prefix = '$sessionAttachmentsDirName/';
    if (!relativePath.startsWith(prefix)) return false;
    return isSafeFilename(relativePath.substring(prefix.length));
  }

  /// Saves [bytes] into `<sessionDir>/attachments/<sha256>.<ext>` (deduplicated
  /// by content hash) and returns its persisted [SessionImageAttachment].
  ///
  /// Returns `null` if [bytes] is empty, exceeds
  /// [sessionMaxImageAttachmentBytes], or [mimeType] is not in
  /// [sessionAllowedImageMimeTypes].
  static SessionImageAttachment? save({
    required String sessionDir,
    required List<int> bytes,
    required String mimeType,
    String? name,
  }) {
    final normalizedMime = normalizeSessionImageMimeType(mimeType);
    final ext = extensionForSessionImageMime(normalizedMime);
    if (ext == null ||
        bytes.isEmpty ||
        bytes.length > sessionMaxImageAttachmentBytes) {
      return null;
    }

    final digest = sha256.convert(bytes).toString();
    final filename = '$digest.$ext';
    final relativePath = '$sessionAttachmentsDirName/$filename';
    final dirPath = p.join(sessionDir, sessionAttachmentsDirName);
    final dir = Directory(dirPath);
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
      _chmod(dirPath, '700');
    }

    final targetPath = p.join(dirPath, filename);
    final targetFile = File(targetPath);
    if (!targetFile.existsSync()) {
      atomicWriteBytes(targetFile, bytes);
    }

    final dims = sniffImageHeaderDimensions(bytes, mimeType: normalizedMime);
    final cleanName = (name ?? '').trim();
    return SessionImageAttachment(
      id: digest,
      path: relativePath,
      name: cleanName.isNotEmpty ? cleanName : 'image.$ext',
      mimeType: normalizedMime,
      bytes: bytes.length,
      width: dims?.width,
      height: dims?.height,
    );
  }

  /// Reads raw bytes for a validated [relativePath] (`attachments/<sha256>.<ext>`)
  /// inside [sessionDir], or returns `null` if invalid, missing, or oversized.
  static Uint8List? readBytes({
    required String sessionDir,
    required String relativePath,
  }) {
    if (!isValidRelativePath(relativePath)) return null;
    final filename = relativePath.substring(
      sessionAttachmentsDirName.length + 1,
    );
    return readBytesByFilename(sessionDir: sessionDir, filename: filename);
  }

  /// Reads raw bytes for a validated `<sha256>.<ext>` [filename] inside
  /// `<sessionDir>/attachments/`, or returns `null` if invalid/missing.
  static Uint8List? readBytesByFilename({
    required String sessionDir,
    required String filename,
  }) {
    if (!isSafeFilename(filename)) return null;
    final file = File(p.join(sessionDir, sessionAttachmentsDirName, filename));
    if (!file.existsSync()) return null;
    final len = file.lengthSync();
    if (len <= 0 || len > sessionMaxImageAttachmentBytes) return null;
    return file.readAsBytesSync();
  }

  /// Builds an RFC 2397 `data:<mime>;base64,...` URI for [attachment] if its
  /// MIME type is allow-listed and its blob exists on disk, or `null`.
  static String? toDataUri({
    required String sessionDir,
    required SessionImageAttachment attachment,
  }) {
    final rel = attachment.path;
    if (rel == null) return null;
    final mime = normalizeSessionImageMimeType(attachment.mimeType);
    if (!sessionAllowedImageMimeTypes.contains(mime)) return null;
    final bytes = readBytes(sessionDir: sessionDir, relativePath: rel);
    if (bytes == null) return null;
    return 'data:$mime;base64,${base64Encode(bytes)}';
  }

  /// Loads persisted `ImagePart`s for all readable attachments in [attachments].
  static List<ImagePart> loadImageParts({
    required String sessionDir,
    required List<SessionImageAttachment> attachments,
  }) {
    if (attachments.isEmpty) return const [];
    final parts = <ImagePart>[];
    for (final att in attachments) {
      final rel = att.path;
      if (rel == null) continue;
      final mime = normalizeSessionImageMimeType(att.mimeType);
      if (!sessionAllowedImageMimeTypes.contains(mime)) continue;
      final bytes = readBytes(sessionDir: sessionDir, relativePath: rel);
      if (bytes == null) continue;
      parts.add(ImagePart(bytes: bytes, mimeType: mime));
    }
    return parts;
  }

  /// Copies every attachment referenced by `user_message` rows in [events]
  /// from [sourceSessionDir] into [targetSessionDir] so forked sessions remain
  /// independent even if the parent session is later deleted.
  static void copyReferencedAttachments({
    required String sourceSessionDir,
    required String targetSessionDir,
    required Iterable<Map<String, dynamic>> events,
  }) {
    final filenames = <String>{};
    for (final event in events) {
      if (event['type'] != 'user_message') continue;
      for (final att in SessionImageAttachment.listFromEvent(event['images'])) {
        final fn = att.filename;
        if (fn != null) filenames.add(fn);
      }
    }
    if (filenames.isEmpty) return;

    final dstDirPath = p.join(targetSessionDir, sessionAttachmentsDirName);
    var dirCreated = false;
    for (final filename in filenames) {
      final src = File(
        p.join(sourceSessionDir, sessionAttachmentsDirName, filename),
      );
      if (!src.existsSync()) continue;
      if (!dirCreated) {
        final dir = Directory(dstDirPath);
        if (!dir.existsSync()) {
          dir.createSync(recursive: true);
          _chmod(dstDirPath, '700');
        }
        dirCreated = true;
      }
      final dst = File(p.join(dstDirPath, filename));
      if (!dst.existsSync()) {
        src.copySync(dst.path);
        _chmod(dst.path, '600');
      }
    }
  }

  static void _chmod(String path, String mode) {
    if (Platform.isWindows) return;
    bestEffortSync(() => Process.runSync('chmod', [mode, path]));
  }
}

/// Sniffs pixel dimensions `(width, height)` from PNG, JPEG, GIF, or WebP
/// header bytes without external dependencies.
({int width, int height})? sniffImageHeaderDimensions(
  List<int> bytes, {
  String? mimeType,
}) {
  if (bytes.length < 10) return null;
  final hint = mimeType == null
      ? null
      : normalizeSessionImageMimeType(mimeType);
  if (hint != null) {
    final hinted = switch (hint) {
      'image/png' => _sniffPng(bytes),
      'image/jpeg' => _sniffJpeg(bytes),
      'image/gif' => _sniffGif(bytes),
      'image/webp' => _sniffWebp(bytes),
      _ => null,
    };
    if (hinted != null) return hinted;
  }
  return _sniffPng(bytes) ??
      _sniffJpeg(bytes) ??
      _sniffGif(bytes) ??
      _sniffWebp(bytes);
}

bool _hasAscii(List<int> b, int o, String s) {
  if (o + s.length > b.length) return false;
  for (var i = 0; i < s.length; i++) {
    if ((b[o + i] & 0xFF) != s.codeUnitAt(i)) return false;
  }
  return true;
}

int _u16be(List<int> b, int o) => ((b[o] & 0xFF) << 8) | (b[o + 1] & 0xFF);
int _u16le(List<int> b, int o) => (b[o] & 0xFF) | ((b[o + 1] & 0xFF) << 8);
int _u32be(List<int> b, int o) =>
    ((b[o] & 0xFF) << 24) |
    ((b[o + 1] & 0xFF) << 16) |
    ((b[o + 2] & 0xFF) << 8) |
    (b[o + 3] & 0xFF);

({int width, int height})? _sniffPng(List<int> b) {
  if (b.length < 24 ||
      (b[0] & 0xFF) != 0x89 ||
      !_hasAscii(b, 1, 'PNG\r\n\x1A\n') ||
      !_hasAscii(b, 12, 'IHDR')) {
    return null;
  }
  final w = _u32be(b, 16);
  final h = _u32be(b, 20);
  return w > 0 && h > 0 ? (width: w, height: h) : null;
}

({int width, int height})? _sniffGif(List<int> b) {
  if (b.length < 10 ||
      (!_hasAscii(b, 0, 'GIF87a') && !_hasAscii(b, 0, 'GIF89a'))) {
    return null;
  }
  final w = _u16le(b, 6);
  final h = _u16le(b, 8);
  return w > 0 && h > 0 ? (width: w, height: h) : null;
}

({int width, int height})? _sniffWebp(List<int> b) {
  if (b.length < 25 || !_hasAscii(b, 0, 'RIFF') || !_hasAscii(b, 8, 'WEBP')) {
    return null;
  }
  if (_hasAscii(b, 12, 'VP8X') && b.length >= 30) {
    final w = (b[24] | (b[25] << 8) | (b[26] << 16)) + 1;
    final h = (b[27] | (b[28] << 8) | (b[29] << 16)) + 1;
    return w > 0 && h > 0 ? (width: w, height: h) : null;
  }
  if (_hasAscii(b, 12, 'VP8L') && b[20] == 0x2F) {
    final bits = b[21] | (b[22] << 8) | (b[23] << 16) | (b[24] << 24);
    final w = (bits & 0x3FFF) + 1;
    final h = ((bits >> 14) & 0x3FFF) + 1;
    return w > 0 && h > 0 ? (width: w, height: h) : null;
  }
  if (_hasAscii(b, 12, 'VP8 ') &&
      b.length >= 30 &&
      (b[20] & 0x01) == 0 &&
      (b[23] & 0xFF) == 0x9D &&
      (b[24] & 0xFF) == 0x01 &&
      (b[25] & 0xFF) == 0x2A) {
    final w = _u16le(b, 26) & 0x3FFF;
    final h = _u16le(b, 28) & 0x3FFF;
    return w > 0 && h > 0 ? (width: w, height: h) : null;
  }
  return null;
}

({int width, int height})? _sniffJpeg(List<int> b) {
  if (b.length < 4 || b[0] != 0xFF || b[1] != 0xD8) return null;
  for (var o = 2; o < b.length;) {
    if (b[o] != 0xFF) return null;
    while (o < b.length && b[o] == 0xFF) {
      o++;
    }
    if (o >= b.length) return null;
    final m = b[o++];
    if (m == 0xD9 || m == 0xDA) return null;
    if (m == 0x01 || m == 0xD8 || (m >= 0xD0 && m <= 0xD7)) continue;
    if (o + 2 > b.length) return null;
    final len = _u16be(b, o);
    if (len < 2 || o + len > b.length) return null;
    final isSof =
        (m >= 0xC0 && m <= 0xC3) ||
        (m >= 0xC5 && m <= 0xC7) ||
        (m >= 0xC9 && m <= 0xCB) ||
        (m >= 0xCD && m <= 0xCF);
    if (isSof) {
      if (len < 7) return null;
      final h = _u16be(b, o + 3);
      final w = _u16be(b, o + 5);
      return w > 0 && h > 0 ? (width: w, height: h) : null;
    }
    o += len;
  }
  return null;
}
