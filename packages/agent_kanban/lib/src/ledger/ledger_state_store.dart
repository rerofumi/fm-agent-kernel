import 'dart:io';

import 'package:path/path.dart' as p;

import '../core_deps.dart';
import '../domain/board_card.dart';
import '../store/board_card_store.dart';
import 'board_events.dart';

/// WorkspaceTaskLedger の単一 SSOT インメモリ状態・インデックス・Level 1 ロックを保有する状態ストア ([D-1913])。
class LedgerStateStore {
  LedgerStateStore({
    required this.agentHomeDir,
    required String initialDefaultTargetWorkspaceDir,
    required this.store,
    required this.repoLockRegistry,
    required this.jjExecutable,
    required this.clock,
    required this.onEmitEvent,
    required this.onCardStateChangedProvider,
    this.isCardActiveProbeProvider,
    this.resolvePubOffline = true,
    this.persistWorkspacesOnDispose = true,
    this.autoIntegrateOnDone = false,
    this.autoArchiveOnIntegrated = true,
    JjDriver? primaryJjDriver,
  }) : defaultTargetWorkspaceDir =
            p.normalize(p.absolute(initialDefaultTargetWorkspaceDir)) {
    final JjDriver resolvedPrimary = primaryJjDriver ??
        buildJjDriverForDirectory(
          defaultTargetWorkspaceDir,
          allowMissingJj: true,
        );
    this.primaryJjDriver = resolvedPrimary;

    final primaryIdRes =
        JjRepositoryIdentity.tryResolve(resolvedPrimary.workspaceHostRoot);
    if (primaryIdRes.ok) {
      _jjDriversByRepoKey.putIfAbsent(
        primaryIdRes.value!.canonicalStoreKey,
        () => resolvedPrimary,
      );
    }
  }

  final String? agentHomeDir;
  final BoardCardStore store;
  final JjRepositoryLockRegistry repoLockRegistry;
  final String jjExecutable;
  final DateTime Function() clock;
  final bool resolvePubOffline;
  final void Function(BoardEvent event) onEmitEvent;
  final bool persistWorkspacesOnDispose;
  final bool autoIntegrateOnDone;
  final bool autoArchiveOnIntegrated;
  final bool Function(String cardId)? Function()? isCardActiveProbeProvider;
  final void Function(BoardCard previous, BoardCard updated)? Function()
      onCardStateChangedProvider;

  /// Level 1 排他ミューテックス（公開せず [runTransaction] 経由でのみ操作）([D-1913])。
  final AsyncMutex _cardMutex = AsyncMutex();

  /// Single in-memory SSOT of immutable [BoardCard] records keyed by `cardId`.
  final Map<String, BoardCard> _cards = <String, BoardCard>{};

  /// Parent -> ordered direct child IDs adjacency index kept strictly synchronized with [_cards].
  final Map<String, List<String>> _childrenByParent = <String, List<String>>{};

  /// Transient runtime active PID per task/card for `StackedTaskNode.activePid` projection.
  final Map<String, Pid> activePidByTaskId = <String, Pid>{};

  final Map<String, JjDriver> _jjDriversByRepoKey = <String, JjDriver>{};

  int _cardSeq = 0;
  int _taskSeq = 0;

  String defaultTargetWorkspaceDir;
  late JjDriver primaryJjDriver;
  bool isRestored = false;

  /// Returns `true` when [cardId] is currently running according to the runtime probe.
  bool isCardActive(String cardId) =>
      isCardActiveProbeProvider?.call()?.call(cardId) == true;

  /// Unmodifiable snapshot of all in-memory cards.
  List<BoardCard> get cards => List<BoardCard>.unmodifiable(_cards.values);

  /// Top-level cards with no [BoardCard.parentTaskId].
  List<BoardCard> get rootCards => _cards.values
      .where((c) => c.parentTaskId == null)
      .toList(growable: false);

  /// Looks up a card in memory by [cardId].
  BoardCard? getCard(String cardId) => _cards[cardId];

  /// Returns `true` when [cardId] exists in memory.
  bool containsCard(String cardId) => _cards.containsKey(cardId);

  /// Looks up a card by its current `jj` [workingChangeId].
  BoardCard? findCardByWorkingChangeId(String changeId) {
    if (changeId.isEmpty) {
      return null;
    }
    for (final card in _cards.values) {
      if (card.workingChangeId == changeId) {
        return card;
      }
    }
    return null;
  }

  /// Direct child card IDs indexed under [parentCardId].
  List<String> childIdsOf(String parentCardId) {
    final ids = _childrenByParent[parentCardId];
    if (ids == null || ids.isEmpty) {
      return const <String>[];
    }
    return List<String>.unmodifiable(ids);
  }

  /// Generates the next unused sequential Kanban card ID (`card_01`, `card_02`, ...).
  String nextCardId() {
    String candidate;
    do {
      _cardSeq += 1;
      candidate = 'card_${_cardSeq.toString().padLeft(2, '0')}';
    } while (_cards.containsKey(candidate));
    return candidate;
  }

  /// Generates the next unused sequential legacy stacked task ID (`task_01`, `task_02`, ...).
  String nextLegacyTaskId() {
    String candidate;
    do {
      _taskSeq += 1;
      candidate = 'task_${_taskSeq.toString().padLeft(2, '0')}';
    } while (_cards.containsKey(candidate));
    return candidate;
  }

  /// Advances internal sequence counters past [cardId] when matching `card_NN` or `task_NN`.
  void absorbCardSeq(String cardId) {
    final cardMatch = RegExp(r'^card_(\d+)$').firstMatch(cardId);
    if (cardMatch != null) {
      final n = int.tryParse(cardMatch.group(1)!);
      if (n != null && n > _cardSeq) {
        _cardSeq = n;
      }
    }
    final taskMatch = RegExp(r'^task_(\d+)$').firstMatch(cardId);
    if (taskMatch != null) {
      final n = int.tryParse(taskMatch.group(1)!);
      if (n != null && n > _taskSeq) {
        _taskSeq = n;
      }
    }
  }

  /// Returns the cached [JjDriver] for [identity], sharing [repoLockRegistry]'s mutex.
  JjDriver jjDriverForRepo(JjRepositoryIdentity identity) {
    return _jjDriversByRepoKey.putIfAbsent(identity.canonicalStoreKey, () {
      return JjDriver.forWorkspace(
        identity.workspaceRoot,
        jjExecutable: jjExecutable,
        lockRegistry: repoLockRegistry,
      );
    });
  }

  /// Resolves the [JjDriver] backing [card.targetWorkspaceDir], or `null` if unavailable.
  JjDriver? jjDriverForCard(BoardCard card) {
    if (card.targetWorkspaceDir.trim().isEmpty) {
      return null;
    }
    final res = JjRepositoryIdentity.tryResolve(card.targetWorkspaceDir);
    if (!res.ok) {
      return null;
    }
    return jjDriverForRepo(res.value!);
  }

  /// Resolves the [JjDriver] backing [card], falling back to [primaryJjDriver].
  JjDriver jjDriverForCardOrPrimary(BoardCard card) {
    return jjDriverForCard(card) ?? primaryJjDriver;
  }

  /// Builds or resolves a [JjDriver] for [dirPath].
  JjDriver buildJjDriverForDirectory(
    String dirPath, {
    bool allowMissingJj = false,
  }) {
    final identityRes = JjRepositoryIdentity.tryResolve(dirPath);
    if (identityRes.ok) {
      return jjDriverForRepo(identityRes.value!);
    }
    if (!allowMissingJj) {
      throw StateError(
        'Cannot build JjDriver for non-jj directory "$dirPath": ${identityRes.error}',
      );
    }
    return JjDriver.forWorkspace(
      dirPath,
      jjExecutable: jjExecutable,
    );
  }

  /// Computes the default initial `sortOrder` for a new card (`top` or `bottom`).
  int computeInitialSortOrderLocked({String? position}) {
    if (_cards.isEmpty) {
      return 10;
    }
    if (position != null && position.trim().toLowerCase() == 'top') {
      var minOrder = _cards.values.first.sortOrder;
      for (final c in _cards.values) {
        if (c.sortOrder < minOrder) {
          minOrder = c.sortOrder;
        }
      }
      return minOrder - 10;
    }
    var maxOrder = _cards.values.first.sortOrder;
    for (final c in _cards.values) {
      if (c.sortOrder > maxOrder) {
        maxOrder = c.sortOrder;
      }
    }
    return maxOrder + 10;
  }

  /// Unit of Work トランザクション実行エントリポイント ([D-1913])。
  ///
  /// Level 1 `_cardMutex` を取得して [action] を実行し、ロック解放後に
  /// コミット済みイベントと状態遷移コールバックを FIFO 順で配信する。
  Future<R> runTransaction<R>(
    Future<R> Function(LedgerTransaction tx) action,
  ) async {
    final tx = LedgerTransaction._(this);
    try {
      return await _cardMutex.synchronized(() => action(tx));
    } finally {
      for (final event in tx._committedEvents) {
        try {
          onEmitEvent(event);
        } catch (err) {
          stderr.writeln(
            '[LedgerStateStore] onEmitEvent listener threw: $err',
          );
        }
      }
      final stateHook = onCardStateChangedProvider();
      if (stateHook != null) {
        for (final transition in tx._committedTransitions) {
          try {
            stateHook(transition.previous, transition.updated);
          } catch (err) {
            stderr.writeln(
              '[LedgerStateStore] onCardStateChanged listener threw: $err',
            );
          }
        }
      }
    }
  }

  void _putCardInternal(BoardCard card, {bool indexParentEdge = true}) {
    final previous = _cards[card.cardId];
    _cards[card.cardId] = card;
    if (previous != null) {
      if (previous.parentTaskId != card.parentTaskId) {
        if (previous.parentTaskId != null) {
          _childrenByParent[previous.parentTaskId!]?.remove(card.cardId);
        }
        if (indexParentEdge && card.parentTaskId != null) {
          final children = _childrenByParent[card.parentTaskId!] ??= <String>[];
          if (!children.contains(card.cardId)) {
            children.add(card.cardId);
          }
        }
      }
    } else if (indexParentEdge && card.parentTaskId != null) {
      final children = _childrenByParent[card.parentTaskId!] ??= <String>[];
      if (!children.contains(card.cardId)) {
        children.add(card.cardId);
      }
    }
  }

  void _removeCardFromIndexInternal(String cardId) {
    final removed = _cards.remove(cardId);
    _childrenByParent.remove(cardId);
    activePidByTaskId.remove(cardId);
    if (removed != null && removed.parentTaskId != null) {
      _childrenByParent[removed.parentTaskId!]?.remove(cardId);
    }
  }

  void _clearIndexInternal() {
    _cards.clear();
    _childrenByParent.clear();
    activePidByTaskId.clear();
  }

  void _rebuildParentEdgesInternal() {
    _childrenByParent.clear();
    for (final card in _cards.values) {
      final parentId = card.parentTaskId;
      if (parentId != null && _cards.containsKey(parentId)) {
        final children = _childrenByParent[parentId] ??= <String>[];
        if (!children.contains(card.cardId)) {
          children.add(card.cardId);
        }
      }
    }
  }
}

/// Level 1 `_cardMutex` 保持中のみ有効な Unit of Work コンテキスト ([D-1913])。
class LedgerTransaction {
  LedgerTransaction._(this._store);

  final LedgerStateStore _store;
  final List<BoardEvent> _committedEvents = <BoardEvent>[];
  final List<({BoardCard previous, BoardCard updated})> _committedTransitions =
      <({BoardCard previous, BoardCard updated})>[];

  /// `store.save(candidate)` 成功後にのみ `_cards` と `_childrenByParent` をアトミック更新する。
  ///
  /// [suppressStateChangeHook] が `true` の場合（起動時 `in_progress -> paused` 降格等）、
  /// `onCardStateChanged` キューへの積みを抑止する ([D-1406] 互換)。
  Future<SyscallResult<BoardCard>> saveCard(
    BoardCard candidate, {
    bool indexParentEdge = true,
    bool suppressStateChangeHook = false,
    BoardEvent? eventOnCommit,
    BoardEvent Function(BoardCard saved)? buildEventOnCommit,
  }) async {
    final previous = _store._cards[candidate.cardId];
    final saveRes = await _store.store.save(candidate);
    if (!saveRes.ok || saveRes.value == null) {
      return saveRes;
    }
    final saved = saveRes.value!;
    _store._putCardInternal(saved, indexParentEdge: indexParentEdge);
    _store.absorbCardSeq(saved.cardId);

    if (eventOnCommit != null) {
      _committedEvents.add(eventOnCommit);
    } else if (buildEventOnCommit != null) {
      _committedEvents.add(buildEventOnCommit(saved));
    }

    if (!suppressStateChangeHook &&
        previous != null &&
        previous.state != saved.state) {
      _committedTransitions.add((previous: previous, updated: saved));
    }
    return SyscallResult<BoardCard>.success(saved);
  }

  /// `store.delete(cardId)` 成功後にのみ `_cards` / `_childrenByParent` / `activePidByTaskId` から除去する。
  Future<SyscallResult<bool>> deleteCardRecord(
    String cardId, {
    BoardEvent? eventOnCommit,
  }) async {
    final delRes = await _store.store.delete(cardId);
    if (!delRes.ok) {
      return delRes;
    }
    _store._removeCardFromIndexInternal(cardId);
    if (eventOnCommit != null) {
      _committedEvents.add(eventOnCommit);
    }
    return delRes;
  }

  /// `restoreAndReconcile` 専用のインメモリ全クリア（`_cardMutex` 保持中のみ許可）。
  void resetIndexForRestore() {
    _store._clearIndexInternal();
  }

  /// `restoreAndReconcile` 専用のインメモリ登録（ディスクから読み込んだ確定済みカード）。
  void putRestoredCardInMemory(BoardCard card, {bool indexParentEdge = true}) {
    _store._putCardInternal(card, indexParentEdge: indexParentEdge);
    _store.absorbCardSeq(card.cardId);
  }

  /// `restoreAndReconcile` 専用の親子エッジ再構築。
  void rebuildParentEdgesAfterTopologicalLoad() {
    _store._rebuildParentEdgesInternal();
  }

  /// コミット確定済みの操作に対するイベントをロック解放後配信キューへ追加する。
  void emit(BoardEvent event) {
    _committedEvents.add(event);
  }

  /// コミット確定済みの操作に対する複数イベントをロック解放後配信キューへ追加する。
  void emitAll(Iterable<BoardEvent> events) {
    _committedEvents.addAll(events);
  }
}
