import 'package:glue_harness/glue_harness.dart';

/// Owns the tool-approval mode for the running session.
///
/// App used to hold the value and pass a getter/setter pair into this class,
/// which made the "single holder" a pass-through: consumers went through a
/// façade to reach a field on the controller. The value lives here now, so
/// there is one place that can change it and one place to look for it.
class ApprovalState {
  ApprovalState(this._mode);

  ApprovalMode _mode;

  ApprovalMode get mode => _mode;

  void setMode(ApprovalMode mode) => _mode = mode;

  /// Cycles between confirm and auto. Returns the new mode.
  ApprovalMode toggle() => _mode = _mode.toggle;
}
