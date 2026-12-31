import 'dart:async';
import 'dart:io';

import 'package:agent_acp/agent_acp.dart';
import 'package:agent_acp/src/cli/cli_permission_and_stdin.dart';
import 'package:agent_acp/src/cli/cli_session_renderer.dart';
import 'package:agent_acp/src/cli/cli_slash_commands.dart';
import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_growth/agent_growth.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_wire/agent_wire.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/acp_test_support.dart';

class _RecordingRetroExecutor implements RetrospectiveJobExecutor {
  final List<BackgroundJobRecord> jobs = <BackgroundJobRecord>[];
  final Completer<void> _firstDone = Completer<void>();

  Future<void> get waitForFirstJob => _firstDone.future;

  @override
  Future<RetrospectiveRunResult> runJob(
    BackgroundJobRecord job, {
    CancellationToken? cancelToken,
  }) async {
    jobs.add(job);
    if (!_firstDone.isCompleted) {
      _firstDone.complete();
    }
    return RetrospectiveRunResult(
      status: BackgroundJobStatus.noop,
      action: 'noop',
      noopReason: 'no_changes_needed',
      workspaceCleanedUp: true,
    );
  }
}

Future<({
  AcpServer server,
  JsonRpcPeer client,
  List<Map<String, dynamic>> growthEvents,
})> _startAcpServer({
  required AcpServerConfig config,
}) async {
  final pair = InMemoryAcpStreamPair();
  final growthEvents = <Map<String, dynamic>>[];
  final server = AcpServer(
    peer: JsonRpcPeer(input: pair.serverIn, output: pair.serverOut),
    config: config,
  );
  final client = JsonRpcPeer(
    input: pair.clientIn,
    output: pair.clientOut,
    onRequest: (method, params) async {
      if (method == 'session/request_permission') {
        final options = (params['options'] as List<dynamic>? ?? const <dynamic>[])
            .cast<Map<String, dynamic>>();
        final allowOpt = options.firstWhere(
          (o) => o['kind'] == 'allow_once',
          orElse: () => options.first,
        );
        return <String, dynamic>{
          'outcome': <String, dynamic>{
            'outcome': 'selected',
            'optionId': allowOpt['optionId'],
          },
        };
      }
      throw JsonRpcException(
        JsonRpcErrorCodes.methodNotFound,
        'Unhandled client request: $method',
      );
    },
    onNotification: (method, params) {
      if (method == AcpNotifications.growthEvent) {
        growthEvents.add(Map<String, dynamic>.from(params));
      }
    },
  );
  addTearDown(() async {
    await server.dispose();
    await client.close();
    await pair.close();
  });
  return (server: server, client: client, growthEvents: growthEvents);
}

Future<void> _expectMethodNotFound(
  JsonRpcPeer client,
  String method,
  Map<String, dynamic> params,
) async {
  await expectLater(
    client.sendRequest(method, params),
    throwsA(
      isA<JsonRpcException>().having(
        (e) => e.code,
        'code',
        JsonRpcErrorCodes.methodNotFound,
      ),
    ),
    reason: 'Expected $method to fail closed with -32601 when unmounted',
  );
}

void main() {
  group('GrowthSystemService integration [REQ-04], [REQ-05]', () {
    test('full profile registers 68 RPC routes and preserves 43 core syscalls', () async {
      final botHome = initTempJjRepo(
        prefix: 'fm_growth_64rpc_',
        initialFiles: const <String, String>{'SOUL.md': '# Full Bot\n'},
        initialCommit: true,
      );
      final started = await _startAcpServer(
        config: AcpServerConfig(
          startupModel: 'local-ollama/test-model',
          defaultAgentHomeDir: botHome.path,
        ),
      );

      expect(SyscallCatalog.coreEntries.length, 43);
      expect(kAcpSyscallCatalog.length, 42);
      expect(
        started.server.mountedServices.map((s) => s.serviceId).toList(),
        equals(<String>[
          'kanban',
          'shared_board',
          'observer',
          'growth',
          'conference',
          'mcp_hub',
          'decision',
          'tool_assist',
          'auto_approval',
          'verification',
        ]),
      );
      expect(started.server.findService<GrowthSystemService>(), isNotNull);
      expect(
        started.server.rpcRouter.registeredRequestMethods.length,
        equals(68),
      );
    });

    test('mounted growth serves all 5 RPCs and emits growth_event notifications', () async {
      final botHome = initTempJjRepo(
        prefix: 'fm_growth_mounted_',
        initialFiles: <String, String>{
          'SOUL.md': '# Growth Bot\n',
          'skills/sample-skill/SKILL.md': SkillFrontmatterCodec.encode(
            name: 'sample-skill',
            description: 'Verified personal skill.',
            bodyMarkdown: '# Sample Skill\n',
            maturity: SkillMaturity.verified,
            stats: const SkillTelemetryStats(
              activatedCount: 3,
              successCount: 3,
            ),
          ),
        },
        initialCommit: true,
      );
      final retro = _RecordingRetroExecutor();
      final started = await _startAcpServer(
        config: AcpServerConfig(
          startupModel: 'local-ollama/test-model',
          defaultAgentHomeDir: botHome.path,
          retrospectiveExecutor: retro,
          retrospectiveIdleDelay: const Duration(milliseconds: 50),
        ),
      );

      final newRes = await started.client.sendRequest(
        'session/new',
        <String, dynamic>{
          'cwd': botHome.path,
          'mcpServers': const <Object>[],
          '_meta': <String, dynamic>{
            'fm_agent_os/agentHomeDir': botHome.path,
            'fm_agent_os/personaId': 'default',
            'fm_agent_os/contextId': 'chat:direct:default',
          },
        },
      ) as Map<String, dynamic>;
      final sessionId = newRes['sessionId'] as String;

      // 1. reflect
      final reflectRes = await started.client.sendRequest(
        AcpMethods.reflect,
        <String, dynamic>{'sessionId': sessionId, 'wait': true},
      ) as Map<String, dynamic>;
      expect(reflectRes['status'], equals('noop'));
      expect(reflectRes['workspaceCleanedUp'], isTrue);
      expect(retro.jobs.length, equals(1));
      expect(retro.jobs.single.serviceId, equals('growth'));

      // growth_event notification emitted for job lifecycle
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(started.growthEvents, isNotEmpty);
      expect(
        started.growthEvents.map((e) => e['kind']),
        contains('job_started'),
      );

      // 2. growth_status
      final statusRes = await started.client.sendRequest(
        AcpMethods.growthStatus,
        <String, dynamic>{'agentHomeDir': botHome.path},
      ) as Map<String, dynamic>;
      expect(statusRes['personas'], isA<List<dynamic>>());
      expect(statusRes['recentJobs'], isA<List<dynamic>>());

      // 3. growth_timeline
      final timelineRes = await started.client.sendRequest(
        AcpMethods.growthTimeline,
        <String, dynamic>{'agentHomeDir': botHome.path},
      ) as Map<String, dynamic>;
      expect(timelineRes['commits'], isA<List<dynamic>>());
      expect(timelineRes['conflictPendingJobs'], isA<List<dynamic>>());

      // 4. growth_revert (nonexistent returns structured error, not -32601)
      await expectLater(
        started.client.sendRequest(
          AcpMethods.growthRevert,
          <String, dynamic>{
            'agentHomeDir': botHome.path,
            'jobId': 'nonexistent_job_id',
          },
        ),
        throwsA(
          isA<JsonRpcException>().having(
            (e) => e.code,
            'code',
            isNot(JsonRpcErrorCodes.methodNotFound),
          ),
        ),
      );

      // 5. skill_promote_shared
      final promoteRes = await started.client.sendRequest(
        AcpMethods.skillPromoteShared,
        <String, dynamic>{
          'agentHomeDir': botHome.path,
          'personaId': 'default',
          'skillName': 'sample-skill',
        },
      ) as Map<String, dynamic>;
      expect(promoteRes['skillName'], equals('sample-skill'));
      expect(
        File(p.join(botHome.path, 'shared', 'skills', 'sample-skill', 'SKILL.md'))
            .existsSync(),
        isTrue,
      );

      // _fm_agent_os/status includes top-level backgroundJobs + serviceStatus.growth
      final daemonStatus = await started.client.sendRequest(
        AcpMethods.status,
        const <String, dynamic>{},
      ) as Map<String, dynamic>;
      expect(daemonStatus['backgroundJobs'], isA<Map<String, dynamic>>());
      final serviceStatus =
          daemonStatus['serviceStatus'] as Map<String, dynamic>;
      expect(serviceStatus.containsKey('growth'), isTrue);
    });

    test('unmounted growth fails closed with -32601, keeps skills_list, and performs zero background LLM/ws-retro/telemetry writes', () async {
      final initialSkillMd = SkillFrontmatterCodec.encode(
        name: 'keep-untouched',
        description: 'Must not receive telemetry when growth is unmounted.',
        bodyMarkdown: '# Keep Untouched\n',
        maturity: SkillMaturity.tentative,
        stats: const SkillTelemetryStats(activatedCount: 0, successCount: 0),
      );
      final workRepo = initTempJjRepo(
        prefix: 'fm_growth_off_cwd_',
        initialFiles: const <String, String>{'README.md': '# Work\n'},
        initialCommit: true,
      );
      final botHome = initTempJjRepo(
        prefix: 'fm_growth_off_',
        initialFiles: <String, String>{
          'SOUL.md': '# Coding Only Bot\n',
          'skills/keep-untouched/SKILL.md': initialSkillMd,
        },
        initialCommit: true,
      );
      final llm = ScriptedFakeLlmDriver(
        onChat: (req, _) {
          final hasToolResult =
              req.prompt.messages.any((m) => m.role == ProjectedRole.tool);
          if (!hasToolResult) {
            final tc = LlmToolCallSpec(
              id: 'call_write_1',
              name: 'sys_write_file',
              arguments: const <String, dynamic>{
                'path': '/workspace/work.txt',
                'content': 'hello from turn\n',
              },
            );
            return <LlmStreamEvent>[
              LlmToolCallEvent(tc),
              LlmDoneEvent(
                LlmChatResponse(
                  content: '',
                  toolCalls: <LlmToolCallSpec>[tc],
                  usage: const LlmUsageTelemetry(
                    promptTokens: 50,
                    completionTokens: 10,
                    cachedTokens: 0,
                    durationMs: 20,
                  ),
                ),
              ),
            ];
          }
          return <LlmStreamEvent>[
            const LlmTextDelta('Done writing work.txt.'),
            makeLlmDoneEvent(content: 'Done writing work.txt.'),
          ];
        },
      );
      final retro = _RecordingRetroExecutor();
      final resolved = ServiceProfileResolver.resolveFromArgs(
        const <String>['--profile', 'coding'],
      );
      expect(
        resolved.enabledServiceIds,
        equals(<String>[
          'auto_approval',
          'decision',
          'kanban',
          'mcp_hub',
          'observer',
          'shared_board',
          'tool_assist',
          'verification',
        ]),
      );

      final started = await _startAcpServer(
        config: AcpServerConfig(
          startupModel: 'local-ollama/test-model',
          defaultAgentHomeDir: botHome.path,
          enabledServiceIds: resolved.enabledServiceIdSet,
          retrospectiveExecutor: retro,
          retrospectiveIdleDelay: const Duration(milliseconds: 10),
          bootstrapFactory: (cfg) => KernelBootstrap.create(
            cfg.copyWith(
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: llm,
              },
            ),
          ),
        ),
      );

      expect(started.server.findService<GrowthSystemService>(), isNull);

      final newRes = await started.client.sendRequest(
        'session/new',
        <String, dynamic>{
          'cwd': workRepo.path,
          'mcpServers': const <Object>[],
          '_meta': <String, dynamic>{
            'fm_agent_os/agentHomeDir': botHome.path,
            'fm_agent_os/personaId': 'default',
            'fm_agent_os/contextId': 'chat:direct:default',
          },
        },
      ) as Map<String, dynamic>;
      final sessionId = newRes['sessionId'] as String;
      final scopeParams = <String, dynamic>{
        'sessionId': sessionId,
        'agentHomeDir': botHome.path,
        'cwd': workRepo.path,
      };

      // All 5 growth RPCs fail closed with -32601.
      for (final method in GrowthRpcMethods.all) {
        await _expectMethodNotFound(started.client, method, scopeParams);
      }

      // Core skills_list still succeeds.
      final skillsRes = await started.client.sendRequest(
        AcpMethods.skillsList,
        scopeParams,
      ) as Map<String, dynamic>;
      expect(skillsRes['accessible'], isA<List<dynamic>>());

      // Substantive prompt turn + tx_rollback trigger zero growth side effects.
      final callsBefore = llm.requests.length;
      await started.client.sendRequest(
        'session/prompt',
        <String, dynamic>{
          'sessionId': sessionId,
          'prompt': const <Map<String, dynamic>>[
            <String, dynamic>{'type': 'text', 'text': 'Write work.txt'},
          ],
        },
      );
      final callsAfterPrompt = llm.requests.length;
      expect(callsAfterPrompt, greaterThan(callsBefore));
      expect(File(p.join(workRepo.path, 'work.txt')).existsSync(), isTrue);

      final rbRes = await started.client.sendRequest(
        AcpMethods.txRollback,
        <String, dynamic>{'sessionId': sessionId},
      ) as Map<String, dynamic>;
      expect(rbRes['restoredOpId'], isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 60));

      // Zero background LLM invocations after prompt turn / rollback.
      expect(llm.requests.length, equals(callsAfterPrompt));
      expect(retro.jobs, isEmpty);
      expect(started.growthEvents, isEmpty);

      final jobsDir = Directory(p.join(botHome.path, '.agent_os', 'jobs'));
      if (jobsDir.existsSync()) {
        expect(jobsDir.listSync(), isEmpty);
      }
      final wsDir = Directory(p.join(botHome.path, '.agent_os', 'ws'));
      if (wsDir.existsSync()) {
        final retroWs = wsDir.listSync().where(
              (e) => p.basename(e.path).startsWith('retro_'),
            );
        expect(retroWs, isEmpty);
      }
      final skillAfter = File(
        p.join(botHome.path, 'skills', 'keep-untouched', 'SKILL.md'),
      ).readAsStringSync();
      expect(skillAfter, equals(initialSkillMd));
    });

    test('workspace_switch detachBotHome rejects with ECONFLICT: BOT_JOBS_ACTIVE when growth job is pending', () async {
      final botHome = initTempJjRepo(
        prefix: 'fm_growth_detach_',
        initialFiles: const <String, String>{'SOUL.md': '# Detach Guard Bot\n'},
        initialCommit: true,
      );
      final targetCwd = initTempJjRepo(
        prefix: 'fm_growth_detach_cwd_',
        initialFiles: const <String, String>{'README.md': '# Project\n'},
        initialCommit: true,
      );

      // Persist a pending growth job on disk for botHome.
      final store = BackgroundJobStore(agentHomeDir: botHome.path);
      await store.save(
        BackgroundJobRecord(
          jobId: '20261221T000000Z_0001_aaaa',
          serviceId: 'growth',
          jobType: GrowthJobTypes.retrospective,
          scopeKey: 'persona:default',
          status: BackgroundJobStatus.pending,
          agentHomeDir: botHome.path,
          createdAtUtc: '2026-12-21T00:00:00.000Z',
          updatedAtUtc: '2026-12-21T00:00:00.000Z',
          payload: const <String, dynamic>{
            'personaId': 'default',
            'originSessionId': 'sess_1',
            'triggerReason': 'manual_reflect',
          },
        ),
      );

      final started = await _startAcpServer(
        config: AcpServerConfig(
          startupModel: 'local-ollama/test-model',
          defaultAgentHomeDir: botHome.path,
          enabledServiceIds: const <String>{'growth'},
        ),
      );

      await expectLater(
        started.client.sendRequest(
          AcpMethods.workspaceSwitch,
          <String, dynamic>{
            'cwd': targetCwd.path,
            'detachBotHome': true,
          },
        ),
        throwsA(
          isA<JsonRpcException>()
              .having((e) => e.code, 'code', JsonRpcErrorCodes.serverError)
              .having(
                (e) => (e.data as Map<String, dynamic>?)?['reason'],
                'reason',
                'BOT_JOBS_ACTIVE',
              ),
        ),
      );
    });

    test('CLI /growth and /reflect execute cleanly against mounted GrowthSystemService', () async {
      final botHome = initTempJjRepo(
        prefix: 'fm_growth_cli_',
        initialFiles: const <String, String>{'SOUL.md': '# CLI Growth Bot\n'},
        initialCommit: true,
      );
      final retro = _RecordingRetroExecutor();
      final started = await _startAcpServer(
        config: AcpServerConfig(
          startupModel: 'local-ollama/test-model',
          defaultAgentHomeDir: botHome.path,
          retrospectiveExecutor: retro,
        ),
      );
      final newRes = await started.client.sendRequest(
        'session/new',
        <String, dynamic>{
          'cwd': botHome.path,
          'mcpServers': const <Object>[],
          '_meta': <String, dynamic>{
            'fm_agent_os/agentHomeDir': botHome.path,
            'fm_agent_os/personaId': 'default',
            'fm_agent_os/contextId': 'chat:direct:default',
          },
        },
      ) as Map<String, dynamic>;

      final out = StringBuffer();
      final cliState = CliSessionState(
        cliMode: ResolvedCliMode.bot,
        cwd: botHome.path,
        agentHomeDir: botHome.path,
      )..sessionId = newRes['sessionId'] as String;
      final renderer = CliSessionRenderer(out: out, useColor: false);
      final slash = CliSlashCommandHandler(
        out: out,
        peer: started.client,
        state: cliState,
        renderer: renderer,
        permissionHandler: CliPermissionHandler(
          out: out,
          policy: CliPermissionPolicy.parse('interactive'),
          renderer: renderer,
        ),
      );

      final growthAction = await slash.tryHandle('/growth');
      expect(growthAction, isNotNull);
      expect(growthAction!.failed, isFalse);

      final reflectAction = await slash.tryHandle('/reflect');
      expect(reflectAction, isNotNull);
      expect(reflectAction!.failed, isFalse);
      expect(retro.jobs.length, equals(1));
      expect(out.toString(), contains('noop'));
    });
  });
}
