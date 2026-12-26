import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';

import '../common/ip_address_guard.dart';
import '../net/ssrf_guard.dart';

/// 4-layer SSRF and DNS-pinning policy tailored for user/admin-configured
/// Streamable HTTP MCP server URLs ([D-2803]).
///
/// - Layer 1 (Always blocked): non-`http`/`https` schemes, embedded userInfo,
///   IPv6 zone-scoped literals, cloud metadata / link-local (`169.254/16`,
///   `fe80::/10`, `fec0::/10`), unspecified (`0/8`, `::`), multicast/reserved,
///   and IPv6 addresses embedding any of the above.
/// - Layer 2 (No redirects): enforced by [StreamableHttpMcpTransport] (`followRedirects = false`).
/// - Layer 3 (DNS pinning + tiered local access): public global IPs are allowed;
///   loopback is allowed only when ALL resolved IPs are loopback; private LAN
///   ranges require explicit `allowPrivateNetwork: true` per server spec.
/// - Layer 4 (Secret redaction + bounded body): enforced by [StreamableHttpMcpTransport].
class McpHttpSsrfPolicy {
  const McpHttpSsrfPolicy({DnsLookupCallback? dnsLookup})
    : _dnsLookup = dnsLookup;

  final DnsLookupCallback? _dnsLookup;

  static const Set<String> _allowedSchemes = <String>{'http', 'https'};

  /// Validates [rawUrl], resolves DNS, checks every resolved IP against the
  /// 4-layer policy, and returns a DNS-pinned [SsrfResolvedTarget].
  Future<SyscallResult<SsrfResolvedTarget>> resolveAndValidate(
    String rawUrl, {
    bool allowPrivateNetwork = false,
    DnsLookupCallback? dnsLookup,
  }) async {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) {
      return const SyscallResult<SsrfResolvedTarget>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_URL',
          message:
              'MCP server URL must be a non-empty absolute http:// or https:// URL.',
          recoverable: false,
        ),
      );
    }

    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme) {
      return SyscallResult<SsrfResolvedTarget>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_URL',
          message: 'Malformed or relative MCP server URL: "$trimmed".',
          recoverable: false,
        ),
      );
    }

    final scheme = uri.scheme.toLowerCase();
    if (!_allowedSchemes.contains(scheme)) {
      return SyscallResult<SsrfResolvedTarget>.failure(
        SyscallError(
          code: SyscallErrorCode.eacces,
          reason: 'DISALLOWED_URL_SCHEME',
          message:
              'MCP URL scheme "$scheme" is not permitted; only http and https are allowed.',
          recoverable: false,
          details: <String, dynamic>{'scheme': scheme},
        ),
      );
    }

    if (!uri.hasAuthority || uri.host.isEmpty) {
      return SyscallResult<SsrfResolvedTarget>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_URL',
          message: 'MCP server URL must include a non-empty host: "$trimmed".',
          recoverable: false,
        ),
      );
    }

    if (uri.userInfo.isNotEmpty) {
      return const SyscallResult<SsrfResolvedTarget>.failure(
        SyscallError(
          code: SyscallErrorCode.eacces,
          reason: 'DISALLOWED_URL_USERINFO',
          message:
              'MCP server URLs containing embedded userInfo credentials are blocked.',
          recoverable: false,
        ),
      );
    }

    final host = uri.host;
    if (host.contains('%')) {
      return SyscallResult<SsrfResolvedTarget>.failure(
        SyscallError(
          code: SyscallErrorCode.eacces,
          reason: 'SSRF_BLOCKED_HOST',
          message:
              'Zone-scoped IP literal "$host" is blocked by MCP SSRF policy.',
          recoverable: false,
          details: <String, dynamic>{'host': host},
        ),
      );
    }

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
        return SyscallResult<SsrfResolvedTarget>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'DNS_LOOKUP_FAILED',
            message: 'DNS lookup failed for MCP host "$host": ${e.message}',
            recoverable: true,
            details: <String, dynamic>{'host': host},
          ),
        );
      } catch (e) {
        return SyscallResult<SsrfResolvedTarget>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'DNS_LOOKUP_FAILED',
            message: 'DNS lookup failed for MCP host "$host": $e',
            recoverable: true,
            details: <String, dynamic>{'host': host},
          ),
        );
      }
    }

    if (resolved.isEmpty) {
      return SyscallResult<SsrfResolvedTarget>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'DNS_LOOKUP_FAILED',
          message: 'DNS lookup returned no addresses for MCP host "$host".',
          recoverable: true,
          details: <String, dynamic>{'host': host},
        ),
      );
    }

    // Layer 1: Unconditionally reject cloud metadata / link-local / unspecified / multicast.
    for (final addr in resolved) {
      if (IpAddressGuard.isAlwaysBlockedMetadataOrReservedAddress(addr)) {
        return SyscallResult<SsrfResolvedTarget>.failure(
          SyscallError(
            code: SyscallErrorCode.eacces,
            reason: 'SSRF_BLOCKED_ADDRESS',
            message:
                'Resolved address "${addr.address}" for "$host" is unconditionally blocked by MCP SSRF policy.',
            recoverable: false,
            details: <String, dynamic>{
              'host': host,
              'blockedAddress': addr.address,
            },
          ),
        );
      }
    }

    // Layer 3: Loopback is permitted only if ALL resolved addresses are loopback.
    final anyLoopback = resolved.any(IpAddressGuard.isLoopbackAddress);
    final allLoopback = resolved.every(IpAddressGuard.isLoopbackAddress);
    if (anyLoopback && !allLoopback) {
      return SyscallResult<SsrfResolvedTarget>.failure(
        SyscallError(
          code: SyscallErrorCode.eacces,
          reason: 'SSRF_BLOCKED_ADDRESS',
          message:
              'Mixed loopback and non-loopback DNS resolution for "$host" is blocked by MCP SSRF policy.',
          recoverable: false,
          details: <String, dynamic>{'host': host},
        ),
      );
    }

    if (!allLoopback) {
      for (final addr in resolved) {
        final isPublic = IpAddressGuard.isPublicGlobalAddress(addr);
        final isAllowedPrivate =
            allowPrivateNetwork && IpAddressGuard.isPrivateNetworkAddress(addr);
        if (!isPublic && !isAllowedPrivate) {
          return SyscallResult<SsrfResolvedTarget>.failure(
            SyscallError(
              code: SyscallErrorCode.eacces,
              reason: 'SSRF_BLOCKED_ADDRESS',
              message:
                  'Resolved address "${addr.address}" for "$host" is blocked by MCP SSRF policy'
                  '${allowPrivateNetwork ? '' : ' (set allowPrivateNetwork: true for RFC 1918 LAN)'}.',
              recoverable: false,
              details: <String, dynamic>{
                'host': host,
                'blockedAddress': addr.address,
                'allowPrivateNetwork': allowPrivateNetwork,
              },
            ),
          );
        }
      }
    }

    final pinned = resolved.firstWhere(
      (a) => a.type == InternetAddressType.IPv4,
      orElse: () => resolved.first,
    );

    return SyscallResult<SsrfResolvedTarget>.success(
      SsrfResolvedTarget(
        uri: uri,
        pinnedAddress: pinned,
        allResolvedAddresses: resolved,
      ),
    );
  }
}
