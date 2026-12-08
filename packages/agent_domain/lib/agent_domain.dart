/// Pure domain models separated from Ring 0 TCB ([D-1320], [D-1322], B-01).
library;

export 'package:agent_kernel/agent_kernel.dart' show ExecutionPriority;
export 'src/board_card.dart';
export 'src/chat_timeline_entry.dart';
export 'src/context_assembler.dart';
export 'src/execution_roots.dart';
export 'src/persona_manifest.dart';
export 'src/session_key.dart';
export 'src/shared_board_document.dart';
export 'src/skill_maturity_evaluator.dart';
export 'src/stacked_task.dart';
export 'src/stop_reason.dart';

/// Package version marker.
const String agentDomainPackageVersion = '0.1.0';
