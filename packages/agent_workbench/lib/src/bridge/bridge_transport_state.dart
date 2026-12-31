import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_wire/agent_wire.dart';

/// Shared transport, session metadata, and event redaction state for
/// [KanbanAcpBridge] components ([D-1923]).
class BridgeTransportState {
  BridgeTransportState({
    required this.daemonProcess,
    required this.peer,
    required this.cwd,
    required this.redactor,
    this.botHome,
    this.defaultModel,
    this.permissionPolicy = 'interactive',
    this.mcpServers = const <WireMcpServerSpec>[],
    this.maxContextTokens,
    int? initialDaemonPid,
    void Function(String line)? onDaemonStderr,
    void Function()? onUnexpectedExit,
  }) : daemonPidFromStatus = initialDaemonPid {
    recordRecentWorkspace(cwd);
    if (daemonProcess != null) {
      stderrSub = daemonProcess!.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .listen((line) {
        final safe = redactor.redactString(line);
        onDaemonStderr?.call(safe);
      });
      daemonProcess!.exitCode.then((code) {
        if (!disposed) {
          onUnexpectedExit?.call();
        }
        if (!unexpectedExitCompleter.isCompleted) {
          unexpectedExitCompleter.complete(code);
        }
      });
    } else {
      peer.done.then((_) {
        if (!disposed) {
          onUnexpectedExit?.call();
        }
        if (!unexpectedExitCompleter.isCompleted) {
          unexpectedExitCompleter.complete(0);
        }
      });
    }
  }

  final Process? daemonProcess;
  final WireJsonRpcPeer peer;
  final String? defaultModel;
  final WireSecretRedactor redactor;
  final List<WireMcpServerSpec> mcpServers;
  final int? maxContextTokens;

  String cwd;
  String? botHome;
  final List<String> recentWorkspaces = <String>[];
  String primaryContextId = 'chat:main';
  bool isGroupChatActive = false;
  String permissionPolicy;
  bool decisionApprovalAvailable = false;
  String? decisionApprovalUnavailableReason;
  String? decisionApprovalModel;
  Map<String, dynamic>? cachedRuntimeSettings;
  String? primarySessionSelectedModel;
  String? primaryModelResolutionLayer;

  StreamSubscription<String>? stderrSub;
  final Completer<int> unexpectedExitCompleter = Completer<int>();
  final StreamController<Map<String, dynamic>> eventsController =
      StreamController<Map<String, dynamic>>.broadcast();

  String? sessionId;
  String? currentModel;
  List<Map<String, dynamic>> availableModels = <Map<String, dynamic>>[];
  String currentReasoningEffort = 'default';
  List<Map<String, dynamic>> availableReasoningEfforts =
      <Map<String, dynamic>>[];
  String? jjChangeId;
  String? jjOpId;
  int swappedDirtyPagesTotal = 0;
  int? daemonPidFromStatus;
  String? primaryRunPhase;
  bool needsBootstrap = false;
  bool supportsBoardRpc = true;
  bool supportsStatusRpc = true;
  bool disposed = false;

  bool get isBotMode => botHome != null && botHome!.trim().isNotEmpty;

  bool get autoApproveEnabled =>
      permissionPolicy == 'allow_once' || permissionPolicy == 'allow_always';

  Map<String, dynamic> toDecisionApprovalJson() {
    return <String, dynamic>{
      'available': decisionApprovalAvailable,
      'unavailableReason': decisionApprovalUnavailableReason,
      'model': decisionApprovalModel,
    };
  }

  void applyAutoApprovalStatus(Map<String, dynamic> status) {
    final mounted = status['mounted'] != false;
    final available = mounted && status['decisionAvailable'] == true;
    decisionApprovalAvailable = available;
    final rawReason = status['unavailableReason'];
    decisionApprovalUnavailableReason =
        (rawReason is String && rawReason.trim().isNotEmpty)
            ? rawReason.trim()
            : (available ? null : 'DECISION_MODEL_UNAVAILABLE');
    final rawModel = status['decisionModel'];
    decisionApprovalModel =
        (rawModel is String && rawModel.trim().isNotEmpty)
            ? rawModel.trim()
            : null;
  }

  int? get daemonPid => daemonProcess?.pid ?? daemonPidFromStatus;

  List<String> get unmodifiableRecentWorkspaces =>
      List<String>.unmodifiable(recentWorkspaces);

  Stream<Map<String, dynamic>> get events => eventsController.stream;

  Future<int> get daemonExitCode => unexpectedExitCompleter.future;

  void recordRecentWorkspace(String workspacePath) {
    final trimmed = workspacePath.trim();
    if (trimmed.isEmpty) {
      return;
    }
    recentWorkspaces.removeWhere((p) => p == trimmed);
    recentWorkspaces.insert(0, trimmed);
    if (recentWorkspaces.length > 12) {
      recentWorkspaces.removeRange(12, recentWorkspaces.length);
    }
  }

  /// Applies ACP `configOptions` payloads via [WireConfigOptionsSnapshot] ([D-1901], [D-1923]).
  void applyConfigOptions(Object? configOptions) {
    final snapshot = WireConfigOptionsSnapshot.parse(configOptions);
    if (!snapshot.isValidList) {
      return;
    }
    if (snapshot.hasModelEntry) {
      if (snapshot.nonEmptyModelValue != null) {
        currentModel = snapshot.nonEmptyModelValue;
      }
      if (snapshot.modelOptionMaps.isNotEmpty) {
        availableModels = snapshot.modelOptionMaps;
      }
    }
    if (snapshot.hasReasoningEffortEntry) {
      final effort = snapshot.reasoningEffortCurrentValue;
      if (effort != null && effort.isNotEmpty) {
        currentReasoningEffort = effort;
      }
      if (snapshot.reasoningEffortOptionMaps.isNotEmpty) {
        availableReasoningEfforts = snapshot.reasoningEffortOptionMaps;
      }
    }
  }

  /// Single secret redaction boundary for all UI-facing WebSocket events ([D-1202]).
  void emitEvent(Map<String, dynamic> event) {
    if (!disposed && !eventsController.isClosed) {
      eventsController.add(redactor.redactJson(event) as Map<String, dynamic>);
    }
  }

  String requireSessionId() {
    final sid = sessionId;
    if (sid == null || sid.isEmpty) {
      throw const WireJsonRpcException(
        WireJsonRpcErrorCodes.internalError,
        'ACP session is not initialized.',
      );
    }
    return sid;
  }

  String? validateOptionalReasoningEffort(String? raw) {
    try {
      return normalizeWireReasoningEffort(raw);
    } on FormatException catch (e) {
      throw WireJsonRpcException(
        WireJsonRpcErrorCodes.invalidParams,
        e.message,
      );
    }
  }

  /// 4-stage clean daemon shutdown ([D-322] §3.4, [D-1923]):
  /// 1. Send `session/cancel` for active sessions
  /// 2. Close `proc.stdin` (EOF)
  /// 3. Wait `proc.exitCode.timeout(5s)` (fallback `SIGKILL`)
  /// 4. Close `peer` (`closeOutput: false` when process-backed)
  Future<void> dispose({
    required Iterable<String> sessionIdsToCancel,
    required void Function() onBeforeCancel,
  }) async {
    if (disposed) {
      return;
    }
    disposed = true;

    onBeforeCancel();

    if (!peer.isClosed) {
      for (final sid in sessionIdsToCancel) {
        try {
          peer.sendNotification(
            AcpNotifications.sessionCancel,
            <String, dynamic>{'sessionId': sid},
          );
        } catch (_) {}
      }
    }

    final proc = daemonProcess;
    if (proc != null) {
      try {
        await proc.stdin.close();
      } catch (_) {}
      try {
        await proc.exitCode.timeout(const Duration(seconds: 5));
      } on TimeoutException {
        proc.kill(ProcessSignal.sigkill);
        try {
          await proc.exitCode.timeout(const Duration(seconds: 2));
        } catch (_) {}
      }
      await peer.close(closeOutput: false);
    } else {
      await peer.close(closeOutput: true);
    }

    await stderrSub?.cancel();
    if (!eventsController.isClosed) {
      await eventsController.close();
    }
  }

  static Map<String, dynamic> defaultRuntimeSettings() {
    return const <String, dynamic>{
      'chatMaxStepsPerTurn': 64,
      'kanbanMaxStepsPerTurn': 200,
      'minAllowedStepsPerTurn': 1,
      'maxAllowedStepsPerTurn': 1000,
      'explicitMaxSyscallsPerTurn': null,
      'cliExplicitModel': null,
      'startupFallbackModel': null,
      'defaultModelId': 'local-ollama/gemma4:12b',
    };
  }

  static String? extractCardIdFromContextId(String? contextId) {
    if (contextId == null || !contextId.startsWith('card:')) {
      return null;
    }
    var rest = contextId.substring('card:'.length);
    if (rest.endsWith(':review')) {
      rest = rest.substring(0, rest.length - ':review'.length);
    }
    return rest.isEmpty ? null : rest;
  }

  static List<String> validateStringList(
    Object? raw, {
    required String fieldName,
  }) {
    if (raw is! List) {
      throw FormatException('Field "$fieldName" must be an array of strings.');
    }
    final result = <String>[];
    final seen = <String>{};
    for (final entry in raw) {
      if (entry is! String) {
        throw FormatException(
          'Each entry of "$fieldName" must be a string.',
        );
      }
      final trimmed = entry.trim();
      if (trimmed.isNotEmpty && seen.add(trimmed)) {
        result.add(trimmed);
      }
    }
    return result;
  }

  static List<String> _normalizeStringList(Object? raw) {
    if (raw is! List) {
      return const <String>[];
    }
    final result = <String>[];
    final seen = <String>{};
    for (final item in raw) {
      if (item == null) {
        continue;
      }
      final trimmed = item.toString().trim();
      if (trimmed.isNotEmpty && seen.add(trimmed)) {
        result.add(trimmed);
      }
    }
    return List<String>.unmodifiable(result);
  }

  static String? _optionalTrimmedString(Object? raw) {
    if (raw is! String) {
      return null;
    }
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static Map<String, dynamic> normalizeCard(Map<String, dynamic> card) {
    final normalized = Map<String, dynamic>.from(card);
    final cardId = normalized['cardId'] as String?;
    final taskId = normalized['taskId'] as String?;
    if ((taskId == null || taskId.isEmpty) &&
        cardId != null &&
        cardId.isNotEmpty) {
      normalized['taskId'] = cardId;
    } else if ((cardId == null || cardId.isEmpty) &&
        taskId != null &&
        taskId.isNotEmpty) {
      normalized['cardId'] = taskId;
    }
    normalized['dependsOnCardIds'] =
        _normalizeStringList(normalized['dependsOnCardIds']);
    normalized['unmetDependencyCardIds'] =
        _normalizeStringList(normalized['unmetDependencyCardIds']);
    normalized['integrationStatus'] =
        _optionalTrimmedString(normalized['integrationStatus']) ??
            'not_integrated';
    normalized['integratedCommitId'] =
        _optionalTrimmedString(normalized['integratedCommitId']);
    normalized['integrationMergeChangeId'] =
        _optionalTrimmedString(normalized['integrationMergeChangeId']);
    normalized['finalizerChangeId'] =
        _optionalTrimmedString(normalized['finalizerChangeId']);
    normalized['finalizerCommitId'] =
        _optionalTrimmedString(normalized['finalizerCommitId']);
    normalized['squashedChangeId'] =
        _optionalTrimmedString(normalized['squashedChangeId']);
    normalized['squashedCommitId'] =
        _optionalTrimmedString(normalized['squashedCommitId']);
    normalized['integratedAtUtc'] =
        _optionalTrimmedString(normalized['integratedAtUtc']);
    normalized['integratedBy'] =
        _optionalTrimmedString(normalized['integratedBy']);
    normalized['integrationOpId'] =
        _optionalTrimmedString(normalized['integrationOpId']);
    normalized['workspaceArchived'] = normalized['workspaceArchived'] == true;
    return normalized;
  }
}
