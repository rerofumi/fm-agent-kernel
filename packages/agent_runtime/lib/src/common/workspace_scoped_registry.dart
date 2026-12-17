import 'dart:async';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:path/path.dart' as p;

/// Scope-keyed singleton registry with Windows case-insensitive path normalization
/// and optional `.jj/repo` `canonicalStoreKey` resolution ([D-1917]).
class WorkspaceScopedRegistry<T> {
  WorkspaceScopedRegistry({this.resolveJjCanonicalStore = false});

  final bool resolveJjCanonicalStore;
  final Map<String, T> _entries = <String, T>{};

  /// Normalizes [rawPath] via `p.normalize(p.absolute(rawPath))` (lowercased on Windows).
  ///
  /// When [resolveJjCanonicalStore] is `true` and [rawPath] points to a valid `.jj`
  /// repository, returns `JjRepositoryIdentity.canonicalStoreKey`. If `.jj` resolution
  /// fails (e.g. deleted directory or non-jj path), safely falls back to the normalized
  /// filesystem path key without throwing.
  static String normalizePathKey(
    String rawPath, {
    bool resolveJjCanonicalStore = false,
  }) {
    final trimmed = rawPath.trim();
    if (resolveJjCanonicalStore && trimmed.isNotEmpty) {
      try {
        final idRes = JjRepositoryIdentity.tryResolve(trimmed);
        if (idRes.ok && idRes.value != null) {
          return idRes.value!.canonicalStoreKey;
        }
      } on Object {
        // Fall back to normalized host path key when repository identity cannot be resolved.
      }
    }
    final normalized = p.normalize(p.absolute(trimmed));
    return Platform.isWindows ? normalized.toLowerCase() : normalized;
  }

  /// Builds an optionally prefixed scope key (e.g., `bot:<pathKey>` or `mode_a:<pathKey>`).
  static String scopedKey(
    String rawPath, {
    String? prefix,
    bool resolveJjCanonicalStore = false,
  }) {
    final pathKey = normalizePathKey(
      rawPath,
      resolveJjCanonicalStore: resolveJjCanonicalStore,
    );
    if (prefix == null || prefix.isEmpty) {
      return pathKey;
    }
    return '$prefix:$pathKey';
  }

  /// Normalizes [rawPath] using this registry's [resolveJjCanonicalStore] setting.
  String keyForPath(String rawPath, {String? prefix}) => scopedKey(
        rawPath,
        prefix: prefix,
        resolveJjCanonicalStore: resolveJjCanonicalStore,
      );

  /// Returns the existing entry for [key], or creates and stores one via [create].
  ///
  /// When an existing entry is returned, [onAccess] is invoked if provided.
  T getOrCreate(
    String key,
    T Function() create, {
    void Function(T existing)? onAccess,
  }) {
    final existing = _entries[key];
    if (existing != null) {
      onAccess?.call(existing);
      return existing;
    }
    final created = create();
    _entries[key] = created;
    return created;
  }

  /// Returns the existing entry for [key], or `null` if not registered.
  T? getExisting(String key) => _entries[key];

  /// Removes and returns the entry for [key], or `null` if absent.
  T? remove(String key) => _entries.remove(key);

  /// Whether [key] is currently registered.
  bool containsKey(String key) => _entries.containsKey(key);

  /// Number of registered entries.
  int get length => _entries.length;

  /// Whether the registry has no entries.
  bool get isEmpty => _entries.isEmpty;

  /// Unmodifiable snapshot of all registered values.
  List<T> get values => List<T>.unmodifiable(_entries.values);

  /// Clears the registry and invokes [disposer] sequentially for every entry.
  Future<void> disposeAll(FutureOr<void> Function(T value) disposer) async {
    final snapshot = _entries.values.toList(growable: false);
    _entries.clear();
    for (final value in snapshot) {
      await disposer(value);
    }
  }
}
