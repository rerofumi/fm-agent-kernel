import 'package:agent_kernel/src/vfs/vfs_path_normalizer.dart';
import 'package:test/test.dart';

void main() {
  group('VfsPathNormalizer [D-1905]', () {
    test('normalizeVirtualPath normalizes valid workspace and skills paths', () {
      final rel = VfsPathNormalizer.normalizeVirtualPath(r'lib\src\.\main.dart');
      expect(rel.ok, isTrue);
      expect(rel.virtualPath, '/workspace/lib/src/main.dart');
      expect(rel.segments, <String>['lib', 'src', 'main.dart']);

      final abs = VfsPathNormalizer.normalizeVirtualPath('/workspace/a/b/../c');
      expect(abs.ok, isTrue);
      expect(abs.virtualPath, '/workspace/a/c');
      expect(abs.segments, <String>['a', 'c']);

      final root = VfsPathNormalizer.normalizeVirtualPath('/workspace/');
      expect(root.ok, isTrue);
      expect(root.virtualPath, '/workspace');
      expect(root.segments, isEmpty);

      final skill = VfsPathNormalizer.normalizeVirtualPath(
        '/skills/reviewer/SKILL.md',
        mountRoot: VfsPathNormalizer.skillsVirtualRoot,
      );
      expect(skill.ok, isTrue);
      expect(skill.virtualPath, '/skills/reviewer/SKILL.md');
      expect(skill.segments, <String>['reviewer', 'SKILL.md']);
    });

    test('normalizeVirtualPath rejects NUL, empty, host/UNC, outsideMount, escape, dotDotForbidden, and invalidWildcard', () {
      expect(
        VfsPathNormalizer.normalizeVirtualPath('a\x00b').failureKind,
        VirtualPathFailureKind.nulByte,
      );
      expect(
        VfsPathNormalizer.normalizeVirtualPath('   ').failureKind,
        VirtualPathFailureKind.empty,
      );
      expect(
        VfsPathNormalizer.normalizeVirtualPath(r'C:\Windows\System32').failureKind,
        VirtualPathFailureKind.hostOrUnc,
      );
      expect(
        VfsPathNormalizer.normalizeVirtualPath(r'\\server\share\file').failureKind,
        VirtualPathFailureKind.hostOrUnc,
      );
      expect(
        VfsPathNormalizer.normalizeVirtualPath('/etc/passwd').failureKind,
        VirtualPathFailureKind.outsideMount,
      );
      expect(
        VfsPathNormalizer.normalizeVirtualPath('/workspace/../outside').failureKind,
        VirtualPathFailureKind.escapesMount,
      );
      expect(
        VfsPathNormalizer.normalizeVirtualPath(
          '/workspace/a/../b',
          forbidDotDot: true,
        ).failureKind,
        VirtualPathFailureKind.dotDotForbidden,
      );
      expect(
        VfsPathNormalizer.normalizeVirtualPath(
          '/workspace/board/cards/card-*/artifacts',
          rejectPartialWildcard: true,
        ).failureKind,
        VirtualPathFailureKind.invalidWildcard,
      );
      expect(
        VfsPathNormalizer.normalizeVirtualPath(
          '/workspace/board/cards/*/artifacts',
          rejectPartialWildcard: true,
        ).ok,
        isTrue,
      );
    });

    test('protected segment and pattern checks catch .jj, .git, .agent_os, and .env* case-insensitively', () {
      expect(VfsPathNormalizer.findProtectedSegment(<String>['lib', '.GIT', 'config']), '.GIT');
      expect(VfsPathNormalizer.findProtectedSegment(<String>['.env.local']), '.env.local');
      expect(VfsPathNormalizer.findProtectedSegment(<String>['lib', 'main.dart']), isNull);

      expect(VfsPathNormalizer.isProtectedVirtualPath('/workspace/.jj/repo'), isTrue);
      expect(VfsPathNormalizer.isProtectedVirtualPath('/workspace/.agent_os/logs'), isTrue);
      expect(VfsPathNormalizer.isProtectedVirtualPath('/workspace'), isFalse);

      expect(VfsPathNormalizer.patternReferencesProtectedPath('/workspace/**/.env*'), isTrue);
      expect(VfsPathNormalizer.patternReferencesProtectedPath('.git/**'), isTrue);
      expect(VfsPathNormalizer.patternReferencesProtectedPath('lib/**/*.dart'), isFalse);
    });

    test('stripWindowsExtendedLengthPrefix strips extended and UNC prefixes without touching regular paths', () {
      expect(
        VfsPathNormalizer.stripWindowsExtendedLengthPrefix(r'\\?\C:\repo\ws'),
        r'C:\repo\ws',
      );
      expect(
        VfsPathNormalizer.stripWindowsExtendedLengthPrefix(r'\??\C:\repo\ws'),
        r'C:\repo\ws',
      );
      expect(
        VfsPathNormalizer.stripWindowsExtendedLengthPrefix(
          r'\\?\UNC\server\share\dir',
        ),
        r'\\server\share\dir',
      );
      expect(
        VfsPathNormalizer.stripWindowsExtendedLengthPrefix('/home/user/ws'),
        '/home/user/ws',
      );
    });
  });
}
