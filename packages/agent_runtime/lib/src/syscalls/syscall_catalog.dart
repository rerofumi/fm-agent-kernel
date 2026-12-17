import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';

import '../board/persona_board_syscalls.dart';
import '../board/shared_board_syscalls.dart';
import '../stacked_task_manager.dart';
import '../structured_stop_syscalls.dart';
import 'process_syscall_descriptors.dart';

/// Immutable exposure policy flags governing phase, stage, ring, profile,
/// session-kind visibility, and PassGate behavior for a single standard syscall ([D-1916]).
class SyscallExposurePolicy {
  const SyscallExposurePolicy({
    this.minStage = 1,
    this.allowedInBootstrapPhase = false,
    this.bootstrapPhaseOnly = false,
    this.allowedInRing2 = true,
    this.allowedInRing3 = true,
    this.allowedInWebResearcher = false,
    this.requiresWorkspaceNetIsolation = false,
    this.allowedInConsultSession = true,
    this.allowedInGroupChat = true,
    this.requiresBotModeTaskPhase = false,
    this.requiresSkillsMounted = false,
    this.requiresMcpManagerOrStage3 = false,
    this.requiresStackedTaskManagerOrStage3 = false,
    this.requiresStructuredStopEnabled = false,
    this.opensPassGateOnMutation = false,
    this.exposeSchemaToLlm = true,
    this.includeInDefaultRequiredRights = true,
    this.customSchemaPredicate,
  });

  final int minStage;
  final bool allowedInBootstrapPhase;
  final bool bootstrapPhaseOnly;
  final bool allowedInRing2;
  final bool allowedInRing3;
  final bool allowedInWebResearcher;
  final bool requiresWorkspaceNetIsolation;
  final bool allowedInConsultSession;
  final bool allowedInGroupChat;
  final bool requiresBotModeTaskPhase;
  final bool requiresSkillsMounted;
  final bool requiresMcpManagerOrStage3;
  final bool requiresStackedTaskManagerOrStage3;
  final bool requiresStructuredStopEnabled;
  final bool opensPassGateOnMutation;
  final bool exposeSchemaToLlm;
  final bool includeInDefaultRequiredRights;

  /// Optional predicate allowing a Ring 1 `SystemService` entry to express
  /// service-specific phase/stage visibility (e.g. `(ctx) => ctx.isStage3Team || ctx.roots.isBotMode`)
  /// without adding service-specific booleans to core [SyscallExposurePolicy] ([D-2003]).
  final bool Function(SyscallSchemaBuildContext ctx)? customSchemaPredicate;
}

/// Input context for deriving phase- and stage-appropriate LLM tool schemas
/// from [SyscallCatalog] ([D-1916]).
class SyscallSchemaBuildContext {
  const SyscallSchemaBuildContext({
    required this.roots,
    required this.phase,
    required this.isStage2Multiprocess,
    required this.isStage3Team,
    required this.hasMcpManager,
    required this.hasStackedTaskManager,
    required this.execPolicy,
    required this.skillRegistry,
    required this.enableStructuredStop,
    this.isConsultSession = false,
    this.isGroupChatSession = false,
    this.extraToolSchemas = const <SyscallToolSchema>[],
    this.extensionEntries = const <SyscallCatalogEntry>[],
    this.useLegacyEntries = true,
  });

  final ExecutionRoots roots;
  final SessionRunPhase phase;
  final bool isStage2Multiprocess;
  final bool isStage3Team;
  final bool hasMcpManager;
  final bool hasStackedTaskManager;
  final ExecPolicyConfig execPolicy;
  final SkillRegistry skillRegistry;
  final bool enableStructuredStop;
  final bool isConsultSession;
  final bool isGroupChatSession;
  final List<SyscallToolSchema> extraToolSchemas;
  final List<SyscallCatalogEntry> extensionEntries;

  /// WP-3A-2h discriminator (default `true`): when `false` and
  /// [extensionEntries] is empty, [SyscallCatalog.coreEntries] is used
  /// instead of the legacy `entries` (incl. the Kanban syscalls, until
  /// WP-3B). When `true`, the legacy path is preserved unchanged.
  final bool useLegacyEntries;

  int get effectiveStage {
    if (isStage3Team) {
      return 3;
    }
    if (isStage2Multiprocess) {
      return 2;
    }
    return 1;
  }

  bool get includeSkillSchemas => roots.isBotMode || skillRegistry.isNotEmpty;
}

/// Runtime binding context for registering active [SyscallDefinition]s to
/// [SyscallGate] through [SyscallCatalog.registerDefinitionsToGate] ([D-1916]).
class SyscallRuntimeBindContext {
  const SyscallRuntimeBindContext({
    required this.isGroupChatSession,
    this.definitions = const <SyscallDefinition>[],
    this.definitionsByName = const <String, SyscallDefinition>{},
    this.extensionEntries = const <SyscallCatalogEntry>[],
    this.useLegacyEntries = true,
  });

  final bool isGroupChatSession;
  final List<SyscallDefinition> definitions;
  final Map<String, SyscallDefinition> definitionsByName;
  final List<SyscallCatalogEntry> extensionEntries;

  /// WP-3A-2h discriminator (default `true`): when `false` and
  /// [extensionEntries] is empty, [SyscallCatalog.coreEntries] is used
  /// instead of the legacy `entries`. See [SyscallSchemaBuildContext].
  final bool useLegacyEntries;

  SyscallDefinition? lookupDefinition(String name) => definitionsByName[name];
}

/// Unified catalog entry combining syscall name, required [CapRight],
/// [SyscallExposurePolicy], and optional schema/definition builders ([D-1916]).
class SyscallCatalogEntry {
  const SyscallCatalogEntry({
    required this.name,
    required this.requiredRight,
    this.requiredScope,
    required this.exposure,
    this.schemaBuilder,
    this.definitionBuilder,
  });

  final String name;
  final CapRight requiredRight;

  /// Optional capability scope matched via `pcb.cspace.allowsScopedRight` ([D-2002], [D-2003]).
  final String? requiredScope;

  final SyscallExposurePolicy exposure;
  final SyscallToolSchema? Function(SyscallSchemaBuildContext ctx)?
      schemaBuilder;
  final SyscallDefinition? Function(SyscallRuntimeBindContext ctx)?
      definitionBuilder;
}

/// Single source of truth for all standard syscalls in `agent_runtime` ([D-1916]).
///
/// Derives:
/// - [requiredRightsByName] (`defaultSyscallRequiredRights`)
/// - [groupChatDeniedNames] (`groupChatDeniedSyscalls`)
/// - [webResearcherAllowedNames] (`webResearcherAllowedToolNames`)
/// - [passGateMutatingBoardToolNames] (`LeadAgent.passGateMutatingBoardTools`)
/// - [buildSchemasForPhase] (`SessionContextCompiler.buildAllToolSchemas`)
/// - [filterSchemasForPcb] (`filterToolSchemasForPcb`)
/// - [registerDefinitionsToGate] (`KernelBootstrap.create` gate wiring)
final class SyscallCatalog {
  const SyscallCatalog._();

  static final Map<String, SyscallToolSchema> _staticHostFsSchemas =
      _indexSchemas(HostFsDriver.allToolSchemas());
  static final Map<String, SyscallToolSchema> _staticJjSchemas =
      _indexSchemas(JjDriver.allToolSchemas());
  static final SyscallToolSchema _staticMemPageinSchema =
      buildMemPageinToolSchema();
  static final Map<String, SyscallToolSchema> _staticProcessSchemas =
      _indexSchemas(buildProcessToolSchemas());
  static final SyscallToolSchema _staticWebSearchSchema =
      buildWebSearchToolSchema();
  static final SyscallToolSchema _staticWebFetchSchema =
      buildWebFetchToolSchema();
  static final Map<String, SyscallToolSchema> _staticMcpSchemas =
      _indexSchemas(buildMcpToolSchemas());
  static final SyscallToolSchema _staticStackedTaskSchema =
      StackedTaskManager.buildToolSchema();
  static final Map<String, SyscallToolSchema> _staticSkillReadSchemas =
      _indexSchemas(SkillSyscallDriver.toolSchemas());
  static final SyscallToolSchema _staticBootstrapCommitSchema =
      BootstrapCommitDriver.toolSchema();
  static final Map<String, SyscallToolSchema> _staticStructuredStopSchemas =
      _indexSchemas(buildStructuredStopToolSchemas());
  static final Map<String, SyscallToolSchema> _staticPersonaBoardSchemas =
      _indexSchemas(
    buildPersonaBoardToolSchemas(includeExtendedBoardTools: true),
  );
  static final Map<String, SyscallToolSchema> _staticSharedBoardSchemas =
      _indexSchemas(buildSharedBoardToolSchemas());

  static Map<String, SyscallToolSchema> _indexSchemas(
    List<SyscallToolSchema> schemas,
  ) {
    return Map<String, SyscallToolSchema>.unmodifiable(<String, SyscallToolSchema>{
      for (final s in schemas) s.name: s,
    });
  }

  static SyscallCatalogEntry _entry({
    required String name,
    required CapRight requiredRight,
    String? requiredScope,
    required SyscallExposurePolicy exposure,
    SyscallToolSchema? Function(SyscallSchemaBuildContext ctx)? schemaBuilder,
    SyscallDefinition? Function(SyscallRuntimeBindContext ctx)?
        definitionBuilder,
  }) {
    return SyscallCatalogEntry(
      name: name,
      requiredRight: requiredRight,
      requiredScope: requiredScope,
      exposure: exposure,
      schemaBuilder: schemaBuilder,
      definitionBuilder:
          definitionBuilder ?? (ctx) => ctx.lookupDefinition(name),
    );
  }

  /// Complete ordered catalog of all standard syscalls.
  ///
  /// Ordering preserves exact Stage 1 unfiltered schema sequence and Bootstrap Phase
  /// schema sequence for Prefix KV cache stability.
  static final List<SyscallCatalogEntry> entries =
      List<SyscallCatalogEntry>.unmodifiable(<SyscallCatalogEntry>[
    // -------------------------------------------------------------------------
    // 1. Host FS (read & CoW write)
    // -------------------------------------------------------------------------
    _entry(
      name: 'sys_read_lines',
      requiredRight: CapRight.read,
      exposure: const SyscallExposurePolicy(allowedInBootstrapPhase: true),
      schemaBuilder: (_) => _staticHostFsSchemas['sys_read_lines'],
    ),
    _entry(
      name: 'sys_glob',
      requiredRight: CapRight.read,
      exposure: const SyscallExposurePolicy(allowedInBootstrapPhase: true),
      schemaBuilder: (_) => _staticHostFsSchemas['sys_glob'],
    ),
    _entry(
      name: 'sys_grep',
      requiredRight: CapRight.read,
      exposure: const SyscallExposurePolicy(allowedInBootstrapPhase: true),
      schemaBuilder: (_) => _staticHostFsSchemas['sys_grep'],
    ),
    _entry(
      name: 'sys_edit_block',
      requiredRight: CapRight.writeCow,
      exposure: const SyscallExposurePolicy(allowedInGroupChat: false),
      schemaBuilder: (_) => _staticHostFsSchemas['sys_edit_block'],
    ),
    _entry(
      name: 'sys_write_file',
      requiredRight: CapRight.writeCow,
      exposure: const SyscallExposurePolicy(allowedInGroupChat: false),
      schemaBuilder: (_) => _staticHostFsSchemas['sys_write_file'],
    ),

    // -------------------------------------------------------------------------
    // 2. Jujutsu VCS (read & transaction)
    // -------------------------------------------------------------------------
    _entry(
      name: 'sys_jj_status',
      requiredRight: CapRight.vcsRead,
      exposure: const SyscallExposurePolicy(allowedInBootstrapPhase: true),
      schemaBuilder: (_) => _staticJjSchemas['sys_jj_status'],
    ),
    _entry(
      name: 'sys_jj_log',
      requiredRight: CapRight.vcsRead,
      exposure: const SyscallExposurePolicy(allowedInBootstrapPhase: true),
      schemaBuilder: (_) => _staticJjSchemas['sys_jj_log'],
    ),
    _entry(
      name: 'sys_jj_diff',
      requiredRight: CapRight.vcsRead,
      exposure: const SyscallExposurePolicy(allowedInBootstrapPhase: true),
      schemaBuilder: (_) => _staticJjSchemas['sys_jj_diff'],
    ),
    _entry(
      name: 'sys_jj_conflicts',
      requiredRight: CapRight.vcsRead,
      exposure: const SyscallExposurePolicy(minStage: 2),
      schemaBuilder: (_) => _staticJjSchemas['sys_jj_conflicts'],
    ),
    _entry(
      name: 'sys_tx_begin',
      requiredRight: CapRight.vcsTx,
      exposure: const SyscallExposurePolicy(
        allowedInRing3: false,
        allowedInGroupChat: false,
      ),
      schemaBuilder: (_) => _staticJjSchemas['sys_tx_begin'],
    ),
    _entry(
      name: 'sys_tx_describe',
      requiredRight: CapRight.vcsTx,
      exposure: const SyscallExposurePolicy(
        allowedInRing3: false,
        allowedInGroupChat: false,
      ),
      schemaBuilder: (_) => _staticJjSchemas['sys_tx_describe'],
    ),
    _entry(
      name: 'sys_tx_squash',
      requiredRight: CapRight.vcsTx,
      exposure: const SyscallExposurePolicy(
        allowedInRing3: false,
        allowedInGroupChat: false,
      ),
      schemaBuilder: (_) => _staticJjSchemas['sys_tx_squash'],
    ),
    _entry(
      name: 'sys_tx_rollback',
      requiredRight: CapRight.vcsTx,
      exposure: const SyscallExposurePolicy(
        allowedInRing3: false,
        allowedInGroupChat: false,
      ),
      schemaBuilder: (_) => _staticJjSchemas['sys_tx_rollback'],
    ),
    _entry(
      name: 'sys_jj_merge',
      requiredRight: CapRight.vcsTx,
      exposure: const SyscallExposurePolicy(
        minStage: 2,
        allowedInRing3: false,
        allowedInGroupChat: false,
      ),
      schemaBuilder: (_) => _staticJjSchemas['sys_jj_merge'],
    ),
    _entry(
      name: 'sys_jj_integrate',
      requiredRight: CapRight.vcsTx,
      exposure: const SyscallExposurePolicy(
        minStage: 2,
        allowedInRing3: false,
        allowedInGroupChat: false,
      ),
      schemaBuilder: (_) => _staticJjSchemas['sys_jj_integrate'],
    ),

    // -------------------------------------------------------------------------
    // 3. Exec & Memory Page-In
    // -------------------------------------------------------------------------
    _entry(
      name: 'sys_exec',
      requiredRight: CapRight.exec,
      exposure: const SyscallExposurePolicy(allowedInGroupChat: false),
      schemaBuilder: (ctx) {
        final schemas = Win32JobExecDriver.toolSchemas(policy: ctx.execPolicy);
        for (final s in schemas) {
          if (s.name == 'sys_exec') {
            return s;
          }
        }
        return null;
      },
    ),
    _entry(
      name: 'sys_mem_pagein',
      requiredRight: CapRight.memManage,
      exposure: const SyscallExposurePolicy(),
      schemaBuilder: (_) => _staticMemPageinSchema,
    ),

    // -------------------------------------------------------------------------
    // 4. Stage 2 Process, IPC, Approval & Web
    // -------------------------------------------------------------------------
    _entry(
      name: 'sys_spawn',
      requiredRight: CapRight.procSpawn,
      exposure: const SyscallExposurePolicy(
        minStage: 2,
        allowedInRing3: false,
        allowedInGroupChat: false,
      ),
      schemaBuilder: (_) => _staticProcessSchemas['sys_spawn'],
    ),
    _entry(
      name: 'sys_wait',
      requiredRight: CapRight.procSpawn,
      exposure: const SyscallExposurePolicy(
        minStage: 2,
        allowedInRing3: false,
        allowedInGroupChat: false,
      ),
      schemaBuilder: (_) => _staticProcessSchemas['sys_wait'],
    ),
    _entry(
      name: 'sys_exit',
      requiredRight: CapRight.procSelf,
      exposure: const SyscallExposurePolicy(
        minStage: 2,
        allowedInRing2: false,
        allowedInWebResearcher: true,
      ),
      schemaBuilder: (_) => _staticProcessSchemas['sys_exit'],
    ),
    _entry(
      name: 'sys_send',
      requiredRight: CapRight.ipc,
      exposure: const SyscallExposurePolicy(
        minStage: 2,
        allowedInWebResearcher: true,
      ),
      schemaBuilder: (_) => _staticProcessSchemas['sys_send'],
    ),
    _entry(
      name: 'sys_recv',
      requiredRight: CapRight.ipc,
      exposure: const SyscallExposurePolicy(
        minStage: 2,
        allowedInWebResearcher: true,
      ),
      schemaBuilder: (_) => _staticProcessSchemas['sys_recv'],
    ),
    _entry(
      name: 'sys_kill',
      requiredRight: CapRight.procSpawn,
      exposure: const SyscallExposurePolicy(
        minStage: 2,
        allowedInRing3: false,
        allowedInGroupChat: false,
      ),
      schemaBuilder: (_) => _staticProcessSchemas['sys_kill'],
    ),
    _entry(
      name: 'sys_request_approval',
      requiredRight: CapRight.requestApproval,
      exposure: const SyscallExposurePolicy(minStage: 2),
      schemaBuilder: (_) => _staticProcessSchemas['sys_request_approval'],
    ),
    _entry(
      name: 'sys_web_search',
      requiredRight: CapRight.netRead,
      exposure: const SyscallExposurePolicy(
        minStage: 2,
        allowedInWebResearcher: true,
        requiresWorkspaceNetIsolation: true,
      ),
      schemaBuilder: (_) => _staticWebSearchSchema,
    ),
    _entry(
      name: 'sys_web_fetch',
      requiredRight: CapRight.netRead,
      exposure: const SyscallExposurePolicy(
        minStage: 2,
        allowedInWebResearcher: true,
        requiresWorkspaceNetIsolation: true,
      ),
      schemaBuilder: (_) => _staticWebFetchSchema,
    ),

    // -------------------------------------------------------------------------
    // 5. Stage 3 MCP & Stacked Task Manager
    // -------------------------------------------------------------------------
    _entry(
      name: 'sys_mcp_list_tools',
      requiredRight: CapRight.mcpCall,
      exposure: const SyscallExposurePolicy(
        allowedInRing3: false,
        requiresMcpManagerOrStage3: true,
        includeInDefaultRequiredRights: false,
      ),
      schemaBuilder: (_) => _staticMcpSchemas['sys_mcp_list_tools'],
    ),
    _entry(
      name: 'sys_mcp_call',
      requiredRight: CapRight.mcpCall,
      exposure: const SyscallExposurePolicy(
        allowedInRing3: false,
        requiresMcpManagerOrStage3: true,
        includeInDefaultRequiredRights: false,
      ),
      schemaBuilder: (_) => _staticMcpSchemas['sys_mcp_call'],
    ),
    _entry(
      name: 'sys_task_stack',
      requiredRight: CapRight.vcsTx,
      exposure: const SyscallExposurePolicy(
        allowedInRing3: false,
        allowedInGroupChat: false,
        requiresStackedTaskManagerOrStage3: true,
      ),
      schemaBuilder: (_) => _staticStackedTaskSchema,
    ),

    // -------------------------------------------------------------------------
    // 6. On-demand Skill Read Tools
    // -------------------------------------------------------------------------
    _entry(
      name: 'sys_skill_list',
      requiredRight: CapRight.read,
      exposure: const SyscallExposurePolicy(requiresSkillsMounted: true),
      schemaBuilder: (_) => _staticSkillReadSchemas['sys_skill_list'],
    ),
    _entry(
      name: 'sys_skill_read',
      requiredRight: CapRight.read,
      exposure: const SyscallExposurePolicy(requiresSkillsMounted: true),
      schemaBuilder: (_) => _staticSkillReadSchemas['sys_skill_read'],
    ),

    // -------------------------------------------------------------------------
    // 7. Bootstrap Commit & Structured Stop
    // -------------------------------------------------------------------------
    _entry(
      name: 'sys_persona_bootstrap_commit',
      requiredRight: CapRight.writeCow,
      exposure: const SyscallExposurePolicy(
        allowedInBootstrapPhase: true,
        bootstrapPhaseOnly: true,
        allowedInRing3: false,
        allowedInGroupChat: false,
      ),
      schemaBuilder: (_) => _staticBootstrapCommitSchema,
    ),
    _entry(
      name: 'sys_request_input',
      requiredRight: CapRight.llmInfer,
      exposure: const SyscallExposurePolicy(
        allowedInBootstrapPhase: true,
        allowedInRing3: false,
        allowedInGroupChat: false,
        requiresStructuredStopEnabled: true,
      ),
      schemaBuilder: (_) => _staticStructuredStopSchemas[sysRequestInputName],
    ),
    _entry(
      name: 'sys_report_blocked',
      requiredRight: CapRight.llmInfer,
      exposure: const SyscallExposurePolicy(
        allowedInRing3: false,
        allowedInGroupChat: false,
        requiresStructuredStopEnabled: true,
      ),
      schemaBuilder: (_) => _staticStructuredStopSchemas[sysReportBlockedName],
    ),

    // -------------------------------------------------------------------------
    // 8. Bot Mode Persona & Kanban Board Collaboration
    // -------------------------------------------------------------------------
    _entry(
      name: sysAskPersonaName,
      requiredRight: CapRight.llmInfer,
      exposure: const SyscallExposurePolicy(
        allowedInRing3: false,
        allowedInConsultSession: false,
        requiresBotModeTaskPhase: true,
      ),
      schemaBuilder: (_) => _staticPersonaBoardSchemas[sysAskPersonaName],
    ),
    _entry(
      name: sysDispatchCardName,
      requiredRight: CapRight.vcsTx,
      exposure: const SyscallExposurePolicy(
        allowedInRing3: false,
        allowedInConsultSession: false,
        requiresBotModeTaskPhase: true,
        opensPassGateOnMutation: true,
      ),
      schemaBuilder: (_) => _staticPersonaBoardSchemas[sysDispatchCardName],
    ),
    _entry(
      name: sysBoardTransitionName,
      requiredRight: CapRight.vcsTx,
      exposure: const SyscallExposurePolicy(
        allowedInRing3: false,
        allowedInConsultSession: false,
        requiresBotModeTaskPhase: true,
        opensPassGateOnMutation: true,
      ),
      schemaBuilder: (_) => _staticPersonaBoardSchemas[sysBoardTransitionName],
    ),
    _entry(
      name: sysBoardListName,
      requiredRight: CapRight.llmInfer,
      exposure: const SyscallExposurePolicy(
        allowedInRing3: false,
        allowedInConsultSession: false,
        requiresBotModeTaskPhase: true,
      ),
      schemaBuilder: (_) => _staticPersonaBoardSchemas[sysBoardListName],
    ),
    _entry(
      name: sysBoardUpdateName,
      requiredRight: CapRight.vcsTx,
      exposure: const SyscallExposurePolicy(
        allowedInRing3: false,
        allowedInConsultSession: false,
        requiresBotModeTaskPhase: true,
        opensPassGateOnMutation: true,
      ),
      schemaBuilder: (_) => _staticPersonaBoardSchemas[sysBoardUpdateName],
    ),
    _entry(
      name: sysBoardReorderName,
      requiredRight: CapRight.vcsTx,
      exposure: const SyscallExposurePolicy(
        allowedInRing3: false,
        allowedInConsultSession: false,
        requiresBotModeTaskPhase: true,
        opensPassGateOnMutation: true,
      ),
      schemaBuilder: (_) => _staticPersonaBoardSchemas[sysBoardReorderName],
    ),

    // -------------------------------------------------------------------------
    // 9. Bot Mode Shared Markdown Boards
    // -------------------------------------------------------------------------
    _entry(
      name: sysSharedBoardListName,
      requiredRight: CapRight.llmInfer,
      exposure: const SyscallExposurePolicy(
        allowedInRing3: false,
        allowedInConsultSession: false,
        requiresBotModeTaskPhase: true,
      ),
      schemaBuilder: (_) => _staticSharedBoardSchemas[sysSharedBoardListName],
    ),
    _entry(
      name: sysSharedBoardReadName,
      requiredRight: CapRight.llmInfer,
      exposure: const SyscallExposurePolicy(
        allowedInRing3: false,
        allowedInConsultSession: false,
        requiresBotModeTaskPhase: true,
      ),
      schemaBuilder: (_) => _staticSharedBoardSchemas[sysSharedBoardReadName],
    ),
    _entry(
      name: sysSharedBoardWriteName,
      requiredRight: CapRight.vcsTx,
      exposure: const SyscallExposurePolicy(
        allowedInRing3: false,
        allowedInConsultSession: false,
        requiresBotModeTaskPhase: true,
        opensPassGateOnMutation: true,
      ),
      schemaBuilder: (_) => _staticSharedBoardSchemas[sysSharedBoardWriteName],
    ),

    // -------------------------------------------------------------------------
    // 10. Internal / Non-LLM-Schema Syscalls (LLM Inference & Skill Growth)
    // -------------------------------------------------------------------------
    _entry(
      name: 'sys_llm_chat',
      requiredRight: CapRight.llmInfer,
      exposure: const SyscallExposurePolicy(exposeSchemaToLlm: false),
    ),
    _entry(
      name: 'sys_skill_noop',
      requiredRight: CapRight.skillGrow,
      exposure: const SyscallExposurePolicy(exposeSchemaToLlm: false),
    ),
    _entry(
      name: 'sys_skill_create',
      requiredRight: CapRight.skillGrow,
      exposure: const SyscallExposurePolicy(exposeSchemaToLlm: false),
    ),
    _entry(
      name: 'sys_skill_patch',
      requiredRight: CapRight.skillGrow,
      exposure: const SyscallExposurePolicy(exposeSchemaToLlm: false),
    ),
    _entry(
      name: 'sys_skill_consolidate',
      requiredRight: CapRight.skillGrow,
      exposure: const SyscallExposurePolicy(exposeSchemaToLlm: false),
    ),
    _entry(
      name: 'sys_skill_propose_shared',
      requiredRight: CapRight.skillGrow,
      exposure: const SyscallExposurePolicy(exposeSchemaToLlm: false),
    ),
    _entry(
      name: 'sys_memory_journal_append',
      requiredRight: CapRight.skillGrow,
      exposure: const SyscallExposurePolicy(exposeSchemaToLlm: false),
    ),
    _entry(
      name: 'sys_memory_consolidate',
      requiredRight: CapRight.skillGrow,
      exposure: const SyscallExposurePolicy(exposeSchemaToLlm: false),
    ),
  ]);

  /// Core-only catalog (43 entries) for the Ring 1 service-mount path:
  /// derived from the legacy 49-entry [entries] by dropping the 6 Kanban /
  /// stacked-task entries and updating the 3 SharedBoard tools to scoped
  /// rights (`svc:shared_board`) ([D-2003]). The legacy [entries] list is
  /// preserved unchanged until the WP-3B unification.
  static final List<SyscallCatalogEntry> coreEntries =
      List<SyscallCatalogEntry>.unmodifiable(_buildCoreEntries());

  static List<SyscallCatalogEntry> _buildCoreEntries() {
    const kanbanNames = <String>{
      'sys_task_stack',
      sysDispatchCardName,
      sysBoardTransitionName,
      sysBoardListName,
      sysBoardUpdateName,
      sysBoardReorderName,
    };
    SyscallExposurePolicy copyExposure(
      SyscallExposurePolicy exp, {
      bool? opensPassGateOnMutation,
    }) {
      return SyscallExposurePolicy(
        minStage: exp.minStage,
        allowedInBootstrapPhase: exp.allowedInBootstrapPhase,
        bootstrapPhaseOnly: exp.bootstrapPhaseOnly,
        allowedInRing2: exp.allowedInRing2,
        allowedInRing3: exp.allowedInRing3,
        allowedInWebResearcher: exp.allowedInWebResearcher,
        requiresWorkspaceNetIsolation: exp.requiresWorkspaceNetIsolation,
        allowedInConsultSession: exp.allowedInConsultSession,
        allowedInGroupChat: exp.allowedInGroupChat,
        requiresBotModeTaskPhase: exp.requiresBotModeTaskPhase,
        requiresSkillsMounted: exp.requiresSkillsMounted,
        requiresMcpManagerOrStage3: exp.requiresMcpManagerOrStage3,
        requiresStackedTaskManagerOrStage3:
            exp.requiresStackedTaskManagerOrStage3,
        requiresStructuredStopEnabled: exp.requiresStructuredStopEnabled,
        opensPassGateOnMutation:
            opensPassGateOnMutation ?? exp.opensPassGateOnMutation,
        exposeSchemaToLlm: exp.exposeSchemaToLlm,
        includeInDefaultRequiredRights: exp.includeInDefaultRequiredRights,
        customSchemaPredicate: exp.customSchemaPredicate,
      );
    }

    final core = <SyscallCatalogEntry>[];
    for (final entry in entries) {
      if (kanbanNames.contains(entry.name)) {
        continue;
      }
      if (entry.name == sysSharedBoardListName ||
          entry.name == sysSharedBoardReadName) {
        core.add(SyscallCatalogEntry(
          name: entry.name,
          requiredRight: CapRight.read,
          requiredScope: 'svc:shared_board',
          exposure: copyExposure(entry.exposure),
          schemaBuilder: entry.schemaBuilder,
          definitionBuilder: entry.definitionBuilder,
        ));
      } else if (entry.name == sysSharedBoardWriteName) {
        core.add(SyscallCatalogEntry(
          name: entry.name,
          requiredRight: CapRight.writeCow,
          requiredScope: 'svc:shared_board',
          exposure: copyExposure(
            entry.exposure,
            opensPassGateOnMutation: true,
          ),
          schemaBuilder: entry.schemaBuilder,
          definitionBuilder: entry.definitionBuilder,
        ));
      } else {
        core.add(entry);
      }
    }
    return core;
  }

  /// Merges core [coreEntries] with mounted Ring 1 service [extensionEntries].
  /// Throws [StateError] if any `entry.name` duplicates a core or prior extension name.
  static List<SyscallCatalogEntry> composeEntries([
    List<SyscallCatalogEntry> extensionEntries = const <SyscallCatalogEntry>[],
  ]) {
    final seen = <String>{};
    for (final entry in coreEntries) {
      seen.add(entry.name);
    }
    for (final entry in extensionEntries) {
      if (!seen.add(entry.name)) {
        throw StateError(
          'Duplicate SyscallCatalogEntry name: ${entry.name}',
        );
      }
    }
    return List<SyscallCatalogEntry>.unmodifiable(
      <SyscallCatalogEntry>[...coreEntries, ...extensionEntries],
    );
  }

  /// Derives the set of tool names with `exposure.opensPassGateOnMutation == true`.
  ///
  /// Migration bridges (WP-1C, [D-2003]; WP-3A-2h discriminator): when
  /// [extensionEntries] is empty and [useLegacyEntries] is `true` (default),
  /// derives from the legacy [entries] (49 entries) so the default
  /// `LeadingPassStreamGate` keeps opening on `sys_board_update` etc. as
  /// before. When [extensionEntries] is empty and [useLegacyEntries] is
  /// `false`, derives from `composeEntries([])` (core [coreEntries] only),
  /// so the legacy Kanban tools no longer open the gate. When non-empty,
  /// derives from `composeEntries(extensionEntries)` (core + extensions)
  /// regardless. WP-3Bで entries 43件化時にブリッジ撤去.
  static Set<String> passGateOpeningToolNames([
    List<SyscallCatalogEntry> extensionEntries = const <SyscallCatalogEntry>[],
    bool useLegacyEntries = true,
  ]) {
    final sourceEntries = extensionEntries.isEmpty && useLegacyEntries
        ? entries
        : composeEntries(extensionEntries);
    return Set<String>.unmodifiable(<String>{
      for (final entry in sourceEntries)
        if (entry.exposure.opensPassGateOnMutation) entry.name,
    });
  }

  /// Lookup table of catalog entries by syscall name.
  static final Map<String, SyscallCatalogEntry> entriesByName =
      Map<String, SyscallCatalogEntry>.unmodifiable(
    <String, SyscallCatalogEntry>{
      for (final entry in entries) entry.name: entry,
    },
  );

  /// Derived `defaultSyscallRequiredRights` map matching baseline entries 1:1.
  static final Map<String, CapRight> requiredRightsByName =
      Map<String, CapRight>.unmodifiable(<String, CapRight>{
    for (final entry in entries)
      if (entry.exposure.includeInDefaultRequiredRights)
        entry.name: entry.requiredRight,
  });

  /// Derived `groupChatDeniedSyscalls` set.
  static final Set<String> groupChatDeniedNames = Set<String>.unmodifiable(
    <String>{
      for (final entry in entries)
        if (!entry.exposure.allowedInGroupChat) entry.name,
    },
  );

  /// Derived `webResearcherAllowedToolNames` set (exact 5 sterile tools).
  static final Set<String> webResearcherAllowedNames = Set<String>.unmodifiable(
    <String>{
      for (final entry in entries)
        if (entry.exposure.allowedInWebResearcher) entry.name,
    },
  );

  /// Derived `LeadAgent.passGateMutatingBoardTools` set (exact 5 mutating board tools).
  static final Set<String> passGateMutatingBoardToolNames =
      Set<String>.unmodifiable(<String>{
    for (final entry in entries)
      if (entry.exposure.opensPassGateOnMutation) entry.name,
  });

  /// Derived set of syscalls excluded from read-only consult sessions.
  static final Set<String> consultExcludedNames = Set<String>.unmodifiable(
    <String>{
      for (final entry in entries)
        if (!entry.exposure.allowedInConsultSession) entry.name,
    },
  );

  /// Builds the unfiltered phase- and stage-appropriate [SyscallToolSchema] list
  /// directly from [entries] plus [SyscallSchemaBuildContext.extraToolSchemas].
  static List<SyscallToolSchema> buildSchemasForPhase(
    SyscallSchemaBuildContext ctx,
  ) {
    final schemas = <SyscallToolSchema>[];
    // Legacy path (no service extensions, `useLegacyEntries == true`)
    // preserves the exact 49-entry sequence; the service-mount path
    // (`useLegacyEntries == false`, WP-3A-2h) composes core (43) +
    // extensions, i.e. `composeEntries([])` (core only) when empty.
    final baseEntries = ctx.extensionEntries.isEmpty && ctx.useLegacyEntries
        ? entries
        : composeEntries(ctx.extensionEntries);
    if (ctx.phase == SessionRunPhase.bootstrap) {
      for (final entry in baseEntries) {
        if (!entry.exposure.exposeSchemaToLlm ||
            !entry.exposure.allowedInBootstrapPhase) {
          continue;
        }
        if (entry.exposure.customSchemaPredicate != null &&
            !entry.exposure.customSchemaPredicate!(ctx)) {
          continue;
        }
        final schema = entry.schemaBuilder?.call(ctx);
        if (schema != null) {
          schemas.add(schema);
        }
      }
      schemas.addAll(ctx.extraToolSchemas);
      return schemas;
    }

    final stage = ctx.effectiveStage;
    for (final entry in baseEntries) {
      final exp = entry.exposure;
      if (!exp.exposeSchemaToLlm || exp.bootstrapPhaseOnly) {
        continue;
      }
      if (exp.customSchemaPredicate != null &&
          !exp.customSchemaPredicate!(ctx)) {
        continue;
      }
      if (stage < exp.minStage) {
        continue;
      }
      if (exp.requiresMcpManagerOrStage3 &&
          !(ctx.isStage3Team || ctx.hasMcpManager)) {
        continue;
      }
      if (exp.requiresStackedTaskManagerOrStage3 &&
          !(ctx.isStage3Team || ctx.hasStackedTaskManager)) {
        continue;
      }
      if (exp.requiresSkillsMounted && !ctx.includeSkillSchemas) {
        continue;
      }
      if (exp.requiresStructuredStopEnabled && !ctx.enableStructuredStop) {
        continue;
      }
      if (exp.requiresBotModeTaskPhase &&
          !(ctx.roots.isBotMode &&
              ctx.phase == SessionRunPhase.task &&
              !ctx.isConsultSession)) {
        continue;
      }
      if (ctx.isGroupChatSession && !exp.allowedInGroupChat) {
        continue;
      }
      final schema = entry.schemaBuilder?.call(ctx);
      if (schema != null) {
        schemas.add(schema);
      }
    }

    for (final extra in ctx.extraToolSchemas) {
      if (ctx.isGroupChatSession && groupChatDeniedNames.contains(extra.name)) {
        continue;
      }
      schemas.add(extra);
    }
    return schemas;
  }

  /// Deterministically filters [allSchemas] to the exact subset callable by [pcb]
  /// using [entriesByName] policies, transparently supporting unknown custom
  /// `extraToolSchemas` via [requiredRightsBySyscall].
  ///
  /// Returns results sorted lexicographically by tool name for Prefix KV cache stability.
  static List<SyscallToolSchema> filterSchemasForPcb({
    required ProcessControlBlock pcb,
    required List<SyscallToolSchema> allSchemas,
    Map<String, CapRight>? requiredRightsBySyscall,
    Map<String, String?>? requiredScopesBySyscall,
    List<SyscallCatalogEntry> extensionEntries = const <SyscallCatalogEntry>[],
    bool alwaysExposeSkillReadTools = false,
    bool isConsultSession = false,
    bool isGroupChatSession = false,
    bool useLegacyEntries = true,
  }) {
    final scopesMap = requiredScopesBySyscall;
    // WP-3A-2h: with `useLegacyEntries == false`, treat the composed
    // entries as the core catalog even when [extensionEntries] is empty
    // (`composeEntries([])` == [coreEntries]); with `true` (default),
    // preserve the legacy empty-composed behaviour.
    final composedEntries = extensionEntries.isEmpty && useLegacyEntries
        ? const <SyscallCatalogEntry>[]
        : composeEntries(extensionEntries);
    final extensionEntryByName = <String, SyscallCatalogEntry>{
      for (final entry in composedEntries) entry.name: entry,
    };
    final Map<String, CapRight> rightsMap;
    if (requiredRightsBySyscall != null) {
      rightsMap = requiredRightsBySyscall;
    } else if (extensionEntries.isNotEmpty || !useLegacyEntries) {
      rightsMap = <String, CapRight>{
        for (final entry in composedEntries)
          if (entry.exposure.includeInDefaultRequiredRights)
            entry.name: entry.requiredRight,
      };
    } else {
      rightsMap = requiredRightsByName;
    }
    final nonServiceRights = pcb.cspace.nonServiceRights;
    final hasWorkspaceOrSkillsOrExec = pcb.namespace.isWorkspaceMounted ||
        pcb.namespace.isSkillsMounted ||
        nonServiceRights.contains(CapRight.read) ||
        nonServiceRights.contains(CapRight.writeCow) ||
        nonServiceRights.contains(CapRight.exec);
    final hasAccessibleSkills = pcb.namespace.isSkillsMounted &&
        pcb.namespace.skillsMount!
            .listAccessibleBy(pcb.cspace, pcb.namespace)
            .isNotEmpty;

    final filtered = <SyscallToolSchema>[];
    final seen = <String>{};

    for (final schema in allSchemas) {
      final name = schema.name;
      if (!seen.add(name)) {
        continue;
      }

      final entry = extensionEntryByName[name] ?? entriesByName[name];
      final exp = entry?.exposure;

      // Short-lived read-only persona consultation session exclusions.
      if (isConsultSession && exp != null && !exp.allowedInConsultSession) {
        continue;
      }

      // Group-chat discussion session exclusions.
      if (isGroupChatSession && exp != null && !exp.allowedInGroupChat) {
        continue;
      }

      // Ring 2 parent exclusions (root-process protection).
      if (pcb.ring == ProtectionRing.ring2 &&
          exp != null &&
          !exp.allowedInRing2) {
        continue;
      }

      // Workspace ⊕ Net isolation ([D-204] §3.2(1)).
      if (exp != null &&
          exp.requiresWorkspaceNetIsolation &&
          hasWorkspaceOrSkillsOrExec) {
        continue;
      }

      // On-demand /skills tools visibility ([D-219], [D-806]).
      if (exp != null &&
          exp.requiresSkillsMounted &&
          (!pcb.namespace.isSkillsMounted ||
              (!hasAccessibleSkills && !alwaysExposeSkillReadTools))) {
        continue;
      }

      // Ring 3 child exclusions (depth-1 lock, TTY monopoly, sterile WebResearcher 5-tool boundary).
      if (pcb.ring == ProtectionRing.ring3) {
        if ((exp != null && !exp.allowedInRing3) ||
            name.startsWith('sys_tx_')) {
          continue;
        }
        if (pcb.profile == ProcessProfileId.webResearcher &&
            !(exp?.allowedInWebResearcher ?? false)) {
          continue;
        }
      }

      final reqRight = rightsMap[name] ?? entry?.requiredRight;
      final reqScope = scopesMap?[name] ?? entry?.requiredScope;
      if (reqRight != null &&
          !pcb.cspace.allowsScopedRight(reqRight, requiredScope: reqScope)) {
        continue;
      }

      filtered.add(schema);
    }

    filtered.sort((a, b) => a.name.compareTo(b.name));
    return List<SyscallToolSchema>.unmodifiable(filtered);
  }

  /// Registers active [SyscallDefinition]s to [gate] according to [SyscallCatalog]
  /// group-chat exposure policies, followed by any [extraSyscalls].
  static void registerDefinitionsToGate({
    required SyscallGate gate,
    required SyscallRuntimeBindContext ctx,
    List<SyscallDefinition> extraSyscalls = const <SyscallDefinition>[],
  }) {
    final registeredNames = <String>{};
    // Legacy path (no service extensions, `ctx.useLegacyEntries == true`)
    // preserves the 49-entry loop; the service-mount path
    // (`ctx.useLegacyEntries == false`, WP-3A-2h) registers
    // composeEntries(ctx.extensionEntries) (core only when empty).
    final baseEntries = ctx.extensionEntries.isEmpty && ctx.useLegacyEntries
        ? entries
        : composeEntries(ctx.extensionEntries);
    final baseEntryByName = <String, SyscallCatalogEntry>{
      for (final entry in baseEntries) entry.name: entry,
    };

    void registerIfAllowed(SyscallDefinition def) {
      final entry = baseEntryByName[def.name] ?? entriesByName[def.name];
      if (ctx.isGroupChatSession &&
          entry != null &&
          !entry.exposure.allowedInGroupChat) {
        return;
      }
      gate.registerSyscall(def);
      registeredNames.add(def.name);
    }

    for (final entry in baseEntries) {
      final def = entry.definitionBuilder?.call(ctx);
      if (def != null) {
        registerIfAllowed(def);
      }
    }

    for (final def in ctx.definitions) {
      if (!registeredNames.contains(def.name)) {
        registerIfAllowed(def);
      }
    }

    for (final extra in extraSyscalls) {
      registerIfAllowed(extra);
    }
  }
}
