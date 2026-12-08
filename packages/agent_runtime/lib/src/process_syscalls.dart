import 'package:agent_kernel/agent_kernel.dart';

import 'worker/isolate_worker_host.dart';

/// Standard mapping from Stage 1 / Stage 2 syscall names to their required [CapRight] ([D-202], [D-213]).
const Map<String, CapRight> defaultSyscallRequiredRights = <String, CapRight>{
  'sys_read_lines': CapRight.read,
  'sys_glob': CapRight.read,
  'sys_grep': CapRight.read,
  'sys_edit_block': CapRight.writeCow,
  'sys_write_file': CapRight.writeCow,
  'sys_jj_status': CapRight.vcsRead,
  'sys_jj_log': CapRight.vcsRead,
  'sys_jj_diff': CapRight.vcsRead,
  'sys_jj_conflicts': CapRight.vcsRead,
  'sys_jj_merge': CapRight.vcsTx,
  'sys_jj_integrate': CapRight.vcsTx,
  'sys_tx_begin': CapRight.vcsTx,
  'sys_tx_describe': CapRight.vcsTx,
  'sys_tx_squash': CapRight.vcsTx,
  'sys_tx_rollback': CapRight.vcsTx,
  'sys_exec': CapRight.exec,
  'sys_llm_chat': CapRight.llmInfer,
  'sys_mem_pagein': CapRight.memManage,
  'sys_spawn': CapRight.procSpawn,
  'sys_wait': CapRight.procSpawn,
  'sys_kill': CapRight.procSpawn,
  'sys_task_stack': CapRight.vcsTx,
  'sys_exit': CapRight.procSelf,
  'sys_send': CapRight.ipc,
  'sys_recv': CapRight.ipc,
  'sys_web_search': CapRight.netRead,
  'sys_web_fetch': CapRight.netRead,
  'sys_skill_list': CapRight.read,
  'sys_skill_read': CapRight.read,
  'sys_request_approval': CapRight.requestApproval,
  'sys_skill_noop': CapRight.skillGrow,
  'sys_skill_create': CapRight.skillGrow,
  'sys_skill_patch': CapRight.skillGrow,
  'sys_skill_consolidate': CapRight.skillGrow,
  'sys_skill_propose_shared': CapRight.skillGrow,
  'sys_memory_journal_append': CapRight.skillGrow,
  'sys_memory_consolidate': CapRight.skillGrow,
  'sys_persona_bootstrap_commit': CapRight.writeCow,
  'sys_request_input': CapRight.llmInfer,
  'sys_report_blocked': CapRight.llmInfer,
  'sys_ask_persona': CapRight.llmInfer,
  'sys_dispatch_card': CapRight.vcsTx,
  'sys_board_transition': CapRight.vcsTx,
  'sys_board_list': CapRight.llmInfer,
  'sys_board_update': CapRight.vcsTx,
  'sys_board_reorder': CapRight.vcsTx,
  'sys_shared_board_list': CapRight.llmInfer,
  'sys_shared_board_read': CapRight.llmInfer,
  'sys_shared_board_write': CapRight.vcsTx,
};

/// Syscalls strictly excluded from group-chat discussion sessions (`contextId == 'chat:group'`)
/// across tool schemas, PCB filtering, and `SyscallGate` registration ([D-1407]).
///
/// Group-chat sessions retain `CapRight.vcsTx` for board and shared-board syscalls while
/// excluding workspace writes, shell execution, raw VCS transactions, child spawning,
/// structured stops, and bootstrap commit.
const Set<String> groupChatDeniedSyscalls = <String>{
  'sys_write_file',
  'sys_edit_block',
  'sys_exec',
  'sys_tx_begin',
  'sys_tx_describe',
  'sys_tx_squash',
  'sys_tx_rollback',
  'sys_jj_merge',
  'sys_jj_integrate',
  'sys_task_stack',
  'sys_spawn',
  'sys_wait',
  'sys_kill',
  'sys_request_input',
  'sys_report_blocked',
  'sys_persona_bootstrap_commit',
};

/// Extended board and shared-board syscalls excluded from read-only consult and Ring 3 sessions ([D-1403], [D-1404]).
const Set<String> _consultAndRing3ExcludedBoardSyscalls = <String>{
  'sys_ask_persona',
  'sys_dispatch_card',
  'sys_board_transition',
  'sys_board_list',
  'sys_board_update',
  'sys_board_reorder',
  'sys_shared_board_list',
  'sys_shared_board_read',
  'sys_shared_board_write',
};

/// Exact 5-tool allowlist permitted for the sterile Ring 3 `WebResearcher` profile ([D-218]).
const Set<String> webResearcherAllowedToolNames = <String>{
  'sys_exit',
  'sys_recv',
  'sys_send',
  'sys_web_fetch',
  'sys_web_search',
};

/// Deterministically filters [allSchemas] to the exact subset callable by [pcb] ([D-213] §4.2, [D-218], [D-219]).
///
/// 1. Excludes any syscall whose required [CapRight] is absent from `pcb.cspace`.
/// 2. Enforces `Workspace ⊕ Net`: excludes `sys_web_search` and `sys_web_fetch` from any
///    process holding `/workspace` or `/skills` mounts, or `read` / `writeCow` / `exec` rights.
/// 3. Excludes `sys_exit` from Ring 2 `LeadAgent` (root-process protection).
/// 4. Excludes `sys_spawn` and `sys_wait` from Ring 3 children (depth-1 lock).
/// 5. Restricts `WebResearcher` strictly to [webResearcherAllowedToolNames] (5 tools).
/// 6. Excludes `sys_skill_list` / `sys_skill_read` when `/skills` is unmounted or has no accessible skills.
/// 7. Returns results sorted lexicographically by tool name for Prefix cache stability.
List<SyscallToolSchema> filterToolSchemasForPcb({
  required ProcessControlBlock pcb,
  required List<SyscallToolSchema> allSchemas,
  Map<String, CapRight>? requiredRightsBySyscall,
  bool alwaysExposeSkillReadTools = false,
  bool isConsultSession = false,
  bool isGroupChatSession = false,
}) {
  final rightsMap = requiredRightsBySyscall ?? defaultSyscallRequiredRights;
  final cspaceRights = pcb.cspace.allRights;
  final hasWorkspaceOrSkillsOrExec = pcb.namespace.isWorkspaceMounted ||
      pcb.namespace.isSkillsMounted ||
      cspaceRights.contains(CapRight.read) ||
      cspaceRights.contains(CapRight.writeCow) ||
      cspaceRights.contains(CapRight.exec);
  final hasAccessibleSkills = pcb.namespace.isSkillsMounted &&
      pcb.namespace.skillsMount!.listAccessibleBy(pcb.cspace, pcb.namespace).isNotEmpty;

  final filtered = <SyscallToolSchema>[];
  final seen = <String>{};

  for (final schema in allSchemas) {
    final name = schema.name;
    if (!seen.add(name)) {
      continue;
    }

    // Short-lived read-only persona consultation session exclusions ([D-909], [D-1403], [D-1404]).
    if (isConsultSession &&
        _consultAndRing3ExcludedBoardSyscalls.contains(name)) {
      continue;
    }

    // Group-chat discussion session exclusions ([D-1407]).
    if (isGroupChatSession && groupChatDeniedSyscalls.contains(name)) {
      continue;
    }

    // Ring 2 parent exclusions (root-process protection).
    if (pcb.ring == ProtectionRing.ring2 && name == 'sys_exit') {
      continue;
    }

    // Workspace ⊕ Net isolation ([D-204] §3.2(1)): deny web tools to any process with workspace/skills/exec.
    if ((name == 'sys_web_search' || name == 'sys_web_fetch') &&
        hasWorkspaceOrSkillsOrExec) {
      continue;
    }

    // On-demand /skills tools: in Mode A only advertised when >= 1 accessible skill exists ([D-219]),
    // while in Mode B/C alwaysExposeSkillReadTools=true keeps them registered even at 0 skills (TA-06, [D-806]).
    if ((name == 'sys_skill_list' || name == 'sys_skill_read') &&
        (!pcb.namespace.isSkillsMounted ||
            (!hasAccessibleSkills && !alwaysExposeSkillReadTools))) {
      continue;
    }

    // Ring 3 child exclusions (depth-1 lock, TTY monopoly, and sterile WebResearcher 5-tool boundary).
    if (pcb.ring == ProtectionRing.ring3) {
      if (name == 'sys_spawn' ||
          name == 'sys_wait' ||
          name == 'sys_kill' ||
          name.startsWith('sys_tx_') ||
          name == 'sys_jj_merge' ||
          name == 'sys_jj_integrate' ||
          name == 'sys_task_stack' ||
          name == 'sys_mcp_list_tools' ||
          name == 'sys_mcp_call' ||
          name == 'sys_persona_bootstrap_commit' ||
          name == 'sys_request_input' ||
          name == 'sys_report_blocked' ||
          _consultAndRing3ExcludedBoardSyscalls.contains(name)) {
        continue;
      }
      if (pcb.profile == ProcessProfileId.webResearcher &&
          !webResearcherAllowedToolNames.contains(name)) {
        continue;
      }
    }

    final reqRight = rightsMap[name];
    if (reqRight != null && !cspaceRights.contains(reqRight)) {
      continue;
    }

    filtered.add(schema);
  }

  filtered.sort((a, b) => a.name.compareTo(b.name));
  return List<SyscallToolSchema>.unmodifiable(filtered);
}

/// Builds the 5 Stage 2 process & IPC [SyscallDefinition]s ([D-202], [D-211], [D-212]).
List<SyscallDefinition> buildProcessSyscallDefinitions({
  required IsolateWorkerHost host,
  required KernelProcessTable processTable,
}) {
  return <SyscallDefinition>[
    SyscallDefinition(
      name: 'sys_spawn',
      requiredRight: CapRight.procSpawn,
      kind: 'other',
      applyIoCap: false,
      validateArgs: _validateSpawnArgs,
      evaluatePolicy: (_, _) async => RingDecision.allow,
      resultSummaryBuilder: (_, result) {
        if (!result.ok || result.value == null) {
          return null;
        }
        final v = result.value!;
        return <String, dynamic>{
          'childPid': v['childPid'],
          'logicalTaskId': v['logicalTaskId'],
          'workspaceName': v['workspaceName'],
          'baseChangeId': v['baseChangeId'],
          'workingChangeId': v['workingChangeId'],
        };
      },
      handler: (exec) => SyscallArgsReader.runHandler<Map<String, dynamic>>(
        exec.args,
        (reader) async {
          final specResult = _parseSpawnSpec(reader);
          if (!specResult.ok) {
            return SyscallResult<Map<String, dynamic>>.failure(
              specResult.error!,
            );
          }
          final maxTotalSyscalls = reader.optionalInt(
            'maxTotalSyscalls',
            min: 1,
            reason: 'INVALID_QUOTA_ARG',
          );
          return host.spawnChild(
            exec,
            specResult.value!,
            maxTotalSyscalls: maxTotalSyscalls,
          );
        },
      ),
    ),
    SyscallDefinition(
      name: 'sys_wait',
      requiredRight: CapRight.procSpawn,
      kind: 'other',
      applyIoCap: true,
      cappedTextFields: const <String>['summary'],
      validateArgs: _validateWaitArgs,
      evaluatePolicy: (_, _) async => RingDecision.allow,
      resultSummaryBuilder: (_, result) {
        if (!result.ok || result.value == null) {
          return null;
        }
        final children = result.value!['children'];
        if (children is! List) {
          return null;
        }
        final pids = <Object?>[];
        final taskIds = <Object?>[];
        for (final entry in children) {
          if (entry is Map) {
            pids.add(entry['pid']);
            taskIds.add(entry['logicalTaskId']);
          }
        }
        final running = result.value!['running'];
        final runningPids = <Object?>[];
        if (running is List) {
          for (final entry in running) {
            if (entry is Map) {
              runningPids.add(entry['pid']);
            }
          }
        }
        return <String, dynamic>{
          'childCount': children.length,
          'pids': pids,
          'logicalTaskIds': taskIds,
          'timedOut': result.value!['timedOut'] == true,
          'runningCount': running is List ? running.length : 0,
          'runningPids': runningPids,
        };
      },
      handler: (exec) => SyscallArgsReader.runHandler<Map<String, dynamic>>(
        exec.args,
        (reader) {
          final rawPids = reader.raw['pids'] as List<dynamic>?;
          final pids =
              rawPids?.map((e) => (e as num).toInt()).toList(growable: false);
          final timeoutMs = reader.optionalInt(
                'timeoutMs',
                min: 1,
                max: 600000,
                defaultValue: 120000,
              ) ??
              120000;
          return host.waitForChildren(
            exec,
            pids: pids,
            timeoutMs: timeoutMs,
          );
        },
      ),
    ),
    SyscallDefinition(
      name: 'sys_exit',
      requiredRight: CapRight.procSelf,
      kind: 'other',
      applyIoCap: false,
      validateArgs: _validateExitArgs,
      evaluatePolicy: (_, _) async => RingDecision.allow,
      handler: (exec) => SyscallArgsReader.runHandler<Map<String, dynamic>>(
        exec.args,
        (reader) {
          final exitCode = reader.optionalInt('exitCode', defaultValue: 0) ?? 0;
          final summary = reader.optionalString('summary', trim: false) ?? '';
          return host.handleChildExit(
            exec,
            exitCode: exitCode,
            summary: summary,
          );
        },
      ),
    ),
    SyscallDefinition(
      name: 'sys_send',
      requiredRight: CapRight.ipc,
      kind: 'other',
      applyIoCap: false,
      validateArgs: _validateSendArgs,
      evaluatePolicy: (_, _) async => RingDecision.allow,
      handler: (exec) => SyscallArgsReader.runHandler<Map<String, dynamic>>(
        exec.args,
        (reader) async {
          final sender = exec.pcb;
          final toPid = reader.requireInt('toPid', min: 1);
          final payload = exec.args['payload'] as Object;
          final schemaType = reader.optionalString(
            'schemaType',
            trim: true,
            emptyAsNull: true,
          );
          final effectiveSchemaType = schemaType ?? 'message';

        final target = processTable.getProcess(toPid);
        if (target == null) {
          return SyscallResult<Map<String, dynamic>>.failure(
            SyscallError(
              code: SyscallErrorCode.eperm,
              reason: 'IPC_TARGET_FORBIDDEN',
              message: 'Target process $toPid does not exist or is not reachable.',
              recoverable: true,
            ),
          );
        }

        // Strict parent-child topology enforcement ([D-212] §3.3).
        final bool isParentToOwnChild =
            sender.pid == 1 && target.parentPid == sender.pid;
        final bool isChildToOwnParent =
            sender.ring == ProtectionRing.ring3 &&
            sender.parentPid != null &&
            toPid == sender.parentPid;

        if (!isParentToOwnChild && !isChildToOwnParent) {
          return SyscallResult<Map<String, dynamic>>.failure(
            SyscallError(
              code: SyscallErrorCode.eperm,
              reason: 'IPC_TARGET_FORBIDDEN',
              message:
                  'IPC from pid=${sender.pid} to pid=$toPid is forbidden (only parent<->own-child messaging is permitted).',
              recoverable: true,
            ),
          );
        }

        if (target.state == ProcessState.terminated) {
          return SyscallResult<Map<String, dynamic>>.failure(
            SyscallError(
              code: SyscallErrorCode.enoent,
              reason: 'PROCESS_TERMINATED',
              message:
                  'Cannot send IPC message to terminated process pid=$toPid.',
              recoverable: true,
            ),
          );
        }

        final enqRes = target.mailbox.enqueueData(
          fromPid: sender.pid,
          toPid: toPid,
          payload: payload,
          schemaType: effectiveSchemaType,
        );
        if (!enqRes.ok) {
          return SyscallResult<Map<String, dynamic>>.failure(enqRes.error!);
        }

        final env = enqRes.value!;
        return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
          'msgId': env.msgId,
          'fromPid': env.fromPid,
          'toPid': env.toPid,
          'schemaType': env.schemaType,
          'queuedCount': target.mailbox.dataLength,
        });
      }),
    ),
    SyscallDefinition(
      name: 'sys_recv',
      requiredRight: CapRight.ipc,
      kind: 'other',
      applyIoCap: false,
      validateArgs: _validateRecvArgs,
      evaluatePolicy: (_, _) async => RingDecision.allow,
      handler: (exec) => SyscallArgsReader.runHandler<Map<String, dynamic>>(
        exec.args,
        (reader) async {
          final maxMessages = reader.optionalInt(
                'maxMessages',
                min: 1,
                max: 32,
                defaultValue: 8,
              ) ??
              8;
          final waitTimeoutMs = reader.optionalInt(
                'waitTimeoutMs',
                min: 0,
                max: 30000,
                defaultValue: 0,
              ) ??
              0;

          final messages = await exec.pcb.mailbox.receiveData(
            maxCount: maxMessages,
            waitTimeout: Duration(milliseconds: waitTimeoutMs),
            cancelToken: exec.context.cancelToken,
          );

          return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
            'messages': messages.map((m) => m.toJson()).toList(growable: false),
            'remainingCount': exec.pcb.mailbox.dataLength,
          });
        },
      ),
    ),
    SyscallDefinition(
      name: 'sys_kill',
      requiredRight: CapRight.procSpawn,
      kind: 'other',
      applyIoCap: false,
      validateArgs: _validateKillArgs,
      evaluatePolicy: (_, _) async => RingDecision.allow,
      resultSummaryBuilder: (_, result) {
        if (!result.ok || result.value == null) {
          return null;
        }
        final v = result.value!;
        return <String, dynamic>{
          'targetPid': v['targetPid'],
          'signal': v['signal'],
          'resultingState': v['state'],
        };
      },
      handler: (exec) => SyscallArgsReader.runHandler<Map<String, dynamic>>(
        exec.args,
        (reader) {
          final signal = reader.requireEnum<ProcessSignalKind>(
            'signal',
            ProcessSignalKind.values,
            (s) => s.wireValue,
            reason: 'INVALID_SIGNAL',
          );
          final pid = reader.optionalInt('pid', min: 1);
          final logicalTaskId = reader.optionalString(
            'logicalTaskId',
            trim: true,
            emptyAsNull: true,
          );
          final constraintMessage = reader.optionalString(
            'constraintMessage',
            trim: false,
          );
          return host.handleSysKill(
            exec,
            pid: pid,
            logicalTaskId: logicalTaskId,
            signal: signal,
            constraintMessage: constraintMessage,
          );
        },
      ),
    ),
  ];
}

/// Canonical tool schemas for `sys_spawn`, `sys_wait`, `sys_exit`, `sys_send`, and `sys_recv` ([D-202], [D-211], [D-212]).
List<SyscallToolSchema> buildProcessToolSchemas() {
  return <SyscallToolSchema>[
    SyscallToolSchema(
      name: 'sys_spawn',
      description:
          'Spawn a sandboxed Ring 3 sub-agent Isolate (explorer, web_researcher, workspace_worker, or conflict_resolver) with attenuated capabilities and donated quota.',
      parametersJsonSchema: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'profile': <String, dynamic>{
            'type': 'string',
            'enum': <String>[
              'explorer',
              'web_researcher',
              'workspace_worker',
              'conflict_resolver',
            ],
            'description':
                'Sandbox profile: "explorer" (read-only /workspace), "web_researcher" (sterile public web), "workspace_worker" (isolated jj workspace editing & allowlisted sys_exec commands), or "conflict_resolver" (isolated jj conflict resolution).',
          },
          'taskPrompt': <String, dynamic>{
            'type': 'string',
            'description':
                'Clear, self-contained task description and desired concise output format for the child agent.',
          },
          'name': <String, dynamic>{
            'type': 'string',
            'description': 'Optional human-readable identifier for the child process.',
          },
          'baseChangeId': <String, dynamic>{
            'type': 'string',
            'description':
                'Optional Jujutsu Change ID / revision to branch the isolated workspace from (defaults to LeadAgent working change).',
          },
          'logicalTaskId': <String, dynamic>{
            'type': 'string',
            'description':
                'Optional logical task identifier for tracking across retries.',
          },
          'model': <String, dynamic>{
            'type': 'string',
            'description':
                'Optional "<providerId>/<modelName>" override for the child; defaults to parent current turn model.',
          },
          'reasoningEffort': <String, dynamic>{
            'type': 'string',
            'enum': <String>[
              'default',
              'off',
              'minimal',
              'low',
              'medium',
              'high',
              'xhigh',
              'max',
            ],
            'description':
                'Optional reasoning effort override for the child (omit to inherit parent turn effort; "default" clears to provider default).',
          },
          'allowedSubpaths': <String, dynamic>{
            'type': 'array',
            'items': <String, dynamic>{'type': 'string'},
            'description':
                'Optional /workspace subpaths permitted for explorer (e.g., ["/workspace/packages/agent_kernel"]).',
          },
          'maxTotalTokens': <String, dynamic>{
            'type': 'integer',
            'description': 'Optional token budget donated to the child process.',
          },
          'maxCostMicroUsd': <String, dynamic>{
            'type': 'integer',
            'description': 'Optional cost budget (micro-USD) donated to the child.',
          },
          'maxWallTimeMs': <String, dynamic>{
            'type': 'integer',
            'description': 'Wall-clock time limit in ms (default 600000, max 3600000).',
          },
          'maxSteps': <String, dynamic>{
            'type': 'integer',
            'description': 'Maximum ReAct steps for the child (default 32, max 128).',
          },
          'heartbeatTimeoutMs': <String, dynamic>{
            'type': 'integer',
            'description':
                'No-progress heartbeat stall timeout in ms (default 300000, max 600000; paused during SIGSTOP and waitingApproval).',
          },
          'requestedRights': <String, dynamic>{
            'type': 'array',
            'items': <String, dynamic>{'type': 'string'},
            'description':
                'Optional further subset of CapRight names to attenuate within the profile.',
          },
          'allowUserApproval': <String, dynamic>{
            'type': 'boolean',
            'description':
                'Optional opt-in for CapRight.requestApproval on workspace_worker or conflict_resolver (defaults to .agent_os/exec_policy.json or false; forbidden for explorer and web_researcher).',
          },
          'supervision': <String, dynamic>{
            'type': 'object',
            'description':
                'Optional Supervisor automatic recovery policy ({restart: "never"|"on_failure", maxRetries: 0..3, fallbackModel: "<provider>/<model>"}).',
            'properties': <String, dynamic>{
              'restart': <String, dynamic>{
                'type': 'string',
                'enum': <String>['never', 'on_failure'],
              },
              'maxRetries': <String, dynamic>{
                'type': 'integer',
                'minimum': 0,
                'maximum': 3,
              },
              'fallbackModel': <String, dynamic>{
                'type': 'string',
              },
            },
          },
        },
        'required': <String>['profile', 'taskPrompt'],
      },
    ),
    SyscallToolSchema(
      name: 'sys_wait',
      description:
          'Wait for spawned Ring 3 child processes to finish and collect their concise exit summaries without importing raw child context. Non-destructive on timeout: unfinished children continue running and are returned with live heartbeat snapshots in "running" alongside "timedOut": true so you can re-wait or send sys_kill.',
      parametersJsonSchema: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'pids': <String, dynamic>{
            'type': 'array',
            'items': <String, dynamic>{'type': 'integer'},
            'description':
                'Optional list of child PIDs to wait on; omit to wait for all unreaped children.',
          },
          'timeoutMs': <String, dynamic>{
            'type': 'integer',
            'description': 'Maximum wait time in ms (default 120000, max 600000).',
          },
        },
      },
    ),
    SyscallToolSchema(
      name: 'sys_exit',
      description:
          'Terminate the current Ring 3 child process and return a concise summary to the parent LeadAgent.',
      parametersJsonSchema: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'exitCode': <String, dynamic>{
            'type': 'integer',
            'description': '0 for success, non-zero for failure (default 0).',
          },
          'summary': <String, dynamic>{
            'type': 'string',
            'description': 'Concise final findings summary returned to parent.',
          },
        },
        'required': <String>['summary'],
      },
    ),
    SyscallToolSchema(
      name: 'sys_send',
      description:
          'Send a bounded structured IPC message (<= 64 KiB) between parent and its own child process.',
      parametersJsonSchema: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'toPid': <String, dynamic>{
            'type': 'integer',
            'description': 'Recipient PID (must be parent or own active child).',
          },
          'payload': <String, dynamic>{
            'description': 'JSON object or string payload (max 64 KiB UTF-8).',
          },
          'schemaType': <String, dynamic>{
            'type': 'string',
            'description': 'Optional message schema tag (default "message").',
          },
        },
        'required': <String>['toPid', 'payload'],
      },
    ),
    SyscallToolSchema(
      name: 'sys_recv',
      description:
          'Dequeue pending IPC messages from the current process BoundedMailbox.',
      parametersJsonSchema: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'maxMessages': <String, dynamic>{
            'type': 'integer',
            'description': 'Maximum messages to dequeue (default 8, max 32).',
          },
          'waitTimeoutMs': <String, dynamic>{
            'type': 'integer',
            'description':
                'Optional wait timeout in ms when empty (default 0 = non-blocking, max 30000).',
          },
        },
      },
    ),
    SyscallToolSchema(
      name: 'sys_kill',
      description:
          'Send a control signal (SIGSTOP, SIGCONT, or SIGKILL) to an active Ring 3 child process.',
      parametersJsonSchema: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'pid': <String, dynamic>{
            'type': 'integer',
            'description': 'Target child PID (mutually optional with logicalTaskId).',
          },
          'logicalTaskId': <String, dynamic>{
            'type': 'string',
            'description': 'Target logicalTaskId across Supervisor retries.',
          },
          'signal': <String, dynamic>{
            'type': 'string',
            'enum': <String>['SIGSTOP', 'SIGCONT', 'SIGKILL'],
            'description': 'Signal to deliver: SIGSTOP, SIGCONT, or SIGKILL.',
          },
          'constraintMessage': <String, dynamic>{
            'type': 'string',
            'description':
                'Optional runtime policy constraint injected on SIGCONT.',
          },
        },
        'required': <String>['signal'],
      },
    ),
    SyscallToolSchema(
      name: 'sys_request_approval',
      description:
          'Pre-validate a target syscall and arguments (Stage 1..3.5 & policy/hard-guards) and request user approval to obtain a one-time approval ticket bound to (pid, syscall, normalizedArgs).',
      parametersJsonSchema: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'syscall': <String, dynamic>{
            'type': 'string',
            'description':
                'Target syscall name to pre-validate and request approval for (e.g., "sys_exec").',
          },
          'args': <String, dynamic>{
            'type': 'object',
            'description':
                'Target syscall arguments object to pre-validate and bind to the one-time approval ticket.',
          },
          'reason': <String, dynamic>{
            'type': 'string',
            'description':
                'Optional concise explanation shown to the user justifying why approval is needed.',
          },
        },
        'required': <String>['syscall'],
      },
    ),
  ];
}

SyscallError? _validateSpawnArgs(Map<String, dynamic> args) {
  return SyscallArgsReader.validate(args, (reader) {
    reader.requireEnum<ProcessProfileId>(
      'profile',
      ProcessProfileId.values,
      (p) => p.wireValue,
      reason: 'INVALID_PROFILE',
      message:
          'Argument "profile" must be one of: explorer, web_researcher, workspace_worker, conflict_resolver.',
    );

    final baseChangeId = reader.optionalString(
      'baseChangeId',
      trim: true,
      reason: 'INVALID_REVISION',
      message:
          'Argument "baseChangeId" must be a non-empty non-flag revision string.',
    );
    if (baseChangeId != null &&
        (baseChangeId.isEmpty || baseChangeId.startsWith('-'))) {
      throw const SyscallArgValidationException(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_REVISION',
          message:
              'Argument "baseChangeId" must be a non-empty non-flag revision string.',
          recoverable: true,
        ),
      );
    }

    final logicalTaskId = reader.optionalString(
      'logicalTaskId',
      trim: true,
      message: 'Argument "logicalTaskId" must be a non-empty string.',
    );
    if (logicalTaskId != null && logicalTaskId.isEmpty) {
      throw const SyscallArgValidationException(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_ARGS',
          message: 'Argument "logicalTaskId" must be a non-empty string.',
          recoverable: true,
        ),
      );
    }

    reader.requireString(
      'taskPrompt',
      reason: 'INVALID_TASK_PROMPT',
      message: 'Argument "taskPrompt" must be a non-empty string.',
    );
    reader.optionalString(
      'name',
      trim: false,
      message: 'Argument "name" must be a string.',
    );

    final model = reader.optionalString(
      'model',
      trim: true,
      reason: 'INVALID_MODEL',
      message:
          'Argument "model" must be a non-empty "<providerId>/<modelName>" string.',
    );
    if (model != null) {
      if (model.isEmpty) {
        throw const SyscallArgValidationException(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_MODEL',
            message:
                'Argument "model" must be a non-empty "<providerId>/<modelName>" string.',
            recoverable: true,
          ),
        );
      }
      final parsed = ModelIdentifier.parse(model);
      if (!parsed.ok) {
        throw SyscallArgValidationException(parsed.error!);
      }
    }

    final reasoningEffort = args['reasoningEffort'];
    if (reasoningEffort != null) {
      final parsedEffort = ReasoningEffort.parseOptional(
        reasoningEffort,
        fieldName: 'reasoningEffort',
      );
      if (!parsedEffort.ok) {
        throw SyscallArgValidationException(parsedEffort.error!);
      }
    }

    reader.optionalStringList(
      'allowedSubpaths',
      reason: 'INVALID_ALLOWED_SUBPATHS',
      message: 'Argument "allowedSubpaths" must be a list of strings.',
    );
    reader.optionalInt(
      'maxTotalTokens',
      min: 1,
      reason: 'INVALID_QUOTA_ARG',
      message: 'Argument "maxTotalTokens" must be a positive integer.',
    );
    reader.optionalInt(
      'maxCostMicroUsd',
      min: 0,
      reason: 'INVALID_QUOTA_ARG',
      message: 'Argument "maxCostMicroUsd" must be a non-negative integer.',
    );
    reader.optionalInt(
      'maxWallTimeMs',
      min: 1,
      max: SpawnSpec.maxAllowedWallTimeMs,
      reason: 'INVALID_QUOTA_ARG',
      message:
          'Argument "maxWallTimeMs" must be an integer between 1 and ${SpawnSpec.maxAllowedWallTimeMs}.',
    );
    reader.optionalInt(
      'maxSteps',
      min: 1,
      max: SpawnSpec.maxAllowedSteps,
      message:
          'Argument "maxSteps" must be an integer between 1 and ${SpawnSpec.maxAllowedSteps}.',
    );
    reader.optionalInt(
      'heartbeatTimeoutMs',
      min: 1,
      max: SpawnSpec.maxAllowedHeartbeatTimeoutMs,
      reason: 'INVALID_QUOTA_ARG',
      message:
          'Argument "heartbeatTimeoutMs" must be an integer between 1 and ${SpawnSpec.maxAllowedHeartbeatTimeoutMs}.',
    );
    reader.optionalInt(
      'maxTotalSyscalls',
      min: 1,
      reason: 'INVALID_QUOTA_ARG',
      message: 'Argument "maxTotalSyscalls" must be a positive integer.',
    );

    final requestedRights = reader.optionalStringList(
      'requestedRights',
      reason: 'INVALID_REQUESTED_RIGHTS',
      message: 'Argument "requestedRights" must be a list of CapRight names.',
    );
    if (requestedRights != null) {
      for (final rawRight in requestedRights) {
        if (tryParseEnumByWire<CapRight>(
              CapRight.values,
              rawRight,
              (r) => r.name,
              caseSensitive: true,
            ) ==
            null) {
          throw SyscallArgValidationException(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'UNKNOWN_CAP_RIGHT',
              message: 'Unknown CapRight "$rawRight" in requestedRights.',
              recoverable: true,
            ),
          );
        }
      }
    }

    final allowUserApproval = args.containsKey('allowUserApproval') &&
            args['allowUserApproval'] != null
        ? reader.requireBool(
            'allowUserApproval',
            message: 'Argument "allowUserApproval" must be a boolean.',
          )
        : null;
    if (allowUserApproval == false &&
        requestedRights != null &&
        requestedRights.contains(CapRight.requestApproval.name)) {
      throw const SyscallArgValidationException(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'CONFLICTING_APPROVAL_ARGS',
          message:
              'Cannot specify allowUserApproval: false together with requestedRights containing "requestApproval".',
          recoverable: true,
        ),
      );
    }

    final supervision = reader.optionalMap(
      'supervision',
      reason: 'INVALID_SUPERVISION_POLICY',
      message: 'Argument "supervision" must be a JSON object.',
    );
    if (supervision != null) {
      final supReader = SyscallArgsReader(supervision);
      supReader.optionalEnum<RestartStrategy>(
        'restart',
        RestartStrategy.values,
        (r) => r.wireValue,
        reason: 'INVALID_SUPERVISION_POLICY',
        message: 'supervision.restart must be "never" or "on_failure".',
      );
      supReader.optionalInt(
        'maxRetries',
        min: 0,
        max: SupervisionPolicy.maxAllowedRetries,
        reason: 'INVALID_SUPERVISION_POLICY',
        message:
            'supervision.maxRetries must be an integer between 0 and ${SupervisionPolicy.maxAllowedRetries}.',
      );
      final fallbackModel = supReader.optionalString(
        'fallbackModel',
        trim: true,
        reason: 'INVALID_MODEL',
        message:
            'supervision.fallbackModel must be a non-empty "<providerId>/<modelName>" string.',
      );
      if (fallbackModel != null) {
        if (fallbackModel.isEmpty) {
          throw const SyscallArgValidationException(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_MODEL',
              message:
                  'supervision.fallbackModel must be a non-empty "<providerId>/<modelName>" string.',
              recoverable: true,
            ),
          );
        }
        final parsedFallback = ModelIdentifier.parse(fallbackModel);
        if (!parsedFallback.ok) {
          throw SyscallArgValidationException(parsedFallback.error!);
        }
      }
    }
  });
}

SyscallResult<SpawnSpec> _parseSpawnSpec(SyscallArgsReader reader) {
  final profile = reader.requireEnum<ProcessProfileId>(
    'profile',
    ProcessProfileId.values,
    (p) => p.wireValue,
    reason: 'INVALID_PROFILE',
  );
  final rawSubpaths = reader.optionalStringList(
    'allowedSubpaths',
    reason: 'INVALID_ALLOWED_SUBPATHS',
  );
  final rawRights = reader.optionalStringList(
    'requestedRights',
    reason: 'INVALID_REQUESTED_RIGHTS',
  );
  Set<CapRight>? requestedRights;
  if (rawRights != null) {
    requestedRights = <CapRight>{
      for (final name in rawRights)
        CapRight.values.firstWhere((r) => r.name == name),
    };
  }

  SupervisionPolicy? supervision;
  final rawSupervision = reader.optionalMap(
    'supervision',
    reason: 'INVALID_SUPERVISION_POLICY',
  );
  if (rawSupervision != null) {
    final supReader = SyscallArgsReader(rawSupervision);
    final restart = supReader.optionalEnum<RestartStrategy>(
          'restart',
          RestartStrategy.values,
          (r) => r.wireValue,
          defaultValue: RestartStrategy.never,
          reason: 'INVALID_SUPERVISION_POLICY',
        ) ??
        RestartStrategy.never;
    final maxRetries = supReader.optionalInt(
          'maxRetries',
          min: 0,
          max: SupervisionPolicy.maxAllowedRetries,
          defaultValue: 0,
          reason: 'INVALID_SUPERVISION_POLICY',
        ) ??
        0;
    final fallbackRaw = supReader.optionalString(
      'fallbackModel',
      trim: true,
      emptyAsNull: true,
      reason: 'INVALID_MODEL',
    );
    supervision = SupervisionPolicy(
      restart: restart,
      maxRetries: maxRetries,
      fallbackModel: fallbackRaw,
    );
  }

  final parsedEffort = ReasoningEffort.parseOptional(
    reader.raw['reasoningEffort'],
    fieldName: 'reasoningEffort',
  );
  if (!parsedEffort.ok) {
    return SyscallResult<SpawnSpec>.failure(parsedEffort.error!);
  }

  final bool? allowUserApproval =
      reader.containsKey('allowUserApproval') &&
              reader.raw['allowUserApproval'] != null
          ? reader.requireBool('allowUserApproval')
          : null;

  return SyscallResult<SpawnSpec>.success(
    SpawnSpec(
      profile: profile,
      taskPrompt: reader.requireString(
        'taskPrompt',
        reason: 'INVALID_TASK_PROMPT',
      ),
      name: reader.optionalString('name', trim: false),
      model: reader.optionalString('model', trim: false, reason: 'INVALID_MODEL'),
      reasoningEffort: parsedEffort.value!.effort,
      reasoningEffortExplicitDefault: parsedEffort.value!.isExplicitDefault,
      allowedSubpaths: rawSubpaths,
      maxTotalTokens: reader.optionalInt(
        'maxTotalTokens',
        min: 1,
        reason: 'INVALID_QUOTA_ARG',
      ),
      maxCostMicroUsd: reader.optionalInt(
        'maxCostMicroUsd',
        min: 0,
        reason: 'INVALID_QUOTA_ARG',
      ),
      maxWallTimeMs: reader.optionalInt(
            'maxWallTimeMs',
            min: 1,
            max: SpawnSpec.maxAllowedWallTimeMs,
            defaultValue: SpawnSpec.defaultMaxWallTimeMs,
            reason: 'INVALID_QUOTA_ARG',
          ) ??
          SpawnSpec.defaultMaxWallTimeMs,
      maxSteps: reader.optionalInt(
            'maxSteps',
            min: 1,
            max: SpawnSpec.maxAllowedSteps,
            defaultValue: SpawnSpec.defaultMaxSteps,
          ) ??
          SpawnSpec.defaultMaxSteps,
      heartbeatTimeoutMs: reader.optionalInt(
            'heartbeatTimeoutMs',
            min: 1,
            max: SpawnSpec.maxAllowedHeartbeatTimeoutMs,
            defaultValue: SpawnSpec.defaultHeartbeatTimeoutMs,
            reason: 'INVALID_QUOTA_ARG',
          ) ??
          SpawnSpec.defaultHeartbeatTimeoutMs,
      requestedRights: requestedRights,
      allowUserApproval: allowUserApproval,
      baseChangeId: reader.optionalString(
        'baseChangeId',
        trim: true,
        reason: 'INVALID_REVISION',
      ),
      logicalTaskId: reader.optionalString('logicalTaskId', trim: true),
      supervision: supervision,
    ),
  );
}

SyscallError? _validateKillArgs(Map<String, dynamic> args) {
  return SyscallArgsReader.validate(args, (reader) {
    reader.requireEnum<ProcessSignalKind>(
      'signal',
      ProcessSignalKind.values,
      (s) => s.wireValue,
      reason: 'INVALID_SIGNAL',
      message: 'Argument "signal" must be one of: SIGSTOP, SIGCONT, SIGKILL.',
    );
    final pid = reader.optionalInt(
      'pid',
      min: 1,
      message: 'Argument "pid" must be a positive integer PID.',
    );
    final logicalTaskId = reader.optionalString(
      'logicalTaskId',
      trim: true,
      message: 'Argument "logicalTaskId" must be a non-empty string.',
    );
    if (logicalTaskId != null && logicalTaskId.isEmpty) {
      throw const SyscallArgValidationException(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_ARGS',
          message: 'Argument "logicalTaskId" must be a non-empty string.',
          recoverable: true,
        ),
      );
    }
    if (pid == null && logicalTaskId == null) {
      throw const SyscallArgValidationException(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'MISSING_SIGNAL_TARGET',
          message: 'Either "pid" or "logicalTaskId" must be provided.',
          recoverable: true,
        ),
      );
    }
    reader.optionalString(
      'constraintMessage',
      trim: false,
      message: 'Argument "constraintMessage" must be a string.',
    );
  });
}

SyscallError? _validateWaitArgs(Map<String, dynamic> args) {
  return SyscallArgsReader.validate(args, (reader) {
    final pids = args['pids'];
    if (pids != null) {
      if (pids is! List || pids.any((e) => e is! int || e <= 0)) {
        throw const SyscallArgValidationException(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message: 'Argument "pids" must be a list of positive integer PIDs.',
            recoverable: true,
          ),
        );
      }
    }
    reader.optionalInt(
      'timeoutMs',
      min: 1,
      max: 600000,
      message: 'Argument "timeoutMs" must be an integer between 1 and 600000.',
    );
  });
}

SyscallError? _validateExitArgs(Map<String, dynamic> args) {
  return SyscallArgsReader.validate(args, (reader) {
    reader.optionalInt(
      'exitCode',
      message: 'Argument "exitCode" must be an integer.',
    );
    reader.optionalString(
      'summary',
      trim: false,
      message: 'Argument "summary" must be a string.',
    );
  });
}

SyscallError? _validateSendArgs(Map<String, dynamic> args) {
  return SyscallArgsReader.validate(args, (reader) {
    reader.requireInt(
      'toPid',
      min: 1,
      message: 'Argument "toPid" must be a positive integer PID.',
    );
    final payload = args['payload'];
    if (payload == null || (payload is! String && payload is! Map)) {
      throw const SyscallArgValidationException(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_IPC_PAYLOAD',
          message: 'Argument "payload" must be a String or JSON object.',
          recoverable: true,
        ),
      );
    }
    reader.optionalString(
      'schemaType',
      trim: false,
      message: 'Argument "schemaType" must be a string.',
    );
  });
}

SyscallError? _validateRecvArgs(Map<String, dynamic> args) {
  return SyscallArgsReader.validate(args, (reader) {
    reader.optionalInt(
      'maxMessages',
      min: 1,
      max: 32,
      message: 'Argument "maxMessages" must be an integer between 1 and 32.',
    );
    reader.optionalInt(
      'waitTimeoutMs',
      min: 0,
      max: 30000,
      message:
          'Argument "waitTimeoutMs" must be an integer between 0 and 30000.',
    );
  });
}
