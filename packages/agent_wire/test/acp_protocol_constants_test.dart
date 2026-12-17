import 'package:agent_wire/agent_wire.dart';
import 'package:test/test.dart';

void main() {
  group('AcpMethods, AcpNotifications, AcpMetaKeys, AcpConfigOptionIds [D-1901]',
      () {
    test('AcpMethods defines all 6 standard and 51 _fm_agent_os/* methods with unique wire names',
        () {
      const standardMethods = <String>[
        AcpMethods.initialize,
        AcpMethods.sessionNew,
        AcpMethods.sessionSetConfigOption,
        AcpMethods.sessionSetMode,
        AcpMethods.sessionPrompt,
        AcpMethods.sessionRequestPermission,
      ];
      expect(
        standardMethods,
        equals(const <String>[
          'initialize',
          'session/new',
          'session/set_config_option',
          'session/set_mode',
          'session/prompt',
          'session/request_permission',
        ]),
      );

      const extensionMethods = <String>[
        AcpMethods.sessionResume,
        AcpMethods.status,
        AcpMethods.runtimeSettingsGet,
        AcpMethods.runtimeSettingsSet,
        AcpMethods.signal,
        AcpMethods.processes,
        AcpMethods.txRollback,
        AcpMethods.txSquash,
        AcpMethods.jjDiff,
        AcpMethods.stackList,
        AcpMethods.stackCreate,
        AcpMethods.stackUpdate,
        AcpMethods.stackEdit,
        AcpMethods.stackSync,
        AcpMethods.contextInspect,
        AcpMethods.contextReload,
        AcpMethods.reflect,
        AcpMethods.skillsList,
        AcpMethods.growthTimeline,
        AcpMethods.growthRevert,
        AcpMethods.skillPromoteShared,
        AcpMethods.personaList,
        AcpMethods.personaInspect,
        AcpMethods.personaCreate,
        AcpMethods.personaUpdate,
        AcpMethods.personaDelete,
        AcpMethods.growthStatus,
        AcpMethods.boardList,
        AcpMethods.boardCreate,
        AcpMethods.boardUpdate,
        AcpMethods.boardReorder,
        AcpMethods.boardDecomposePreview,
        AcpMethods.boardBatchCreate,
        AcpMethods.boardTransition,
        AcpMethods.boardAnswerInput,
        AcpMethods.boardRunReview,
        AcpMethods.boardRetryIntegrate,
        AcpMethods.boardArchive,
        AcpMethods.boardDelete,
        AcpMethods.boardBatchDelete,
        AcpMethods.boardPlanSquash,
        AcpMethods.workspaceBrowse,
        AcpMethods.workspaceSwitch,
        AcpMethods.sharedBoardList,
        AcpMethods.sharedBoardGet,
        AcpMethods.sharedBoardSave,
        AcpMethods.sharedBoardSetActive,
        AcpMethods.sharedBoardDelete,
        AcpMethods.chatHistory,
        AcpMethods.groupChatSend,
        AcpMethods.groupChatCancel,
      ];

      expect(extensionMethods, hasLength(51));
      expect(
        extensionMethods.every((m) => m.startsWith('_fm_agent_os/')),
        isTrue,
      );
      final allMethods = <String>[...standardMethods, ...extensionMethods];
      expect(allMethods.toSet(), hasLength(allMethods.length));
    });

    test('AcpNotifications defines all 10 notification names uniquely', () {
      const notifications = <String>[
        AcpNotifications.sessionCancel,
        AcpNotifications.sessionUpdate,
        AcpNotifications.permissionCancelled,
        AcpNotifications.boardEvent,
        AcpNotifications.teamEvent,
        AcpNotifications.growthEvent,
        AcpNotifications.workspaceEvent,
        AcpNotifications.sharedBoardEvent,
        AcpNotifications.personaEvent,
        AcpNotifications.chatEvent,
      ];

      expect(
        notifications,
        equals(const <String>[
          'session/cancel',
          'session/update',
          '_fm_agent_os/permission_cancelled',
          '_fm_agent_os/board_event',
          '_fm_agent_os/team_event',
          '_fm_agent_os/growth_event',
          '_fm_agent_os/workspace_event',
          '_fm_agent_os/shared_board_event',
          '_fm_agent_os/persona_event',
          '_fm_agent_os/chat_event',
        ]),
      );
      expect(notifications.toSet(), hasLength(10));
    });

    test('AcpMetaKeys defines all 23 fm_agent_os/* _meta keys uniquely', () {
      const metaKeys = <String>[
        AcpMetaKeys.actor,
        AcpMetaKeys.agentHomeDir,
        AcpMetaKeys.approval,
        AcpMetaKeys.contextId,
        AcpMetaKeys.executionMode,
        AcpMetaKeys.executionRoots,
        AcpMetaKeys.jj,
        AcpMetaKeys.llmTelemetry,
        AcpMetaKeys.maxContextTokens,
        AcpMetaKeys.modelOverride,
        AcpMetaKeys.pendingInput,
        AcpMetaKeys.personaId,
        AcpMetaKeys.priority,
        AcpMetaKeys.reasoningEffortOverride,
        AcpMetaKeys.restored,
        AcpMetaKeys.resume,
        AcpMetaKeys.runPhase,
        AcpMetaKeys.sessionKey,
        AcpMetaKeys.targetPersonaId,
        AcpMetaKeys.taskId,
        AcpMetaKeys.teamEvent,
        AcpMetaKeys.tool,
        AcpMetaKeys.turnSummary,
      ];

      expect(metaKeys, hasLength(23));
      expect(metaKeys.every((k) => k.startsWith('fm_agent_os/')), isTrue);
      expect(metaKeys.toSet(), hasLength(23));
    });

    test('AcpConfigOptionIds defines model and reasoning_effort', () {
      expect(AcpConfigOptionIds.model, equals('model'));
      expect(AcpConfigOptionIds.reasoningEffort, equals('reasoning_effort'));
    });

    test('agentWirePackageVersion export remains preserved', () {
      expect(agentWirePackageVersion, equals('0.1.0'));
    });
  });
}
