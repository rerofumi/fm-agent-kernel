/// Shared quote-aware command tokenizer, executable name normalizer, and `env` wrapper skipper ([D-1209]).
final class ShellTokenizer {
  const ShellTokenizer._();

  /// Pattern matching `KEY=VALUE` environment variable assignments.
  static final RegExp envAssignmentPattern =
      RegExp(r'^[A-Za-z_][A-Za-z0-9_]*=.*$');

  static const Set<String> _envValueOptions = <String>{
    '-u',
    '--unset',
    '-C',
    '--chdir',
    '-S',
    '--split-string',
  };

  /// Splits [input] by whitespace while honoring `'...'` and `"..."` quotes.
  ///
  /// Preserves Windows backslashes outside escaped quote sequences (`\"`).
  /// When [allowUnterminatedQuote] is `false` (default), throws [FormatException]
  /// if a quote remains unterminated. When `true`, collects remaining characters
  /// into the final token for defensive scanning.
  static List<String> splitQuotedCommand(
    String input, {
    bool allowUnterminatedQuote = false,
  }) {
    final tokens = <String>[];
    final current = StringBuffer();
    var inToken = false;
    String? activeQuote;

    for (var i = 0; i < input.length; i++) {
      final ch = input[i];

      if (activeQuote != null) {
        if (activeQuote == '"' && ch == r'\' && i + 1 < input.length) {
          final next = input[i + 1];
          if (next == '"') {
            current.write('"');
            i++;
            continue;
          }
        }
        if (ch == activeQuote) {
          activeQuote = null;
          continue;
        }
        current.write(ch);
        continue;
      }

      if (ch == '"' || ch == "'") {
        activeQuote = ch;
        inToken = true;
        continue;
      }

      if (ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n') {
        if (inToken) {
          tokens.add(current.toString());
          current.clear();
          inToken = false;
        }
        continue;
      }

      current.write(ch);
      inToken = true;
    }

    if (activeQuote != null && !allowUnterminatedQuote) {
      throw FormatException('Unterminated $activeQuote quote in command.');
    }

    if (inToken) {
      tokens.add(current.toString());
    }

    return tokens;
  }

  /// Iteratively strips trailing dots (`.`) and Windows executable extensions
  /// (`.exe` / `.cmd` / `.bat` / `.ps1` / `.com`) after lowercasing [rawCommand].
  static String normalizeExecutableName(String rawCommand) {
    var current = rawCommand.trim().toLowerCase();
    var changed = true;
    while (changed && current.isNotEmpty) {
      changed = false;
      while (current.endsWith('.')) {
        current = current.substring(0, current.length - 1);
        changed = true;
      }
      for (final ext in const <String>['.exe', '.cmd', '.bat', '.ps1', '.com']) {
        if (current.endsWith(ext)) {
          current = current.substring(0, current.length - ext.length);
          changed = true;
          break;
        }
      }
    }
    return current;
  }

  /// Strips any leading directory path (`/` or `\`) and then normalizes extension/case.
  static String normalizeExecutableBasename(String rawToken) {
    final normalized = rawToken.trim().replaceAll('/', r'\');
    final slashIdx = normalized.lastIndexOf(r'\');
    final base = slashIdx >= 0 ? normalized.substring(slashIdx + 1) : normalized;
    return normalizeExecutableName(base);
  }

  /// Skips `env` options and `KEY=VALUE` assignments starting at [startIndex]
  /// (either pointing at the `env` token itself or the first token after `env`),
  /// returning the index of the underlying executable token (or `tokens.length`).
  static int skipEnvWrapper(List<String> tokens, int startIndex) {
    var idx = startIndex;
    if (idx < tokens.length &&
        normalizeExecutableBasename(tokens[idx]) == 'env') {
      idx++;
    }
    while (idx < tokens.length) {
      final next = tokens[idx];
      if (next == '--') {
        idx++;
        break;
      }
      if (_envValueOptions.contains(next)) {
        idx += 2;
        continue;
      }
      if (next == '-i' ||
          next == '--ignore-environment' ||
          next.startsWith('-') ||
          envAssignmentPattern.hasMatch(next)) {
        idx++;
        continue;
      }
      break;
    }
    return idx > tokens.length ? tokens.length : idx;
  }

  /// Extracts any string payloads passed to `env -S <str>` / `env --split-string=<str>`
  /// starting at [startIndex] (either pointing at `env` or the first token after `env`).
  static List<String> extractEnvSplitStrings(
    List<String> tokens,
    int startIndex,
  ) {
    final extracted = <String>[];
    var idx = startIndex;
    if (idx < tokens.length &&
        normalizeExecutableBasename(tokens[idx]) == 'env') {
      idx++;
    }
    while (idx < tokens.length) {
      final next = tokens[idx];
      if (next == '--') {
        break;
      }
      if (next == '-S' || next == '--split-string') {
        if (idx + 1 < tokens.length) {
          extracted.add(tokens[idx + 1]);
        }
        idx += 2;
        continue;
      }
      if (next.startsWith('-S=')) {
        extracted.add(next.substring(3));
        idx++;
        continue;
      }
      if (next.startsWith('--split-string=')) {
        extracted.add(next.substring('--split-string='.length));
        idx++;
        continue;
      }
      if (_envValueOptions.contains(next)) {
        idx += 2;
        continue;
      }
      if (next.startsWith('-') || envAssignmentPattern.hasMatch(next)) {
        idx++;
        continue;
      }
      break;
    }
    return extracted;
  }
}
