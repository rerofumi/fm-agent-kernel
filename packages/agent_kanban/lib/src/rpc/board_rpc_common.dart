import 'dart:io';

import 'package:path/path.dart' as p;

import '../core_deps.dart';
import '../domain/board_card.dart';
import '../ledger/board_coordinator.dart';
import '../ledger/stacked_task_manager.dart';
import '../ledger/task_decomposition_service.dart';

/// Board-scope resolution surface the Kanban RPC handlers need from their
/// host service (`KanbanSystemService`, [D-2014]).
///
/// This replaces the old ACP-server host dependency:
/// daemon-wide runtime services are reached via [SystemServiceHost],
/// while board/coordinator, decomposition and stacked-task resolution is
/// provided by the mounted Kanban service through this interface.
abstract interface class KanbanRpcServiceHost {
  /// Resolves (creating and restoring on first access) the
  /// [BoardCoordinator] for the scope addressed by [params].
  Future<({BoardCoordinator coordinator, String? cwd})>
      resolveAndRestoreBoardCoordinator(Map<String, dynamic> params);

  /// Returns an existing [BoardCoordinator] for the scope, or `null` if none
  /// has been created yet.
  BoardCoordinator? getExistingBoardCoordinator({
    String? agentHomeDir,
    required String targetWorkspaceDir,
  });

  /// Resolves the [ModelPolicy] for a board scope.
  ModelPolicy resolvePolicyForBoardScope({
    required String? agentHomeDir,
    required String cwd,
  });

  /// Decomposition preview service backing `board_decompose_preview`.
  TaskDecompositionService get taskDecompositionService;

  /// Resolves the [StackedTaskManager] enabled on [session], throwing a
  /// `-32000` [JsonRpcException] when none is enabled.
  StackedTaskManager requireStackedTaskManager(ManagedActorSession session);

  /// Emits a raw `teamEvent` payload map for [sessionId]'s session
  /// (the former `AcpEventMapper.emitTeamEvent` channel), preserving the
  /// historical `{kind: 'stack_*', ...}` payload shape byte-for-byte.
  void emitTeamEventPayload(
    Map<String, dynamic> payload, {
    String? sessionId,
  });
}

/// Converts a kernel/runtime [SyscallError] into a structured
/// [JsonRpcException] ([D-2012]; formerly `throwSyscallRpcError` in
/// `agent_acp`).
///
/// Maps `SyscallErrorCode.einval` to `-32602` (`invalidParams`) and all
/// other errors to `-32000` (`serverError`), redacting both `message` and
/// `data` when [redactor] is supplied. When [mapEnoentToInvalidParams] is
/// `true`, `SyscallErrorCode.enoent` (except
/// `WORKSPACE_MISSING_ON_RESUME`) is also mapped to `-32602` to preserve
/// existing ACP contracts.
Never throwKanbanSyscallRpcError(
  SyscallError err, {
  SecretRedactor? redactor,
  bool mapEnoentToInvalidParams = false,
}) {
  final isInvalidParams = err.code == SyscallErrorCode.einval ||
      (mapEnoentToInvalidParams &&
          err.code == SyscallErrorCode.enoent &&
          err.reason != 'WORKSPACE_MISSING_ON_RESUME');
  final rpcCode = isInvalidParams
      ? JsonRpcErrorCodes.invalidParams
      : JsonRpcErrorCodes.serverError;
  final message =
      redactor != null ? redactor.redactString(err.message) : err.message;
  final data =
      redactor != null ? redactor.redactJson(err.toJson()) : err.toJson();
  throw JsonRpcException(rpcCode, message, data: data);
}

/// Backward-compatible alias kept for the transplanted handler bodies.
Never throwSyscallRpcError(
  SyscallError err, {
  SecretRedactor? redactor,
  bool mapEnoentToInvalidParams = false,
}) =>
    throwKanbanSyscallRpcError(
      err,
      redactor: redactor,
      mapEnoentToInvalidParams: mapEnoentToInvalidParams,
    );

/// Platform-aware canonical equality check for host file system paths
/// (formerly `acpPathsEqual` in `agent_acp`).
bool kanbanPathsEqual(String a, String b) {
  final normA = p.normalize(p.absolute(a));
  final normB = p.normalize(p.absolute(b));
  return Platform.isWindows
      ? normA.toLowerCase() == normB.toLowerCase()
      : normA == normB;
}

/// Shared serialization and [CardMutationValidator] bridge helpers for Board RPC handlers ([D-1914], [D-1921]).
abstract final class BoardRpcCommon {
  /// Serializes [card] with its computed `unmetDependencyCardIds` from [coordinator.ledger].
  static Map<String, dynamic> cardJson(
    BoardCoordinator coordinator,
    BoardCard card,
  ) {
    return <String, dynamic>{
      ...card.toJson(),
      'unmetDependencyCardIds':
          coordinator.ledger.unmetDependencyCardIds(card.cardId),
    };
  }

  /// Validates an optional persona ID in Bot Mode via [CardMutationValidator.validateOptionalPersona],
  /// throwing a JSON-RPC `-32602` error (`ENOENT: PERSONA_NOT_FOUND`) when missing.
  static String? validateOptionalPersonaOrThrow({
    required BoardCoordinator coordinator,
    required String? rawPersonaId,
    required String roleLabel,
  }) {
    final res = CardMutationValidator.validateOptionalPersona(
      rawPersonaId: rawPersonaId,
      agentHomeDir: coordinator.agentHomeDir,
      isBotMode: coordinator.isBotMode,
      roleLabel: roleLabel,
    );
    if (!res.ok) {
      throwKanbanSyscallRpcError(res.error!, mapEnoentToInvalidParams: true);
    }
    return res.value;
  }

  /// Validates an optional canonical model ID against [host.resolvePolicyForBoardScope]
  /// via [CardMutationValidator.validateModelAndEffortPatch], returning the canonical model ID.
  static String? validateOptionalModelOrThrow({
    required KanbanRpcServiceHost host,
    required BoardCoordinator coordinator,
    required String? rawModel,
    required String scopeCwd,
  }) {
    if (rawModel == null) {
      return null;
    }
    final policy = host.resolvePolicyForBoardScope(
      agentHomeDir: coordinator.agentHomeDir,
      cwd: scopeCwd,
    );
    final res = CardMutationValidator.validateModelAndEffortPatch(
      rawModelOrUnset: rawModel,
      rawEffortOrUnset: CardMutationValidator.unset,
      modelPolicy: policy,
    );
    if (!res.ok) {
      throwKanbanSyscallRpcError(res.error!, mapEnoentToInvalidParams: true);
    }
    return res.value!.canonicalModel as String?;
  }
}
