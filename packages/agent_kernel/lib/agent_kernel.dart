/// Ring 0 TCB kernel library for FM Agent OS ([D-001]..[D-008], [D-010], [D-011], [D-017], [D-020]).
library;

export 'package:agent_wire/agent_wire.dart'
    show McpEnvVar, McpServerSpec, SecretRedactor;
export 'src/approval_gate.dart';
export 'src/approval_ticket_syscalls.dart';
export 'src/audit_logger.dart';
export 'src/cancellation.dart';
export 'src/capability.dart';
export 'src/context_memory.dart';
export 'src/execution_priority.dart';
export 'src/io_payload_capper.dart';
export 'src/json_map_reader.dart';
export 'src/llm_driver.dart';
export 'src/mailbox.dart';
export 'src/mcp_contract.dart';
export 'src/memory/context_pager.dart';
export 'src/memory/dirty_page_swapper.dart';
export 'src/memory/media_types.dart';
export 'src/memory/page_types.dart';
export 'src/memory/token_estimator.dart';
export 'src/pcb.dart';
export 'src/process_profile.dart';
export 'src/prompt_cache_miss_monitor.dart';
export 'src/quota.dart';
export 'src/reasoning_effort.dart';
export 'src/service_ipc_contracts.dart';
export 'src/skill_registry.dart';
export 'src/supervision.dart';
export 'src/syscall_error.dart';
export 'src/syscall_gate.dart';
export 'src/syscall_hook.dart';
export 'src/vfs_namespace.dart';
export 'src/web_driver.dart';

/// Package version marker.
const String agentKernelPackageVersion = '0.1.0';
