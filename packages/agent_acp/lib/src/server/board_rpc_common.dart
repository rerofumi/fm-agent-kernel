import 'package:agent_runtime/agent_runtime.dart';

import 'acp_rpc_params.dart';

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
      throwSyscallRpcError(res.error!, mapEnoentToInvalidParams: true);
    }
    return res.value;
  }

  /// Validates an optional canonical model ID against [host.resolvePolicyForBoardScope]
  /// via [CardMutationValidator.validateModelAndEffortPatch], returning the canonical model ID.
  static String? validateOptionalModelOrThrow({
    required AcpSessionRegistryHost host,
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
      throwSyscallRpcError(res.error!, mapEnoentToInvalidParams: true);
    }
    return res.value!.canonicalModel as String?;
  }
}
