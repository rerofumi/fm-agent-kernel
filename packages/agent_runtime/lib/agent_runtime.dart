/// User-space ProcessRunner, LeadAgent loop, and compile-time bootstrap ([D-001], [D-005], [D-022]).
library;

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';

export 'package:agent_domain/agent_domain.dart';
export 'src/actor_session_manager.dart';
export 'src/background_job_scheduler.dart';
export 'src/board/board_coordinator.dart';
export 'src/board/board_event_bus_runner.dart';
export 'src/board/board_learning_hooks.dart';
export 'src/board/board_mainline_integrator.dart';
export 'src/board/persona_board_syscalls.dart';
export 'src/board/plan_status_mainline_finalizer.dart';
export 'src/board/shared_board_coordinator.dart';
export 'src/board/shared_board_syscalls.dart';
export 'src/board/task_decomposition_service.dart';
export 'src/board/workspace_task_ledger.dart';
export 'src/bootstrap/bootstrap_config.dart';
export 'src/bootstrap/llm_runtime_factory.dart';
export 'src/bootstrap/session_context_compiler.dart';
export 'src/chat/chat_notification_bridge.dart';
export 'src/chat/group_chat_orchestrator.dart';
export 'src/context_inspection_service.dart';
export 'src/kernel_bootstrap.dart';
export 'src/memory_turn_recorder.dart';
export 'src/model_resolver.dart';
export 'src/persona_inspection_service.dart';
export 'src/persona_management_service.dart';
export 'src/process_runner.dart';
export 'src/process_signal_dispatcher.dart';
export 'src/process_syscalls.dart';
export 'src/prompts/agent_prompts.dart';
export 'src/retrospective_runner.dart';
export 'src/skill_usage_tracker_hook.dart';
export 'src/stacked_task_manager.dart';
export 'src/structured_stop_syscalls.dart';
export 'src/sub_agent_worker.dart';
export 'src/task_bound_turn_runner.dart';
export 'src/trajectory_distiller.dart';
export 'src/worker/child_ipc_protocol.dart';
export 'src/worker/child_isolate_bootstrap.dart';
export 'src/worker/child_process_timers.dart';
export 'src/worker/isolate_worker_host.dart';
export 'src/worker/supervised_task_runner.dart';

/// Placeholder marker confirming workspace linkage to kernel and drivers.
String agentRuntimeWorkspaceBanner() =>
    'agent_runtime:0.1.0 -> (${agentDriversWorkspaceBanner()}, $agentKernelPackageVersion)';
