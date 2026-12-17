import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import 'jj_cli_runner.dart';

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

/// Lock-free Jujutsu plan-level squash preflight (Guards 1 & 2) and atomic
/// execution operations ([D-1808], [D-1910]).
///
/// All `*Locked` methods MUST be invoked while the caller holds Level 2 (`JjDriver._mutex`).
class JjPlanSquashOps {
  const JjPlanSquashOps({
    required this.cliRunner,
    required this.workspaceHostRoot,
  });

  final JjCliRunner cliRunner;
  final String workspaceHostRoot;

  static const String _rootCommitId =
      '0000000000000000000000000000000000000000';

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

    final cBaseRev = preflight.cBaseCommitId == _rootCommitId
        ? 'root()'
        : 'commit_id(${preflight.cBaseCommitId})';
    final planTipRev = 'change_id(${preflight.planTipChangeId}) ~ root()';
    final rangeExpr = '(($cBaseRev::$planTipRev) ~ $cBaseRev)';

    return cliRunner.withOpRestoreRollback<PlanSquashResult>(
      preOpId: preSquashOpId,
      action: () async {
        // 1. Create empty target commit <C_target> directly on <C_base> without moving @.
        final targetIdRes = await cliRunner.runAndDiscoverNewChildChangeId(
          parentRevset: cBaseRev,
          excludeChangeIds: <String>{wcChangeId},
          commandArgs: <String>[
            'new',
            '--no-edit',
            '-m',
            commitMessage,
            cBaseRev,
          ],
          notFoundReason: 'JJ_EMPTY_STATUS',
        );
        if (!targetIdRes.ok) {
          return SyscallResult<PlanSquashResult>.failure(targetIdRes.error!);
        }
        final squashedChangeId = targetIdRes.value!;
        final targetRev = 'change_id($squashedChangeId) ~ root()';

        // 2. Squash the entire range (including multi-parent merges) into <C_target>.
        final squashRes = await cliRunner.squashRangeInto(
          fromRevset: rangeExpr,
          intoRev: targetRev,
          useDestinationMessage: true,
        );
        if (!squashRes.ok) {
          return SyscallResult<PlanSquashResult>.failure(squashRes.error!);
        }

        // 3. Rebase @ onto <C_target> to prevent @ from dropping back to <C_base>.
        final rebaseWcRes = await cliRunner.rebaseSource(
          sourceRev: 'change_id($wcChangeId) ~ root()',
          destinationRevs: <String>[targetRev],
        );
        if (!rebaseWcRes.ok) {
          return SyscallResult<PlanSquashResult>.failure(rebaseWcRes.error!);
        }

        // 4. Fold immutable squashedChangeId into 90_status.md (path-scoped) if present.
        var statusMdUpdated = false;
        if (normalizedStatusRel != null &&
            normalizedStatusRel.isNotEmpty &&
            statusMdUpdater != null) {
          final statusFile =
              File(p.join(workspaceHostRoot, normalizedStatusRel));
          if (statusFile.existsSync()) {
            final currentContent = await statusFile.readAsString();
            final nextContent = statusMdUpdater(
              currentContent,
              squashedChangeId,
            );
            if (nextContent != currentContent) {
              await statusFile.writeAsString(nextContent);
              final snapStatusRes = await cliRunner.readCurrentOpId(
                ignoreWorkingCopy: false,
                autoUpdateStale: true,
              );
              if (!snapStatusRes.ok) {
                return SyscallResult<PlanSquashResult>.failure(
                  snapStatusRes.error!,
                );
              }
              final foldStatusRes = await cliRunner.squashRangeInto(
                fromRevset: '@',
                intoRev: targetRev,
                paths: <String>[normalizedStatusRel],
                useDestinationMessage: true,
              );
              if (!foldStatusRes.ok) {
                return SyscallResult<PlanSquashResult>.failure(
                  foldStatusRes.error!,
                );
              }
              statusMdUpdated = true;
            }
          }
        }

        // 5. Verify <C_target> is single-parent & conflict-free and @ is conflict-free.
        final targetCheck = await cliRunner.logJson(
          revset: targetRev,
          limit: 1,
        );
        if (!targetCheck.ok || targetCheck.value!.isEmpty) {
          return SyscallResult<PlanSquashResult>.failure(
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
        final squashedCommitId =
            (targetRow['commit_id'] as String?)?.trim() ?? '';

        final wcAfterCheck = await cliRunner.logJson(revset: '@', limit: 1);
        final wcAfterConflict = wcAfterCheck.ok &&
            wcAfterCheck.value!.isNotEmpty &&
            wcAfterCheck.value!.first['conflict'] == true;

        if (targetConflict || wcAfterConflict || targetParents.length != 1) {
          return SyscallResult<PlanSquashResult>.failure(
            SyscallError(
              code: SyscallErrorCode.econflict,
              reason: 'PLAN_SQUASH_CONFLICT',
              message:
                  'Plan squash produced invalid target state (parents=${targetParents.length}, targetConflict=$targetConflict, wcConflict=$wcAfterConflict); rolled back.',
              recoverable: true,
            ),
          );
        }

        final finalOpRes = await cliRunner.readCurrentOpId(
          ignoreWorkingCopy: true,
        );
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
      },
    );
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
