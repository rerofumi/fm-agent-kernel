import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/driver_test_support.dart';

bool _createDirJunction(String linkPath, String targetPath) {
  if (Platform.isWindows) {
    final proc = Process.runSync(
      'cmd',
      <String>['/c', 'mklink', '/J', linkPath, targetPath],
    );
    return proc.exitCode == 0;
  }
  Link(linkPath).createSync(targetPath);
  return true;
}

({SyscallGate gate, SyscallContext ctxForSession}) _buildGate({
  required Directory workspaceDir,
  required HostFsDriver fsDriver,
  required IoPayloadCapper ioCapper,
  required String sessionId,
  VfsNamespace? pcbNamespace,
}) {
  final processTable = KernelProcessTable();
  final pcb = ProcessControlBlock(
    pid: 1,
    name: 'lead',
    ring: ProtectionRing.ring2,
    state: ProcessState.running,
    cspace: CapabilityTable.stage1LeadAgent(),
    quota: const ResourceQuota(maxChildProcesses: 0),
    namespace: pcbNamespace ?? fsDriver.namespace,
    memory: VirtualContextMemory(
      sessionId: sessionId,
      systemInstruction: PinnedSystemInstruction(
        instruction: 'System',
        tools: HostFsDriver.allToolSchemas(),
      ),
    ),
  );
  processTable.registerProcess(pcb);

  final gate = SyscallGate(
    processTable: processTable,
    approvalGate: ApprovalGate(handler: PolicyApprovalHandler.alwaysAllow()),
    ioCapper: ioCapper,
    auditLogger: AuditLogger(
      workspaceHostRoot: workspaceDir.path,
      sessionId: sessionId,
    ),
  );
  fsDriver.registerAllSyscalls(gate);

  return (
    gate: gate,
    ctxForSession: SyscallContext(
      pid: 1,
      capHandle: const CapHandle('cap_workspace_rw'),
      sessionId: sessionId,
    ),
  );
}

void main() {
  group('FsOwnSessionIoSpillReader & HostFsDriver integration [D-002]', () {
    test(
      'Mode A (FilePayloadSpillBackend): own-session sys_read_lines and sys_grep succeed while parent scans skip and writes are denied',
      () async {
        final wsDir = createTempTestDir('fm_spill_mode_a_');
        File(p.join(wsDir.path, 'hello.txt')).writeAsStringSync('hello world\n');

        const sessionId = 'sess:alpha/01';
        final spillBackend = FilePayloadSpillBackend(workspaceHostRoot: wsDir.path);
        final ioCapper = IoPayloadCapper(
          config: const IoCapConfig(maxLines: 200, maxUtf8Bytes: 16384),
          workspaceHostRoot: wsDir.path,
          spillBackend: spillBackend,
        );

        final payload = <String>[
          'line_1: alpha start',
          'line_2: UNIQUE_SPILL_NEEDLE_42',
          'line_3: regex_match_999',
          'line_4: tail end',
        ].join('\n');
        final spillPath = spillBackend.writeSpillSync(
          syscallName: 'sys_exec',
          fieldSuffix: 'stdout',
          content: payload,
          sessionId: sessionId,
          syscallSeq: 7,
        )!;
        expect(
          spillPath,
          equals('/workspace/.agent_os/io_spill/sess_alpha_01/7_sys_exec_stdout.txt'),
        );

        final fsDriver = HostFsDriver.forWorkspace(
          wsDir.path,
          ioCapper: ioCapper,
          spillStateRootDir: wsDir.path,
        );
        final (:gate, :ctxForSession) = _buildGate(
          workspaceDir: wsDir,
          fsDriver: fsDriver,
          ioCapper: ioCapper,
          sessionId: sessionId,
        );

        // 1. sys_read_lines with explicit line slice
        final readRes = await gate.invoke(
          ctxForSession,
          SyscallRequest(
            name: 'sys_read_lines',
            args: <String, dynamic>{
              'path': spillPath,
              'startLine': 2,
              'endLine': 3,
            },
          ),
        );
        expect(readRes.ok, isTrue, reason: readRes.error?.toString());
        final readData = readRes.value!;
        expect(readData['path'], equals(spillPath));
        expect(readData['totalLines'], equals(4));
        expect(readData['startLine'], equals(2));
        expect(readData['endLine'], equals(3));
        expect(
          readData['content'],
          equals('line_2: UNIQUE_SPILL_NEEDLE_42\nline_3: regex_match_999'),
        );
        final expectedSha = sha256.convert(utf8.encode(payload)).toString();
        expect(readData['sha256'], equals(expectedSha));
        expect(readData['byteLength'], equals(utf8.encode(payload).length));

        // 2. sys_grep (substring, case-insensitive, regex, includeGlob)
        final grepRes = await gate.invoke(
          ctxForSession,
          SyscallRequest(
            name: 'sys_grep',
            args: <String, dynamic>{
              'pattern': 'unique_spill_needle_42',
              'subpath': spillPath,
              'caseSensitive': false,
              'includeGlob': '*.txt',
            },
          ),
        );
        expect(grepRes.ok, isTrue, reason: grepRes.error?.toString());
        expect(grepRes.value!['totalMatches'], equals(1));
        final grepMatches = grepRes.value!['matches'] as List<dynamic>;
        final firstMatch = grepMatches.single as Map<String, dynamic>;
        expect(firstMatch['path'], equals(spillPath));
        expect(firstMatch['line'], equals(2));

        final regexGrepRes = await gate.invoke(
          ctxForSession,
          SyscallRequest(
            name: 'sys_grep',
            args: <String, dynamic>{
              'pattern': r'regex_match_\d+',
              'subpath': spillPath,
              'isRegex': true,
            },
          ),
        );
        expect(regexGrepRes.ok, isTrue);
        expect(regexGrepRes.value!['totalMatches'], equals(1));

        final nonMatchingInclude = await gate.invoke(
          ctxForSession,
          SyscallRequest(
            name: 'sys_grep',
            args: <String, dynamic>{
              'pattern': 'UNIQUE_SPILL_NEEDLE_42',
              'subpath': spillPath,
              'includeGlob': '*.dart',
            },
          ),
        );
        expect(nonMatchingInclude.ok, isTrue);
        expect(nonMatchingInclude.value!['totalMatches'], equals(0));

        // 3. Parent scans (sys_glob & workspace-root sys_grep) still skip .agent_os
        final globRes = await gate.invoke(
          ctxForSession,
          SyscallRequest(
            name: 'sys_glob',
            args: const <String, dynamic>{'pattern': '**/*'},
          ),
        );
        expect(globRes.ok, isTrue);
        final globMatches = (globRes.value!['matches'] as List<dynamic>).cast<String>();
        expect(globMatches, contains('/workspace/hello.txt'));
        expect(globMatches.any((m) => m.contains('.agent_os')), isFalse);

        final parentGrepRes = await gate.invoke(
          ctxForSession,
          SyscallRequest(
            name: 'sys_grep',
            args: const <String, dynamic>{'pattern': 'UNIQUE_SPILL_NEEDLE_42'},
          ),
        );
        expect(parentGrepRes.ok, isTrue);
        expect(parentGrepRes.value!['totalMatches'], equals(0));

        // 4. Write syscalls remain denied on own-session io_spill
        final editRes = await gate.invoke(
          ctxForSession,
          SyscallRequest(
            name: 'sys_edit_block',
            args: <String, dynamic>{
              'path': spillPath,
              'expectedSha256': expectedSha,
              'oldBlock': 'line_1: alpha start',
              'newBlock': 'line_1: tampered',
            },
          ),
        );
        expect(editRes.ok, isFalse);
        expect(editRes.error!.code, equals(SyscallErrorCode.eacces));
        expect(editRes.error!.reason, equals('PROTECTED_INTERNAL_PATH'));

        final writeRes = await gate.invoke(
          ctxForSession,
          SyscallRequest(
            name: 'sys_write_file',
            args: <String, dynamic>{
              'path': spillPath,
              'content': 'tampered',
              'expectedSha256': expectedSha,
            },
          ),
        );
        expect(writeRes.ok, isFalse);
        expect(writeRes.error!.code, equals(SyscallErrorCode.eacces));
        expect(writeRes.error!.reason, equals('PROTECTED_INTERNAL_PATH'));
      },
    );

    test(
      'Mode C isolation: reads from stateRootDir and never falls back to external targetWorkspaceDir',
      () async {
        final stateRootDir = createTempTestDir('fm_spill_mode_c_state_');
        final targetWorkspaceDir = createTempTestDir('fm_spill_mode_c_ws_');

        const sessionId = 'sess_mode_c';
        final spillBackend = FilePayloadSpillBackend(
          workspaceHostRoot: stateRootDir.path,
        );
        final ioCapper = IoPayloadCapper(
          config: const IoCapConfig(),
          workspaceHostRoot: stateRootDir.path,
          spillBackend: spillBackend,
        );

        final spillPath = spillBackend.writeSpillSync(
          syscallName: 'sys_exec',
          fieldSuffix: 'stdout',
          content: 'FROM_STATE_ROOT_ONLY\nline2',
          sessionId: sessionId,
          syscallSeq: 1,
        )!;

        // Place a decoy file with the same path under targetWorkspaceDir.
        final decoyFile = File(
          p.join(
            targetWorkspaceDir.path,
            '.agent_os',
            'io_spill',
            sessionId,
            '1_sys_exec_stdout.txt',
          ),
        );
        decoyFile.parent.createSync(recursive: true);
        decoyFile.writeAsStringSync('DECOY_FROM_TARGET_WORKSPACE');

        // Also place a file that exists ONLY in targetWorkspaceDir, not in stateRootDir.
        final targetOnlyFile = File(
          p.join(
            targetWorkspaceDir.path,
            '.agent_os',
            'io_spill',
            sessionId,
            '99_only_in_target.txt',
          ),
        );
        targetOnlyFile.writeAsStringSync('SHOULD_NEVER_BE_READ');

        final fsDriver = HostFsDriver.forWorkspace(
          targetWorkspaceDir.path,
          ioCapper: ioCapper,
          spillStateRootDir: stateRootDir.path,
        );

        final readReal = await fsDriver.readLines(
          path: spillPath,
          callerSessionId: sessionId,
        );
        expect(readReal.ok, isTrue, reason: readReal.error?.toString());
        expect(readReal.value!['content'], contains('FROM_STATE_ROOT_ONLY'));
        expect(
          readReal.value!['content'],
          isNot(contains('DECOY_FROM_TARGET_WORKSPACE')),
        );

        final readTargetOnly = await fsDriver.readLines(
          path: '/workspace/.agent_os/io_spill/$sessionId/99_only_in_target.txt',
          callerSessionId: sessionId,
        );
        expect(readTargetOnly.ok, isFalse);
        expect(readTargetOnly.error!.code, equals(SyscallErrorCode.enoent));
        expect(readTargetOnly.error!.reason, equals('FILE_NOT_FOUND'));
      },
    );

    test(
      'InMemoryPayloadSpillBackend and NoopPayloadSpillBackend follow backend contracts',
      () async {
        final wsDir = createTempTestDir('fm_spill_backends_');
        const sessionId = 'sess_mem';

        // InMemoryPayloadSpillBackend
        final memBackend = InMemoryPayloadSpillBackend();
        final memCapper = IoPayloadCapper(
          config: const IoCapConfig(),
          spillBackend: memBackend,
        );
        final memPath = memBackend.writeSpillSync(
          syscallName: 'sys_read_lines',
          fieldSuffix: 'content',
          content: 'mem_line_1\nmem_line_2_HIT\nmem_line_3',
          sessionId: sessionId,
          syscallSeq: 3,
        )!;
        final memDriver = HostFsDriver.forWorkspace(
          wsDir.path,
          ioCapper: memCapper,
        );

        final memRead = await memDriver.readLines(
          path: memPath,
          startLine: 2,
          endLine: 2,
          callerSessionId: sessionId,
        );
        expect(memRead.ok, isTrue, reason: memRead.error?.toString());
        expect(memRead.value!['content'], equals('mem_line_2_HIT'));
        expect(
          memRead.value!['modifiedUtc'],
          equals(DateTime.fromMillisecondsSinceEpoch(0, isUtc: true).toIso8601String()),
        );

        final memGrep = await memDriver.grep(
          pattern: 'mem_line_2_HIT',
          subpath: memPath,
          callerSessionId: sessionId,
        );
        expect(memGrep.ok, isTrue);
        expect(memGrep.value!['totalMatches'], equals(1));

        final memMissing = await memDriver.readLines(
          path: '/workspace/.agent_os/io_spill/$sessionId/missing.txt',
          callerSessionId: sessionId,
        );
        expect(memMissing.ok, isFalse);
        expect(memMissing.error!.code, equals(SyscallErrorCode.enoent));
        expect(memMissing.error!.reason, equals('FILE_NOT_FOUND'));

        // NoopPayloadSpillBackend (Fail-Closed)
        final noopCapper = IoPayloadCapper(
          config: const IoCapConfig(),
          spillBackend: const NoopPayloadSpillBackend(),
        );
        final noopDriver = HostFsDriver.forWorkspace(
          wsDir.path,
          ioCapper: noopCapper,
        );
        final noopRead = await noopDriver.readLines(
          path: '/workspace/.agent_os/io_spill/$sessionId/1_sys_exec.txt',
          callerSessionId: sessionId,
        );
        expect(noopRead.ok, isFalse);
        expect(noopRead.error!.code, equals(SyscallErrorCode.enoent));
        expect(noopRead.error!.reason, equals('IO_SPILL_NOT_AVAILABLE'));
      },
    );

    test(
      'rejects cross-session access, missing sessionId, protected .agent_os siblings, directory subpaths, traversal, and NUL',
      () async {
        final wsDir = createTempTestDir('fm_spill_deny_');
        final spillBackend = FilePayloadSpillBackend(workspaceHostRoot: wsDir.path);
        final ioCapper = IoPayloadCapper(
          config: const IoCapConfig(),
          workspaceHostRoot: wsDir.path,
          spillBackend: spillBackend,
        );

        final otherSpillPath = spillBackend.writeSpillSync(
          syscallName: 'sys_exec',
          fieldSuffix: 'stdout',
          content: 'OTHER_SESSION_SECRET',
          sessionId: 'sess_other',
          syscallSeq: 1,
        )!;
        final ownSpillPath = spillBackend.writeSpillSync(
          syscallName: 'sys_exec',
          fieldSuffix: 'stdout',
          content: 'OWN_SESSION_DATA',
          sessionId: 'sess_self',
          syscallSeq: 2,
        )!;
        File(p.join(wsDir.path, '.agent_os', '.env'))
          ..parent.createSync(recursive: true)
          ..writeAsStringSync('OPENAI_API_KEY=sk-secret');
        File(p.join(wsDir.path, '.agent_os', 'sessions', 's1.json'))
          ..parent.createSync(recursive: true)
          ..writeAsStringSync('{"secret":true}');

        final fsDriver = HostFsDriver.forWorkspace(
          wsDir.path,
          ioCapper: ioCapper,
          spillStateRootDir: wsDir.path,
        );
        final (:gate, :ctxForSession) = _buildGate(
          workspaceDir: wsDir,
          fsDriver: fsDriver,
          ioCapper: ioCapper,
          sessionId: 'sess_self',
        );

        // Cross-session read & grep denied
        final crossRead = await gate.invoke(
          ctxForSession,
          SyscallRequest(
            name: 'sys_read_lines',
            args: <String, dynamic>{'path': otherSpillPath},
          ),
        );
        expect(crossRead.ok, isFalse);
        expect(crossRead.error!.code, equals(SyscallErrorCode.eperm));
        expect(crossRead.error!.reason, equals('IO_SPILL_ACCESS_DENIED'));

        final crossGrep = await gate.invoke(
          ctxForSession,
          SyscallRequest(
            name: 'sys_grep',
            args: <String, dynamic>{
              'pattern': 'OTHER_SESSION_SECRET',
              'subpath': otherSpillPath,
            },
          ),
        );
        expect(crossGrep.ok, isFalse);
        expect(crossGrep.error!.code, equals(SyscallErrorCode.eperm));
        expect(crossGrep.error!.reason, equals('IO_SPILL_ACCESS_DENIED'));

        // Missing or "_" sessionId denied
        final missingSess = await fsDriver.readLines(
          path: ownSpillPath,
          callerSessionId: null,
        );
        expect(missingSess.ok, isFalse);
        expect(missingSess.error!.code, equals(SyscallErrorCode.eperm));
        expect(missingSess.error!.reason, equals('IO_SPILL_SESSION_UNAVAILABLE'));

        // Protected .agent_os siblings, non-.txt files, directory subpaths, traversal, and NUL
        final deniedPaths = <String>[
          '/workspace/.agent_os/.env',
          '/workspace/.agent_os/sessions/s1.json',
          '/workspace/.agent_os/io_spill',
          '/workspace/.agent_os/io_spill/sess_self',
          '/workspace/.agent_os/io_spill/sess_self/2_sys_exec_stdout.json',
          '/workspace/.agent_os/io_spill/sess_self/../sess_other/1_sys_exec_stdout.txt',
          '/workspace/.agent_os/io_spill/./sess_self/2_sys_exec_stdout.txt',
          '/workspace/.agent_os/io_spill/sess_self/2_sys_exec_stdout.txt\x00',
        ];
        for (final badPath in deniedPaths) {
          final r = await gate.invoke(
            ctxForSession,
            SyscallRequest(
              name: 'sys_read_lines',
              args: <String, dynamic>{'path': badPath},
            ),
          );
          expect(r.ok, isFalse, reason: 'sys_read_lines must reject $badPath');
          expect(r.error!.code, equals(SyscallErrorCode.eacces));

          final g = await gate.invoke(
            ctxForSession,
            SyscallRequest(
              name: 'sys_grep',
              args: <String, dynamic>{
                'pattern': 'SECRET',
                'subpath': badPath,
              },
            ),
          );
          expect(g.ok, isFalse, reason: 'sys_grep must reject $badPath');
          expect(g.error!.code, equals(SyscallErrorCode.eacces));
        }
      },
    );

    test(
      'rejects symlink/junction at any level of io_spill hierarchy and rejects VfsNamespace.empty()',
      () async {
        final outsideDir = createTempTestDir('fm_spill_sym_outside_');
        File(p.join(outsideDir.path, '1_sys_exec.txt'))
            .writeAsStringSync('ESCAPED_SECRET');

        // Case 1: session directory is a junction
        final wsSessionLink = createTempTestDir('fm_spill_sym_sess_');
        final ioSpillDir = Directory(
          p.join(wsSessionLink.path, '.agent_os', 'io_spill'),
        )..createSync(recursive: true);
        final sessionLinkPath = p.join(ioSpillDir.path, 'sess_sym');
        expect(_createDirJunction(sessionLinkPath, outsideDir.path), isTrue);

        final capper1 = IoPayloadCapper(
          config: const IoCapConfig(),
          workspaceHostRoot: wsSessionLink.path,
          spillBackend: FilePayloadSpillBackend(
            workspaceHostRoot: wsSessionLink.path,
          ),
        );
        final driver1 = HostFsDriver.forWorkspace(
          wsSessionLink.path,
          ioCapper: capper1,
          spillStateRootDir: wsSessionLink.path,
        );
        final symSessRes = await driver1.readLines(
          path: '/workspace/.agent_os/io_spill/sess_sym/1_sys_exec.txt',
          callerSessionId: 'sess_sym',
        );
        expect(symSessRes.ok, isFalse);
        expect(symSessRes.error!.code, equals(SyscallErrorCode.eperm));
        expect(symSessRes.error!.reason, equals('IO_SPILL_ACCESS_DENIED'));

        // Case 2: .agent_os directory itself is a junction
        final wsAgentOsLink = createTempTestDir('fm_spill_sym_agentos_');
        final outsideAgentOs = createTempTestDir('fm_spill_sym_agentos_target_');
        File(p.join(outsideAgentOs.path, 'io_spill', 'sess_sym', '1_sys_exec.txt'))
          ..parent.createSync(recursive: true)
          ..writeAsStringSync('ESCAPED_AGENT_OS');
        expect(
          _createDirJunction(
            p.join(wsAgentOsLink.path, '.agent_os'),
            outsideAgentOs.path,
          ),
          isTrue,
        );
        final capper2 = IoPayloadCapper(
          config: const IoCapConfig(),
          workspaceHostRoot: wsAgentOsLink.path,
          spillBackend: FilePayloadSpillBackend(
            workspaceHostRoot: wsAgentOsLink.path,
          ),
        );
        final driver2 = HostFsDriver.forWorkspace(
          wsAgentOsLink.path,
          ioCapper: capper2,
          spillStateRootDir: wsAgentOsLink.path,
        );
        final symAgentOsRes = await driver2.readLines(
          path: '/workspace/.agent_os/io_spill/sess_sym/1_sys_exec.txt',
          callerSessionId: 'sess_sym',
        );
        expect(symAgentOsRes.ok, isFalse);
        expect(symAgentOsRes.error!.code, equals(SyscallErrorCode.eperm));
        expect(symAgentOsRes.error!.reason, equals('IO_SPILL_ACCESS_DENIED'));

        // Case 3: io_spill directory is a junction
        final wsIoSpillLink = createTempTestDir('fm_spill_sym_iospill_');
        final outsideIoSpill = createTempTestDir('fm_spill_sym_iospill_target_');
        File(p.join(outsideIoSpill.path, 'sess_sym', '1_sys_exec.txt'))
          ..parent.createSync(recursive: true)
          ..writeAsStringSync('ESCAPED_IO_SPILL');
        Directory(p.join(wsIoSpillLink.path, '.agent_os'))
            .createSync(recursive: true);
        expect(
          _createDirJunction(
            p.join(wsIoSpillLink.path, '.agent_os', 'io_spill'),
            outsideIoSpill.path,
          ),
          isTrue,
        );
        final capper3 = IoPayloadCapper(
          config: const IoCapConfig(),
          workspaceHostRoot: wsIoSpillLink.path,
          spillBackend: FilePayloadSpillBackend(
            workspaceHostRoot: wsIoSpillLink.path,
          ),
        );
        final driver3 = HostFsDriver.forWorkspace(
          wsIoSpillLink.path,
          ioCapper: capper3,
          spillStateRootDir: wsIoSpillLink.path,
        );
        final symIoSpillRes = await driver3.grep(
          pattern: 'ESCAPED_IO_SPILL',
          subpath: '/workspace/.agent_os/io_spill/sess_sym/1_sys_exec.txt',
          callerSessionId: 'sess_sym',
        );
        expect(symIoSpillRes.ok, isFalse);
        expect(symIoSpillRes.error!.code, equals(SyscallErrorCode.eperm));
        expect(symIoSpillRes.error!.reason, equals('IO_SPILL_ACCESS_DENIED'));

        // Case 4: VfsNamespace.empty() (WebResearcher / sterile namespace) is always rejected
        final emptyNs = const VfsNamespace.empty();
        final preErr = driver1.checkReadPathPrecondition(
          '/workspace/.agent_os/io_spill/sess_sym/1_sys_exec.txt',
          effectiveNamespace: emptyNs,
        );
        expect(preErr, isNotNull);
        expect(preErr!.code, equals(SyscallErrorCode.eacces));
        expect(preErr.reason, equals('WORKSPACE_NOT_MOUNTED'));

        final emptyRead = await driver1.readLines(
          path: '/workspace/.agent_os/io_spill/sess_sym/1_sys_exec.txt',
          namespaceOverride: emptyNs,
          callerSessionId: 'sess_sym',
        );
        expect(emptyRead.ok, isFalse);
        expect(emptyRead.error!.code, equals(SyscallErrorCode.eacces));
        expect(emptyRead.error!.reason, equals('WORKSPACE_NOT_MOUNTED'));

        final emptyGrep = await driver1.grep(
          pattern: 'ESCAPED',
          subpath: '/workspace/.agent_os/io_spill/sess_sym/1_sys_exec.txt',
          namespaceOverride: emptyNs,
          callerSessionId: 'sess_sym',
        );
        expect(emptyGrep.ok, isFalse);
        expect(emptyGrep.error!.code, equals(SyscallErrorCode.eacces));
        expect(emptyGrep.error!.reason, equals('WORKSPACE_NOT_MOUNTED'));
      },
    );
  });
}
