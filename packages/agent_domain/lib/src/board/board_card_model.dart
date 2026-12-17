import 'package:agent_kernel/agent_kernel.dart';
import 'package:meta/meta.dart';

import '../stacked_task.dart';
import 'ao_dev_card_header.dart';
import 'board_discussion_and_prompt.dart';
import 'board_enums.dart';
import 'card_budget.dart';

const Object _boardCardUnset = Object();

T? _resolveNullableField<T>(
  Object? candidate,
  T? current, {
  required bool clear,
}) {
  if (clear) {
    return null;
  }
  if (identical(candidate, _boardCardUnset)) {
    return current;
  }
  return candidate as T?;
}

/// Strict typed JSON reader for [BoardCard.fromJson], backed by [JsonMapReader]
/// while preserving exact `BoardCard.*` [FormatException] messages ([D-1906]).
final class _BoardCardJsonReader {
  _BoardCardJsonReader(Map<String, dynamic> json)
      : _reader = JsonMapReader(json);

  final JsonMapReader _reader;

  Object? operator [](String key) => _reader.raw[key];

  String readRequiredString(String key) {
    final raw = _reader.raw[key];
    if (raw is! String) {
      throw FormatException('BoardCard.$key must be a string.');
    }
    return raw;
  }

  String readString(String key, {String fallback = ''}) {
    final raw = _reader.raw[key];
    if (raw == null) {
      return fallback;
    }
    if (raw is! String) {
      throw FormatException('BoardCard.$key must be a string.');
    }
    return raw;
  }

  String? readNullableString(String key) {
    final raw = _reader.raw[key];
    if (raw == null) {
      return null;
    }
    if (raw is! String) {
      throw FormatException('BoardCard.$key must be a string or null.');
    }
    return raw;
  }

  int readInt(String key, int fallback) {
    final raw = _reader.raw[key];
    if (raw == null) {
      return fallback;
    }
    if (raw is int) {
      return raw;
    }
    if (raw is num && raw == raw.toInt()) {
      return raw.toInt();
    }
    throw FormatException('BoardCard.$key must be an integer.');
  }

  bool readBool(String key, {bool fallback = false}) {
    final raw = _reader.raw[key];
    if (raw == null) {
      return fallback;
    }
    if (raw is! bool) {
      throw FormatException('BoardCard.$key must be a boolean.');
    }
    return raw;
  }

  List<String> readStringList(String key) {
    final raw = _reader.raw[key];
    if (raw == null) {
      return const <String>[];
    }
    if (raw is! List) {
      throw FormatException('BoardCard.$key must be a list.');
    }
    return raw.map((Object? item) {
      if (item is! String) {
        throw FormatException('BoardCard.$key elements must be strings.');
      }
      return item;
    }).toList(growable: false);
  }

  Map<String, dynamic>? readNullableObject(String key) {
    final raw = _reader.raw[key];
    if (raw == null) {
      return null;
    }
    if (raw is Map) {
      return Map<String, dynamic>.from(raw);
    }
    throw FormatException('BoardCard.$key must be an object or null.');
  }
}

/// Pure immutable persistent Kanban board card value object ([D-902], [D-906], [D-1322]).
@immutable
class BoardCard {
  BoardCard({
    required this.cardId,
    required this.title,
    this.state = BoardCardState.backlog,
    this.parentTaskId,
    required this.targetWorkspaceDir,
    String? workspaceName,
    required this.workspaceRoot,
    this.baseChangeId = '',
    this.workingChangeId = '',
    this.commitId = '',
    this.lastSyncedOpId,
    this.hasConflicts = false,
    List<String> conflictedFiles = const <String>[],
    this.assigneePersonaId,
    this.reviewerPersonaId,
    Iterable<String> implementedByPersonaIds = const <String>[],
    this.assignedModel,
    this.assignedReasoningEffort,
    this.reworkCount = 0,
    this.maxReworks = defaultMaxReworks,
    this.replanCount = 0,
    this.maxReplans = defaultMaxReplans,
    this.budget = const CardBudget(),
    this.pendingInput,
    this.diagnosticReason,
    this.description = '',
    this.acceptanceCriteria = '',
    List<BoardDiscussionEntry> discussionLog = const <BoardDiscussionEntry>[],
    this.sortOrder = 0,
    this.originChatContextId,
    this.originPersonaId,
    this.decomposedFromCardId,
    Iterable<String> dependsOnCardIds = const <String>[],
    this.integrationStatus = BoardIntegrationStatus.notIntegrated,
    this.integratedCommitId,
    this.integrationMergeChangeId,
    this.finalizerChangeId,
    this.finalizerCommitId,
    this.squashedChangeId,
    this.squashedCommitId,
    this.integratedAtUtc,
    this.integratedBy,
    this.integrationOpId,
    this.workspaceArchived = false,
    required this.createdAtUtc,
    String? updatedAtUtc,
  })  : workspaceName = (workspaceName == null || workspaceName.isEmpty)
            ? 'ws-card-$cardId'
            : workspaceName,
        conflictedFiles = List<String>.unmodifiable(conflictedFiles),
        implementedByPersonaIds = List<String>.unmodifiable(
          _deduplicatePersonaIds(implementedByPersonaIds),
        ),
        discussionLog = List<BoardDiscussionEntry>.unmodifiable(discussionLog),
        dependsOnCardIds = List<String>.unmodifiable(
          _deduplicateDependencyIds(dependsOnCardIds),
        ),
        updatedAtUtc = updatedAtUtc ?? createdAtUtc;

  static const int defaultMaxReworks = 3;
  static const int defaultMaxReplans = 2;

  /// Derived-only keys emitted by [toJson] that are excluded from `card.md`
  /// YAML frontmatter ([D-1906], [D-1912]).
  static const Set<String> derivedJsonKeys = <String>{
    'taskId',
    'column',
    'legacyState',
  };

  /// Markdown body section keys emitted by [toJson] that are persisted in
  /// `card.md` body sections rather than YAML frontmatter ([D-1906], [D-1912]).
  static const Set<String> markdownBodyJsonKeys = <String>{
    'description',
    'acceptanceCriteria',
    'discussionLog',
  };

  /// Standardized `diagnosticReason` markers for automated review outcomes ([D-1506]).
  static const String diagnosticAutoReviewDecisionPending =
      'AUTO_REVIEW_DECISION_PENDING';
  static const String diagnosticAutoReviewFailedPrefix = 'AUTO_REVIEW_FAILED: ';
  static const String diagnosticMainlineMergeConflict =
      'MAINLINE_MERGE_CONFLICT';

  /// Returns `true` when [reason] is an automated-review diagnostic marker (`AUTO_REVIEW_*`)
  /// that should be cleared upon the next valid state transition or review retrigger ([D-1506]).
  static bool isAutoReviewDiagnosticReason(String? reason) =>
      reason != null && reason.startsWith('AUTO_REVIEW_');

  /// Returns `true` when [reason] is a mainline integration escalation marker ([D-1802]).
  static bool isIntegrationDiagnosticReason(String? reason) =>
      reason == diagnosticMainlineMergeConflict ||
      reason == PendingInputPrompt.reasonMainlineWorkingCopyConflict ||
      reason == PendingInputPrompt.reasonMainlineIntegrationFailed ||
      reason == PendingInputPrompt.reasonPlanFinalizerFailed ||
      reason == PendingInputPrompt.reasonIntegrationInterruptedOnRestart;

  final String cardId;
  final String title;
  final BoardCardState state;

  final String? parentTaskId;
  final String targetWorkspaceDir;
  final String workspaceName;
  final String workspaceRoot;
  final String baseChangeId;
  final String workingChangeId;
  final String commitId;
  final String? lastSyncedOpId;
  final bool hasConflicts;
  final List<String> conflictedFiles;

  final String? assigneePersonaId;
  final String? reviewerPersonaId;

  /// Unmodifiable ordered list of persona IDs recorded by kernel/runtime as
  /// having mutated this card's workspace ([D-906], [D-1322]).
  final List<String> implementedByPersonaIds;
  final String? assignedModel;
  final ReasoningEffort? assignedReasoningEffort;

  final int reworkCount;
  final int maxReworks;
  final int replanCount;
  final int maxReplans;

  final CardBudget budget;
  final PendingInputPrompt? pendingInput;
  final String? diagnosticReason;

  final String description;
  final String acceptanceCriteria;
  final List<BoardDiscussionEntry> discussionLog;

  /// Column-internal priority order (smaller value = higher priority / top of column) ([D-1401]).
  final int sortOrder;

  /// Originating chat stream context ID when created/started from chat (e.g. `chat:direct:architect`, `chat:group`) ([D-1401]).
  final String? originChatContextId;

  /// Originating persona ID when created/started from chat (`group` or persona ID) ([D-1401]).
  final String? originPersonaId;

  /// Source card ID when decomposed via task decomposition preview (U-02) ([D-1401]).
  final String? decomposedFromCardId;

  /// Upstream card IDs that must reach `done` and mainline integration before this card can start ([D-1801]).
  final List<String> dependsOnCardIds;

  /// Mainline integration lifecycle status ([D-1801]).
  final BoardIntegrationStatus integrationStatus;

  /// Final 40-char commit SHA merged into mainline (or squashed commit SHA) ([D-1801]).
  final String? integratedCommitId;

  /// 12-char `change_id` of the 2-parent merge commit created during parallel integration ([D-1801]).
  final String? integrationMergeChangeId;

  /// 12-char `change_id` of the atomic close commit created by `PlanStatusMainlineFinalizer` ([D-1801]).
  final String? finalizerChangeId;

  /// 40-char commit SHA of the `PlanStatusMainlineFinalizer` commit ([D-1801]).
  final String? finalizerCommitId;

  /// 12-char `change_id` of the target commit created by plan-level squash ([D-1801]).
  final String? squashedChangeId;

  /// 40-char commit SHA of the plan-level squashed commit ([D-1801]).
  final String? squashedCommitId;

  /// ISO-8601 UTC timestamp when mainline integration completed ([D-1801]).
  final String? integratedAtUtc;

  /// Actor identity that performed the mainline integration ([D-1801]).
  final String? integratedBy;

  /// Jujutsu `op_id` recorded at mainline integration / finalization / squash ([D-1801]).
  final String? integrationOpId;

  /// Whether `ws-card-<cardId>` has been forgotten and deleted after integration ([D-1801]).
  final bool workspaceArchived;

  final String createdAtUtc;
  final String updatedAtUtc;

  /// Parses `Plan: <dir> | Kind: <kind>` header from this card's acceptance criteria or description ([D-1801]).
  AoDevCardHeader? parseAoDevHeader() => AoDevCardHeader.parse(
        acceptanceCriteria: acceptanceCriteria,
        description: description,
      );

  /// Whether this card was escalated from a post-approval (`done`) mainline integration step ([D-1802]).
  bool get isPostApprovalIntegrationEscalation =>
      (state == BoardCardState.conflict ||
          state == BoardCardState.needsInput ||
          state == BoardCardState.blocked) &&
      (integrationStatus == BoardIntegrationStatus.conflict ||
          integrationStatus == BoardIntegrationStatus.failed ||
          isIntegrationDiagnosticReason(diagnosticReason));

  /// Deterministic 6-column classification for horizontal Kanban board (U-03, [D-1401]).
  BoardColumnKind resolveColumn() {
    if (state == BoardCardState.done) {
      return BoardColumnKind.done;
    }
    if (state == BoardCardState.needsInput ||
        state == BoardCardState.blocked ||
        state == BoardCardState.conflict ||
        state == BoardCardState.failed ||
        hasConflicts) {
      return BoardColumnKind.blocked;
    }
    if (state == BoardCardState.review) {
      return BoardColumnKind.review;
    }
    if (state == BoardCardState.inProgress) {
      return BoardColumnKind.inProgress;
    }
    if (state == BoardCardState.ready) {
      return BoardColumnKind.ready;
    }
    return BoardColumnKind.backlog;
  }

  /// Pure deterministic priority comparator:
  /// 1. `sortOrder` ascending
  /// 2. `createdAtUtc` ascending
  /// 3. `cardId` ascending ([D-1401]).
  static int comparePriority(BoardCard a, BoardCard b) {
    final orderCmp = a.sortOrder.compareTo(b.sortOrder);
    if (orderCmp != 0) {
      return orderCmp;
    }
    final createdCmp = a.createdAtUtc.compareTo(b.createdAtUtc);
    if (createdCmp != 0) {
      return createdCmp;
    }
    return a.cardId.compareTo(b.cardId);
  }

  /// Validates [cardId] against `StackedTaskRegistry.validTaskIdPattern`.
  static SyscallError? validateCardId(String cardId) {
    if (!StackedTaskRegistry.validTaskIdPattern.hasMatch(cardId)) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_CARD_ID',
        message:
            'Invalid cardId "$cardId": must match [a-zA-Z0-9_-]{1,48}.',
        recoverable: true,
      );
    }
    return null;
  }

  /// Validates card identifier, title, limits, parent link, and [CardBudget].
  SyscallError? validate() {
    final idErr = validateCardId(cardId);
    if (idErr != null) {
      return idErr;
    }
    if (title.trim().isEmpty) {
      return const SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_CARD_TITLE',
        message: 'BoardCard.title must not be empty.',
        recoverable: true,
      );
    }
    if (parentTaskId != null) {
      final parentIdErr = validateCardId(parentTaskId!);
      if (parentIdErr != null) {
        return parentIdErr;
      }
      if (parentTaskId == cardId) {
        return const SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'STACK_CYCLE_DETECTED',
          message: 'A board card cannot be its own parent.',
          recoverable: true,
        );
      }
    }
    for (final depId in dependsOnCardIds) {
      if (!StackedTaskRegistry.validTaskIdPattern.hasMatch(depId)) {
        return SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_DEPENDENCY_CARD_ID',
          message:
              'Invalid dependency cardId "$depId": must match [a-zA-Z0-9_-]{1,48}.',
          recoverable: true,
        );
      }
      if (depId == cardId) {
        return SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'DEPENDENCY_CYCLE_DETECTED',
          message: 'Card "$cardId" cannot depend on itself.',
          recoverable: true,
        );
      }
    }
    if (reworkCount < 0 ||
        maxReworks < 0 ||
        replanCount < 0 ||
        maxReplans < 0) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_CARD_LIMITS',
        message:
            'Card rework/replan counters and limits must be >= 0 (rework=$reworkCount/$maxReworks, replan=$replanCount/$maxReplans).',
        recoverable: true,
      );
    }
    return budget.validate();
  }

  /// Returns a new [BoardCard] recording [personaId] as having participated in
  /// implementing this card ([D-902], [D-906], [D-1322]).
  ///
  /// Returns `(card: this, changed: false)` if [personaId] is blank or already
  /// present (case-insensitive deduplication preserving order).
  ({BoardCard card, bool changed}) withRecordedImplementer(
    String personaId, {
    String? updatedAtUtc,
  }) {
    final trimmed = personaId.trim();
    if (trimmed.isEmpty) {
      return (card: this, changed: false);
    }
    final lower = trimmed.toLowerCase();
    for (final existing in implementedByPersonaIds) {
      if (existing.toLowerCase() == lower) {
        return (card: this, changed: false);
      }
    }
    return (
      card: copyWith(
        implementedByPersonaIds: <String>[...implementedByPersonaIds, trimmed],
        updatedAtUtc: updatedAtUtc,
      ),
      changed: true,
    );
  }

  /// Returns `true` if [personaId] is recorded in [implementedByPersonaIds]
  /// (case-insensitive comparison).
  bool hasImplementer(String personaId) {
    final lower = personaId.trim().toLowerCase();
    if (lower.isEmpty) {
      return false;
    }
    for (final existing in implementedByPersonaIds) {
      if (existing.toLowerCase() == lower) {
        return true;
      }
    }
    return false;
  }

  /// Returns a new [BoardCard] with timeline [entry] appended to [discussionLog] ([D-1322]).
  BoardCard withAppendedDiscussion(
    BoardDiscussionEntry entry, {
    String? updatedAtUtc,
  }) {
    return copyWith(
      discussionLog: <BoardDiscussionEntry>[...discussionLog, entry],
      updatedAtUtc: updatedAtUtc,
    );
  }

  /// Projects this card to a Stage 3 [StackedTaskNode] for shared registry sync ([D-905], [D-1003], [D-1801]).
  StackedTaskNode toStackedTaskNode({Pid? activePid}) {
    final effectiveWorkingChangeId =
        (squashedChangeId != null && squashedChangeId!.trim().isNotEmpty)
            ? squashedChangeId!.trim()
            : workingChangeId;
    final effectiveCommitId =
        (squashedCommitId != null && squashedCommitId!.trim().isNotEmpty)
            ? squashedCommitId!.trim()
            : (commitId.trim().isNotEmpty
                ? commitId
                : (integratedCommitId?.trim() ?? ''));
    return StackedTaskNode(
      taskId: cardId,
      title: title,
      description: description,
      parentTaskId: parentTaskId,
      baseChangeId: baseChangeId,
      workingChangeId: effectiveWorkingChangeId,
      commitId: effectiveCommitId,
      workspaceName: workspaceName,
      workspaceRoot: workspaceRoot,
      assignedModel: assignedModel,
      assignedReasoningEffort: assignedReasoningEffort,
      activePid: activePid,
      state: state.toStackedTaskState(),
      hasConflicts: hasConflicts,
      conflictedFiles: List<String>.from(conflictedFiles),
      lastSyncedOpId: lastSyncedOpId,
    );
  }

  /// Returns an immutable copy of this [BoardCard] with selected fields updated ([D-1322], [D-1906]).
  ///
  /// Nullable fields support both explicit `null` clearing via sentinel defaults
  /// (e.g. `card.copyWith(pendingInput: null, diagnosticReason: null)`) and
  /// backward-compatible `clear*` boolean flags.
  BoardCard copyWith({
    String? title,
    BoardCardState? state,
    Object? parentTaskId = _boardCardUnset,
    bool clearParentTaskId = false,
    String? targetWorkspaceDir,
    String? workspaceName,
    String? workspaceRoot,
    String? baseChangeId,
    String? workingChangeId,
    String? commitId,
    Object? lastSyncedOpId = _boardCardUnset,
    bool clearLastSyncedOpId = false,
    bool? hasConflicts,
    List<String>? conflictedFiles,
    Object? assigneePersonaId = _boardCardUnset,
    bool clearAssigneePersonaId = false,
    Object? reviewerPersonaId = _boardCardUnset,
    bool clearReviewerPersonaId = false,
    Iterable<String>? implementedByPersonaIds,
    Object? assignedModel = _boardCardUnset,
    bool clearAssignedModel = false,
    Object? assignedReasoningEffort = _boardCardUnset,
    bool clearAssignedReasoningEffort = false,
    int? reworkCount,
    int? maxReworks,
    int? replanCount,
    int? maxReplans,
    CardBudget? budget,
    Object? pendingInput = _boardCardUnset,
    bool clearPendingInput = false,
    Object? diagnosticReason = _boardCardUnset,
    bool clearDiagnosticReason = false,
    String? description,
    String? acceptanceCriteria,
    List<BoardDiscussionEntry>? discussionLog,
    int? sortOrder,
    Object? originChatContextId = _boardCardUnset,
    bool clearOriginChatContextId = false,
    Object? originPersonaId = _boardCardUnset,
    bool clearOriginPersonaId = false,
    Object? decomposedFromCardId = _boardCardUnset,
    bool clearDecomposedFromCardId = false,
    Iterable<String>? dependsOnCardIds,
    BoardIntegrationStatus? integrationStatus,
    Object? integratedCommitId = _boardCardUnset,
    bool clearIntegratedCommitId = false,
    Object? integrationMergeChangeId = _boardCardUnset,
    bool clearIntegrationMergeChangeId = false,
    Object? finalizerChangeId = _boardCardUnset,
    bool clearFinalizerChangeId = false,
    Object? finalizerCommitId = _boardCardUnset,
    bool clearFinalizerCommitId = false,
    Object? squashedChangeId = _boardCardUnset,
    bool clearSquashedChangeId = false,
    Object? squashedCommitId = _boardCardUnset,
    bool clearSquashedCommitId = false,
    Object? integratedAtUtc = _boardCardUnset,
    bool clearIntegratedAtUtc = false,
    Object? integratedBy = _boardCardUnset,
    bool clearIntegratedBy = false,
    Object? integrationOpId = _boardCardUnset,
    bool clearIntegrationOpId = false,
    bool? workspaceArchived,
    String? updatedAtUtc,
  }) {
    return BoardCard(
      cardId: cardId,
      title: title ?? this.title,
      state: state ?? this.state,
      parentTaskId: _resolveNullableField<String>(
        parentTaskId,
        this.parentTaskId,
        clear: clearParentTaskId,
      ),
      targetWorkspaceDir: targetWorkspaceDir ?? this.targetWorkspaceDir,
      workspaceName: workspaceName ?? this.workspaceName,
      workspaceRoot: workspaceRoot ?? this.workspaceRoot,
      baseChangeId: baseChangeId ?? this.baseChangeId,
      workingChangeId: workingChangeId ?? this.workingChangeId,
      commitId: commitId ?? this.commitId,
      lastSyncedOpId: _resolveNullableField<String>(
        lastSyncedOpId,
        this.lastSyncedOpId,
        clear: clearLastSyncedOpId,
      ),
      hasConflicts: hasConflicts ?? this.hasConflicts,
      conflictedFiles: conflictedFiles ?? this.conflictedFiles,
      assigneePersonaId: _resolveNullableField<String>(
        assigneePersonaId,
        this.assigneePersonaId,
        clear: clearAssigneePersonaId,
      ),
      reviewerPersonaId: _resolveNullableField<String>(
        reviewerPersonaId,
        this.reviewerPersonaId,
        clear: clearReviewerPersonaId,
      ),
      implementedByPersonaIds:
          implementedByPersonaIds ?? this.implementedByPersonaIds,
      assignedModel: _resolveNullableField<String>(
        assignedModel,
        this.assignedModel,
        clear: clearAssignedModel,
      ),
      assignedReasoningEffort: _resolveNullableField<ReasoningEffort>(
        assignedReasoningEffort,
        this.assignedReasoningEffort,
        clear: clearAssignedReasoningEffort,
      ),
      reworkCount: reworkCount ?? this.reworkCount,
      maxReworks: maxReworks ?? this.maxReworks,
      replanCount: replanCount ?? this.replanCount,
      maxReplans: maxReplans ?? this.maxReplans,
      budget: budget ?? this.budget,
      pendingInput: _resolveNullableField<PendingInputPrompt>(
        pendingInput,
        this.pendingInput,
        clear: clearPendingInput,
      ),
      diagnosticReason: _resolveNullableField<String>(
        diagnosticReason,
        this.diagnosticReason,
        clear: clearDiagnosticReason,
      ),
      description: description ?? this.description,
      acceptanceCriteria: acceptanceCriteria ?? this.acceptanceCriteria,
      discussionLog: discussionLog ?? this.discussionLog,
      sortOrder: sortOrder ?? this.sortOrder,
      originChatContextId: _resolveNullableField<String>(
        originChatContextId,
        this.originChatContextId,
        clear: clearOriginChatContextId,
      ),
      originPersonaId: _resolveNullableField<String>(
        originPersonaId,
        this.originPersonaId,
        clear: clearOriginPersonaId,
      ),
      decomposedFromCardId: _resolveNullableField<String>(
        decomposedFromCardId,
        this.decomposedFromCardId,
        clear: clearDecomposedFromCardId,
      ),
      dependsOnCardIds: dependsOnCardIds ?? this.dependsOnCardIds,
      integrationStatus: integrationStatus ?? this.integrationStatus,
      integratedCommitId: _resolveNullableField<String>(
        integratedCommitId,
        this.integratedCommitId,
        clear: clearIntegratedCommitId,
      ),
      integrationMergeChangeId: _resolveNullableField<String>(
        integrationMergeChangeId,
        this.integrationMergeChangeId,
        clear: clearIntegrationMergeChangeId,
      ),
      finalizerChangeId: _resolveNullableField<String>(
        finalizerChangeId,
        this.finalizerChangeId,
        clear: clearFinalizerChangeId,
      ),
      finalizerCommitId: _resolveNullableField<String>(
        finalizerCommitId,
        this.finalizerCommitId,
        clear: clearFinalizerCommitId,
      ),
      squashedChangeId: _resolveNullableField<String>(
        squashedChangeId,
        this.squashedChangeId,
        clear: clearSquashedChangeId,
      ),
      squashedCommitId: _resolveNullableField<String>(
        squashedCommitId,
        this.squashedCommitId,
        clear: clearSquashedCommitId,
      ),
      integratedAtUtc: _resolveNullableField<String>(
        integratedAtUtc,
        this.integratedAtUtc,
        clear: clearIntegratedAtUtc,
      ),
      integratedBy: _resolveNullableField<String>(
        integratedBy,
        this.integratedBy,
        clear: clearIntegratedBy,
      ),
      integrationOpId: _resolveNullableField<String>(
        integrationOpId,
        this.integrationOpId,
        clear: clearIntegrationOpId,
      ),
      workspaceArchived: workspaceArchived ?? this.workspaceArchived,
      createdAtUtc: createdAtUtc,
      updatedAtUtc: updatedAtUtc ?? this.updatedAtUtc,
    );
  }

  /// Serializes this card with backward-compatible `taskId` and `legacyState` keys ([D-902] §1.2, [D-1401]).
  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'cardId': cardId,
      'taskId': cardId,
      'title': title,
      'state': state.wireValue,
      'column': resolveColumn().wireValue,
      'legacyState': state.toStackedTaskState().wireValue,
      'sortOrder': sortOrder,
      'originChatContextId': originChatContextId,
      'originPersonaId': originPersonaId,
      'decomposedFromCardId': decomposedFromCardId,
      'dependsOnCardIds': List<String>.from(dependsOnCardIds),
      'integrationStatus': integrationStatus.wireValue,
      'integratedCommitId': integratedCommitId,
      'integrationMergeChangeId': integrationMergeChangeId,
      'finalizerChangeId': finalizerChangeId,
      'finalizerCommitId': finalizerCommitId,
      'squashedChangeId': squashedChangeId,
      'squashedCommitId': squashedCommitId,
      'integratedAtUtc': integratedAtUtc,
      'integratedBy': integratedBy,
      'integrationOpId': integrationOpId,
      'workspaceArchived': workspaceArchived,
      'parentTaskId': parentTaskId,
      'targetWorkspaceDir': targetWorkspaceDir,
      'workspaceName': workspaceName,
      'workspaceRoot': workspaceRoot,
      'baseChangeId': baseChangeId,
      'workingChangeId': workingChangeId,
      'commitId': commitId,
      'lastSyncedOpId': lastSyncedOpId,
      'hasConflicts': hasConflicts,
      'conflictedFiles': List<String>.from(conflictedFiles),
      'assigneePersonaId': assigneePersonaId,
      'reviewerPersonaId': reviewerPersonaId,
      'implementedByPersonaIds': List<String>.from(implementedByPersonaIds),
      'assignedModel': assignedModel,
      if (assignedReasoningEffort != null)
        'assignedReasoningEffort': assignedReasoningEffort!.wireValue,
      'reworkCount': reworkCount,
      'maxReworks': maxReworks,
      'replanCount': replanCount,
      'maxReplans': maxReplans,
      'budget': budget.toJson(),
      'pendingInput': pendingInput?.toJson(),
      'diagnosticReason': diagnosticReason,
      'description': description,
      'acceptanceCriteria': acceptanceCriteria,
      'discussionLog':
          discussionLog.map((e) => e.toJson()).toList(growable: false),
      'createdAtUtc': createdAtUtc,
      'updatedAtUtc': updatedAtUtc,
    };
  }

  /// Deserializes a [BoardCard] from JSON (accepting legacy `taskId` and `todo`/`running` aliases).
  factory BoardCard.fromJson(Map<String, dynamic> json) {
    final reader = _BoardCardJsonReader(json);

    final rawCardId = reader['cardId'] ?? reader['taskId'];
    if (rawCardId is! String || rawCardId.trim().isEmpty) {
      throw const FormatException(
        'INVALID_CARD_ID: BoardCard.cardId must be a non-empty string.',
      );
    }
    final cardIdErr = validateCardId(rawCardId);
    if (cardIdErr != null) {
      throw FormatException('${cardIdErr.reason}: ${cardIdErr.message}');
    }

    final title = reader['title'];
    if (title is! String || title.trim().isEmpty) {
      throw const FormatException(
        'INVALID_CARD_TITLE: BoardCard.title must be a non-empty string.',
      );
    }

    final rawState = reader['state'];
    if (rawState is! String) {
      throw const FormatException(
        'INVALID_CARD_STATE: BoardCard.state must be a string.',
      );
    }
    final parsedState = BoardCardState.tryParse(rawState);
    if (parsedState == null) {
      throw FormatException(
        'INVALID_CARD_STATE: Unknown BoardCardState "$rawState".',
      );
    }

    final rawParentId = reader.readNullableString('parentTaskId');
    if (rawParentId != null && rawParentId.isNotEmpty) {
      final parentErr = validateCardId(rawParentId);
      if (parentErr != null) {
        throw FormatException('${parentErr.reason}: ${parentErr.message}');
      }
    }

    final targetWorkspaceDir = reader.readRequiredString('targetWorkspaceDir');
    final workspaceRoot = reader.readRequiredString('workspaceRoot');

    final rawBudget = reader.readNullableObject('budget');
    final CardBudget parsedBudget;
    if (rawBudget == null) {
      parsedBudget = const CardBudget();
    } else {
      parsedBudget = CardBudget.fromJson(rawBudget);
      final budgetErr = parsedBudget.validate();
      if (budgetErr != null) {
        throw FormatException('${budgetErr.reason}: ${budgetErr.message}');
      }
    }

    final rawPending = reader.readNullableObject('pendingInput');
    final parsedPending =
        rawPending == null ? null : PendingInputPrompt.fromJson(rawPending);

    final rawLog = reader['discussionLog'];
    final parsedLog = <BoardDiscussionEntry>[];
    if (rawLog != null) {
      if (rawLog is! List) {
        throw const FormatException('BoardCard.discussionLog must be a list.');
      }
      for (final item in rawLog) {
        if (item is! Map) {
          throw const FormatException(
            'BoardCard.discussionLog entries must be objects.',
          );
        }
        parsedLog.add(
          BoardDiscussionEntry.fromJson(Map<String, dynamic>.from(item)),
        );
      }
    }

    final hasConflicts = reader.readBool('hasConflicts');
    final workspaceArchived = reader.readBool('workspaceArchived');

    final rawIntegrationStatus = reader.readNullableString('integrationStatus');
    final parsedIntegrationStatus =
        BoardIntegrationStatus.tryParse(rawIntegrationStatus) ??
            BoardIntegrationStatus.notIntegrated;

    final rawAssignedEffort =
        reader['assignedReasoningEffort'] ?? reader['assigned_reasoning_effort'];
    final parsedAssignedEffort = ReasoningEffort.parseOptional(
      rawAssignedEffort,
      fieldName: 'BoardCard.assignedReasoningEffort',
    );
    if (parsedAssignedEffort.isFailure) {
      throw FormatException(
        'INVALID_REASONING_EFFORT: ${parsedAssignedEffort.error!.message}',
      );
    }

    final nowFallback = DateTime.now().toUtc().toIso8601String();
    final createdAtUtc = reader.readString('createdAtUtc', fallback: nowFallback);
    final updatedAtUtc = reader.readString('updatedAtUtc', fallback: createdAtUtc);

    final card = BoardCard(
      cardId: rawCardId,
      title: title,
      state: parsedState,
      parentTaskId:
          (rawParentId != null && rawParentId.isEmpty) ? null : rawParentId,
      targetWorkspaceDir: targetWorkspaceDir,
      workspaceName: reader.readNullableString('workspaceName'),
      workspaceRoot: workspaceRoot,
      baseChangeId: reader.readString('baseChangeId'),
      workingChangeId: reader.readString('workingChangeId'),
      commitId: reader.readString('commitId'),
      lastSyncedOpId: reader.readNullableString('lastSyncedOpId'),
      hasConflicts: hasConflicts,
      conflictedFiles: reader.readStringList('conflictedFiles'),
      assigneePersonaId: reader.readNullableString('assigneePersonaId'),
      reviewerPersonaId: reader.readNullableString('reviewerPersonaId'),
      implementedByPersonaIds: reader.readStringList('implementedByPersonaIds'),
      assignedModel: reader.readNullableString('assignedModel'),
      assignedReasoningEffort: parsedAssignedEffort.value!.effort,
      reworkCount: reader.readInt('reworkCount', 0),
      maxReworks: reader.readInt('maxReworks', defaultMaxReworks),
      replanCount: reader.readInt('replanCount', 0),
      maxReplans: reader.readInt('maxReplans', defaultMaxReplans),
      budget: parsedBudget,
      pendingInput: parsedPending,
      diagnosticReason: reader.readNullableString('diagnosticReason'),
      description: reader.readString('description'),
      acceptanceCriteria: reader.readString('acceptanceCriteria'),
      discussionLog: parsedLog,
      sortOrder: reader.readInt('sortOrder', 0),
      originChatContextId: reader.readNullableString('originChatContextId'),
      originPersonaId: reader.readNullableString('originPersonaId'),
      decomposedFromCardId: reader.readNullableString('decomposedFromCardId'),
      dependsOnCardIds: reader.readStringList('dependsOnCardIds'),
      integrationStatus: parsedIntegrationStatus,
      integratedCommitId: reader.readNullableString('integratedCommitId'),
      integrationMergeChangeId:
          reader.readNullableString('integrationMergeChangeId'),
      finalizerChangeId: reader.readNullableString('finalizerChangeId'),
      finalizerCommitId: reader.readNullableString('finalizerCommitId'),
      squashedChangeId: reader.readNullableString('squashedChangeId'),
      squashedCommitId: reader.readNullableString('squashedCommitId'),
      integratedAtUtc: reader.readNullableString('integratedAtUtc'),
      integratedBy: reader.readNullableString('integratedBy'),
      integrationOpId: reader.readNullableString('integrationOpId'),
      workspaceArchived: workspaceArchived,
      createdAtUtc: createdAtUtc,
      updatedAtUtc: updatedAtUtc,
    );
    final err = card.validate();
    if (err != null) {
      throw FormatException('${err.reason}: ${err.message}');
    }
    return card;
  }

  static List<String> _deduplicateDependencyIds(Iterable<String> rawIds) {
    final result = <String>[];
    final seen = <String>{};
    for (final raw in rawIds) {
      final trimmed = raw.trim();
      if (seen.add(trimmed)) {
        result.add(trimmed);
      }
    }
    return result;
  }

  static List<String> _deduplicatePersonaIds(Iterable<String> rawIds) {
    final result = <String>[];
    final seenLower = <String>{};
    for (final raw in rawIds) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) {
        continue;
      }
      if (seenLower.add(trimmed.toLowerCase())) {
        result.add(trimmed);
      }
    }
    return result;
  }
}
