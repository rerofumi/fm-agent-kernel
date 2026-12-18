import '../core_deps.dart';
import '../ledger/board_coordinator.dart';
import 'board_syscall_descriptors.dart';

export 'board_syscall_descriptors.dart'
    show
        buildExtendedBoardToolSchemas,
        sysBoardGetName,
        sysBoardListName,
        sysBoardReorderName,
        sysBoardTransitionName,
        sysBoardUpdateName,
        sysDispatchCardName;
export '../core_deps.dart' show PersonaConsultRunner, sysAskPersonaName;
export '../core_deps.dart'
    show
        ChatRouteResolution,
        PersonaConsultBudget,
        TeamEvent,
        TeamEventKind,
        defaultConsultMaxStepsPerTurn,
        defaultConsultMaxSyscallsPerTurn,
        defaultConsultMaxTotalTokens,
        listPersonaIdsInBotHome,
        personaExistsInBotHome,
        resolveChatTargetPersona,
        resolveExistingPersonaIdInBotHome;

/// Complete set of Mode B/C inter-persona and board collaboration syscall names ([D-909], [D-1403]).
const Set<String> personaBoardSyscallNames = <String>{
  sysAskPersonaName,
  sysDispatchCardName,
  sysBoardTransitionName,
  sysBoardListName,
  sysBoardGetName,
  sysBoardUpdateName,
  sysBoardReorderName,
};

/// Canonical tool schemas for the 3 core Mode B/C inter-persona collaboration syscalls
/// (`sys_ask_persona`, `sys_dispatch_card`, `sys_board_transition`), optionally including
/// the 3 extended board syscalls (`sys_board_list`, `sys_board_update`, `sys_board_reorder`)
/// when [includeExtendedBoardTools] is `true` ([D-909] §1.2, [D-1403], [D-1915]).
List<SyscallToolSchema> buildPersonaBoardToolSchemas({
  bool includeExtendedBoardTools = false,
}) {
  return <SyscallToolSchema>[
    PersonaConsultRunner.buildToolSchema(),
    ...buildCoreBoardToolSchemas(),
    if (includeExtendedBoardTools) ...buildExtendedBoardToolSchemas(),
  ];
}

/// Builds the 6 [SyscallDefinition]s (`sys_ask_persona`, `sys_dispatch_card`,
/// `sys_board_transition`, `sys_board_list`, `sys_board_update`, `sys_board_reorder`)
/// ([D-908], [D-909], [D-1312], [D-1314], [D-1403], [D-1915]).
List<SyscallDefinition> buildPersonaBoardSyscallDefinitions({
  required ExecutionRoots executionRoots,
  required SessionRunPhase Function() runPhaseProvider,
  required String Function() workspaceHostRootProvider,
  required bool isConsultSession,
  String? Function()? sessionContextIdProvider,
  PersonaConsultBudget consultBudget = const PersonaConsultBudget(),
  BoardCoordinator? Function()? boardCoordinatorProvider,
  void Function(TeamEvent event)? onTeamEvent,
  ModelPolicy? modelPolicy,
  KernelBootstrap Function(KernelBootstrapConfig config)?
      consultBootstrapFactory,
  KernelBootstrapConfig Function(KernelBootstrapConfig baseConfig)?
      consultConfigCustomizer,
  DateTime Function()? clock,
}) {
  // NOTE(WP-2A transitional): core `PersonaConsultRunner` still expects the
  // old runtime `BoardCoordinator` provider (used only to call
  // `emitTeamEvent`). Forward team events to the kanban coordinator through
  // `onTeamEvent` instead, preserving the original emit semantics
  // (`onTeamEvent` first, then coordinator `emitTeamEvent`) without passing
  // the kanban coordinator where the runtime type is expected. The kanban
  // `boardCoordinatorProvider` is still passed unchanged to
  // `buildBoardSyscallDefinitions` below.
  final consultRunner = PersonaConsultRunner(
    executionRoots: executionRoots,
    runPhaseProvider: runPhaseProvider,
    workspaceHostRootProvider: workspaceHostRootProvider,
    isConsultSession: isConsultSession,
    consultBudget: consultBudget,
    onTeamEvent: (event) {
      onTeamEvent?.call(event);
      boardCoordinatorProvider?.call()?.emitTeamEvent(event);
    },
    consultBootstrapFactory: consultBootstrapFactory,
    consultConfigCustomizer: consultConfigCustomizer,
    clock: clock,
  );
  return <SyscallDefinition>[
    consultRunner.buildSyscallDefinition(),
    ...buildBoardSyscallDefinitions(
      executionRoots: executionRoots,
      runPhaseProvider: runPhaseProvider,
      workspaceHostRootProvider: workspaceHostRootProvider,
      isConsultSession: isConsultSession,
      sessionContextIdProvider: sessionContextIdProvider,
      boardCoordinatorProvider: boardCoordinatorProvider,
      onTeamEvent: onTeamEvent,
      modelPolicy: modelPolicy,
      clock: clock,
    ),
  ];
}
