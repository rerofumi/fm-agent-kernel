import 'dart:io';

import 'package:path/path.dart' as p;

import '../core_deps.dart';
import '../domain/board_card.dart';
import '../jj/jj_mainline_card_integrator.dart';
import '../ledger/board_dag_inspector.dart';
import '../ledger/board_events.dart';
import '../ledger/card_deletion_archive_service.dart';
import '../ledger/card_validation_policy.dart';
import '../ledger/ledger_state_store.dart';
import '../ledger/stacked_cascade_service.dart';
import 'plan_status_mainline_finalizer.dart';

/// Card mainline integration, conflict escalation, retry recovery, and unstarted root catch-up service ([D-1914]).
class CardMainlineIntegrationService {
  const CardMainlineIntegrationService({
    required LedgerStateStore stateStore,
    required BoardDagInspector dagInspector,
    required StackedCascadeService stackedCascadeService,
    required CardDeletionArchiveService deletionArchiveService,
  })  : _stateStore = stateStore,
        _dagInspector = dagInspector,
        _stackedCascadeService = stackedCascadeService,
        _deletionArchiveService = deletionArchiveService;

  final LedgerStateStore _stateStore;
  final BoardDagInspector _dagInspector;
  final StackedCascadeService _stackedCascadeService;
  final CardDeletionArchiveService _deletionArchiveService;

  /// Phase 1 of `BoardMainlineIntegrator`: validates Layer 2 idempotency and marks
  /// the card `integrationStatus = integrating` under `_cardMutex` ([D-1809]).
  Future<
      ({
        bool shouldIntegrate,
        bool alreadySatisfied,
        BoardCard? card,
        List<BoardEvent> events,
      })> beginCardIntegration(
    String cardId, {
    required String triggeredBy,
    required bool autoArchiveOnIntegrated,
  }) {
    return _stateStore.runTransaction((tx) async {
      final events = <BoardEvent>[];
      final card = _stateStore.getCard(cardId);
      if (card == null || card.state != BoardCardState.done) {
        return (
          shouldIntegrate: false,
          alreadySatisfied: false,
          card: card,
          events: events,
        );
      }

      final isAcceptance = card.parseAoDevHeader()?.isAcceptance == true;
      final alreadyDone = card.integrationStatus ==
              BoardIntegrationStatus.skippedEmpty ||
          (card.integrationStatus == BoardIntegrationStatus.integrated &&
              (!isAcceptance ||
                  (card.finalizerCommitId != null &&
                      card.finalizerCommitId!.trim().isNotEmpty)));
      if (alreadyDone) {
        if (autoArchiveOnIntegrated && !card.workspaceArchived) {
          await _deletionArchiveService.tryAutoArchiveCardAndAncestorsLocked(
            tx,
            cardId,
            collectEventsInsteadOfEmit: events,
          );
        }
        return (
          shouldIntegrate: false,
          alreadySatisfied: true,
          card: _stateStore.getCard(cardId),
          events: events,
        );
      }

      final nowUtc = _stateStore.clock().toUtc().toIso8601String();
      final updated = card
          .copyWith(
            integrationStatus: BoardIntegrationStatus.integrating,
            updatedAtUtc: nowUtc,
          )
          .withAppendedDiscussion(
            BoardDiscussionEntry(
              timestampUtc: nowUtc,
              actorType: BoardActorType.system.wireValue,
              actorId: triggeredBy,
              eventKind: BoardDiscussionEntry.eventKindIntegrationStarted,
              fromState: card.state.wireValue,
              toState: card.state.wireValue,
              message: 'Started asynchronous mainline integration.',
            ),
            updatedAtUtc: nowUtc,
          );
      final saveRes = await tx.saveCard(updated);
      if (!saveRes.ok) {
        return (
          shouldIntegrate: false,
          alreadySatisfied: false,
          card: card,
          events: events,
        );
      }
      final saved = saveRes.value!;
      events.add(
        BoardEvent(
          kind: BoardEventKind.cardIntegrationStarted,
          cardId: cardId,
          card: saved,
          fromState: saved.state,
          toState: saved.state,
          personaId: saved.assigneePersonaId,
          contextId: 'card:$cardId',
          runPhase: 'task',
          timestampUtc: nowUtc,
        ),
      );
      return (
        shouldIntegrate: true,
        alreadySatisfied: false,
        card: saved,
        events: events,
      );
    });
  }

  /// Phase 2 of `BoardMainlineIntegrator` (§2.2 3-step separation, [D-2013]):
  /// Step A (`beginCardIntegration`, Level 1 `integrating` persisted and lock
  /// released) is performed by the caller; Step B runs the atomic mainline
  /// merge under Level 2 only via `JjDriver.runAtomicOps` with NO Level 1 lock
  /// held (so the callback never re-acquires Level 1, [D-2006]); Step C
  /// re-acquires Level 1 to persist the merge outcome, stacked cascade,
  /// `Kind: acceptance` finalization, dependency `backlog -> ready` promotion,
  /// and 6-condition auto-archiving ([D-1809]..[D-1816]).
  ///
  /// Conflict isolation is preserved: `cardBaseConflict` /
  /// `mainlineWorkingCopyConflict` are returned by
  /// `JjMainlineCardIntegrator.integrateCardIntoMainlineLocked` as
  /// `SyscallResult.success(...)` (`r.ok == true`), so `runAtomicOps` does NOT
  /// `op restore` and the isolated result is settled in Step C. CLI failures
  /// (`!r.ok` or exceptions) are auto-rolled back by `runAtomicOps`.
  Future<
      ({
        SyscallResult<BoardCard> result,
        List<String> promotedCardIdsForDispatch,
      })> performCardMainlineIntegration(
    String cardId, {
    required String triggeredBy,
    required PlanStatusMainlineFinalizer finalizer,
    required bool autoArchiveOnIntegrated,
  }) async {
    final promotedForDispatch = <String>[];

    // Step B pre-snapshot: lock-free in-memory read (no Level 1 held). The
    // merge inputs are immutable for the duration of the atomic transaction.
    final snapshot = _stateStore.getCard(cardId);
    if (snapshot == null) {
      return (
        result: SyscallResult<BoardCard>.failure(
          CardMutationValidator.cardNotFound(cardId),
        ),
        promotedCardIdsForDispatch:
            List<String>.unmodifiable(promotedForDispatch),
      );
    }
    if (snapshot.state != BoardCardState.done) {
      return (
        result: SyscallResult<BoardCard>.failure(
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'CARD_NOT_DONE',
            message:
                'Card "$cardId" is in state "${snapshot.state.wireValue}", not "done".',
            recoverable: true,
          ),
        ),
        promotedCardIdsForDispatch:
            List<String>.unmodifiable(promotedForDispatch),
      );
    }

    final resolvedDriver = _stateStore.jjDriverForCard(snapshot);
    if (resolvedDriver == null) {
      final escalateResult = await _stateStore.runTransaction((tx) async {
        final current = _stateStore.getCard(cardId) ?? snapshot;
        return _escalateIntegrationFailureLocked(
          tx,
          card: current,
          toState: BoardCardState.blocked,
          integrationStatus: BoardIntegrationStatus.failed,
          diagnosticReason: PendingInputPrompt.reasonMainlineIntegrationFailed,
          error: SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'NOT_A_JJ_REPO',
            message:
                'Target repository "${snapshot.targetWorkspaceDir}" for card "$cardId" is unavailable.',
            recoverable: true,
          ),
          triggeredBy: triggeredBy,
        );
      });
      return (
        result: escalateResult,
        promotedCardIdsForDispatch:
            List<String>.unmodifiable(promotedForDispatch),
      );
    }
    final jjDriver = resolvedDriver;

    // Step B (Level 2 only): atomic mainline merge via `runAtomicOps`. Level 1
    // is NOT held here and the action must not acquire it ([D-2006]).
    final mergeRes = await jjDriver.runAtomicOps<MainlineMergeResult>(
      repositoryPath: jjDriver.workspaceHostRoot,
      refreshWorkspacesOnRollback: <String>[
        if (snapshot.workspaceRoot.isNotEmpty) snapshot.workspaceRoot,
      ],
      action: (tx, preOpId) async {
        final integrator = JjMainlineCardIntegrator(
          cliRunner: tx.cliRunner,
          workspaceManager: tx.workspaceManager,
          workspaceHostRoot: tx.workspaceHostRoot,
        );
        return integrator.integrateCardIntoMainlineLocked(
          cardId: snapshot.cardId,
          cardTitle: snapshot.title,
          workingChangeId: snapshot.workingChangeId,
          cardWorkspaceRoot: snapshot.workspaceRoot,
        );
      },
    );

    // Step C (Level 1 re-acquired): settle the merge outcome (including the
    // 6-condition bottom-up auto-archive) from a fresh card read.
    final result = await _stateStore.runTransaction((tx) async {
      final card = _stateStore.getCard(cardId);
      if (card == null) {
        return SyscallResult<BoardCard>.failure(
          CardMutationValidator.cardNotFound(cardId),
        );
      }
      if (card.state != BoardCardState.done) {
        return SyscallResult<BoardCard>.failure(
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'CARD_NOT_DONE',
            message:
                'Card "$cardId" is in state "${card.state.wireValue}", not "done".',
            recoverable: true,
          ),
        );
      }

      if (!mergeRes.ok) {
        final err = mergeRes.error!;
        final needsHuman =
            err.reason == 'MAINLINE_ALREADY_HAS_CONFLICTS' ||
                err.reason ==
                    PendingInputPrompt.reasonMainlineWorkingCopyConflict;
        return _escalateIntegrationFailureLocked(
          tx,
          card: card,
          toState:
              needsHuman ? BoardCardState.needsInput : BoardCardState.blocked,
          integrationStatus: BoardIntegrationStatus.failed,
          diagnosticReason: PendingInputPrompt.reasonMainlineIntegrationFailed,
          error: err,
          triggeredBy: triggeredBy,
          pendingInput: needsHuman
              ? PendingInputPrompt(
                  question:
                      '本流統合に失敗しました（${err.reason}）: ${err.message}',
                  options: const <String>['本流を整理後に再統合する'],
                  contextSummary: err.message,
                  escalationReason:
                      PendingInputPrompt.reasonMainlineIntegrationFailed,
                  requestedAtUtc:
                      _stateStore.clock().toUtc().toIso8601String(),
                )
              : null,
        );
      }

      final merge = mergeRes.value!;
      final nowUtc = _stateStore.clock().toUtc().toIso8601String();

      // Branch B: Card base conflict (Pattern B-1 isolated inside ws-card-*).
      if (merge.outcome == MainlineMergeOutcomeKind.cardBaseConflict) {
        var workingCard = card;
        if (_dagInspector.hasDescendants(cardId)) {
          await _stackedCascadeService.syncCardAndCascadeLocked(
            tx,
            cardId,
            overrideDriver: jjDriver,
            requireCardRepo: false,
          );
          workingCard = _stateStore.getCard(cardId) ?? workingCard;
        }
        final err = SyscallError(
          code: SyscallErrorCode.econflict,
          reason: BoardCard.diagnosticMainlineMergeConflict,
          message:
              'Card "${card.cardId}" conflicted with mainline base (${merge.conflictedFiles.join(', ')}). Isolated in ${card.workspaceName}.',
          recoverable: true,
          details: <String, dynamic>{
            'cardId': card.cardId,
            'conflictedFiles': merge.conflictedFiles,
          },
        );
        return _escalateIntegrationFailureLocked(
          tx,
          card: workingCard.copyWith(
            baseChangeId: merge.newCardBaseChangeId ?? workingCard.baseChangeId,
            commitId: merge.latestCardCommitId ?? workingCard.commitId,
            lastSyncedOpId: merge.opId.isNotEmpty
                ? merge.opId
                : workingCard.lastSyncedOpId,
            hasConflicts: true,
            conflictedFiles: merge.conflictedFiles,
          ),
          toState: BoardCardState.conflict,
          integrationStatus: BoardIntegrationStatus.conflict,
          diagnosticReason: BoardCard.diagnosticMainlineMergeConflict,
          error: err,
          triggeredBy: triggeredBy,
          eventKind: BoardDiscussionEntry.eventKindIntegrationConflict,
        );
      }

      // Branch C: Conflict solely against human uncommitted `@` (`H`).
      if (merge.outcome ==
          MainlineMergeOutcomeKind.mainlineWorkingCopyConflict) {
        final prompt = PendingInputPrompt(
          question:
              '本流の未確定作業コピー (@) と競合しました。本流の変更を commit / stash / 整理した後に再統合を実行してください。',
          options: const <String>['本流を整理したので再統合する'],
          contextSummary: merge.conflictedFiles.join(', '),
          escalationReason:
              PendingInputPrompt.reasonMainlineWorkingCopyConflict,
          requestedAtUtc: nowUtc,
        );
        final err = SyscallError(
          code: SyscallErrorCode.econflict,
          reason: PendingInputPrompt.reasonMainlineWorkingCopyConflict,
          message:
              'Card "${card.cardId}" conflicted with uncommitted mainline working copy @ (${merge.conflictedFiles.join(', ')}).',
          recoverable: true,
          details: <String, dynamic>{
            'cardId': card.cardId,
            'conflictedFiles': merge.conflictedFiles,
          },
        );
        return _escalateIntegrationFailureLocked(
          tx,
          card: card.copyWith(
            conflictedFiles: merge.conflictedFiles,
          ),
          toState: BoardCardState.needsInput,
          integrationStatus: BoardIntegrationStatus.conflict,
          diagnosticReason:
              PendingInputPrompt.reasonMainlineWorkingCopyConflict,
          error: err,
          triggeredBy: triggeredBy,
          eventKind: BoardDiscussionEntry.eventKindIntegrationConflict,
          pendingInput: prompt,
        );
      }

      // Branch A: `integrated` / `alreadyIntegrated` / `skippedEmpty`.
      final isSkippedEmpty =
          merge.outcome == MainlineMergeOutcomeKind.skippedEmpty;
      final nextIntegrationStatus = isSkippedEmpty
          ? BoardIntegrationStatus.skippedEmpty
          : BoardIntegrationStatus.integrated;
      final updatedCard = card
          .copyWith(
            integrationStatus: nextIntegrationStatus,
            integratedCommitId:
                merge.integratedCommitId ?? card.integratedCommitId,
            integrationMergeChangeId:
                merge.mergeChangeId ?? card.integrationMergeChangeId,
            commitId: merge.latestCardCommitId ?? card.commitId,
            integratedAtUtc: nowUtc,
            integratedBy: triggeredBy,
            integrationOpId:
                merge.opId.isNotEmpty ? merge.opId : card.integrationOpId,
            lastSyncedOpId:
                merge.opId.isNotEmpty ? merge.opId : card.lastSyncedOpId,
            hasConflicts: false,
            conflictedFiles: const <String>[],
            clearDiagnosticReason: true,
            clearPendingInput: true,
            updatedAtUtc: nowUtc,
          )
          .withAppendedDiscussion(
            BoardDiscussionEntry(
              timestampUtc: nowUtc,
              actorType: BoardActorType.system.wireValue,
              actorId: triggeredBy,
              eventKind: isSkippedEmpty
                  ? BoardDiscussionEntry.eventKindIntegrationSkippedEmpty
                  : BoardDiscussionEntry.eventKindIntegrated,
              fromState: card.state.wireValue,
              toState: card.state.wireValue,
              message: isSkippedEmpty
                  ? 'Skipped empty card change without polluting mainline.'
                  : 'Integrated card into mainline (commit=${merge.integratedCommitId ?? card.commitId}).',
            ),
            updatedAtUtc: nowUtc,
          );

      final saveRes = await tx.saveCard(updatedCard);
      if (!saveRes.ok) {
        return SyscallResult<BoardCard>.failure(saveRes.error!);
      }
      var saved = saveRes.value!;

      // Cascade to any unarchived stacked descendants.
      if (_dagInspector.hasDescendants(cardId)) {
        final hasUnarchived = _dagInspector
            .descendantsInTopologicalOrder(cardId)
            .any((d) => !d.workspaceArchived);
        if (hasUnarchived) {
          await _stackedCascadeService.syncCardAndCascadeLocked(
            tx,
            cardId,
            overrideDriver: jjDriver,
            requireCardRepo: false,
          );
          saved = _stateStore.getCard(cardId) ?? saved;
        }
      }

      // Deterministic Kind: acceptance finalization ([D-1814]).
      final header = saved.parseAoDevHeader();
      if (header != null &&
          header.isAcceptance &&
          (saved.finalizerCommitId == null ||
              saved.finalizerCommitId!.trim().isEmpty)) {
        final finRes = await finalizer.finalize(
          acceptanceCard: saved,
          header: header,
          allCards: _stateStore.cards,
          jjDriver: jjDriver,
        );
        if (!finRes.ok) {
          final finErr = finRes.error!;
          final prompt = PendingInputPrompt(
            question:
                'PlanStatusMainlineFinalizer の事前検証に失敗しました: ${finErr.message}',
            options: const <String>['90_status.md / plan_index.md を修正後に再統合する'],
            contextSummary: finErr.reason,
            escalationReason: PendingInputPrompt.reasonPlanFinalizerFailed,
            requestedAtUtc: nowUtc,
          );
          return _escalateIntegrationFailureLocked(
            tx,
            card: saved,
            toState: BoardCardState.needsInput,
            integrationStatus: saved.integrationStatus,
            diagnosticReason: PendingInputPrompt.reasonPlanFinalizerFailed,
            error: finErr,
            triggeredBy: triggeredBy,
            eventKind: BoardDiscussionEntry.eventKindPlanFinalizerFailed,
            pendingInput: prompt,
          );
        }

        final fin = finRes.value!;
        final finalizedCard = saved
            .copyWith(
              finalizerChangeId: fin.finalizerChangeId,
              finalizerCommitId: fin.finalizerCommitId,
              integrationOpId:
                  fin.opId.isNotEmpty ? fin.opId : saved.integrationOpId,
              updatedAtUtc: nowUtc,
            )
            .withAppendedDiscussion(
              BoardDiscussionEntry(
                timestampUtc: nowUtc,
                actorType: BoardActorType.system.wireValue,
                actorId: triggeredBy,
                eventKind: BoardDiscussionEntry.eventKindPlanFinalized,
                fromState: saved.state.wireValue,
                toState: saved.state.wireValue,
                message:
                    'Finalized ${header.planDir}/90_status.md and docs/plan_index.md (commit=${fin.finalizerCommitId}).',
              ),
              updatedAtUtc: nowUtc,
            );
        final finSaveRes = await tx.saveCard(finalizedCard);
        if (!finSaveRes.ok) {
          return SyscallResult<BoardCard>.failure(finSaveRes.error!);
        }
        saved = finSaveRes.value!;
      }

      tx.emit(
        BoardEvent(
          kind: BoardEventKind.cardIntegrated,
          cardId: cardId,
          card: saved,
          fromState: saved.state,
          toState: saved.state,
          personaId: saved.assigneePersonaId,
          contextId: 'card:$cardId',
          runPhase: 'task',
          timestampUtc: nowUtc,
          details: <String, dynamic>{
            'integrationStatus': saved.integrationStatus.wireValue,
            if (saved.integratedCommitId != null)
              'integratedCommitId': saved.integratedCommitId,
            if (saved.integrationMergeChangeId != null)
              'integrationMergeChangeId': saved.integrationMergeChangeId,
            if (saved.finalizerCommitId != null)
              'finalizerCommitId': saved.finalizerCommitId,
          },
        ),
      );

      // Auto-promote dependent `backlog` cards whose dependencies are now satisfied ([D-1812]).
      final sortedAll = _stateStore.cards.toList(growable: false)
        ..sort(BoardCard.comparePriority);
      for (final candidate in sortedAll) {
        if (candidate.state != BoardCardState.backlog ||
            candidate.dependsOnCardIds.isEmpty) {
          continue;
        }
        if (_dagInspector.unmetDependencyCardIdsLocked(candidate).isNotEmpty) {
          continue;
        }
        final promoEval = BoardStateMachine.evaluateTransition(
          card: candidate,
          toState: BoardCardState.ready,
          actorType: BoardActorType.system,
          actorPersonaId: 'auto_integrator',
          comment:
              'All upstream dependencies (${candidate.dependsOnCardIds.join(', ')}) are done and integrated into mainline.',
          nowUtc: _stateStore.clock(),
        );
        if (!promoEval.ok) {
          continue;
        }
        final promoEntries = List<BoardDiscussionEntry>.from(
          promoEval.value!.card.discussionLog,
        );
        if (promoEntries.isNotEmpty) {
          final last = promoEntries.removeLast();
          promoEntries.add(
            BoardDiscussionEntry(
              timestampUtc: last.timestampUtc,
              actorType: last.actorType,
              actorId: last.actorId,
              eventKind: BoardDiscussionEntry.eventKindDependencyReadyPromoted,
              fromState: last.fromState,
              toState: last.toState,
              message: last.message,
            ),
          );
        }
        final promotedCard = promoEval.value!.card.copyWith(
          discussionLog: promoEntries,
        );
        final promoSave = await tx.saveCard(
          promotedCard,
          buildEventOnCommit: (savedPromo) => BoardEvent(
            kind: BoardEventKind.cardTransitioned,
            cardId: savedPromo.cardId,
            card: savedPromo,
            fromState: BoardCardState.backlog,
            toState: BoardCardState.ready,
            personaId: savedPromo.assigneePersonaId,
            contextId: 'card:${savedPromo.cardId}',
            runPhase: 'task',
            timestampUtc: nowUtc,
            details: const <String, dynamic>{
              'actorType': 'system',
              'dependencyReadyPromoted': true,
            },
          ),
        );
        if (!promoSave.ok) {
          continue;
        }
        final savedPromo = promoSave.value!;
        if (savedPromo.assigneePersonaId != null || !_stateStore.store.isBotMode) {
          promotedForDispatch.add(savedPromo.cardId);
        }
      }

      // 6-condition AND auto-archive + bottom-up parent chain ([D-1816]).
      if (autoArchiveOnIntegrated) {
        await _deletionArchiveService.tryAutoArchiveCardAndAncestorsLocked(
          tx,
          cardId,
          overrideDriver: jjDriver,
        );
      }

      return SyscallResult<BoardCard>.success(_stateStore.getCard(cardId)!);
    });

    return (
      result: result,
      promotedCardIdsForDispatch: List<String>.unmodifiable(promotedForDispatch),
    );
  }

  /// Validates eligibility & conflict resolution for `retryIntegrateCard` ([D-1810]),
  /// transitioning post-approval escalation states (`conflict` / `needs_input` / `blocked`)
  /// back to `done` before `BoardMainlineIntegrator` re-runs.
  Future<SyscallResult<({BoardCard card, bool needsIntegration})>>
      prepareRetryIntegrateCard({
    required String cardId,
    required BoardActorType actorType,
    String? actorId,
  }) {
    return _stateStore.runTransaction((tx) async {
      final card = _stateStore.getCard(cardId);
      if (card == null) {
        return SyscallResult<({BoardCard card, bool needsIntegration})>.failure(
          CardMutationValidator.cardNotFound(cardId),
        );
      }

      if (card.state == BoardCardState.done) {
        final isAcceptance = card.parseAoDevHeader()?.isAcceptance == true;
        final alreadySatisfied =
            card.integrationStatus == BoardIntegrationStatus.skippedEmpty ||
                (card.integrationStatus == BoardIntegrationStatus.integrated &&
                    (!isAcceptance ||
                        (card.finalizerCommitId != null &&
                            card.finalizerCommitId!.trim().isNotEmpty)));
        return SyscallResult<({BoardCard card, bool needsIntegration})>.success(
          (card: card, needsIntegration: !alreadySatisfied),
        );
      }

      // Enforce Segregation of Duties: cards that never passed independent approval
      // cannot skip review via retry_integrate ([D-1802], [D-1810]).
      if (!card.isPostApprovalIntegrationEscalation) {
        return SyscallResult<({BoardCard card, bool needsIntegration})>.failure(
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'INVALID_BOARD_TRANSITION',
            message:
                'Card "$cardId" in state "${card.state.wireValue}" has not passed independent approval and cannot use retry_integrate.',
            recoverable: true,
            details: <String, dynamic>{
              'cardId': cardId,
              'state': card.state.wireValue,
            },
          ),
        );
      }

      // Inspect workspace conflicts on disk before allowing recovery to `done`.
      var candidate = card;
      final jjDriver = _stateStore.jjDriverForCard(card);
      if (!card.workspaceArchived &&
          jjDriver != null &&
          card.workingChangeId.trim().isNotEmpty &&
          card.workspaceRoot.trim().isNotEmpty &&
          Directory(card.workspaceRoot).existsSync()) {
        final conflictRes = await jjDriver.inspectConflictsNonDestructive(
          rev: card.workingChangeId,
          repositoryPath: card.workspaceRoot,
          namespaceOverride:
              VfsNamespace(workspaceHostRoot: card.workspaceRoot),
        );
        if (!conflictRes.ok) {
          return SyscallResult<({BoardCard card, bool needsIntegration})>.failure(
            conflictRes.error!,
          );
        }
        final info = conflictRes.value!;
        final hasConflicts = info['hasConflicts'] == true;
        final files = List<String>.from(
          (info['files'] as List<dynamic>).cast<String>(),
        );
        final latestCommit = (info['commitId'] as String?)?.trim() ?? '';
        if (hasConflicts) {
          final updatedWithConflicts = card.copyWith(
            hasConflicts: true,
            conflictedFiles: files,
            commitId: latestCommit.isNotEmpty ? latestCommit : card.commitId,
            updatedAtUtc: _stateStore.clock().toUtc().toIso8601String(),
          );
          await tx.saveCard(updatedWithConflicts);
          return SyscallResult<({BoardCard card, bool needsIntegration})>.failure(
            SyscallError(
              code: SyscallErrorCode.econflict,
              reason: 'CARD_STILL_HAS_CONFLICTS',
              message:
                  'Card "$cardId" still has unresolved conflicts in its workspace: ${files.join(', ')}.',
              recoverable: true,
              details: <String, dynamic>{
                'cardId': cardId,
                'conflictedFiles': files,
              },
            ),
          );
        }

        candidate = candidate.copyWith(
          hasConflicts: false,
          conflictedFiles: const <String>[],
          commitId: latestCommit.isNotEmpty ? latestCommit : card.commitId,
        );
      } else {
        candidate = candidate.copyWith(
          hasConflicts: false,
          conflictedFiles: const <String>[],
        );
      }

      final evalRes = BoardStateMachine.evaluateTransition(
        card: candidate,
        toState: BoardCardState.done,
        actorType: actorType,
        actorPersonaId: actorId,
        comment:
            'Recovered from integration escalation; retrying mainline integration.',
        nowUtc: _stateStore.clock(),
      );
      if (!evalRes.ok) {
        return SyscallResult<({BoardCard card, bool needsIntegration})>.failure(
          evalRes.error!,
        );
      }

      var recovered = evalRes.value!.card;
      if (recovered.integrationStatus == BoardIntegrationStatus.conflict ||
          recovered.integrationStatus == BoardIntegrationStatus.failed) {
        recovered = recovered.copyWith(
          integrationStatus: BoardIntegrationStatus.notIntegrated,
        );
      }
      final saveRes = await tx.saveCard(
        recovered,
        buildEventOnCommit: (saved) => BoardEvent(
          kind: BoardEventKind.cardTransitioned,
          cardId: cardId,
          card: saved,
          fromState: card.state,
          toState: saved.state,
          personaId: CardMutationValidator.normalizeOptional(actorId) ??
              saved.assigneePersonaId,
          contextId: 'card:$cardId',
          runPhase: 'task',
          timestampUtc: saved.updatedAtUtc,
          details: <String, dynamic>{
            'actorType': actorType.wireValue,
            'retryIntegrate': true,
          },
        ),
      );
      if (!saveRes.ok) {
        return SyscallResult<({BoardCard card, bool needsIntegration})>.failure(
          saveRes.error!,
        );
      }
      return SyscallResult<({BoardCard card, bool needsIntegration})>.success(
        (card: saveRes.value!, needsIntegration: true),
      );
    });
  }

  /// Rebases a root card (including already-started / non-empty cards when [allowNonEmpty]
  /// is `true`) onto the latest committed mainline base, preserving Jujutsu First-Class
  /// Conflicts without rolling back or transitioning out of `in_progress`, then runs
  /// offline `dart pub get` outside `_cardMutex` if `pubspec.*` changed ([D-1813], [D-001]).
  Future<SyscallResult<BoardCard>> catchUpRootCardToMainline(
    String cardId, {
    bool allowNonEmpty = true,
    String dartExecutable = 'dart',
    Map<String, String>? pubGetEnvironment,
  }) =>
      _catchUpRootCardToMainlineInternal(
        cardId,
        allowNonEmpty: allowNonEmpty,
        requireUnstarted: false,
        dartExecutable: dartExecutable,
        pubGetEnvironment: pubGetEnvironment,
      );

  /// Rebases an unstarted root card onto the latest committed mainline base at execution
  /// start, then runs offline `dart pub get` outside `_cardMutex` if `pubspec.*` changed ([D-1813]).
  Future<SyscallResult<BoardCard>> catchUpUnstartedRootCardToMainline(
    String cardId, {
    String dartExecutable = 'dart',
    Map<String, String>? pubGetEnvironment,
  }) =>
      _catchUpRootCardToMainlineInternal(
        cardId,
        allowNonEmpty: false,
        requireUnstarted: true,
        dartExecutable: dartExecutable,
        pubGetEnvironment: pubGetEnvironment,
      );

  Future<SyscallResult<BoardCard>> _catchUpRootCardToMainlineInternal(
    String cardId, {
    required bool allowNonEmpty,
    required bool requireUnstarted,
    String dartExecutable = 'dart',
    Map<String, String>? pubGetEnvironment,
  }) async {
    var shouldRunPubGet = false;
    String? wsRootForPubGet;

    final result = await _stateStore.runTransaction((tx) async {
      final card = _stateStore.getCard(cardId);
      if (card == null) {
        return SyscallResult<BoardCard>.failure(
          CardMutationValidator.cardNotFound(cardId),
        );
      }
      if (card.workspaceArchived ||
          card.parentTaskId != null ||
          (requireUnstarted &&
              (card.reworkCount != 0 ||
                  card.implementedByPersonaIds.isNotEmpty)) ||
          card.workingChangeId.trim().isEmpty ||
          card.workspaceRoot.trim().isEmpty ||
          !Directory(p.join(card.workspaceRoot, '.jj')).existsSync()) {
        return SyscallResult<BoardCard>.success(card);
      }
      final jjDriver = _stateStore.jjDriverForCard(card);
      if (jjDriver == null) {
        return SyscallResult<BoardCard>.success(card);
      }

      final rebaseRes = await jjDriver
          .runSerializedSession<SyscallResult<RebaseUnstartedCardResult>>((tx) {
        final integrator = JjMainlineCardIntegrator(
          cliRunner: tx.cliRunner,
          workspaceManager: tx.workspaceManager,
          workspaceHostRoot: tx.workspaceHostRoot,
        );
        return integrator.rebaseUnstartedCardToLatestMainlineLocked(
          workingChangeId: card.workingChangeId,
          currentBaseChangeId: card.baseChangeId,
          cardWorkspaceRoot: card.workspaceRoot,
          allowNonEmpty: allowNonEmpty,
        );
      });
      if (!rebaseRes.ok) {
        return SyscallResult<BoardCard>.failure(rebaseRes.error!);
      }
      final r = rebaseRes.value!;
      if (!r.rebased) {
        return SyscallResult<BoardCard>.success(card);
      }

      final nowUtc = _stateStore.clock().toUtc().toIso8601String();
      final updated = card.copyWith(
        baseChangeId: r.baseChangeId,
        commitId: r.commitId.isNotEmpty ? r.commitId : card.commitId,
        lastSyncedOpId: r.opId.isNotEmpty ? r.opId : card.lastSyncedOpId,
        hasConflicts: r.hasConflicts,
        conflictedFiles:
            r.hasConflicts ? r.conflictedFiles : const <String>[],
        updatedAtUtc: nowUtc,
      );
      final saveRes = await tx.saveCard(
        updated,
        buildEventOnCommit: (saved) => BoardEvent(
          kind: BoardEventKind.cardUpdated,
          cardId: cardId,
          card: saved,
          toState: saved.state,
          personaId: saved.assigneePersonaId,
          contextId: 'card:$cardId',
          runPhase: 'task',
          timestampUtc: nowUtc,
          details: <String, dynamic>{
            'rebasedToMainlineBase': r.baseChangeId,
            'pubspecChanged': r.pubspecChanged,
            'hasConflicts': r.hasConflicts,
            'conflictedFiles': r.conflictedFiles,
          },
        ),
      );
      if (!saveRes.ok) {
        return SyscallResult<BoardCard>.failure(saveRes.error!);
      }
      shouldRunPubGet = r.pubspecChanged && _stateStore.resolvePubOffline;
      wsRootForPubGet = saveRes.value!.workspaceRoot;
      return SyscallResult<BoardCard>.success(saveRes.value!);
    });

    if (result.ok && shouldRunPubGet && wsRootForPubGet != null) {
      await JjWorkspaceOps.runDartPubGetOfflineSafe(
        workspaceRoot: wsRootForPubGet!,
        dartExecutable: dartExecutable,
        environment: pubGetEnvironment,
      );
    }
    return result;
  }

  Future<SyscallResult<BoardCard>> _escalateIntegrationFailureLocked(
    LedgerTransaction tx, {
    required BoardCard card,
    required BoardCardState toState,
    required BoardIntegrationStatus integrationStatus,
    required String diagnosticReason,
    required SyscallError error,
    required String triggeredBy,
    String eventKind = BoardDiscussionEntry.eventKindIntegrationFailed,
    PendingInputPrompt? pendingInput,
  }) async {
    final nowUtc = _stateStore.clock().toUtc().toIso8601String();
    final evalRes = BoardStateMachine.evaluateTransition(
      card: card,
      toState: toState,
      actorType: BoardActorType.system,
      actorPersonaId: 'auto_integrator',
      comment: error.message,
      pendingInput: pendingInput,
      nowUtc: _stateStore.clock(),
    );
    if (!evalRes.ok) {
      return SyscallResult<BoardCard>.failure(evalRes.error!);
    }

    final baseEscalated = evalRes.value!.card;
    final entries = List<BoardDiscussionEntry>.from(baseEscalated.discussionLog);
    if (entries.isNotEmpty) {
      final last = entries.removeLast();
      entries.add(
        BoardDiscussionEntry(
          timestampUtc: last.timestampUtc,
          actorType: last.actorType,
          actorId: last.actorId,
          eventKind: eventKind,
          fromState: last.fromState,
          toState: last.toState,
          message: last.message,
        ),
      );
    }
    final updated = baseEscalated.copyWith(
      integrationStatus: integrationStatus,
      diagnosticReason: diagnosticReason,
      discussionLog: entries,
      updatedAtUtc: nowUtc,
    );

    final saveRes = await tx.saveCard(updated);
    if (!saveRes.ok) {
      return SyscallResult<BoardCard>.failure(saveRes.error!);
    }
    final saved = saveRes.value!;
    tx.emit(
      BoardEvent(
        kind: BoardEventKind.cardTransitioned,
        cardId: card.cardId,
        card: saved,
        fromState: card.state,
        toState: saved.state,
        personaId: saved.assigneePersonaId,
        contextId: 'card:${card.cardId}',
        runPhase: 'task',
        timestampUtc: nowUtc,
        details: <String, dynamic>{
          'actorType': BoardActorType.system.wireValue,
          'reason': error.reason,
        },
      ),
    );
    tx.emit(
      BoardEvent(
        kind: BoardEventKind.cardIntegrationFailed,
        cardId: card.cardId,
        card: saved,
        fromState: card.state,
        toState: saved.state,
        personaId: saved.assigneePersonaId,
        contextId: 'card:${card.cardId}',
        runPhase: 'task',
        timestampUtc: nowUtc,
        details: <String, dynamic>{
          'reason': error.reason,
          'message': error.message,
          'integrationStatus': saved.integrationStatus.wireValue,
          if (saved.conflictedFiles.isNotEmpty)
            'conflictedFiles': saved.conflictedFiles,
        },
      ),
    );
    return SyscallResult<BoardCard>.failure(error);
  }
}
