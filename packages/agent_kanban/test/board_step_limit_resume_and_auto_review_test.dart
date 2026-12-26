import 'dart:async';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kanban/agent_kanban.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/runtime_test_support.dart';

const LlmUsageTelemetry _defaultUsage = LlmUsageTelemetry(
  promptTokens: 10,
  completionTokens: 5,
  cachedTokens: 0,
  costMicroUsd: 1,
  durationMs: 1,
);

LlmChatResponse _textResp(
  String text, {
  LlmUsageTelemetry usage = _defaultUsage,
}) =>
    LlmChatResponse(content: text, usage: usage);

LlmChatResponse _toolResp(
  List<LlmToolCallSpec> toolCalls, {
  String content = '',
  LlmUsageTelemetry usage = _defaultUsage,
}) =>
    LlmChatResponse(
      content: content,
      toolCalls: toolCalls,
      usage: usage,
      finishReason: 'tool_calls',
    );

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

void _initJjRepo(String dirPath, {String initialFile = 'README.md'}) {
  Directory(dirPath).createSync(recursive: true);
  _runJjSync(dirPath, const <String>['git', 'init', '--colocate', '.']);
  _runJjSync(
    dirPath,
    const <String>['config', 'set', '--repo', 'user.name', 'WP2 Test'],
  );
  _runJjSync(
    dirPath,
    const <String>['config', 'set', '--repo', 'user.email', 'wp2@example.com'],
  );
  File(p.join(dirPath, initialFile)).writeAsStringSync('# Initial\n');
  _runJjSync(dirPath, const <String>['commit', '-m', 'initial commit']);
}

void _initBotHomeWithPersonas(
  String botHomePath, {
  Map<String, String> profileYamls = const <String, String>{},
}) {
  _initJjRepo(botHomePath, initialFile: 'WORKSPACE.md');
  File(p.join(botHomePath, 'WORKSPACE.md')).writeAsStringSync('# Workspace\n');
  File(p.join(botHomePath, 'SOUL.md')).writeAsStringSync('# Soul\nRoot bot.\n');
  File(p.join(botHomePath, 'AGENTS.md')).writeAsStringSync('# Agents\n');
  File(p.join(botHomePath, 'MEMORY.md')).writeAsStringSync('# Memory\n');

  final personas = <String>{
    'implementer',
    'reviewer',
    'architect',
    ...profileYamls.keys,
  };
  for (final persona in personas) {
    final dir = Directory(p.join(botHomePath, 'profiles', persona))
      ..createSync(recursive: true);
    File(p.join(dir.path, 'SOUL.md'))
        .writeAsStringSync('# Soul\nPersona $persona.\n');
    final yaml = profileYamls[persona];
    if (yaml != null) {
      File(p.join(dir.path, 'profile.yaml')).writeAsStringSync(yaml);
    }
  }
  _runJjSync(
    botHomePath,
    const <String>['commit', '-m', '[genesis:default] init personas'],
  );
}

String _lastMessageContent(LlmChatRequest request) {
  if (request.prompt.messages.isEmpty) {
    return '';
  }
  return request.prompt.messages.last.content;
}

String _lastUserMessageContent(LlmChatRequest request) {
  for (final msg in request.prompt.messages.reversed) {
    if (msg.role == ProjectedRole.user) {
      return msg.content;
    }
  }
  return '';
}

String _allUserMessages(LlmChatRequest request) {
  return request.prompt.messages
      .where((m) => m.role == ProjectedRole.user)
      .map((m) => m.content)
      .join('\n');
}

class _RecordedLlmCall {
  const _RecordedLlmCall({
    required this.providerId,
    required this.model,
    required this.lastUserMessage,
  });

  final LlmProviderId providerId;
  final String model;
  final String lastUserMessage;
}

class _ScriptedRecordingDriver implements LlmDriver {
  _ScriptedRecordingDriver({
    required this.providerId,
    required this.handler,
    required this.recordedCalls,
  });

  @override
  final LlmProviderId providerId;

  final LlmChatResponse Function(
    LlmChatRequest request,
    int callNumber,
  ) handler;

  final List<_RecordedLlmCall> recordedCalls;
  int _count = 0;

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    _count += 1;
    recordedCalls.add(
      _RecordedLlmCall(
        providerId: providerId,
        model: request.model.canonicalId,
        lastUserMessage: _lastUserMessageContent(request),
      ),
    );
    yield LlmDoneEvent(handler(request, _count));
  }
}

void main() {
  group(
    'WP-2 REQ-02: 4-context model resolution & isolated WS parent .env ([D-1503])',
    () {
      late Directory tempRoot;
      late String botHome;
      late String targetRepo;

      setUp(() {
        tempRoot = Directory.systemTemp.createTempSync('fm_wp2_ctx_models_');
        botHome = p.normalize(p.join(tempRoot.path, 'bot_home'));
        targetRepo = p.normalize(p.join(tempRoot.path, 'target_repo'));
        _initBotHomeWithPersonas(
          botHome,
          profileYamls: const <String, String>{
            'architect': 'preferred_model: openai/gpt-arch\n',
            'implementer': 'preferred_model: openai/gpt-impl\n',
            'reviewer': 'preferred_model: openrouter/anthropic/claude-rev\n',
          },
        );
        _initJjRepo(targetRepo, initialFile: 'lib.dart');
        // Place cloud API keys ONLY in `<targetRepo>/.agent_os/.env` (NOT in botHome or ws-card-*).
        final envDir = Directory(p.join(targetRepo, '.agent_os'))
          ..createSync(recursive: true);
        File(p.join(envDir.path, '.env')).writeAsStringSync(
          'OPENAI_API_KEY=sk-test-openai-key\n'
          'OPENROUTER_API_KEY=sk-test-openrouter-key\n',
        );
      });

      tearDown(() => safeDeleteDir(tempRoot));

      test(
        'enforces 4-context model precedence (1on1 GUI > profile, Group profile-only, Card assignee profile via parent .env, Reviewer own profile without assignedModel leakage)',
        () async {
          final calls = <_RecordedLlmCall>[];
          final openAiDriver = _ScriptedRecordingDriver(
            providerId: LlmProviderId.openai,
            recordedCalls: calls,
            handler: (req, _) {
              final text = _lastMessageContent(req);
              if (text.contains('[Group Chat Round-Robin Check')) {
                return _textResp('[PASS]');
              }
              return _textResp('Completed implementation.');
            },
          );
          final openRouterDriver = _ScriptedRecordingDriver(
            providerId: LlmProviderId.openRouter,
            recordedCalls: calls,
            handler: (req, _) {
              final text = _lastMessageContent(req);
              if (text.contains('[Group Chat Round-Robin Check')) {
                return _textResp('[PASS]');
              }
              if (text.contains('# Independent Review Request:')) {
                final cardIdMatch = RegExp(r'Independent Review Request: (\S+)')
                    .firstMatch(text);
                final cardId = cardIdMatch?.group(1) ?? 'card_review_model';
                return _toolResp(
                  <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_rev_done',
                      name: 'sys_board_transition',
                      arguments: <String, dynamic>{
                        'cardId': cardId,
                        'toState': 'done',
                        'comment': 'Approved by independent reviewer model.',
                      },
                    ),
                  ],
                );
              }
              return _textResp('Reviewed.');
            },
          );
          final localDriver = _ScriptedRecordingDriver(
            providerId: LlmProviderId.localOllama,
            recordedCalls: calls,
            handler: (req, _) {
              final text = _lastMessageContent(req);
              if (text.contains('[Group Chat Round-Robin Check')) {
                return _textResp('[PASS]');
              }
              return _textResp('Local reply.');
            },
          );

          final llmDrivers = <LlmProviderId, LlmDriver>{
            LlmProviderId.openai: openAiDriver,
            LlmProviderId.openRouter: openRouterDriver,
            LlmProviderId.localOllama: localDriver,
          };

          final repoLock = JjRepositoryLockRegistry();
          final providerQueue = ProviderExecutionQueue();
          final actorManager = ActorSessionManager(
            providerQueue: providerQueue,
            repoLockRegistry: repoLock,
            defaultCustomizeConfig: (base) => base.copyWith(
              llmDrivers: llmDrivers,
              startupModel: 'local-ollama/cli-explicit:1b',
              startupFallbackModel: 'local-ollama/cli-default:1b',
              envLoader: LlmEnvLoader(
                sessionCwd: base.workspaceHostRoot,
                agentHomeDir: base.agentHomeDir,
                processEnvironment: const <String, String>{},
                currentDirectoryPath: tempRoot.path,
              ),
            ),
          );
          final coordinator = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: targetRepo,
            repoLockRegistry: repoLock,
            actorSessionManager: actorManager,
            resolvePubOffline: false,
          );
          addTearDown(() async {
            await coordinator.dispose();
            await actorManager.dispose();
          });

          // (1) 1on1 Chat: GUI selection overrides profile, clearSessionModel reverts to profile.
          final directOpen = await actorManager.openOrRestoreSession(
            cwd: targetRepo,
            agentHomeDir: botHome,
            personaId: 'architect',
            contextId: 'chat:direct:architect',
          );
          expect(directOpen.ok, isTrue, reason: '${directOpen.error}');
          final directSession = directOpen.value!.session;

          expect(
            directSession.bootstrap.modelResolver
                .setSessionModel('local-ollama/gui-override:7b')
                .ok,
            isTrue,
          );
          final turn1 = await actorManager.runPrompt(
            sessionId: directSession.sessionId,
            userInput: 'Hello 1on1 with GUI model',
          );
          expect(turn1.ok, isTrue, reason: '${turn1.error}');
          expect(calls.last.model, equals('local-ollama/gui-override:7b'));

          directSession.bootstrap.modelResolver.clearSessionModel();
          final turn2 = await actorManager.runPrompt(
            sessionId: directSession.sessionId,
            userInput: 'Hello 1on1 reverted to auto',
          );
          expect(turn2.ok, isTrue, reason: '${turn2.error}');
          expect(calls.last.model, equals('openai/gpt-arch'));

          // Re-set 1on1 GUI model to verify it does NOT leak into Group Chat.
          expect(
            directSession.bootstrap.modelResolver
                .setSessionModel('local-ollama/gui-override:7b')
                .ok,
            isTrue,
          );

          // (2) Group Chat session: uses each persona's profile model without 1on1 GUI leakage.
          calls.clear();
          final groupSessionRes = await actorManager.openOrRestoreSession(
            cwd: targetRepo,
            agentHomeDir: botHome,
            personaId: 'architect',
            contextId: ChatTimelineStore.groupStreamContextId,
          );
          expect(groupSessionRes.ok, isTrue, reason: '${groupSessionRes.error}');
          final groupTurn = await actorManager.runPrompt(
            sessionId: groupSessionRes.value!.session.sessionId,
            userInput: '@architect please review the plan',
          );
          expect(groupTurn.ok, isTrue, reason: '${groupTurn.error}');
          expect(
            calls.any((c) => c.model == 'local-ollama/gui-override:7b'),
            isFalse,
            reason: '1on1 GUI model must never leak into Group Chat',
          );
          expect(
            calls.first.model,
            equals('openai/gpt-arch'),
            reason: 'Group Chat speaker must use its own profile preferred_model',
          );

          // (3) Kanban Card without assignedModel: resolves Assignee profile via parent <targetRepo>/.agent_os/.env.
          calls.clear();
          final cardUnassignedRes = await coordinator.createCard(
            cardId: 'card_unassigned_model',
            title: 'Implement with profile model',
            assigneePersonaId: 'implementer',
            reviewerPersonaId: null,
            initialState: BoardCardState.ready,
            autoStart: true,
          );
          expect(cardUnassignedRes.ok, isTrue, reason: '${cardUnassignedRes.error}');
          await coordinator.waitForIdle(timeout: const Duration(seconds: 20));
          expect(
            calls.map((c) => c.model).toList(),
            equals(<String>['openai/gpt-impl']),
          );

          // (4) Kanban Card WITH explicit assignedModel: Assignee uses assignedModel,
          //     but Reviewer uses Reviewer's own profile model (NOT assignedModel).
          calls.clear();
          final cardAssignedRes = await coordinator.createCard(
            cardId: 'card_review_model',
            title: 'Assigned model must not leak to reviewer',
            assigneePersonaId: 'implementer',
            reviewerPersonaId: 'reviewer',
            assignedModel: 'local-ollama/card-custom:3b',
            initialState: BoardCardState.ready,
            autoStart: true,
          );
          expect(cardAssignedRes.ok, isTrue, reason: '${cardAssignedRes.error}');
          await coordinator.waitForIdle(timeout: const Duration(seconds: 20));

          final doneCard = coordinator.getCard('card_review_model')!;
          expect(doneCard.state, equals(BoardCardState.done));
          expect(calls.length, greaterThanOrEqualTo(2));
          expect(
            calls.first.model,
            equals('local-ollama/card-custom:3b'),
            reason: 'Implementer should honor card.assignedModel',
          );
          expect(
            calls[1].model,
            equals('openrouter/anthropic/claude-rev'),
            reason:
                'Reviewer must resolve its own profile preferred_model without inheriting card.assignedModel',
          );
        },
      );
    },
  );

  group(
    'WP-2 REQ-06: Non-destructive STEP_LIMIT_REACHED pause, one-action continue, Mode A restart & :review resume ([D-1505], [D-1507], [D-1508])',
    () {
      late Directory tempRoot;
      late String botHome;
      late String targetRepo;

      setUp(() {
        tempRoot = Directory.systemTemp.createTempSync('fm_wp2_step_limit_');
        botHome = p.normalize(p.join(tempRoot.path, 'bot_home'));
        targetRepo = p.normalize(p.join(tempRoot.path, 'target_repo'));
        _initBotHomeWithPersonas(botHome);
        _initJjRepo(targetRepo, initialFile: 'app.dart');
      });

      tearDown(() => safeDeleteDir(tempRoot));

      test(
        'Mode B/C pauses at STEP_LIMIT_REACHED preserving workspace files, distinguishes true CardBudget QUOTA_EXCEEDED, resumes with empty continueRun, and rejects duplicate resume with ECONFLICT',
        () async {
          var llmCalls = 0;
          final calls = <_RecordedLlmCall>[];
          final driver = _ScriptedRecordingDriver(
            providerId: LlmProviderId.localOllama,
            recordedCalls: calls,
            handler: (req, _) {
              llmCalls += 1;
              if (llmCalls == 1) {
                return _toolResp(
                  <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_write_partial',
                      name: 'sys_write_file',
                      arguments: <String, dynamic>{
                        'path': '/workspace/partial_work.txt',
                        'content': 'preserved checkpoint content\n',
                      },
                    ),
                  ],
                );
              }
              if (llmCalls == 2) {
                return _toolResp(
                  <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_read_partial',
                      name: 'sys_read_lines',
                      arguments: <String, dynamic>{
                        'path': '/workspace/partial_work.txt',
                        'startLine': 1,
                        'endLine': 10,
                      },
                    ),
                  ],
                );
              }
              return _textResp('Finished remaining work after continue.');
            },
          );

          final repoLock = JjRepositoryLockRegistry();
          final providerQueue = ProviderExecutionQueue();
          var kanbanMaxSteps = 2;
          final actorManager = ActorSessionManager(
            providerQueue: providerQueue,
            repoLockRegistry: repoLock,
            turnExecutionLimitsProvider: (session, {bool hasBoundTask = false}) {
              final steps = (hasBoundTask || session.lifecyclePolicy.executionCategory ==
            SessionExecutionCategory.autonomousTask)
                  ? kanbanMaxSteps
                  : 64;
              return (effectiveMaxSteps: steps, minSyscallsPerTurn: null);
            },
            defaultCustomizeConfig: (base) => base.copyWith(
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: driver,
              },
              maxStepsPerTurn: 64,
            ),
          );
          final notifications = <ChatTimelineEntry>[];
          final coordinator = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: targetRepo,
            repoLockRegistry: repoLock,
            actorSessionManager: actorManager,
            onChatNotification: notifications.add,
            resolvePubOffline: false,
          );
          addTearDown(() async {
            await coordinator.dispose();
            await actorManager.dispose();
          });

          final createRes = await coordinator.createCard(
            cardId: 'card_step_pause',
            title: 'Step limit checkpoint test',
            assigneePersonaId: 'implementer',
            reviewerPersonaId: null,
            originChatContextId: 'chat:direct:implementer',
            originPersonaId: 'implementer',
            initialState: BoardCardState.ready,
            autoStart: true,
          );
          expect(createRes.ok, isTrue, reason: '${createRes.error}');
          await coordinator.waitForIdle(timeout: const Duration(seconds: 20));
          await coordinator.chatNotificationBridge.waitForIdle();

          final pausedCard = coordinator.getCard('card_step_pause')!;
          expect(pausedCard.state, equals(BoardCardState.needsInput));
          expect(pausedCard.pendingInput, isNotNull);
          expect(pausedCard.pendingInput!.isStepLimitPause, isTrue);
          expect(
            pausedCard.pendingInput!.escalationReason,
            equals(PendingInputPrompt.reasonStepLimitReached),
          );
          expect(pausedCard.pendingInput!.options, equals(<String>['続けて']));
          expect(
            pausedCard.discussionLog.any(
              (e) =>
                  e.eventKind == BoardDiscussionEntry.eventKindStepLimitPaused,
            ),
            isTrue,
          );
          // Workspace artifact created before hitting step limit MUST be 100% preserved.
          final partialFile =
              File(p.join(pausedCard.workspaceRoot, 'partial_work.txt'));
          expect(partialFile.existsSync(), isTrue);
          expect(
            partialFile.readAsStringSync(),
            equals('preserved checkpoint content\n'),
          );
          expect(
            notifications.any(
              (n) =>
                  n.metadata['cardId'] == 'card_step_pause' &&
                  n.metadata['escalationReason'] ==
                      PendingInputPrompt.reasonStepLimitReached,
            ),
            isTrue,
          );

          // One-action continue with empty text succeeds and finishes to `review`.
          kanbanMaxSteps = 10;
          final resumeRes = await coordinator.answerCardInput(
            cardId: 'card_step_pause',
            answerText: '',
            continueRun: true,
            wait: true,
          );
          expect(resumeRes.ok, isTrue, reason: '${resumeRes.error}');
          await coordinator.waitForIdle(timeout: const Duration(seconds: 20));

          final afterResume = coordinator.getCard('card_step_pause')!;
          expect(afterResume.state, equals(BoardCardState.review));
          expect(
            afterResume.discussionLog.any(
              (e) =>
                  e.eventKind == BoardDiscussionEntry.eventKindResumedContinue,
            ),
            isTrue,
          );

          // Duplicate resume on non-`needs_input` card is rejected with ECONFLICT.
          final dupRes = await coordinator.answerCardInput(
            cardId: 'card_step_pause',
            answerText: '',
            continueRun: true,
          );
          expect(dupRes.ok, isFalse);
          expect(dupRes.error!.code, equals(SyscallErrorCode.econflict));
          expect(dupRes.error!.reason, equals('CARD_NOT_AWAITING_INPUT'));

          // True CardBudget exhaustion STILL classifies as QUOTA_EXCEEDED (not STEP_LIMIT_REACHED).
          final budgetDriver = _ScriptedRecordingDriver(
            providerId: LlmProviderId.localOllama,
            recordedCalls: calls,
            handler: (req, _) => _textResp(
              'Heavy call',
              usage: const LlmUsageTelemetry(
                promptTokens: 500,
                completionTokens: 200,
                cachedTokens: 0,
                costMicroUsd: 1000,
                durationMs: 10,
              ),
            ),
          );
          actorManager.defaultCustomizeConfig = (base) => base.copyWith(
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.localOllama: budgetDriver,
                },
                maxStepsPerTurn: 10,
              );
          final budgetCardRes = await coordinator.createCard(
            cardId: 'card_true_quota',
            title: 'True budget exceeded',
            assigneePersonaId: 'implementer',
            budget: const CardBudget(maxTotalTokens: 100),
            initialState: BoardCardState.ready,
            autoStart: true,
          );
          expect(budgetCardRes.ok, isTrue);
          await coordinator.waitForIdle(timeout: const Duration(seconds: 20));
          final quotaCard = coordinator.getCard('card_true_quota')!;
          expect(quotaCard.state, equals(BoardCardState.needsInput));
          expect(
            quotaCard.pendingInput!.escalationReason,
            equals(PendingInputPrompt.reasonQuotaExceeded),
          );
        },
      );

      test(
        'Mode A TaskBoundTurnRunner saves ws-task-* workspaceBinding BEFORE PCB restore and preserves isolated root across simulated daemon restart',
        () async {
          var stepCall = 0;
          final calls = <_RecordedLlmCall>[];
          final driver = _ScriptedRecordingDriver(
            providerId: LlmProviderId.localOllama,
            recordedCalls: calls,
            handler: (req, _) {
              stepCall += 1;
              if (stepCall == 1) {
                return _toolResp(
                  <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_mode_a_write',
                      name: 'sys_write_file',
                      arguments: <String, dynamic>{
                        'path': '/workspace/mode_a_step1.txt',
                        'content': 'isolated ws-task content\n',
                      },
                    ),
                  ],
                );
              }
              if (stepCall == 2) {
                return _toolResp(
                  <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_mode_a_read',
                      name: 'sys_read_lines',
                      arguments: <String, dynamic>{
                        'path': '/workspace/mode_a_step1.txt',
                        'startLine': 1,
                        'endLine': 5,
                      },
                    ),
                  ],
                );
              }
              return _textResp('Completed after restart.');
            },
          );

          final repoLock1 = JjRepositoryLockRegistry();
          final queue1 = ProviderExecutionQueue();
          final coord1 = BoardCoordinator(
            defaultTargetWorkspaceDir: targetRepo,
            repoLockRegistry: repoLock1,
            resolvePubOffline: false,
          );
          final manager1 = ActorSessionManager(
            providerQueue: queue1,
            repoLockRegistry: repoLock1,
            turnExecutionLimitsProvider: (session, {bool hasBoundTask = false}) {
              return (
                effectiveMaxSteps:
                    (hasBoundTask || session.lifecyclePolicy.executionCategory ==
            SessionExecutionCategory.autonomousTask) ? 2 : 64,
                minSyscallsPerTurn: null,
              );
            },
            defaultCustomizeConfig: (base) =>
                KanbanSystemService.applyContributionToConfig(
              base.copyWith(
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.localOllama: driver,
                },
                maxStepsPerTurn: 64,
              ),
              boardCoordinatorProvider: () => coord1,
              stackedTaskManagerProvider: () => coord1.stackedTaskManager,
            ),
          );
          coord1.attachRuntime(actorSessionManager: manager1);

          final cardRes = await coord1.createCard(
            cardId: 'card_mode_a_pause',
            title: 'Mode A step limit task',
            initialState: BoardCardState.ready,
          );
          expect(cardRes.ok, isTrue, reason: '${cardRes.error}');
          final taskWsRoot = cardRes.value!.workspaceRoot;

          final primaryOpen = await manager1.openOrRestoreSession(
            cwd: targetRepo,
            contextId: 'chat:direct:mode_a',
          );
          expect(primaryOpen.ok, isTrue, reason: '${primaryOpen.error}');
          final primarySession = primaryOpen.value!.session;

          final runner = TaskBoundTurnRunner(
            actorManager: manager1,
            boardCoordinatorProvider: (_) => coord1,
            stackedTaskManagerProvider: (_) => coord1.stackedTaskManager,
            ledgerProvider: (_) => coord1.ledger,
          );
          final turnRes = await runner.runTurn(
            session: primarySession,
            userInput: 'Do isolated Mode A work',
            taskId: 'card_mode_a_pause',
          );
          expect(turnRes.ok, isTrue, reason: '${turnRes.error}');

          // Primary chat session PCB must be restored to main repo, and card paused at STEP_LIMIT_REACHED.
          expect(primarySession.bootstrap.pcb.jjWorkspaceRoot, isNull);
          final pausedModeA = coord1.getCard('card_mode_a_pause')!;
          expect(pausedModeA.state, equals(BoardCardState.needsInput));
          expect(pausedModeA.pendingInput!.isStepLimitPause, isTrue);
          expect(
            File(p.join(taskWsRoot, 'mode_a_step1.txt')).existsSync(),
            isTrue,
          );
          expect(
            File(p.join(targetRepo, 'mode_a_step1.txt')).existsSync(),
            isFalse,
            reason: 'Main repository must remain unpolluted',
          );

          // Dispose daemon 1 completely to simulate daemon restart.
          await coord1.dispose();
          await manager1.dispose();

          // Daemon 2: restore board and resume from snapshot via `openOrRestoreSession`.
          final repoLock2 = JjRepositoryLockRegistry();
          final queue2 = ProviderExecutionQueue();
          final coord2 = BoardCoordinator(
            defaultTargetWorkspaceDir: targetRepo,
            repoLockRegistry: repoLock2,
            resolvePubOffline: false,
          );
          final manager2 = ActorSessionManager(
            providerQueue: queue2,
            repoLockRegistry: repoLock2,
            defaultCustomizeConfig: (base) =>
                KanbanSystemService.applyContributionToConfig(
              base.copyWith(
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.localOllama: _ScriptedRecordingDriver(
                    providerId: LlmProviderId.localOllama,
                    recordedCalls: calls,
                    handler: (_, _) => _textResp('Completed after restart.'),
                  ),
                },
                maxStepsPerTurn: 10,
              ),
              boardCoordinatorProvider: () => coord2,
              stackedTaskManagerProvider: () => coord2.stackedTaskManager,
            ),
          );
          coord2.attachRuntime(actorSessionManager: manager2);
          addTearDown(() async {
            await coord2.dispose();
            await manager2.dispose();
          });

          await coord2.restoreAndReconcile();
          final restoredCard = coord2.getCard('card_mode_a_pause')!;
          expect(restoredCard.state, equals(BoardCardState.needsInput));
          expect(restoredCard.pendingInput!.isStepLimitPause, isTrue);

          final resumeTarget = resolveCardResumeTarget(
            card: restoredCard,
            agentHomeDir: null,
          );
          final restoredSessionRes = await manager2.openOrRestoreSession(
            cwd: resumeTarget.cwd,
            agentHomeDir: null,
            contextId: resumeTarget.contextId,
            resume: true,
          );
          expect(
            restoredSessionRes.ok,
            isTrue,
            reason: '${restoredSessionRes.error}',
          );
          expect(restoredSessionRes.value!.restored, isTrue);
          // Critical RV-004 invariant: restored PCB MUST remain bound to isolated task workspace.
          expect(
            HostPathUtils.pathsEqual(
              restoredSessionRes.value!.session.bootstrap.pcb.jjWorkspaceRoot!,
              taskWsRoot,
              makeAbsolute: true,
            ),
            isTrue,
            reason:
                'Restored Mode A session must retain isolated ws-task-* root',
          );
          expect(
            HostPathUtils.pathsEqual(
              restoredSessionRes.value!.session.bootstrap.workspaceHostRoot,
              taskWsRoot,
              makeAbsolute: true,
            ),
            isTrue,
          );

          final continueRes = await coord2.answerCardInput(
            cardId: 'card_mode_a_pause',
            continueRun: true,
            wait: true,
          );
          expect(continueRes.ok, isTrue, reason: '${continueRes.error}');
          expect(
            coord2.getCard('card_mode_a_pause')!.state,
            equals(BoardCardState.review),
          );
        },
      );

      test(
        ':review session paused at STEP_LIMIT_REACHED resumes under reviewer in BoardCardState.review and completes sys_board_transition(done) without INVALID_BOARD_TRANSITION',
        () async {
          var revCalls = 0;
          final calls = <_RecordedLlmCall>[];
          final driver = _ScriptedRecordingDriver(
            providerId: LlmProviderId.localOllama,
            recordedCalls: calls,
            handler: (req, _) {
              revCalls += 1;
              if (revCalls == 1) {
                return _toolResp(
                  <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_rev_read1',
                      name: 'sys_read_lines',
                      arguments: <String, dynamic>{
                        'path': '/workspace/app.dart',
                        'startLine': 1,
                        'endLine': 5,
                      },
                    ),
                  ],
                );
              }
              if (revCalls == 2) {
                return _toolResp(
                  <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_rev_read2',
                      name: 'sys_read_lines',
                      arguments: <String, dynamic>{
                        'path': '/workspace/app.dart',
                        'startLine': 1,
                        'endLine': 5,
                      },
                    ),
                  ],
                );
              }
              if (revCalls == 3) {
                return _toolResp(
                  <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_rev_approve',
                      name: 'sys_board_transition',
                      arguments: <String, dynamic>{
                        'cardId': 'card_rev_step_pause',
                        'toState': 'done',
                        'comment': 'Approved after continuing review.',
                      },
                    ),
                  ],
                );
              }
              return _textResp('Review done.');
            },
          );

          final repoLock = JjRepositoryLockRegistry();
          final providerQueue = ProviderExecutionQueue();
          var kanbanMaxSteps = 2;
          final actorManager = ActorSessionManager(
            providerQueue: providerQueue,
            repoLockRegistry: repoLock,
            turnExecutionLimitsProvider: (session, {bool hasBoundTask = false}) {
              return (
                effectiveMaxSteps:
                    (hasBoundTask || session.lifecyclePolicy.executionCategory ==
            SessionExecutionCategory.autonomousTask)
                        ? kanbanMaxSteps
                        : 64,
                minSyscallsPerTurn: null,
              );
            },
            defaultCustomizeConfig: (base) => base.copyWith(
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: driver,
              },
              maxStepsPerTurn: 64,
            ),
          );
          final coordinator = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: targetRepo,
            repoLockRegistry: repoLock,
            actorSessionManager: actorManager,
            resolvePubOffline: false,
          );
          addTearDown(() async {
            await coordinator.dispose();
            await actorManager.dispose();
          });

          final createRes = await coordinator.createCard(
            cardId: 'card_rev_step_pause',
            title: 'Review step limit pause & resume',
            assigneePersonaId: 'implementer',
            reviewerPersonaId: 'reviewer',
            initialState: BoardCardState.review,
          );
          expect(createRes.ok, isTrue);
          await coordinator.recordImplementer(
            'card_rev_step_pause',
            'implementer',
          );

          final observedEvents = <BoardEvent>[];
          coordinator.events.listen(observedEvents.add);

          final trigRes = await coordinator.triggerCardReview(
            cardId: 'card_rev_step_pause',
            wait: true,
          );
          expect(trigRes.ok, isTrue, reason: '${trigRes.error}');
          await coordinator.waitForIdle(timeout: const Duration(seconds: 20));

          final paused = coordinator.getCard('card_rev_step_pause')!;
          expect(paused.state, equals(BoardCardState.needsInput));
          expect(paused.pendingInput!.isStepLimitPause, isTrue);
          expect(
            paused.pendingInput!.sessionKey,
            equals('reviewer::card:card_rev_step_pause:review'),
          );

          final target = resolveCardResumeTarget(
            card: paused,
            agentHomeDir: botHome,
          );
          expect(target.personaId, equals('reviewer'));
          expect(target.contextId, equals('card:card_rev_step_pause:review'));

          kanbanMaxSteps = 10;
          final contRes = await coordinator.answerCardInput(
            cardId: 'card_rev_step_pause',
            answerText: '',
            continueRun: true,
            wait: true,
          );
          expect(contRes.ok, isTrue, reason: '${contRes.error}');
          await coordinator.waitForIdle(timeout: const Duration(seconds: 20));

          final finished = coordinator.getCard('card_rev_step_pause')!;
          expect(finished.state, equals(BoardCardState.done));
          expect(
            observedEvents.any(
              (e) =>
                  e.kind == BoardEventKind.cardTransitioned &&
                  e.fromState == BoardCardState.needsInput &&
                  e.toState == BoardCardState.review &&
                  e.runPhase == 'review' &&
                  e.personaId == 'reviewer',
            ),
            isTrue,
          );
        },
      );
    },
  );

  group(
    'WP-2 REQ-07: Auto-review write guard, rework loop, 1x reminder, fallback persistence, SoD & manual trigger ([D-1509]..[D-1512])',
    () {
      late Directory tempRoot;
      late String botHome;
      late String targetRepo;

      setUp(() {
        tempRoot = Directory.systemTemp.createTempSync('fm_wp2_auto_review_');
        botHome = p.normalize(p.join(tempRoot.path, 'bot_home'));
        targetRepo = p.normalize(p.join(tempRoot.path, 'target_repo'));
        _initBotHomeWithPersonas(botHome);
        _initJjRepo(targetRepo, initialFile: 'main.dart');
      });

      tearDown(() => safeDeleteDir(tempRoot));

      test(
        'blocks reviewer direct source write with REVIEW_SESSION_READ_ONLY, prevents implementer pollution, approves to done, and delivers comment in discussionLog & chat notification',
        () async {
          var step = 0;
          final calls = <_RecordedLlmCall>[];
          final driver = _ScriptedRecordingDriver(
            providerId: LlmProviderId.localOllama,
            recordedCalls: calls,
            handler: (req, _) {
              step += 1;
              if (step == 1) {
                return _toolResp(
                  <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_rev_illegal_write',
                      name: 'sys_write_file',
                      arguments: <String, dynamic>{
                        'path': '/workspace/main.dart',
                        'content': '// illegally edited by reviewer\n',
                      },
                    ),
                  ],
                );
              }
              if (step == 2) {
                final toolFeedback = _lastMessageContent(req);
                expect(toolFeedback, contains('REVIEW_SESSION_READ_ONLY'));
                return _toolResp(
                  <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_rev_done',
                      name: 'sys_board_transition',
                      arguments: <String, dynamic>{
                        'cardId': 'card_rev_guard',
                        'toState': 'done',
                        'comment': 'Verified tests & code quality; LGTM.',
                      },
                    ),
                  ],
                );
              }
              return _textResp('Done.');
            },
          );

          final repoLock = JjRepositoryLockRegistry();
          final queue = ProviderExecutionQueue();
          final actorManager = ActorSessionManager(
            providerQueue: queue,
            repoLockRegistry: repoLock,
            defaultCustomizeConfig: (base) => base.copyWith(
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: driver,
              },
            ),
          );
          final coordinator = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: targetRepo,
            repoLockRegistry: repoLock,
            actorSessionManager: actorManager,
            resolvePubOffline: false,
          );
          addTearDown(() async {
            await coordinator.dispose();
            await actorManager.dispose();
          });

          final notifications = <ChatTimelineEntry>[];
          coordinator.chatNotifications.listen(notifications.add);

          await coordinator.createCard(
            cardId: 'card_rev_guard',
            title: 'Review write guard test',
            assigneePersonaId: 'implementer',
            reviewerPersonaId: 'reviewer',
            originChatContextId: 'chat:direct:implementer',
            originPersonaId: 'implementer',
            initialState: BoardCardState.review,
          );
          await coordinator.recordImplementer('card_rev_guard', 'implementer');

          final res = await coordinator.triggerCardReview(
            cardId: 'card_rev_guard',
            wait: true,
          );
          expect(res.ok, isTrue, reason: '${res.error}');
          await coordinator.waitForIdle(timeout: const Duration(seconds: 20));
          await coordinator.chatNotificationBridge.waitForIdle();

          final doneCard = coordinator.getCard('card_rev_guard')!;
          expect(doneCard.state, equals(BoardCardState.done));
          expect(doneCard.hasImplementer('reviewer'), isFalse);
          expect(
            doneCard.discussionLog.any(
              (e) => e.message.contains('Verified tests & code quality; LGTM.'),
            ),
            isTrue,
          );
          expect(
            notifications.any(
              (n) =>
                  n.metadata['toState'] == 'done' &&
                  (n.metadata['reviewComment'] as String? ?? '')
                      .contains('Verified tests & code quality; LGTM.') &&
                  n.text.contains('Verified tests & code quality; LGTM.'),
            ),
            isTrue,
          );
        },
      );

      test(
        'rework cycle (review -> in_progress -> auto re-implement -> re-review -> done) persists rework feedback in chat notification',
        () async {
          var reviewTurn = 0;
          var implTurn = 0;
          final calls = <_RecordedLlmCall>[];
          final driver = _ScriptedRecordingDriver(
            providerId: LlmProviderId.localOllama,
            recordedCalls: calls,
            handler: (req, _) {
              final allUser = _allUserMessages(req);
              if (allUser.contains('# Independent Review Request:')) {
                reviewTurn += 1;
                if (reviewTurn == 1) {
                  return _toolResp(
                    <LlmToolCallSpec>[
                      LlmToolCallSpec(
                        id: 'tc_rework',
                        name: 'sys_board_transition',
                        arguments: <String, dynamic>{
                          'cardId': 'card_rework_cycle',
                          'toState': 'in_progress',
                          'comment': 'Missing null check in parser.',
                        },
                      ),
                    ],
                  );
                }
                if (reviewTurn == 2) {
                  return _textResp('Sent back for rework.');
                }
                if (reviewTurn == 3) {
                  return _toolResp(
                    <LlmToolCallSpec>[
                      LlmToolCallSpec(
                        id: 'tc_approve_2',
                        name: 'sys_board_transition',
                        arguments: <String, dynamic>{
                          'cardId': 'card_rework_cycle',
                          'toState': 'done',
                          'comment': 'Null check verified; approved.',
                        },
                      ),
                    ],
                  );
                }
                return _textResp('Approved.');
              }
              implTurn += 1;
              return _textResp('Implementation pass #$implTurn.');
            },
          );

          final repoLock = JjRepositoryLockRegistry();
          final queue = ProviderExecutionQueue();
          final actorManager = ActorSessionManager(
            providerQueue: queue,
            repoLockRegistry: repoLock,
            defaultCustomizeConfig: (base) => base.copyWith(
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: driver,
              },
            ),
          );
          final notifications = <ChatTimelineEntry>[];
          final coordinator = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: targetRepo,
            repoLockRegistry: repoLock,
            actorSessionManager: actorManager,
            onChatNotification: notifications.add,
            resolvePubOffline: false,
          );
          addTearDown(() async {
            await coordinator.dispose();
            await actorManager.dispose();
          });

          await coordinator.createCard(
            cardId: 'card_rework_cycle',
            title: 'Rework round-trip test',
            assigneePersonaId: 'implementer',
            reviewerPersonaId: 'reviewer',
            originChatContextId: 'chat:direct:implementer',
            originPersonaId: 'implementer',
            initialState: BoardCardState.ready,
            autoStart: true,
          );
          await coordinator.waitForIdle(timeout: const Duration(seconds: 20));
          await coordinator.chatNotificationBridge.waitForIdle();

          final finalCard = coordinator.getCard('card_rework_cycle')!;
          expect(finalCard.state, equals(BoardCardState.done));
          expect(finalCard.reworkCount, equals(1));
          expect(implTurn, equals(2));
          expect(
            notifications.any(
              (n) =>
                  n.metadata['fromState'] == 'review' &&
                  n.metadata['toState'] == 'in_progress' &&
                  (n.metadata['reviewComment'] as String? ?? '')
                      .contains('Missing null check in parser.'),
            ),
            isTrue,
          );
        },
      );

      test(
        'text-only review triggers exactly 1 reminder; when still untransitioned, preserves full findings in discussionLog & chat notification with AUTO_REVIEW_DECISION_PENDING',
        () async {
          var turnCount = 0;
          final calls = <_RecordedLlmCall>[];
          final driver = _ScriptedRecordingDriver(
            providerId: LlmProviderId.localOllama,
            recordedCalls: calls,
            handler: (req, _) {
              turnCount += 1;
              if (turnCount == 1) {
                return _textResp('Findings: edge case X needs attention.');
              }
              return _textResp('Still unable to call transition tool.');
            },
          );

          final repoLock = JjRepositoryLockRegistry();
          final queue = ProviderExecutionQueue();
          final actorManager = ActorSessionManager(
            providerQueue: queue,
            repoLockRegistry: repoLock,
            defaultCustomizeConfig: (base) => base.copyWith(
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: driver,
              },
            ),
          );
          final coordinator = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: targetRepo,
            repoLockRegistry: repoLock,
            actorSessionManager: actorManager,
            resolvePubOffline: false,
          );
          addTearDown(() async {
            await coordinator.dispose();
            await actorManager.dispose();
          });

          final notifications = <ChatTimelineEntry>[];
          coordinator.chatNotifications.listen(notifications.add);

          await coordinator.createCard(
            cardId: 'card_rev_fallback',
            title: 'Untransitioned review fallback',
            assigneePersonaId: 'implementer',
            reviewerPersonaId: 'reviewer',
            originChatContextId: 'chat:direct:implementer',
            originPersonaId: 'implementer',
            initialState: BoardCardState.review,
          );
          await coordinator.recordImplementer(
            'card_rev_fallback',
            'implementer',
          );

          final trigRes = await coordinator.triggerCardReview(
            cardId: 'card_rev_fallback',
            wait: true,
          );
          expect(trigRes.ok, isTrue, reason: '${trigRes.error}');
          await coordinator.waitForIdle(timeout: const Duration(seconds: 20));
          await coordinator.chatNotificationBridge.waitForIdle();

          // Exactly 2 turns: initial review + 1 reminder.
          expect(turnCount, equals(2));
          expect(
            calls[1].lastUserMessage,
            contains('kanban_board_transition'),
          );

          final pendingCard = coordinator.getCard('card_rev_fallback')!;
          expect(pendingCard.state, equals(BoardCardState.review));
          expect(
            pendingCard.diagnosticReason,
            equals(BoardCard.diagnosticAutoReviewDecisionPending),
          );
          final fallbackEntry = pendingCard.discussionLog.last;
          expect(
            fallbackEntry.eventKind,
            equals(BoardDiscussionEntry.eventKindReviewFindingsPending),
          );
          expect(
            fallbackEntry.message,
            contains('Findings: edge case X needs attention.'),
          );
          expect(
            fallbackEntry.message,
            contains('Still unable to call transition tool.'),
          );
          expect(
            notifications.any(
              (n) =>
                  n.metadata['cardId'] == 'card_rev_fallback' &&
                  n.metadata['latestDiscussionEventKind'] ==
                      BoardDiscussionEntry.eventKindReviewFindingsPending &&
                  n.text.contains('Findings: edge case X needs attention.'),
            ),
            isTrue,
          );
        },
      );

      test(
        'enforces true Segregation of Duties (card.hasImplementer) and triggerCardReview validation guards',
        () async {
          final repoLock = JjRepositoryLockRegistry();
          final coordinator = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: targetRepo,
            repoLockRegistry: repoLock,
            resolvePubOffline: false,
          );
          addTearDown(() async {
            await coordinator.dispose();
          });

          await coordinator.createCard(
            cardId: 'card_sod_trigger',
            title: 'SoD & triggerCardReview validation',
            assigneePersonaId: 'implementer',
            reviewerPersonaId: 'reviewer',
            initialState: BoardCardState.ready,
          );
          await coordinator.recordImplementer('card_sod_trigger', 'implementer');

          // Non-review state -> ECONFLICT: CARD_NOT_IN_REVIEW
          final notInReview = await coordinator.triggerCardReview(
            cardId: 'card_sod_trigger',
          );
          expect(notInReview.ok, isFalse);
          expect(notInReview.error!.code, equals(SyscallErrorCode.econflict));
          expect(notInReview.error!.reason, equals('CARD_NOT_IN_REVIEW'));

          // Move to review
          await coordinator.transitionCard(
            cardId: 'card_sod_trigger',
            toState: BoardCardState.inProgress,
            actorType: BoardActorType.human,
          );
          await coordinator.transitionCard(
            cardId: 'card_sod_trigger',
            toState: BoardCardState.review,
            actorType: BoardActorType.human,
          );

          // Same implementer as reviewer -> EPERM: SEGREGATION_OF_DUTIES_VIOLATION
          final sodBlocked = await coordinator.triggerCardReview(
            cardId: 'card_sod_trigger',
            reviewerPersonaId: 'implementer',
          );
          expect(sodBlocked.ok, isFalse);
          expect(sodBlocked.error!.code, equals(SyscallErrorCode.eperm));
          expect(
            sodBlocked.error!.reason,
            equals('SEGREGATION_OF_DUTIES_VIOLATION'),
          );

          // Unknown persona -> ENOENT: PERSONA_NOT_FOUND
          final unknownPersona = await coordinator.triggerCardReview(
            cardId: 'card_sod_trigger',
            reviewerPersonaId: 'ghost_persona',
          );
          expect(unknownPersona.ok, isFalse);
          expect(unknownPersona.error!.code, equals(SyscallErrorCode.enoent));
          expect(unknownPersona.error!.reason, equals('PERSONA_NOT_FOUND'));

          // Direct review -> done by implementer via transitionCard -> EPERM: SEGREGATION_OF_DUTIES_VIOLATION
          final selfApprove = await coordinator.transitionCard(
            cardId: 'card_sod_trigger',
            toState: BoardCardState.done,
            actorType: BoardActorType.bot,
            actorPersonaId: 'implementer',
            comment: 'Trying self-approval',
          );
          expect(selfApprove.ok, isFalse);
          expect(selfApprove.error!.code, equals(SyscallErrorCode.eperm));
          expect(
            selfApprove.error!.reason,
            equals('SEGREGATION_OF_DUTIES_VIOLATION'),
          );
        },
      );
    },
  );

  group(
    'WP-B REQ-02 & REQ-03: Review auto-enqueue unification & reassigned needs_input resume ([D-2602], [D-2603])',
    () {
      late Directory tempRoot;
      late String botHome;
      late String targetRepo;

      setUp(() {
        tempRoot = Directory.systemTemp.createTempSync('fm_wpb_rev_resume_');
        botHome = p.normalize(p.join(tempRoot.path, 'bot_home'));
        targetRepo = p.normalize(p.join(tempRoot.path, 'target_repo'));
        _initBotHomeWithPersonas(
          botHome,
          profileYamls: const <String, String>{
            'alice': 'preferred_model: local-ollama/alice-model:1b\n',
            'bob': 'preferred_model: local-ollama/bob-model:1b\n',
            'reviewer': 'preferred_model: local-ollama/rev-model:1b\n',
          },
        );
        _initJjRepo(targetRepo, initialFile: 'app.dart');
      });

      tearDown(() => safeDeleteDir(tempRoot));

      test(
        'human & bot transitionCard(toState: review) auto-enqueue review, implementation completion enqueues review once, duplicate enqueue is suppressed, and restoreAndReconcile does not auto-enqueue review ([D-2602])',
        () async {
          final reviewStartCountByCard = <String, int>{};
          final calls = <_RecordedLlmCall>[];
          final driver = _ScriptedRecordingDriver(
            providerId: LlmProviderId.localOllama,
            recordedCalls: calls,
            handler: (req, _) {
              final lastText = _lastMessageContent(req);
              if (lastText.contains('# Independent Review Request:')) {
                final cardIdMatch = RegExp(r'Independent Review Request: (\S+)')
                    .firstMatch(lastText);
                final cardId = cardIdMatch?.group(1) ?? '';
                reviewStartCountByCard[cardId] =
                    (reviewStartCountByCard[cardId] ?? 0) + 1;
                return _toolResp(
                  <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_rev_done_$cardId',
                      name: 'sys_board_transition',
                      arguments: <String, dynamic>{
                        'cardId': cardId,
                        'toState': 'done',
                        'comment': 'Approved by auto review.',
                      },
                    ),
                  ],
                );
              }
              return _textResp('Completed.');
            },
          );

          final repoLock = JjRepositoryLockRegistry();
          final queue = ProviderExecutionQueue();
          final actorManager = ActorSessionManager(
            providerQueue: queue,
            repoLockRegistry: repoLock,
            defaultCustomizeConfig: (base) => base.copyWith(
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: driver,
              },
            ),
          );
          final coordinator = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: targetRepo,
            repoLockRegistry: repoLock,
            actorSessionManager: actorManager,
            resolvePubOffline: false,
          );
          addTearDown(() async {
            await coordinator.dispose();
            await actorManager.dispose();
          });

          // 1. Human transitionCard(..., toState: review) triggers auto-review.
          await coordinator.createCard(
            cardId: 'card_human_rev',
            title: 'Human review transition',
            assigneePersonaId: null,
            reviewerPersonaId: 'reviewer',
            initialState: BoardCardState.inProgress,
          );
          final humanRes = await coordinator.transitionCard(
            cardId: 'card_human_rev',
            toState: BoardCardState.review,
            actorType: BoardActorType.human,
            comment: 'Ready for human-triggered review',
          );
          expect(humanRes.ok, isTrue, reason: '${humanRes.error}');
          await coordinator.waitForIdle(timeout: const Duration(seconds: 20));
          expect(
            coordinator.getCard('card_human_rev')!.state,
            equals(BoardCardState.done),
          );
          expect(reviewStartCountByCard['card_human_rev'], equals(1));

          // 2. Bot transitionCard(..., toState: review) triggers auto-review.
          await coordinator.createCard(
            cardId: 'card_bot_rev',
            title: 'Bot review transition',
            assigneePersonaId: 'alice',
            reviewerPersonaId: 'reviewer',
            initialState: BoardCardState.inProgress,
          );
          final botRes = await coordinator.transitionCard(
            cardId: 'card_bot_rev',
            toState: BoardCardState.review,
            actorType: BoardActorType.bot,
            actorPersonaId: 'alice',
            comment: 'Bot finished work',
          );
          expect(botRes.ok, isTrue, reason: '${botRes.error}');
          await coordinator.waitForIdle(timeout: const Duration(seconds: 20));
          expect(
            coordinator.getCard('card_bot_rev')!.state,
            equals(BoardCardState.done),
          );
          expect(reviewStartCountByCard['card_bot_rev'], equals(1));

          // 3. Autonomous implementation completion enqueues review exactly once (no duplicate).
          final reviewStartedEvents = <BoardEvent>[];
          final sub = coordinator.events.listen((e) {
            if (e.kind == BoardEventKind.cardReviewStarted &&
                e.cardId == 'card_impl_auto_rev') {
              reviewStartedEvents.add(e);
            }
          });
          addTearDown(sub.cancel);

          await coordinator.createCard(
            cardId: 'card_impl_auto_rev',
            title: 'Impl completion single review',
            assigneePersonaId: 'alice',
            reviewerPersonaId: 'reviewer',
            initialState: BoardCardState.ready,
            autoStart: true,
          );
          await coordinator.waitForIdle(timeout: const Duration(seconds: 20));
          expect(
            coordinator.getCard('card_impl_auto_rev')!.state,
            equals(BoardCardState.done),
          );
          expect(reviewStartedEvents, hasLength(1));

          // 4. Duplicate non-wait enqueueReviewDispatch while review is active/queued is suppressed.
          final reviewGate = Completer<void>();
          final reviewEntered = Completer<void>();
          actorManager.defaultCustomizeConfig = (base) => base.copyWith(
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.localOllama: _ScriptedRecordingDriver(
                    providerId: LlmProviderId.localOllama,
                    recordedCalls: calls,
                    handler: (req, _) {
                      if (!reviewEntered.isCompleted) {
                        reviewEntered.complete();
                      }
                      if (_lastMessageContent(req)
                          .contains('# Independent Review Request:')) {
                        return _toolResp(
                          <LlmToolCallSpec>[
                            LlmToolCallSpec(
                              id: 'tc_dedup_done',
                              name: 'sys_board_transition',
                              arguments: const <String, dynamic>{
                                'cardId': 'card_dedup_rev',
                                'toState': 'done',
                                'comment': 'Dedup approved.',
                              },
                            ),
                          ],
                        );
                      }
                      return _textResp('Dedup review done.');
                    },
                  ),
                },
              );
          await coordinator.createCard(
            cardId: 'card_dedup_rev',
            title: 'Dedup review enqueue',
            assigneePersonaId: 'alice',
            reviewerPersonaId: 'reviewer',
            initialState: BoardCardState.review,
          );
          final dedupStarted = <BoardEvent>[];
          final dedupSub = coordinator.events.listen((e) {
            if (e.kind == BoardEventKind.cardReviewStarted &&
                e.cardId == 'card_dedup_rev') {
              dedupStarted.add(e);
            }
          });
          addTearDown(dedupSub.cancel);
          unawaited(coordinator.eventBus.enqueueReviewDispatch('card_dedup_rev'));
          unawaited(coordinator.eventBus.enqueueReviewDispatch('card_dedup_rev'));
          await coordinator.waitForIdle(timeout: const Duration(seconds: 20));
          expect(dedupStarted, hasLength(1));
          if (!reviewGate.isCompleted) {
            reviewGate.complete();
          }

          // 5. restoreAndReconcile does NOT auto-re-enqueue cards already persisted in `review`.
          await coordinator.createCard(
            cardId: 'card_persisted_review',
            title: 'Persisted review card',
            assigneePersonaId: 'alice',
            reviewerPersonaId: 'reviewer',
            initialState: BoardCardState.review,
          );
          final callsBeforeRestore = calls.length;
          await coordinator.restoreAndReconcile();
          await coordinator.waitForIdle(timeout: const Duration(seconds: 10));
          expect(calls.length, equals(callsBeforeRestore));
          expect(
            coordinator.getCard('card_persisted_review')!.state,
            equals(BoardCardState.review),
          );
        },
      );

      test(
        'resolveCardResumeTarget prioritizes assigneePersonaId for non-review resume and preserves pendingPersona for :review resume ([D-2603])',
        () {
          final baseCard = BoardCard(
            cardId: 'c_resolve',
            title: 'Resolve test',
            description: 'desc',
            acceptanceCriteria: 'ac',
            targetWorkspaceDir: targetRepo,
            workspaceName: 'ws-card-c_resolve',
            workspaceRoot: p.join(targetRepo, '.agent_os', 'worktrees', 'ws-card-c_resolve'),
            baseChangeId: 'b1',
            workingChangeId: 'w1',
            commitId: 'cm1',
            state: BoardCardState.needsInput,
            assigneePersonaId: 'bob',
            reviewerPersonaId: 'reviewer',
            pendingInput: PendingInputPrompt(
              question: 'Need input',
              sessionKey: 'alice::card:c_resolve',
              requestedAtUtc: '2026-12-22T00:00:00Z',
            ),
            createdAtUtc: '2026-12-22T00:00:00Z',
            updatedAtUtc: '2026-12-22T00:00:00Z',
          );

          // Non-review reassigned: assigneePersonaId ('bob') wins over pendingPersona ('alice').
          final reassigned = resolveCardResumeTarget(
            card: baseCard,
            agentHomeDir: botHome,
          );
          expect(reassigned.personaId, equals('bob'));
          expect(reassigned.previousPersonaId, equals('alice'));
          expect(reassigned.personaChanged, isTrue);

          // Non-review with cleared assignee: falls back to pendingPersona ('alice').
          final fallbackPending = resolveCardResumeTarget(
            card: baseCard.copyWith(clearAssigneePersonaId: true),
            agentHomeDir: botHome,
          );
          expect(fallbackPending.personaId, equals('alice'));
          expect(fallbackPending.previousPersonaId, equals('alice'));
          expect(fallbackPending.personaChanged, isFalse);

          // Non-review same assignee: personaChanged is false.
          final unchanged = resolveCardResumeTarget(
            card: baseCard.copyWith(assigneePersonaId: 'alice'),
            agentHomeDir: botHome,
          );
          expect(unchanged.personaId, equals('alice'));
          expect(unchanged.previousPersonaId, equals('alice'));
          expect(unchanged.personaChanged, isFalse);

          // :review resume: pendingPersona ('reviewer') STILL wins even if assignee changed.
          final reviewTarget = resolveCardResumeTarget(
            card: baseCard.copyWith(
              pendingInput: PendingInputPrompt(
                question: 'Review input',
                sessionKey: 'reviewer::card:c_resolve:review',
                requestedAtUtc: '2026-12-22T00:00:00Z',
              ),
            ),
            agentHomeDir: botHome,
          );
          expect(reviewTarget.personaId, equals('reviewer'));
          expect(reviewTarget.previousPersonaId, equals('reviewer'));
          expect(reviewTarget.personaChanged, isFalse);
        },
      );

      test(
        'reassigned needs_input resumes under new assignee with card context on both fresh session and ping-pong restored snapshot while preserving SoD history ([D-2603])',
        () async {
          var phase = 'alice_step_limit';
          var phaseSteps = 0;
          final calls = <_RecordedLlmCall>[];
          final driver = _ScriptedRecordingDriver(
            providerId: LlmProviderId.localOllama,
            recordedCalls: calls,
            handler: (req, _) {
              phaseSteps += 1;
              if (phase == 'alice_step_limit') {
                if (phaseSteps == 1) {
                  return _toolResp(
                    <LlmToolCallSpec>[
                      LlmToolCallSpec(
                        id: 'tc_alice_write',
                        name: 'sys_write_file',
                        arguments: const <String, dynamic>{
                          'path': '/workspace/handoff.txt',
                          'content': 'written by alice\n',
                        },
                      ),
                    ],
                  );
                }
                return _toolResp(
                  <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_alice_read',
                      name: 'sys_read_lines',
                      arguments: const <String, dynamic>{
                        'path': '/workspace/handoff.txt',
                        'startLine': 1,
                        'endLine': 5,
                      },
                    ),
                  ],
                );
              }
              if (phase == 'bob_step_limit') {
                if (phaseSteps == 1) {
                  return _toolResp(
                    <LlmToolCallSpec>[
                      LlmToolCallSpec(
                        id: 'tc_bob_write',
                        name: 'sys_write_file',
                        arguments: const <String, dynamic>{
                          'path': '/workspace/handoff_bob.txt',
                          'content': 'written by bob\n',
                        },
                      ),
                    ],
                  );
                }
                return _toolResp(
                  <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_bob_read',
                      name: 'sys_read_lines',
                      arguments: const <String, dynamic>{
                        'path': '/workspace/handoff_bob.txt',
                        'startLine': 1,
                        'endLine': 5,
                      },
                    ),
                  ],
                );
              }
              if (phase == 'alice_again_step_limit') {
                if (phaseSteps == 1) {
                  return _toolResp(
                    <LlmToolCallSpec>[
                      LlmToolCallSpec(
                        id: 'tc_alice2_read1',
                        name: 'sys_read_lines',
                        arguments: const <String, dynamic>{
                          'path': '/workspace/handoff.txt',
                          'startLine': 1,
                          'endLine': 5,
                        },
                      ),
                    ],
                  );
                }
                return _toolResp(
                  <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_alice2_read2',
                      name: 'sys_read_lines',
                      arguments: const <String, dynamic>{
                        'path': '/workspace/handoff.txt',
                        'startLine': 1,
                        'endLine': 5,
                      },
                    ),
                  ],
                );
              }
              return _textResp('Completed by reassigned persona.');
            },
          );

          final repoLock = JjRepositoryLockRegistry();
          final queue = ProviderExecutionQueue();
          var kanbanMaxSteps = 2;
          final actorManager = ActorSessionManager(
            providerQueue: queue,
            repoLockRegistry: repoLock,
            turnExecutionLimitsProvider: (session, {bool hasBoundTask = false}) {
              final steps = (hasBoundTask ||
                      session.lifecyclePolicy.executionCategory ==
                          SessionExecutionCategory.autonomousTask)
                  ? kanbanMaxSteps
                  : 64;
              return (effectiveMaxSteps: steps, minSyscallsPerTurn: null);
            },
            defaultCustomizeConfig: (base) => base.copyWith(
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: driver,
              },
              maxStepsPerTurn: 64,
            ),
          );
          final coordinator = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: targetRepo,
            repoLockRegistry: repoLock,
            actorSessionManager: actorManager,
            resolvePubOffline: false,
          );
          addTearDown(() async {
            await coordinator.dispose();
            await actorManager.dispose();
          });

          // 1. Alice starts and hits STEP_LIMIT_REACHED -> needs_input (sessionKey: alice::card:...)
          await coordinator.createCard(
            cardId: 'card_reassign_resume',
            title: 'Reassign handoff card title',
            description: 'Must preserve card context across reassignment.',
            acceptanceCriteria: 'AC-REASSIGN-99',
            assigneePersonaId: 'alice',
            reviewerPersonaId: null,
            initialState: BoardCardState.ready,
            autoStart: true,
          );
          await coordinator.waitForIdle(timeout: const Duration(seconds: 20));
          final afterAlice = coordinator.getCard('card_reassign_resume')!;
          expect(afterAlice.state, equals(BoardCardState.needsInput));
          expect(
            afterAlice.pendingInput!.sessionKey,
            equals('alice::card:card_reassign_resume'),
          );
          expect(afterAlice.hasImplementer('alice'), isTrue);

          // 2. Reassign alice -> bob (fresh session for bob, restored: false) and resume.
          //    Bob hits STEP_LIMIT_REACHED so bob's snapshot is persisted for the ping-pong check.
          final upd1 = await coordinator.updateCard(
            cardId: 'card_reassign_resume',
            assigneePersonaId: 'bob',
          );
          expect(upd1.ok, isTrue, reason: '${upd1.error}');
          calls.clear();
          phase = 'bob_step_limit';
          phaseSteps = 0;
          final res1 = await coordinator.answerCardInput(
            cardId: 'card_reassign_resume',
            answerText: 'Take over from alice',
            wait: true,
          );
          expect(res1.ok, isTrue, reason: '${res1.error}');
          await coordinator.waitForIdle(timeout: const Duration(seconds: 20));

          expect(calls.first.model, equals('local-ollama/bob-model:1b'));
          expect(calls.first.lastUserMessage, contains('Reassign handoff card title'));
          expect(calls.first.lastUserMessage, contains('AC-REASSIGN-99'));
          expect(calls.first.lastUserMessage, contains('[Human Guidance / Resume]'));
          expect(calls.first.lastUserMessage, contains('Take over from alice'));

          final afterBob = coordinator.getCard('card_reassign_resume')!;
          expect(afterBob.state, equals(BoardCardState.needsInput));
          expect(
            afterBob.pendingInput!.sessionKey,
            equals('bob::card:card_reassign_resume'),
          );
          // SoD append-only history preserves both alice and bob.
          expect(afterBob.hasImplementer('alice'), isTrue);
          expect(afterBob.hasImplementer('bob'), isTrue);

          // 3. Reassign bob -> alice (alice has an existing snapshot, restored: true, personaChanged: true).
          final upd2 = await coordinator.updateCard(
            cardId: 'card_reassign_resume',
            assigneePersonaId: 'alice',
          );
          expect(upd2.ok, isTrue, reason: '${upd2.error}');
          calls.clear();
          phase = 'alice_again_step_limit';
          phaseSteps = 0;
          final res2 = await coordinator.answerCardInput(
            cardId: 'card_reassign_resume',
            answerText: 'Alice check bob output',
            wait: true,
          );
          expect(res2.ok, isTrue, reason: '${res2.error}');
          await coordinator.waitForIdle(timeout: const Duration(seconds: 20));

          expect(calls.first.model, equals('local-ollama/alice-model:1b'));
          expect(calls.first.lastUserMessage, contains('Reassign handoff card title'));
          expect(calls.first.lastUserMessage, contains('AC-REASSIGN-99'));
          expect(calls.first.lastUserMessage, contains('[Human Guidance / Resume]'));
          expect(calls.first.lastUserMessage, contains('Alice check bob output'));

          // 4. Same-persona resume (alice -> alice, restored: true, personaChanged: false)
          //    keeps legacy compact [Human Guidance / Resume] prompt without duplicating full card prompt.
          calls.clear();
          phase = 'finish';
          phaseSteps = 0;
          kanbanMaxSteps = 10;
          final res3 = await coordinator.answerCardInput(
            cardId: 'card_reassign_resume',
            answerText: 'Same persona continue',
            wait: true,
          );
          expect(res3.ok, isTrue, reason: '${res3.error}');
          await coordinator.waitForIdle(timeout: const Duration(seconds: 20));

          expect(calls.first.model, equals('local-ollama/alice-model:1b'));
          expect(calls.first.lastUserMessage, contains('[Human Guidance / Resume]'));
          expect(calls.first.lastUserMessage, contains('Same persona continue'));
          expect(
            calls.first.lastUserMessage,
            isNot(contains('AC-REASSIGN-99')),
          );

          final finished = coordinator.getCard('card_reassign_resume')!;
          expect(finished.state, equals(BoardCardState.review));
          expect(finished.hasImplementer('alice'), isTrue);
          expect(finished.hasImplementer('bob'), isTrue);
        },
      );
    },
  );
}
