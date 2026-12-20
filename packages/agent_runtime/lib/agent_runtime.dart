/// User-space ProcessRunner, LeadAgent loop, and compile-time bootstrap ([D-001], [D-005], [D-022]).
library;

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';

export 'package:agent_domain/agent_domain.dart';
export 'src/actor_session_manager.dart';
export 'src/background_job_scheduler.dart';
export 'src/bootstrap/bootstrap_config.dart';
export 'src/bootstrap/bootstrap_driver_wiring.dart';
export 'src/bootstrap/llm_runtime_factory.dart';
export 'src/bootstrap/session_context_compiler.dart';
export 'src/chat/group_chat_orchestrator.dart';
export 'src/common/drainable_async_queue.dart';
export 'src/common/workspace_scoped_registry.dart';
export 'src/context_inspection_service.dart';
export 'src/growth/growth_status_inspector.dart';
export 'src/growth/retro_job_recovery_service.dart';
export 'src/growth/retro_vcs_integrator.dart';
export 'src/kernel_bootstrap.dart';
export 'src/memory_turn_recorder.dart';
export 'src/model_resolver.dart';
export 'src/persona/persona_consult_runner.dart';
export 'src/persona/persona_directory_router.dart';
export 'src/persona_inspection_service.dart';
export 'src/persona_management_service.dart';
export 'src/process_runner.dart';
export 'src/process_signal_dispatcher.dart';
export 'src/process_syscalls.dart';
export 'src/prompts/agent_prompts.dart';
export 'src/retrospective_runner.dart';
export 'src/runner/agent_loop_events.dart';
export 'src/runner/leading_pass_stream_gate.dart';
export 'src/runner/turn_usage_aggregator.dart';
export 'src/services/service_manifest.dart';
export 'src/services/service_registry.dart';
export 'src/services/system_service.dart';
export 'src/services/tool_call_normalizer.dart';
export 'src/session/chat_workspace_rebind_service.dart';
export 'src/session/session_lifecycle_policy.dart';
export 'src/session/session_snapshot_mapper.dart';
export 'src/shared_board/shared_board_coordinator.dart';
export 'src/shared_board/shared_board_syscalls.dart';
export 'src/skill_usage_tracker_hook.dart';
export 'src/structured_stop_syscalls.dart';
export 'src/sub_agent_worker.dart';
export 'src/syscalls/process_syscall_descriptors.dart';
export 'src/syscalls/service_ipc_syscall_descriptors.dart';
export 'src/syscalls/syscall_access_guard.dart';
export 'src/syscalls/syscall_catalog.dart';
export 'src/trajectory_distiller.dart';
export 'src/worker/child_attempt_launcher.dart';
export 'src/worker/child_ipc_protocol.dart';
export 'src/worker/child_isolate_bootstrap.dart';
export 'src/worker/child_process_timers.dart';
export 'src/worker/isolate_worker_host.dart';
export 'src/worker/retry_budget_policy.dart';
export 'src/worker/supervised_task_runner.dart';
export 'src/worker/worker_ipc_router.dart';
export 'src/worker/worker_signal_controller.dart';

/// Placeholder marker confirming workspace linkage to kernel and drivers.
String agentRuntimeWorkspaceBanner() =>
    'agent_runtime:0.1.0 -> (${agentDriversWorkspaceBanner()}, $agentKernelPackageVersion)';
