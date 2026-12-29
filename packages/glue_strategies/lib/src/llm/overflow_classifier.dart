import 'package:glue_core/glue_core.dart';

/// Classifies provider errors as context-window or payload-size overflows.
///
/// Pattern table synthesized from primary-source provider error surfaces across
/// Anthropic, OpenAI, Google Gemini, AWS Bedrock, xAI, Groq, OpenRouter,
/// GitHub Copilot, DashScope/Qwen, Ollama, llama.cpp, LM Studio, vLLM, and
/// Malm. Explicit exclusions guard against misclassifying throttling/rate-limit
/// 429s or invalid `max_tokens` parameter errors as context overflows.
class OverflowClassifier {
  const OverflowClassifier._();

  /// Errors that mention "tokens" or "limit" but are NOT context overflows
  /// (e.g. AWS Bedrock `"Too many tokens, please wait..."` throttling or
  /// invalid `max_tokens` request parameters).
  static final List<RegExp> _nonOverflowPatterns = [
    RegExp(r'throttling\s*(?:error|exception)', caseSensitive: false),
    RegExp(r'rate\s*limit', caseSensitive: false),
    RegExp(r'too\s+many\s+requests', caseSensitive: false),
    RegExp(r'\b429\b', caseSensitive: false),
    RegExp(r'service\s+unavailable', caseSensitive: false),
    RegExp(
      r'too\s+many\s+tokens(?:\s+per\s+(?:day|minute|second))?,?\s*please\s+wait',
      caseSensitive: false,
    ),
    RegExp(r'max[_ ]tokens\s+must\s+be\s+less\s+than', caseSensitive: false),
    RegExp(r'max_output_tokens', caseSensitive: false),
  ];

  /// Byte/payload-size caps (413 / body size exceeded). Still recoverable via
  /// compaction/flattening (dropping inline media & old verbosity).
  static final List<RegExp> _payloadTooLargePatterns = [
    RegExp(r'request_too_large', caseSensitive: false),
    RegExp(r'request\s+entity\s+too\s+large', caseSensitive: false),
    RegExp(r'payload\s+too\s+large', caseSensitive: false),
    RegExp(r'decoded\s+body\s+exceeds\s+\d+\s+bytes', caseSensitive: false),
    RegExp(r'use\s+a\s+smaller\s+request\s+size', caseSensitive: false),
    RegExp(
      r'(?:api\s+error\s+\(?413\)?|\bhttp\s+413\b|^413(?:\s|:|$))',
      caseSensitive: false,
    ),
  ];

  /// Context-window token overflow patterns across cloud and local providers.
  static final List<RegExp> _contextOverflowPatterns = [
    // Anthropic
    RegExp(r'prompt\s+(?:is\s+)?too\s+long', caseSensitive: false),
    RegExp(r'input\s+is\s+too\s+long', caseSensitive: false),
    // OpenAI / Malm / vLLM / LiteLLM / Ollama / llama.cpp / LM Studio / z.ai
    RegExp(r'context[_ ]length[_ ]exceeded', caseSensitive: false),
    RegExp(r'model_context_window_exceeded', caseSensitive: false),
    RegExp(r'maximum\s+context\s+length', caseSensitive: false),
    RegExp(
      r'exceeds\s+(?:the\s+)?(?:model.?s\s+)?(?:maximum\s+)?(?:\d+\s+token\s+)?context\s+(?:window|length|size)',
      caseSensitive: false,
    ),
    RegExp(r'context\s+(?:window|size)\s+exceeded', caseSensitive: false),
    RegExp(r'exceeds\s+the\s+available\s+context\s+size', caseSensitive: false),
    RegExp(r'greater\s+than\s+the\s+context\s+length', caseSensitive: false),
    RegExp(r'prompt\s+exceeds\s+(?:max|\d+\s+token)', caseSensitive: false),
    // Google Gemini
    RegExp(
      r'input\s+token\s+count.*exceeds\s+the\s+maximum',
      caseSensitive: false,
    ),
    RegExp(
      r'exceeds\s+the\s+maximum\s+number\s+of\s+tokens',
      caseSensitive: false,
    ),
    // xAI / Groq / GitHub Copilot / DashScope / generic
    RegExp(r'maximum\s+prompt\s+length', caseSensitive: false),
    RegExp(
      r'reduce\s+the\s+length\s+of\s+the\s+messages',
      caseSensitive: false,
    ),
    RegExp(r'exceeds\s+the\s+limit\s+of\s+\d+', caseSensitive: false),
    RegExp(r'range\s+of\s+input\s+length\s+should\s+be', caseSensitive: false),
    RegExp(r'too\s+many\s+tokens', caseSensitive: false),
    RegExp(r'token\s+limit\s+exceeded', caseSensitive: false),
  ];

  /// Classifies [error] into a [ContextOverflowException] or returns `null`.
  static ContextOverflowException? classify(Object error) {
    if (error is ContextOverflowException) return error;

    final raw = error.toString();
    if (_nonOverflowPatterns.any((pattern) => pattern.hasMatch(raw))) {
      return null;
    }

    if (_payloadTooLargePatterns.any((pattern) => pattern.hasMatch(raw))) {
      return ContextOverflowException(
        provider: _guessProvider(raw),
        rawMessage: raw,
        isPayloadTooLarge: true,
      );
    }

    if (_contextOverflowPatterns.any((pattern) => pattern.hasMatch(raw))) {
      return ContextOverflowException(
        provider: _guessProvider(raw),
        rawMessage: raw,
      );
    }

    return null;
  }

  static String _guessProvider(String raw) {
    final lower = raw.toLowerCase();
    if (lower.contains('anthropic')) return 'anthropic';
    if (lower.contains('openai')) return 'openai';
    if (lower.contains('gemini') || lower.contains('google')) return 'gemini';
    if (lower.contains('ollama')) return 'ollama';
    if (lower.contains('malm')) return 'malm';
    return 'unknown';
  }
}
