import 'dart:async';

import 'package:agent_wire/agent_wire.dart';

import 'cli_attachment_manager.dart';
import 'cli_bot_persona_workspace_commands.dart';
import 'cli_kanban_and_board_commands.dart';
import 'cli_mcp_commands.dart';
import 'cli_observer_commands.dart';
import 'cli_permission_and_stdin.dart';
import 'cli_session_control_commands.dart';
import 'cli_session_renderer.dart';
import 'cli_slash_registry.dart';
import 'cli_turn_executor.dart';
import 'cli_vcs_and_growth_commands.dart';

/// Registry-driven Facade that parses and executes all ACP CLI slash commands
/// over JSON-RPC ([D-1324], [D-1606], [D-1612], [D-1613], [D-1922]).
class CliSlashCommandHandler {
  CliSlashCommandHandler({
    required this.out,
    required this.peer,
    required this.state,
    required this.renderer,
    required this.permissionHandler,
    this.stdinRouter,
    CliAttachmentManager? attachmentManager,
    CliTurnExecutor? turnExecutor,
  })  : _botPersonaWorkspace = CliBotPersonaWorkspaceCommands(
          out: out,
          peer: peer,
          state: state,
        ),
        _kanbanAndBoard = CliKanbanAndBoardCommands(
          out: out,
          peer: peer,
          state: state,
        ),
        _observer = CliObserverCommands(
          out: out,
          peer: peer,
          state: state,
        ),
        _mcp = CliMcpCommands(
          out: out,
          peer: peer,
          state: state,
        ),
        _vcsAndGrowth = CliVcsAndGrowthCommands(
          out: out,
          peer: peer,
          state: state,
        ),
        attachmentManager = attachmentManager ??
            CliAttachmentManager(
              out: out,
              state: state,
            ) {
    this.turnExecutor = turnExecutor ??
        CliTurnExecutor(
          out: out,
          peer: peer,
          state: state,
          renderer: renderer,
          permissionHandler: permissionHandler,
          attachmentManager: this.attachmentManager,
          attachMidTurnHandler: attachMidTurnHandler,
          stdinRouter: stdinRouter,
        );
    _sessionControl = CliSessionControlCommands(
      out: out,
      peer: peer,
      state: state,
      renderer: renderer,
      permissionHandler: permissionHandler,
      turnExecutor: this.turnExecutor,
    );
    _registry = _buildRegistry();
  }

  final StringSink out;
  final JsonRpcPeer peer;
  final CliSessionState state;
  final CliSessionRenderer renderer;
  final CliPermissionHandler permissionHandler;
  final StdinLineRouter? stdinRouter;

  final CliAttachmentManager attachmentManager;
  late final CliTurnExecutor turnExecutor;

  final CliBotPersonaWorkspaceCommands _botPersonaWorkspace;
  final CliKanbanAndBoardCommands _kanbanAndBoard;
  final CliObserverCommands _observer;
  final CliMcpCommands _mcp;
  final CliVcsAndGrowthCommands _vcsAndGrowth;
  late final CliSessionControlCommands _sessionControl;
  late final CliSlashRegistry _registry;

  /// The declarative slash command registry backing this handler.
  CliSlashRegistry get registry => _registry;

  /// Returns `true` if [cmd] is a mid-turn control command (`/pause`, `/resume`,
  /// `/kill`, `/ps`, etc.).
  static bool isMidTurnControlCommand(String cmd) {
    return cmd == '/pause' ||
        cmd == '/stop' ||
        cmd == '/resume' ||
        cmd.startsWith('/resume ') ||
        cmd == '/cont' ||
        cmd.startsWith('/cont ') ||
        cmd == '/kill' ||
        cmd.startsWith('/kill ') ||
        cmd == '/ps';
  }

  /// Attaches the shared mid-turn control handler (`/cancel`, `/pause`, `/resume`,
  /// `/kill`, `/ps`) to [router] for `session/prompt`, `group_chat_send`, and
  /// `/answer` (`session_resume`) turns ([D-1605] §5.2, [D-1613] §2.4).
  void attachMidTurnHandler(StdinLineRouter? router) {
    router?.setMidTurnCommandHandler((cmdLine) {
      final cmdTrimmed = cmdLine.trim();
      if (cmdTrimmed == '/cancel') {
        if (state.groupTurnActive) {
          unawaited(
            peer
                .sendRequest(
                  AcpMethods.groupChatCancel,
                  <String, dynamic>{
                    if (state.sessionId != null) 'sessionId': state.sessionId,
                    if (state.agentHomeDir != null)
                      'agentHomeDir': state.agentHomeDir,
                  },
                )
                .catchError((_) => null),
          );
          permissionHandler.clearPendingPermissionWait();
          out.writeln('[Cancel] Sent group_chat_cancel.');
          return true;
        }
        peer.sendNotification(AcpNotifications.sessionCancel, <String, dynamic>{
          'sessionId': state.sessionId,
        });
        permissionHandler.clearPendingPermissionWait();
        out.writeln('[Cancel] Sent session/cancel.');
        return true;
      }
      if (_registry.isMidTurnControlCommand(cmdTrimmed)) {
        unawaited(tryHandleSignalOrPsCommand(cmdTrimmed));
        return true;
      }
      return false;
    });
  }

  /// Dispatches [trimmed] if it begins with `/`; returns `null` only for normal
  /// non-slash prompt lines. Unknown `/` commands fail closed with `failed: true`
  /// and zero LLM requests ([D-1606], [D-1612]).
  Future<CliLineAction?> tryHandle(String trimmed) {
    return _registry.tryDispatch(
      trimmedLine: trimmed,
      isBotMode: state.isBotMode,
      out: out,
    );
  }

  /// Handles `/pause`, `/stop`, `/resume`, `/cont`, `/kill`, and `/ps`.
  Future<CliLineAction?> tryHandleSignalOrPsCommand(String trimmed) {
    return _sessionControl.tryHandleSignalOrPsCommand(trimmed);
  }

  CliSlashRegistry _buildRegistry() {
    final reg = CliSlashRegistry();

    // Target & Chat (Bot) / Session & Model (Single)
    reg.register(
      CliSlashCommandSpec(
        name: '/use',
        botModeOnly: true,
        helpCategory: 'Target & Chat',
        usage: '/use [group [brainstorm|delphi|debate]|<personaId>|@<personaId>]',
        summary: 'Switch active chat target or inspect cached 1:1 sessions.',
        execute: (trimmed, _) => _botPersonaWorkspace.handleUse(trimmed),
      ),
    );
    reg.register(
      CliSlashCommandSpec(
        name: '/personas',
        botModeOnly: true,
        helpCategory: 'Target & Chat',
        usage: '/personas [list|inspect <id>]',
        summary: 'List or inspect configured personas.',
        execute: (trimmed, _) => _botPersonaWorkspace.handlePersonas(trimmed),
      ),
    );
    reg.register(
      CliSlashCommandSpec(
        name: '/model',
        aliases: const <String>['/models'],
        helpCategory: 'Session & Model',
        usage: '/model [<provider>/<model>|default] | /models',
        summary: 'Show or change the active session model.',
        execute: (trimmed, _) => _sessionControl.handleModel(trimmed),
      ),
    );
    reg.register(
      CliSlashCommandSpec(
        name: '/effort',
        aliases: const <String>['/reasoning'],
        helpCategory: 'Session & Model',
        usage: '/effort [<level|default>]',
        summary: 'Show or change the reasoning effort.',
        execute: (trimmed, _) => _sessionControl.handleEffort(trimmed),
      ),
    );
    reg.register(
      CliSlashCommandSpec(
        name: '/status',
        helpCategory: 'Session & Model',
        usage: '/status',
        summary: 'Show active session status and token usage.',
        execute: (_, _) => _sessionControl.handleStatus(),
      ),
    );
    reg.register(
      CliSlashCommandSpec(
        name: '/history',
        helpCategory: 'Target & Chat',
        singleModeCategory: 'Session & Model',
        usage: '/history [group|single [<id>]] [--limit <n>]',
        singleModeUsage: '/history [--limit <n>]',
        summary: 'Show chat history.',
        execute: (trimmed, _) => _botPersonaWorkspace.handleHistory(trimmed),
      ),
    );
    reg.register(
      CliSlashCommandSpec(
        name: '/answer',
        helpCategory: 'Target & Chat',
        singleModeCategory: 'Session & Model',
        usage: '/answer <text>',
        summary: 'Resume a suspended session with a user response.',
        execute: (trimmed, _) => _sessionControl.handleAnswer(trimmed),
      ),
    );

    // Kanban & Board (Bot only)
    reg.register(
      CliSlashCommandSpec(
        name: '/kanban',
        botModeOnly: true,
        helpCategory: 'Kanban & Board',
        usage:
            '/kanban list|show|create|update|transition|next|answer|continue|review|integrate|archive|delete|plan-squash',
        summary: 'Manage Kanban board cards.',
        execute: (trimmed, _) => _kanbanAndBoard.handleKanban(trimmed),
      ),
    );
    reg.register(
      CliSlashCommandSpec(
        name: '/board',
        botModeOnly: true,
        helpCategory: 'Kanban & Board',
        usage: '/board list|read|append|active',
        summary: 'Manage shared boards.',
        execute: (trimmed, _) => _kanbanAndBoard.handleBoard(trimmed),
      ),
    );

    // Workspace, VCS & Stack
    reg.register(
      CliSlashCommandSpec(
        name: '/workspace',
        helpCategory: 'Workspace & VCS',
        singleModeCategory: 'Workspace & Ctx',
        usage: '/workspace [status|browse [path]|switch <cwd> ...]',
        summary: 'Inspect, browse, or switch the active workspace.',
        execute: (trimmed, _) => _botPersonaWorkspace.handleWorkspace(trimmed),
      ),
    );
    reg.register(
      CliSlashCommandSpec(
        name: '/diff',
        helpCategory: 'Workspace & VCS',
        singleModeCategory: 'VCS & Stack',
        usage: '/diff [--rev <rev>|--task <id>|<revOrTaskId>]',
        summary: 'Display Jujutsu diff.',
        execute: (trimmed, _) => _vcsAndGrowth.handleDiff(trimmed),
      ),
    );
    reg.register(
      CliSlashCommandSpec(
        name: '/rollback',
        helpCategory: 'Workspace & VCS',
        singleModeCategory: 'VCS & Stack',
        usage: '/rollback [opId]',
        summary: 'Roll back workspace transaction.',
        execute: (trimmed, _) => _vcsAndGrowth.handleRollback(trimmed),
      ),
    );
    reg.register(
      CliSlashCommandSpec(
        name: '/stack',
        helpCategory: 'Workspace & VCS',
        singleModeCategory: 'VCS & Stack',
        usage: '/stack list|create|edit|sync',
        summary: 'Manage stacked workspace tasks.',
        execute: (trimmed, _) => _vcsAndGrowth.handleStack(trimmed),
      ),
    );

    // Growth & Context
    reg.register(
      CliSlashCommandSpec(
        name: '/context',
        helpCategory: 'Growth & Ctx',
        singleModeCategory: 'Workspace & Ctx',
        usage: '/context [--json]',
        summary: 'Inspect effective session context.',
        execute: (trimmed, _) => _vcsAndGrowth.handleContext(trimmed),
      ),
    );
    reg.register(
      CliSlashCommandSpec(
        name: '/reload',
        helpCategory: 'Growth & Ctx',
        singleModeCategory: 'Workspace & Ctx',
        usage: '/reload',
        summary: 'Reload workspace context and skills.',
        execute: (_, _) => _vcsAndGrowth.handleReload(),
      ),
    );
    reg.register(
      CliSlashCommandSpec(
        name: '/skills',
        helpCategory: 'Growth & Ctx',
        singleModeCategory: 'Workspace & Ctx',
        usage: '/skills',
        summary: 'List accessible skills.',
        execute: (_, _) => _vcsAndGrowth.handleSkills(),
      ),
    );
    reg.register(
      CliSlashCommandSpec(
        name: '/growth',
        helpCategory: 'Growth & Ctx',
        singleModeUsage: '',
        usage: '/growth',
        summary: 'Show growth timeline.',
        execute: (_, _) => _vcsAndGrowth.handleGrowth(),
      ),
    );
    reg.register(
      CliSlashCommandSpec(
        name: '/reflect',
        helpCategory: 'Growth & Ctx',
        singleModeUsage: '',
        usage: '/reflect [wait|--no-wait] [--persona <id>]',
        summary: 'Trigger retrospective reflection.',
        execute: (trimmed, _) => _vcsAndGrowth.handleReflect(trimmed),
      ),
    );

    // Attachments
    reg.register(
      CliSlashCommandSpec(
        name: '/attach',
        helpCategory: 'Attachments',
        usage: '/attach <path>',
        summary: 'Attach a local image for the next turn.',
        execute: (trimmed, _) => attachmentManager.handleAttach(trimmed),
      ),
    );
    reg.register(
      CliSlashCommandSpec(
        name: '/attachments',
        helpCategory: 'Attachments',
        usage: '/attachments',
        summary: 'List currently attached images.',
        execute: (_, _) => Future<CliLineAction>.value(
          attachmentManager.handleAttachments(),
        ),
      ),
    );
    reg.register(
      CliSlashCommandSpec(
        name: '/detach',
        helpCategory: 'Attachments',
        usage: '/detach [index]',
        summary: 'Remove one or all attached images.',
        execute: (trimmed, _) => Future<CliLineAction>.value(
          attachmentManager.handleDetach(trimmed),
        ),
      ),
    );
    reg.register(
      CliSlashCommandSpec(
        name: '/send',
        helpCategory: 'Attachments',
        usage: '/send',
        summary: 'Send attached images without prompt text.',
        execute: (_, _) => Future<CliLineAction>.value(
          attachmentManager.handleSend(),
        ),
      ),
    );

    // Process & Debug
    reg.register(
      CliSlashCommandSpec(
        name: '/ps',
        allowMidTurn: true,
        allowMidTurnArgs: false,
        helpCategory: 'Process & Debug',
        usage: '/ps',
        summary: 'Show active agent processes.',
        execute: (_, _) => _sessionControl.handlePs(),
      ),
    );
    reg.register(
      CliSlashCommandSpec(
        name: '/pause',
        aliases: const <String>['/stop'],
        allowMidTurn: true,
        allowMidTurnArgs: false,
        helpCategory: 'Process & Debug',
        usage: '/pause',
        summary: 'Send SIGSTOP to the active session.',
        execute: (_, _) => _sessionControl.handlePause(),
      ),
    );
    reg.register(
      CliSlashCommandSpec(
        name: '/resume',
        aliases: const <String>['/cont'],
        allowMidTurn: true,
        allowMidTurnArgs: true,
        helpCategory: 'Process & Debug',
        usage: '/resume [msg]',
        summary: 'Send SIGCONT with optional constraint message.',
        execute: (trimmed, _) => _sessionControl.handleResume(trimmed),
      ),
    );
    reg.register(
      CliSlashCommandSpec(
        name: '/kill',
        allowMidTurn: true,
        allowMidTurnArgs: true,
        helpCategory: 'Process & Debug',
        usage: '/kill [pid]',
        summary: 'Send SIGKILL to the active session or child PID.',
        execute: (trimmed, _) => _sessionControl.handleKill(trimmed),
      ),
    );
    reg.register(
      CliSlashCommandSpec(
        name: '/cancel',
        helpCategory: 'Process & Debug',
        usage: '/cancel',
        summary: 'Cancel the active turn.',
        execute: (_, _) => _sessionControl.handleCancel(),
      ),
    );
    reg.register(
      CliSlashCommandSpec(
        name: '/permission',
        helpCategory: 'Process & Debug',
        usage: '/permission [<policy>]',
        summary: 'Inspect or update the approval policy.',
        execute: (trimmed, _) => Future<CliLineAction>.value(
          _sessionControl.handlePermission(trimmed),
        ),
      ),
    );
    reg.register(
      CliSlashCommandSpec(
        name: '/observer',
        helpCategory: 'Process & Debug',
        usage: '/observer [summary|reset]',
        summary: 'Show or reset Observer telemetry summary.',
        execute: (trimmed, _) => _observer.handleObserver(trimmed),
      ),
    );
    reg.register(
      CliSlashCommandSpec(
        name: '/mcp',
        helpCategory: 'Process & Debug',
        usage: '/mcp [status|servers|reload|disconnect [<server>|all]]',
        summary: 'Inspect or manage mounted MCP Hub servers.',
        execute: (trimmed, _) => _mcp.handleMcp(trimmed),
      ),
    );
    reg.register(
      CliSlashCommandSpec(
        name: '/rpc',
        helpCategory: 'Process & Debug',
        usage: '/rpc <method> [json|--file <path>]',
        summary: 'Invoke a raw JSON-RPC method.',
        execute: (trimmed, _) => _sessionControl.handleRpc(trimmed),
      ),
    );
    reg.register(
      CliSlashCommandSpec(
        name: '/help',
        helpCategory: 'Process & Debug',
        usage: '/help',
        summary: 'Display available commands for the current mode.',
        execute: (_, _) {
          for (final line in _registry.formatHelpLines(
            isBotMode: state.isBotMode,
          )) {
            out.writeln(line);
          }
          return Future<CliLineAction>.value(const CliLineAction());
        },
      ),
    );
    reg.register(
      CliSlashCommandSpec(
        name: '/quit',
        aliases: const <String>['/exit'],
        helpCategory: 'Process & Debug',
        usage: '/quit',
        summary: 'Exit the CLI client.',
        execute: (_, _) => Future<CliLineAction>.value(
          const CliLineAction(shouldQuit: true),
        ),
      ),
    );

    return reg;
  }
}
