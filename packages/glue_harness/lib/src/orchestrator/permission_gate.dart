import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/src/config/approval_mode.dart';
import 'package:glue_harness/src/tools/deferred_tool_catalog.dart';

enum PermissionDecision { allow, ask, deny }

/// Pure permission decision logic for tool calls.
///
/// Combines [ApprovalMode] (confirm vs auto) with per-tool trust and the
/// user's trusted-tool allowlist. When [call] targets [CallTool], inspects the
/// underlying deferred target tool so safe targets auto-approve, mutating
/// targets prompt with the real tool identity, and "always allow" never
/// grants a blanket bypass on `call_tool`.
class PermissionGate {
  final ApprovalMode approvalMode;
  final Set<String> trustedTools;
  final Map<String, Tool> tools;
  final String cwd;

  const PermissionGate({
    required this.approvalMode,
    required this.trustedTools,
    required this.tools,
    required this.cwd,
  });

  /// Canonical tool identity for approval prompts and trust persistence.
  ///
  /// For `call_tool`, resolves the underlying deferred tool name so trusting
  /// a single deferred tool never blanket-trusts every other deferred tool.
  String effectiveToolName(ToolCall call) {
    final tool = tools[call.name];
    if (tool is CallTool) {
      return CallTool.targetNameFromArgs(call.arguments) ?? call.name;
    }
    return call.name;
  }

  PermissionDecision resolve(ToolCall call) {
    final tool = tools[call.name];
    if (tool == null) return PermissionDecision.deny;

    if (tool is CallTool) {
      final targetName = CallTool.targetNameFromArgs(call.arguments);
      // Missing or unknown target name: let CallTool.execute return a clean
      // "not found — run tool_search" message without executing anything.
      if (targetName == null || tool.catalog.find(targetName) == null) {
        return PermissionDecision.allow;
      }
      final target = tool.resolveTarget(call.arguments);
      if (target == null) return PermissionDecision.deny;

      if (approvalMode == ApprovalMode.auto) {
        return PermissionDecision.allow;
      }
      if (!target.isMutating || isTrusted(target.name)) {
        return PermissionDecision.allow;
      }
      return PermissionDecision.ask;
    }

    if (approvalMode == ApprovalMode.auto) {
      return PermissionDecision.allow;
    }

    // confirm mode: safe tools and trusted tools auto-approve.
    if (!tool.isMutating || isTrusted(call.name)) {
      return PermissionDecision.allow;
    }

    return PermissionDecision.ask;
  }

  bool isTrusted(String toolName) => trustedTools.contains(toolName);

  /// Whether this tool needs confirmation at ToolCallPending time.
  bool needsEarlyConfirmation(String toolName) {
    final tool = tools[toolName];
    if (tool == null) return true;

    if (approvalMode == ApprovalMode.auto) return false;
    if (tool is CallTool) return true;
    if (isTrusted(toolName)) return false;
    if (!tool.isMutating) return false;
    return true;
  }
}
