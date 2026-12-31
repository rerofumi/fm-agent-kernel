import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_verification/agent_verification.dart';
import 'package:agent_wire/agent_wire.dart';
import 'package:test/test.dart';

import 'verification_test_support.dart';

void main() {
  group('REQ-14 / D-4305: Mode C verification_run, verification_status, and RPC/serviceStatus', () {
    late Directory repoDir;
    late FakeVerificationServiceHost host;
    late VerificationSystemService service;
    late ServiceRegistry registry;
    late KernelBootstrap bootstrap;
    late TestServiceRpcRegistrar rpcRegistrar;

    Future<void> initRuntime() async {
      repoDir = await createTempVerificationJjRepo();
      host = FakeVerificationServiceHost(activeWorkspaceCwd: repoDir.path);
      service = VerificationSystemService()
        ..mountWith(core: host, workspace: host, runtime: host);
      rpcRegistrar = TestServiceRpcRegistrar();
      service.registerRpcRoutes(rpcRegistrar);

      late KernelBootstrap boundBootstrap;
      registry = ServiceRegistry(
        <SystemService>[service],
        bindingContextProvider: () => ServiceCommandBindingContext(
          bootstrap: boundBootstrap,
          sessionId: 'sess-verify-cmd',
        ),
      );

      final contribution = service.contributeToSession(
        ServiceSessionCompilationContext(
          roots: ExecutionRoots(
            targetWorkspaceDir: repoDir.path,
            isTargetDerivedFromAgentHome: false,
          ),
          stage: 3,
          isGroupChatSession: false,
          isConsultSession: false,
        ),
      );

      bootstrap = KernelBootstrap.create(
        KernelBootstrapConfig(
          workspaceHostRoot: repoDir.path,
          approvalHandler: PolicyApprovalHandler(
            (_, _) async => const ApprovalDecision.allowOnce(),
          ),
          serviceRegistry: registry,
          extraServiceCapabilities: contribution.extraServiceCapabilities,
        ),
      );
      boundBootstrap = bootstrap;
    }

    tearDown(() async {
      await service.dispose();
      await host.disposeHost();
      await safeDeleteTempDir(repoDir);
    });

    SyscallContext callCtx() => SyscallContext(
          pid: bootstrap.pcb.pid,
          capHandle: bootstrap.capHandle,
          sessionId: 'sess-verify-cmd',
        );

    test('manifest exposes 2 discoverable commands and sys_service_describe returns both', () async {
      await initRuntime();
      expect(service.manifest.serviceId, equals('verification'));
      expect(service.manifest.version, equals('1.0.0'));
      expect(
        service.manifest.ownedWorkspacePrefixes,
        equals(const <String>{'ws-verify-'}),
      );
      expect(
        service.manifest.botHomeReadOnlySubpaths,
        equals(const <String>['services/verification']),
      );
      expect(service.manifest.commands, hasLength(2));
      for (final cmd in service.manifest.commands) {
        expect(cmd.exposureTier, equals(ServiceExposureTier.discoverable));
        expect(cmd.effect, equals(ServiceCommandEffect.read));
        expect(cmd.requiredRight, equals(CapRight.read));
      }

      final descRes = await bootstrap.syscallGate.invoke(
        SyscallContext(
          pid: bootstrap.pcb.pid,
          capHandle: bootstrap.capHandle,
          sessionId: 'sess-verify-cmd',
        ),
        SyscallRequest(
          name: 'sys_service_describe',
          args: const <String, dynamic>{'service': 'verification'},
        ),
      );
      expect(descRes.ok, isTrue);
      final commands = descRes.value!['commands'] as List<dynamic>;
      final names = commands
          .map((c) => (c as Map<String, dynamic>)['name'] as String)
          .toList();
      expect(
        names,
        containsAll(<String>['verification_run', 'verification_status']),
      );
    });

    test('verification_run skips cleanly when suites.json is absent', () async {
      await initRuntime();
      final res = await bootstrap.syscallGate.invoke(
        callCtx(),
        SyscallRequest(
          name: 'sys_service_call',
          args: const <String, dynamic>{
            'service': 'verification',
            'command': 'verification_run',
            'args': <String, dynamic>{'suite': 'fast'},
          },
        ),
      );
      expect(res.ok, isTrue);
      expect(res.value!['status'], equals('skipped'));
      expect(res.value!['reason'], equals('SUITES_NOT_CONFIGURED'));
    });

    test('verification_run executes declared suites, rejects unknown suite & injected args, and updates status/RPC', () async {
      await initRuntime();
      writeSuitesJson(repoDir, <String, dynamic>{
        'version': 1,
        'suites': <String, dynamic>{
          'fast': <String, dynamic>{
            'steps': <Map<String, dynamic>>[
              <String, dynamic>{
                'name': 'fast_ok',
                'executable': testDartExecutable,
                'args': <String>['scripts/pass.dart'],
              },
            ],
          },
          'broken': <String, dynamic>{
            'steps': <Map<String, dynamic>>[
              <String, dynamic>{
                'name': 'broken_step',
                'executable': testDartExecutable,
                'args': <String>['scripts/fail.dart'],
              },
            ],
          },
        },
      });

      // 1. Unknown suite -> EINVAL: UNKNOWN_VERIFICATION_SUITE
      final unknownRes = await bootstrap.syscallGate.invoke(
        callCtx(),
        SyscallRequest(
          name: 'sys_service_call',
          args: const <String, dynamic>{
            'service': 'verification',
            'command': 'verification_run',
            'args': <String, dynamic>{'suite': 'nonexistent'},
          },
        ),
      );
      expect(unknownRes.ok, isFalse);
      expect(unknownRes.error!.code, equals(SyscallErrorCode.einval));
      expect(unknownRes.error!.reason, equals('UNKNOWN_VERIFICATION_SUITE'));

      // 2. Arbitrary argument injection -> EINVAL: FORBIDDEN_VERIFICATION_ARGUMENT
      final injectRes = await bootstrap.syscallGate.invoke(
        callCtx(),
        SyscallRequest(
          name: 'sys_service_call',
          args: const <String, dynamic>{
            'service': 'verification',
            'command': 'verification_run',
            'args': <String, dynamic>{
              'suite': 'fast',
              'executable': 'cmd.exe',
            },
          },
        ),
      );
      expect(injectRes.ok, isFalse);
      expect(injectRes.error!.code, equals(SyscallErrorCode.einval));
      expect(injectRes.error!.reason, equals('FORBIDDEN_VERIFICATION_ARGUMENT'));

      // 3. Passing suite run
      final passRes = await bootstrap.syscallGate.invoke(
        callCtx(),
        SyscallRequest(
          name: 'sys_service_call',
          args: const <String, dynamic>{
            'service': 'verification',
            'command': 'verification_run',
            'args': <String, dynamic>{'suite': 'fast'},
          },
        ),
      );
      expect(passRes.ok, isTrue);
      expect(passRes.value!['status'], equals('passed'));
      final passRunId = passRes.value!['runId'] as String;

      // 4. Failing suite run
      final failRes = await bootstrap.syscallGate.invoke(
        callCtx(),
        SyscallRequest(
          name: 'sys_service_call',
          args: const <String, dynamic>{
            'service': 'verification',
            'command': 'verification_run',
            'args': <String, dynamic>{'suite': 'broken'},
          },
        ),
      );
      expect(failRes.ok, isTrue);
      expect(failRes.value!['status'], equals('failed'));
      final failRunId = failRes.value!['runId'] as String;

      // 5. verification_status by runId
      final statusById = await bootstrap.syscallGate.invoke(
        callCtx(),
        SyscallRequest(
          name: 'sys_service_call',
          args: <String, dynamic>{
            'service': 'verification',
            'command': 'verification_status',
            'args': <String, dynamic>{'runId': passRunId},
          },
        ),
      );
      expect(statusById.ok, isTrue);
      expect((statusById.value!['run'] as Map<String, dynamic>)['status'], equals('passed'));

      // 6. verification_status recent list
      final statusRecent = await bootstrap.syscallGate.invoke(
        callCtx(),
        SyscallRequest(
          name: 'sys_service_call',
          args: const <String, dynamic>{
            'service': 'verification',
            'command': 'verification_status',
            'args': <String, dynamic>{'limit': 5},
          },
        ),
      );
      expect(statusRecent.ok, isTrue);
      expect((statusRecent.value!['recentRuns'] as List<dynamic>), hasLength(2));

      // 7. Plane 2 RPC _fm_agent_os/verification/status
      final rpcHandler = rpcRegistrar.requests[AcpMethods.verificationStatus];
      expect(rpcHandler, isNotNull);
      final rpcPayload =
          await rpcHandler!(const <String, dynamic>{}) as Map<String, dynamic>;
      expect(rpcPayload['mounted'], isTrue);
      expect(rpcPayload['configured'], isTrue);
      expect(
        rpcPayload['availableSuites'],
        equals(const <String>['broken', 'fast']),
      );
      expect(
        (rpcPayload['latestRun'] as Map<String, dynamic>)['runId'],
        equals(failRunId),
      );

      // 8. contributeStatus() -> serviceStatus.verification
      final contributed = service.contributeStatus();
      final svcStatus =
          (contributed['serviceStatus'] as Map<String, dynamic>)['verification']
              as Map<String, dynamic>;
      expect(svcStatus['configured'], isTrue);
      expect(svcStatus['latestStatus'], equals('failed'));
      expect(svcStatus['latestRunId'], equals(failRunId));
      expect(svcStatus['inFlightCount'], equals(0));
      expect(await listVerifyWorkspaces(repoDir), isEmpty);
    });
  });
}
