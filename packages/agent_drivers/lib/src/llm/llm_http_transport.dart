import 'dart:async';
import 'dart:convert';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:http/http.dart' as http;

/// Shared HTTP transport layer for LLM drivers ([D-1304]).
///
/// Centralizes:
/// - `http.Client` lifecycle ownership (never closes injected clients)
/// - `CancellationToken`-aware request dispatch and stream reading
/// - Timeout and network error mapping to redacted [LlmDriverException]
///   (`etimedout: PROVIDER_TIMEOUT`, `eprovider: PROVIDER_UNREACHABLE`,
///   `ecancelled: CANCELLED`, `eprovider: STREAM_READ_ERROR`)
/// - Non-2xx HTTP error body reading, safe stream draining, and status mapping
class LlmHttpTransport {
  LlmHttpTransport({
    required this.providerDisplayName,
    http.Client? httpClient,
    SecretRedactor? redactor,
    this.requestTimeout = const Duration(seconds: 120),
  })  : httpClient = httpClient ?? http.Client(),
        _ownsClient = httpClient == null,
        redactor = redactor ?? SecretRedactor();

  final String providerDisplayName;
  final http.Client httpClient;
  final bool _ownsClient;
  final SecretRedactor redactor;
  final Duration requestTimeout;

  /// Whether this transport owns [httpClient] and will close it in [close].
  bool get ownsClient => _ownsClient;

  /// Sends [request] with [CancellationToken] race and timeout, mapping
  /// network/timeout exceptions into structured [LlmDriverException]s.
  Future<http.StreamedResponse> send(
    http.BaseRequest request, {
    CancellationToken? cancelToken,
    Duration? timeout,
    String? endpointStr,
  }) async {
    final effectiveTimeout = timeout ?? requestTimeout;
    final target = endpointStr ?? request.url.toString();

    if (cancelToken?.isCancelled ?? false) {
      throw const LlmDriverException(
        SyscallError(
          code: SyscallErrorCode.ecancelled,
          reason: 'CANCELLED',
          message: 'LLM request cancelled before dispatch.',
          recoverable: true,
        ),
      );
    }

    try {
      return await _sendWithCancellation(request, cancelToken)
          .timeout(effectiveTimeout);
    } on LlmDriverException {
      rethrow;
    } on TimeoutException {
      throw LlmDriverException(
        SyscallError(
          code: SyscallErrorCode.etimedout,
          reason: 'PROVIDER_TIMEOUT',
          message:
              '$providerDisplayName request to $target timed out after ${effectiveTimeout.inMilliseconds}ms.',
          recoverable: true,
        ),
      );
    } catch (e) {
      throw LlmDriverException(
        SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'PROVIDER_UNREACHABLE',
          message: redactor.redactString(
            'Failed to connect to $providerDisplayName ($target): $e',
          ),
          recoverable: true,
        ),
      );
    }
  }

  /// Sends an auxiliary request (e.g. metadata probe or explicit cache CRUD)
  /// with cancellation and timeout, preserving raw exceptions for best-effort
  /// callers while still surfacing [SyscallErrorCode.ecancelled] as [LlmDriverException].
  Future<http.StreamedResponse> sendRaw(
    http.BaseRequest request, {
    CancellationToken? cancelToken,
    Duration? timeout,
  }) {
    final effectiveTimeout = timeout ?? requestTimeout;
    if (cancelToken?.isCancelled ?? false) {
      return Future<http.StreamedResponse>.error(
        const LlmDriverException(
          SyscallError(
            code: SyscallErrorCode.ecancelled,
            reason: 'CANCELLED',
            message: 'LLM request cancelled before dispatch.',
            recoverable: true,
          ),
        ),
      );
    }
    return _sendWithCancellation(request, cancelToken).timeout(effectiveTimeout);
  }

  /// Wraps [source] so that cancellation immediately terminates iteration with
  /// [SyscallErrorCode.ecancelled] and underlying stream errors map to
  /// `STREAM_READ_ERROR` (with secret redaction).
  Stream<T> withStreamCancellation<T>(
    Stream<T> source,
    CancellationToken? cancelToken,
  ) {
    if (cancelToken == null) {
      return source;
    }
    late final StreamController<T> controller;
    StreamSubscription<T>? sub;
    var cancelledByToken = false;

    controller = StreamController<T>(
      onListen: () {
        if (cancelToken.isCancelled) {
          controller.addError(
            LlmDriverException(
              SyscallError(
                code: SyscallErrorCode.ecancelled,
                reason: 'CANCELLED',
                message: '$providerDisplayName stream cancelled.',
                recoverable: true,
              ),
            ),
          );
          controller.close();
          return;
        }
        sub = source.listen(
          controller.add,
          onError: (Object error, StackTrace stack) {
            if (!controller.isClosed) {
              if (error is LlmDriverException) {
                controller.addError(error, stack);
              } else {
                controller.addError(
                  LlmDriverException(
                    SyscallError(
                      code: SyscallErrorCode.eprovider,
                      reason: 'STREAM_READ_ERROR',
                      message: redactor.redactString(
                        '$providerDisplayName stream error: $error',
                      ),
                      recoverable: true,
                    ),
                  ),
                  stack,
                );
              }
            }
          },
          onDone: () {
            if (!cancelledByToken && !controller.isClosed) {
              controller.close();
            }
          },
          cancelOnError: true,
        );
        cancelToken.onCancel.then((_) async {
          cancelledByToken = true;
          await sub?.cancel();
          if (!controller.isClosed) {
            controller.addError(
              LlmDriverException(
                SyscallError(
                  code: SyscallErrorCode.ecancelled,
                  reason: 'CANCELLED',
                  message: '$providerDisplayName stream cancelled.',
                  recoverable: true,
                ),
              ),
            );
            await controller.close();
          }
        });
      },
      onCancel: () async {
        await sub?.cancel();
      },
    );

    return controller.stream;
  }

  /// Reads an HTTP error response body best-effort with a bounded [timeout].
  Future<String> readErrorBody(
    http.StreamedResponse response, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    try {
      return await response.stream
          .transform(const Utf8Decoder(allowMalformed: true))
          .join()
          .timeout(timeout);
    } catch (_) {
      return '';
    }
  }

  /// Drains an unused HTTP response stream best-effort with a bounded [timeout].
  Future<void> drainQuietly(
    http.StreamedResponse response, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    try {
      await response.stream.drain<void>().timeout(timeout);
    } catch (_) {
      // Best-effort drain.
    }
  }

  /// Returns `true` when [errorBody] indicates that the target model or endpoint
  /// does not support image (vision) input ([D-1712] §2.2).
  static bool isVisionUnsupportedErrorBody(String errorBody) {
    final lower = errorBody.toLowerCase();
    if (lower.contains('missing data required for image input') ||
        lower.contains('does not support vision') ||
        lower.contains("doesn't support vision") ||
        lower.contains('vision is not supported') ||
        lower.contains('vision not supported') ||
        lower.contains('does not support image') ||
        lower.contains("doesn't support image") ||
        lower.contains('image input is not supported') ||
        lower.contains('image inputs are not supported') ||
        lower.contains('images are not supported') ||
        lower.contains('no endpoints found that support image') ||
        lower.contains('only supports one image')) {
      return true;
    }
    final mentionsModality =
        lower.contains('modality') || lower.contains('multimodal');
    final mentionsImageOrVision =
        lower.contains('image') || lower.contains('vision');
    final mentionsUnsupported = lower.contains('not support') ||
        lower.contains('unsupported') ||
        lower.contains('invalid');
    return mentionsModality && mentionsImageOrVision && mentionsUnsupported;
  }

  /// Maps non-2xx HTTP responses to structured [LlmDriverException] with secret redaction ([D-1304], [D-1712]).
  LlmDriverException mapHttpError({
    required int statusCode,
    required String errorBody,
    required String endpointStr,
    String unauthorizedReason = 'AUTH_FAILED',
    bool mapBadRequestAndServerError = true,
    bool hasImageInput = false,
    VisionCapability preflightVisionCapability = VisionCapability.unknown,
  }) {
    final redactedBody = redactor.redactString(errorBody).trim();

    // Stage 2 vision capability error normalization ([D-1712] §2.2).
    if (hasImageInput) {
      final isUnknownBadRequest =
          (statusCode == 400 || statusCode == 422) &&
          preflightVisionCapability == VisionCapability.unknown;
      final isExplicitVisionRejection =
          (statusCode == 400 ||
              statusCode == 404 ||
              statusCode == 422 ||
              statusCode == 500) &&
          isVisionUnsupportedErrorBody(errorBody);
      if (isUnknownBadRequest || isExplicitVisionRejection) {
        return LlmDriverException(
          SyscallError(
            code: SyscallErrorCode.eprovider,
            reason: 'VISION_NOT_SUPPORTED',
            message: redactedBody.isEmpty
                ? '$providerDisplayName HTTP $statusCode from $endpointStr: model does not support image (vision) input.'
                : '$providerDisplayName HTTP $statusCode: $redactedBody',
            recoverable: false,
            details: <String, dynamic>{'statusCode': statusCode},
          ),
        );
      }
    }

    final reason = switch (statusCode) {
      401 || 403 => unauthorizedReason,
      429 => 'RATE_LIMITED',
      400 || 404 || 422 when mapBadRequestAndServerError =>
        'PROVIDER_BAD_REQUEST',
      >= 500 when mapBadRequestAndServerError => 'PROVIDER_ERROR',
      _ => 'HTTP_$statusCode',
    };
    return LlmDriverException(
      SyscallError(
        code: SyscallErrorCode.eprovider,
        reason: reason,
        message: redactedBody.isEmpty
            ? '$providerDisplayName HTTP $statusCode from $endpointStr.'
            : '$providerDisplayName HTTP $statusCode: $redactedBody',
        recoverable: statusCode == 429 || statusCode >= 500,
        details: <String, dynamic>{'statusCode': statusCode},
      ),
    );
  }

  /// Releases [httpClient] if owned by this transport.
  void close() {
    if (_ownsClient) {
      httpClient.close();
    }
  }

  Future<http.StreamedResponse> _sendWithCancellation(
    http.BaseRequest request,
    CancellationToken? cancelToken,
  ) {
    final sendFuture = httpClient.send(request);
    if (cancelToken == null) {
      return sendFuture;
    }
    // Suppress unhandled async errors if cancellation wins before sendFuture fails.
    unawaited(sendFuture.then<void>((_) {}, onError: (_) {}));
    return Future.any<http.StreamedResponse>(<Future<http.StreamedResponse>>[
      sendFuture,
      cancelToken.onCancel.then<http.StreamedResponse>((_) {
        throw LlmDriverException(
          SyscallError(
            code: SyscallErrorCode.ecancelled,
            reason: 'CANCELLED',
            message:
                '$providerDisplayName request cancelled while awaiting response.',
            recoverable: true,
          ),
        );
      }),
    ]);
  }
}
