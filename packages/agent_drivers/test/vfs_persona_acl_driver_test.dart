import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void _createJunction(String linkPath, String targetPath) {
  final res = Process.runSync(
    'cmd',
    <String>['/c', 'mklink', '/J', linkPath, targetPath],
    runInShell: false,
  );
  if (res.exitCode != 0) {
    fail(
      'mklink /J failed (exit=${res.exitCode}): '
      'stdout=${res.stdout} stderr=${res.stderr}',
    );
  }
}

void main() {
  late Directory tempRoot;
  late VfsNamespace personaNs;
  late HostFsDriver fsDriver;
  late Win32JobExecDriver execDriver;

  setUp(() {
    tempRoot = Directory.systemTemp.createTempSync('fm_wp2_acl_driver_test_');

    // Create Bot Home style layout.
    File(p.join(tempRoot.path, 'SOUL.md')).writeAsStringSync('Default Soul\n');
    File(p.join(tempRoot.path, 'notes.md')).writeAsStringSync('Public note\n');
    Directory(p.join(tempRoot.path, 'skills', 's1')).createSync(recursive: true);
    File(p.join(tempRoot.path, 'skills', 's1', 'SKILL.md'))
        .writeAsStringSync('Skill content\n');
    Directory(p.join(tempRoot.path, 'profiles', 'reviewer', 'journal'))
        .createSync(recursive: true);
    File(p.join(tempRoot.path, 'profiles', 'reviewer', 'MEMORY.md'))
        .writeAsStringSync('SECRET_REVIEWER_MEMORY_TOKEN\n');
    File(p.join(tempRoot.path, 'profiles', 'reviewer', 'journal', '2026-11-29.md'))
        .writeAsStringSync('SECRET_REVIEWER_JOURNAL_TOKEN\n');
    Directory(p.join(tempRoot.path, 'work')).createSync();
    File(p.join(tempRoot.path, 'work', 'app.dart'))
        .writeAsStringSync('void main() {}\n');

    personaNs = VfsNamespace(
      workspaceHostRoot: tempRoot.path,
      deniedSubpaths: const <String>[
        '/workspace/profiles/reviewer/MEMORY.md',
        '/workspace/profiles/reviewer/journal',
      ],
      readOnlySubpaths: const <String>[
        '/workspace/SOUL.md',
        '/workspace/skills',
      ],
    );
    fsDriver = HostFsDriver(namespace: personaNs);
    execDriver = Win32JobExecDriver(namespace: personaNs);
  });

  tearDown(() {
    if (tempRoot.existsSync()) {
      tempRoot.deleteSync(recursive: true);
    }
  });

  group('HostFsDriver multi-layer ACL ([D-804])', () {
    test('denies direct read/write/edit/glob/grep on deniedSubpaths and hides them in wide scans', () async {
      final readDenied = await fsDriver.readLines(
        path: '/workspace/profiles/reviewer/MEMORY.md',
      );
      expect(readDenied.ok, isFalse);
      expect(readDenied.error!.code, equals(SyscallErrorCode.eacces));
      expect(readDenied.error!.reason, equals('PROTECTED_PERSONA_PATH'));

      final writeDenied = await fsDriver.writeFile(
        path: '/workspace/profiles/reviewer/journal/new.md',
        content: 'intrusion',
      );
      expect(writeDenied.ok, isFalse);
      expect(writeDenied.error!.reason, equals('PROTECTED_PERSONA_PATH'));

      final globDirect = await fsDriver.glob(
        pattern: 'profiles/reviewer/MEMORY.md',
      );
      expect(globDirect.ok, isFalse);
      expect(globDirect.error!.reason, equals('PROTECTED_PERSONA_PATH'));

      final globDirectDir = await fsDriver.glob(
        pattern: 'profiles/reviewer/journal/*.md',
      );
      expect(globDirectDir.ok, isFalse);
      expect(globDirectDir.error!.reason, equals('PROTECTED_PERSONA_PATH'));

      final grepDirectSubpath = await fsDriver.grep(
        pattern: 'SECRET',
        subpath: '/workspace/profiles/reviewer/journal',
      );
      expect(grepDirectSubpath.ok, isFalse);
      expect(grepDirectSubpath.error!.reason, equals('PROTECTED_PERSONA_PATH'));

      final grepDirectInclude = await fsDriver.grep(
        pattern: 'SECRET',
        includeGlob: 'profiles/reviewer/MEMORY.md',
      );
      expect(grepDirectInclude.ok, isFalse);
      expect(grepDirectInclude.error!.reason, equals('PROTECTED_PERSONA_PATH'));

      // Wide glob / grep skips deniedSubpaths but keeps readOnlySubpaths visible.
      final wideGlob = await fsDriver.glob(pattern: '**/*.md');
      expect(wideGlob.ok, isTrue);
      final matchedPaths = (wideGlob.value!['matches'] as List<dynamic>).cast<String>();
      expect(matchedPaths, contains('/workspace/SOUL.md'));
      expect(matchedPaths, contains('/workspace/skills/s1/SKILL.md'));
      expect(matchedPaths, contains('/workspace/notes.md'));
      expect(
        matchedPaths.any((path) => path.contains('profiles/reviewer')),
        isFalse,
      );

      final wideGrep = await fsDriver.grep(pattern: 'SECRET_REVIEWER');
      expect(wideGrep.ok, isTrue);
      expect(wideGrep.value!['totalMatches'], equals(0));
    });

    test('allows reads on readOnlySubpaths and rejects writeFile / editBlock with READ_ONLY_SUBPATH', () async {
      final readSoul = await fsDriver.readLines(path: '/workspace/SOUL.md');
      expect(readSoul.ok, isTrue);
      final sha = readSoul.value!['sha256'] as String;

      final writeSoul = await fsDriver.writeFile(
        path: '/workspace/SOUL.md',
        content: 'Tampered',
        expectedSha256: sha,
      );
      expect(writeSoul.ok, isFalse);
      expect(writeSoul.error!.code, equals(SyscallErrorCode.eacces));
      expect(writeSoul.error!.reason, equals('READ_ONLY_SUBPATH'));

      final editSoul = await fsDriver.editBlock(
        path: '/workspace/SOUL.md',
        expectedSha256: sha,
        oldBlock: 'Default Soul',
        newBlock: 'Hacked Soul',
      );
      expect(editSoul.ok, isFalse);
      expect(editSoul.error!.reason, equals('READ_ONLY_SUBPATH'));

      final createUnderSkills = await fsDriver.writeFile(
        path: '/workspace/skills/s1/extra.md',
        content: 'blocked',
      );
      expect(createUnderSkills.ok, isFalse);
      expect(createUnderSkills.error!.reason, equals('READ_ONLY_SUBPATH'));
    });

    test('blocks NTFS directory junction bypasses for deniedSubpaths and readOnlySubpaths', () async {
      if (!Platform.isWindows) {
        return;
      }
      final deniedLink = p.join(tempRoot.path, 'denied_link');
      final roLink = p.join(tempRoot.path, 'ro_link');
      _createJunction(
        deniedLink,
        p.join(tempRoot.path, 'profiles', 'reviewer', 'journal'),
      );
      _createJunction(
        roLink,
        p.join(tempRoot.path, 'skills'),
      );

      try {
        // Junction to deniedSubpaths: read, write, direct glob all rejected; wide glob skips.
        final readLink = await fsDriver.readLines(
          path: '/workspace/denied_link/2026-11-29.md',
        );
        expect(readLink.ok, isFalse);
        expect(readLink.error!.reason, equals('PROTECTED_PERSONA_PATH'));

        final globLink = await fsDriver.glob(pattern: 'denied_link/*.md');
        expect(globLink.ok, isFalse);
        expect(globLink.error!.reason, equals('PROTECTED_PERSONA_PATH'));

        final wideGlob = await fsDriver.glob(pattern: '**/*.md');
        expect(wideGlob.ok, isTrue);
        final matches = (wideGlob.value!['matches'] as List<dynamic>).cast<String>();
        expect(matches.any((m) => m.contains('denied_link')), isFalse);

        // Junction to readOnlySubpaths: read allowed, writing new child file rejected.
        final readRoLink = await fsDriver.readLines(
          path: '/workspace/ro_link/s1/SKILL.md',
        );
        expect(readRoLink.ok, isTrue);

        final writeRoLinkNewFile = await fsDriver.writeFile(
          path: '/workspace/ro_link/new_bypass.md',
          content: 'should fail',
        );
        expect(writeRoLinkNewFile.ok, isFalse);
        expect(writeRoLinkNewFile.error!.code, equals(SyscallErrorCode.eacces));
        expect(writeRoLinkNewFile.error!.reason, equals('READ_ONLY_SUBPATH'));
      } finally {
        if (Directory(deniedLink).existsSync()) {
          Directory(deniedLink).deleteSync();
        }
        if (Directory(roLink).existsSync()) {
          Directory(roLink).deleteSync();
        }
      }
    });
  });

  group('Win32JobExecDriver & SysExecClassifier ACL enforcement ([D-804])', () {
    test('rejects workingDir, denied args, output flags, in-place commands, and junction bypasses in Stage 2 preconditions', () async {
      const capHandle = CapHandle('cap_workspace_rw');
      final processTable = KernelProcessTable();
      final gate = SyscallGate(
        processTable: processTable,
        approvalGate: ApprovalGate(
          handler: PolicyApprovalHandler(
            (_, _) async => const ApprovalDecision.rejectOnce(),
          ),
        ),
        ioCapper: IoPayloadCapper(workspaceHostRoot: tempRoot.path),
        auditLogger: AuditLogger(
          workspaceHostRoot: tempRoot.path,
          sessionId: 'acl_exec_sess',
        ),
      );
      execDriver.registerSyscalls(gate);

      final pcb = ProcessControlBlock(
        pid: 1,
        name: 'lead',
        ring: ProtectionRing.ring2,
        state: ProcessState.running,
        cspace: CapabilityTable.stage1LeadAgent(handle: capHandle),
        quota: ResourceQuota.stage1Default,
        namespace: personaNs,
        memory: VirtualContextMemory(
          sessionId: 'acl_exec_sess',
          systemInstruction: PinnedSystemInstruction(
            instruction: 'sys',
            tools: const <SyscallToolSchema>[],
          ),
        ),
      );
      processTable.registerProcess(pcb);
      const ctx = SyscallContext(
        pid: 1,
        capHandle: capHandle,
        sessionId: 'acl_exec_sess',
      );

      // 1. workingDir inside readOnlySubpaths -> EACCES: READ_ONLY_SUBPATH
      final wdRo = await gate.invoke(
        ctx,
        SyscallRequest(
          name: 'sys_exec',
          args: const <String, dynamic>{
            'command': 'dart',
            'args': <String>['analyze'],
            'workingDir': '/workspace/skills',
          },
        ),
      );
      expect(wdRo.ok, isFalse);
      expect(wdRo.error!.code, equals(SyscallErrorCode.eacces));
      expect(wdRo.error!.reason, equals('READ_ONLY_SUBPATH'));

      // 2. workingDir inside deniedSubpaths -> EACCES: PROTECTED_PERSONA_PATH
      final wdDenied = await gate.invoke(
        ctx,
        SyscallRequest(
          name: 'sys_exec',
          args: const <String, dynamic>{
            'command': 'dart',
            'args': <String>['analyze'],
            'workingDir': '/workspace/profiles/reviewer/journal',
          },
        ),
      );
      expect(wdDenied.ok, isFalse);
      expect(wdDenied.error!.reason, equals('PROTECTED_PERSONA_PATH'));

      // 3. Command argument referencing deniedSubpaths -> EACCES: PROTECTED_PERSONA_PATH before approval gate
      final argDenied = await gate.invoke(
        ctx,
        SyscallRequest(
          name: 'sys_exec',
          args: const <String, dynamic>{
            'command': 'dart',
            'args': <String>['analyze', 'profiles/reviewer/MEMORY.md'],
          },
        ),
      );
      expect(argDenied.ok, isFalse);
      expect(argDenied.error!.reason, equals('PROTECTED_PERSONA_PATH'));

      // 4. Output flag (-o / --output=) targeting readOnlySubpaths -> EACCES: READ_ONLY_SUBPATH
      final outFlagRo = await gate.invoke(
        ctx,
        SyscallRequest(
          name: 'sys_exec',
          args: const <String, dynamic>{
            'command': 'dart',
            'args': <String>['compile', 'exe', 'work/app.dart', '-o', 'skills/out.exe'],
          },
        ),
      );
      expect(outFlagRo.ok, isFalse);
      expect(outFlagRo.error!.reason, equals('READ_ONLY_SUBPATH'));

      final outEqualsRo = await gate.invoke(
        ctx,
        SyscallRequest(
          name: 'sys_exec',
          args: const <String, dynamic>{
            'command': 'dart',
            'args': <String>['compile', 'exe', 'work/app.dart', '--output=SOUL.md'],
          },
        ),
      );
      expect(outEqualsRo.ok, isFalse);
      expect(outEqualsRo.error!.reason, equals('READ_ONLY_SUBPATH'));

      // 5. In-place `dart format` (without --output=none) targeting readOnlySubpaths -> READ_ONLY_SUBPATH
      final fmtInPlace = await gate.invoke(
        ctx,
        SyscallRequest(
          name: 'sys_exec',
          args: const <String, dynamic>{
            'command': 'dart',
            'args': <String>['format', 'skills'],
          },
        ),
      );
      expect(fmtInPlace.ok, isFalse);
      expect(fmtInPlace.error!.reason, equals('READ_ONLY_SUBPATH'));

      // Non-mutating `dart format --output=none skills` is NOT rejected by ACL validator.
      expect(
        execDriver.classifier.validateCommandAcl(
          command: 'dart',
          args: const <String>['format', '--output=none', 'skills'],
          workingVirtualDir: '/workspace',
        ),
        isNull,
      );

      // 6. Windows NTFS junction bypasses in sys_exec workingDir, args, and -o output
      if (Platform.isWindows) {
        final deniedLink = p.join(tempRoot.path, 'exec_denied_link');
        final roLink = p.join(tempRoot.path, 'exec_ro_link');
        _createJunction(
          deniedLink,
          p.join(tempRoot.path, 'profiles', 'reviewer', 'journal'),
        );
        _createJunction(roLink, p.join(tempRoot.path, 'skills'));

        try {
          final wdRoJunction = await gate.invoke(
            ctx,
            SyscallRequest(
              name: 'sys_exec',
              args: const <String, dynamic>{
                'command': 'dart',
                'args': <String>['analyze'],
                'workingDir': '/workspace/exec_ro_link',
              },
            ),
          );
          expect(wdRoJunction.ok, isFalse);
          expect(wdRoJunction.error!.reason, equals('READ_ONLY_SUBPATH'));

          final argDeniedJunction = await gate.invoke(
            ctx,
            SyscallRequest(
              name: 'sys_exec',
              args: const <String, dynamic>{
                'command': 'dart',
                'args': <String>['analyze', 'exec_denied_link/2026-11-29.md'],
              },
            ),
          );
          expect(argDeniedJunction.ok, isFalse);
          expect(argDeniedJunction.error!.reason, equals('PROTECTED_PERSONA_PATH'));

          final outRoJunction = await gate.invoke(
            ctx,
            SyscallRequest(
              name: 'sys_exec',
              args: const <String, dynamic>{
                'command': 'dart',
                'args': <String>[
                  'compile',
                  'exe',
                  'work/app.dart',
                  '-o',
                  'exec_ro_link/new_bin.exe',
                ],
              },
            ),
          );
          expect(outRoJunction.ok, isFalse);
          expect(outRoJunction.error!.reason, equals('READ_ONLY_SUBPATH'));
        } finally {
          if (Directory(deniedLink).existsSync()) {
            Directory(deniedLink).deleteSync();
          }
          if (Directory(roLink).existsSync()) {
            Directory(roLink).deleteSync();
          }
        }
      }
    });
  });
}
