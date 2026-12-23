import 'dart:async';
import 'dart:collection';
import 'dart:io';

import '../core_deps.dart';
import '../domain/board_card.dart';
import '../ledger/board_coordinator.dart';
import 'board_card_session_binder.dart';
import 'board_implementation_runner.dart';
import 'board_review_runner.dart';

export 'board_card_session_binder.dart' show BoardExecutionRunner;

/// Turn error reasons indicating a recoverable per-turn step or syscall checkpoint
/// pause rather than a fatal error or card token/cost budget exhaustion ([D-1507]).
const Set<String> kTurnStepLimitReasons = <String>{
  'MAX_STEPS_EXCEEDED',
  'SYSCALL_QUOTA_EXCEEDED',
};

/// Outcome of executing a card turn under [BoardExecutionRunner] with `CardBudget` enforcement ([D-908], [D-1507]).
class BoardCardRunOutcome {
  const BoardCardRunOutcome({
    required this.card,
    required this.turnResult,
    required this.budgetExceeded,
    this.budgetError,
    this.stepLimitReached = false,
    this.stepLimitError,
    required this.deltaTotalTokens,
    required this.deltaUncachedPromptTokens,
    required this.deltaCostMicroUsd,
  });

  /// Latest persisted [BoardCard] after settling usage deltas and any `needs_input` escalation.
  final BoardCard card;

  /// Underlying [AgentTurnResult], or `null` if budget was already exhausted before invoking LLM.
  final AgentTurnResult? turnResult;

  /// `true` when `EDQUOT` occurred during the run OR during the post-run ceiling check (`RV-001`).
  final bool budgetExceeded;

  /// Structured `EDQUOT` error when [budgetExceeded] is `true`.
  final SyscallError? budgetError;

  /// `true` when the turn hit `MAX_STEPS_EXCEEDED` or `SYSCALL_QUOTA_EXCEEDED`
  /// without exceeding the card's cumulative [CardBudget] ([D-1507]).
  final bool stepLimitReached;

  /// Structured step/syscall limit error when [stepLimitReached] is `true`.
  final SyscallError? stepLimitError;

  final int deltaTotalTokens;
  final int deltaUncachedPromptTokens;
  final int deltaCostMicroUsd;
}

/// Asynchronous `BoardEventBus` dispatch queue and autonomous card execution pipeline
/// (`implement`, `review`, `resumeAnswer`) separated from the Level 1 ledger ([D-910], [D-1312], [D-1915]).
///
/// Lock hierarchy ([D-901] §4.2, [D-1323]): never holds `WorkspaceTaskLedger._cardMutex` while
/// awaiting `ActorSessionManager.runPrompt` / LLM inference.
class BoardEventBusRunner {
  BoardEventBusRunner({
    required this.coordinator,
    required this.ledger,
    required this.actorSessionManagerProvider,
    required this.isDisposed,
    required this.onEmitEvent,
  }) {
    _sessionBinder = BoardCardSessionBinder(
      coordinator: coordinator,
      ledger: ledger,
    );
    _reviewRunner = BoardReviewRunner(
      coordinator: coordinator,
      ledger: ledger,
      sessionBinder: _sessionBinder,
      actorSessionManagerProvider: actorSessionManagerProvider,
      isDisposed: isDisposed,
      onEmitEvent: onEmitEvent,
      activeCancelTokenForCard: (cardId) => _activeCancelSources[cardId]?.token,
    );
    _implementationRunner = BoardImplementationRunner(
      coordinator: coordinator,
      ledger: ledger,
      sessionBinder: _sessionBinder,
      reviewRunner: _reviewRunner,
      actorSessionManagerProvider: actorSessionManagerProvider,
      isDisposed: isDisposed,
      onEmitEvent: onEmitEvent,
    );
    _idleWaiters = IdleWaiterGroup(
      isIdle: () => isIdle,
      isClosed: isDisposed,
    );
  }

  final BoardCoordinator coordinator;
  final WorkspaceTaskLedger ledger;
  final ActorSessionManager? Function() actorSessionManagerProvider;
  final bool Function() isDisposed;
  final void Function(BoardEvent event) onEmitEvent;

  late final BoardCardSessionBinder _sessionBinder;
  late final BoardReviewRunner _reviewRunner;
  late final BoardImplementationRunner _implementationRunner;

  final Queue<_BoardDispatchTask> _queuedCardEvents =
      Queue<_BoardDispatchTask>();
  final Set<String> _activeCardIds = <String>{};
  final Set<String> _activeImplementationCardIds = <String>{};
  final Set<String> _activeReviewCardIds = <String>{};
  final Map<String, CancellationTokenSource> _activeCancelSources =
      <String, CancellationTokenSource>{};
  late final IdleWaiterGroup _idleWaiters;
  int _activeCardRunCount = 0;
  bool _drainingQueue = false;

  int get activeCardRunCount => _activeCardRunCount;
  int get queuedCardEventCount => _queuedCardEvents.length;

  /// Unmodifiable view of all card IDs currently executing (implementation, review, or resume) ([D-1511]).
  Set<String> get activeCardIds => Set<String>.unmodifiable(_activeCardIds);

  /// Unmodifiable view of card IDs currently executing an automated review session ([D-1511]).
  Set<String> get activeReviewCardIds =>
      Set<String>.unmodifiable(_activeReviewCardIds);

  /// Returns `true` when [cardId] currently has an active implementation, review,
  /// or resume execution running on this event bus ([D-1402]).
  bool isCardActive(String cardId) => _activeCardIds.contains(cardId);

  /// Returns `true` when [cardId] currently has an active automated review running ([D-1511]).
  bool isCardReviewActive(String cardId) =>
      _activeReviewCardIds.contains(cardId);

  /// Returns `true` when [cardId] is already queued for dispatch on this event bus.
  bool isCardQueued(String cardId) =>
      _queuedCardEvents.any((task) => task.cardId == cardId);

  /// Returns `true` when [cardId] currently has an active implementation run ([D-1511]).
  bool isCardImplementationActive(String cardId) =>
      _activeImplementationCardIds.contains(cardId);

  /// Returns `true` when at least one card execution is currently active ([D-1402], [D-1409]).
  bool get hasActiveRuns => _activeCardRunCount > 0;

  bool get isIdle =>
      _activeCardRunCount == 0 &&
      _queuedCardEvents.isEmpty &&
      !_drainingQueue;

  Map<String, dynamic> statusSummary() => <String, dynamic>{
        'activeCardRuns': activeCardRunCount,
        'queuedCardEvents': queuedCardEventCount,
        'isIdle': isIdle,
        'activeCardIds': _activeCardIds.toList(growable: false),
        'activeReviewCardIds': _activeReviewCardIds.toList(growable: false),
      };

  /// Deterministically waits until all active card runs, chained auto-reviews,
  /// and queued `BoardEventBus` events settle (`isIdle == true`; `TA-P4-05`).
  Future<void> waitForIdle({Duration? timeout}) =>
      _idleWaiters.waitForIdle(timeout: timeout);

  /// Enqueues an asynchronous implementation dispatch for [cardId].
  void enqueueAutoDispatch(
    String cardId, {
    String? reworkComment,
  }) {
    if (isDisposed() || actorSessionManagerProvider() == null) {
      return;
    }
    _queuedCardEvents.add(
      _BoardDispatchTask(
        kind: _BoardDispatchKind.implement,
        cardId: cardId,
        reworkComment: reworkComment,
      ),
    );
    unawaited(_pumpEventBus());
  }

  /// Enqueues an asynchronous independent review session (`card:<cardId>:review`) for [cardId].
  ///
  /// When [wait] is `true`, awaits completion and returns the latest persisted [BoardCard] ([D-1511]).
  Future<BoardCard?> enqueueReviewDispatch(
    String cardId, {
    bool wait = false,
  }) async {
    if (isDisposed() || actorSessionManagerProvider() == null) {
      return null;
    }
    if (!wait &&
        (_activeReviewCardIds.contains(cardId) ||
            _queuedCardEvents.any(
              (task) =>
                  task.kind == _BoardDispatchKind.review &&
                  task.cardId == cardId,
            ))) {
      return null;
    }
    final doneCompleter = wait ? Completer<BoardCard>() : null;
    _queuedCardEvents.add(
      _BoardDispatchTask(
        kind: _BoardDispatchKind.review,
        cardId: cardId,
        completionCompleter: doneCompleter,
      ),
    );
    unawaited(_pumpEventBus());
    if (doneCompleter != null) {
      return doneCompleter.future;
    }
    return null;
  }

  /// Enqueues resumption of a `needs_input` card after human answer.
  Future<BoardCard?> enqueueResumeAfterAnswer({
    required String cardId,
    required String answerText,
    String? selectedOption,
    required CardResumeTarget resumeTarget,
    required bool wait,
  }) async {
    final doneCompleter = wait ? Completer<BoardCard>() : null;
    _queuedCardEvents.add(
      _BoardDispatchTask(
        kind: _BoardDispatchKind.resumeAnswer,
        cardId: cardId,
        answerText: answerText,
        selectedOption: selectedOption,
        resumeTarget: resumeTarget,
        completionCompleter: doneCompleter,
      ),
    );
    unawaited(_pumpEventBus());
    if (doneCompleter != null) {
      return doneCompleter.future;
    }
    return null;
  }

  /// Cancels any queued or currently active execution for [cardId].
  /// Returns `true` if at least one queued task was removed or an active run
  /// was signalled to cancel.
  bool cancelCardRun(String cardId) {
    var cancelled = false;
    if (_queuedCardEvents.isNotEmpty) {
      final kept = <_BoardDispatchTask>[];
      while (_queuedCardEvents.isNotEmpty) {
        final task = _queuedCardEvents.removeFirst();
        if (task.cardId == cardId) {
          cancelled = true;
          if (task.completionCompleter != null &&
              !task.completionCompleter!.isCompleted) {
            task.completionCompleter!.completeError(
              StateError('Card "$cardId" was cancelled before execution.'),
            );
          }
        } else {
          kept.add(task);
        }
      }
      for (final task in kept) {
        _queuedCardEvents.addLast(task);
      }
    }
    final activeSource = _activeCancelSources[cardId];
    if (activeSource != null && !activeSource.token.isCancelled) {
      activeSource.cancel('Card deleted');
      cancelled = true;
    }
    if (cancelled) {
      _notifyIdleIfNeeded();
    }
    return cancelled;
  }

  void dispose() {
    for (final source in _activeCancelSources.values) {
      if (!source.token.isCancelled) {
        source.cancel('BoardEventBusRunner disposed');
      }
    }
    _activeCancelSources.clear();
    _queuedCardEvents.clear();
    _idleWaiters.closeAllWaiters();
  }

  Future<void> _pumpEventBus() async {
    if (_drainingQueue || isDisposed()) {
      return;
    }
    _drainingQueue = true;
    try {
      while (!isDisposed() && _queuedCardEvents.isNotEmpty) {
        _BoardDispatchTask? nextTask;
        final skipped = <_BoardDispatchTask>[];
        while (_queuedCardEvents.isNotEmpty) {
          final candidate = _queuedCardEvents.removeFirst();
          if (_activeCardIds.contains(candidate.cardId)) {
            skipped.add(candidate);
          } else {
            nextTask = candidate;
            break;
          }
        }
        for (var i = skipped.length - 1; i >= 0; i--) {
          _queuedCardEvents.addFirst(skipped[i]);
        }
        if (nextTask == null) {
          break;
        }
        _launchDispatchTask(nextTask);
      }
    } finally {
      _drainingQueue = false;
      _notifyIdleIfNeeded();
    }
  }

  void _launchDispatchTask(_BoardDispatchTask task) {
    _activeCardIds.add(task.cardId);
    final cancelSource = CancellationTokenSource();
    final cancelToken = cancelSource.token;
    _activeCancelSources[task.cardId] = cancelSource;
    final isReviewTask = task.kind == _BoardDispatchKind.review ||
        (task.kind == _BoardDispatchKind.resumeAnswer &&
            (task.resumeTarget?.contextId.endsWith(':review') ?? false));
    if (isReviewTask) {
      _activeReviewCardIds.add(task.cardId);
    } else {
      _activeImplementationCardIds.add(task.cardId);
    }
    _activeCardRunCount += 1;

    Future<void> runner() async {
      try {
        switch (task.kind) {
          case _BoardDispatchKind.implement:
            await _implementationRunner.executeImplementation(
              cardId: task.cardId,
              reworkComment: task.reworkComment,
              cancelToken: cancelToken,
            );
          case _BoardDispatchKind.review:
            await _reviewRunner.executeReview(
              cardId: task.cardId,
              cancelToken: cancelToken,
            );
          case _BoardDispatchKind.resumeAnswer:
            final target = task.resumeTarget;
            if (target != null) {
              await _implementationRunner.executeResumeAfterAnswer(
                cardId: task.cardId,
                answerText: task.answerText,
                selectedOption: task.selectedOption,
                resumeTarget: target,
                cancelToken: cancelToken,
              );
            }
        }
      } on Object catch (e) {
        stderr.writeln(
          '[board_event_bus] Unhandled error for card "${task.cardId}": $e',
        );
      } finally {
        _activeCardIds.remove(task.cardId);
        if (identical(_activeCancelSources[task.cardId], cancelSource)) {
          _activeCancelSources.remove(task.cardId);
        }
        if (isReviewTask) {
          _activeReviewCardIds.remove(task.cardId);
        } else {
          _activeImplementationCardIds.remove(task.cardId);
        }
        try {
          if (!isDisposed() && coordinator.autoArchiveOnIntegrated) {
            final postCard = ledger.getCard(task.cardId);
            if (postCard != null &&
                !postCard.workspaceArchived &&
                postCard.state == BoardCardState.done &&
                postCard.integrationStatus.isSatisfiedForDependency) {
              await ledger.tryAutoArchiveCompletedCard(task.cardId);
            }
          }
        } on Object catch (e) {
          stderr.writeln(
            '[board_event_bus] Post-run auto-archive failed for "${task.cardId}": $e',
          );
        }
        _activeCardRunCount -= 1;
        if (task.completionCompleter != null &&
            !task.completionCompleter!.isCompleted) {
          final latest = ledger.getCard(task.cardId);
          if (latest != null) {
            task.completionCompleter!.complete(latest);
          } else {
            task.completionCompleter!.completeError(
              StateError('Card "${task.cardId}" disappeared during execution.'),
            );
          }
        }
        if (!isDisposed() && _queuedCardEvents.isNotEmpty) {
          unawaited(_pumpEventBus());
        } else {
          _notifyIdleIfNeeded();
        }
      }
    }

    unawaited(runner());
  }

  void _notifyIdleIfNeeded() => _idleWaiters.notifyStateChanged();
}

enum _BoardDispatchKind {
  implement,
  review,
  resumeAnswer,
}

class _BoardDispatchTask {
  const _BoardDispatchTask({
    required this.kind,
    required this.cardId,
    this.reworkComment,
    this.answerText,
    this.selectedOption,
    this.resumeTarget,
    this.completionCompleter,
  });

  final _BoardDispatchKind kind;
  final String cardId;
  final String? reworkComment;
  final String? answerText;
  final String? selectedOption;
  final CardResumeTarget? resumeTarget;
  final Completer<BoardCard>? completionCompleter;
}
