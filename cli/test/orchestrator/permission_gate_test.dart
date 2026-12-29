import 'package:glue_core/glue_core.dart' as core;
import 'package:glue_harness/glue_harness.dart';
import 'package:test/test.dart';

class _StubTool extends Tool {
  final String _name;
  final ToolTrust _trust;

  _StubTool(this._name, this._trust);

  @override
  String get name => _name;

  @override
  String get description => 'stub';

  @override
  List<ToolParameter> get parameters => const [];

  @override
  Future<ToolResult> execute(Map<String, dynamic> args) async =>
      ToolResult(content: 'ok');

  @override
  ToolTrust get trust => _trust;
}

void main() {
  final tools = <String, Tool>{
    'read_file': _StubTool('read_file', ToolTrust.safe),
    'write_file': _StubTool('write_file', ToolTrust.fileEdit),
    'bash': _StubTool('bash', ToolTrust.command),
  };

  group('confirm approval', () {
    final gate = PermissionGate(
      approvalMode: ApprovalMode.confirm,
      trustedTools: const {'read_file'},
      tools: tools,
      cwd: '/tmp/project',
    );

    test('allows trusted tools', () {
      final call = ToolCall(
        id: const core.ToolCallId('1'),
        name: 'read_file',
        arguments: const {'path': 'a.txt'},
      );
      expect(gate.resolve(call), PermissionDecision.allow);
    });

    test('allows safe untrusted tools', () {
      // read_file is trusted; use a different safe tool to cover the
      // "!isMutating" branch without relying on trust.
      final safeOnly = <String, Tool>{
        'read_file': _StubTool('read_file', ToolTrust.safe),
      };
      final safeGate = PermissionGate(
        approvalMode: ApprovalMode.confirm,
        trustedTools: const {},
        tools: safeOnly,
        cwd: '/tmp/project',
      );
      final call = ToolCall(
        id: const core.ToolCallId('1'),
        name: 'read_file',
        arguments: const {'path': 'a.txt'},
      );
      expect(safeGate.resolve(call), PermissionDecision.allow);
    });

    test('asks for untrusted mutating tools', () {
      final call = ToolCall(
        id: const core.ToolCallId('2'),
        name: 'bash',
        arguments: const {'command': 'ls'},
      );
      expect(gate.resolve(call), PermissionDecision.ask);
    });

    test('denies unknown tool', () {
      final call = ToolCall(
        id: const core.ToolCallId('3'),
        name: 'missing',
        arguments: const {},
      );
      expect(gate.resolve(call), PermissionDecision.deny);
    });
  });

  group('auto approval', () {
    final gate = PermissionGate(
      approvalMode: ApprovalMode.auto,
      trustedTools: const {},
      tools: tools,
      cwd: '/tmp/project',
    );

    test('allows everything', () {
      final call = ToolCall(
        id: const core.ToolCallId('1'),
        name: 'bash',
        arguments: const {'command': 'rm -rf /'},
      );
      expect(gate.resolve(call), PermissionDecision.allow);
    });

    test('still denies unknown tool', () {
      final call = ToolCall(
        id: const core.ToolCallId('2'),
        name: 'missing',
        arguments: const {},
      );
      expect(gate.resolve(call), PermissionDecision.deny);
    });
  });

  group('needsEarlyConfirmation', () {
    test('no confirmation needed in auto mode', () {
      final gate = PermissionGate(
        approvalMode: ApprovalMode.auto,
        trustedTools: const {},
        tools: tools,
        cwd: '/tmp/project',
      );
      expect(gate.needsEarlyConfirmation('bash'), isFalse);
    });

    test('no confirmation for safe tools in confirm mode', () {
      final gate = PermissionGate(
        approvalMode: ApprovalMode.confirm,
        trustedTools: const {},
        tools: tools,
        cwd: '/tmp/project',
      );
      expect(gate.needsEarlyConfirmation('read_file'), isFalse);
    });

    test('no confirmation for trusted tools', () {
      final gate = PermissionGate(
        approvalMode: ApprovalMode.confirm,
        trustedTools: const {'bash'},
        tools: tools,
        cwd: '/tmp/project',
      );
      expect(gate.needsEarlyConfirmation('bash'), isFalse);
    });

    test('confirmation needed for untrusted mutating tools', () {
      final gate = PermissionGate(
        approvalMode: ApprovalMode.confirm,
        trustedTools: const {},
        tools: tools,
        cwd: '/tmp/project',
      );
      expect(gate.needsEarlyConfirmation('bash'), isTrue);
    });

    test('unknown tool requires confirmation', () {
      final gate = PermissionGate(
        approvalMode: ApprovalMode.confirm,
        trustedTools: const {},
        tools: tools,
        cwd: '/tmp/project',
      );
      expect(gate.needsEarlyConfirmation('missing'), isTrue);
    });

    test('call_tool requires early confirmation only in confirm mode', () {
      final catalog = DeferredToolCatalog();
      final callTools = <String, Tool>{'call_tool': CallTool(catalog)};
      final confirmGate = PermissionGate(
        approvalMode: ApprovalMode.confirm,
        trustedTools: const {'call_tool'},
        tools: callTools,
        cwd: '/tmp/project',
      );
      final autoGate = PermissionGate(
        approvalMode: ApprovalMode.auto,
        trustedTools: const {},
        tools: callTools,
        cwd: '/tmp/project',
      );

      expect(confirmGate.needsEarlyConfirmation('call_tool'), isTrue);
      expect(autoGate.needsEarlyConfirmation('call_tool'), isFalse);
    });
  });

  group('CallTool target-aware permissions', () {
    late DeferredToolCatalog catalog;

    setUp(() {
      catalog = DeferredToolCatalog()
        ..registerAll([
          _StubTool('web_search', ToolTrust.safe),
          _StubTool('github__create_issue', ToolTrust.command),
          _StubTool('linear__delete_issue', ToolTrust.command),
        ]);
    });

    test('effectiveToolName unwraps deferred target name with fallback', () {
      final gate = PermissionGate(
        approvalMode: ApprovalMode.confirm,
        trustedTools: const {},
        tools: {...tools, 'call_tool': CallTool(catalog)},
        cwd: '/tmp/project',
      );

      expect(
        gate.effectiveToolName(
          ToolCall(
            id: const core.ToolCallId('1'),
            name: 'bash',
            arguments: const {'command': 'ls'},
          ),
        ),
        'bash',
      );
      expect(
        gate.effectiveToolName(
          ToolCall(
            id: const core.ToolCallId('2'),
            name: 'call_tool',
            arguments: const {
              'name': 'github__create_issue',
              'arguments': {'title': 'Bug'},
            },
          ),
        ),
        'github__create_issue',
      );
      expect(
        gate.effectiveToolName(
          ToolCall(
            id: const core.ToolCallId('3'),
            name: 'call_tool',
            arguments: const {},
          ),
        ),
        'call_tool',
      );
    });

    test('safe deferred target auto-approves in confirm mode', () {
      final gate = PermissionGate(
        approvalMode: ApprovalMode.confirm,
        trustedTools: const {},
        tools: {'call_tool': CallTool(catalog)},
        cwd: '/tmp/project',
      );

      final call = ToolCall(
        id: const core.ToolCallId('1'),
        name: 'call_tool',
        arguments: const {
          'name': 'web_search',
          'arguments': {'query': 'dart'},
        },
      );
      expect(gate.resolve(call), PermissionDecision.allow);
    });

    test('mutating deferred target asks in confirm mode', () {
      final gate = PermissionGate(
        approvalMode: ApprovalMode.confirm,
        trustedTools: const {},
        tools: {'call_tool': CallTool(catalog)},
        cwd: '/tmp/project',
      );

      final call = ToolCall(
        id: const core.ToolCallId('2'),
        name: 'call_tool',
        arguments: const {
          'name': 'github__create_issue',
          'arguments': {'title': 'Fix'},
        },
      );
      expect(gate.resolve(call), PermissionDecision.ask);
    });

    test('trusting one deferred target approves it without trusting sibling targets or blanket call_tool', () {
      final gate = PermissionGate(
        approvalMode: ApprovalMode.confirm,
        trustedTools: const {'github__create_issue', 'call_tool'},
        tools: {'call_tool': CallTool(catalog)},
        cwd: '/tmp/project',
      );

      final trustedCall = ToolCall(
        id: const core.ToolCallId('1'),
        name: 'call_tool',
        arguments: const {'name': 'github__create_issue'},
      );
      final untrustedCall = ToolCall(
        id: const core.ToolCallId('2'),
        name: 'call_tool',
        arguments: const {'name': 'linear__delete_issue'},
      );

      expect(gate.resolve(trustedCall), PermissionDecision.allow);
      expect(gate.resolve(untrustedCall), PermissionDecision.ask);
    });

    test('allowFilter-blocked deferred target denies even in auto mode', () {
      final filteredCallTool = CallTool(
        catalog,
        allowFilter: (tool) => !tool.isMutating,
      );
      final confirmGate = PermissionGate(
        approvalMode: ApprovalMode.confirm,
        trustedTools: const {'github__create_issue'},
        tools: {'call_tool': filteredCallTool},
        cwd: '/tmp/project',
      );
      final autoGate = PermissionGate(
        approvalMode: ApprovalMode.auto,
        trustedTools: const {},
        tools: {'call_tool': filteredCallTool},
        cwd: '/tmp/project',
      );

      final blockedCall = ToolCall(
        id: const core.ToolCallId('1'),
        name: 'call_tool',
        arguments: const {'name': 'github__create_issue'},
      );
      expect(confirmGate.resolve(blockedCall), PermissionDecision.deny);
      expect(autoGate.resolve(blockedCall), PermissionDecision.deny);
    });

    test('unknown or missing deferred target allows so CallTool returns a clean error', () {
      final gate = PermissionGate(
        approvalMode: ApprovalMode.confirm,
        trustedTools: const {},
        tools: {'call_tool': CallTool(catalog)},
        cwd: '/tmp/project',
      );

      final unknownCall = ToolCall(
        id: const core.ToolCallId('1'),
        name: 'call_tool',
        arguments: const {'name': 'does_not_exist'},
      );
      final missingNameCall = ToolCall(
        id: const core.ToolCallId('2'),
        name: 'call_tool',
        arguments: const {},
      );
      expect(gate.resolve(unknownCall), PermissionDecision.allow);
      expect(gate.resolve(missingNameCall), PermissionDecision.allow);
    });
  });
}
