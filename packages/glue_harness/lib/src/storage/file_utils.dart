import 'dart:io';

import 'package:glue_core/glue_core.dart';

/// Atomically replaces [file]'s contents: writes a sibling `.tmp` (flushed to
/// disk so a crash can't leave a torn file), then renames it over [file].
///
/// On non-Windows the temp file is restricted to owner (0600) *before* the
/// rename, so the final file is never briefly world-readable (mirrors the
/// atomic-write-then-chmod pattern in `credential_store`). L3 / M12.
void atomicWrite(File file, String content) {
  file.parent.createSync(recursive: true);
  final tmp = File('${file.path}.tmp');
  tmp.writeAsStringSync(content, flush: true);
  _finalizeAtomicTemp(tmp, file);
}

/// Binary sibling of [atomicWrite] for persisting attachment blobs safely
/// without torn writes or briefly world-readable files.
void atomicWriteBytes(File file, List<int> bytes) {
  file.parent.createSync(recursive: true);
  final tmp = File('${file.path}.tmp');
  tmp.writeAsBytesSync(bytes, flush: true);
  _finalizeAtomicTemp(tmp, file);
}

void _finalizeAtomicTemp(File tmp, File target) {
  if (!Platform.isWindows) {
    bestEffortSync(() => Process.runSync('chmod', ['600', tmp.path]));
  }
  if (Platform.isWindows && target.existsSync()) {
    target.deleteSync();
  }
  tmp.renameSync(target.path);
}
