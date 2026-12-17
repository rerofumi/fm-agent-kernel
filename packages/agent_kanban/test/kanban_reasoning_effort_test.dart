import 'dart:async';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart' hide BoardActorType, BoardCard, BoardCardState, BoardIntegrationStatus, CardBudget, PendingInputPrompt, StackedTaskState;
import 'package:agent_kanban/agent_kanban.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart' hide BoardActorType, BoardCard, BoardCardState, BoardCoordinator, BoardIntegrationStatus, CardBudget, PendingInputPrompt, StackedTaskManager, StackedTaskState, sysDispatchCardName;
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
    const <String>['config', 'set', '--repo', 'user.name', 'WP3 Tester'],
  );
  _runJjSync(
    dirPath,
    const <String>['config', 'set', '--repo', 'user.email', 'wp3@example.com'],
  );
  File(p.join(dirPath, initialFile)).writeAsStringSync('line 1\nline 2\n');
  _runJjSync(dirPath, const <String>['commit', '-m', 'initial commit']);
}

void _initBotHome(
  String botHomePath, {
  String? defaultPreferredEffort,
  String? architectPreferredEffort,
  String? implementerPreferredEffort,
  String? reviewerPreferredEffort,
}) {
  Directory(botHomePath).createSync(recursive: true);
  _runJjSync(botHomePath, const <String>['git', 'init', '--colocate', '.']);
  _runJjSync(
    botHomePath,
    const <String>['config', 'set', '--repo', 'user.name', 'WP3 Bot'],
  );
  _runJjSync(
    botHomePath,
    const <String>['config', 'set', '--repo', 'user.email', 'bot@example.com'],
  );
  File(p.join(botHomePath, 'WORKSPACE.md')).writeAsStringSync('# Workspace\n');
  File(p.join(botHomePath, 'SOUL.md')).writeAsStringSync(
    defaultPreferredEffort == null
        ? '# Soul\nRoot Lead.\n'
        : '---\npreferredReasoningEffort: $defaultPreferredEffort\n---\n# Soul\nRoot Lead.\n',
  );
  File(p.join(botHomePath, 'AGENTS.md')).writeAsStringSync('# Agents\n');
  File(p.join(botHomePath, 'MEMORY.md')).writeAsStringSync('# Memory\n');

  void writePersona(String id, String? preferredEffort) {
    final dir = Directory(p.join(botHomePath, 'profiles', id))
      ..createSync(recursive: true);
    File(p.join(dir.path, 'SOUL.md')).writeAsStringSync('# Soul\nPersona $id\n');
    File(p.join(dir.path, 'AGENTS.md')).writeAsStringSync('# Role\n$id\n');
    if (preferredEffort != null) {
      File(p.join(dir.path, 'profile.yaml')).writeAsStringSync(
        'preferredReasoningEffort: $preferredEffort\n',
      );
    }
  }

  writePersona('architect', architectPreferredEffort);
  writePersona('implementer', implementerPreferredEffort);
  writePersona('reviewer', reviewerPreferredEffort);

  File(p.join(botHomePath, 'src.txt')).writeAsStringSync('base\n');
  _runJjSync(
    botHomePath,
    const <String>['commit', '-m', '[genesis:default] init'],
  );
}

LlmDoneEvent _done({
  String content = 'ok',
  List<LlmToolCallSpec> toolCalls = const <LlmToolCallSpec>[],
}) =>
    makeLlmDoneEvent(content: content, toolCalls: toolCalls);

class _RecordingLlmDriver implements LlmDriver {
  _RecordingLlmDriver(
    this.providerId,
    this._onChat,
  );

  @override
  final LlmProviderId providerId;

  final Future<List<LlmStreamEvent>> Function(
    LlmChatRequest request,
    CancellationToken? cancelToken,
  ) _onChat;

  final List<LlmChatRequest> requests = <LlmChatRequest>[];

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    requests.add(request);
    final events = await _onChat(request, cancelToken);
    for (final e in events) {
      yield e;
    }
  }
}

typedef _StaticContextWindowSource = FixedContextWindowSource;

ActorSessionManager _createActorManager({
  KernelBootstrapConfig? Function(KernelBootstrapConfig baseConfig)?
      defaultCustomizeConfig,
  KernelBootstrap Function(KernelBootstrapConfig config)? bootstrapFactory,
}) {
  final repoLocks = JjRepositoryLockRegistry();
  final providerQueue = ProviderExecutionQueue();
  final scheduler = BackgroundJobScheduler(
    repoLockRegistry: repoLocks,
    providerQueue: providerQueue,
  );
  return ActorSessionManager(
    repoLockRegistry: repoLocks,
    providerQueue: providerQueue,
    jobScheduler: scheduler,
    defaultCustomizeConfig: defaultCustomizeConfig,
    bootstrapFactory: bootstrapFactory,
  );
}

void main() {
  group(
    '[D-1009] StackedTaskManager, BoardCoordinator, sys_dispatch_card, AgentPrompts',
    () {
      late Directory tempRoot;

      setUp(() {
        tempRoot = Directory.systemTemp.createTempSync('wp3_effort_d1009_');
      });

      tearDown(() => safeDeleteDir(tempRoot));

      test(
        'StackedTaskManager createTask/focusTask validates, updates, clears, and syncs assignedReasoningEffort to BoardCard',
        () async {
          final repoDir = p.join(tempRoot.path, 'repo_stack');
          _initJjRepo(repoDir);

          final coordinator = BoardCoordinator(
            defaultTargetWorkspaceDir: repoDir,
          );
          final manager = coordinator.stackedTaskManager;
          addTearDown(coordinator.dispose);

          // Invalid effort fails closed
          final badCreate = await manager.createTask(
            title: 'Bad task',
            reasoningEffort: 'mega_brain',
          );
          expect(badCreate.ok, isFalse);
          expect(badCreate.error!.code, equals(SyscallErrorCode.einval));
          expect(badCreate.error!.reason, equals('INVALID_REASONING_EFFORT'));

          // Valid create syncs to BoardCard
          final created = await manager.createTask(
            taskId: 'task_effort_1',
            title: 'Effort task',
            reasoningEffort: 'high',
          );
          expect(created.ok, isTrue);
          expect(
            (created.value!['task'] as Map)['assignedReasoningEffort'],
            equals('high'),
          );
          expect(
            coordinator.getCard('task_effort_1')?.assignedReasoningEffort,
            equals(ReasoningEffort.high),
          );

          // focusTask with invalid effort has zero partial mutation on state/model
          final badFocus = await manager.focusTask(
            taskId: 'task_effort_1',
            state: 'running',
            reasoningEffort: 'bogus',
            hasReasoningEffort: true,
          );
          expect(badFocus.ok, isFalse);
          expect(badFocus.error!.reason, equals('INVALID_REASONING_EFFORT'));
          expect(
            manager.getTask('task_effort_1')!.state,
            equals(StackedTaskState.todo),
          );

          // focusTask with 'default' clears assignedReasoningEffort and syncs to BoardCard
          final cleared = await manager.focusTask(
            taskId: 'task_effort_1',
            reasoningEffort: 'default',
            hasReasoningEffort: true,
          );
          expect(cleared.ok, isTrue);
          expect(
            (cleared.value!['task'] as Map)
                .containsKey('assignedReasoningEffort'),
            isFalse,
          );
          expect(
            coordinator.getCard('task_effort_1')?.assignedReasoningEffort,
            isNull,
          );

          final schema = StackedTaskManager.buildToolSchema();
          final props = schema.parametersJsonSchema['properties'] as Map;
          expect(props.containsKey('reasoningEffort'), isTrue);
        },
      );

      test(
        'BoardCoordinator propagates card.assignedReasoningEffort in implement and resume while review resolves reviewer own preferredReasoningEffort ([D-1009], [D-1503])',
        () async {
          final botHome = p.join(tempRoot.path, 'bot_home_board');
          _initBotHome(
            botHome,
            implementerPreferredEffort: 'low',
            reviewerPreferredEffort: 'minimal',
          );

          final turnEfforts = <(String, ReasoningEffort?)>[];
          var implStep = 0;
          var reviewStep = 0;

          final driver = _RecordingLlmDriver(
            LlmProviderId.localOllama,
            (req, _) async {
              final joined = req.prompt.messages
                  .map((ProjectedMessage m) => m.content)
                  .join('\n');
              if (implStep >= 2 &&
                  (joined.contains('Review') || joined.contains('reviewer'))) {
                reviewStep += 1;
                if (reviewStep == 1) {
                  turnEfforts.add(('review', req.reasoningEffort));
                  return <LlmStreamEvent>[
                    _done(
                      toolCalls: <LlmToolCallSpec>[
                        LlmToolCallSpec(
                          id: 'rev_done_1',
                          name: 'sys_board_transition',
                          arguments: const <String, dynamic>{
                            'cardId': 'card_eff_1',
                            'toState': 'done',
                            'comment': 'Review approved.',
                          },
                        ),
                      ],
                    ),
                  ];
                }
                return <LlmStreamEvent>[_done(content: 'Review approved.')];
              }
              implStep += 1;
              if (implStep == 1) {
                turnEfforts.add(('implement', req.reasoningEffort));
                return <LlmStreamEvent>[
                  _done(
                    toolCalls: <LlmToolCallSpec>[
                      LlmToolCallSpec(
                        id: 'ask1',
                        name: 'sys_request_input',
                        arguments: const <String, dynamic>{
                          'question': 'Need confirmation?',
                          'contextSummary': 'Confirming before finalizing card.',
                          'options': <String>['Yes', 'No'],
                        },
                      ),
                    ],
                  ),
                ];
              }
              turnEfforts.add(('resume_suspended', req.reasoningEffort));
              return <LlmStreamEvent>[
                _done(content: 'Implementation finished.'),
              ];
            },
          );

          late final BoardCoordinator coordinator;
          final actorManager = _createActorManager(
            defaultCustomizeConfig: (base) => base.copyWith(
              startupModel: 'local-ollama/gemma4:12b',
              enableStructuredStopSyscalls: true,
            ),
            bootstrapFactory: (cfg) => KernelBootstrap.create(
              KanbanSystemService.applyContributionToConfig(
                cfg.copyWith(
                  enableStructuredStopSyscalls: true,
                  llmDrivers: <LlmProviderId, LlmDriver>{
                    LlmProviderId.localOllama: driver,
                  },
                  contextWindowSource: _StaticContextWindowSource(),
                ),
                boardCoordinatorProvider: () => coordinator,
              ),
            ),
          );
          coordinator = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: botHome,
            actorSessionManager: actorManager,
          );
          addTearDown(() async {
            await coordinator.dispose();
            await actorManager.dispose();
          });

          final createRes = await coordinator.createCard(
            cardId: 'card_eff_1',
            title: 'Effort Propagation Card',
            description:
                'Verify card effort across implement, resume, and review.',
            acceptanceCriteria: 'All turns use xhigh.',
            assigneePersonaId: 'implementer',
            reviewerPersonaId: 'reviewer',
            assignedReasoningEffort: 'xhigh',
            autoStart: true,
          );
          expect(createRes.ok, isTrue);
          expect(
            createRes.value!.assignedReasoningEffort,
            equals(ReasoningEffort.xhigh),
          );

          await coordinator.waitForIdle(timeout: const Duration(seconds: 20));
          expect(
            coordinator.getCard('card_eff_1')!.state,
            equals(BoardCardState.needsInput),
          );
          expect(turnEfforts, contains(('implement', ReasoningEffort.xhigh)));

          // Answer pending input -> triggers _executeResumeAfterAnswer (session.isSuspended == true branch!)
          final ansRes = await coordinator.answerCardInput(
            cardId: 'card_eff_1',
            answerText: 'Proceed with Yes',
            selectedOption: 'Yes',
          );
          expect(ansRes.ok, isTrue);

          await coordinator.waitForIdle(timeout: const Duration(seconds: 20));

          expect(
            turnEfforts,
            equals(<(String, ReasoningEffort?)>[
              ('implement', ReasoningEffort.xhigh),
              ('resume_suspended', ReasoningEffort.xhigh),
              ('review', ReasoningEffort.minimal),
            ]),
          );
          expect(
            coordinator.getCard('card_eff_1')!.state,
            equals(BoardCardState.done),
          );

          // Verify the non-suspended branch of _executeResumeAfterAnswer
          final nonSuspEfforts = <ReasoningEffort?>[];
          final driverNonSusp = _RecordingLlmDriver(
            LlmProviderId.localOllama,
            (req, _) async {
              nonSuspEfforts.add(req.reasoningEffort);
              return <LlmStreamEvent>[
                _done(content: 'Resumed without suspension'),
              ];
            },
          );
          late final BoardCoordinator coord2;
          final actorManager2 = _createActorManager(
            defaultCustomizeConfig: (base) => base.copyWith(
              startupModel: 'local-ollama/gemma4:12b',
            ),
            bootstrapFactory: (cfg) => KernelBootstrap.create(
              KanbanSystemService.applyContributionToConfig(
                cfg.copyWith(
                  llmDrivers: <LlmProviderId, LlmDriver>{
                    LlmProviderId.localOllama: driverNonSusp,
                  },
                  contextWindowSource: _StaticContextWindowSource(),
                ),
                boardCoordinatorProvider: () => coord2,
              ),
            ),
          );
          coord2 = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: botHome,
            actorSessionManager: actorManager2,
          );
          addTearDown(() async {
            await coord2.dispose();
            await actorManager2.dispose();
          });

          final c2 = await coord2.createCard(
            cardId: 'card_eff_nonsusp',
            title: 'Non-suspended resume',
            assigneePersonaId: 'implementer',
            assignedReasoningEffort: 'max',
            initialState: BoardCardState.inProgress,
          );
          expect(c2.ok, isTrue);
          final toNeeds = await coord2.transitionCard(
            cardId: 'card_eff_nonsusp',
            toState: BoardCardState.needsInput,
            actorType: BoardActorType.system,
            comment: 'Need human input',
            pendingInput: PendingInputPrompt(
              question: 'Guidance?',
              sessionKey: 'implementer::card:card_eff_nonsusp',
              requestedAtUtc: DateTime.now().toUtc().toIso8601String(),
            ),
          );
          expect(toNeeds.ok, isTrue);

          final ans2 = await coord2.answerCardInput(
            cardId: 'card_eff_nonsusp',
            answerText: 'Continue',
          );
          expect(ans2.ok, isTrue);
          await coord2.waitForIdle(timeout: const Duration(seconds: 20));
          expect(nonSuspEfforts, equals(<ReasoningEffort?>[ReasoningEffort.max]));
        },
      );

      test(
        'sys_dispatch_card validates and propagates assignedReasoningEffort; AgentPrompts preserves prefix & sorted tool schemas',
        () async {
          final botHome = p.join(tempRoot.path, 'bot_home_dispatch');
          _initBotHome(botHome);

          final coordinator = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: botHome,
          );
          addTearDown(coordinator.dispose);

          final driver = _RecordingLlmDriver(
            LlmProviderId.localOllama,
            (req, _) async => <LlmStreamEvent>[_done()],
          );
          final bootstrap = KernelBootstrap.create(
            KanbanSystemService.applyContributionToConfig(
              KernelBootstrapConfig(
                workspaceHostRoot: botHome,
                agentHomeDir: botHome,
                personaId: 'default',
                startupModel: 'local-ollama/gemma4:12b',
                enableStage2Multiprocess: true,
                enableStage3Team: true,
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.localOllama: driver,
                },
                contextWindowSource: _StaticContextWindowSource(),
              ),
              boardCoordinatorProvider: () => coordinator,
            ),
          );
          addTearDown(bootstrap.dispose);

          final ctx = SyscallContext(
            pid: bootstrap.pcb.pid,
            capHandle: bootstrap.capHandle,
            sessionId: bootstrap.sessionId,
          );

          final bad = await bootstrap.syscallGate.invoke(
            ctx,
            SyscallRequest(
              name: sysDispatchCardName,
              args: const <String, dynamic>{
                'title': 'Bad effort card',
                'description': 'desc',
                'acceptanceCriteria': 'ac',
                'assigneePersonaId': 'implementer',
                'assignedReasoningEffort': 'super_duper',
                'autoStart': false,
              },
            ),
          );
          expect(bad.ok, isFalse);
          expect(bad.error!.code, equals(SyscallErrorCode.einval));
          expect(bad.error!.reason, equals('INVALID_REASONING_EFFORT'));

          final good = await bootstrap.syscallGate.invoke(
            ctx,
            SyscallRequest(
              name: sysDispatchCardName,
              args: const <String, dynamic>{
                'cardId': 'disp_eff_1',
                'title': 'Good effort card',
                'description': 'desc',
                'acceptanceCriteria': 'ac',
                'assigneePersonaId': 'implementer',
                'assignedReasoningEffort': 'medium',
                'autoStart': false,
              },
            ),
          );
          expect(good.ok, isTrue);
          expect(
            coordinator.getCard('disp_eff_1')?.assignedReasoningEffort,
            equals(ReasoningEffort.medium),
          );

          expect(
            AgentPrompts.leadStage2Instruction,
            contains('reasoningEffort'),
          );
          expect(
            AgentPrompts.leadStage3Instruction,
            contains('reasoningEffort'),
          );
          final toolNames = bootstrap.pcb.memory.systemSegment.pinned.tools
              .map((t) => t.name)
              .toList();
          final sortedNames = List<String>.from(toolNames)..sort();
          expect(toolNames, equals(sortedNames));
        },
      );
    },
  );
}
