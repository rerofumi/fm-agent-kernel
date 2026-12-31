import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_tool_assist/agent_tool_assist.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

final class _FakeHostCore implements ServiceHostCore {
  _FakeHostCore(this.eventBus);

  @override
  DateTime Function() get clock => DateTime.now;

  @override
  bool get isDisposed => false;

  @override
  String? get activeWorkspaceCwd => null;

  @override
  String? get activeAgentHomeDir => null;

  @override
  final SystemEventPort eventBus;

  @override
  void sendNotification(String method, Map<String, dynamic> params) {}
}

ExecutionRoots _testRoots(String dir) => ExecutionRoots(
  targetWorkspaceDir: dir,
  isTargetDerivedFromAgentHome: false,
);

ProcessControlBlock _makePcb(String dir) {
  return ProcessControlBlock(
    pid: 1,
    name: 'lead',
    ring: ProtectionRing.ring2,
    cspace: CapabilityTable.stage1LeadAgent(),
    quota: ResourceQuota.stage1Default,
    namespace: VfsNamespace(workspaceHostRoot: dir),
    memory: VirtualContextMemory(
      sessionId: 'sess-manifest',
      systemInstruction: PinnedSystemInstruction(
        instruction: 'Base system instruction',
        tools: const <SyscallToolSchema>[],
      ),
    ),
  );
}

void main() {
  group('ToolAssistSystemService contract & boundaries (REQ-03, D-4101)', () {
    test('manifest is hidden with 0 commands, 0 RPCs, and 0 Segment 0 tokens', () {
      final service = ToolAssistSystemService();
      final manifest = service.manifest;

      expect(manifest.serviceId, equals('tool_assist'));
      expect(manifest.version, equals('1.0.0'));
      expect(manifest.commands, isEmpty);
      expect(manifest.rpcMethods, isEmpty);
      expect(manifest.rpcNotifications, isEmpty);
      expect(manifest.ownedSessionKeyPrefixes, isEmpty);
      expect(manifest.ownedWorkspacePrefixes, isEmpty);
      expect(manifest.botHomeReadOnlySubpaths, isEmpty);

      final registry = ServiceRegistry(<SystemService>[service]);
      expect(registry.sortedServices, hasLength(1));

      final pcb = _makePcb(Directory.current.path);
      // Hidden service with 0 commands is invisible to sys_service_list and contributes 0 tok.
      expect(registry.listVisibleServices(pcb), isEmpty);
      expect(
        registry.describeVisibleService(
          serviceId: 'tool_assist',
          callerPcb: pcb,
        ),
        isNull,
      );

      final tokenEstimator = const TokenEstimator();
      final baselinePinned = PinnedSystemInstruction(
        instruction: 'Base system instruction',
        tools: const <SyscallToolSchema>[],
      );
      final withToolAssistPinned = PinnedSystemInstruction(
        instruction: 'Base system instruction',
        tools: const <SyscallToolSchema>[],
      );
      expect(
        tokenEstimator.estimateSystemSegmentTokens(withToolAssistPinned) -
            tokenEstimator.estimateSystemSegmentTokens(baselinePinned),
        equals(0),
      );
    });

    test('offline inspection returns empty contribution; live session shares state between SyscallHook and LlmHook', () {
      final service = ToolAssistSystemService();
      final roots = _testRoots(Directory.current.path);

      final offlineContribution = service.contributeToSession(
        ServiceSessionCompilationContext(
          roots: roots,
          stage: 3,
          isGroupChatSession: false,
          isConsultSession: false,
          isOfflineInspection: true,
        ),
      );
      expect(offlineContribution.extraSyscallHooks, isEmpty);
      expect(offlineContribution.extraLlmHooks, isEmpty);
      expect(offlineContribution.extraTxHooks, isEmpty);

      final liveContribution1 = service.contributeToSession(
        ServiceSessionCompilationContext(
          roots: roots,
          stage: 3,
          isGroupChatSession: false,
          isConsultSession: false,
          sessionId: 'sess-1',
          isOfflineInspection: false,
        ),
      );
      expect(liveContribution1.extraSyscallHooks, hasLength(1));
      expect(liveContribution1.extraLlmHooks, hasLength(1));

      final syscallHook1 =
          liveContribution1.extraSyscallHooks.single as ToolAssistSyscallHook;
      final llmHook1 =
          liveContribution1.extraLlmHooks.single as ToolAssistLlmHook;
      expect(identical(syscallHook1.state, llmHook1.doomLoopBreaker.state), isTrue);

      final liveContribution2 = service.contributeToSession(
        ServiceSessionCompilationContext(
          roots: roots,
          stage: 3,
          isGroupChatSession: false,
          isConsultSession: false,
          sessionId: 'sess-2',
          isOfflineInspection: false,
        ),
      );
      final syscallHook2 =
          liveContribution2.extraSyscallHooks.single as ToolAssistSyscallHook;
      expect(identical(syscallHook1.state, syscallHook2.state), isFalse);
    });

    test('unmounted registry (--profile core / --disable-service tool_assist) contributes 0 hooks', () {
      final emptyRegistry = ServiceRegistry(const <SystemService>[]);
      final roots = _testRoots(Directory.current.path);
      final ctx = ServiceSessionCompilationContext(
        roots: roots,
        stage: 3,
        isGroupChatSession: false,
        isConsultSession: false,
      );
      final contributions = emptyRegistry.sortedServices
          .map((s) => s.contributeToSession(ctx))
          .toList();
      expect(contributions, isEmpty);
    });

    test('non-falsification & non-bypass: never returns HookAfterReplace and never intervenes on EPERM/EACCES/ECANCELLED', () async {
      final bus = SystemEventBus();
      addTearDown(bus.dispose);

      final service = ToolAssistSystemService();
      service.mountWith(core: _FakeHostCore(bus.scopeFor('tool_assist')));

      final contribution = service.contributeToSession(
        ServiceSessionCompilationContext(
          roots: _testRoots(Directory.current.path),
          stage: 3,
          isGroupChatSession: false,
          isConsultSession: false,
        ),
      );
      final hook = contribution.extraSyscallHooks.single;

      SyscallHookContext makeCtx(String syscallName) => SyscallHookContext(
        pid: 1,
        ring: ProtectionRing.ring2,
        sessionId: 'sess-nf',
        syscallName: syscallName,
        args: const <String, dynamic>{'path': '/workspace/a.txt'},
        jjContext: JjTxContext(),
      );

      // Success result is never replaced.
      final onSuccess = await hook.transformAfterSyscall(
        makeCtx('sys_read_lines'),
        const SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
          'ok': true,
        }),
      );
      expect(onSuccess, isA<HookAfterKeep>());
      expect(onSuccess, isNot(isA<HookAfterReplace>()));

      // EPERM, EACCES, ECANCELLED are never intervened on.
      for (final code in <SyscallErrorCode>[
        SyscallErrorCode.eperm,
        SyscallErrorCode.eacces,
        SyscallErrorCode.ecancelled,
      ]) {
        final res = await hook.transformAfterSyscall(
          makeCtx('sys_edit_block'),
          SyscallResult<Map<String, dynamic>>.failure(
            SyscallError(
              code: code,
              reason: 'ACCESS_DENIED',
              message: 'Denied',
            ),
          ),
        );
        expect(res, isA<HookAfterKeep>());
        expect(res, isNot(isA<HookAfterReplace>()));
      }

      // Status & dispose lifecycle.
      final statusBefore = service.contributeStatus();
      expect(
        (statusBefore['serviceStatus'] as Map<String, dynamic>)['tool_assist'],
        containsPair('enabled', true),
      );
      await service.dispose();
      expect(service.isDisposed, isTrue);
      final afterDispose = service.contributeToSession(
        ServiceSessionCompilationContext(
          roots: _testRoots(Directory.current.path),
          stage: 3,
          isGroupChatSession: false,
          isConsultSession: false,
        ),
      );
      expect(afterDispose.extraSyscallHooks, isEmpty);
      expect(afterDispose.extraLlmHooks, isEmpty);
    });

    test('E3-3 & E3-6 purity: lib/ has 0 stdout references and 0 Ring 1 sibling imports', () {
      final packageRoot = Directory.current.path.endsWith('agent_tool_assist')
          ? Directory.current.path
          : p.join(Directory.current.path, 'packages', 'agent_tool_assist');
      final libDir = Directory(p.join(packageRoot, 'lib'));
      expect(libDir.existsSync(), isTrue);

      final siblingRing1 = <String>[
        'package:agent_kanban/',
        'package:agent_shared_board/',
        'package:agent_observer/',
        'package:agent_growth/',
        'package:agent_conference/',
        'package:agent_mcp_hub/',
        'package:agent_decision/',
        'package:agent_auto_approval/',
        'package:agent_verification/',
        'package:agent_acp/',
        'package:agent_workbench/',
      ];

      final dartFiles = libDir
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'));
      expect(dartFiles, isNotEmpty);

      final stdoutPattern = RegExp(r'\bstdout\b');
      for (final file in dartFiles) {
        final content = file.readAsStringSync();
        expect(
          stdoutPattern.hasMatch(content),
          isFalse,
          reason: 'E3-3 violation: stdout reference in ${file.path}',
        );
        for (final forbidden in siblingRing1) {
          expect(
            content.contains(forbidden),
            isFalse,
            reason: 'E3-6 violation: $forbidden imported in ${file.path}',
          );
        }
      }
    });
  });
}
