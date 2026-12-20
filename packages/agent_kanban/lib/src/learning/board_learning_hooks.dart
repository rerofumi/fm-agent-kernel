import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../core_deps.dart';
import '../domain/board_card.dart';
import '../ledger/board_coordinator.dart';
/// Trajectory snapshot for a `card:*` / `task:*` session turn buffered until
/// a confirmed board transition ([D-911] §3.1; moved from agent_runtime in WP-3B).
class CardTurnTrajectoryRecord {
  CardTurnTrajectoryRecord({
    required this.cardId,
    required this.personaId,
    required this.isReviewSession,
    required this.sessionId,
    required this.turnIndex,
    required this.userInput,
    required this.finalResponse,
    required this.succeeded,
    required this.suspended,
    List<ActivatedSkillRecord> activatedSkills = const <ActivatedSkillRecord>[],
    List<TrajectoryFrictionEvent> frictionEvents =
        const <TrajectoryFrictionEvent>[],
    List<String> editedFiles = const <String>[],
    this.jjDiffStat = '',
  })  : activatedSkills = List<ActivatedSkillRecord>.unmodifiable(activatedSkills),
        frictionEvents = List<TrajectoryFrictionEvent>.unmodifiable(frictionEvents),
        editedFiles = List<String>.unmodifiable(editedFiles);

  final String cardId;
  final String personaId;
  final bool isReviewSession;
  final String sessionId;
  final int turnIndex;
  final String userInput;
  final String finalResponse;
  final bool succeeded;
  final bool suspended;
  final List<ActivatedSkillRecord> activatedSkills;
  final List<TrajectoryFrictionEvent> frictionEvents;
  final List<String> editedFiles;
  final String jjDiffStat;
}

/// Callback reading the current workspace `commitId` for `sys_exec` mutation detection.
typedef WorkspaceCommitIdProvider = Future<String?> Function();

/// Manages deferred per-(cardId, personaId) trajectory buffering using the
/// unified [TrajectoryAccumulator] and triggers skill telemetry + retrospective
/// learning strictly upon confirmed board transitions (`review -> done` or rework)
/// ([D-911], [D-1312], [D-1313]).
class BoardLearningHooks {
  BoardLearningHooks({
    required this.isBotMode,
    required this.agentHomeDir,
    required this.jobSchedulerProvider,
    required this.isDisposed,
  });

  final bool isBotMode;
  final String? agentHomeDir;
  final BackgroundJobScheduler? Function() jobSchedulerProvider;
  final bool Function() isDisposed;

  final Map<String, TrajectoryAccumulator> _cardTrajectories =
      <String, TrajectoryAccumulator>{};

  /// Records a completed `card:*` session turn trajectory while deferring
  /// telemetry & retrospective jobs until board transition confirmation ([D-911] §3.1).
  void recordCardTurnTrajectory(CardTurnTrajectoryRecord record) {
    if (record.isReviewSession) {
      return;
    }
    final key = _trajectoryKey(record.cardId, record.personaId);
    final acc = _cardTrajectories.putIfAbsent(
      key,
      () => TrajectoryAccumulator(
        initialUserPrompt: record.userInput,
        firstTurnIndex: record.turnIndex,
      ),
    );
    acc.addTurn(
      turnIndex: record.turnIndex,
      userPrompt: record.userInput,
      finalResponse: record.finalResponse,
      activatedSkills: record.activatedSkills,
      frictionEvents: record.frictionEvents,
      editedFiles: record.editedFiles,
      jjDiffStat: record.jjDiffStat,
    );
  }

  /// Processes skill telemetry and retrospective job scheduling after a board
  /// transition commits and `_cardMutex` is released ([D-911] §3.2).
  Future<void> handleConfirmedTransitionLearning(
    BoardTransitionOutcome outcome, {
    String? comment,
  }) async {
    final scheduler = jobSchedulerProvider();
    final homeDir = agentHomeDir;
    if (!isBotMode || homeDir == null || scheduler == null || isDisposed()) {
      return;
    }

    final card = outcome.card;
    final isDoneApproval = outcome.fromState == BoardCardState.review &&
        outcome.toState == BoardCardState.done;
    final isReworkRejection = outcome.wasRework;

    if (!isDoneApproval && !isReworkRejection) {
      return;
    }

    final personaIds = <String>[];
    final seenLower = <String>{};
    void addPersona(String? raw) {
      final clean = WorkspaceTaskLedger.normalizeOptional(raw);
      if (clean != null && seenLower.add(clean.toLowerCase())) {
        personaIds.add(clean);
      }
    }

    addPersona(card.assigneePersonaId);
    for (final impl in card.implementedByPersonaIds) {
      addPersona(impl);
    }
    if (personaIds.isEmpty) {
      addPersona('default');
    }

    for (final personaId in personaIds) {
      final key = _trajectoryKey(card.cardId, personaId);
      final acc = _cardTrajectories.remove(key);
      final activatedSkills =
          acc?.activatedSkills ?? const <ActivatedSkillRecord>[];
      final frictionEvents =
          acc?.frictionEvents ?? const <TrajectoryFrictionEvent>[];
      final editedFiles = acc?.editedFiles ?? const <String>[];
      final jjDiffStat = acc?.jjDiffStat ?? '';
      final finalResponse = acc?.finalResponseSummary ?? '';

      // §3.3 ([D-2013]): feed learning through the generic supervised APIs
      // (`WP-1C`) with `originSessionId: 'card:<cardId>'` instead of the
      // Kanban-coupled legacy card-outcome / card-retrospective delegates.
      // The distill input / friction construction below mirrors those
      // delegates exactly to preserve behavior.
      if (activatedSkills.isNotEmpty) {
        await scheduler.recordSupervisedSkillOutcome(
          agentHomeDir: homeDir,
          personaId: personaId,
          originSessionId: 'card:${card.cardId}',
          activatedSkillNames: activatedSkills.map((s) => s.name),
          succeeded: isDoneApproval,
        );
      }

      final shouldEnqueueRetro = isReworkRejection ||
          activatedSkills.isNotEmpty ||
          editedFiles.isNotEmpty ||
          frictionEvents.isNotEmpty ||
          card.implementedByPersonaIds.isNotEmpty;
      if (shouldEnqueueRetro) {
        final retroOutcome = isDoneApproval ? 'succeeded' : 'rework_requested';
        final isRework = retroOutcome == 'rework_requested';
        final suspectTentative = isRework
            ? activatedSkills
                .where((s) => s.maturity == SkillMaturity.tentative)
                .map((s) => s.name)
                .toList(growable: false)
            : const <String>[];
        final effectiveFrictions = <TrajectoryFrictionEvent>[];
        if (isRework) {
          final cleanComment = (comment ?? '').trim();
          final suspectPrefix = suspectTentative.isEmpty
              ? ''
              : '${suspectTentative.map((n) => '[Suspect Tentative Skill: $n]').join(' ')} ';
          effectiveFrictions.add(
            TrajectoryFrictionEvent(
              kind: 'syscall_error',
              syscallName: 'kanban_board_transition',
              errorReason: 'CARD_REWORK_REQUESTED',
              detail:
                  '${suspectPrefix}Reviewer requested rework for card "${card.cardId}": '
                  '${cleanComment.isEmpty ? 'No comment provided.' : cleanComment}',
            ),
          );
        }
        effectiveFrictions.addAll(frictionEvents);

        final goalBuf = StringBuffer('Card ${card.cardId}: ${card.title}');
        if (card.acceptanceCriteria.trim().isNotEmpty) {
          goalBuf
              .write('\nAcceptance Criteria: ${card.acceptanceCriteria.trim()}');
        }

        await scheduler.enqueueSupervisedRetrospective(
          agentHomeDir: homeDir,
          personaId: personaId,
          originSessionId: 'card:${card.cardId}',
          triggerReason: isRework ? 'card_rework' : 'card_done',
          distillInput: TrajectoryDistillInput(
            initialUserPrompt: goalBuf.toString(),
            finalResponseSummary: finalResponse.trim().isNotEmpty
                ? finalResponse
                : (isRework
                    ? (comment ?? 'Card rework requested.')
                    : 'Card "${card.cardId}" approved and completed.'),
            outcome: isRework ? 'failed' : retroOutcome,
            activatedSkills: activatedSkills,
            suspectTentativeSkills: suspectTentative,
            frictionEvents: effectiveFrictions,
            editedFiles: editedFiles,
            jjDiffStat: jjDiffStat,
          ),
          outcomeOverride: retroOutcome,
        );
      }
    }
  }

  static String _trajectoryKey(String cardId, String personaId) =>
      '$cardId::${personaId.trim().toLowerCase()}';
}

/// Kernel/runtime [SyscallHook] automatically recording [personaId] in
/// `card.implementedByPersonaIds` across all code-mutating syscall pathways ([D-906] §5.1, [D-1315]):
///
/// 1. `sys_write_file` (excluding `/workspace/board/cards/*/artifacts/**`)
/// 2. `sys_edit_block` (excluding `/workspace/board/cards/*/artifacts/**`)
/// 3. `sys_exec` ONLY when the command mutates workspace files (`commitId` change
///    verified against non-artifact tree diff; read-only `sys_exec` is NOT recorded)
/// 4. `sys_task_stack(action: "integrate_worker")` and `sys_jj_integrate`
/// 5. `sys_task_stack(action: "edit")` in Bot context
class CardImplementationTrackerHook extends BaseSyscallHook {
  CardImplementationTrackerHook({
    required this.coordinator,
    required this.cardId,
    required this.personaId,
    this.workspaceRoot,
    this.jjDriver,
    this.commitIdProvider,
  });

  final BoardCoordinator coordinator;
  final String cardId;
  final String personaId;
  final String? workspaceRoot;
  final JjDriver? jjDriver;
  final WorkspaceCommitIdProvider? commitIdProvider;

  final Map<Pid, List<String?>> _pendingExecBeforeCommits =
      <Pid, List<String?>>{};

  static final RegExp _artifactsVirtualPathPattern = RegExp(
    r'^/workspace/board/cards/[^/]+/artifacts(?:/.*)?$',
    caseSensitive: false,
  );

  static final RegExp _artifactsRepoRelativePattern = RegExp(
    r'^board/cards/[^/]+/artifacts(?:/.*)?$',
    caseSensitive: false,
  );

  @override
  String get name => 'card_implementation_tracker:$cardId:$personaId';

  /// Returns `true` when [virtualPath] targets a card's exempt `artifacts/` directory.
  static bool isCardArtifactsVirtualPath(String? virtualPath) {
    if (virtualPath == null) {
      return false;
    }
    final normalized = virtualPath.trim().replaceAll(r'\', '/');
    return _artifactsVirtualPathPattern.hasMatch(normalized);
  }

  @override
  Future<HookBeforeResult> beforeSyscall(SyscallHookContext context) async {
    if (context.isApprovalPrecheck) {
      return const HookAllow();
    }
    if (context.syscallName == 'sys_exec') {
      final beforeCommit = await _readCommitId(
        snapshotWorkingCopy: true,
        fallbackWorkspaceRoot: context.namespace?.workspaceHostRoot,
      );
      (_pendingExecBeforeCommits[context.pid] ??= <String?>[]).add(beforeCommit);
    }
    return const HookAllow();
  }

  @override
  Future<void> afterSyscall(
    SyscallHookContext context,
    SyscallResult<Map<String, dynamic>> result,
  ) async {
    final syscallName = context.syscallName;

    if (syscallName == 'sys_exec') {
      final stack = _pendingExecBeforeCommits[context.pid];
      final beforeCommit =
          (stack != null && stack.isNotEmpty) ? stack.removeLast() : null;
      if (!result.ok) {
        return;
      }
      final effectiveWsRoot = workspaceRoot ?? context.namespace?.workspaceHostRoot;
      final afterCommit = await _readCommitId(
        snapshotWorkingCopy: true,
        fallbackWorkspaceRoot: effectiveWsRoot,
      );
      if (beforeCommit != null &&
          afterCommit != null &&
          beforeCommit != afterCommit) {
        final mutatedWorkspaceCode = await _confirmNonArtifactTreeDiff(
          beforeCommitId: beforeCommit,
          afterCommitId: afterCommit,
          effectiveWorkspaceRoot: effectiveWsRoot,
        );
        if (mutatedWorkspaceCode) {
          await coordinator.recordImplementer(cardId, personaId);
        }
      }
      return;
    }

    if (!result.ok) {
      return;
    }

    switch (syscallName) {
      case 'sys_write_file':
      case 'sys_edit_block':
        final rawPath = context.args['path'] as String?;
        if (!isCardArtifactsVirtualPath(rawPath)) {
          await coordinator.recordImplementer(cardId, personaId);
        }
      case kSysServiceCallName:
        if (context.serviceId == 'kanban' &&
            context.serviceCommand == 'task_stack') {
          await _recordTaskStackImplementer(
            context.serviceInnerArgs ?? context.args,
          );
        }
      case 'kanban_task_stack':
      case 'sys_task_stack':
        await _recordTaskStackImplementer(context.args);
      case 'sys_jj_integrate':
        await coordinator.recordImplementer(cardId, personaId);
    }
  }

  Future<void> _recordTaskStackImplementer(Map<String, dynamic> args) async {
    final action = (args['action'] as String?)?.trim();
    if (action == 'integrate_worker' || action == 'edit') {
      final targetTaskId = (args['taskId'] as String?)?.trim();
      final effectiveCardId = (targetTaskId != null && targetTaskId.isNotEmpty)
          ? targetTaskId
          : cardId;
      await coordinator.recordImplementer(effectiveCardId, personaId);
    }
  }

  Future<String?> _readCommitId({
    required bool snapshotWorkingCopy,
    String? fallbackWorkspaceRoot,
  }) async {
    if (commitIdProvider != null) {
      return commitIdProvider!();
    }
    final effectiveRoot = workspaceRoot ?? fallbackWorkspaceRoot;
    final driver = jjDriver ?? _resolveCardDriver();
    if (driver == null ||
        effectiveRoot == null ||
        !Directory(p.join(effectiveRoot, '.jj')).existsSync()) {
      return null;
    }
    if (snapshotWorkingCopy) {
      await driver.syncWorkingCopySnapshot(repositoryPath: effectiveRoot);
    }
    return driver.getCurrentCommitIdNonDestructive(
      repositoryPath: effectiveRoot,
    );
  }

  /// Verifies that a `commitId` change during `sys_exec` corresponds to an actual
  /// non-artifact working-tree mutation using [JjDriver.diffSummarySnapshot] ([D-1307]).
  Future<bool> _confirmNonArtifactTreeDiff({
    required String beforeCommitId,
    required String afterCommitId,
    String? effectiveWorkspaceRoot,
  }) async {
    if (commitIdProvider != null) {
      return true;
    }
    final driver = jjDriver ?? _resolveCardDriver();
    if (driver == null ||
        effectiveWorkspaceRoot == null ||
        !Directory(p.join(effectiveWorkspaceRoot, '.jj')).existsSync()) {
      return true;
    }

    final diffRes = await driver.diffSummarySnapshot(
      workspaceRoot: effectiveWorkspaceRoot,
      fromRev: beforeCommitId,
      toRev: afterCommitId,
      ignoreWorkingCopy: true,
    );
    if (!diffRes.ok) {
      return true;
    }

    for (final line in const LineSplitter().convert(diffRes.value!)) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) {
        continue;
      }
      final spaceIdx = trimmed.indexOf(' ');
      final relPath = (spaceIdx >= 0 ? trimmed.substring(spaceIdx + 1) : trimmed)
          .trim()
          .replaceAll(r'\', '/');
      if (relPath.isEmpty) {
        continue;
      }
      if (!_artifactsRepoRelativePattern.hasMatch(relPath)) {
        return true;
      }
    }
    return false;
  }

  JjDriver? _resolveCardDriver() {
    final card = coordinator.getCard(cardId);
    return card != null ? coordinator.jjDriverForCard(card) : null;
  }
}

/// Lightweight [SyscallHook] installed exclusively on automated review sessions
/// (`card:<cardId>:review`) in place of [CardImplementationTrackerHook] ([D-1509]).
///
/// Prevents reviewers from directly modifying workspace source files (outside
/// `/workspace/board/cards/*/artifacts/**`) while allowing read-only inspection,
/// verification `sys_exec` commands, and `sys_board_*` transitions without
/// erroneously registering the reviewer in `card.implementedByPersonaIds`.
class ReviewSessionSourceWriteGuardHook extends BaseSyscallHook {
  ReviewSessionSourceWriteGuardHook({
    required this.cardId,
    required this.personaId,
  });

  final String cardId;
  final String personaId;

  @override
  String get name => 'review_session_source_write_guard:$cardId:$personaId';

  @override
  Future<HookBeforeResult> beforeSyscall(SyscallHookContext context) async {
    if (context.isApprovalPrecheck) {
      return const HookAllow();
    }
    if (context.syscallName == 'sys_write_file' ||
        context.syscallName == 'sys_edit_block') {
      final rawPath = context.args['path'] as String?;
      if (!CardImplementationTrackerHook.isCardArtifactsVirtualPath(rawPath)) {
        return const HookBlock(
          reason: 'REVIEW_SESSION_READ_ONLY',
          message:
              'Reviewers cannot directly modify workspace source files during automated review. '
              'Report findings and call kanban_board_transition(toState: "in_progress", comment: "...") to request rework.',
        );
      }
    }
    return const HookAllow();
  }
}
