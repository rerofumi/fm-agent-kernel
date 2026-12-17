import 'package:agent_kernel/src/vfs/vfs_subpath_acl.dart';
import 'package:test/test.dart';

void main() {
  group('VfsSubpathAcl [D-1905]', () {
    test('respects injected caseInsensitive flag for denied, readOnly, exception, and allowed checks', () {
      final winAcl = VfsSubpathAcl.fromRaw(
        allowedWorkspaceSubpaths: const <String>['/workspace/Docs'],
        deniedSubpaths: const <String>['/workspace/Docs/Secret'],
        readOnlySubpaths: const <String>['/workspace/Docs/Board'],
        readOnlyExceptionSubpaths: const <String>[
          '/workspace/Docs/Board/Cards/*/Artifacts',
        ],
        caseInsensitive: true,
      );

      expect(winAcl.isDeniedVirtualPath('/workspace/docs/secret/key.txt'), isTrue);
      expect(winAcl.isReadOnlyVirtualPath('/workspace/docs/board/card.md'), isTrue);
      expect(
        winAcl.isReadOnlyVirtualPath('/workspace/docs/board/cards/c1/artifacts/out.txt'),
        isFalse,
      );
      expect(
        winAcl
            .evaluateWorkspaceAccess(
              rawPath: '/workspace/docs/readme.md',
              virtualPath: '/workspace/docs/readme.md',
              forWrite: true,
              isResolvedTarget: false,
            )
            .error,
        isNull,
      );

      final posixAcl = VfsSubpathAcl.fromRaw(
        allowedWorkspaceSubpaths: const <String>['/workspace/Docs'],
        deniedSubpaths: const <String>['/workspace/Docs/Secret'],
        readOnlySubpaths: const <String>['/workspace/Docs/Board'],
        readOnlyExceptionSubpaths: const <String>[
          '/workspace/Docs/Board/Cards/*/Artifacts',
        ],
        caseInsensitive: false,
      );

      expect(posixAcl.isDeniedVirtualPath('/workspace/docs/secret/key.txt'), isFalse);
      expect(posixAcl.isReadOnlyVirtualPath('/workspace/docs/board/card.md'), isFalse);
      expect(
        posixAcl
            .evaluateWorkspaceAccess(
              rawPath: '/workspace/docs/readme.md',
              virtualPath: '/workspace/docs/readme.md',
              forWrite: false,
              isResolvedTarget: false,
            )
            .error
            ?.reason,
        'OUT_OF_ALLOWED_SUBPATH',
      );
    });

    test('enforces evaluation precedence: denied > readOnly (minus exceptions) > allowed', () {
      final acl = VfsSubpathAcl.fromRaw(
        allowedWorkspaceSubpaths: const <String>['/workspace/board'],
        deniedSubpaths: const <String>['/workspace/board/private'],
        readOnlySubpaths: const <String>['/workspace/board'],
        readOnlyExceptionSubpaths: const <String>[
          '/workspace/board/cards/*/artifacts',
        ],
        caseInsensitive: false,
      );

      final denied = acl.evaluateWorkspaceAccess(
        rawPath: '/workspace/board/private/x.md',
        virtualPath: '/workspace/board/private/x.md',
        forWrite: false,
        isResolvedTarget: false,
      );
      expect(denied.error?.reason, 'PROTECTED_PERSONA_PATH');

      final roWrite = acl.evaluateWorkspaceAccess(
        rawPath: '/workspace/board/cards/c1/card.md',
        virtualPath: '/workspace/board/cards/c1/card.md',
        forWrite: true,
        isResolvedTarget: false,
      );
      expect(roWrite.error?.reason, 'READ_ONLY_SUBPATH');
      expect(roWrite.isReadOnly, isTrue);

      final exceptionWrite = acl.evaluateWorkspaceAccess(
        rawPath: '/workspace/board/cards/c1/artifacts/report.md',
        virtualPath: '/workspace/board/cards/c1/artifacts/report.md',
        forWrite: true,
        isResolvedTarget: false,
      );
      expect(exceptionWrite.error, isNull);
      expect(exceptionWrite.isReadOnly, isFalse);

      final outsideAllowed = acl.evaluateWorkspaceAccess(
        rawPath: '/workspace/lib/main.dart',
        virtualPath: '/workspace/lib/main.dart',
        forWrite: false,
        isResolvedTarget: false,
      );
      expect(outsideAllowed.error?.reason, 'OUT_OF_ALLOWED_SUBPATH');
    });

    test('deriveForChild enforces monotonic narrowing and rejects widening or invalid lists', () {
      final parent = VfsSubpathAcl.fromRaw(
        allowedWorkspaceSubpaths: const <String>['/workspace/lib'],
        deniedSubpaths: const <String>['/workspace/lib/secret'],
        readOnlySubpaths: const <String>['/workspace/lib/generated'],
        readOnlyExceptionSubpaths: const <String>[
          '/workspace/lib/generated/*/tmp',
        ],
        caseInsensitive: false,
      );

      // Valid narrowing merges denied/readOnly monotonically and narrows allowed/exceptions.
      final narrowed = parent.deriveForChild(
        isWorkspaceMounted: true,
        allowedSubpaths: const <String>['/workspace/lib/src'],
        additionalDeniedSubpaths: const <String>['/workspace/lib/src/private'],
        additionalReadOnlySubpaths: const <String>['/workspace/lib/src/spec'],
        readOnlyExceptionSubpaths: const <String>[
          '/workspace/lib/generated/card1/tmp',
        ],
      );
      expect(narrowed.ok, isTrue);
      expect(narrowed.value!.allowedWorkspaceSubpaths, <String>[
        '/workspace/lib/src',
      ]);
      expect(narrowed.value!.deniedSubpaths, <String>[
        '/workspace/lib/secret',
        '/workspace/lib/src/private',
      ]);
      expect(narrowed.value!.readOnlySubpaths, <String>[
        '/workspace/lib/generated',
        '/workspace/lib/src/spec',
      ]);
      expect(narrowed.value!.readOnlyExceptionSubpaths, <String>[
        '/workspace/lib/generated/card1/tmp',
      ]);

      // Widening allowedSubpaths is rejected.
      final widenAllowed = parent.deriveForChild(
        isWorkspaceMounted: true,
        allowedSubpaths: const <String>['/workspace/test'],
      );
      expect(widenAllowed.ok, isFalse);
      expect(widenAllowed.error?.reason, 'SUBPATH_ATTENUATION_VIOLATION');

      // Widening readOnlyExceptionSubpaths is rejected.
      final widenException = parent.deriveForChild(
        isWorkspaceMounted: true,
        readOnlyExceptionSubpaths: const <String>[
          '/workspace/lib/generated/*/other',
        ],
      );
      expect(widenException.ok, isFalse);
      expect(widenException.error?.reason, 'SUBPATH_ATTENUATION_VIOLATION');

      // Empty allowedSubpaths list is rejected.
      final emptyAllowed = parent.deriveForChild(
        isWorkspaceMounted: true,
        allowedSubpaths: const <String>[],
      );
      expect(emptyAllowed.ok, isFalse);
      expect(emptyAllowed.error?.reason, 'EMPTY_ALLOWED_SUBPATHS');

      // Unmounted parent cannot grant workspace subpaths.
      final unmountedGrant = parent.deriveForChild(
        isWorkspaceMounted: false,
        allowedSubpaths: const <String>['/workspace/lib'],
      );
      expect(unmountedGrant.ok, isFalse);
      expect(unmountedGrant.error?.reason, 'SUBPATH_ATTENUATION_VIOLATION');
    });

    test('isDeniedPattern detects deterministic prefixes targeting denied subpaths', () {
      final acl = VfsSubpathAcl.fromRaw(
        deniedSubpaths: const <String>['/workspace/personas/other'],
        caseInsensitive: false,
      );
      expect(acl.isDeniedPattern('personas/other/**/*.md'), isTrue);
      expect(acl.isDeniedPattern('**/*.md', baseVirtualPath: '/workspace/personas/other'), isTrue);
      expect(acl.isDeniedPattern('lib/**/*.dart'), isFalse);
    });
  });
}
