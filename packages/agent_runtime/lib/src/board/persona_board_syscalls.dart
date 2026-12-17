import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';

import '../kernel_bootstrap.dart';
import 'board_coordinator.dart';
import 'board_syscall_descriptors.dart';
import 'persona_consult_runner.dart';
import 'persona_directory_router.dart';

export 'board_syscall_descriptors.dart'
    show
        buildExtendedBoardToolSchemas,
        sysBoardListName,
        sysBoardReorderName,
        sysBoardTransitionName,
        sysBoardUpdateName,
        sysDispatchCardName;
export 'persona_consult_runner.dart'
    show PersonaConsultRunner, sysAskPersonaName;
export 'persona_directory_router.dart';

/// Complete set of Mode B/C inter-persona and board collaboration syscall names ([D-909], [D-1403]).
const Set<String> personaBoardSyscallNames = <String>{
  sysAskPersonaName,
  sysDispatchCardName,
  sysBoardTransitionName,
  sysBoardListName,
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
  final consultRunner = PersonaConsultRunner(
    executionRoots: executionRoots,
    runPhaseProvider: runPhaseProvider,
    workspaceHostRootProvider: workspaceHostRootProvider,
    isConsultSession: isConsultSession,
    consultBudget: consultBudget,
    boardCoordinatorProvider: boardCoordinatorProvider,
    onTeamEvent: onTeamEvent,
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
