import 'dart:isolate';

import 'package:agent_kernel/agent_kernel.dart';

/// Primitive-only Isolate IPC message envelope constants and serialization helpers
/// shared between Ring 3 child workers and the host `IsolateWorkerHost` ([D-210], [D-1313]).
class ChildIpcProtocol {
  const ChildIpcProtocol._();

  static const String typeWorkerReady = 'worker_ready';
  static const String typeSyscallReq = 'syscall_req';
  static const String typeSyscallResp = 'syscall_resp';
  static const String typeAbortRemainingToolCalls =
      'abort_remaining_tool_calls';
  static const String typeWorkerDone = 'worker_done';
  static const String typeWorkerFatal = 'worker_fatal';
  static const String typeCancel = 'cancel';

  /// Builds a `syscall_resp` envelope sent from host to child worker.
  static Map<String, Object?> buildSyscallResponse({
    required int reqId,
    required SyscallResult<Map<String, dynamic>> result,
  }) {
    if (result.ok) {
      return <String, Object?>{
        'type': typeSyscallResp,
        'reqId': reqId,
        'ok': true,
        'value': sanitizeToPrimitives(
          result.value ?? const <String, dynamic>{},
        ),
      };
    }
    return <String, Object?>{
      'type': typeSyscallResp,
      'reqId': reqId,
      'ok': false,
      'error': sanitizeToPrimitives(result.error!.toJson()),
    };
  }

  /// Builds a `cancel` control envelope sent from host to child worker.
  static Map<String, Object?> buildCancelMessage(String reason) {
    return <String, Object?>{
      'type': typeCancel,
      'reason': reason,
    };
  }

  /// Decodes a primitive error map transmitted over Isolate IPC into a [SyscallError].
  static SyscallError decodeSyscallErrorMap(
    Map<String, dynamic> json, {
    String defaultReason = 'ABORTED',
    String defaultMessage = 'Tool call aborted.',
  }) {
    final codeStr = (json['code'] as String?) ?? 'EIO';
    final code = tryParseEnumByWire<SyscallErrorCode>(
          SyscallErrorCode.values,
          codeStr,
          (c) => c.codeName,
          caseSensitive: true,
        ) ??
        SyscallErrorCode.eio;
    final rawDetails = json['details'];
    return SyscallError(
      code: code,
      reason: (json['reason'] as String?) ?? defaultReason,
      message: (json['message'] as String?) ?? defaultMessage,
      recoverable: (json['recoverable'] as bool?) ?? false,
      hint: json['hint'] as String?,
      details: rawDetails is Map ? Map<String, dynamic>.from(rawDetails) : null,
    );
  }
}

/// Recursively converts arbitrary JSON-like values into Isolate-safe primitives ([D-210]).
Object? sanitizeToPrimitives(Object? value) {
  if (value == null || value is String || value is num || value is bool) {
    return value;
  }
  if (value is SendPort || value is TransferableTypedData) {
    return value;
  }
  if (value is Map) {
    final out = <String, Object?>{};
    value.forEach((k, v) {
      out[k.toString()] = sanitizeToPrimitives(v);
    });
    return out;
  }
  if (value is Iterable) {
    return value.map<Object?>(sanitizeToPrimitives).toList(growable: false);
  }
  return value.toString();
}

/// Recursively converts any Isolate-received `Map` into strongly typed `Map<String, dynamic>`.
Map<String, dynamic> deepCopyJsonMap(Map<dynamic, dynamic> raw) {
  final out = <String, dynamic>{};
  raw.forEach((k, v) {
    out[k.toString()] = _deepCopyJsonValue(v);
  });
  return out;
}

dynamic _deepCopyJsonValue(dynamic value) {
  if (value == null || value is String || value is num || value is bool) {
    return value;
  }
  if (value is Map) {
    return deepCopyJsonMap(value);
  }
  if (value is List) {
    return value.map<dynamic>(_deepCopyJsonValue).toList(growable: false);
  }
  return value.toString();
}
