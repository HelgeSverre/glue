import 'dart:async';

import 'package:glue_harness/glue_harness.dart';
import 'package:test/test.dart';

class _RecordingSink extends ObservabilitySink {
  final List<ObservabilitySpan> spans = [];

  @override
  void onSpan(ObservabilitySpan span) => spans.add(span);

  @override
  Future<void> flush() async {}

  @override
  Future<void> close() async {}
}

void main() {
  group('Observability Zone-scoped activeSpan', () {
    late Observability obs;
    late _RecordingSink sink;

    setUp(() {
      obs = Observability(debugController: DebugController());
      sink = _RecordingSink();
      obs.addSink(sink);
    });

    test('concurrent runWithSpan calls isolate parent traceId and parentSpanId across awaits', () async {
      final spanA = obs.startSpan('turn.A');
      final spanB = obs.startSpan('turn.B');
      expect(spanA.traceId, isNot(equals(spanB.traceId)));

      final aStarted = Completer<void>();
      final bStarted = Completer<void>();

      final results = await Future.wait([
        obs.runWithSpan(spanA, () async {
          final childA1 = obs.startSpan('child.A.1');
          aStarted.complete();
          await bStarted.future;
          await Future<void>.delayed(const Duration(milliseconds: 5));
          final childA2 = obs.startSpan('child.A.2');
          return [childA1, childA2];
        }),
        obs.runWithSpan(spanB, () async {
          await aStarted.future;
          final childB1 = obs.startSpan('child.B.1');
          bStarted.complete();
          await Future<void>.delayed(const Duration(milliseconds: 2));
          final childB2 = obs.startSpan('child.B.2');
          return [childB1, childB2];
        }),
      ]);

      final [childrenA, childrenB] = results;
      for (final child in childrenA) {
        expect(child.traceId, spanA.traceId);
        expect(child.parentSpanId, spanA.spanId);
      }
      for (final child in childrenB) {
        expect(child.traceId, spanB.traceId);
        expect(child.parentSpanId, spanB.spanId);
      }
    });

    test('mutating activeSpan inside runWithSpan is isolated to that zone and does not pollute fallback or siblings', () async {
      final outer = obs.startSpan('outer.fallback');
      obs.activeSpan = outer;

      final spanA = obs.startSpan('subagent.A', parent: outer);
      final spanB = obs.startSpan('subagent.B', parent: outer);

      final aMutated = Completer<void>();
      final bMutated = Completer<void>();

      final children = await Future.wait([
        obs.runWithSpan(spanA, () async {
          final llmA = obs.startSpan('llm.A');
          final prev = obs.activeSpan;
          obs.activeSpan = llmA;
          aMutated.complete();
          await bMutated.future;
          final httpA = obs.startSpan('http.A');
          obs.activeSpan = prev;
          return (llmA, httpA, obs.activeSpan);
        }),
        obs.runWithSpan(spanB, () async {
          await aMutated.future;
          final llmB = obs.startSpan('llm.B');
          final prev = obs.activeSpan;
          obs.activeSpan = llmB;
          bMutated.complete();
          final httpB = obs.startSpan('http.B');
          obs.activeSpan = prev;
          return (llmB, httpB, obs.activeSpan);
        }),
      ]);

      final (llmA, httpA, restoredA) = children[0];
      final (llmB, httpB, restoredB) = children[1];

      expect(httpA.parentSpanId, llmA.spanId);
      expect(httpB.parentSpanId, llmB.spanId);
      expect(restoredA, same(spanA));
      expect(restoredB, same(spanB));
      expect(obs.activeSpan, same(outer));
    });

    test(
      'runWithSpanSync scopes activeSpan synchronously and restores outer',
      () {
        final outer = obs.startSpan('outer');
        obs.activeSpan = outer;
        final inner = obs.startSpan('inner');

        final child = obs.runWithSpanSync(inner, () {
          expect(obs.activeSpan, same(inner));
          return obs.startSpan('sync.child');
        });

        expect(child.traceId, inner.traceId);
        expect(child.parentSpanId, inner.spanId);
        expect(obs.activeSpan, same(outer));
      },
    );

    test(
      'withSpan binds created span in a Zone for nested operations',
      () async {
        late ObservabilitySpan parentSpan;
        late ObservabilitySpan nestedSpan;

        await obs.withSpan<void>(
          'tool.fetch',
          kind: 'tool',
          body: (span) async {
            parentSpan = span;
            await Future<void>.delayed(Duration.zero);
            nestedSpan = obs.startSpan('http.fetch', kind: 'http');
          },
        );

        expect(nestedSpan.traceId, parentSpan.traceId);
        expect(nestedSpan.parentSpanId, parentSpan.spanId);
        expect(obs.activeSpan, isNull);
      },
    );

    test(
      'endSpan and endSpanOnce clear fallback activeSpan only when identical',
      () {
        final active = obs.startSpan('active');
        final other = obs.startSpan('other');
        obs.activeSpan = active;

        obs.endSpan(other);
        expect(obs.activeSpan, same(active));

        obs.endSpanOnce(other);
        expect(obs.activeSpan, same(active));

        obs.endSpanOnce(active);
        expect(obs.activeSpan, isNull);
        // Idempotent second call.
        obs.endSpanOnce(active);
        expect(sink.spans.where((s) => identical(s, active)), hasLength(1));

        final active2 = obs.startSpan('active2');
        obs.activeSpan = active2;
        obs.endSpan(active2);
        expect(obs.activeSpan, isNull);
      },
    );
  });
}
