import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../jj/jj_repository_identity.dart';

/// Resolves Mode A / Mode B / Mode C [ExecutionRoots] with `.jj/repo` store identity checks ([D-802]).
class ExecutionRootsResolver {
  const ExecutionRootsResolver({
    this.identityResolver = const JjRepositoryIdentityResolver(),
  });

  final JjRepositoryIdentityResolver identityResolver;

  /// Convenience static entry point delegating to a default [ExecutionRootsResolver].
  static SyscallResult<ExecutionRoots> resolve({
    String? cwd,
    String? agentHomeDir,
    String? personaId,
  }) {
    return const ExecutionRootsResolver().resolveRoots(
      cwd: cwd,
      agentHomeDir: agentHomeDir,
      personaId: personaId,
    );
  }

  /// Resolves [cwd], [agentHomeDir], and [personaId] into a validated [ExecutionRoots] ([D-802] §1.3).
  SyscallResult<ExecutionRoots> resolveRoots({
    String? cwd,
    String? agentHomeDir,
    String? personaId,
  }) {
    final trimmedHome = agentHomeDir?.trim();
    final trimmedPersona = personaId?.trim();
    final trimmedCwd = cwd?.trim();

    // Mode A: agentHomeDir omitted.
    if (trimmedHome == null || trimmedHome.isEmpty) {
      if (trimmedPersona != null && trimmedPersona.isNotEmpty) {
        return const SyscallResult<ExecutionRoots>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'PERSONA_REQUIRES_AGENT_HOME',
            message:
                'Option "personaId" cannot be specified without "agentHomeDir" (--bot-home).',
            recoverable: true,
          ),
        );
      }
      if (trimmedCwd == null || trimmedCwd.isEmpty) {
        return const SyscallResult<ExecutionRoots>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'RELATIVE_PATH_NOT_ALLOWED',
            message: 'Mode A requires an absolute "cwd" path.',
            recoverable: true,
          ),
        );
      }

      final targetRes = identityResolver.tryResolve(trimmedCwd);
      if (!targetRes.ok) {
        return SyscallResult<ExecutionRoots>.failure(targetRes.error!);
      }

      return SyscallResult<ExecutionRoots>.success(
        ExecutionRoots(
          targetWorkspaceDir: targetRes.value!.workspaceRoot,
          isTargetDerivedFromAgentHome: false,
        ),
      );
    }

    // Mode B / C: agentHomeDir provided.
    final homeRes = identityResolver.tryResolve(trimmedHome);
    if (!homeRes.ok) {
      return SyscallResult<ExecutionRoots>.failure(homeRes.error!);
    }
    final homeIdentity = homeRes.value!;

    final effectiveCwd =
        (trimmedCwd == null || trimmedCwd.isEmpty) ? trimmedHome : trimmedCwd;
    final targetRes = identityResolver.tryResolve(effectiveCwd);
    if (!targetRes.ok) {
      return SyscallResult<ExecutionRoots>.failure(targetRes.error!);
    }
    final targetIdentity = targetRes.value!;

    final effectivePersonaId =
        (trimmedPersona == null || trimmedPersona.isEmpty)
            ? 'default'
            : trimmedPersona;
    if (!ExecutionRoots.isValidPersonaId(effectivePersonaId)) {
      return SyscallResult<ExecutionRoots>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_PERSONA_ID',
          message:
              'Invalid personaId "$effectivePersonaId". Allowed pattern: ${ExecutionRoots.personaIdPattern.pattern}.',
          recoverable: true,
        ),
      );
    }

    final String personaDir;
    if (effectivePersonaId == 'default') {
      personaDir = homeIdentity.workspaceRoot;
    } else {
      final profilesRoot = p.normalize(
        p.join(homeIdentity.workspaceRoot, 'profiles'),
      );
      final candidatePersonaPath = p.normalize(
        p.join(profilesRoot, effectivePersonaId),
      );
      final candidateDir = Directory(candidatePersonaPath);
      if (!candidateDir.existsSync()) {
        return SyscallResult<ExecutionRoots>.failure(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'PERSONA_NOT_FOUND',
            message:
                'Persona directory "$candidatePersonaPath" does not exist.',
            recoverable: true,
          ),
        );
      }

      final String resolvedProfilesRoot;
      final String resolvedPersonaDir;
      try {
        resolvedProfilesRoot = p.normalize(
          JjRepositoryIdentityResolver.stripExtendedLengthPrefix(
            Directory(profilesRoot).resolveSymbolicLinksSync(),
          ),
        );
        resolvedPersonaDir = p.normalize(
          JjRepositoryIdentityResolver.stripExtendedLengthPrefix(
            candidateDir.resolveSymbolicLinksSync(),
          ),
        );
      } on FileSystemException catch (e) {
        return SyscallResult<ExecutionRoots>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'PERSONA_NOT_FOUND',
            message:
                'Failed to resolve persona directory "$candidatePersonaPath": ${e.message}',
            recoverable: false,
          ),
        );
      }

      if (!_isWithinDirectory(resolvedPersonaDir, resolvedProfilesRoot)) {
        return SyscallResult<ExecutionRoots>.failure(
          SyscallError(
            code: SyscallErrorCode.eacces,
            reason: 'OUT_OF_WORKSPACE_SCOPE',
            message:
                'Persona directory "$candidatePersonaPath" resolves outside "$resolvedProfilesRoot".',
            recoverable: false,
          ),
        );
      }
      personaDir = resolvedPersonaDir;
    }

    final wsRootUnderHome = p.normalize(
      p.join(homeIdentity.workspaceRoot, '.agent_os', 'ws'),
    );
    final isDerived =
        _pathsEqual(targetIdentity.workspaceRoot, homeIdentity.workspaceRoot) ||
            _isWithinDirectory(targetIdentity.workspaceRoot, wsRootUnderHome) ||
            targetIdentity.canonicalStoreKey == homeIdentity.canonicalStoreKey;

    return SyscallResult<ExecutionRoots>.success(
      ExecutionRoots(
        agentHomeDir: homeIdentity.workspaceRoot,
        personaId: effectivePersonaId,
        personaDir: personaDir,
        targetWorkspaceDir: targetIdentity.workspaceRoot,
        isTargetDerivedFromAgentHome: isDerived,
      ),
    );
  }

  static bool _pathsEqual(String a, String b) {
    final normA = p.normalize(a);
    final normB = p.normalize(b);
    if (Platform.isWindows) {
      return normA.toLowerCase() == normB.toLowerCase();
    }
    return normA == normB;
  }

  static bool _isWithinDirectory(String candidate, String parentDir) {
    final normCandidate = p.normalize(candidate);
    final normParent = p.normalize(parentDir);
    if (_pathsEqual(normCandidate, normParent)) {
      return true;
    }
    final prefix = normParent.endsWith(p.separator)
        ? normParent
        : '$normParent${p.separator}';
    if (Platform.isWindows) {
      return normCandidate.toLowerCase().startsWith(prefix.toLowerCase());
    }
    return normCandidate.startsWith(prefix);
  }
}
