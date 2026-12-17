import 'dart:async';
import 'dart:convert';

import 'package:agent_kernel/agent_kernel.dart';

/// Shared UTF-8 JSON object & tool-call argument decoder for LLM wire drivers ([D-1908]).
///
/// Always applies [SecretRedactor] to error details before throwing [LlmDriverException]
/// with `SyscallErrorCode.eprovider` and `recoverable: true` so transient provider
/// formatting errors integrate with `LlmRetryPolicy`.
final class LlmWireJsonCodec {
  const LlmWireJsonCodec._();

  /// Collects [byteStream], decodes UTF-8 JSON (with `allowMalformed: true`),
  /// and validates a root JSON object.
  static Future<Map<String, dynamic>> decodeResponseJsonObjectStream(
    Stream<List<int>> byteStream, {
    required String providerLabel,
    required SecretRedactor redactor,
  }) async {
    final rawBody = await byteStream
        .transform(const Utf8Decoder(allowMalformed: true))
        .join();
    return decodeResponseJsonObjectString(
      rawBody,
      providerLabel: providerLabel,
      redactor: redactor,
    );
  }

  /// Decodes a raw JSON string into a root `Map<String, dynamic>`.
  static Map<String, dynamic> decodeResponseJsonObjectString(
    String rawBody, {
    required String providerLabel,
    required SecretRedactor redactor,
    String formatLabel = 'JSON response',
  }) {
    try {
      final parsed = jsonDecode(rawBody);
      if (parsed is! Map<String, dynamic>) {
        throw const FormatException('Expected JSON object.');
      }
      return parsed;
    } on FormatException catch (e) {
      throw LlmDriverException(
        SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'INVALID_RESPONSE_FORMAT',
          message: redactor.redactString(
            'Invalid $formatLabel from $providerLabel: $e',
          ),
          recoverable: true,
        ),
      );
    }
  }

  /// Decodes tool/function call `arguments` (`Map` or JSON `String`; empty/blank string -> `{}` when [allowEmptyAsEmptyMap] is true).
  ///
  /// Throws `LlmDriverException(code: SyscallErrorCode.eprovider, reason: 'INVALID_TOOL_ARGUMENTS', recoverable: true)`
  /// when decoding fails or produces a non-object value.
  static Map<String, dynamic> decodeToolArgumentsObject(
    Object? rawArguments, {
    required String toolName,
    required SecretRedactor redactor,
    bool allowEmptyAsEmptyMap = true,
  }) {
    if (rawArguments == null) {
      if (allowEmptyAsEmptyMap) {
        return const <String, dynamic>{};
      }
      throw LlmDriverException(
        SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'INVALID_TOOL_ARGUMENTS',
          message: redactor.redactString(
            'Invalid tool call JSON arguments for "$toolName": expected JSON object.',
          ),
          recoverable: true,
        ),
      );
    }
    if (rawArguments is Map) {
      return Map<String, dynamic>.from(rawArguments);
    }
    if (rawArguments is String) {
      final trimmed = rawArguments.trim();
      if (trimmed.isEmpty) {
        if (allowEmptyAsEmptyMap) {
          return const <String, dynamic>{};
        }
        throw LlmDriverException(
          SyscallError(
            code: SyscallErrorCode.eprovider,
            reason: 'INVALID_TOOL_ARGUMENTS',
            message: redactor.redactString(
              'Invalid tool call JSON arguments for "$toolName": empty arguments string.',
            ),
            recoverable: true,
          ),
        );
      }
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is! Map) {
          throw const FormatException('Tool arguments JSON must be an object.');
        }
        return Map<String, dynamic>.from(decoded);
      } on FormatException catch (e) {
        throw LlmDriverException(
          SyscallError(
            code: SyscallErrorCode.eprovider,
            reason: 'INVALID_TOOL_ARGUMENTS',
            message: redactor.redactString(
              'Invalid tool call JSON arguments for "$toolName": $e',
            ),
            recoverable: true,
          ),
        );
      }
    }
    throw LlmDriverException(
      SyscallError(
        code: SyscallErrorCode.eprovider,
        reason: 'INVALID_TOOL_ARGUMENTS',
        message: redactor.redactString(
          'Invalid tool call JSON arguments for "$toolName": Tool arguments must be a JSON object.',
        ),
        recoverable: true,
      ),
    );
  }
}
