import 'package:agent_kernel/agent_kernel.dart';

/// Callback notified immediately before sleeping and retrying a failed LLM inference attempt.
typedef LlmRetryObserver = void Function(LlmRetryEvent event);

/// Telemetry emitted when `sys_llm_chat` schedules a retry after a transient failure.
class LlmRetryEvent {
  const LlmRetryEvent({
    required this.sessionId,
    required this.pid,
    required this.turnIndex,
    required this.model,
    required this.attempt,
    required this.maxAttempts,
    required this.delay,
    required this.error,
  });

  final String sessionId;
  final Pid pid;
  final int turnIndex;
  final ModelIdentifier model;

  /// 1-based attempt number that just failed (`1` = initial attempt).
  final int attempt;

  /// Total maximum attempts (`1 + maxRetries`).
  final int maxAttempts;

  /// Backoff delay scheduled before the next attempt.
  final Duration delay;

  /// The recoverable error that triggered this retry.
  final SyscallError error;
}

/// Configurable retry policy for transient LLM inference failures inside `sys_llm_chat`.
///
/// Retries recoverable provider/transport/format errors (such as `INVALID_TOOL_ARGUMENTS`,
/// `INVALID_RESPONSE_FORMAT`, `EMPTY_STREAM`, `RATE_LIMITED`, `PROVIDER_ERROR`,
/// `PROVIDER_UNREACHABLE`, and `PROVIDER_TIMEOUT`) with bounded exponential backoff,
/// while immediately failing on cancellations, quota/auth errors, and bad requests.
class LlmRetryPolicy {
  const LlmRetryPolicy({
    this.maxRetries = 2,
    this.retryDelaysMs = defaultRetryDelaysMs,
  }) : assert(maxRetries >= 0, 'maxRetries must be non-negative');

  /// Disables retries (single attempt only).
  const LlmRetryPolicy.disabled()
      : maxRetries = 0,
        retryDelaysMs = const <int>[];

  /// Default backoff schedule between retry attempts (in milliseconds).
  static const List<int> defaultRetryDelaysMs = <int>[500, 1500];

  static const Set<String> _retryableProviderReasons = <String>{
    'INVALID_TOOL_ARGUMENTS',
    'INVALID_RESPONSE_FORMAT',
    'EMPTY_STREAM',
    'RATE_LIMITED',
    'PROVIDER_ERROR',
    'PROVIDER_UNREACHABLE',
    'LLM_DRIVER_ERROR',
  };

  /// Maximum number of retry attempts AFTER the initial attempt (`0` = 1 attempt total).
  final int maxRetries;

  /// Backoff delays in milliseconds indexed by 0-based retry number.
  final List<int> retryDelaysMs;

  /// Total attempts including the initial call (`1 + maxRetries`).
  int get maxAttempts => maxRetries + 1;

  /// Returns the backoff [Duration] before retry number [retryIndex] (0-based).
  Duration delayForRetry(int retryIndex) {
    if (retryDelaysMs.isEmpty) {
      return Duration.zero;
    }
    final clamped = retryIndex < 0
        ? 0
        : (retryIndex >= retryDelaysMs.length
            ? retryDelaysMs.length - 1
            : retryIndex);
    final ms = retryDelaysMs[clamped];
    return ms <= 0 ? Duration.zero : Duration(milliseconds: ms);
  }

  /// Returns `true` when [error] is a transient, recoverable LLM failure eligible for retry.
  bool shouldRetry(SyscallError error) {
    if (maxRetries <= 0 || !error.recoverable) {
      return false;
    }
    if (error.code == SyscallErrorCode.ecancelled) {
      return false;
    }
    if (error.code == SyscallErrorCode.etimedout) {
      return true;
    }
    if (error.code != SyscallErrorCode.eprovider) {
      return false;
    }
    if (_retryableProviderReasons.contains(error.reason)) {
      return true;
    }
    final statusCode = error.details?['statusCode'];
    if (statusCode is int &&
        (statusCode == 408 || statusCode == 429 || statusCode >= 500)) {
      return true;
    }
    return false;
  }
}
