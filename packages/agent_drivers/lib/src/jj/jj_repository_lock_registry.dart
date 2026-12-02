import '../common/async_mutex.dart';
import 'jj_repository_identity.dart';

/// Daemon-wide registry mapping canonical `.jj/repo` store keys to shared FIFO [AsyncMutex] instances ([D-813]).
class JjRepositoryLockRegistry {
  JjRepositoryLockRegistry({
    JjRepositoryIdentityResolver? identityResolver,
  }) : _identityResolver =
            identityResolver ?? const JjRepositoryIdentityResolver();

  final JjRepositoryIdentityResolver _identityResolver;
  final Map<String, AsyncMutex> _locksByCanonicalStoreKey =
      <String, AsyncMutex>{};

  /// Resolves `<workspaceRoot>/.jj/repo` via `[D-802]` and returns the shared [AsyncMutex]
  /// for the underlying `.jj/repo` store.
  ///
  /// Both the main repository working copy (`<repo>/.jj/repo` dir) and any derived
  /// `jj workspace add` directory (`<ws>/.jj/repo` relative pointer file) resolve to
  /// the exact same `canonicalStoreKey` and therefore receive the identical [AsyncMutex].
  AsyncMutex mutexForWorkspace(String workspaceHostRoot) {
    final identity = _identityResolver.resolve(workspaceHostRoot);
    return mutexForCanonicalStoreKey(identity.canonicalStoreKey);
  }

  /// Direct lookup/registration by an already resolved `JjRepositoryIdentity.canonicalStoreKey`.
  AsyncMutex mutexForCanonicalStoreKey(String canonicalStoreKey) {
    return _locksByCanonicalStoreKey.putIfAbsent(
      canonicalStoreKey,
      AsyncMutex.new,
    );
  }

  /// Number of distinct `.jj/repo` stores currently registered in this daemon.
  int get registeredRepositoryCount => _locksByCanonicalStoreKey.length;

  /// Diagnostic snapshot of lock states keyed by `canonicalStoreKey`.
  Map<String, bool> debugLockStates() => <String, bool>{
        for (final entry in _locksByCanonicalStoreKey.entries)
          entry.key: entry.value.isLocked,
      };
}
