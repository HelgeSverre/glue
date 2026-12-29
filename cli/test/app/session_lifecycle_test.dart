import 'dart:convert';
import 'dart:io';

import 'package:glue/src/app/session_lifecycle.dart';
import 'package:glue/src/rendering/ansi_utils.dart';
import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:glue_strategies/glue_strategies.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

RuntimeDiffMeta _sampleMeta({String format = 'format-patch'}) =>
    RuntimeDiffMeta(
      runtimeId: 'modal',
      sandboxId: 'sb-123',
      bootstrapSha: 'abc1234',
      remoteUrl: 'https://example.com/repo.git',
      runtimeCwd: '/workspace',
      format: format,
      capturedAt: DateTime.utc(2026, 6, 1),
      sizeBytes: 12,
    );

void main() {
  group('formatExitSummary', () {
    test('preserves visual exit message using targeted SGR resets', () {
      final lines = formatExitSummary(const SessionId('sess-42'));
      expect(lines, hasLength(2));
      expect(stripAnsi(lines[0]), '\n◆ Holding it together till next time.');
      expect(stripAnsi(lines[1]), '  \$ glue --resume sess-42');
      // Uses targeted foreground reset (\x1b[39m), never raw \x1b[0m.
      for (final line in lines) {
        expect(line, isNot(contains('\x1b[0m')));
        expect(line, contains('\x1b[39m'));
      }
    });
  });

  group('formatRuntimeDiffUnavailableNotice', () {
    test('formats reason with and without hint using targeted SGR reset', () {
      final withHint = formatRuntimeDiffUnavailableNotice(
        const RuntimeDiffOutcomeUnavailable(
          reason: RuntimeDiffUnavailableReason.gitFailed,
          hint: 'exit 128',
        ),
      );
      expect(
        stripAnsi(withHint),
        '\n◆ Runtime workspace diff unavailable (gitFailed): exit 128',
      );
      expect(withHint, isNot(contains('\x1b[0m')));
      expect(withHint, contains('\x1b[39m'));

      final noHint = formatRuntimeDiffUnavailableNotice(
        const RuntimeDiffOutcomeUnavailable(
          reason: RuntimeDiffUnavailableReason.executorDead,
        ),
      );
      expect(
        stripAnsi(noHint),
        '\n◆ Runtime workspace diff unavailable (executorDead)',
      );
    });
  });

  group('captureRuntimePatch & writeRuntimePatch', () {
    late Directory tempDir;
    late Environment env;
    late SessionManager sessionManager;
    late SessionStore store;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('session_lifecycle_test_');
      env = Environment.test(home: tempDir.path, cwd: tempDir.path)
        ..ensureDirectories();
      final meta = SessionMeta(
        id: const SessionId('sess-1'),
        cwd: env.cwd,
        modelRef: 'anthropic/claude-sonnet-4.6',
        startTime: DateTime.utc(2026, 6, 1),
      );
      store = SessionStore(sessionDir: env.sessionDir(meta.id), meta: meta);
      sessionManager = SessionManager(environment: env, sessionStore: store);
    });

    tearDown(() => tempDir.deleteSync(recursive: true));

    test(
      'writes mbox + sidecar metadata and updates store on success',
      () async {
        final notices = <String>[];
        await captureRuntimePatch(
          diff: () async => RuntimeDiffOutcomeSuccess(
            patch: 'From abc Mon Sep 17 00:00:00 2001\n',
            meta: _sampleMeta(format: 'format-patch'),
          ),
          sessionManager: sessionManager,
          environment: env,
          onNotice: notices.add,
        );

        final sessionDir = env.sessionDir(const SessionId('sess-1'));
        final mboxFile = File(p.join(sessionDir, 'runtime.mbox'));
        final metaFile = File(p.join(sessionDir, 'runtime.mbox.meta.json'));
        expect(mboxFile.existsSync(), isTrue);
        expect(metaFile.existsSync(), isTrue);
        final metaJson =
            jsonDecode(metaFile.readAsStringSync()) as Map<String, dynamic>;
        expect(metaJson['truncated'], isFalse);
        expect(store.meta.runtimePatchPath, mboxFile.path);
        expect(store.meta.runtimeClosedAt, isNotNull);
        expect(notices.single, contains('git am --3way'));
      },
    );

    test('truncates oversized patch to .truncated suffix', () async {
      final notices = <String>[];
      await captureRuntimePatch(
        diff: () async => RuntimeDiffOutcomeSuccess(
          patch: '0123456789abcdef',
          meta: _sampleMeta(format: 'diff'),
        ),
        sessionManager: sessionManager,
        environment: env,
        onNotice: notices.add,
        sizeCapBytes: 8,
      );

      final sessionDir = env.sessionDir(const SessionId('sess-1'));
      final truncatedFile = File(p.join(sessionDir, 'runtime.patch.truncated'));
      expect(truncatedFile.existsSync(), isTrue);
      expect(truncatedFile.readAsStringSync(), contains('<<< truncated:'));
      expect(store.meta.runtimePatchPath, truncatedFile.path);
      expect(notices.single, contains('truncated copy saved'));
    });

    test('is silent on empty diff and notSupported', () async {
      final notices = <String>[];
      await captureRuntimePatch(
        diff: () async => RuntimeDiffOutcomeEmpty(meta: _sampleMeta()),
        sessionManager: sessionManager,
        environment: env,
        onNotice: notices.add,
      );
      await captureRuntimePatch(
        diff: () async => const RuntimeDiffOutcomeUnavailable(
          reason: RuntimeDiffUnavailableReason.notSupported,
        ),
        sessionManager: sessionManager,
        environment: env,
        onNotice: notices.add,
      );
      expect(notices, isEmpty);
    });

    test('reports unavailable diff and swallows thrown exceptions', () async {
      final notices = <String>[];
      await captureRuntimePatch(
        diff: () async => const RuntimeDiffOutcomeUnavailable(
          reason: RuntimeDiffUnavailableReason.runtimeNotGit,
          hint: 'no .git',
        ),
        sessionManager: sessionManager,
        environment: env,
        onNotice: notices.add,
      );
      expect(notices, hasLength(1));
      expect(stripAnsi(notices.single), contains('(runtimeNotGit): no .git'));

      await expectLater(
        captureRuntimePatch(
          diff: () async => throw StateError('transport closed'),
          sessionManager: sessionManager,
          environment: env,
          onNotice: notices.add,
        ),
        completes,
      );
    });
  });

  group('persistRuntimeInfo', () {
    test('updates metadata only when sandboxId is non-empty', () {
      final tempDir = Directory.systemTemp.createTempSync('runtime_info_test_');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final env = Environment.test(home: tempDir.path, cwd: tempDir.path)
        ..ensureDirectories();
      final meta = SessionMeta(
        id: const SessionId('sess-2'),
        cwd: env.cwd,
        modelRef: 'anthropic/claude-sonnet-4.6',
        startTime: DateTime.utc(2026, 6, 1),
      );
      final store = SessionStore(
        sessionDir: env.sessionDir(meta.id),
        meta: meta,
      );

      persistRuntimeInfo(
        info: const RuntimeInfoSnapshot(
          runtimeId: 'host',
          sandboxId: '',
          bootstrapSha: null,
          remoteUrl: null,
        ),
        store: store,
      );
      expect(store.meta.runtimeId, isNull);

      persistRuntimeInfo(
        info: const RuntimeInfoSnapshot(
          runtimeId: 'modal',
          sandboxId: 'sb-99',
          bootstrapSha: 'deadbeef',
          remoteUrl: 'https://example.com/repo.git',
        ),
        store: store,
      );
      expect(store.meta.runtimeId, 'modal');
      expect(store.meta.sandboxId, 'sb-99');
      expect(store.meta.runtimeBootstrapSha, 'deadbeef');
      expect(store.meta.runtimeRemoteUrl, 'https://example.com/repo.git');
    });
  });

  group('formatCarryOverUsageSummary', () {
    test('returns null when no calls were recorded', () {
      expect(formatCarryOverUsageSummary(const UsageReport(rows: [])), isNull);
    });

    test('formats singular/plural calls and optional cache hit rate', () {
      final single = formatCarryOverUsageSummary(
        const UsageReport(
          rows: [
            UsageReportRow(
              role: 'main',
              calls: 1,
              input: 500,
              output: 100,
              cacheRead: 0,
              cacheWrite: 0,
            ),
          ],
        ),
      );
      expect(
        single,
        'Carry-over: 600 tokens over 1 call. Run /usage for the per-role breakdown.',
      );

      final cached = formatCarryOverUsageSummary(
        const UsageReport(
          rows: [
            UsageReportRow(
              role: 'main',
              calls: 3,
              input: 1000,
              output: 500,
              cacheRead: 3000,
              cacheWrite: 0,
            ),
          ],
        ),
      );
      expect(
        cached,
        'Carry-over: 4.5k tokens over 3 calls · 75% cached. '
        'Run /usage for the per-role breakdown.',
      );
    });
  });

  group('hasEnoughTitleReevaluationContext', () {
    test('requires long assistant reply, tools, or multi-turn prompts', () {
      expect(
        hasEnoughTitleReevaluationContext(
          const TitleContext(
            firstUserMessage: 'hi',
            latestUserMessage: 'hi',
            firstAssistantMessage: 'short',
          ),
        ),
        isFalse,
      );
      expect(
        hasEnoughTitleReevaluationContext(
          TitleContext(
            firstUserMessage: 'hi',
            latestUserMessage: 'hi',
            firstAssistantMessage: 'a' * 40,
          ),
        ),
        isTrue,
      );
      expect(
        hasEnoughTitleReevaluationContext(
          const TitleContext(
            firstUserMessage: 'hi',
            latestUserMessage: 'hi',
            toolNames: ['read_file'],
          ),
        ),
        isTrue,
      );
      expect(
        hasEnoughTitleReevaluationContext(
          const TitleContext(
            firstUserMessage: 'first',
            latestUserMessage: 'second',
          ),
        ),
        isTrue,
      );
    });
  });
}
