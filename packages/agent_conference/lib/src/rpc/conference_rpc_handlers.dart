import 'dart:math';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart'
    show ServiceHostCore, ServiceHostWorkspace, ServiceRpcRegistrar;
import 'package:agent_wire/agent_wire.dart';

import '../conference_protocol.dart';
import '../group_chat_orchestrator.dart';

/// Converts a kernel/runtime [SyscallError] into a structured [JsonRpcException] ([D-2710]).
Never throwConferenceSyscallRpcError(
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

/// Optional lifecycle callback invoked when a human-facing `group_chat_send` round
/// starts or completes (used by `ConferenceSystemService` for Plane 3 `conference.round.*` events).
typedef ConferenceRoundFinishedCallback = void Function({
  required String groupRunId,
  required String agentHomeDir,
  required ConferenceProtocol protocol,
  required List<String> speakers,
  required int botTurnsExecuted,
  required int maxBotTurns,
  required int passCount,
  required String stopReason,
  required String timestampUtc,
});

/// Handles multi-persona conference RPCs mounted by `ConferenceSystemService` ([D-2710]).
///
/// Covers: `_fm_agent_os/group_chat_send` and `_fm_agent_os/group_chat_cancel`.
class ConferenceRpcHandlers {
  const ConferenceRpcHandlers({
    required this.core,
    required this.workspace,
    required this.orchestrator,
    this.onRoundStarted,
    this.onRoundCompleted,
  });

  final ServiceHostCore core;
  final ServiceHostWorkspace workspace;
  final GroupChatOrchestrator orchestrator;
  final void Function({
    required String groupRunId,
    required String agentHomeDir,
    required ConferenceProtocol protocol,
    required int maxBotTurns,
    required String timestampUtc,
  })? onRoundStarted;
  final ConferenceRoundFinishedCallback? onRoundCompleted;

  void registerRoutes(ServiceRpcRegistrar registrar) {
    registrar.registerRequest(AcpMethods.groupChatSend, onGroupChatSend);
    registrar.registerRequest(AcpMethods.groupChatCancel, onGroupChatCancel);
  }

  Future<String> _requireAgentHomeDir(Map<String, dynamic> params) async {
    final homeDir = await workspace.resolveOptionalAgentHomeDir(params);
    if (homeDir == null || homeDir.trim().isEmpty) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'EINVAL: GROUP_CHAT_REQUIRES_BOT_HOME: Group chat requires Bot Mode (--bot-home).',
        data: <String, dynamic>{
          'code': 'EINVAL',
          'reason': 'GROUP_CHAT_REQUIRES_BOT_HOME',
        },
      );
    }
    return homeDir;
  }

  /// Runs a multi-persona group chat discussion round (`brainstorm` | `delphi` | `debate`) ([D-2710]).
  Future<Map<String, dynamic>> onGroupChatSend(
    Map<String, dynamic> params,
  ) async {
    final homeDir = await _requireAgentHomeDir(params);
    final reader = WireJsonParamsReader.jsonRpc(params);

    // Validate protocol strictly BEFORE any side effects ([D-2706], [D-2710]).
    final protocolCheck = ConferenceProtocol.parseOptional(
      params['protocol'],
      defaultProtocol: ConferenceProtocol.brainstorm,
    );
    if (!protocolCheck.ok) {
      throwConferenceSyscallRpcError(protocolCheck.error!);
    }
    final resolvedProtocol = protocolCheck.value!;

    final cwd = reader.optionalNonEmptyString('cwd') ??
        workspace.resolveActiveWorkspaceCwd(params) ??
        core.activeWorkspaceCwd ??
        homeDir;
    final message = reader.optionalString(
          'message',
          trim: false,
          message: 'Invalid params: message must be a string.',
        ) ??
        '';
    final rawImagesParam = reader.optionalList(
      'images',
      message: 'Invalid params: images must be a list of image objects.',
    );
    final rawImages = <Map<String, dynamic>>[];
    if (rawImagesParam != null) {
      for (final item in rawImagesParam) {
        if (item is! Map) {
          throw const JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            'Invalid params: each images entry must be an object.',
          );
        }
        rawImages.add(Map<String, dynamic>.from(item));
      }
    }
    final maxBotTurns = reader.optionalInt(
      'maxBotTurns',
      defaultValue: GroupChatOrchestrator.defaultMaxBotTurns,
    )!;
    final defaultResponderPersonaId =
        reader.optionalNonEmptyString('defaultResponderPersonaId');
    final interrupt = reader.optionalBool('interrupt', defaultValue: false);

    final modelOverride = _parseOptionalModelId(params, reader);
    final effortParsed = _parseOptionalReasoningEffort(params, reader);
    final hasReasoningEffortOverride = effortParsed != null;
    final reasoningEffortOverride = effortParsed == null
        ? null
        : (effortParsed.isExplicitDefault
            ? ReasoningEffort.defaultToken
            : effortParsed.effort?.wireValue);

    final startNow = core.clock().toUtc();
    final rand = Random.secure()
        .nextInt(0xFFFF)
        .toRadixString(16)
        .padLeft(4, '0');
    final groupRunId = 'grp_${startNow.millisecondsSinceEpoch}_$rand';

    onRoundStarted?.call(
      groupRunId: groupRunId,
      agentHomeDir: homeDir,
      protocol: resolvedProtocol,
      maxBotTurns: maxBotTurns,
      timestampUtc: startNow.toIso8601String(),
    );

    final res = await orchestrator.sendGroupMessage(
      cwd: cwd,
      agentHomeDir: homeDir,
      userText: message,
      protocol: resolvedProtocol,
      rawImages: rawImages,
      maxBotTurns: maxBotTurns,
      defaultResponderPersonaId: defaultResponderPersonaId,
      interrupt: interrupt,
      modelOverride: modelOverride,
      reasoningEffortOverride: reasoningEffortOverride,
      hasReasoningEffortOverride: hasReasoningEffortOverride,
    );
    if (!res.ok) {
      throwConferenceSyscallRpcError(res.error!, mapEnoentToInvalidParams: true);
    }

    final result = res.value!;
    final endNow = core.clock().toUtc();
    final speakers = result.appendedEntries
        .where(
          (e) =>
              e.kind == ChatTimelineEntryKind.botMessage &&
              e.personaId != null &&
              e.personaId!.isNotEmpty,
        )
        .map((e) => e.personaId!)
        .toList(growable: false);

    core.sendNotification(
      AcpNotifications.chatEvent,
      <String, dynamic>{
        'eventKind': 'group_round_finished',
        'agentHomeDir': homeDir,
        'streamContextId': GroupChatOrchestrator.groupStreamContextId,
        'groupRunId': groupRunId,
        'protocol': result.protocol.wireValue,
        'botTurnsExecuted': result.botTurnCount,
        'maxBotTurns': result.maxBotTurns,
        'stopReason': result.stopReason,
        'passCount': result.passCount,
        'speakers': speakers,
        if (result.error != null) 'error': result.error!.toJson(),
        'timestampUtc': endNow.toIso8601String(),
      },
    );

    onRoundCompleted?.call(
      groupRunId: groupRunId,
      agentHomeDir: homeDir,
      protocol: result.protocol,
      speakers: speakers,
      botTurnsExecuted: result.botTurnCount,
      maxBotTurns: result.maxBotTurns,
      passCount: result.passCount,
      stopReason: result.stopReason,
      timestampUtc: endNow.toIso8601String(),
    );

    return <String, dynamic>{
      'ok': true,
      'groupRunId': groupRunId,
      'protocol': result.protocol.wireValue,
      'botTurnsExecuted': result.botTurnCount,
      'maxBotTurns': result.maxBotTurns,
      'stopReason': result.stopReason,
      'passCount': result.passCount,
      'speakers': speakers,
      if (result.error != null) 'error': result.error!.toJson(),
      'appendedEntries': result.appendedEntries
          .map((e) => e.toJson())
          .toList(growable: false),
    };
  }

  /// Cooperatively cancels any active group chat discussion for the active Bot Home ([D-2710]).
  Future<Map<String, dynamic>> onGroupChatCancel(
    Map<String, dynamic> params,
  ) async {
    final homeDir = await _requireAgentHomeDir(params);
    final cancelled = orchestrator.cancelActiveDiscussion(homeDir);
    return <String, dynamic>{
      'ok': true,
      'cancelled': cancelled,
    };
  }

  static String? _parseOptionalModelId(
    Map<String, dynamic> params,
    WireJsonParamsReader reader,
  ) {
    if (!params.containsKey('modelOverride') ||
        params['modelOverride'] == null) {
      return null;
    }
    final value = reader.optionalString(
      'modelOverride',
      trim: true,
      rejectEmpty: true,
    );
    if (value == null) {
      return null;
    }
    final check = ModelIdentifier.parse(value);
    if (!check.ok) {
      throw JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        check.error!.message,
        data: check.error!.toJson(),
      );
    }
    return check.value!.canonicalId;
  }

  static ReasoningEffortParseResult? _parseOptionalReasoningEffort(
    Map<String, dynamic> params,
    WireJsonParamsReader reader,
  ) {
    if (!params.containsKey('reasoningEffortOverride') ||
        params['reasoningEffortOverride'] == null) {
      return null;
    }
    final rawStr = reader.optionalString(
      'reasoningEffortOverride',
      trim: false,
      message: 'Invalid params: reasoningEffortOverride must be a string.',
    );
    if (rawStr == null || rawStr.trim().isEmpty) {
      return null;
    }
    final check = ReasoningEffort.parseOptional(
      rawStr,
      fieldName: 'reasoningEffortOverride',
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
}
