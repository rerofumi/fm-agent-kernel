import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_wire/agent_wire.dart' show McpHttpHeader;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/runtime_test_support.dart';

class _NoopSyscallHook extends BaseSyscallHook {
  @override
  String get name => 'noop_syscall_hook';
}

class _NoopLlmHook extends BaseLlmHook {
  @override
  String get name => 'noop_llm_hook';
}

class _NoopTxHook implements TxHook {
  @override
  String get name => 'noop_tx_hook';

  @override
  Future<HookBeforeResult> onTxSquash(SyscallHookContext context) async =>
      const HookAllow();
}

class _NoopFreshnessChecker implements PageFreshnessChecker {
  @override
  Future<Map<String, PageFreshnessStatus>> checkFreshness(
    Iterable<ContextPage> cleanPages, {
    ProcessControlBlock? pcb,
  }) async =>
      const <String, PageFreshnessStatus>{};
}

class _NoopDirtySwapBackend implements DirtySwapBackend {
  @override
  Future<SyscallResult<void>> writeBackTurnGroups({
    required String sessionId,
    Pid pid = 1,
    ProcessControlBlock? pcb,
    required String swapBatchId,
    required String summaryPageId,
    required List<DirtySwapRecord> records,
  }) async =>
      const SyscallResult<void>.success(null);

  @override
  Future<SyscallResult<List<DirtySwapRecord>>> readSwappedPages({
    required String sessionId,
    Pid pid = 1,
    ProcessControlBlock? pcb,
    String? pageId,
    String? swapBatchId,
  }) async =>
      const SyscallResult<List<DirtySwapRecord>>.success(<DirtySwapRecord>[]);
}

class _NoopWebSearchBackend implements WebSearchBackend {
  @override
  String get providerName => 'noop-web-search';

  @override
  Future<SyscallResult<WebSearchResponse>> search({
    required String query,
    int maxResults = 5,
    CancellationToken? cancelToken,
  }) async =>
      SyscallResult<WebSearchResponse>.success(
        WebSearchResponse(
          query: query,
          provider: providerName,
          results: const <WebSearchResultItem>[],
        ),
      );
}

class _NoopWebFetchTransport implements WebFetchTransport {
  @override
  Future<SyscallResult<WebFetchRawResponse>> fetch({
    required String url,
    Duration? timeout,
    int? maxRedirects,
    int? maxResponseBytes,
    CancellationToken? cancelToken,
  }) async =>
      SyscallResult<WebFetchRawResponse>.success(
        WebFetchRawResponse(
          requestedUrl: url,
          finalUrl: url,
          statusCode: 200,
          contentType: 'text/plain',
          bodyBytes: Uint8List(0),
        ),
      );
}

void main() {
  group('KernelBootstrap 7-provider wiring & ModelPolicy [D-402], [D-407]', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_kb_policy_test_');
    });

    tearDown(() => safeDeleteDir(tempRoot));

    test('registers all 7 LLM providers and applies base URL overrides', () {
      final envLoader = LlmEnvLoader(
        sessionCwd: tempRoot.path,
        processEnvironment: const <String, String>{
          'OPENAI_API_KEY': 'sk-openai-test',
          'GEMINI_API_KEY': 'gemini-test-key',
          'NOUS_API_KEY': 'nous-test-key',
          'OPENROUTER_API_KEY': 'or-test-key',
          'OLLAMA_API_KEY': 'ollama-cloud-test-key',
          'OPENAI_COMPAT_BASE_URL': 'http://127.0.0.1:9999/v1',
        },
      );

      final bootstrap = KernelBootstrap.create(
        KernelBootstrapConfig(
          workspaceHostRoot: tempRoot.path,
          envLoader: envLoader,
          openAiBaseUrl: 'http://127.0.0.1:4101/v1',
          geminiBaseUrl: 'http://127.0.0.1:4102',
          nousPortalBaseUrl: 'http://127.0.0.1:4103/v1',
          openAiCompatBaseUrl: 'http://127.0.0.1:4104/v1',
        ),
      );
      addTearDown(bootstrap.dispose);

      for (final provider in LlmProviderId.values) {
        expect(
          bootstrap.llmRouter.driverFor(provider),
          isNotNull,
          reason: 'Expected driver registered for ${provider.id}',
        );
      }

      final openAiDriver =
          bootstrap.llmRouter.driverFor(LlmProviderId.openai) as OpenAiDriver;
      expect(
        openAiDriver.resolveEndpoint().toString(),
        equals('http://127.0.0.1:4101/v1/responses'),
      );

      final nousDriver = bootstrap.llmRouter.driverFor(LlmProviderId.nousPortal)
          as NousPortalDriver;
      expect(
        nousDriver.resolveEndpoint().toString(),
        equals('http://127.0.0.1:4103/v1/chat/completions'),
      );

      final compatDriver =
          bootstrap.llmRouter.driverFor(LlmProviderId.openaiCompat)
              as LocalOpenAiCompatDriver;
      expect(
        compatDriver.resolveEndpoint().toString(),
        equals('http://127.0.0.1:4104/v1/chat/completions'),
      );
    });

    test('resolves openai-compat baseUrl: explicit > env > models.json', () {
      final agentOsDir = Directory(p.join(tempRoot.path, '.agent_os'))
        ..createSync(recursive: true);
      File(p.join(agentOsDir.path, 'models.json')).writeAsStringSync('''
{
  "providers": {
    "openai-compat": {
      "enable": true,
      "baseUrl": "http://127.0.0.1:5001/v1"
    }
  }
}
''');

      // 1. models.json baseUrl used when env and explicit are absent.
      final bJson = KernelBootstrap.create(
        KernelBootstrapConfig(
          workspaceHostRoot: tempRoot.path,
          envLoader: LlmEnvLoader(
            sessionCwd: tempRoot.path,
            currentDirectoryPath: tempRoot.path,
            processEnvironment: const <String, String>{},
          ),
        ),
      );
      addTearDown(bJson.dispose);
      expect(
        (bJson.llmRouter.driverFor(LlmProviderId.openaiCompat)
                as LocalOpenAiCompatDriver)
            .resolveEndpoint()
            .toString(),
        equals('http://127.0.0.1:5001/v1/chat/completions'),
      );

      // 2. OPENAI_COMPAT_BASE_URL overrides models.json baseUrl.
      final bEnv = KernelBootstrap.create(
        KernelBootstrapConfig(
          workspaceHostRoot: tempRoot.path,
          envLoader: LlmEnvLoader(
            sessionCwd: tempRoot.path,
            currentDirectoryPath: tempRoot.path,
            processEnvironment: const <String, String>{
              'OPENAI_COMPAT_BASE_URL': 'http://127.0.0.1:5002/v1',
            },
          ),
        ),
      );
      addTearDown(bEnv.dispose);
      expect(
        (bEnv.llmRouter.driverFor(LlmProviderId.openaiCompat)
                as LocalOpenAiCompatDriver)
            .resolveEndpoint()
            .toString(),
        equals('http://127.0.0.1:5002/v1/chat/completions'),
      );
    });

    test('ModelResolver enforces ModelPolicy with EINVAL on disabled/excluded models',
        () {
      final config = ModelsConfig(
        providers: <LlmProviderId, ProviderModelsConfig>{
          LlmProviderId.localOllama: ProviderModelsConfig(
            provider: LlmProviderId.localOllama,
            enable: false,
          ),
          LlmProviderId.openai: ProviderModelsConfig(
            provider: LlmProviderId.openai,
            enable: true,
            autoFetch: false,
            models: const <String>['gpt-4.1'],
          ),
        },
      );
      final policy = ModelPolicy(
        config: config,
        envLoader: LlmEnvLoader(
          processEnvironment: const <String, String>{
            'OPENAI_API_KEY': 'sk-test-key',
          },
        ),
      );

      final resolver = ModelResolver(
        startupModel: 'openai/gpt-4.1',
        modelValidator: policy.validateModel,
      );

      // Allowed model succeeds.
      expect(resolver.resolveForTurn().ok, isTrue);
      expect(resolver.setSessionModel('openai/gpt-4.1').ok, isTrue);

      // Disabled provider rejected with EINVAL.
      final disabledRes = resolver.setSessionModel('local-ollama/gemma4:12b');
      expect(disabledRes.ok, isFalse);
      expect(disabledRes.error!.code, equals(SyscallErrorCode.einval));
      expect(disabledRes.error!.reason, equals('PROVIDER_DISABLED'));

      // Model not in allowlist when autoFetch: false rejected with EINVAL.
      final notAllowedRes = resolver.setSessionModel('openai/gpt-4o');
      expect(notAllowedRes.ok, isFalse);
      expect(notAllowedRes.error!.code, equals(SyscallErrorCode.einval));
      expect(notAllowedRes.error!.reason, equals('MODEL_NOT_ALLOWED'));

      // Session model remains unchanged after failed setSessionModel.
      expect(resolver.sessionSelectedModel, equals('openai/gpt-4.1'));

      // Turn override outside allowlist rejected with EINVAL.
      final overrideRes =
          resolver.resolveForTurn(turnOverride: 'openai/gpt-4o');
      expect(overrideRes.ok, isFalse);
      expect(overrideRes.error!.code, equals(SyscallErrorCode.einval));
      expect(overrideRes.error!.reason, equals('MODEL_NOT_ALLOWED'));
    });

    test('KernelBootstrap wires ModelPolicy into ModelResolver', () {
      final policy = ModelPolicy(
        config: ModelsConfig(
          providers: <LlmProviderId, ProviderModelsConfig>{
            LlmProviderId.openai: ProviderModelsConfig(
              provider: LlmProviderId.openai,
              enable: true,
              autoFetch: false,
              models: const <String>['gpt-4.1'],
            ),
          },
        ),
        envLoader: LlmEnvLoader(
          processEnvironment: const <String, String>{
            'OPENAI_API_KEY': 'sk-test-key',
          },
        ),
      );

      final bootstrap = KernelBootstrap.create(
        KernelBootstrapConfig(
          workspaceHostRoot: tempRoot.path,
          startupModel: 'openai/gpt-4.1',
          modelPolicy: policy,
        ),
      );
      addTearDown(bootstrap.dispose);

      final badSet = bootstrap.processRunner.setSessionModel('openai/gpt-4o');
      expect(badSet.ok, isFalse);
      expect(badSet.error!.code, equals(SyscallErrorCode.einval));
    });

    test(
      '[D-1301][D-1305] KernelBootstrap shares a single OllamaMetadataClient across '
      'local-ollama, ollama-cloud, and ContextWindowResolver (single POST /api/show per turn)',
      () async {
        var showRequests = 0;
        var psRequests = 0;
        var chatRequests = 0;
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        server.listen((req) async {
          final body = await utf8.decoder.bind(req).join();
          if (req.uri.path == '/api/ps') {
            psRequests += 1;
            req.response
              ..statusCode = 200
              ..headers.contentType = ContentType.json
              ..write(jsonEncode(<String, dynamic>{'models': <dynamic>[]}));
            await req.response.close();
            return;
          }
          if (req.uri.path == '/api/show') {
            showRequests += 1;
            req.response
              ..statusCode = 200
              ..headers.contentType = ContentType.json
              ..write(
                jsonEncode(<String, dynamic>{
                  'capabilities': <String>['completion', 'tools', 'thinking'],
                  'model_info': <String, dynamic>{
                    'general.architecture': 'qwen3',
                    'qwen3.context_length': 65536,
                  },
                }),
              );
            await req.response.close();
            return;
          }
          if (req.uri.path == '/api/chat') {
            chatRequests += 1;
            final decoded = jsonDecode(body) as Map<String, dynamic>;
            expect(decoded['keep_alive'], equals('22m'));
            req.response
              ..statusCode = 200
              ..headers.contentType = ContentType.json
              ..writeln(
                jsonEncode(<String, dynamic>{
                  'model': decoded['model'],
                  'message': <String, dynamic>{
                    'role': 'assistant',
                    'content': 'Shared metadata verified.',
                  },
                  'done': true,
                  'done_reason': 'stop',
                  'prompt_eval_count': 24,
                  'eval_count': 6,
                }),
              );
            await req.response.close();
            return;
          }
          req.response.statusCode = 404;
          await req.response.close();
        });

        final baseUrl = 'http://127.0.0.1:${server.port}';
        final bootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: tempRoot.path,
            startupModel: 'local-ollama/qwen3:8b',
            startupReasoningEffort: 'high',
            localOllamaBaseUrl: baseUrl,
            keepAlive: '22m',
          ),
        );
        addTearDown(bootstrap.dispose);

        final localDriver =
            bootstrap.llmRouter.driverFor(LlmProviderId.localOllama)
                as OllamaDriver;
        final cloudDriver =
            bootstrap.llmRouter.driverFor(LlmProviderId.ollamaCloud)
                as OllamaDriver;
        final windowResolver =
            bootstrap.contextWindowSource as ContextWindowResolver;

        expect(
          identical(bootstrap.ollamaMetadataClient, localDriver.metadataClient),
          isTrue,
        );
        expect(
          identical(bootstrap.ollamaMetadataClient, cloudDriver.metadataClient),
          isTrue,
        );
        expect(
          identical(
            bootstrap.ollamaMetadataClient,
            windowResolver.ollamaMetadataClient,
          ),
          isTrue,
        );

        final turnRes = await bootstrap.leadAgent.runTurn(
          userInput: 'Hello shared metadata client',
        );
        expect(turnRes.ok, isTrue, reason: '${turnRes.error}');
        expect(psRequests, greaterThanOrEqualTo(1));
        expect(chatRequests, equals(1));
        // ContextWindowResolver fetched /api/show once and OllamaDriver reused the
        // positive cache via the shared OllamaMetadataClient (0 duplicate HTTP calls!).
        expect(showRequests, equals(1));
      },
    );

    test(
      '[D-1303] KernelBootstrapConfig structured sub-configs and exhaustive copyWith preserve all fields',
      () {
        final roots = ExecutionRoots(
          targetWorkspaceDir: tempRoot.path,
          agentHomeDir: tempRoot.path,
          personaId: 'architect',
          personaDir: p.join(tempRoot.path, 'profiles', 'architect'),
          isTargetDerivedFromAgentHome: true,
        );
        final initialTx = JjTxContext(
          state: TxState.active,
          baseOpId: 'op_1',
          workingChangeId: 'chg_1',
        );
        final approval = PolicyApprovalHandler.alwaysAllow();
        final hook1 = _NoopSyscallHook();
        final hook2 = _NoopSyscallHook();
        final llmHook = _NoopLlmHook();
        final txHook = _NoopTxHook();
        final dummyDriver = ScriptedFakeLlmDriver();
        final drivers = <LlmProviderId, LlmDriver>{
          LlmProviderId.localOllama: dummyDriver,
        };
        final router = LlmRouter(drivers: drivers);
        final redactor = SecretRedactor();
        final envLoader = LlmEnvLoader(
          sessionCwd: tempRoot.path,
          redactor: redactor,
          processEnvironment: const <String, String>{},
        );
        final modelPolicy = ModelPolicy(
          config: ModelsConfig.defaults(),
          envLoader: envLoader,
        );
        final execPolicy = ExecPolicyConfig.defaults();
        void execWarn(String _) {}
        final ioCap = const IoCapConfig(maxUtf8Bytes: 4096);
        const quota = ResourceQuota(
          maxChildProcesses: 3,
          maxSyscallCountPerTurn: 99,
          maxTotalTokens: 12345,
          maxWallTimeMs: 54321,
        );
        const projector = CanonicalIrProjector();
        final extraSyscall = SyscallDefinition(
          name: 'sys_test_custom',
          requiredRight: CapRight.read,
          kind: 'custom',
          handler: (_) async =>
              const SyscallResult<Map<String, dynamic>>.success(
            <String, dynamic>{},
          ),
        );
        final extraSchema = SyscallToolSchema(
          name: 'sys_test_custom',
          description: 'Custom test tool',
          parametersJsonSchema: const <String, dynamic>{'type': 'object'},
        );
        void onLlmStream(String s, int t, LlmStreamEvent e) {}
        void onProcLlmStream(String s, int t, LlmStreamEvent e, {Pid pid = 1}) {}
        const windowSource = FixedContextWindowSource(
          contextWindowTokens: 32768,
          source: 'explicit_override',
        );
        const windowConfig = ContextWindowConfig(defaultLocalFallback: 16384);
        const watermark = PagerWatermarkConfig(highWatermarkRatio: 0.7);
        final freshness = _NoopFreshnessChecker();
        void onPaging(ContextPagingReport r, {Pid pid = 1}) {}
        final swapBackend = _NoopDirtySwapBackend();
        final metadataClient = OllamaMetadataClient(redactor: redactor);
        addTearDown(metadataClient.close);
        final mcpSpecs = <McpServerSpec>[
          McpServerSpec(name: 'demo', command: 'echo', args: const <String>['hi']),
        ];
        const workerBackend = IsolateChildWorkerBackend();
        final quotaLedger = QuotaLedger();
        final leadCspace = CapabilityTable.stage3LeadAgent();
        final webSearch = _NoopWebSearchBackend();
        final repoLockRegistry = JjRepositoryLockRegistry();
        final providerQueue = ProviderExecutionQueue();
        DateTime customClock() => DateTime.utc(2026, 12, 2, 12, 0, 0);
        const consultBudget = PersonaConsultBudget(maxStepsPerTurn: 4);
        void onTeamEvent(TeamEvent _) {}
        final webFetch = _NoopWebFetchTransport();

        final original = KernelBootstrapConfig(
          workspaceHostRoot: tempRoot.path,
          agentHomeDir: tempRoot.path,
          personaId: 'architect',
          executionRoots: roots,
          runPhaseOverride: SessionRunPhase.bootstrap,
          sessionId: 'sess_all_fields',
          sessionUuid: 'uuid-all-fields',
          startupModel: 'openai/gpt-4.1',
          startupFallbackModel: 'local-ollama/gemma4:12b',
          startupReasoningEffort: 'high',
          systemInstruction: 'Custom instruction',
          approvalHandler: approval,
          hooks: <SyscallHook>[hook1],
          enableAntiGitHabitGuard: false,
          llmDrivers: drivers,
          llmRouter: router,
          envLoader: envLoader,
          redactor: redactor,
          localOllamaBaseUrl: 'http://127.0.0.1:11435',
          ollamaCloudBaseUrl: 'https://cloud.example.test',
          openRouterBaseUrl: 'https://or.example.test/v1',
          openAiBaseUrl: 'https://openai.example.test/v1',
          geminiBaseUrl: 'https://gemini.example.test',
          nousPortalBaseUrl: 'https://nous.example.test/v1',
          openAiCompatBaseUrl: 'http://127.0.0.1:8080/v1',
          modelPolicy: modelPolicy,
          execPolicy: execPolicy,
          onExecPolicyWarning: execWarn,
          keepAlive: '45m',
          requestTimeout: const Duration(seconds: 77),
          ioCapConfig: ioCap,
          quota: quota,
          maxStepsPerTurn: 33,
          jjExecutable: 'custom-jj',
          projector: projector,
          extraSyscalls: <SyscallDefinition>[extraSyscall],
          extraToolSchemas: <SyscallToolSchema>[extraSchema],
          onLlmStreamEvent: onLlmStream,
          onProcessLlmStreamEvent: onProcLlmStream,
          contextWindowSource: windowSource,
          contextWindowConfig: windowConfig,
          pagerWatermarkConfig: watermark,
          pageFreshnessChecker: freshness,
          onPagingReport: onPaging,
          enableStage2Multiprocess: true,
          enableStage3Team: true,
          maxContextTokens: 24576,
          dirtySwapBackend: swapBackend,
          ollamaMetadataClient: metadataClient,
          mcpServers: mcpSpecs,
          childWorkerBackend: workerBackend,
          quotaLedger: quotaLedger,
          leadCspace: leadCspace,
          maxActiveProcesses: 9,
          skillsDirs: const <String>['/tmp/skills-a'],
          skillsDirEnv: '/tmp/skills-env',
          llmHooks: <LlmHook>[llmHook],
          txHooks: <TxHook>[txHook],
          webSearchBackend: webSearch,
          repoLockRegistry: repoLockRegistry,
          providerExecutionQueue: providerQueue,
          clock: customClock,
          contextReloadIdleThreshold: const Duration(minutes: 42),
          enableStructuredStopSyscalls: true,
          executionPriority: ExecutionPriority.high,
          isConsultSession: true,
          extraServiceCapabilities: <CapabilityEntry>[
            CapabilityEntry(
              handle: const CapHandle('cap_svc_test'),
              resourceScope: 'svc:test',
              rights: const <CapRight>{CapRight.read},
            ),
          ],
          extensionCatalogEntries: <SyscallCatalogEntry>[
            SyscallCatalogEntry(
              name: 'sys_test_ext',
              requiredRight: CapRight.read,
              requiredScope: 'svc:test',
              exposure: const SyscallExposurePolicy(),
            ),
          ],
          runtimeSyscallBuilders:
              <List<SyscallDefinition> Function(KernelBootstrap)>[
            (_) => const <SyscallDefinition>[],
          ],
          consultBudget: consultBudget,
          onTeamEvent: onTeamEvent,
          jjWorkspaceName: 'ws-card-42',
          jjWorkspaceRoot: p.join(tempRoot.path, '.agent_os', 'ws', 'card_42'),
          initialJjTxContext: initialTx,
          // ignore: invalid_use_of_visible_for_testing_member
          webFetchTransport: webFetch,
        );

        // 1. Sub-config structure check
        expect(original.workspaceRoots.workspaceHostRoot, equals(tempRoot.path));
        expect(original.modelRuntime.ollamaBaseUrl, equals('http://127.0.0.1:11435'));
        expect(original.modelRuntime.ollamaKeepAlive, equals('45m'));
        expect(original.quotaAndSteps.stage, equals(3));
        expect(original.quotaAndSteps.maxSyscallsPerTurn, equals(99));
        expect(original.mcpAndSkills.mcpServers, equals(mcpSpecs));
        expect(original.collaborators.repoLockRegistry, same(repoLockRegistry));

        // 2. No-op copyWith() must preserve EVERY field without dropping anything!
        final cloned = original.copyWith();
        expect(cloned.workspaceHostRoot, equals(original.workspaceHostRoot));
        expect(cloned.agentHomeDir, equals(original.agentHomeDir));
        expect(cloned.personaId, equals(original.personaId));
        expect(cloned.executionRoots, same(original.executionRoots));
        expect(cloned.runPhaseOverride, equals(original.runPhaseOverride));
        expect(cloned.sessionId, equals(original.sessionId));
        expect(cloned.sessionUuid, equals(original.sessionUuid));
        expect(cloned.startupModel, equals(original.startupModel));
        expect(cloned.startupFallbackModel, equals(original.startupFallbackModel));
        expect(cloned.startupReasoningEffort, equals(original.startupReasoningEffort));
        expect(cloned.systemInstruction, equals(original.systemInstruction));
        expect(cloned.approvalHandler, same(original.approvalHandler));
        expect(cloned.hooks, equals(original.hooks));
        expect(cloned.enableAntiGitHabitGuard, equals(original.enableAntiGitHabitGuard));
        expect(cloned.llmDrivers, same(original.llmDrivers));
        expect(cloned.llmRouter, same(original.llmRouter));
        expect(cloned.envLoader, same(original.envLoader));
        expect(cloned.redactor, same(original.redactor));
        expect(cloned.localOllamaBaseUrl, equals(original.localOllamaBaseUrl));
        expect(cloned.ollamaCloudBaseUrl, equals(original.ollamaCloudBaseUrl));
        expect(cloned.openRouterBaseUrl, equals(original.openRouterBaseUrl));
        expect(cloned.openAiBaseUrl, equals(original.openAiBaseUrl));
        expect(cloned.geminiBaseUrl, equals(original.geminiBaseUrl));
        expect(cloned.nousPortalBaseUrl, equals(original.nousPortalBaseUrl));
        expect(cloned.openAiCompatBaseUrl, equals(original.openAiCompatBaseUrl));
        expect(cloned.modelPolicy, same(original.modelPolicy));
        expect(cloned.execPolicy, same(original.execPolicy));
        expect(cloned.onExecPolicyWarning, same(original.onExecPolicyWarning));
        expect(cloned.keepAlive, equals(original.keepAlive));
        expect(cloned.requestTimeout, equals(original.requestTimeout));
        expect(cloned.ioCapConfig, same(original.ioCapConfig));
        expect(cloned.quota, same(original.quota));
        expect(cloned.maxStepsPerTurn, equals(original.maxStepsPerTurn));
        expect(cloned.jjExecutable, equals(original.jjExecutable));
        expect(cloned.projector, same(original.projector));
        expect(cloned.extraSyscalls, equals(original.extraSyscalls));
        expect(cloned.extraToolSchemas, equals(original.extraToolSchemas));
        expect(cloned.onLlmStreamEvent, same(original.onLlmStreamEvent));
        expect(cloned.onProcessLlmStreamEvent, same(original.onProcessLlmStreamEvent));
        expect(cloned.contextWindowSource, same(original.contextWindowSource));
        expect(cloned.contextWindowConfig, same(original.contextWindowConfig));
        expect(cloned.pagerWatermarkConfig, same(original.pagerWatermarkConfig));
        expect(cloned.pageFreshnessChecker, same(original.pageFreshnessChecker));
        expect(cloned.onPagingReport, same(original.onPagingReport));
        expect(cloned.enableStage2Multiprocess, equals(original.enableStage2Multiprocess));
        expect(cloned.enableStage3Team, equals(original.enableStage3Team));
        expect(cloned.maxContextTokens, equals(original.maxContextTokens));
        expect(cloned.dirtySwapBackend, same(original.dirtySwapBackend));
        expect(cloned.ollamaMetadataClient, same(original.ollamaMetadataClient));
        expect(cloned.mcpServers, equals(original.mcpServers));
        expect(
          cloned.extraServiceCapabilities,
          equals(original.extraServiceCapabilities),
        );
        expect(
          cloned.extensionCatalogEntries,
          equals(original.extensionCatalogEntries),
        );
        expect(
          cloned.runtimeSyscallBuilders,
          equals(original.runtimeSyscallBuilders),
        );
        expect(cloned.childWorkerBackend, same(original.childWorkerBackend));
        expect(cloned.quotaLedger, same(original.quotaLedger));
        expect(cloned.leadCspace, same(original.leadCspace));
        expect(cloned.maxActiveProcesses, equals(original.maxActiveProcesses));
        expect(cloned.skillsDirs, equals(original.skillsDirs));
        expect(cloned.skillsDirEnv, equals(original.skillsDirEnv));
        expect(cloned.llmHooks, equals(original.llmHooks));
        expect(cloned.txHooks, equals(original.txHooks));
        expect(cloned.webSearchBackend, same(original.webSearchBackend));
        expect(cloned.repoLockRegistry, same(original.repoLockRegistry));
        expect(cloned.providerExecutionQueue, same(original.providerExecutionQueue));
        expect(cloned.clock, same(original.clock));
        expect(
          cloned.contextReloadIdleThreshold,
          equals(original.contextReloadIdleThreshold),
        );
        expect(
          cloned.enableStructuredStopSyscalls,
          equals(original.enableStructuredStopSyscalls),
        );
        expect(cloned.executionPriority, equals(original.executionPriority));
        expect(cloned.isConsultSession, equals(original.isConsultSession));
        expect(cloned.consultBudget, same(original.consultBudget));
        expect(cloned.onTeamEvent, same(original.onTeamEvent));
        expect(cloned.jjWorkspaceName, equals(original.jjWorkspaceName));
        expect(cloned.jjWorkspaceRoot, equals(original.jjWorkspaceRoot));
        expect(cloned.initialJjTxContext, same(original.initialJjTxContext));
        expect(
          // ignore: invalid_use_of_visible_for_testing_member
          cloned.webFetchTransport,
          // ignore: invalid_use_of_visible_for_testing_member
          same(original.webFetchTransport),
        );

        // 3. Targeted overrides & clearOnTeamEvent
        final updated = original.copyWith(
          hooks: <SyscallHook>[hook1, hook2],
          keepAlive: '5m',
          clearOnTeamEvent: true,
          extensionCatalogEntries: const <SyscallCatalogEntry>[],
        );
        expect(updated.extensionCatalogEntries, isEmpty);
        expect(updated.hooks, hasLength(2));
        expect(updated.keepAlive, equals('5m'));
        expect(updated.onTeamEvent, isNull);
        // Untouched fields stay preserved:
        expect(updated.jjWorkspaceName, equals('ws-card-42'));
        expect(updated.ollamaMetadataClient, same(metadataClient));
        expect(
          // ignore: invalid_use_of_visible_for_testing_member
          updated.webFetchTransport,
          same(webFetch),
        );

        // 4. fromSections constructor round-trip
        final fromSections = KernelBootstrapConfig.fromSections(
          workspaceRoots: original.workspaceRoots,
          modelRuntime: original.modelRuntime,
          quotaAndSteps: original.quotaAndSteps,
          mcpAndSkills: original.mcpAndSkills,
          collaborators: original.collaborators,
        );
        expect(fromSections.sessionId, equals('sess_all_fields'));
        expect(fromSections.maxContextTokens, equals(24576));
        expect(fromSections.jjExecutable, equals('custom-jj'));
      },
    );

    test(
      'KernelBootstrap registers stdio env & http headers secrets and preserves initialMcpServers; ServiceSessionCompilationContext carries sessionMcpServers ([D-2805], [D-2806])',
      () async {
        final tempRoot = Directory.systemTemp.createTempSync(
          'fm_bootstrap_mcp_secrets_',
        );
        addTearDown(() => tempRoot.deleteSync(recursive: true));

        final specs = <McpServerSpec>[
          McpServerSpec(
            name: 'stdio_demo',
            command: 'echo',
            env: const <McpEnvVar>[
              McpEnvVar(name: 'API_KEY', value: 'stdio-secret-12345'),
            ],
          ),
          McpServerSpec.http(
            name: 'http_demo',
            url: 'http://127.0.0.1:9999/mcp',
            headers: const <McpHttpHeader>[
              McpHttpHeader(
                name: 'Authorization',
                value: 'Bearer http-secret-67890',
              ),
            ],
          ),
        ];

        final bootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: tempRoot.path,
            enableStage3Team: true,
            mcpServers: specs,
          ),
        );
        addTearDown(bootstrap.dispose);

        expect(bootstrap.initialMcpServers, hasLength(2));
        expect(
          bootstrap.redactor.redactString('leak stdio-secret-12345 here'),
          isNot(contains('stdio-secret-12345')),
        );
        expect(
          bootstrap.redactor.redactString('leak Bearer http-secret-67890 here'),
          isNot(contains('http-secret-67890')),
        );

        final defaultCtx = ServiceSessionCompilationContext(
          roots: bootstrap.executionRoots,
          stage: 3,
          isGroupChatSession: false,
          isConsultSession: false,
        );
        expect(defaultCtx.sessionMcpServers, isEmpty);

        final withSpecsCtx = ServiceSessionCompilationContext(
          roots: bootstrap.executionRoots,
          stage: 3,
          isGroupChatSession: false,
          isConsultSession: false,
          sessionMcpServers: specs,
        );
        expect(withSpecsCtx.sessionMcpServers, equals(specs));
      },
    );

    test(
      'LlmRuntimeFactory wires dynamic openai-compat providers with providerBaseUrls, runs inference, and disposes owned drivers ([D-3203], [D-3205])',
      () async {
        final tempRoot = Directory.systemTemp.createTempSync(
          'fm_dynamic_compat_factory_',
        );
        addTearDown(() => safeDeleteDir(tempRoot));

        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(server.close);
        final receivedAuthHeaders = <String?>[];
        final receivedModels = <String?>[];
        server.listen((HttpRequest req) async {
          receivedAuthHeaders.add(req.headers.value('authorization'));
          final bodyStr = await utf8.decoder.bind(req).join();
          final decoded = jsonDecode(bodyStr) as Map<String, dynamic>;
          receivedModels.add(decoded['model'] as String?);
          req.response.statusCode = 200;
          req.response.headers.contentType =
              ContentType('text', 'event-stream', charset: 'utf-8');
          req.response.write(
            'data: {"id":"chatcmpl-dyn","choices":[{"index":0,"delta":{"role":"assistant","content":"hello-dynamic"},"finish_reason":null}]}\n\n',
          );
          req.response.write(
            'data: {"id":"chatcmpl-dyn","choices":[{"index":0,"delta":{},"finish_reason":"stop"}],"usage":{"prompt_tokens":5,"completion_tokens":3,"total_tokens":8}}\n\n',
          );
          req.response.write('data: [DONE]\n\n');
          await req.response.close();
        });

        final agentOsDir = Directory(p.join(tempRoot.path, '.agent_os'))
          ..createSync(recursive: true);
        File(p.join(agentOsDir.path, 'models.json')).writeAsStringSync('''
{
  "providers": {
    "my-vllm": {
      "type": "openai-compat",
      "baseUrl": "http://127.0.0.1:19999/v1",
      "apiKeyEnv": "MY_VLLM_KEY",
      "local": true,
      "models": ["qwen2.5-coder"]
    },
    "remote-gw": {
      "type": "openai-compat",
      "baseUrl": "https://gw.example/v1",
      "apiKeyEnv": "REMOTE_GW_KEY",
      "local": false
    }
  }
}
''');

        final overriddenUrl = 'http://127.0.0.1:${server.port}/v1';
        final bundle = LlmRuntimeFactory.build(
          workspaceHostRoot: tempRoot.path,
          envLoader: LlmEnvLoader(
            sessionCwd: tempRoot.path,
            currentDirectoryPath: tempRoot.path,
            processEnvironment: const <String, String>{
              'MY_VLLM_KEY': 'vllm-secret-token',
              'REMOTE_GW_KEY': 'remote-gw-secret',
            },
          ),
          providerBaseUrls: <String, String>{
            'my-vllm': overriddenUrl,
          },
        );

        final myVllmId = LlmProviderId.tryParse('my-vllm')!;
        final remoteGwId = LlmProviderId.tryParse('remote-gw')!;
        final vllmDriver = bundle.router.driverFor(myVllmId);
        final remoteDriver = bundle.router.driverFor(remoteGwId);

        expect(vllmDriver, isA<PresetOpenAiCompatDriver>());
        expect(remoteDriver, isA<PresetOpenAiCompatDriver>());
        expect(bundle.ownedDrivers, contains(vllmDriver));
        expect(bundle.ownedDrivers, contains(remoteDriver));
        expect(
          (vllmDriver as PresetOpenAiCompatDriver).resolveEndpoint().toString(),
          equals('$overriddenUrl/chat/completions'),
        );
        expect(
          (remoteDriver as PresetOpenAiCompatDriver)
              .resolveEndpoint()
              .toString(),
          equals('https://gw.example/v1/chat/completions'),
        );

        // Execute inference against the local test server via LlmRouter.
        final events = await bundle.router
            .chatStream(
              LlmChatRequest(
                sessionId: 'sess-dyn-1',
                sessionUuid: 'uuid-dyn-1',
                model: ModelIdentifier.parse('my-vllm/qwen2.5-coder').value!,
                prompt: ProjectedPrompt(
                  messages: <ProjectedMessage>[
                    ProjectedMessage(
                      role: ProjectedRole.user,
                      content: 'ping',
                      segmentIndex: 2,
                    ),
                  ],
                  tools: const <SyscallToolSchema>[],
                ),
              ),
            )
            .toList();

        expect(receivedAuthHeaders, equals(<String?>['Bearer vllm-secret-token']));
        expect(receivedModels, equals(<String?>['qwen2.5-coder']));
        final textContent = events
            .whereType<LlmTextDelta>()
            .map((e) => e.text)
            .join();
        expect(textContent, equals('hello-dynamic'));

        // Secret was registered with redactor.
        expect(
          bundle.envLoader.redactor.redactString('leak vllm-secret-token'),
          isNot(contains('vllm-secret-token')),
        );

        // dispose() closes owned dynamic PresetOpenAiCompatDrivers cleanly.
        await bundle.dispose();
        await expectLater(
          bundle.router
              .chatStream(
                LlmChatRequest(
                  sessionId: 'sess-dyn-2',
                  sessionUuid: 'uuid-dyn-2',
                  model: ModelIdentifier.parse('my-vllm/qwen2.5-coder').value!,
                  prompt: ProjectedPrompt(
                    messages: <ProjectedMessage>[
                      ProjectedMessage(
                        role: ProjectedRole.user,
                        content: 'after-dispose',
                        segmentIndex: 2,
                      ),
                    ],
                    tools: const <SyscallToolSchema>[],
                  ),
                ),
              )
              .toList(),
          throwsA(anything),
        );
      },
    );

    test(
      'ContextInspectionService resolves dynamic openai-compat model with providerBaseUrls offline (0 HTTP) ([D-3203], [D-3205])',
      () {
        final tempRoot = Directory.systemTemp.createTempSync(
          'fm_dynamic_compat_inspect_',
        );
        addTearDown(() => safeDeleteDir(tempRoot));
        Directory(p.join(tempRoot.path, '.jj', 'repo', 'store'))
            .createSync(recursive: true);
        final agentOsDir = Directory(p.join(tempRoot.path, '.agent_os'))
          ..createSync(recursive: true);
        // baseUrl omitted in models.json; supplied purely via providerBaseUrls.
        File(p.join(agentOsDir.path, 'models.json')).writeAsStringSync('''
{
  "providers": {
    "my-vllm": {
      "type": "openai-compat",
      "local": true,
      "autoFetch": false,
      "models": ["qwen2.5-coder"]
    }
  }
}
''');

        const inspector = ContextInspectionService();

        // Without providerBaseUrls, dynamic provider without baseUrl is disabled.
        final missingUrlRes = inspector.inspect(
          ContextInspectionRequest(
            cwd: tempRoot.path,
            cliExplicitModel: 'my-vllm/qwen2.5-coder',
            environment: const <String, String>{},
          ),
        );
        expect(missingUrlRes.ok, isFalse);
        expect(missingUrlRes.error!.reason, equals('PROVIDER_DISABLED'));

        // With providerBaseUrls, offline inspection succeeds with 0 HTTP and minCacheTokens == 0.
        final okRes = inspector.inspect(
          ContextInspectionRequest(
            cwd: tempRoot.path,
            cliExplicitModel: 'my-vllm/qwen2.5-coder',
            providerBaseUrls: const <String, String>{
              'my-vllm': 'http://127.0.0.1:8001/v1',
            },
            environment: const <String, String>{},
          ),
        );
        expect(okRes.ok, isTrue, reason: okRes.error?.message);
        final report = okRes.value!;
        expect(report.effectiveModel.canonicalId, equals('my-vllm/qwen2.5-coder'));
        expect(report.providerMinCacheTokens, equals(0));
      },
    );
  });
}
