import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart'
    show
        ServiceCommandBindingContext,
        ServiceCommandEffect,
        ServiceCommandSpec,
        ServiceExposureTier,
        SyscallExposurePolicy;

import 'verification_suites_config.dart';

/// Runtime bridge connecting `verification_run` / `verification_status` command specs
/// to `VerificationSystemService` ([D-4305]).
abstract interface class VerificationCommandRuntimeBridge {
  Future<SyscallResult<Map<String, dynamic>>> handleVerificationRun(
    ServiceCommandBindingContext sessionContext,
    SyscallExecutionContext execContext,
  );

  Future<SyscallResult<Map<String, dynamic>>> handleVerificationStatus(
    ServiceCommandBindingContext sessionContext,
    SyscallExecutionContext execContext,
  );
}

/// Builds the 2 discoverable [ServiceCommandSpec] definitions for `agent_verification` ([D-4301], [D-4305]).
List<ServiceCommandSpec> buildVerificationCommandSpecs({
  required VerificationCommandRuntimeBridge bridge,
}) {
  return <ServiceCommandSpec>[
    ServiceCommandSpec(
      name: 'verification_run',
      description:
          'Run a declared deterministic verification suite from .agent_os/services/verification/suites.json inside an isolated ws-verify-* jj workspace.',
      inputSchema: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'suite': <String, dynamic>{
            'type': 'string',
            'description':
                'Declared suite name from suites.json (e.g. fast, standard, full).',
          },
        },
        'required': <String>['suite'],
        'additionalProperties': false,
      },
      example: const <String, dynamic>{'suite': 'fast'},
      effect: ServiceCommandEffect.read,
      requiredRight: CapRight.read,
      exposureTier: ServiceExposureTier.discoverable,
      exposurePolicy: const SyscallExposurePolicy(
        allowedInRing2: true,
        allowedInRing3: true,
        allowedInConsultSession: false,
        allowedInGroupChat: false,
        exposeSchemaToLlm: true,
      ),
      displayKind: 'read',
      formatDisplayTitle: (args) {
        final suite = args['suite']?.toString().trim();
        return suite != null && suite.isNotEmpty
            ? 'Verification run: $suite'
            : 'Verification run';
      },
      validateArgs: validateVerificationRunArgs,
      handler: bridge.handleVerificationRun,
    ),
    ServiceCommandSpec(
      name: 'verification_status',
      description:
          'Inspect latest or specific verification run results and in-flight verification job status.',
      inputSchema: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'runId': <String, dynamic>{
            'type': 'string',
            'description': 'Optional specific verification runId to inspect.',
          },
          'suite': <String, dynamic>{
            'type': 'string',
            'description': 'Optional suite name filter (e.g. fast, standard).',
          },
          'limit': <String, dynamic>{
            'type': 'integer',
            'minimum': 1,
            'maximum': 20,
            'description': 'Maximum number of recent runs to return (1..20).',
          },
        },
        'additionalProperties': false,
      },
      example: const <String, dynamic>{'limit': 5},
      effect: ServiceCommandEffect.read,
      requiredRight: CapRight.read,
      exposureTier: ServiceExposureTier.discoverable,
      exposurePolicy: const SyscallExposurePolicy(
        allowedInRing2: true,
        allowedInRing3: true,
        allowedInConsultSession: true,
        allowedInGroupChat: true,
        exposeSchemaToLlm: true,
      ),
      displayKind: 'read',
      formatDisplayTitle: (args) {
        final runId = args['runId']?.toString().trim();
        if (runId != null && runId.isNotEmpty) {
          return 'Verification status: $runId';
        }
        return 'Verification status';
      },
      validateArgs: validateVerificationStatusArgs,
      handler: bridge.handleVerificationStatus,
    ),
  ];
}

/// Strict argument validator for `verification_run` rejecting any unknown keys
/// (no executable/args/env/workingDir injection) and invalid suite names ([D-4301], [D-4305]).
SyscallError? validateVerificationRunArgs(Map<String, dynamic> args) {
  for (final key in args.keys) {
    if (key != 'suite') {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'FORBIDDEN_VERIFICATION_ARGUMENT',
        message:
            'verification_run does not accept argument "$key". Only declared "suite" name is permitted.',
        recoverable: true,
        hint: 'Pass only {"suite": "<declaredSuiteName>"}.',
      );
    }
  }

  final rawSuite = args['suite'];
  if (rawSuite is! String || rawSuite.trim().isEmpty) {
    return const SyscallError(
      code: SyscallErrorCode.einval,
      reason: 'INVALID_VERIFICATION_SUITE',
      message: 'verification_run requires a non-empty string "suite".',
      recoverable: true,
      hint: 'Pass {"suite": "fast"} or another suite declared in suites.json.',
    );
  }

  final suite = rawSuite.trim();
  if (!VerificationSuitesConfig.validSuiteNamePattern.hasMatch(suite)) {
    return SyscallError(
      code: SyscallErrorCode.einval,
      reason: 'INVALID_VERIFICATION_SUITE',
      message:
          'Invalid suite name "$suite": must match ${VerificationSuitesConfig.validSuiteNamePattern.pattern}.',
      recoverable: true,
    );
  }

  return null;
}

/// Strict argument validator for `verification_status` ([D-4305]).
SyscallError? validateVerificationStatusArgs(Map<String, dynamic> args) {
  const allowed = <String>{'runId', 'suite', 'limit'};
  for (final key in args.keys) {
    if (!allowed.contains(key)) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_ARGUMENT',
        message: 'verification_status does not accept unknown argument "$key".',
        recoverable: true,
      );
    }
  }

  if (args.containsKey('runId')) {
    final runId = args['runId'];
    if (runId is! String || runId.trim().isEmpty) {
      return const SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_ARGUMENT',
        message: '"runId" must be a non-empty string when provided.',
        recoverable: true,
      );
    }
  }

  if (args.containsKey('suite')) {
    final suite = args['suite'];
    if (suite is! String ||
        !VerificationSuitesConfig.validSuiteNamePattern.hasMatch(suite.trim())) {
      return const SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_ARGUMENT',
        message: '"suite" must be a valid suite identifier when provided.',
        recoverable: true,
      );
    }
  }

  if (args.containsKey('limit')) {
    final limit = args['limit'];
    if (limit is! int || limit < 1 || limit > 20) {
      return const SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_ARGUMENT',
        message: '"limit" must be an integer between 1 and 20.',
        recoverable: true,
      );
    }
  }

  return null;
}
