/// User-space ProcessRunner, LeadAgent loop, and compile-time bootstrap ([D-001], [D-005], [D-022]).
library;

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';

export 'src/actor_session_manager.dart';
export 'src/background_job_scheduler.dart';
export 'src/board_coordinator.dart';
export 'src/child_isolate_bootstrap.dart';
export 'src/context_inspection_service.dart';
export 'src/isolate_worker_host.dart';
export 'src/kernel_bootstrap.dart';
export 'src/persona_board_syscalls.dart';
export 'src/process_runner.dart';
export 'src/process_syscalls.dart';
export 'src/prompts/agent_prompts.dart';
export 'src/retrospective_runner.dart';
export 'src/skill_usage_tracker_hook.dart';
export 'src/stacked_task_manager.dart';
export 'src/structured_stop_syscalls.dart';
export 'src/sub_agent_worker.dart';
export 'src/trajectory_distiller.dart';

/// Placeholder marker confirming workspace linkage to kernel and drivers.
String agentRuntimeWorkspaceBanner() =>
    'agent_runtime:0.1.0 -> (${agentDriversWorkspaceBanner()}, $agentKernelPackageVersion)';
