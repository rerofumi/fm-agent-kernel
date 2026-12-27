import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_acp/agent_acp.dart';
import 'package:agent_decision/agent_decision.dart';
import 'package:agent_growth/agent_growth.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

class _InMemoryPeerHarness {
  _InMemoryPeerHarness() {
    clientToServer = StreamController<List<int>>();
    serverToClient = StreamController<List<int>>();
    serverPeer = JsonRpcPeer(
      input: clientToServer.stream,
      output: _StreamSinkAdapter(serverToClient.sink),
    );
    clientPeer = JsonRpcPeer(
      input: serverToClient.stream,
      output: _StreamSinkAdapter(clientToServer.sink),
    );
  }

  late final StreamController<List<int>> clientToServer;
  late final StreamController<List<int>> serverToClient;
  late final JsonRpcPeer serverPeer;
  late final JsonRpcPeer clientPeer;

  Future<void> close() async {
    await clientPeer.close();
    await serverPeer.close();
    await clientToServer.close();
    await serverToClient.close();
  }
}

class _StreamSinkAdapter implements IOSink {
  _StreamSinkAdapter(this._sink);

  final StreamSink<List<int>> _sink;

  @override
  Encoding encoding = utf8;

  @override
  void add(List<int> data) => _sink.add(data);

  @override
  void write(Object? object) => _sink.add(encoding.encode(object.toString()));

  @override
  void writeln([Object? object = '']) => write('$object\n');

  @override
  void writeAll(Iterable<dynamic> objects, [String separator = '']) =>
      write(objects.join(separator));

  @override
  void writeCharCode(int charCode) =>
      _sink.add(encoding.encode(String.fromCharCode(charCode)));

  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      _sink.addError(error, stackTrace);

  @override
  Future<dynamic> addStream(Stream<List<int>> stream) =>
      _sink.addStream(stream);

  @override
  Future<dynamic> flush() async {}

  @override
  Future<dynamic> close() async {}

  @override
  Future<dynamic> get done => Future<void>.value();
}

void main() {
  group('AcpServerConfig.effectiveProviderBaseUrls [D-3203]', () {
    test('returns empty map when no base URLs are configured', () {
      const cfg = AcpServerConfig();
      expect(cfg.effectiveProviderBaseUrls, isEmpty);
    });

    test('merges legacy 8 *BaseUrl fields and gives providerBaseUrls precedence', () {
      const cfg = AcpServerConfig(
        localOllamaBaseUrl: 'http://127.0.0.1:11434',
        ollamaCloudBaseUrl: 'https://ollama-cloud.legacy',
        openRouterBaseUrl: 'https://openrouter.legacy/v1',
        openAiBaseUrl: 'https://openai.legacy/v1',
        geminiBaseUrl: 'https://gemini.legacy/v1',
        nousPortalBaseUrl: 'https://nous.legacy/v1',
        openCodeGoBaseUrl: 'https://opencode.legacy/v1',
        openAiCompatBaseUrl: 'http://127.0.0.1:8080/v1',
        providerBaseUrls: <String, String>{
          'local-ollama': 'http://127.0.0.1:11435',
          'openai-compat': 'http://127.0.0.1:8081/v1',
          'my-vllm': 'http://127.0.0.1:8000/v1',
          'remote-gw': 'https://gw.example/v1',
        },
      );

      final effective = cfg.effectiveProviderBaseUrls;
      expect(effective[LlmProviderId.localOllama.id], equals('http://127.0.0.1:11435'));
      expect(effective[LlmProviderId.ollamaCloud.id], equals('https://ollama-cloud.legacy'));
      expect(effective[LlmProviderId.openRouter.id], equals('https://openrouter.legacy/v1'));
      expect(effective[LlmProviderId.openai.id], equals('https://openai.legacy/v1'));
      expect(effective[LlmProviderId.gemini.id], equals('https://gemini.legacy/v1'));
      expect(effective[LlmProviderId.nousPortal.id], equals('https://nous.legacy/v1'));
      expect(effective[LlmProviderId.opencodeGo.id], equals('https://opencode.legacy/v1'));
      expect(effective[LlmProviderId.openaiCompat.id], equals('http://127.0.0.1:8081/v1'));
      expect(effective['my-vllm'], equals('http://127.0.0.1:8000/v1'));
      expect(effective['remote-gw'], equals('https://gw.example/v1'));
    });

    test('trims values and ignores empty entries', () {
      const cfg = AcpServerConfig(
        localOllamaBaseUrl: '   ',
        openAiCompatBaseUrl: '  http://127.0.0.1:8080/v1  ',
        providerBaseUrls: <String, String>{
          ' ': 'http://ignored',
          'my-vllm': '  http://127.0.0.1:8000/v1  ',
          'empty-url': '   ',
        },
      );

      final effective = cfg.effectiveProviderBaseUrls;
      expect(effective.containsKey('local-ollama'), isFalse);
      expect(effective.containsKey('empty-url'), isFalse);
      expect(effective['openai-compat'], equals('http://127.0.0.1:8080/v1'));
      expect(effective['my-vllm'], equals('http://127.0.0.1:8000/v1'));
    });
  });

  group('AcpServer providerBaseUrls propagation [D-3203][D-3205][D-3206]', () {
    late Directory tempDir;
    late Directory repoDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('fm_acp_provider_url_');
      repoDir = Directory(p.join(tempDir.path, 'repo'))..createSync();
      Directory(p.join(repoDir.path, '.jj', 'repo', 'store')).createSync(recursive: true);
      Directory(p.join(repoDir.path, '.agent_os')).createSync();
      File(p.join(repoDir.path, '.agent_os', 'models.json')).writeAsStringSync(
        jsonEncode(<String, dynamic>{
          'providers': <String, dynamic>{
            'my-vllm': <String, dynamic>{
              'type': 'openai-compat',
              'local': true,
              'enable': true,
              'autoFetch': false,
              'models': <String>['qwen2.5-coder'],
            },
          },
          'decision': <String, dynamic>{
            'model': 'my-vllm/qwen2.5-coder',
            'wireFormat': 'systemone',
          },
        }),
      );
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('propagates effectiveProviderBaseUrls to DecisionSystemService, GrowthSystemService, ModelPolicy, and context_inspect', () async {
      final harness = _InMemoryPeerHarness();
      final server = AcpServer(
        peer: harness.serverPeer,
        config: const AcpServerConfig(
          localOllamaBaseUrl: 'http://127.0.0.1:11434',
          providerBaseUrls: <String, String>{
            'local-ollama': 'http://127.0.0.1:11435',
            'my-vllm': 'http://127.0.0.1:8001/v1',
          },
        ),
      );
      addTearDown(() async {
        await server.dispose();
        await harness.close();
      });

      final decisionSvc = server.findService<DecisionSystemService>();
      expect(decisionSvc, isNotNull);
      expect(
        decisionSvc!.providerBaseUrls['local-ollama'],
        equals('http://127.0.0.1:11435'),
      );
      expect(
        decisionSvc.providerBaseUrls['my-vllm'],
        equals('http://127.0.0.1:8001/v1'),
      );

      final growthSvc = server.findService<GrowthSystemService>();
      expect(growthSvc, isNotNull);
      expect(
        growthSvc!.providerBaseUrls['local-ollama'],
        equals('http://127.0.0.1:11435'),
      );
      expect(
        growthSvc.providerBaseUrls['my-vllm'],
        equals('http://127.0.0.1:8001/v1'),
      );

      // ModelPolicy resolved for board scope picks up providerBaseUrls for dynamic provider
      final policy = server.resolvePolicyForBoardScope(
        agentHomeDir: null,
        cwd: repoDir.path,
      );
      final dynamicId = LlmProviderId.tryParse('my-vllm')!;
      expect(
        policy.resolveProviderBaseUrl(dynamicId),
        equals('http://127.0.0.1:8001/v1'),
      );
      expect(policy.isProviderEnabled(dynamicId), isTrue);

      // Offline context_inspect succeeds for dynamic provider whose baseUrl comes solely from providerBaseUrls
      final inspectRaw = await harness.clientPeer.sendRequest(
        '_fm_agent_os/context_inspect',
        <String, dynamic>{
          'cwd': repoDir.path,
          'modelOverride': 'my-vllm/qwen2.5-coder',
        },
      );
      final inspectMap = Map<String, dynamic>.from(inspectRaw as Map);
      final modelResolution =
          Map<String, dynamic>.from(inspectMap['modelResolution'] as Map);
      expect(
        modelResolution['effectiveModel'],
        equals('my-vllm/qwen2.5-coder'),
      );

      // Offline decision/status resolves dynamic provider URL from DecisionSystemService.providerBaseUrls (0 HTTP)
      final decisionStatusRaw = await harness.clientPeer.sendRequest(
        '_fm_agent_os/decision/status',
        <String, dynamic>{'cwd': repoDir.path},
      );
      final decisionStatus = Map<String, dynamic>.from(decisionStatusRaw as Map);
      expect(decisionStatus['available'], isTrue);
      expect(decisionStatus['model'], equals('my-vllm/qwen2.5-coder'));
      expect(decisionStatus['baseUrlOrigin'], equals('http://127.0.0.1:8001'));
    });

    test('propagates effectiveProviderBaseUrls to DecisionSystemService when enabledServiceIds is specified', () async {
      final harness = _InMemoryPeerHarness();
      final server = AcpServer(
        peer: harness.serverPeer,
        config: const AcpServerConfig(
          enabledServiceIds: <String>{'decision', 'growth'},
          providerBaseUrls: <String, String>{
            'my-vllm': 'http://127.0.0.1:8002/v1',
          },
        ),
      );
      addTearDown(() async {
        await server.dispose();
        await harness.close();
      });

      final decisionSvc = server.findService<DecisionSystemService>();
      expect(decisionSvc, isNotNull);
      expect(
        decisionSvc!.providerBaseUrls['my-vllm'],
        equals('http://127.0.0.1:8002/v1'),
      );

      final growthSvc = server.findService<GrowthSystemService>();
      expect(growthSvc, isNotNull);
      expect(
        growthSvc!.providerBaseUrls['my-vllm'],
        equals('http://127.0.0.1:8002/v1'),
      );
    });
  });

  group('AcpCliRunner --provider-url parsing, validation & forwarding [D-3203]', () {
    late Directory tempDir;
    late Directory repoDir;
    late File dummyDaemonFile;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('fm_acp_cli_prov_url_');
      repoDir = Directory(p.join(tempDir.path, 'repo'))..createSync();
      Directory(p.join(repoDir.path, '.jj', 'repo', 'store')).createSync(recursive: true);
      dummyDaemonFile = File(p.join(tempDir.path, 'dummy_daemon.exe'))
        ..writeAsStringSync('stub');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('buildArgParser accepts repeatable --provider-url with splitCommas: false', () {
      final parser = AcpCliRunner.buildArgParser();
      final parsed = parser.parse(<String>[
        '--provider-url',
        'my-vllm=http://127.0.0.1:8000/v1?a=1,2',
        '--provider-url',
        'local-ollama=http://127.0.0.1:11435',
      ]);
      expect(
        parsed.multiOption('provider-url'),
        equals(<String>[
          'my-vllm=http://127.0.0.1:8000/v1?a=1,2',
          'local-ollama=http://127.0.0.1:11435',
        ]),
      );
    });

    test('run() forwards repeatable --provider-url and legacy --ollama-url to child daemon', () async {
      DaemonLaunchSpec? captured;
      final runner = AcpCliRunner(
        out: StringBuffer(),
        err: StringBuffer(),
        daemonLaunchOverride: (resolved) {
          captured = resolved;
          return DaemonLaunchSpec(
            executable: p.join(tempDir.path, 'nonexistent_daemon_binary.exe'),
            arguments: resolved.arguments,
          );
        },
      );

      final code = await runner.run(<String>[
        '--cwd',
        repoDir.path,
        '--daemon',
        dummyDaemonFile.path,
        '--ollama-url',
        'http://127.0.0.1:11434',
        '--provider-url',
        'my-vllm=http://127.0.0.1:8001/v1',
        '--provider-url',
        'local-ollama=http://127.0.0.1:11435',
      ]);

      expect(code, equals(1)); // fails only at Process.start of nonexistent binary
      expect(captured, isNotNull);
      expect(
        captured!.arguments,
        containsAllInOrder(<String>[
          '--ollama-url',
          'http://127.0.0.1:11434',
          '--provider-url',
          'my-vllm=http://127.0.0.1:8001/v1',
          '--provider-url',
          'local-ollama=http://127.0.0.1:11435',
        ]),
      );
    });

    for (final badSpec in <String>[
      'missing-equals',
      '=http://127.0.0.1:8000',
      'Bad_Upper=http://127.0.0.1:8000',
      'my-vllm=',
    ]) {
      test('run() rejects invalid --provider-url "$badSpec" with exit code 64', () async {
        final err = StringBuffer();
        final runner = AcpCliRunner(
          out: StringBuffer(),
          err: err,
        );

        final code = await runner.run(<String>[
          '--cwd',
          repoDir.path,
          '--daemon',
          dummyDaemonFile.path,
          '--provider-url',
          badSpec,
        ]);

        expect(code, equals(64));
        expect(err.toString(), contains('--provider-url'));
      });
    }
  });

  group('agent_os_daemon CLI --provider-url validation [D-3203]', () {
    late String daemonScript;
    late Directory tempDir;
    late Directory botHome;

    setUp(() {
      daemonScript = p.normalize(
        p.absolute(p.join('packages', 'agent_acp', 'bin', 'agent_os_daemon.dart')),
      );
      if (!File(daemonScript).existsSync()) {
        daemonScript = p.normalize(
          p.absolute(p.join('bin', 'agent_os_daemon.dart')),
        );
      }
      tempDir = Directory.systemTemp.createTempSync('fm_daemon_prov_url_');
      botHome = Directory(p.join(tempDir.path, 'bot_home'))..createSync();
      Directory(p.join(botHome.path, '.jj')).createSync();
      Directory(p.join(botHome.path, '.agent_os')).createSync();
      File(p.join(botHome.path, '.agent_os', 'models.json')).writeAsStringSync(
        jsonEncode(<String, dynamic>{
          'providers': <String, dynamic>{
            'my-vllm': <String, dynamic>{
              'type': 'openai-compat',
              'local': true,
              'enable': true,
              'autoFetch': false,
              'models': <String>['qwen2.5-coder'],
            },
          },
        }),
      );
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('rejects invalid --provider-url with exit code 64 and stderr message', () async {
      final result = await Process.run(
        Platform.resolvedExecutable,
        <String>[
          'run',
          daemonScript,
          '--provider-url',
          'BAD_ID=http://127.0.0.1:8000',
        ],
      );
      expect(result.exitCode, equals(64));
      expect(result.stderr.toString(), contains('--provider-url'));
    });

    test('accepts dynamic --provider-url enabling --model my-vllm/qwen2.5-coder and exits 0 on stdin EOF', () async {
      final proc = await Process.start(
        Platform.resolvedExecutable,
        <String>[
          'run',
          daemonScript,
          '--bot-home',
          botHome.path,
          '--model',
          'my-vllm/qwen2.5-coder',
          '--provider-url',
          'my-vllm=http://127.0.0.1:8001/v1',
          '--provider-url',
          'my-vllm=http://127.0.0.1:8002/v1',
          '--ollama-url',
          'http://127.0.0.1:11434',
          '--provider-url',
          'local-ollama=http://127.0.0.1:11435',
        ],
      );
      await proc.stdin.close();
      final errText = await proc.stderr.transform(utf8.decoder).join();
      final code = await proc.exitCode;
      expect(code, equals(0), reason: 'daemon stderr: $errText');
    });
  });
}
