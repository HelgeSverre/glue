import 'dart:io';

import 'package:glue_core/glue_core.dart';

/// Expands a leading `~`, `~/`, or `~\` (Windows) in [path] using the
/// ambient process environment.
///
/// This is the *environment-derived* variant of [expandTildePath]: callers
/// that already hold an environment map should call `expandTildePath`
/// directly so the result is deterministic. Both share one implementation.
String expandUserPath(String path, {String? home}) {
  final resolved =
      home ??
      Platform.environment['HOME'] ??
      Platform.environment['USERPROFILE'] ??
      '';
  return expandTildePath(path, home: resolved);
}
