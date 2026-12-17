import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import 'exec_policy_config.dart';

/// Enforces VFS multi-layer Path ACL (`deniedSubpaths` / `readOnlySubpaths` /
/// `readOnlyExceptionSubpaths`) and resolves safe `/workspace/...` host paths
/// for `sys_exec` arguments ([D-804], [D-904], [D-1911]).
abstract final class ExecPathAclValidator {
  static final RegExp _drivePrefixPattern = RegExp(r'^[a-zA-Z]:');
  static final RegExp _urlSchemePattern = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://');

  static const Set<String> _outputValueFlags = <String>{
    '-o',
    '--output',
    '--out',
    '--out-file',
  };

  static const List<String> _outputEqualsPrefixes = <String>[
    '-o=',
    '--output=',
    '--out=',
    '--out-file=',
  ];

  static const Set<String> _nonFileOutputModes = <String>{
    'none',
    'show',
    'json',
    'write',
  };

  /// Enforces VFS multi-layer Path ACL on `sys_exec` arguments.
  static SyscallError? validateCommandAcl({
    required VfsNamespace namespace,
    required String command,
    required List<String> args,
    required String workingVirtualDir,
  }) {
    if (namespace.deniedSubpaths.isEmpty &&
        namespace.readOnlySubpaths.isEmpty) {
      return null;
    }

    final normalizedBase = ExecAllowRule.normalizeCommandName(command);
    final isInPlaceWrite = isInPlaceMutatingCommand(normalizedBase, args);
    if (isInPlaceWrite) {
      final wdErr = _checkArgPathAcl(
        namespace,
        workingVirtualDir,
        workingVirtualDir: workingVirtualDir,
        forWrite: true,
      );
      if (wdErr != null) {
        return wdErr;
      }
    }

    var expectOutputPath = false;
    for (var i = 0; i < args.length; i++) {
      final trimmed = args[i].trim();
      if (trimmed.isEmpty) {
        continue;
      }

      if (expectOutputPath) {
        expectOutputPath = false;
        if (!_nonFileOutputModes.contains(trimmed.toLowerCase())) {
          final err = _checkArgPathAcl(
            namespace,
            trimmed,
            workingVirtualDir: workingVirtualDir,
            forWrite: true,
          );
          if (err != null) {
            return err;
          }
        }
        continue;
      }

      if (_outputValueFlags.contains(trimmed)) {
        expectOutputPath = true;
        continue;
      }

      String? outputEqualsValue;
      for (final prefix in _outputEqualsPrefixes) {
        if (trimmed.startsWith(prefix)) {
          outputEqualsValue = trimmed.substring(prefix.length).trim();
          break;
        }
      }
      if (outputEqualsValue != null) {
        if (outputEqualsValue.isNotEmpty &&
            !_nonFileOutputModes.contains(outputEqualsValue.toLowerCase())) {
          final err = _checkArgPathAcl(
            namespace,
            outputEqualsValue,
            workingVirtualDir: workingVirtualDir,
            forWrite: true,
          );
          if (err != null) {
            return err;
          }
        }
        continue;
      }

      if (trimmed.startsWith('-') && trimmed.contains('=')) {
        final eqIdx = trimmed.indexOf('=');
        final valuePart = trimmed.substring(eqIdx + 1).trim();
        if (valuePart.isNotEmpty) {
          final err = _checkArgPathAcl(
            namespace,
            valuePart,
            workingVirtualDir: workingVirtualDir,
            forWrite: false,
          );
          if (err != null) {
            return err;
          }
        }
        continue;
      }

      if (trimmed.startsWith('-')) {
        continue;
      }

      final err = _checkArgPathAcl(
        namespace,
        trimmed,
        workingVirtualDir: workingVirtualDir,
        forWrite: isInPlaceWrite,
      );
      if (err != null) {
        return err;
      }
    }

    return null;
  }

  /// Returns `true` if [normalizedBase] + [args] mutates target files in place.
  static bool isInPlaceMutatingCommand(
    String normalizedBase,
    List<String> args,
  ) {
    if (normalizedBase != 'dart' || args.isEmpty) {
      return false;
    }
    final sub = args.first.trim();
    if (sub == 'format') {
      for (var i = 1; i < args.length; i++) {
        final tok = args[i].trim();
        if (tok == '--output=none' ||
            tok == '--output=show' ||
            tok == '--output=json' ||
            tok == '-o=none' ||
            tok == '-o=show' ||
            tok == '-o=json') {
          return false;
        }
        if ((tok == '--output' || tok == '-o') && i + 1 < args.length) {
          final next = args[i + 1].trim().toLowerCase();
          if (next == 'none' || next == 'show' || next == 'json') {
            return false;
          }
        }
      }
      return true;
    }
    if (sub == 'fix') {
      return args.any((a) => a.trim() == '--apply');
    }
    return false;
  }

  /// Verifies path/value token safety within `/workspace` (no `..`, no external
  /// absolute/UNC/drive/URL paths, no protected segments).
  static bool isSafeWorkspaceToken(
    VfsNamespace namespace,
    String rawToken, {
    required String workingVirtualDir,
  }) {
    final trimmed = rawToken.trim();
    if (trimmed.isEmpty) {
      return false;
    }
    if (trimmed.startsWith(r'\\') ||
        trimmed.startsWith('//') ||
        _drivePrefixPattern.hasMatch(trimmed) ||
        trimmed.contains(':') ||
        _urlSchemePattern.hasMatch(trimmed)) {
      return false;
    }

    final forward = trimmed.replaceAll('\\', '/');
    for (final seg in forward.split('/')) {
      if (seg == '..' || VfsNamespace.isProtectedSegment(seg)) {
        return false;
      }
    }

    final String virtualCandidate;
    if (forward.startsWith('/')) {
      if (forward != VfsNamespace.virtualRoot &&
          !forward.startsWith('${VfsNamespace.virtualRoot}/')) {
        return false;
      }
      virtualCandidate = forward;
    } else {
      virtualCandidate = workingVirtualDir == VfsNamespace.virtualRoot
          ? '${VfsNamespace.virtualRoot}/$forward'
          : '$workingVirtualDir/$forward';
    }

    final resolved = namespace.resolveVirtualPath(
      virtualCandidate,
      allowRoot: true,
      checkProtected: true,
      checkSymlinks: true,
    );
    return resolved.ok;
  }

  /// Resolves a safe `/workspace/...` argument (or `--flag=/workspace/...`) to a
  /// relative path from [hostWorkingDir].
  static String resolveHostCommandArg(
    VfsNamespace namespace,
    String hostWorkingDir,
    String rawArg,
  ) {
    final trimmed = rawArg.trim();
    if (trimmed.startsWith('-') && trimmed.contains('=')) {
      final eqIdx = trimmed.indexOf('=');
      final prefix = trimmed.substring(0, eqIdx);
      final value = trimmed.substring(eqIdx + 1).trim();
      final resolvedValue = _resolveStandaloneVirtualArg(
        namespace,
        hostWorkingDir,
        value,
      );
      if (resolvedValue != null) {
        return '$prefix=$resolvedValue';
      }
      return rawArg;
    }
    return _resolveStandaloneVirtualArg(
          namespace,
          hostWorkingDir,
          trimmed,
        ) ??
        rawArg;
  }

  static SyscallError? _checkArgPathAcl(
    VfsNamespace ns,
    String rawToken, {
    required String workingVirtualDir,
    required bool forWrite,
  }) {
    final trimmed = rawToken.trim();
    if (trimmed.isEmpty ||
        trimmed.startsWith(r'\\') ||
        trimmed.startsWith('//') ||
        _drivePrefixPattern.hasMatch(trimmed) ||
        _urlSchemePattern.hasMatch(trimmed)) {
      return null;
    }

    final forward = trimmed.replaceAll('\\', '/');
    final String virtualCandidate;
    if (forward.startsWith('/')) {
      if (forward != VfsNamespace.virtualRoot &&
          !forward.startsWith('${VfsNamespace.virtualRoot}/')) {
        return null;
      }
      virtualCandidate = forward;
    } else {
      virtualCandidate = workingVirtualDir == VfsNamespace.virtualRoot
          ? '${VfsNamespace.virtualRoot}/$forward'
          : '$workingVirtualDir/$forward';
    }

    final resolved = ns.resolveVirtualPath(
      virtualCandidate,
      allowRoot: true,
      checkProtected: false,
      checkSymlinks: true,
      forWrite: forWrite,
    );
    if (!resolved.ok) {
      final reason = resolved.error!.reason;
      if (reason == 'PROTECTED_PERSONA_PATH' ||
          (forWrite && reason == 'READ_ONLY_SUBPATH')) {
        return resolved.error;
      }
    }
    return null;
  }

  static String? _resolveStandaloneVirtualArg(
    VfsNamespace namespace,
    String hostWorkingDir,
    String arg,
  ) {
    final forward = arg.trim().replaceAll('\\', '/');
    if (forward == VfsNamespace.virtualRoot ||
        forward.startsWith('${VfsNamespace.virtualRoot}/')) {
      final resolved = namespace.resolveVirtualPath(
        forward,
        allowRoot: true,
        checkProtected: true,
        checkSymlinks: true,
      );
      if (resolved.ok) {
        final rel = p.relative(resolved.value!.hostPath, from: hostWorkingDir);
        return rel == '.' ? '.' : rel.replaceAll('\\', '/');
      }
    }
    return null;
  }
}
