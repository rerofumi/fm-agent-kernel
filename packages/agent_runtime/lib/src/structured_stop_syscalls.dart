import 'package:agent_domain/agent_domain.dart';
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
      handler: (exec) => SyscallArgsReader.runHandler<Map<String, dynamic>>(
        exec.args,
        (reader) async {
          final question = reader.requireString(
            'question',
            reason: 'EMPTY_INPUT_QUESTION',
          );
          final contextSummary = reader.requireString(
            'contextSummary',
            reason: 'EMPTY_CONTEXT_SUMMARY',
          );
          final options = reader.optionalStringList(
                'options',
                trimItems: true,
                allowEmptyItems: false,
                reason: 'INVALID_INPUT_OPTIONS',
              ) ??
              const <String>[];
          final targetActor = reader.optionalString(
                'targetActor',
                trim: true,
                emptyAsNull: true,
              ) ??
              'user';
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
      handler: (exec) => SyscallArgsReader.runHandler<Map<String, dynamic>>(
        exec.args,
        (reader) async {
          final reason = reader.requireString(
            'reason',
            reason: 'EMPTY_BLOCK_REASON',
          );
          final blockerType = reader.requireString(
            'blockerType',
            reason: 'INVALID_BLOCKER_TYPE',
          );
          final details = reader.optionalString(
            'details',
            trim: true,
            emptyAsNull: true,
          );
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
  return SyscallArgsReader.validate(args, (reader) {
    reader.requireString(
      'question',
      reason: 'EMPTY_INPUT_QUESTION',
      message: 'Argument "question" must be a non-empty string.',
    );
    reader.requireString(
      'contextSummary',
      reason: 'EMPTY_CONTEXT_SUMMARY',
      message: 'Argument "contextSummary" must be a non-empty string.',
    );
    final options = reader.optionalStringList(
      'options',
      trimItems: true,
      allowEmptyItems: false,
      reason: 'INVALID_INPUT_OPTIONS',
      message:
          'Argument "options" must be an array of up to $maxRequestInputOptions non-empty strings.',
    );
    if (options != null && options.length > maxRequestInputOptions) {
      throw const SyscallArgValidationException(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_INPUT_OPTIONS',
          message:
              'Argument "options" must be an array of up to $maxRequestInputOptions non-empty strings.',
          recoverable: true,
        ),
      );
    }
    reader.optionalString(
      'targetActor',
      trim: false,
      message: 'Argument "targetActor" must be a string when provided.',
    );
  });
}

SyscallError? _validateReportBlockedArgs(Map<String, dynamic> args) {
  return SyscallArgsReader.validate(args, (reader) {
    reader.requireString(
      'reason',
      reason: 'EMPTY_BLOCK_REASON',
      message: 'Argument "reason" must be a non-empty string.',
    );
    final blockerType = reader.requireString(
      'blockerType',
      reason: 'INVALID_BLOCKER_TYPE',
      message:
          'Argument "blockerType" must be one of: dependency, replan_required, environment.',
    );
    if (!BlockReport.validBlockerTypes.contains(blockerType)) {
      throw const SyscallArgValidationException(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_BLOCKER_TYPE',
          message:
              'Argument "blockerType" must be one of: dependency, replan_required, environment.',
          recoverable: true,
        ),
      );
    }
    reader.optionalString(
      'details',
      trim: false,
      message: 'Argument "details" must be a string when provided.',
    );
  });
}
