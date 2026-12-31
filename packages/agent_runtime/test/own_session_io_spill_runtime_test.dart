import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/runtime_test_support.dart';

void main() {
  group('BootstrapDriverWiring own-session io_spill HostFS wiring [D-002]', () {
    test(
      'Mode A: KernelBootstrap wires ioCapper to HostFsDriver for sys_read_lines and sys_grep',
      () async {
        final wsDir = createTempTestDir('fm_rt_spill_mode_a_');
        initJjRepoAt(
          wsDir.path,
          initialFiles: const <String, String>{
            'README.md': '# Mode A test\n',
          },
          initialCommit: true,
        );

        final bootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: wsDir.path,
            sessionId: 'rt_mode_a_sess',
            ioCapConfig: const IoCapConfig(
              maxLines: 10,
              headLines: 4,
              tailLines: 3,
              maxUtf8Bytes: 4096,
            ),
            envLoader: LlmEnvLoader(
              processEnvironment: const <String, String>{},
              currentDirectoryPath: wsDir.path,
            ),
          ),
        );
        addTearDown(bootstrap.dispose);

        final longOutput = List<String>.generate(
          30,
          (i) => 'mode_a_line_${i + 1}${i == 14 ? ': TARGET_TOKEN_A' : ''}',
        ).join('\n');
        final capped = await bootstrap.ioCapper.capText(
          text: longOutput,
          syscallName: 'sys_exec',
          fieldSuffix: 'stdout',
          sessionId: bootstrap.sessionId,
          syscallSeq: 1,
        );
        expect(capped.truncated, isTrue);
        expect(capped.spillPath, isNotNull);
        final spillPath = capped.spillPath!;

        final ctx = SyscallContext(
          pid: bootstrap.pcb.pid,
          capHandle: bootstrap.capHandle,
          sessionId: bootstrap.sessionId,
        );

        // Read middle lines from own-session spill
        final readRes = await bootstrap.syscallGate.invoke(
          ctx,
          SyscallRequest(
            name: 'sys_read_lines',
            args: <String, dynamic>{
              'path': spillPath,
              'startLine': 14,
              'endLine': 16,
            },
          ),
        );
        expect(readRes.ok, isTrue, reason: readRes.error?.toString());
        expect(readRes.value!['totalLines'], equals(30));
        expect(readRes.value!['content'], contains('mode_a_line_15: TARGET_TOKEN_A'));

        // Grep single-file own-session spill
        final grepRes = await bootstrap.syscallGate.invoke(
          ctx,
          SyscallRequest(
            name: 'sys_grep',
            args: <String, dynamic>{
              'pattern': 'TARGET_TOKEN_A',
              'subpath': spillPath,
            },
          ),
        );
        expect(grepRes.ok, isTrue, reason: grepRes.error?.toString());
        expect(grepRes.value!['totalMatches'], equals(1));

        // Cross-session spill is rejected
        final otherSpill = await bootstrap.ioCapper.capText(
          text: longOutput,
          syscallName: 'sys_exec',
          fieldSuffix: 'stdout',
          sessionId: 'other_session_xyz',
          syscallSeq: 2,
        );
        final crossRes = await bootstrap.syscallGate.invoke(
          ctx,
          SyscallRequest(
            name: 'sys_read_lines',
            args: <String, dynamic>{'path': otherSpill.spillPath!},
          ),
        );
        expect(crossRes.ok, isFalse);
        expect(crossRes.error!.code, equals(SyscallErrorCode.eperm));
        expect(crossRes.error!.reason, equals('IO_SPILL_ACCESS_DENIED'));

        // Write to own-session spill is rejected
        final writeRes = await bootstrap.syscallGate.invoke(
          ctx,
          SyscallRequest(
            name: 'sys_write_file',
            args: <String, dynamic>{
              'path': spillPath,
              'content': 'overwrite attempt',
              'expectedSha256': readRes.value!['sha256'] as String,
            },
          ),
        );
        expect(writeRes.ok, isFalse);
        expect(writeRes.error!.code, equals(SyscallErrorCode.eacces));
        expect(writeRes.error!.reason, equals('PROTECTED_INTERNAL_PATH'));

        // Parent sys_glob / sys_grep still skip .agent_os
        final globRes = await bootstrap.syscallGate.invoke(
          ctx,
          SyscallRequest(
            name: 'sys_glob',
            args: const <String, dynamic>{'pattern': '**/*'},
          ),
        );
        expect(globRes.ok, isTrue);
        final globMatches = (globRes.value!['matches'] as List<dynamic>).cast<String>();
        expect(globMatches.any((m) => m.contains('.agent_os')), isFalse);

        final parentGrep = await bootstrap.syscallGate.invoke(
          ctx,
          SyscallRequest(
            name: 'sys_grep',
            args: const <String, dynamic>{'pattern': 'TARGET_TOKEN_A'},
          ),
        );
        expect(parentGrep.ok, isTrue);
        expect(parentGrep.value!['totalMatches'], equals(0));
      },
    );

    test(
      'Mode C: KernelBootstrap reads own-session spill from Bot Home stateRootDir without falling back to targetWorkspaceDir',
      () async {
        final rootDir = createTempTestDir('fm_rt_spill_mode_c_');
        final botHomeDir = p.join(rootDir.path, 'bot_home');
        final targetWsDir = p.join(rootDir.path, 'target_workspace');

        initJjRepoAt(
          botHomeDir,
          initialFiles: const <String, String>{
            'SOUL.md': '# Bot Soul\n',
            'AGENTS.md': '# Bot Agents\n',
            'MEMORY.md': '# Bot Memory\n',
          },
          initialCommit: true,
        );
        initJjRepoAt(
          targetWsDir,
          initialFiles: const <String, String>{
            'app.dart': 'void main() {}\n',
          },
          initialCommit: true,
        );

        final bootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: targetWsDir,
            agentHomeDir: botHomeDir,
            sessionId: 'rt_mode_c_sess',
            ioCapConfig: const IoCapConfig(
              maxLines: 10,
              headLines: 4,
              tailLines: 3,
              maxUtf8Bytes: 4096,
            ),
            envLoader: LlmEnvLoader(
              processEnvironment: const <String, String>{},
              currentDirectoryPath: rootDir.path,
            ),
          ),
        );
        addTearDown(bootstrap.dispose);

        expect(bootstrap.executionRoots.isBotMode, isTrue);
        expect(
          p.equals(bootstrap.executionRoots.stateRootDir, botHomeDir),
          isTrue,
        );
        expect(
          p.equals(bootstrap.namespace.workspaceHostRoot!, targetWsDir),
          isTrue,
        );

        final longOutput = List<String>.generate(
          25,
          (i) => 'mode_c_line_${i + 1}${i == 19 ? ': BOT_HOME_SPILL_TOKEN' : ''}',
        ).join('\n');
        final capped = await bootstrap.ioCapper.capText(
          text: longOutput,
          syscallName: 'sys_exec',
          fieldSuffix: 'stdout',
          sessionId: bootstrap.sessionId,
          syscallSeq: 5,
        );
        expect(capped.truncated, isTrue);
        final spillPath = capped.spillPath!;

        // Confirm physical spill lives under botHomeDir, NOT targetWsDir.
        final safeSession = sanitizeSinglePathSegment(bootstrap.sessionId);
        final fileName = p.posix.basename(spillPath);
        expect(
          File(p.join(botHomeDir, '.agent_os', 'io_spill', safeSession, fileName))
              .existsSync(),
          isTrue,
        );
        expect(
          File(p.join(targetWsDir, '.agent_os', 'io_spill', safeSession, fileName))
              .existsSync(),
          isFalse,
        );

        final ctx = SyscallContext(
          pid: bootstrap.pcb.pid,
          capHandle: bootstrap.capHandle,
          sessionId: bootstrap.sessionId,
        );

        final readRes = await bootstrap.syscallGate.invoke(
          ctx,
          SyscallRequest(
            name: 'sys_read_lines',
            args: <String, dynamic>{
              'path': spillPath,
              'startLine': 19,
              'endLine': 21,
            },
          ),
        );
        expect(readRes.ok, isTrue, reason: readRes.error?.toString());
        expect(readRes.value!['content'], contains('mode_c_line_20: BOT_HOME_SPILL_TOKEN'));

        final grepRes = await bootstrap.syscallGate.invoke(
          ctx,
          SyscallRequest(
            name: 'sys_grep',
            args: <String, dynamic>{
              'pattern': 'BOT_HOME_SPILL_TOKEN',
              'subpath': spillPath,
            },
          ),
        );
        expect(grepRes.ok, isTrue, reason: grepRes.error?.toString());
        expect(grepRes.value!['totalMatches'], equals(1));

        // Decoy file placed ONLY in targetWsDir must NOT be read (no fallback).
        final decoyPath = p.join(
          targetWsDir,
          '.agent_os',
          'io_spill',
          safeSession,
          '88_decoy.txt',
        );
        File(decoyPath)
          ..parent.createSync(recursive: true)
          ..writeAsStringSync('TARGET_WS_DECOY');
        final decoyRes = await bootstrap.syscallGate.invoke(
          ctx,
          SyscallRequest(
            name: 'sys_read_lines',
            args: <String, dynamic>{
              'path': '/workspace/.agent_os/io_spill/$safeSession/88_decoy.txt',
            },
          ),
        );
        expect(decoyRes.ok, isFalse);
        expect(decoyRes.error!.code, equals(SyscallErrorCode.enoent));
        expect(decoyRes.error!.reason, equals('FILE_NOT_FOUND'));
      },
    );
  });
}
