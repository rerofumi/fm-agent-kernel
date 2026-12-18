import 'dart:io';

import 'package:agent_wire/agent_wire.dart';

import '../kanban_acp_bridge.dart';

/// Execution context passed to each [KanbanApiHandler] ([D-1924]).
class KanbanApiContext {
  const KanbanApiContext({
    required this.request,
    required this.bridge,
    required this.query,
    required this.body,
    required this.requestShutdown,
  });

  final HttpRequest request;
  final KanbanAcpBridge bridge;
  final WireJsonParamsReader query;
  final WireJsonParamsReader body;
  final void Function() requestShutdown;
}

/// Async handler returning the JSON response map for a `/api/*` route ([D-1924]).
typedef KanbanApiHandler = Future<Map<String, dynamic>> Function(
  KanbanApiContext ctx,
);

/// Declarative HTTP API route table for [KanbanServer] ([D-1924]).
class KanbanApiRouter {
  final Map<(String method, String path), KanbanApiHandler> _routes =
      <(String, String), KanbanApiHandler>{};
  final Set<String> _paths = <String>{};

  void register(String method, String path, KanbanApiHandler handler) {
    final normalizedMethod = method.trim().toUpperCase();
    final key = (normalizedMethod, path);
    if (_routes.containsKey(key)) {
      throw StateError(
        'Duplicate Kanban API route registration: $normalizedMethod $path',
      );
    }
    _routes[key] = handler;
    _paths.add(path);
  }

  void registerGet(String path, KanbanApiHandler handler) =>
      register('GET', path, handler);

  void registerPost(String path, KanbanApiHandler handler) =>
      register('POST', path, handler);

  KanbanApiHandler? lookup(String method, String path) =>
      _routes[(method.trim().toUpperCase(), path)];

  bool hasPath(String path) => _paths.contains(path);

  Iterable<(String method, String path)> get registeredRoutes => _routes.keys;
}

/// Declarative mapper from [WireJsonRpcException] (`data.reason` / `data.code`)
/// to HTTP status code and JSON response body ([D-1924]).
final class KanbanRpcErrorStatusMapper {
  const KanbanRpcErrorStatusMapper._();

  static const Set<String> forbiddenReasons = <String>{
    'SEGREGATION_OF_DUTIES_VIOLATION',
    'BOT_MODE_REQUIRED',
    'APPROVAL_DENIED',
    'APPROVAL_GATE_REQUIRED',
  };

  static const Set<String> conflictReasons = <String>{
    'CARD_HAS_CONFLICTS',
    'INVALID_BOARD_TRANSITION',
    'CARD_NOT_AWAITING_INPUT',
    'TASK_HAS_DESCENDANTS',
    'GROWTH_REVERT_CONFLICT',
    'JOB_NOT_CONFLICT_PENDING',
    'PROMPT_ALREADY_ACTIVE',
    'PERSONA_ALREADY_EXISTS',
    'CARD_ALREADY_EXISTS',
    'PERSONA_IN_USE',
    'GROUP_CHAT_ALREADY_ACTIVE',
    'CANNOT_RETARGET_ACTIVE_CARD',
    'WORKSPACE_HAS_CHANGES',
    'SHARED_BOARD_TEXT_NOT_FOUND',
    'BOT_JOBS_ACTIVE',
    'CARD_NOT_IN_REVIEW',
    'CARD_REVIEW_ALREADY_ACTIVE',
    'UNMET_CARD_DEPENDENCIES',
    'CARD_STILL_HAS_CONFLICTS',
    'HAS_UNARCHIVED_DESCENDANT_WORKSPACES',
    'REFERENCED_BY_DEPENDENT_CARDS',
    'PLAN_SQUASH_UNSAFE_RANGE',
    'PLAN_SQUASH_STALE_STATE',
    'MAINLINE_WORKING_COPY_CONFLICT',
    'MAINLINE_ALREADY_HAS_CONFLICTS',
    'DIVERGENT_CARD_CHANGE',
    'CARD_IS_ACTIVE',
    'CARD_NOT_READY',
    'CHAT_PROMPT_ACTIVE',
  };

  static const Set<String> notFoundReasons = <String>{
    'CARD_NOT_FOUND',
    'PERSONA_NOT_FOUND',
    'SHARED_BOARD_NOT_FOUND',
    'WORKSPACE_NOT_FOUND',
    'DIRECTORY_NOT_FOUND',
    'NO_READY_CARDS',
    'WORKING_CHANGE_NOT_FOUND',
  };

  static ({int statusCode, Map<String, dynamic> body}) mapException(
    WireJsonRpcException e,
  ) {
    var statusCode = HttpStatus.badRequest;
    String? reason;
    if (e.data is Map) {
      final dataMap = Map<String, dynamic>.from(e.data as Map);
      final rawReason = dataMap['reason'] ?? dataMap['errorCode'];
      if (rawReason is String && rawReason.isNotEmpty) {
        reason = rawReason;
        if (forbiddenReasons.contains(reason)) {
          statusCode = HttpStatus.forbidden;
        } else if (conflictReasons.contains(reason)) {
          statusCode = HttpStatus.conflict;
        } else if (notFoundReasons.contains(reason)) {
          statusCode = HttpStatus.notFound;
        }
      }
      if (statusCode == HttpStatus.badRequest) {
        final errCode = dataMap['code'];
        if (errCode == 'EPERM') {
          statusCode = HttpStatus.forbidden;
        } else if (errCode == 'ECONFLICT' || errCode == 'EBUSY') {
          statusCode = HttpStatus.conflict;
        } else if (errCode == 'ENOENT') {
          statusCode = HttpStatus.notFound;
        }
      }
    }
    return (
      statusCode: statusCode,
      body: <String, dynamic>{
        'error': e.message,
        'code': e.code,
        'reason': ?reason,
        if (e.data != null) 'data': e.data,
      },
    );
  }
}

/// Reads an optional string list, trimming entries and removing duplicates/blanks.
List<String>? readDedupedStringList(
  WireJsonParamsReader reader,
  String key,
) {
  final raw = reader.optionalStringList(
    key,
    trimItems: true,
    allowEmptyItems: true,
    message: 'Field "$key" must be an array of strings.',
  );
  if (raw == null) {
    return null;
  }
  final result = <String>[];
  final seen = <String>{};
  for (final item in raw) {
    if (item.isNotEmpty && seen.add(item)) {
      result.add(item);
    }
  }
  return result;
}

/// Reads `images` from the request body, keeping only the allowed
/// `{'mimeType', 'data'}` keys ([D-013]).
List<Map<String, dynamic>> readImagePayloads(WireJsonParamsReader body) {
  final rawImages = body.optionalList(
    'images',
    message: 'Field "images" must be an array.',
  );
  if (rawImages == null) {
    return const <Map<String, dynamic>>[];
  }
  final images = <Map<String, dynamic>>[];
  for (final entry in rawImages) {
    if (entry is! Map) {
      throw const FormatException(
        'Each entry of "images" must be an object.',
      );
    }
    final mimeType = entry['mimeType'];
    final data = entry['data'];
    if (mimeType is! String || data is! String) {
      throw const FormatException(
        'Each entry of "images" must have string "mimeType" and "data".',
      );
    }
    images.add(<String, dynamic>{'mimeType': mimeType, 'data': data});
  }
  return images;
}
