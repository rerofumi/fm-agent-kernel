import 'package:agent_kernel/agent_kernel.dart';

import 'syscalls/syscall_catalog.dart';

export 'syscalls/process_syscall_descriptors.dart'
    show buildProcessSyscallDefinitions, buildProcessToolSchemas;

/// Standard mapping from Stage 1 / Stage 2 syscall names to their required [CapRight]
/// derived from [SyscallCatalog] ([D-202], [D-213], [D-1916]).
final Map<String, CapRight> defaultSyscallRequiredRights =
    SyscallCatalog.requiredRightsByName;

/// Syscalls strictly excluded from group-chat discussion sessions (`contextId == 'chat:group'`)
/// across tool schemas, PCB filtering, and `SyscallGate` registration,
/// derived from [SyscallCatalog] ([D-1407], [D-1916]).
final Set<String> groupChatDeniedSyscalls =
    SyscallCatalog.groupChatDeniedNames;

/// Exact 5-tool allowlist permitted for the sterile Ring 3 `WebResearcher` profile,
/// derived from [SyscallCatalog] ([D-218], [D-1916]).
final Set<String> webResearcherAllowedToolNames =
    SyscallCatalog.webResearcherAllowedNames;

/// Deterministically filters [allSchemas] to the exact subset callable by [pcb],
/// delegating to [SyscallCatalog.filterSchemasForPcb] ([D-213] §4.2, [D-218], [D-219], [D-1916]).
List<SyscallToolSchema> filterToolSchemasForPcb({
  required ProcessControlBlock pcb,
  required List<SyscallToolSchema> allSchemas,
  Map<String, CapRight>? requiredRightsBySyscall,
  bool alwaysExposeSkillReadTools = false,
  bool isConsultSession = false,
  bool isGroupChatSession = false,
  List<SyscallCatalogEntry> extensionEntries = const <SyscallCatalogEntry>[],
}) {
  return SyscallCatalog.filterSchemasForPcb(
    pcb: pcb,
    allSchemas: allSchemas,
    requiredRightsBySyscall: requiredRightsBySyscall,
    extensionEntries: extensionEntries,
    alwaysExposeSkillReadTools: alwaysExposeSkillReadTools,
    isConsultSession: isConsultSession,
    isGroupChatSession: isGroupChatSession,
  );
}
