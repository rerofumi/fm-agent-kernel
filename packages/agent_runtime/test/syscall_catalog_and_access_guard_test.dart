import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:test/test.dart';

ProcessControlBlock _buildTestPcb({
  required ProtectionRing ring,
  required Set<CapRight> rights,
  required VfsNamespace namespace,
  ProcessProfileId? profile,
  int pid = 1,
}) {
  final cspace = CapabilityTable();
  cspace.grant(
    CapabilityEntry(
      handle: const CapHandle('cap_test'),
      resourceScope: '/workspace',
      rights: rights,
    ),
  );
  return ProcessControlBlock(
    pid: pid,
    name: 'test-proc',
    ring: ring,
    profile: profile,
    cspace: cspace,
    quota: ResourceQuota.stage2Default,
    namespace: namespace,
    memory: VirtualContextMemory(
      sessionId: 'test-session',
      systemInstruction: PinnedSystemInstruction(
        instruction: '',
        tools: const <SyscallToolSchema>[],
      ),
    ),
  );
}

void main() {
  group('SyscallCatalog single source of truth ([D-1916])', () {
    test('defaultSyscallRequiredRights matches core 46 syscalls 1:1', () {
      const expected = <String, CapRight>{
        'sys_read_lines': CapRight.read,
        'sys_glob': CapRight.read,
        'sys_grep': CapRight.read,
        'sys_edit_block': CapRight.writeCow,
        'sys_write_file': CapRight.writeCow,
        'sys_jj_status': CapRight.vcsRead,
        'sys_jj_log': CapRight.vcsRead,
        'sys_jj_diff': CapRight.vcsRead,
        'sys_jj_conflicts': CapRight.vcsRead,
        'sys_jj_merge': CapRight.vcsTx,
        'sys_jj_integrate': CapRight.vcsTx,
        'sys_tx_begin': CapRight.vcsTx,
        'sys_tx_describe': CapRight.vcsTx,
        'sys_tx_squash': CapRight.vcsTx,
        'sys_tx_rollback': CapRight.vcsTx,
        'sys_exec': CapRight.exec,
        'sys_llm_chat': CapRight.llmInfer,
        'sys_mem_pagein': CapRight.memManage,
        'sys_spawn': CapRight.procSpawn,
        'sys_wait': CapRight.procSpawn,
        'sys_kill': CapRight.procSpawn,
        'sys_exit': CapRight.procSelf,
        'sys_send': CapRight.ipc,
        'sys_recv': CapRight.ipc,
        'sys_web_search': CapRight.netRead,
        'sys_web_fetch': CapRight.netRead,
        'sys_skill_list': CapRight.read,
        'sys_skill_read': CapRight.read,
        'sys_request_approval': CapRight.requestApproval,
        'sys_skill_noop': CapRight.skillGrow,
        'sys_skill_create': CapRight.skillGrow,
        'sys_skill_patch': CapRight.skillGrow,
        'sys_skill_consolidate': CapRight.skillGrow,
        'sys_skill_propose_shared': CapRight.skillGrow,
        'sys_memory_journal_append': CapRight.skillGrow,
        'sys_memory_consolidate': CapRight.skillGrow,
        'sys_persona_bootstrap_commit': CapRight.writeCow,
        'sys_request_input': CapRight.llmInfer,
        'sys_report_blocked': CapRight.llmInfer,
        'sys_ask_persona': CapRight.llmInfer,
        'sys_shared_board_list': CapRight.read,
        'sys_shared_board_read': CapRight.read,
        'sys_shared_board_write': CapRight.writeCow,
        'sys_service_list': CapRight.llmInfer,
        'sys_service_describe': CapRight.llmInfer,
        'sys_service_call': CapRight.llmInfer,
      };

      expect(defaultSyscallRequiredRights, equals(expected));
      expect(SyscallCatalog.requiredRightsByName, equals(expected));
      expect(identical(defaultSyscallRequiredRights, SyscallCatalog.requiredRightsByName), isTrue);
    });

    test('derived exclusion/allowlist/passGate sets match baseline 1:1', () {
      expect(
        groupChatDeniedSyscalls,
        equals(const <String>{
          'sys_write_file',
          'sys_edit_block',
          'sys_exec',
          'sys_tx_begin',
          'sys_tx_describe',
          'sys_tx_squash',
          'sys_tx_rollback',
          'sys_jj_merge',
          'sys_jj_integrate',
          'sys_spawn',
          'sys_wait',
          'sys_kill',
          'sys_request_input',
          'sys_report_blocked',
          'sys_persona_bootstrap_commit',
        }),
      );

      expect(
        webResearcherAllowedToolNames,
        equals(const <String>{
          'sys_exit',
          'sys_recv',
          'sys_send',
          'sys_web_fetch',
          'sys_web_search',
        }),
      );

      expect(
        SyscallCatalog.passGateOpeningToolNames(),
        equals(const <String>{'sys_shared_board_write'}),
      );

      expect(
        SyscallCatalog.consultExcludedNames,
        equals(const <String>{
          'sys_ask_persona',
          'sys_shared_board_list',
          'sys_shared_board_read',
          'sys_shared_board_write',
        }),
      );
    });

    test('buildSchemasForPhase preserves Bootstrap Phase and Stage 1 unfiltered ordering', () {
      final tempDir = Directory.systemTemp.createTempSync('syscall_catalog_test_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final modeARoots = ExecutionRoots(
        targetWorkspaceDir: tempDir.path,
        isTargetDerivedFromAgentHome: false,
      );
      final modeBRoots = ExecutionRoots(
        agentHomeDir: tempDir.path,
        targetWorkspaceDir: tempDir.path,
        personaId: 'default',
        isTargetDerivedFromAgentHome: true,
      );
      final emptySkills = SkillRegistry(skills: const <SkillManifest>[]);

      // Bootstrap Phase: exact 8 tools in canonical order + extraToolSchemas
      final extraSchema = SyscallToolSchema(
        name: 'custom_probe',
        description: 'Custom test tool',
        parametersJsonSchema: const <String, dynamic>{'type': 'object'},
      );
      final bootstrapSchemas = SessionContextCompiler.buildAllToolSchemas(
        roots: modeBRoots,
        phase: SessionRunPhase.bootstrap,
        isStage2Multiprocess: true,
        isStage3Team: true,
        hasMcpManager: true,
        execPolicy: ExecPolicyConfig(),
        skillRegistry: emptySkills,
        enableStructuredStop: true,
        extraToolSchemas: <SyscallToolSchema>[extraSchema],
      );
      expect(
        bootstrapSchemas.map((s) => s.name).toList(),
        equals(const <String>[
          'sys_read_lines',
          'sys_glob',
          'sys_grep',
          'sys_jj_status',
          'sys_jj_log',
          'sys_jj_diff',
          'sys_persona_bootstrap_commit',
          'sys_request_input',
          'custom_probe',
        ]),
      );

      // Stage 1 Mode A Task Phase: exact unfiltered order
      final stage1Schemas = SessionContextCompiler.buildAllToolSchemas(
        roots: modeARoots,
        phase: SessionRunPhase.task,
        isStage2Multiprocess: false,
        isStage3Team: false,
        hasMcpManager: false,
        execPolicy: ExecPolicyConfig(),
        skillRegistry: emptySkills,
        enableStructuredStop: false,
      );
      expect(
        stage1Schemas.map((s) => s.name).toList(),
        equals(const <String>[
          'sys_read_lines',
          'sys_glob',
          'sys_grep',
          'sys_edit_block',
          'sys_write_file',
          'sys_jj_status',
          'sys_jj_log',
          'sys_jj_diff',
          'sys_tx_begin',
          'sys_tx_describe',
          'sys_tx_squash',
          'sys_tx_rollback',
          'sys_exec',
          'sys_mem_pagein',
          'sys_service_list',
          'sys_service_describe',
          'sys_service_call',
        ]),
      );
    });

    test('filterSchemasForPcb enforces Ring 2, Ring 3, WebResearcher, Workspace XOR Net, Consult, GroupChat, and custom extras', () {
      final tempDir = Directory.systemTemp.createTempSync('syscall_filter_test_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final modeBRoots = ExecutionRoots(
        agentHomeDir: tempDir.path,
        targetWorkspaceDir: tempDir.path,
        personaId: 'architect',
        isTargetDerivedFromAgentHome: true,
      );
      final emptySkills = SkillRegistry(skills: const <SkillManifest>[]);
      final customTool = SyscallToolSchema(
        name: 'sys_custom_demo',
        description: 'Custom extra tool',
        parametersJsonSchema: const <String, dynamic>{'type': 'object'},
      );

      final allSchemas = SessionContextCompiler.buildAllToolSchemas(
        roots: modeBRoots,
        phase: SessionRunPhase.task,
        isStage2Multiprocess: true,
        isStage3Team: true,
        hasMcpManager: true,
        execPolicy: ExecPolicyConfig(),
        skillRegistry: emptySkills,
        enableStructuredStop: true,
        extraToolSchemas: <SyscallToolSchema>[customTool],
      );

      final allRights = Set<CapRight>.from(CapRight.values);
      final wsNamespace = VfsNamespace(
        workspaceHostRoot: tempDir.path,
        skillsMount: emptySkills,
      );

      // Ring 2 with workspace: excludes sys_exit and web tools (Workspace XOR Net), sorted lexicographically.
      final ring2Pcb = _buildTestPcb(
        ring: ProtectionRing.ring2,
        rights: allRights,
        namespace: wsNamespace,
      );
      final ring2Filtered = filterToolSchemasForPcb(
        pcb: ring2Pcb,
        allSchemas: allSchemas,
        alwaysExposeSkillReadTools: true,
      );
      final ring2Names = ring2Filtered.map((s) => s.name).toList();
      final sortedCopy = List<String>.from(ring2Names)..sort();
      expect(ring2Names, equals(sortedCopy));
      expect(ring2Names, isNot(contains('sys_exit')));
      expect(ring2Names, isNot(contains('sys_web_search')));
      expect(ring2Names, isNot(contains('sys_web_fetch')));
      expect(ring2Names, contains('sys_spawn'));
      expect(ring2Names, isNot(contains('sys_shared_board_write')));
      expect(ring2Names, contains('sys_custom_demo'));

      // Ring 3 WebResearcher (sterile, no workspace): exact 5 tools.
      const sterileNs = VfsNamespace.empty();
      final webResearcherPcb = _buildTestPcb(
        ring: ProtectionRing.ring3,
        profile: ProcessProfileId.webResearcher,
        rights: const <CapRight>{
          CapRight.procSelf,
          CapRight.ipc,
          CapRight.netRead,
          CapRight.llmInfer,
        },
        namespace: sterileNs,
        pid: 2,
      );
      final webNames = filterToolSchemasForPcb(
        pcb: webResearcherPcb,
        allSchemas: allSchemas,
      ).map((s) => s.name).toSet();
      expect(webNames, equals(webResearcherAllowedToolNames));

      // Ring 3 Explorer: excludes spawn/wait/kill/tx/merge/integrate/stack/mcp/bootstrap/stop/board tools.
      final explorerPcb = _buildTestPcb(
        ring: ProtectionRing.ring3,
        profile: ProcessProfileId.explorer,
        rights: allRights,
        namespace: wsNamespace,
        pid: 3,
      );
      final explorerNames = filterToolSchemasForPcb(
        pcb: explorerPcb,
        allSchemas: allSchemas,
      ).map((s) => s.name).toSet();
      for (final forbidden in <String>{
        'sys_spawn',
        'sys_wait',
        'sys_kill',
        'sys_tx_begin',
        'sys_tx_squash',
        'sys_jj_merge',
        'sys_jj_integrate',
        'sys_mcp_list_tools',
        'sys_mcp_call',
        'sys_request_input',
        'sys_report_blocked',
        ...SyscallCatalog.consultExcludedNames,
      }) {
        expect(explorerNames, isNot(contains(forbidden)));
      }
      expect(explorerNames, contains('sys_exit'));
      expect(explorerNames, contains('sys_read_lines'));

      // Custom extra tool filtered when requiredRightsBySyscall demands an absent right.
      final restrictedPcb = _buildTestPcb(
        ring: ProtectionRing.ring2,
        rights: const <CapRight>{CapRight.read},
        namespace: wsNamespace,
      );
      final customFiltered = filterToolSchemasForPcb(
        pcb: restrictedPcb,
        allSchemas: <SyscallToolSchema>[customTool],
        requiredRightsBySyscall: const <String, CapRight>{
          'sys_custom_demo': CapRight.exec,
        },
      );
      expect(customFiltered, isEmpty);
    });

    test('filterSchemasForPcb enforces svc:shared_board and svc:test_ext scopes', () {
      final cspace = CapabilityTable();
      cspace.grant(
        CapabilityEntry(
          handle: const CapHandle('cap_workspace'),
          resourceScope: '/workspace',
          rights: Set<CapRight>.from(CapRight.values),
        ),
      );
      cspace.grant(
        CapabilityEntry(
          handle: const CapHandle('cap_svc_shared_board'),
          resourceScope: 'svc:shared_board',
          rights: const <CapRight>{CapRight.read, CapRight.writeCow},
        ),
      );
      final pcb = ProcessControlBlock(
        pid: 1,
        name: 'scoped-proc',
        ring: ProtectionRing.ring2,
        cspace: cspace,
        quota: ResourceQuota.stage2Default,
        namespace: VfsNamespace(
          workspaceHostRoot: Directory.systemTemp.path,
        ),
        memory: VirtualContextMemory(
          sessionId: 'scoped-session',
          systemInstruction: PinnedSystemInstruction(
            instruction: '',
            tools: const <SyscallToolSchema>[],
          ),
        ),
      );
      final extEntry = SyscallCatalogEntry(
        name: 'sys_custom_ext',
        requiredRight: CapRight.read,
        requiredScope: 'svc:test_ext',
        exposure: const SyscallExposurePolicy(),
      );
      final schemas = <SyscallToolSchema>[
        SyscallToolSchema(
          name: 'sys_shared_board_write',
          description: 'shared board write',
          parametersJsonSchema: const <String, dynamic>{'type': 'object'},
        ),
        SyscallToolSchema(
          name: 'sys_custom_ext',
          description: 'custom ext',
          parametersJsonSchema: const <String, dynamic>{'type': 'object'},
        ),
      ];
      final filtered = SyscallCatalog.filterSchemasForPcb(
        pcb: pcb,
        allSchemas: schemas,
        extensionEntries: <SyscallCatalogEntry>[extEntry],
      );
      expect(
        filtered.map((s) => s.name).toList(),
        equals(const <String>['sys_shared_board_write']),
      );
      cspace.grant(
        CapabilityEntry(
          handle: const CapHandle('cap_svc_test_ext'),
          resourceScope: 'svc:test_ext',
          rights: const <CapRight>{CapRight.read},
        ),
      );
      final filteredBoth = SyscallCatalog.filterSchemasForPcb(
        pcb: pcb,
        allSchemas: schemas,
        extensionEntries: <SyscallCatalogEntry>[extEntry],
      );
      expect(
        filteredBoth.map((s) => s.name).toList(),
        equals(const <String>['sys_custom_ext', 'sys_shared_board_write']),
      );
    });

    test('registerDefinitionsToGate respects groupChatDeniedNames', () async {
      final processTable = KernelProcessTable();
      final pcb = _buildTestPcb(
        ring: ProtectionRing.ring2,
        rights: Set<CapRight>.from(CapRight.values),
        namespace: const VfsNamespace.empty(),
      );
      processTable.registerProcess(pcb);

      final gate = SyscallGate(
        processTable: processTable,
        approvalGate: ApprovalGate(
          handler: PolicyApprovalHandler.alwaysReject(),
        ),
        ioCapper: IoPayloadCapper(),
        auditLogger: AuditLogger(
          sessionId: 'test-session',
          workspaceHostRoot: '/tmp/test',
          sink: const NoopAuditLogSink(),
        ),
      );

      SyscallDefinition dummyDef(String name, CapRight right) =>
          SyscallDefinition(
            name: name,
            requiredRight: right,
            kind: 'other',
            handler: (_) async =>
                const SyscallResult<Map<String, dynamic>>.success(
                  <String, dynamic>{},
                ),
          );

      final defs = <SyscallDefinition>[
        dummyDef('sys_read_lines', CapRight.read),
        dummyDef('sys_write_file', CapRight.writeCow),
        dummyDef('sys_exec', CapRight.exec),
        dummyDef('sys_shared_board_write', CapRight.writeCow),
      ];

      SyscallCatalog.registerDefinitionsToGate(
        gate: gate,
        ctx: SyscallRuntimeBindContext(
          isGroupChatSession: true,
          definitions: defs,
        ),
        extraSyscalls: <SyscallDefinition>[
          dummyDef('sys_custom_extra', CapRight.read),
        ],
      );

      const ctx = SyscallContext(
        pid: 1,
        capHandle: CapHandle('cap_test'),
        sessionId: 'test-session',
      );
      expect(
        (await gate.invoke(ctx, SyscallRequest(name: 'sys_read_lines'))).ok,
        isTrue,
      );
      expect(
        (await gate.invoke(ctx, SyscallRequest(name: 'sys_shared_board_write'))).ok,
        isTrue,
      );
      expect(
        (await gate.invoke(ctx, SyscallRequest(name: 'sys_custom_extra'))).ok,
        isTrue,
      );
      final writeRes =
          await gate.invoke(ctx, SyscallRequest(name: 'sys_write_file'));
      expect(writeRes.ok, isFalse);
      expect(writeRes.error?.code, SyscallErrorCode.einval);
      expect(writeRes.error?.reason, 'UNKNOWN_SYSCALL');
      final execRes = await gate.invoke(ctx, SyscallRequest(name: 'sys_exec'));
      expect(execRes.ok, isFalse);
      expect(execRes.error?.code, SyscallErrorCode.einval);
      expect(execRes.error?.reason, 'UNKNOWN_SYSCALL');
    });
  });

  group('SyscallAccessGuard declarative composition ([D-1916])', () {
    final modeARoots = const ExecutionRoots(
      targetWorkspaceDir: '/tmp/ws',
      isTargetDerivedFromAgentHome: false,
    );
    final modeBRoots = const ExecutionRoots(
      agentHomeDir: '/tmp/bot',
      targetWorkspaceDir: '/tmp/ws',
      personaId: 'architect',
      isTargetDerivedFromAgentHome: true,
    );

    test('evaluates composed guards in exact declarative order with expected EPERM reasons', () {
      final guard = SyscallAccessGuard.compose(<SyscallAccessGuard>[
        SyscallAccessGuard.denyRing3(),
        SyscallAccessGuard.denyConsultSession(
          reason: 'RECURSIVE_PERSONA_CONSULT_DENIED',
        ),
        SyscallAccessGuard.denyGroupChat(),
        SyscallAccessGuard.requireBotMode(),
        SyscallAccessGuard.requireTaskPhase(),
      ]);

      final ring3Pcb = _buildTestPcb(
        ring: ProtectionRing.ring3,
        rights: const <CapRight>{CapRight.llmInfer},
        namespace: const VfsNamespace.empty(),
        pid: 2,
      );

      // 1. Ring 3 denied first
      final ring3Err = guard.evaluate(
        SyscallAccessContext(
          executionRoots: modeBRoots,
          runPhase: SessionRunPhase.task,
          isConsultSession: true,
          isGroupChatSession: true,
          pcb: ring3Pcb,
        ),
      );
      expect(ring3Err?.code, SyscallErrorCode.eperm);
      expect(ring3Err?.reason, 'RING3_SYSCALL_DENIED');

      // 2. Consult session denied with custom reason
      final consultErr = guard.evaluate(
        SyscallAccessContext(
          executionRoots: modeBRoots,
          runPhase: SessionRunPhase.task,
          isConsultSession: true,
          isGroupChatSession: false,
        ),
      );
      expect(consultErr?.code, SyscallErrorCode.eperm);
      expect(consultErr?.reason, 'RECURSIVE_PERSONA_CONSULT_DENIED');

      // 3. GroupChat session denied
      final groupErr = guard.evaluate(
        SyscallAccessContext(
          executionRoots: modeBRoots,
          runPhase: SessionRunPhase.task,
          isConsultSession: false,
          isGroupChatSession: true,
        ),
      );
      expect(groupErr?.code, SyscallErrorCode.eperm);
      expect(groupErr?.reason, 'GROUP_CHAT_SYSCALL_DENIED');

      // 4. Mode A rejected by requireBotMode
      final botErr = guard.evaluate(
        SyscallAccessContext(
          executionRoots: modeARoots,
          runPhase: SessionRunPhase.task,
          isConsultSession: false,
          isGroupChatSession: false,
        ),
      );
      expect(botErr?.code, SyscallErrorCode.eperm);
      expect(botErr?.reason, 'BOT_MODE_REQUIRED');

      // 5. Non-task phase rejected by requireTaskPhase
      final phaseErr = guard.evaluate(
        SyscallAccessContext(
          executionRoots: modeBRoots,
          runPhase: SessionRunPhase.bootstrap,
          isConsultSession: false,
          isGroupChatSession: false,
        ),
      );
      expect(phaseErr?.code, SyscallErrorCode.eperm);
      expect(phaseErr?.reason, 'PHASE_SYSCALL_DENIED');

      // 6. All satisfied -> null (allow)
      final allowed = guard.evaluate(
        SyscallAccessContext(
          executionRoots: modeBRoots,
          runPhase: SessionRunPhase.task,
          isConsultSession: false,
          isGroupChatSession: false,
        ),
      );
      expect(allowed, isNull);
    });

    test('wrap enforces guard in both validateArgs and handler without running inner logic on deny', () async {
      var innerValidated = false;
      var innerHandled = false;
      final baseDef = SyscallDefinition(
        name: 'sys_test_guarded',
        requiredRight: CapRight.llmInfer,
        kind: 'read',
        validateArgs: (_) {
          innerValidated = true;
          return null;
        },
        handler: (_) async {
          innerHandled = true;
          return const SyscallResult<Map<String, dynamic>>.success(
            <String, dynamic>{'ok': true},
          );
        },
      );

      final guard = SyscallAccessGuard.compose(<SyscallAccessGuard>[
        SyscallAccessGuard.denyRing3(),
        SyscallAccessGuard.denyConsultSession(),
      ]);

      // Consult session blocks at validateArgs before inner validator runs.
      final wrappedConsult = guard.wrap(
        baseDef,
        ({pcb}) => SyscallAccessContext(
          executionRoots: modeBRoots,
          runPhase: SessionRunPhase.task,
          isConsultSession: true,
          isGroupChatSession: false,
          pcb: pcb,
        ),
      );
      final valErr = wrappedConsult.validateArgs!(const <String, dynamic>{});
      expect(valErr?.reason, 'CONSULT_MUTATION_DENIED');
      expect(innerValidated, isFalse);

      // Ring 3 PCB passes validateArgs (pcb == null) but is blocked at handler (pcb != null).
      final wrappedNormal = guard.wrap(
        baseDef,
        ({pcb}) => SyscallAccessContext(
          executionRoots: modeBRoots,
          runPhase: SessionRunPhase.task,
          isConsultSession: false,
          isGroupChatSession: false,
          pcb: pcb,
        ),
      );
      expect(wrappedNormal.validateArgs!(const <String, dynamic>{}), isNull);
      expect(innerValidated, isTrue);

      final ring3Pcb = _buildTestPcb(
        ring: ProtectionRing.ring3,
        rights: const <CapRight>{CapRight.llmInfer},
        namespace: const VfsNamespace.empty(),
        pid: 2,
      );
      final execRes = await wrappedNormal.handler(
        SyscallExecutionContext(
          syscallSeq: 1,
          context: const SyscallContext(
            pid: 2,
            capHandle: CapHandle('cap_test'),
            sessionId: 'test',
          ),
          pcb: ring3Pcb,
          syscallName: 'sys_test_guarded',
          args: const <String, dynamic>{},
        ),
      );
      expect(execRes.ok, isFalse);
      expect(execRes.error?.reason, 'RING3_SYSCALL_DENIED');
      expect(innerHandled, isFalse);
    });
  });
}
