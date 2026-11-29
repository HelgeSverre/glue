/// Process exit codes used by the CLI.
///
/// Follows `sysexits(3)` where a script may need to distinguish *why* Glue
/// refused to run. Keeping the numbers in one place is what stops a new
/// command from inventing `2` for "bad argument" while its siblings use `64`.
library;

class ExitCodes {
  const ExitCodes._();

  /// Success.
  static const int ok = 0;

  /// The operation ran and failed (tool error, missing session, network
  /// failure). The default for anything that is not about *how* Glue was
  /// invoked.
  static const int failure = 1;

  /// Bad arguments or an unsupported request — `EX_USAGE`. Also used when the
  /// caller asked for something the current environment cannot do (e.g. `sh`
  /// has no programmable completions).
  static const int usage = 64;

  /// An internal invariant broke — `EX_SOFTWARE`.
  static const int software = 70;

  /// Configuration is missing or unusable — `EX_CONFIG`.
  static const int config = 78;

  /// Interrupted by SIGINT (128 + 2), matching shell convention so a wrapper
  /// script can tell "the user stopped it" from "it broke".
  static const int interrupted = 130;
}
