import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';

import 'board_dag_inspector.dart';
import 'persona_directory_router.dart';

/// 台帳 CRUD・一括作成・Syscall・BoardCoordinator・RPC ハンドラで共有する単一カード検証器 ([D-1914])。
final class CardMutationValidator {
  const CardMutationValidator._();

  /// Sentinel distinguishing omitted optional nullable parameters from explicit `null` clearing.
  static const Object unset = Object();

  /// Trims [raw] and returns `null` when empty or `null`.
  static String? normalizeOptional(String? raw) {
    if (raw == null) {
      return null;
    }
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  /// Standard `CARD_NOT_FOUND` error.
  static SyscallError cardNotFound(String cardId) => SyscallError(
        code: SyscallErrorCode.enoent,
        reason: 'CARD_NOT_FOUND',
        message: 'Board card "$cardId" was not found.',
        recoverable: true,
      );

  /// Standard `TASK_NOT_FOUND` error.
  static SyscallError taskNotFound(String taskId) => SyscallError(
        code: SyscallErrorCode.enoent,
        reason: 'TASK_NOT_FOUND',
        message: 'Task "$taskId" was not found.',
        recoverable: true,
      );

  /// Element-wise equality for two string lists.
  static bool stringListsEqual(List<String> a, List<String> b) {
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }

  /// Bot Home 内のペルソナ実在性を検証し、正規化済みディレクトリ名を返す（不在時は `ENOENT: PERSONA_NOT_FOUND`）。
  static SyscallResult<String?> validateOptionalPersona({
    required String? rawPersonaId,
    required String? agentHomeDir,
    required bool isBotMode,
    String roleLabel = 'Persona',
  }) {
    final clean = normalizeOptional(rawPersonaId);
    if (clean == null) {
      return const SyscallResult<String?>.success(null);
    }
    if (!isBotMode) {
      return SyscallResult<String?>.success(clean);
    }
    final home = normalizeOptional(agentHomeDir);
    if (home == null) {
      return SyscallResult<String?>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'PERSONA_NOT_FOUND',
          message:
              '$roleLabel "$clean" cannot be validated because Bot Home is not configured.',
          recoverable: true,
        ),
      );
    }
    final resolved = resolveExistingPersonaIdInBotHome(home, clean);
    if (resolved == null) {
      return SyscallResult<String?>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'PERSONA_NOT_FOUND',
          message: '$roleLabel "$clean" does not exist in Bot Home "$home".',
          recoverable: true,
        ),
      );
    }
    return SyscallResult<String?>.success(resolved);
  }

  /// 職務分掌（SoD: `assignee != reviewer`、および既存 `implementedByPersonaIds` 履歴との非重複）を検証する。
  static SyscallError? validateSegregationOfDuties({
    required String cardId,
    required String? assigneePersonaId,
    required String? reviewerPersonaId,
    Iterable<String> implementedByPersonaIds = const <String>[],
  }) {
    final cleanAssignee = normalizeOptional(assigneePersonaId);
    final cleanReviewer = normalizeOptional(reviewerPersonaId);
    if (cleanAssignee != null &&
        cleanReviewer != null &&
        cleanAssignee.toLowerCase() == cleanReviewer.toLowerCase()) {
      return const SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'REVIEWER_SAME_AS_ASSIGNEE',
        message:
            'reviewerPersonaId must differ from assigneePersonaId to satisfy Segregation of Duties.',
        recoverable: true,
      );
    }
    if (cleanReviewer != null) {
      final reviewerLower = cleanReviewer.toLowerCase();
      for (final impl in implementedByPersonaIds) {
        if (impl.trim().toLowerCase() == reviewerLower) {
          return SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'REVIEWER_ALREADY_IMPLEMENTER',
            message:
                'Persona "$cleanReviewer" already implemented card "$cardId" and cannot be assigned as reviewer.',
            recoverable: true,
          );
        }
      }
    }
    return null;
  }

  /// `assignedModel` と `assignedReasoningEffort` を `ModelIdentifier.parse`・[modelPolicy]・
  /// `ReasoningEffort.parseOptional` で一括検証する。
  static SyscallResult<({Object? canonicalModel, Object? canonicalEffort})>
      validateModelAndEffortPatch({
    required Object? rawModelOrUnset,
    required Object? rawEffortOrUnset,
    ModelPolicy? modelPolicy,
    String reasoningEffortFieldName = 'assignedReasoningEffort',
    Object? unsetSentinel,
  }) {
    final sentinel = unsetSentinel ?? unset;

    Object? canonicalModel = sentinel;
    if (!identical(rawModelOrUnset, sentinel)) {
      if (rawModelOrUnset == null) {
        canonicalModel = null;
      } else if (rawModelOrUnset is! String) {
        return const SyscallResult<
            ({Object? canonicalModel, Object? canonicalEffort})>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_MODEL_ID',
            message: 'assignedModel must be a string or null.',
            recoverable: true,
          ),
        );
      } else {
        final clean = normalizeOptional(rawModelOrUnset);
        if (clean == null) {
          canonicalModel = null;
        } else {
          final parsed = ModelIdentifier.parse(clean);
          if (!parsed.ok) {
            return SyscallResult<
                ({Object? canonicalModel, Object? canonicalEffort})>.failure(
              parsed.error!,
            );
          }
          if (modelPolicy != null) {
            final policyErr = modelPolicy.validateModel(parsed.value!);
            if (policyErr != null) {
              return SyscallResult<
                  ({Object? canonicalModel, Object? canonicalEffort})>.failure(
                policyErr,
              );
            }
          }
          canonicalModel = parsed.value!.canonicalId;
        }
      }
    }

    Object? canonicalEffort = sentinel;
    if (!identical(rawEffortOrUnset, sentinel)) {
      if (rawEffortOrUnset == null) {
        canonicalEffort = null;
      } else if (rawEffortOrUnset is ReasoningEffort) {
        canonicalEffort = rawEffortOrUnset;
      } else {
        final parsed = ReasoningEffort.parseOptional(
          rawEffortOrUnset,
          fieldName: reasoningEffortFieldName,
        );
        if (!parsed.ok) {
          return SyscallResult<
              ({Object? canonicalModel, Object? canonicalEffort})>.failure(
            parsed.error!,
          );
        }
        canonicalEffort = parsed.value!.effort;
      }
    }

    return SyscallResult<
        ({Object? canonicalModel, Object? canonicalEffort})>.success(
      (canonicalModel: canonicalModel, canonicalEffort: canonicalEffort),
    );
  }

  /// `maxReworks >= 0`, `maxReplans >= 0`, および `CardBudget` 整合性を検証する。
  static SyscallError? validateLimitsAndBudget({
    int? maxReworks,
    int? maxReplans,
    CardBudget? budget,
  }) {
    if (budget != null) {
      final budgetErr = budget.validate();
      if (budgetErr != null) {
        return budgetErr;
      }
    }
    if ((maxReworks != null && maxReworks < 0) ||
        (maxReplans != null && maxReplans < 0)) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_CARD_LIMITS',
        message:
            'maxReworks (${maxReworks ?? 0}) and maxReplans (${maxReplans ?? 0}) must be >= 0.',
        recoverable: true,
      );
    }
    return null;
  }

  /// `dependsOnCardIds` の ID 書式正規化・重複排除・自己依存拒否・対象カード実在確認・
  /// 3 色 DFS 循環検査（`EINVAL: DEPENDENCY_CYCLE_DETECTED`）を一括実行する。
  static SyscallResult<List<String>> validateDependencyGraph({
    required String subjectCardId,
    required Iterable<String> rawDependsOnIds,
    required Map<String, List<String>> existingDepsByCardId,
    required bool Function(String id) cardExists,
    String? subjectParentTaskId,
  }) {
    final normRes = BoardDagInspector.normalizeDependencyIds(rawDependsOnIds);
    if (!normRes.ok) {
      return normRes;
    }
    final normalizedDeps = normRes.value!;
    for (final depId in normalizedDeps) {
      if (depId == subjectCardId) {
        return SyscallResult<List<String>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'DEPENDENCY_CYCLE_DETECTED',
            message: 'Card "$subjectCardId" cannot depend on itself.',
            recoverable: true,
            details: <String, dynamic>{
              'cyclePath': <String>[subjectCardId, subjectCardId],
            },
          ),
        );
      }
      if (!cardExists(depId)) {
        return SyscallResult<List<String>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'DEPENDENCY_CARD_NOT_FOUND',
            message:
                'Dependency card "$depId" referenced by "$subjectCardId" does not exist.',
            recoverable: true,
            details: <String, dynamic>{'dependencyCardId': depId},
          ),
        );
      }
    }

    if (existingDepsByCardId.isNotEmpty) {
      final adjacency = <String, List<String>>{
        for (final entry in existingDepsByCardId.entries)
          entry.key: List<String>.from(entry.value),
      };
      adjacency[subjectCardId] = <String>[
        ...normalizedDeps,
        ?subjectParentTaskId,
      ];
      final cycleErr = BoardDagInspector.detectDependencyCycle(
        adjacency: adjacency,
        rootIds: adjacency.keys,
      );
      if (cycleErr != null) {
        return SyscallResult<List<String>>.failure(cycleErr);
      }
    }

    return SyscallResult<List<String>>.success(normalizedDeps);
  }

  /// `updateCard` パッチの保護フィールド（`implementedByPersonaIds` 等）変更ガードを検証する。
  static SyscallError? validateBotPatchGuard({
    required BoardActorType actorType,
    required String? actorId,
    required BoardCard existingCard,
    Map<String, dynamic>? rawPatch,
  }) {
    if (rawPatch == null) {
      return null;
    }
    if (rawPatch.containsKey('implementedByPersonaIds')) {
      final rawImpl = rawPatch['implementedByPersonaIds'];
      var matchesExisting = false;
      if (rawImpl is List &&
          rawImpl.length == existingCard.implementedByPersonaIds.length) {
        matchesExisting = true;
        for (var i = 0; i < rawImpl.length; i++) {
          if (rawImpl[i] is! String ||
              (rawImpl[i] as String) !=
                  existingCard.implementedByPersonaIds[i]) {
            matchesExisting = false;
            break;
          }
        }
      }
      if (!matchesExisting) {
        return const SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'IMMUTABLE_GOVERNANCE_FIELD',
          message:
              'Field "implementedByPersonaIds" is kernel-managed and cannot be modified.',
          recoverable: true,
        );
      }
    }
    return null;
  }
}
