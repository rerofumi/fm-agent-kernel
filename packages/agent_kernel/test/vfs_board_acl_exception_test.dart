import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('VfsNamespace /workspace/board ACL & readOnlyExceptionSubpaths ([D-904], TA-P4-06)',
      () {
    late Directory tempRoot;
    late Directory botHomeDir;
    late Directory secondRootDir;
    late File cardMdFile;
    late File proposalFile;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_vfs_board_acl_');
      botHomeDir = Directory(p.join(tempRoot.path, 'bot_home'))
        ..createSync(recursive: true);
      secondRootDir = Directory(p.join(tempRoot.path, 'second_ws'))
        ..createSync(recursive: true);

      cardMdFile = File(
        p.join(botHomeDir.path, 'board', 'cards', 'card_01', 'card.md'),
      )
        ..createSync(recursive: true)
        ..writeAsStringSync('---\ncardId: card_01\nstate: review\n---\n');
      Directory(
        p.join(botHomeDir.path, 'board', 'cards', 'card_01', 'artifacts'),
      ).createSync(recursive: true);
      proposalFile = File(
        p.join(
          botHomeDir.path,
          'board',
          'proposals',
          'shared_skill_impl_foo.json',
        ),
      )
        ..createSync(recursive: true)
        ..writeAsStringSync('{"status":"proposed"}');
      File(p.join(botHomeDir.path, 'SOUL.md')).writeAsStringSync('# Soul');
      File(p.join(botHomeDir.path, 'src', 'app.dart'))
        ..createSync(recursive: true)
        ..writeAsStringSync('void main() {}');
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        try {
          tempRoot.deleteSync(recursive: true);
        } catch (_) {
          // Best-effort cleanup on Windows after junction teardown.
        }
      }
    });

    VfsNamespace buildBoardNamespace() {
      return VfsNamespace(
        workspaceHostRoot: botHomeDir.path,
        readOnlySubpaths: const <String>[
          '/workspace/SOUL.md',
          '/workspace/board',
        ],
        readOnlyExceptionSubpaths: const <String>[
          '/workspace/board/cards/*/artifacts',
        ],
      );
    }

    test('permits writes under /workspace/board/cards/*/artifacts while blocking card.md, proposals, and parent board paths',
        () {
      final ns = buildBoardNamespace();

      // Writable exception targets (exact dir, direct child, nested child, another cardId)
      for (final writablePath in const <String>[
        '/workspace/board/cards/card_01/artifacts',
        '/workspace/board/cards/card_01/artifacts/report.md',
        '/workspace/board/cards/card_01/artifacts/sub/trace.txt',
        '/workspace/board/cards/card_99/artifacts/output.json',
      ]) {
        expect(ns.isReadOnlyVirtualPath(writablePath), isFalse);
        final res = ns.resolveWriteVirtualPath(writablePath);
        expect(res.ok, isTrue, reason: 'Expected write allowed for $writablePath');
        expect(res.value!.isReadOnly, isFalse);
      }

      // Protected read-only targets under /workspace/board
      for (final blockedPath in const <String>[
        '/workspace/board',
        '/workspace/board/cards',
        '/workspace/board/cards/card_01',
        '/workspace/board/cards/card_01/card.md',
        '/workspace/board/cards/evil/card.md',
        '/workspace/board/cards/card_01/artifacts_evil/out.txt',
        '/workspace/board/cards/card_01/artifacts/../card.md',
        '/workspace/board/proposals/shared_skill_impl_foo.json',
        '/workspace/board/proposals/forged.json',
      ]) {
        final writeRes = ns.resolveWriteVirtualPath(blockedPath);
        expect(
          writeRes.ok,
          isFalse,
          reason: 'Expected EACCES write rejection for $blockedPath',
        );
        expect(writeRes.error!.code, equals(SyscallErrorCode.eacces));
        expect(writeRes.error!.reason, equals('READ_ONLY_SUBPATH'));
      }

      // Reading card.md and proposals remains allowed with isReadOnly=true
      final readCard = ns.resolveVirtualPath('/workspace/board/cards/card_01/card.md');
      expect(readCard.ok, isTrue);
      expect(readCard.value!.isReadOnly, isTrue);
      expect(ns.isReadOnlyVirtualPath('/workspace/board/cards/card_01/card.md'), isTrue);

      final readProposal = ns.resolveVirtualPath(
        '/workspace/board/proposals/shared_skill_impl_foo.json',
      );
      expect(readProposal.ok, isTrue);
      expect(readProposal.value!.isReadOnly, isTrue);

      // Normal workspace source file remains writable
      final writeSrc = ns.resolveWriteVirtualPath('/workspace/src/app.dart');
      expect(writeSrc.ok, isTrue);
      expect(writeSrc.value!.isReadOnly, isFalse);

      // Windows case-insensitivity check
      if (Platform.isWindows) {
        expect(
          ns.resolveWriteVirtualPath(
            '/workspace/BOARD/CARDS/card_01/ARTIFACTS/case.txt',
          ).ok,
          isTrue,
        );
        final upperCard = ns.resolveWriteVirtualPath(
          '/workspace/BOARD/CARDS/card_01/CARD.MD',
        );
        expect(upperCard.ok, isFalse);
        expect(upperCard.error!.reason, equals('READ_ONLY_SUBPATH'));
      }
    });

    test('rejects invalid readOnlyExceptionSubpaths patterns in constructor', () {
      final invalidPatterns = <String>[
        '',
        '/workspace',
        '/workspace/board/../cards/*/artifacts',
        '/workspace/board/cards/**/artifacts',
        '/workspace/board/cards/card_*/artifacts',
        '/workspace/.jj/*/artifacts',
        '/workspace/.env/artifacts',
        r'C:\board\cards\*\artifacts',
        r'\\server\share\artifacts',
        '/etc/board/*/artifacts',
        '/workspace/board/cards/\x00/artifacts',
      ];
      for (final pattern in invalidPatterns) {
        expect(
          () => VfsNamespace(
            workspaceHostRoot: botHomeDir.path,
            readOnlySubpaths: const <String>['/workspace/board'],
            readOnlyExceptionSubpaths: <String>[pattern],
          ),
          throwsArgumentError,
          reason: 'Expected ArgumentError for invalid pattern "$pattern"',
        );
      }
    });

    test('withSkillsMount, withWorkspaceHostRoot, and deriveForChild preserve and monotonically attenuate readOnlyExceptionSubpaths',
        () {
      final parent = buildBoardNamespace();

      // 1. withSkillsMount preserves readOnlyExceptionSubpaths
      final withSkills = parent.withSkillsMount(const SkillRegistry.empty());
      expect(
        withSkills.readOnlyExceptionSubpaths,
        equals(parent.readOnlyExceptionSubpaths),
      );
      expect(
        withSkills.resolveWriteVirtualPath(
          '/workspace/board/cards/card_01/artifacts/a.md',
        ).ok,
        isTrue,
      );
      expect(
        withSkills.resolveWriteVirtualPath(
          '/workspace/board/cards/card_01/card.md',
        ).ok,
        isFalse,
      );

      // 2. withWorkspaceHostRoot preserves readOnlyExceptionSubpaths
      final switched = withSkills.withWorkspaceHostRoot(secondRootDir.path);
      expect(
        switched.readOnlyExceptionSubpaths,
        equals(parent.readOnlyExceptionSubpaths),
      );
      expect(
        switched.resolveWriteVirtualPath(
          '/workspace/board/cards/card_01/artifacts/a.md',
        ).ok,
        isTrue,
      );
      expect(
        switched.resolveWriteVirtualPath(
          '/workspace/board/cards/card_01/card.md',
        ).ok,
        isFalse,
      );

      // 3. deriveForChild inherits parent's exceptions by default
      final childInherit = parent.deriveForChild();
      expect(childInherit.ok, isTrue);
      expect(
        childInherit.value!.readOnlyExceptionSubpaths,
        equals(parent.readOnlyExceptionSubpaths),
      );
      expect(
        childInherit.value!.resolveWriteVirtualPath(
          '/workspace/board/cards/card_01/artifacts/ok.txt',
        ).ok,
        isTrue,
      );
      expect(
        childInherit.value!.resolveWriteVirtualPath(
          '/workspace/board/cards/card_01/card.md',
        ).ok,
        isFalse,
      );

      // 4. deriveForChild allows narrowing to a concrete card or stripping all exceptions
      final childNarrow = parent.deriveForChild(
        readOnlyExceptionSubpaths: const <String>[
          '/workspace/board/cards/card_01/artifacts',
        ],
      );
      expect(childNarrow.ok, isTrue);
      expect(
        childNarrow.value!.resolveWriteVirtualPath(
          '/workspace/board/cards/card_01/artifacts/ok.txt',
        ).ok,
        isTrue,
      );
      final otherCardArtifacts = childNarrow.value!.resolveWriteVirtualPath(
        '/workspace/board/cards/card_02/artifacts/nope.txt',
      );
      expect(otherCardArtifacts.ok, isFalse);
      expect(otherCardArtifacts.error!.reason, equals('READ_ONLY_SUBPATH'));

      final childStripAll = parent.deriveForChild(
        readOnlyExceptionSubpaths: const <String>[],
      );
      expect(childStripAll.ok, isTrue);
      expect(
        childStripAll.value!.resolveWriteVirtualPath(
          '/workspace/board/cards/card_01/artifacts/nope.txt',
        ).ok,
        isFalse,
      );

      // 5. deriveForChild rejects widening or introducing new write exceptions
      for (final widened in const <String>[
        '/workspace/board/cards/*',
        '/workspace/board/proposals',
        '/workspace/SOUL.md',
        '/workspace/board/cards/card_01/card.md',
      ]) {
        final res = parent.deriveForChild(
          readOnlyExceptionSubpaths: <String>[widened],
        );
        expect(res.ok, isFalse, reason: 'Expected attenuation violation for $widened');
        expect(res.error!.code, equals(SyscallErrorCode.eperm));
        expect(res.error!.reason, equals('SUBPATH_ATTENUATION_VIOLATION'));
      }
    });

    test(
      'Windows NTFS directory junction (cmd /c mklink /J) inside artifacts/ cannot bypass card.md or proposals/ write protection (TA-P4-06)',
      () {
        final artifactsDir = p.join(
          botHomeDir.path,
          'board',
          'cards',
          'card_01',
          'artifacts',
        );
        final cardDir = p.join(botHomeDir.path, 'board', 'cards', 'card_01');
        final proposalsDir = p.join(botHomeDir.path, 'board', 'proposals');

        final juncCardPath = p.join(artifactsDir, 'junc_card');
        final juncProposalsPath = p.join(artifactsDir, 'junc_proposals');

        final mkCardJunc = Process.runSync(
          'cmd',
          <String>['/c', 'mklink', '/J', juncCardPath, cardDir],
        );
        expect(
          mkCardJunc.exitCode,
          equals(0),
          reason:
              'mklink /J must succeed without admin privilege: ${mkCardJunc.stderr}',
        );

        final mkPropJunc = Process.runSync(
          'cmd',
          <String>['/c', 'mklink', '/J', juncProposalsPath, proposalsDir],
        );
        expect(
          mkPropJunc.exitCode,
          equals(0),
          reason:
              'mklink /J must succeed without admin privilege: ${mkPropJunc.stderr}',
        );

        addTearDown(() {
          Process.runSync('cmd', <String>['/c', 'rmdir', juncCardPath]);
          Process.runSync('cmd', <String>['/c', 'rmdir', juncProposalsPath]);
        });

        final ns = buildBoardNamespace();
        final originalCardContent = cardMdFile.readAsStringSync();
        final originalProposalContent = proposalFile.readAsStringSync();

        // 1. Existing card.md write via junction inside writable artifacts/ -> EACCES: READ_ONLY_SUBPATH
        final writeCardViaJunc = ns.resolveWriteVirtualPath(
          '/workspace/board/cards/card_01/artifacts/junc_card/card.md',
        );
        expect(writeCardViaJunc.ok, isFalse);
        expect(writeCardViaJunc.error!.code, equals(SyscallErrorCode.eacces));
        expect(writeCardViaJunc.error!.reason, equals('READ_ONLY_SUBPATH'));

        // 2. Non-existent file write into card dir via junction -> EACCES: READ_ONLY_SUBPATH
        final writeNewViaJunc = ns.resolveWriteVirtualPath(
          '/workspace/board/cards/card_01/artifacts/junc_card/forged.md',
        );
        expect(writeNewViaJunc.ok, isFalse);
        expect(writeNewViaJunc.error!.code, equals(SyscallErrorCode.eacces));
        expect(writeNewViaJunc.error!.reason, equals('READ_ONLY_SUBPATH'));

        // 3. Proposals write via junction inside writable artifacts/ -> EACCES: READ_ONLY_SUBPATH
        final writeProposalViaJunc = ns.resolveWriteVirtualPath(
          '/workspace/board/cards/card_01/artifacts/junc_proposals/shared_skill_impl_foo.json',
        );
        expect(writeProposalViaJunc.ok, isFalse);
        expect(writeProposalViaJunc.error!.code, equals(SyscallErrorCode.eacces));
        expect(writeProposalViaJunc.error!.reason, equals('READ_ONLY_SUBPATH'));

        // 4. Read via junction marks isReadOnly == true
        final readCardViaJunc = ns.resolveVirtualPath(
          '/workspace/board/cards/card_01/artifacts/junc_card/card.md',
        );
        expect(readCardViaJunc.ok, isTrue);
        expect(readCardViaJunc.value!.isReadOnly, isTrue);

        // 5. Genuine artifact file write (non-junction) remains permitted
        final legitArtifact = ns.resolveWriteVirtualPath(
          '/workspace/board/cards/card_01/artifacts/legit_output.md',
        );
        expect(legitArtifact.ok, isTrue);
        expect(legitArtifact.value!.isReadOnly, isFalse);

        // 6. Underlying protected files remain byte-for-byte unchanged
        expect(cardMdFile.readAsStringSync(), equals(originalCardContent));
        expect(proposalFile.readAsStringSync(), equals(originalProposalContent));
      },
      skip: !Platform.isWindows
          ? 'NTFS directory junction test runs on Windows'
          : false,
    );
  });
}
