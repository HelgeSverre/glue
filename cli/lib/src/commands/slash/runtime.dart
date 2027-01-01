import 'package:glue_runtimes/daytona.dart';
import 'package:glue_runtimes/modal.dart';
import 'package:glue_runtimes/sprites.dart';
import 'package:glue_strategies/glue_strategies.dart';

import 'package:glue/src/commands/slash_command_context.dart';
import 'package:glue/src/commands/slash_commands.dart';

/// `/runtime` — shows the active execution runtime and the registered
/// cloud adapters available to switch to.
class RuntimeCommand extends SlashCommand {
  RuntimeCommand(this.ctx);

  final SlashCommandContext ctx;

  @override
  String get name => 'runtime';

  @override
  String get description => 'Show the active execution runtime';

  @override
  String execute(List<String> args) {
    final config = ctx.config;
    final buf = StringBuffer();
    if (config == null) {
      return 'No active config — runtime is not yet resolved.';
    }
    final active = config.effectiveRuntime;
    buf.writeln('Active runtime: $active');
    switch (active) {
      case 'host':
        buf.writeln('  Commands run on the host shell (no isolation).');
      case 'docker':
        buf.writeln(
          '  Docker image: ${config.dockerConfig.image} '
          '(shell: ${config.dockerConfig.shell})',
        );
        if (config.dockerConfig.mounts.isNotEmpty) {
          buf.writeln(
            '  Mounts: ${config.dockerConfig.mounts.map((m) => m.toDockerArg()).join(', ')}',
          );
        }
      case 'daytona':
        // Resolved through the adapter's own parser, so every option it
        // honours (and every env var it reads) is reflected here.
        final daytona = daytonaConfigFromOptions(
          config.runtimeOptions,
          env: ctx.environment.vars,
        );
        buf.writeln('  Daytona base URL: ${daytona.apiBaseUrl}');
        buf.writeln('  Daytona API: v${daytona.apiVersion}');
        buf.writeln(
          daytona.effectiveImage == null
              ? '  Daytona shape: provider default'
              : '  Daytona ${daytona.usesV0 ? 'snapshot' : 'image'}: ${daytona.effectiveImage}',
        );
        if (!daytona.usesV0) {
          buf.writeln('  Sandbox timeout: ${daytona.sandboxTimeoutSeconds}s');
        }
      case 'modal':
        final modal = modalConfigFromOptions(
          config.runtimeOptions,
          env: ctx.environment.vars,
        );
        buf.writeln('  Modal app: ${modal.appName}');
        buf.writeln(
          modal.image == null
              ? '  Image: modal default Debian'
              : '  Image: ${modal.image}',
        );
        buf.writeln('  Sandbox timeout: ${modal.sandboxTimeoutSeconds}s');
        buf.writeln(
          modal.deleteOnClose
              ? '  Deleted on close: yes'
              : '  Deleted on close: no',
        );
      case 'sprites':
        final sprites = spritesConfigFromOptions(
          config.runtimeOptions,
          env: ctx.environment.vars,
        );
        buf.writeln('  Sprites CLI: ${sprites.spriteCliPath}');
        buf.writeln(
          sprites.spriteName == null
              ? '  Sprite name: auto (a fresh sprite per session)'
              : '  Sprite name: ${sprites.spriteName} (resumes on each session)',
        );
        buf.writeln(
          sprites.deleteOnClose
              ? '  Deleted on close: yes'
              : '  Deleted on close: no',
        );
      default:
        buf.writeln('  (no extra details for adapter "$active")');
    }
    final registered = RuntimeFactory.registeredAdapters().toList();
    if (registered.isNotEmpty) {
      buf.writeln('Registered cloud adapters: ${registered.join(', ')}');
    }
    buf.writeln(
      'Override with the GLUE_RUNTIME env var or the `runtime:` config key.',
    );
    return buf.toString().trimRight();
  }
}
