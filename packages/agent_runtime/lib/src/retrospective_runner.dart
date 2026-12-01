import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import 'kernel_bootstrap.dart';
import 'process_runner.dart';
import 'prompts/agent_prompts.dart';
import 'trajectory_distiller.dart';

/// Outcome returned by [RetrospectiveRunner.runJob] ([D-811], [D-814]).
class RetrospectiveRunResult {
  RetrospectiveRunResult({
    required this.status,
    this.action,
    List<String> mutatedSkills = const <String>[],
    this.journalAppended = false,
    this.integratedChangeId,
    this.conflictedChangeId,
    this.conflictedCommitId,
    List<String> conflictedFiles = const <String>[],
    this.noopReason,
    this.errorMessage,
    this.workspaceCleanedUp = true,
    List<SkillManifest> learnedSkillManifests = const <SkillManifest>[],
  })  : mutatedSkills = List<String>.unmodifiable(mutatedSkills),
        conflictedFiles = List<String>.unmodifiable(conflictedFiles),
        learnedSkillManifests =
            List<SkillManifest>.unmodifiable(learnedSkillManifests);

  final BackgroundJobStatus status;
  final String? action;
  final List<String> mutatedSkills;
  final bool journalAppended;
  final String? integratedChangeId;
  final String? conflictedChangeId;
  final String? conflictedCommitId;
  final List<String> conflictedFiles;
  final String? noopReason;
  final String? errorMessage;
  final bool workspaceCleanedUp;
  final List<SkillManifest> learnedSkillManifests;

  BackgroundJobResult toJobResult() => BackgroundJobResult(
        action: action,
        mutatedSkills: mutatedSkills,
        journalAppended: journalAppended,
        integratedChangeId: integratedChangeId,
        conflictedChangeId: conflictedChangeId,
        conflictedCommitId: conflictedCommitId,
        conflictedFiles: conflictedFiles,
        noopReason: noopReason,
        errorMessage: errorMessage,
      );
}

/// Abstract executor contract for retrospective jobs (injectable for testing & production; [D-811]).
abstract interface class RetrospectiveJobExecutor {
  Future<RetrospectiveRunResult> runJob(
    BackgroundJobRecord job, {
    CancellationToken? cancelToken,
  });
}

/// Isolated `ws-retro-<jobId>` retrospective runner with `CapRight.skillGrow`,
/// non-polluting `[growth:<personaId>]` mainline integration, and First-Class Conflict
/// `conflict_pending` preservation ([D-811], [D-814]).
///
/// Strictly enforces the `[D-801]` §4.2 non-deadlock lock hierarchy:
/// - Never holds `JjRepositoryLockRegistry` mutex while awaiting `ProviderExecutionQueue` / LLM inference.
/// - Never holds `ProviderExecutionQueue` lease while acquiring `JjRepositoryLockRegistry`.
class RetrospectiveRunner implements RetrospectiveJobExecutor {
  RetrospectiveRunner({
    required this.repoLockRegistry,
    required this.providerQueue,
    this.llmDrivers,
    this.llmRouter,
    this.envLoader,
    this.redactor,
    this.modelPolicy,
    this.startupModel,
    this.startupFallbackModel,
    this.localOllamaBaseUrl,
    this.ollamaCloudBaseUrl,
    this.openRouterBaseUrl,
    this.openAiBaseUrl,
    this.geminiBaseUrl,
    this.nousPortalBaseUrl,
    this.openAiCompatBaseUrl,
    this.contextWindowSource,
    this.jjExecutable = 'jj',
    this.maxStepsPerTurn = 12,
    this.requestTimeout = const Duration(seconds: 120),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final JjRepositoryLockRegistry repoLockRegistry;
  final ProviderExecutionQueue providerQueue;
  final Map<LlmProviderId, LlmDriver>? llmDrivers;
  final LlmRouter? llmRouter;
  final LlmEnvLoader? envLoader;
  final SecretRedactor? redactor;
  final ModelPolicy? modelPolicy;
  final String? startupModel;
  final String? startupFallbackModel;
  final String? localOllamaBaseUrl;
  final String? ollamaCloudBaseUrl;
  final String? openRouterBaseUrl;
  final String? openAiBaseUrl;
  final String? geminiBaseUrl;
  final String? nousPortalBaseUrl;
  final String? openAiCompatBaseUrl;
  final ContextWindowSource? contextWindowSource;
  final String jjExecutable;
  final int maxStepsPerTurn;
  final Duration requestTimeout;
  final DateTime Function() _clock;

  @override
  Future<RetrospectiveRunResult> runJob(
    BackgroundJobRecord job, {
    CancellationToken? cancelToken,
  }) async {
    final agentHomeDir = p.normalize(p.absolute(job.agentHomeDir));
    final personaId = job.personaId;
    final wsName = JjWorkspaceOps.retroWorkspaceName(job.jobId);
    final wsRoot = JjWorkspaceOps.retroWorkspaceRoot(agentHomeDir, job.jobId);
    final repoMutex = repoLockRegistry.mutexForWorkspace(agentHomeDir);

    var workspaceCreated = false;
    var keepRetroChange = false;
    String? retroChangeId;
    final ownedClosers = <FutureOr<void> Function()>[];

    try {
      if (cancelToken?.isCancelled ?? false) {
        return RetrospectiveRunResult(
          status: BackgroundJobStatus.cancelled,
          workspaceCleanedUp: true,
        );
      }

      // -----------------------------------------------------------------------
      // Phase 1 (short JjRepositoryLockRegistry critical section):
      // Allocate isolated ws-retro-<jobId> from mainline committed head.
      // -----------------------------------------------------------------------
      final allocRes = await repoMutex.synchronized(() async {
        final baseRev = await _resolveMainlineBaseRevLocked(agentHomeDir);
        if (!baseRev.ok) {
          return SyscallResult<String>.failure(baseRev.error!);
        }

        // Ensure `.agent_os/ws` parent directory exists before `jj workspace add` ([PT-02]).
        final wsParent = Directory(p.dirname(wsRoot));
        await wsParent.create(recursive: true);

        // Clean any stale directory at wsRoot before creating.
        final wsDir = Directory(wsRoot);
        if (wsDir.existsSync()) {
          await _deleteDirectoryWithRetry(wsDir);
        }

        final addRes = await _runJj(
          <String>[
            '--no-pager',
            ...JjWorkspaceOps.buildWorkspaceAddArgs(
              workspaceRoot: wsRoot,
              workspaceName: wsName,
              baseChangeId: baseRev.value!,
              description: 'agent-os: $wsName',
            ),
          ],
          workingDirectory: agentHomeDir,
        );
        if (!addRes.ok) {
          return SyscallResult<String>.failure(addRes.error!);
        }

        final idRes = await _readCommitInfoLocked(
          workingDirectory: wsRoot,
          rev: '@',
          ignoreWorkingCopy: true,
        );
        if (!idRes.ok) {
          return SyscallResult<String>.failure(idRes.error!);
        }
        return SyscallResult<String>.success(
          idRes.value!['change_id'] as String,
        );
      });

      if (!allocRes.ok) {
        return RetrospectiveRunResult(
          status: BackgroundJobStatus.failed,
          errorMessage: allocRes.error!.message,
          workspaceCleanedUp: !Directory(wsRoot).existsSync(),
        );
      }
      workspaceCreated = true;
      retroChangeId = allocRes.value!;

      if (cancelToken?.isCancelled ?? false) {
        return RetrospectiveRunResult(
          status: BackgroundJobStatus.cancelled,
          workspaceCleanedUp: true,
        );
      }

      // -----------------------------------------------------------------------
      // Phase 2 (NO JjRepositoryLockRegistry held during LLM inference!):
      // Execute dedicated Ring 2 CapRight.skillGrow LeadAgent inside ws-retro.
      // -----------------------------------------------------------------------
      final retroRoots = ExecutionRoots(
        targetWorkspaceDir: wsRoot,
        agentHomeDir: wsRoot,
        personaId: personaId,
        personaDir: personaId == 'default'
            ? wsRoot
            : p.normalize(p.join(wsRoot, 'profiles', personaId)),
        isTargetDerivedFromAgentHome: true,
      );
      final runPhase = job.kind == BackgroundJobKind.memoryConsolidate
          ? SessionRunPhase.memoryConsolidate
          : SessionRunPhase.retrospective;

      final personaBundleRes = const PersonaContextLoader().load(retroRoots);
      final personaBundle = personaBundleRes.ok
          ? personaBundleRes.value!
          : const PersonaContextBundle();

      final skillLoader = SkillDirectoryLoader(
        onWarning: (msg) => stderr.writeln('[agent_os_retro_skills] $msg'),
      );
      final skillRegistry = skillLoader.loadForExecutionRoots(
        executionRoots: retroRoots,
        captureSnapshot: true,
      );

      final aclPolicy = VfsAclPolicyBuilder.build(
        roots: retroRoots,
        phase: runPhase,
        manifest: personaBundle.manifest,
      );
      final retroNamespace = VfsNamespace(
        workspaceHostRoot: wsRoot,
        skillsMount: skillRegistry,
        deniedSubpaths: aclPolicy.deniedSubpaths,
        readOnlySubpaths: aclPolicy.readOnlySubpaths,
        allowedWorkspaceSubpaths: aclPolicy.allowedWorkspaceSubpaths,
      );

      const capHandle = CapHandle('cap_retro_grow');
      final retroCspace = CapabilityTable();
      retroCspace.grant(
        CapabilityEntry(
          handle: capHandle,
          resourceScope: '/workspace',
          rights: const <CapRight>{
            CapRight.read,
            CapRight.vcsRead,
            CapRight.llmInfer,
            CapRight.memManage,
            CapRight.skillGrow,
          },
        ),
      );

      // Compute persona's normal Task Phase capability ceiling (never includes skillGrow/admin).
      final defaultTaskCspace = CapabilityTable.stage3LeadAgent();
      final taskCeiling = Set<CapRight>.from(
        defaultTaskCspace.lookup(const CapHandle('cap_workspace_rw'))?.rights ??
            const <CapRight>{CapRight.read, CapRight.writeCow, CapRight.vcsRead},
      )
        ..remove(CapRight.skillGrow)
        ..remove(CapRight.admin);

      final mutationDriver = SkillMutationDriver(
        workspaceRoot: wsRoot,
        personaId: personaId,
        personaAllowedCapabilitiesCeiling: taskCeiling,
        allowMemoryConsolidate:
            job.kind == BackgroundJobKind.memoryConsolidate,
        clock: _clock,
      );

      final accessibleSkills = skillRegistry.listAccessibleBy(
        defaultTaskCspace,
        retroNamespace,
      );
      final skillCatalogText = ContextAssembler.formatSkillCatalog(
        accessibleSkills,
      );

      final compiledSnapshot = const ContextAssembler().assemble(
        kernelBaseInstruction: AgentPrompts.retrospectiveInstruction,
        personaIdentity: personaBundle.personaIdentity,
        personaRole: personaBundle.personaRole,
        skillCatalog: skillCatalogText.isEmpty
            ? null
            : ContextSlotInput(
                content: skillCatalogText,
                alreadyPreprocessed: true,
              ),
      );

      final retroToolSchemas = <SyscallToolSchema>[
        ...HostFsDriver.allToolSchemas().where(
          (s) =>
              s.name == 'sys_read_lines' ||
              s.name == 'sys_glob' ||
              s.name == 'sys_grep',
        ),
        ...JjDriver.readToolSchemas(),
        ...SkillSyscallDriver.toolSchemas(),
        buildMemPageinToolSchema(),
        ...SkillMutationDriver.toolSchemas(
          includeMemoryConsolidate:
              job.kind == BackgroundJobKind.memoryConsolidate,
        ),
      ];

      final retroSessionId = 'retro_${job.jobId}';
      final pcb = ProcessControlBlock(
        pid: 1,
        name: 'retrospective-runner',
        ring: ProtectionRing.ring2,
        cspace: retroCspace,
        quota: ResourceQuota.stage1Default,
        namespace: retroNamespace,
        memory: VirtualContextMemory(
          sessionId: retroSessionId,
          systemInstruction: PinnedSystemInstruction(
            instruction: compiledSnapshot.compiledInstruction,
            tools: retroToolSchemas,
          ),
        ),
        executionPriority: ExecutionPriority.low,
      );

      final processTable = KernelProcessTable();
      processTable.registerProcess(pcb);

      final effectiveRedactor = redactor ?? SecretRedactor();
      final effectiveEnvLoader = envLoader ??
          LlmEnvLoader(
            sessionCwd: agentHomeDir,
            agentHomeDir: agentHomeDir,
            redactor: effectiveRedactor,
          );
      final auditLogger = AuditLogger(
        workspaceHostRoot: agentHomeDir,
        sessionId: retroSessionId,
        redactor: effectiveRedactor,
        personaId: personaId,
        targetWorkspaceDir: wsRoot,
      );
      final ioCapper = IoPayloadCapper(
        config: const IoCapConfig(),
        workspaceHostRoot: agentHomeDir,
      );
      final approvalGate = ApprovalGate(
        handler: PolicyApprovalHandler.alwaysAllow(),
      );

      final retroJjDriver = JjDriver(
        namespace: retroNamespace,
        jjExecutable: jjExecutable,
        sharedMutex: repoMutex,
      );
      final hostFsDriver = HostFsDriver(
        namespace: retroNamespace,
        currentCommitIdProvider: retroJjDriver.getCurrentCommitIdNonDestructive,
        currentCommitIdForPcbProvider: retroJjDriver.getCurrentCommitIdForPcb,
      );
      const skillSyscallDriver = SkillSyscallDriver();

      final effectiveRouter = _resolveRouter(
        effectiveEnvLoader: effectiveEnvLoader,
        effectiveRedactor: effectiveRedactor,
        ownedClosers: ownedClosers,
      );

      final effectiveWindowSource = contextWindowSource ??
          _createWindowSource(
            effectiveEnvLoader: effectiveEnvLoader,
            effectiveRedactor: effectiveRedactor,
            ownedClosers: ownedClosers,
          );

      final freshnessChecker = WorkspacePageFreshnessChecker(
        namespace: retroNamespace,
        jjDriver: retroJjDriver,
        jjExecutable: jjExecutable,
      );

      final syscallGate = SyscallGate(
        processTable: processTable,
        approvalGate: approvalGate,
        ioCapper: ioCapper,
        auditLogger: auditLogger,
        redactor: effectiveRedactor,
        jjAuditInfoProvider: retroJjDriver.getAuditInfo,
        jjProcessAuditInfoProvider: retroJjDriver.getAuditInfoForProcess,
      );

      hostFsDriver.registerAllSyscalls(syscallGate);
      retroJjDriver.registerReadSyscalls(syscallGate);
      skillSyscallDriver.registerSyscalls(syscallGate);
      mutationDriver.registerSyscalls(syscallGate);
      syscallGate.registerSyscall(
        buildMemPageinSyscallDefinition(
          hostFsDriver: hostFsDriver,
          jjDriver: retroJjDriver,
          freshnessChecker: freshnessChecker,
          redactor: effectiveRedactor,
          skillSyscallDriver: skillSyscallDriver,
        ),
      );
      syscallGate.registerSyscall(
        buildLlmChatSyscallDefinition(
          router: effectiveRouter,
          auditLogger: auditLogger,
          projector: const CanonicalIrProjector(),
          contextWindowSource: effectiveWindowSource,
          freshnessChecker: freshnessChecker,
          contextPager: ContextPager(),
          executionQueue: providerQueue,
        ),
      );

      final modelResolver = ModelResolver(
        cliExplicitModel: startupModel,
        personaPreferredModel: personaBundle.manifest?.preferredModel,
        personaFallbackModel: personaBundle.manifest?.fallbackModel,
        startupFallbackModel: startupFallbackModel,
        modelValidator: modelPolicy?.validateModel,
      );
      final reasoningEffortResolver = ReasoningEffortResolver(
        personaPreferredReasoningEffort:
            personaBundle.manifest?.preferredReasoningEffort?.wireValue,
      );

      final leadAgent = LeadAgent(
        pcb: pcb,
        syscallGate: syscallGate,
        capHandle: capHandle,
        modelResolver: modelResolver,
        reasoningEffortResolver: reasoningEffortResolver,
        maxStepsPerTurn: maxStepsPerTurn,
      );

      final trajectory = DistilledTrajectory.fromJson(job.trajectory);
      final userPrompt = trajectory.renderPromptMarkdown();

      final turn1 = await leadAgent.runTurn(
        userInput: userPrompt.isEmpty
            ? 'Review the recent session for persona "$personaId" and invoke a growth syscall or sys_skill_noop.'
            : userPrompt,
        cancelToken: cancelToken,
        executionPriority: ExecutionPriority.low,
      );

      if (cancelToken?.isCancelled ?? false) {
        await auditLogger.flush();
        await leadAgent.dispose();
        return RetrospectiveRunResult(
          status: BackgroundJobStatus.cancelled,
          workspaceCleanedUp: true,
        );
      }

      // Completion contract: require at least one growth syscall; send 1 reminder if omitted ([D-811] §4.1).
      if (turn1.ok &&
          !mutationDriver.hasMutations &&
          mutationDriver.noopReason == null) {
        await leadAgent.runTurn(
          userInput:
              'You completed without invoking any growth syscall. '
              'Please call one of `sys_skill_create`, `sys_skill_patch`, '
              '`sys_skill_consolidate`, `sys_skill_propose_shared`, '
              '`sys_memory_journal_append`, or `sys_skill_noop` now.',
          cancelToken: cancelToken,
          executionPriority: ExecutionPriority.low,
        );
      }

      await auditLogger.flush();
      await leadAgent.dispose();

      if (cancelToken?.isCancelled ?? false) {
        return RetrospectiveRunResult(
          status: BackgroundJobStatus.cancelled,
          workspaceCleanedUp: true,
        );
      }

      if (!turn1.ok && !mutationDriver.hasMutations) {
        return RetrospectiveRunResult(
          status: BackgroundJobStatus.failed,
          errorMessage:
              turn1.error?.message ?? 'Retrospective LLM turn failed.',
          workspaceCleanedUp: true,
        );
      }

      // -----------------------------------------------------------------------
      // Phase 3 (short JjRepositoryLockRegistry critical section):
      // Integrate changes onto mainline non-destructively or preserve conflict_pending.
      // -----------------------------------------------------------------------
      if (!mutationDriver.hasMutations) {
        return RetrospectiveRunResult(
          status: BackgroundJobStatus.noop,
          action: 'noop',
          noopReason: mutationDriver.noopReason ??
              'No skill or memory mutations were recorded.',
          workspaceCleanedUp: true,
        );
      }

      final integrateRes = await repoMutex.synchronized(() async {
        final primaryAction = mutationDriver.mutations.first.action;
        final targetSummary = mutationDriver.mutatedSkillNames.isNotEmpty
            ? mutationDriver.mutatedSkillNames.join(', ')
            : (mutationDriver.memoryConsolidated ? 'MEMORY.md' : 'journal');
        final commitDescription =
            '[growth:$personaId] $primaryAction: $targetSummary '
            '(origin: ${job.originSessionId}, job: ${job.jobId})';

        // Describe snapshots ws-retro-<jobId>'s working-copy file mutations into R_retro.
        final descRes = await _runJj(
          <String>['--no-pager', 'describe', '-m', commitDescription],
          workingDirectory: wsRoot,
        );
        if (!descRes.ok) {
          return RetrospectiveRunResult(
            status: BackgroundJobStatus.failed,
            errorMessage: descRes.error!.message,
          );
        }

        final retroInfoRes = await _readCommitInfoLocked(
          workingDirectory: wsRoot,
          rev: '@',
          ignoreWorkingCopy: true,
        );
        if (!retroInfoRes.ok) {
          return RetrospectiveRunResult(
            status: BackgroundJobStatus.failed,
            errorMessage: retroInfoRes.error!.message,
          );
        }
        final retroInfo = retroInfoRes.value!;
        retroChangeId = retroInfo['change_id'] as String;
        final retroIsEmpty = retroInfo['empty'] == true;
        if (retroIsEmpty) {
          return RetrospectiveRunResult(
            status: BackgroundJobStatus.noop,
            action: 'noop',
            noopReason: 'Retrospective workspace produced an empty diff.',
          );
        }

        // Snapshot mainline @ so any concurrent human edits are captured before rebase preflight.
        final mainInfoRes = await _readCommitInfoLocked(
          workingDirectory: agentHomeDir,
          rev: '@',
          ignoreWorkingCopy: false,
        );
        if (!mainInfoRes.ok) {
          return RetrospectiveRunResult(
            status: BackgroundJobStatus.failed,
            errorMessage: mainInfoRes.error!.message,
          );
        }
        final mainInfo = mainInfoRes.value!;
        final mainChangeId = mainInfo['change_id'] as String;
        final mainIsEmpty = mainInfo['empty'] == true;

        String targetParentRev;
        if (mainIsEmpty) {
          final parentRes = await _readCommitInfoLocked(
            workingDirectory: agentHomeDir,
            rev: '@-',
            ignoreWorkingCopy: true,
          );
          targetParentRev =
              parentRes.ok ? (parentRes.value!['commit_id'] as String) : mainChangeId;
        } else {
          targetParentRev = mainChangeId;
        }

        // Rebase R_retro inside ws-retro ONLY (never touches mainline @ yet!).
        final rebaseRetroRes = await _runJj(
          <String>[
            '--no-pager',
            'rebase',
            '-r',
            retroChangeId!,
            '-d',
            targetParentRev,
          ],
          workingDirectory: wsRoot,
        );
        if (!rebaseRetroRes.ok) {
          return RetrospectiveRunResult(
            status: BackgroundJobStatus.failed,
            errorMessage: rebaseRetroRes.error!.message,
          );
        }

        // Non-destructively inspect conflicts on R_retro ([D-814]).
        final conflictRes = await _inspectConflictsLocked(
          workingDirectory: wsRoot,
          rev: retroChangeId!,
        );
        if (!conflictRes.ok) {
          return RetrospectiveRunResult(
            status: BackgroundJobStatus.failed,
            errorMessage: conflictRes.error!.message,
          );
        }
        final conflictInfo = conflictRes.value!;
        if (conflictInfo.hasConflicts) {
          // Preserve R_retro without touching mainline @!
          keepRetroChange = true;
          return RetrospectiveRunResult(
            status: BackgroundJobStatus.conflictPending,
            action: primaryAction,
            mutatedSkills: mutationDriver.mutatedSkillNames,
            journalAppended: mutationDriver.journalAppended,
            conflictedChangeId: conflictInfo.changeId,
            conflictedCommitId: conflictInfo.commitId,
            conflictedFiles: conflictInfo.files,
            errorMessage:
                'CONFLICT_PENDING: Concurrent edit detected on mainline; '
                'preserved in change ${conflictInfo.changeId} without modifying mainline working copy.',
          );
        }

        // Clean rebase -> advance mainline onto R_retro!
        if (mainIsEmpty) {
          final advanceRes = await _runJj(
            <String>[
              '--no-pager',
              'rebase',
              '-s',
              mainChangeId,
              '-d',
              retroChangeId!,
            ],
            workingDirectory: agentHomeDir,
          );
          if (!advanceRes.ok) {
            return RetrospectiveRunResult(
              status: BackgroundJobStatus.failed,
              errorMessage: advanceRes.error!.message,
            );
          }
          // Ensure mainline working copy reflects R_retro cleanly.
          await _runJj(
            const <String>['--no-pager', 'workspace', 'update-stale'],
            workingDirectory: agentHomeDir,
          );
        } else {
          final newRes = await _runJj(
            <String>[
              '--no-pager',
              'new',
              retroChangeId!,
              '-m',
              'agent-os: working change',
            ],
            workingDirectory: agentHomeDir,
          );
          if (!newRes.ok) {
            return RetrospectiveRunResult(
              status: BackgroundJobStatus.failed,
              errorMessage: newRes.error!.message,
            );
          }
        }

        keepRetroChange = true;

        // Load updated SkillManifest snapshots from mainline for live overlay into active sessions.
        final learnedManifests = _loadLearnedSkillManifests(
          agentHomeDir: agentHomeDir,
          personaId: personaId,
          skillNames: mutationDriver.mutatedSkillNames,
        );

        return RetrospectiveRunResult(
          status: BackgroundJobStatus.completed,
          action: primaryAction,
          mutatedSkills: mutationDriver.mutatedSkillNames,
          journalAppended: mutationDriver.journalAppended,
          integratedChangeId: retroChangeId,
          learnedSkillManifests: learnedManifests,
        );
      });

      return integrateRes;
    } on Object catch (e) {
      return RetrospectiveRunResult(
        status: BackgroundJobStatus.failed,
        errorMessage: 'RetrospectiveRunner failed: $e',
      );
    } finally {
      // Guaranteed 100% ws-retro-<jobId> cleanup on all paths ([D-811] §4.1).
      if (workspaceCreated) {
        await repoMutex.synchronized(() async {
          await _runJj(
            <String>['--no-pager', 'workspace', 'forget', wsName],
            workingDirectory: agentHomeDir,
          );
          if (!keepRetroChange && retroChangeId != null) {
            await _runJj(
              <String>['--no-pager', 'abandon', retroChangeId!],
              workingDirectory: agentHomeDir,
            );
          }
        });
      }
      final wsDir = Directory(wsRoot);
      if (wsDir.existsSync()) {
        await _deleteDirectoryWithRetry(wsDir);
      }
      for (final closer in ownedClosers) {
        try {
          await closer();
        } catch (_) {
          // Best-effort cleanup.
        }
      }
    }
  }

  LlmRouter _resolveRouter({
    required LlmEnvLoader effectiveEnvLoader,
    required SecretRedactor effectiveRedactor,
    required List<FutureOr<void> Function()> ownedClosers,
  }) {
    if (llmRouter != null) {
      return llmRouter!;
    }
    final drivers = <LlmProviderId, LlmDriver>{};

    void registerDriver(LlmProviderId id, LlmDriver Function() buildDefault) {
      final injected = llmDrivers?[id];
      if (injected != null) {
        drivers[id] = injected;
        return;
      }
      final created = buildDefault();
      drivers[id] = created;
      if (created is OllamaDriver) {
        ownedClosers.add(created.close);
      } else if (created is OpenAiCompatDriver) {
        ownedClosers.add(created.close);
      } else if (created is OpenAiDriver) {
        ownedClosers.add(created.close);
      } else if (created is GeminiDriver) {
        ownedClosers.add(created.dispose);
      }
    }

    registerDriver(
      LlmProviderId.localOllama,
      () => OllamaDriver.local(
        baseUrl: localOllamaBaseUrl,
        envLoader: effectiveEnvLoader,
        redactor: effectiveRedactor,
        requestTimeout: requestTimeout,
      ),
    );
    registerDriver(
      LlmProviderId.ollamaCloud,
      () => OllamaDriver.cloud(
        baseUrl: ollamaCloudBaseUrl,
        envLoader: effectiveEnvLoader,
        redactor: effectiveRedactor,
        requestTimeout: requestTimeout,
      ),
    );
    registerDriver(
      LlmProviderId.openRouter,
      () => OpenRouterDriver(
        baseUrl: openRouterBaseUrl,
        envLoader: effectiveEnvLoader,
        redactor: effectiveRedactor,
        requestTimeout: requestTimeout,
      ),
    );
    registerDriver(
      LlmProviderId.openai,
      () => OpenAiDriver(
        baseUrl: openAiBaseUrl,
        envLoader: effectiveEnvLoader,
        redactor: effectiveRedactor,
        requestTimeout: requestTimeout,
      ),
    );
    registerDriver(
      LlmProviderId.gemini,
      () => GeminiDriver(
        baseUrl: geminiBaseUrl,
        envLoader: effectiveEnvLoader,
        redactor: effectiveRedactor,
        requestTimeout: requestTimeout,
      ),
    );
    registerDriver(
      LlmProviderId.nousPortal,
      () => NousPortalDriver(
        baseUrl: nousPortalBaseUrl,
        envLoader: effectiveEnvLoader,
        redactor: effectiveRedactor,
        requestTimeout: requestTimeout,
      ),
    );
    registerDriver(
      LlmProviderId.openaiCompat,
      () => LocalOpenAiCompatDriver(
        baseUrl: openAiCompatBaseUrl,
        envLoader: effectiveEnvLoader,
        redactor: effectiveRedactor,
        requestTimeout: requestTimeout,
      ),
    );

    return LlmRouter(
      drivers: drivers,
      executionQueue: providerQueue,
    );
  }

  ContextWindowSource _createWindowSource({
    required LlmEnvLoader effectiveEnvLoader,
    required SecretRedactor effectiveRedactor,
    required List<FutureOr<void> Function()> ownedClosers,
  }) {
    final resolver = ContextWindowResolver(
      config: const ContextWindowConfig(),
      localOllamaBaseUrl: localOllamaBaseUrl,
      ollamaCloudBaseUrl: ollamaCloudBaseUrl,
      openRouterBaseUrl: openRouterBaseUrl,
      openAiBaseUrl: openAiBaseUrl,
      geminiBaseUrl: geminiBaseUrl,
      nousPortalBaseUrl: nousPortalBaseUrl,
      openAiCompatBaseUrl: openAiCompatBaseUrl,
      envLoader: effectiveEnvLoader,
      redactor: effectiveRedactor,
    );
    ownedClosers.add(resolver.close);
    return resolver;
  }

  List<SkillManifest> _loadLearnedSkillManifests({
    required String agentHomeDir,
    required String personaId,
    required List<String> skillNames,
  }) {
    if (skillNames.isEmpty) {
      return const <SkillManifest>[];
    }
    final roots = ExecutionRoots(
      targetWorkspaceDir: agentHomeDir,
      agentHomeDir: agentHomeDir,
      personaId: personaId,
      personaDir: personaId == 'default'
          ? agentHomeDir
          : p.normalize(p.join(agentHomeDir, 'profiles', personaId)),
      isTargetDerivedFromAgentHome: true,
    );
    final registry = SkillDirectoryLoader().loadForExecutionRoots(
      executionRoots: roots,
      captureSnapshot: true,
    );
    final out = <SkillManifest>[];
    for (final name in skillNames) {
      final manifest = registry.lookup(name);
      if (manifest != null) {
        out.add(manifest);
      }
    }
    return out;
  }

  Future<SyscallResult<String>> _resolveMainlineBaseRevLocked(
    String agentHomeDir,
  ) async {
    // Always branch `ws-retro-*` from the immutable mainline committed head
    // (`@- & ~root()`) when present so concurrent snapshots/commits on `default@`
    // (board card updates, SharedSkillPromoter, or human edits) never create a
    // divergent change ID or make `ws-retro-*` stale.
    final parentInfo = await _readCommitInfoLocked(
      workingDirectory: agentHomeDir,
      rev: '@- & ~root()',
      ignoreWorkingCopy: true,
    );
    if (parentInfo.ok) {
      return SyscallResult<String>.success(
        parentInfo.value!['commit_id'] as String,
      );
    }
    final atInfo = await _readCommitInfoLocked(
      workingDirectory: agentHomeDir,
      rev: '@',
      ignoreWorkingCopy: false,
    );
    if (!atInfo.ok) {
      return SyscallResult<String>.failure(atInfo.error!);
    }
    return SyscallResult<String>.success(
      atInfo.value!['change_id'] as String,
    );
  }

  Future<SyscallResult<Map<String, dynamic>>> _readCommitInfoLocked({
    required String workingDirectory,
    required String rev,
    required bool ignoreWorkingCopy,
  }) async {
    final res = await _runJj(
      <String>[
        '--no-pager',
        'log',
        '--no-graph',
        '-r',
        rev,
        if (ignoreWorkingCopy) '--ignore-working-copy',
        '-T',
        JjDriver.commitJsonTemplate,
      ],
      workingDirectory: workingDirectory,
    );
    if (!res.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(res.error!);
    }
    final lines = const LineSplitter()
        .convert(res.value!)
        .where((l) => l.trim().isNotEmpty)
        .toList(growable: false);
    if (lines.isEmpty) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'JJ_REV_NOT_FOUND',
          message: 'Revision "$rev" not found in "$workingDirectory".',
          recoverable: false,
        ),
      );
    }
    try {
      final decoded = jsonDecode(lines.first);
      if (decoded is Map<String, dynamic>) {
        return SyscallResult<Map<String, dynamic>>.success(decoded);
      }
    } on FormatException catch (e) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'JJ_JSON_PARSE_FAILED',
          message: 'Failed to parse jj log output: ${e.message}',
          recoverable: false,
        ),
      );
    }
    return const SyscallResult<Map<String, dynamic>>.failure(
      SyscallError(
        code: SyscallErrorCode.eio,
        reason: 'JJ_JSON_PARSE_FAILED',
        message: 'Unexpected non-object JSON from jj log.',
        recoverable: false,
      ),
    );
  }

  Future<SyscallResult<_ConflictInspection>> _inspectConflictsLocked({
    required String workingDirectory,
    required String rev,
  }) async {
    final res = await _runJj(
      <String>[
        '--no-pager',
        'log',
        '--no-graph',
        '--ignore-working-copy',
        '-r',
        rev,
        '-T',
        JjWorkspaceOps.conflictsJsonTemplate,
      ],
      workingDirectory: workingDirectory,
    );
    if (!res.ok) {
      return SyscallResult<_ConflictInspection>.failure(res.error!);
    }
    final lines = const LineSplitter()
        .convert(res.value!)
        .where((l) => l.trim().isNotEmpty)
        .toList(growable: false);
    if (lines.isEmpty) {
      return SyscallResult<_ConflictInspection>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'JJ_REV_NOT_FOUND',
          message: 'Revision "$rev" not found during conflict inspection.',
          recoverable: false,
        ),
      );
    }
    final decoded = jsonDecode(lines.first) as Map<String, dynamic>;
    final rawFiles = (decoded['files'] as List?) ?? const <dynamic>[];
    final files = rawFiles
        .whereType<String>()
        .map((s) => s.replaceAll(r'\', '/').trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
    return SyscallResult<_ConflictInspection>.success(
      _ConflictInspection(
        changeId: (decoded['change_id'] as String?) ?? rev,
        commitId: (decoded['commit_id'] as String?) ?? '',
        hasConflicts: decoded['conflict'] == true,
        files: files,
      ),
    );
  }

  Future<SyscallResult<String>> _runJj(
    List<String> args, {
    required String workingDirectory,
  }) async {
    try {
      final result = await Process.run(
        jjExecutable,
        args,
        workingDirectory: workingDirectory,
        runInShell: false,
        environment: JjDriver.buildNonInteractiveEnvironment(),
      );
      if (result.exitCode != 0) {
        return SyscallResult<String>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'JJ_COMMAND_FAILED',
            message:
                'jj ${args.join(' ')} failed (exit ${result.exitCode}): ${result.stderr}',
            recoverable: false,
          ),
        );
      }
      return SyscallResult<String>.success(result.stdout as String);
    } on ProcessException catch (e) {
      return SyscallResult<String>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'JJ_EXEC_FAILED',
          message: 'Failed to launch $jjExecutable: ${e.message}',
          recoverable: false,
        ),
      );
    }
  }

  static Future<void> _deleteDirectoryWithRetry(Directory dir) async {
    for (var attempt = 0; attempt < 5; attempt++) {
      if (!dir.existsSync()) {
        return;
      }
      try {
        await dir.delete(recursive: true);
        return;
      } on FileSystemException {
        await Future<void>.delayed(Duration(milliseconds: 40 * (attempt + 1)));
      }
    }
  }
}

class _ConflictInspection {
  const _ConflictInspection({
    required this.changeId,
    required this.commitId,
    required this.hasConflicts,
    required this.files,
  });

  final String changeId;
  final String commitId;
  final bool hasConflicts;
  final List<String> files;
}
