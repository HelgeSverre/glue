import 'package:glue/src/services/approval_state.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:test/test.dart';

void main() {
  test('starts in the mode it was given', () {
    expect(ApprovalState(ApprovalMode.confirm).mode, ApprovalMode.confirm);
    expect(ApprovalState(ApprovalMode.auto).mode, ApprovalMode.auto);
  });

  test('toggle cycles confirm → auto → confirm', () {
    final state = ApprovalState(ApprovalMode.confirm);
    expect(state.toggle(), ApprovalMode.auto);
    expect(state.mode, ApprovalMode.auto);
    expect(state.toggle(), ApprovalMode.confirm);
    expect(state.mode, ApprovalMode.confirm);
  });

  test('setMode overrides the current mode', () {
    final state = ApprovalState(ApprovalMode.confirm)
      ..setMode(ApprovalMode.auto);
    expect(state.mode, ApprovalMode.auto);
  });
}
