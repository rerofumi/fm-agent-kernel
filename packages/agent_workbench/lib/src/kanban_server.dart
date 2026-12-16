import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agent_wire/agent_wire.dart';

import 'kanban_acp_bridge.dart';
import 'kanban_csrf.dart';
import 'kanban_ui_assets.dart';

/// Thrown when a `/api/*` request body exceeds [KanbanServer.maxJsonBodyBytes] ([D-014]).
class _JsonBodyTooLargeException implements Exception {
  const _JsonBodyTooLargeException();
}

/// Local loopback-only HTTP + WebSocket server for `acp_kanban_app` ([D-322], [D-323], [D-917]).
class KanbanServer {
  KanbanServer._({
    required HttpServer httpServer,
    required KanbanAcpBridge bridge,
    required KanbanCsrfGuard csrf,
    required StringSink err,
  })  : _httpServer = httpServer,
        _bridge = bridge,
        _csrf = csrf,
        _err = err;

  final HttpServer _httpServer;
  final KanbanAcpBridge _bridge;
  final KanbanCsrfGuard _csrf;
  final StringSink _err;

  final Set<WebSocket> _wsClients = <WebSocket>{};
  final Completer<void> _doneCompleter = Completer<void>();

  StreamSubscription<HttpRequest>? _httpSub;
  StreamSubscription<Map<String, dynamic>>? _bridgeEventSub;
  StreamSubscription<List<int>>? _stdinSub;
  final List<StreamSubscription<ProcessSignal>> _signalSubs =
      <StreamSubscription<ProcessSignal>>[];

  bool _shuttingDown = false;

  /// Maximum accepted JSON request body size for all `/api/*` mutating requests ([D-014]).
  ///
  /// Derived from the daemon-side contract (the single source of truth):
  /// `InlineImageIngestor.maxTotalCleanBase64CharsPerTurn` = 16,777,216 base64 chars
  /// (== `maxTotalDecodedBytesPerTurn` 12,582,912 bytes) plus 2 MiB of JSON envelope
  /// headroom. `agent_workbench` must not import `agent_drivers` (E3-4), so the number
  /// is restated here and kept in sync with the server contract.
  static const int maxJsonBodyBytes = 16777216 + 2 * 1024 * 1024; // 18,874,368 (18 MiB)

  int get port => _httpServer.port;
  String get url => 'http://127.0.0.1:${_httpServer.port}/';
  String get csrfToken => _csrf.token;
  Future<void> get done => _doneCompleter.future;

  /// Binds exclusively to `InternetAddress.loopbackIPv4` (`127.0.0.1`), emits `KANBAN_READY`,
  /// and wires HTTP/WS routes and chained shutdown triggers ([D-322], [D-917]).
  static Future<KanbanServer> start({
    required KanbanAcpBridge bridge,
    int port = 8765,
    KanbanCsrfGuard? csrfGuard,
    StringSink? out,
    StringSink? err,
    Stream<List<int>>? stdinEofStream,
    bool watchStdinEof = false,
    bool watchProcessSignals = false,
  }) async {
    final csrf = csrfGuard ?? KanbanCsrfGuard();
    final effectiveOut = out ?? stdout;
    final effectiveErr = err ?? stderr;

    // Security invariant ([D-322], [D-917]): strictly bind loopback IPv4 only.
    final httpServer = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      port,
    );

    final server = KanbanServer._(
      httpServer: httpServer,
      bridge: bridge,
      csrf: csrf,
      err: effectiveErr,
    );

    server._startListening(
      stdinEofStream: stdinEofStream,
      watchStdinEof: watchStdinEof,
      watchProcessSignals: watchProcessSignals,
    );

    // Emit readiness line without exposing any CSRF token or secret ([D-322], [D-917]).
    effectiveOut.writeln('KANBAN_READY url=http://127.0.0.1:${httpServer.port}/');
    if (effectiveOut is IOSink) {
      await effectiveOut.flush();
    }

    return server;
  }

  void _startListening({
    Stream<List<int>>? stdinEofStream,
    required bool watchStdinEof,
    required bool watchProcessSignals,
  }) {
    _httpSub = _httpServer.listen(
      _handleHttpRequest,
      onError: (Object e) {
        _err.writeln(
          '[acp_kanban_app] HTTP error: ${_bridge.redactor.redactString(e.toString())}',
        );
      },
    );

    _bridgeEventSub = _bridge.events.listen((event) {
      _broadcastWs(event);
    });

    unawaited(_bridge.daemonExitCode.then((_) {
      if (!_shuttingDown) {
        unawaited(shutdown());
      }
    }));

    if (watchStdinEof || stdinEofStream != null) {
      final stream = stdinEofStream ?? stdin;
      _stdinSub = stream.listen(
        (_) {},
        onDone: () => unawaited(shutdown()),
        onError: (_) => unawaited(shutdown()),
        cancelOnError: true,
      );
    }

    if (watchProcessSignals) {
      try {
        _signalSubs.add(
          ProcessSignal.sigint.watch().listen((_) => unawaited(shutdown())),
        );
      } catch (_) {}
      if (!Platform.isWindows) {
        try {
          _signalSubs.add(
            ProcessSignal.sigterm.watch().listen((_) => unawaited(shutdown())),
          );
        } catch (_) {}
      }
    }
  }

  Future<Map<String, dynamic>> _buildStatePayload() async {
    final state = await _bridge.getState();
    return <String, dynamic>{
      ...state,
      'serverPid': pid,
    };
  }

  Future<void> _handleHttpRequest(HttpRequest request) async {
    final path = request.uri.path;
    final method = request.method.toUpperCase();

    try {
      if (method == 'GET' && (path == '/' || path == '/index.html')) {
        _csrf.applyHtmlSecurityHeaders(request.response, port);
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType.html;
        request.response.write(_csrf.injectIntoHtml(kanbanIndexHtml));
        await request.response.close();
        return;
      }

      if (method == 'GET' && path == '/ws') {
        if (!_csrf.validateWebSocketUpgrade(request, port)) {
          await _sendForbidden(request.response);
          return;
        }
        final ws = await WebSocketTransformer.upgrade(request);
        _wsClients.add(ws);
        ws.listen(
          (_) {},
          onDone: () => _wsClients.remove(ws),
          onError: (_) => _wsClients.remove(ws),
          cancelOnError: true,
        );
        try {
          final snapshot = await _buildStatePayload();
          if (ws.readyState == WebSocket.open) {
            ws.add(jsonEncode(_bridge.redactor.redactJson(snapshot)));
          }
        } catch (e) {
          if (ws.readyState == WebSocket.open) {
            ws.add(jsonEncode(<String, dynamic>{
              'type': 'error',
              'message': _bridge.redactor.redactString(e.toString()),
            }));
          }
        }
        return;
      }

      // Enforce CSRF + Origin on ALL `/api/*` endpoints (including GET) ([D-917] §3.1).
      if (path.startsWith('/api/')) {
        if (!_csrf.validateHttpRequest(request, port, requireToken: true)) {
          await _sendForbidden(request.response);
          return;
        }

        if (method == 'GET') {
          await _handleGetApi(request, path);
          return;
        }

        if (method == 'POST' || method == 'PUT' || method == 'DELETE') {
          final body = await _readJsonBody(request);
          await _handleMutatingApi(method, path, body, request.response);
          return;
        }

        await _sendJson(
          request.response,
          HttpStatus.methodNotAllowed,
          <String, dynamic>{'error': 'Method not allowed'},
        );
        return;
      }

      await _sendJson(request.response, HttpStatus.notFound, <String, dynamic>{
        'error': 'Not found: $method $path',
      });
    } on WireJsonRpcException catch (e) {
      await _sendRpcError(request.response, e);
    } on _JsonBodyTooLargeException {
      request.response.persistentConnection = false;
      await _sendJson(
        request.response,
        HttpStatus.requestEntityTooLarge,
        <String, dynamic>{
          'error':
              'Request body exceeds the maximum allowed size ($maxJsonBodyBytes bytes).',
        },
      );
    } on FormatException catch (e) {
      await _sendJson(
        request.response,
        HttpStatus.badRequest,
        <String, dynamic>{'error': e.message},
      );
    } catch (e) {
      await _sendJson(
        request.response,
        HttpStatus.internalServerError,
        <String, dynamic>{'error': e.toString()},
      );
    }
  }

  Future<void> _handleGetApi(HttpRequest request, String path) async {
    switch (path) {
      case '/api/state':
        final state = await _buildStatePayload();
        await _sendJson(request.response, HttpStatus.ok, state);
        return;

      case '/api/personas':
        final res = await _bridge.listPersonas();
        await _sendJson(request.response, HttpStatus.ok, res);
        return;

      case '/api/personas/inspect':
        final personaId =
            (request.uri.queryParameters['personaId'] ?? '').trim();
        if (personaId.isEmpty) {
          throw const FormatException('Missing required query "personaId".');
        }
        final res = await _bridge.inspectPersona(personaId: personaId);
        await _sendJson(request.response, HttpStatus.ok, res);
        return;

      case '/api/growth/timeline':
        final res = await _bridge.getGrowthTimeline();
        await _sendJson(request.response, HttpStatus.ok, res);
        return;

      // --- Renewal Workbench GET API routes ([D-1417]) ---

      case '/api/workspace/browse':
        final res = await _bridge.browseWorkspace(
          path: request.uri.queryParameters['path'],
        );
        await _sendJson(request.response, HttpStatus.ok, res);
        return;

      case '/api/chat/history':
        final rawMode = (request.uri.queryParameters['mode'] ?? 'single').trim();
        if (rawMode != 'single' && rawMode != 'group') {
          throw FormatException(
            'Invalid query "mode": "$rawMode". Expected "single" or "group".',
          );
        }
        final limitRaw = request.uri.queryParameters['limit'];
        var limit = 200;
        if (limitRaw != null && limitRaw.trim().isNotEmpty) {
          final parsed = int.tryParse(limitRaw.trim());
          if (parsed == null || parsed <= 0) {
            throw FormatException(
              'Invalid query "limit": "$limitRaw". Expected a positive integer.',
            );
          }
          limit = parsed;
        }
        final res = await _bridge.getChatHistory(
          mode: rawMode,
          personaId: request.uri.queryParameters['personaId'],
          limit: limit,
        );
        await _sendJson(request.response, HttpStatus.ok, res);
        return;

      case '/api/shared_boards':
        final res = await _bridge.listSharedBoards();
        await _sendJson(request.response, HttpStatus.ok, res);
        return;

      case '/api/shared_boards/get':
        final res = await _bridge.getSharedBoard(
          boardId: request.uri.queryParameters['boardId'],
        );
        await _sendJson(request.response, HttpStatus.ok, res);
        return;

      case '/api/growth/status':
        final limitRaw = request.uri.queryParameters['limit'] ??
            request.uri.queryParameters['recentJobLimit'];
        var limit = 30;
        if (limitRaw != null && limitRaw.trim().isNotEmpty) {
          final parsed = int.tryParse(limitRaw.trim());
          if (parsed == null || parsed <= 0) {
            throw FormatException(
              'Invalid query "limit": "$limitRaw". Expected a positive integer.',
            );
          }
          limit = parsed;
        }
        final res = await _bridge.getGrowthStatus(recentJobLimit: limit);
        await _sendJson(request.response, HttpStatus.ok, res);
        return;

      case '/api/settings/runtime':
        final res = await _bridge.getRuntimeSettings();
        await _sendJson(request.response, HttpStatus.ok, res);
        return;

      default:
        await _sendJson(request.response, HttpStatus.notFound, <String, dynamic>{
          'error': 'Not found: GET $path',
        });
    }
  }

  Future<void> _handleMutatingApi(
    String method,
    String path,
    Map<String, dynamic> body,
    HttpResponse response,
  ) async {
    if (method != 'POST') {
      await _sendJson(response, HttpStatus.methodNotAllowed, <String, dynamic>{
        'error': 'Method not allowed',
      });
      return;
    }

    switch (path) {
      case '/api/cards':
        final title = (body['title'] as String?)?.trim() ?? '';
        if (title.isEmpty) {
          throw const FormatException('Missing required "title".');
        }
        final res = await _bridge.createCard(
          taskId: body['taskId'] as String?,
          title: title,
          description: body['description'] as String?,
          parentTaskId: body['parentTaskId'] as String?,
          baseChangeId: body['baseChangeId'] as String?,
          model: body['model'] as String?,
          reasoningEffort: _optionalString(body, 'reasoningEffort') ??
              _optionalString(body, 'assignedReasoningEffort'),
          executionMode: (body['executionMode'] as String?) ?? 'single',
          autoStart: body['autoStart'] == true,
          prompt: body['prompt'] as String?,
        );
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/cards/run':
        final taskId = (body['taskId'] as String?)?.trim() ?? '';
        if (taskId.isEmpty) {
          throw const FormatException('Missing required "taskId".');
        }
        final runFuture = _bridge.enqueueRun(
          taskId: taskId,
          prompt: body['prompt'] as String?,
          model: body['model'] as String?,
          reasoningEffort: _optionalString(body, 'reasoningEffort'),
          executionMode: (body['executionMode'] as String?) ?? 'single',
        );
        unawaited(runFuture.catchError((_) => <String, dynamic>{}));
        await _sendJson(response, HttpStatus.ok, <String, dynamic>{
          'ok': true,
          'queued': true,
          'taskId': taskId,
          'queuedRuns': _bridge.queuedRunCount,
        });
        return;

      case '/api/cards/edit':
        final taskId = (body['taskId'] as String?)?.trim() ?? '';
        final relativePath = (body['relativePath'] as String?)?.trim() ?? '';
        final content = body['content'];
        if (taskId.isEmpty || relativePath.isEmpty || content is! String) {
          throw const FormatException(
            'Requires "taskId", "relativePath", and string "content".',
          );
        }
        final res = await _bridge.editCard(
          taskId: taskId,
          relativePath: relativePath,
          content: content,
        );
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/model':
        final rawReset = body['resetToAuto'];
        if (rawReset != null && rawReset is! bool) {
          throw const FormatException('Field "resetToAuto" must be a boolean.');
        }
        final resetToAuto = rawReset == true;
        final model = _optionalString(body, 'model')?.trim();
        if (!resetToAuto && (model == null || model.isEmpty)) {
          throw const FormatException(
            'Missing required "model" (or set "resetToAuto": true).',
          );
        }
        final res = await _bridge.setModel(
          taskId: _optionalString(body, 'taskId'),
          personaId: _optionalString(body, 'personaId'),
          contextId: _optionalString(body, 'contextId'),
          model: model,
          resetToAuto: resetToAuto,
        );
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/reasoning_effort':
        final rawEffort = body['reasoningEffort'];
        if (rawEffort is! String || rawEffort.trim().isEmpty) {
          throw const FormatException(
            'Missing or invalid required "reasoningEffort".',
          );
        }
        final res = await _bridge.setReasoningEffort(
          taskId: _optionalString(body, 'taskId'),
          personaId: _optionalString(body, 'personaId'),
          contextId: _optionalString(body, 'contextId'),
          reasoningEffort: rawEffort,
        );
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/signal':
        final signal = (body['signal'] as String?)?.trim() ?? '';
        if (signal.isEmpty) {
          throw const FormatException('Missing required "signal".');
        }
        final pidRaw = body['pid'];
        final targetPid = pidRaw is num ? pidRaw.toInt() : null;
        final res = await _bridge.sendSignal(
          signal: signal,
          pid: targetPid,
          taskId: body['taskId'] as String?,
          constraintMessage: body['constraintMessage'] as String?,
          cascadeChildren: body['cascadeChildren'] != false,
        );
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/diff':
        final res = await _bridge.getDiff(
          rev: body['rev'] as String?,
          taskId: (body['taskId'] as String?) ?? (body['cardId'] as String?),
        );
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/permissions/policy':
        final rawAutoApprove = body['autoApprove'];
        if (rawAutoApprove != null && rawAutoApprove is! bool) {
          throw const FormatException('Field "autoApprove" must be a boolean.');
        }
        final policy = _optionalString(body, 'policy');
        final res = _bridge.setPermissionPolicy(
          autoApprove: rawAutoApprove as bool?,
          policy: policy,
        );
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/permissions/respond':
        final requestId = (body['requestId'] as String?)?.trim() ?? '';
        final optionId = (body['optionId'] as String?)?.trim() ?? '';
        if (requestId.isEmpty || optionId.isEmpty) {
          throw const FormatException(
            'Requires "requestId" and "optionId".',
          );
        }
        final res = await _bridge.respondPermission(
          requestId: requestId,
          optionId: optionId,
        );
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/squash':
        final res = await _bridge.squash(
          taskId: (body['taskId'] as String?) ?? (body['cardId'] as String?),
          message: body['message'] as String?,
        );
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/shutdown':
        await _sendJson(
          response,
          HttpStatus.ok,
          <String, dynamic>{'ok': true, 'shuttingDown': true},
        );
        unawaited(shutdown());
        return;

      // --- Phase 4 Workbench API routes ([D-917] §3.2) ---

      case '/api/chat/send':
        final message = (_optionalString(body, 'message') ?? '').trim();
        final images = _readImagePayloads(body);
        if (message.isEmpty && images.isEmpty) {
          throw const FormatException('Missing required "message" or "images".');
        }
        final res = await _bridge.sendChatPrompt(
          message: message,
          images: images,
          targetPersonaId: body['targetPersonaId'] as String?,
          contextId: (body['contextId'] as String?) ?? 'chat:main',
          modelOverride: (body['model'] as String?) ??
              (body['modelOverride'] as String?),
          reasoningEffortOverride: _optionalString(body, 'reasoningEffort') ??
              _optionalString(body, 'reasoningEffortOverride'),
        );
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/chat/cancel':
        final res = await _bridge.cancelChatPrompt(
          personaId: body['personaId'] as String?,
          contextId: (body['contextId'] as String?) ?? 'chat:main',
        );
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/personas/reload':
        final res = await _bridge.reloadPersonaContext(
          personaId: body['personaId'] as String?,
          contextId: (body['contextId'] as String?) ?? 'chat:main',
        );
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/board/create':
        final title = (body['title'] as String?)?.trim() ?? '';
        if (title.isEmpty) {
          throw const FormatException('Missing required "title".');
        }
        final rawBudget = body['budget'];
        final budget = rawBudget is Map
            ? Map<String, dynamic>.from(rawBudget)
            : null;
        final dependsOnCardIds = _optionalStringList(body, 'dependsOnCardIds');
        final res = await _bridge.createBoardCard(
          cardId: (body['cardId'] as String?) ?? (body['taskId'] as String?),
          title: title,
          description: body['description'] as String?,
          acceptanceCriteria: body['acceptanceCriteria'] as String?,
          assigneePersonaId: body['assigneePersonaId'] as String?,
          reviewerPersonaId: body['reviewerPersonaId'] as String?,
          targetWorkspaceDir: body['targetWorkspaceDir'] as String?,
          parentTaskId: body['parentTaskId'] as String?,
          dependsOnCardIds: dependsOnCardIds,
          assignedModel: (body['assignedModel'] as String?) ??
              (body['model'] as String?),
          assignedReasoningEffort:
              _optionalString(body, 'assignedReasoningEffort') ??
                  _optionalString(body, 'reasoningEffort'),
          autoStart: body['autoStart'] == true,
          maxReworks: (body['maxReworks'] as num?)?.toInt(),
          maxReplans: (body['maxReplans'] as num?)?.toInt(),
          budget: budget,
          sortOrder: (body['sortOrder'] as num?)?.toInt(),
          position: _optionalString(body, 'position'),
          originChatContextId: _optionalString(body, 'originChatContextId'),
          originPersonaId: _optionalString(body, 'originPersonaId'),
        );
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/board/transition':
        final cardId = ((body['cardId'] as String?) ??
                (body['taskId'] as String?) ??
                '')
            .trim();
        final toState = (body['toState'] as String?)?.trim() ?? '';
        if (cardId.isEmpty || toState.isEmpty) {
          throw const FormatException('Requires "cardId" and "toState".');
        }
        final res = await _bridge.transitionBoardCard(
          cardId: cardId,
          toState: toState,
          comment: body['comment'] as String?,
          actorType: (body['actorType'] as String?)?.trim().isNotEmpty == true
              ? (body['actorType'] as String).trim()
              : 'human',
          actorPersonaId: body['actorPersonaId'] as String?,
          originChatContextId: _optionalString(body, 'originChatContextId'),
          originPersonaId: _optionalString(body, 'originPersonaId'),
          dispatchNextReady: body['dispatchNextReady'] is bool
              ? body['dispatchNextReady'] as bool
              : null,
        );
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/board/answer':
        final cardId = ((body['cardId'] as String?) ??
                (body['taskId'] as String?) ??
                '')
            .trim();
        final answerText = (_optionalString(body, 'answerText') ?? '').trim();
        final selectedOption =
            (_optionalString(body, 'selectedOption') ?? '').trim();
        final rawContinue = body['continueRun'];
        if (rawContinue != null && rawContinue is! bool) {
          throw const FormatException('Field "continueRun" must be a boolean.');
        }
        final continueRun = rawContinue == true;
        if (cardId.isEmpty ||
            (!continueRun && answerText.isEmpty && selectedOption.isEmpty)) {
          throw const FormatException(
            'Requires "cardId" and non-empty "answerText" or "selectedOption" (or "continueRun": true).',
          );
        }
        final rawUpdatedBudget = body['updatedBudget'];
        final updatedBudget = rawUpdatedBudget is Map
            ? Map<String, dynamic>.from(rawUpdatedBudget)
            : null;
        final res = await _bridge.answerBoardInput(
          cardId: cardId,
          answerText: answerText.isNotEmpty ? answerText : selectedOption,
          selectedOption: selectedOption.isNotEmpty ? selectedOption : null,
          updatedBudget: updatedBudget,
          continueRun: continueRun,
          wait: body['wait'] == true,
        );
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/board/review':
        final cardId = ((_optionalString(body, 'cardId') ??
                    _optionalString(body, 'taskId')) ??
                '')
            .trim();
        if (cardId.isEmpty) {
          throw const FormatException('Missing required "cardId".');
        }
        final res = await _bridge.triggerBoardReview(
          cardId: cardId,
          reviewerPersonaId: _optionalString(body, 'reviewerPersonaId'),
          wait: body['wait'] == true,
        );
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/settings/runtime':
        int? chatSteps;
        int? kanbanSteps;
        if (body.containsKey('chatMaxStepsPerTurn') &&
            body['chatMaxStepsPerTurn'] != null) {
          final raw = body['chatMaxStepsPerTurn'];
          if (raw is! int || raw < 1 || raw > 1000) {
            throw const FormatException(
              'Field "chatMaxStepsPerTurn" must be an integer between 1 and 1000.',
            );
          }
          chatSteps = raw;
        }
        if (body.containsKey('kanbanMaxStepsPerTurn') &&
            body['kanbanMaxStepsPerTurn'] != null) {
          final raw = body['kanbanMaxStepsPerTurn'];
          if (raw is! int || raw < 1 || raw > 1000) {
            throw const FormatException(
              'Field "kanbanMaxStepsPerTurn" must be an integer between 1 and 1000.',
            );
          }
          kanbanSteps = raw;
        }
        if (chatSteps == null && kanbanSteps == null) {
          throw const FormatException(
            'Requires at least one of "chatMaxStepsPerTurn" or "kanbanMaxStepsPerTurn".',
          );
        }
        final res = await _bridge.updateRuntimeSettings(
          chatMaxStepsPerTurn: chatSteps,
          kanbanMaxStepsPerTurn: kanbanSteps,
        );
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/growth/revert':
        final changeId = (body['changeId'] as String?)?.trim() ?? '';
        final jobId = (body['jobId'] as String?)?.trim() ?? '';
        if (changeId.isEmpty && jobId.isEmpty) {
          throw const FormatException('Requires "changeId" or "jobId".');
        }
        final res = await _bridge.revertGrowth(
          changeId: changeId.isNotEmpty ? changeId : null,
          jobId: jobId.isNotEmpty ? jobId : null,
          reason: body['reason'] as String?,
        );
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/skills/promote':
        final personaId = (body['personaId'] as String?)?.trim() ?? '';
        final skillName = (body['skillName'] as String?)?.trim() ?? '';
        if (personaId.isEmpty || skillName.isEmpty) {
          throw const FormatException('Requires "personaId" and "skillName".');
        }
        final res = await _bridge.promoteSharedSkill(
          personaId: personaId,
          skillName: skillName,
        );
        await _sendJson(response, HttpStatus.ok, res);
        return;

      // --- Renewal Workbench POST API routes ([D-1417]) ---

      case '/api/workspace/switch':
        final botHomeArg = body.containsKey('botHome')
            ? _optionalString(body, 'botHome')
            : _optionalString(body, 'agentHomeDir');
        final res = await _bridge.switchWorkspace(
          cwd: _optionalString(body, 'cwd'),
          botHome: botHomeArg,
          initJjIfMissing: body['initJjIfMissing'] == true,
          detachBotHome: body['detachBotHome'] == true,
          cancelActiveChat: body['cancelActiveChat'] != false,
        );
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/chat/group/send':
        final message = (_optionalString(body, 'message') ?? '').trim();
        final images = _readImagePayloads(body);
        if (message.isEmpty && images.isEmpty) {
          throw const FormatException('Missing required "message" or "images".');
        }
        var maxBotTurns = 6;
        if (body.containsKey('maxBotTurns') && body['maxBotTurns'] != null) {
          final rawTurns = body['maxBotTurns'];
          if (rawTurns is! num) {
            throw const FormatException('Field "maxBotTurns" must be an integer.');
          }
          maxBotTurns = rawTurns.toInt();
          if (maxBotTurns < 1 || maxBotTurns > 30) {
            throw const FormatException(
              'Field "maxBotTurns" must be between 1 and 30.',
            );
          }
        }
        final res = await _bridge.sendGroupChat(
          message: message,
          images: images,
          maxBotTurns: maxBotTurns,
          defaultResponderPersonaId:
              _optionalString(body, 'defaultResponderPersonaId'),
          interrupt: body['interrupt'] == true,
        );
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/chat/group/cancel':
        final res = await _bridge.cancelGroupChat();
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/board/update':
        final cardId = (_optionalString(body, 'cardId') ??
                _optionalString(body, 'taskId') ??
                '')
            .trim();
        if (cardId.isEmpty) {
          throw const FormatException('Missing required "cardId".');
        }
        final patch = Map<String, dynamic>.from(body);
        patch['cardId'] = cardId;
        if (patch.containsKey('dependsOnCardIds') &&
            patch['dependsOnCardIds'] != null) {
          patch['dependsOnCardIds'] = _optionalStringList(
            patch,
            'dependsOnCardIds',
          );
        }
        final res = await _bridge.updateBoardCard(patch);
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/board/reorder':
        final res = await _bridge.reorderBoardCards(body);
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/board/decompose':
        final res = await _bridge.decomposeBoardPreview(body);
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/board/batch_create':
        final rawItems = body['items'];
        if (rawItems is! List || rawItems.isEmpty) {
          throw const FormatException(
            'Field "items" must be a non-empty array.',
          );
        }
        for (final entry in rawItems) {
          if (entry is! Map) {
            throw const FormatException(
              'Each entry of "items" must be an object.',
            );
          }
          if (entry.containsKey('dependsOnCardIds') &&
              entry['dependsOnCardIds'] != null) {
            _optionalStringList(
              Map<String, dynamic>.from(entry),
              'dependsOnCardIds',
            );
          }
        }
        final res = await _bridge.batchCreateBoardCards(body);
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/board/retry_integrate':
        final cardId = (_optionalString(body, 'cardId') ??
                _optionalString(body, 'taskId') ??
                '')
            .trim();
        if (cardId.isEmpty) {
          throw const FormatException('Missing required "cardId".');
        }
        final actorId = (_optionalString(body, 'actorId') ?? '').trim();
        final res = await _bridge.boardRetryIntegrate(
          cardId: cardId,
          actorId: actorId.isNotEmpty ? actorId : 'user',
        );
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/board/archive':
        final cardId = (_optionalString(body, 'cardId') ??
                _optionalString(body, 'taskId') ??
                '')
            .trim();
        if (cardId.isEmpty) {
          throw const FormatException('Missing required "cardId".');
        }
        if (body.containsKey('abandonChange') &&
            body['abandonChange'] != null &&
            body['abandonChange'] is! bool) {
          throw const FormatException(
            'Field "abandonChange" must be a boolean.',
          );
        }
        final res = await _bridge.boardArchive(
          cardId: cardId,
          abandonChange: body['abandonChange'] == true,
        );
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/board/delete':
        final cardId = (_optionalString(body, 'cardId') ??
                _optionalString(body, 'taskId') ??
                '')
            .trim();
        if (cardId.isEmpty) {
          throw const FormatException('Missing required "cardId".');
        }
        if (body.containsKey('abandonChange') &&
            body['abandonChange'] != null &&
            body['abandonChange'] is! bool) {
          throw const FormatException(
            'Field "abandonChange" must be a boolean.',
          );
        }
        if (body.containsKey('force') &&
            body['force'] != null &&
            body['force'] is! bool) {
          throw const FormatException(
            'Field "force" must be a boolean.',
          );
        }
        final res = await _bridge.boardDelete(
          cardId: cardId,
          abandonChange: body['abandonChange'] is bool
              ? body['abandonChange'] as bool
              : null,
          force: body['force'] is bool ? body['force'] as bool : null,
        );
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/board/batch_delete':
        List<String>? cardIds;
        if (body.containsKey('cardIds') && body['cardIds'] != null) {
          final raw = body['cardIds'];
          if (raw is! List) {
            throw const FormatException(
              'Field "cardIds" must be an array of strings.',
            );
          }
          cardIds = <String>[];
          for (final item in raw) {
            if (item is! String || item.trim().isEmpty) {
              throw const FormatException(
                'Entries in "cardIds" must be non-empty strings.',
              );
            }
            cardIds.add(item.trim());
          }
        }
        List<String>? states;
        if (body.containsKey('states') && body['states'] != null) {
          final raw = body['states'];
          if (raw is! List) {
            throw const FormatException(
              'Field "states" must be an array of strings.',
            );
          }
          states = <String>[];
          for (final item in raw) {
            if (item is! String || item.trim().isEmpty) {
              throw const FormatException(
                'Entries in "states" must be non-empty strings.',
              );
            }
            states.add(item.trim());
          }
        }
        if ((cardIds == null || cardIds.isEmpty) &&
            (states == null || states.isEmpty)) {
          throw const FormatException(
            'Requires at least one of non-empty "cardIds" or "states".',
          );
        }
        if (body.containsKey('abandonChange') &&
            body['abandonChange'] != null &&
            body['abandonChange'] is! bool) {
          throw const FormatException(
            'Field "abandonChange" must be a boolean.',
          );
        }
        if (body.containsKey('force') &&
            body['force'] != null &&
            body['force'] is! bool) {
          throw const FormatException(
            'Field "force" must be a boolean.',
          );
        }
        final res = await _bridge.boardBatchDelete(
          cardIds: cardIds,
          states: states,
          abandonChange: body['abandonChange'] is bool
              ? body['abandonChange'] as bool
              : null,
          force: body['force'] is bool ? body['force'] as bool : null,
        );
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/board/plan_squash':
        final planDir = _optionalString(body, 'planDir');
        final cardId =
            _optionalString(body, 'cardId') ?? _optionalString(body, 'taskId');
        final message = _optionalString(body, 'message');
        if ((planDir == null || planDir.trim().isEmpty) &&
            (cardId == null || cardId.trim().isEmpty)) {
          throw const FormatException(
            'Requires at least one of "planDir" or "cardId".',
          );
        }
        final res = await _bridge.boardPlanSquash(
          planDir: planDir,
          cardId: cardId,
          message: message,
        );
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/shared_boards/save':
        final mode = (_optionalString(body, 'mode') ?? 'overwrite').trim();
        if (mode != 'clear' && body['contentMarkdown'] is! String) {
          throw const FormatException(
            'Requires string "contentMarkdown" unless mode is "clear".',
          );
        }
        final res = await _bridge.saveSharedBoard(body);
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/shared_boards/activate':
        final boardId = (_optionalString(body, 'boardId') ?? '').trim();
        if (boardId.isEmpty) {
          throw const FormatException('Missing required "boardId".');
        }
        final res = await _bridge.activateSharedBoard(boardId: boardId);
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/shared_boards/delete':
        final boardId = (_optionalString(body, 'boardId') ?? '').trim();
        if (boardId.isEmpty) {
          throw const FormatException('Missing required "boardId".');
        }
        final res = await _bridge.deleteSharedBoard(boardId: boardId);
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/personas/create':
        final personaId = (_optionalString(body, 'personaId') ?? '').trim();
        if (personaId.isEmpty) {
          throw const FormatException('Missing required "personaId".');
        }
        final res = await _bridge.createPersona(body);
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/personas/update':
        final personaId = (_optionalString(body, 'personaId') ?? '').trim();
        if (personaId.isEmpty) {
          throw const FormatException('Missing required "personaId".');
        }
        final res = await _bridge.updatePersona(body);
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/personas/delete':
        final personaId = (_optionalString(body, 'personaId') ?? '').trim();
        if (personaId.isEmpty) {
          throw const FormatException('Missing required "personaId".');
        }
        final res = await _bridge.deletePersona(personaId: personaId);
        await _sendJson(response, HttpStatus.ok, res);
        return;

      case '/api/growth/reflect':
        final res = await _bridge.triggerReflect(
          personaId: _optionalString(body, 'personaId'),
          wait: body['wait'] == true,
        );
        await _sendJson(response, HttpStatus.ok, res);
        return;

      default:
        await _sendJson(response, HttpStatus.notFound, <String, dynamic>{
          'error': 'Not found: $path',
        });
    }
  }

  Future<void> _sendRpcError(
    HttpResponse response,
    WireJsonRpcException e,
  ) async {
    int statusCode = HttpStatus.badRequest;
    String? reason;
    if (e.data is Map) {
      final dataMap = Map<String, dynamic>.from(e.data as Map);
      final rawReason = dataMap['reason'] ?? dataMap['errorCode'];
      if (rawReason is String && rawReason.isNotEmpty) {
        reason = rawReason;
        if (reason == 'SEGREGATION_OF_DUTIES_VIOLATION' ||
            reason == 'BOT_MODE_REQUIRED' ||
            reason == 'APPROVAL_DENIED' ||
            reason == 'APPROVAL_GATE_REQUIRED') {
          statusCode = HttpStatus.forbidden;
        } else if (reason == 'CARD_HAS_CONFLICTS' ||
            reason == 'INVALID_BOARD_TRANSITION' ||
            reason == 'CARD_NOT_AWAITING_INPUT' ||
            reason == 'TASK_HAS_DESCENDANTS' ||
            reason == 'GROWTH_REVERT_CONFLICT' ||
            reason == 'JOB_NOT_CONFLICT_PENDING' ||
            reason == 'PROMPT_ALREADY_ACTIVE' ||
            reason == 'PERSONA_ALREADY_EXISTS' ||
            reason == 'CARD_ALREADY_EXISTS' ||
            reason == 'PERSONA_IN_USE' ||
            reason == 'GROUP_CHAT_ALREADY_ACTIVE' ||
            reason == 'CANNOT_RETARGET_ACTIVE_CARD' ||
            reason == 'WORKSPACE_HAS_CHANGES' ||
            reason == 'SHARED_BOARD_TEXT_NOT_FOUND' ||
            reason == 'BOT_JOBS_ACTIVE' ||
            reason == 'CARD_NOT_IN_REVIEW' ||
            reason == 'CARD_REVIEW_ALREADY_ACTIVE' ||
            reason == 'UNMET_CARD_DEPENDENCIES' ||
            reason == 'CARD_STILL_HAS_CONFLICTS' ||
            reason == 'HAS_UNARCHIVED_DESCENDANT_WORKSPACES' ||
            reason == 'REFERENCED_BY_DEPENDENT_CARDS' ||
            reason == 'PLAN_SQUASH_UNSAFE_RANGE' ||
            reason == 'PLAN_SQUASH_STALE_STATE' ||
            reason == 'MAINLINE_WORKING_COPY_CONFLICT' ||
            reason == 'MAINLINE_ALREADY_HAS_CONFLICTS' ||
            reason == 'DIVERGENT_CARD_CHANGE' ||
            reason == 'CARD_IS_ACTIVE') {
          statusCode = HttpStatus.conflict;
        } else if (reason == 'CARD_NOT_FOUND' ||
            reason == 'PERSONA_NOT_FOUND' ||
            reason == 'SHARED_BOARD_NOT_FOUND' ||
            reason == 'WORKSPACE_NOT_FOUND' ||
            reason == 'DIRECTORY_NOT_FOUND' ||
            reason == 'NO_READY_CARDS' ||
            reason == 'WORKING_CHANGE_NOT_FOUND') {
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
    await _sendJson(
      response,
      statusCode,
      <String, dynamic>{
        'error': e.message,
        'code': e.code,
        'reason': ?reason,
        if (e.data != null) 'data': e.data,
      },
    );
  }

  /// Broadcasts an already-redacted event emitted by `KanbanAcpBridge._emitEvent`.
  ///
  /// Contract ([D-1202]): MUST ONLY be called from the `_bridge.events` listener
  /// so events are redacted exactly once at `KanbanAcpBridge._emitEvent`.
  void _broadcastWs(Map<String, dynamic> event) {
    if (_wsClients.isEmpty) {
      return;
    }
    final payload = jsonEncode(event);
    for (final ws in _wsClients.toList(growable: false)) {
      try {
        if (ws.readyState == WebSocket.open) {
          ws.add(payload);
        } else {
          _wsClients.remove(ws);
        }
      } catch (_) {
        _wsClients.remove(ws);
      }
    }
  }

  String? _optionalString(Map<String, dynamic> body, String key) {
    final raw = body[key];
    if (raw == null) {
      return null;
    }
    if (raw is! String) {
      throw FormatException('Field "$key" must be a string.');
    }
    return raw;
  }

  List<String>? _optionalStringList(Map<String, dynamic> body, String key) {
    final raw = body[key];
    if (raw == null) {
      return null;
    }
    if (raw is! List) {
      throw FormatException('Field "$key" must be an array of strings.');
    }
    final result = <String>[];
    final seen = <String>{};
    for (final entry in raw) {
      if (entry is! String) {
        throw FormatException('Each entry of "$key" must be a string.');
      }
      final trimmed = entry.trim();
      if (trimmed.isNotEmpty && seen.add(trimmed)) {
        result.add(trimmed);
      }
    }
    return result;
  }

  /// Reads `images` from the request body, keeping only the allowed
  /// `{'mimeType', 'data'}` keys ([D-013]).
  List<Map<String, dynamic>> _readImagePayloads(Map<String, dynamic> body) {
    if (!body.containsKey('images') || body['images'] == null) {
      return const <Map<String, dynamic>>[];
    }
    final rawImages = body['images'];
    if (rawImages is! List) {
      throw const FormatException('Field "images" must be an array.');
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

  Future<Map<String, dynamic>> _readJsonBody(HttpRequest request) async {
    if (request.contentLength > maxJsonBodyBytes) {
      // Drain without buffering so the 413 response is not lost to a TCP reset.
      await request.drain<void>();
      throw const _JsonBodyTooLargeException();
    }
    final builder = BytesBuilder(copy: false);
    var overflowed = false;
    await for (final chunk in request) {
      if (overflowed) {
        continue;
      }
      builder.add(chunk);
      if (builder.length > maxJsonBodyBytes) {
        overflowed = true;
        builder.clear();
      }
    }
    if (overflowed) {
      throw const _JsonBodyTooLargeException();
    }
    final raw = utf8.decode(builder.takeBytes());
    if (raw.trim().isEmpty) {
      return <String, dynamic>{};
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('Request body must be a JSON object.');
    }
    return Map<String, dynamic>.from(decoded);
  }

  Future<void> _sendForbidden(HttpResponse response) async {
    await _sendJson(
      response,
      HttpStatus.forbidden,
      <String, dynamic>{'error': 'Forbidden: invalid Origin or CSRF token.'},
    );
  }

  Future<void> _sendJson(
    HttpResponse response,
    int statusCode,
    Map<String, dynamic> body,
  ) async {
    response.statusCode = statusCode;
    response.headers.contentType = ContentType.json;
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    response.write(jsonEncode(_bridge.redactor.redactJson(body)));
    await response.close();
  }

  /// Chained clean shutdown: close WS clients -> close HttpServer -> dispose daemon bridge ([D-322], [D-917]).
  Future<void> shutdown() async {
    if (_shuttingDown) {
      return _doneCompleter.future;
    }
    _shuttingDown = true;

    for (final sub in _signalSubs) {
      await sub.cancel();
    }
    _signalSubs.clear();
    await _stdinSub?.cancel();
    await _bridgeEventSub?.cancel();

    for (final ws in _wsClients.toList(growable: false)) {
      try {
        await ws.close();
      } catch (_) {}
    }
    _wsClients.clear();

    await _httpSub?.cancel();
    try {
      await _httpServer.close(force: true);
    } catch (_) {}

    await _bridge.dispose();

    if (!_doneCompleter.isCompleted) {
      _doneCompleter.complete();
    }
  }
}
