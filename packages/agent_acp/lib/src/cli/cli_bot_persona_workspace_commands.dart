import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_wire/agent_wire.dart';
import 'package:path/path.dart' as p;

import 'cli_mode_and_session_state.dart';

/// Handles Bot-mode target switching (`/use`), persona listing/inspection
/// (`/personas`), 3-context chat history (`/history`), and dynamic workspace
/// status/browse/switch (`/workspace`) commands ([D-1604], [D-1609], [D-1610]).
class CliBotPersonaWorkspaceCommands {
  CliBotPersonaWorkspaceCommands({
    required this.out,
    required this.peer,
    required this.state,
  });

  final StringSink out;
  final JsonRpcPeer peer;
  final CliSessionState state;

  /// Handles `/use [group | <personaId> | @<personaId>]` ([D-1604]).
  Future<CliLineAction> handleUse(String trimmed) async {
    if (!state.isBotMode) {
      out.writeln(
        '[Mode Error] Command "/use" is only available in Multi-Persona Bot mode (launch in a Bot Home repository or pass --bot-home <dir>).',
      );
      return const CliLineAction(failed: true);
    }

    final List<String> tokens;
    try {
      tokens = splitWireCommandArgs(trimmed);
    } on FormatException catch (e) {
      out.writeln('[Use Error] ${e.message}');
      return const CliLineAction(failed: true);
    }
    final args = tokens.skip(1).toList(growable: false);
    if (args.length > 1) {
      out.writeln(
        '[Use Error] Usage: /use [group | <personaId> | @<personaId>]',
      );
      return const CliLineAction(failed: true);
    }

    // `/use` with no arguments: display current target and cached 1:1 sessions.
    if (args.isEmpty) {
      out.writeln(
        '[Target] current=${state.targetSummary} session=${state.sessionId ?? '(none)'}',
      );
      final keys = state.directSessionsByLowerPersona.keys.toList()..sort();
      if (keys.isEmpty) {
        out.writeln('  (no cached 1:1 persona sessions)');
      } else {
        for (final key in keys) {
          final entry = state.directSessionsByLowerPersona[key]!;
          final isSelected = state.targetKind == CliTargetKind.direct &&
              state.activeDirectPersonaId?.toLowerCase() == key;
          final marker = isSelected ? '*' : ' ';
          out.writeln(
            '  $marker @${entry.personaId} -> ${entry.sessionId} [model=${entry.currentModel ?? '(default)'}]',
          );
        }
      }
      return const CliLineAction();
    }

    final rawTarget = args.first.trim();
    if (rawTarget.toLowerCase() == 'group') {
      if (state.baselineDefaultSession == null) {
        final opened = await _openPersonaDirectSession('default');
        if (opened == null) {
          return const CliLineAction(failed: true);
        }
        state.registerDirectSession(opened);
      }
      state.activateGroupTarget();
      out.writeln('[Target] Switched to group chat (chat:group).');
      return const CliLineAction();
    }

    final String? candidate;
    try {
      candidate = WorkspaceModeResolver.normalizePersonaToken(rawTarget);
    } on FormatException catch (e) {
      out.writeln('[Use Error] ${e.message}');
      return const CliLineAction(failed: true);
    }
    if (candidate == null) {
      out.writeln(
        '[Use Error] Usage: /use [group | <personaId> | @<personaId>]',
      );
      return const CliLineAction(failed: true);
    }

    // Fast path: cache hit -> instant restore with zero RPC calls.
    final cached = state.directSessionsByLowerPersona[candidate.toLowerCase()];
    if (cached != null) {
      state.activateDirectEntry(cached);
      out.writeln(
        '[Target] Switched to @${cached.personaId} (session=${cached.sessionId}, model=${cached.currentModel ?? '(default)'}).',
      );
      return const CliLineAction();
    }

    // Cache miss: pre-verify existence and canonical casing via zero-HTTP persona_inspect.
    var canonicalId = candidate;
    try {
      final inspectRaw = await peer.sendRequest(
        '_fm_agent_os/persona_inspect',
        <String, dynamic>{
          if (state.agentHomeDir != null) 'agentHomeDir': state.agentHomeDir,
          'personaId': candidate,
          'cwd': state.cwd,
        },
      );
      final inspectMap = cliAsStringMap(inspectRaw);
      final inspectedId = (inspectMap['personaId'] as String?)?.trim();
      if (inspectedId != null && inspectedId.isNotEmpty) {
        canonicalId = inspectedId;
      }
    } on JsonRpcException catch (e) {
      if (e.code != JsonRpcErrorCodes.methodNotFound) {
        out.writeln('[Use Error] (${e.code}) ${e.message}');
        return const CliLineAction(failed: true);
      }
      // Minimal mock daemon without persona_inspect: proceed with candidate.
    }

    final rechecked =
        state.directSessionsByLowerPersona[canonicalId.toLowerCase()];
    if (rechecked != null) {
      state.activateDirectEntry(rechecked);
      out.writeln(
        '[Target] Switched to @${rechecked.personaId} (session=${rechecked.sessionId}, model=${rechecked.currentModel ?? '(default)'}).',
      );
      return const CliLineAction();
    }

    final opened = await _openPersonaDirectSession(canonicalId);
    if (opened == null) {
      return const CliLineAction(failed: true);
    }

    state.activateDirectEntry(opened);
    out.writeln(
      '[Target] Switched to @${opened.personaId} (session=${opened.sessionId}, model=${opened.currentModel ?? '(default)'}).',
    );
    return const CliLineAction();
  }

  /// Lazily opens a `chat:direct:<personaId>` session via `session/new`.
  ///
  /// Returns `null` on failure after writing `[Use Error]` without mutating [state].
  Future<CliPersonaSessionEntry?> _openPersonaDirectSession(
    String personaId,
  ) async {
    final Object? raw;
    try {
      raw = await peer.sendRequest(
        'session/new',
        <String, dynamic>{
          'cwd': state.cwd,
          'mcpServers': state.mcpServersWire,
          '_meta': <String, dynamic>{
            if (state.agentHomeDir != null)
              'fm_agent_os/agentHomeDir': state.agentHomeDir,
            'fm_agent_os/personaId': personaId,
            'fm_agent_os/contextId': 'chat:direct:$personaId',
            if (state.maxContextTokens != null)
              'fm_agent_os/maxContextTokens': state.maxContextTokens,
          },
        },
      );
    } on JsonRpcException catch (e) {
      out.writeln('[Use Error] (${e.code}) ${e.message}');
      return null;
    }

    final resMap = cliAsStringMap(raw);
    final newSessionId = (resMap['sessionId'] as String?)?.trim() ?? '';
    if (newSessionId.isEmpty) {
      out.writeln(
        '[Use Error] Daemon returned an empty sessionId for persona "@$personaId".',
      );
      return null;
    }

    final meta = cliAsStringMap(resMap['_meta']);
    final rootsMeta = cliAsStringMap(meta['fm_agent_os/executionRoots']);
    final sessionKeyMeta = cliAsStringMap(meta['fm_agent_os/sessionKey']);
    final jjMeta = cliAsStringMap(meta['fm_agent_os/jj']);

    final resolvedPersona =
        (rootsMeta['personaId'] as String?)?.trim().isNotEmpty == true
            ? (rootsMeta['personaId'] as String).trim()
            : personaId;
    final resolvedContext =
        (sessionKeyMeta['contextId'] as String?)?.trim().isNotEmpty == true
            ? (sessionKeyMeta['contextId'] as String).trim()
            : 'chat:direct:$resolvedPersona';

    String? currentModel;
    var modelOptions = <Map<String, dynamic>>[];
    var currentEffort = ReasoningEffort.defaultToken;
    var effortOptions = <Map<String, dynamic>>[];

    final rawOptions = resMap['configOptions'];
    if (rawOptions is List) {
      for (final item in rawOptions) {
        if (item is! Map) {
          continue;
        }
        final opt = Map<String, dynamic>.from(item);
        if (opt['id'] == 'model') {
          currentModel = opt['currentValue'] as String?;
          final rawList = opt['options'];
          if (rawList is List) {
            modelOptions = rawList
                .whereType<Map<dynamic, dynamic>>()
                .map((m) => Map<String, dynamic>.from(m))
                .toList(growable: false);
          }
        } else if (opt['id'] == 'reasoning_effort') {
          final val = (opt['currentValue'] as String?)?.trim();
          if (val != null && val.isNotEmpty) {
            currentEffort = val;
          }
          final rawList = opt['options'];
          if (rawList is List) {
            effortOptions = rawList
                .whereType<Map<dynamic, dynamic>>()
                .map((m) => Map<String, dynamic>.from(m))
                .toList(growable: false);
          }
        }
      }
    }

    return CliPersonaSessionEntry(
      personaId: resolvedPersona,
      contextId: resolvedContext,
      sessionId: newSessionId,
      currentModel: currentModel,
      modelOptions: modelOptions,
      currentReasoningEffort: currentEffort,
      reasoningEffortOptions: effortOptions,
      jjChangeId: jjMeta['jjChangeId'] as String?,
      jjOpId: jjMeta['jjOpId'] as String?,
      txState: jjMeta['txState'] as String?,
    );
  }

  /// Handles `/personas [list | inspect <personaId>]` with zero HTTP calls ([D-1609]).
  Future<CliLineAction> handlePersonas(String trimmed) async {
    if (!state.isBotMode) {
      out.writeln(
        '[Mode Error] Command "/personas" is only available in Multi-Persona Bot mode (launch in a Bot Home repository or pass --bot-home <dir>).',
      );
      return const CliLineAction(failed: true);
    }

    final List<String> tokens;
    try {
      tokens = splitWireCommandArgs(trimmed);
    } on FormatException catch (e) {
      out.writeln('[Personas Error] ${e.message}');
      return const CliLineAction(failed: true);
    }
    final args = tokens.skip(1).toList(growable: false);

    if (args.isEmpty ||
        (args.length == 1 && args.first.toLowerCase() == 'list')) {
      return _handlePersonasList();
    }

    if (args.first.toLowerCase() == 'inspect') {
      if (args.length != 2) {
        out.writeln(
          '[Personas Error] Usage: /personas [list | inspect <personaId>]',
        );
        return const CliLineAction(failed: true);
      }
      final String? personaId;
      try {
        personaId = WorkspaceModeResolver.normalizePersonaToken(args[1]);
      } on FormatException catch (e) {
        out.writeln('[Personas Error] ${e.message}');
        return const CliLineAction(failed: true);
      }
      if (personaId == null) {
        out.writeln(
          '[Personas Error] Usage: /personas [list | inspect <personaId>]',
        );
        return const CliLineAction(failed: true);
      }
      return _handlePersonasInspect(personaId);
    }

    out.writeln(
      '[Personas Error] Usage: /personas [list | inspect <personaId>]',
    );
    return const CliLineAction(failed: true);
  }

  Future<CliLineAction> _handlePersonasList() async {
    try {
      final raw = await peer.sendRequest(
        '_fm_agent_os/persona_list',
        <String, dynamic>{
          if (state.sessionId != null) 'sessionId': state.sessionId,
          if (state.agentHomeDir != null) 'agentHomeDir': state.agentHomeDir,
          'cwd': state.cwd,
        },
      );
      final map = cliAsStringMap(raw);
      final personas = map['personas'] is List
          ? (map['personas'] as List<dynamic>)
              .map(cliAsStringMap)
              .toList(growable: false)
          : const <Map<String, dynamic>>[];
      final needsBootstrap = map['needsBootstrap'] == true;
      out.writeln(
        '[Personas] botHome=${map['agentHomeDir'] ?? state.agentHomeDir ?? '(none)'} count=${personas.length} needsBootstrap=$needsBootstrap',
      );
      for (final item in personas) {
        final personaId = (item['personaId'] as String?) ?? '(unknown)';
        final displayName = (item['displayName'] as String?) ?? personaId;
        final isSelected = state.targetKind == CliTargetKind.direct &&
            state.activeDirectPersonaId?.toLowerCase() ==
                personaId.toLowerCase();
        final marker = isSelected ? '*' : ' ';
        final model = item['directChatEffectiveModel'] ??
            item['effectiveModel'] ??
            '(default)';
        final layer = item['directChatModelResolutionLayer'] ??
            item['modelResolutionLayer'] ??
            'unknown';
        final effort = item['effectiveReasoningEffort'] ?? 'default';
        final personalCount = (item['personalSkillCount'] as num?)?.toInt() ?? 0;
        final sharedCount = (item['sharedSkillCount'] as num?)?.toInt() ?? 0;
        final totalSkills = personalCount + sharedCount;
        final bootstrapTag = (personaId == 'default' && needsBootstrap)
            ? ' [BOOTSTRAP_REQUIRED]'
            : '';
        out.writeln(
          '  $marker @$personaId ($displayName) model=$model (layer=$layer) effort=$effort skills=$totalSkills (personal=$personalCount, shared=$sharedCount)$bootstrapTag',
        );
      }
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      out.writeln('[Personas Error] (${e.code}) ${e.message}');
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> _handlePersonasInspect(String personaId) async {
    try {
      final raw = await peer.sendRequest(
        '_fm_agent_os/persona_inspect',
        <String, dynamic>{
          if (state.sessionId != null) 'sessionId': state.sessionId,
          if (state.agentHomeDir != null) 'agentHomeDir': state.agentHomeDir,
          'cwd': state.cwd,
          'personaId': personaId,
        },
      );
      final map = cliAsStringMap(raw);
      final resolvedId = (map['personaId'] as String?) ?? personaId;
      final manifest = cliAsStringMap(map['manifest']);
      final effortRes = cliAsStringMap(map['reasoningEffortResolution']);
      final files = cliAsStringMap(map['files']);
      final personalSkills = map['personalSkills'] is List
          ? (map['personalSkills'] as List<dynamic>)
              .map(cliAsStringMap)
              .toList(growable: false)
          : const <Map<String, dynamic>>[];
      final sharedSkills = map['sharedSkills'] is List
          ? (map['sharedSkills'] as List<dynamic>)
              .map(cliAsStringMap)
              .toList(growable: false)
          : const <Map<String, dynamic>>[];

      out.writeln(
        '[Persona Inspect] @$resolvedId (botHome=${map['agentHomeDir'] ?? state.agentHomeDir ?? '(none)'})',
      );
      out.writeln(
        '  manifest: displayName=${manifest['displayName'] ?? '(default)'} preferredModel=${manifest['preferredModel'] ?? '(none)'} fallbackModel=${manifest['fallbackModel'] ?? '(none)'} preferredEffort=${manifest['preferredReasoningEffort'] ?? '(none)'} temperature=${manifest['temperature'] ?? '(default)'}',
      );
      out.writeln(
        '  scope: allowedTools=${_formatList(manifest['allowedTools'])} writableSubpaths=${_formatList(manifest['writableSubpaths'])}',
      );
      out.writeln(
        '  model: effective=${map['effectiveModel'] ?? '(default)'} reason=${map['modelResolutionReason'] ?? 'unknown'}',
      );
      out.writeln(
        '  effort: requested=${effortRes['requestedEffort'] ?? 'default'} layer=${effortRes['selectedLayer'] ?? 'default'} wire=${effortRes['predictedWireField'] ?? '(none)'}=${effortRes['predictedWireValue'] ?? '(none)'}',
      );
      for (final fileName in const <String>[
        'WORKSPACE.md',
        'SOUL.md',
        'AGENTS.md',
        'MEMORY.md',
      ]) {
        final info = cliAsStringMap(files[fileName]);
        out.writeln(
          '  file $fileName: exists=${info['exists'] == true} chars=${(info['charCount'] as num?)?.toInt() ?? 0}',
        );
      }

      final personalNames = personalSkills
          .map((s) => (s['name'] as String?)?.trim() ?? '')
          .where((n) => n.isNotEmpty)
          .toList(growable: false);
      final sharedNames = sharedSkills
          .map((s) => (s['name'] as String?)?.trim() ?? '')
          .where((n) => n.isNotEmpty)
          .toList(growable: false);
      out.writeln(
        '  personalSkills (${personalNames.length}): ${personalNames.isEmpty ? '(none)' : personalNames.join(', ')}',
      );
      out.writeln(
        '  sharedSkills (${sharedNames.length}): ${sharedNames.isEmpty ? '(none)' : sharedNames.join(', ')}',
      );
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      out.writeln('[Personas Error] (${e.code}) ${e.message}');
      return const CliLineAction(failed: true);
    }
  }

  /// Handles `/history [group | single [<personaId>]] [--limit <n>]` ([D-1609]).
  Future<CliLineAction> handleHistory(String trimmed) async {
    final List<String> tokens;
    try {
      tokens = splitWireCommandArgs(trimmed);
    } on FormatException catch (e) {
      out.writeln('[History Error] ${e.message}');
      return const CliLineAction(failed: true);
    }
    final args = tokens.skip(1).toList(growable: false);

    int? limit;
    final positional = <String>[];
    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      if (arg == '--limit') {
        if (i + 1 >= args.length) {
          out.writeln(
            '[History Error] Missing value for --limit: expected an integer between 1 and 1000.',
          );
          return const CliLineAction(failed: true);
        }
        final rawLimit = args[++i];
        final parsed = _parseHistoryLimit(rawLimit);
        if (parsed == null) {
          return const CliLineAction(failed: true);
        }
        limit = parsed;
      } else if (arg.startsWith('--limit=')) {
        final rawLimit = arg.substring('--limit='.length);
        final parsed = _parseHistoryLimit(rawLimit);
        if (parsed == null) {
          return const CliLineAction(failed: true);
        }
        limit = parsed;
      } else if (arg.startsWith('-')) {
        out.writeln(
          '[History Error] Unknown option "$arg". Usage: /history [group | single [<personaId>]] [--limit <n>]',
        );
        return const CliLineAction(failed: true);
      } else {
        positional.add(arg);
      }
    }

    late final String mode;
    String? personaId;

    if (!state.isBotMode) {
      if (positional.isEmpty ||
          (positional.length == 1 && positional.first.toLowerCase() == 'single')) {
        mode = 'single';
        personaId = null;
      } else if (positional.first.toLowerCase() == 'group' ||
          (positional.first.toLowerCase() == 'single' &&
              positional.length >= 2)) {
        out.writeln(
          '[History Error] Group or persona chat history is only available in Bot mode.',
        );
        return const CliLineAction(failed: true);
      } else {
        out.writeln(
          '[History Error] Usage: /history [group | single [<personaId>]] [--limit <n>]',
        );
        return const CliLineAction(failed: true);
      }
    } else {
      if (positional.isEmpty) {
        if (state.targetKind == CliTargetKind.group) {
          mode = 'group';
          personaId = null;
        } else {
          mode = 'single';
          personaId = state.activeDirectPersonaId ?? 'default';
        }
      } else if (positional.first.toLowerCase() == 'group') {
        if (positional.length > 1) {
          out.writeln(
            '[History Error] Usage: /history [group | single [<personaId>]] [--limit <n>]',
          );
          return const CliLineAction(failed: true);
        }
        mode = 'group';
        personaId = null;
      } else if (positional.first.toLowerCase() == 'single') {
        if (positional.length > 2) {
          out.writeln(
            '[History Error] Usage: /history [group | single [<personaId>]] [--limit <n>]',
          );
          return const CliLineAction(failed: true);
        }
        mode = 'single';
        if (positional.length == 2) {
          try {
            personaId =
                WorkspaceModeResolver.normalizePersonaToken(positional[1]);
          } on FormatException catch (e) {
            out.writeln('[History Error] ${e.message}');
            return const CliLineAction(failed: true);
          }
          if (personaId == null) {
            out.writeln(
              '[History Error] Usage: /history [group | single [<personaId>]] [--limit <n>]',
            );
            return const CliLineAction(failed: true);
          }
        } else {
          personaId = state.activeDirectPersonaId ?? 'default';
        }
      } else {
        out.writeln(
          '[History Error] Usage: /history [group | single [<personaId>]] [--limit <n>]',
        );
        return const CliLineAction(failed: true);
      }
    }

    try {
      final raw = await peer.sendRequest(
        '_fm_agent_os/chat_history',
        <String, dynamic>{
          if (state.sessionId != null) 'sessionId': state.sessionId,
          if (state.isBotMode && state.agentHomeDir != null)
            'agentHomeDir': state.agentHomeDir,
          'cwd': state.cwd,
          'mode': mode,
          'personaId': ?personaId,
          'limit': ?limit,
        },
      );
      final map = cliAsStringMap(raw);
      final entries = map['entries'] is List
          ? (map['entries'] as List<dynamic>)
              .map(cliAsStringMap)
              .toList(growable: false)
          : const <Map<String, dynamic>>[];

      out.writeln(
        '[History] stream=${map['streamContextId'] ?? '(unknown)'} mode=${map['mode'] ?? mode} entries=${entries.length}',
      );
      if (entries.isEmpty) {
        out.writeln('  (no history entries)');
      } else {
        for (final entry in entries) {
          final ts = (entry['timestampUtc'] as String?) ?? '';
          final kind = (entry['kind'] as String?) ?? 'unknown';
          final text = (entry['text'] as String?) ?? '';
          final speaker = _formatHistorySpeaker(kind, entry['personaId']);
          out.writeln('  [$ts] [$kind] $speaker: $text');
        }
      }
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      out.writeln('[History Error] (${e.code}) ${e.message}');
      return const CliLineAction(failed: true);
    }
  }

  int? _parseHistoryLimit(String rawLimit) {
    final parsed = int.tryParse(rawLimit.trim());
    if (parsed == null || parsed < 1 || parsed > 1000) {
      out.writeln(
        '[History Error] Invalid --limit "$rawLimit": expected an integer between 1 and 1000.',
      );
      return null;
    }
    return parsed;
  }

  String _formatHistorySpeaker(String kind, Object? personaId) {
    switch (kind) {
      case 'user_message':
        return 'User';
      case 'bot_message':
        final pId = (personaId as String?)?.trim();
        return '@${(pId != null && pId.isNotEmpty) ? pId : 'bot'}';
      case 'task_notification':
        return 'Task';
      case 'system_notice':
        return 'System';
      default:
        final pId = (personaId as String?)?.trim();
        return (pId != null && pId.isNotEmpty) ? '@$pId' : kind;
    }
  }

  /// Handles `/workspace [status | browse [path] | switch <cwd> ...]` ([D-1610]).
  Future<CliLineAction> handleWorkspace(String trimmed) async {
    final List<String> tokens;
    try {
      tokens = splitWireCommandArgs(trimmed);
    } on FormatException catch (e) {
      out.writeln('[Workspace Error] ${e.message}');
      return const CliLineAction(failed: true);
    }
    final args = tokens.skip(1).toList(growable: false);

    if (args.isEmpty ||
        (args.length == 1 && args.first.toLowerCase() == 'status')) {
      out.writeln(
        '[Workspace] mode=${state.cliMode.wireValue} (${state.kernelModeWire}) cwd=${state.cwd} botHome=${state.agentHomeDir ?? '(none)'} target=${state.targetSummary} session=${state.sessionId ?? '(none)'} jjChange=${state.jjChangeId ?? '(none)'} jjOp=${state.jjOpId ?? '(none)'}',
      );
      return const CliLineAction();
    }

    final sub = args.first.toLowerCase();
    if (sub == 'browse') {
      return _handleWorkspaceBrowse(args.skip(1).toList(growable: false));
    }
    if (sub == 'switch') {
      return _handleWorkspaceSwitch(args.skip(1).toList(growable: false));
    }

    out.writeln(
      '[Workspace Error] Usage: /workspace [status | browse [path] | switch <cwd> [--bot-home <dir> | --detach-bot-home] [--init-jj]]',
    );
    return const CliLineAction(failed: true);
  }

  Future<CliLineAction> _handleWorkspaceBrowse(List<String> args) async {
    if (args.length > 1) {
      out.writeln('[Workspace Error] Usage: /workspace browse [path]');
      return const CliLineAction(failed: true);
    }
    final pathArg = args.isNotEmpty ? args.first.trim() : null;
    try {
      final raw = await peer.sendRequest(
        '_fm_agent_os/workspace_browse',
        <String, dynamic>{
          'sessionId': ?state.sessionId,
          if (pathArg != null && pathArg.isNotEmpty) 'path': pathArg,
        },
      );
      final map = cliAsStringMap(raw);
      final entries = map['entries'] is List
          ? (map['entries'] as List<dynamic>)
              .map(cliAsStringMap)
              .toList(growable: false)
          : const <Map<String, dynamic>>[];
      final truncatedTag = map['truncated'] == true ? ' (truncated)' : '';
      out.writeln(
        '[Workspace Browse] path=${map['currentPath'] ?? '(none)'} jj=${map['currentIsJjRepo'] == true} botSoul=${map['currentHasBotSoul'] == true} parent=${map['parentPath'] ?? '(none)'} entries=${entries.length}$truncatedTag',
      );
      for (final entry in entries) {
        final tags = <String>[];
        if (entry['isJjRepo'] == true) {
          tags.add('jj');
        }
        if (entry['hasBotSoul'] == true) {
          tags.add('bot');
        }
        if (entry['isGitRepo'] == true) {
          tags.add('git');
        }
        if (tags.isEmpty) {
          tags.add('dir');
        }
        out.writeln(
          '  ${entry['name']} [${tags.join(',')}] -> ${entry['path']}',
        );
      }
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      out.writeln(
        '[Workspace Error] (${_formatRpcErrorCode(e)}) ${e.message}',
      );
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> _handleWorkspaceSwitch(List<String> args) async {
    String? rawCwd;
    String? explicitBotHome;
    var detachBotHome = false;
    var initJj = false;

    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      if (arg == '--bot-home') {
        if (i + 1 >= args.length || args[i + 1].trim().isEmpty) {
          out.writeln(
            '[Workspace Error] Missing value for --bot-home.',
          );
          return const CliLineAction(failed: true);
        }
        explicitBotHome = args[++i].trim();
      } else if (arg.startsWith('--bot-home=')) {
        final val = arg.substring('--bot-home='.length).trim();
        if (val.isEmpty) {
          out.writeln('[Workspace Error] Missing value for --bot-home.');
          return const CliLineAction(failed: true);
        }
        explicitBotHome = val;
      } else if (arg == '--detach-bot-home') {
        detachBotHome = true;
      } else if (arg == '--init-jj') {
        initJj = true;
      } else if (arg.startsWith('-')) {
        out.writeln(
          '[Workspace Error] Unknown option "$arg". Usage: /workspace switch <cwd> [--bot-home <dir> | --detach-bot-home] [--init-jj]',
        );
        return const CliLineAction(failed: true);
      } else {
        if (rawCwd != null) {
          out.writeln(
            '[Workspace Error] Usage: /workspace switch <cwd> [--bot-home <dir> | --detach-bot-home] [--init-jj]',
          );
          return const CliLineAction(failed: true);
        }
        rawCwd = arg.trim();
      }
    }

    if (rawCwd == null || rawCwd.isEmpty) {
      out.writeln(
        '[Workspace Error] Usage: /workspace switch <cwd> [--bot-home <dir> | --detach-bot-home] [--init-jj]',
      );
      return const CliLineAction(failed: true);
    }

    if (explicitBotHome != null && detachBotHome) {
      out.writeln(
        '[Workspace Error] Cannot combine --bot-home and --detach-bot-home.',
      );
      return const CliLineAction(failed: true);
    }

    final normCwd = p.normalize(p.absolute(rawCwd));
    String? nextHomePreview;
    var shouldSendAgentHomeDir = false;
    if (detachBotHome) {
      nextHomePreview = null;
    } else if (explicitBotHome != null) {
      nextHomePreview = p.normalize(p.absolute(explicitBotHome));
      shouldSendAgentHomeDir = true;
    } else if (state.isBotMode && state.agentHomeDir != null) {
      nextHomePreview = state.agentHomeDir;
    } else if (!state.isBotMode &&
        WorkspaceModeResolver.isBotHomeDirectory(normCwd)) {
      nextHomePreview = normCwd;
      shouldSendAgentHomeDir = true;
    } else {
      nextHomePreview = null;
    }

    final prevHome = state.agentHomeDir;
    final botHomeChanged = (prevHome == null) != (nextHomePreview == null) ||
        (prevHome != null &&
            nextHomePreview != null &&
            !WorkspaceModeResolver.pathsEqual(prevHome, nextHomePreview));

    final params = <String, dynamic>{
      if (state.sessionId != null) 'primarySessionId': state.sessionId,
      'cwd': rawCwd,
      if (shouldSendAgentHomeDir && nextHomePreview != null)
        'agentHomeDir': nextHomePreview,
      if (detachBotHome) 'detachBotHome': true,
      if (initJj) 'initJjIfMissing': true,
      'cancelActiveChat': true,
      if (nextHomePreview != null && botHomeChanged)
        'targetPersonaId': 'default',
    };

    final Map<String, dynamic> res;
    state.suppressWorkspaceEventNotice = true;
    try {
      final raw = await peer.sendRequest(
        '_fm_agent_os/workspace_switch',
        params,
      );
      res = cliAsStringMap(raw);
    } on JsonRpcException catch (e) {
      out.writeln(
        '[Workspace Error] (${_formatRpcErrorCode(e)}) ${e.message}',
      );
      return const CliLineAction(failed: true);
    } finally {
      state.suppressWorkspaceEventNotice = false;
    }

    final newBotMode = res['botMode'] == true;
    final rawResCwd = (res['cwd'] as String?)?.trim();
    final effectiveNewCwd =
        (rawResCwd != null && rawResCwd.isNotEmpty) ? rawResCwd : normCwd;
    final rawResHome = (res['agentHomeDir'] as String?)?.trim();
    final effectiveNewHome =
        (rawResHome != null && rawResHome.isNotEmpty) ? rawResHome : null;

    final actualBotHomeChanged =
        (prevHome == null) != (effectiveNewHome == null) ||
            (prevHome != null &&
                effectiveNewHome != null &&
                !WorkspaceModeResolver.pathsEqual(prevHome, effectiveNewHome));

    if (!newBotMode) {
      state.directSessionsByLowerPersona.clear();
      state.baselineDefaultSession = null;
      state.cliMode = ResolvedCliMode.single;
      state.agentHomeDir = null;
      state.cwd = effectiveNewCwd;
      state.targetKind = CliTargetKind.single;
      state.activeDirectPersonaId = null;
    } else if (actualBotHomeChanged) {
      state.directSessionsByLowerPersona.clear();
      state.baselineDefaultSession = null;
      state.cliMode = ResolvedCliMode.bot;
      state.agentHomeDir = effectiveNewHome;
      state.cwd = effectiveNewCwd;
      state.targetKind = CliTargetKind.group;
      state.activeDirectPersonaId = null;
      if (state.sessionId != null && state.sessionId!.isNotEmpty) {
        final defaultEntry = CliPersonaSessionEntry(
          personaId: 'default',
          contextId: 'chat:direct:default',
          sessionId: state.sessionId!,
          currentModel: state.currentModel,
          modelOptions: state.modelOptions,
          currentReasoningEffort: state.currentReasoningEffort,
          reasoningEffortOptions: state.reasoningEffortOptions,
          jjChangeId: state.jjChangeId,
          jjOpId: state.jjOpId,
          txState: state.txState,
          totalTokensUsed: state.totalTokensUsed,
        );
        state.registerDirectSession(defaultEntry);
      }
    } else {
      state.retainOnlyActiveDirectSessionForSameBotHome();
      state.cliMode = ResolvedCliMode.bot;
      state.agentHomeDir = effectiveNewHome ?? state.agentHomeDir;
      state.cwd = effectiveNewCwd;
    }

    final resJjChange = (res['jjChangeId'] as String?)?.trim();
    final resJjOp = (res['jjOpId'] as String?)?.trim();
    if (resJjChange != null && resJjChange.isNotEmpty) {
      state.jjChangeId = resJjChange;
    }
    if (resJjOp != null && resJjOp.isNotEmpty) {
      state.jjOpId = resJjOp;
    }
    state.syncProjectedToBoundEntry();

    if (state.sessionId != null && state.sessionId!.isNotEmpty) {
      try {
        final statusRaw = await peer.sendRequest(
          '_fm_agent_os/status',
          <String, dynamic>{'sessionId': state.sessionId},
        );
        state.applyStatusSnapshot(cliAsStringMap(statusRaw));
      } on JsonRpcException {
        // Keep workspace_switch metadata if _fm_agent_os/status is unavailable.
      }
    }

    final resMode = (res['mode'] as String?) ?? state.kernelModeWire;
    out.writeln(
      '[Workspace Switched] mode=${state.cliMode.wireValue} ($resMode) cwd=${state.cwd} botHome=${state.agentHomeDir ?? '(none)'} jjChange=${state.jjChangeId ?? '(none)'}',
    );
    return const CliLineAction();
  }

  String _formatRpcErrorCode(JsonRpcException e) {
    final data = cliAsStringMap(e.data);
    final code = (data['code'] as String?)?.trim();
    final reason = (data['reason'] as String?)?.trim();
    final buf = StringBuffer('${e.code}');
    if (code != null && code.isNotEmpty) {
      buf.write(' $code');
    }
    if (reason != null && reason.isNotEmpty) {
      buf.write(':$reason');
    }
    return buf.toString();
  }

  String _formatList(Object? raw) {
    if (raw is List && raw.isNotEmpty) {
      return raw.map((e) => '$e').join(', ');
    }
    return '(all)';
  }
}
