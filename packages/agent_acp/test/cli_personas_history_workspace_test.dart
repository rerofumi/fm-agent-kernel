import 'dart:async';
import 'dart:io';

import 'package:agent_acp/agent_acp.dart';
import 'package:agent_acp/src/cli/cli_bot_persona_workspace_commands.dart';
import 'package:agent_acp/src/cli/cli_mode_and_session_state.dart';
import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_wire/agent_wire.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/acp_test_support.dart';

/// Recording spy `JsonRpcPeer` for testing zero-RPC paths and mock error/failure cases.
class _MockRpcPeer extends JsonRpcPeer {
  _MockRpcPeer(this._handler)
      : super(
          input: const Stream<List<int>>.empty(),
          output: _NullStreamSink(),
        );

  final Future<Object?> Function(String method, Map<String, dynamic> params)
      _handler;
  final List<({String method, Map<String, dynamic> params})> recordedCalls =
      <({String method, Map<String, dynamic> params})>[];

  @override
  Future<Object?> sendRequest(
    String method,
    Map<String, dynamic>? params, {
    Duration? timeout,
    Future<void>? onCancel,
    bool Function()? isCancelled,
    FutureOr<void> Function(Object requestId)? onCancelledNotify,
  }) async {
    final copy = Map<String, dynamic>.from(params ?? const <String, dynamic>{});
    recordedCalls.add((method: method, params: copy));
    return _handler(method, copy);
  }
}

class _NullStreamSink implements StreamSink<List<int>> {
  @override
  void add(List<int> event) {}

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<void> addStream(Stream<List<int>> stream) async {}

  @override
  Future<void> close() async {}

  @override
  Future<void> get done async {}
}

void main() {
  late Directory tempRoot;
  late Directory botHomeDir;
  late Directory bootstrapBotHomeDir;
  late Directory projectRepoDir;
  late Directory secondRepoDir;
  late Directory nonJjDir;

  void initJjRepo(Directory dir) {
    final res = Process.runSync(
      'jj',
      const <String>['--no-pager', 'git', 'init', '--colocate'],
      workingDirectory: dir.path,
      runInShell: false,
      environment: JjDriver.buildNonInteractiveEnvironment(),
    );
    expect(res.exitCode, equals(0), reason: '${res.stderr}');
    Process.runSync(
      'jj',
      const <String>['--no-pager', 'config', 'set', '--repo', 'user.name', 'WP2'],
      workingDirectory: dir.path,
      runInShell: false,
      environment: JjDriver.buildNonInteractiveEnvironment(),
    );
    Process.runSync(
      'jj',
      const <String>[
        '--no-pager',
        'config',
        'set',
        '--repo',
        'user.email',
        'wp2@example.com',
      ],
      workingDirectory: dir.path,
      runInShell: false,
      environment: JjDriver.buildNonInteractiveEnvironment(),
    );
  }

  void createSkill(Directory skillsRoot, String skillName) {
    final dir = Directory(p.join(skillsRoot.path, skillName))
      ..createSync(recursive: true);
    File(p.join(dir.path, 'SKILL.md')).writeAsStringSync(
      '---\n'
      'name: $skillName\n'
      'description: Test skill $skillName\n'
      '---\n'
      '# $skillName\n',
    );
  }

  setUp(() {
    tempRoot = Directory.systemTemp.createTempSync('fm_wp2_test_');
    botHomeDir = Directory(p.join(tempRoot.path, 'bot_home'))..createSync();
    bootstrapBotHomeDir = Directory(p.join(tempRoot.path, 'bootstrap_bot_home'))
      ..createSync();
    projectRepoDir = Directory(p.join(tempRoot.path, 'project_repo'))
      ..createSync();
    secondRepoDir = Directory(p.join(tempRoot.path, 'second_repo'))
      ..createSync();
    nonJjDir = Directory(p.join(tempRoot.path, 'not_a_jj_dir'))..createSync();

    initJjRepo(botHomeDir);
    initJjRepo(bootstrapBotHomeDir);
    initJjRepo(projectRepoDir);
    initJjRepo(secondRepoDir);

    // Populate Bot Home (`default` + `reviewer` profile + personal/shared skills).
    File(p.join(botHomeDir.path, 'WORKSPACE.md'))
        .writeAsStringSync('# Workspace Notes\n');
    File(p.join(botHomeDir.path, 'SOUL.md'))
        .writeAsStringSync('# Default Partner Soul\n');
    File(p.join(botHomeDir.path, 'AGENTS.md'))
        .writeAsStringSync('# Default Rules\n');
    File(p.join(botHomeDir.path, 'MEMORY.md'))
        .writeAsStringSync('# Default Memory\n');
    createSkill(Directory(p.join(botHomeDir.path, 'shared', 'skills')),
        'shared_checklist');

    final reviewerDir = Directory(p.join(botHomeDir.path, 'profiles', 'reviewer'))
      ..createSync(recursive: true);
    File(p.join(reviewerDir.path, 'profile.yaml')).writeAsStringSync(
      'personaId: reviewer\n'
      'displayName: Code Reviewer\n'
      'preferredReasoningEffort: high\n',
    );
    File(p.join(reviewerDir.path, 'SOUL.md'))
        .writeAsStringSync('# Reviewer Soul\n');
    File(p.join(reviewerDir.path, 'AGENTS.md'))
        .writeAsStringSync('# Reviewer Rules\n');
    createSkill(Directory(p.join(reviewerDir.path, 'skills')), 'review_rubric');

    // Bootstrap-required Bot Home (has profile.yaml but no SOUL.md).
    File(p.join(bootstrapBotHomeDir.path, 'profile.yaml')).writeAsStringSync(
      'personaId: default\n'
      'displayName: Fresh Bot\n',
    );
  });

  tearDown(() {
    safeDeleteDir(tempRoot);
  });

  Future<
      ({
        InMemoryAcpStreamPair pair,
        AcpServer server,
        JsonRpcPeer client,
      })> startInMemoryServer() async {
    final pair = InMemoryAcpStreamPair();
    final server = AcpServer(
      peer: JsonRpcPeer(input: pair.serverIn, output: pair.serverOut),
    );
    final client = JsonRpcPeer(input: pair.clientIn, output: pair.clientOut);
    addTearDown(() async {
      await server.dispose();
      await pair.close();
    });
    return (pair: pair, server: server, client: client);
  }

  Future<CliPersonaSessionEntry> openInitialDirectSession(
    JsonRpcPeer client, {
    required String cwd,
    required String? agentHomeDir,
    String personaId = 'default',
  }) async {
    final res = await client.sendRequest(
      'session/new',
      <String, dynamic>{
        'cwd': cwd,
        'mcpServers': const <Object>[],
        '_meta': <String, dynamic>{
          'fm_agent_os/agentHomeDir': ?agentHomeDir,
          if (agentHomeDir != null) 'fm_agent_os/personaId': personaId,
          if (agentHomeDir != null)
            'fm_agent_os/contextId': 'chat:direct:$personaId',
        },
      },
    ) as Map<String, dynamic>;
    final stateTmp = CliSessionState(
      cliMode: agentHomeDir != null
          ? ResolvedCliMode.bot
          : ResolvedCliMode.single,
      cwd: cwd,
      agentHomeDir: agentHomeDir,
    );
    stateTmp.updateConfigOptions(res['configOptions']);
    final meta = cliAsStringMap(res['_meta']);
    stateTmp.updateJjMeta(cliAsStringMap(meta['fm_agent_os/jj']));
    return CliPersonaSessionEntry(
      personaId: personaId,
      contextId: 'chat:direct:$personaId',
      sessionId: res['sessionId'] as String,
      currentModel: stateTmp.currentModel,
      modelOptions: stateTmp.modelOptions,
      currentReasoningEffort: stateTmp.currentReasoningEffort,
      reasoningEffortOptions: stateTmp.reasoningEffortOptions,
      jjChangeId: stateTmp.jjChangeId,
      jjOpId: stateTmp.jjOpId,
      txState: stateTmp.txState,
    );
  }

  group('/use target switching & rollback immutability [D-1604]', () {
    test(
      'lists current target, lazily opens @reviewer, roundtrips with cached sessionId/model, and keeps state unchanged on unknown persona',
      () async {
        final env = await startInMemoryServer();
        final defaultEntry = await openInitialDirectSession(
          env.client,
          cwd: projectRepoDir.path,
          agentHomeDir: botHomeDir.path,
          personaId: 'default',
        );

        final state = CliSessionState(
          cliMode: ResolvedCliMode.bot,
          cwd: projectRepoDir.path,
          agentHomeDir: botHomeDir.path,
          targetKind: CliTargetKind.group,
        );
        state.registerDirectSession(defaultEntry);
        state.loadProjectedFromEntry(defaultEntry);

        final out = StringBuffer();
        final cmds = CliBotPersonaWorkspaceCommands(
          out: out,
          peer: env.client,
          state: state,
        );

        // 1. `/use` with no arguments lists current group target and default cache.
        var action = await cmds.handleUse('/use');
        expect(action.failed, isFalse);
        expect(out.toString(), contains('[Target] current=group (chat:group)'));
        expect(out.toString(), contains('@default -> ${defaultEntry.sessionId}'));

        // 2. `/use @reviewer` lazily opens chat:direct:reviewer.
        out.clear();
        action = await cmds.handleUse('/use @reviewer');
        expect(action.failed, isFalse);
        expect(state.targetKind, equals(CliTargetKind.direct));
        expect(state.activeDirectPersonaId, equals('reviewer'));
        final reviewerSessionId = state.sessionId!;
        expect(reviewerSessionId, isNotEmpty);
        expect(reviewerSessionId, isNot(equals(defaultEntry.sessionId)));
        expect(out.toString(), contains('[Target] Switched to @reviewer'));

        // Mutate reviewer's selected model to verify preservation across roundtrip.
        state.currentModel = 'custom-provider/reviewer-model';
        state.syncProjectedToBoundEntry();

        // 3. `/use default` -> `/use group` -> `/use reviewer` restores exact sessionId & model.
        out.clear();
        action = await cmds.handleUse('/use default');
        expect(action.failed, isFalse);
        expect(state.targetKind, equals(CliTargetKind.direct));
        expect(state.activeDirectPersonaId, equals('default'));
        expect(state.sessionId, equals(defaultEntry.sessionId));

        out.clear();
        action = await cmds.handleUse('/use group');
        expect(action.failed, isFalse);
        expect(state.targetKind, equals(CliTargetKind.group));
        expect(state.activeDirectPersonaId, isNull);
        expect(state.sessionId, equals(defaultEntry.sessionId));
        expect(out.toString(), contains('Switched to group chat (chat:group)'));

        out.clear();
        action = await cmds.handleUse('/use reviewer');
        expect(action.failed, isFalse);
        expect(state.targetKind, equals(CliTargetKind.direct));
        expect(state.activeDirectPersonaId, equals('reviewer'));
        expect(state.sessionId, equals(reviewerSessionId));
        expect(state.currentModel, equals('custom-provider/reviewer-model'));

        // 4. `/use @unknown` fails with PERSONA_NOT_FOUND and leaves state 100% unchanged.
        out.clear();
        action = await cmds.handleUse('/use @unknown');
        expect(action.failed, isTrue);
        expect(out.toString(), contains('[Use Error]'));
        expect(out.toString(), contains('PERSONA_NOT_FOUND'));
        expect(state.targetKind, equals(CliTargetKind.direct));
        expect(state.activeDirectPersonaId, equals('reviewer'));
        expect(state.sessionId, equals(reviewerSessionId));
        expect(state.currentModel, equals('custom-provider/reviewer-model'));
        expect(
          state.directSessionsByLowerPersona.containsKey('unknown'),
          isFalse,
        );
      },
    );

    test(
      'starting with --persona reviewer lazily opens baselineDefaultSession on first /use group',
      () async {
        final env = await startInMemoryServer();
        final reviewerEntry = await openInitialDirectSession(
          env.client,
          cwd: projectRepoDir.path,
          agentHomeDir: botHomeDir.path,
          personaId: 'reviewer',
        );

        final state = CliSessionState(
          cliMode: ResolvedCliMode.bot,
          cwd: projectRepoDir.path,
          agentHomeDir: botHomeDir.path,
          targetKind: CliTargetKind.direct,
          activeDirectPersonaId: 'reviewer',
        );
        state.registerDirectSession(reviewerEntry, activate: true);
        expect(state.baselineDefaultSession, isNull);

        final out = StringBuffer();
        final cmds = CliBotPersonaWorkspaceCommands(
          out: out,
          peer: env.client,
          state: state,
        );

        final action = await cmds.handleUse('/use group');
        expect(action.failed, isFalse);
        expect(state.targetKind, equals(CliTargetKind.group));
        expect(state.activeDirectPersonaId, isNull);
        expect(state.baselineDefaultSession, isNotNull);
        expect(state.baselineDefaultSession!.personaId, equals('default'));
        expect(state.sessionId, equals(state.baselineDefaultSession!.sessionId));
        expect(state.directSessionsByLowerPersona.containsKey('reviewer'), isTrue);
      },
    );

    test(
      'cache hit performs 0 RPCs, and invalid args / session/new failure keep state immutable',
      () async {
        final mockPeer = _MockRpcPeer((method, params) async {
          if (method == '_fm_agent_os/persona_inspect') {
            return <String, dynamic>{'personaId': 'failing_persona'};
          }
          if (method == 'session/new') {
            throw const JsonRpcException(
              JsonRpcErrorCodes.internalError,
              'Simulated session/new failure',
            );
          }
          return const <String, dynamic>{};
        });

        final state = CliSessionState(
          cliMode: ResolvedCliMode.bot,
          cwd: projectRepoDir.path,
          agentHomeDir: botHomeDir.path,
          targetKind: CliTargetKind.group,
        );
        final defaultEntry = CliPersonaSessionEntry(
          personaId: 'default',
          contextId: 'chat:direct:default',
          sessionId: 'sess_def',
          currentModel: 'local-ollama/default-m',
        );
        final reviewerEntry = CliPersonaSessionEntry(
          personaId: 'reviewer',
          contextId: 'chat:direct:reviewer',
          sessionId: 'sess_rev',
          currentModel: 'local-ollama/rev-m',
        );
        state.registerDirectSession(defaultEntry);
        state.registerDirectSession(reviewerEntry);
        state.loadProjectedFromEntry(defaultEntry);

        final out = StringBuffer();
        final cmds = CliBotPersonaWorkspaceCommands(
          out: out,
          peer: mockPeer,
          state: state,
        );

        // Cache hit -> 0 RPC calls.
        var action = await cmds.handleUse('/use @REVIEWER');
        expect(action.failed, isFalse);
        expect(mockPeer.recordedCalls, isEmpty);
        expect(state.sessionId, equals('sess_rev'));

        // Malformed args -> fail-closed with 0 RPC calls.
        for (final bad in const <String>[
          '/use a b',
          '/use @',
          '/use ../escape',
          '/use "unclosed',
        ]) {
          out.clear();
          action = await cmds.handleUse(bad);
          expect(action.failed, isTrue, reason: bad);
          expect(mockPeer.recordedCalls, isEmpty, reason: bad);
        }

        // session/new failure -> state remains @reviewer / sess_rev.
        out.clear();
        action = await cmds.handleUse('/use failing_persona');
        expect(action.failed, isTrue);
        expect(out.toString(), contains('Simulated session/new failure'));
        expect(state.targetKind, equals(CliTargetKind.direct));
        expect(state.activeDirectPersonaId, equals('reviewer'));
        expect(state.sessionId, equals('sess_rev'));
      },
    );
  });

  group('/personas list & inspect [D-1609]', () {
    test(
      'lists personas with selection marker, model/layer, skills, and inspects 4 files with 0 HTTP calls',
      () async {
        final env = await startInMemoryServer();
        final defaultEntry = await openInitialDirectSession(
          env.client,
          cwd: projectRepoDir.path,
          agentHomeDir: botHomeDir.path,
          personaId: 'default',
        );

        final state = CliSessionState(
          cliMode: ResolvedCliMode.bot,
          cwd: projectRepoDir.path,
          agentHomeDir: botHomeDir.path,
          targetKind: CliTargetKind.direct,
          activeDirectPersonaId: 'reviewer',
        );
        state.registerDirectSession(defaultEntry);
        state.sessionId = defaultEntry.sessionId;

        final out = StringBuffer();
        final cmds = CliBotPersonaWorkspaceCommands(
          out: out,
          peer: env.client,
          state: state,
        );

        // 1. `/personas` list.
        var action = await cmds.handlePersonas('/personas');
        expect(action.failed, isFalse);
        final listOut = out.toString();
        expect(listOut, contains('[Personas]'));
        expect(listOut, contains('count=2'));
        expect(listOut, contains('  * @reviewer (Code Reviewer)'));
        expect(listOut, contains('    @default'));
        expect(listOut, contains('layer='));
        expect(listOut, contains('skills=2 (personal=1, shared=1)'));

        // 2. `/personas inspect @reviewer`.
        out.clear();
        action = await cmds.handlePersonas('/personas inspect @reviewer');
        expect(action.failed, isFalse);
        final inspectOut = out.toString();
        expect(inspectOut, contains('[Persona Inspect] @reviewer'));
        expect(inspectOut, contains('displayName=Code Reviewer'));
        expect(inspectOut, contains('preferredEffort=high'));
        expect(inspectOut, contains('file WORKSPACE.md: exists=true'));
        expect(inspectOut, contains('file SOUL.md: exists=true'));
        expect(inspectOut, contains('file AGENTS.md: exists=true'));
        expect(inspectOut, contains('file MEMORY.md: exists=false'));
        expect(inspectOut, contains('personalSkills (1): review_rubric'));
        expect(inspectOut, contains('sharedSkills (1): shared_checklist'));

        // 3. Unknown persona inspect fails with PERSONA_NOT_FOUND.
        out.clear();
        action = await cmds.handlePersonas('/personas inspect ghost');
        expect(action.failed, isTrue);
        expect(out.toString(), contains('[Personas Error]'));
        expect(out.toString(), contains('PERSONA_NOT_FOUND'));
      },
    );

    test('displays [BOOTSTRAP_REQUIRED] when SOUL.md is missing in Bot Home',
        () async {
      final env = await startInMemoryServer();
      final state = CliSessionState(
        cliMode: ResolvedCliMode.bot,
        cwd: bootstrapBotHomeDir.path,
        agentHomeDir: bootstrapBotHomeDir.path,
      );
      final out = StringBuffer();
      final cmds = CliBotPersonaWorkspaceCommands(
        out: out,
        peer: env.client,
        state: state,
      );

      final action = await cmds.handlePersonas('/personas list');
      expect(action.failed, isFalse);
      expect(out.toString(), contains('needsBootstrap=true'));
      expect(out.toString(), contains('[BOOTSTRAP_REQUIRED]'));
    });

    test('rejects invalid args and Single mode before sending any RPC',
        () async {
      final mockPeer = _MockRpcPeer((method, params) async => const <String, dynamic>{});
      final singleState = CliSessionState(
        cliMode: ResolvedCliMode.single,
        cwd: projectRepoDir.path,
      );
      final out = StringBuffer();
      final singleCmds = CliBotPersonaWorkspaceCommands(
        out: out,
        peer: mockPeer,
        state: singleState,
      );
      var action = await singleCmds.handlePersonas('/personas');
      expect(action.failed, isTrue);
      expect(out.toString(), contains('[Mode Error]'));
      expect(mockPeer.recordedCalls, isEmpty);

      final botState = CliSessionState(
        cliMode: ResolvedCliMode.bot,
        cwd: projectRepoDir.path,
        agentHomeDir: botHomeDir.path,
      );
      final botCmds = CliBotPersonaWorkspaceCommands(
        out: out,
        peer: mockPeer,
        state: botState,
      );
      for (final bad in const <String>[
        '/personas unknown',
        '/personas inspect',
        '/personas inspect a b',
        '/personas inspect ../bad',
        '/personas "unclosed',
      ]) {
        out.clear();
        action = await botCmds.handlePersonas(bad);
        expect(action.failed, isTrue, reason: bad);
        expect(mockPeer.recordedCalls, isEmpty, reason: bad);
      }
    });
  });

  group('/history 3-context resolution & boundary validation [D-1609]', () {
    test(
      'retrieves history for Single (mode_a), Bot 1:1, and Bot group contexts with --limit',
      () async {
        // Seed real chat timelines on disk.
        final singleStore = ChatTimelineStore(stateRootDir: projectRepoDir.path);
        await singleStore.append(
          ChatTimelineEntry(
            entryId: 'e_s1',
            streamContextId: 'chat:direct:mode_a',
            kind: ChatTimelineEntryKind.userMessage,
            timestampUtc: '2026-12-12T01:00:00Z',
            text: 'hello mode_a',
          ),
        );
        await singleStore.append(
          ChatTimelineEntry(
            entryId: 'e_s2',
            streamContextId: 'chat:direct:mode_a',
            kind: ChatTimelineEntryKind.botMessage,
            timestampUtc: '2026-12-12T01:00:01Z',
            personaId: 'mode_a',
            text: 'reply mode_a',
          ),
        );

        final botStore = ChatTimelineStore(stateRootDir: botHomeDir.path);
        await botStore.append(
          ChatTimelineEntry(
            entryId: 'e_r1',
            streamContextId: 'chat:direct:reviewer',
            kind: ChatTimelineEntryKind.botMessage,
            timestampUtc: '2026-12-12T02:00:00Z',
            personaId: 'reviewer',
            text: 'reviewer direct msg',
          ),
        );
        await botStore.append(
          ChatTimelineEntry(
            entryId: 'e_g1',
            streamContextId: 'chat:group',
            kind: ChatTimelineEntryKind.userMessage,
            timestampUtc: '2026-12-12T03:00:00Z',
            text: 'group prompt',
          ),
        );
        await botStore.append(
          ChatTimelineEntry(
            entryId: 'e_g2',
            streamContextId: 'chat:group',
            kind: ChatTimelineEntryKind.botMessage,
            timestampUtc: '2026-12-12T03:00:01Z',
            personaId: 'default',
            text: 'group reply',
          ),
        );

        final env = await startInMemoryServer();

        // 1. Single mode (`chat:direct:mode_a`).
        final singleState = CliSessionState(
          cliMode: ResolvedCliMode.single,
          cwd: projectRepoDir.path,
        );
        final out = StringBuffer();
        final singleCmds = CliBotPersonaWorkspaceCommands(
          out: out,
          peer: env.client,
          state: singleState,
        );
        var action = await singleCmds.handleHistory('/history --limit 1');
        expect(action.failed, isFalse);
        expect(out.toString(), contains('stream=chat:direct:mode_a'));
        expect(out.toString(), contains('entries=1'));
        expect(out.toString(), contains('reply mode_a'));

        // 2. Bot 1:1 mode (`chat:direct:reviewer`).
        final botState = CliSessionState(
          cliMode: ResolvedCliMode.bot,
          cwd: projectRepoDir.path,
          agentHomeDir: botHomeDir.path,
          targetKind: CliTargetKind.direct,
          activeDirectPersonaId: 'reviewer',
        );
        final botCmds = CliBotPersonaWorkspaceCommands(
          out: out,
          peer: env.client,
          state: botState,
        );
        out.clear();
        action = await botCmds.handleHistory('/history');
        expect(action.failed, isFalse);
        expect(out.toString(), contains('stream=chat:direct:reviewer'));
        expect(out.toString(), contains('@reviewer: reviewer direct msg'));

        // 3. Bot group mode (`chat:group`).
        botState.targetKind = CliTargetKind.group;
        botState.activeDirectPersonaId = null;
        out.clear();
        action = await botCmds.handleHistory('/history');
        expect(action.failed, isFalse);
        expect(out.toString(), contains('stream=chat:group'));
        expect(out.toString(), contains('entries=2'));
        expect(out.toString(), contains('User: group prompt'));
        expect(out.toString(), contains('@default: group reply'));

        // Explicit `/history single @reviewer` from group target.
        out.clear();
        action = await botCmds.handleHistory('/history single @reviewer');
        expect(action.failed, isFalse);
        expect(out.toString(), contains('stream=chat:direct:reviewer'));
      },
    );

    test(
      'rejects invalid --limit boundaries and Single-mode group/persona args before sending RPC',
      () async {
        final mockPeer =
            _MockRpcPeer((method, params) async => const <String, dynamic>{});
        final singleState = CliSessionState(
          cliMode: ResolvedCliMode.single,
          cwd: projectRepoDir.path,
        );
        final out = StringBuffer();
        final singleCmds = CliBotPersonaWorkspaceCommands(
          out: out,
          peer: mockPeer,
          state: singleState,
        );

        for (final bad in const <String>[
          '/history --limit 0',
          '/history --limit -5',
          '/history --limit 1001',
          '/history --limit abc',
          '/history --limit',
          '/history group',
          '/history single reviewer',
          '/history --unknown',
          '/history "unclosed',
        ]) {
          out.clear();
          final action = await singleCmds.handleHistory(bad);
          expect(action.failed, isTrue, reason: bad);
          expect(mockPeer.recordedCalls, isEmpty, reason: bad);
        }
      },
    );
  });

  group('/workspace status, browse, switch & cache eviction [D-1610]', () {
    test(
      'status (0 RPC), browse ([jj,bot] tags), Single->Bot auto-attach, same-Bot-Home cwd switch with non-primary cache eviction, detach->Single, and non-.jj failure immutability',
      () async {
        final env = await startInMemoryServer();

        // Start in Single mode (`projectRepoDir`).
        final initialSingle = await openInitialDirectSession(
          env.client,
          cwd: projectRepoDir.path,
          agentHomeDir: null,
        );
        final state = CliSessionState(
          cliMode: ResolvedCliMode.single,
          cwd: projectRepoDir.path,
          targetKind: CliTargetKind.single,
        );
        state.sessionId = initialSingle.sessionId;
        state.currentModel = initialSingle.currentModel;
        state.jjChangeId = initialSingle.jjChangeId;
        state.jjOpId = initialSingle.jjOpId;

        final out = StringBuffer();
        final cmds = CliBotPersonaWorkspaceCommands(
          out: out,
          peer: env.client,
          state: state,
        );

        // 1. `/workspace status`
        var action = await cmds.handleWorkspace('/workspace status');
        expect(action.failed, isFalse);
        expect(out.toString(), contains('[Workspace] mode=single (mode_a)'));

        // 2. `/workspace browse <tempRoot>` shows [jj,bot] for bot_home and [jj] for project_repo.
        out.clear();
        action = await cmds.handleWorkspace('/workspace browse "${tempRoot.path}"');
        expect(action.failed, isFalse);
        final browseOut = out.toString();
        expect(browseOut, contains('[Workspace Browse]'));
        expect(browseOut, contains('bot_home [jj,bot,git]'));
        expect(browseOut, contains('project_repo [jj,git]'));
        expect(browseOut, contains('not_a_jj_dir [dir]'));

        // 3. `/workspace switch <botHomeDir>` from Single -> auto-attaches Bot Home (mode_b).
        out.clear();
        action =
            await cmds.handleWorkspace('/workspace switch "${botHomeDir.path}"');
        expect(action.failed, isFalse, reason: out.toString());
        expect(state.cliMode, equals(ResolvedCliMode.bot));
        expect(state.kernelModeWire, equals('mode_b'));
        expect(state.targetKind, equals(CliTargetKind.group));
        expect(state.activeDirectPersonaId, isNull);
        expect(state.baselineDefaultSession, isNotNull);
        expect(
          WorkspaceModeResolver.pathsEqual(state.agentHomeDir!, botHomeDir.path),
          isTrue,
        );
        expect(state.suppressWorkspaceEventNotice, isFalse);
        expect(out.toString(), contains('[Workspace Switched] mode=bot (mode_b)'));

        // Open @reviewer 1:1 session, then switch back to group so both 'default' and 'reviewer' are cached.
        out.clear();
        action = await cmds.handleUse('/use @reviewer');
        expect(action.failed, isFalse);
        action = await cmds.handleUse('/use group');
        expect(action.failed, isFalse);
        expect(
          state.directSessionsByLowerPersona.keys,
          containsAll(<String>['default', 'reviewer']),
        );

        // 4. Same Bot Home target cwd switch (`mode_b` -> `mode_c`): evicts non-primary 'reviewer' cache!
        out.clear();
        action = await cmds
            .handleWorkspace('/workspace switch "${secondRepoDir.path}"');
        expect(action.failed, isFalse, reason: out.toString());
        expect(state.cliMode, equals(ResolvedCliMode.bot));
        expect(state.kernelModeWire, equals('mode_c'));
        expect(
          WorkspaceModeResolver.pathsEqual(state.cwd, secondRepoDir.path),
          isTrue,
        );
        expect(
          state.directSessionsByLowerPersona.keys,
          equals(<String>['default']),
        );
        expect(
          state.directSessionsByLowerPersona.containsKey('reviewer'),
          isFalse,
        );
        expect(out.toString(), contains('[Workspace Switched] mode=bot (mode_c)'));

        // 5. Switch to non-.jj directory fails with NOT_A_JJ_REPO and leaves state 100% unchanged.
        final prevCwd = state.cwd;
        final prevHome = state.agentHomeDir;
        final prevSessionId = state.sessionId;
        out.clear();
        action =
            await cmds.handleWorkspace('/workspace switch "${nonJjDir.path}"');
        expect(action.failed, isTrue);
        expect(out.toString(), contains('NOT_A_JJ_REPO'));
        expect(state.cliMode, equals(ResolvedCliMode.bot));
        expect(state.cwd, equals(prevCwd));
        expect(state.agentHomeDir, equals(prevHome));
        expect(state.sessionId, equals(prevSessionId));
        expect(state.suppressWorkspaceEventNotice, isFalse);

        // 6. `--detach-bot-home` returns to Single mode (`mode_a`) and clears all Bot caches.
        out.clear();
        action = await cmds.handleWorkspace(
          '/workspace switch "${projectRepoDir.path}" --detach-bot-home',
        );
        expect(action.failed, isFalse, reason: out.toString());
        expect(state.cliMode, equals(ResolvedCliMode.single));
        expect(state.kernelModeWire, equals('mode_a'));
        expect(state.agentHomeDir, isNull);
        expect(state.targetKind, equals(CliTargetKind.single));
        expect(state.activeDirectPersonaId, isNull);
        expect(state.baselineDefaultSession, isNull);
        expect(state.directSessionsByLowerPersona, isEmpty);
        expect(
          out.toString(),
          contains('[Workspace Switched] mode=single (mode_a)'),
        );

        // 7. Single -> external cwd with explicit `--bot-home` attaches in mode_c.
        out.clear();
        action = await cmds.handleWorkspace(
          '/workspace switch "${secondRepoDir.path}" --bot-home "${botHomeDir.path}"',
        );
        expect(action.failed, isFalse, reason: out.toString());
        expect(state.cliMode, equals(ResolvedCliMode.bot));
        expect(state.kernelModeWire, equals('mode_c'));
        expect(
          WorkspaceModeResolver.pathsEqual(state.agentHomeDir!, botHomeDir.path),
          isTrue,
        );
        expect(
          WorkspaceModeResolver.pathsEqual(state.cwd, secondRepoDir.path),
          isTrue,
        );
      },
    );

    test(
      'rejects conflicting --bot-home + --detach-bot-home before RPC and preserves state + suppressWorkspaceEventNotice on BOT_JOBS_ACTIVE',
      () async {
        late CliSessionState state;
        bool? suppressObservedDuringRpc;
        final mockPeer = _MockRpcPeer((method, params) async {
          if (method == '_fm_agent_os/workspace_switch') {
            suppressObservedDuringRpc = state.suppressWorkspaceEventNotice;
            throw const JsonRpcException(
              JsonRpcErrorCodes.serverError,
              'Cannot detach Bot Home while cards, group discussions, or retrospective jobs are active.',
              data: <String, dynamic>{
                'code': 'ECONFLICT',
                'reason': 'BOT_JOBS_ACTIVE',
              },
            );
          }
          return const <String, dynamic>{};
        });

        state = CliSessionState(
          cliMode: ResolvedCliMode.bot,
          cwd: projectRepoDir.path,
          agentHomeDir: botHomeDir.path,
          targetKind: CliTargetKind.group,
        );
        final defEntry = CliPersonaSessionEntry(
          personaId: 'default',
          contextId: 'chat:direct:default',
          sessionId: 'sess_def_active',
        );
        state.registerDirectSession(defEntry);
        state.loadProjectedFromEntry(defEntry);

        final out = StringBuffer();
        final cmds = CliBotPersonaWorkspaceCommands(
          out: out,
          peer: mockPeer,
          state: state,
        );

        // 1. Conflicting flags -> fail-closed with 0 RPC calls.
        var action = await cmds.handleWorkspace(
          '/workspace switch "${projectRepoDir.path}" --bot-home "${botHomeDir.path}" --detach-bot-home',
        );
        expect(action.failed, isTrue);
        expect(
          out.toString(),
          contains('Cannot combine --bot-home and --detach-bot-home'),
        );
        expect(mockPeer.recordedCalls, isEmpty);

        // 2. BOT_JOBS_ACTIVE -> suppressWorkspaceEventNotice was true during RPC, false after, state unchanged.
        out.clear();
        action = await cmds.handleWorkspace(
          '/workspace switch "${projectRepoDir.path}" --detach-bot-home',
        );
        expect(action.failed, isTrue);
        expect(suppressObservedDuringRpc, isTrue);
        expect(state.suppressWorkspaceEventNotice, isFalse);
        expect(out.toString(), contains('BOT_JOBS_ACTIVE'));
        expect(state.cliMode, equals(ResolvedCliMode.bot));
        expect(state.agentHomeDir, equals(botHomeDir.path));
        expect(state.sessionId, equals('sess_def_active'));
        expect(state.baselineDefaultSession, same(defEntry));
      },
    );
  });
}
