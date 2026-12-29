import 'package:glue/src/rendering/columns.dart';
import 'package:glue/src/terminal/brand.dart';
import 'package:glue/src/terminal/tty_style.dart';
import 'package:glue_core/glue_core.dart';

/// Formats a [UsageReport] for the `/usage` slash command using the shared
/// minimal thin-rule table layout (matching `glue catalog show` & `session list`).
String formatUsageReport(UsageReport report, {bool? ansiEnabled}) {
  if (report.rows.isEmpty) {
    return 'No LLM calls recorded yet for this session.';
  }

  final ansi = ansiEnabled ?? stdoutSupportsAnsi();
  final buf = StringBuffer();
  buf.writeln(
    cliHeader('Token usage', meta: report.modelLabel, ansiEnabled: ansi),
  );
  buf.writeln();

  final kvRows = <List<String>>[
    if (report.sessionId != null) ['session', report.sessionId!],
    ['calls', '${report.totalCalls}'],
    ['total', _thousands(report.totalTokens)],
  ];
  final hit = report.cacheHitRate;
  if (hit != null &&
      (report.totalCacheRead > 0 || report.totalCacheWrite > 0)) {
    final pct = (hit * 100).toStringAsFixed(1);
    final billed = report.totalInput + report.totalCacheRead;
    kvRows.add([
      'cache hit',
      '$pct% (${_thousands(report.totalCacheRead)} of ${_thousands(billed)} input tokens)',
    ]);
  }

  buf.writeln(
    formatColumns(
      kvRows,
      styles: [
        (s) => styledOrPlain(s, (st) => st.bold, ansiEnabled: ansi),
        (s) => styledOrPlain(s, (st) => st.gray, ansiEnabled: ansi),
      ],
    ),
  );
  buf.writeln();

  final tableRows = [
    for (final r in report.rows)
      [
        r.role,
        '${r.calls}',
        _thousands(r.input),
        _thousands(r.output),
        r.cacheRead > 0 ? _thousands(r.cacheRead) : '—',
        r.cacheWrite > 0 ? _thousands(r.cacheWrite) : '—',
      ],
  ];

  final footerRow = report.rows.length > 1
      ? [
          'total',
          '${report.totalCalls}',
          _thousands(report.totalInput),
          _thousands(report.totalOutput),
          report.totalCacheRead > 0 ? _thousands(report.totalCacheRead) : '—',
          report.totalCacheWrite > 0 ? _thousands(report.totalCacheWrite) : '—',
        ]
      : null;

  buf.writeln(
    formatHeaderedTable(
      headers: const [
        'ROLE',
        'CALLS',
        'INPUT',
        'OUTPUT',
        'CACHE RD',
        'CACHE WR',
      ],
      rows: tableRows,
      rightAlign: const [false, true, true, true, true, true],
      footerRow: footerRow,
      footerStyles: [
        (s) => styledOrPlain(s, (st) => st.bold, ansiEnabled: ansi),
        (s) => styledOrPlain(s, (st) => st.bold, ansiEnabled: ansi),
        (s) => styledOrPlain(s, (st) => st.bold, ansiEnabled: ansi),
        (s) => styledOrPlain(s, (st) => st.bold, ansiEnabled: ansi),
        (s) => styledOrPlain(s, (st) => st.bold, ansiEnabled: ansi),
        (s) => styledOrPlain(s, (st) => st.bold, ansiEnabled: ansi),
      ],
      ansiEnabled: ansi,
    ),
  );
  return buf.toString();
}

String _thousands(int value) {
  final neg = value < 0;
  final s = value.abs().toString();
  final groups = <String>[];
  for (var i = s.length; i > 0; i -= 3) {
    final start = i - 3 < 0 ? 0 : i - 3;
    groups.insert(0, s.substring(start, i));
  }
  return '${neg ? '-' : ''}${groups.join(',')}';
}
