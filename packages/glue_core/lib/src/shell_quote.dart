/// POSIX shell quoting.
///
/// One implementation for every layer: paths containing spaces or quotes
/// must not break the surrounding command, and user-controlled values must
/// not be able to inject additional commands.
///
/// ```dart
/// shQuote("/work'space"); // '\\''/work'\\''\\''\\''space'\\''
/// ```
String shQuote(String value) {
  if (value.isEmpty) return "''";
  return "'${value.replaceAll("'", r"'\''")}'";
}

/// Quotes a path for the shell while leaving a leading `~` / `~/` tilde
/// prefix **unquoted**, so the runtime's own shell expands it.
///
/// Single-quoting the whole path suppresses tilde expansion, so `~/foo`
/// would be looked up as a literal relative path. Letting the shell expand
/// `~` is also the only correct choice across runtimes: the host shell
/// expands to the host home, a container shell to the container's.
/// The remainder after the prefix is still quoted against injection.
String shQuotePath(String path) {
  if (path == '~') return '~';
  if (path.startsWith('~/')) {
    final rest = path.substring(2);
    return rest.isEmpty ? '~/' : '~/${shQuote(rest)}';
  }
  return shQuote(path);
}
