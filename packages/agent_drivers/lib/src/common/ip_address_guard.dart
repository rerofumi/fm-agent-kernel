import 'dart:io';
import 'dart:typed_data';

/// Shared hostname and IPv4/IPv6 global-routability guard ([D-217], [D-1209]).
final class IpAddressGuard {
  const IpAddressGuard._();

  /// Trims, lowercases, and strips trailing dots from [rawHost].
  static String normalizeHost(String rawHost) {
    var host = rawHost.trim().toLowerCase();
    while (host.endsWith('.')) {
      host = host.substring(0, host.length - 1);
    }
    return host;
  }

  /// Returns `true` if [rawHost] is empty, `localhost`, `*.localhost`, `*.local`, or `*.internal`.
  static bool isDisallowedHostname(String rawHost) {
    final normalizedHost = normalizeHost(rawHost);
    if (normalizedHost.isEmpty) {
      return true;
    }
    if (normalizedHost == 'localhost' ||
        normalizedHost.endsWith('.localhost') ||
        normalizedHost.endsWith('.local') ||
        normalizedHost.endsWith('.internal')) {
      return true;
    }
    return false;
  }

  /// Returns `true` iff [address] is a globally routable public IPv4 or IPv6 address ([D-217]).
  ///
  /// Blocks all private, loopback, link-local, CGNAT, metadata, multicast,
  /// documentation, benchmarking, reserved, and embedded-IPv4 non-public ranges.
  static bool isPublicGlobalAddress(InternetAddress address) {
    if (address.type == InternetAddressType.IPv4) {
      return _isPublicIpv4Bytes(address.rawAddress);
    }
    if (address.type == InternetAddressType.IPv6) {
      return _isPublicIpv6Bytes(address.rawAddress);
    }
    return false;
  }

  /// Returns `true` if [rawHost] is zone-scoped (`%`), a disallowed hostname,
  /// or a literal IP address that is not globally routable.
  static bool isDisallowedOriginHost(String rawHost) {
    if (rawHost.contains('%')) {
      return true;
    }
    final normalized = normalizeHost(rawHost);
    if (isDisallowedHostname(normalized)) {
      return true;
    }
    final ip = InternetAddress.tryParse(normalized);
    if (ip != null && !isPublicGlobalAddress(ip)) {
      return true;
    }
    return false;
  }

  /// Extracts embedded IPv4 bytes from known IPv6 transition prefixes
  /// (`::ffff:0:0/96`, `::ffff:0:0:0/96`, `::/96` excluding `::`/`::1`,
  /// NAT64 `64:ff9b::/96` & `64:ff9b:1::/48`, 6to4 `2002::/16`) ([D-2803]).
  static Uint8List? extractEmbeddedIpv4Bytes(Uint8List b) {
    if (b.length != 16) {
      return null;
    }
    // Unspecified (::) and Loopback (::1) are pure IPv6, not embedded IPv4.
    if (_isAllZero(b, 0, 15) && (b[15] == 0 || b[15] == 1)) {
      return null;
    }
    // IPv4-mapped IPv6 (::ffff:0:0/96)
    if (_isAllZero(b, 0, 10) && b[10] == 0xFF && b[11] == 0xFF) {
      return Uint8List.sublistView(b, 12, 16);
    }
    // IPv4-translated IPv6 (::ffff:0:0:0/96)
    if (_isAllZero(b, 0, 8) &&
        b[8] == 0xFF &&
        b[9] == 0xFF &&
        b[10] == 0 &&
        b[11] == 0) {
      return Uint8List.sublistView(b, 12, 16);
    }
    // IPv4-compatible IPv6 (::/96)
    if (_isAllZero(b, 0, 12)) {
      return Uint8List.sublistView(b, 12, 16);
    }
    // NAT64 well-known prefix (64:ff9b::/96)
    if (b[0] == 0x00 &&
        b[1] == 0x64 &&
        b[2] == 0xFF &&
        b[3] == 0x9B &&
        _isAllZero(b, 4, 12)) {
      return Uint8List.sublistView(b, 12, 16);
    }
    // NAT64 local-use prefix (64:ff9b:1::/48)
    if (b[0] == 0x00 &&
        b[1] == 0x64 &&
        b[2] == 0xFF &&
        b[3] == 0x9B &&
        b[4] == 0x00 &&
        b[5] == 0x01) {
      return Uint8List.sublistView(b, 12, 16);
    }
    // 6to4 (2002::/16)
    if (b[0] == 0x20 && b[1] == 0x02) {
      return Uint8List.sublistView(b, 2, 6);
    }
    return null;
  }

  /// Returns `true` if [address] is a loopback address (`127.0.0.0/8` or `::1`) ([D-2803]).
  static bool isLoopbackAddress(InternetAddress address) {
    final b = address.rawAddress;
    if (address.type == InternetAddressType.IPv4) {
      return b.length == 4 && b[0] == 127;
    }
    if (address.type == InternetAddressType.IPv6) {
      return b.length == 16 && _isAllZero(b, 0, 15) && b[15] == 1;
    }
    return false;
  }

  /// Returns `true` if [address] is in an RFC 1918 / CGNAT / IPv6 ULA private LAN range
  /// (`10/8`, `172.16/12`, `192.168/16`, `100.64/10`, `fc00::/7`) ([D-2803]).
  static bool isPrivateNetworkAddress(InternetAddress address) {
    final b = address.rawAddress;
    if (address.type == InternetAddressType.IPv4) {
      return _isPrivateIpv4Bytes(b);
    }
    if (address.type == InternetAddressType.IPv6 && b.length == 16) {
      final embedded = extractEmbeddedIpv4Bytes(b);
      if (embedded != null) {
        return _isPrivateIpv4Bytes(embedded);
      }
      // Unique Local (fc00::/7)
      return (b[0] & 0xFE) == 0xFC;
    }
    return false;
  }

  /// Returns `true` if [address] is in an unconditionally blocked range
  /// (cloud metadata / link-local `169.254/16`, `fe80::/10`, `fec0::/10`,
  /// unspecified `0/8` / `::`, multicast/reserved `>=224` / `ff00::/8`,
  /// Teredo, or IPv6 with such embedded IPv4) ([D-2803]).
  static bool isAlwaysBlockedMetadataOrReservedAddress(
    InternetAddress address,
  ) {
    final b = address.rawAddress;
    if (address.type == InternetAddressType.IPv4) {
      return _isAlwaysBlockedIpv4Bytes(b);
    }
    if (address.type == InternetAddressType.IPv6 && b.length == 16) {
      // Unspecified (::)
      if (_isAllZero(b, 0, 16)) {
        return true;
      }
      final embedded = extractEmbeddedIpv4Bytes(b);
      if (embedded != null) {
        return _isAlwaysBlockedIpv4Bytes(embedded);
      }
      // Teredo (2001:0000::/32)
      if (b[0] == 0x20 && b[1] == 0x01 && b[2] == 0x00 && b[3] == 0x00) {
        return true;
      }
      // Link-local (fe80::/10)
      if (b[0] == 0xFE && (b[1] & 0xC0) == 0x80) {
        return true;
      }
      // Deprecated Site-local (fec0::/10)
      if (b[0] == 0xFE && (b[1] & 0xC0) == 0xC0) {
        return true;
      }
      // Multicast (ff00::/8)
      if (b[0] == 0xFF) {
        return true;
      }
      return false;
    }
    return true;
  }

  static bool _isPrivateIpv4Bytes(Uint8List b) {
    if (b.length != 4) {
      return false;
    }
    final b0 = b[0];
    final b1 = b[1];
    // 10.0.0.0/8
    if (b0 == 10) return true;
    // 172.16.0.0/12
    if (b0 == 172 && (b1 & 0xF0) == 16) return true;
    // 192.168.0.0/16
    if (b0 == 192 && b1 == 168) return true;
    // 100.64.0.0/10 (CGNAT)
    if (b0 == 100 && (b1 & 0xC0) == 64) return true;
    return false;
  }

  static bool _isAlwaysBlockedIpv4Bytes(Uint8List b) {
    if (b.length != 4) {
      return true;
    }
    final b0 = b[0];
    final b1 = b[1];
    // 0.0.0.0/8 (Unspecified)
    if (b0 == 0) return true;
    // 169.254.0.0/16 (Link-local / Cloud Metadata)
    if (b0 == 169 && b1 == 254) return true;
    // 224.0.0.0/4 (Multicast) & 240.0.0.0/4 (Reserved / Broadcast)
    if (b0 >= 224) return true;
    return false;
  }

  static bool _isPublicIpv4Bytes(Uint8List b) {
    if (b.length != 4) {
      return false;
    }
    final b0 = b[0];
    final b1 = b[1];
    final b2 = b[2];

    // 0.0.0.0/8 (This network)
    if (b0 == 0) return false;
    // 10.0.0.0/8 (RFC 1918 Private)
    if (b0 == 10) return false;
    // 100.64.0.0/10 (CGNAT)
    if (b0 == 100 && (b1 & 0xC0) == 64) return false;
    // 127.0.0.0/8 (Loopback)
    if (b0 == 127) return false;
    // 169.254.0.0/16 (Link-local / Cloud Metadata 169.254.169.254)
    if (b0 == 169 && b1 == 254) return false;
    // 172.16.0.0/12 (RFC 1918 Private)
    if (b0 == 172 && (b1 & 0xF0) == 16) return false;
    // 192.0.0.0/24 (IETF Protocol Assignments)
    if (b0 == 192 && b1 == 0 && b2 == 0) return false;
    // 192.0.2.0/24 (TEST-NET-1)
    if (b0 == 192 && b1 == 0 && b2 == 2) return false;
    // 192.88.99.0/24 (6to4 Relay Anycast)
    if (b0 == 192 && b1 == 88 && b2 == 99) return false;
    // 192.168.0.0/16 (RFC 1918 Private)
    if (b0 == 192 && b1 == 168) return false;
    // 198.18.0.0/15 (Benchmarking)
    if (b0 == 198 && (b1 & 0xFE) == 18) return false;
    // 198.51.100.0/24 (TEST-NET-2)
    if (b0 == 198 && b1 == 51 && b2 == 100) return false;
    // 203.0.113.0/24 (TEST-NET-3)
    if (b0 == 203 && b1 == 0 && b2 == 113) return false;
    // 224.0.0.0/4 (Multicast) & 240.0.0.0/4 (Reserved / Broadcast 255.255.255.255)
    if (b0 >= 224) return false;

    return true;
  }

  static bool _isPublicIpv6Bytes(Uint8List b) {
    if (b.length != 16) {
      return false;
    }

    // Unspecified (::) and Loopback (::1)
    var prefix15Zero = true;
    for (var i = 0; i < 15; i++) {
      if (b[i] != 0) {
        prefix15Zero = false;
        break;
      }
    }
    if (prefix15Zero && (b[15] == 0 || b[15] == 1)) {
      return false;
    }

    // IPv4-mapped IPv6 (::ffff:0:0/96) -> evaluate embedded IPv4
    if (_isAllZero(b, 0, 10) && b[10] == 0xFF && b[11] == 0xFF) {
      return _isPublicIpv4Bytes(Uint8List.sublistView(b, 12, 16));
    }

    // IPv4-translated IPv6 (::ffff:0:0:0/96) -> evaluate embedded IPv4
    if (_isAllZero(b, 0, 8) &&
        b[8] == 0xFF &&
        b[9] == 0xFF &&
        b[10] == 0 &&
        b[11] == 0) {
      return _isPublicIpv4Bytes(Uint8List.sublistView(b, 12, 16));
    }

    // IPv4-compatible IPv6 (::/96) -> evaluate embedded IPv4
    if (_isAllZero(b, 0, 12)) {
      return _isPublicIpv4Bytes(Uint8List.sublistView(b, 12, 16));
    }

    // NAT64 well-known prefix (64:ff9b::/96) -> evaluate embedded IPv4
    if (b[0] == 0x00 &&
        b[1] == 0x64 &&
        b[2] == 0xFF &&
        b[3] == 0x9B &&
        _isAllZero(b, 4, 12)) {
      return _isPublicIpv4Bytes(Uint8List.sublistView(b, 12, 16));
    }

    // NAT64 local-use prefix (64:ff9b:1::/48) -> evaluate embedded IPv4
    if (b[0] == 0x00 &&
        b[1] == 0x64 &&
        b[2] == 0xFF &&
        b[3] == 0x9B &&
        b[4] == 0x00 &&
        b[5] == 0x01) {
      return _isPublicIpv4Bytes(Uint8List.sublistView(b, 12, 16));
    }

    // 6to4 (2002::/16) -> evaluate embedded IPv4 in bytes 2..5
    if (b[0] == 0x20 && b[1] == 0x02) {
      return _isPublicIpv4Bytes(Uint8List.sublistView(b, 2, 6));
    }

    // Teredo (2001:0000::/32) -> unconditionally block tunneling range
    if (b[0] == 0x20 && b[1] == 0x01 && b[2] == 0x00 && b[3] == 0x00) {
      return false;
    }

    // Discard-Only (0100::/64)
    if (b[0] == 0x01 && b[1] == 0x00 && _isAllZero(b, 2, 8)) {
      return false;
    }

    // Benchmarking (2001:0002::/48)
    if (b[0] == 0x20 &&
        b[1] == 0x01 &&
        b[2] == 0x00 &&
        b[3] == 0x02 &&
        b[4] == 0x00 &&
        b[5] == 0x00) {
      return false;
    }

    // Documentation (2001:db8::/32)
    if (b[0] == 0x20 && b[1] == 0x01 && b[2] == 0x0D && b[3] == 0xB8) {
      return false;
    }

    // Unique Local (fc00::/7)
    if ((b[0] & 0xFE) == 0xFC) {
      return false;
    }

    // Link-local (fe80::/10)
    if (b[0] == 0xFE && (b[1] & 0xC0) == 0x80) {
      return false;
    }

    // Deprecated Site-local (fec0::/10)
    if (b[0] == 0xFE && (b[1] & 0xC0) == 0xC0) {
      return false;
    }

    // Multicast (ff00::/8)
    if (b[0] == 0xFF) {
      return false;
    }

    return true;
  }

  static bool _isAllZero(Uint8List b, int start, int endExclusive) {
    for (var i = start; i < endExclusive; i++) {
      if (b[i] != 0) {
        return false;
      }
    }
    return true;
  }
}
