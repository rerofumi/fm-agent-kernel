import 'cli_args_cursor.dart';
import 'cli_mode_and_session_state.dart';

/// Declarative specification for one ACP CLI slash command ([D-1922]).
class CliSlashCommandSpec {
  const CliSlashCommandSpec({
    required this.name,
    this.aliases = const <String>[],
    this.botModeOnly = false,
    this.allowMidTurn = false,
    this.allowMidTurnArgs = true,
    this.usage = '',
    this.summary = '',
    this.helpCategory = '',
    this.singleModeUsage,
    this.singleModeCategory,
    this.hiddenFromHelp = false,
    required this.execute,
  });

  /// Canonical slash command token (for example, `'/kanban'`).
  final String name;

  /// Alternate command tokens routed to the same handler (for example, `['/exit']`).
  final List<String> aliases;

  /// When `true`, command is rejected in Single Agent mode (`mode_a`).
  final bool botModeOnly;

  /// When `true`, command can be invoked while a turn is active.
  final bool allowMidTurn;

  /// When `false`, mid-turn invocation only matches the exact command token
  /// with no trailing arguments (for example, `/pause`, `/ps`).
  final bool allowMidTurnArgs;

  /// Usage string rendered in `/help` (Bot mode, and Single mode unless
  /// [singleModeUsage] is set).
  final String usage;

  /// Short description of the command.
  final String summary;

  /// Help section label in Bot mode (and Single mode unless
  /// [singleModeCategory] is set).
  final String helpCategory;

  /// Optional override usage string for Single Agent mode (`/help`).
  final String? singleModeUsage;

  /// Optional override help section label for Single Agent mode (`/help`).
  final String? singleModeCategory;

  /// When `true`, omitted from `/help` output.
  final bool hiddenFromHelp;

  /// Handler callback invoked by [CliSlashRegistry.tryDispatch].
  final Future<CliLineAction> Function(String trimmedLine, CliArgsCursor cursor)
      execute;
}

/// Central registry for ACP CLI slash commands, mode guards, mid-turn checks,
/// and mode-aware `/help` formatting ([D-1922]).
class CliSlashRegistry {
  final List<CliSlashCommandSpec> _specs = <CliSlashCommandSpec>[];
  final Map<String, CliSlashCommandSpec> _byToken =
      <String, CliSlashCommandSpec>{};

  /// All registered command specifications in registration order.
  List<CliSlashCommandSpec> get specs =>
      List<CliSlashCommandSpec>.unmodifiable(_specs);

  /// Registers [spec] under [spec.name] and every alias in [spec.aliases].
  ///
  /// Throws [StateError] if any token is already registered.
  void register(CliSlashCommandSpec spec) {
    final tokens = <String>[spec.name, ...spec.aliases];
    for (final token in tokens) {
      if (_byToken.containsKey(token)) {
        throw StateError('Duplicate CLI slash command token: "$token"');
      }
    }
    _specs.add(spec);
    for (final token in tokens) {
      _byToken[token] = spec;
    }
  }

  /// Looks up a command specification by canonical name or alias.
  CliSlashCommandSpec? lookup(String commandToken) => _byToken[commandToken];

  /// Returns `true` if [commandOrLine] is a registered mid-turn control command.
  bool isMidTurnControlCommand(String commandOrLine) {
    final trimmed = commandOrLine.trim();
    if (!trimmed.startsWith('/')) {
      return false;
    }
    final firstWs = trimmed.indexOf(RegExp(r'\s'));
    final cmdToken = firstWs == -1 ? trimmed : trimmed.substring(0, firstWs);
    final spec = _byToken[cmdToken];
    if (spec == null || !spec.allowMidTurn) {
      return false;
    }
    if (!spec.allowMidTurnArgs && firstWs != -1) {
      return false;
    }
    return true;
  }

  /// Builds mode-specific `/help` lines derived directly from registered specs.
  List<String> formatHelpLines({required bool isBotMode}) {
    final lines = <String>[
      isBotMode
          ? '[Multi-Persona Bot Mode (mode_b / mode_c) Commands]'
          : '[Single Agent Mode (mode_a) Commands]',
    ];

    final grouped = <String, List<String>>{};
    final categoryOrder = <String>[];
    for (final spec in _specs) {
      if (spec.hiddenFromHelp) {
        continue;
      }
      if (spec.botModeOnly && !isBotMode) {
        continue;
      }
      final usage = isBotMode
          ? spec.usage
          : (spec.singleModeUsage ?? spec.usage);
      if (usage.isEmpty) {
        continue;
      }
      final category = isBotMode
          ? spec.helpCategory
          : (spec.singleModeCategory ?? spec.helpCategory);
      final bucket = grouped.putIfAbsent(category, () {
        categoryOrder.add(category);
        return <String>[];
      });
      bucket.add(usage);
    }

    for (final category in categoryOrder) {
      final items = grouped[category]!;
      final label = category.isEmpty ? 'General' : category;
      lines.add('  ${label.padRight(16)}: ${items.join(' | ')}');
    }

    return lines;
  }

  /// Dispatches [trimmedLine] if it begins with `/`; returns `null` for
  /// non-slash input lines.
  ///
  /// Enforces fail-closed unknown command rejection and Bot-mode guards.
  Future<CliLineAction?> tryDispatch({
    required String trimmedLine,
    required bool isBotMode,
    required StringSink out,
  }) {
    if (!trimmedLine.startsWith('/')) {
      return Future<CliLineAction?>.value(null);
    }

    final firstWs = trimmedLine.indexOf(RegExp(r'\s'));
    final cmdToken =
        firstWs == -1 ? trimmedLine : trimmedLine.substring(0, firstWs);
    final spec = _byToken[cmdToken];
    if (spec == null) {
      out.writeln(
        '[Command Error] Unknown slash command "$cmdToken" (type /help for available commands).',
      );
      return Future<CliLineAction?>.value(const CliLineAction(failed: true));
    }

    if (spec.botModeOnly && !isBotMode) {
      out.writeln(
        '[Mode Error] Command "$cmdToken" is only available in Multi-Persona Bot mode (launch in a Bot Home repository or pass --bot-home <dir>).',
      );
      return Future<CliLineAction?>.value(const CliLineAction(failed: true));
    }

    final argTail =
        firstWs == -1 ? '' : trimmedLine.substring(firstWs).trim();
    CliArgsCursor cursor;
    if (argTail.isEmpty) {
      cursor = CliArgsCursor(const <String>[]);
    } else {
      try {
        cursor = CliArgsCursor.parseLine(argTail);
      } on FormatException {
        cursor = CliArgsCursor(const <String>[]);
      }
    }

    return spec.execute(trimmedLine, cursor);
  }
}
