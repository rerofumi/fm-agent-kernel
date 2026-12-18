import 'dart:async';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/runtime_test_support.dart';

void _initJjRepo(String dirPath) => initJjRepoAt(dirPath);

void _jjCommit(String dirPath, String message) =>
    jjDescribeAndNew(dirPath, message);

LlmDoneEvent _done({
  String content = '',
  List<LlmToolCallSpec> toolCalls = const <LlmToolCallSpec>[],
}) =>
    makeLlmDoneEvent(content: content, toolCalls: toolCalls);

LlmDriver _callbackLlmDriver(
  Future<List<LlmStreamEvent>> Function(
    LlmChatRequest request,
    CancellationToken? cancelToken,
  ) onChat,
) =>
    ScriptedFakeLlmDriver(onChat: onChat);

KernelBootstrapConfig _withDriver(
  KernelBootstrapConfig base,
  LlmDriver driver,
) {
  return KernelBootstrapConfig(
    workspaceHostRoot: base.workspaceHostRoot,
    agentHomeDir: base.agentHomeDir,
    personaId: base.personaId,
    executionRoots: base.executionRoots,
    sessionId: base.sessionId,
    sessionUuid: base.sessionUuid,
    startupModel: base.startupModel,
    repoLockRegistry: base.repoLockRegistry,
    providerExecutionQueue: base.providerExecutionQueue,
    clock: base.clock,
    contextReloadIdleThreshold: base.contextReloadIdleThreshold,
    hooks: base.hooks,
    llmDrivers: <LlmProviderId, LlmDriver>{
      LlmProviderId.localOllama: driver,
    },
  );
}

void main() {
  group(
    'ActorSessionManager, ProviderExecutionQueue Preemption & Daemon-Restart Resume ([D-815], [D-816], [D-817], REQ-11, REQ-12)',
    () {
      late Directory tempRoot;

      setUp(() {
        tempRoot = Directory.systemTemp.createTempSync('fm_wp5_actor_');
      });

      tearDown(() => safeDeleteDir(tempRoot));

      test(
        'distinct SessionKeys run concurrently, same session rejects concurrent prompt with ECONFLICT: PROMPT_ALREADY_ACTIVE, '
        'and Clock DI sweepIdleSessions evicts & transparently reloads exact sessionId/sessionUuid/history',
        () async {
          final botHome = p.join(tempRoot.path, 'bot_home_concurrent');
          _initJjRepo(botHome);
          File(p.join(botHome, 'SOUL.md')).writeAsStringSync('# Default Soul');
          Directory(p.join(botHome, 'profiles', 'reviewer'))
              .createSync(recursive: true);
          File(p.join(botHome, 'profiles', 'reviewer', 'SOUL.md'))
              .writeAsStringSync('# Reviewer');
          Directory(p.join(botHome, 'profiles', 'architect'))
              .createSync(recursive: true);
          File(p.join(botHome, 'profiles', 'architect', 'SOUL.md'))
              .writeAsStringSync('# Architect');
          _jjCommit(botHome, '[genesis:default] init');

          var now = DateTime.utc(2026, 11, 29, 10, 0, 0);
          final repoLocks = JjRepositoryLockRegistry();
          // Concurrency 2 so both sessions can overlap in flight.
          final providerQueue = ProviderExecutionQueue(
            configuredMaxConcurrency: const <String, int>{'local-ollama': 2},
          );
          final scheduler = BackgroundJobScheduler(
            repoLockRegistry: repoLocks,
            providerQueue: providerQueue,
            clock: () => now,
          );
          final manager = ActorSessionManager(
            providerQueue: providerQueue,
            repoLockRegistry: repoLocks,
            jobScheduler: scheduler,
            clock: () => now,
            sessionIdleEvictThreshold: const Duration(minutes: 30),
          );

          final s1Started = Completer<void>();
          final s2Started = Completer<void>();
          final releaseBoth = Completer<void>();
          var activeInDriver = 0;
          var maxObservedConcurrent = 0;

          final concurrentDriver = _callbackLlmDriver((req, cancel) async {
            activeInDriver += 1;
            if (activeInDriver > maxObservedConcurrent) {
              maxObservedConcurrent = activeInDriver;
            }
            if (!s1Started.isCompleted) {
              s1Started.complete();
            } else if (!s2Started.isCompleted) {
              s2Started.complete();
            }
            await releaseBoth.future;
            activeInDriver -= 1;
            return <LlmStreamEvent>[_done(content: 'Concurrent reply')];
          });

          final open1 = await manager.openOrRestoreSession(
            cwd: botHome,
            agentHomeDir: botHome,
            personaId: 'reviewer',
            contextId: 'card:01',
            customizeConfig: (c) => _withDriver(c, concurrentDriver),
          );
          final open2 = await manager.openOrRestoreSession(
            cwd: botHome,
            agentHomeDir: botHome,
            personaId: 'architect',
            contextId: 'chat:main',
            customizeConfig: (c) => _withDriver(c, concurrentDriver),
          );
          expect(open1.ok, isTrue);
          expect(open2.ok, isTrue);

          final s1 = open1.value!.session;
          final s2 = open2.value!.session;

          // Launch prompts on both distinct SessionKeys concurrently.
          final p1Future = manager.runPrompt(
            sessionId: s1.sessionId,
            userInput: 'Review card 01',
          );
          final p2Future = manager.runPrompt(
            sessionId: s2.sessionId,
            userInput: 'Design arch',
          );

          await Future.wait<void>(<Future<void>>[
            s1Started.future.timeout(const Duration(seconds: 5)),
            s2Started.future.timeout(const Duration(seconds: 5)),
          ]);
          expect(maxObservedConcurrent, 2);

          // Same session concurrent prompt MUST fail immediately with ECONFLICT: PROMPT_ALREADY_ACTIVE!
          final conflictRes = await manager.runPrompt(
            sessionId: s1.sessionId,
            userInput: 'Double prompt on same session',
          );
          expect(conflictRes.ok, isFalse);
          expect(conflictRes.error!.code, SyscallErrorCode.econflict);
          expect(conflictRes.error!.reason, 'PROMPT_ALREADY_ACTIVE');

          releaseBoth.complete();
          final res1 = await p1Future;
          final res2 = await p2Future;
          expect(res1.ok, isTrue);
          expect(res2.ok, isTrue);

          // Advance Clock DI by 31 minutes and sweep idle sessions!
          now = now.add(const Duration(minutes: 31));
          final evicted = await manager.sweepIdleSessions();
          expect(evicted, containsAll(<String>[s1.sessionId, s2.sessionId]));
          expect(manager.activeSessionCount, 0);

          // Transparently reload via openOrRestoreSession(contextId: 'card:01')!
          final reloaded = await manager.openOrRestoreSession(
            cwd: botHome,
            agentHomeDir: botHome,
            personaId: 'reviewer',
            contextId: 'card:01',
            customizeConfig: (c) => _withDriver(
              c,
              _callbackLlmDriver(
                (_, _) async => <LlmStreamEvent>[_done(content: 'After reload')],
              ),
            ),
          );
          expect(reloaded.ok, isTrue);
          expect(reloaded.value!.restored, isTrue);
          expect(reloaded.value!.session.sessionId, s1.sessionId);
          expect(reloaded.value!.session.sessionUuid, s1.sessionUuid);
          expect(
            reloaded.value!.session.bootstrap.pcb.memory.historySegment.turns
                .any((t) => t is CanonicalUserTurn && t.text == 'Review card 01'),
            isTrue,
          );

          await manager.dispose();
          await scheduler.dispose();
        },
      );

      test(
        'shared ProviderExecutionQueue (maxConcurrent == 1) preempts multi-step normal task at 1-step boundary '
        'so high priority interactive prompt completes before normal task Step 2 (TA-01, TA-02)',
        () async {
          final botHome = p.join(tempRoot.path, 'bot_home_preempt');
          _initJjRepo(botHome);
          File(p.join(botHome, 'SOUL.md')).writeAsStringSync('# Soul');
          File(p.join(botHome, 'hello.txt')).writeAsStringSync('hello world');
          _jjCommit(botHome, '[genesis:default] init');

          final repoLocks = JjRepositoryLockRegistry();
          final providerQueue = ProviderExecutionQueue(
            configuredMaxConcurrency: const <String, int>{'local-ollama': 1},
          );
          final scheduler = BackgroundJobScheduler(
            repoLockRegistry: repoLocks,
            providerQueue: providerQueue,
          );
          final manager = ActorSessionManager(
            providerQueue: providerQueue,
            repoLockRegistry: repoLocks,
            jobScheduler: scheduler,
            sessionPolicyResolver: (sessionKey, roots) =>
                sessionKey.contextId.startsWith('task:')
                    ? const SessionLifecyclePolicy(
                        executionCategory:
                            SessionExecutionCategory.autonomousTask,
                        defaultPriority: ExecutionPriority.normal,
                      )
                    : SessionLifecyclePolicy.interactiveDefault,
          );

          final executionOrder = <String>[];
          final bgStep1Entered = Completer<void>();
          final releaseBgStep1 = Completer<void>();
          var bgStepCount = 0;

          final bgDriver = _callbackLlmDriver((req, cancel) async {
            bgStepCount += 1;
            if (bgStepCount == 1) {
              executionOrder.add('bg_step_1_start');
              bgStep1Entered.complete();
              await releaseBgStep1.future;
              executionOrder.add('bg_step_1_end');
              final tc = LlmToolCallSpec(
                id: 'read_1',
                name: 'sys_read_lines',
                arguments: const <String, dynamic>{
                  'path': '/workspace/hello.txt',
                  'startLine': 1,
                  'endLine': 5,
                },
              );
              return <LlmStreamEvent>[
                LlmToolCallEvent(tc),
                _done(toolCalls: <LlmToolCallSpec>[tc]),
              ];
            }
            executionOrder.add('bg_step_2');
            return <LlmStreamEvent>[_done(content: 'BG done')];
          });

          final fgDriver = _callbackLlmDriver((req, cancel) async {
            executionOrder.add('fg_high_step');
            return <LlmStreamEvent>[_done(content: 'FG high reply')];
          });

          // task:bg -> ExecutionPriority.normal; chat:fg -> ExecutionPriority.high
          final bgOpen = await manager.openOrRestoreSession(
            cwd: botHome,
            agentHomeDir: botHome,
            contextId: 'task:bg',
            customizeConfig: (c) => _withDriver(c, bgDriver),
          );
          final fgOpen = await manager.openOrRestoreSession(
            cwd: botHome,
            agentHomeDir: botHome,
            contextId: 'chat:fg',
            customizeConfig: (c) => _withDriver(c, fgDriver),
          );

          final bgFuture = manager.runPrompt(
            sessionId: bgOpen.value!.session.sessionId,
            userInput: 'Run 2-step background task',
          );
          await bgStep1Entered.future.timeout(const Duration(seconds: 5));

          // While bg Step 1 holds the single local-ollama slot, submit high-priority fg prompt!
          final fgFuture = manager.runPrompt(
            sessionId: fgOpen.value!.session.sessionId,
            userInput: 'Interactive user question',
          );

          // Wait briefly so fg is queued in queuedHigh.
          await Future<void>.delayed(const Duration(milliseconds: 25));
          final statusDuringWait = providerQueue.snapshotStatus()['local-ollama']!;
          expect(statusDuringWait.maxConcurrent, 1);
          expect(statusDuringWait.inFlightCount, 1);
          expect(statusDuringWait.queuedHigh, 1);

          // Release bg Step 1 -> slot frees at 1-step boundary -> fg high preempts BEFORE bg Step 2!
          releaseBgStep1.complete();

          final fgRes = await fgFuture;
          final bgRes = await bgFuture;
          expect(fgRes.ok, isTrue);
          expect(bgRes.ok, isTrue);
          expect(fgRes.value!.effectivePriority, ExecutionPriority.high);
          expect(bgRes.value!.effectivePriority, ExecutionPriority.normal);

          expect(
            executionOrder,
            equals(<String>[
              'bg_step_1_start',
              'bg_step_1_end',
              'fg_high_step',
              'bg_step_2',
            ]),
          );
          expect(
            providerQueue.snapshotStatus()['local-ollama']!.maxObservedInFlight,
            1,
          );

          await manager.dispose();
          await scheduler.dispose();
        },
      );

      test(
        'lossless daemon-restart Suspend / Resume restores sessionId, sessionUuid, all 7 monotonic counters, '
        'PageTable, QuotaConsumption, and TxState.active workingChangeId without extra jj new (REQ-12, TA-04)',
        () async {
          final botHome = p.join(tempRoot.path, 'bot_home_resume');
          final projectRepo = p.join(tempRoot.path, 'project_repo');
          _initJjRepo(botHome);
          File(p.join(botHome, 'SOUL.md')).writeAsStringSync('# Soul');
          _jjCommit(botHome, '[genesis:default] init');

          _initJjRepo(projectRepo);
          File(p.join(projectRepo, 'app.txt')).writeAsStringSync('v1\n');
          _jjCommit(projectRepo, 'initial app');

          final repoLocks1 = JjRepositoryLockRegistry();
          final queue1 = ProviderExecutionQueue();
          final sched1 = BackgroundJobScheduler(
            repoLockRegistry: repoLocks1,
            providerQueue: queue1,
          );
          final manager1 = ActorSessionManager(
            providerQueue: queue1,
            repoLockRegistry: repoLocks1,
            jobScheduler: sched1,
          );

          // Turn 1 (Daemon Instance #1):
          //   Step 1: sys_write_file('/workspace/feature.txt', 'part1') -> opens TxState.active!
          //   Step 2: sys_request_input('Choose token TTL?') -> suspends cleanly!
          var step1 = 0;
          final driver1 = _callbackLlmDriver((req, cancel) async {
            step1 += 1;
            if (step1 == 1) {
              final writeCall = LlmToolCallSpec(
                id: 'w_1',
                name: 'sys_write_file',
                arguments: const <String, dynamic>{
                  'path': '/workspace/feature.txt',
                  'content': 'part1\n',
                },
              );
              return <LlmStreamEvent>[
                LlmToolCallEvent(writeCall),
                _done(toolCalls: <LlmToolCallSpec>[writeCall]),
              ];
            }
            final askCall = LlmToolCallSpec(
              id: 'ask_1',
              name: 'sys_request_input',
              arguments: const <String, dynamic>{
                'question': 'Choose token TTL?',
                'options': <String>['15m', '60m'],
                'contextSummary': 'Wrote part1, waiting for TTL choice.',
              },
            );
            return <LlmStreamEvent>[
              LlmToolCallEvent(askCall),
              _done(toolCalls: <LlmToolCallSpec>[askCall]),
            ];
          });

          final openRes = await manager1.openOrRestoreSession(
            cwd: projectRepo,
            agentHomeDir: botHome,
            contextId: 'card:jwt',
            customizeConfig: (c) => _withDriver(c, driver1),
          );
          expect(openRes.ok, isTrue);
          final s1 = openRes.value!.session;

          final turn1Res = await manager1.runPrompt(
            sessionId: s1.sessionId,
            userInput: 'Implement JWT feature',
          );
          expect(turn1Res.ok, isTrue);
          expect(turn1Res.value!.turnResult.stopReason, StopReason.needsInput);
          expect(s1.isSuspended, isTrue);
          expect(s1.bootstrap.pcb.jjContext.state, TxState.active);

          // Record pre-restart invariants!
          final origSessionId = s1.sessionId;
          final origSessionUuid = s1.sessionUuid;
          final origWorkingChangeId = s1.bootstrap.pcb.jjContext.workingChangeId;
          final origBaseOpId = s1.bootstrap.pcb.jjContext.baseOpId;
          final origTurnCounter = s1.bootstrap.leadAgent.turnCounter;
          final origCallSeq = s1.bootstrap.leadAgent.canonicalCallSeq;
          final origGateSeq = s1.bootstrap.syscallGate.seqCounter;
          final origMemTurn = s1.bootstrap.pcb.memory.currentTurnNumber;
          final origNextHistSeq = s1.bootstrap.pcb.memory.pageTable.nextHistorySeq;
          expect(origWorkingChangeId, isNotNull);
          expect(origGateSeq, greaterThan(0));

          // Simulate Daemon #1 shutdown!
          await manager1.dispose();
          await sched1.dispose();

          // Start Daemon Instance #2 (completely fresh in-memory state!).
          final repoLocks2 = JjRepositoryLockRegistry();
          final queue2 = ProviderExecutionQueue();
          final sched2 = BackgroundJobScheduler(
            repoLockRegistry: repoLocks2,
            providerQueue: queue2,
          );
          final manager2 = ActorSessionManager(
            providerQueue: queue2,
            repoLockRegistry: repoLocks2,
            jobScheduler: sched2,
          );
          expect(manager2.activeSessionCount, 0);

          String? observedResumePrompt;
          var step2 = 0;
          final driver2 = _callbackLlmDriver((req, cancel) async {
            step2 += 1;
            if (step2 == 1) {
              observedResumePrompt = req.prompt.messages.last.content;
              final write2 = LlmToolCallSpec(
                id: 'w_2',
                name: 'sys_write_file',
                arguments: const <String, dynamic>{
                  'path': '/workspace/feature2.txt',
                  'content': 'ttl=60m\n',
                },
              );
              return <LlmStreamEvent>[
                LlmToolCallEvent(write2),
                _done(toolCalls: <LlmToolCallSpec>[write2]),
              ];
            }
            return <LlmStreamEvent>[_done(content: 'Completed with 60m TTL!')];
          });

          final resumeRes = await manager2.resumeSession(
            cwd: projectRepo,
            agentHomeDir: botHome,
            sessionId: origSessionId,
            answerText: 'Use 60m please.',
            selectedOption: '60m',
            customizeConfig: (c) => _withDriver(c, driver2),
          );
          expect(resumeRes.ok, isTrue);

          final resumedSession = resumeRes.value!.session;
          expect(resumedSession.sessionId, origSessionId);
          expect(resumedSession.sessionUuid, origSessionUuid);
          expect(resumedSession.isSuspended, isFalse);
          expect(
            resumeRes.value!.turnResult.finalText,
            'Completed with 60m TTL!',
          );
          expect(observedResumePrompt, contains('[Resume Answer to '));
          expect(observedResumePrompt, contains('Selected option: 60m'));
          expect(observedResumePrompt, contains('Use 60m please.'));

          // Verify TxState.active and EXACT SAME workingChangeId & baseOpId preserved (zero extra jj new)!
          expect(resumedSession.bootstrap.pcb.jjContext.state, TxState.active);
          expect(
            resumedSession.bootstrap.pcb.jjContext.workingChangeId,
            origWorkingChangeId,
          );
          expect(
            resumedSession.bootstrap.pcb.jjContext.baseOpId,
            origBaseOpId,
          );

          // Verify monotonic counters strictly increased from pre-restart values (never reset to 0/1)!
          expect(
            resumedSession.bootstrap.leadAgent.turnCounter,
            greaterThan(origTurnCounter),
          );
          expect(
            resumedSession.bootstrap.leadAgent.canonicalCallSeq,
            greaterThan(origCallSeq),
          );
          expect(
            resumedSession.bootstrap.syscallGate.seqCounter,
            greaterThan(origGateSeq),
          );
          expect(
            resumedSession.bootstrap.pcb.memory.currentTurnNumber,
            greaterThan(origMemTurn),
          );
          expect(
            resumedSession.bootstrap.pcb.memory.pageTable.nextHistorySeq,
            greaterThan(origNextHistSeq),
          );

          // Verify Resume error guard: calling resume again on non-suspended session returns ECONFLICT: SESSION_NOT_SUSPENDED!
          final notSuspendedRes = await manager2.resumeSession(
            cwd: projectRepo,
            agentHomeDir: botHome,
            sessionId: origSessionId,
            answerText: 'Again',
          );
          expect(notSuspendedRes.ok, isFalse);
          expect(notSuspendedRes.error!.code, SyscallErrorCode.econflict);
          expect(notSuspendedRes.error!.reason, 'SESSION_NOT_SUSPENDED');

          await manager2.dispose();
          await sched2.dispose();
        },
      );

      test(
        'resumeSession Fail-Closed error guards: EMPTY_RESUME_ANSWER, SESSION_SNAPSHOT_NOT_FOUND, '
        'CORRUPTED_SESSION_SNAPSHOT, WORKSPACE_MISSING_ON_RESUME',
        () async {
          final botHome = p.join(tempRoot.path, 'bot_home_errors');
          final projectRepo = p.join(tempRoot.path, 'project_errors');
          _initJjRepo(botHome);
          File(p.join(botHome, 'SOUL.md')).writeAsStringSync('# Soul');
          _jjCommit(botHome, '[genesis:default] init');
          _initJjRepo(projectRepo);

          final repoLocks = JjRepositoryLockRegistry();
          final queue = ProviderExecutionQueue();
          final sched = BackgroundJobScheduler(
            repoLockRegistry: repoLocks,
            providerQueue: queue,
          );
          final manager = ActorSessionManager(
            providerQueue: queue,
            repoLockRegistry: repoLocks,
            jobScheduler: sched,
          );

          // 1. EMPTY_RESUME_ANSWER
          final emptyAns = await manager.resumeSession(
            cwd: projectRepo,
            agentHomeDir: botHome,
            sessionId: 'sess_x',
            answerText: '   ',
          );
          expect(emptyAns.ok, isFalse);
          expect(emptyAns.error!.reason, 'EMPTY_RESUME_ANSWER');

          // 2. SESSION_SNAPSHOT_NOT_FOUND
          final missing = await manager.resumeSession(
            cwd: projectRepo,
            agentHomeDir: botHome,
            sessionId: 'sess_does_not_exist',
            answerText: 'yes',
          );
          expect(missing.ok, isFalse);
          expect(missing.error!.reason, 'SESSION_SNAPSHOT_NOT_FOUND');

          // 3. CORRUPTED_SESSION_SNAPSHOT
          final corruptKey = SessionKey(personaId: 'default', contextId: 'bad');
          final store = SessionSnapshotStore(stateRootDir: botHome);
          Directory(store.sessionsDirPath).createSync(recursive: true);
          File(store.snapshotFilePathForKey(corruptKey))
              .writeAsStringSync('{not valid json!!!\n');
          final corruptRes = await manager.resumeSession(
            cwd: projectRepo,
            agentHomeDir: botHome,
            personaId: 'default',
            contextId: 'bad',
            answerText: 'yes',
          );
          expect(corruptRes.ok, isFalse);
          expect(corruptRes.error!.code, SyscallErrorCode.eio);
          expect(corruptRes.error!.reason, 'CORRUPTED_SESSION_SNAPSHOT');

          // 4. WORKSPACE_MISSING_ON_RESUME
          final missingWsPath = p.join(tempRoot.path, 'deleted_workspace');
          final missingWsKey =
              SessionKey(personaId: 'default', contextId: 'gone_ws');
          await store.save(
            SessionSnapshot(
              header: SessionSnapshotHeader(
                savedAtUtc: '2026-11-29T00:00:00Z',
                sessionId: 'sess_gone_ws',
                sessionUuid: 'uuid-gone-ws',
                sessionKey: missingWsKey,
                modeId: 'code',
                executionRoots: ExecutionRoots(
                  targetWorkspaceDir: missingWsPath,
                  agentHomeDir: botHome,
                  personaId: 'default',
                  isTargetDerivedFromAgentHome: false,
                ),
                workspaceBinding: SessionWorkspaceBinding(
                  jjWorkspaceName: 'default',
                  jjWorkspaceRoot: missingWsPath,
                ),
                jjTxContext: JjTxContext(),
                counters: const SessionSnapshotCounters(
                  leadTurnCounter: 1,
                  canonicalCallSeq: 1,
                  memoryCurrentTurnNumber: 1,
                  pageNextHistorySeq: 1,
                  pageNextSwapSeq: 1,
                  swappedDirtyPagesTotal: 0,
                  syscallGateSeqCounter: 1,
                ),
                modelState: const SessionModelState(),
                quotaUsage: QuotaConsumption(),
                suspendState: const SessionSuspendState(
                  suspended: true,
                  stopReasonDetail: StopReason.needsInput,
                ),
              ),
              turns: const <CanonicalTurn>[],
              pages: const <ContextPage>[],
            ),
          );

          final goneWsRes = await manager.resumeSession(
            cwd: projectRepo,
            agentHomeDir: botHome,
            sessionId: 'sess_gone_ws',
            answerText: 'continue',
          );
          expect(goneWsRes.ok, isFalse);
          expect(goneWsRes.error!.code, SyscallErrorCode.enoent);
          expect(goneWsRes.error!.reason, 'WORKSPACE_MISSING_ON_RESUME');

          await manager.dispose();
          await sched.dispose();
        },
      );

      test(
        'restoring a snapshot does not resurrect stale cliExplicitModel over profile.yaml preferredModel or propagate it to sys_ask_persona',
        () async {
          final botHome = p.join(tempRoot.path, 'bot_home_model_precedence');
          _initJjRepo(botHome);
          File(p.join(botHome, 'SOUL.md')).writeAsStringSync('# Default Soul');
          Directory(p.join(botHome, 'profiles', 'kurumi'))
              .createSync(recursive: true);
          File(p.join(botHome, 'profiles', 'kurumi', 'SOUL.md'))
              .writeAsStringSync('# Kurumi');
          File(p.join(botHome, 'profiles', 'kurumi', 'profile.yaml'))
              .writeAsStringSync('preferredModel: local-ollama/profile-pref\n');
          Directory(p.join(botHome, 'profiles', 'plain'))
              .createSync(recursive: true);
          File(p.join(botHome, 'profiles', 'plain', 'SOUL.md'))
              .writeAsStringSync('# Plain');
          _jjCommit(botHome, '[genesis:default] init');

          // --- Instance 1: started with explicit CLI `--model` ---
          final repoLocks1 = JjRepositoryLockRegistry();
          final queue1 = ProviderExecutionQueue();
          final sched1 = BackgroundJobScheduler(
            repoLockRegistry: repoLocks1,
            providerQueue: queue1,
          );
          final manager1 = ActorSessionManager(
            providerQueue: queue1,
            repoLockRegistry: repoLocks1,
            jobScheduler: sched1,
          );

          final driver1 = _callbackLlmDriver(
            (req, _) async => <LlmStreamEvent>[_done(content: 'ok-1')],
          );

          final openDefault1 = await manager1.openOrRestoreSession(
            cwd: botHome,
            agentHomeDir: botHome,
            personaId: 'default',
            contextId: 'chat:main',
            customizeConfig: (c) => _withDriver(c, driver1).copyWith(
              startupModel: 'local-ollama/old-cli',
            ),
          );
          expect(openDefault1.ok, isTrue);
          // Explicitly select a session model on default (Priority 2) to verify it IS preserved.
          expect(
            openDefault1.value!.session.bootstrap.modelResolver
                .setSessionModel('local-ollama/session-picked')
                .ok,
            isTrue,
          );
          final turnDefault1 = await manager1.runPrompt(
            sessionId: openDefault1.value!.session.sessionId,
            userInput: 'hi default',
          );
          expect(turnDefault1.ok, isTrue);

          // Under [D-1501], kurumi's profile.yaml preferredModel (Layer 3) beats `--model` (Layer 5).
          final openKurumi1 = await manager1.openOrRestoreSession(
            cwd: botHome,
            agentHomeDir: botHome,
            personaId: 'kurumi',
            contextId: 'chat:main',
            customizeConfig: (c) => _withDriver(c, driver1).copyWith(
              startupModel: 'local-ollama/old-cli',
            ),
          );
          expect(openKurumi1.ok, isTrue);
          final turnKurumi1 = await manager1.runPrompt(
            sessionId: openKurumi1.value!.session.sessionId,
            userInput: 'hi kurumi',
          );
          expect(turnKurumi1.ok, isTrue);
          expect(
            turnKurumi1.value!.turnResult.model?.canonicalId,
            'local-ollama/profile-pref',
          );

          // A persona without profile.yaml uses `--model` (Layer 5) in Instance 1...
          final openPlain1 = await manager1.openOrRestoreSession(
            cwd: botHome,
            agentHomeDir: botHome,
            personaId: 'plain',
            contextId: 'chat:main',
            customizeConfig: (c) => _withDriver(c, driver1).copyWith(
              startupModel: 'local-ollama/old-cli',
            ),
          );
          expect(openPlain1.ok, isTrue);
          final turnPlain1 = await manager1.runPrompt(
            sessionId: openPlain1.value!.session.sessionId,
            userInput: 'hi plain',
          );
          expect(turnPlain1.ok, isTrue);
          expect(
            turnPlain1.value!.turnResult.model?.canonicalId,
            'local-ollama/old-cli',
          );

          await manager1.dispose();
          await sched1.dispose();

          // --- Instance 2: restarted WITHOUT `--model`, WITH `--default-model` ---
          final repoLocks2 = JjRepositoryLockRegistry();
          final queue2 = ProviderExecutionQueue();
          final sched2 = BackgroundJobScheduler(
            repoLockRegistry: repoLocks2,
            providerQueue: queue2,
          );
          final manager2 = ActorSessionManager(
            providerQueue: queue2,
            repoLockRegistry: repoLocks2,
            jobScheduler: sched2,
          );

          final observedModels = <String>[];
          var askStep = 0;
          final driver2 = _callbackLlmDriver((req, _) async {
            observedModels.add(req.model.canonicalId);
            if (req.prompt.messages.any((m) => m.content == 'ask kurumi')) {
              askStep += 1;
              if (askStep == 1) {
                final askCall = LlmToolCallSpec(
                  id: 'ask_1',
                  name: 'sys_ask_persona',
                  arguments: const <String, dynamic>{
                    'personaId': 'kurumi',
                    'question': 'say hello',
                  },
                );
                return <LlmStreamEvent>[
                  LlmToolCallEvent(askCall),
                  _done(toolCalls: <LlmToolCallSpec>[askCall]),
                ];
              }
              return <LlmStreamEvent>[_done(content: 'asked kurumi')];
            }
            return <LlmStreamEvent>[_done(content: 'hello from kurumi')];
          });

          // 1) Restored kurumi session drops stale cliExplicitModel and keeps profile.yaml (Layer 3).
          final openKurumi2 = await manager2.openOrRestoreSession(
            cwd: botHome,
            agentHomeDir: botHome,
            personaId: 'kurumi',
            contextId: 'chat:main',
            customizeConfig: (c) => _withDriver(c, driver2).copyWith(
              startupFallbackModel: 'local-ollama/default-fallback',
            ),
          );
          expect(openKurumi2.ok, isTrue);
          expect(openKurumi2.value!.restored, isTrue);
          expect(
            openKurumi2.value!.session.bootstrap.modelResolver.cliExplicitModel,
            isNull,
          );
          expect(
            openKurumi2.value!.session.bootstrap.modelResolver
                .effectiveModelString(),
            'local-ollama/profile-pref',
          );

          // 1b) Restored plain session (no profile.yaml) must drop stale old-cli and resolve to default-fallback (Layer 6).
          final openPlain2 = await manager2.openOrRestoreSession(
            cwd: botHome,
            agentHomeDir: botHome,
            personaId: 'plain',
            contextId: 'chat:main',
            customizeConfig: (c) => _withDriver(c, driver2).copyWith(
              startupFallbackModel: 'local-ollama/default-fallback',
            ),
          );
          expect(openPlain2.ok, isTrue);
          expect(openPlain2.value!.restored, isTrue);
          expect(
            openPlain2.value!.session.bootstrap.modelResolver.cliExplicitModel,
            isNull,
          );
          expect(
            openPlain2.value!.session.bootstrap.modelResolver
                .effectiveModelString(),
            'local-ollama/default-fallback',
          );

          // 2) Restored default session keeps its sessionSelectedModel (Priority 2),
          //    has cliExplicitModel == null, and consults kurumi using kurumi's profile.yaml (Priority 4).
          final openDefault2 = await manager2.openOrRestoreSession(
            cwd: botHome,
            agentHomeDir: botHome,
            personaId: 'default',
            contextId: 'chat:main',
            customizeConfig: (c) => _withDriver(c, driver2).copyWith(
              startupFallbackModel: 'local-ollama/default-fallback',
            ),
          );
          expect(openDefault2.ok, isTrue);
          expect(openDefault2.value!.restored, isTrue);
          expect(
            openDefault2.value!.session.bootstrap.modelResolver.cliExplicitModel,
            isNull,
          );
          expect(
            openDefault2.value!.session.bootstrap.modelResolver
                .sessionSelectedModel,
            'local-ollama/session-picked',
          );

          final turnDefault2 = await manager2.runPrompt(
            sessionId: openDefault2.value!.session.sessionId,
            userInput: 'ask kurumi',
          );
          expect(turnDefault2.ok, isTrue);
          // Call 1: default (session-picked), Call 2: consult kurumi (profile-pref), Call 3: default (session-picked)
          expect(
            observedModels,
            equals(<String>[
              'local-ollama/session-picked',
              'local-ollama/profile-pref',
              'local-ollama/session-picked',
            ]),
          );

          await manager2.dispose();
          await sched2.dispose();
        },
      );
    },
  );
}
