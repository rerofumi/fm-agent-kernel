import 'dart:async';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import 'plan_status_mainline_finalizer.dart';
import 'workspace_task_ledger.dart';

class _IntegrationJob {
  _IntegrationJob({
    required this.cardId,
    required this.triggeredBy,
    required this.seq,
    required this.completer,
  });

  final String cardId;
  final String triggeredBy;
  final int seq;
  final Completer<SyscallResult<BoardCard>> completer;
}

class _RepoIntegrationQueue {
  bool active = false;
  String? activeCardId;
  Future<void>? activeFuture;
  final List<_IntegrationJob> pending = <_IntegrationJob>[];
}

/// Asynchronous per-repository priority FIFO orchestrator integrating completed (`done`)
/// Kanban card changes back into mainline (`[D-1809]`, `[D-1810]`).
///
/// Guarantees:
/// - Single active integration per `.jj/repo` (`canonicalStoreKey`) with deterministic
///   priority ordering: parent-before-child -> `Kind` (`plan` < normal/`wp` < `acceptance`) -> FIFO.
/// - Layer 1 in-memory deduplication (`_inFlightOrQueued`), paired with Layer 2 ledger metadata
///   and Layer 3 VCS revset ancestor checks.
/// - Zero automatic retries on conflict/failure (`BoardActorType.system` escalation only).
class BoardMainlineIntegrator {
  BoardMainlineIntegrator({
    required this.ledger,
    required this.finalizer,
    required this.isDisposed,
    required this.autoArchiveEnabled,
    required this.onEmitEvent,
    required this.onAutoDispatchPromotedCard,
  });

  final WorkspaceTaskLedger ledger;
  final PlanStatusMainlineFinalizer finalizer;
  final bool Function() isDisposed;
  final bool Function() autoArchiveEnabled;
  final void Function(BoardEvent event) onEmitEvent;
  final void Function(String cardId) onAutoDispatchPromotedCard;

  final Map<String, _RepoIntegrationQueue> _queuesByRepoKey =
      <String, _RepoIntegrationQueue>{};
  final Map<String, Future<SyscallResult<BoardCard>>> _inFlightOrQueued =
      <String, Future<SyscallResult<BoardCard>>>{};
  final List<Completer<void>> _idleWaiters = <Completer<void>>[];

  int _seq = 0;
  bool _stopping = false;

  /// Number of repositories currently executing an active mainline integration.
  int get activeCount {
    var count = 0;
    for (final q in _queuesByRepoKey.values) {
      if (q.active) {
        count += 1;
      }
    }
    return count;
  }

  /// Number of integration jobs currently waiting in per-repository FIFO queues.
  int get queuedCount {
    var count = 0;
    for (final q in _queuesByRepoKey.values) {
      count += q.pending.length;
    }
    return count;
  }

  /// Whether zero integrations are active and zero are queued.
  bool get isIdle =>
      activeCount == 0 && queuedCount == 0 && _inFlightOrQueued.isEmpty;

  /// Deterministically waits until all active and queued integrations settle.
  Future<void> waitForIdle({Duration? timeout}) {
    Future<void> drain() async {
      while (true) {
        if (!isIdle) {
          final waiter = Completer<void>();
          _idleWaiters.add(waiter);
          await waiter.future;
        }
        await Future<void>.delayed(Duration.zero);
        if (isIdle) {
          return;
        }
      }
    }

    final future = drain();
    return timeout != null ? future.timeout(timeout) : future;
  }

  /// Fire-and-forget enqueue triggered after `transitionCard(toState: done)` unlocks.
  void enqueue(
    String cardId, {
    String triggeredBy = 'system:auto_integrator',
  }) {
    unawaited(
      enqueueAndWait(cardId, triggeredBy: triggeredBy).then<void>(
        (_) {},
        onError: (Object _, StackTrace _) {},
      ),
    );
  }

  /// Enqueues [cardId] (or joins its already queued/active future) and awaits its result.
  Future<SyscallResult<BoardCard>> enqueueAndWait(
    String cardId, {
    String triggeredBy = 'system:auto_integrator',
  }) {
    if (_stopping || isDisposed()) {
      return Future<SyscallResult<BoardCard>>.value(
        const SyscallResult<BoardCard>.failure(
          SyscallError(
            code: SyscallErrorCode.ecancelled,
            reason: 'COORDINATOR_DISPOSED',
            message: 'BoardCoordinator has been disposed.',
            recoverable: false,
          ),
        ),
      );
    }

    // Layer 1 idempotency: coalesce duplicate enqueues for the same cardId.
    final existing = _inFlightOrQueued[cardId];
    if (existing != null) {
      return existing;
    }

    final card = ledger.getCard(cardId);
    if (card == null) {
      return Future<SyscallResult<BoardCard>>.value(
        SyscallResult<BoardCard>.failure(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'CARD_NOT_FOUND',
            message: 'Board card "$cardId" was not found.',
            recoverable: true,
          ),
        ),
      );
    }

    final repoKey = _canonicalRepoKey(card.targetWorkspaceDir);
    final queue = _queuesByRepoKey.putIfAbsent(
      repoKey,
      _RepoIntegrationQueue.new,
    );
    final job = _IntegrationJob(
      cardId: cardId,
      triggeredBy: triggeredBy,
      seq: ++_seq,
      completer: Completer<SyscallResult<BoardCard>>(),
    );
    final future = job.completer.future;
    _inFlightOrQueued[cardId] = future;
    future.whenComplete(() {
      if (identical(_inFlightOrQueued[cardId], future)) {
        _inFlightOrQueued.remove(cardId);
      }
      _notifyIdleIfNeeded();
    });

    queue.pending.add(job);
    unawaited(_pumpRepoQueue(repoKey));
    return future;
  }

  /// Stops accepting/starting new integrations, cancels unstarted queued jobs,
  /// and drains any active integration before returning.
  Future<void> dispose() async {
    _stopping = true;
    final activeFutures = <Future<void>>[];
    for (final queue in _queuesByRepoKey.values) {
      for (final job in queue.pending) {
        if (!job.completer.isCompleted) {
          job.completer.complete(
            const SyscallResult<BoardCard>.failure(
              SyscallError(
                code: SyscallErrorCode.ecancelled,
                reason: 'COORDINATOR_DISPOSED',
                message: 'BoardCoordinator was disposed before integration started.',
                recoverable: false,
              ),
            ),
          );
        }
      }
      queue.pending.clear();
      if (queue.activeFuture != null) {
        activeFutures.add(queue.activeFuture!);
      }
    }
    if (activeFutures.isNotEmpty) {
      await Future.wait<void>(activeFutures);
    }
    _notifyIdleIfNeeded();
  }

  Future<void> _pumpRepoQueue(String repoKey) async {
    final queue = _queuesByRepoKey[repoKey];
    if (queue == null ||
        queue.active ||
        queue.pending.isEmpty ||
        _stopping ||
        isDisposed()) {
      _notifyIdleIfNeeded();
      return;
    }

    final nextJob = _removeNextJob(queue.pending);
    queue.active = true;
    queue.activeCardId = nextJob.cardId;
    final future = _runJob(repoKey, queue, nextJob);
    queue.activeFuture = future;
    await future;
  }

  Future<void> _runJob(
    String repoKey,
    _RepoIntegrationQueue queue,
    _IntegrationJob job,
  ) async {
    try {
      final prep = await ledger.beginCardIntegration(
        job.cardId,
        triggeredBy: job.triggeredBy,
        autoArchiveOnIntegrated: autoArchiveEnabled(),
      );
      for (final event in prep.events) {
        onEmitEvent(event);
      }

      if (!prep.shouldIntegrate) {
        if (!job.completer.isCompleted) {
          if (prep.alreadySatisfied && prep.card != null) {
            job.completer.complete(SyscallResult<BoardCard>.success(prep.card!));
          } else {
            job.completer.complete(
              SyscallResult<BoardCard>.failure(
                SyscallError(
                  code: SyscallErrorCode.econflict,
                  reason: 'CARD_NOT_ELIGIBLE_FOR_INTEGRATION',
                  message:
                      'Card "${job.cardId}" is not in an integrable "done" state.',
                  recoverable: true,
                ),
              ),
            );
          }
        }
        return;
      }

      final execOut = await ledger.performCardMainlineIntegration(
        job.cardId,
        triggeredBy: job.triggeredBy,
        finalizer: finalizer,
        autoArchiveOnIntegrated: autoArchiveEnabled(),
      );

      if (!_stopping && !isDisposed()) {
        for (final promotedId in execOut.promotedCardIdsForDispatch) {
          onAutoDispatchPromotedCard(promotedId);
        }
      }

      if (!job.completer.isCompleted) {
        job.completer.complete(execOut.result);
      }
    } on Object catch (e, st) {
      if (!job.completer.isCompleted) {
        final topFrame = st.toString().split('\n').take(3).join(' | ');
        job.completer.complete(
          SyscallResult<BoardCard>.failure(
            SyscallError(
              code: SyscallErrorCode.eio,
              reason: PendingInputPrompt.reasonMainlineIntegrationFailed,
              message:
                  'Unexpected error integrating card "${job.cardId}": $e ($topFrame)',
              recoverable: true,
            ),
          ),
        );
      }
    } finally {
      queue.active = false;
      queue.activeCardId = null;
      queue.activeFuture = null;
      if (!_stopping && !isDisposed() && queue.pending.isNotEmpty) {
        unawaited(_pumpRepoQueue(repoKey));
      } else {
        if (queue.pending.isEmpty) {
          _queuesByRepoKey.remove(repoKey);
        }
        _notifyIdleIfNeeded();
      }
    }
  }

  _IntegrationJob _removeNextJob(List<_IntegrationJob> pending) {
    if (pending.length == 1) {
      return pending.removeAt(0);
    }

    final pendingIds = <String>{for (final j in pending) j.cardId};
    final eligible = <_IntegrationJob>[];
    for (final job in pending) {
      if (!_hasAncestorInSet(job.cardId, pendingIds)) {
        eligible.add(job);
      }
    }
    final candidates = eligible.isNotEmpty ? eligible : pending;
    candidates.sort((a, b) {
      final cardA = ledger.getCard(a.cardId);
      final cardB = ledger.getCard(b.cardId);
      final rankCmp = _kindRank(cardA).compareTo(_kindRank(cardB));
      if (rankCmp != 0) {
        return rankCmp;
      }
      final seqCmp = a.seq.compareTo(b.seq);
      if (seqCmp != 0) {
        return seqCmp;
      }
      if (cardA != null && cardB != null) {
        return BoardCard.comparePriority(cardA, cardB);
      }
      return a.cardId.compareTo(b.cardId);
    });

    final chosen = candidates.first;
    pending.remove(chosen);
    return chosen;
  }

  bool _hasAncestorInSet(String cardId, Set<String> candidateSet) {
    final visited = <String>{cardId};
    var cursor = ledger.getCard(cardId)?.parentTaskId;
    while (cursor != null && cursor.isNotEmpty) {
      if (candidateSet.contains(cursor)) {
        return true;
      }
      if (!visited.add(cursor)) {
        return false;
      }
      cursor = ledger.getCard(cursor)?.parentTaskId;
    }
    return false;
  }

  static int _kindRank(BoardCard? card) {
    final kind = card?.parseAoDevHeader()?.kind;
    return switch (kind) {
      'plan' => 0,
      'acceptance' => 2,
      _ => 1,
    };
  }

  String _canonicalRepoKey(String rawDir) {
    final effective = rawDir.trim().isNotEmpty
        ? rawDir.trim()
        : ledger.defaultTargetWorkspaceDir;
    final idRes = JjRepositoryIdentity.tryResolve(effective);
    if (idRes.ok) {
      return idRes.value!.canonicalStoreKey;
    }
    final norm = p.normalize(p.absolute(effective));
    return Platform.isWindows ? norm.toLowerCase() : norm;
  }

  void _notifyIdleIfNeeded() {
    if (!isIdle && !_stopping && !isDisposed()) {
      return;
    }
    if (_idleWaiters.isEmpty) {
      return;
    }
    final waiters = List<Completer<void>>.from(_idleWaiters);
    _idleWaiters.clear();
    for (final waiter in waiters) {
      if (!waiter.isCompleted) {
        waiter.complete();
      }
    }
  }
}
