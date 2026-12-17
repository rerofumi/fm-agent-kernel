import 'package:agent_kernel/agent_kernel.dart';

import '../stacked_task.dart';

/// Lifecycle status of integrating a completed card's workspace change back into mainline ([D-1801]).
enum BoardIntegrationStatus {
  notIntegrated('not_integrated'),
  integrating('integrating'),
  integrated('integrated'),
  skippedEmpty('skipped_empty'),
  conflict('conflict'),
  failed('failed');

  const BoardIntegrationStatus(this.wireValue);

  final String wireValue;

  /// Whether this integration status satisfies downstream card dependencies (REQ-03).
  bool get isSatisfiedForDependency =>
      this == BoardIntegrationStatus.integrated ||
      this == BoardIntegrationStatus.skippedEmpty;

  /// Parses wire value into [BoardIntegrationStatus], returning `null` if unknown.
  static BoardIntegrationStatus? tryParse(String? raw) => tryParseEnumByWire(
        BoardIntegrationStatus.values,
        raw,
        (BoardIntegrationStatus value) => value.wireValue,
      );
}

/// Extended Kanban board card lifecycle state ([D-902]).
///
/// Canonical 10 states cover the 5 standard workflow lanes (`backlog`, `ready`,
/// `in_progress`, `review`, `done`) and 5 exception/wait states (`needs_input`,
/// `blocked`, `conflict`, `paused`, `failed`).
/// Legacy Stage 3 [StackedTaskState] wire values (`todo`, `running`) are
/// accepted bidirectionally via [tryParse] and projected via [toStackedTaskState].
enum BoardCardState {
  backlog('backlog'),
  ready('ready'),
  inProgress('in_progress'),
  review('review'),
  done('done'),
  needsInput('needs_input'),
  blocked('blocked'),
  conflict('conflict'),
  paused('paused'),
  failed('failed');

  const BoardCardState(this.wireValue);

  /// Canonical wire/Frontmatter value.
  final String wireValue;

  /// Whether this card has reached a terminal state (`done` or `failed`).
  bool get isTerminal => this == done || this == failed;

  /// Parses canonical 10 state wire values and legacy Stage 3 aliases (`todo`, `running`).
  static BoardCardState? tryParse(String raw) {
    final normalized = raw.trim().toLowerCase();
    if (normalized == 'todo') {
      return BoardCardState.backlog;
    }
    if (normalized == 'running') {
      return BoardCardState.inProgress;
    }
    return tryParseEnumByWire(
      BoardCardState.values,
      normalized,
      (BoardCardState value) => value.wireValue,
    );
  }

  /// Maps a legacy Stage 3 [StackedTaskState] into [BoardCardState].
  static BoardCardState fromStackedTaskState(StackedTaskState state) {
    return switch (state) {
      StackedTaskState.todo => BoardCardState.backlog,
      StackedTaskState.running => BoardCardState.inProgress,
      StackedTaskState.paused => BoardCardState.paused,
      StackedTaskState.conflict => BoardCardState.conflict,
      StackedTaskState.review => BoardCardState.review,
      StackedTaskState.done => BoardCardState.done,
      StackedTaskState.failed => BoardCardState.failed,
    };
  }

  /// Projects this state onto Stage 3 [StackedTaskState] for backward-compatible
  /// `stack_list` and [StackedTaskNode] synchronization ([D-902] §1.1).
  StackedTaskState toStackedTaskState() {
    return switch (this) {
      BoardCardState.backlog || BoardCardState.ready => StackedTaskState.todo,
      BoardCardState.inProgress => StackedTaskState.running,
      BoardCardState.paused ||
      BoardCardState.needsInput ||
      BoardCardState.blocked =>
        StackedTaskState.paused,
      BoardCardState.conflict => StackedTaskState.conflict,
      BoardCardState.review => StackedTaskState.review,
      BoardCardState.done => StackedTaskState.done,
      BoardCardState.failed => StackedTaskState.failed,
    };
  }

  /// Alias of [toStackedTaskState] matching legacy projection terminology.
  StackedTaskState toLegacyTaskState() => toStackedTaskState();
}

/// Actor category initiating a board state transition or discussion entry ([D-902], [D-906]).
enum BoardActorType {
  bot('bot'),
  human('human'),
  system('system');

  const BoardActorType(this.wireValue);

  final String wireValue;

  static BoardActorType? tryParse(String raw) => tryParseEnumByWire(
        BoardActorType.values,
        raw,
        (BoardActorType value) => value.wireValue,
      );
}

/// 6-column horizontal Kanban board lane classification ([D-1401], U-03).
enum BoardColumnKind {
  backlog('backlog'),
  ready('ready'),
  inProgress('in_progress'),
  blocked('blocked'),
  review('review'),
  done('done');

  const BoardColumnKind(this.wireValue);

  /// Canonical wire value for UI/API serialization.
  final String wireValue;

  static BoardColumnKind? tryParse(String raw) => tryParseEnumByWire(
        BoardColumnKind.values,
        raw,
        (BoardColumnKind value) => value.wireValue,
      );
}
