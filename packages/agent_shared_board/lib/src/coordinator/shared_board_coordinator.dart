import 'dart:async';

import 'package:agent_drivers/agent_drivers.dart' show AsyncMutex;
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart' show WorkspaceScopedRegistry;
import 'package:path/path.dart' as p;

import '../domain/shared_board_document.dart';
import '../store/shared_board_store.dart';

/// Event kinds emitted by [SharedBoardCoordinator] after persistence succeeds
/// and Level 1 `_boardMutex` is released ([D-1404], [D-2304]).
enum SharedBoardEventKind {
  boardCreated('board_created'),
  boardUpdated('board_updated'),
  boardCleared('board_cleared'),
  boardActivated('board_activated'),
  boardDeleted('board_deleted');

  const SharedBoardEventKind(this.wireValue);

  final String wireValue;
}

/// Real-time notification payload for `_fm_agent_os/shared_board_event` ([D-1404], [D-2304]).
class SharedBoardEvent {
  const SharedBoardEvent({
    required this.kind,
    required this.agentHomeDir,
    required this.activeBoardId,
    this.board,
    required this.actorType,
    required this.actorId,
    required this.timestampUtc,
  });

  final SharedBoardEventKind kind;
  final String agentHomeDir;
  final String? activeBoardId;
  final SharedBoardDocument? board;
  final String actorType;
  final String actorId;
  final String timestampUtc;

  String get eventKind => kind.wireValue;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'eventKind': kind.wireValue,
        'agentHomeDir': agentHomeDir,
        'activeBoardId': activeBoardId,
        'board': board?.toJson(),
        'actorType': actorType,
        'actorId': actorId,
        'timestampUtc': timestampUtc,
      };
}

/// Daemon-wide registry sharing one [SharedBoardCoordinator] (and its single Level 1
/// `_boardMutex`) per normalized Bot Home directory ([D-1404], [D-2306]).
class SharedBoardCoordinatorRegistry {
  SharedBoardCoordinatorRegistry({
    SecretRedactor? redactor,
    DateTime Function()? clock,
  })  : redactor = redactor ?? SecretRedactor(),
        _clock = clock ?? DateTime.now;

  final SecretRedactor redactor;
  final DateTime Function() _clock;

  final WorkspaceScopedRegistry<SharedBoardCoordinator> _registry =
      WorkspaceScopedRegistry<SharedBoardCoordinator>();

  static String homeKey(String agentHomeDir) =>
      WorkspaceScopedRegistry.normalizePathKey(agentHomeDir);

  SharedBoardCoordinator getOrCreate({
    required String agentHomeDir,
    void Function(SharedBoardEvent event)? onEvent,
  }) {
    final normalized = p.normalize(p.absolute(agentHomeDir.trim()));
    final key = homeKey(normalized);
    return _registry.getOrCreate(
      key,
      () => SharedBoardCoordinator(
        agentHomeDir: normalized,
        redactor: redactor,
        clock: _clock,
        onEvent: onEvent,
      ),
      onAccess: (coordinator) {
        if (onEvent != null) {
          coordinator.onEvent = onEvent;
        }
      },
    );
  }

  SharedBoardCoordinator? getExisting(String agentHomeDir) {
    final trimmed = agentHomeDir.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    return _registry.getExisting(homeKey(trimmed));
  }

  List<SharedBoardCoordinator> get allCoordinators => _registry.values;

  Future<void> disposeAll() =>
      _registry.disposeAll((coordinator) => coordinator.dispose());
}

/// Level 1 mutex-serialized coordinator for Bot-home collaborative Markdown boards
/// (`<botHome>/shared_boards/*.md`, `_active.json`) ([D-1404], [D-2304]).
///
/// Guarantees persistence-before-notification and strictly releases `_boardMutex`
/// before broadcasting [SharedBoardEvent].
class SharedBoardCoordinator {
  SharedBoardCoordinator({
    required String agentHomeDir,
    SharedBoardStore? store,
    SecretRedactor? redactor,
    DateTime Function()? clock,
    this.onEvent,
  })  : agentHomeDir = p.normalize(p.absolute(agentHomeDir.trim())),
        _clock = clock ?? DateTime.now,
        store = store ??
            SharedBoardStore(
              agentHomeDir: p.normalize(p.absolute(agentHomeDir.trim())),
              redactor: redactor,
              clock: clock,
            );

  static const String defaultBoardId = 'default_notes';
  static const String defaultBoardTitle = 'Shared Notes';

  final String agentHomeDir;
  final SharedBoardStore store;
  final DateTime Function() _clock;

  /// Optional synchronous listener invoked after `_boardMutex` is released.
  void Function(SharedBoardEvent event)? onEvent;

  /// Level 1 shared-board mutex (independent from `WorkspaceTaskLedger._cardMutex`).
  final AsyncMutex _boardMutex = AsyncMutex();
  final StreamController<SharedBoardEvent> _eventController =
      StreamController<SharedBoardEvent>.broadcast();
  bool _disposed = false;

  /// Broadcast stream of shared board lifecycle events.
  Stream<SharedBoardEvent> get events => _eventController.stream;

  /// Lists all valid shared boards (sorted by `updatedAtUtc` descending) and the active board ID.
  Future<({String? activeBoardId, List<SharedBoardDocument> boards})>
      listBoards() {
    return _boardMutex.synchronized(() async {
      final boards = await store.listAll();
      final activeId = await store.getActiveBoardId(cachedBoards: boards);
      return (activeBoardId: activeId, boards: boards);
    });
  }

  /// Loads [boardId] (or the current active board when omitted).
  Future<SyscallResult<SharedBoardDocument>> getBoard({String? boardId}) {
    return _boardMutex.synchronized(() async {
      final trimmed = boardId?.trim();
      String? targetId;
      if (trimmed != null && trimmed.isNotEmpty) {
        final idErr = SharedBoardDocument.validateBoardId(trimmed);
        if (idErr != null) {
          return SyscallResult<SharedBoardDocument>.failure(idErr);
        }
        targetId = trimmed;
      } else {
        targetId = await store.getActiveBoardId();
        if (targetId == null) {
          return const SyscallResult<SharedBoardDocument>.failure(
            SyscallError(
              code: SyscallErrorCode.enoent,
              reason: 'SHARED_BOARD_NOT_FOUND',
              message: 'No active shared board exists yet.',
              recoverable: true,
            ),
          );
        }
      }
      return store.load(targetId);
    });
  }

  /// Creates or updates a shared board with full [contentMarkdown] replacement.
  Future<
      SyscallResult<
          ({
            SharedBoardDocument board,
            String? activeBoardId,
            bool created,
          })>> saveBoard({
    String? boardId,
    String? title,
    required String contentMarkdown,
    bool setActive = true,
    String actorType = 'human',
    String actorId = 'human',
  }) async {
    return _mutateBoard(
      mode: 'overwrite',
      boardId: boardId,
      title: title,
      content: contentMarkdown,
      setActive: setActive,
      actorType: actorType,
      actorId: actorId,
    );
  }

  /// Applies a structured write operation (`overwrite`, `append`, `prepend`, `replace_text`, `clear`).
  Future<
      SyscallResult<
          ({
            SharedBoardDocument board,
            String? activeBoardId,
            bool created,
          })>> writeBoard({
    required String mode,
    String? boardId,
    String? title,
    String? content,
    String? oldText,
    String? newText,
    bool setActive = true,
    String actorType = 'bot',
    String actorId = 'default',
  }) {
    return _mutateBoard(
      mode: mode,
      boardId: boardId,
      title: title,
      content: content,
      oldText: oldText,
      newText: newText,
      setActive: setActive,
      actorType: actorType,
      actorId: actorId,
    );
  }

  Future<
      SyscallResult<
          ({
            SharedBoardDocument board,
            String? activeBoardId,
            bool created,
          })>> _mutateBoard({
    required String mode,
    String? boardId,
    String? title,
    String? content,
    String? oldText,
    String? newText,
    required bool setActive,
    required String actorType,
    required String actorId,
  }) async {
    final normalizedMode = mode.trim().toLowerCase();
    const allowedModes = <String>{
      'overwrite',
      'append',
      'prepend',
      'replace_text',
      'clear',
    };
    if (!allowedModes.contains(normalizedMode)) {
      return SyscallResult<
          ({
            SharedBoardDocument board,
            String? activeBoardId,
            bool created,
          })>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_SHARED_BOARD_WRITE_MODE',
          message:
              'Unsupported shared board write mode "$mode". Expected one of: overwrite, append, prepend, replace_text, clear.',
          recoverable: true,
        ),
      );
    }

    final trimmedId = boardId?.trim();
    if (trimmedId != null && trimmedId.isNotEmpty) {
      final idErr = SharedBoardDocument.validateBoardId(trimmedId);
      if (idErr != null) {
        return SyscallResult<
            ({
              SharedBoardDocument board,
              String? activeBoardId,
              bool created,
            })>.failure(idErr);
      }
    }

    if (normalizedMode == 'replace_text' &&
        (oldText == null || oldText.isEmpty)) {
      return const SyscallResult<
          ({
            SharedBoardDocument board,
            String? activeBoardId,
            bool created,
          })>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_ARGS',
          message:
              'Mode "replace_text" requires a non-empty "oldText" argument.',
          recoverable: true,
        ),
      );
    }

    SharedBoardEvent? pendingEvent;
    final result = await _boardMutex.synchronized(() async {
      String effectiveId;
      SharedBoardDocument? existing;

      if (trimmedId != null && trimmedId.isNotEmpty) {
        effectiveId = trimmedId;
        final loadRes = await store.load(effectiveId);
        if (loadRes.ok) {
          existing = loadRes.value;
        } else if (loadRes.error!.code != SyscallErrorCode.enoent) {
          return SyscallResult<
              ({
                SharedBoardDocument board,
                String? activeBoardId,
                bool created,
              })>.failure(loadRes.error!);
        }
      } else {
        final currentActive = await store.getActiveBoardId();
        if (currentActive != null) {
          effectiveId = currentActive;
          final loadRes = await store.load(effectiveId);
          if (loadRes.ok) {
            existing = loadRes.value;
          }
        } else {
          effectiveId = defaultBoardId;
        }
      }

      final created = existing == null;
      final prevBody = existing?.contentMarkdown ?? '';
      final String nextBody;

      switch (normalizedMode) {
        case 'overwrite':
          nextBody = content ?? '';
        case 'append':
          final addition = content ?? '';
          if (prevBody.isEmpty) {
            nextBody = addition;
          } else if (addition.isEmpty) {
            nextBody = prevBody;
          } else if (prevBody.endsWith('\n')) {
            nextBody = '$prevBody$addition';
          } else {
            nextBody = '$prevBody\n$addition';
          }
        case 'prepend':
          final prefix = content ?? '';
          if (prevBody.isEmpty) {
            nextBody = prefix;
          } else if (prefix.isEmpty) {
            nextBody = prevBody;
          } else if (prefix.endsWith('\n')) {
            nextBody = '$prefix$prevBody';
          } else {
            nextBody = '$prefix\n$prevBody';
          }
        case 'replace_text':
          final needle = oldText!;
          final replacement = newText ?? '';
          final idx = prevBody.indexOf(needle);
          if (idx < 0) {
            return SyscallResult<
                ({
                  SharedBoardDocument board,
                  String? activeBoardId,
                  bool created,
                })>.failure(
              SyscallError(
                code: SyscallErrorCode.econflict,
                reason: 'SHARED_BOARD_TEXT_NOT_FOUND',
                message:
                    'Target text was not found in shared board "$effectiveId".',
                recoverable: true,
              ),
            );
          }
          nextBody = prevBody.replaceFirst(needle, replacement);
        case 'clear':
          nextBody = '';
        default:
          nextBody = prevBody;
      }

      final nowUtc = _clock().toUtc().toIso8601String();
      final effectiveTitle = (title != null && title.trim().isNotEmpty)
          ? title.trim()
          : (existing?.title ??
              (effectiveId == defaultBoardId
                  ? defaultBoardTitle
                  : effectiveId));

      final nextDoc = SharedBoardDocument(
        boardId: effectiveId,
        title: effectiveTitle,
        contentMarkdown: nextBody,
        createdAtUtc: existing?.createdAtUtc ?? nowUtc,
        updatedAtUtc: nowUtc,
        lastEditedByActorType: actorType,
        lastEditedById: actorId,
      );

      final saveRes = await store.save(nextDoc);
      if (!saveRes.ok) {
        return SyscallResult<
            ({
              SharedBoardDocument board,
              String? activeBoardId,
              bool created,
            })>.failure(saveRes.error!);
      }
      final saved = saveRes.value!;

      String? activeId;
      if (setActive) {
        final actRes = await store.setActiveBoardId(saved.boardId);
        if (!actRes.ok) {
          return SyscallResult<
              ({
                SharedBoardDocument board,
                String? activeBoardId,
                bool created,
              })>.failure(actRes.error!);
        }
        activeId = actRes.value;
      } else {
        activeId = await store.getActiveBoardId();
      }

      final eventKind = normalizedMode == 'clear'
          ? SharedBoardEventKind.boardCleared
          : (created
              ? SharedBoardEventKind.boardCreated
              : SharedBoardEventKind.boardUpdated);
      pendingEvent = SharedBoardEvent(
        kind: eventKind,
        agentHomeDir: agentHomeDir,
        activeBoardId: activeId,
        board: saved,
        actorType: actorType,
        actorId: actorId,
        timestampUtc: nowUtc,
      );

      return SyscallResult<
          ({
            SharedBoardDocument board,
            String? activeBoardId,
            bool created,
          })>.success(
        (board: saved, activeBoardId: activeId, created: created),
      );
    });

    if (pendingEvent != null) {
      _emitEvent(pendingEvent!);
    }
    return result;
  }

  /// Sets the active board ID in `_active.json` and broadcasts `board_activated`.
  Future<SyscallResult<String?>> setActiveBoard(
    String? boardId, {
    String actorType = 'human',
    String actorId = 'human',
  }) async {
    SharedBoardEvent? pendingEvent;
    final result = await _boardMutex.synchronized(() async {
      final actRes = await store.setActiveBoardId(boardId);
      if (!actRes.ok) {
        return actRes;
      }
      SharedBoardDocument? activeDoc;
      if (actRes.value != null) {
        final loadRes = await store.load(actRes.value!);
        if (loadRes.ok) {
          activeDoc = loadRes.value;
        }
      }
      pendingEvent = SharedBoardEvent(
        kind: SharedBoardEventKind.boardActivated,
        agentHomeDir: agentHomeDir,
        activeBoardId: actRes.value,
        board: activeDoc,
        actorType: actorType,
        actorId: actorId,
        timestampUtc: _clock().toUtc().toIso8601String(),
      );
      return actRes;
    });

    if (pendingEvent != null) {
      _emitEvent(pendingEvent!);
    }
    return result;
  }

  /// Deletes `<boardId>.md` and broadcasts `board_deleted` when a file was removed.
  Future<SyscallResult<({bool deleted, String? activeBoardId})>> deleteBoard(
    String boardId, {
    String actorType = 'human',
    String actorId = 'human',
  }) async {
    SharedBoardEvent? pendingEvent;
    final result = await _boardMutex.synchronized(() async {
      final delRes = await store.delete(boardId);
      if (!delRes.ok) {
        return SyscallResult<({bool deleted, String? activeBoardId})>.failure(
          delRes.error!,
        );
      }
      final nextActive = await store.getActiveBoardId();
      if (delRes.value == true) {
        SharedBoardDocument? nextActiveDoc;
        if (nextActive != null) {
          final loadRes = await store.load(nextActive);
          if (loadRes.ok) {
            nextActiveDoc = loadRes.value;
          }
        }
        pendingEvent = SharedBoardEvent(
          kind: SharedBoardEventKind.boardDeleted,
          agentHomeDir: agentHomeDir,
          activeBoardId: nextActive,
          board: nextActiveDoc,
          actorType: actorType,
          actorId: actorId,
          timestampUtc: _clock().toUtc().toIso8601String(),
        );
      }
      return SyscallResult<({bool deleted, String? activeBoardId})>.success(
        (deleted: delRes.value == true, activeBoardId: nextActive),
      );
    });

    if (pendingEvent != null) {
      _emitEvent(pendingEvent!);
    }
    return result;
  }

  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    await _eventController.close();
  }

  void _emitEvent(SharedBoardEvent event) {
    if (!_disposed && !_eventController.isClosed) {
      _eventController.add(event);
    }
    if (!_disposed) {
      onEvent?.call(event);
    }
  }
}
