import 'package:agent_kernel/agent_kernel.dart' show CancellationToken;
import 'package:agent_wire/agent_wire.dart';

export 'package:agent_wire/agent_wire.dart'
    show
        JsonRpcErrorCodes,
        JsonRpcException,
        JsonRpcIdStrategy,
        JsonRpcNotificationHandler,
        JsonRpcPeer,
        JsonRpcPeerClosedException,
        JsonRpcRequestHandler,
        JsonRpcWriteLineOverride;

/// Lightweight [CancellationToken] adapter extension on `agent_wire`'s single
/// [JsonRpcPeer] ([D-1316]).
extension JsonRpcPeerCancellationExtension on JsonRpcPeer {
  /// Sends a JSON-RPC 2.0 Request wired to a Ring 0 [CancellationToken].
  Future<Object?> sendRequestWithToken(
    String method,
    Map<String, dynamic>? params, {
    CancellationToken? cancelToken,
    Duration? timeout,
  }) {
    return sendRequest(
      method,
      params,
      timeout: timeout,
      onCancel: cancelToken?.onCancel,
      isCancelled: cancelToken == null ? null : () => cancelToken.isCancelled,
    );
  }
}
