/// Modal for OAuth device-code flows (GitHub Copilot).
///
/// Shows the verification URI and a short user code, subscribes to the
/// adapter's progress stream, and completes when the adapter emits
/// [AuthFlowSucceeded] or [AuthFlowFailed] (or the user presses Esc).
library;

import 'dart:async';

import 'package:glue_harness/glue_harness.dart';
import 'package:glue_strategies/glue_strategies.dart';
import 'package:glue/src/rendering/ansi_utils.dart';
import 'package:glue/src/terminal/styled.dart';
import 'package:glue/src/terminal/terminal.dart';
import 'package:glue/src/ui/panel_modal.dart';

class DeviceCodePanel implements PanelOverlay {
  DeviceCodePanel({
    required this.flow,
    required this.environment,
    this.onNeedsRender,
    this.copyCode,
    PanelSize? width,
    PanelSize? height,
  }) : _width = width ?? PanelFluid(0.7, 56),
       _height = height ?? PanelFluid(0.4, 11) {
    _subscription = flow.progress.listen(
      (ev) {
        _latest = ev;
        if (ev is AuthFlowSucceeded && !_completer.isCompleted) {
          _completer.complete(ev.fields);
        } else if (ev is AuthFlowFailed && !_completer.isCompleted) {
          _completer.complete(null);
        }
        // The panel stack's render is event-driven; adapter progress
        // events (polling, success, failure) don't otherwise trigger one.
        // Request a redraw so the status line updates in real time.
        onNeedsRender?.call();
      },
      onDone: () {
        if (!_completer.isCompleted) _completer.complete(null);
      },
      onError: (Object e) {
        if (!_completer.isCompleted) _completer.complete(null);
      },
    );

    // Auto-copy the user code so the user can paste it directly in the
    // browser — our TUI claims the terminal in raw mode, so ordinary
    // text-selection is blocked and they'd otherwise have to transcribe
    // ABCD-1234 by hand.
    _copyUserCode();
  }

  final DeviceCodeFlow flow;

  /// The process environment snapshot, used to decide whether the clipboard
  /// needs OSC52 (tmux/SSH) or can use a host command.
  final Environment environment;

  /// Called when the panel's render state has changed outside the normal
  /// event-driven render cycle (async clipboard completion, stream events).
  /// Supplied by [ModalSurface] so the frame refreshes without a keypress.
  final void Function()? onNeedsRender;

  /// Optional clipboard writer override (primarily for tests).
  final Future<bool> Function(String text)? copyCode;

  final PanelSize _width;
  final PanelSize _height;

  final Completer<Map<String, String>?> _completer = Completer();
  StreamSubscription<AuthFlowProgress>? _subscription;
  AuthFlowProgress _latest = const AuthFlowPolling();
  int _spinnerFrame = 0;
  bool _copied = false;

  Future<void> _copyUserCode() async {
    final ok =
        await (copyCode?.call(flow.userCode) ??
            copyToClipboard(flow.userCode, environment: environment.vars));
    _copied = ok;
    // Surface the "(copied to clipboard)" hint on the next frame.
    if (ok) onNeedsRender?.call();
  }

  static const _spinner = ['⣾', '⣽', '⣻', '⢿', '⡿', '⣟', '⣯', '⣷'];

  /// Resolves with the adapter-returned fields on success, or null on
  /// cancel / failure.
  Future<Map<String, String>?> get result => _completer.future;

  @override
  bool get isComplete => _completer.isCompleted;

  @override
  void cancel() {
    _subscription?.cancel();
    if (!_completer.isCompleted) _completer.complete(null);
  }

  @override
  bool handleEvent(TerminalEvent event) {
    if (isComplete) return false;
    switch (event) {
      case KeyEvent(key: Key.escape):
        cancel();
        return true;
      case KeyEvent(key: Key.enter):
        // Fire-and-forget: if the launcher fails the user still has the URL
        // on screen (with OSC-8 hyperlink on supporting terminals).
        openInBrowser(flow.verificationUri);
        return true;
      case CharEvent(char: 'c', alt: false):
      case CharEvent(char: 'C', alt: false):
        _copyUserCode();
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
    _spinnerFrame = (_spinnerFrame + 1) % _spinner.length;

    final panelW = _width.resolve(termWidth);
    final panelH = _height.resolve(termHeight);
    final dimmed = applyBarrier(BarrierStyle.dim, backgroundLines);

    final remaining = flow.expiresAt.difference(DateTime.now().toUtc());
    final remainingLabel = remaining.isNegative
        ? 'expired'
        : 'expires in ${_prettyDuration(remaining)}';

    final statusLine = switch (_latest) {
      AuthFlowPolling() =>
        '${_spinner[_spinnerFrame].styled.yellow}  '
            '${'Waiting for approval...'.styled.fg256(245)}  '
            '${'($remainingLabel)'.styled.fg256(240)}',
      AuthFlowSucceeded() =>
        '${'✓'.styled.fg256(78)}  ${'Connected.'.styled.fg256(252)}',
      AuthFlowFailed(:final reason) =>
        '${'✗'.styled.fg256(203)}  ${'Failed: $reason'.styled.fg256(203)}',
    };

    final linkedUri = osc8Link(
      flow.verificationUri,
      flow.verificationUri,
    ).styled.fg256(252).underline;
    final copiedHint = _copied
        ? '  ${'(copied to clipboard)'.styled.fg256(240)}'
        : '';
    final codeLine =
        ' ${'2.'.styled.fg256(240)} ${'Enter code'.styled.fg256(245)}  '
        '${flow.userCode.styled.bold.brightWhite}$copiedHint';
    final content = <String>[
      '',
      ' ${'1.'.styled.fg256(240)} ${'Open'.styled.fg256(245)}  $linkedUri',
      codeLine,
      ' ${'3.'.styled.fg256(240)} ${'Approve in your browser'.styled.fg256(245)}',
      '',
      ' $statusLine',
    ];
    while (content.length < panelH - 3) {
      content.add('');
    }
    content.add(
      ' ${'Enter open in browser · c copy code · Esc cancel'.styled.fg256(240)}',
    );

    return composeModal(
      title: 'Connect ${flow.providerName}',
      panelW: panelW,
      panelH: panelH,
      content: content,
      background: dimmed,
      termWidth: termWidth,
      termHeight: termHeight,
    );
  }

  String _prettyDuration(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    if (m > 0) return '${m}m ${s}s';
    return '${s}s';
  }
}
