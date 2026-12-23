import '../domain/board_card.dart';
import '../integration/board_mainline_integrator.dart';
import '../learning/board_learning_hooks.dart';
import 'workspace_task_ledger.dart';

/// Immutable context passed to [BoardTransitionSubscriber]s AFTER Level 1 `_cardMutex`
/// is released and a transition is durably committed ([D-1915]).
class BoardTransitionContext {
  const BoardTransitionContext({
    required this.outcome,
    required this.actorType,
    required this.actorPersonaId,
    required this.comment,
  });

  final BoardTransitionOutcome outcome;
  final BoardActorType actorType;
  final String? actorPersonaId;
  final String? comment;
}

/// Post-commit transition subscriber executed in registration order outside `_cardMutex` ([D-1915]).
abstract interface class BoardTransitionSubscriber {
  Future<void> onTransitionCommitted(BoardTransitionContext context);
}

/// Ordered sequential dispatcher for [BoardTransitionSubscriber]s ([D-1915]).
class BoardTransitionPipeline {
  BoardTransitionPipeline([
    Iterable<BoardTransitionSubscriber> initialSubscribers =
        const <BoardTransitionSubscriber>[],
  ]) : _subscribers = List<BoardTransitionSubscriber>.from(initialSubscribers);

  final List<BoardTransitionSubscriber> _subscribers;

  /// Unmodifiable view of registered subscribers in execution order.
  List<BoardTransitionSubscriber> get subscribers =>
      List<BoardTransitionSubscriber>.unmodifiable(_subscribers);

  /// Appends a [subscriber] to the end of the pipeline.
  void addSubscriber(BoardTransitionSubscriber subscriber) {
    _subscribers.add(subscriber);
  }

  /// Dispatches [context] sequentially to each registered subscriber in order.
  Future<void> dispatch(BoardTransitionContext context) async {
    for (final subscriber in _subscribers) {
      await subscriber.onTransitionCommitted(context);
    }
  }
}

/// Subscriber #1: Triggers deferred skill telemetry and retrospective learning hooks ([D-1312], [D-1915]).
class LearningTransitionSubscriber implements BoardTransitionSubscriber {
  const LearningTransitionSubscriber({
    required this.learningHooks,
  });

  final BoardLearningHooks learningHooks;

  @override
  Future<void> onTransitionCommitted(BoardTransitionContext context) {
    return learningHooks.handleConfirmedTransitionLearning(
      context.outcome,
      comment: context.comment,
    );
  }
}

/// Subscriber #2: Invokes the coordinator's external [BoardTransitionCommittedCallback] ([D-1915]).
class CallbackTransitionSubscriber implements BoardTransitionSubscriber {
  const CallbackTransitionSubscriber({
    required this.callbackProvider,
  });

  final BoardTransitionCommittedCallback? Function() callbackProvider;

  @override
  Future<void> onTransitionCommitted(BoardTransitionContext context) async {
    final callback = callbackProvider();
    if (callback != null) {
      await callback(context.outcome);
    }
  }
}

/// Subscriber #3: Enqueues asynchronous mainline integration when a card reaches `done` ([D-1809], [D-1915]).
class MainlineIntegrationTransitionSubscriber
    implements BoardTransitionSubscriber {
  const MainlineIntegrationTransitionSubscriber({
    required this.integrator,
    required this.autoIntegrateEnabled,
    required this.isDisposed,
  });

  final BoardMainlineIntegrator integrator;
  final bool Function() autoIntegrateEnabled;
  final bool Function() isDisposed;

  @override
  Future<void> onTransitionCommitted(BoardTransitionContext context) async {
    if (!autoIntegrateEnabled() ||
        context.outcome.toState != BoardCardState.done ||
        isDisposed()) {
      return;
    }
    integrator.enqueue(
      context.outcome.card.cardId,
      triggeredBy:
          '${context.actorType.wireValue}:${WorkspaceTaskLedger.normalizeOptional(context.actorPersonaId) ?? context.actorType.wireValue}',
    );
  }
}

/// Subscriber #4: Enqueues autonomous EventBus dispatch on `ready`, rework `in_progress`,
/// `paused -> in_progress`, and `review` transitions ([D-1312], [D-1915], [D-2602]).
class AutoDispatchTransitionSubscriber implements BoardTransitionSubscriber {
  const AutoDispatchTransitionSubscriber({
    required this.hasActorSessionManager,
    required this.enqueueAutoDispatch,
    this.enqueueReviewDispatch,
    this.isCardReviewActive,
    this.isCardQueued,
  });

  final bool Function() hasActorSessionManager;
  final void Function(String cardId, {String? reworkComment})
      enqueueAutoDispatch;
  final void Function(String cardId)? enqueueReviewDispatch;
  final bool Function(String cardId)? isCardReviewActive;
  final bool Function(String cardId)? isCardQueued;

  @override
  Future<void> onTransitionCommitted(BoardTransitionContext context) async {
    if (!hasActorSessionManager()) {
      return;
    }
    final committed = context.outcome;
    final cardId = committed.card.cardId;
    if (committed.toState == BoardCardState.review) {
      final reviewerId = committed.card.reviewerPersonaId?.trim();
      if (reviewerId != null &&
          reviewerId.isNotEmpty &&
          committed.card.pendingInput == null &&
          !(isCardReviewActive?.call(cardId) ?? false) &&
          !(isCardQueued?.call(cardId) ?? false)) {
        enqueueReviewDispatch?.call(cardId);
      }
      return;
    }
    if (committed.card.assigneePersonaId == null) {
      return;
    }
    if (committed.toState == BoardCardState.ready) {
      enqueueAutoDispatch(cardId);
    } else if (committed.wasRework &&
        committed.toState == BoardCardState.inProgress) {
      enqueueAutoDispatch(
        cardId,
        reworkComment: context.comment,
      );
    } else if (committed.fromState == BoardCardState.paused &&
        committed.toState == BoardCardState.inProgress) {
      enqueueAutoDispatch(cardId);
    }
  }
}
