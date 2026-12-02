import 'dart:convert';

/// Binary NUL-byte inspection and strict UTF-8 decoding helpers ([D-1208]).
final class Utf8TextGuard {
  const Utf8TextGuard._();

  /// Returns `true` if [bytes] contains a NUL (`0x00`) byte.
  static bool containsNulByte(List<int> bytes) {
    for (final b in bytes) {
      if (b == 0) {
        return true;
      }
    }
    return false;
  }

  /// Attempts to decode [bytes] as strict UTF-8, returning `null` if NUL bytes
  /// are present (when [rejectNulByte] is `true`) or if [bytes] is malformed UTF-8.
  static String? tryDecodeStrictUtf8(
    List<int> bytes, {
    bool rejectNulByte = true,
  }) {
    if (rejectNulByte && containsNulByte(bytes)) {
      return null;
    }
    try {
      return utf8.decode(bytes, allowMalformed: false);
    } on FormatException {
      return null;
    }
  }

  /// Decodes [bytes] as strict UTF-8 or throws [FormatException] on NUL bytes
  /// (when [rejectNulByte] is `true`) or invalid UTF-8 sequences.
  static String decodeStrictUtf8OrThrow(
    List<int> bytes, {
    bool rejectNulByte = true,
  }) {
    if (rejectNulByte && containsNulByte(bytes)) {
      throw const FormatException('Binary NUL byte detected in UTF-8 text.');
    }
    return utf8.decode(bytes, allowMalformed: false);
  }
}
