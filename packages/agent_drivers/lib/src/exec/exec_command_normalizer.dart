import '../common/shell_tokenizer.dart';
import 'exec_policy_config.dart';

/// Normalized representation of a `sys_exec` command invocation ([D-016], [D-1911]).
class NormalizedExecCommand {
  const NormalizedExecCommand({
    required this.command,
    required this.args,
    required this.hadShellMeta,
    required this.wasSplitFromSingleString,
  });

  final String command;
  final List<String> args;
  final bool hadShellMeta;
  final bool wasSplitFromSingleString;
}

/// Normalizes `sys_exec` `{command, args}` inputs prior to Stage 3/4/5 ([D-016], [D-1911]).
class SysExecCommandNormalizer {
  const SysExecCommandNormalizer._();

  /// Returns true if [input] contains any shell metacharacter or control character.
  static bool containsShellMetacharacters(String input) =>
      ExecPolicyConfig.containsShellMetacharacters(input);

  /// Normalizes `{command, args}` inputs.
  ///
  /// When [args] is omitted (`null`) and [command] contains no shell metacharacters,
  /// splits [command] using quote-aware whitespace tokenization into `exe` and `args`.
  static NormalizedExecCommand normalize({
    required String command,
    List<String>? args,
  }) {
    final trimmedCommand = command.trim();
    if (args != null) {
      final hasMeta = containsShellMetacharacters(trimmedCommand) ||
          args.any(containsShellMetacharacters);
      return NormalizedExecCommand(
        command: trimmedCommand,
        args: List<String>.unmodifiable(args),
        hadShellMeta: hasMeta,
        wasSplitFromSingleString: false,
      );
    }

    if (containsShellMetacharacters(trimmedCommand)) {
      return NormalizedExecCommand(
        command: trimmedCommand,
        args: const <String>[],
        hadShellMeta: true,
        wasSplitFromSingleString: false,
      );
    }

    final tokens = splitQuotedCommand(trimmedCommand);
    if (tokens.isEmpty) {
      return const NormalizedExecCommand(
        command: '',
        args: <String>[],
        hadShellMeta: false,
        wasSplitFromSingleString: false,
      );
    }

    return NormalizedExecCommand(
      command: tokens.first,
      args: List<String>.unmodifiable(tokens.sublist(1)),
      hadShellMeta: false,
      wasSplitFromSingleString: tokens.length > 1,
    );
  }

  /// Splits [input] by whitespace while honoring `'...'` and `"..."` quotes.
  ///
  /// Preserves Windows backslashes outside escaped quote sequences (`\"`).
  /// Throws [FormatException] if a quote remains unterminated.
  static List<String> splitQuotedCommand(String input) =>
      ShellTokenizer.splitQuotedCommand(input);
}
