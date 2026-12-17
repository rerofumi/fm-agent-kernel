import '../core_deps.dart';
import '../domain/card_budget.dart';

/// Kanban-domain parameter parsers on top of [WireJsonParamsReader]
/// (formerly `AcpRpcParams` in `agent_acp`, [D-2012]).
///
/// Primitive/collection/enum parsing stays in [WireJsonParamsReader];
/// this extension adds only the Kanban-specific readers
/// (`requireCardId`, `optionalCardBudget`, `optionalModelId`,
/// `optionalReasoningEffort`), ported from the old `acp_rpc_params.dart`.
extension KanbanRpcParams on WireJsonParamsReader {
  /// Reads a required non-empty card identifier, delegating to
  /// [requirePrimaryOrFallbackString] with `cardId` / `taskId` keys.
  String requireCardId({
    String primaryKey = 'cardId',
    String fallbackKey = 'taskId',
  }) =>
      requirePrimaryOrFallbackString(
        primaryKey: primaryKey,
        fallbackKey: fallbackKey,
      );

  /// Parses an optional [ReasoningEffort] wire value using
  /// [ReasoningEffort.parseOptional] (ported from `AcpRpcParams`).
  ReasoningEffortParseResult? optionalReasoningEffort(
    String key, {
    bool emptyAsNull = false,
    bool rejectEmpty = false,
    String? fieldName,
    String? typeErrorMessage,
  }) {
    if (!raw.containsKey(key) || raw[key] == null) {
      return null;
    }
    final rawStr = optionalString(
      key,
      trim: false,
      message: typeErrorMessage ??
          (rejectEmpty
              ? 'Invalid params: ${labelOf(key)} must be a non-empty string.'
              : 'Invalid params: ${labelOf(key)} must be a string.'),
    );
    if (rawStr == null) {
      return null;
    }
    if (rawStr.trim().isEmpty) {
      if (emptyAsNull) {
        return null;
      }
      if (rejectEmpty) {
        fail(
          typeErrorMessage ??
              'Invalid params: ${labelOf(key)} must be a non-empty string.',
        );
      }
    }
    final check = ReasoningEffort.parseOptional(
      rawStr,
      fieldName: fieldName ?? labelOf(key),
    );
    if (!check.ok) {
      throw JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        check.error!.message,
        data: check.error!.toJson(),
      );
    }
    return check.value!;
  }

  /// Parses an optional canonical `<providerId>/<modelName>` string and
  /// optionally validates it against [policy] (ported from `AcpRpcParams`).
  String? optionalModelId(
    String key, {
    ModelPolicy? policy,
    bool includeErrorData = true,
    bool rejectEmpty = true,
    String? message,
  }) {
    if (!raw.containsKey(key) || raw[key] == null) {
      return null;
    }
    final value = optionalString(
      key,
      trim: true,
      rejectEmpty: rejectEmpty,
      emptyAsNull: !rejectEmpty,
      message: message,
    );
    if (value == null) {
      return null;
    }
    final check = ModelIdentifier.parse(value);
    if (!check.ok) {
      throw JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        check.error!.message,
        data: includeErrorData ? check.error!.toJson() : null,
      );
    }
    if (policy != null) {
      final policyErr = policy.validateModel(check.value!);
      if (policyErr != null) {
        throw JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          policyErr.message,
          data: policyErr.toJson(),
        );
      }
    }
    return check.value!.canonicalId;
  }

  /// Parses an optional [CardBudget] JSON object parameter [key]
  /// (ported from `AcpRpcParams`; nested field labels keep the
  /// historical `budget.$child` prefix).
  CardBudget? optionalCardBudget([String key = 'budget']) {
    final obj = optionalObject(
      key,
      fieldFormatter: (child) => 'budget.$child',
      message: 'Invalid params: budget must be an object.',
    );
    if (obj == null) {
      return null;
    }
    return CardBudget(
      maxTotalTokens: obj.optionalInt('maxTotalTokens'),
      maxUncachedPromptTokens: obj.optionalInt('maxUncachedPromptTokens'),
      maxCostMicroUsd: obj.optionalInt('maxCostMicroUsd'),
    );
  }
}

/// Transitional compatibility shim for the transplanted Board RPC handler
/// bodies, which construct their reader as `AcpRpcParams(params)`.
///
/// Equivalent to `WireJsonParamsReader.jsonRpc(params, ...)`; the
/// [KanbanRpcParams] extension above applies to it unchanged. New code
/// should prefer `WireJsonParamsReader.jsonRpc(...)` directly.
class AcpRpcParams extends WireJsonParamsReader {
  AcpRpcParams(
    super.raw, {
    super.fieldFormatter,
  }) : super(
          exceptionFactory: (message, {data}) => JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            message,
            data: data,
          ),
        );
}
