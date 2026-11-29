/// Typed wrappers around opaque identifier strings.
///
/// Dart 3 [extension type]s give us zero-cost wrappers that distinguish
/// IDs at the type level without runtime overhead. A function that asks
/// for a [SessionId] cannot accidentally be passed a [ProjectId].
library;

extension type const ProjectId(String value) {}

extension type const SessionId(String value) {}

extension type const TurnId(String value) {}

extension type const ToolCallId(String value) {}

extension type const SubagentId(String value) {}

extension type const SkillId(String value) {}

extension type const PermissionRequestId(String value) {}

/// e.g. `'anthropic'`, `'openai'`, `'ollama'`, `'copilot'`.
extension type const ProviderId(String value) {}

// `ModelRef` is deliberately a structured class rather than an extension
// type — it carries a provider + model pair and parses `provider/model`.
// See `model_ref.dart`.
