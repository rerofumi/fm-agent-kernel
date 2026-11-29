import 'package:agent_kernel/agent_kernel.dart';

/// Syscall name for requesting human/caller input and suspending the turn ([D-817]).
const String sysRequestInputName = 'sys_request_input';

/// Syscall name for reporting a structured blocker and suspending the turn ([D-817]).
const String sysReportBlockedName = 'sys_report_blocked';

/// Set of structured stop syscall names that cleanly suspend a `LeadAgent` turn ([D-817]).
const Set<String> structuredStopSyscallNames = <String>{
  sysRequestInputName,
  sysReportBlockedName,
};

/// Maximum number of options accepted by `sys_request_input` ([D-817] §5.2).
const int maxRequestInputOptions = 10;

/// Builds [SyscallDefinition]s for `sys_request_input` and `sys_report_blocked` ([D-817] §5.2).
List<SyscallDefinition> buildStructuredStopSyscallDefinitions({
  DateTime Function()? clock,
}) {
  final effectiveClock = clock ?? DateTime.now;
  return <SyscallDefinition>[
    SyscallDefinition(
      name: sysRequestInputName,
      requiredRight: CapRight.llmInfer,
      kind: 'think',
      applyIoCap: false,
      validateArgs: _validateRequestInputArgs,
      evaluatePolicy: (_, _) async => RingDecision.allow,
      resultSummaryBuilder: (_, result) {
        if (!result.ok || result.value == null) {
          return null;
        }
        final v = result.value!;
        return <String, dynamic>{
          'status': v['status'],
          'requestId': v['requestId'],
          'targetActor': v['targetActor'],
        };
      },
      handler: (exec) async {
        final question = (exec.args['question'] as String).trim();
        final contextSummary = (exec.args['contextSummary'] as String).trim();
        final rawOptions = exec.args['options'] as List<dynamic>?;
        final options = rawOptions == null
            ? const <String>[]
            : rawOptions
                .cast<String>()
                .map((e) => e.trim())
                .toList(growable: false);
        final rawTarget = (exec.args['targetActor'] as String?)?.trim();
        final targetActor =
            (rawTarget == null || rawTarget.isEmpty) ? 'user' : rawTarget;
        final requestId = 'req_${exec.syscallSeq.toString().padLeft(4, '0')}';
        final requestedAtUtc = effectiveClock().toUtc().toIso8601String();

        return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
          'status': 'suspended_for_input',
          'requestId': requestId,
          'question': question,
          'options': options,
          'contextSummary': contextSummary,
          'targetActor': targetActor,
          'requestedAtUtc': requestedAtUtc,
        });
      },
    ),
    SyscallDefinition(
      name: sysReportBlockedName,
      requiredRight: CapRight.llmInfer,
      kind: 'think',
      applyIoCap: false,
      validateArgs: _validateReportBlockedArgs,
      evaluatePolicy: (_, _) async => RingDecision.allow,
      resultSummaryBuilder: (_, result) {
        if (!result.ok || result.value == null) {
          return null;
        }
        final v = result.value!;
        return <String, dynamic>{
          'status': v['status'],
          'reportId': v['reportId'],
          'blockerType': v['blockerType'],
        };
      },
      handler: (exec) async {
        final reason = (exec.args['reason'] as String).trim();
        final blockerType = (exec.args['blockerType'] as String).trim();
        final rawDetails = exec.args['details'] as String?;
        final details = (rawDetails == null || rawDetails.trim().isEmpty)
            ? null
            : rawDetails.trim();
        final reportId = 'blk_${exec.syscallSeq.toString().padLeft(4, '0')}';
        final reportedAtUtc = effectiveClock().toUtc().toIso8601String();

        return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
          'status': 'suspended_blocked',
          'reportId': reportId,
          'reason': reason,
          'blockerType': blockerType,
          'details': details,
          'reportedAtUtc': reportedAtUtc,
        });
      },
    ),
  ];
}

/// Canonical tool schemas for `sys_request_input` and `sys_report_blocked` ([D-817] §5.2).
List<SyscallToolSchema> buildStructuredStopToolSchemas() {
  return <SyscallToolSchema>[
    SyscallToolSchema(
      name: sysRequestInputName,
      description:
          'Suspend the current turn cleanly and ask the user or caller a structured question when a decision or missing input is required before continuing.',
      parametersJsonSchema: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'question': <String, dynamic>{
            'type': 'string',
            'description': 'Clear, non-empty question to present to the user.',
          },
          'options': <String, dynamic>{
            'type': 'array',
            'items': <String, dynamic>{'type': 'string'},
            'maxItems': maxRequestInputOptions,
            'description': 'Optional list of up to 10 concrete choices.',
          },
          'contextSummary': <String, dynamic>{
            'type': 'string',
            'description':
                'Concise summary of current progress and assumptions to show when resuming.',
          },
          'targetActor': <String, dynamic>{
            'type': 'string',
            'description': 'Optional target recipient (defaults to "user").',
          },
        },
        'required': <String>['question', 'contextSummary'],
      },
    ),
    SyscallToolSchema(
      name: sysReportBlockedName,
      description:
          'Suspend the current turn cleanly and report a structured blocker (dependency, replan_required, or environment) that prevents further autonomous progress.',
      parametersJsonSchema: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'reason': <String, dynamic>{
            'type': 'string',
            'description': 'Clear, non-empty explanation of why progress is blocked.',
          },
          'blockerType': <String, dynamic>{
            'type': 'string',
            'enum': <String>['dependency', 'replan_required', 'environment'],
            'description':
                'Category of blocker: "dependency", "replan_required", or "environment".',
          },
          'details': <String, dynamic>{
            'type': 'string',
            'description':
                'Optional error output or missing precondition details.',
          },
        },
        'required': <String>['reason', 'blockerType'],
      },
    ),
  ];
}

SyscallError? _validateRequestInputArgs(Map<String, dynamic> args) {
  final question = args['question'];
  if (question is! String || question.trim().isEmpty) {
    return const SyscallError(
      code: SyscallErrorCode.einval,
      reason: 'EMPTY_INPUT_QUESTION',
      message: 'Argument "question" must be a non-empty string.',
      recoverable: true,
    );
  }
  final contextSummary = args['contextSummary'];
  if (contextSummary is! String || contextSummary.trim().isEmpty) {
    return const SyscallError(
      code: SyscallErrorCode.einval,
      reason: 'EMPTY_CONTEXT_SUMMARY',
      message: 'Argument "contextSummary" must be a non-empty string.',
      recoverable: true,
    );
  }
  final options = args['options'];
  if (options != null) {
    if (options is! List ||
        options.length > maxRequestInputOptions ||
        options.any((e) => e is! String || e.trim().isEmpty)) {
      return const SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_INPUT_OPTIONS',
        message:
            'Argument "options" must be an array of up to $maxRequestInputOptions non-empty strings.',
        recoverable: true,
      );
    }
  }
  final targetActor = args['targetActor'];
  if (targetActor != null && targetActor is! String) {
    return const SyscallError(
      code: SyscallErrorCode.einval,
      reason: 'INVALID_ARGS',
      message: 'Argument "targetActor" must be a string when provided.',
      recoverable: true,
    );
  }
  return null;
}

SyscallError? _validateReportBlockedArgs(Map<String, dynamic> args) {
  final reason = args['reason'];
  if (reason is! String || reason.trim().isEmpty) {
    return const SyscallError(
      code: SyscallErrorCode.einval,
      reason: 'EMPTY_BLOCK_REASON',
      message: 'Argument "reason" must be a non-empty string.',
      recoverable: true,
    );
  }
  final blockerType = args['blockerType'];
  if (blockerType is! String ||
      !BlockReport.validBlockerTypes.contains(blockerType.trim())) {
    return const SyscallError(
      code: SyscallErrorCode.einval,
      reason: 'INVALID_BLOCKER_TYPE',
      message:
          'Argument "blockerType" must be one of: dependency, replan_required, environment.',
      recoverable: true,
    );
  }
  final details = args['details'];
  if (details != null && details is! String) {
    return const SyscallError(
      code: SyscallErrorCode.einval,
      reason: 'INVALID_ARGS',
      message: 'Argument "details" must be a string when provided.',
      recoverable: true,
    );
  }
  return null;
}
