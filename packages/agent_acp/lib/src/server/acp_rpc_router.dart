import 'dart:async';

import '../json_rpc_peer.dart';

/// Handler signature for a JSON-RPC 2.0 request routed by [AcpRpcRouter] ([D-1920]).
typedef AcpRpcRequestHandler = FutureOr<Object?> Function(
  Map<String, dynamic> params,
);

/// Handler signature for a JSON-RPC 2.0 notification routed by [AcpRpcRouter] ([D-1920]).
typedef AcpRpcNotificationHandler = FutureOr<void> Function(
  Map<String, dynamic> params,
);

/// Self-registering domain RPC module wired into [AcpRpcRouter] ([D-1920]).
abstract interface class AcpRpcModule {
  void registerRoutes(AcpRpcRouter router);
}

/// Declarative self-registering JSON-RPC 2.0 request/notification router for `AcpServer` ([D-1920]).
class AcpRpcRouter {
  final Map<String, AcpRpcRequestHandler> _requestRoutes =
      <String, AcpRpcRequestHandler>{};
  final Map<String, AcpRpcNotificationHandler> _notificationRoutes =
      <String, AcpRpcNotificationHandler>{};

  /// Registers a request [handler] for [method].
  ///
  /// Throws [StateError] immediately if [method] is already registered.
  void registerRequest(String method, AcpRpcRequestHandler handler) {
    if (_requestRoutes.containsKey(method)) {
      throw StateError('Duplicate ACP RPC request route: "$method".');
    }
    _requestRoutes[method] = handler;
  }

  /// Registers a notification [handler] for [method].
  ///
  /// Throws [StateError] immediately if [method] is already registered.
  void registerNotification(String method, AcpRpcNotificationHandler handler) {
    if (_notificationRoutes.containsKey(method)) {
      throw StateError('Duplicate ACP RPC notification route: "$method".');
    }
    _notificationRoutes[method] = handler;
  }

  /// Registers all routes declared by [module].
  void registerModule(AcpRpcModule module) {
    module.registerRoutes(this);
  }

  bool hasRequestRoute(String method) => _requestRoutes.containsKey(method);

  bool hasNotificationRoute(String method) =>
      _notificationRoutes.containsKey(method);

  Iterable<String> get registeredRequestMethods => _requestRoutes.keys;

  Iterable<String> get registeredNotificationMethods =>
      _notificationRoutes.keys;

  /// Dispatches a JSON-RPC request to its registered handler, or throws
  /// `JsonRpcErrorCodes.methodNotFound` (`-32601`) when unregistered.
  Future<Object?> dispatchRequest(
    String method,
    Map<String, dynamic> params,
  ) async {
    final handler = _requestRoutes[method];
    if (handler == null) {
      throw JsonRpcException(
        JsonRpcErrorCodes.methodNotFound,
        'Method not found: $method',
      );
    }
    return await handler(params);
  }

  /// Dispatches a JSON-RPC notification to its registered handler.
  ///
  /// Unknown notifications (including `_` extensions) are silently ignored per JSON-RPC 2.0 & ACP.
  Future<void> dispatchNotification(
    String method,
    Map<String, dynamic> params,
  ) async {
    final handler = _notificationRoutes[method];
    if (handler == null) {
      return;
    }
    await handler(params);
  }
}
