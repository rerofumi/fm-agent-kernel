import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../prompts/agent_prompts.dart';
import '../services/service_registry.dart';
import '../syscalls/syscall_catalog.dart';

/// Phase-aware VFS ACL policy computed for a session's [ExecutionRoots] and [SessionRunPhase] ([D-804] §3.2, [D-904]).
class VfsAclPolicy {
  VfsAclPolicy({
    List<String> deniedSubpaths = const <String>[],
    List<String> readOnlySubpaths = const <String>[],
    List<String> readOnlyExceptionSubpaths = const <String>[],
    List<String>? allowedWorkspaceSubpaths,
  })  : deniedSubpaths = List<String>.unmodifiable(deniedSubpaths),
        readOnlySubpaths = List<String>.unmodifiable(readOnlySubpaths),
        readOnlyExceptionSubpaths =
            List<String>.unmodifiable(readOnlyExceptionSubpaths),
        allowedWorkspaceSubpaths = allowedWorkspaceSubpaths == null
            ? null
            : List<String>.unmodifiable(allowedWorkspaceSubpaths);

  final List<String> deniedSubpaths;
  final List<String> readOnlySubpaths;
  final List<String> readOnlyExceptionSubpaths;
  final List<String>? allowedWorkspaceSubpaths;
}

/// Deterministic builder for phase-specific `VfsNamespace` multi-layer ACL boundaries ([D-804] §3.2, [D-904]).
final class VfsAclPolicyBuilder {
  const VfsAclPolicyBuilder._();

  /// Read-only Bot Home paths protected during Task Phase when working inside Bot Home (`isTargetDerivedFromAgentHome == true`).
  static const List<String> botHomeTaskReadOnlySubpaths = <String>[
    '/workspace/WORKSPACE.md',
    '/workspace/SOUL.md',
    '/workspace/AGENTS.md',
    '/workspace/MEMORY.md',
    '/workspace/journal',
    '/workspace/skills',
    '/workspace/shared/skills',
    '/workspace/profiles',
    '/workspace/board',
  ];

  /// Writable subpath patterns exempted from [botHomeTaskReadOnlySubpaths] during Task Phase ([D-904] §3.2).
  ///
  /// The core default is empty; Ring 1 services contribute exceptions via
  /// `extraBotHomeWritableExceptionSubpaths`.
  static const List<String> botHomeTaskReadOnlyExceptionSubpaths = <String>[];

  /// Builds the [VfsAclPolicy] for [roots], [phase], and optional [manifest].
  static VfsAclPolicy build({
    required ExecutionRoots roots,
    required SessionRunPhase phase,
    PersonaManifest? manifest,
    bool isConsultSession = false,
    bool isGroupChatSession = false,
    List<String> extraBotHomeReadOnlySubpaths = const <String>[],
    List<String> extraBotHomeWritableExceptionSubpaths = const <String>[],
  }) {
    // Mode A: no persona ACL restrictions.
    if (!roots.isBotMode) {
      return VfsAclPolicy();
    }

    // Bootstrap Phase: entire /workspace is read-only; only sys_persona_bootstrap_commit writes.
    if (phase == SessionRunPhase.bootstrap) {
      return VfsAclPolicy(
        readOnlySubpaths: const <String>['/workspace'],
      );
    }

    final agentHomeDir = roots.agentHomeDir!;
    final currentPersonaId = roots.personaId ?? 'default';

    // Short-lived `sys_ask_persona` consultation session or group-chat discussion session:
    // strictly read-only `/workspace` (zero write exceptions) while preserving cross-persona
    // privacy boundaries ([D-909], [D-1407], [D-3101]).
    if (isConsultSession || isGroupChatSession) {
      final denied = roots.isTargetDerivedFromAgentHome
          ? _collectCrossPersonaMemoryDeniedSubpaths(
              roots: roots,
              agentHomeDir: agentHomeDir,
              currentPersonaId: currentPersonaId,
            )
          : const <String>[];
      return VfsAclPolicy(
        deniedSubpaths: denied,
        readOnlySubpaths: const <String>['/workspace'],
      );
    }

    // Retrospective / Memory Consolidate Phase: isolate from other personas and block direct writes.
    if (phase == SessionRunPhase.retrospective ||
        phase == SessionRunPhase.memoryConsolidate) {
      final denied = <String>[];
      for (final other in _discoverOtherPersonaIds(
        agentHomeDir: agentHomeDir,
        currentPersonaId: currentPersonaId,
      )) {
        denied.add('/workspace/profiles/$other');
      }
      if (roots.mode == ExecutionMode.modeC) {
        denied.addAll(const <String>[
          '/workspace/MEMORY.md',
          '/workspace/journal',
          '/workspace/skills',
        ]);
      }
      return VfsAclPolicy(
        deniedSubpaths: denied,
        readOnlySubpaths: const <String>['/workspace'],
      );
    }

    // Task Phase
    final allowedSubpaths = _normalizeWritableSubpaths(
      manifest?.writableSubpaths,
    );

    if (!roots.isTargetDerivedFromAgentHome) {
      // External repository: no Bot Home files in /workspace; apply writableSubpaths attenuation if any.
      return VfsAclPolicy(
        allowedWorkspaceSubpaths: allowedSubpaths,
      );
    }

    // Bot Home (or derived .agent_os/ws/*): deny other personas' MEMORY.md & journal,
    // plus representative persona's MEMORY.md & journal in Mode C ([D-3101]),
    // and protect Bot Home control files.
    final denied = _collectCrossPersonaMemoryDeniedSubpaths(
      roots: roots,
      agentHomeDir: agentHomeDir,
      currentPersonaId: currentPersonaId,
    );

    return VfsAclPolicy(
      deniedSubpaths: denied,
      readOnlySubpaths: _unionPreservingOrder(
        botHomeTaskReadOnlySubpaths,
        extraBotHomeReadOnlySubpaths,
      ),
      readOnlyExceptionSubpaths: _unionPreservingOrder(
        botHomeTaskReadOnlyExceptionSubpaths,
        extraBotHomeWritableExceptionSubpaths,
      ),
      allowedWorkspaceSubpaths: allowedSubpaths,
    );
  }

  static List<String> _collectCrossPersonaMemoryDeniedSubpaths({
    required ExecutionRoots roots,
    required String agentHomeDir,
    required String currentPersonaId,
  }) {
    final denied = <String>[];
    for (final other in _discoverOtherPersonaIds(
      agentHomeDir: agentHomeDir,
      currentPersonaId: currentPersonaId,
    )) {
      denied.add('/workspace/profiles/$other/MEMORY.md');
      denied.add('/workspace/profiles/$other/journal');
    }
    if (roots.mode == ExecutionMode.modeC) {
      denied.add('/workspace/MEMORY.md');
      denied.add('/workspace/journal');
    }
    return denied;
  }

  static List<String> _unionPreservingOrder(
    List<String> base,
    List<String> extra,
  ) {
    final seen = <String>{};
    final result = <String>[];
    for (final entry in <String>[...base, ...extra]) {
      if (seen.add(entry)) {
        result.add(entry);
      }
    }
    return result;
  }

  static List<String> _discoverOtherPersonaIds({
    required String agentHomeDir,
    required String currentPersonaId,
  }) {
    final profilesDir = Directory(p.join(agentHomeDir, 'profiles'));
    if (!profilesDir.existsSync()) {
      return const <String>[];
    }
    final others = <String>[];
    try {
      for (final entity in profilesDir.listSync(followLinks: false)) {
        if (entity is! Directory && entity is! Link) {
          continue;
        }
        final name = p.basename(entity.path);
        if (name.isEmpty ||
            name == '.' ||
            name == '..' ||
            name.toLowerCase() == currentPersonaId.toLowerCase()) {
          continue;
        }
        if (ExecutionRoots.isValidPersonaId(name)) {
          others.add(name);
        }
      }
    } on FileSystemException {
      return const <String>[];
    }
    others.sort();
    return others;
  }

  static List<String>? _normalizeWritableSubpaths(List<String>? raw) {
    if (raw == null || raw.isEmpty) {
      return null;
    }
    final normalized = <String>[];
    for (final item in raw) {
      var trimmed = item.trim().replaceAll(r'\', '/');
      if (trimmed.isEmpty) {
        continue;
      }
      if (!trimmed.startsWith('/workspace')) {
        while (trimmed.startsWith('/')) {
          trimmed = trimmed.substring(1);
        }
        trimmed = trimmed.isEmpty ? '/workspace' : '/workspace/$trimmed';
      }
      normalized.add(trimmed);
    }
    return normalized.isEmpty ? null : normalized;
  }
}

/// Offline compiled Segment 0 context, namespace ACL, CSpace, skills, and tool schemas
/// shared across [KernelBootstrap.create], [KernelBootstrap.reloadContext], and
/// [ContextInspectionService.inspect] ([D-1302]).
class CompiledSessionContext {
  CompiledSessionContext({
    required this.executionRoots,
    required this.runPhase,
    required this.personaBundle,
    required this.projectRulesSlot,
    required List<ScopedSkillRoot> scopedSkillRoots,
    required this.skillRegistry,
    required this.aclPolicy,
    required this.namespace,
    required this.cspace,
    required this.contextSnapshot,
    required List<SyscallToolSchema> allToolSchemas,
    required List<SyscallToolSchema> leadToolSchemas,
    required this.pinnedSystemInstruction,
    required this.enableStructuredStop,
    required List<SkillManifest> accessibleSkills,
    required List<Map<String, dynamic>> hiddenByCapabilities,
  })  : scopedSkillRoots = List<ScopedSkillRoot>.unmodifiable(scopedSkillRoots),
        allToolSchemas = List<SyscallToolSchema>.unmodifiable(allToolSchemas),
        leadToolSchemas = List<SyscallToolSchema>.unmodifiable(leadToolSchemas),
        accessibleSkills = List<SkillManifest>.unmodifiable(accessibleSkills),
        hiddenByCapabilities =
            List<Map<String, dynamic>>.unmodifiable(hiddenByCapabilities);

  final ExecutionRoots executionRoots;
  final SessionRunPhase runPhase;
  final PersonaContextBundle personaBundle;
  final ContextSlotInput projectRulesSlot;
  final List<ScopedSkillRoot> scopedSkillRoots;
  final SkillRegistry skillRegistry;
  final VfsAclPolicy aclPolicy;
  final VfsNamespace namespace;
  final CapabilityTable cspace;
  final CompiledContextSnapshot contextSnapshot;
  final List<SyscallToolSchema> allToolSchemas;
  final List<SyscallToolSchema> leadToolSchemas;
  final PinnedSystemInstruction pinnedSystemInstruction;
  final bool enableStructuredStop;
  final List<SkillManifest> accessibleSkills;
  final List<Map<String, dynamic>> hiddenByCapabilities;
}

/// Pure offline Segment 0 / CSpace / tool schema compiler shared across
/// [KernelBootstrap.create], [KernelBootstrap.reloadContext], and
/// [ContextInspectionService.inspect] with strictly ZERO HTTP calls ([D-1302]).
class SessionContextCompiler {
  const SessionContextCompiler({
    this.personaLoader = const PersonaContextLoader(),
    this.projectRulesLoader = const ProjectRulesLoader(),
    this.contextAssembler = const ContextAssembler(),
    this.tokenEstimator = const TokenEstimator(),
  });

  static const CapHandle defaultWorkspaceCapHandle =
      CapHandle('cap_workspace_rw');

  /// Idempotently grants Ring 1 [extraServiceCapabilities] onto [cspace] when
  /// transitioning into (or starting in) `SessionRunPhase.task` ([D-2003], [D-2302]).
  static void grantTaskPhaseServiceCapabilities({
    required CapabilityTable cspace,
    required ExecutionRoots? roots,
    required SessionRunPhase runPhase,
    required bool isConsultSession,
    List<CapabilityEntry> extraServiceCapabilities = const <CapabilityEntry>[],
  }) {
    if (runPhase != SessionRunPhase.task || isConsultSession) {
      return;
    }
    for (final serviceCap in extraServiceCapabilities) {
      if (!CapabilityTable.isServiceScope(serviceCap.resourceScope)) {
        throw ArgumentError.value(
          serviceCap.resourceScope,
          'extraServiceCapabilities',
          'SystemService capability entries MUST use an isolated "svc:*" resourceScope.',
        );
      }
      cspace.grant(serviceCap);
    }
  }

  final PersonaContextLoader personaLoader;
  final ProjectRulesLoader projectRulesLoader;
  final ContextAssembler contextAssembler;
  final TokenEstimator tokenEstimator;

  /// Builds the LeadAgent [CapabilityTable] for [stage] and [runPhase] ([D-1302]).
  ///
  /// Stage 1 consistently grants [CapRight.memManage] alongside `stage1LeadAgent`
  /// base rights so `KernelBootstrap` and `ContextInspectionService` match exactly.
  /// Group-chat sessions hold zero `CapRight.vcsTx` / `CapRight.writeCow` on
  /// `/workspace` and receive only their scoped service capabilities ([D-2003]).
  static CapabilityTable buildLeadCSpace({
    required int stage,
    ExecutionRoots? roots,
    SessionRunPhase runPhase = SessionRunPhase.task,
    CapabilityTable? customCspace,
    bool promoteServiceCapabilitiesOnCustomCspace = false,
    CapHandle workspaceHandle = defaultWorkspaceCapHandle,
    bool isConsultSession = false,
    bool isGroupChatSession = false,
    List<CapabilityEntry> extraServiceCapabilities = const <CapabilityEntry>[],
  }) {
    if (customCspace != null) {
      if (promoteServiceCapabilitiesOnCustomCspace) {
        grantTaskPhaseServiceCapabilities(
          cspace: customCspace,
          roots: roots,
          runPhase: runPhase,
          isConsultSession: isConsultSession,
          extraServiceCapabilities: extraServiceCapabilities,
        );
      }
      return customCspace;
    }

    if (isConsultSession) {
      final cspace = CapabilityTable(
        initialEntries: <CapabilityEntry>[
          CapabilityEntry(
            handle: workspaceHandle,
            resourceScope: '/workspace',
            rights: const <CapRight>{
              CapRight.read,
              CapRight.vcsRead,
              CapRight.llmInfer,
            },
          ),
        ],
      );
      if (runPhase == SessionRunPhase.task) {
        for (final serviceCap in extraServiceCapabilities) {
          if (!CapabilityTable.isServiceScope(serviceCap.resourceScope)) {
            throw ArgumentError.value(
              serviceCap.resourceScope,
              'extraServiceCapabilities',
              'SystemService capability entries MUST use an isolated "svc:*" resourceScope.',
            );
          }
          if (serviceCap.allows(CapRight.read)) {
            cspace.grant(
              CapabilityEntry(
                handle: serviceCap.handle,
                resourceScope: serviceCap.resourceScope,
                rights: const <CapRight>{CapRight.read},
              ),
            );
          }
        }
      }
      return cspace;
    }

    final CapabilityTable cspace;
    if (isGroupChatSession) {
      cspace = CapabilityTable(
        initialEntries: <CapabilityEntry>[
          CapabilityEntry(
            handle: workspaceHandle,
            resourceScope: '/workspace',
            rights: const <CapRight>{
              CapRight.read,
              CapRight.vcsRead,
              CapRight.llmInfer,
              CapRight.memManage,
            },
          ),
        ],
      );
    } else if (stage >= 3) {
      cspace = CapabilityTable.stage3LeadAgent(
        workspaceHandle: workspaceHandle,
      );
    } else if (stage == 2) {
      cspace = CapabilityTable.stage2LeadAgent(
        workspaceHandle: workspaceHandle,
      );
    } else {
      cspace = CapabilityTable.stage1LeadAgent(handle: workspaceHandle);
      final baseEntry = cspace.lookup(workspaceHandle)!;
      cspace.grant(
        CapabilityEntry(
          handle: workspaceHandle,
          resourceScope: baseEntry.resourceScope,
          rights: <CapRight>{...baseEntry.rights, CapRight.memManage},
        ),
      );
    }

    grantTaskPhaseServiceCapabilities(
      cspace: cspace,
      roots: roots,
      runPhase: runPhase,
      isConsultSession: false,
      extraServiceCapabilities: extraServiceCapabilities,
    );
    return cspace;
  }

  /// Determines whether `sys_request_input` / `sys_report_blocked` structured stop
  /// syscalls are enabled for the given mode, phase, and explicit flag ([D-817], [D-1302]).
  static bool shouldEnableStructuredStop({
    required ExecutionRoots roots,
    required SessionRunPhase phase,
    required bool enableStructuredStopSyscalls,
    bool isConsultSession = false,
    bool isGroupChatSession = false,
  }) {
    return !isConsultSession &&
        !isGroupChatSession &&
        (enableStructuredStopSyscalls ||
            (roots.isBotMode &&
                (phase == SessionRunPhase.task ||
                    phase == SessionRunPhase.bootstrap)));
  }

  /// Builds the unfiltered phase- and stage-appropriate [SyscallToolSchema] list ([D-1302], [D-1403], [D-1404], [D-1407]).
  static List<SyscallToolSchema> buildAllToolSchemas({
    required ExecutionRoots roots,
    required SessionRunPhase phase,
    required bool isStage2Multiprocess,
    required bool isStage3Team,
    required ExecPolicyConfig execPolicy,
    required SkillRegistry skillRegistry,
    required bool enableStructuredStop,
    bool isConsultSession = false,
    bool isGroupChatSession = false,
    List<SyscallToolSchema> extraToolSchemas = const <SyscallToolSchema>[],
    List<SyscallCatalogEntry> extensionCatalogEntries =
        const <SyscallCatalogEntry>[],
    ServiceRegistry? serviceRegistry,
    CapabilityTable? cspace,
  }) {
    final schemaCtx = SyscallSchemaBuildContext(
      roots: roots,
      phase: phase,
      isStage2Multiprocess: isStage2Multiprocess,
      isStage3Team: isStage3Team,
      execPolicy: execPolicy,
      skillRegistry: skillRegistry,
      enableStructuredStop: enableStructuredStop,
      isConsultSession: isConsultSession,
      isGroupChatSession: isGroupChatSession,
      extraToolSchemas: extraToolSchemas,
      extensionEntries: extensionCatalogEntries,
    );
    final baseSchemas = SyscallCatalog.buildSchemasForPhase(schemaCtx);
    if (serviceRegistry == null || serviceRegistry.isEmpty) {
      return baseSchemas;
    }
    final directSchemas = serviceRegistry.buildDirectToolSchemas(
      schemaContext: schemaCtx,
      cspace: cspace,
    );
    final merged = <SyscallToolSchema>[...baseSchemas, ...directSchemas];
    merged.sort((a, b) => a.name.compareTo(b.name));
    return List<SyscallToolSchema>.unmodifiable(merged);
  }

  /// Builds the CSpace-filtered [SyscallToolSchema] list exposed to a LeadAgent or child PCB ([D-1302], [D-1407]).
  static List<SyscallToolSchema> buildLeadToolSchemas({
    required ExecutionRoots roots,
    required SessionRunPhase phase,
    required int stage,
    required CapabilityTable cspace,
    required VfsNamespace namespace,
    required ExecPolicyConfig execPolicy,
    required SkillRegistry skillRegistry,
    required bool enableStructuredStopSyscalls,
    bool isConsultSession = false,
    bool isGroupChatSession = false,
    List<SyscallToolSchema> extraToolSchemas = const <SyscallToolSchema>[],
    List<SyscallCatalogEntry> extensionCatalogEntries =
        const <SyscallCatalogEntry>[],
    ServiceRegistry? serviceRegistry,
    ProcessControlBlock? pcb,
  }) {
    final isStage2 = stage >= 2;
    final isStage3 = stage >= 3;
    final enableStructuredStop = shouldEnableStructuredStop(
      roots: roots,
      phase: phase,
      enableStructuredStopSyscalls: enableStructuredStopSyscalls,
      isConsultSession: isConsultSession,
      isGroupChatSession: isGroupChatSession,
    );
    final allSchemas = buildAllToolSchemas(
      roots: roots,
      phase: phase,
      isStage2Multiprocess: isStage2,
      isStage3Team: isStage3,
      execPolicy: execPolicy,
      skillRegistry: skillRegistry,
      enableStructuredStop: enableStructuredStop,
      isConsultSession: isConsultSession,
      isGroupChatSession: isGroupChatSession,
      extraToolSchemas: extraToolSchemas,
      extensionCatalogEntries: extensionCatalogEntries,
      serviceRegistry: serviceRegistry,
      cspace: pcb?.cspace ?? cspace,
    );

    if (extensionCatalogEntries.isEmpty &&
        (serviceRegistry == null || serviceRegistry.isEmpty) &&
        !isStage2 &&
        phase != SessionRunPhase.bootstrap &&
        !isConsultSession &&
        !isGroupChatSession) {
      final sorted = List<SyscallToolSchema>.from(allSchemas)
        ..sort((a, b) => a.name.compareTo(b.name));
      return List<SyscallToolSchema>.unmodifiable(sorted);
    }

    final effectivePcb = pcb ??
        ProcessControlBlock(
          pid: 1,
          name: 'lead-agent',
          ring: ProtectionRing.ring2,
          cspace: cspace,
          quota: ResourceQuota.stage2Default,
          namespace: namespace,
          memory: VirtualContextMemory(
            sessionId: 'context_compiler',
            systemInstruction: PinnedSystemInstruction(
              instruction: '',
              tools: const <SyscallToolSchema>[],
            ),
          ),
        );

    final directServiceNames = <String>{
      if (serviceRegistry != null)
        for (final s in allSchemas)
          if (serviceRegistry.lookupByDirectToolName(s.name) != null) s.name,
    };
    final coreSchemasToFilter = directServiceNames.isEmpty
        ? allSchemas
        : allSchemas
            .where((s) => !directServiceNames.contains(s.name))
            .toList(growable: false);

    final alwaysExposeSkills = roots.isBotMode && phase == SessionRunPhase.task;
    final filteredCore = SyscallCatalog.filterSchemasForPcb(
      pcb: effectivePcb,
      allSchemas: coreSchemasToFilter,
      extensionEntries: extensionCatalogEntries,
      alwaysExposeSkillReadTools: alwaysExposeSkills,
      isConsultSession: isConsultSession,
      isGroupChatSession: isGroupChatSession,
    );
    if (serviceRegistry == null || serviceRegistry.isEmpty) {
      return filteredCore;
    }
    final directSchemas = serviceRegistry.buildDirectToolSchemas(
      schemaContext: SyscallSchemaBuildContext(
        roots: roots,
        phase: phase,
        isStage2Multiprocess: isStage2,
        isStage3Team: isStage3,
        execPolicy: execPolicy,
        skillRegistry: skillRegistry,
        enableStructuredStop: enableStructuredStop,
        isConsultSession: isConsultSession,
        isGroupChatSession: isGroupChatSession,
        extraToolSchemas: extraToolSchemas,
        extensionEntries: extensionCatalogEntries,
      ),
      cspace: effectivePcb.cspace,
    );
    final allowedDirect = <SyscallToolSchema>[
      for (final schema in directSchemas)
        if (_isDirectServiceSchemaAllowedForPcb(
          serviceRegistry: serviceRegistry,
          schema: schema,
          pcb: effectivePcb,
          isConsultSession: isConsultSession,
          isGroupChatSession: isGroupChatSession,
        ))
          schema,
    ];
    if (allowedDirect.isEmpty) {
      return filteredCore;
    }
    final merged = <SyscallToolSchema>[...filteredCore, ...allowedDirect];
    merged.sort((a, b) => a.name.compareTo(b.name));
    return List<SyscallToolSchema>.unmodifiable(merged);
  }

  static bool _isDirectServiceSchemaAllowedForPcb({
    required ServiceRegistry serviceRegistry,
    required SyscallToolSchema schema,
    required ProcessControlBlock pcb,
    required bool isConsultSession,
    required bool isGroupChatSession,
  }) {
    final registered = serviceRegistry.lookupByDirectToolName(schema.name);
    if (registered == null) {
      return false;
    }
    return serviceRegistry.isCommandExecutableForPcb(
      serviceId: registered.serviceId,
      spec: registered.spec,
      callerPcb: pcb,
      isConsultSession: isConsultSession,
      isGroupChatSession: isGroupChatSession,
    );
  }

  /// Collects metadata about skills hidden from [cspace] / [namespace] ([D-806], [D-807]).
  static List<Map<String, dynamic>> collectHiddenSkills({
    required SkillRegistry skillRegistry,
    required CapabilityTable cspace,
    required VfsNamespace namespace,
    List<SkillManifest>? accessibleSkills,
  }) {
    final accessible =
        accessibleSkills ?? skillRegistry.listAccessibleBy(cspace, namespace);
    final accessibleNames =
        accessible.map((s) => s.name.toLowerCase()).toSet();
    final hiddenByCap = <Map<String, dynamic>>[];
    for (final skill in skillRegistry.allSkills) {
      if (!accessibleNames.contains(skill.name.toLowerCase())) {
        final accessErr = skillRegistry.checkAccess(cspace, namespace, skill);
        hiddenByCap.add(<String, dynamic>{
          'name': skill.name,
          'scope': skill.scope.wireValue,
          'requiredCapabilities': skill.requiredCapabilities
              .map((c) => c.name)
              .toList(growable: false),
          'reason': accessErr?.reason ?? 'SKILL_CAPABILITY_DENIED',
        });
      }
    }
    return hiddenByCap;
  }

  /// Compiles persona context, 5-tier skills, VFS ACL, Lead CSpace, Segment 0 snapshot,
  /// and filtered tool schemas completely offline (zero HTTP calls; [D-1302]).
  SyscallResult<CompiledSessionContext> compile({
    required ExecutionRoots roots,
    required int stage,
    required ExecPolicyConfig execPolicy,
    SessionRunPhase? runPhaseOverride,
    SessionRunPhase? previousRunPhase,
    String? customSystemInstruction,
    List<String> skillsDirs = const <String>[],
    String? skillsDirEnv,
    Map<String, String>? environment,
    CapabilityTable? leadCspace,
    bool enableStructuredStopSyscalls = false,
    bool isConsultSession = false,
    bool isGroupChatSession = false,
    List<SyscallToolSchema> extraToolSchemas = const <SyscallToolSchema>[],
    List<CapabilityEntry> extraServiceCapabilities =
        const <CapabilityEntry>[],
    List<SyscallCatalogEntry> extensionCatalogEntries =
        const <SyscallCatalogEntry>[],
    List<String> extraBotHomeReadOnlySubpaths = const <String>[],
    List<String> extraBotHomeWritableExceptionSubpaths = const <String>[],
    List<String> extraStage3ToolBullets = const <String>[],
    String? customPostWorkerHint,
    List<String> extraGroupChatActionHints = const <String>[],
    bool promoteServiceCapabilitiesOnCustomCspace = false,
    ServiceRegistry? serviceRegistry,
    int generation = 1,
    void Function(String message)? onSkillWarning,
  }) {
    // 1. Load PersonaContext & ProjectRules ([D-805], [D-812]).
    final PersonaContextBundle personaBundle;
    if (roots.isBotMode) {
      final bundleRes = personaLoader.load(roots);
      if (!bundleRes.ok) {
        return SyscallResult<CompiledSessionContext>.failure(bundleRes.error!);
      }
      personaBundle = bundleRes.value!;
    } else {
      personaBundle = const PersonaContextBundle();
    }

    final SessionRunPhase runPhase;
    if (runPhaseOverride != null) {
      runPhase = runPhaseOverride;
    } else if (previousRunPhase != null) {
      runPhase = (previousRunPhase == SessionRunPhase.bootstrap &&
              personaBundle.hasSoulMd)
          ? SessionRunPhase.task
          : previousRunPhase;
    } else if (roots.mode == ExecutionMode.modeB && !personaBundle.hasSoulMd) {
      runPhase = SessionRunPhase.bootstrap;
    } else {
      runPhase = SessionRunPhase.task;
    }

    final projectRulesSlot = projectRulesLoader.load(roots);

    // 2. Load 5-tier SKILL.md manifests with Run-local snapshot capture ([D-806]).
    final skillLoader = SkillDirectoryLoader(onWarning: onSkillWarning);
    final scopedRoots = SkillDirectoryLoader.resolveSearchRootsForExecutionRoots(
      executionRoots: roots,
      cliSkillsDirs: skillsDirs,
      envSkillsDir: skillsDirEnv,
      environment: environment,
    );
    final skillRegistry = skillLoader.loadFromScopedRoots(
      scopedRoots,
      captureSnapshot: true,
    );

    // 3. Build phase-specific VfsNamespace multi-layer ACL & Lead CSpace ([D-804], [D-904], [D-1302], [D-1407]).
    final mergedReadOnlySubpaths = <String>[
      ...extraBotHomeReadOnlySubpaths,
      if (serviceRegistry != null)
        ...serviceRegistry.synthesizeBotHomeReadOnlySubpaths(),
    ];
    final mergedWritableExceptions = <String>[
      ...extraBotHomeWritableExceptionSubpaths,
      if (serviceRegistry != null)
        ...serviceRegistry.synthesizeBotHomeWritableExceptions(),
    ];
    final aclPolicy = VfsAclPolicyBuilder.build(
      roots: roots,
      phase: runPhase,
      manifest: personaBundle.manifest,
      isConsultSession: isConsultSession,
      isGroupChatSession: isGroupChatSession,
      extraBotHomeReadOnlySubpaths: mergedReadOnlySubpaths,
      extraBotHomeWritableExceptionSubpaths: mergedWritableExceptions,
    );
    final namespace = VfsNamespace(
      workspaceHostRoot: roots.targetWorkspaceDir,
      skillsMount: skillRegistry,
      deniedSubpaths: aclPolicy.deniedSubpaths,
      readOnlySubpaths: aclPolicy.readOnlySubpaths,
      readOnlyExceptionSubpaths: aclPolicy.readOnlyExceptionSubpaths,
      allowedWorkspaceSubpaths: aclPolicy.allowedWorkspaceSubpaths,
    );
    final cspace = buildLeadCSpace(
      stage: stage,
      roots: roots,
      runPhase: runPhase,
      customCspace: leadCspace,
      promoteServiceCapabilitiesOnCustomCspace:
          promoteServiceCapabilitiesOnCustomCspace,
      isConsultSession: isConsultSession,
      isGroupChatSession: isGroupChatSession,
      extraServiceCapabilities: extraServiceCapabilities,
    );

    // 4. Filter accessible skills & assemble Segment 0 with 6-slot ContextAssembler ([D-805], [D-818]).
    final accessibleSkills = skillRegistry.listAccessibleBy(cspace, namespace);
    final hiddenByCap = collectHiddenSkills(
      skillRegistry: skillRegistry,
      cspace: cspace,
      namespace: namespace,
      accessibleSkills: accessibleSkills,
    );

    final execRuleSummaries = execPolicy.toPromptRuleSummaries();
    final subprocessApprovalProfileNames = execPolicy.subprocessApprovalProfiles
        .map((profile) => profile.wireValue)
        .toList(growable: false)
      ..sort();

    final isStage2 = stage >= 2;
    final isStage3 = stage >= 3;
    final enableStructuredStop = shouldEnableStructuredStop(
      roots: roots,
      phase: runPhase,
      enableStructuredStopSyscalls: enableStructuredStopSyscalls,
      isConsultSession: isConsultSession,
      isGroupChatSession: isGroupChatSession,
    );
    final serviceIndexBlock = (serviceRegistry != null && !serviceRegistry.isEmpty)
        ? serviceRegistry.buildServiceIndexBlock(
            schemaContext: SyscallSchemaBuildContext(
              roots: roots,
              phase: runPhase,
              isStage2Multiprocess: isStage2,
              isStage3Team: isStage3,
              execPolicy: execPolicy,
              skillRegistry: skillRegistry,
              enableStructuredStop: enableStructuredStop,
              isConsultSession: isConsultSession,
              isGroupChatSession: isGroupChatSession,
              extraToolSchemas: extraToolSchemas,
              extensionEntries: extensionCatalogEntries,
            ),
            cspace: cspace,
          )
        : '';

    final contextSnapshot = assembleContextSnapshot(
      phase: runPhase,
      stage: stage,
      customSystemInstruction: customSystemInstruction,
      execRuleSummaries: execRuleSummaries,
      subprocessApprovalProfileNames: subprocessApprovalProfileNames,
      personaBundle: personaBundle,
      projectRulesSlot: projectRulesSlot,
      accessibleSkills: accessibleSkills,
      generation: generation,
      extraStage3ToolBullets: extraStage3ToolBullets,
      serviceIndexBlock: serviceIndexBlock,
      isConsultSession: isConsultSession,
      isGroupChatSession: isGroupChatSession,
    );

    // 5. Build & filter phase/stage-appropriate tool schemas ([D-1302]).
    final allToolSchemas = buildAllToolSchemas(
      roots: roots,
      phase: runPhase,
      isStage2Multiprocess: isStage2,
      isStage3Team: isStage3,
      execPolicy: execPolicy,
      skillRegistry: skillRegistry,
      enableStructuredStop: enableStructuredStop,
      isConsultSession: isConsultSession,
      isGroupChatSession: isGroupChatSession,
      extraToolSchemas: extraToolSchemas,
      extensionCatalogEntries: extensionCatalogEntries,
      serviceRegistry: serviceRegistry,
      cspace: cspace,
    );
    final leadToolSchemas = buildLeadToolSchemas(
      roots: roots,
      phase: runPhase,
      stage: stage,
      cspace: cspace,
      namespace: namespace,
      execPolicy: execPolicy,
      skillRegistry: skillRegistry,
      enableStructuredStopSyscalls: enableStructuredStopSyscalls,
      isConsultSession: isConsultSession,
      isGroupChatSession: isGroupChatSession,
      extraToolSchemas: extraToolSchemas,
      extensionCatalogEntries: extensionCatalogEntries,
      serviceRegistry: serviceRegistry,
    );

    final pinnedSystemInstruction = PinnedSystemInstruction(
      instruction: contextSnapshot.compiledInstruction,
      tools: leadToolSchemas,
    );

    return SyscallResult<CompiledSessionContext>.success(
      CompiledSessionContext(
        executionRoots: roots,
        runPhase: runPhase,
        personaBundle: personaBundle,
        projectRulesSlot: projectRulesSlot,
        scopedSkillRoots: scopedRoots,
        skillRegistry: skillRegistry,
        aclPolicy: aclPolicy,
        namespace: namespace,
        cspace: cspace,
        contextSnapshot: contextSnapshot,
        allToolSchemas: allToolSchemas,
        leadToolSchemas: leadToolSchemas,
        pinnedSystemInstruction: pinnedSystemInstruction,
        enableStructuredStop: enableStructuredStop,
        accessibleSkills: accessibleSkills,
        hiddenByCapabilities: hiddenByCap,
      ),
    );
  }

  /// Assembles Segment 0 using the 6-slot [ContextAssembler] ([D-805], [D-818]).
  CompiledContextSnapshot assembleContextSnapshot({
    required SessionRunPhase phase,
    required int stage,
    required String? customSystemInstruction,
    required List<String> execRuleSummaries,
    required List<String> subprocessApprovalProfileNames,
    required PersonaContextBundle personaBundle,
    required ContextSlotInput projectRulesSlot,
    required List<SkillManifest> accessibleSkills,
    required int generation,
    List<String> extraStage3ToolBullets = const <String>[],
    String serviceIndexBlock = '',
    bool isConsultSession = false,
    bool isGroupChatSession = false,
  }) {
    var kernelBaseInstruction = customSystemInstruction ??
        (phase == SessionRunPhase.bootstrap
            ? AgentPrompts.bootstrapGenesisInstruction
            : AgentPrompts.buildLeadInstruction(
                stage: stage,
                additionalExecRuleSummaries: execRuleSummaries,
                subprocessApprovalProfileNames: subprocessApprovalProfileNames,
                isGroupChatSession: isGroupChatSession,
              ));
    if (stage >= 3 &&
        phase != SessionRunPhase.bootstrap &&
        customSystemInstruction == null &&
        extraStage3ToolBullets.isNotEmpty) {
      kernelBaseInstruction = <String>[
        kernelBaseInstruction,
        ...extraStage3ToolBullets,
      ].join('\n');
    }
    if (serviceIndexBlock.isNotEmpty &&
        phase != SessionRunPhase.bootstrap &&
        (customSystemInstruction == null || isConsultSession)) {
      kernelBaseInstruction = <String>[
        kernelBaseInstruction,
        serviceIndexBlock,
      ].join('\n\n');
    }

    if (phase == SessionRunPhase.bootstrap) {
      return contextAssembler.assemble(
        kernelBaseInstruction: kernelBaseInstruction,
        generation: generation,
        estimator: tokenEstimator,
      );
    }

    final skillCatalogText = ContextAssembler.formatSkillCatalog(
      accessibleSkills,
    );

    return contextAssembler.assemble(
      kernelBaseInstruction: kernelBaseInstruction,
      workspaceCommon: personaBundle.workspaceCommon,
      personaIdentity: personaBundle.personaIdentity,
      personaRole: personaBundle.personaRole,
      projectRules: projectRulesSlot,
      skillCatalog: skillCatalogText.isEmpty
          ? null
          : ContextSlotInput(
              content: skillCatalogText,
              alreadyPreprocessed: true,
            ),
      episodicMemory: personaBundle.episodicMemory,
      generation: generation,
      estimator: tokenEstimator,
    );
  }
}
