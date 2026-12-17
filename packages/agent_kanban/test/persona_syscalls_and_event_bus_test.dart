import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart' hide BoardActorType, BoardCardState, PendingInputPrompt;
import 'package:agent_kanban/agent_kanban.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart' hide BoardActorType, BoardCardState, BoardCoordinator, PendingInputPrompt, StackedTaskManager, sysBoardTransitionName, sysDispatchCardName;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/runtime_test_support.dart';

void _runJjSync(String dirPath, List<String> args) {
  final res = Process.runSync(
    'jj',
    <String>['--no-pager', ...args],
    workingDirectory: dirPath,
    runInShell: false,
    environment: JjDriver.buildNonInteractiveEnvironment(),
  );
  if (res.exitCode != 0) {
    throw StateError(
      'jj ${args.join(' ')} failed in $dirPath (${res.exitCode}): ${res.stderr}',
    );
  }
}

void _initJjRepo(String dirPath, {String initialFile = 'main.txt'}) {
  Directory(dirPath).createSync(recursive: true);
  _runJjSync(dirPath, const <String>['git', 'init', '--colocate', '.']);
  _runJjSync(
    dirPath,
    const <String>['config', 'set', '--repo', 'user.name', 'WP4 Tester'],
  );
  _runJjSync(
    dirPath,
    const <String>['config', 'set', '--repo', 'user.email', 'wp4@example.com'],
  );
  File(p.join(dirPath, initialFile)).writeAsStringSync('line 1\nline 2\n');
  _runJjSync(dirPath, const <String>['commit', '-m', 'initial commit']);
}

void _initBotHome(String botHomePath) {
  Directory(botHomePath).createSync(recursive: true);
  _runJjSync(botHomePath, const <String>['git', 'init', '--colocate', '.']);
  _runJjSync(
    botHomePath,
    const <String>['config', 'set', '--repo', 'user.name', 'WP4 Bot'],
  );
  _runJjSync(
    botHomePath,
    const <String>['config', 'set', '--repo', 'user.email', 'bot@example.com'],
  );
  File(p.join(botHomePath, 'WORKSPACE.md')).writeAsStringSync('# Workspace\n');
  File(p.join(botHomePath, 'SOUL.md')).writeAsStringSync('# Soul\nRoot Lead.\n');
  File(p.join(botHomePath, 'AGENTS.md')).writeAsStringSync('# Agents\n');
  File(p.join(botHomePath, 'MEMORY.md')).writeAsStringSync('# Memory\n');

  final archDir = Directory(p.join(botHomePath, 'profiles', 'architect'))
    ..createSync(recursive: true);
  File(p.join(archDir.path, 'SOUL.md'))
      .writeAsStringSync('# Soul\nARCHITECT_SPECIALIST_MARKER\n');
  File(p.join(archDir.path, 'AGENTS.md'))
      .writeAsStringSync('# Role\nDesign reviewer.\n');
  final archSkillDir = Directory(p.join(archDir.path, 'skills', 'arch-checklist'))
    ..createSync(recursive: true);
  File(p.join(archSkillDir.path, 'SKILL.md')).writeAsStringSync('''---
name: arch-checklist
description: Architecture checklist for specialist consultation
maturity: verified
version: 1
---
# Architecture Checklist
Verify lock ordering and VFS boundaries.
''');

  for (final id in const <String>['implementer', 'reviewer']) {
    final dir = Directory(p.join(botHomePath, 'profiles', id))
      ..createSync(recursive: true);
    File(p.join(dir.path, 'SOUL.md')).writeAsStringSync('# Soul\nPersona $id\n');
    File(p.join(dir.path, 'AGENTS.md')).writeAsStringSync('# Role\n$id\n');
  }

  File(p.join(botHomePath, 'src.txt')).writeAsStringSync('base\n');
  _runJjSync(botHomePath, const <String>['commit', '-m', '[genesis:default] init']);
}

Future<void> _safeDeleteDir(Directory dir) => safeDeleteDir(dir);

class _CallbackLlmDriver implements LlmDriver {
  _CallbackLlmDriver(this._handler);

  final FutureOr<LlmChatResponse> Function(LlmChatRequest request) _handler;

  @override
  LlmProviderId get providerId => LlmProviderId.localOllama;

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    final resp = await _handler(request);
    if (resp.content.isNotEmpty) {
      yield LlmTextDelta(resp.content);
    }
    for (final call in resp.toolCalls) {
      yield LlmToolCallEvent(call);
    }
    yield LlmDoneEvent(resp);
  }
}

typedef _FixedContextWindowSource = FixedContextWindowSource;

class _CapturingRetroExecutor implements RetrospectiveJobExecutor {
  final List<BackgroundJobRecord> executedJobs = <BackgroundJobRecord>[];

  @override
  Future<RetrospectiveRunResult> runJob(
    BackgroundJobRecord job, {
    CancellationToken? cancelToken,
  }) async {
    executedJobs.add(job);
    return RetrospectiveRunResult(
      status: BackgroundJobStatus.completed,
      action: 'journal_append',
      journalAppended: true,
    );
  }
}

const _fixedUsage = LlmUsageTelemetry(
  promptTokens: 200,
  completionTokens: 50,
  cachedTokens: 100,
  costMicroUsd: 250,
  durationMs: 1,
);

void main() {
  group(
    'Persona Collaboration Syscalls, BoardEventBus, Routing & Skill Maturity Wiring ([D-909]..[D-914], REQ-02, REQ-04, REQ-05, REQ-08)',
    () {
      late Directory tempRoot;
      late String botHome;
      late String modeARepo;

      setUp(() {
        tempRoot = Directory.systemTemp.createTempSync('fm_wp4_syscalls_');
        botHome = p.normalize(p.join(tempRoot.path, 'bot_home'));
        modeARepo = p.normalize(p.join(tempRoot.path, 'mode_a_repo'));
        _initBotHome(botHome);
        _initJjRepo(modeARepo);
      });

      tearDown(() => _safeDeleteDir(tempRoot));

      test(
        'Check 2 (sys_dispatch_card Async Immediate Return Proof via Completer gate & TA-P4-05 waitForIdle + validation errors)',
        () async {
          final implStep1Entered = Completer<void>();
          final implStep1Release = Completer<void>();
          var rootStep = 0;

          final driver = _CallbackLlmDriver((req) async {
            final sys = req.prompt.messages.first.content;
            if (sys.contains('Persona implementer')) {
              if (!implStep1Entered.isCompleted) {
                implStep1Entered.complete();
              }
              await implStep1Release.future;
              return LlmChatResponse(
                content: 'Async implementer finished.',
                usage: _fixedUsage,
                finishReason: 'stop',
              );
            }
            rootStep += 1;
            if (rootStep == 1) {
              return LlmChatResponse(
                content: '',
                toolCalls: <LlmToolCallSpec>[
                  LlmToolCallSpec(
                    id: 'disp_async',
                    name: sysDispatchCardName,
                    arguments: <String, dynamic>{
                      'cardId': 'card_async_1',
                      'title': 'Async work',
                      'description': 'Do async work',
                      'acceptanceCriteria': 'Done cleanly',
                      'assigneePersonaId': 'implementer',
                      'autoStart': true,
                    },
                  ),
                ],
                usage: _fixedUsage,
                finishReason: 'tool_calls',
              );
            }
            return LlmChatResponse(
              content: 'Root returned immediately while card runs.',
              usage: _fixedUsage,
              finishReason: 'stop',
            );
          });

          final providerQueue = ProviderExecutionQueue(
            configuredMaxConcurrency: const <String, int>{'local-ollama': 2},
          );
          final repoLocks = JjRepositoryLockRegistry();
          final scheduler = BackgroundJobScheduler(
            repoLockRegistry: repoLocks,
            providerQueue: providerQueue,
            executor: _CapturingRetroExecutor(),
          );
          final actorManager = ActorSessionManager(
            providerQueue: providerQueue,
            repoLockRegistry: repoLocks,
            jobScheduler: scheduler,
          );
          final coord = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: botHome,
            repoLockRegistry: repoLocks,
            actorSessionManager: actorManager,
            jobScheduler: scheduler,
          );
          actorManager.defaultCustomizeConfig =
              (base) => KanbanSystemService.applyContributionToConfig(
                    KernelBootstrapConfig(
                      workspaceHostRoot: base.workspaceHostRoot,
                      agentHomeDir: base.agentHomeDir,
                      personaId: base.personaId,
                      executionRoots: base.executionRoots,
                      sessionId: base.sessionId,
                      sessionUuid: base.sessionUuid,
                      startupModel: 'local-ollama/deterministic',
                      llmDrivers: <LlmProviderId, LlmDriver>{
                        LlmProviderId.localOllama: driver,
                      },
                      contextWindowSource: _FixedContextWindowSource(),
                      repoLockRegistry: repoLocks,
                      providerExecutionQueue: providerQueue,
                      hooks: base.hooks,
                    ),
                    boardCoordinatorProvider: () => coord,
                    stackedTaskManagerProvider: () =>
                        coord.stackedTaskManager,
                  );

          addTearDown(() async {
            if (!implStep1Release.isCompleted) {
              implStep1Release.complete();
            }
            await coord.dispose();
            await actorManager.dispose();
            await scheduler.dispose();
          });

          final openRoot = await actorManager.openOrRestoreSession(
            cwd: botHome,
            agentHomeDir: botHome,
            personaId: 'default',
            contextId: 'chat:main',
          );
          final rootSession = openRoot.value!.session;

          // Root turn MUST finish BEFORE implStep1Release is completed!
          final rootTurn = await actorManager.runPrompt(
            sessionId: rootSession.sessionId,
            userInput: 'Dispatch card_async_1 now.',
          );
          expect(rootTurn.ok, isTrue, reason: '${rootTurn.error}');
          expect(
            rootTurn.value!.turnResult.finalText,
            contains('Root returned immediately'),
          );

          // Wait deterministically for implementer to reach the gate (still blocked!).
          await implStep1Entered.future.timeout(const Duration(seconds: 15));
          expect(coord.activeCardRunCount, equals(1));
          expect(coord.isIdle, isFalse);
          expect(coord.getCard('card_async_1')!.state, equals(BoardCardState.inProgress));

          // Release the gate and await deterministic waitForIdle (zero fixed sleep!).
          implStep1Release.complete();
          await coord.waitForIdle(timeout: const Duration(seconds: 20));
          expect(coord.isIdle, isTrue);
          expect(coord.activeCardRunCount, equals(0));
          expect(coord.getCard('card_async_1')!.state, equals(BoardCardState.review));

          // Negative sys_dispatch_card validations: unknown persona, reviewer==assignee, non-jj target.
          final ctx = SyscallContext(
            pid: 1,
            capHandle: rootSession.bootstrap.capHandle,
            sessionId: rootSession.sessionId,
          );
          final badAssignee = await rootSession.bootstrap.syscallGate.invoke(
            ctx,
            SyscallRequest(
              name: sysDispatchCardName,
              args: const <String, dynamic>{
                'title': 'Bad assignee',
                'description': 'd',
                'acceptanceCriteria': 'ac',
                'assigneePersonaId': 'ghost_bot',
              },
            ),
          );
          expect(badAssignee.ok, isFalse);
          expect(badAssignee.error!.code, equals(SyscallErrorCode.enoent));
          expect(badAssignee.error!.reason, equals('PERSONA_NOT_FOUND'));

          final sameRev = await rootSession.bootstrap.syscallGate.invoke(
            ctx,
            SyscallRequest(
              name: sysDispatchCardName,
              args: const <String, dynamic>{
                'title': 'Same reviewer',
                'description': 'd',
                'acceptanceCriteria': 'ac',
                'assigneePersonaId': 'implementer',
                'reviewerPersonaId': 'implementer',
              },
            ),
          );
          expect(sameRev.ok, isFalse);
          expect(sameRev.error!.code, equals(SyscallErrorCode.einval));
          expect(sameRev.error!.reason, equals('REVIEWER_SAME_AS_ASSIGNEE'));

          final nonJj = Directory(p.join(tempRoot.path, 'plain_dir'))..createSync();
          final badRepo = await rootSession.bootstrap.syscallGate.invoke(
            ctx,
            SyscallRequest(
              name: sysDispatchCardName,
              args: <String, dynamic>{
                'title': 'Non jj',
                'description': 'd',
                'acceptanceCriteria': 'ac',
                'assigneePersonaId': 'implementer',
                'targetWorkspaceDir': nonJj.path,
              },
            ),
          );
          expect(badRepo.ok, isFalse);
          expect(badRepo.error!.code, equals(SyscallErrorCode.einval));
          expect(badRepo.error!.reason, equals('NOT_A_JJ_REPO'));
        },
      );

      test(
        'Check 3 (BoardEventBus All Terminal Branches, RV-005 Auto-Wiring, Cross-Restart answerCardInput Resume & @persona Routing)',
        () async {
          final materializedContexts = <String>[];
          final stepByPromptKey = <String, int>{};

          final driver = _CallbackLlmDriver((req) {
            final sys = req.prompt.messages.first.content;
            final userMsgs =
                req.prompt.messages.where((m) => m.role == ProjectedRole.user).toList();
            final allUser = userMsgs.map((m) => m.content).join('\n');

            // Independent reviewer session (`card:<id>:review`)
            if (sys.contains('Persona reviewer')) {
              final step = (stepByPromptKey['rev_card_auto'] ?? 0) + 1;
              stepByPromptKey['rev_card_auto'] = step;
              if (step == 1) {
                return LlmChatResponse(
                  content: '',
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'rev_approve',
                      name: sysBoardTransitionName,
                      arguments: <String, dynamic>{
                        'cardId': 'card_auto_review',
                        'toState': 'done',
                        'comment': 'Verified against acceptance criteria.',
                      },
                    ),
                  ],
                  usage: _fixedUsage,
                  finishReason: 'tool_calls',
                );
              }
              return LlmChatResponse(
                content: 'Approved card_auto_review.',
                usage: _fixedUsage,
                finishReason: 'stop',
              );
            }

            // Card: card_auto_review (implementer writes file, tries self-approve -> blocked!, then finishes)
            if (allUser.contains('card_auto_review')) {
              final step = (stepByPromptKey['impl_auto'] ?? 0) + 1;
              stepByPromptKey['impl_auto'] = step;
              if (step == 1) {
                return LlmChatResponse(
                  content: '',
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'auto_w',
                      name: 'sys_write_file',
                      arguments: <String, dynamic>{
                        'path': '/workspace/auto_feature.txt',
                        'content': 'feature ok\n',
                      },
                    ),
                  ],
                  usage: _fixedUsage,
                  finishReason: 'tool_calls',
                );
              }
              return LlmChatResponse(
                content: 'Implemented auto_feature.txt.',
                usage: _fixedUsage,
                finishReason: 'stop',
              );
            }

            // Card: card_wait_review (reviewerPersonaId == null -> stays in review)
            if (allUser.contains('card_wait_review')) {
              return LlmChatResponse(
                content: 'Done without auto-reviewer.',
                usage: _fixedUsage,
                finishReason: 'stop',
              );
            }

            // Card: card_ask_input -> calls sys_request_input; on Resume finishes cleanly!
            if (allUser.contains('card_ask_input')) {
              if (allUser.contains('Use RS256')) {
                return LlmChatResponse(
                  content: 'Resumed with RS256 and completed!',
                  usage: _fixedUsage,
                  finishReason: 'stop',
                );
              }
              return LlmChatResponse(
                content: '',
                toolCalls: <LlmToolCallSpec>[
                  LlmToolCallSpec(
                    id: 'ask_user_1',
                    name: 'sys_request_input',
                    arguments: <String, dynamic>{
                      'question': 'Which JWT algorithm should we use?',
                      'options': <String>['HS256', 'RS256'],
                      'contextSummary': 'Auth middleware pending algorithm choice.',
                    },
                  ),
                ],
                usage: _fixedUsage,
                finishReason: 'tool_calls',
              );
            }

            // Card: card_blocked -> calls sys_report_blocked (dependency)
            if (allUser.contains('card_blocked_dep')) {
              return LlmChatResponse(
                content: '',
                toolCalls: <LlmToolCallSpec>[
                  LlmToolCallSpec(
                    id: 'blk_dep',
                    name: 'sys_report_blocked',
                    arguments: <String, dynamic>{
                      'reason': 'Waiting for upstream schema.',
                      'blockerType': 'dependency',
                    },
                  ),
                ],
                usage: _fixedUsage,
                finishReason: 'tool_calls',
              );
            }

            // Card: card_replan_limit (maxReplans: 1) -> calls sys_report_blocked(replan_required) -> auto needs_input!
            if (allUser.contains('card_replan_limit')) {
              return LlmChatResponse(
                content: '',
                toolCalls: <LlmToolCallSpec>[
                  LlmToolCallSpec(
                    id: 'blk_replan',
                    name: 'sys_report_blocked',
                    arguments: <String, dynamic>{
                      'reason': 'Spec mismatch requires replan.',
                      'blockerType': 'replan_required',
                    },
                  ),
                ],
                usage: _fixedUsage,
                finishReason: 'tool_calls',
              );
            }

            // Card: card_conflict_branch -> simply finishes; workspace already has conflict commit
            return LlmChatResponse(
              content: 'Finished.',
              usage: _fixedUsage,
              finishReason: 'stop',
            );
          });

          final providerQueue = ProviderExecutionQueue(
            configuredMaxConcurrency: const <String, int>{'local-ollama': 2},
          );
          final repoLocks = JjRepositoryLockRegistry();
          final scheduler = BackgroundJobScheduler(
            repoLockRegistry: repoLocks,
            providerQueue: providerQueue,
            executor: _CapturingRetroExecutor(),
          );
          final actorManager = ActorSessionManager(
            providerQueue: providerQueue,
            repoLockRegistry: repoLocks,
            jobScheduler: scheduler,
            onSessionMaterialized: (session, {required bool restored}) {
              materializedContexts.add(
                '${session.sessionKey.canonicalKey}(restored=$restored)',
              );
            },
          );
          final coord = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: botHome,
            repoLockRegistry: repoLocks,
            actorSessionManager: actorManager,
            jobScheduler: scheduler,
          );
          actorManager.defaultCustomizeConfig =
              (base) => KanbanSystemService.applyContributionToConfig(
                    KernelBootstrapConfig(
                      workspaceHostRoot: base.workspaceHostRoot,
                      agentHomeDir: base.agentHomeDir,
                      personaId: base.personaId,
                      executionRoots: base.executionRoots,
                      sessionId: base.sessionId,
                      sessionUuid: base.sessionUuid,
                      startupModel: 'local-ollama/deterministic',
                      llmDrivers: <LlmProviderId, LlmDriver>{
                        LlmProviderId.localOllama: driver,
                      },
                      contextWindowSource: _FixedContextWindowSource(),
                      repoLockRegistry: repoLocks,
                      providerExecutionQueue: providerQueue,
                      hooks: base.hooks,
                    ),
                    boardCoordinatorProvider: () => coord,
                    stackedTaskManagerProvider: () =>
                        coord.stackedTaskManager,
                  );

          addTearDown(() async {
            await coord.dispose();
            await actorManager.dispose();
            await scheduler.dispose();
          });

          // 3-1: Auto implementation -> auto review (`card:<id>:review`) -> done + RV-005 auto-wiring verification!
          await coord.createCard(
            cardId: 'card_auto_review',
            title: 'Auto review pipeline',
            assigneePersonaId: 'implementer',
            reviewerPersonaId: 'reviewer',
            autoStart: true,
          );
          // 3-2: No reviewer -> stops at review
          await coord.createCard(
            cardId: 'card_wait_review',
            title: 'Human review wait',
            assigneePersonaId: 'implementer',
            autoStart: true,
          );
          // 3-3: sys_request_input -> needs_input with persisted pendingInput
          await coord.createCard(
            cardId: 'card_ask_input',
            title: 'Ask user question',
            assigneePersonaId: 'implementer',
            autoStart: true,
          );
          // 3-4: sys_report_blocked (dependency -> blocked) & (replan_required @ maxReplans:1 -> needs_input)
          await coord.createCard(
            cardId: 'card_blocked_dep',
            title: 'Blocked dependency',
            assigneePersonaId: 'implementer',
            autoStart: true,
          );
          await coord.createCard(
            cardId: 'card_replan_limit',
            title: 'Replan escalation',
            assigneePersonaId: 'implementer',
            maxReplans: 1,
            autoStart: true,
          );

          await coord.waitForIdle(timeout: const Duration(seconds: 30));

          expect(
            coord.getCard('card_auto_review')!.state,
            equals(BoardCardState.done),
          );
          expect(
            coord.getCard('card_auto_review')!.implementedByPersonaIds,
            equals(<String>['implementer']),
          );
          expect(
            materializedContexts,
            containsAll(<String>[
              'implementer::card:card_auto_review(restored=false)',
              'reviewer::card:card_auto_review:review(restored=false)',
            ]),
          );
          expect(
            coord.getCard('card_wait_review')!.state,
            equals(BoardCardState.review),
          );
          final askCard = coord.getCard('card_ask_input')!;
          expect(askCard.state, equals(BoardCardState.needsInput));
          expect(
            askCard.pendingInput?.question,
            equals('Which JWT algorithm should we use?'),
          );
          expect(
            askCard.pendingInput?.sessionKey,
            equals('implementer::card:card_ask_input'),
          );
          expect(
            coord.getCard('card_blocked_dep')!.state,
            equals(BoardCardState.blocked),
          );
          final replanCard = coord.getCard('card_replan_limit')!;
          expect(replanCard.state, equals(BoardCardState.needsInput));
          expect(
            replanCard.pendingInput?.escalationReason,
            equals(PendingInputPrompt.reasonMaxReplansExceeded),
          );

          // 3-5: Conflict branch -> workspace with First-Class Conflict transitions to `conflict`.
          final conflictCard = (await coord.createCard(
            cardId: 'card_conflict_branch',
            title: 'Conflict test',
            assigneePersonaId: 'implementer',
            autoStart: false,
          ))
              .value!;
          // Create a genuine jj conflict on conflictCard's working change.
          final wsRoot = conflictCard.workspaceRoot;
          final baseRev = conflictCard.baseChangeId;
          _runJjSync(wsRoot, <String>['new', baseRev, '-m', 'sideA']);
          File(p.join(wsRoot, 'src.txt')).writeAsStringSync('side A edit\n');
          final sideAChange = (Process.runSync(
            'jj',
            const <String>[
              '--no-pager',
              'log',
              '--no-graph',
              '-r',
              '@',
              '-T',
              'change_id.short(12)',
            ],
            workingDirectory: wsRoot,
            environment: JjDriver.buildNonInteractiveEnvironment(),
          ).stdout as String)
              .trim();
          _runJjSync(wsRoot, <String>['new', baseRev, '-m', 'sideB']);
          File(p.join(wsRoot, 'src.txt')).writeAsStringSync('side B edit\n');
          final sideBChange = (Process.runSync(
            'jj',
            const <String>[
              '--no-pager',
              'log',
              '--no-graph',
              '-r',
              '@',
              '-T',
              'change_id.short(12)',
            ],
            workingDirectory: wsRoot,
            environment: JjDriver.buildNonInteractiveEnvironment(),
          ).stdout as String)
              .trim();
          _runJjSync(wsRoot, <String>[
            'new',
            sideAChange,
            sideBChange,
            '-m',
            'conflicted merge',
          ]);
          final conflictedChangeId = (Process.runSync(
            'jj',
            const <String>[
              '--no-pager',
              'log',
              '--no-graph',
              '-r',
              '@',
              '-T',
              'change_id.short(12)',
            ],
            workingDirectory: wsRoot,
            environment: JjDriver.buildNonInteractiveEnvironment(),
          ).stdout as String)
              .trim();
          final rebindRes = await coord.ledger.updateTaskMetadata(
            taskId: 'card_conflict_branch',
            workingChangeId: conflictedChangeId,
          );
          expect(rebindRes.ok, isTrue, reason: '${rebindRes.error}');
          await coord.transitionCard(
            cardId: 'card_conflict_branch',
            toState: BoardCardState.ready,
          );
          await coord.waitForIdle(timeout: const Duration(seconds: 20));
          expect(
            coord.getCard('card_conflict_branch')!.state,
            equals(BoardCardState.conflict),
          );
          expect(coord.getCard('card_conflict_branch')!.hasConflicts, isTrue);

          // 3-6: Cross-restart `answerCardInput` Resume on `card_ask_input`!
          final originalChangeId = askCard.workingChangeId;
          await actorManager.dispose();
          await coord.dispose();

          final restartedManager = ActorSessionManager(
            providerQueue: providerQueue,
            repoLockRegistry: repoLocks,
            jobScheduler: scheduler,
          );
          final restartedCoord = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: botHome,
            repoLockRegistry: repoLocks,
            actorSessionManager: restartedManager,
            jobScheduler: scheduler,
          );
          restartedManager.defaultCustomizeConfig =
              (base) => KanbanSystemService.applyContributionToConfig(
                    KernelBootstrapConfig(
                      workspaceHostRoot: base.workspaceHostRoot,
                      agentHomeDir: base.agentHomeDir,
                      personaId: base.personaId,
                      executionRoots: base.executionRoots,
                      sessionId: base.sessionId,
                      sessionUuid: base.sessionUuid,
                      startupModel: 'local-ollama/deterministic',
                      llmDrivers: <LlmProviderId, LlmDriver>{
                        LlmProviderId.localOllama: driver,
                      },
                      contextWindowSource: _FixedContextWindowSource(),
                      repoLockRegistry: repoLocks,
                      providerExecutionQueue: providerQueue,
                      hooks: base.hooks,
                    ),
                    boardCoordinatorProvider: () => restartedCoord,
                    stackedTaskManagerProvider: () =>
                        restartedCoord.stackedTaskManager,
                  );
          addTearDown(() async {
            await restartedCoord.dispose();
            await restartedManager.dispose();
          });

          await restartedCoord.restoreAndReconcile();
          expect(
            restartedCoord.getCard('card_ask_input')!.state,
            equals(BoardCardState.needsInput),
          );

          final ansRes = await restartedCoord.answerCardInput(
            cardId: 'card_ask_input',
            answerText: 'Use RS256 for signing.',
            selectedOption: 'RS256',
            wait: true,
          );
          expect(ansRes.ok, isTrue, reason: '${ansRes.error}');
          await restartedCoord.waitForIdle(timeout: const Duration(seconds: 20));
          final resumedCard = restartedCoord.getCard('card_ask_input')!;
          expect(resumedCard.state, equals(BoardCardState.review));
          expect(resumedCard.workingChangeId, equals(originalChangeId));
          expect(resumedCard.pendingInput, isNull);

          // 3-7: `@<personaId>` mention routing rules ([D-910] §2.2).
          final mentionRes = resolveChatTargetPersona(
            userInput: '@architect 設計を見てください',
            agentHomeDir: botHome,
          );
          expect(mentionRes.ok, isTrue);
          expect(
            mentionRes.value!.sessionKey.canonicalKey,
            equals('architect::chat:main'),
          );
          expect(mentionRes.value!.routedByMention, isTrue);
          expect(mentionRes.value!.priority, equals(ExecutionPriority.high));

          final plainRes = resolveChatTargetPersona(
            userInput: '現在の進捗を教えて',
            agentHomeDir: botHome,
          );
          expect(plainRes.ok, isTrue);
          expect(
            plainRes.value!.sessionKey.canonicalKey,
            equals('default::chat:main'),
          );
          expect(plainRes.value!.routedByMention, isFalse);

          // Code snippet `@override` MUST NOT misroute -> falls through to 'default'.
          final overrideRes = resolveChatTargetPersona(
            userInput: '@override とは何ですか',
            agentHomeDir: botHome,
          );
          expect(overrideRes.ok, isTrue);
          expect(
            overrideRes.value!.sessionKey.canonicalKey,
            equals('default::chat:main'),
          );
          expect(overrideRes.value!.routedByMention, isFalse);

          // Explicit targetPersonaId beats leading @mention; nonexistent explicit target returns ENOENT.
          final explicitRes = resolveChatTargetPersona(
            userInput: '@architect override check',
            agentHomeDir: botHome,
            targetPersonaId: 'reviewer',
          );
          expect(explicitRes.ok, isTrue);
          expect(explicitRes.value!.personaId, equals('reviewer'));

          final missingTarget = resolveChatTargetPersona(
            userInput: 'hello',
            agentHomeDir: botHome,
            targetPersonaId: 'no_such_persona',
          );
          expect(missingTarget.ok, isFalse);
          expect(missingTarget.error!.code, equals(SyscallErrorCode.enoent));
          expect(missingTarget.error!.reason, equals('PERSONA_NOT_FOUND'));
        },
      );

      test(
        'Check 4 (Skill Maturity Wiring [D-911], GrowthTimelineSnapshot TA-P4-03 & Regular Chat Non-Regression): defers card:* telemetry until review->done auto-promotion (2->3 verified) and injects [Suspect Tentative Skill] on rework',
        () async {
          // Seed `implementer` with two tentative skills:
          // - `my-fix`: activated=2, success=2 (next success promotes to `verified`!)
          // - `beta-trick`: activated=1, success=0 (used on a reworked card -> suspect tentative!)
          final implSkillsDir = p.join(botHome, 'profiles', 'implementer', 'skills');
          final myFixFile = File(p.join(implSkillsDir, 'my-fix', 'SKILL.md'))
            ..createSync(recursive: true)
            ..writeAsStringSync(
              SkillFrontmatterCodec.encode(
                name: 'my-fix',
                description: 'Fix helper for card tasks',
                bodyMarkdown: '# My Fix\nStep 1: edit safely.\n',
                maturity: SkillMaturity.tentative,
                version: 1,
                stats: const SkillTelemetryStats(
                  activatedCount: 2,
                  successCount: 2,
                  reworkCount: 0,
                ),
              ),
            );
          final betaTrickFile = File(p.join(implSkillsDir, 'beta-trick', 'SKILL.md'))
            ..createSync(recursive: true)
            ..writeAsStringSync(
              SkillFrontmatterCodec.encode(
                name: 'beta-trick',
                description: 'Experimental trick',
                bodyMarkdown: '# Beta Trick\nTry heuristic.\n',
                maturity: SkillMaturity.tentative,
                version: 1,
                stats: const SkillTelemetryStats(
                  activatedCount: 1,
                  successCount: 0,
                  reworkCount: 0,
                ),
              ),
            );
          // Also seed a shared skill proposal file for GrowthTimelineSnapshot inspection.
          final proposalDir = Directory(p.join(botHome, 'board', 'proposals'))
            ..createSync(recursive: true);
          File(p.join(proposalDir.path, 'shared_skill_architect_arch-checklist.json'))
              .writeAsStringSync(
            jsonEncode(<String, dynamic>{
              'personaId': 'architect',
              'skillName': 'arch-checklist',
              'status': 'proposed',
            }),
          );
          _runJjSync(
            botHome,
            const <String>['commit', '-m', '[growth:implementer] seed skills'],
          );

          final growthEvents = <GrowthEvent>[];
          final retroExecutor = _CapturingRetroExecutor();
          final providerQueue = ProviderExecutionQueue(
            configuredMaxConcurrency: const <String, int>{'local-ollama': 2},
          );
          final repoLocks = JjRepositoryLockRegistry();
          final scheduler = BackgroundJobScheduler(
            repoLockRegistry: repoLocks,
            providerQueue: providerQueue,
            executor: retroExecutor,
            retrospectiveIdleDelay: const Duration(minutes: 3),
            onGrowthEvent: growthEvents.add,
          );
          // The kanban coordinator cannot be carried by
          // `KernelBootstrapConfig.boardCoordinator` (still typed with the
          // runtime coordinator), so the legacy
          // `bootstrap.boardCoordinator?.recordCardTurnTrajectory` channel
          // used by the runtime original is unavailable here. Wire the
          // standalone equivalent of the service lifecycle contribution
          // instead: its deferred policy forwards each captured card turn
          // (incl. `activatedSkills` from `sys_skill_read`) to
          // `coord.recordCardTurnTrajectory` for promotion on `done`.
          final coord = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: botHome,
            repoLockRegistry: repoLocks,
            jobScheduler: scheduler,
          );
          final actorManager = ActorSessionManager(
            providerQueue: providerQueue,
            repoLockRegistry: repoLocks,
            jobScheduler: scheduler,
            sessionPolicyResolver:
                KanbanSystemService.buildSessionPolicyResolver(
              boardCoordinatorProvider: () => coord,
            ),
          );
          coord.attachRuntime(actorSessionManager: actorManager);

          final steps = <String, int>{};
          final driver = _CallbackLlmDriver((req) {
            final userMsgs =
                req.prompt.messages.where((m) => m.role == ProjectedRole.user).toList();
            final allUser = userMsgs.map((m) => m.content).join('\n');

            if (allUser.contains('card_promote')) {
              final step = (steps['card_promote'] ?? 0) + 1;
              steps['card_promote'] = step;
              if (step == 1) {
                return LlmChatResponse(
                  content: '',
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'read_my_fix',
                      name: 'sys_skill_read',
                      arguments: <String, dynamic>{'name': 'my-fix'},
                    ),
                    LlmToolCallSpec(
                      id: 'write_promote',
                      name: 'sys_write_file',
                      arguments: <String, dynamic>{
                        'path': '/workspace/promoted_work.txt',
                        'content': 'clean change\n',
                      },
                    ),
                  ],
                  usage: _fixedUsage,
                  finishReason: 'tool_calls',
                );
              }
              return LlmChatResponse(
                content: 'Finished card_promote using my-fix.',
                usage: _fixedUsage,
                finishReason: 'stop',
              );
            }

            if (allUser.contains('card_rework')) {
              final step = (steps['card_rework'] ?? 0) + 1;
              steps['card_rework'] = step;
              if (step == 1) {
                return LlmChatResponse(
                  content: '',
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'read_beta',
                      name: 'sys_skill_read',
                      arguments: <String, dynamic>{'name': 'beta-trick'},
                    ),
                    LlmToolCallSpec(
                      id: 'write_rework',
                      name: 'sys_write_file',
                      arguments: <String, dynamic>{
                        'path': '/workspace/rework_work.txt',
                        'content': 'buggy v1\n',
                      },
                    ),
                  ],
                  usage: _fixedUsage,
                  finishReason: 'tool_calls',
                );
              }
              return LlmChatResponse(
                content: 'Finished card_rework attempt.',
                usage: _fixedUsage,
                finishReason: 'stop',
              );
            }

            // Regular non-card chat turn (`chat:main`): substantive write -> triggers normal idle timer!
            final step = (steps['chat_main'] ?? 0) + 1;
            steps['chat_main'] = step;
            if (step == 1) {
              return LlmChatResponse(
                content: '',
                toolCalls: <LlmToolCallSpec>[
                  LlmToolCallSpec(
                    id: 'chat_write',
                    name: 'sys_write_file',
                    arguments: <String, dynamic>{
                      'path': '/workspace/chat_note.txt',
                      'content': 'chat note\n',
                    },
                  ),
                ],
                usage: _fixedUsage,
                finishReason: 'tool_calls',
              );
            }
            return LlmChatResponse(
              content: 'Chat main done.',
              usage: _fixedUsage,
              finishReason: 'stop',
            );
          });

          actorManager.defaultCustomizeConfig =
              (base) => KanbanSystemService.applyContributionToConfig(
                    KernelBootstrapConfig(
                      workspaceHostRoot: base.workspaceHostRoot,
                      agentHomeDir: base.agentHomeDir,
                      personaId: base.personaId,
                      executionRoots: base.executionRoots,
                      sessionId: base.sessionId,
                      sessionUuid: base.sessionUuid,
                      startupModel: 'local-ollama/deterministic',
                      llmDrivers: <LlmProviderId, LlmDriver>{
                        LlmProviderId.localOllama: driver,
                      },
                      contextWindowSource: _FixedContextWindowSource(),
                      repoLockRegistry: repoLocks,
                      providerExecutionQueue: providerQueue,
                      hooks: base.hooks,
                    ),
                    boardCoordinatorProvider: () => coord,
                    stackedTaskManagerProvider: () =>
                        coord.stackedTaskManager,
                  );

          addTearDown(() async {
            await coord.dispose();
            await actorManager.dispose();
            await scheduler.dispose();
          });

          // 4-1: Run `card_promote` (no auto-reviewer -> stops at `review`).
          await coord.createCard(
            cardId: 'card_promote',
            title: 'Promote tentative skill on done',
            acceptanceCriteria: 'promoted_work.txt exists',
            assigneePersonaId: 'implementer',
            autoStart: true,
          );
          await coord.waitForIdle(timeout: const Duration(seconds: 20));
          expect(
            coord.getCard('card_promote')!.state,
            equals(BoardCardState.review),
          );

          // INTERMEDIATE DEFERRAL CHECK: before `review -> done`, success_count MUST still be 2,
          // maturity still `tentative`, ZERO idle timers, and ZERO retro jobs enqueued!
          final implSession = actorManager.getActiveByKey(
            SessionKey(personaId: 'implementer', contextId: 'card:card_promote'),
            stateRootDir: botHome,
          )!;
          expect(scheduler.hasPendingIdleTimer(implSession.sessionId), isFalse);
          expect(retroExecutor.executedJobs, isEmpty);
          final midDoc =
              SkillFrontmatterCodec.parse(myFixFile.readAsStringSync()).document!;
          expect(midDoc.stats.successCount, equals(2));
          expect(midDoc.maturity, equals(SkillMaturity.tentative));

          // Self-approval rejection MUST ALSO keep telemetry & retro jobs un-fired!
          final selfApprove = await coord.transitionCard(
            cardId: 'card_promote',
            toState: BoardCardState.done,
            actorType: BoardActorType.bot,
            actorPersonaId: 'implementer',
          );
          expect(selfApprove.ok, isFalse);
          expect(
            selfApprove.error!.reason,
            equals('SEGREGATION_OF_DUTIES_VIOLATION'),
          );
          expect(
            SkillFrontmatterCodec.parse(myFixFile.readAsStringSync())
                .document!
                .stats
                .successCount,
            equals(2),
          );
          expect(retroExecutor.executedJobs, isEmpty);

          // 4-2: Reviewer approves `review -> done` -> triggers telemetry promotion (2->3, verified) + immediate retro job!
          final approveRes = await coord.transitionCard(
            cardId: 'card_promote',
            toState: BoardCardState.done,
            actorType: BoardActorType.bot,
            actorPersonaId: 'reviewer',
            comment: 'LGTM',
          );
          expect(approveRes.ok, isTrue, reason: '${approveRes.error}');

          await scheduler.waitForIdle(timeout: const Duration(seconds: 20));

          final promotedDoc =
              SkillFrontmatterCodec.parse(myFixFile.readAsStringSync()).document!;
          expect(promotedDoc.stats.activatedCount, equals(3));
          expect(promotedDoc.stats.successCount, equals(3));
          expect(promotedDoc.maturity, equals(SkillMaturity.verified));

          // Verify GrowthEvent carries unified `contextId` & `runPhase` ([D-914] §6.2).
          final promoEvent =
              growthEvents.firstWhere((e) => e.kind == 'skill_promoted');
          expect(promoEvent.toJson()['contextId'], equals('growth:governance'));
          expect(promoEvent.toJson()['runPhase'], equals('retrospective'));
          expect(promoEvent.skills, contains('my-fix'));

          // Verify GrowthTimelineSnapshot uses `description(substring:"[growth:")` (TA-P4-03) and populates metadata.
          final timeline = await scheduler.growthTimeline(botHome);
          expect(
            timeline.commits.any(
              (c) =>
                  c.description.contains('[growth:implementer] promote: my-fix') &&
                  c.personaId == 'implementer' &&
                  c.changedFiles.any((f) => f.endsWith('my-fix/SKILL.md')),
            ),
            isTrue,
            reason: 'Expected promotion commit in timeline: ${timeline.commits.map((c) => c.toJson()).toList()}',
          );
          expect(
            timeline.commits.any((c) => c.description.contains('[genesis:default]')),
            isTrue,
          );
          expect(timeline.sharedSkillProposals, hasLength(1));
          expect(
            timeline.sharedSkillProposals.first['skillName'],
            equals('arch-checklist'),
          );

          // Verify post-done retrospective job was enqueued immediately (no 3-minute wait!).
          expect(
            retroExecutor.executedJobs.any(
              (j) => j.triggerReason == 'card_done' && j.personaId == 'implementer',
            ),
            isTrue,
          );

          // 4-3: Rework path -> `rework_count` incremented & `[Suspect Tentative Skill: beta-trick]` + comment injected!
          await coord.createCard(
            cardId: 'card_rework',
            title: 'Card requiring rework',
            acceptanceCriteria: 'Handle edge case X',
            assigneePersonaId: 'implementer',
            autoStart: true,
          );
          await coord.waitForIdle(timeout: const Duration(seconds: 20));
          expect(
            coord.getCard('card_rework')!.state,
            equals(BoardCardState.review),
          );

          final reworkRes = await coord.transitionCard(
            cardId: 'card_rework',
            toState: BoardCardState.inProgress,
            actorType: BoardActorType.bot,
            actorPersonaId: 'reviewer',
            comment: 'Edge case X failed on null payload',
          );
          expect(reworkRes.ok, isTrue, reason: '${reworkRes.error}');

          await coord.waitForIdle(timeout: const Duration(seconds: 20));
          await scheduler.waitForIdle(timeout: const Duration(seconds: 20));

          final betaDoc = SkillFrontmatterCodec.parse(
            betaTrickFile.readAsStringSync(),
          ).document!;
          expect(betaDoc.stats.activatedCount, equals(2));
          expect(betaDoc.stats.reworkCount, equals(1));

          final reworkJob = retroExecutor.executedJobs.firstWhere(
            (j) => j.triggerReason == 'card_rework',
          );
          final distilled = DistilledTrajectory.fromJson(reworkJob.trajectory);
          expect(distilled.outcome, equals('rework_requested'));
          expect(distilled.suspectTentativeSkills, contains('beta-trick'));
          final rendered = distilled.renderPromptMarkdown();
          expect(rendered, contains('[Suspect Tentative Skill: beta-trick]'));
          expect(rendered, contains('Edge case X failed on null payload'));

          // 4-4: Regular non-card session (`chat:main`) STILL uses immediate onTurnCompleted + 3-min idle timer!
          final openChat = await actorManager.openOrRestoreSession(
            cwd: botHome,
            agentHomeDir: botHome,
            personaId: 'default',
            contextId: 'chat:main',
          );
          final chatSession = openChat.value!.session;
          expect(chatSession.isCardBoundSession, isFalse);
          await actorManager.runPrompt(
            sessionId: chatSession.sessionId,
            userInput: 'Write chat note',
          );
          expect(scheduler.hasPendingIdleTimer(chatSession.sessionId), isTrue);
        },
      );
    },
  );
}
