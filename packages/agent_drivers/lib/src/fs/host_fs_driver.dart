import 'package:agent_kernel/agent_kernel.dart';

import 'cas_file_editor.dart';
import 'fs_search_ops.dart';
import 'fs_syscalls.dart';

/// Callback invoked prior to workspace file mutation to isolate a CoW change ([D-015]).
typedef EnsureActiveTransactionCallback =
    Future<SyscallResult<Object?>> Function();

/// Callback invoked after workspace file mutation to synchronize `jj` snapshots ([D-014]).
typedef SyncWorkingCopySnapshotCallback =
    Future<SyscallResult<Object?>> Function();

/// Non-destructive provider returning the current `@` `commit_id` for VCS Clean Page metadata ([D-208]).
typedef CurrentCommitIdProvider = Future<String?> Function();

/// PCB-aware transaction isolation callback ([D-308]).
typedef EnsureActiveTransactionForPcbCallback =
    Future<SyscallResult<Object?>> Function(ProcessControlBlock pcb);

/// PCB-aware working-copy snapshot callback ([D-308]).
typedef SyncWorkingCopySnapshotForPcbCallback =
    Future<SyscallResult<Object?>> Function(ProcessControlBlock pcb);

/// PCB-aware non-destructive `@` `commit_id` provider ([D-308]).
typedef CurrentCommitIdForPcbProvider =
    Future<String?> Function(ProcessControlBlock pcb);

/// Host filesystem Read-Only & CAS Write driver facade scoped to a [VfsNamespace] ([D-011], [D-012], [D-013], [D-1308]).
///
/// Delegates read/search operations (`readLines`, `glob`, `grep`) to [FsSearchOps],
/// Compare-And-Swap file mutations (`editBlock`, `writeFile`) to [CasFileEditor],
/// and syscall/schema construction to [FsSyscalls].
class HostFsDriver implements FsSyscallHost {
  HostFsDriver({
    required this.namespace,
    EnsureActiveTransactionCallback? ensureActiveTransaction,
    SyncWorkingCopySnapshotCallback? syncWorkingCopySnapshot,
    CurrentCommitIdProvider? currentCommitIdProvider,
    EnsureActiveTransactionForPcbCallback? ensureActiveTransactionForPcb,
    SyncWorkingCopySnapshotForPcbCallback? syncWorkingCopySnapshotForPcb,
    CurrentCommitIdForPcbProvider? currentCommitIdForPcbProvider,
    IoPayloadCapper? ioCapper,
    String? spillStateRootDir,
  })  : _ensureActiveTransaction = ensureActiveTransaction,
        _syncWorkingCopySnapshot = syncWorkingCopySnapshot,
        _currentCommitIdProvider = currentCommitIdProvider,
        _ensureActiveTransactionForPcb = ensureActiveTransactionForPcb,
        _syncWorkingCopySnapshotForPcb = syncWorkingCopySnapshotForPcb,
        _currentCommitIdForPcbProvider = currentCommitIdForPcbProvider {
    _searchOps = FsSearchOps(
      namespace: namespace,
      readCurrentCommitIdSafe: _readCurrentCommitIdSafe,
      ioCapper: ioCapper,
      spillStateRootDir: spillStateRootDir,
    );
    _casEditor = CasFileEditor(
      namespace: namespace,
      ensureTxForCaller: _ensureTxForCaller,
      syncSnapshotForCaller: _syncSnapshotForCaller,
    );
  }

  factory HostFsDriver.forWorkspace(
    String workspaceHostRoot, {
    EnsureActiveTransactionCallback? ensureActiveTransaction,
    SyncWorkingCopySnapshotCallback? syncWorkingCopySnapshot,
    CurrentCommitIdProvider? currentCommitIdProvider,
    EnsureActiveTransactionForPcbCallback? ensureActiveTransactionForPcb,
    SyncWorkingCopySnapshotForPcbCallback? syncWorkingCopySnapshotForPcb,
    CurrentCommitIdForPcbProvider? currentCommitIdForPcbProvider,
    IoPayloadCapper? ioCapper,
    String? spillStateRootDir,
  }) {
    return HostFsDriver(
      namespace: VfsNamespace(workspaceHostRoot: workspaceHostRoot),
      ensureActiveTransaction: ensureActiveTransaction,
      syncWorkingCopySnapshot: syncWorkingCopySnapshot,
      currentCommitIdProvider: currentCommitIdProvider,
      ensureActiveTransactionForPcb: ensureActiveTransactionForPcb,
      syncWorkingCopySnapshotForPcb: syncWorkingCopySnapshotForPcb,
      currentCommitIdForPcbProvider: currentCommitIdForPcbProvider,
      ioCapper: ioCapper,
      spillStateRootDir: spillStateRootDir,
    );
  }

  final VfsNamespace namespace;
  final EnsureActiveTransactionCallback? _ensureActiveTransaction;
  final SyncWorkingCopySnapshotCallback? _syncWorkingCopySnapshot;
  final CurrentCommitIdProvider? _currentCommitIdProvider;
  final EnsureActiveTransactionForPcbCallback? _ensureActiveTransactionForPcb;
  final SyncWorkingCopySnapshotForPcbCallback? _syncWorkingCopySnapshotForPcb;
  final CurrentCommitIdForPcbProvider? _currentCommitIdForPcbProvider;

  late final FsSearchOps _searchOps;
  late final CasFileEditor _casEditor;

  /// Shared [CasFileEditor] instance backing `sys_edit_block` and `sys_write_file`.
  CasFileEditor get casEditor => _casEditor;

  /// Reads a 1-based closed line range from a UTF-8 text file in `/workspace` or read-only `/skills` ([D-012], [D-219]).
  @override
  Future<SyscallResult<Map<String, dynamic>>> readLines({
    required String path,
    int? startLine,
    int? endLine,
    VfsNamespace? namespaceOverride,
    CapabilityTable? cspace,
    String? callerSessionId,
  }) =>
      _searchOps.readLines(
        path: path,
        startLine: startLine,
        endLine: endLine,
        namespaceOverride: namespaceOverride,
        cspace: cspace,
        callerSessionId: callerSessionId,
      );

  /// Finds files matching [pattern] under [subpath] (default `/workspace`) ([D-011], [D-012]).
  @override
  Future<SyscallResult<Map<String, dynamic>>> glob({
    required String pattern,
    String? subpath,
    VfsNamespace? namespaceOverride,
    ProcessControlBlock? callerPcb,
  }) =>
      _searchOps.glob(
        pattern: pattern,
        subpath: subpath,
        namespaceOverride: namespaceOverride,
        callerPcb: callerPcb,
      );

  /// Searches UTF-8 text files under [subpath] for [pattern] ([D-011], [D-012]).
  @override
  Future<SyscallResult<Map<String, dynamic>>> grep({
    required String pattern,
    String? subpath,
    bool isRegex = false,
    bool caseSensitive = true,
    String? includeGlob,
    VfsNamespace? namespaceOverride,
    ProcessControlBlock? callerPcb,
    String? callerSessionId,
  }) =>
      _searchOps.grep(
        pattern: pattern,
        subpath: subpath,
        isRegex: isRegex,
        caseSensitive: caseSensitive,
        includeGlob: includeGlob,
        namespaceOverride: namespaceOverride,
        callerPcb: callerPcb,
        callerSessionId: callerSessionId,
      );

  /// Atomically replaces a unique [oldBlock] in an existing file after CAS SHA-256 verification ([D-013]).
  @override
  Future<SyscallResult<Map<String, dynamic>>> editBlock({
    required String path,
    required String expectedSha256,
    required String oldBlock,
    required String newBlock,
    VfsNamespace? namespaceOverride,
    ProcessControlBlock? callerPcb,
  }) =>
      _casEditor.editBlock(
        path: path,
        expectedSha256: expectedSha256,
        oldBlock: oldBlock,
        newBlock: newBlock,
        namespaceOverride: namespaceOverride,
        callerPcb: callerPcb,
      );

  /// Creates a new file or performs a CAS-verified whole-file overwrite ([D-013], OM-03).
  @override
  Future<SyscallResult<Map<String, dynamic>>> writeFile({
    required String path,
    required String content,
    String? expectedSha256,
    bool createOnly = false,
    VfsNamespace? namespaceOverride,
    ProcessControlBlock? callerPcb,
  }) =>
      _casEditor.writeFile(
        path: path,
        content: content,
        expectedSha256: expectedSha256,
        createOnly: createOnly,
        namespaceOverride: namespaceOverride,
        callerPcb: callerPcb,
      );

  @override
  SyscallError? checkReadPathPrecondition(
    String rawPath, {
    VfsNamespace? effectiveNamespace,
    CapabilityTable? cspace,
  }) =>
      _searchOps.checkReadPathPrecondition(
        rawPath,
        effectiveNamespace: effectiveNamespace,
        cspace: cspace,
      );

  @override
  SyscallError? checkWritePathPrecondition(
    String rawPath, {
    VfsNamespace? effectiveNamespace,
  }) =>
      _casEditor.checkWritePathPrecondition(
        rawPath,
        effectiveNamespace: effectiveNamespace,
      );

  /// Registers `sys_read_lines`, `sys_glob`, and `sys_grep` on [gate].
  void registerReadSyscalls(SyscallGate gate) {
    for (final def in buildReadSyscallDefinitions()) {
      gate.registerSyscall(def);
    }
  }

  /// Registers `sys_edit_block` and `sys_write_file` on [gate].
  void registerWriteSyscalls(SyscallGate gate) {
    for (final def in buildWriteSyscallDefinitions()) {
      gate.registerSyscall(def);
    }
  }

  /// Registers both Read-Only and CAS Write VFS syscalls on [gate].
  void registerAllSyscalls(SyscallGate gate) {
    registerReadSyscalls(gate);
    registerWriteSyscalls(gate);
  }

  /// Builds all Read-Only and CAS Write VFS [SyscallDefinition] entries ([D-012], [D-013]).
  List<SyscallDefinition> buildAllSyscallDefinitions() =>
      FsSyscalls.buildAllSyscallDefinitions(this);

  /// Builds [SyscallDefinition] entries for CAS Write VFS syscalls ([D-002], [D-003], [D-013]).
  List<SyscallDefinition> buildWriteSyscallDefinitions() =>
      FsSyscalls.buildWriteSyscallDefinitions(this);

  /// Builds [SyscallDefinition] entries for Read-Only VFS syscalls ([D-002], [D-006], [D-012]).
  List<SyscallDefinition> buildReadSyscallDefinitions() =>
      FsSyscalls.buildReadSyscallDefinitions(this);

  /// Returns canonical tool schemas for all Read-Only and CAS Write VFS syscalls ([D-012], [D-013]).
  static List<SyscallToolSchema> allToolSchemas() => FsSyscalls.allToolSchemas();

  /// Returns canonical tool schemas for `sys_edit_block` and `sys_write_file` ([D-007], [D-013]).
  static List<SyscallToolSchema> writeToolSchemas() =>
      FsSyscalls.writeToolSchemas();

  /// Returns canonical tool schemas for `sys_read_lines`, `sys_glob`, and `sys_grep` ([D-007], [D-012]).
  static List<SyscallToolSchema> readToolSchemas() =>
      FsSyscalls.readToolSchemas();

  Future<String?> _readCurrentCommitIdSafe({
    ProcessControlBlock? callerPcb,
  }) async {
    try {
      final String? id;
      if (callerPcb != null && _currentCommitIdForPcbProvider != null) {
        id = await _currentCommitIdForPcbProvider(callerPcb);
      } else if (_currentCommitIdProvider != null) {
        id = await _currentCommitIdProvider();
      } else {
        return null;
      }
      if (id == null) {
        return null;
      }
      final trimmed = id.trim();
      return trimmed.isEmpty ? null : trimmed;
    } catch (_) {
      return null;
    }
  }

  Future<SyscallResult<Object?>?> _ensureTxForCaller(
    ProcessControlBlock? callerPcb,
  ) async {
    if (callerPcb != null && _ensureActiveTransactionForPcb != null) {
      return _ensureActiveTransactionForPcb(callerPcb);
    }
    if (_ensureActiveTransaction != null) {
      return _ensureActiveTransaction();
    }
    return null;
  }

  Future<SyscallResult<Object?>?> _syncSnapshotForCaller(
    ProcessControlBlock? callerPcb,
  ) async {
    if (callerPcb != null && _syncWorkingCopySnapshotForPcb != null) {
      return _syncWorkingCopySnapshotForPcb(callerPcb);
    }
    if (_syncWorkingCopySnapshot != null) {
      return _syncWorkingCopySnapshot();
    }
    return null;
  }
}
