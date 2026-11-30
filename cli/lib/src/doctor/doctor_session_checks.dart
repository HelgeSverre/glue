/// Session-store health checks: the store layout, `meta.json` shape, the
/// conversation log, and leftover temp files.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:glue/src/doctor/doctor.dart';

void checkSessions(List<DoctorFinding> findings, String sessionsDir) {
  final dir = Directory(sessionsDir);
  if (!dir.existsSync()) return;

  final sessionDirs = dir.listSync().whereType<Directory>().toList();
  addFinding(
    findings,
    'Sessions',
    DoctorSeverity.ok,
    'scanned ${sessionDirs.length} session directories',
    path: sessionsDir,
  );

  for (final sessionDir in sessionDirs) {
    final metaPath = p.join(sessionDir.path, 'meta.json');
    final conversationPath = p.join(sessionDir.path, 'conversation.jsonl');
    _checkSessionMeta(findings, metaPath);
    _checkConversationJsonl(findings, conversationPath);
  }
}

void _checkSessionMeta(List<DoctorFinding> findings, String path) {
  if (!File(path).existsSync()) {
    addFinding(
      findings,
      'Sessions',
      DoctorSeverity.error,
      'meta.json missing',
      path: path,
    );
    return;
  }
  final decoded = parseJsonObject(findings, 'Sessions', path);
  if (decoded == null) return;
  for (final key in ['id', 'cwd', 'start_time']) {
    if (!decoded.containsKey(key)) {
      addFinding(
        findings,
        'Sessions',
        DoctorSeverity.error,
        'meta.json missing required key "$key"',
        path: path,
      );
      return;
    }
  }
}

void _checkConversationJsonl(List<DoctorFinding> findings, String path) {
  final file = File(path);
  if (!file.existsSync()) {
    addFinding(
      findings,
      'Sessions',
      DoctorSeverity.info,
      'conversation.jsonl missing',
      path: path,
    );
    return;
  }
  final lines = file.readAsLinesSync();
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i].trim();
    if (line.isEmpty) continue;
    try {
      final decoded = jsonDecode(line);
      if (decoded is! Map) {
        addFinding(
          findings,
          'Sessions',
          DoctorSeverity.error,
          'conversation.jsonl line ${i + 1} is not an object',
          path: path,
        );
        return;
      }
      if (!decoded.containsKey('type')) {
        addFinding(
          findings,
          'Sessions',
          DoctorSeverity.error,
          'conversation.jsonl line ${i + 1} missing type',
          path: path,
        );
        return;
      }
    } on Object catch (e) {
      addFinding(
        findings,
        'Sessions',
        DoctorSeverity.error,
        'conversation.jsonl line ${i + 1} parse failed: $e',
        path: path,
      );
      return;
    }
  }
}

void checkTmpFiles(List<DoctorFinding> findings, String glueDir) {
  final dir = Directory(glueDir);
  if (!dir.existsSync()) return;
  for (final entry in dir.listSync(recursive: true)) {
    if (!entry.path.endsWith('.tmp')) continue;
    addFinding(
      findings,
      'Filesystem',
      DoctorSeverity.warning,
      'orphaned tmp file',
      path: entry.path,
    );
  }
}
