import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import 'jj_cli_runner.dart';
import 'jj_workspace_manager.dart';

/// Outcome classification for integrating a completed card into mainline ([D-1805], [D-1806]).
enum MainlineMergeOutcomeKind {
  integrated,
  alreadyIntegrated,
  skippedEmpty,
  cardBaseConflict,
  mainlineWorkingCopyConflict,
}

/// Result of [JjMainlineMergeOps.integrateCardIntoMainlineLocked] ([D-1805], [D-1806]).
class MainlineMergeResult {
  const MainlineMergeResult({
    required this.outcome,
    this.integratedCommitId,
    this.mergeChangeId,
    this.newCardBaseChangeId,
    this.latestCardCommitId,
    this.conflictedFiles = const <String>[],
    required this.opId,
  });

  final MainlineMergeOutcomeKind outcome;
  final String? integratedCommitId;
  final String? mergeChangeId;
  final String? newCardBaseChangeId;
  final String? latestCardCommitId;
  final List<String> conflictedFiles;
  final String opId;

  bool get isIntegrated =>
      outcome == MainlineMergeOutcomeKind.integrated ||
      outcome == MainlineMergeOutcomeKind.alreadyIntegrated ||
      outcome == MainlineMergeOutcomeKind.skippedEmpty;
}

/// Result of rebasing an unstarted root card workspace onto the latest committed mainline base ([D-1807]).
class RebaseUnstartedCardResult {
  const RebaseUnstartedCardResult({
    required this.rebased,
    required this.baseChangeId,
    required this.commitId,
    required this.opId,
    this.pubspecChanged = false,
    this.skipReason,
  });

  final bool rebased;
  final String baseChangeId;
  final String commitId;
  final String opId;
  final bool pubspecChanged;
  final String? skipReason;
}

/// Non-destructive preflight analysis and preview for plan-level squash ([D-1808]).
class PlanSquashPreflight {
  const PlanSquashPreflight({
    required this.precheckOpId,
    required this.cBaseCommitId,
    required this.shortBaseCommitId,
    required this.planTipChangeId,
    required this.planTipCommitId,
    required this.commitCount,
    required this.targetCommitIds,
    required this.targetChangeIds,
    required this.diffSummary,
    required this.diffPreview,
  });

  final String precheckOpId;
  final String cBaseCommitId;
  final String shortBaseCommitId;
  final String planTipChangeId;
  final String planTipCommitId;
  final int commitCount;
  final List<String> targetCommitIds;
  final List<String> targetChangeIds;
  final String diffSummary;
  final String diffPreview;
}

/// Result of executing a plan-level non-interactive squash ([D-1808]).
class PlanSquashResult {
  const PlanSquashResult({
    required this.squashedChangeId,
    required this.squashedCommitId,
    required this.opId,
    required this.cBaseCommitId,
    required this.previousPlanTipChangeId,
    required this.statusMdUpdated,
  });

  final String squashedChangeId;
  final String squashedCommitId;
  final String opId;
  final String cBaseCommitId;
  final String previousPlanTipChangeId;
  final bool statusMdUpdated;
}

/// Lock-free Jujutsu (`jj 0.48.0`) mainline merge, conflict isolation, unstarted root rebase,
/// and plan-level squash operations ([D-1805]..[D-1808]).
///
/// All `*Locked` methods MUST be invoked while the caller holds Level 2 (`JjDriver._mutex`).
class JjMainlineMergeOps {
  const JjMainlineMergeOps({
    required this.cliRunner,
    required this.workspaceManager,
    required this.workspaceHostRoot,
  });

  final JjCliRunner cliRunner;
  final JjWorkspaceManager workspaceManager;
  final String workspaceHostRoot;

  static const String _rootCommitId = '0000000000000000000000000000000000000000';

  /// Integrates `<W_c>` ([workingChangeId]) into mainline `@` without intermediate empty commits
  /// and without disturbing uncommitted human WIP `H` on `@` ([D-1805], [D-1806]).
  Future<SyscallResult<MainlineMergeResult>> integrateCardIntoMainlineLocked({
    required String cardId,
    required String cardTitle,
    required String workingChangeId,
    String? cardWorkspaceRoot,
  }) async {
    final idErr = JjCliRunner.validateChangeId(
      workingChangeId,
      fieldName: 'workingChangeId',
    );
    if (idErr != null) {
      return SyscallResult<MainlineMergeResult>.failure(idErr);
    }
    final trimmedWc = workingChangeId.trim();
    final wcRevset = 'change_id($trimmedWc) ~ root()';

    // 1. Snapshot card workspace if present on disk and verify <W_c> exists uniquely.
    if (cardWorkspaceRoot != null &&
        cardWorkspaceRoot.trim().isNotEmpty &&
        Directory(cardWorkspaceRoot).existsSync()) {
      final cardSnap = await cliRunner.readCurrentOpId(
        ignoreWorkingCopy: false,
        autoUpdateStale: true,
        repositoryPath: cardWorkspaceRoot,
      );
      if (!cardSnap.ok) {
        return SyscallResult<MainlineMergeResult>.failure(cardSnap.error!);
      }
    }

    final cardLogRes = await cliRunner.logJson(revset: wcRevset, limit: 2);
    if (!cardLogRes.ok) {
      return SyscallResult<MainlineMergeResult>.failure(cardLogRes.error!);
    }
    final cardRows = cardLogRes.value!;
    if (cardRows.isEmpty) {
      return SyscallResult<MainlineMergeResult>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'WORKING_CHANGE_NOT_FOUND',
          message:
              'Card "$cardId" working change "$trimmedWc" was not found in repository.',
          recoverable: false,
        ),
      );
    }
    if (cardRows.length > 1) {
      return SyscallResult<MainlineMergeResult>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'DIVERGENT_CARD_CHANGE',
          message:
              'Card "$cardId" working change "$trimmedWc" is divergent (${cardRows.length} commits).',
          recoverable: true,
        ),
      );
    }
    final cardRow = cardRows.first;
    final cardCommitId = (cardRow['commit_id'] as String?)?.trim() ?? '';
    final cardEmpty = cardRow['empty'] == true;

    final cardConflictRes = await cliRunner.readConflictedFiles(rev: wcRevset);
    if (!cardConflictRes.ok) {
      return SyscallResult<MainlineMergeResult>.failure(
        cardConflictRes.error!,
      );
    }
    if (cardConflictRes.value!.hasConflicts) {
      final opRes = await cliRunner.readCurrentOpId(ignoreWorkingCopy: true);
      return SyscallResult<MainlineMergeResult>.success(
        MainlineMergeResult(
          outcome: MainlineMergeOutcomeKind.cardBaseConflict,
          latestCardCommitId: cardConflictRes.value!.commitId,
          conflictedFiles: cardConflictRes.value!.conflictedFiles,
          opId: opRes.ok ? opRes.value! : '',
        ),
      );
    }

    // 2. Snapshot mainline @, record preOpId, and enforce fail-closed conflict & VCS idempotency checks.
    final preOpRes = await cliRunner.readCurrentOpId(
      ignoreWorkingCopy: false,
      autoUpdateStale: true,
    );
    if (!preOpRes.ok) {
      return SyscallResult<MainlineMergeResult>.failure(preOpRes.error!);
    }
    final preOpId = preOpRes.value!;

    final mainWcRes = await cliRunner.logJson(revset: '@', limit: 1);
    if (!mainWcRes.ok) {
      return SyscallResult<MainlineMergeResult>.failure(mainWcRes.error!);
    }
    if (mainWcRes.value!.isEmpty) {
      return const SyscallResult<MainlineMergeResult>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'JJ_EMPTY_STATUS',
          message: 'Mainline jj log -r @ returned no commit metadata.',
          recoverable: false,
        ),
      );
    }
    var mainWc = mainWcRes.value!.first;
    var wcId = (mainWc['change_id'] as String?)?.trim() ?? '';
    var wcEmpty = mainWc['empty'] == true;
    var wcParents = mainWc['parents'] is List
        ? (mainWc['parents'] as List)
        : const <Object?>[];
    final wcConflict = mainWc['conflict'] == true;

    if (wcConflict) {
      return const SyscallResult<MainlineMergeResult>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'MAINLINE_ALREADY_HAS_CONFLICTS',
          message:
              'Mainline working copy @ already contains unresolved conflicts.',
          recoverable: true,
        ),
      );
    }

    // VCS idempotency check: already reachable from @- (or @ when @ is a clean 2+ parent merge).
    final ancRes = await cliRunner.logJson(
      revset: '(::@- ~ root()) & change_id($trimmedWc)',
      limit: 1,
    );
    if (!ancRes.ok) {
      return SyscallResult<MainlineMergeResult>.failure(ancRes.error!);
    }
    if (ancRes.value!.isNotEmpty) {
      final hitCommit =
          (ancRes.value!.first['commit_id'] as String?)?.trim() ?? cardCommitId;
      return SyscallResult<MainlineMergeResult>.success(
        MainlineMergeResult(
          outcome: MainlineMergeOutcomeKind.alreadyIntegrated,
          integratedCommitId: hitCommit,
          latestCardCommitId: hitCommit,
          opId: preOpId,
        ),
      );
    }
    if (wcParents.length >= 2) {
      final mergeAncRes = await cliRunner.logJson(
        revset: '(::@ ~ root()) & change_id($trimmedWc)',
        limit: 1,
      );
      if (!mergeAncRes.ok) {
        return SyscallResult<MainlineMergeResult>.failure(mergeAncRes.error!);
      }
      if (mergeAncRes.value!.isNotEmpty) {
        final hitCommit =
            (mergeAncRes.value!.first['commit_id'] as String?)?.trim() ??
                cardCommitId;
        return SyscallResult<MainlineMergeResult>.success(
          MainlineMergeResult(
            outcome: MainlineMergeOutcomeKind.alreadyIntegrated,
            integratedCommitId: hitCommit,
            latestCardCommitId: hitCommit,
            opId: preOpId,
          ),
        );
      }
    }

    // 3. Skip empty no-op cards without polluting mainline history.
    if (cardEmpty) {
      final diffSumRes = await cliRunner.diffSummary(rev: wcRevset);
      if (!diffSumRes.ok) {
        return SyscallResult<MainlineMergeResult>.failure(diffSumRes.error!);
      }
      if (diffSumRes.value!.trim().isEmpty) {
        return SyscallResult<MainlineMergeResult>.success(
          MainlineMergeResult(
            outcome: MainlineMergeOutcomeKind.skippedEmpty,
            latestCardCommitId: cardCommitId,
            opId: preOpId,
          ),
        );
      }
    }

    final sanitizedTitle = _sanitizeCommitTitle(cardId, cardTitle);

    // Normalize empty 2+ parent merge @ into a fresh single-parent empty @ before Case 1a/1b.
    if (wcEmpty && wcParents.length >= 2) {
      final newAboveMerge = await cliRunner.newRevision(
        parentRevs: const <String>['@'],
      );
      if (!newAboveMerge.ok) {
        await cliRunner.opRestore(opId: preOpId);
        return SyscallResult<MainlineMergeResult>.failure(newAboveMerge.error!);
      }
      final refreshedWc = await cliRunner.logJson(revset: '@', limit: 1);
      if (!refreshedWc.ok || refreshedWc.value!.isEmpty) {
        await cliRunner.opRestore(opId: preOpId);
        return SyscallResult<MainlineMergeResult>.failure(
          refreshedWc.error ??
              const SyscallError(
                code: SyscallErrorCode.eio,
                reason: 'JJ_EMPTY_STATUS',
                message: 'Failed to inspect @ after jj new @.',
                recoverable: true,
              ),
        );
      }
      mainWc = refreshedWc.value!.first;
      wcId = (mainWc['change_id'] as String?)?.trim() ?? '';
      wcEmpty = mainWc['empty'] == true;
      wcParents = mainWc['parents'] is List
          ? (mainWc['parents'] as List)
          : const <Object?>[];
    }

    // 4. Case 1a / 1b: Mainline @ is a single-parent (or 0-parent) empty working copy.
    if (wcEmpty && wcParents.length <= 1) {
      return _integrateIntoEmptyMainlineWorkingCopy(
        cardId: cardId,
        sanitizedTitle: sanitizedTitle,
        preOpId: preOpId,
        wcId: wcId,
        trimmedWc: trimmedWc,
        wcRevset: wcRevset,
        cardCommitId: cardCommitId,
        cardWorkspaceRoot: cardWorkspaceRoot,
      );
    }

    // 5. Case 1c: Mainline @ holds uncommitted human WIP `H`.
    return _integratePreservingMainlineWip(
      cardId: cardId,
      sanitizedTitle: sanitizedTitle,
      preOpId: preOpId,
      wcId: wcId,
      trimmedWc: trimmedWc,
      wcRevset: wcRevset,
      cardWorkspaceRoot: cardWorkspaceRoot,
    );
  }

  Future<SyscallResult<MainlineMergeResult>>
      _integrateIntoEmptyMainlineWorkingCopy({
    required String cardId,
    required String sanitizedTitle,
    required String preOpId,
    required String wcId,
    required String trimmedWc,
    required String wcRevset,
    required String cardCommitId,
    String? cardWorkspaceRoot,
  }) async {
    Future<SyscallResult<MainlineMergeResult>> abortWithRestore(
      SyscallError err,
    ) async {
      await cliRunner.opRestore(opId: preOpId);
      return SyscallResult<MainlineMergeResult>.failure(err);
    }

    final wcIdRev = 'change_id($wcId) ~ root()';
    final newRes = await cliRunner.newRevision(
      parentRevs: <String>[wcIdRev, wcRevset],
    );
    if (!newRes.ok) {
      return abortWithRestore(newRes.error!);
    }

    final abandonRes = await cliRunner.abandon(<String>[wcIdRev]);
    if (!abandonRes.ok) {
      return abortWithRestore(abandonRes.error!);
    }

    final simplifyRes = await cliRunner.simplifyParents(rev: '@');
    if (!simplifyRes.ok) {
      return abortWithRestore(simplifyRes.error!);
    }

    final mergedConflictRes = await cliRunner.readConflictedFiles(rev: '@');
    if (!mergedConflictRes.ok) {
      return abortWithRestore(mergedConflictRes.error!);
    }
    if (mergedConflictRes.value!.hasConflicts) {
      return _rollbackAndIsolateCardBaseConflict(
        preOpId: preOpId,
        trimmedWc: trimmedWc,
        cardWorkspaceRoot: cardWorkspaceRoot,
      );
    }

    final mergedLogRes = await cliRunner.logJson(revset: '@', limit: 1);
    if (!mergedLogRes.ok || mergedLogRes.value!.isEmpty) {
      return abortWithRestore(
        mergedLogRes.error ??
            const SyscallError(
              code: SyscallErrorCode.eio,
              reason: 'JJ_EMPTY_STATUS',
              message: 'Failed to read merged @ commit.',
              recoverable: true,
            ),
      );
    }
    final mergedRow = mergedLogRes.value!.first;
    final mergedParents = mergedRow['parents'] is List
        ? (mergedRow['parents'] as List)
        : const <Object?>[];

    if (mergedParents.length >= 2) {
      // Case 1b: 2+ parent parallel merge commit <M>.
      final descRes = await cliRunner.describe(
        rev: '@',
        message: 'merge card($cardId): $sanitizedTitle',
      );
      if (!descRes.ok) {
        return abortWithRestore(descRes.error!);
      }
      final mLogRes = await cliRunner.logJson(revset: '@', limit: 1);
      if (!mLogRes.ok || mLogRes.value!.isEmpty) {
        return abortWithRestore(
          mLogRes.error ??
              const SyscallError(
                code: SyscallErrorCode.eio,
                reason: 'JJ_EMPTY_STATUS',
                message: 'Failed to read merge commit <M>.',
                recoverable: true,
              ),
        );
      }
      final mRow = mLogRes.value!.first;
      final mergeChangeId = (mRow['change_id'] as String?)?.trim() ?? '';
      final mergeCommitId = (mRow['commit_id'] as String?)?.trim() ?? '';

      // Cut a fresh single-parent empty @ on top of <M> to protect <M> from subsequent edits.
      final newAboveM = await cliRunner.newRevision(
        parentRevs: const <String>['@'],
      );
      if (!newAboveM.ok) {
        return abortWithRestore(newAboveM.error!);
      }

      final opRes = await cliRunner.readCurrentOpId(ignoreWorkingCopy: true);
      return SyscallResult<MainlineMergeResult>.success(
        MainlineMergeResult(
          outcome: MainlineMergeOutcomeKind.integrated,
          integratedCommitId: mergeCommitId,
          mergeChangeId: mergeChangeId,
          latestCardCommitId: cardCommitId,
          opId: opRes.ok ? opRes.value! : '',
        ),
      );
    }

    // Case 1a: Fast-forward (`@` is now a clean single-parent empty commit directly on <W_c>).
    final parentLogRes = await cliRunner.logJson(
      revset: '@- & ~root()',
      limit: 1,
    );
    final ffCommitId = (parentLogRes.ok && parentLogRes.value!.isNotEmpty)
        ? ((parentLogRes.value!.first['commit_id'] as String?)?.trim() ??
            cardCommitId)
        : cardCommitId;
    final opRes = await cliRunner.readCurrentOpId(ignoreWorkingCopy: true);
    return SyscallResult<MainlineMergeResult>.success(
      MainlineMergeResult(
        outcome: MainlineMergeOutcomeKind.integrated,
        integratedCommitId: ffCommitId,
        mergeChangeId: null,
        latestCardCommitId: ffCommitId,
        opId: opRes.ok ? opRes.value! : '',
      ),
    );
  }

  Future<SyscallResult<MainlineMergeResult>> _integratePreservingMainlineWip({
    required String cardId,
    required String sanitizedTitle,
    required String preOpId,
    required String wcId,
    required String trimmedWc,
    required String wcRevset,
    String? cardWorkspaceRoot,
  }) async {
    Future<SyscallResult<MainlineMergeResult>> abortWithRestore(
      SyscallError err,
    ) async {
      await cliRunner.opRestore(opId: preOpId);
      return SyscallResult<MainlineMergeResult>.failure(err);
    }

    final baseRes =
        await workspaceManager.resolveLatestCommittedMainlineBaseLocked(
      ignoreWorkingCopy: true,
    );
    if (!baseRes.ok) {
      return SyscallResult<MainlineMergeResult>.failure(baseRes.error!);
    }
    final mainBase = baseRes.value!;
    final wcIdRev = 'change_id($wcId) ~ root()';

    final bool canFastForward;
    if (mainBase == 'root()') {
      canFastForward = true;
    } else {
      final ffCheckRes = await cliRunner.logLines(
        revset: '(::($wcRevset) ~ root()) & (change_id($mainBase) ~ root())',
        template: r'change_id.short(12) ++ "\n"',
        limit: 1,
      );
      if (!ffCheckRes.ok) {
        return SyscallResult<MainlineMergeResult>.failure(ffCheckRes.error!);
      }
      canFastForward = ffCheckRes.value!.isNotEmpty;
    }

    final String mergedTipRev;
    final String? mergeChangeId;
    if (canFastForward) {
      mergedTipRev = wcRevset;
      mergeChangeId = null;
    } else {
      final mainBaseRev = 'change_id($mainBase) ~ root()';
      final existingChildrenRes = await cliRunner.logLines(
        revset: 'children($mainBaseRev) & children($wcRevset)',
        template: r'change_id.short(12) ++ "\n"',
      );
      final existingChildren = existingChildrenRes.ok
          ? existingChildrenRes.value!.toSet()
          : const <String>{};

      final bgMergeRes = await cliRunner.newRevision(
        parentRevs: <String>[mainBaseRev, wcRevset],
        message: 'merge card($cardId): $sanitizedTitle',
        noEdit: true,
      );
      if (!bgMergeRes.ok) {
        return abortWithRestore(bgMergeRes.error!);
      }

      final mCandidatesRes = await cliRunner.logJson(
        revset: '(children($mainBaseRev) & children($wcRevset)) ~ ($wcIdRev)',
      );
      if (!mCandidatesRes.ok) {
        return abortWithRestore(mCandidatesRes.error!);
      }
      final newMerges = mCandidatesRes.value!
          .where(
            (row) => !existingChildren.contains(
              (row['change_id'] as String?)?.trim() ?? '',
            ),
          )
          .toList(growable: false);
      if (newMerges.isEmpty) {
        return abortWithRestore(
          const SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'JJ_EMPTY_STATUS',
            message: 'Failed to locate background merge commit <M>.',
            recoverable: true,
          ),
        );
      }
      final mRow = newMerges.first;
      final mChangeId = (mRow['change_id'] as String?)?.trim() ?? '';
      if (mRow['conflict'] == true) {
        return _rollbackAndIsolateCardBaseConflict(
          preOpId: preOpId,
          trimmedWc: trimmedWc,
          cardWorkspaceRoot: cardWorkspaceRoot,
        );
      }
      mergeChangeId = mChangeId;
      mergedTipRev = 'change_id($mChangeId) ~ root()';
    }

    // Rebase only single revision H (`-r`) onto <mergedTipRev> to avoid cycle errors
    // if H -> W_c ever existed and to leave any sibling branches untouched.
    final rebaseHRes = await cliRunner.rebaseRevision(
      rev: wcIdRev,
      destinationRevs: <String>[mergedTipRev],
    );
    if (!rebaseHRes.ok) {
      return abortWithRestore(rebaseHRes.error!);
    }

    final tipConflictRes = await cliRunner.readConflictedFiles(
      rev: mergedTipRev,
    );
    if (!tipConflictRes.ok) {
      return abortWithRestore(tipConflictRes.error!);
    }
    if (tipConflictRes.value!.hasConflicts) {
      return _rollbackAndIsolateCardBaseConflict(
        preOpId: preOpId,
        trimmedWc: trimmedWc,
        cardWorkspaceRoot: cardWorkspaceRoot,
      );
    }

    final hConflictRes = await cliRunner.readConflictedFiles(rev: wcIdRev);
    if (!hConflictRes.ok) {
      return abortWithRestore(hConflictRes.error!);
    }
    if (hConflictRes.value!.hasConflicts) {
      final restoreRes = await cliRunner.opRestore(opId: preOpId);
      if (!restoreRes.ok) {
        return SyscallResult<MainlineMergeResult>.failure(restoreRes.error!);
      }
      final opRes = await cliRunner.readCurrentOpId(ignoreWorkingCopy: true);
      return SyscallResult<MainlineMergeResult>.success(
        MainlineMergeResult(
          outcome: MainlineMergeOutcomeKind.mainlineWorkingCopyConflict,
          conflictedFiles: hConflictRes.value!.conflictedFiles,
          latestCardCommitId: tipConflictRes.value!.commitId,
          opId: opRes.ok ? opRes.value! : '',
        ),
      );
    }

    final latestCardLog = await cliRunner.logJson(revset: wcRevset, limit: 1);
    final latestCardCommitId =
        (latestCardLog.ok && latestCardLog.value!.isNotEmpty)
            ? ((latestCardLog.value!.first['commit_id'] as String?)?.trim() ??
                tipConflictRes.value!.commitId)
            : tipConflictRes.value!.commitId;
    final opRes = await cliRunner.readCurrentOpId(ignoreWorkingCopy: true);

    return SyscallResult<MainlineMergeResult>.success(
      MainlineMergeResult(
        outcome: MainlineMergeOutcomeKind.integrated,
        integratedCommitId: tipConflictRes.value!.commitId,
        mergeChangeId: mergeChangeId,
        latestCardCommitId: latestCardCommitId,
        opId: opRes.ok ? opRes.value! : '',
      ),
    );
  }

  Future<SyscallResult<MainlineMergeResult>> _rollbackAndIsolateCardBaseConflict({
    required String preOpId,
    required String trimmedWc,
    String? cardWorkspaceRoot,
  }) async {
    final restoreRes = await cliRunner.opRestore(opId: preOpId);
    if (!restoreRes.ok) {
      return SyscallResult<MainlineMergeResult>.failure(restoreRes.error!);
    }

    final baseRes =
        await workspaceManager.resolveLatestCommittedMainlineBaseLocked(
      ignoreWorkingCopy: true,
    );
    if (!baseRes.ok) {
      return SyscallResult<MainlineMergeResult>.failure(baseRes.error!);
    }
    final mainBase = baseRes.value!;
    final mainBaseDest =
        mainBase == 'root()' ? 'root()' : 'change_id($mainBase) ~ root()';
    final wcRevset = 'change_id($trimmedWc) ~ root()';

    final rebaseCardRes = await cliRunner.rebaseSource(
      sourceRev: wcRevset,
      destinationRevs: <String>[mainBaseDest],
    );
    if (!rebaseCardRes.ok) {
      return SyscallResult<MainlineMergeResult>.failure(rebaseCardRes.error!);
    }

    if (cardWorkspaceRoot != null &&
        cardWorkspaceRoot.trim().isNotEmpty &&
        Directory(cardWorkspaceRoot).existsSync()) {
      final updateRes = await cliRunner.updateStale(
        repositoryPath: cardWorkspaceRoot,
      );
      if (!updateRes.ok) {
        return SyscallResult<MainlineMergeResult>.failure(updateRes.error!);
      }
    }

    final conflictRes = await cliRunner.readConflictedFiles(rev: wcRevset);
    if (!conflictRes.ok) {
      return SyscallResult<MainlineMergeResult>.failure(conflictRes.error!);
    }
    final opRes = await cliRunner.readCurrentOpId(ignoreWorkingCopy: true);

    return SyscallResult<MainlineMergeResult>.success(
      MainlineMergeResult(
        outcome: MainlineMergeOutcomeKind.cardBaseConflict,
        newCardBaseChangeId: mainBase,
        latestCardCommitId: conflictRes.value!.commitId,
        conflictedFiles: conflictRes.value!.conflictedFiles,
        opId: opRes.ok ? opRes.value! : '',
      ),
    );
  }

  /// Rebases an unstarted, clean, empty root card workspace onto the latest committed
  /// mainline base, excluding uncommitted human WIP `H` ([D-1807]).
  Future<SyscallResult<RebaseUnstartedCardResult>>
      rebaseUnstartedCardToLatestMainlineLocked({
    required String workingChangeId,
    required String currentBaseChangeId,
    required String cardWorkspaceRoot,
  }) async {
    final idErr = JjCliRunner.validateChangeId(
      workingChangeId,
      fieldName: 'workingChangeId',
    );
    if (idErr != null) {
      return SyscallResult<RebaseUnstartedCardResult>.failure(idErr);
    }
    if (cardWorkspaceRoot.trim().isEmpty ||
        !Directory(cardWorkspaceRoot).existsSync()) {
      return SyscallResult<RebaseUnstartedCardResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'WORKSPACE_NOT_FOUND',
          message:
              'Card workspace root "$cardWorkspaceRoot" does not exist on disk.',
          recoverable: true,
        ),
      );
    }

    final trimmedWc = workingChangeId.trim();
    final wcRevset = 'change_id($trimmedWc) ~ root()';

    // Snapshot card workspace before checking emptiness.
    final snapRes = await cliRunner.readCurrentOpId(
      ignoreWorkingCopy: false,
      autoUpdateStale: true,
      repositoryPath: cardWorkspaceRoot,
    );
    if (!snapRes.ok) {
      return SyscallResult<RebaseUnstartedCardResult>.failure(snapRes.error!);
    }

    final wcLogRes = await cliRunner.logJson(revset: wcRevset, limit: 1);
    if (!wcLogRes.ok) {
      return SyscallResult<RebaseUnstartedCardResult>.failure(wcLogRes.error!);
    }
    if (wcLogRes.value!.isEmpty) {
      return SyscallResult<RebaseUnstartedCardResult>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'WORKING_CHANGE_NOT_FOUND',
          message: 'Card working change "$trimmedWc" was not found.',
          recoverable: false,
        ),
      );
    }
    final wcRow = wcLogRes.value!.first;
    final currentCommitId = (wcRow['commit_id'] as String?)?.trim() ?? '';
    final isEmpty = wcRow['empty'] == true;
    final hasConflict = wcRow['conflict'] == true;
    final trimmedBase = currentBaseChangeId.trim();

    if (!isEmpty || hasConflict) {
      return SyscallResult<RebaseUnstartedCardResult>.success(
        RebaseUnstartedCardResult(
          rebased: false,
          baseChangeId: trimmedBase,
          commitId: currentCommitId,
          opId: snapRes.value!,
          skipReason: hasConflict ? 'CARD_HAS_CONFLICT' : 'CARD_NOT_EMPTY',
        ),
      );
    }

    final diffSumRes = await cliRunner.diffSummary(rev: wcRevset);
    if (!diffSumRes.ok) {
      return SyscallResult<RebaseUnstartedCardResult>.failure(
        diffSumRes.error!,
      );
    }
    if (diffSumRes.value!.trim().isNotEmpty) {
      return SyscallResult<RebaseUnstartedCardResult>.success(
        RebaseUnstartedCardResult(
          rebased: false,
          baseChangeId: trimmedBase,
          commitId: currentCommitId,
          opId: snapRes.value!,
          skipReason: 'CARD_NOT_EMPTY',
        ),
      );
    }

    final latestBaseRes =
        await workspaceManager.resolveLatestCommittedMainlineBaseLocked(
      ignoreWorkingCopy: false,
    );
    if (!latestBaseRes.ok) {
      return SyscallResult<RebaseUnstartedCardResult>.failure(
        latestBaseRes.error!,
      );
    }
    final latestBase = latestBaseRes.value!;
    if (latestBase == 'root()' || latestBase == trimmedBase) {
      return SyscallResult<RebaseUnstartedCardResult>.success(
        RebaseUnstartedCardResult(
          rebased: false,
          baseChangeId: trimmedBase,
          commitId: currentCommitId,
          opId: snapRes.value!,
          skipReason:
              latestBase == 'root()' ? 'MAINLINE_AT_ROOT' : 'ALREADY_ON_LATEST',
        ),
      );
    }

    final fromRev = (trimmedBase.isEmpty || trimmedBase == 'root()')
        ? 'root()'
        : 'change_id($trimmedBase) ~ root()';
    final toRev = 'change_id($latestBase) ~ root()';
    final baseDiffRes = await cliRunner.diffSummary(
      fromRev: fromRev,
      toRev: toRev,
    );
    var pubspecChanged = false;
    if (baseDiffRes.ok) {
      pubspecChanged = _containsPubspecChange(baseDiffRes.value!);
    }

    final rebaseRes = await cliRunner.rebaseSource(
      sourceRev: wcRevset,
      destinationRevs: <String>[toRev],
    );
    if (!rebaseRes.ok) {
      return SyscallResult<RebaseUnstartedCardResult>.failure(
        rebaseRes.error!,
      );
    }

    final updateRes = await cliRunner.updateStale(
      repositoryPath: cardWorkspaceRoot,
    );
    if (!updateRes.ok) {
      return SyscallResult<RebaseUnstartedCardResult>.failure(
        updateRes.error!,
      );
    }

    final updatedLogRes = await cliRunner.logJson(revset: wcRevset, limit: 1);
    final updatedCommitId =
        (updatedLogRes.ok && updatedLogRes.value!.isNotEmpty)
            ? ((updatedLogRes.value!.first['commit_id'] as String?)?.trim() ??
                currentCommitId)
            : currentCommitId;
    final opRes = await cliRunner.readCurrentOpId(ignoreWorkingCopy: true);

    return SyscallResult<RebaseUnstartedCardResult>.success(
      RebaseUnstartedCardResult(
        rebased: true,
        baseChangeId: latestBase,
        commitId: updatedCommitId,
        opId: opRes.ok ? opRes.value! : snapRes.value!,
        pubspecChanged: pubspecChanged,
      ),
    );
  }

  /// Validates that [planChangeIds] form a contiguous, non-contaminated, non-branched
  /// mainline range ready for plan-level squash, returning preview diff ([D-1808]).
  Future<SyscallResult<PlanSquashPreflight>> preflightPlanSquashLocked({
    required List<String> planChangeIds,
  }) async {
    final normalizedIds = <String>[];
    final seen = <String>{};
    for (final rawId in planChangeIds) {
      final err = JjCliRunner.validateChangeId(
        rawId,
        fieldName: 'planChangeIds',
      );
      if (err != null) {
        return SyscallResult<PlanSquashPreflight>.failure(err);
      }
      final trimmed = rawId.trim();
      if (seen.add(trimmed)) {
        normalizedIds.add(trimmed);
      }
    }
    if (normalizedIds.isEmpty) {
      return const SyscallResult<PlanSquashPreflight>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'PLAN_SQUASH_UNSAFE_RANGE',
          message: 'No plan change IDs were provided for squash preflight.',
          recoverable: true,
        ),
      );
    }

    final snapRes = await cliRunner.readCurrentOpId(
      ignoreWorkingCopy: false,
      autoUpdateStale: true,
    );
    if (!snapRes.ok) {
      return SyscallResult<PlanSquashPreflight>.failure(snapRes.error!);
    }
    final precheckOpId = snapRes.value!;

    final wcRes = await cliRunner.logJson(revset: '@', limit: 1);
    if (!wcRes.ok || wcRes.value!.isEmpty) {
      return SyscallResult<PlanSquashPreflight>.failure(
        wcRes.error ??
            const SyscallError(
              code: SyscallErrorCode.eio,
              reason: 'JJ_EMPTY_STATUS',
              message: 'Failed to read mainline @ during squash preflight.',
              recoverable: true,
            ),
      );
    }
    final wcRow = wcRes.value!.first;
    if (wcRow['conflict'] == true) {
      return const SyscallResult<PlanSquashPreflight>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'PLAN_SQUASH_UNSAFE_RANGE',
          message:
              'Cannot squash plan while mainline @ has unresolved conflicts.',
          recoverable: true,
        ),
      );
    }

    final rawUnionExpr = normalizedIds
        .map((id) => '(change_id($id) ~ root())')
        .join(' | ');

    // Reject divergent plan commits upfront.
    final divRes = await cliRunner.logJson(
      revset: 'divergent() & ($rawUnionExpr)',
    );
    if (!divRes.ok) {
      return SyscallResult<PlanSquashPreflight>.failure(divRes.error!);
    }
    if (divRes.value!.isNotEmpty) {
      return SyscallResult<PlanSquashPreflight>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'PLAN_SQUASH_UNSAFE_RANGE',
          message:
              'Plan commits include divergent changes and cannot be safely squashed.',
          recoverable: true,
          details: <String, dynamic>{
            'divergentCommits': _summarizeCommits(divRes.value!),
          },
        ),
      );
    }

    final knownExpr = '(::@- ~ root()) & ($rawUnionExpr)';
    final knownLogRes = await cliRunner.logJson(revset: knownExpr);
    if (!knownLogRes.ok) {
      return SyscallResult<PlanSquashPreflight>.failure(knownLogRes.error!);
    }
    if (knownLogRes.value!.isEmpty) {
      return const SyscallResult<PlanSquashPreflight>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'PLAN_SQUASH_UNSAFE_RANGE',
          message:
              'None of the plan change IDs exist in committed mainline history (::@-).',
          recoverable: true,
        ),
      );
    }

    // <planTip> must be a single head.
    final tipRes = await cliRunner.logJson(revset: 'heads($knownExpr)');
    if (!tipRes.ok) {
      return SyscallResult<PlanSquashPreflight>.failure(tipRes.error!);
    }
    if (tipRes.value!.length != 1) {
      return SyscallResult<PlanSquashPreflight>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'PLAN_SQUASH_UNSAFE_RANGE',
          message:
              'Expected exactly 1 head for plan commits, found ${tipRes.value!.length}.',
          recoverable: true,
          details: <String, dynamic>{
            'heads': _summarizeCommits(tipRes.value!),
          },
        ),
      );
    }
    final planTipRow = tipRes.value!.first;
    final planTipChangeId = (planTipRow['change_id'] as String?)?.trim() ?? '';
    final planTipCommitId = (planTipRow['commit_id'] as String?)?.trim() ?? '';

    // <C_base> = roots(parents(knownUnion) ~ knownUnion) must be a single commit.
    final baseRes = await cliRunner.logJson(
      revset: 'roots(parents($knownExpr) ~ ($knownExpr))',
    );
    if (!baseRes.ok) {
      return SyscallResult<PlanSquashPreflight>.failure(baseRes.error!);
    }
    if (baseRes.value!.length != 1) {
      return SyscallResult<PlanSquashPreflight>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'PLAN_SQUASH_UNSAFE_RANGE',
          message:
              'Expected exactly 1 base commit for plan range, found ${baseRes.value!.length}.',
          recoverable: true,
          details: <String, dynamic>{
            'baseCommits': _summarizeCommits(baseRes.value!),
          },
        ),
      );
    }
    final cBaseRow = baseRes.value!.first;
    final cBaseCommitId = (cBaseRow['commit_id'] as String?)?.trim() ?? '';
    final cBaseRev = cBaseCommitId == _rootCommitId
        ? 'root()'
        : 'commit_id($cBaseCommitId)';
    final planTipRev = 'change_id($planTipChangeId) ~ root()';
    final rangeExpr = '(($cBaseRev::$planTipRev) ~ $cBaseRev)';

    // Guard 1: Unrelated mainline commits mixed into the range.
    final guard1Res = await cliRunner.logJson(
      revset: '($rangeExpr) ~ ($knownExpr)',
    );
    if (!guard1Res.ok) {
      return SyscallResult<PlanSquashPreflight>.failure(guard1Res.error!);
    }
    if (guard1Res.value!.isNotEmpty) {
      return SyscallResult<PlanSquashPreflight>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'PLAN_SQUASH_UNSAFE_RANGE',
          message:
              'Detected ${guard1Res.value!.length} unrelated commit(s) inside plan range; refusing squash.',
          recoverable: true,
          details: <String, dynamic>{
            'unrelatedCommits': _summarizeCommits(guard1Res.value!),
          },
        ),
      );
    }

    // Guard 2: External branches off intermediate commits or non-@ children on tip.
    final guard2MidRes = await cliRunner.logJson(
      revset:
          'children(($rangeExpr) ~ ($planTipRev)) ~ (($rangeExpr) | @)',
    );
    if (!guard2MidRes.ok) {
      return SyscallResult<PlanSquashPreflight>.failure(guard2MidRes.error!);
    }
    final guard2TipRes = await cliRunner.logJson(
      revset: 'children($planTipRev) ~ @',
    );
    if (!guard2TipRes.ok) {
      return SyscallResult<PlanSquashPreflight>.failure(guard2TipRes.error!);
    }
    final externalChildren = <Map<String, dynamic>>[
      ...guard2MidRes.value!,
      ...guard2TipRes.value!,
    ];
    if (externalChildren.isNotEmpty) {
      return SyscallResult<PlanSquashPreflight>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'PLAN_SQUASH_UNSAFE_RANGE',
          message:
              'Detected ${externalChildren.length} external child commit(s) branching from plan range; refusing squash.',
          recoverable: true,
          details: <String, dynamic>{
            'externalChildCommits': _summarizeCommits(externalChildren),
          },
        ),
      );
    }

    // Verify range commits are non-empty and conflict-free.
    final rangeCommitsRes = await cliRunner.logJson(revset: rangeExpr);
    if (!rangeCommitsRes.ok) {
      return SyscallResult<PlanSquashPreflight>.failure(rangeCommitsRes.error!);
    }
    final rangeCommits = rangeCommitsRes.value!;
    if (rangeCommits.isEmpty) {
      return const SyscallResult<PlanSquashPreflight>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'PLAN_SQUASH_UNSAFE_RANGE',
          message: 'Plan squash range resolved to 0 commits.',
          recoverable: true,
        ),
      );
    }
    final conflictedInRange =
        rangeCommits.where((c) => c['conflict'] == true).toList();
    if (conflictedInRange.isNotEmpty) {
      return SyscallResult<PlanSquashPreflight>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'PLAN_SQUASH_UNSAFE_RANGE',
          message:
              'Plan squash range contains ${conflictedInRange.length} conflicted commit(s).',
          recoverable: true,
          details: <String, dynamic>{
            'conflictedCommits': _summarizeCommits(conflictedInRange),
          },
        ),
      );
    }

    final sumRes = await cliRunner.diffSummary(
      fromRev: cBaseRev,
      toRev: planTipRev,
    );
    if (!sumRes.ok) {
      return SyscallResult<PlanSquashPreflight>.failure(sumRes.error!);
    }
    final gitDiffRes = await cliRunner.diffGit(
      fromRev: cBaseRev,
      toRev: planTipRev,
    );
    if (!gitDiffRes.ok) {
      return SyscallResult<PlanSquashPreflight>.failure(gitDiffRes.error!);
    }

    final diffSummary = sumRes.value!.trim();
    final diffGit = gitDiffRes.value!;
    final shortBase = cBaseCommitId.length >= 12
        ? cBaseCommitId.substring(0, 12)
        : cBaseCommitId;
    final previewBuf = StringBuffer()
      ..writeln(
        'Plan squash preview: ${rangeCommits.length} commits ($shortBase..$planTipChangeId)',
      );
    if (diffSummary.isNotEmpty) {
      previewBuf
        ..writeln('--- Summary ---')
        ..writeln(diffSummary);
    }
    if (diffGit.trim().isNotEmpty) {
      const maxDiffChars = 24000;
      final clipped = diffGit.length > maxDiffChars
          ? '${diffGit.substring(0, maxDiffChars)}\n... (diff truncated)'
          : diffGit;
      previewBuf
        ..writeln('--- Diff ---')
        ..write(clipped);
    }

    return SyscallResult<PlanSquashPreflight>.success(
      PlanSquashPreflight(
        precheckOpId: precheckOpId,
        cBaseCommitId: cBaseCommitId,
        shortBaseCommitId: shortBase,
        planTipChangeId: planTipChangeId,
        planTipCommitId: planTipCommitId,
        commitCount: rangeCommits.length,
        targetCommitIds: List<String>.unmodifiable(
          rangeCommits
              .map((c) => (c['commit_id'] as String?)?.trim() ?? '')
              .where((id) => id.isNotEmpty),
        ),
        targetChangeIds: List<String>.unmodifiable(
          rangeCommits
              .map((c) => (c['change_id'] as String?)?.trim() ?? '')
              .where((id) => id.isNotEmpty),
        ),
        diffSummary: diffSummary,
        diffPreview: previewBuf.toString().trimRight(),
      ),
    );
  }

  /// Re-validates preflight state against stale drift and executes non-interactive
  /// 1-commit plan squash, preserving mainline `@` and folding `90_status.md` metadata ([D-1808]).
  Future<SyscallResult<PlanSquashResult>> executePlanSquashLocked({
    required List<String> planChangeIds,
    required String expectedBaseCommitId,
    required String expectedPlanTipChangeId,
    required String commitMessage,
    String? relStatusMdPath,
    String Function(String currentContent, String squashedChangeId)?
        statusMdUpdater,
  }) async {
    final preflightRes = await preflightPlanSquashLocked(
      planChangeIds: planChangeIds,
    );
    if (!preflightRes.ok) {
      return SyscallResult<PlanSquashResult>.failure(preflightRes.error!);
    }
    final preflight = preflightRes.value!;
    if (preflight.cBaseCommitId != expectedBaseCommitId ||
        preflight.planTipChangeId != expectedPlanTipChangeId) {
      return SyscallResult<PlanSquashResult>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'PLAN_SQUASH_STALE_STATE',
          message:
              'Repository state changed while awaiting approval (expected $expectedBaseCommitId..$expectedPlanTipChangeId, actual ${preflight.cBaseCommitId}..${preflight.planTipChangeId}).',
          recoverable: true,
        ),
      );
    }

    final normalizedStatusRel =
        relStatusMdPath?.trim().replaceAll('\\', '/');
    if (normalizedStatusRel != null && normalizedStatusRel.isNotEmpty) {
      final statusDirtyRes = await cliRunner.diffSummary(
        rev: '@',
        paths: <String>[normalizedStatusRel],
        ignoreWorkingCopy: true,
      );
      if (!statusDirtyRes.ok) {
        return SyscallResult<PlanSquashResult>.failure(statusDirtyRes.error!);
      }
      if (statusDirtyRes.value!.trim().isNotEmpty) {
        return SyscallResult<PlanSquashResult>.failure(
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'MAINLINE_WORKING_COPY_CONFLICT',
            message:
                'Cannot update "$normalizedStatusRel" during plan squash because mainline @ has uncommitted changes to that file.',
            recoverable: true,
          ),
        );
      }
    }

    final preSquashOpId = preflight.precheckOpId;
    final wcLogRes = await cliRunner.logJson(revset: '@', limit: 1);
    if (!wcLogRes.ok || wcLogRes.value!.isEmpty) {
      return SyscallResult<PlanSquashResult>.failure(
        wcLogRes.error ??
            const SyscallError(
              code: SyscallErrorCode.eio,
              reason: 'JJ_EMPTY_STATUS',
              message: 'Failed to inspect mainline @ before squash.',
              recoverable: true,
            ),
      );
    }
    final wcChangeId =
        (wcLogRes.value!.first['change_id'] as String?)?.trim() ?? '';

    Future<SyscallResult<PlanSquashResult>> rollbackAndFail(
      SyscallError err,
    ) async {
      await cliRunner.opRestore(opId: preSquashOpId);
      return SyscallResult<PlanSquashResult>.failure(err);
    }

    final cBaseRev = preflight.cBaseCommitId == _rootCommitId
        ? 'root()'
        : 'commit_id(${preflight.cBaseCommitId})';
    final planTipRev = 'change_id(${preflight.planTipChangeId}) ~ root()';
    final rangeExpr = '(($cBaseRev::$planTipRev) ~ $cBaseRev)';

    final preChildrenRes = await cliRunner.logLines(
      revset: 'children($cBaseRev)',
      template: r'change_id.short(12) ++ "\n"',
    );
    final preChildIds =
        preChildrenRes.ok ? preChildrenRes.value!.toSet() : const <String>{};

    // 1. Create empty target commit <C_target> directly on <C_base> without moving @.
    final newTargetRes = await cliRunner.newRevision(
      parentRevs: <String>[cBaseRev],
      message: commitMessage,
      noEdit: true,
    );
    if (!newTargetRes.ok) {
      return rollbackAndFail(newTargetRes.error!);
    }

    final postChildrenRes = await cliRunner.logJson(
      revset: 'children($cBaseRev) ~ (($rangeExpr) | (change_id($wcChangeId) ~ root()))',
    );
    if (!postChildrenRes.ok) {
      return rollbackAndFail(postChildrenRes.error!);
    }
    final newTargets = postChildrenRes.value!
        .where(
          (row) =>
              !preChildIds.contains((row['change_id'] as String?)?.trim() ?? ''),
        )
        .toList(growable: false);
    if (newTargets.length != 1) {
      return rollbackAndFail(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'JJ_EMPTY_STATUS',
          message:
              'Expected 1 newly created target commit under $cBaseRev, found ${newTargets.length}.',
          recoverable: true,
        ),
      );
    }
    final squashedChangeId =
        (newTargets.first['change_id'] as String?)?.trim() ?? '';
    final targetRev = 'change_id($squashedChangeId) ~ root()';

    // 2. Squash the entire range (including multi-parent merges) into <C_target>.
    final squashRes = await cliRunner.squashRangeInto(
      fromRevset: rangeExpr,
      intoRev: targetRev,
      useDestinationMessage: true,
    );
    if (!squashRes.ok) {
      return rollbackAndFail(squashRes.error!);
    }

    // 3. Rebase @ onto <C_target> to prevent @ from dropping back to <C_base>.
    final rebaseWcRes = await cliRunner.rebaseSource(
      sourceRev: 'change_id($wcChangeId) ~ root()',
      destinationRevs: <String>[targetRev],
    );
    if (!rebaseWcRes.ok) {
      return rollbackAndFail(rebaseWcRes.error!);
    }

    // 4. Fold immutable squashedChangeId into 90_status.md (path-scoped) if present.
    var statusMdUpdated = false;
    if (normalizedStatusRel != null &&
        normalizedStatusRel.isNotEmpty &&
        statusMdUpdater != null) {
      final statusFile = File(p.join(workspaceHostRoot, normalizedStatusRel));
      if (statusFile.existsSync()) {
        final currentContent = await statusFile.readAsString();
        final nextContent = statusMdUpdater(currentContent, squashedChangeId);
        if (nextContent != currentContent) {
          await statusFile.writeAsString(nextContent);
          final snapStatusRes = await cliRunner.readCurrentOpId(
            ignoreWorkingCopy: false,
            autoUpdateStale: true,
          );
          if (!snapStatusRes.ok) {
            return rollbackAndFail(snapStatusRes.error!);
          }
          final foldStatusRes = await cliRunner.squashRangeInto(
            fromRevset: '@',
            intoRev: targetRev,
            paths: <String>[normalizedStatusRel],
            useDestinationMessage: true,
          );
          if (!foldStatusRes.ok) {
            return rollbackAndFail(foldStatusRes.error!);
          }
          statusMdUpdated = true;
        }
      }
    }

    // 5. Verify <C_target> is single-parent & conflict-free and @ is conflict-free.
    final targetCheck = await cliRunner.logJson(revset: targetRev, limit: 1);
    if (!targetCheck.ok || targetCheck.value!.isEmpty) {
      return rollbackAndFail(
        targetCheck.error ??
            const SyscallError(
              code: SyscallErrorCode.eio,
              reason: 'JJ_EMPTY_STATUS',
              message: 'Failed to inspect <C_target> after plan squash.',
              recoverable: true,
            ),
      );
    }
    final targetRow = targetCheck.value!.first;
    final targetParents = targetRow['parents'] is List
        ? (targetRow['parents'] as List)
        : const <Object?>[];
    final targetConflict = targetRow['conflict'] == true;
    final squashedCommitId = (targetRow['commit_id'] as String?)?.trim() ?? '';

    final wcAfterCheck = await cliRunner.logJson(revset: '@', limit: 1);
    final wcAfterConflict = wcAfterCheck.ok &&
        wcAfterCheck.value!.isNotEmpty &&
        wcAfterCheck.value!.first['conflict'] == true;

    if (targetConflict || wcAfterConflict || targetParents.length != 1) {
      return rollbackAndFail(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'PLAN_SQUASH_CONFLICT',
          message:
              'Plan squash produced invalid target state (parents=${targetParents.length}, targetConflict=$targetConflict, wcConflict=$wcAfterConflict); rolled back.',
          recoverable: true,
        ),
      );
    }

    final finalOpRes = await cliRunner.readCurrentOpId(ignoreWorkingCopy: true);
    return SyscallResult<PlanSquashResult>.success(
      PlanSquashResult(
        squashedChangeId: squashedChangeId,
        squashedCommitId: squashedCommitId,
        opId: finalOpRes.ok ? finalOpRes.value! : preSquashOpId,
        cBaseCommitId: preflight.cBaseCommitId,
        previousPlanTipChangeId: preflight.planTipChangeId,
        statusMdUpdated: statusMdUpdated,
      ),
    );
  }

  static String _sanitizeCommitTitle(String cardId, String rawTitle) {
    final cleaned = rawTitle
        .replaceAll(RegExp(r'[\r\n\t]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return cleaned.isEmpty ? cardId : cleaned;
  }

  static bool _containsPubspecChange(String summaryOutput) {
    for (final entry in JjCliRunner.parseDiffSummary(summaryOutput)) {
      final rawPath = entry['path'] ?? '';
      final renamed = JjCliRunner.parseSummaryRename(rawPath);
      for (final candidate in <String>[renamed.oldPath, renamed.newPath]) {
        final norm = candidate.replaceAll('\\', '/').trim();
        if (norm == 'pubspec.yaml' ||
            norm == 'pubspec.lock' ||
            norm.endsWith('/pubspec.yaml') ||
            norm.endsWith('/pubspec.lock')) {
          return true;
        }
      }
    }
    return false;
  }

  static List<Map<String, dynamic>> _summarizeCommits(
    List<Map<String, dynamic>> rows,
  ) {
    return rows
        .map(
          (row) => <String, dynamic>{
            'changeId': (row['change_id'] as String?)?.trim() ?? '',
            'commitId': (row['commit_id'] as String?)?.trim() ?? '',
            'description': (row['description'] as String?)?.trim() ?? '',
          },
        )
        .toList(growable: false);
  }
}
