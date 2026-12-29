/// Renders the initial interactive TUI banner, including immediate startup
/// diagnostics (such as missing credentials for the configured active model)
/// so users see remediation guidance before typing their first prompt.
library;

import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';

String buildStartupBanner({
  required String modelId,
  required String shortenedCwd,
  GlueConfig? config,
  LlmClient? llm,
}) {
  final buf = StringBuffer()
    ..writeln('\x1b[33m◆\x1b[0m Glue v${AppConstants.version} — $modelId')
    ..writeln('Working directory: $shortenedCwd')
    ..write('Type /help for commands.');

  if (llm is UnconfiguredLlmClient) {
    buf
      ..writeln()
      ..writeln()
      ..write('\x1b[33m!\x1b[0m ${llm.remediationMessage}');
  } else if (config != null) {
    try {
      final warning = config.activeCredentialWarning();
      if (warning != null) {
        buf
          ..writeln()
          ..writeln()
          ..write('\x1b[33m!\x1b[0m $warning');
      }
    } on ConfigError {
      // Config errors are already surfaced by the caller when applicable.
    }
  }

  return buf.toString();
}

/// Formats the shutdown notice emitted after saving a cloud runtime's workspace
/// diff to disk.
String formatRuntimePatchNotice({
  required String patchPath,
  required String format,
  required bool truncated,
  required int originalBytes,
  required int capBytes,
}) {
  if (truncated) {
    return '\n\x1b[33m◆\x1b[0m Runtime workspace diff was $originalBytes '
        'bytes (cap: $capBytes); truncated copy saved to $patchPath.truncated';
  }
  final applyHint = format == 'format-patch'
      ? 'apply with: git am --3way $patchPath'
      : 'apply with: git apply $patchPath';
  return '\n\x1b[36m◆\x1b[0m Runtime workspace diff saved to $patchPath\n'
      '  $applyHint';
}
