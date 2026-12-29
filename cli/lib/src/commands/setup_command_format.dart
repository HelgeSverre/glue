library;

import 'package:glue/src/terminal/brand.dart';
import 'package:glue/src/terminal/tty_style.dart';

String formatSetupCheck({required String home, bool? ansiEnabled}) {
  final ansi = ansiEnabled ?? stdoutSupportsAnsi();
  final ok = markerOkFor(ansiEnabled: ansi);
  final info = markerInfoFor(ansiEnabled: ansi);
  final acpNote =
      '  $info ${styledOrPlain('Set one provider credential before using', (s) => s.gray, ansiEnabled: ansi)} '
      '${styledOrPlain('glue acp', (s) => s.bold, ansiEnabled: ansi)}'
      '${styledOrPlain(':', (s) => s.gray, ansiEnabled: ansi)}';
  return [
    cliHeader('Glue setup', meta: home, ansiEnabled: ansi),
    '',
    '  $ok Run ${styledOrPlain('glue config init', (s) => s.bold, ansiEnabled: ansi)}',
    '  $ok Run ${styledOrPlain('glue doctor', (s) => s.bold, ansiEnabled: ansi)}',
    '',
    acpNote,
    '    export ANTHROPIC_API_KEY=...',
    '    export OPENAI_API_KEY=...',
    '    ${styledOrPlain('or run /provider add in the TUI or Web UI.', (s) => s.gray, ansiEnabled: ansi)}',
  ].join('\n');
}
