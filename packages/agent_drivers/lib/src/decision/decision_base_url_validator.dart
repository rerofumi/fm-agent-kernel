import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';

import '../common/ip_address_guard.dart';
import '../net/ssrf_guard.dart';

/// SSRF and scheme validator for Decision endpoint base URLs ([D-3005]).
///
/// Enforces:
/// - `http` / `https` schemes only (`EACCES: DISALLOWED_URL_SCHEME`)
/// - No embedded `userInfo` (`EACCES: DISALLOWED_URL_USERINFO`)
/// - Non-empty host without IPv6 zone IDs (`%`)
/// - Unconditional rejection of cloud metadata, link-local, unspecified (`0/8`, `::`),
///   multicast/reserved, Teredo, and embedded IPv4 equivalents via
///   [IpAddressGuard.isAlwaysBlockedMetadataOrReservedAddress]
/// - Rejection of mixed loopback + non-loopback DNS resolutions (DNS rebinding guard)
/// - Allowance of pure loopback, RFC 1918 / CGNAT / ULA private LAN, and global public IPs
///
/// IMPORTANT: For custom `baseUrl` values from `.agent_os/models.json`, callers MUST
/// invoke [validate] BEFORE any `0.0.0.0` / `[::]` -> `127.0.0.1` loopback rewrite.
final class DecisionBaseUrlValidator {
  const DecisionBaseUrlValidator({DnsLookupCallback? dnsLookup})
      : _dnsLookup = dnsLookup;

  final DnsLookupCallback? _dnsLookup;

  static const Set<String> _allowedSchemes = <String>{'http', 'https'};

  /// Synchronous offline URL syntax and literal-IP pre-check (0 DNS, 0 HTTP) ([D-3005], [D-3006]).
  static SyscallResult<Uri> validateStaticSyntaxAndLiteralIp(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) {
      return const SyscallResult<Uri>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_URL',
          message: 'Decision baseUrl must be a non-empty http:// or https:// URL.',
          recoverable: false,
        ),
      );
    }

    final uri = Uri.tryParse(trimmed);
    if (uri == null) {
      return SyscallResult<Uri>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_URL',
          message: 'Malformed Decision baseUrl: "$trimmed".',
          recoverable: false,
        ),
      );
    }

    if (!uri.hasScheme) {
      return SyscallResult<Uri>.failure(
        SyscallError(
          code: SyscallErrorCode.eacces,
          reason: 'DISALLOWED_URL_SCHEME',
          message:
              'Decision baseUrl "$trimmed" must specify an explicit http:// or https:// scheme.',
          recoverable: false,
        ),
      );
    }

    final scheme = uri.scheme.toLowerCase();
    if (!_allowedSchemes.contains(scheme)) {
      return SyscallResult<Uri>.failure(
        SyscallError(
          code: SyscallErrorCode.eacces,
          reason: 'DISALLOWED_URL_SCHEME',
          message:
              'Decision URL scheme "$scheme" is not permitted; only http and https are allowed.',
          recoverable: false,
          details: <String, dynamic>{'scheme': scheme},
        ),
      );
    }

    if (uri.userInfo.isNotEmpty) {
      return const SyscallResult<Uri>.failure(
        SyscallError(
          code: SyscallErrorCode.eacces,
          reason: 'DISALLOWED_URL_USERINFO',
          message:
              'Decision baseUrl containing embedded userInfo credentials is blocked.',
          recoverable: false,
        ),
      );
    }

    if (!uri.hasAuthority || uri.host.isEmpty) {
      return SyscallResult<Uri>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_URL',
          message: 'Decision baseUrl must include a non-empty host: "$trimmed".',
          recoverable: false,
        ),
      );
    }

    final host = uri.host;
    if (host.contains('%')) {
      return SyscallResult<Uri>.failure(
        SyscallError(
          code: SyscallErrorCode.eacces,
          reason: 'SSRF_BLOCKED_HOST',
          message:
              'Zone-scoped IP literal "$host" is blocked by Decision SSRF policy.',
          recoverable: false,
          details: <String, dynamic>{'host': host},
        ),
      );
    }

    final literal = InternetAddress.tryParse(host);
    if (literal != null &&
        IpAddressGuard.isAlwaysBlockedMetadataOrReservedAddress(literal)) {
      return SyscallResult<Uri>.failure(
        SyscallError(
          code: SyscallErrorCode.eacces,
          reason: 'SSRF_BLOCKED_ADDRESS',
          message:
              'Address "${literal.address}" is unconditionally blocked by Decision SSRF policy.',
          recoverable: false,
          details: <String, dynamic>{
            'host': host,
            'blockedAddress': literal.address,
          },
        ),
      );
    }

    return SyscallResult<Uri>.success(uri);
  }

  /// Validates [rawUrl] including DNS resolution and all-IP SSRF checks ([D-3005]).
  Future<SyscallResult<Uri>> validate(
    String rawUrl, {
    DnsLookupCallback? dnsLookup,
  }) async {
    final staticCheck = validateStaticSyntaxAndLiteralIp(rawUrl);
    if (!staticCheck.ok || staticCheck.value == null) {
      return staticCheck;
    }
    final uri = staticCheck.value!;
    final host = uri.host;

    final List<InternetAddress> resolved;
    final literal = InternetAddress.tryParse(host);
    if (literal != null) {
      resolved = <InternetAddress>[literal];
    } else {
      final effectiveLookup =
          dnsLookup ?? _dnsLookup ?? InternetAddress.lookup;
      try {
        resolved = await effectiveLookup(host);
      } on SocketException catch (e) {
        return SyscallResult<Uri>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'DNS_LOOKUP_FAILED',
            message: 'DNS lookup failed for Decision host "$host": ${e.message}',
            recoverable: true,
            details: <String, dynamic>{'host': host},
          ),
        );
      } catch (e) {
        return SyscallResult<Uri>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'DNS_LOOKUP_FAILED',
            message: 'DNS lookup failed for Decision host "$host": $e',
            recoverable: true,
            details: <String, dynamic>{'host': host},
          ),
        );
      }
    }

    if (resolved.isEmpty) {
      return SyscallResult<Uri>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'DNS_LOOKUP_FAILED',
          message: 'DNS lookup returned no addresses for Decision host "$host".',
          recoverable: true,
          details: <String, dynamic>{'host': host},
        ),
      );
    }

    for (final addr in resolved) {
      if (IpAddressGuard.isAlwaysBlockedMetadataOrReservedAddress(addr)) {
        return SyscallResult<Uri>.failure(
          SyscallError(
            code: SyscallErrorCode.eacces,
            reason: 'SSRF_BLOCKED_ADDRESS',
            message:
                'Resolved address "${addr.address}" for "$host" is unconditionally blocked by Decision SSRF policy.',
            recoverable: false,
            details: <String, dynamic>{
              'host': host,
              'blockedAddress': addr.address,
            },
          ),
        );
      }
    }

    final anyLoopback = resolved.any(IpAddressGuard.isLoopbackAddress);
    final allLoopback = resolved.every(IpAddressGuard.isLoopbackAddress);
    if (anyLoopback && !allLoopback) {
      return SyscallResult<Uri>.failure(
        SyscallError(
          code: SyscallErrorCode.eacces,
          reason: 'SSRF_BLOCKED_ADDRESS',
          message:
              'Mixed loopback and non-loopback DNS resolution for "$host" is blocked by Decision SSRF policy.',
          recoverable: false,
          details: <String, dynamic>{'host': host},
        ),
      );
    }

    return SyscallResult<Uri>.success(uri);
  }
}
