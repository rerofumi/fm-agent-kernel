import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/driver_test_support.dart';

final class _FakeCleanPageReplayHandler implements CleanPageReplayHandler {
  _FakeCleanPageReplayHandler({this.staleDetected = true});

  final bool staleDetected;
  int callCount = 0;

  @override
  Future<SyscallResult<CleanPageReplayOutcome>> replay(
    CleanPageReplayContext context,
  ) async {
    callCount++;
    return SyscallResult<CleanPageReplayOutcome>.success(
      CleanPageReplayOutcome(
        updatedMeta: context.meta.copyWith(readSha256: 'sha_updated'),
        staleDetected: staleDetected,
        source: 'clean_workspace',
        sourceTarget: context.meta.virtualPath ?? context.meta.syscallName,
        syscallName: context.meta.syscallName,
        payloadFields: const <String, dynamic>{
          'content': 'reloaded content',
        },
      ),
    );
  }
}

void main() {
  group('Exec splits: BuiltinDartExecRules, ExecPathAclValidator, ReadOnlyNetCommandInspector ([D-1911])', () {
    late Directory tempRoot;
    late VfsNamespace namespace;

    setUp(() {
      tempRoot = createTempTestDir('fm_wp2b_exec_splits_');
      Directory(p.join(tempRoot.path, 'lib')).createSync(recursive: true);
      File(p.join(tempRoot.path, 'lib', 'a.dart')).writeAsStringSync('// a\n');
      namespace = VfsNamespace(workspaceHostRoot: tempRoot.path);
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('BuiltinDartExecRules evaluates test, analyze, and format dry-run rules', () {
      expect(
        BuiltinDartExecRules.rulesBySubcommand.keys,
        containsAll(<String>['test', 'analyze', 'format']),
      );

      final okTest = BuiltinDartExecRules.classify(
        args: const <String>['test', '--concurrency=4', 'lib/a.dart'],
        namespace: namespace,
        resolvedWorkingVirtualDir: VfsNamespace.virtualRoot,
        timeoutMs: 30000,
      );
      expect(okTest.decision, RingDecision.allow);
      expect(okTest.reason, 'ALLOWLISTED_DART_TEST');

      final badConcurrency = BuiltinDartExecRules.classify(
        args: const <String>['test', '--concurrency=99'],
        namespace: namespace,
        resolvedWorkingVirtualDir: VfsNamespace.virtualRoot,
        timeoutMs: 30000,
      );
      expect(badConcurrency.decision, RingDecision.askUser);
      expect(badConcurrency.reason, 'UNALLOWED_DART_TEST_OPTION');

      final okFormat = BuiltinDartExecRules.classify(
        args: const <String>['format', '--output=none', '--set-exit-if-changed', 'lib/a.dart'],
        namespace: namespace,
        resolvedWorkingVirtualDir: VfsNamespace.virtualRoot,
        timeoutMs: 30000,
      );
      expect(okFormat.decision, RingDecision.allow);

      final mutatingFormat = BuiltinDartExecRules.classify(
        args: const <String>['format', 'lib/a.dart'],
        namespace: namespace,
        resolvedWorkingVirtualDir: VfsNamespace.virtualRoot,
        timeoutMs: 30000,
      );
      expect(mutatingFormat.decision, RingDecision.askUser);
      expect(mutatingFormat.reason, 'DART_FORMAT_WITHOUT_OUTPUT_NONE');
    });

    test('ExecPathAclValidator detects in-place mutating commands and resolves virtual args', () {
      expect(
        ExecPathAclValidator.isInPlaceMutatingCommand('dart', const <String>['format', 'lib/a.dart']),
        isTrue,
      );
      expect(
        ExecPathAclValidator.isInPlaceMutatingCommand('dart', const <String>['format', '--output=none', 'lib/a.dart']),
        isFalse,
      );
      expect(
        ExecPathAclValidator.isInPlaceMutatingCommand('dart', const <String>['fix', '--apply']),
        isTrue,
      );

      final resolved = ExecPathAclValidator.resolveHostCommandArg(
        namespace,
        tempRoot.path,
        '/workspace/lib/a.dart',
      );
      expect(resolved, 'lib/a.dart');
    });

    test('ReadOnlyNetCommandInspector & SysExecApprovalScope distinguish GET/HEAD from mutating flags', () {
      final safeScope = SysExecApprovalScope.build(
        command: 'curl',
        args: const <String>['-s', '-X', 'GET', 'https://example.com/docs'],
      );
      expect(safeScope.isOriginScoped, isTrue);
      expect(safeScope.signature, contains('https://example.com'));

      final postScope = SysExecApprovalScope.build(
        command: 'curl',
        args: const <String>['-d', 'a=1', 'https://example.com/docs'],
      );
      expect(postScope.isOriginScoped, isFalse);

      final localScope = SysExecApprovalScope.build(
        command: 'curl',
        args: const <String>['http://127.0.0.1:8080/health'],
      );
      expect(localScope.isOriginScoped, isFalse);
    });
  });

  group('MemPagein CleanPageReplayHandler registry & shared template ([D-1911])', () {
    test('defaultCleanPageReplayHandlers registers all 8 source syscalls', () {
      expect(
        defaultCleanPageReplayHandlers.keys.toSet(),
        equals(<String>{
          'sys_read_lines',
          'sys_skill_read',
          'sys_glob',
          'sys_grep',
          'sys_jj_status',
          'sys_jj_log',
          'sys_jj_diff',
          'sys_jj_conflicts',
        }),
      );
    });

    test('shared refresh completion template updates cleanSource, freshness, and lastReferencedTurn', () async {
      final tempRoot = createTempTestDir('fm_wp2b_pagein_');
      addTearDown(() {
        if (tempRoot.existsSync()) {
          tempRoot.deleteSync(recursive: true);
        }
      });
      final file = File(p.join(tempRoot.path, 'doc.txt'))
        ..writeAsStringSync('hello\n');
      final ns = VfsNamespace(workspaceHostRoot: tempRoot.path);
      final fsDriver = HostFsDriver(namespace: ns);
      final fakeHandler = _FakeCleanPageReplayHandler(staleDetected: true);

      final def = buildMemPageinSyscallDefinition(
        hostFsDriver: fsDriver,
        replayHandlers: <String, CleanPageReplayHandler>{
          'sys_read_lines': fakeHandler,
        },
      );

      const fullCap = CapHandle('cap_full');
      final cspace = CapabilityTable(
        initialEntries: <CapabilityEntry>[
          CapabilityEntry(
            handle: fullCap,
            resourceScope: '/workspace',
            rights: const <CapRight>{
              CapRight.read,
              CapRight.vcsRead,
              CapRight.memManage,
            },
          ),
        ],
      );
      final pcb = ProcessControlBlock(
        pid: 1,
        name: 'lead-agent',
        ring: ProtectionRing.ring2,
        namespace: ns,
        cspace: cspace,
        quota: ResourceQuota.stage1Default,
        memory: VirtualContextMemory(
          sessionId: 'sess_test',
          systemInstruction: PinnedSystemInstruction(
            instruction: 'sys',
            tools: <SyscallToolSchema>[buildMemPageinToolSchema()],
          ),
        ),
      );
      final processTable = KernelProcessTable()..registerProcess(pcb);
      final gate = SyscallGate(
        processTable: processTable,
        approvalGate: ApprovalGate(handler: PolicyApprovalHandler.alwaysAllow()),
        ioCapper: IoPayloadCapper(workspaceHostRoot: tempRoot.path),
        auditLogger: AuditLogger(
          workspaceHostRoot: tempRoot.path,
          sessionId: 'sess_test',
        ),
      )..registerSyscall(def);

      pcb.memory.appendUserTurn('Read doc.txt');
      final page = pcb.memory.appendToolResultTurn(
        const CanonicalToolResultTurn(
          canonicalCallId: 'sc_0001',
          toolName: 'sys_read_lines',
          content: 'old content',
        ),
        cleanSource: CleanPageSourceMeta(
          sourceKind: CleanSourceKind.workspaceFile,
          syscallName: 'sys_read_lines',
          replayArgs: <String, dynamic>{
            'path': '/workspace/${p.basename(file.path)}',
          },
          virtualPath: '/workspace/${p.basename(file.path)}',
          readSha256: 'sha_old',
        ),
      );
      page.freshness = PageFreshnessStatus.stale;

      final res = await gate.invoke(
        SyscallContext(
          sessionId: 'sess_test',
          pid: 1,
          capHandle: fullCap,
        ),
        SyscallRequest(
          name: 'sys_mem_pagein',
          args: <String, dynamic>{'pageId': page.pageId},
        ),
      );

      expect(res.ok, isTrue, reason: res.error?.message);
      expect(fakeHandler.callCount, 1);
      expect(res.value!['wasStale'], isTrue);
      expect(res.value!['content'], 'reloaded content');
      expect(page.freshness, PageFreshnessStatus.fresh);
      expect(page.cleanSource!.readSha256, 'sha_updated');
      expect(page.lastReferencedTurn, pcb.memory.currentTurnNumber);
    });
  });

  group('SkillMutationValidator & SessionSnapshotRedactor splits ([D-1911])', () {
    test('SkillMutationValidator rejects leading/trailing newlines and validates directory resources', () async {
      final nlErr = SkillMutationValidator.validateDescription('hello\n');
      expect(nlErr, isNotNull);
      expect(nlErr!.reason, 'INVALID_SKILL_DESCRIPTION');

      expect(
        SkillMutationValidator.validateSkillBodyLines('', allowEmpty: true),
        isNull,
      );
      expect(
        SkillMutationValidator.validateSkillBodyLines('', allowEmpty: false),
        isNotNull,
      );

      final tempRoot = createTempTestDir('fm_wp2b_skill_val_');
      addTearDown(() {
        if (tempRoot.existsSync()) {
          tempRoot.deleteSync(recursive: true);
        }
      });
      File(p.join(tempRoot.path, 'SKILL.md')).writeAsStringSync('# skill\n');
      Directory(p.join(tempRoot.path, 'references')).createSync();
      File(p.join(tempRoot.path, 'references', 'guide.md'))
          .writeAsStringSync('guide text\n');

      final okRes =
          await SkillMutationValidator.collectAndValidateDirectoryResources(
        tempRoot,
      );
      expect(okRes.ok, isTrue);
      expect(okRes.value!.keys, equals(<String>['references/guide.md']));

      File(p.join(tempRoot.path, 'unexpected.txt')).writeAsStringSync('bad');
      final badRes =
          await SkillMutationValidator.collectAndValidateDirectoryResources(
        tempRoot,
      );
      expect(badRes.ok, isFalse);
      expect(badRes.error!.reason, 'INVALID_SKILL_RESOURCE');
    });

    test('SessionSnapshotRedactor preserves cryptographic signatures while redacting plaintext secrets', () {
      const secret = 'sk-proj-1234567890abcdef1234567890abcdef';
      const sigValue = 'sig_sk-proj-1234567890abcdef1234567890abcdef_opaque';
      const encValue = 'enc_sk-proj-1234567890abcdef1234567890abcdef_blob';
      final redactor = SecretRedactor();

      final turn = CanonicalAssistantTurn(
        originProvider: 'openai',
        originModel: 'gpt-5',
        content: 'Here is key $secret',
        thoughtText: 'Thinking with $secret',
        rawReasoningDetails: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'reasoning.encrypted',
            'data': encValue,
            'signature': sigValue,
            'thoughtSignature': sigValue,
            'thought_signature': sigValue,
            'encrypted_content': encValue,
            'summary': 'Plaintext summary $secret',
          },
        ],
      );

      final redacted =
          redactTurnPreservingSignatures(turn, redactor) as CanonicalAssistantTurn;
      expect(redacted.content, isNot(contains(secret)));
      expect(redacted.thoughtText, isNot(contains(secret)));
      final detail =
          (redacted.rawReasoningDetails as List<dynamic>).first as Map<String, dynamic>;
      expect(detail['data'], encValue);
      expect(detail['signature'], sigValue);
      expect(detail['thoughtSignature'], sigValue);
      expect(detail['thought_signature'], sigValue);
      expect(detail['encrypted_content'], encValue);
      expect(detail['summary'], isNot(contains(secret)));

      final header = SessionSnapshotHeader(
        savedAtUtc: '2026-12-17T00:00:00Z',
        sessionId: 'sess_1',
        sessionUuid: 'uuid_1',
        sessionKey: SessionKey(personaId: 'default', contextId: 'chat:main'),
        modeId: 'default',
        executionRoots: const ExecutionRoots(
          targetWorkspaceDir: '/workspace',
          isTargetDerivedFromAgentHome: false,
        ),
        workspaceBinding: const SessionWorkspaceBinding(
          jjWorkspaceName: 'default',
          jjWorkspaceRoot: '/workspace',
        ),
        jjTxContext: JjTxContext(),
        counters: const SessionSnapshotCounters(
          leadTurnCounter: 1,
          canonicalCallSeq: 1,
          memoryCurrentTurnNumber: 1,
          pageNextHistorySeq: 1,
          pageNextSwapSeq: 1,
          swappedDirtyPagesTotal: 0,
          syscallGateSeqCounter: 1,
        ),
        modelState: const SessionModelState(),
        quotaUsage: QuotaConsumption(),
        suspendState: SessionSuspendState(
          suspended: true,
          pendingInput: PendingInputRequest(
            requestId: 'req_1',
            question: 'Use $secret?',
            options: <String>['Option $secret'],
            contextSummary: 'Summary $secret',
            targetActor: 'human',
            requestedAtUtc: '2026-12-17T00:00:00Z',
          ),
        ),
        pendingGrowthNotices: <String>['Notice $secret'],
      );
      final redactedHeader = redactSnapshotHeader(header, redactor);
      expect(
        redactedHeader.suspendState.pendingInput!.question,
        isNot(contains(secret)),
      );
      expect(
        redactedHeader.suspendState.pendingInput!.options.first,
        isNot(contains(secret)),
      );
      expect(
        redactedHeader.suspendState.pendingInput!.contextSummary,
        isNot(contains(secret)),
      );
      expect(
        redactedHeader.pendingGrowthNotices.first,
        isNot(contains(secret)),
      );
    });
  });
}
