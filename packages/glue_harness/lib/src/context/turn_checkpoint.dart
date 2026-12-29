import 'dart:io';

import 'package:glue_core/glue_core.dart';
import 'package:glue_strategies/glue_strategies.dart';
import 'package:path/path.dart' as p;

/// Pre-edit snapshot of a single file captured before a turn first modifies it.
class FileSnapshot {
  const FileSnapshot({
    required this.path,
    required this.existedBefore,
    this.previousContent = '',
  });

  /// Normalized workspace path for the file.
  final String path;

  /// Whether the file existed prior to the turn's first edit to [path].
  final bool existedBefore;

  /// Full UTF-8 content before the turn's first edit. Always empty when
  /// [existedBefore] is `false`.
  final String previousContent;

  Map<String, Object?> toJson() => <String, Object?>{
    'path': path,
    'existedBefore': existedBefore,
  };
}

/// Immutable checkpoint capturing the pre-turn state of every file edited
/// during a single user turn.
class TurnCheckpoint {
  TurnCheckpoint({
    required this.id,
    required this.userMessageIndex,
    required this.label,
    required this.timestamp,
    required Map<String, FileSnapshot> files,
  }) : files = Map<String, FileSnapshot>.unmodifiable(files);

  /// 1-based sequential checkpoint identifier within the active session.
  final int id;

  /// 0-based index into `AgentCore.conversation` of the user message that
  /// initiated the turn.
  final int userMessageIndex;

  /// Concise single-line preview of the user prompt (trimmed and capped at 80
  /// characters).
  final String label;

  /// Time at which the turn's checkpoint was committed.
  final DateTime timestamp;

  /// Unmodifiable map of normalized file path to its first pre-edit snapshot
  /// in this turn.
  final Map<String, FileSnapshot> files;

  /// Number of distinct files touched by this turn.
  int get fileCount => files.length;

  /// JSON-serializable summary for Web UI / API consumers.
  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'userMessageIndex': userMessageIndex,
    'label': label,
    'timestamp': timestamp.toUtc().toIso8601String(),
    'files': [for (final snapshot in files.values) snapshot.toJson()],
  };
}

/// Outcome of rewinding workspace files back to a target [TurnCheckpoint].
class RewindResult {
  RewindResult({
    required this.targetCheckpoint,
    required this.checkpointsRewound,
    required List<String> restoredFiles,
    required List<String> deletedFiles,
    required List<String> errors,
  }) : restoredFiles = List<String>.unmodifiable(restoredFiles),
       deletedFiles = List<String>.unmodifiable(deletedFiles),
       errors = List<String>.unmodifiable(errors);

  /// The oldest checkpoint included in the rewind operation.
  final TurnCheckpoint targetCheckpoint;

  /// Number of checkpoints (turns) rolled back, inclusive of
  /// [targetCheckpoint].
  final int checkpointsRewound;

  /// Paths of pre-existing files restored to their pre-turn contents.
  final List<String> restoredFiles;

  /// Paths of newly created files removed during rewind.
  final List<String> deletedFiles;

  /// Per-file filesystem errors encountered without aborting remaining files.
  final List<String> errors;

  bool get hasErrors => errors.isNotEmpty;

  int get totalChangedFiles => restoredFiles.length + deletedFiles.length;

  /// Formats this rewind result as structured meta text compatible with Glue's
  /// `BlockRenderer.renderSystem` (`✓` / `!` / `·` markers) and Web UI rows.
  String formatSummary() {
    final glyph = hasErrors ? '!' : '✓';
    final turnsText =
        '$checkpointsRewound turn${checkpointsRewound == 1 ? '' : 's'}';
    final changeParts = <String>[];
    if (restoredFiles.isNotEmpty) {
      changeParts.add(
        '${restoredFiles.length} '
        '${restoredFiles.length == 1 ? 'file' : 'files'} restored',
      );
    }
    if (deletedFiles.isNotEmpty) {
      changeParts.add(
        '${deletedFiles.length} '
        '${deletedFiles.length == 1 ? 'file' : 'files'} deleted',
      );
    }
    if (changeParts.isEmpty) {
      changeParts.add('0 files changed');
    }
    if (hasErrors) {
      changeParts.add('${errors.length} error${errors.length == 1 ? '' : 's'}');
    }

    final header =
        '$glyph Rewound to checkpoint #${targetCheckpoint.id} '
        '($turnsText · ${changeParts.join(', ')})';
    final lines = <String>[header];

    for (final path in restoredFiles) {
      lines.add('  · restored  $path');
    }
    for (final path in deletedFiles) {
      lines.add('  · deleted   $path');
    }
    for (final error in errors) {
      lines.add('  ! $error');
    }

    return lines.join('\n');
  }
}

/// Durable in-memory per-turn file-edit checkpoint & rewind engine.
///
/// Captures pre-turn file snapshots directly from tool results that carry
/// `metadata['diff']` (`WriteFileTool`, `EditFileTool`, and deferred `CallTool`
/// invocations forwarding their metadata). Multiple edits to the same file
/// within a turn preserve the first pre-turn snapshot so rewinding restores
/// the exact pre-turn workspace state.
class TurnCheckpointTracker {
  TurnCheckpointTracker({
    this.maxCheckpoints = defaultMaxCheckpoints,
    DateTime Function()? clock,
  }) : assert(maxCheckpoints > 0, 'maxCheckpoints must be positive'),
       _clock = clock ?? DateTime.now;

  static const int defaultMaxCheckpoints = 50;
  static const int _maxLabelChars = 80;

  /// Maximum number of turn checkpoints retained in memory (oldest trimmed).
  final int maxCheckpoints;

  final DateTime Function() _clock;
  final List<TurnCheckpoint> _checkpoints = <TurnCheckpoint>[];
  int _nextId = 1;

  bool _turnActive = false;
  int _pendingUserMessageIndex = 0;
  String _pendingLabel = '';
  final Map<String, FileSnapshot> _pendingFiles = <String, FileSnapshot>{};

  /// Unmodifiable chronological list of committed checkpoints.
  List<TurnCheckpoint> get checkpoints =>
      List<TurnCheckpoint>.unmodifiable(_checkpoints);

  bool get isEmpty => _checkpoints.isEmpty;

  bool get isNotEmpty => _checkpoints.isNotEmpty;

  int get length => _checkpoints.length;

  /// Most recent committed checkpoint, or `null` if none exist.
  TurnCheckpoint? get latest => _checkpoints.isEmpty ? null : _checkpoints.last;

  /// Looks up a committed checkpoint by its 1-based [checkpointId].
  TurnCheckpoint? findById(int checkpointId) {
    for (final checkpoint in _checkpoints) {
      if (checkpoint.id == checkpointId) return checkpoint;
    }
    return null;
  }

  /// Begins tracking file edits for a new user turn.
  void beginTurn({required int userMessageIndex, required String label}) {
    _turnActive = true;
    _pendingUserMessageIndex = userMessageIndex;
    _pendingLabel = _formatLabel(label);
    _pendingFiles.clear();
  }

  /// Inspects a completed [ToolResult] and captures the pre-edit snapshot when
  /// the tool succeeded and emitted structured `diff` metadata.
  ///
  /// Only the first edit to a given normalized path within the active turn is
  /// recorded so subsequent edits never overwrite the true pre-turn snapshot.
  void recordToolResult(ToolResult result) {
    if (!_turnActive || !result.success) return;

    final diff = result.metadata['diff'];
    if (diff is! Map<Object?, Object?>) return;

    final rawPath = diff['path'];
    final oldText = diff['old_text'];
    if (rawPath is! String || oldText is! String) return;

    final normalizedPath = _normalizePath(rawPath);
    if (normalizedPath.isEmpty) return;

    if (_pendingFiles.containsKey(normalizedPath)) return;

    final isNewFile = result.metadata['is_new_file'] == true;
    _pendingFiles[normalizedPath] = FileSnapshot(
      path: normalizedPath,
      existedBefore: !isNewFile,
      previousContent: isNewFile ? '' : oldText,
    );
  }

  /// Finalizes the active turn.
  ///
  /// If at least one file was touched, creates and stores a [TurnCheckpoint]
  /// (trimming the oldest entries when exceeding [maxCheckpoints]), clears
  /// pending state, and returns the committed checkpoint. Otherwise clears
  /// pending state and returns `null`. Calling [commitTurn] again after a turn
  /// has already been committed is a safe no-op returning `null`.
  TurnCheckpoint? commitTurn() {
    final wasActive = _turnActive;
    _turnActive = false;

    if (!wasActive || _pendingFiles.isEmpty) {
      _pendingFiles.clear();
      return null;
    }

    final checkpoint = TurnCheckpoint(
      id: _nextId++,
      userMessageIndex: _pendingUserMessageIndex,
      label: _pendingLabel,
      timestamp: _clock(),
      files: Map<String, FileSnapshot>.from(_pendingFiles),
    );
    _pendingFiles.clear();

    _checkpoints.add(checkpoint);
    if (_checkpoints.length > maxCheckpoints) {
      _checkpoints.removeRange(0, _checkpoints.length - maxCheckpoints);
    }
    return checkpoint;
  }

  /// Resets all committed checkpoints, pending turn state, and ID sequence.
  void clear() {
    _checkpoints.clear();
    _nextId = 1;
    _turnActive = false;
    _pendingUserMessageIndex = 0;
    _pendingLabel = '';
    _pendingFiles.clear();
  }

  /// Rewinds all file edits from the newest checkpoint back through
  /// [checkpointId] inclusive, restoring modified files and removing newly
  /// created files.
  ///
  /// Throws [ArgumentError] if [checkpointId] does not match a stored
  /// checkpoint. Per-file filesystem failures are recorded in
  /// [RewindResult.errors] without aborting the remaining restores. On
  /// completion, all checkpoints with `id >= checkpointId` are removed from
  /// [checkpoints].
  ///
  /// For non-local [Workspace] implementations (which do not expose a delete
  /// primitive on [Workspace]), callers may supply [deleteFile] to remove
  /// newly created files.
  Future<RewindResult> rewindToCheckpoint(
    int checkpointId,
    Workspace workspace, {
    Future<void> Function(String path)? deleteFile,
  }) async {
    final targetIndex = _checkpoints.indexWhere((c) => c.id == checkpointId);
    if (targetIndex == -1) {
      throw ArgumentError.value(
        checkpointId,
        'checkpointId',
        'Checkpoint not found',
      );
    }

    final targetCheckpoint = _checkpoints[targetIndex];
    final checkpointsRewound = _checkpoints.length - targetIndex;

    // Walk backwards from newest through targetIndex inclusive so that for
    // any file touched across multiple turns we retain its earliest pre-turn
    // snapshot in the rewound range.
    final mergedSnapshots = <String, FileSnapshot>{};
    for (var i = _checkpoints.length - 1; i >= targetIndex; i--) {
      for (final entry in _checkpoints[i].files.entries) {
        mergedSnapshots[entry.key] = entry.value;
      }
    }

    final restoredFiles = <String>[];
    final deletedFiles = <String>[];
    final errors = <String>[];

    final sortedPaths = mergedSnapshots.keys.toList()..sort();
    for (final path in sortedPaths) {
      final snapshot = mergedSnapshots[path]!;
      try {
        if (snapshot.existedBefore) {
          await workspace.writeFileAsString(
            snapshot.path,
            snapshot.previousContent,
          );
          restoredFiles.add(snapshot.path);
        } else {
          final deleted = await _deleteCreatedFile(
            snapshot.path,
            workspace,
            deleteFile: deleteFile,
          );
          if (deleted) {
            deletedFiles.add(snapshot.path);
          }
        }
      } on Object catch (e) {
        errors.add('${snapshot.path}: $e');
      }
    }

    _checkpoints.removeRange(targetIndex, _checkpoints.length);

    return RewindResult(
      targetCheckpoint: targetCheckpoint,
      checkpointsRewound: checkpointsRewound,
      restoredFiles: restoredFiles,
      deletedFiles: deletedFiles,
      errors: errors,
    );
  }

  /// Rewinds the most recent committed checkpoint, or returns `null` if no
  /// checkpoints exist.
  Future<RewindResult?> rewindLast(
    Workspace workspace, {
    Future<void> Function(String path)? deleteFile,
  }) async {
    if (_checkpoints.isEmpty) return null;
    return rewindToCheckpoint(
      _checkpoints.last.id,
      workspace,
      deleteFile: deleteFile,
    );
  }

  Future<bool> _deleteCreatedFile(
    String path,
    Workspace workspace, {
    Future<void> Function(String path)? deleteFile,
  }) async {
    if (!await workspace.exists(path)) {
      return false;
    }

    if (deleteFile != null) {
      await deleteFile(path);
      return true;
    }

    if (workspace is LocalWorkspace) {
      final hostPath = workspace.mapping.isIdentity
          ? expandUserPath(path)
          : workspace.mapping.toHostPath(path);
      final type = await FileSystemEntity.type(hostPath, followLinks: false);
      switch (type) {
        case FileSystemEntityType.notFound:
          return false;
        case FileSystemEntityType.file:
          await File(hostPath).delete();
          return true;
        case FileSystemEntityType.link:
          await Link(hostPath).delete();
          return true;
        case FileSystemEntityType.directory:
        case FileSystemEntityType.pipe:
        case FileSystemEntityType.unixDomainSock:
          throw FileSystemException(
            'Path exists but is not a deletable file',
            hostPath,
          );
      }
    }

    throw UnsupportedError(
      'Workspace does not support deleting newly created files',
    );
  }

  static String _normalizePath(String rawPath) {
    final trimmed = rawPath.trim();
    if (trimmed.isEmpty) return '';
    return p.normalize(trimmed);
  }

  static String _formatLabel(String rawLabel) {
    final collapsed = rawLabel.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (collapsed.length <= _maxLabelChars) return collapsed;
    return '${collapsed.substring(0, _maxLabelChars - 1).trimRight()}…';
  }
}
