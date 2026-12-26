import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../kernel_bootstrap.dart';
import '../prompts/agent_prompts.dart';
import 'persona_directory_router.dart';

/// Syscall name for synchronous read-only specialist persona consultation ([D-909]).
const String sysAskPersonaName = 'sys_ask_persona';

/// Encapsulates validation, isolated read-only session construction, and execution of
/// `sys_ask_persona` ([D-909], [D-1915]).
class PersonaConsultRunner {
  PersonaConsultRunner({
    required this.executionRoots,
    required this.runPhaseProvider,
    required this.workspaceHostRootProvider,
    required this.isConsultSession,
    this.isGroupChatSession = false,
    this.consultBudget = const PersonaConsultBudget(),
    this.onTeamEvent,
    this.consultBootstrapFactory,
    this.consultConfigCustomizer,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final ExecutionRoots executionRoots;
  final SessionRunPhase Function() runPhaseProvider;
  final String Function() workspaceHostRootProvider;
  final bool isConsultSession;
  final bool isGroupChatSession;
  final PersonaConsultBudget consultBudget;
  final void Function(TeamEvent event)? onTeamEvent;
  final KernelBootstrap Function(KernelBootstrapConfig config)?
      consultBootstrapFactory;
  final KernelBootstrapConfig Function(KernelBootstrapConfig baseConfig)?
      consultConfigCustomizer;
  final DateTime Function() _clock;

  String get _callerPersonaId => executionRoots.isBotMode
      ? (executionRoots.personaId ?? 'default')
      : 'mode_a';

  /// Canonical tool schema for `sys_ask_persona` ([D-909] §1.2).
  static SyscallToolSchema buildToolSchema() {
    return SyscallToolSchema(
      name: sysAskPersonaName,
      description:
          'Synchronously consult another specialist persona in a short-lived, read-only session with an isolated mini-budget (no writes, no shell execution, no recursion).',
      parametersJsonSchema: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'personaId': <String, dynamic>{
            'type': 'string',
            'description':
                'Existing target persona ID ("default" or a profile directory under profiles/). Cannot be your own personaId.',
          },
          'question': <String, dynamic>{
            'type': 'string',
            'description': 'Clear, non-empty specialist question to ask.',
          },
          'targetWorkspaceDir': <String, dynamic>{
            'type': 'string',
            'description':
                'Optional Jujutsu repository path to mount read-only for the consultation (defaults to caller workspace).',
          },
        },
        'required': <String>['personaId', 'question'],
      },
    );
  }

  /// Builds the `sys_ask_persona` [SyscallDefinition] ([D-909], [D-1915]).
  SyscallDefinition buildSyscallDefinition() {
    return SyscallDefinition(
      name: sysAskPersonaName,
      requiredRight: CapRight.llmInfer,
      kind: 'think',
      applyIoCap: false,
      validateArgs: _validateArgs,
      evaluatePolicy: (_, _) async => RingDecision.allow,
      resultSummaryBuilder: (_, result) {
        if (!result.ok || result.value == null) {
          return null;
        }
        final v = result.value!;
        return <String, dynamic>{
          'personaId': v['personaId'],
          'status': v['status'],
          'effectiveModel': v['effectiveModel'],
          'usage': v['usage'],
        };
      },
      handler: execute,
    );
  }

  /// Executes a single `sys_ask_persona` request in an isolated read-only session.
  Future<SyscallResult<Map<String, dynamic>>> execute(
    SyscallExecutionContext exec,
  ) =>
      SyscallArgsReader.runHandler<Map<String, dynamic>>(
        exec.args,
        (reader) async {
          // Defense in depth: Ring 3 children can never consult personas.
          if (exec.pcb.ring == ProtectionRing.ring3) {
            return const SyscallResult<Map<String, dynamic>>.failure(
              SyscallError(
                code: SyscallErrorCode.eperm,
                reason: 'RING3_SYSCALL_DENIED',
                message: 'Ring 3 child workers cannot invoke sys_ask_persona.',
                recoverable: false,
              ),
            );
          }
          final accessErr = _checkAccess();
          if (accessErr != null) {
            return SyscallResult<Map<String, dynamic>>.failure(accessErr);
          }

          final agentHomeDir = executionRoots.agentHomeDir!;
          final rawPersonaId = reader.requireString(
            'personaId',
            reason: 'INVALID_PERSONA_ID',
          );
          final question = reader.requireString('question');
          final callerPersonaId = _callerPersonaId;

          // Reject self-consultation ([D-909] §1.2(1)).
          if (rawPersonaId.toLowerCase() == callerPersonaId.toLowerCase()) {
            return SyscallResult<Map<String, dynamic>>.failure(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'SELF_CONSULT_NOT_ALLOWED',
                message:
                    'Persona "$callerPersonaId" cannot consult itself via sys_ask_persona.',
                recoverable: true,
              ),
            );
          }

          final targetPersonaId = resolveExistingPersonaIdInBotHome(
            agentHomeDir,
            rawPersonaId,
          );
          if (targetPersonaId == null) {
            return SyscallResult<Map<String, dynamic>>.failure(
              SyscallError(
                code: SyscallErrorCode.enoent,
                reason: 'PERSONA_NOT_FOUND',
                message:
                    'Persona "$rawPersonaId" does not exist in Bot Home "$agentHomeDir".',
                recoverable: true,
              ),
            );
          }

          final rawTargetDir = reader.optionalString(
            'targetWorkspaceDir',
            trim: true,
            emptyAsNull: true,
          );
          final String effectiveTargetDir;
          if (rawTargetDir != null) {
            final normTarget = p.normalize(p.absolute(rawTargetDir));
            if (!Directory(normTarget).existsSync()) {
              return SyscallResult<Map<String, dynamic>>.failure(
                SyscallError(
                  code: SyscallErrorCode.enoent,
                  reason: 'WORKSPACE_NOT_FOUND',
                  message: 'Target workspace "$normTarget" does not exist.',
                  recoverable: true,
                ),
              );
            }
            final idRes = JjRepositoryIdentity.tryResolve(normTarget);
            if (!idRes.ok) {
              return SyscallResult<Map<String, dynamic>>.failure(
                SyscallError(
                  code: SyscallErrorCode.einval,
                  reason: 'NOT_A_JJ_REPO',
                  message:
                      'Target workspace "$normTarget" is not a valid Jujutsu repository.',
                  recoverable: true,
                ),
              );
            }
            effectiveTargetDir = idRes.value!.workspaceRoot;
          } else {
            effectiveTargetDir = workspaceHostRootProvider();
          }

          final consultRootsRes = ExecutionRootsResolver.resolve(
            cwd: effectiveTargetDir,
            agentHomeDir: agentHomeDir,
            personaId: targetPersonaId,
          );
          if (!consultRootsRes.ok) {
            return SyscallResult<Map<String, dynamic>>.failure(
              consultRootsRes.error!,
            );
          }
          final consultRoots = consultRootsRes.value!;

          const consultCapHandle = CapHandle('cap_workspace_rw');
          final consultCspace = CapabilityTable()
            ..grant(
              CapabilityEntry(
                handle: consultCapHandle,
                resourceScope: '/workspace',
                rights: const <CapRight>{
                  CapRight.read,
                  CapRight.vcsRead,
                  CapRight.llmInfer,
                  CapRight.memManage,
                },
              ),
            );

          final consultSessionId =
              'consult_${exec.context.sessionId}_${exec.syscallSeq}_$targetPersonaId';
          final baseConsultConfig = KernelBootstrapConfig(
            workspaceHostRoot: consultRoots.targetWorkspaceDir,
            consultBudget: consultBudget,
            clock: _clock,
          ).deriveChildSession(
            kind: DerivedSessionKind.personaConsult,
            workspaceHostRoot: consultRoots.targetWorkspaceDir,
            agentHomeDir: consultRoots.agentHomeDir,
            personaId: consultRoots.personaId,
            executionRoots: consultRoots,
            runPhaseOverride: SessionRunPhase.task,
            sessionId: consultSessionId,
            systemInstruction: AgentPrompts.personaConsultInstruction,
            leadCspace: consultCspace,
            quota: consultBudget.toResourceQuota(),
            maxStepsPerTurn: consultBudget.maxStepsPerTurn,
          );
          final effectiveConfig =
              consultConfigCustomizer?.call(baseConsultConfig) ??
                  baseConsultConfig;

          final KernelBootstrap consultBootstrap;
          try {
            consultBootstrap =
                (consultBootstrapFactory ?? KernelBootstrap.create)(
              effectiveConfig,
            );
          } on KernelBootstrapException catch (e) {
            return SyscallResult<Map<String, dynamic>>.failure(e.error);
          }

          final startedUtc = _clock().toUtc().toIso8601String();
          _emitTeam(
            TeamEvent(
              kind: TeamEventKind.personaConsultStarted,
              personaId: callerPersonaId,
              targetPersonaId: targetPersonaId,
              contextId: 'consult:$targetPersonaId',
              runPhase: 'task',
              summary: 'Consulting @$targetPersonaId: ${_clip(question, 160)}',
              timestampUtc: startedUtc,
            ),
          );

          try {
            final turnResult = await consultBootstrap.leadAgent.runTurn(
              userInput: question,
              cancelToken: exec.context.cancelToken,
              executionPriority: ExecutionPriority.high,
            );

            final usage = consultBootstrap.pcb.quotaUsage;
            final postQuotaErr = usage.checkBeforeSyscall(
              consultBootstrap.pcb.quota,
            );
            final quotaReached =
                turnResult.stopReason == StopReason.quotaExceeded ||
                    turnResult.error?.code == SyscallErrorCode.edquot ||
                    turnResult.error?.reason == 'MAX_STEPS_EXCEEDED' ||
                    postQuotaErr != null;

            final effectiveModel = turnResult.model?.canonicalId ??
                consultBootstrap.modelResolver.effectiveModelString();

            final usageJson = <String, dynamic>{
              'stepsExecuted': turnResult.steps,
              'totalTokensUsed': usage.totalTokensUsed,
              'uncachedPromptTokensUsed': usage.uncachedPromptTokensUsed,
              'costMicroUsdUsed': usage.costMicroUsdUsed,
            };

            final completedUtc = _clock().toUtc().toIso8601String();
            _emitTeam(
              TeamEvent(
                kind: TeamEventKind.personaConsultCompleted,
                personaId: targetPersonaId,
                targetPersonaId: callerPersonaId,
                contextId: 'consult:$targetPersonaId',
                runPhase: 'task',
                summary: quotaReached
                    ? 'Consultation @$targetPersonaId reached mini-budget limit (${turnResult.error?.reason ?? postQuotaErr?.reason ?? 'CONSULT_BUDGET_EXCEEDED'}).'
                    : 'Consultation @$targetPersonaId completed (${turnResult.steps} steps, ${usage.totalTokensUsed} tokens).',
                timestampUtc: completedUtc,
                details: <String, dynamic>{
                  'status': quotaReached ? 'quota_reached' : 'completed',
                  'usage': usageJson,
                },
              ),
            );

            if (quotaReached) {
              final reason = turnResult.error?.reason ??
                  postQuotaErr?.reason ??
                  'CONSULT_BUDGET_EXCEEDED';
              return SyscallResult<Map<String, dynamic>>.success(
                <String, dynamic>{
                  'personaId': targetPersonaId,
                  'status': 'quota_reached',
                  'answer': turnResult.finalText,
                  'partialAnswer': turnResult.finalText,
                  'quotaReason': reason,
                  'effectiveModel': effectiveModel,
                  'usage': usageJson,
                },
              );
            }

            if (!turnResult.ok && turnResult.error != null) {
              return SyscallResult<Map<String, dynamic>>.failure(
                turnResult.error!,
              );
            }

            return SyscallResult<Map<String, dynamic>>.success(
              <String, dynamic>{
                'personaId': targetPersonaId,
                'status': 'completed',
                'answer': turnResult.finalText,
                'effectiveModel': effectiveModel,
                'usage': usageJson,
              },
            );
          } finally {
            await consultBootstrap.dispose();
          }
        },
      );

  SyscallError? _validateArgs(Map<String, dynamic> args) {
    final accessErr = _checkAccess();
    if (accessErr != null) {
      return accessErr;
    }
    return SyscallArgsReader.validate(args, (reader) {
      final trimmedPersona = reader.requireString(
        'personaId',
        reason: 'INVALID_PERSONA_ID',
        message: 'Argument "personaId" must be a non-empty string.',
      );
      if (trimmedPersona.toLowerCase() != 'default' &&
          !ExecutionRoots.isValidPersonaId(trimmedPersona)) {
        throw SyscallArgValidationException(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_PERSONA_ID',
            message: 'Invalid personaId "$trimmedPersona".',
            recoverable: true,
          ),
        );
      }
      reader.requireString(
        'question',
        message: 'Argument "question" must be a non-empty string.',
      );
      final targetWs = reader.optionalString(
        'targetWorkspaceDir',
        trim: true,
        message:
            'Argument "targetWorkspaceDir" must be a non-empty string when provided.',
      );
      if (targetWs != null && targetWs.isEmpty) {
        throw const SyscallArgValidationException(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message:
                'Argument "targetWorkspaceDir" must be a non-empty string when provided.',
            recoverable: true,
          ),
        );
      }
    });
  }

  SyscallError? _checkAccess() {
    if (isConsultSession) {
      return const SyscallError(
        code: SyscallErrorCode.eperm,
        reason: 'RECURSIVE_PERSONA_CONSULT_DENIED',
        message:
            'Recursive sys_ask_persona calls inside a consultation session are strictly forbidden.',
        recoverable: false,
      );
    }
    if (isGroupChatSession) {
      return const SyscallError(
        code: SyscallErrorCode.eperm,
        reason: 'GROUP_CHAT_SYSCALL_DENIED',
        message:
            'sys_ask_persona is strictly forbidden inside group chat and conference sessions.',
        recoverable: false,
      );
    }
    if (!executionRoots.isBotMode || executionRoots.agentHomeDir == null) {
      return const SyscallError(
        code: SyscallErrorCode.eperm,
        reason: 'BOT_MODE_REQUIRED',
        message:
            'Persona collaboration and board syscalls require Bot Mode (--bot-home).',
        recoverable: false,
      );
    }
    final phase = runPhaseProvider();
    if (phase != SessionRunPhase.task) {
      return SyscallError(
        code: SyscallErrorCode.eperm,
        reason: 'PHASE_SYSCALL_DENIED',
        message:
            'Persona collaboration syscalls are only permitted during Task Phase (current: ${phase.wireValue}).',
        recoverable: false,
      );
    }
    return null;
  }

  void _emitTeam(TeamEvent event) {
    onTeamEvent?.call(event);
  }

  static String _clip(String raw, int maxChars) {
    final singleLine = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (singleLine.length <= maxChars) {
      return singleLine;
    }
    return '${singleLine.substring(0, maxChars - 3)}...';
  }
}
