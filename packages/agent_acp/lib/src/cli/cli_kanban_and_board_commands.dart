import 'package:agent_wire/agent_wire.dart';

import 'cli_kanban_mutation_commands.dart';
import 'cli_kanban_read_commands.dart';
import 'cli_mode_and_session_state.dart';
import 'cli_shared_board_commands.dart';

/// Facade for Bot-mode `/kanban` (14 subcommands) and `/board` (4 subcommands)
/// CLI slash commands over JSON-RPC ([D-1607], [D-1608], [D-1819], [D-1922]).
///
/// Delegates to [CliKanbanReadCommands], [CliKanbanMutationCommands], and
/// [CliSharedBoardCommands] while preserving the public class and method
/// contract imported directly by CLI tests.
class CliKanbanAndBoardCommands {
  const CliKanbanAndBoardCommands({
    required this.out,
    required this.peer,
    required this.state,
  });

  final StringSink out;
  final JsonRpcPeer peer;
  final CliSessionState state;

  /// Dispatches `/kanban` and its 14 subcommands ([D-1607], [D-1819]).
  Future<CliLineAction> handleKanban(String trimmed) async {
    if (!state.isBotMode) {
      out.writeln(
        '[Kanban Error] /kanban is only available in Multi-Persona Bot mode.',
      );
      return const CliLineAction(failed: true);
    }

    final rawArgs = trimmed.length > '/kanban'.length
        ? trimmed.substring('/kanban'.length).trim()
        : '';
    final List<String> tokens;
    try {
      tokens = splitWireCommandArgs(rawArgs);
    } on FormatException catch (e) {
      out.writeln('[Kanban Error] ${e.message}');
      return const CliLineAction(failed: true);
    }

    final sub = tokens.isEmpty ? 'list' : tokens.first.toLowerCase();
    final args = tokens.isEmpty ? const <String>[] : tokens.sublist(1);

    final readCommands = CliKanbanReadCommands(
      out: out,
      peer: peer,
      state: state,
    );
    final mutationCommands = CliKanbanMutationCommands(
      out: out,
      peer: peer,
      state: state,
    );

    switch (sub) {
      case 'list':
        return readCommands.handleList(args);
      case 'show':
        return readCommands.handleShow(args);
      case 'create':
        return mutationCommands.handleCreate(args);
      case 'update':
        return mutationCommands.handleUpdate(args);
      case 'transition':
        return mutationCommands.handleTransition(args);
      case 'next':
        return mutationCommands.handleNext(args);
      case 'answer':
        return mutationCommands.handleAnswer(args);
      case 'continue':
        return mutationCommands.handleContinue(args);
      case 'review':
        return mutationCommands.handleReview(args);
      case 'integrate':
        return mutationCommands.handleIntegrate(args);
      case 'archive':
        return mutationCommands.handleArchive(args);
      case 'delete':
        return mutationCommands.handleDelete(args);
      case 'prune':
        return mutationCommands.handlePrune(args);
      case 'plan-squash':
        return mutationCommands.handlePlanSquash(args);
      default:
        out.writeln(
          '[Kanban Error] Unknown /kanban subcommand "$sub". '
          'Expected: list, show, create, update, transition, next, answer, continue, review, integrate, archive, delete, prune, plan-squash.',
        );
        return const CliLineAction(failed: true);
    }
  }

  /// Dispatches `/board` and its 4 subcommands ([D-1608]).
  Future<CliLineAction> handleBoard(String trimmed) {
    return CliSharedBoardCommands(
      out: out,
      peer: peer,
      state: state,
    ).handleBoard(trimmed);
  }
}
