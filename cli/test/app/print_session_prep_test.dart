import 'dart:io';

import 'package:glue/src/app/print_session_prep.dart';
import 'package:glue/src/services/conversation_settings_controller.dart';
import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// Builds a `SessionResumeResult` with an empty replay — enough for the
/// selection logic, which only reads `status`/`message`.
SessionResumeResult _resumeResult(
  SessionResumeStatus status, {
  String message = '',
}) => SessionResumeResult(
  message: message,
  status: status,
  replay: const SessionReplay(
    entries: [],
    userCount: 0,
    assistantCount: 0,
    firstUserMessage: null,
    latestUserMessage: null,
    firstAssistantMessage: null,
    latestAssistantMessage: null,
    toolNames: [],
    totalUsage: UsageReport(rows: []),
  ),
);

void main() {
  late Directory home;
  late SessionManager session;
  late List<String> warnings;
  late List<SessionId> resumed;

  setUp(() {
    home = Directory.systemTemp.createTempSync('print_prep_');
    final env = Environment.test(home: home.path, cwd: home.path);
    env.ensureDirectories();
    session = SessionManager(environment: env);
    warnings = [];
    resumed = [];
  });

  tearDown(() => home.deleteSync(recursive: true));

  void writeSession(String id) {
    final store = SessionStore(
      sessionDir: p.join(
        Environment.test(home: home.path, cwd: home.path).sessionsDir,
        id,
      ),
      meta: SessionMeta(
        id: SessionId(id),
        cwd: home.path,
        modelRef: 'anthropic/claude-sonnet-4-6',
        startTime: DateTime.utc(2026, 1, 1),
      ),
    );
    store.logEvent('user_message', {'text': 'hi'});
  }

  Future<String?> prepare({
    String? resumeSessionId,
    bool continueSession = false,
    SessionResumeStatus status = SessionResumeStatus.resumed,
    String message = 'ok',
    List<String> resumeWarnings = const [],
  }) {
    return preparePrintSession(
      session: session,
      resumeSessionId: resumeSessionId,
      continueSession: continueSession,
      resume: (meta) {
        resumed.add(meta.id);
        return ConversationSessionResumeResult(
          sessionResult: _resumeResult(status, message: message),
          warnings: resumeWarnings,
        );
      },
      warn: warnings.add,
    );
  }

  group('no continuation requested', () {
    test('proceeds without touching any session', () async {
      expect(await prepare(), isNull);
      expect(resumed, isEmpty);
      expect(warnings, isEmpty);
    });
  });

  group('--resume', () {
    test('bare --resume is refused with a hint', () async {
      expect(await prepare(resumeSessionId: ''), contains('bare --resume'));
      expect(resumed, isEmpty);
    });

    test('an unknown id is refused', () async {
      expect(await prepare(resumeSessionId: 'nope'), 'Session nope not found.');
      expect(resumed, isEmpty);
    });

    test('a known id resumes it', () async {
      writeSession('s1');
      expect(await prepare(resumeSessionId: 's1'), isNull);
      expect(resumed.map((id) => id.value), ['s1']);
    });

    test('a locked session refuses with the lock message', () async {
      writeSession('s1');
      expect(
        await prepare(
          resumeSessionId: 's1',
          status: SessionResumeStatus.locked,
          message: 'Session s1 is in use by another process.',
        ),
        'Session s1 is in use by another process.',
      );
    });

    test('resume warnings are forwarded to stderr', () async {
      writeSession('s1');
      await prepare(resumeSessionId: 's1', resumeWarnings: ['model gone']);
      expect(warnings, contains('Warning: model gone'));
    });
  });

  group('--continue', () {
    test('with no sessions proceeds and says so', () async {
      expect(await prepare(continueSession: true), isNull);
      expect(resumed, isEmpty);
      expect(warnings, contains('No sessions to continue; starting fresh.'));
    });

    test('resumes the newest session and announces it', () async {
      writeSession('older');
      writeSession('newer');
      expect(await prepare(continueSession: true), isNull);
      expect(resumed, hasLength(1));
      expect(warnings.any((w) => w.startsWith('Continuing session')), isTrue);
    });

    test('a locked newest session refuses', () async {
      writeSession('s1');
      expect(
        await prepare(
          continueSession: true,
          status: SessionResumeStatus.locked,
          message: 'locked',
        ),
        'locked',
      );
      expect(
        warnings.any((w) => w.startsWith('Continuing session')),
        isFalse,
        reason: 'the refusal is the only message the user needs',
      );
    });
  });
}
