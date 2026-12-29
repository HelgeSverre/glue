import 'dart:convert';
import 'dart:typed_data';

import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

class _FakeClient extends http.BaseClient {
  http.BaseRequest? lastRequest;
  Object? lastBody;
  Uint8List? lastBodyBytes;
  Map<String, String>? lastHeaders;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    lastRequest = request;
    lastHeaders = request.headers;
    if (request is http.Request) {
      lastBodyBytes = request.bodyBytes;
      if ((request.headers['Content-Type'] ?? '').contains('json')) {
        lastBody = request.body;
      }
    }
    return http.StreamedResponse(const Stream<List<int>>.empty(), 200);
  }
}

class _CapturingSink extends ObservabilitySink {
  final List<ObservabilitySpan> spans = [];

  @override
  void onSpan(ObservabilitySpan span) => spans.add(span);

  @override
  Future<void> flush() async {}

  @override
  Future<void> close() async {}
}

class _ScriptedLlm implements LlmClient {
  _ScriptedLlm(this.turns);

  final List<Stream<LlmChunk> Function()> turns;
  int _index = 0;

  @override
  Stream<LlmChunk> stream(List<Message> messages, {List<Tool>? tools}) {
    return turns[_index++]();
  }
}

class _EchoTool extends Tool {
  @override
  String get name => 'echo_tool';

  @override
  String get description => 'Echoes input';

  @override
  List<ToolParameter> get parameters => const [
    ToolParameter(name: 'text', type: 'string', description: 'Text to echo'),
  ];

  @override
  Future<ToolResult> execute(Map<String, dynamic> args) async =>
      ToolResult(content: 'echo:${args['text']}');
}

void main() {
  test('normalizes base endpoint to OTLP traces endpoint', () {
    final normalized = normalizeOtlpTracesEndpoint(
      'https://app.phoenix.arize.com/s/helge-sverre',
    );
    expect(
      normalized.toString(),
      'https://app.phoenix.arize.com/s/helge-sverre/v1/traces',
    );
  });

  test(
    'exports spans as OTLP/HTTP protobuf by default (application/x-protobuf)',
    () async {
      final client = _FakeClient();
      final sink = OtlpHttpTraceSink(
        config: const OtelConfig(
          enabled: true,
          endpoint: 'https://collector.example.test',
          headers: {'Authorization': 'Bearer secret'},
          serviceName: 'glue-proto-test',
          resourceAttributes: {'openinference.project.name': 'proto-project'},
        ),
        client: client,
      );

      final span = ObservabilitySpan(
        name: 'llm.stream',
        kind: 'llm',
        attributes: {
          'openinference.span.kind': 'LLM',
          'gen_ai.operation.name': 'chat',
          'gen_ai.usage.input_tokens': 42,
          'llm.cache_savings_pct': 75.5,
          'flag': true,
          'tags': ['a', 'b'],
        },
      );
      span.addEvent('llm.first_token', attributes: {'seq': 1});
      span.end(extra: {'error': true, 'error.message': 'upstream 502'});
      sink.onSpan(span);

      await sink.flush();

      expect(
        client.lastRequest?.url.toString(),
        'https://collector.example.test/v1/traces',
      );
      expect(client.lastHeaders?['Authorization'], 'Bearer secret');
      expect(client.lastHeaders?['Content-Type'], 'application/x-protobuf');
      final bytes = client.lastBodyBytes!;
      expect(bytes, isNotEmpty);
      // Verify protobuf binary envelope starts with ExportTraceServiceRequest
      // field 1 (resource_spans, wire type 2 => tag 0x0A).
      expect(bytes.first, 0x0A);
      final latin1Body = latin1.decode(bytes);
      expect(latin1Body, contains('glue-proto-test'));
      expect(latin1Body, contains('proto-project'));
      expect(latin1Body, contains('service.instance.id'));
      expect(latin1Body, contains('llm.stream'));
      expect(latin1Body, contains('gen_ai.operation.name'));
      expect(latin1Body, contains('llm.first_token'));
      expect(latin1Body, contains('upstream 502'));

      await sink.close();
    },
  );

  test('resolveObservabilityConfig respects OTEL protocol env vars', () {
    final defaultCfg = resolveObservabilityConfig(null, {
      'OTEL_EXPORTER_OTLP_ENDPOINT': 'http://localhost:6006',
    });
    expect(defaultCfg.otel.protocol, 'http/protobuf');

    final jsonCfg = resolveObservabilityConfig(null, {
      'OTEL_EXPORTER_OTLP_ENDPOINT': 'http://localhost:13379',
      'OTEL_EXPORTER_OTLP_PROTOCOL': 'http/json',
    });
    expect(jsonCfg.otel.protocol, 'http/json');

    final tracesOverride = resolveObservabilityConfig(null, {
      'OTEL_EXPORTER_OTLP_ENDPOINT': 'http://localhost:13379',
      'OTEL_EXPORTER_OTLP_PROTOCOL': 'http/protobuf',
      'OTEL_EXPORTER_OTLP_TRACES_PROTOCOL': 'http/json',
    });
    expect(tracesOverride.otel.protocol, 'http/json');
  });

  test('exports spans as OTLP/JSON with integer enums, headers, and resource attrs', () async {
    final client = _FakeClient();
    final sink = OtlpHttpTraceSink(
      config: const OtelConfig(
        enabled: true,
        endpoint: 'https://collector.example.test',
        headers: {'Authorization': 'Bearer secret'},
        serviceName: 'glue-test',
        resourceAttributes: {'openinference.project.name': 'test-project'},
        protocol: 'http/json',
      ),
      client: client,
    );

    final parent = ObservabilitySpan(
      name: 'agent.turn',
      kind: 'agent',
      attributes: {
        'openinference.span.kind': 'AGENT',
        'session.id': 'sess-real-1',
      },
    );
    parent.addEvent('agent.started');
    parent.setStatus('ok');
    parent.end(extra: {'ok': true});
    sink.onSpan(parent);

    final child = ObservabilitySpan(
      name: 'llm.stream',
      kind: 'llm',
      traceId: parent.traceId,
      parentSpanId: parent.spanId,
      attributes: {
        'openinference.span.kind': 'LLM',
        'gen_ai.operation.name': 'chat',
        'llm.token_count.total': 10,
      },
    );
    child.end(extra: {'error': true, 'error.message': 'upstream 500'});
    sink.onSpan(child);

    await sink.flush();

    expect(
      client.lastRequest?.url.toString(),
      'https://collector.example.test/v1/traces',
    );
    expect(client.lastHeaders?['Authorization'], 'Bearer secret');
    expect(client.lastHeaders?['Content-Type'], 'application/json');

    final decoded = (jsonDecode(client.lastBody as String) as Map)
        .cast<String, dynamic>();
    final resourceSpans = decoded['resourceSpans'] as List;
    final firstResourceSpan = (resourceSpans.single as Map)
        .cast<String, dynamic>();
    final resource = (firstResourceSpan['resource'] as Map)
        .cast<String, dynamic>();
    final resourceAttrs = (resource['attributes'] as List)
        .cast<Map<String, dynamic>>();
    final resourceKeys = resourceAttrs.map((a) => a['key']).toSet();
    expect(resourceKeys, contains('service.instance.id'));
    expect(resourceKeys, isNot(contains('session.id')));
    expect(jsonEncode(resourceAttrs), contains('glue-test'));
    expect(jsonEncode(resourceAttrs), contains('test-project'));

    final scopeSpans = firstResourceSpan['scopeSpans'] as List;
    final firstScopeSpan = (scopeSpans.single as Map).cast<String, dynamic>();
    final spans = firstScopeSpan['spans'] as List;
    final firstSpan = (spans.first as Map).cast<String, dynamic>();
    final secondSpan = (spans[1] as Map).cast<String, dynamic>();
    expect(spans, hasLength(2));
    expect(firstSpan['traceId'], parent.traceId);
    expect(firstSpan['kind'], 1); // SPAN_KIND_INTERNAL
    expect((firstSpan['status'] as Map)['code'], 1); // STATUS_CODE_OK
    expect(secondSpan['parentSpanId'], parent.spanId);
    expect(secondSpan['kind'], 3); // SPAN_KIND_CLIENT
    expect((secondSpan['status'] as Map)['code'], 2); // STATUS_CODE_ERROR
    expect((secondSpan['status'] as Map)['message'], 'upstream 500');
    expect(jsonEncode(firstSpan), contains('agent.started'));

    await sink.close();
  });

  test(
    'startSpan inherits session.id and gen_ai.conversation.id from parent',
    () {
      final obs = Observability(debugController: DebugController());
      final turn = obs.startSpan(
        'agent.turn',
        kind: 'agent',
        attributes: {
          'session.id': 'sess-42',
          'gen_ai.conversation.id': 'sess-42',
        },
      );
      final child = obs.startSpan('llm.stream', kind: 'llm', parent: turn);
      expect(child.attributes['session.id'], 'sess-42');
      expect(child.attributes['gen_ai.conversation.id'], 'sess-42');
    },
  );

  test('semconv helpers normalize providers, models, and GenAI messages', () {
    expect(normalizeGenAiProvider('anthropic'), 'anthropic');
    expect(normalizeGenAiProvider('gemini'), 'gcp.gemini');
    expect(normalizeGenAiProvider('mistral'), 'mistral_ai');
    expect(normalizeGenAiProvider('malm'), 'malm');

    final qualified = resolveGenAiModel('anthropic/claude-haiku-5-5');
    expect(qualified.provider, 'anthropic');
    expect(qualified.model, 'claude-haiku-5-5');

    final explicit = resolveGenAiModel(
      'claude-haiku-5-5',
      providerId: 'anthropic',
    );
    expect(explicit.provider, 'anthropic');
    expect(explicit.model, 'claude-haiku-5-5');

    final inputJson = jsonDecode(
      encodeGenAiInputMessages([
        Message.user('hello'),
        Message.assistant(
          text: 'calling',
          toolCalls: [
            ToolCall(
              id: const ToolCallId('tc-1'),
              name: 'read_file',
              arguments: const {'path': 'a.dart'},
            ),
          ],
        ),
        Message.toolResult(
          callId: const ToolCallId('tc-1'),
          toolName: 'read_file',
          content: 'file body',
        ),
      ]),
    ) as List;
    expect(inputJson, hasLength(3));
    expect((inputJson[0] as Map)['role'], 'user');
    expect((inputJson[2] as Map)['role'], 'tool');
  });

  test(
    'AgentCore emits dual OTel GenAI + OpenInference spans with sibling tools',
    () async {
      final obs = Observability(debugController: DebugController());
      final sink = _CapturingSink();
      obs.addSink(sink);

      final turnSpan = obs.startSpan(
        'agent.turn',
        kind: 'agent',
        attributes: {
          'session.id': 'sess-tree-1',
          'gen_ai.conversation.id': 'sess-tree-1',
        },
      );
      obs.activeSpan = turnSpan;

      final tool = _EchoTool();
      final llm = _ScriptedLlm([
        () async* {
          yield ToolCallComplete(
            ToolCall(
              id: const ToolCallId('call-1'),
              name: 'echo_tool',
              arguments: const {'text': 'hi'},
            ),
          );
          yield UsageInfo(
            inputTokens: 12,
            outputTokens: 8,
            cacheReadTokens: 100,
            cacheCreationTokens: 25,
          );
        },
        () async* {
          yield TextDelta('Done!');
          yield UsageInfo(inputTokens: 20, outputTokens: 5);
        },
      ]);

      final core = AgentCore(
        llm: llm,
        tools: {'echo_tool': tool},
        modelId: 'claude-haiku-5-5',
        providerId: 'anthropic',
        obs: obs,
        traceParent: turnSpan,
      );

      await for (final event in core.run('say hi')) {
        if (event is AgentToolCall) {
          final res = await core.executeTool(event.call);
          core.completeToolCall(res);
        }
      }
      turnSpan.setStatus('ok');
      obs.endSpan(turnSpan);

      final llmSpans = sink.spans.where((s) => s.name == 'llm.stream').toList();
      final toolSpans = sink.spans
          .where((s) => s.name == 'tool.echo_tool')
          .toList();
      final iterSpans = sink.spans
          .where((s) => s.name == 'agent.iteration')
          .toList();

      expect(iterSpans, hasLength(2));
      expect(llmSpans, hasLength(2));
      expect(toolSpans, hasLength(1));

      // Tool span is a sibling of llm.stream under the first iterationSpan.
      expect(toolSpans.single.parentSpanId, iterSpans.first.spanId);
      expect(
        toolSpans.single.attributes['gen_ai.operation.name'],
        'execute_tool',
      );
      expect(toolSpans.single.attributes['gen_ai.tool.name'], 'echo_tool');
      expect(toolSpans.single.attributes['session.id'], 'sess-tree-1');
      expect(toolSpans.single.statusCode, 'ok');

      // First LLM span has dual OTel GenAI + OpenInference attributes & cache tokens.
      final firstLlm = llmSpans.first;
      expect(firstLlm.attributes['gen_ai.operation.name'], 'chat');
      expect(firstLlm.attributes['gen_ai.provider.name'], 'anthropic');
      expect(firstLlm.attributes['gen_ai.request.model'], 'claude-haiku-5-5');
      expect(firstLlm.attributes['gen_ai.response.model'], 'claude-haiku-5-5');
      expect(firstLlm.attributes['gen_ai.usage.input_tokens'], 12);
      expect(firstLlm.attributes['gen_ai.usage.output_tokens'], 8);
      expect(firstLlm.attributes['gen_ai.usage.cache_read.input_tokens'], 100);
      expect(
        firstLlm.attributes['gen_ai.usage.cache_creation.input_tokens'],
        25,
      );
      expect(firstLlm.attributes['llm.token_count.prompt'], 137);
      expect(firstLlm.attributes['llm.token_count.total'], 145);
      expect(
        firstLlm.attributes['llm.token_count.prompt_details.cache_read'],
        100,
      );
      expect(firstLlm.attributes['output.mime_type'], 'application/json');
      expect(firstLlm.attributes['output.value'], contains('echo_tool'));
      expect(firstLlm.attributes['openinference.span.kind'], 'LLM');
      expect(firstLlm.attributes['session.id'], 'sess-tree-1');
      expect(firstLlm.attributes['gen_ai.conversation.id'], 'sess-tree-1');
      expect(firstLlm.statusCode, 'ok');
    },
  );

  test('AgentCore marks llm.stream, agent.iteration, and agent.error as error on throw', () async {
    final obs = Observability(debugController: DebugController());
    final sink = _CapturingSink();
    obs.addSink(sink);

    final turnSpan = obs.startSpan(
      'agent.turn',
      kind: 'agent',
      attributes: {'session.id': 'sess-err-1'},
    );
    final llm = _ScriptedLlm([
      () async* {
        throw StateError('connection refused');
      },
    ]);

    final core = AgentCore(
      llm: llm,
      tools: const {},
      modelId: 'qwen4-35b-a3b',
      providerId: 'malm',
      obs: obs,
      traceParent: turnSpan,
    );

    final events = await core.run('hello').toList();
    expect(events.whereType<AgentError>(), hasLength(1));

    final llmSpan = sink.spans.singleWhere((s) => s.name == 'llm.stream');
    final iterSpan = sink.spans.singleWhere((s) => s.name == 'agent.iteration');
    final errSpan = sink.spans.singleWhere((s) => s.name == 'agent.error');

    expect(llmSpan.statusCode, 'error');
    expect(llmSpan.statusMessage, contains('connection refused'));
    expect(iterSpan.statusCode, 'error');
    expect(errSpan.statusCode, 'error');
    expect(llmSpan.attributes['session.id'], 'sess-err-1');
    expect(iterSpan.attributes['session.id'], 'sess-err-1');
    expect(errSpan.attributes['session.id'], 'sess-err-1');
  });
}
