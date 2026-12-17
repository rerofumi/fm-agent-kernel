import 'dart:collection';

import 'package:agent_domain/agent_domain.dart';
import 'package:agent_kernel/agent_kernel.dart';

import 'ledger_state_store.dart';

/// Pure DAG inspection and cycle/dependency resolution over [LedgerStateStore] ([D-1914]).
class BoardDagInspector {
  const BoardDagInspector(this._stateStore);

  final LedgerStateStore _stateStore;

  /// Direct child cards of [parentCardId].
  List<BoardCard> childrenOf(String parentCardId) {
    final ids = _stateStore.childIdsOf(parentCardId);
    if (ids.isEmpty) {
      return const <BoardCard>[];
    }
    return ids
        .map(_stateStore.getCard)
        .whereType<BoardCard>()
        .toList(growable: false);
  }

  /// Returns `true` when [cardId] has any direct children in the DAG.
  bool hasDescendants(String cardId) {
    if (_stateStore.childIdsOf(cardId).isNotEmpty) {
      return true;
    }
    return _stateStore.cards.any((c) => c.parentTaskId == cardId);
  }

  /// Returns `true` when [cardId] has any descendant whose isolated workspace
  /// is still unarchived (or whose state is not yet `done`) ([D-1816]).
  bool hasUnarchivedDescendantsLocked(String cardId) {
    final visited = <String>{cardId};
    final queue = Queue<String>()..add(cardId);
    final allCards = _stateStore.cards;
    while (queue.isNotEmpty) {
      final current = queue.removeFirst();
      final childIds = <String>{
        ..._stateStore.childIdsOf(current),
        for (final c in allCards)
          if (c.parentTaskId == current) c.cardId,
      };
      for (final childId in childIds) {
        if (!visited.add(childId)) {
          continue;
        }
        final child = _stateStore.getCard(childId);
        if (child == null) {
          continue;
        }
        if (!child.workspaceArchived || child.state != BoardCardState.done) {
          return true;
        }
        queue.add(childId);
      }
    }
    return false;
  }

  /// Returns whether [dep] has satisfied all completion & mainline integration
  /// criteria required before downstream dependent cards may start ([D-1812]).
  bool isDependencySatisfiedLocked(BoardCard dep) {
    if (dep.state != BoardCardState.done) {
      return false;
    }
    if (_stateStore.autoIntegrateOnDone) {
      if (!dep.integrationStatus.isSatisfiedForDependency) {
        return false;
      }
      final header = dep.parseAoDevHeader();
      if (header != null &&
          header.isAcceptance &&
          (dep.finalizerCommitId == null ||
              dep.finalizerCommitId!.trim().isEmpty)) {
        return false;
      }
    }
    return true;
  }

  /// Returns unmet dependency card IDs for [cardId] in deterministic order ([D-1812]).
  List<String> unmetDependencyCardIds(String cardId) {
    final card = _stateStore.getCard(cardId);
    if (card == null) {
      return const <String>[];
    }
    return unmetDependencyCardIdsLocked(card);
  }

  /// Returns unmet dependency card IDs for [card] ([D-1812]).
  List<String> unmetDependencyCardIdsLocked(BoardCard card) {
    if (card.dependsOnCardIds.isEmpty) {
      return const <String>[];
    }
    final unmet = <String>[];
    for (final depId in card.dependsOnCardIds) {
      final dep = _stateStore.getCard(depId);
      if (dep == null || !isDependencySatisfiedLocked(dep)) {
        unmet.add(depId);
      }
    }
    return List<String>.unmodifiable(unmet);
  }

  /// Returns all descendant cards of [rootCardId] in BFS topological order
  /// (children -> grandchildren -> ...).
  List<BoardCard> descendantsInTopologicalOrder(String rootCardId) {
    if (!_stateStore.containsCard(rootCardId)) {
      return const <BoardCard>[];
    }
    final result = <BoardCard>[];
    final visited = <String>{rootCardId};
    final queue = Queue<String>()..add(rootCardId);

    while (queue.isNotEmpty) {
      final currentId = queue.removeFirst();
      final childIds = _stateStore.childIdsOf(currentId);
      if (childIds.isEmpty) {
        continue;
      }
      for (final childId in childIds) {
        if (visited.add(childId)) {
          final childCard = _stateStore.getCard(childId);
          if (childCard != null) {
            result.add(childCard);
            queue.add(childId);
          }
        }
      }
    }
    return List<BoardCard>.unmodifiable(result);
  }

  /// Returns `true` if attaching [candidateId] under [parentId] would create a parent cycle.
  bool wouldCreateParentCycle(String candidateId, String parentId) {
    String? cursor = parentId;
    final visited = <String>{};
    while (cursor != null) {
      if (cursor == candidateId) {
        return true;
      }
      if (!visited.add(cursor)) {
        return true;
      }
      cursor = _stateStore.getCard(cursor)?.parentTaskId;
    }
    return false;
  }

  /// Checks that [cardId] has no direct descendants before removal.
  SyscallError? checkNoDescendants(String cardId) {
    final childIds = <String>{
      ..._stateStore.childIdsOf(cardId),
      for (final c in _stateStore.cards)
        if (c.parentTaskId == cardId) c.cardId,
    };
    if (childIds.isNotEmpty) {
      return SyscallError(
        code: SyscallErrorCode.econflict,
        reason: 'TASK_HAS_DESCENDANTS',
        message:
            'Cannot remove card "$cardId" while child cards exist: ${childIds.join(', ')}.',
        recoverable: true,
      );
    }
    return null;
  }

  /// Orders [targetIds] so that within the batch, child cards and dependent cards come
  /// before their parent cards and prerequisite cards.
  List<String> orderCardIdsForBatchDeletion(List<String> targetIds) {
    final targetSet = targetIds.toSet();
    final visited = <String>{};
    final visiting = <String>{};
    final ordered = <String>[];

    // Edges: prereq/parent -> child/dependent (we want child/dependent deleted first).
    final mustDeleteBefore = <String, List<String>>{
      for (final id in targetIds) id: <String>[],
    };
    for (final id in targetIds) {
      final card = _stateStore.getCard(id);
      if (card == null) continue;
      final parentId = card.parentTaskId;
      if (parentId != null && targetSet.contains(parentId) && parentId != id) {
        mustDeleteBefore[parentId]!.add(id);
      }
      for (final depId in card.dependsOnCardIds) {
        if (targetSet.contains(depId) && depId != id) {
          mustDeleteBefore[depId]!.add(id);
        }
      }
    }

    void dfs(String id) {
      if (visited.contains(id) || visiting.contains(id)) {
        return;
      }
      visiting.add(id);
      for (final childOrDependent
          in mustDeleteBefore[id] ?? const <String>[]) {
        dfs(childOrDependent);
      }
      visiting.remove(id);
      visited.add(id);
      ordered.add(id);
    }

    for (final id in targetIds) {
      dfs(id);
    }
    return ordered;
  }

  /// Normalizes and validates raw dependency card IDs with duplicate removal.
  static SyscallResult<List<String>> normalizeDependencyIds(
    Iterable<String> rawIds,
  ) {
    final result = <String>[];
    final seen = <String>{};
    for (final raw in rawIds) {
      final trimmed = raw.trim();
      final err = BoardCard.validateCardId(trimmed);
      if (err != null) {
        return SyscallResult<List<String>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_DEPENDENCY_CARD_ID',
            message:
                'Invalid dependency cardId "$raw": must match [a-zA-Z0-9_-]{1,48}.',
            recoverable: true,
          ),
        );
      }
      if (seen.add(trimmed)) {
        result.add(trimmed);
      }
    }
    return SyscallResult<List<String>>.success(result);
  }

  /// 3-color DFS (`0` unvisited / `1` visiting / `2` visited) cycle detector ([D-1811]).
  static SyscallError? detectDependencyCycle({
    required Map<String, List<String>> adjacency,
    required Iterable<String> rootIds,
  }) {
    final color = <String, int>{};
    final stack = <String>[];

    SyscallError? dfs(String node) {
      color[node] = 1;
      stack.add(node);
      final neighbors = adjacency[node] ?? const <String>[];
      for (final next in neighbors) {
        final c = color[next] ?? 0;
        if (c == 1) {
          final startIdx = stack.indexOf(next);
          final cyclePath = <String>[
            ...(startIdx >= 0 ? stack.sublist(startIdx) : stack),
            next,
          ];
          return SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'DEPENDENCY_CYCLE_DETECTED',
            message: 'Dependency cycle detected: ${cyclePath.join(' -> ')}.',
            recoverable: true,
            details: <String, dynamic>{'cyclePath': cyclePath},
          );
        }
        if (c == 0) {
          final err = dfs(next);
          if (err != null) {
            return err;
          }
        }
      }
      stack.removeLast();
      color[node] = 2;
      return null;
    }

    for (final id in rootIds) {
      if ((color[id] ?? 0) == 0) {
        final err = dfs(id);
        if (err != null) {
          return err;
        }
      }
    }
    return null;
  }
}
