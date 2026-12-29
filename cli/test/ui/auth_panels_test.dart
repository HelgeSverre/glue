import 'dart:async';

import 'package:glue/src/rendering/ansi_utils.dart';
import 'package:glue/src/terminal/terminal.dart';
import 'package:glue/src/ui/api_key_prompt_panel.dart';
import 'package:glue/src/ui/device_code_panel.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:glue_strategies/glue_strategies.dart';
import 'package:test/test.dart';

void main() {
  group('ApiKeyPromptPanel', () {
    test('renders on obsidian surface with yellow bar cursor and neutral underlined URL', () {
      final panel = ApiKeyPromptPanel(
        providerId: 'anthropic',
        providerName: 'Anthropic',
        helpUrl: 'https://console.anthropic.com/settings/keys',
      );
      panel.handleEvent(CharEvent('s'));
      panel.handleEvent(CharEvent('k'));

      final grid = panel.render(100, 24, const []);
      final joined = grid.join('\n');
      final plain = grid.map(stripAnsi).join('\n');

      expect(joined, contains('\x1b[48;5;234m'));
      expect(joined, contains('\x1b[38;5;238m'));
      expect(joined, contains('\x1b[33m▏\x1b[39m'));
      expect(joined, contains('\x1b[4m')); // underlined help URL
      expect(joined, isNot(contains('\x1b[7m')));
      expect(joined, isNot(contains('\x1b[36m')));
      expect(joined, isNot(contains('\x1b[0m')));
      expect(plain, contains('••▏'));
      expect(plain, contains('Enter submit · Esc cancel'));
    });

    test('long masked input stays within width without corrupting ANSI', () {
      final panel = ApiKeyPromptPanel(
        providerId: 'openai',
        providerName: 'OpenAI',
      );
      for (var i = 0; i < 80; i++) {
        panel.handleEvent(CharEvent('a'));
      }
      final grid = panel.render(60, 14, const []);
      final joined = grid.join('\n');
      expect(joined, contains('\x1b[33m▏\x1b[39m'));
      expect(joined, isNot(contains('\x1b[7m')));
    });
  });

  group('DeviceCodePanel', () {
    test('renders on obsidian surface with neutral underlined verification URI and no cyan', () {
      final controller = StreamController<AuthFlowProgress>.broadcast();
      addTearDown(controller.close);
      final flow = DeviceCodeFlow(
        providerId: 'copilot',
        providerName: 'GitHub Copilot',
        verificationUri: 'https://github.com/login/device',
        userCode: 'ABCD-1234',
        pollInterval: const Duration(seconds: 5),
        expiresAt: DateTime.now().toUtc().add(const Duration(minutes: 10)),
        progress: controller.stream,
      );
      final env = Environment.test(home: '/tmp/home', cwd: '/tmp/cwd');
      final panel = DeviceCodePanel(
        flow: flow,
        environment: env,
        copyCode: (_) async => false,
      );
      addTearDown(panel.cancel);

      final grid = panel.render(100, 24, const []);
      final joined = grid.join('\n');
      final plain = grid.map(stripAnsi).join('\n');

      expect(joined, contains('\x1b[48;5;234m'));
      expect(joined, contains('\x1b[38;5;238m'));
      expect(joined, contains('\x1b[4m')); // underlined verification URI
      expect(joined, isNot(contains('\x1b[36m')));
      expect(joined, isNot(contains('\x1b[0m')));
      expect(plain, contains('https://github.com/login/device'));
      expect(plain, contains('ABCD-1234'));
      expect(plain, contains('Enter open in browser'));
    });
  });
}
