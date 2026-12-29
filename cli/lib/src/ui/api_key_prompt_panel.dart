/// Single-input modal for providers that need an API key.
///
/// Built on [PanelOverlay]. Masks input as `•`; pre-fills with "[using $ENV
/// — leave blank to keep]" when the provider's env var is already set.
library;

import 'dart:async';
import 'dart:math';

import 'package:glue/src/rendering/ansi_utils.dart';
import 'package:glue/src/terminal/styled.dart';
import 'package:glue/src/terminal/terminal.dart';
import 'package:glue/src/ui/panel_modal.dart';

class ApiKeyPromptPanel implements PanelOverlay {
  ApiKeyPromptPanel({
    required this.providerId,
    required this.providerName,
    this.envVar,
    this.envPresent,
    this.helpUrl,
    PanelSize? width,
    PanelSize? height,
  }) : _width = width ?? PanelFluid(0.7, 50),
       _height = height ?? PanelFluid(0.4, 9);

  final String providerId;
  final String providerName;
  final String? envVar;
  final String? envPresent;
  final String? helpUrl;

  final PanelSize _width;
  final PanelSize _height;

  final _buffer = StringBuffer();
  final _submitted = Completer<String?>();

  bool get hasEnvPresent => envPresent != null && envPresent!.isNotEmpty;

  /// Resolves with:
  ///   - null on Esc cancel.
  ///   - '' (empty) when submit is pressed with no input AND env is present
  ///     (user accepts env-only).
  ///   - the typed string otherwise.
  Future<String?> get result => _submitted.future;

  @override
  bool get isComplete => _submitted.isCompleted;

  @override
  void cancel() {
    if (!_submitted.isCompleted) _submitted.complete(null);
  }

  @override
  bool handleEvent(TerminalEvent event) {
    if (isComplete) return false;
    switch (event) {
      case KeyEvent(key: Key.escape):
        cancel();
        return true;
      case KeyEvent(key: Key.enter):
        final entered = _buffer.toString();
        // Empty submit with env set → keep env (return ''). Empty without
        // env → require input; ignore the submit.
        if (entered.isEmpty && !hasEnvPresent) return true;
        _submitted.complete(entered);
        return true;
      case KeyEvent(key: Key.backspace):
        if (_buffer.isNotEmpty) {
          final s = _buffer.toString();
          _buffer
            ..clear()
            ..write(s.substring(0, s.length - 1));
        }
        return true;
      case KeyEvent(key: Key.ctrlU):
        _buffer.clear();
        return true;
      case CharEvent(:final char, alt: false):
        _buffer.write(char);
        return true;
      default:
        return true;
    }
  }

  @override
  List<String> render(
    int termWidth,
    int termHeight,
    List<String> backgroundLines,
  ) {
    final panelW = _width.resolve(termWidth);
    final panelH = _height.resolve(termHeight);
    final innerW = max(1, panelW - 2);

    final dimmed = applyBarrier(BarrierStyle.dim, backgroundLines);
    final content = <String>[];
    content.add('');
    content.add(
      ' ${'API key:'.styled.fg256(245)} ${_maskedInput(innerW - 12)}',
    );
    content.add('');
    if (hasEnvPresent) {
      content.add(
        ' ${'[using \$$envVar — leave blank to keep]'.styled.fg256(240)}',
      );
    } else if (helpUrl != null) {
      final url = helpUrl!;
      content.add(
        ' ${'Get one at'.styled.fg256(245)} ${osc8Link(url, url).styled.fg256(248).underline}',
      );
    }
    while (content.length < panelH - 3) {
      content.add('');
    }
    content.add(' ${'Enter submit · Esc cancel'.styled.fg256(240)}');

    return composeModal(
      title: 'Connect $providerName',
      panelW: panelW,
      panelH: panelH,
      content: content,
      background: dimmed,
      termWidth: termWidth,
      termHeight: termHeight,
    );
  }

  String _maskedInput(int width) {
    final maxMask = max(0, width - 1);
    final shown = min(_buffer.length, maxMask);
    final mask = ('•' * shown).styled.fg256(252).toString();
    final cursor = '▏'.styled.yellow.toString();
    return '$mask$cursor';
  }
}
