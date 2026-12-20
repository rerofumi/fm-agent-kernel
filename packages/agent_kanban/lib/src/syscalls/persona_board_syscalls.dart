import '../core_deps.dart';
import '../ledger/board_coordinator.dart';
import '../ledger/stacked_task_manager.dart';
import 'board_syscall_descriptors.dart';

export 'board_syscall_descriptors.dart'
    show
        buildBoardCommandSpecs,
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

/// Complete set of canonical Kanban command names declared in
/// `KanbanSystemService.manifest` ([D-2214]).
const Set<String> kanbanCommandNames = <String>{
  'board_get',
  'board_list',
  'board_transition',
  'board_update',
  'dispatch_card',
  'board_reorder',
  'task_stack',
};

/// Single-source builder assembling all 7 `ServiceCommandSpec`s for
/// `KanbanSystemService.manifest` (6 `direct` `kanban_*` + 1 `discoverable`
/// `board_reorder`, each with its legacy flat alias) ([D-2207], [D-2214]).
List<ServiceCommandSpec> buildKanbanCommandSpecs({
  required BoardCoordinator? Function(
    ServiceCommandBindingContext sessionContext,
  ) boardCoordinatorProvider,
  StackedTaskManager? Function(
    ServiceCommandBindingContext sessionContext,
  )? stackedTaskManagerProvider,
  String? Function(ServiceCommandBindingContext sessionContext)?
      sessionContextIdProvider,
  void Function(TeamEvent event)? onTeamEvent,
  DateTime Function()? clock,
}) {
  return <ServiceCommandSpec>[
    ...buildBoardCommandSpecs(
      boardCoordinatorProvider: boardCoordinatorProvider,
      sessionContextIdProvider: sessionContextIdProvider,
      onTeamEvent: onTeamEvent,
      clock: clock,
    ),
    StackedTaskManager.buildCommandSpec(
      managerProvider: (sessionContext) =>
          stackedTaskManagerProvider?.call(sessionContext) ??
          boardCoordinatorProvider(sessionContext)?.stackedTaskManager,
    ),
  ];
}
