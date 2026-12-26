/// Concrete I/O, persistent board, VCS (jj), LLM, skill growth, and Win32 Job Object drivers for FM Agent OS ([D-001], [D-022], [D-901]).
library;

import 'package:agent_kernel/agent_kernel.dart';

export 'package:agent_domain/agent_domain.dart';
export 'fs_jj_drivers.dart';
export 'llm_drivers.dart';
export 'mcp_drivers.dart';
export 'skill_drivers.dart';
export 'src/audit/file_audit_log_sink.dart';
export 'src/audit/file_payload_spill_backend.dart';
export 'src/common/async_mutex.dart';
export 'src/common/atomic_file_writer.dart';
export 'src/common/host_path_utils.dart';
export 'src/common/utf8_text_guard.dart';
export 'src/common/yaml_frontmatter_parser.dart';
export 'src/decision/decision_base_url_validator.dart';
export 'src/decision/decision_driver.dart';
export 'src/decision/decision_models.dart';
export 'src/decision/openai_decisions_codec.dart';
export 'src/decision/system_one_decision_codec.dart';
export 'src/exec/builtin_dart_exec_rules.dart';
export 'src/exec/exec_command_normalizer.dart';
export 'src/exec/exec_path_acl_validator.dart';
export 'src/exec/exec_policy_config.dart';
export 'src/exec/sys_exec_approval_scope.dart';
export 'src/exec/sys_exec_classifier.dart';
export 'src/exec/sys_exec_syscall.dart';
export 'src/exec/win32_job_exec_driver.dart';
export 'src/hooks/anti_git_habit_guard_hook.dart';
export 'src/jobs/background_job_store.dart';
export 'src/media/file_media_blob_store.dart';
export 'src/media/inline_image_ingestor.dart';
export 'src/media/pure_dart_image_sanitizer.dart';
export 'src/memory/mem_pagein_media_handler.dart';
export 'src/memory/mem_pagein_syscall.dart';
export 'src/memory/workspace_page_freshness_checker.dart';
export 'src/session/chat_timeline_store.dart';
export 'src/session/session_snapshot_models.dart';
export 'src/session/session_snapshot_redactor.dart';
export 'src/session/session_snapshot_store.dart';
export 'web_drivers.dart';

/// Placeholder marker confirming workspace linkage to [agent_kernel].
String agentDriversWorkspaceBanner() =>
    'agent_drivers:0.1.0 -> agent_kernel:$agentKernelPackageVersion';
