import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kanban/agent_kanban.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/runtime_test_support.dart';

void main() {
  String? extractSha256FromLastToolResult(LlmChatRequest req) {
    for (final m in req.prompt.messages.reversed) {
      if (m.role == ProjectedRole.tool) {
        try {
          final decoded = jsonDecode(m.content);
          if (decoded is Map<String, dynamic>) {
            final value = decoded['value'];
            if (value is Map<String, dynamic> && value['sha256'] is String) {
              return value['sha256'] as String;
            }
            if (decoded['sha256'] is String) {
              return decoded['sha256'] as String;
            }
          }
        } catch (_) {}
      }
    }
    return null;
  }

  String logSingle(String repoDir, String revset, String template) {
    final res = mustRunJjSync(repoDir, <String>[
      'log',
      '--no-graph',
      '-r',
      revset,
      '--ignore-working-copy',
      '-T',
      template,
    ]);
    return (res.stdout as String).trim();
  }

  String commitMainlineChanges(
    String repoDir,
    Map<String, String> files,
    String message,
  ) {
    for (final entry in files.entries) {
      final f = File(p.join(repoDir, entry.key));
      f.parent.createSync(recursive: true);
      f.writeAsStringSync(entry.value);
    }
    mustRunJjSync(repoDir, <String>['commit', '-m', message]);
    return logSingle(repoDir, '@- & ~root()', 'change_id.short(12)');
  }

  ({
    BoardCoordinator coordinator,
    ActorSessionManager actorManager,
    List<BoardEvent> events,
  }) createHarness({
    required Directory repo,
    required Directory botHome,
    required ScriptedFakeLlmDriver llm,
    bool autoIntegrateOnDone = false,
  }) {
    final events = <BoardEvent>[];
    final repoLocks = JjRepositoryLockRegistry();
    final providerQueue = ProviderExecutionQueue();
    late BoardCoordinator coordinator;
    final actorManager = ActorSessionManager(
      providerQueue: providerQueue,
      repoLockRegistry: repoLocks,
      defaultCustomizeConfig: (base) =>
          KanbanSystemService.applyContributionToConfig(
        KernelBootstrapConfig(
          workspaceHostRoot: base.workspaceHostRoot,
          agentHomeDir: base.agentHomeDir,
          personaId: base.personaId,
          executionRoots: base.executionRoots,
          sessionId: base.sessionId,
          sessionUuid: base.sessionUuid,
          repoLockRegistry: base.repoLockRegistry,
          providerExecutionQueue: base.providerExecutionQueue,
          clock: base.clock,
          hooks: base.hooks,
          jjWorkspaceName: base.jjWorkspaceName,
          jjWorkspaceRoot: base.jjWorkspaceRoot,
          initialJjTxContext: base.initialJjTxContext,
          llmDrivers: <LlmProviderId, LlmDriver>{
            LlmProviderId.localOllama: llm,
          },
        ),
        boardCoordinatorProvider: () => coordinator,
        stackedTaskManagerProvider: () => coordinator.stackedTaskManager,
      ),
    );
    coordinator = BoardCoordinator(
      agentHomeDir: botHome.path,
      defaultTargetWorkspaceDir: repo.path,
      repoLockRegistry: repoLocks,
      actorSessionManager: actorManager,
      autoIntegrateOnDone: autoIntegrateOnDone,
      autoArchiveOnIntegrated: false,
      resolvePubOffline: false,
    );
    final sub = coordinator.events.listen(events.add);
    addTearDown(() async {
      await sub.cancel();
      await coordinator.dispose();
      await actorManager.dispose();
    });
    return (
      coordinator: coordinator,
      actorManager: actorManager,
      events: events,
    );
  }

  group('WP-1 [D-001] Auto-rebase non-empty root cards on executeImplementation & executeResumeAfterAnswer',
      () {
    test(
      'executeImplementation rebases an already-started non-empty root card onto latest mainline (including pubspec change)',
      () async {
        final repo = initTempJjRepo(
          initialFiles: const <String, String>{'README.md': '# Base\n'},
          initialCommit: true,
        );
        final botHome = initTempBotHome(personas: const <String>['implementer']);

        var turnCount = 0;
        var sawMainlineFileOnReRun = false;
        var sawLocalWorkOnReRun = false;
        late BoardCoordinator coordinator;

        final llm = ScriptedFakeLlmDriver(
          onChat: (req, _) {
            turnCount++;
            final hasToolResult =
                req.prompt.messages.any((m) => m.role == ProjectedRole.tool);
            final card = coordinator.getCard('card_exec_rebase')!;

            if (turnCount == 1) {
              return <LlmStreamEvent>[
                makeLlmDoneEvent(
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_write_local',
                      name: 'sys_write_file',
                      arguments: <String, dynamic>{
                        'path': '/workspace/card_work.txt',
                        'content': 'local work\n',
                      },
                    ),
                  ],
                ),
              ];
            }
            if (turnCount == 2 && hasToolResult) {
              return <LlmStreamEvent>[
                makeLlmDoneEvent(
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_ask',
                      name: 'sys_request_input',
                      arguments: <String, dynamic>{
                        'question': 'Need clarification before continuing.',
                        'options': <String>['proceed', 'cancel'],
                        'contextSummary': 'Waiting for clarification.',
                      },
                    ),
                  ],
                ),
              ];
            }

            // Re-run via executeImplementation after needs_input -> ready
            sawMainlineFileOnReRun =
                File(p.join(card.workspaceRoot, 'mainline_update.txt'))
                    .existsSync();
            sawLocalWorkOnReRun =
                File(p.join(card.workspaceRoot, 'card_work.txt')).existsSync();
            return <LlmStreamEvent>[
              makeLlmDoneEvent(content: 'Finished after rebase.'),
            ];
          },
        );

        final h = createHarness(repo: repo, botHome: botHome, llm: llm);
        coordinator = h.coordinator;

        final created = (await coordinator.createCard(
          cardId: 'card_exec_rebase',
          title: 'Exec rebase card',
          assigneePersonaId: 'implementer',
          autoStart: true,
        ))
            .value!;
        await coordinator.waitForIdle(timeout: const Duration(seconds: 25));
        expect(
          coordinator.getCard(created.cardId)!.state,
          BoardCardState.needsInput,
        );
        expect(
          coordinator.getCard(created.cardId)!.implementedByPersonaIds,
          contains('implementer'),
        );

        // Advance mainline including pubspec.yaml
        final newMainBase = commitMainlineChanges(
          repo.path,
          const <String, String>{
            'mainline_update.txt': 'from mainline\n',
            'pubspec.yaml': 'name: sample_app\n',
          },
          'mainline update with pubspec',
        );

        // Transition needs_input -> ready (triggers executeImplementation on non-empty card)
        final toReady = await coordinator.transitionCard(
          cardId: created.cardId,
          toState: BoardCardState.ready,
          actorType: BoardActorType.human,
          comment: 'Re-run implementation.',
        );
        expect(toReady.ok, isTrue, reason: '${toReady.error}');
        await coordinator.waitForIdle(timeout: const Duration(seconds: 25));

        final after = coordinator.getCard(created.cardId)!;
        expect(after.state, BoardCardState.review);
        expect(after.baseChangeId, equals(newMainBase));
        expect(after.hasConflicts, isFalse);
        expect(after.conflictedFiles, isEmpty);
        expect(sawMainlineFileOnReRun, isTrue);
        expect(sawLocalWorkOnReRun, isTrue);

        final rebaseEvents = h.events.where(
          (e) =>
              e.kind == BoardEventKind.cardUpdated &&
              e.details['rebasedToMainlineBase'] == newMainBase,
        );
        expect(rebaseEvents, isNotEmpty);
        expect(rebaseEvents.last.details['pubspecChanged'], isTrue);
        expect(rebaseEvents.last.details['hasConflicts'], isFalse);
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'executeResumeAfterAnswer (isSuspended: true) rebases non-empty root card onto latest mainline',
      () async {
        final repo = initTempJjRepo(
          initialFiles: const <String, String>{'README.md': '# Base\n'},
          initialCommit: true,
        );
        final botHome = initTempBotHome(personas: const <String>['implementer']);

        var step = 0;
        var sawUpstreamOnResume = false;
        var sawLocalOnResume = false;
        late BoardCoordinator coordinator;

        final llm = ScriptedFakeLlmDriver(
          onChat: (req, _) {
            step++;
            final card = coordinator.getCard('card_resume_susp')!;
            if (step == 1) {
              return <LlmStreamEvent>[
                makeLlmDoneEvent(
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_w',
                      name: 'sys_write_file',
                      arguments: <String, dynamic>{
                        'path': '/workspace/local_feature.txt',
                        'content': 'feature v1\n',
                      },
                    ),
                  ],
                ),
              ];
            }
            if (step == 2) {
              return <LlmStreamEvent>[
                makeLlmDoneEvent(
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_q',
                      name: 'sys_request_input',
                      arguments: <String, dynamic>{
                        'question': 'Which option?',
                        'options': <String>['A', 'B'],
                        'contextSummary': 'Waiting for option choice.',
                      },
                    ),
                  ],
                ),
              ];
            }
            sawUpstreamOnResume =
                File(p.join(card.workspaceRoot, 'upstream_new.txt'))
                    .existsSync();
            sawLocalOnResume =
                File(p.join(card.workspaceRoot, 'local_feature.txt'))
                    .existsSync();
            return <LlmStreamEvent>[
              makeLlmDoneEvent(content: 'Resumed and completed.'),
            ];
          },
        );

        final h = createHarness(repo: repo, botHome: botHome, llm: llm);
        coordinator = h.coordinator;

        await coordinator.createCard(
          cardId: 'card_resume_susp',
          title: 'Resume suspended rebase',
          assigneePersonaId: 'implementer',
          autoStart: true,
        );
        await coordinator.waitForIdle(timeout: const Duration(seconds: 25));
        expect(
          coordinator.getCard('card_resume_susp')!.state,
          BoardCardState.needsInput,
        );

        final newMainBase = commitMainlineChanges(
          repo.path,
          const <String, String>{'upstream_new.txt': 'upstream data\n'},
          'upstream commit',
        );

        final ansRes = await coordinator.answerCardInput(
          cardId: 'card_resume_susp',
          answerText: 'Use option A',
          wait: true,
        );
        expect(ansRes.ok, isTrue, reason: '${ansRes.error}');
        await coordinator.waitForIdle(timeout: const Duration(seconds: 25));

        final after = coordinator.getCard('card_resume_susp')!;
        expect(after.state, BoardCardState.review);
        expect(after.baseChangeId, equals(newMainBase));
        expect(after.hasConflicts, isFalse);
        expect(sawUpstreamOnResume, isTrue);
        expect(sawLocalOnResume, isTrue);
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'executeResumeAfterAnswer (isSuspended: false) rebases non-empty root card onto latest mainline',
      () async {
        final repo = initTempJjRepo(
          initialFiles: const <String, String>{'README.md': '# Base\n'},
          initialCommit: true,
        );
        final botHome = initTempBotHome(personas: const <String>['implementer']);

        var step = 0;
        var sawUpstreamOnResume = false;
        late BoardCoordinator coordinator;

        final llm = ScriptedFakeLlmDriver(
          onChat: (req, _) {
            step++;
            final card = coordinator.getCard('card_resume_ns')!;
            if (step == 1) {
              return <LlmStreamEvent>[
                makeLlmDoneEvent(
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_w_ns',
                      name: 'sys_write_file',
                      arguments: <String, dynamic>{
                        'path': '/workspace/ns_work.txt',
                        'content': 'work\n',
                      },
                    ),
                  ],
                ),
              ];
            }
            if (step == 2) {
              return <LlmStreamEvent>[
                makeLlmDoneEvent(content: 'Initial pass done.'),
              ];
            }
            sawUpstreamOnResume =
                File(p.join(card.workspaceRoot, 'upstream_ns.txt'))
                    .existsSync();
            return <LlmStreamEvent>[
              makeLlmDoneEvent(content: 'Non-suspended resume done.'),
            ];
          },
        );

        final h = createHarness(repo: repo, botHome: botHome, llm: llm);
        coordinator = h.coordinator;

        await coordinator.createCard(
          cardId: 'card_resume_ns',
          title: 'Resume non-suspended rebase',
          assigneePersonaId: 'implementer',
          autoStart: true,
        );
        await coordinator.waitForIdle(timeout: const Duration(seconds: 25));
        expect(
          coordinator.getCard('card_resume_ns')!.state,
          BoardCardState.review,
        );

        // Move to in_progress -> needs_input without suspending the actor session
        await coordinator.ledger.transitionCard(
          cardId: 'card_resume_ns',
          toState: BoardCardState.inProgress,
          actorType: BoardActorType.human,
          comment: 'Reopen for guidance',
        );
        await coordinator.ledger.transitionCard(
          cardId: 'card_resume_ns',
          toState: BoardCardState.needsInput,
          actorType: BoardActorType.system,
          actorPersonaId: 'implementer',
          comment: 'Paused for input',
          pendingInput: PendingInputPrompt(
            question: 'Please confirm next step',
            requestedAtUtc: DateTime.now().toUtc().toIso8601String(),
          ),
        );

        final newMainBase = commitMainlineChanges(
          repo.path,
          const <String, String>{'upstream_ns.txt': 'ns upstream\n'},
          'mainline advance ns',
        );

        final ansRes = await coordinator.answerCardInput(
          cardId: 'card_resume_ns',
          answerText: 'Proceed with next step',
          wait: true,
        );
        expect(ansRes.ok, isTrue, reason: '${ansRes.error}');
        await coordinator.waitForIdle(timeout: const Duration(seconds: 25));

        final after = coordinator.getCard('card_resume_ns')!;
        expect(after.state, BoardCardState.review);
        expect(after.baseChangeId, equals(newMainBase));
        expect(sawUpstreamOnResume, isTrue);
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'First-Class Conflict on executeResumeAfterAnswer (isSuspended: true, shouldAttachCardContext: false) stays in_progress, notifies bot, and transitions to review after bot resolves conflict',
      () async {
        final repo = initTempJjRepo(
          initialFiles: const <String, String>{'shared.txt': 'base line\n'},
          initialCommit: true,
        );
        final botHome = initTempBotHome(personas: const <String>['implementer']);

        var step = 0;
        var sawConflictNoticeInPrompt = false;
        var sawConflictMarkersOnDisk = false;
        late BoardCoordinator coordinator;

        final llm = ScriptedFakeLlmDriver(
          onChat: (req, _) {
            step++;
            final card = coordinator.getCard('card_conf_susp')!;
            final allText =
                req.prompt.messages.map((m) => m.content).join('\n');
            if (step == 1) {
              return <LlmStreamEvent>[
                makeLlmDoneEvent(
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_read_shared_1',
                      name: 'sys_read_lines',
                      arguments: <String, dynamic>{
                        'path': '/workspace/shared.txt',
                      },
                    ),
                  ],
                ),
              ];
            }
            if (step == 2) {
              final sha = extractSha256FromLastToolResult(req);
              return <LlmStreamEvent>[
                makeLlmDoneEvent(
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_edit_shared',
                      name: 'sys_write_file',
                      arguments: <String, dynamic>{
                        'path': '/workspace/shared.txt',
                        'content': 'card line\n',
                        'expectedSha256': sha,
                      },
                    ),
                  ],
                ),
              ];
            }
            if (step == 3) {
              return <LlmStreamEvent>[
                makeLlmDoneEvent(
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_ask_conf',
                      name: 'sys_request_input',
                      arguments: <String, dynamic>{
                        'question': 'Pause before mainline conflict.',
                        'options': <String>['resolve', 'abort'],
                        'contextSummary': 'Waiting before conflict.',
                      },
                    ),
                  ],
                ),
              ];
            }
            if (step == 4) {
              sawConflictNoticeInPrompt = allText.contains(
                    '## Unresolved Rebase Conflicts (Action Required)',
                  ) &&
                  allText.contains('/workspace/shared.txt');
              final diskContent =
                  File(p.join(card.workspaceRoot, 'shared.txt'))
                      .readAsStringSync();
              sawConflictMarkersOnDisk = diskContent.contains('<<<<<<<');
              return <LlmStreamEvent>[
                makeLlmDoneEvent(
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_read_conf_shared',
                      name: 'sys_read_lines',
                      arguments: <String, dynamic>{
                        'path': '/workspace/shared.txt',
                      },
                    ),
                  ],
                ),
              ];
            }
            if (step == 5) {
              final sha = extractSha256FromLastToolResult(req);
              return <LlmStreamEvent>[
                makeLlmDoneEvent(
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_resolve_shared',
                      name: 'sys_write_file',
                      arguments: <String, dynamic>{
                        'path': '/workspace/shared.txt',
                        'content': 'resolved line\n',
                        'expectedSha256': sha,
                      },
                    ),
                  ],
                ),
              ];
            }
            return <LlmStreamEvent>[
              makeLlmDoneEvent(content: 'Conflict resolved cleanly.'),
            ];
          },
        );

        final h = createHarness(repo: repo, botHome: botHome, llm: llm);
        coordinator = h.coordinator;

        await coordinator.createCard(
          cardId: 'card_conf_susp',
          title: 'Conflict resume suspended',
          assigneePersonaId: 'implementer',
          autoStart: true,
        );
        await coordinator.waitForIdle(timeout: const Duration(seconds: 25));
        expect(
          coordinator.getCard('card_conf_susp')!.state,
          BoardCardState.needsInput,
        );

        // Advance mainline on the exact same file to provoke First-Class Conflict
        final newMainBase = commitMainlineChanges(
          repo.path,
          const <String, String>{'shared.txt': 'mainline line\n'},
          'conflicting mainline edit',
        );

        h.events.clear();
        final ansRes = await coordinator.answerCardInput(
          cardId: 'card_conf_susp',
          answerText: 'Please resolve and finish',
          wait: true,
        );
        expect(ansRes.ok, isTrue, reason: '${ansRes.error}');
        await coordinator.waitForIdle(timeout: const Duration(seconds: 25));

        // Verify cardRunStarted saw in_progress + hasConflicts: true + conflictedFiles
        final runStarted = h.events
            .where((e) => e.kind == BoardEventKind.cardRunStarted)
            .toList();
        expect(runStarted, isNotEmpty);
        expect(runStarted.first.card!.state, BoardCardState.inProgress);
        expect(runStarted.first.card!.hasConflicts, isTrue);
        expect(
          runStarted.first.card!.conflictedFiles,
          contains('/workspace/shared.txt'),
        );

        // Verify bot got conflict notice & saw conflict markers on disk
        expect(sawConflictNoticeInPrompt, isTrue);
        expect(sawConflictMarkersOnDisk, isTrue);

        // After bot resolved conflict, card advances to review with clean conflict flags
        final after = coordinator.getCard('card_conf_susp')!;
        expect(after.state, BoardCardState.review);
        expect(after.baseChangeId, equals(newMainBase));
        expect(after.hasConflicts, isFalse);
        expect(after.conflictedFiles, isEmpty);
        expect(
          File(p.join(after.workspaceRoot, 'shared.txt')).readAsStringSync(),
          equals('resolved line\n'),
        );
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'First-Class Conflict on executeImplementation and executeResumeAfterAnswer (isSuspended: false) notifies bot and resolves to review',
      () async {
        // Part A: executeImplementation conflict
        final repoA = initTempJjRepo(
          initialFiles: const <String, String>{'shared.txt': 'base\n'},
          initialCommit: true,
        );
        final botHomeA = initTempBotHome(personas: const <String>['implementer']);
        var stepA = 0;
        var sawNoticeExec = false;
        late BoardCoordinator coordA;

        final llmA = ScriptedFakeLlmDriver(
          onChat: (req, _) {
            stepA++;
            final allText =
                req.prompt.messages.map((m) => m.content).join('\n');
            if (stepA == 1) {
              return <LlmStreamEvent>[
                makeLlmDoneEvent(
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_r_a1',
                      name: 'sys_read_lines',
                      arguments: <String, dynamic>{
                        'path': '/workspace/shared.txt',
                      },
                    ),
                  ],
                ),
              ];
            }
            if (stepA == 2) {
              return <LlmStreamEvent>[
                makeLlmDoneEvent(
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_w_a',
                      name: 'sys_write_file',
                      arguments: <String, dynamic>{
                        'path': '/workspace/shared.txt',
                        'content': 'card A\n',
                        'expectedSha256': extractSha256FromLastToolResult(req),
                      },
                    ),
                  ],
                ),
              ];
            }
            if (stepA == 3) {
              return <LlmStreamEvent>[
                makeLlmDoneEvent(
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_q_a',
                      name: 'sys_request_input',
                      arguments: <String, dynamic>{
                        'question': 'Wait',
                        'options': <String>['continue', 'stop'],
                        'contextSummary': 'Waiting for human.',
                      },
                    ),
                  ],
                ),
              ];
            }
            if (stepA == 4) {
              sawNoticeExec = allText.contains(
                    '## Unresolved Rebase Conflicts (Action Required)',
                  ) &&
                  allText.contains('/workspace/shared.txt');
              return <LlmStreamEvent>[
                makeLlmDoneEvent(
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_r_a2',
                      name: 'sys_read_lines',
                      arguments: <String, dynamic>{
                        'path': '/workspace/shared.txt',
                      },
                    ),
                  ],
                ),
              ];
            }
            if (stepA == 5) {
              return <LlmStreamEvent>[
                makeLlmDoneEvent(
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_res_a',
                      name: 'sys_write_file',
                      arguments: <String, dynamic>{
                        'path': '/workspace/shared.txt',
                        'content': 'resolved A\n',
                        'expectedSha256': extractSha256FromLastToolResult(req),
                      },
                    ),
                  ],
                ),
              ];
            }
            return <LlmStreamEvent>[
              makeLlmDoneEvent(content: 'Resolved A'),
            ];
          },
        );
        final hA = createHarness(repo: repoA, botHome: botHomeA, llm: llmA);
        coordA = hA.coordinator;

        await coordA.createCard(
          cardId: 'card_conf_exec',
          title: 'Conflict exec',
          assigneePersonaId: 'implementer',
          autoStart: true,
        );
        await coordA.waitForIdle(timeout: const Duration(seconds: 25));
        final mainA = commitMainlineChanges(
          repoA.path,
          const <String, String>{'shared.txt': 'mainline A\n'},
          'mainline A',
        );
        await coordA.transitionCard(
          cardId: 'card_conf_exec',
          toState: BoardCardState.ready,
          actorType: BoardActorType.human,
          comment: 'Retry via ready',
        );
        await coordA.waitForIdle(timeout: const Duration(seconds: 25));

        final afterA = coordA.getCard('card_conf_exec')!;
        expect(sawNoticeExec, isTrue);
        expect(afterA.state, BoardCardState.review);
        expect(afterA.baseChangeId, equals(mainA));
        expect(afterA.hasConflicts, isFalse);

        // Part B: executeResumeAfterAnswer (isSuspended: false, shouldAttachCardContext: false) conflict
        final repoB = initTempJjRepo(
          initialFiles: const <String, String>{'shared.txt': 'base\n'},
          initialCommit: true,
        );
        final botHomeB = initTempBotHome(personas: const <String>['implementer']);
        var stepB = 0;
        var sawNoticeNs = false;
        late BoardCoordinator coordB;

        final llmB = ScriptedFakeLlmDriver(
          onChat: (req, _) {
            stepB++;
            final allText =
                req.prompt.messages.map((m) => m.content).join('\n');
            if (stepB == 1) {
              return <LlmStreamEvent>[
                makeLlmDoneEvent(
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_r_b1',
                      name: 'sys_read_lines',
                      arguments: <String, dynamic>{
                        'path': '/workspace/shared.txt',
                      },
                    ),
                  ],
                ),
              ];
            }
            if (stepB == 2) {
              return <LlmStreamEvent>[
                makeLlmDoneEvent(
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_w_b',
                      name: 'sys_write_file',
                      arguments: <String, dynamic>{
                        'path': '/workspace/shared.txt',
                        'content': 'card B\n',
                        'expectedSha256': extractSha256FromLastToolResult(req),
                      },
                    ),
                  ],
                ),
              ];
            }
            if (stepB == 3) {
              return <LlmStreamEvent>[
                makeLlmDoneEvent(content: 'Done initial B'),
              ];
            }
            if (stepB == 4) {
              sawNoticeNs = allText.contains(
                    '## Unresolved Rebase Conflicts (Action Required)',
                  ) &&
                  allText.contains('/workspace/shared.txt');
              return <LlmStreamEvent>[
                makeLlmDoneEvent(
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_r_b2',
                      name: 'sys_read_lines',
                      arguments: <String, dynamic>{
                        'path': '/workspace/shared.txt',
                      },
                    ),
                  ],
                ),
              ];
            }
            if (stepB == 5) {
              return <LlmStreamEvent>[
                makeLlmDoneEvent(
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_res_b',
                      name: 'sys_write_file',
                      arguments: <String, dynamic>{
                        'path': '/workspace/shared.txt',
                        'content': 'resolved B\n',
                        'expectedSha256': extractSha256FromLastToolResult(req),
                      },
                    ),
                  ],
                ),
              ];
            }
            return <LlmStreamEvent>[
              makeLlmDoneEvent(content: 'Resolved B'),
            ];
          },
        );
        final hB = createHarness(repo: repoB, botHome: botHomeB, llm: llmB);
        coordB = hB.coordinator;

        await coordB.createCard(
          cardId: 'card_conf_ns',
          title: 'Conflict non-suspended',
          assigneePersonaId: 'implementer',
          autoStart: true,
        );
        await coordB.waitForIdle(timeout: const Duration(seconds: 25));
        await coordB.ledger.transitionCard(
          cardId: 'card_conf_ns',
          toState: BoardCardState.inProgress,
          actorType: BoardActorType.human,
          comment: 'Reopen',
        );
        await coordB.ledger.transitionCard(
          cardId: 'card_conf_ns',
          toState: BoardCardState.needsInput,
          actorType: BoardActorType.system,
          actorPersonaId: 'implementer',
          comment: 'Wait for human',
          pendingInput: PendingInputPrompt(
            question: 'Ready to continue?',
            requestedAtUtc: DateTime.now().toUtc().toIso8601String(),
          ),
        );

        final mainB = commitMainlineChanges(
          repoB.path,
          const <String, String>{'shared.txt': 'mainline B\n'},
          'mainline B',
        );

        await coordB.answerCardInput(
          cardId: 'card_conf_ns',
          answerText: 'Yes, resolve conflict',
          wait: true,
        );
        await coordB.waitForIdle(timeout: const Duration(seconds: 25));

        final afterB = coordB.getCard('card_conf_ns')!;
        expect(sawNoticeNs, isTrue);
        expect(afterB.state, BoardCardState.review);
        expect(afterB.baseChangeId, equals(mainB));
        expect(afterB.hasConflicts, isFalse);
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'no-op when already on latest mainline, and skips :review resume, child cards, and archived cards',
      () async {
        final repo = initTempJjRepo(
          initialFiles: const <String, String>{'README.md': '# Base\n'},
          initialCommit: true,
        );
        final botHome = initTempBotHome(
          personas: const <String>['implementer', 'reviewer'],
        );

        var reviewStep = 0;
        final llm = ScriptedFakeLlmDriver(
          onChat: (req, _) {
            final sysText =
                req.prompt.messages.map((m) => m.content).join('\n');
            final isReview = sysText.contains('# Independent Review Request:');
            if (isReview) {
              reviewStep++;
              if (reviewStep == 1) {
                return <LlmStreamEvent>[
                  makeLlmDoneEvent(
                    toolCalls: <LlmToolCallSpec>[
                      LlmToolCallSpec(
                        id: 'tc_rev_ask',
                        name: 'sys_request_input',
                        arguments: <String, dynamic>{
                          'question': 'Confirm review scope?',
                          'options': <String>['approve', 'rework'],
                          'contextSummary': 'Waiting for scope confirmation.',
                        },
                      ),
                    ],
                  ),
                ];
              }
              if (reviewStep == 2) {
                return <LlmStreamEvent>[
                  makeLlmDoneEvent(
                    toolCalls: <LlmToolCallSpec>[
                      LlmToolCallSpec(
                        id: 'tc_rev_done',
                        name: 'sys_board_transition',
                        arguments: <String, dynamic>{
                          'cardId': 'card_review_target',
                          'toState': 'done',
                          'comment': 'LGTM',
                        },
                      ),
                    ],
                  ),
                ];
              }
              return <LlmStreamEvent>[
                makeLlmDoneEvent(content: 'Approved.'),
              ];
            }
            return <LlmStreamEvent>[
              makeLlmDoneEvent(content: 'Done.'),
            ];
          },
        );

        final h = createHarness(repo: repo, botHome: botHome, llm: llm);
        final coordinator = h.coordinator;

        // 1. Already on latest mainline -> no-op
        final latestCard = (await coordinator.createCard(
          cardId: 'card_already_latest',
          title: 'Already latest',
          assigneePersonaId: 'implementer',
        ))
            .value!;
        h.events.clear();
        final noopRes = await coordinator.ledger.catchUpRootCardToMainline(
          latestCard.cardId,
        );
        expect(noopRes.ok, isTrue);
        expect(noopRes.value!.baseChangeId, equals(latestCard.baseChangeId));
        expect(
          h.events.where(
            (e) =>
                e.kind == BoardEventKind.cardUpdated &&
                e.details.containsKey('rebasedToMainlineBase'),
          ),
          isEmpty,
        );

        // 2. Child card (parentTaskId != null) -> NOT rebased onto mainline
        final childCard = (await coordinator.createCard(
          cardId: 'card_child',
          title: 'Child card',
          parentTaskId: latestCard.cardId,
          assigneePersonaId: 'implementer',
        ))
            .value!;

        // 3. Review card that pauses via sys_request_input during :review
        final reviewCard = (await coordinator.createCard(
          cardId: 'card_review_target',
          title: 'Review target',
          assigneePersonaId: 'implementer',
          reviewerPersonaId: 'reviewer',
          initialState: BoardCardState.review,
        ))
            .value!;
        final initialReviewBase = reviewCard.baseChangeId;

        await coordinator.triggerCardReview(
          cardId: reviewCard.cardId,
          wait: true,
        );
        await coordinator.waitForIdle(timeout: const Duration(seconds: 25));
        expect(
          coordinator.getCard(reviewCard.cardId)!.state,
          BoardCardState.needsInput,
        );

        // Advance mainline now
        final advancedMain = commitMainlineChanges(
          repo.path,
          const <String, String>{'later_main.txt': 'later\n'},
          'advance mainline while review paused',
        );
        expect(advancedMain, isNot(equals(initialReviewBase)));

        // Child card catchUpRootCardToMainline -> no-op
        final childCatchUp = await coordinator.ledger.catchUpRootCardToMainline(
          childCard.cardId,
        );
        expect(childCatchUp.ok, isTrue);
        expect(childCatchUp.value!.baseChangeId, equals(childCard.baseChangeId));

        // Resume :review session -> MUST NOT rebase reviewCard onto advancedMain
        final revAns = await coordinator.answerCardInput(
          cardId: reviewCard.cardId,
          answerText: 'Approve if clean',
          wait: true,
        );
        expect(revAns.ok, isTrue, reason: '${revAns.error}');
        await coordinator.waitForIdle(timeout: const Duration(seconds: 25));
        final doneReviewCard = coordinator.getCard(reviewCard.cardId)!;
        expect(doneReviewCard.state, BoardCardState.done);
        expect(doneReviewCard.baseChangeId, equals(initialReviewBase));

        // 4. Archived card -> catchUpRootCardToMainline is a no-op
        final archRes = await coordinator.archiveCard(reviewCard.cardId);
        expect(archRes.ok, isTrue, reason: '${archRes.error}');
        final archCatchUp = await coordinator.ledger.catchUpRootCardToMainline(
          reviewCard.cardId,
        );
        expect(archCatchUp.ok, isTrue);
        expect(archCatchUp.value!.baseChangeId, equals(initialReviewBase));
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );
  });
}
