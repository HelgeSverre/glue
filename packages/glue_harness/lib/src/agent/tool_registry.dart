/// The canonical tool registries.
///
/// Every Glue surface runs agents over the same filesystem/shell tools; the
/// difference between surfaces is which *optional* capability families they
/// add (web access, skills, subagents, MCP). Before this existed the core list
/// was written out by hand in three places, and the ACP surface had silently
/// fallen behind the TUI.
library;

import 'package:glue_harness/src/agent/tools.dart';
import 'package:glue_strategies/glue_strategies.dart';

/// The tools every agent surface exposes: the file/shell primitives the model
/// needs to do anything at all.
///
/// A tool belongs here when it needs no configuration beyond a
/// [Workspace] and a [CommandExecutor]. Anything that needs web credentials,
/// skill discovery, or a permission flow for children is added by the caller.
Map<String, Tool> buildCoreTools({
  required Workspace workspace,
  required CommandExecutor executor,
}) {
  return {
    'read_file': ReadFileTool(workspace),
    'write_file': WriteFileTool(workspace),
    'edit_file': EditFileTool(workspace),
    'bash': BashTool(executor),
    'grep': GrepTool(executor),
    'glob': GlobTool(workspace),
    'list_directory': ListDirectoryTool(workspace),
  };
}
