/// Pure-Dart parser for repeatable `--provider-url <providerId>=<baseUrl>` CLI arguments ([D-3203]).
///
/// Zero external package dependencies so both `agent_acp` and Pure-Wire `agent_workbench`
/// share identical validation rules.
final class ProviderUrlArgParser {
  const ProviderUrlArgParser._();

  /// Valid provider ID pattern matching `LlmProviderId.idPattern` ([D-3201], [D-3203]).
  static final RegExp providerIdPattern = RegExp(r'^[a-z0-9][a-z0-9_-]{0,63}$');

  /// Parses a single `<providerId>=<baseUrl>` argument by splitting on the first `=`.
  ///
  /// Throws [FormatException] when `=` is absent, `<providerId>` is empty or does not match
  /// [providerIdPattern], or `<baseUrl>` is empty.
  static ({String providerId, String baseUrl}) parseSingle(String raw) {
    final eqIdx = raw.indexOf('=');
    if (eqIdx < 0) {
      throw FormatException(
        'Invalid --provider-url "$raw": expected "<providerId>=<baseUrl>".',
        raw,
      );
    }

    final providerId = raw.substring(0, eqIdx).trim();
    final baseUrl = raw.substring(eqIdx + 1).trim();

    if (providerId.isEmpty) {
      throw FormatException(
        'Invalid --provider-url "$raw": provider ID must not be empty.',
        raw,
      );
    }
    if (!providerIdPattern.hasMatch(providerId)) {
      throw FormatException(
        'Invalid --provider-url "$raw": provider ID "$providerId" must match ^[a-z0-9][a-z0-9_-]{0,63}\$.',
        raw,
      );
    }
    if (baseUrl.isEmpty) {
      throw FormatException(
        'Invalid --provider-url "$raw": base URL must not be empty.',
        raw,
      );
    }

    return (providerId: providerId, baseUrl: baseUrl);
  }

  /// Parses multiple `--provider-url` values left-to-right (last-write-wins for duplicate IDs).
  static Map<String, String> parseAll(Iterable<String> rawValues) {
    final parsed = <String, String>{};
    for (final raw in rawValues) {
      final entry = parseSingle(raw);
      parsed[entry.providerId] = entry.baseUrl;
    }
    return parsed;
  }
}
