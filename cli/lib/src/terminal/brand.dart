/// Shared brand, severity markers, headers, and message helpers used across
/// the Glue CLI surface (`catalog`, `doctor`, `acp`, `web`, `session`, `mcp`,
/// `config`, `setup`, `trace`, `completions`).
///
/// All glyphs route through `styledOrPlain(..., ansiEnabled: ...)` so they
/// collapse to plain Unicode glyphs (`●`, `✓`, `·`, `!`, `✗`) when the target
/// stream is not a TTY or `NO_COLOR` is set — never emitting raw ANSI escapes
/// and never erasing glyphs on piped output.
library;

import 'package:glue/src/terminal/tty_style.dart';

/// Brand dot used as a leading glyph in section headers (e.g.
/// `● Glue catalog`). The RGB matches the brand yellow elsewhere in the
/// product (favicon, OG images).
String brandDotFor({bool? ansiEnabled}) =>
    styledOrPlain('●', (s) => s.rgb(250, 204, 21), ansiEnabled: ansiEnabled);

/// Severity markers used by status-line output. Shape and color match
/// `doctor` so every command reads as a sibling surface.
String markerOkFor({bool? ansiEnabled}) =>
    styledOrPlain('✓', (s) => s.green, ansiEnabled: ansiEnabled);

String markerInfoFor({bool? ansiEnabled}) =>
    styledOrPlain('·', (s) => s.gray, ansiEnabled: ansiEnabled);

String markerWarnFor({bool? ansiEnabled}) =>
    styledOrPlain('!', (s) => s.yellow, ansiEnabled: ansiEnabled);

String markerErrorFor({bool? ansiEnabled}) =>
    styledOrPlain('✗', (s) => s.red, ansiEnabled: ansiEnabled);

/// Convenience getters bound to [stdoutSupportsAnsi] for stdout call sites.
String get brandDot => brandDotFor();
String get markerOk => markerOkFor();
String get markerInfo => markerInfoFor();
String get markerWarn => markerWarnFor();
String get markerError => markerErrorFor();

/// Renders a canonical top-level CLI header: `● <Bold Title>  <gray meta>`.
String cliHeader(String title, {String? meta, bool? ansiEnabled}) {
  final dot = brandDotFor(ansiEnabled: ansiEnabled);
  final boldTitle = styledOrPlain(
    title,
    (s) => s.bold,
    ansiEnabled: ansiEnabled,
  );
  if (meta == null || meta.isEmpty) return '$dot $boldTitle';
  final styledMeta = styledOrPlain(
    meta,
    (s) => s.gray,
    ansiEnabled: ansiEnabled,
  );
  return '$dot $boldTitle  $styledMeta';
}

/// Renders a single-line success confirmation (`✓ <message>  <gray detail>`).
String cliOk(String message, {String? detail, bool? ansiEnabled}) {
  final marker = markerOkFor(ansiEnabled: ansiEnabled);
  if (detail == null || detail.isEmpty) return '$marker $message';
  final styledDetail = styledOrPlain(
    detail,
    (s) => s.gray,
    ansiEnabled: ansiEnabled,
  );
  return '$marker $message  $styledDetail';
}

/// Renders a single-line warning (`! <message>  <gray detail>`).
String cliWarn(String message, {String? detail, bool? ansiEnabled}) {
  final marker = markerWarnFor(ansiEnabled: ansiEnabled);
  if (detail == null || detail.isEmpty) return '$marker $message';
  final styledDetail = styledOrPlain(
    detail,
    (s) => s.gray,
    ansiEnabled: ansiEnabled,
  );
  return '$marker $message  $styledDetail';
}

/// Renders a single-line error (`✗ <message>  <gray detail>`).
String cliError(String message, {String? detail, bool? ansiEnabled}) {
  final marker = markerErrorFor(ansiEnabled: ansiEnabled);
  if (detail == null || detail.isEmpty) return '$marker $message';
  final styledDetail = styledOrPlain(
    detail,
    (s) => s.gray,
    ansiEnabled: ansiEnabled,
  );
  return '$marker $message  $styledDetail';
}

/// Renders a 2-space indented muted follow-up hint line.
String cliHint(String text, {bool? ansiEnabled}) =>
    '  ${styledOrPlain(text, (s) => s.gray, ansiEnabled: ansiEnabled)}';
