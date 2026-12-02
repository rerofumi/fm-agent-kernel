import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';

import '../common/ip_address_guard.dart';

/// Callback resolving a hostname to its IP addresses (defaults to [InternetAddress.lookup]).
typedef DnsLookupCallback = Future<List<InternetAddress>> Function(String host);

/// Validated public network target with a DNS-pinned [pinnedAddress] ([D-217]).
class SsrfResolvedTarget {
  SsrfResolvedTarget({
    required this.uri,
    required this.pinnedAddress,
    required List<InternetAddress> allResolvedAddresses,
  }) : allResolvedAddresses =
            List<InternetAddress>.unmodifiable(allResolvedAddresses);

  final Uri uri;
  final InternetAddress pinnedAddress;
  final List<InternetAddress> allResolvedAddresses;
}

/// Comprehensive SSRF and DNS Rebinding guard validating URL syntax, schemes,
/// hostnames, and every resolved IPv4/IPv6 address byte-by-byte ([D-205], [D-217]).
class SsrfGuard {
  SsrfGuard({DnsLookupCallback? dnsLookup})
      : _dnsLookup = dnsLookup ?? InternetAddress.lookup;

  final DnsLookupCallback _dnsLookup;

  static const Set<String> _allowedSchemes = <String>{'http', 'https'};

  /// Parses [rawUrl] and validates scheme, authority, userInfo, and disallowed hostnames.
  SyscallResult<Uri> parseAndValidateUrl(
    String rawUrl, {
    bool isRedirect = false,
  }) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) {
      return const SyscallResult<Uri>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_URL',
          message: 'URL must be a non-empty absolute http:// or https:// URL.',
          recoverable: true,
        ),
      );
    }

    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme) {
      return SyscallResult<Uri>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_URL',
          message: 'Malformed or relative URL: "$trimmed".',
          recoverable: true,
        ),
      );
    }

    final scheme = uri.scheme.toLowerCase();
    if (!_allowedSchemes.contains(scheme)) {
      return SyscallResult<Uri>.failure(
        SyscallError(
          code: SyscallErrorCode.eacces,
          reason:
              isRedirect ? 'SSRF_BLOCKED_REDIRECT' : 'DISALLOWED_URL_SCHEME',
          message:
              'URL scheme "$scheme" is not permitted; only http and https are allowed.',
          recoverable: false,
          details: <String, dynamic>{
            'scheme': scheme,
            'isRedirect': isRedirect,
            if (isRedirect) 'underlyingReason': 'DISALLOWED_URL_SCHEME',
          },
        ),
      );
    }

    if (!uri.hasAuthority || uri.host.isEmpty) {
      return SyscallResult<Uri>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_URL',
          message: 'URL must include a non-empty host: "$trimmed".',
          recoverable: true,
        ),
      );
    }

    if (uri.userInfo.isNotEmpty) {
      return SyscallResult<Uri>.failure(
        SyscallError(
          code: SyscallErrorCode.eacces,
          reason:
              isRedirect ? 'SSRF_BLOCKED_REDIRECT' : 'DISALLOWED_URL_USERINFO',
          message: 'URLs containing embedded userInfo credentials are blocked.',
          recoverable: false,
          details: <String, dynamic>{
            'isRedirect': isRedirect,
            if (isRedirect) 'underlyingReason': 'DISALLOWED_URL_USERINFO',
          },
        ),
      );
    }

    final normalizedHost = IpAddressGuard.normalizeHost(uri.host);
    if (IpAddressGuard.isDisallowedHostname(normalizedHost)) {
      return SyscallResult<Uri>.failure(
        SyscallError(
          code: SyscallErrorCode.eacces,
          reason: isRedirect ? 'SSRF_BLOCKED_REDIRECT' : 'SSRF_BLOCKED_HOST',
          message:
              'Host "${uri.host}" is blocked by SSRF policy (localhost / internal domain).',
          recoverable: false,
          details: <String, dynamic>{
            'host': uri.host,
            'isRedirect': isRedirect,
            if (isRedirect) 'underlyingReason': 'SSRF_BLOCKED_HOST',
          },
        ),
      );
    }

    return SyscallResult<Uri>.success(uri);
  }

  /// Validates [rawUrl], resolves DNS, verifies EVERY resolved IP is publicly routable,
  /// and returns a pinned public IP target for `HttpClient.connectionFactory` ([D-217]).
  Future<SyscallResult<SsrfResolvedTarget>> resolveAndValidate(
    String rawUrl, {
    bool isRedirect = false,
  }) async {
    final parsed = parseAndValidateUrl(rawUrl, isRedirect: isRedirect);
    if (!parsed.ok) {
      return SyscallResult<SsrfResolvedTarget>.failure(parsed.error!);
    }
    final uri = parsed.value!;
    final host = uri.host;

    // Reject IPv6 zone-scoped literals (e.g. `fe80::1%eth0`).
    if (host.contains('%')) {
      return SyscallResult<SsrfResolvedTarget>.failure(
        SyscallError(
          code: SyscallErrorCode.eacces,
          reason: isRedirect ? 'SSRF_BLOCKED_REDIRECT' : 'SSRF_BLOCKED_HOST',
          message: 'Zone-scoped IP literal "$host" is blocked by SSRF policy.',
          recoverable: false,
          details: <String, dynamic>{
            'host': host,
            'isRedirect': isRedirect,
          },
        ),
      );
    }

    final List<InternetAddress> resolved;
    final literal = InternetAddress.tryParse(host);
    if (literal != null) {
      resolved = <InternetAddress>[literal];
    } else {
      try {
        resolved = await _dnsLookup(host);
      } on SocketException catch (e) {
        return SyscallResult<SsrfResolvedTarget>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'DNS_LOOKUP_FAILED',
            message: 'DNS lookup failed for "$host": ${e.message}',
            recoverable: true,
            details: <String, dynamic>{'host': host},
          ),
        );
      } catch (e) {
        return SyscallResult<SsrfResolvedTarget>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'DNS_LOOKUP_FAILED',
            message: 'DNS lookup failed for "$host": $e',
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
          message: 'DNS lookup returned no addresses for "$host".',
          recoverable: true,
          details: <String, dynamic>{'host': host},
        ),
      );
    }

    // Require EVERY resolved IP address to be publicly routable ([D-217]).
    for (final addr in resolved) {
      if (!isPublicGlobalAddress(addr)) {
        return SyscallResult<SsrfResolvedTarget>.failure(
          SyscallError(
            code: SyscallErrorCode.eacces,
            reason:
                isRedirect ? 'SSRF_BLOCKED_REDIRECT' : 'SSRF_BLOCKED_ADDRESS',
            message:
                'Resolved address "${addr.address}" for "$host" is non-public and blocked by SSRF policy.',
            recoverable: false,
            details: <String, dynamic>{
              'host': host,
              'blockedAddress': addr.address,
              'isRedirect': isRedirect,
              if (isRedirect) 'underlyingReason': 'SSRF_BLOCKED_ADDRESS',
            },
          ),
        );
      }
    }

    // Prefer IPv4 when available for broad host compatibility, otherwise use first IPv6.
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

  /// Returns `true` iff [address] is a globally routable public IPv4 or IPv6 address ([D-217]).
  ///
  /// Blocks all private, loopback, link-local, CGNAT, metadata, multicast,
  /// documentation, benchmarking, reserved, and embedded-IPv4 non-public ranges.
  static bool isPublicGlobalAddress(InternetAddress address) =>
      IpAddressGuard.isPublicGlobalAddress(address);
}
