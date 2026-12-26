import 'dart:io';

import 'kanban_api_router.dart';

/// Registers all 13 state, workspace, chat, group chat, and shared board routes
/// (5 GET + 8 POST) ([D-1924]).
void registerKanbanChatWorkspaceRoutes(KanbanApiRouter router) {
  router.registerGet('/api/state', (ctx) async {
    final state = await ctx.bridge.getState();
    return <String, dynamic>{
      ...state,
      'serverPid': pid,
    };
  });

  router.registerGet('/api/workspace/browse', (ctx) {
    return ctx.bridge.browseWorkspace(
      path: ctx.query.optionalString('path'),
    );
  });

  router.registerPost('/api/workspace/switch', (ctx) {
    final botHomeArg = ctx.body.containsKey('botHome')
        ? ctx.body.optionalString('botHome')
        : ctx.body.optionalString('agentHomeDir');
    return ctx.bridge.switchWorkspace(
      cwd: ctx.body.optionalString('cwd'),
      botHome: botHomeArg,
      initJjIfMissing: ctx.body.raw['initJjIfMissing'] == true,
      detachBotHome: ctx.body.raw['detachBotHome'] == true,
      cancelActiveChat: ctx.body.raw['cancelActiveChat'] != false,
    );
  });

  router.registerGet('/api/chat/history', (ctx) {
    final rawMode = (ctx.query.optionalString('mode') ?? 'single').trim();
    if (rawMode != 'single' && rawMode != 'group') {
      throw FormatException(
        'Invalid query "mode": "$rawMode". Expected "single" or "group".',
      );
    }
    final limitRaw = ctx.query.optionalString('limit');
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
    return ctx.bridge.getChatHistory(
      mode: rawMode,
      personaId: ctx.query.optionalString('personaId'),
      limit: limit,
    );
  });

  router.registerPost('/api/chat/new_session', (ctx) {
    final mode = (ctx.body.optionalString('mode') ?? 'single').trim().toLowerCase();
    if (mode != 'single' && mode != 'group') {
      throw FormatException(
        'Invalid field "mode": "$mode". Expected "single" or "group".',
      );
    }
    return ctx.bridge.newChatSession(
      mode: mode,
      personaId: ctx.body.optionalString('personaId'),
    );
  });

  router.registerPost('/api/chat/send', (ctx) {
    final message = (ctx.body.optionalString('message') ?? '').trim();
    final images = readImagePayloads(ctx.body);
    if (message.isEmpty && images.isEmpty) {
      throw const FormatException('Missing required "message" or "images".');
    }
    return ctx.bridge.sendChatPrompt(
      message: message,
      images: images,
      targetPersonaId: ctx.body.optionalString('targetPersonaId'),
      contextId: ctx.body.optionalString('contextId') ?? 'chat:main',
      modelOverride: ctx.body.optionalString('model') ??
          ctx.body.optionalString('modelOverride'),
      reasoningEffortOverride: ctx.body.optionalString('reasoningEffort') ??
          ctx.body.optionalString('reasoningEffortOverride'),
    );
  });

  router.registerPost('/api/chat/cancel', (ctx) {
    return ctx.bridge.cancelChatPrompt(
      personaId: ctx.body.optionalString('personaId'),
      contextId: ctx.body.optionalString('contextId') ?? 'chat:main',
    );
  });

  router.registerPost('/api/chat/group/send', (ctx) {
    final message = (ctx.body.optionalString('message') ?? '').trim();
    final images = readImagePayloads(ctx.body);
    if (message.isEmpty && images.isEmpty) {
      throw const FormatException('Missing required "message" or "images".');
    }
    var protocol = 'brainstorm';
    if (ctx.body.containsKey('protocol') && ctx.body.raw['protocol'] != null) {
      final rawProtocol = ctx.body.raw['protocol'];
      if (rawProtocol is! String) {
        throw const FormatException(
          'Field "protocol" must be one of: brainstorm, delphi, debate.',
        );
      }
      final normalized = rawProtocol.trim().toLowerCase();
      if (normalized != 'brainstorm' &&
          normalized != 'delphi' &&
          normalized != 'debate') {
        throw const FormatException(
          'Field "protocol" must be one of: brainstorm, delphi, debate.',
        );
      }
      protocol = normalized;
    }
    var maxBotTurns = 6;
    if (ctx.body.containsKey('maxBotTurns') &&
        ctx.body.raw['maxBotTurns'] != null) {
      final rawTurns = ctx.body.raw['maxBotTurns'];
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
    return ctx.bridge.sendGroupChat(
      message: message,
      images: images,
      protocol: protocol,
      maxBotTurns: maxBotTurns,
      defaultResponderPersonaId:
          ctx.body.optionalString('defaultResponderPersonaId'),
      interrupt: ctx.body.raw['interrupt'] == true,
    );
  });

  router.registerPost('/api/chat/group/cancel', (ctx) {
    return ctx.bridge.cancelGroupChat();
  });

  router.registerGet('/api/shared_boards', (ctx) {
    return ctx.bridge.listSharedBoards();
  });

  router.registerGet('/api/shared_boards/get', (ctx) {
    return ctx.bridge.getSharedBoard(
      boardId: ctx.query.optionalString('boardId'),
    );
  });

  router.registerPost('/api/shared_boards/save', (ctx) {
    final mode = (ctx.body.optionalString('mode') ?? 'overwrite').trim();
    if (mode != 'clear' && ctx.body.raw['contentMarkdown'] is! String) {
      throw const FormatException(
        'Requires string "contentMarkdown" unless mode is "clear".',
      );
    }
    return ctx.bridge.saveSharedBoard(ctx.body.raw);
  });

  router.registerPost('/api/shared_boards/activate', (ctx) {
    final boardId = ctx.body.requireString(
      'boardId',
      message: 'Missing required "boardId".',
    );
    return ctx.bridge.activateSharedBoard(boardId: boardId);
  });

  router.registerPost('/api/shared_boards/delete', (ctx) {
    final boardId = ctx.body.requireString(
      'boardId',
      message: 'Missing required "boardId".',
    );
    return ctx.bridge.deleteSharedBoard(boardId: boardId);
  });
}
