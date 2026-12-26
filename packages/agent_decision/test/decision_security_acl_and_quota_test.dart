import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agent_decision/agent_decision.dart';
import 'package:agent_drivers/agent_drivers.dart' show LlmEnvLoader;
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

final class _SpyMediaBlobStore implements MediaBlobStore {
  int readBlobCalls = 0;
  int existsBlobCalls = 0;

  @override
  Future<SyscallResult<List<ImageAttachmentRef>>> putBlobsBatch({
    required String contextId,
    required List<MediaBlobWriteItem> items,
  }) async =>
      const SyscallResult<List<ImageAttachmentRef>>.success(
        <ImageAttachmentRef>[],
      );

  @override
  Future<SyscallResult<ImageAttachmentRef>> putBlob({
    required String contextId,
    required MediaBlobWriteItem item,
  }) async =>
      SyscallResult<ImageAttachmentRef>.success(item.ref);

  @override
  Future<SyscallResult<Uint8List>> readBlob({
    required String contextId,
    required String sha256,
    required String mimeType,
  }) async {
    readBlobCalls++;
    return const SyscallResult<Uint8List>.failure(
      SyscallError(
        code: SyscallErrorCode.enoent,
        reason: 'MEDIA_BLOB_NOT_FOUND',
        message: 'Spy store should not be probed for foreign mediaId.',
        recoverable: false,
      ),
    );
  }

  @override
  Future<SyscallResult<bool>> existsBlob({
    required String contextId,
    required String sha256,
    required String mimeType,
  }) async {
    existsBlobCalls++;
    return const SyscallResult<bool>.success(false);
  }
}

void main() {
  late Directory tempDir;
  late HttpServer mockServer;
  late int httpHits;
  late List<Map<String, dynamic>> receivedPayloads;
  late int? failOnHit;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('agent_decision_sec_');
    httpHits = 0;
    receivedPayloads = <Map<String, dynamic>>[];
    failOnHit = null;

    mockServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    mockServer.listen((HttpRequest req) async {
      httpHits++;
      final body = await utf8.decoder.bind(req).join();
      final decoded = jsonDecode(body) as Map<String, dynamic>;
      receivedPayloads.add(decoded);

      if (failOnHit != null && httpHits == failOnHit) {
        req.response
          ..statusCode = 500
          ..write('{"error":"chunk failed"}');
        await req.response.close();
        return;
      }

      final questions = decoded['questions'] as Map<String, dynamic>;
      final answers = <String, dynamic>{
        for (final k in questions.keys)
          k: <String, dynamic>{'type': 'noul', 'probability': 0.8},
      };
      req.response
        ..statusCode = 200
        ..headers.contentType = ContentType.json
        ..write(
          jsonEncode(<String, dynamic>{
            'answers': answers,
            'usage': <String, dynamic>{
              'prompt_tokens': 250,
              'completion_tokens': 0,
              'total_tokens': 250,
            },
          }),
        );
      await req.response.close();
    });
  });

  tearDown(() async {
    await mockServer.close(force: true);
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  void writeDecisionModelsJson(
    Directory rootDir, {
    int? maxQuestionsPerCall,
  }) {
    final agentOs = Directory(p.join(rootDir.path, '.agent_os'))
      ..createSync(recursive: true);
    File(p.join(agentOs.path, 'models.json')).writeAsStringSync(
      jsonEncode(<String, dynamic>{
        'decision': <String, dynamic>{
          'enable': true,
          'model': 'local-ollama/d3:4b',
          'baseUrl': 'http://127.0.0.1:${mockServer.port}',
          'maxQuestionsPerCall': ?maxQuestionsPerCall,
        },
      }),
    );
  }

  group('VFS Path ACL, glob exclusion, jj diff hunk filtering, and mediaId isolation ([D-3008])', () {
    test(
      'blocks .env, .jj, .agent_os/models.json, other persona deniedSubpaths, and outside allowedWorkspaceSubpaths with 0 HTTP',
      () async {
        final wsDir = Directory(p.join(tempDir.path, 'ws_acl'))
          ..createSync(recursive: true);
        writeDecisionModelsJson(wsDir);

        File(p.join(wsDir.path, '.env')).writeAsStringSync('SECRET=top_secret');
        Directory(p.join(wsDir.path, '.jj')).createSync(recursive: true);
        File(p.join(wsDir.path, '.jj', 'repo')).writeAsStringSync('jj_internal');
        Directory(p.join(wsDir.path, 'profiles', 'other'))
            .createSync(recursive: true);
        File(p.join(wsDir.path, 'profiles', 'other', 'MEMORY.md'))
            .writeAsStringSync('OTHER_PERSONA_SECRET');
        Directory(p.join(wsDir.path, 'allowed')).createSync(recursive: true);
        File(p.join(wsDir.path, 'allowed', 'ok.txt')).writeAsStringSync('OK');
        File(p.join(wsDir.path, 'outside.txt')).writeAsStringSync('OUTSIDE');

        final service = DecisionSystemService(
          processEnvironment: const <String, String>{},
        );
        late KernelBootstrap bootstrap;
        final registry = ServiceRegistry(
          <SystemService>[service],
          bindingContextProvider: () => ServiceCommandBindingContext(
            bootstrap: bootstrap,
            sessionId: bootstrap.sessionId,
          ),
        );
        final contrib = service.contributeToSession(
          ServiceSessionCompilationContext(
            roots: ExecutionRoots(
              targetWorkspaceDir: wsDir.path,
              isTargetDerivedFromAgentHome: false,
            ),
            stage: 3,
            isGroupChatSession: false,
            isConsultSession: false,
            environment: const <String, String>{},
          ),
        );

        bootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: wsDir.path,
            sessionId: 'sess_acl',
            enableStage3Team: true,
            serviceRegistry: registry,
            extraServiceCapabilities: contrib.extraServiceCapabilities,
            envLoader: LlmEnvLoader(
              sessionCwd: wsDir.path,
              processEnvironment: const <String, String>{},
            ),
          ),
        );
        addTearDown(bootstrap.dispose);

        final restrictedNs = VfsNamespace(
          workspaceHostRoot: wsDir.path,
          deniedSubpaths: const <String>['profiles/other'],
          allowedWorkspaceSubpaths: const <String>['allowed'],
        );
        final restrictedPcb = ProcessControlBlock(
          pid: 2,
          parentPid: bootstrap.pcb.pid,
          name: 'explorer',
          profile: ProcessProfileId.explorer,
          ring: ProtectionRing.ring3,
          cspace: CapabilityTable(
            initialEntries: <CapabilityEntry>[
              CapabilityEntry(
                handle: const CapHandle('cap_child_svc_decision'),
                resourceScope: DecisionSystemService.kCapabilityScope,
                rights: const <CapRight>{CapRight.read},
              ),
              CapabilityEntry(
                handle: const CapHandle('cap_child_ws'),
                resourceScope: 'workspace:read',
                rights: const <CapRight>{CapRight.read},
              ),
            ],
          ),
          namespace: restrictedNs,
          quota: const ResourceQuota(maxTotalTokens: 10000),
          memory: VirtualContextMemory(
            sessionId: bootstrap.sessionId,
            systemInstruction: PinnedSystemInstruction(
              instruction: 'explorer',
              tools: const <SyscallToolSchema>[],
            ),
          ),
        );
        bootstrap.processTable.registerProcess(restrictedPcb);

        final forbiddenPaths = <String>[
          '/workspace/.env',
          '/workspace/.jj/repo',
          '/workspace/.agent_os/models.json',
          '/workspace/profiles/other/MEMORY.md',
          '/workspace/outside.txt',
        ];

        for (final path in forbiddenPaths) {
          final res = await bootstrap.syscallGate.invoke(
            SyscallContext(
              pid: restrictedPcb.pid,
              capHandle: const CapHandle('cap_child_svc_decision'),
              sessionId: bootstrap.sessionId,
            ),
            SyscallRequest(
              name: 'sys_service_call',
              args: <String, dynamic>{
                'service': 'decision',
                'command': 'evaluate',
                'args': <String, dynamic>{
                  'target': <String, dynamic>{'kind': 'vfs_file', 'path': path},
                  'questions': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'id': 'q1',
                      'type': 'predicate',
                      'instructions': 'Secret?',
                    },
                  ],
                },
              },
            ),
          );
          expect(res.ok, isFalse, reason: 'Expected denial for $path');
          expect(
            res.error!.code,
            anyOf(SyscallErrorCode.eacces, SyscallErrorCode.eperm),
          );
          expect(res.error!.recoverable, isFalse);
        }
        expect(httpHits, equals(0), reason: '0 HTTP calls on ACL rejections');

        final allowedRes = await bootstrap.syscallGate.invoke(
          SyscallContext(
            pid: restrictedPcb.pid,
            capHandle: const CapHandle('cap_child_svc_decision'),
            sessionId: bootstrap.sessionId,
          ),
          SyscallRequest(
            name: 'sys_service_call',
            args: <String, dynamic>{
              'service': 'decision',
              'command': 'evaluate',
              'args': <String, dynamic>{
                'target': <String, dynamic>{
                  'kind': 'vfs_file',
                  'path': '/workspace/allowed/ok.txt',
                },
                'questions': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'id': 'q1',
                    'type': 'predicate',
                    'instructions': 'OK?',
                  },
                ],
              },
            },
          ),
        );
        expect(allowedRes.ok, isTrue, reason: allowedRes.error?.toString());
        expect(httpHits, equals(1));

        receivedPayloads.clear();
        final globRes = await bootstrap.syscallGate.invoke(
          SyscallContext(
            pid: restrictedPcb.pid,
            capHandle: const CapHandle('cap_child_svc_decision'),
            sessionId: bootstrap.sessionId,
          ),
          SyscallRequest(
            name: 'sys_service_call',
            args: <String, dynamic>{
              'service': 'decision',
              'command': 'rank',
              'args': <String, dynamic>{
                'candidates': <String, dynamic>{
                  'kind': 'vfs_glob',
                  'pattern': '**/*',
                  'subpath': '/workspace/allowed',
                },
                'criterion': <String, dynamic>{'instructions': 'Any?'},
              },
            },
          ),
        );
        expect(globRes.ok, isTrue);
        final sentJson = jsonEncode(receivedPayloads);
        expect(sentJson, isNot(contains('top_secret')));
        expect(sentJson, isNot(contains('OTHER_PERSONA_SECRET')));
        expect(sentJson, isNot(contains('OUTSIDE')));
        expect(sentJson, contains('OK'));

        const syntheticDiff = '''
diff --git a/allowed/ok.txt b/allowed/ok.txt
--- a/allowed/ok.txt
+++ b/allowed/ok.txt
@@ -1 +1 @@
-old
+new
diff --git a/profiles/other/MEMORY.md b/profiles/other/MEMORY.md
--- a/profiles/other/MEMORY.md
+++ b/profiles/other/MEMORY.md
@@ -1 +1 @@
-a
+OTHER_PERSONA_SECRET
diff --git a/.env b/.env
--- a/.env
+++ b/.env
@@ -1 +1 @@
+SECRET=123
''';
        final filtered = DecisionTargetResolver.filterUnifiedDiffByNamespace(
          syntheticDiff,
          restrictedNs,
        );
        expect(filtered, contains('allowed/ok.txt'));
        expect(filtered, isNot(contains('OTHER_PERSONA_SECRET')));
        expect(filtered, isNot(contains('SECRET=123')));
      },
    );

    test(
      'rejects foreign session mediaId without probing MediaBlobStore (0 HTTP) and rejects unknown connection arguments',
      () async {
        final wsDir = Directory(p.join(tempDir.path, 'ws_media_acl'))
          ..createSync(recursive: true);
        writeDecisionModelsJson(wsDir);

        final spyStore = _SpyMediaBlobStore();
        final service = DecisionSystemService(
          processEnvironment: const <String, String>{},
        );
        late KernelBootstrap bootstrap;
        final registry = ServiceRegistry(
          <SystemService>[service],
          bindingContextProvider: () => ServiceCommandBindingContext(
            bootstrap: bootstrap,
            sessionId: bootstrap.sessionId,
          ),
        );
        final contrib = service.contributeToSession(
          ServiceSessionCompilationContext(
            roots: ExecutionRoots(
              targetWorkspaceDir: wsDir.path,
              isTargetDerivedFromAgentHome: false,
            ),
            stage: 3,
            isGroupChatSession: false,
            isConsultSession: false,
            environment: const <String, String>{},
          ),
        );

        bootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: wsDir.path,
            sessionId: 'sess_media_owner',
            enableStage3Team: true,
            mediaBlobStore: spyStore,
            serviceRegistry: registry,
            extraServiceCapabilities: contrib.extraServiceCapabilities,
            envLoader: LlmEnvLoader(
              sessionCwd: wsDir.path,
              processEnvironment: const <String, String>{},
            ),
          ),
        );
        addTearDown(bootstrap.dispose);

        final foreignRes = await bootstrap.syscallGate.invoke(
          SyscallContext(
            pid: bootstrap.pcb.pid,
            capHandle: bootstrap.capHandle,
            sessionId: bootstrap.sessionId,
          ),
          SyscallRequest(
            name: 'sys_service_call',
            args: <String, dynamic>{
              'service': 'decision',
              'command': 'evaluate',
              'args': <String, dynamic>{
                'target': <String, dynamic>{
                  'kind': 'media',
                  'mediaId': 'img_0123456789abcdef',
                },
                'questions': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'id': 'q1',
                    'type': 'predicate',
                    'instructions': 'Visible?',
                  },
                ],
              },
            },
          ),
        );
        expect(foreignRes.ok, isFalse);
        expect(foreignRes.error!.reason, equals('MEDIA_NOT_IN_CONTEXT_HISTORY'));
        expect(spyStore.readBlobCalls, equals(0));
        expect(spyStore.existsBlobCalls, equals(0));
        expect(httpHits, equals(0));

        final badArgRes = await bootstrap.syscallGate.invoke(
          SyscallContext(
            pid: bootstrap.pcb.pid,
            capHandle: bootstrap.capHandle,
            sessionId: bootstrap.sessionId,
          ),
          SyscallRequest(
            name: 'sys_service_call',
            args: <String, dynamic>{
              'service': 'decision',
              'command': 'evaluate',
              'args': <String, dynamic>{
                'baseUrl': 'http://evil.example',
                'target': <String, dynamic>{'kind': 'inline', 'text': 'hi'},
                'questions': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'id': 'q1',
                    'type': 'predicate',
                    'instructions': 'Test?',
                  },
                ],
              },
            },
          ),
        );
        expect(badArgRes.ok, isFalse);
        expect(badArgRes.error!.reason, equals('UNKNOWN_ARGUMENT'));
        expect(httpHits, equals(0));
      },
    );
  });

  group('Mode C (agentHomeDir != targetWorkspaceDir) & Mode A own-session io_spill isolation ([D-3008] RV-001)', () {
    test(
      'Mode C reads own-session io_spill from botHome (not external repo) for evaluate & rank, and denies cross-session io_spill with 0 HTTP',
      () async {
        final botHomeDir = Directory(p.join(tempDir.path, 'bot_home_mode_c'))
          ..createSync(recursive: true);
        final extRepoDir = Directory(p.join(tempDir.path, 'ext_repo_mode_c'))
          ..createSync(recursive: true);

        File(p.join(botHomeDir.path, 'SOUL.md')).writeAsStringSync('# Soul\n');
        File(p.join(botHomeDir.path, 'ROLE.md')).writeAsStringSync('# Role\n');
        writeDecisionModelsJson(extRepoDir);

        const ownSessionId = 'sess_mode_c_own';
        const otherSessionId = 'sess_mode_c_other';
        final safeOwn = sanitizeSinglePathSegment(ownSessionId);
        final safeOther = sanitizeSinglePathSegment(otherSessionId);

        final botSpillOwnDir = Directory(
          p.join(botHomeDir.path, '.agent_os', 'io_spill', safeOwn),
        )..createSync(recursive: true);
        final spillLines = List<String>.generate(
          50,
          (i) => 'BOT_HOME_SPILL_LINE_${i + 1}',
        ).join('\n');
        File(p.join(botSpillOwnDir.path, '1_sys_read.txt'))
            .writeAsStringSync(spillLines);

        final decoyRepoSpillDir = Directory(
          p.join(extRepoDir.path, '.agent_os', 'io_spill', safeOwn),
        )..createSync(recursive: true);
        File(p.join(decoyRepoSpillDir.path, '1_sys_read.txt'))
            .writeAsStringSync('WRONG_EXTERNAL_REPO_SPILL');

        final botSpillOtherDir = Directory(
          p.join(botHomeDir.path, '.agent_os', 'io_spill', safeOther),
        )..createSync(recursive: true);
        File(p.join(botSpillOtherDir.path, '1_sys_read.txt'))
            .writeAsStringSync('OTHER_SESSION_SECRET_LOG');

        final service = DecisionSystemService(
          processEnvironment: const <String, String>{},
        );
        late KernelBootstrap bootstrap;
        final registry = ServiceRegistry(
          <SystemService>[service],
          bindingContextProvider: () => ServiceCommandBindingContext(
            bootstrap: bootstrap,
            sessionId: bootstrap.sessionId,
          ),
        );
        final roots = ExecutionRoots(
          agentHomeDir: botHomeDir.path,
          personaId: 'default',
          personaDir: botHomeDir.path,
          targetWorkspaceDir: extRepoDir.path,
          isTargetDerivedFromAgentHome: false,
        );
        final contrib = service.contributeToSession(
          ServiceSessionCompilationContext(
            roots: roots,
            stage: 3,
            isGroupChatSession: false,
            isConsultSession: false,
            environment: const <String, String>{},
          ),
        );

        bootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: extRepoDir.path,
            agentHomeDir: botHomeDir.path,
            executionRoots: roots,
            runPhaseOverride: SessionRunPhase.task,
            sessionId: ownSessionId,
            enableStage3Team: true,
            serviceRegistry: registry,
            extraServiceCapabilities: contrib.extraServiceCapabilities,
            envLoader: LlmEnvLoader(
              sessionCwd: extRepoDir.path,
              agentHomeDir: botHomeDir.path,
              processEnvironment: const <String, String>{},
            ),
          ),
        );
        addTearDown(bootstrap.dispose);

        receivedPayloads.clear();
        final ownEvalRes = await bootstrap.syscallGate.invoke(
          SyscallContext(
            pid: bootstrap.pcb.pid,
            capHandle: bootstrap.capHandle,
            sessionId: bootstrap.sessionId,
          ),
          SyscallRequest(
            name: 'sys_service_call',
            args: <String, dynamic>{
              'service': 'decision',
              'command': 'evaluate',
              'args': <String, dynamic>{
                'target': <String, dynamic>{
                  'kind': 'io_spill',
                  'path':
                      '/workspace/.agent_os/io_spill/$safeOwn/1_sys_read.txt',
                  'startLine': 1,
                  'endLine': 10,
                },
                'questions': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'id': 'q1',
                    'type': 'predicate',
                    'instructions': 'Has bot home log?',
                  },
                ],
              },
            },
          ),
        );
        expect(ownEvalRes.ok, isTrue, reason: ownEvalRes.error?.toString());
        expect(
          jsonEncode(receivedPayloads.single),
          contains('BOT_HOME_SPILL_LINE_1'),
        );
        expect(
          jsonEncode(receivedPayloads.single),
          isNot(contains('WRONG_EXTERNAL_REPO_SPILL')),
        );

        final rankRes = await bootstrap.syscallGate.invoke(
          SyscallContext(
            pid: bootstrap.pcb.pid,
            capHandle: bootstrap.capHandle,
            sessionId: bootstrap.sessionId,
          ),
          SyscallRequest(
            name: 'sys_service_call',
            args: <String, dynamic>{
              'service': 'decision',
              'command': 'rank',
              'args': <String, dynamic>{
                'candidates': <String, dynamic>{
                  'kind': 'io_spill_chunks',
                  'path':
                      '/workspace/.agent_os/io_spill/$safeOwn/1_sys_read.txt',
                  'linesPerChunk': 25,
                },
                'criterion': <String, dynamic>{
                  'instructions': 'Contains error?',
                },
              },
            },
          ),
        );
        expect(rankRes.ok, isTrue, reason: rankRes.error?.toString());
        expect(rankRes.value!['evaluatedCount'], equals(2));

        final hitsBeforeCross = httpHits;
        final crossRes = await bootstrap.syscallGate.invoke(
          SyscallContext(
            pid: bootstrap.pcb.pid,
            capHandle: bootstrap.capHandle,
            sessionId: bootstrap.sessionId,
          ),
          SyscallRequest(
            name: 'sys_service_call',
            args: <String, dynamic>{
              'service': 'decision',
              'command': 'evaluate',
              'args': <String, dynamic>{
                'target': <String, dynamic>{
                  'kind': 'io_spill',
                  'path':
                      '/workspace/.agent_os/io_spill/$safeOther/1_sys_read.txt',
                },
                'questions': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'id': 'q1',
                    'type': 'predicate',
                    'instructions': 'Secret?',
                  },
                ],
              },
            },
          ),
        );
        expect(crossRes.ok, isFalse);
        expect(crossRes.error!.reason, equals('IO_SPILL_ACCESS_DENIED'));
        expect(crossRes.error!.recoverable, isFalse);
        expect(httpHits, equals(hitsBeforeCross));
      },
    );
  });

  group('QuotaLedger accounting, main-conversation anchor protection, phase/profile denial, and audit attribution ([D-3009], [D-3010])', () {
    test(
      'records usage in finally (including partial chunk failure), enforces EDQUOT, settles child exit, never touches main prompt token anchor, and logs syscalls.jsonl',
      () async {
        final wsDir = Directory(p.join(tempDir.path, 'ws_quota'))
          ..createSync(recursive: true);
        writeDecisionModelsJson(wsDir, maxQuestionsPerCall: 1);

        final service = DecisionSystemService(
          processEnvironment: const <String, String>{},
        );
        late KernelBootstrap bootstrap;
        final registry = ServiceRegistry(
          <SystemService>[service],
          bindingContextProvider: () => ServiceCommandBindingContext(
            bootstrap: bootstrap,
            sessionId: bootstrap.sessionId,
          ),
        );
        final contrib = service.contributeToSession(
          ServiceSessionCompilationContext(
            roots: ExecutionRoots(
              targetWorkspaceDir: wsDir.path,
              isTargetDerivedFromAgentHome: false,
            ),
            stage: 3,
            isGroupChatSession: false,
            isConsultSession: false,
            environment: const <String, String>{},
          ),
        );

        bootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: wsDir.path,
            sessionId: 'sess_quota',
            enableStage3Team: true,
            quota: const ResourceQuota(
              maxChildProcesses: 4,
              maxTotalTokens: 1000,
            ),
            serviceRegistry: registry,
            extraServiceCapabilities: contrib.extraServiceCapabilities,
            envLoader: LlmEnvLoader(
              sessionCwd: wsDir.path,
              processEnvironment: const <String, String>{},
            ),
          ),
        );
        addTearDown(bootstrap.dispose);

        expect(bootstrap.pcb.memory.lastActualPromptTokens, isNull);
        expect(bootstrap.pcb.memory.lastAnchoredModel, isNull);

        final evalRes = await bootstrap.syscallGate.invoke(
          SyscallContext(
            pid: bootstrap.pcb.pid,
            capHandle: bootstrap.capHandle,
            sessionId: bootstrap.sessionId,
          ),
          SyscallRequest(
            name: 'sys_service_call',
            args: <String, dynamic>{
              'service': 'decision',
              'command': 'evaluate',
              'args': <String, dynamic>{
                'target': <String, dynamic>{'kind': 'inline', 'text': 'hello'},
                'questions': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'id': 'q1',
                    'type': 'predicate',
                    'instructions': 'Test?',
                  },
                ],
              },
            },
          ),
        );
        expect(evalRes.ok, isTrue);
        expect(bootstrap.pcb.quotaUsage.syscallCountInTurn, equals(1));
        expect(bootstrap.pcb.quotaUsage.totalTokensUsed, equals(250));
        expect(bootstrap.pcb.quotaUsage.uncachedPromptTokensUsed, equals(250));
        expect(bootstrap.pcb.memory.lastActualPromptTokens, isNull);
        expect(bootstrap.pcb.memory.lastAnchoredModel, isNull);

        httpHits = 0;
        failOnHit = 2;
        final partialRes = await bootstrap.syscallGate.invoke(
          SyscallContext(
            pid: bootstrap.pcb.pid,
            capHandle: bootstrap.capHandle,
            sessionId: bootstrap.sessionId,
          ),
          SyscallRequest(
            name: 'sys_service_call',
            args: <String, dynamic>{
              'service': 'decision',
              'command': 'evaluate',
              'args': <String, dynamic>{
                'target': <String, dynamic>{'kind': 'inline', 'text': 'hello'},
                'questions': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'id': 'q1',
                    'type': 'predicate',
                    'instructions': 'Q1?',
                  },
                  <String, dynamic>{
                    'id': 'q2',
                    'type': 'predicate',
                    'instructions': 'Q2?',
                  },
                ],
              },
            },
          ),
        );
        expect(partialRes.ok, isFalse);
        expect(bootstrap.pcb.quotaUsage.totalTokensUsed, equals(500));
        expect(bootstrap.pcb.memory.lastActualPromptTokens, isNull);
        failOnHit = null;

        final donationRes = bootstrap.quotaLedger.donateToChild(
          parent: bootstrap.pcb,
          childPid: 99,
          requestedTokens: 400,
        );
        expect(donationRes.ok, isTrue);
        final childPcb = ProcessControlBlock(
          pid: 99,
          parentPid: bootstrap.pcb.pid,
          name: 'explorer_child',
          profile: ProcessProfileId.explorer,
          ring: ProtectionRing.ring3,
          cspace: CapabilityTable(
            initialEntries: <CapabilityEntry>[
              CapabilityEntry(
                handle: const CapHandle('cap_child_svc_decision'),
                resourceScope: DecisionSystemService.kCapabilityScope,
                rights: const <CapRight>{CapRight.read},
              ),
            ],
          ),
          namespace: bootstrap.pcb.namespace,
          quota: donationRes.value!.childQuota,
          memory: VirtualContextMemory(
            sessionId: bootstrap.sessionId,
            systemInstruction: PinnedSystemInstruction(
              instruction: 'child',
              tools: const <SyscallToolSchema>[],
            ),
          ),
        );
        bootstrap.processTable.registerProcess(childPcb);

        final childRes = await bootstrap.syscallGate.invoke(
          SyscallContext(
            pid: childPcb.pid,
            capHandle: const CapHandle('cap_child_svc_decision'),
            sessionId: bootstrap.sessionId,
          ),
          SyscallRequest(
            name: 'sys_service_call',
            args: <String, dynamic>{
              'service': 'decision',
              'command': 'evaluate',
              'args': <String, dynamic>{
                'target': <String, dynamic>{'kind': 'inline', 'text': 'child'},
                'questions': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'id': 'q1',
                    'type': 'predicate',
                    'instructions': 'Child?',
                  },
                ],
              },
            },
          ),
        );
        expect(childRes.ok, isTrue);
        expect(childPcb.quotaUsage.totalTokensUsed, equals(250));
        final settlement = bootstrap.quotaLedger.settleChildExit(
          parent: bootstrap.pcb,
          child: childPcb,
        );
        expect(settlement, isNotNull);
        expect(settlement!.consumedTokens, equals(250));
        expect(bootstrap.pcb.quotaUsage.totalTokensUsed, equals(750));

        bootstrap.pcb.quotaUsage.recordUsage(tokens: 250);
        final hitsBeforeEdquot = httpHits;
        final edquotRes = await bootstrap.syscallGate.invoke(
          SyscallContext(
            pid: bootstrap.pcb.pid,
            capHandle: bootstrap.capHandle,
            sessionId: bootstrap.sessionId,
          ),
          SyscallRequest(
            name: 'sys_service_call',
            args: <String, dynamic>{
              'service': 'decision',
              'command': 'evaluate',
              'args': <String, dynamic>{
                'target': <String, dynamic>{'kind': 'inline', 'text': 'over'},
                'questions': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'id': 'q1',
                    'type': 'predicate',
                    'instructions': 'Over?',
                  },
                ],
              },
            },
          ),
        );
        expect(edquotRes.ok, isFalse);
        expect(edquotRes.error!.code, equals(SyscallErrorCode.edquot));
        expect(httpHits, equals(hitsBeforeEdquot));

        for (final phase in const <SessionRunPhase>[
          SessionRunPhase.bootstrap,
          SessionRunPhase.retrospective,
          SessionRunPhase.memoryConsolidate,
        ]) {
          final phaseContrib = service.contributeToSession(
            ServiceSessionCompilationContext(
              roots: ExecutionRoots(
                targetWorkspaceDir: wsDir.path,
                isTargetDerivedFromAgentHome: false,
              ),
              stage: 3,
              isGroupChatSession: false,
              isConsultSession: false,
              runPhaseOverride: phase,
              environment: const <String, String>{},
            ),
          );
          expect(phaseContrib.extraServiceCapabilities, isEmpty);
        }

        final auditFile = File(
          p.join(
            wsDir.path,
            '.agent_os',
            'logs',
            sanitizeSinglePathSegment(bootstrap.sessionId),
            'syscalls.jsonl',
          ),
        );
        expect(auditFile.existsSync(), isTrue);
        final auditContent = auditFile.readAsStringSync();
        expect(auditContent, contains('"serviceId":"decision"'));
        expect(auditContent, contains('"serviceCommand":"evaluate"'));
      },
    );
  });
}
