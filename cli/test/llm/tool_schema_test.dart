import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:glue_strategies/glue_strategies.dart';
import 'package:test/test.dart';

class _ArrayParamTool extends Tool {
  @override
  String get name => 'array_param_tool';

  @override
  String get description => 'Tool with an array-typed parameter.';

  @override
  List<ToolParameter> get parameters => const [
    ToolParameter(
      name: 'items_list',
      type: 'array',
      description: 'A list of strings.',
      items: {'type': 'string'},
    ),
  ];

  @override
  Future<ToolResult> execute(Map<String, dynamic> args) async =>
      ToolResult(content: '');
}

void main() {
  final tool = ReadFileTool(LocalWorkspace(WorkspaceMapping.host('/')));

  group('AnthropicToolEncoder', () {
    test('produces Anthropic-native schema', () {
      const encoder = AnthropicToolEncoder();
      final schemas = encoder.encodeAll([tool]);

      expect(schemas, hasLength(1));
      final s = schemas.first;
      expect(s['name'], 'read_file');
      expect(s['description'], isNotEmpty);
      expect(s, contains('input_schema'));
      final inputSchema = s['input_schema'] as Map<String, dynamic>;
      expect(inputSchema['type'], 'object');
      expect(inputSchema['properties'], contains('path'));
    });

    test('includes items on array-typed parameters', () {
      const encoder = AnthropicToolEncoder();
      final schemas = encoder.encodeAll([_ArrayParamTool()]);
      final props =
          (schemas.first['input_schema'] as Map<String, dynamic>)['properties']
              as Map<String, dynamic>;
      final itemsList = props['items_list'] as Map<String, dynamic>;
      expect(itemsList['type'], 'array');
      expect(itemsList['items'], {'type': 'string'});
    });
  });

  group('OpenAiResponsesToolEncoder', () {
    test('produces the flat Responses API shape', () {
      const encoder = OpenAiResponsesToolEncoder();
      final schemas = encoder.encodeAll([tool]);
      final s = schemas.single;
      expect(s['type'], 'function');
      expect(s['name'], 'read_file');
      expect(s['description'], isNotEmpty);
      expect(s, isNot(contains('function')));
      final params = s['parameters'] as Map<String, dynamic>;
      expect(params['type'], 'object');
      expect(params['properties'], contains('path'));
      expect(params['required'], contains('path'));
    });

    test('keeps array item schemas for strict validation', () {
      const encoder = OpenAiResponsesToolEncoder();
      final params =
          encoder.encodeAll([_ArrayParamTool()]).single['parameters']
              as Map<String, dynamic>;
      final itemsList =
          (params['properties'] as Map<String, dynamic>)['items_list']
              as Map<String, dynamic>;
      expect(itemsList['type'], 'array');
      expect(itemsList['items'], {'type': 'string'});
    });

    test('shares its parameters object with the chat encoder', () {
      final chat = const OpenAiToolEncoder().encodeAll([tool]).single;
      final responses = const OpenAiResponsesToolEncoder().encodeAll([
        tool,
      ]).single;
      expect(
        (chat['function'] as Map<String, dynamic>)['parameters'],
        responses['parameters'],
      );
    });
  });

  group('OpenAiToolEncoder', () {
    test('produces OpenAI function-calling schema', () {
      const encoder = OpenAiToolEncoder();
      final schemas = encoder.encodeAll([tool]);

      expect(schemas, hasLength(1));
      final s = schemas.first;
      expect(s['type'], 'function');
      final fn = s['function'] as Map<String, dynamic>;
      expect(fn['name'], 'read_file');
      expect(fn['description'], isNotEmpty);
      final params = fn['parameters'] as Map<String, dynamic>;
      expect(params['type'], 'object');
      expect(params['properties'], contains('path'));
    });

    test('includes items on array-typed parameters', () {
      const encoder = OpenAiToolEncoder();
      final schemas = encoder.encodeAll([_ArrayParamTool()]);
      final params =
          (schemas.first['function'] as Map<String, dynamic>)['parameters']
              as Map<String, dynamic>;
      final props = params['properties'] as Map<String, dynamic>;
      final itemsList = props['items_list'] as Map<String, dynamic>;
      expect(itemsList['type'], 'array');
      expect(itemsList['items'], {
        'type': 'string',
      }, reason: 'OpenAI strict validator requires items on array schemas');
    });
  });
}
