import 'package:path/path.dart' as p;

import '../core_deps.dart';
import '../domain/board_card.dart';
import '../jj/jj_plan_squash_ops.dart';
import '../ledger/board_events.dart';
import '../ledger/card_validation_policy.dart';
import '../ledger/ledger_state_store.dart';
import 'audited_approval_executor.dart';
import 'plan_status_mainline_finalizer.dart';

/// Outcome of the §2.3 6-step plan squash orchestration ([D-2013]).
typedef PlanSquashOutcome = ({
  String normPlanDir,
  PlanSquashResult squashResult,
  List<BoardCard> updatedCards,
});

/// Plan Squash membership validation and post-squash ledger recording service ([D-1914]).
class PlanSquashService {
  const PlanSquashService({
    required LedgerStateStore stateStore,
  }) : _stateStore = stateStore;

  final LedgerStateStore _stateStore;

  /// Reads and validates plan-squash membership & pre-conditions under a brief Level 1 lock ([D-1815]).
  Future<
      SyscallResult<
          ({
            String normPlanDir,
            List<BoardCard> planCards,
            List<String> planChangeIds,
            JjDriver jjDriver,
          })>> readPlanSquashInputs({
    String? planDir,
    String? cardId,
  }) {
    return _stateStore.runTransaction((tx) async {
      final String? normPlanDir;
      if (planDir != null && planDir.trim().isNotEmpty) {
        normPlanDir = AoDevCardHeader.normalizePlanDir(planDir);
        if (normPlanDir == null || !normPlanDir.startsWith('docs/plan_')) {
          return SyscallResult<
              ({
                String normPlanDir,
                List<BoardCard> planCards,
                List<String> planChangeIds,
                JjDriver jjDriver,
              })>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_PLAN_DIR',
              message: 'Invalid planDir "$planDir".',
              recoverable: true,
            ),
          );
        }
      } else if (cardId != null && cardId.trim().isNotEmpty) {
        final target = _stateStore.getCard(cardId.trim());
        if (target == null) {
          return SyscallResult<
              ({
                String normPlanDir,
                List<BoardCard> planCards,
                List<String> planChangeIds,
                JjDriver jjDriver,
              })>.failure(CardMutationValidator.cardNotFound(cardId.trim()));
        }
        final header = target.parseAoDevHeader();
        if (header == null) {
          return SyscallResult<
              ({
                String normPlanDir,
                List<BoardCard> planCards,
                List<String> planChangeIds,
                JjDriver jjDriver,
              })>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'MISSING_PLAN_HEADER',
              message:
                  'Card "$cardId" does not carry a valid "Plan: <dir> | Kind: <kind>" header.',
              recoverable: true,
            ),
          );
        }
        normPlanDir = header.planDir;
      } else {
        return const SyscallResult<
            ({
              String normPlanDir,
              List<BoardCard> planCards,
              List<String> planChangeIds,
              JjDriver jjDriver,
            })>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message:
                'Either planDir or cardId is required for board_plan_squash.',
            recoverable: true,
          ),
        );
      }

      final planCards = _stateStore.cards
          .where((c) => c.parseAoDevHeader()?.planDir == normPlanDir)
          .toList(growable: false)
        ..sort(BoardCard.comparePriority);
      if (planCards.isEmpty) {
        return SyscallResult<
            ({
              String normPlanDir,
              List<BoardCard> planCards,
              List<String> planChangeIds,
              JjDriver jjDriver,
            })>.failure(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'PLAN_CARDS_NOT_FOUND',
            message: 'No board cards found for plan "$normPlanDir".',
            recoverable: true,
          ),
        );
      }

      for (final c in planCards) {
        final h = c.parseAoDevHeader();
        final finReady = h?.isAcceptance != true ||
            (c.finalizerCommitId != null &&
                c.finalizerCommitId!.trim().isNotEmpty);
        if (c.state != BoardCardState.done ||
            !c.integrationStatus.isSatisfiedForDependency ||
            !finReady) {
          return SyscallResult<
              ({
                String normPlanDir,
                List<BoardCard> planCards,
                List<String> planChangeIds,
                JjDriver jjDriver,
              })>.failure(
            SyscallError(
              code: SyscallErrorCode.econflict,
              reason: 'PLAN_NOT_FULLY_INTEGRATED',
              message:
                  'Cannot squash plan "$normPlanDir" because card "${c.cardId}" is not done, integrated, and finalized (state=${c.state.wireValue}, integrationStatus=${c.integrationStatus.wireValue}).',
              recoverable: true,
            ),
          );
        }
      }

      if (planCards.every(
        (c) =>
            c.squashedCommitId != null &&
            c.squashedCommitId!.trim().isNotEmpty,
      )) {
        return SyscallResult<
            ({
              String normPlanDir,
              List<BoardCard> planCards,
              List<String> planChangeIds,
              JjDriver jjDriver,
            })>.failure(
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'PLAN_ALREADY_SQUASHED',
            message: 'Plan "$normPlanDir" has already been squashed.',
            recoverable: true,
          ),
        );
      }

      final driver = _stateStore.jjDriverForCard(planCards.first);
      if (driver == null) {
        return SyscallResult<
            ({
              String normPlanDir,
              List<BoardCard> planCards,
              List<String> planChangeIds,
              JjDriver jjDriver,
            })>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'NOT_A_JJ_REPO',
            message:
                'Target repository for plan "$normPlanDir" is unavailable.',
            recoverable: true,
          ),
        );
      }
      final expectedRepoKey =
          JjRepositoryIdentity.tryResolve(driver.workspaceHostRoot)
              .value
              ?.canonicalStoreKey;

      final planChangeIds = <String>[];
      final seenIds = <String>{};
      void addChangeId(String? raw) {
        if (raw == null) {
          return;
        }
        final trimmed = raw.trim();
        if (JjCliRunner.validJjChangeIdPattern.hasMatch(trimmed) &&
            seenIds.add(trimmed)) {
          planChangeIds.add(trimmed);
        }
      }

      for (final c in planCards) {
        final cRepoKey = JjRepositoryIdentity.tryResolve(c.targetWorkspaceDir)
            .value
            ?.canonicalStoreKey;
        if (expectedRepoKey != null &&
            cRepoKey != null &&
            cRepoKey != expectedRepoKey) {
          return SyscallResult<
              ({
                String normPlanDir,
                List<BoardCard> planCards,
                List<String> planChangeIds,
                JjDriver jjDriver,
              })>.failure(
            SyscallError(
              code: SyscallErrorCode.econflict,
              reason: 'PLAN_SQUASH_UNSAFE_RANGE',
              message:
                  'Plan "$normPlanDir" spans multiple repositories and cannot be squashed as one commit.',
              recoverable: true,
            ),
          );
        }
        if (c.integrationStatus == BoardIntegrationStatus.integrated) {
          addChangeId(c.workingChangeId);
        }
        addChangeId(c.integrationMergeChangeId);
        addChangeId(c.finalizerChangeId);
      }

      return SyscallResult<
          ({
            String normPlanDir,
            List<BoardCard> planCards,
            List<String> planChangeIds,
            JjDriver jjDriver,
          })>.success(
        (
          normPlanDir: normPlanDir,
          planCards: List<BoardCard>.unmodifiable(planCards),
          planChangeIds: List<String>.unmodifiable(planChangeIds),
          jjDriver: driver,
        ),
      );
    });
  }

  /// Persists `squashedChangeId` / `squashedCommitId` onto all cards of [planCardIds]
  /// under `_cardMutex` and emits [BoardEventKind.planSquashed] after unlock ([D-1815]).
  Future<SyscallResult<List<BoardCard>>> recordPlanSquashed({
    required String normPlanDir,
    required List<String> planCardIds,
    required PlanSquashResult squashResult,
  }) {
    return _stateStore.runTransaction((tx) async {
      final nowUtc = _stateStore.clock().toUtc().toIso8601String();
      final updatedCards = <BoardCard>[];
      for (final id in planCardIds) {
        final card = _stateStore.getCard(id);
        if (card == null) {
          continue;
        }
        final updated = card
            .copyWith(
              squashedChangeId: squashResult.squashedChangeId,
              squashedCommitId: squashResult.squashedCommitId,
              integratedCommitId: squashResult.squashedCommitId,
              commitId: squashResult.squashedCommitId,
              integrationOpId: squashResult.opId,
              updatedAtUtc: nowUtc,
            )
            .withAppendedDiscussion(
              BoardDiscussionEntry(
                timestampUtc: nowUtc,
                actorType: BoardActorType.system.wireValue,
                actorId: 'board_plan_squash',
                eventKind: BoardDiscussionEntry.eventKindPlanSquashed,
                fromState: card.state.wireValue,
                toState: card.state.wireValue,
                message:
                    'Plan squashed into 1 commit: squashedChangeId=${squashResult.squashedChangeId}, squashedCommitId=${squashResult.squashedCommitId}.',
              ),
              updatedAtUtc: nowUtc,
            );
        final saveRes = await tx.saveCard(updated);
        if (!saveRes.ok) {
          return SyscallResult<List<BoardCard>>.failure(saveRes.error!);
        }
        updatedCards.add(saveRes.value!);
      }

      final primaryCardId =
          updatedCards.isNotEmpty ? updatedCards.last.cardId : '';
      tx.emit(
        BoardEvent(
          kind: BoardEventKind.planSquashed,
          cardId: primaryCardId,
          card: updatedCards.isNotEmpty ? updatedCards.last : null,
          toState: BoardCardState.done,
          timestampUtc: nowUtc,
          details: <String, dynamic>{
            'planDir': normPlanDir,
            'squashedChangeId': squashResult.squashedChangeId,
            'squashedCommitId': squashResult.squashedCommitId,
            'squashedCardIds':
                updatedCards.map((c) => c.cardId).toList(growable: false),
            'opId': squashResult.opId,
          },
        ),
      );
      return SyscallResult<List<BoardCard>>.success(
        List<BoardCard>.unmodifiable(updatedCards),
      );
    });
  }

  /// Step 2 of §2.3 ([D-2013]): non-destructive Guard 1 / Guard 2 preflight
  /// under Level 2 `jjDriver.runSerializedSession`, returning the
  /// [PlanSquashPreflight] preview with Level 2 released on completion.
  /// NO Level 1 lock is held or acquired here ([D-2006]).
  Future<SyscallResult<PlanSquashPreflight>> preflightPlanSquash({
    required JjDriver jjDriver,
    required List<String> planChangeIds,
  }) {
    return jjDriver.runSerializedSession(
      (tx) => JjPlanSquashOps(
        cliRunner: tx.cliRunner,
        workspaceHostRoot: tx.workspaceHostRoot,
      ).preflightPlanSquashLocked(planChangeIds: planChangeIds),
    );
  }

  /// Step 5 of §2.3 ([D-2013]): atomic plan squash under Level 2
  /// `jjDriver.runAtomicOps`. On `!r.ok` or exception, `runAtomicOps`
  /// auto-restores `jj op restore <preOpId>` ([D-2006]). NO Level 1 lock is
  /// held or acquired here.
  Future<SyscallResult<PlanSquashResult>> executePlanSquashAtomically({
    required JjDriver jjDriver,
    required List<String> planChangeIds,
    required PlanSquashPreflight expectedPreflight,
    required String commitMessage,
    String? relStatusMdPath,
    String Function(String currentContent, String squashedChangeId)?
        statusMdUpdater,
  }) {
    return jjDriver.runAtomicOps<PlanSquashResult>(
      repositoryPath: jjDriver.workspaceHostRoot,
      action: (tx, preOpId) => JjPlanSquashOps(
        cliRunner: tx.cliRunner,
        workspaceHostRoot: tx.workspaceHostRoot,
      ).executePlanSquashLocked(
        planChangeIds: planChangeIds,
        expectedBaseCommitId: expectedPreflight.cBaseCommitId,
        expectedPlanTipChangeId: expectedPreflight.planTipChangeId,
        commitMessage: commitMessage,
        relStatusMdPath: relStatusMdPath,
        statusMdUpdater: statusMdUpdater,
      ),
    );
  }

  /// §2.3 lock-free approval-gate orchestration ([D-2013]):
  /// Step 1 `readPlanSquashInputs` (Level 1, released) -> Step 2
  /// `preflightPlanSquash` (`runSerializedSession`, released) -> Step 3
  /// [AuditedApprovalExecutor] approval wait with ZERO Level 1 / Level 2
  /// locks held -> Step 4 `readPlanSquashInputs` re-validation (Level 1,
  /// released) -> Step 5 `executePlanSquashAtomically` (`runAtomicOps`) ->
  /// Step 6 `recordPlanSquashed` (Level 1 completion recording).
  Future<SyscallResult<PlanSquashOutcome>> squashPlanCommits({
    String? planDir,
    String? cardId,
    String? message,
    required ApprovalGate? approvalGate,
    AuditedApprovalExecutor? approvalExecutor,
    AuditLogger? auditLogger,
    required String sessionId,
    Pid pid = 1,
    CancellationToken? cancelToken,
  }) async {
    // Step 1 (Level 1 read, released on return).
    final inputsRes = await readPlanSquashInputs(
      planDir: planDir,
      cardId: cardId,
    );
    if (!inputsRes.ok) {
      return SyscallResult<PlanSquashOutcome>.failure(inputsRes.error!);
    }
    final inputs = inputsRes.value!;
    final normPlanDir = inputs.normPlanDir;
    final planFolderName = p.posix.basename(normPlanDir);
    final jjDriver = inputs.jjDriver;

    // Step 2 (Level 2 `runSerializedSession` preflight, released on return).
    final preflightRes = await preflightPlanSquash(
      jjDriver: jjDriver,
      planChangeIds: inputs.planChangeIds,
    );
    if (!preflightRes.ok) {
      return SyscallResult<PlanSquashOutcome>.failure(preflightRes.error!);
    }
    final preflight = preflightRes.value!;
    final commitMessage = (message != null && message.trim().isNotEmpty)
        ? message.trim()
        : 'feat($planFolderName): squash ${preflight.commitCount} plan commits';

    final argsSummary = <String, dynamic>{
      'planDir': normPlanDir,
      'baseCommitId': preflight.shortBaseCommitId,
      'planTipChangeId': preflight.planTipChangeId,
      'commitCount': preflight.commitCount,
    };

    final executor = approvalExecutor ??
        AuditedApprovalExecutor(clock: _stateStore.clock);

    // Step 3 (lock-free approval) + Step 4 (re-validation) + Step 5 (atomic
    // execute) + Step 6 (completion recording) via the audited template.
    return executor.execute<PlanSquashOutcome>(
      syscallName: 'board_plan_squash',
      sessionId: sessionId,
      pid: pid,
      argsSummary: argsSummary,
      approvalGate: approvalGate,
      auditLogger: auditLogger,
      targetWorkspaceDir: jjDriver.workspaceHostRoot,
      cancelToken: cancelToken,
      missingGateMessage:
          'An ApprovalGate is required to authorize board_plan_squash.',
      deniedMessage: 'Plan squash was denied by user.',
      cancelledMessage: 'Plan squash approval was cancelled.',
      buildApprovalRequest: () => ApprovalRequest(
        requestId: 'sq_${_stateStore.clock().toUtc().microsecondsSinceEpoch}_$pid',
        sessionId: sessionId,
        pid: pid,
        syscallName: 'board_plan_squash',
        title:
            'Squash plan commits ($planFolderName: ${preflight.commitCount} commits -> 1)',
        kind: 'edit',
        argsSummary: argsSummary,
        content: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'content',
            'content': <String, dynamic>{
              'type': 'text',
              'text': preflight.diffPreview,
            },
          },
        ],
        metadata: <String, dynamic>{
          'planDir': normPlanDir,
          'commitCount': preflight.commitCount,
          'planChangeIds': inputs.planChangeIds,
        },
      ),
      revalidateAfterApproval: () async {
        // Step 4 (Level 1 short re-validation, released on return).
        final reInputsRes = await readPlanSquashInputs(
          planDir: normPlanDir,
          cardId: cardId,
        );
        if (!reInputsRes.ok ||
            !_unorderedEquals(
              reInputsRes.value!.planCards.map((c) => c.cardId).toList(),
              inputs.planCards.map((c) => c.cardId).toList(),
            ) ||
            !_unorderedEquals(
              reInputsRes.value!.planChangeIds,
              inputs.planChangeIds,
            )) {
          return SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'PLAN_SQUASH_STALE_STATE',
            message:
                'Plan cards for "$normPlanDir" changed while awaiting approval.',
            recoverable: true,
            details: !reInputsRes.ok
                ? reInputsRes.error!.details
                : const <String, dynamic>{},
          );
        }
        return null;
      },
      executeApproved: (_) async {
        // Step 5 (Level 2 `runAtomicOps` squash execution).
        final execRes = await executePlanSquashAtomically(
          jjDriver: jjDriver,
          planChangeIds: inputs.planChangeIds,
          expectedPreflight: preflight,
          commitMessage: commitMessage,
          relStatusMdPath: '$normPlanDir/90_status.md',
          statusMdUpdater: PlanStatusMainlineFinalizer.updateStatusMdForPlanSquash,
        );
        if (!execRes.ok) {
          return SyscallResult<AuditedExecutionOutcome<PlanSquashOutcome>>.failure(
            execRes.error!,
          );
        }

        // Step 6 (Level 1 completion recording).
        final sq = execRes.value!;
        final planCardIds =
            inputs.planCards.map((c) => c.cardId).toList(growable: false);
        final saveCardsRes = await recordPlanSquashed(
          normPlanDir: normPlanDir,
          planCardIds: planCardIds,
          squashResult: sq,
        );
        if (!saveCardsRes.ok) {
          return SyscallResult<AuditedExecutionOutcome<PlanSquashOutcome>>.failure(
            saveCardsRes.error!,
          );
        }

        return SyscallResult<AuditedExecutionOutcome<PlanSquashOutcome>>.success(
          AuditedExecutionOutcome<PlanSquashOutcome>(
            value: (
              normPlanDir: normPlanDir,
              squashResult: sq,
              updatedCards: saveCardsRes.value!,
            ),
            jjChangeId: sq.squashedChangeId,
            jjOpId: sq.opId,
            resultSummary: <String, dynamic>{
              'squashedChangeId': sq.squashedChangeId,
              'squashedCommitId': sq.squashedCommitId,
              'statusMdUpdated': sq.statusMdUpdated,
            },
          ),
        );
      },
    );
  }

  static bool _unorderedEquals(List<String> a, List<String> b) {
    if (a.length != b.length) {
      return false;
    }
    final remaining = <String>{...a};
    for (final entry in b) {
      if (!remaining.remove(entry)) {
        return false;
      }
    }
    return remaining.isEmpty;
  }
}
