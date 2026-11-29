import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('VfsNamespace multi-layer Path ACL ([D-804], REQ-02)', () {
    late Directory tempRoot;
    late Directory workspaceDir;
    late Directory secondWorkspaceDir;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_vfs_acl_test_');
      workspaceDir = Directory(p.join(tempRoot.path, 'bot_home'))
        ..createSync(recursive: true);
      secondWorkspaceDir = Directory(p.join(tempRoot.path, 'worker_ws'))
        ..createSync(recursive: true);

      // Seed Bot Home structure
      File(p.join(workspaceDir.path, 'SOUL.md')).writeAsStringSync('# Soul');
      File(p.join(workspaceDir.path, 'AGENTS.md'))
          .writeAsStringSync('# Agents');
      File(p.join(workspaceDir.path, 'MEMORY.md'))
          .writeAsStringSync('# Root Memory');
      File(p.join(workspaceDir.path, 'notes', 'public.md'))
        ..createSync(recursive: true)
        ..writeAsStringSync('public note');
      File(p.join(workspaceDir.path, 'profiles', 'reviewer', 'MEMORY.md'))
        ..createSync(recursive: true)
        ..writeAsStringSync('reviewer secret memory');
      File(
        p.join(
          workspaceDir.path,
          'profiles',
          'reviewer',
          'journal',
          '2026-11-29.md',
        ),
      )
        ..createSync(recursive: true)
        ..writeAsStringSync('reviewer private journal');
      File(p.join(workspaceDir.path, 'profiles', 'implementer', 'SOUL.md'))
        ..createSync(recursive: true)
        ..writeAsStringSync('implementer soul');
      File(p.join(workspaceDir.path, 'skills', 'foo', 'SKILL.md'))
        ..createSync(recursive: true)
        ..writeAsStringSync('foo skill');
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        try {
          tempRoot.deleteSync(recursive: true);
        } catch (_) {
          // Best-effort cleanup on Windows if junction removal needs retry.
        }
      }
    });

    test('deniedSubpaths rejects read and write with EACCES: PROTECTED_PERSONA_PATH',
        () {
      final ns = VfsNamespace(
        workspaceHostRoot: workspaceDir.path,
        deniedSubpaths: const <String>[
          '/workspace/profiles/reviewer/MEMORY.md',
          '/workspace/profiles/reviewer/journal',
        ],
        readOnlySubpaths: const <String>[
          '/workspace/SOUL.md',
          '/workspace/skills',
          '/workspace/profiles',
        ],
      );

      final readDeniedFile =
          ns.resolveVirtualPath('/workspace/profiles/reviewer/MEMORY.md');
      expect(readDeniedFile.ok, isFalse);
      expect(readDeniedFile.error!.code, SyscallErrorCode.eacces);
      expect(readDeniedFile.error!.reason, 'PROTECTED_PERSONA_PATH');

      final writeDeniedFile =
          ns.resolveWriteVirtualPath('/workspace/profiles/reviewer/MEMORY.md');
      expect(writeDeniedFile.ok, isFalse);
      expect(writeDeniedFile.error!.code, SyscallErrorCode.eacces);
      expect(writeDeniedFile.error!.reason, 'PROTECTED_PERSONA_PATH');

      final readDeniedDirChild = ns.resolveVirtualPath(
        '/workspace/profiles/reviewer/journal/2026-11-29.md',
      );
      expect(readDeniedDirChild.ok, isFalse);
      expect(readDeniedDirChild.error!.reason, 'PROTECTED_PERSONA_PATH');

      // Case-insensitive match on Windows
      if (Platform.isWindows) {
        final upperDenied =
            ns.resolveVirtualPath('/workspace/PROFILES/REVIEWER/memory.md');
        expect(upperDenied.ok, isFalse);
        expect(upperDenied.error!.reason, 'PROTECTED_PERSONA_PATH');
      }
    });

    test('readOnlySubpaths allows read (isReadOnly=true) and rejects write with EACCES: READ_ONLY_SUBPATH',
        () {
      final ns = VfsNamespace(
        workspaceHostRoot: workspaceDir.path,
        readOnlySubpaths: const <String>[
          '/workspace/SOUL.md',
          '/workspace/skills',
        ],
      );

      final readSoul = ns.resolveVirtualPath('/workspace/SOUL.md');
      expect(readSoul.ok, isTrue);
      expect(readSoul.value!.isReadOnly, isTrue);

      final writeSoul = ns.resolveWriteVirtualPath('/workspace/SOUL.md');
      expect(writeSoul.ok, isFalse);
      expect(writeSoul.error!.code, SyscallErrorCode.eacces);
      expect(writeSoul.error!.reason, 'READ_ONLY_SUBPATH');

      final readSkill = ns.resolveVirtualPath('/workspace/skills/foo/SKILL.md');
      expect(readSkill.ok, isTrue);
      expect(readSkill.value!.isReadOnly, isTrue);

      final writeNewSkill =
          ns.resolveWriteVirtualPath('/workspace/skills/bar/SKILL.md');
      expect(writeNewSkill.ok, isFalse);
      expect(writeNewSkill.error!.code, SyscallErrorCode.eacces);
      expect(writeNewSkill.error!.reason, 'READ_ONLY_SUBPATH');

      // Non-readonly path remains writable
      final writePublic =
          ns.resolveWriteVirtualPath('/workspace/notes/public.md');
      expect(writePublic.ok, isTrue);
      expect(writePublic.value!.isReadOnly, isFalse);
    });

    test('shouldSkipEntry skips deniedSubpaths and protected paths, never readOnlySubpaths',
        () {
      final ns = VfsNamespace(
        workspaceHostRoot: workspaceDir.path,
        deniedSubpaths: const <String>[
          '/workspace/profiles/reviewer/MEMORY.md',
          '/workspace/profiles/reviewer/journal',
        ],
        readOnlySubpaths: const <String>[
          '/workspace/SOUL.md',
          '/workspace/skills',
        ],
      );

      expect(ns.shouldSkipEntry('/workspace/.jj/repo'), isTrue);
      expect(ns.shouldSkipEntry('/workspace/.env'), isTrue);
      expect(
        ns.shouldSkipEntry('/workspace/profiles/reviewer/MEMORY.md'),
        isTrue,
      );
      expect(
        ns.shouldSkipEntry('/workspace/profiles/reviewer/journal/2026-11-29.md'),
        isTrue,
      );
      // Read-only paths MUST NOT be skipped so sys_glob / sys_grep can read them.
      expect(ns.shouldSkipEntry('/workspace/SOUL.md'), isFalse);
      expect(ns.shouldSkipEntry('/workspace/skills/foo/SKILL.md'), isFalse);
      expect(ns.shouldSkipEntry('/workspace/notes/public.md'), isFalse);
    });

    test('isDeniedPattern catches direct patterns and baseVirtualPath inside deniedSubpaths',
        () {
      final ns = VfsNamespace(
        workspaceHostRoot: workspaceDir.path,
        deniedSubpaths: const <String>[
          '/workspace/profiles/reviewer/MEMORY.md',
          '/workspace/profiles/reviewer/journal',
        ],
      );

      expect(ns.isDeniedPattern('profiles/reviewer/MEMORY.md'), isTrue);
      expect(ns.isDeniedPattern('/workspace/profiles/reviewer/MEMORY.md'), isTrue);
      expect(ns.isDeniedPattern('profiles/reviewer/journal/*.md'), isTrue);
      expect(
        ns.isDeniedPattern(
          '*.md',
          baseVirtualPath: '/workspace/profiles/reviewer/journal',
        ),
        isTrue,
      );
      // Broad workspace patterns are NOT denied (entries are skipped instead).
      expect(ns.isDeniedPattern('**/*.md'), isFalse);
      expect(ns.isDeniedPattern('profiles/*/SOUL.md'), isFalse);
      expect(ns.isDeniedPattern('notes/*.md'), isFalse);
    });

    test('withSkillsMount and withWorkspaceHostRoot preserve all multi-layer ACLs without drop',
        () {
      final skillRegistry = SkillRegistry(
        skills: <SkillManifest>[
          SkillManifest(
            name: 'test-skill',
            description: 'Test skill',
            virtualPath: '/skills/test-skill/SKILL.md',
            hostFilePath:
                p.join(workspaceDir.path, 'skills', 'foo', 'SKILL.md'),
            hostDirectoryPath: p.join(workspaceDir.path, 'skills', 'foo'),
            sourceRootPath: p.join(workspaceDir.path, 'skills'),
          ),
        ],
      );

      final original = VfsNamespace(
        workspaceHostRoot: workspaceDir.path,
        allowedWorkspaceSubpaths: const <String>[
          '/workspace/notes',
          '/workspace/profiles',
          '/workspace/SOUL.md',
        ],
        deniedSubpaths: const <String>[
          '/workspace/profiles/reviewer/MEMORY.md',
          '/workspace/profiles/reviewer/journal',
        ],
        readOnlySubpaths: const <String>[
          '/workspace/SOUL.md',
        ],
      );

      // 1. withSkillsMount must preserve deniedSubpaths, readOnlySubpaths, allowedWorkspaceSubpaths
      final remountedSkills = original.withSkillsMount(skillRegistry);
      expect(remountedSkills.isSkillsMounted, isTrue);
      expect(remountedSkills.deniedSubpaths, equals(original.deniedSubpaths));
      expect(
        remountedSkills.readOnlySubpaths,
        equals(original.readOnlySubpaths),
      );
      expect(
        remountedSkills.allowedWorkspaceSubpaths,
        equals(original.allowedWorkspaceSubpaths),
      );
      expect(
        remountedSkills
            .resolveVirtualPath('/workspace/profiles/reviewer/MEMORY.md')
            .error!
            .reason,
        'PROTECTED_PERSONA_PATH',
      );
      expect(
        remountedSkills
            .resolveWriteVirtualPath('/workspace/SOUL.md')
            .error!
            .reason,
        'READ_ONLY_SUBPATH',
      );

      // 2. withWorkspaceHostRoot must switch host root while keeping all ACLs and skillsMount
      final switched = remountedSkills.withWorkspaceHostRoot(
        secondWorkspaceDir.path,
      );
      expect(
        switched.workspaceHostRoot!.toLowerCase(),
        equals(p.normalize(secondWorkspaceDir.resolveSymbolicLinksSync()).toLowerCase()),
      );
      expect(switched.isSkillsMounted, isTrue);
      expect(switched.deniedSubpaths, equals(original.deniedSubpaths));
      expect(switched.readOnlySubpaths, equals(original.readOnlySubpaths));
      expect(
        switched.allowedWorkspaceSubpaths,
        equals(original.allowedWorkspaceSubpaths),
      );
      expect(
        switched
            .resolveVirtualPath('/workspace/profiles/reviewer/MEMORY.md')
            .error!
            .reason,
        'PROTECTED_PERSONA_PATH',
      );
      expect(
        switched.resolveWriteVirtualPath('/workspace/SOUL.md').error!.reason,
        'READ_ONLY_SUBPATH',
      );
      expect(
        switched.resolveVirtualPath('/workspace/outside.txt').error!.reason,
        'OUT_OF_ALLOWED_SUBPATH',
      );
    });

    test('deriveForChild monotonically inherits and unions deniedSubpaths and readOnlySubpaths',
        () {
      final parent = VfsNamespace(
        workspaceHostRoot: workspaceDir.path,
        deniedSubpaths: const <String>[
          '/workspace/profiles/reviewer/MEMORY.md',
        ],
        readOnlySubpaths: const <String>[
          '/workspace/SOUL.md',
        ],
      );

      final childRes = parent.deriveForChild(
        allowedSubpaths: const <String>[
          '/workspace/notes',
          '/workspace/profiles',
          '/workspace/SOUL.md',
        ],
        additionalDeniedSubpaths: const <String>[
          '/workspace/profiles/reviewer/journal',
        ],
        additionalReadOnlySubpaths: const <String>[
          '/workspace/notes/readonly.md',
        ],
      );
      expect(childRes.ok, isTrue);
      final child = childRes.value!;

      // Parent ACLs are strictly preserved and unioned with additional child restrictions.
      expect(
        child.deniedSubpaths,
        containsAll(<String>[
          '/workspace/profiles/reviewer/MEMORY.md',
          '/workspace/profiles/reviewer/journal',
        ]),
      );
      expect(
        child.readOnlySubpaths,
        containsAll(<String>[
          '/workspace/SOUL.md',
          '/workspace/notes/readonly.md',
        ]),
      );
      expect(
        child
            .resolveVirtualPath('/workspace/profiles/reviewer/MEMORY.md')
            .error!
            .reason,
        'PROTECTED_PERSONA_PATH',
      );
      expect(
        child.resolveWriteVirtualPath('/workspace/SOUL.md').error!.reason,
        'READ_ONLY_SUBPATH',
      );
      expect(
        child
            .resolveWriteVirtualPath('/workspace/notes/readonly.md')
            .error!
            .reason,
        'READ_ONLY_SUBPATH',
      );
    });

    test(
      'Windows NTFS directory junction (cmd /c mklink /J) cannot bypass deniedSubpaths or readOnlySubpaths (including non-existent child write)',
      () {
        final deniedJunctionPath = p.join(workspaceDir.path, 'notes', 'j_denied');
        final deniedTargetPath =
            p.join(workspaceDir.path, 'profiles', 'reviewer', 'journal');
        final roJunctionPath = p.join(workspaceDir.path, 'notes', 'j_ro');
        final roTargetPath = p.join(workspaceDir.path, 'skills');

        final mkDenied = Process.runSync(
          'cmd',
          <String>['/c', 'mklink', '/J', deniedJunctionPath, deniedTargetPath],
        );
        expect(
          mkDenied.exitCode,
          0,
          reason:
              'mklink /J must succeed without admin privilege: ${mkDenied.stderr}',
        );

        final mkRo = Process.runSync(
          'cmd',
          <String>['/c', 'mklink', '/J', roJunctionPath, roTargetPath],
        );
        expect(
          mkRo.exitCode,
          0,
          reason: 'mklink /J must succeed without admin privilege: ${mkRo.stderr}',
        );

        addTearDown(() {
          Process.runSync('cmd', <String>['/c', 'rmdir', deniedJunctionPath]);
          Process.runSync('cmd', <String>['/c', 'rmdir', roJunctionPath]);
        });

        final ns = VfsNamespace(
          workspaceHostRoot: workspaceDir.path,
          deniedSubpaths: const <String>[
            '/workspace/profiles/reviewer/journal',
          ],
          readOnlySubpaths: const <String>[
            '/workspace/skills',
          ],
        );

        // 1. Junction into deniedSubpaths: read existing, write existing, write non-existent child -> ALL denied!
        final jDeniedRead =
            ns.resolveVirtualPath('/workspace/notes/j_denied/2026-11-29.md');
        expect(jDeniedRead.ok, isFalse);
        expect(jDeniedRead.error!.code, SyscallErrorCode.eacces);
        expect(jDeniedRead.error!.reason, 'PROTECTED_PERSONA_PATH');

        final jDeniedWriteNew = ns.resolveWriteVirtualPath(
          '/workspace/notes/j_denied/brand_new_secret.md',
        );
        expect(jDeniedWriteNew.ok, isFalse);
        expect(jDeniedWriteNew.error!.code, SyscallErrorCode.eacces);
        expect(jDeniedWriteNew.error!.reason, 'PROTECTED_PERSONA_PATH');

        // 2. Junction into readOnlySubpaths: read allowed (isReadOnly=true), write existing & non-existent child -> DENIED!
        final jRoRead =
            ns.resolveVirtualPath('/workspace/notes/j_ro/foo/SKILL.md');
        expect(jRoRead.ok, isTrue);
        expect(jRoRead.value!.isReadOnly, isTrue);

        final jRoWriteExisting =
            ns.resolveWriteVirtualPath('/workspace/notes/j_ro/foo/SKILL.md');
        expect(jRoWriteExisting.ok, isFalse);
        expect(jRoWriteExisting.error!.code, SyscallErrorCode.eacces);
        expect(jRoWriteExisting.error!.reason, 'READ_ONLY_SUBPATH');

        final jRoWriteNonExistent = ns.resolveWriteVirtualPath(
          '/workspace/notes/j_ro/new_skill/SKILL.md',
        );
        expect(jRoWriteNonExistent.ok, isFalse);
        expect(jRoWriteNonExistent.error!.code, SyscallErrorCode.eacces);
        expect(jRoWriteNonExistent.error!.reason, 'READ_ONLY_SUBPATH');
      },
      skip: !Platform.isWindows
          ? 'NTFS directory junction test runs on Windows'
          : false,
    );
  });
}
