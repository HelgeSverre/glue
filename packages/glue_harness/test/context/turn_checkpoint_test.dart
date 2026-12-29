import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:glue_strategies/glue_strategies.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

class _ScriptedLlm implements LlmClient {
  _ScriptedLlm(this.handler);

  final Stream<LlmChunk> Function(
    List<Message> messages,
    List<Tool>? tools,
    int callIndex,
  )
  handler;

  int _callCount = 0;

  @override
  Stream<LlmChunk> stream(List<Message> messages, {List<Tool>? tools}) {
    final idx = _callCount++;
    return handler(messages, tools, idx);
  }
}

/// In-memory [Workspace] that does not extend [LocalWorkspace], used to verify
/// per-file error isolation and custom `deleteFile` hooks.
class _FakeRemoteWorkspace implements Workspace {
  _FakeRemoteWorkspace({
    Map<String, String>? initialFiles,
    Set<String>? failingWritePaths,
  }) : files = <String, String>{...?initialFiles},
       failingWritePaths = <String>{...?failingWritePaths};

  final Map<String, String> files;
  final Set<String> failingWritePaths;

  @override
  WorkspaceMapping get mapping =>
      WorkspaceMapping(hostCwd: '/host/project', runtimeCwd: '/workspace');

  @override
  Future<bool> exists(String path) async => files.containsKey(path);

  @override
  Future<bool> isDirectory(String path) async => false;

  @override
  Future<List<WorkspaceEntry>> list(String path) async => const [];

  @override
  Future<List<int>> readFileAsBytes(String path) async =>
      utf8.encode(await readFileAsString(path));

  @override
  Future<String> readFileAsString(String path) async {
    final content = files[path];
    if (content == null) throw WorkspaceAccessError('file not found', path);
    return content;
  }

  @override
  Future<int> sizeOf(String path) async =>
      (await readFileAsString(path)).length;

  @override
  Future<void> writeFileAsBytes(String path, List<int> bytes) =>
      writeFileAsString(path, utf8.decode(bytes));

  @override
  Future<void> writeFileAsString(String path, String content) async {
    if (failingWritePaths.contains(path)) {
      throw const FileSystemException('simulated write failure');
    }
    files[path] = content;
  }
}

class _BlockingTool extends Tool {
  _BlockingTool(this.completer);

  final Completer<ToolResult> completer;

  @override
  String get name => 'blocking_tool';

  @override
  String get description => 'Blocks until completed externally.';

  @override
  List<ToolParameter> get parameters => const [];

  @override
  Future<ToolResult> execute(Map<String, dynamic> args) => completer.future;
}

void main() {
  late Directory tempDir;
  late LocalWorkspace workspace;
  late WriteFileTool writeTool;
  late EditFileTool editTool;
  late ReadFileTool readTool;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('glue_turn_checkpoint_');
    workspace = LocalWorkspace(WorkspaceMapping.host(tempDir.path));
    writeTool = WriteFileTool(workspace);
    editTool = EditFileTool(workspace);
    readTool = ReadFileTool(workspace);
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('TurnCheckpointTracker', () {
    test('restores a single-turn edit to an existing file', () async {
      final path = p.join(tempDir.path, 'notes.txt');
      File(path).writeAsStringSync('line 1\nline 2\n');

      final tracker = TurnCheckpointTracker();
      tracker.beginTurn(userMessageIndex: 0, label: 'Update notes');

      final res = await editTool.execute({
        'path': path,
        'old_string': 'line 2',
        'new_string': 'line two (edited)',
      });
      expect(res.success, isTrue);
      tracker.recordToolResult(res);

      final cp = tracker.commitTurn();
      expect(cp, isNotNull);
      expect(cp!.id, 1);
      expect(cp.userMessageIndex, 0);
      expect(cp.label, 'Update notes');
      expect(cp.fileCount, 1);
      expect(cp.files[p.normalize(path)]?.existedBefore, isTrue);
      expect(cp.files[p.normalize(path)]?.previousContent, 'line 1\nline 2\n');
      expect(File(path).readAsStringSync(), 'line 1\nline two (edited)\n');

      final rewind = await tracker.rewindToCheckpoint(cp.id, workspace);
      expect(rewind.targetCheckpoint.id, 1);
      expect(rewind.checkpointsRewound, 1);
      expect(rewind.hasErrors, isFalse);
      expect(rewind.restoredFiles, [p.normalize(path)]);
      expect(rewind.deletedFiles, isEmpty);
      expect(rewind.totalChangedFiles, 1);
      expect(File(path).readAsStringSync(), 'line 1\nline 2\n');
      expect(tracker.isEmpty, isTrue);
    });

    test(
      'deletes newly created files on rewind (write_file & edit_file)',
      () async {
        final pathA = p.join(tempDir.path, 'created_write.txt');
        final pathB = p.join(tempDir.path, 'nested', 'created_edit.txt');

        final tracker = TurnCheckpointTracker();
        tracker.beginTurn(userMessageIndex: 0, label: 'Create two new files');

        final r1 = await writeTool.execute({
          'path': pathA,
          'content': 'brand new',
        });
        final r2 = await editTool.execute({
          'path': pathB,
          'old_string': '',
          'new_string': 'created via edit',
        });
        tracker
          ..recordToolResult(r1)
          ..recordToolResult(r2);

        final cp = tracker.commitTurn();
        expect(cp, isNotNull);
        expect(cp!.fileCount, 2);
        expect(File(pathA).existsSync(), isTrue);
        expect(File(pathB).existsSync(), isTrue);

        final rewind = await tracker.rewindLast(workspace);
        expect(rewind, isNotNull);
        expect(rewind!.hasErrors, isFalse);
        expect(rewind.restoredFiles, isEmpty);
        expect(
          rewind.deletedFiles,
          unorderedEquals([p.normalize(pathA), p.normalize(pathB)]),
        );
        expect(rewind.totalChangedFiles, 2);
        expect(File(pathA).existsSync(), isFalse);
        expect(File(pathB).existsSync(), isFalse);
      },
    );

    test(
      'overwriting an existing empty file restores it instead of deleting it',
      () async {
        final path = p.join(tempDir.path, 'empty.txt');
        File(path).writeAsStringSync('');

        final tracker = TurnCheckpointTracker();
        tracker.beginTurn(userMessageIndex: 0, label: 'Populate empty file');
        final res = await writeTool.execute({
          'path': path,
          'content': 'now populated',
        });
        tracker.recordToolResult(res);
        final cp = tracker.commitTurn()!;

        expect(cp.files[p.normalize(path)]?.existedBefore, isTrue);
        expect(cp.files[p.normalize(path)]?.previousContent, '');

        final rewind = await tracker.rewindToCheckpoint(cp.id, workspace);
        expect(rewind.hasErrors, isFalse);
        expect(rewind.restoredFiles, [p.normalize(path)]);
        expect(rewind.deletedFiles, isEmpty);
        expect(File(path).existsSync(), isTrue);
        expect(File(path).readAsStringSync(), '');
      },
    );

    test('multiple edits to the same file in one turn restore the original pre-turn content', () async {
      final canonical = p.join(tempDir.path, 'multi.txt');
      final unnormalized = p.join(tempDir.path, 'sub', '..', 'multi.txt');
      File(canonical).writeAsStringSync('v0');

      final tracker = TurnCheckpointTracker();
      tracker.beginTurn(userMessageIndex: 0, label: 'Three edits in one turn');

      final r1 = await editTool.execute({
        'path': canonical,
        'old_string': 'v0',
        'new_string': 'v1',
      });
      final r2 = await editTool.execute({
        'path': unnormalized,
        'old_string': 'v1',
        'new_string': 'v2',
      });
      final r3 = await writeTool.execute({'path': canonical, 'content': 'v3'});

      tracker
        ..recordToolResult(r1)
        ..recordToolResult(r2)
        ..recordToolResult(r3);

      final cp = tracker.commitTurn()!;
      expect(cp.fileCount, 1);
      expect(cp.files[p.normalize(canonical)]?.previousContent, 'v0');
      expect(File(canonical).readAsStringSync(), 'v3');

      final rewind = await tracker.rewindToCheckpoint(cp.id, workspace);
      expect(rewind.hasErrors, isFalse);
      expect(rewind.restoredFiles, [p.normalize(canonical)]);
      expect(File(canonical).readAsStringSync(), 'v0');
    });

    test('multi-turn rewind across 3 turns restores pre-turn-1 state and deletes files created then later edited', () async {
      final existingA = p.join(tempDir.path, 'a.txt');
      final createdB = p.join(tempDir.path, 'b.txt');
      final createdC = p.join(tempDir.path, 'c.txt');
      File(existingA).writeAsStringSync('a0');

      final tracker = TurnCheckpointTracker();

      // Turn 1: edit existingA (a0 -> a1), create createdB (b1).
      tracker.beginTurn(userMessageIndex: 0, label: 'Turn 1');
      tracker.recordToolResult(
        await editTool.execute({
          'path': existingA,
          'old_string': 'a0',
          'new_string': 'a1',
        }),
      );
      tracker.recordToolResult(
        await writeTool.execute({'path': createdB, 'content': 'b1'}),
      );
      final cp1 = tracker.commitTurn()!;

      // Turn 2: edit existingA (a1 -> a2), edit createdB (b1 -> b2), create createdC (c1).
      tracker.beginTurn(userMessageIndex: 2, label: 'Turn 2');
      tracker.recordToolResult(
        await editTool.execute({
          'path': existingA,
          'old_string': 'a1',
          'new_string': 'a2',
        }),
      );
      tracker.recordToolResult(
        await editTool.execute({
          'path': createdB,
          'old_string': 'b1',
          'new_string': 'b2',
        }),
      );
      tracker.recordToolResult(
        await writeTool.execute({'path': createdC, 'content': 'c1'}),
      );
      final cp2 = tracker.commitTurn()!;

      // Turn 3: edit createdB (b2 -> b3), edit createdC (c1 -> c2).
      tracker.beginTurn(userMessageIndex: 4, label: 'Turn 3');
      tracker.recordToolResult(
        await editTool.execute({
          'path': createdB,
          'old_string': 'b2',
          'new_string': 'b3',
        }),
      );
      tracker.recordToolResult(
        await editTool.execute({
          'path': createdC,
          'old_string': 'c1',
          'new_string': 'c2',
        }),
      );
      final cp3 = tracker.commitTurn()!;

      expect([cp1.id, cp2.id, cp3.id], [1, 2, 3]);
      expect(tracker.checkpoints, hasLength(3));

      // First rewind back to checkpoint 2 (undoes turns 3 and 2, keeps turn 1).
      final partial = await tracker.rewindToCheckpoint(cp2.id, workspace);
      expect(partial.checkpointsRewound, 2);
      expect(partial.hasErrors, isFalse);
      expect(File(existingA).readAsStringSync(), 'a1');
      expect(File(createdB).readAsStringSync(), 'b1');
      expect(File(createdC).existsSync(), isFalse);
      expect(tracker.checkpoints.map((c) => c.id).toList(), [1]);

      // Re-apply a new turn 2 & 3 to verify full 3-turn rewind to cp1 in one shot.
      tracker.beginTurn(userMessageIndex: 2, label: 'Turn 2b');
      tracker.recordToolResult(
        await editTool.execute({
          'path': createdB,
          'old_string': 'b1',
          'new_string': 'b2b',
        }),
      );
      tracker.commitTurn();

      tracker.beginTurn(userMessageIndex: 4, label: 'Turn 3b');
      tracker.recordToolResult(
        await editTool.execute({
          'path': existingA,
          'old_string': 'a1',
          'new_string': 'a3b',
        }),
      );
      tracker.recordToolResult(
        await writeTool.execute({'path': createdC, 'content': 'c3b'}),
      );
      tracker.commitTurn();

      expect(tracker.checkpoints, hasLength(3));

      final full = await tracker.rewindToCheckpoint(cp1.id, workspace);
      expect(full.targetCheckpoint.id, cp1.id);
      expect(full.checkpointsRewound, 3);
      expect(full.hasErrors, isFalse);
      expect(full.restoredFiles, [p.normalize(existingA)]);
      expect(full.deletedFiles, [p.normalize(createdB), p.normalize(createdC)]);
      expect(File(existingA).readAsStringSync(), 'a0');
      expect(File(createdB).existsSync(), isFalse);
      expect(File(createdC).existsSync(), isFalse);
      expect(tracker.isEmpty, isTrue);
    });

    test(
      'supports Docker-mapped LocalWorkspace deletion via toHostPath',
      () async {
        final dockerWorkspace = LocalWorkspace(
          WorkspaceMapping(hostCwd: tempDir.path, runtimeCwd: '/workspace'),
        );
        final dockerWrite = WriteFileTool(dockerWorkspace);
        const runtimePath = '/workspace/docker_new.txt';
        final hostPath = p.join(tempDir.path, 'docker_new.txt');

        final tracker = TurnCheckpointTracker();
        tracker.beginTurn(userMessageIndex: 0, label: 'Create in docker');
        tracker.recordToolResult(
          await dockerWrite.execute({'path': runtimePath, 'content': 'hello'}),
        );
        tracker.commitTurn();

        expect(File(hostPath).existsSync(), isTrue);

        final rewind = await tracker.rewindLast(dockerWorkspace);
        expect(rewind, isNotNull);
        expect(rewind!.hasErrors, isFalse);
        expect(rewind.deletedFiles, [runtimePath]);
        expect(File(hostPath).existsSync(), isFalse);
      },
    );

    test('captures edits forwarded through CallTool automatically', () async {
      final path = p.join(tempDir.path, 'via_call_tool.txt');
      File(path).writeAsStringSync('before');

      final catalog = DeferredToolCatalog()..register(editTool);
      final callTool = CallTool(catalog);

      final tracker = TurnCheckpointTracker();
      tracker.beginTurn(userMessageIndex: 0, label: 'Deferred edit');

      final res = await callTool.execute({
        'name': 'edit_file',
        'arguments': {
          'path': path,
          'old_string': 'before',
          'new_string': 'after',
        },
      });
      expect(res.success, isTrue);
      tracker.recordToolResult(res);

      final cp = tracker.commitTurn();
      expect(cp, isNotNull);
      expect(cp!.fileCount, 1);

      final rewind = await tracker.rewindLast(workspace);
      expect(rewind!.hasErrors, isFalse);
      expect(File(path).readAsStringSync(), 'before');
    });

    test(
      'ignores failed tools and non-edit tools and skips empty turns',
      () async {
        final path = p.join(tempDir.path, 'existing.txt');
        File(path).writeAsStringSync('unchanged');

        final tracker = TurnCheckpointTracker();
        tracker.beginTurn(userMessageIndex: 0, label: 'Read and fail edit');

        final readRes = await readTool.execute({'path': path});
        final failRes = await editTool.execute({
          'path': path,
          'old_string': 'does not exist',
          'new_string': 'nope',
        });
        expect(readRes.success, isTrue);
        expect(failRes.success, isFalse);

        tracker
          ..recordToolResult(readRes)
          ..recordToolResult(failRes);

        expect(tracker.commitTurn(), isNull);
        expect(tracker.isEmpty, isTrue);
        expect(await tracker.rewindLast(workspace), isNull);
      },
    );

    test(
      'throws ArgumentError when rewinding to an unknown checkpoint id',
      () async {
        final tracker = TurnCheckpointTracker();
        await expectLater(
          () => tracker.rewindToCheckpoint(99, workspace),
          throwsA(isA<ArgumentError>()),
        );
      },
    );

    test('handles already-deleted newly created file without error', () async {
      final path = p.join(tempDir.path, 'ephemeral.txt');

      final tracker = TurnCheckpointTracker();
      tracker.beginTurn(userMessageIndex: 0, label: 'Create ephemeral');
      tracker.recordToolResult(
        await writeTool.execute({'path': path, 'content': 'temp'}),
      );
      tracker.commitTurn();

      // Simulate user deleting the file manually before rewind.
      File(path).deleteSync();

      final rewind = await tracker.rewindLast(workspace);
      expect(rewind!.hasErrors, isFalse);
      expect(rewind.deletedFiles, isEmpty);
      expect(rewind.totalChangedFiles, 0);
      expect(rewind.formatSummary(), startsWith('✓ Rewound to checkpoint #1'));
    });

    test('isolates per-file filesystem errors without aborting other restores and supports deleteFile hook', () async {
      final remote = _FakeRemoteWorkspace(
        initialFiles: {
          '/workspace/ok.txt': 'ok0',
          '/workspace/bad.txt': 'bad0',
        },
      );
      final remoteWrite = WriteFileTool(remote);

      final tracker = TurnCheckpointTracker();
      tracker.beginTurn(userMessageIndex: 0, label: 'Remote edits');
      tracker.recordToolResult(
        await remoteWrite.execute({
          'path': '/workspace/ok.txt',
          'content': 'ok1',
        }),
      );
      tracker.recordToolResult(
        await remoteWrite.execute({
          'path': '/workspace/bad.txt',
          'content': 'bad1',
        }),
      );
      tracker.recordToolResult(
        await remoteWrite.execute({
          'path': '/workspace/new.txt',
          'content': 'new1',
        }),
      );
      tracker.commitTurn();

      // Inject a write failure on bad.txt during rewind so we verify
      // per-file error isolation without aborting remaining restores.
      remote.failingWritePaths.add('/workspace/bad.txt');

      // Without deleteFile hook: ok.txt restores, bad.txt fails write, new.txt
      // reports unsupported delete instead of touching host disk.
      final rewind = await tracker.rewindLast(remote);
      expect(rewind!.hasErrors, isTrue);
      expect(rewind.restoredFiles, ['/workspace/ok.txt']);
      expect(rewind.deletedFiles, isEmpty);
      expect(rewind.errors, hasLength(2));
      expect(remote.files['/workspace/ok.txt'], 'ok0');

      final summary = rewind.formatSummary();
      expect(summary, startsWith('! Rewound to checkpoint #1'));
      expect(summary, contains('  · restored  /workspace/ok.txt'));
      expect(summary, contains('  ! /workspace/bad.txt:'));
      expect(summary, contains('  ! /workspace/new.txt:'));

      // With deleteFile hook: newly created file deletes cleanly on remote workspace.
      final remote2 = _FakeRemoteWorkspace();
      final remoteWrite2 = WriteFileTool(remote2);
      tracker.beginTurn(userMessageIndex: 2, label: 'Remote create');
      tracker.recordToolResult(
        await remoteWrite2.execute({
          'path': '/workspace/created.txt',
          'content': 'hi',
        }),
      );
      tracker.commitTurn();

      final rewind2 = await tracker.rewindLast(
        remote2,
        deleteFile: (path) async => remote2.files.remove(path),
      );
      expect(rewind2!.hasErrors, isFalse);
      expect(rewind2.deletedFiles, ['/workspace/created.txt']);
      expect(remote2.files.containsKey('/workspace/created.txt'), isFalse);
    });

    test(
      'enforces maxCheckpoints cap and clear() resets checkpoints and ids',
      () async {
        final path = p.join(tempDir.path, 'counter.txt');
        File(path).writeAsStringSync('0');

        final tracker = TurnCheckpointTracker(maxCheckpoints: 3);
        for (var i = 1; i <= 5; i++) {
          tracker.beginTurn(userMessageIndex: (i - 1) * 2, label: 'Edit #$i');
          tracker.recordToolResult(
            await writeTool.execute({'path': path, 'content': '$i'}),
          );
          tracker.commitTurn();
        }

        expect(tracker.checkpoints, hasLength(3));
        expect(tracker.checkpoints.map((c) => c.id).toList(), [3, 4, 5]);
        expect(tracker.isNotEmpty, isTrue);

        tracker.clear();
        expect(tracker.isEmpty, isTrue);
        expect(tracker.checkpoints, isEmpty);

        // Next checkpoint after clear starts back at id 1.
        tracker.beginTurn(userMessageIndex: 0, label: 'Fresh turn');
        tracker.recordToolResult(
          await writeTool.execute({'path': path, 'content': 'fresh'}),
        );
        final fresh = tracker.commitTurn()!;
        expect(fresh.id, 1);
      },
    );

    test(
      'formats labels, enforces unmodifiability, and serializes toJson()',
      () async {
        final fixedTime = DateTime.utc(2026, 12, 29, 8, 30, 0);
        final path = p.join(tempDir.path, 'json.txt');
        File(path).writeAsStringSync('init');

        const longPrompt =
            '   Fix\n\nmultiple   spaces and a very long user prompt that exceeds '
            'eighty characters so we verify clean ellipsis truncation   ';

        final tracker = TurnCheckpointTracker(clock: () => fixedTime);
        tracker.beginTurn(userMessageIndex: 4, label: longPrompt);
        tracker.recordToolResult(
          await writeTool.execute({'path': path, 'content': 'updated'}),
        );
        final cp = tracker.commitTurn()!;

        expect(cp.label.contains('\n'), isFalse);
        expect(cp.label.length, lessThanOrEqualTo(80));
        expect(cp.label.endsWith('…'), isTrue);

        // Unmodifiable views
        expect(
          () => cp.files['other'] = const FileSnapshot(
            path: 'other',
            existedBefore: false,
          ),
          throwsUnsupportedError,
        );
        expect(() => tracker.checkpoints.clear(), throwsUnsupportedError);

        final json = cp.toJson();
        expect(json['id'], 1);
        expect(json['userMessageIndex'], 4);
        expect(json['label'], cp.label);
        expect(json['timestamp'], '2026-12-29T08:30:00.000Z');
        expect(json['files'], [
          {'path': p.normalize(path), 'existedBefore': true},
        ]);

        final rewind = await tracker.rewindToCheckpoint(cp.id, workspace);
        final summary = rewind.formatSummary();
        expect(
          summary,
          '✓ Rewound to checkpoint #1 (1 turn · 1 file restored)\n'
          '  · restored  ${p.normalize(path)}',
        );
      },
    );
  });

  group('AgentCore integration', () {
    test('commits checkpoints automatically on AgentDone and clears on clearConversation()', () async {
      final filePath = p.join(tempDir.path, 'app.dart');
      File(filePath).writeAsStringSync('void main() => print("old");\n');

      final llm = _ScriptedLlm((messages, tools, callIndex) async* {
        switch (callIndex) {
          case 0:
            // Turn 1: pure text (no file edits) -> should NOT create checkpoint.
            yield TextDelta('Just chatting.');
          case 1:
            // Turn 2, iteration 1: edit filePath.
            yield ToolCallComplete(
              ToolCall(
                id: const ToolCallId('tc_1'),
                name: 'edit_file',
                arguments: {
                  'path': filePath,
                  'old_string': 'old',
                  'new_string': 'new',
                },
              ),
            );
          case 2:
            // Turn 2, iteration 2: done.
            yield TextDelta('Updated app.dart.');
        }
      });

      final tracker = TurnCheckpointTracker();
      final agent = AgentCore(
        llm: llm,
        tools: {
          writeTool.name: writeTool,
          editTool.name: editTool,
          readTool.name: readTool,
        },
        checkpointTracker: tracker,
      );

      // Turn 1: no file edits.
      await agent.run('Hello').toList();
      expect(tracker.isEmpty, isTrue);

      // Turn 2: edits app.dart; checkpoint must already be visible on AgentDone.
      var checkpointsAtDone = 0;
      await for (final event in agent.run('Change old to new')) {
        if (event is AgentToolCall) {
          unawaited(
            Future(() async {
              final res = await agent.executeTool(event.call);
              agent.completeToolCall(res);
            }),
          );
        } else if (event is AgentDone) {
          checkpointsAtDone = tracker.checkpoints.length;
        }
      }

      expect(checkpointsAtDone, 1);
      expect(tracker.checkpoints, hasLength(1));
      final cp = tracker.checkpoints.single;
      expect(cp.id, 1);
      // Conversation indices: 0=user("Hello"), 1=assistant, 2=user("Change old to new")
      expect(cp.userMessageIndex, 2);
      expect(agent.conversation[cp.userMessageIndex].text, 'Change old to new');
      expect(cp.label, 'Change old to new');
      expect(
        File(filePath).readAsStringSync(),
        'void main() => print("new");\n',
      );

      // Rewinding restores the file cleanly.
      final rewind = await tracker.rewindLast(workspace);
      expect(rewind!.hasErrors, isFalse);
      expect(
        File(filePath).readAsStringSync(),
        'void main() => print("old");\n',
      );

      // Re-populate and verify clearConversation clears tracker too.
      tracker.beginTurn(userMessageIndex: 0, label: 'manual');
      tracker.recordToolResult(
        await writeTool.execute({'path': filePath, 'content': 'temp'}),
      );
      tracker.commitTurn();
      expect(tracker.isNotEmpty, isTrue);

      agent.clearConversation();
      expect(agent.conversation, isEmpty);
      expect(tracker.isEmpty, isTrue);
    });

    test(
      'commits checkpoint even when a later iteration throws an LLM error',
      () async {
        final filePath = p.join(tempDir.path, 'errored.txt');
        File(filePath).writeAsStringSync('before error');

        final llm = _ScriptedLlm((messages, tools, callIndex) async* {
          if (callIndex == 0) {
            yield ToolCallComplete(
              ToolCall(
                id: const ToolCallId('tc_err_1'),
                name: 'write_file',
                arguments: {
                  'path': filePath,
                  'content': 'modified before crash',
                },
              ),
            );
          } else {
            throw StateError('simulated upstream 500');
          }
        });

        final tracker = TurnCheckpointTracker();
        final agent = AgentCore(
          llm: llm,
          tools: {writeTool.name: writeTool},
          checkpointTracker: tracker,
        );

        var sawError = false;
        var checkpointsAtError = 0;
        await for (final event in agent.run('Edit then fail')) {
          if (event is AgentToolCall) {
            unawaited(
              Future(() async {
                final res = await agent.executeTool(event.call);
                agent.completeToolCall(res);
              }),
            );
          } else if (event is AgentError) {
            sawError = true;
            checkpointsAtError = tracker.checkpoints.length;
          }
        }

        expect(sawError, isTrue);
        expect(checkpointsAtError, 1);
        expect(File(filePath).readAsStringSync(), 'modified before crash');

        final rewind = await tracker.rewindLast(workspace);
        expect(rewind!.hasErrors, isFalse);
        expect(File(filePath).readAsStringSync(), 'before error');
      },
    );

    test('commits checkpoint when a turn is aborted mid-batch after one tool already edited a file', () async {
      final filePath = p.join(tempDir.path, 'aborted.txt');
      File(filePath).writeAsStringSync('original');

      final blocker = Completer<ToolResult>();
      final blockingTool = _BlockingTool(blocker);

      final llm = _ScriptedLlm((messages, tools, callIndex) async* {
        yield ToolCallComplete(
          ToolCall(
            id: const ToolCallId('tc_write'),
            name: 'write_file',
            arguments: {'path': filePath, 'content': 'written before abort'},
          ),
        );
        yield ToolCallComplete(
          ToolCall(
            id: const ToolCallId('tc_block'),
            name: 'blocking_tool',
            arguments: const {},
          ),
        );
      });

      final tracker = TurnCheckpointTracker();
      final agent = AgentCore(
        llm: llm,
        tools: {writeTool.name: writeTool, blockingTool.name: blockingTool},
        checkpointTracker: tracker,
      );

      await for (final event in agent.run('Write then hang')) {
        if (event is AgentToolCall && event.call.name == 'write_file') {
          unawaited(
            Future(() async {
              final res = await agent.executeTool(event.call);
              agent.completeToolCall(res);
              // Abort while blocking_tool is still pending.
              agent.abort();
            }),
          );
        }
      }

      expect(File(filePath).readAsStringSync(), 'written before abort');
      expect(tracker.checkpoints, hasLength(1));

      final rewind = await tracker.rewindLast(workspace);
      expect(rewind!.hasErrors, isFalse);
      expect(File(filePath).readAsStringSync(), 'original');
    });

    test(
      'commits checkpoint when stream subscription is cancelled after an edit',
      () async {
        final filePath = p.join(tempDir.path, 'cancelled.txt');
        File(filePath).writeAsStringSync('before cancel');

        final llm = _ScriptedLlm((messages, tools, callIndex) async* {
          if (callIndex == 0) {
            yield ToolCallComplete(
              ToolCall(
                id: const ToolCallId('tc_cancel'),
                name: 'write_file',
                arguments: {
                  'path': filePath,
                  'content': 'edited before cancel',
                },
              ),
            );
          } else {
            yield TextDelta('streaming part 1');
            yield TextDelta('streaming part 2');
          }
        });

        final tracker = TurnCheckpointTracker();
        final agent = AgentCore(
          llm: llm,
          tools: {writeTool.name: writeTool},
          checkpointTracker: tracker,
        );

        final cancelled = Completer<void>();
        late final StreamSubscription<AgentEvent> sub;
        sub = agent.run('Edit then cancel').listen((event) {
          if (event is AgentToolCall) {
            unawaited(
              Future(() async {
                final res = await agent.executeTool(event.call);
                agent.completeToolCall(res);
              }),
            );
          } else if (event is AgentTextDelta) {
            unawaited(
              sub.cancel().then((_) {
                if (!cancelled.isCompleted) cancelled.complete();
              }),
            );
          }
        });

        await cancelled.future;

        expect(File(filePath).readAsStringSync(), 'edited before cancel');
        expect(tracker.checkpoints, hasLength(1));

        final rewind = await tracker.rewindLast(workspace);
        expect(rewind!.hasErrors, isFalse);
        expect(File(filePath).readAsStringSync(), 'before cancel');
      },
    );
  });
}
