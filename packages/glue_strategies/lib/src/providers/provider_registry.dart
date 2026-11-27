/// The single list of provider adapters Glue ships.
///
/// Two composition roots build an [AdapterRegistry]: `GlueConfig.load`, which
/// needs one before observability exists, and `ServiceLocator.create`, which
/// rebuilds it with every HTTP client wrapped for tracing. Keeping the list in
/// one function is what stops a provider from being registered on one path and
/// missing on the other — the failure mode that silently hid the Copilot auth
/// client from the config-built registry.
library;

import 'package:glue_strategies/src/credentials/credential_store.dart';
import 'package:glue_strategies/src/providers/anthropic_adapter.dart';
import 'package:glue_strategies/src/providers/copilot_adapter.dart';
import 'package:glue_strategies/src/providers/gemini_provider.dart';
import 'package:glue_strategies/src/providers/ollama_adapter.dart';
import 'package:glue_strategies/src/providers/openai_compatible_adapter.dart';
import 'package:glue_strategies/src/providers/provider_adapter.dart';
import 'package:http/http.dart' as http;

/// Builds an HTTP client for provider traffic. [spanKind] labels the
/// outbound call (e.g. `llm.anthropic`) so tracing can group it.
typedef ProviderHttpClientFactory = http.Client Function(String spanKind);

/// Every provider adapter Glue ships, wired to [credentialStore].
///
/// [httpClientFactory] is `null` on the pre-observability path, where a plain
/// `http.Client` is correct.
AdapterRegistry buildProviderAdapters({
  required CredentialStore credentialStore,
  ProviderHttpClientFactory? httpClientFactory,
  bool anthropicPromptCacheEnabled = true,
}) {
  final mkHttp = httpClientFactory ?? ((_) => http.Client());
  return AdapterRegistry([
    AnthropicAdapter(
      requestClientFactory: () => mkHttp('llm.anthropic'),
      promptCacheEnabled: anthropicPromptCacheEnabled,
    ),
    OpenAiCompatibleAdapter(requestClientFactory: () => mkHttp('llm.openai')),
    OllamaAdapter(requestClientFactory: () => mkHttp('llm.ollama')),
    CopilotAdapter(
      credentialStore: credentialStore,
      client: mkHttp('llm.copilot.auth'),
      requestClientFactory: () => mkHttp('llm.copilot'),
    ),
    GeminiProvider(requestClientFactory: () => mkHttp('llm.gemini')),
  ]);
}
