import 'package:agent_kernel/agent_kernel.dart';

import '../common/ip_address_guard.dart';
import 'exec_command_normalizer.dart';

/// Alias for [SysExecApprovalScope] ([D-1911]).
typedef ApprovalScopeSpec = SysExecApprovalScope;

/// Inspects direct network commands (`curl`, `wget`) to verify strict read-only
/// GET/HEAD semantics and single public origin constraints ([D-001], [D-1911]).
abstract final class ReadOnlyNetCommandInspector {
  static final RegExp _otherSchemePattern =
      RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://');

  /// Returns the normalized `(exeBase, origin)` if [normalized] is a strictly
  /// read-only `curl` or `wget` request to a single allowed public origin;
  /// otherwise returns `null`.
  static ({String exeBase, String origin})? inspectReadOnlySingleOrigin(
    NormalizedExecCommand normalized,
  ) {
    if (normalized.hadShellMeta ||
        SysExecCommandNormalizer.containsShellMetacharacters(
          normalized.command,
        ) ||
        normalized.args.any(
          SysExecCommandNormalizer.containsShellMetacharacters,
        )) {
      return null;
    }

    final trimmedExe = normalized.command.trim();
    if (trimmedExe.isEmpty ||
        trimmedExe.contains('/') ||
        trimmedExe.contains(r'\')) {
      return null;
    }

    final lowerExe = trimmedExe.toLowerCase();
    final exeBase = lowerExe.endsWith('.exe')
        ? lowerExe.substring(0, lowerExe.length - 4)
        : lowerExe;
    if (exeBase != 'curl' && exeBase != 'wget') {
      return null;
    }

    if (exeBase == 'curl' && hasDisallowedCurlOptions(normalized.args)) {
      return null;
    }
    if (exeBase == 'wget' && hasDisallowedWgetOptions(normalized.args)) {
      return null;
    }

    final urls = <Uri>[];
    for (final arg in normalized.args) {
      final lowerArg = arg.toLowerCase();
      if (lowerArg.startsWith('http://') || lowerArg.startsWith('https://')) {
        final uri = Uri.tryParse(arg);
        if (uri == null ||
            (uri.scheme != 'http' && uri.scheme != 'https') ||
            !uri.hasAuthority ||
            uri.host.isEmpty ||
            uri.userInfo.isNotEmpty) {
          return null;
        }
        urls.add(uri);
      } else if (_otherSchemePattern.hasMatch(arg)) {
        return null;
      }
    }

    if (urls.length != 1) {
      return null;
    }

    final targetUri = urls.single;
    if (IpAddressGuard.isDisallowedOriginHost(targetUri.host)) {
      return null;
    }

    return (exeBase: exeBase, origin: targetUri.origin);
  }

  static bool hasDisallowedCurlOptions(List<String> args) {
    var i = 0;
    while (i < args.length) {
      final arg = args[i];
      if (arg == '-:' ||
          arg == ':' ||
          arg == '--next' ||
          arg.startsWith('--next=') ||
          arg == '--url' ||
          arg.startsWith('--url=')) {
        return true;
      }
      if (arg.startsWith('-d') ||
          arg == '--data' ||
          arg.startsWith('--data-') ||
          arg.startsWith('--data=') ||
          arg == '--json' ||
          arg.startsWith('--json=') ||
          arg.startsWith('-F') ||
          arg == '--form' ||
          arg.startsWith('--form-') ||
          arg.startsWith('--form=') ||
          arg.startsWith('-T') ||
          arg == '--upload-file' ||
          arg.startsWith('--upload-file=') ||
          arg.startsWith('-K') ||
          arg == '--config' ||
          arg.startsWith('--config=')) {
        return true;
      }
      if (arg == '-X' || arg == '--request') {
        if (i + 1 >= args.length) {
          return true;
        }
        final method = args[i + 1].toUpperCase();
        if (method != 'GET' && method != 'HEAD') {
          return true;
        }
        i += 2;
        continue;
      }
      if (arg.startsWith('--request=')) {
        final method = arg.substring('--request='.length).toUpperCase();
        if (method != 'GET' && method != 'HEAD') {
          return true;
        }
        i++;
        continue;
      }
      if (arg.startsWith('-X') && arg.length > 2) {
        final method = arg.substring(2).toUpperCase();
        if (method != 'GET' && method != 'HEAD') {
          return true;
        }
        i++;
        continue;
      }
      if (arg.startsWith('-') && !arg.startsWith('--') && arg.length > 1) {
        final flags = arg.substring(1);
        for (var j = 0; j < flags.length; j++) {
          final ch = flags[j];
          if (ch == 'd' || ch == 'F' || ch == 'T' || ch == 'K' || ch == 'X') {
            return true;
          }
        }
      }
      i++;
    }
    return false;
  }

  static bool hasDisallowedWgetOptions(List<String> args) {
    var i = 0;
    while (i < args.length) {
      final arg = args[i];
      if (arg == '--post-data' ||
          arg.startsWith('--post-data=') ||
          arg == '--post-file' ||
          arg.startsWith('--post-file=') ||
          arg == '--body-data' ||
          arg.startsWith('--body-data=') ||
          arg == '--body-file' ||
          arg.startsWith('--body-file=') ||
          arg.startsWith('-i') ||
          arg == '--input-file' ||
          arg.startsWith('--input-file=')) {
        return true;
      }
      if (arg == '--method') {
        if (i + 1 >= args.length) {
          return true;
        }
        final method = args[i + 1].toUpperCase();
        if (method != 'GET' && method != 'HEAD') {
          return true;
        }
        i += 2;
        continue;
      }
      if (arg.startsWith('--method=')) {
        final method = arg.substring('--method='.length).toUpperCase();
        if (method != 'GET' && method != 'HEAD') {
          return true;
        }
        i++;
        continue;
      }
      if (arg.startsWith('--method')) {
        return true;
      }
      if (arg.startsWith('-') && !arg.startsWith('--') && arg.length > 1) {
        if (arg.substring(1).contains('i')) {
          return true;
        }
      }
      i++;
    }
    return false;
  }
}

/// Computes the Ring 2 `allow_always` approval signature and human-readable scope
/// for a `sys_exec` invocation ([D-001], [D-1911]).
class SysExecApprovalScope {
  const SysExecApprovalScope({
    required this.signature,
    required this.scopeDescription,
    required this.isOriginScoped,
  });

  final String signature;
  final String scopeDescription;
  final bool isOriginScoped;

  /// Builds an origin-scoped signature only when all strict read-only safety
  /// conditions hold; otherwise falls back to exact-command matching.
  static SysExecApprovalScope build({
    required String command,
    List<String>? args,
    String? workingDir,
  }) {
    final effectiveWorkingDir =
        (workingDir == null || workingDir.trim().isEmpty)
            ? VfsNamespace.virtualRoot
            : workingDir.trim();
    final rawArgsList = args ?? const <String>[];

    SysExecApprovalScope fallback() {
      return SysExecApprovalScope(
        signature:
            '$command\u0000${rawArgsList.join('\u0000')}\u0000$effectiveWorkingDir',
        scopeDescription: 'Exact command in $effectiveWorkingDir',
        isOriginScoped: false,
      );
    }

    final NormalizedExecCommand normalized;
    try {
      normalized = SysExecCommandNormalizer.normalize(
        command: command,
        args: args,
      );
    } on FormatException {
      return fallback();
    }

    final netOrigin = ReadOnlyNetCommandInspector.inspectReadOnlySingleOrigin(
      normalized,
    );
    if (netOrigin == null) {
      return fallback();
    }

    return SysExecApprovalScope(
      signature:
          'exec:net_read:${netOrigin.exeBase}\u0000${netOrigin.origin}\u0000$effectiveWorkingDir',
      scopeDescription:
          'Read-only ${netOrigin.exeBase} requests to ${netOrigin.origin} (in $effectiveWorkingDir)',
      isOriginScoped: true,
    );
  }
}
