/// ACP standard and `_fm_agent_os/*` JSON-RPC request method names ([D-1901]).
abstract final class AcpMethods {
  // Standard ACP request methods (client -> daemon, except requestPermission: daemon -> client)
  static const String initialize = 'initialize';
  static const String sessionNew = 'session/new';
  static const String sessionSetConfigOption = 'session/set_config_option';
  static const String sessionSetMode = 'session/set_mode';
  static const String sessionPrompt = 'session/prompt';
  static const String sessionRequestPermission = 'session/request_permission';

  // Session / Runtime `_fm_agent_os/*` methods
  static const String sessionResume = '_fm_agent_os/session_resume';
  static const String status = '_fm_agent_os/status';
  static const String runtimeSettingsGet = '_fm_agent_os/runtime_settings_get';
  static const String runtimeSettingsSet = '_fm_agent_os/runtime_settings_set';
  static const String signal = '_fm_agent_os/signal';
  static const String processes = '_fm_agent_os/processes';

  // VCS / Stack `_fm_agent_os/*` methods
  static const String txRollback = '_fm_agent_os/tx_rollback';
  static const String txSquash = '_fm_agent_os/tx_squash';
  static const String jjDiff = '_fm_agent_os/jj_diff';
  static const String stackList = '_fm_agent_os/stack_list';
  static const String stackCreate = '_fm_agent_os/stack_create';
  static const String stackUpdate = '_fm_agent_os/stack_update';
  static const String stackEdit = '_fm_agent_os/stack_edit';
  static const String stackSync = '_fm_agent_os/stack_sync';

  // Context / Growth / Persona `_fm_agent_os/*` methods
  static const String contextInspect = '_fm_agent_os/context_inspect';
  static const String contextReload = '_fm_agent_os/context_reload';
  static const String reflect = '_fm_agent_os/reflect';
  static const String skillsList = '_fm_agent_os/skills_list';
  static const String growthTimeline = '_fm_agent_os/growth_timeline';
  static const String growthRevert = '_fm_agent_os/growth_revert';
  static const String skillPromoteShared = '_fm_agent_os/skill_promote_shared';
  static const String personaList = '_fm_agent_os/persona_list';
  static const String personaInspect = '_fm_agent_os/persona_inspect';
  static const String personaCreate = '_fm_agent_os/persona_create';
  static const String personaUpdate = '_fm_agent_os/persona_update';
  static const String personaDelete = '_fm_agent_os/persona_delete';
  static const String growthStatus = '_fm_agent_os/growth_status';

  // Kanban Board `_fm_agent_os/*` methods
  static const String boardList = '_fm_agent_os/board_list';
  static const String boardCreate = '_fm_agent_os/board_create';
  static const String boardUpdate = '_fm_agent_os/board_update';
  static const String boardReorder = '_fm_agent_os/board_reorder';
  static const String boardDecomposePreview =
      '_fm_agent_os/board_decompose_preview';
  static const String boardBatchCreate = '_fm_agent_os/board_batch_create';
  static const String boardTransition = '_fm_agent_os/board_transition';
  static const String boardAnswerInput = '_fm_agent_os/board_answer_input';
  static const String boardRunReview = '_fm_agent_os/board_run_review';
  static const String boardRetryIntegrate =
      '_fm_agent_os/board_retry_integrate';
  static const String boardArchive = '_fm_agent_os/board_archive';
  static const String boardDelete = '_fm_agent_os/board_delete';
  static const String boardBatchDelete = '_fm_agent_os/board_batch_delete';
  static const String boardPlanSquash = '_fm_agent_os/board_plan_squash';

  // Workspace `_fm_agent_os/*` methods
  static const String workspaceBrowse = '_fm_agent_os/workspace_browse';
  static const String workspaceSwitch = '_fm_agent_os/workspace_switch';

  // Shared Board `_fm_agent_os/*` methods
  static const String sharedBoardList = '_fm_agent_os/shared_board_list';
  static const String sharedBoardGet = '_fm_agent_os/shared_board_get';
  static const String sharedBoardSave = '_fm_agent_os/shared_board_save';
  static const String sharedBoardSetActive =
      '_fm_agent_os/shared_board_set_active';
  static const String sharedBoardDelete = '_fm_agent_os/shared_board_delete';

  // Chat `_fm_agent_os/*` methods
  static const String chatHistory = '_fm_agent_os/chat_history';
  static const String groupChatSend = '_fm_agent_os/group_chat_send';
  static const String groupChatCancel = '_fm_agent_os/group_chat_cancel';
}

/// ACP standard and `_fm_agent_os/*` JSON-RPC notification names ([D-1901]).
abstract final class AcpNotifications {
  static const String sessionCancel = 'session/cancel';
  static const String sessionUpdate = 'session/update';
  static const String permissionCancelled = '_fm_agent_os/permission_cancelled';
  static const String boardEvent = '_fm_agent_os/board_event';
  static const String teamEvent = '_fm_agent_os/team_event';
  static const String growthEvent = '_fm_agent_os/growth_event';
  static const String workspaceEvent = '_fm_agent_os/workspace_event';
  static const String sharedBoardEvent = '_fm_agent_os/shared_board_event';
  static const String personaEvent = '_fm_agent_os/persona_event';
  static const String chatEvent = '_fm_agent_os/chat_event';
}

/// Keys inside ACP `_meta` extension dictionaries (`fm_agent_os/*`) ([D-1901]).
abstract final class AcpMetaKeys {
  static const String actor = 'fm_agent_os/actor';
  static const String agentHomeDir = 'fm_agent_os/agentHomeDir';
  static const String approval = 'fm_agent_os/approval';
  static const String contextId = 'fm_agent_os/contextId';
  static const String executionMode = 'fm_agent_os/executionMode';
  static const String executionRoots = 'fm_agent_os/executionRoots';
  static const String jj = 'fm_agent_os/jj';
  static const String llmTelemetry = 'fm_agent_os/llmTelemetry';
  static const String maxContextTokens = 'fm_agent_os/maxContextTokens';
  static const String modelOverride = 'fm_agent_os/modelOverride';
  static const String pendingInput = 'fm_agent_os/pendingInput';
  static const String personaId = 'fm_agent_os/personaId';
  static const String priority = 'fm_agent_os/priority';
  static const String reasoningEffortOverride =
      'fm_agent_os/reasoningEffortOverride';
  static const String restored = 'fm_agent_os/restored';
  static const String resume = 'fm_agent_os/resume';
  static const String runPhase = 'fm_agent_os/runPhase';
  static const String sessionKey = 'fm_agent_os/sessionKey';
  static const String targetPersonaId = 'fm_agent_os/targetPersonaId';
  static const String taskId = 'fm_agent_os/taskId';
  static const String teamEvent = 'fm_agent_os/teamEvent';
  static const String tool = 'fm_agent_os/tool';
  static const String turnSummary = 'fm_agent_os/turnSummary';
}

/// Standard `configOptions` item identifiers ([D-1901]).
abstract final class AcpConfigOptionIds {
  static const String model = 'model';
  static const String reasoningEffort = 'reasoning_effort';
}
