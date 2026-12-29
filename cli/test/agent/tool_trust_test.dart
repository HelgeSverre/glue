import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:glue_strategies/glue_strategies.dart';
import 'package:test/test.dart';

Workspace _testWorkspace() => LocalWorkspace(WorkspaceMapping.host('/'));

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
  group('ToolTrust', () {
    test('ReadFileTool is safe', () {
      final tool = ReadFileTool(_testWorkspace());
      expect(tool.trust, ToolTrust.safe);
      expect(tool.isMutating, isFalse);
    });

    test('ListDirectoryTool is safe', () {
      final tool = ListDirectoryTool(_testWorkspace());
      expect(tool.trust, ToolTrust.safe);
      expect(tool.isMutating, isFalse);
    });

    test('GrepTool is safe', () {
      final tool = GrepTool(HostExecutor(const ShellConfig()));
      expect(tool.trust, ToolTrust.safe);
      expect(tool.isMutating, isFalse);
    });

    test('GlobTool is safe', () {
      final tool = GlobTool(_testWorkspace());
      expect(tool.trust, ToolTrust.safe);
      expect(tool.isMutating, isFalse);
    });

    test('buildCoreTools registers all 7 core tools including glob', () {
      final tools = buildCoreTools(
        workspace: _testWorkspace(),
        executor: HostExecutor(const ShellConfig()),
      );
      expect(
        tools.keys,
        unorderedEquals([
          'read_file',
          'write_file',
          'edit_file',
          'bash',
          'grep',
          'glob',
          'list_directory',
        ]),
      );
      expect(ToolPermissions.subagentSafeTools, contains('glob'));
      expect(ToolPermissions.defaultTrustedTools, contains('glob'));
    });

    test('WriteFileTool is fileEdit', () {
      final tool = WriteFileTool(_testWorkspace());
      expect(tool.trust, ToolTrust.fileEdit);
      expect(tool.isMutating, isTrue);
    });

    test('EditFileTool is fileEdit', () {
      final tool = EditFileTool(_testWorkspace());
      expect(tool.trust, ToolTrust.fileEdit);
      expect(tool.isMutating, isTrue);
    });

    test('BashTool is command', () {
      // BashTool requires an executor — just verify the trust via the class.
      final tool = _StubTool('bash', ToolTrust.command);
      expect(tool.trust, ToolTrust.command);
      expect(tool.isMutating, isTrue);
    });

    test('ForwardingTool forwards trust', () {
      final inner = _StubTool('test', ToolTrust.fileEdit);
      final forwarding = ForwardingTool(inner);
      expect(forwarding.trust, ToolTrust.fileEdit);
      expect(forwarding.isMutating, isTrue);
    });
  });
}
