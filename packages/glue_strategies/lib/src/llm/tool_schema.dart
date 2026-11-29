import 'package:glue_core/glue_core.dart';

/// Encodes [Tool] definitions into provider-specific JSON schemas.
sealed class ToolSchemaEncoder {
  const ToolSchemaEncoder();

  List<Map<String, dynamic>> encodeAll(List<Tool> tools);
}

/// Anthropic Messages API tool format.
///
/// Uses the existing `Tool.toSchema()` which already produces
/// `{name, description, input_schema: {type, properties, required}}`.
class AnthropicToolEncoder extends ToolSchemaEncoder {
  const AnthropicToolEncoder();

  @override
  List<Map<String, dynamic>> encodeAll(List<Tool> tools) {
    return tools.map((t) => t.toSchema()).toList();
  }
}

/// Gemini Developer API tool format.
///
/// Wraps every declaration in a single `{functionDeclarations: [...]}` entry
/// and uppercases JSON-Schema `type` values (Gemini expects `OBJECT`, `STRING`,
/// `ARRAY`, etc.). Per-parameter `items` schemas are also walked so array
/// element types stay valid.
class GeminiToolEncoder extends ToolSchemaEncoder {
  const GeminiToolEncoder();

  @override
  List<Map<String, dynamic>> encodeAll(List<Tool> tools) {
    return [
      {
        'functionDeclarations': tools.map((t) {
          return {
            'name': t.name,
            'description': t.description,
            'parameters': {
              'type': 'OBJECT',
              'properties': Map.fromEntries(
                t.parameters.map(
                  (p) => MapEntry(p.name, _upperType(p.toSchema())),
                ),
              ),
              'required': t.requiredParameters.map((p) => p.name).toList(),
            },
          };
        }).toList(),
      },
    ];
  }

  static Map<String, dynamic> _upperType(Map<String, dynamic> schema) {
    final out = <String, dynamic>{...schema};
    final type = out['type'];
    if (type is String) {
      out['type'] = type.toUpperCase();
    }
    final items = out['items'];
    if (items is Map<String, dynamic>) {
      out['items'] = _upperType(items);
    }
    return out;
  }
}

/// OpenAI Chat Completions function-calling format.
///
/// Wraps each tool in `{type: "function", function: {name, description, parameters}}`.
class OpenAiToolEncoder extends ToolSchemaEncoder {
  const OpenAiToolEncoder();

  @override
  List<Map<String, dynamic>> encodeAll(List<Tool> tools) {
    return tools.map((t) {
      return {
        'type': 'function',
        'function': {
          'name': t.name,
          'description': t.description,
          'parameters': openAiParameters(t),
        },
      };
    }).toList();
  }
}

/// OpenAI Responses API tool format.
///
/// Same fields as Chat Completions but *flat* — no `function` wrapper. The
/// client used to assemble this by hand, which made it the one place a new
/// tool-schema rule could be forgotten.
class OpenAiResponsesToolEncoder extends ToolSchemaEncoder {
  const OpenAiResponsesToolEncoder();

  @override
  List<Map<String, dynamic>> encodeAll(List<Tool> tools) {
    return tools.map((t) {
      return {
        'type': 'function',
        'name': t.name,
        'description': t.description,
        'parameters': openAiParameters(t),
      };
    }).toList();
  }
}

/// The JSON-Schema `parameters` object both OpenAI APIs expect.
Map<String, dynamic> openAiParameters(Tool tool) => {
  'type': 'object',
  'properties': Map.fromEntries(
    tool.parameters.map((p) => MapEntry(p.name, p.toSchema())),
  ),
  'required': tool.requiredParameters.map((p) => p.name).toList(),
};
