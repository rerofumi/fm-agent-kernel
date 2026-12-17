import 'package:agent_drivers/agent_drivers.dart';

import '../skill_usage_tracker_hook.dart';
import '../trajectory_distiller.dart';

/// Step-limit and scheduling category of a Ring 2 session ([D-2007]).
enum SessionExecutionCategory {
  /// Human-facing interactive chat (`LeadAgent.defaultChatMaxStepsPerTurn = 64`, `ExecutionPriority.high`).
  interactiveChat,

  /// Autonomous / task-bound execution (`LeadAgent.defaultAutonomousMaxStepsPerTurn = 200`, `ExecutionPriority.normal`).
  autonomousTask,
}

/// Generic per-turn trajectory snapshot emitted when `SessionLifecyclePolicy.deferImmediateTurnLearning`
/// is `true` ([D-2007]; replaces `CardTurnTrajectoryRecord`).
class CapturedTurnTrajectory {
  CapturedTurnTrajectory({
    required this.sessionKey,
    required this.personaId,
    required this.sessionId,
    required this.turnIndex,
    required this.userInput,
    required this.finalResponse,
    required this.succeeded,
    required this.suspended,
    List<ActivatedSkillRecord> activatedSkills = const <ActivatedSkillRecord>[],
    List<TrajectoryFrictionEvent> frictionEvents =
        const <TrajectoryFrictionEvent>[],
    List<String> editedFiles = const <String>[],
    this.jjDiffStat = '',
  })  : activatedSkills =
            List<ActivatedSkillRecord>.unmodifiable(activatedSkills),
        frictionEvents =
            List<TrajectoryFrictionEvent>.unmodifiable(frictionEvents),
        editedFiles = List<String>.unmodifiable(editedFiles);

  final SessionKey sessionKey;
  final String personaId;
  final String sessionId;
  final int turnIndex;
  final String userInput;
  final String finalResponse;
  final bool succeeded;
  final bool suspended;
  final List<ActivatedSkillRecord> activatedSkills;
  final List<TrajectoryFrictionEvent> frictionEvents;
  final List<String> editedFiles;
  final String jjDiffStat;
}

/// Declarative lifecycle, step-budget, workspace-rebind, and learning policy
/// attached to a `ManagedActorSession` ([D-2007]).
class SessionLifecyclePolicy {
  const SessionLifecyclePolicy({
    this.executionCategory = SessionExecutionCategory.interactiveChat,
    this.defaultPriority = ExecutionPriority.high,
    this.forcePersistSnapshotOnTurnEnd = false,
    this.preserveOnWorkspaceSwitch = false,
    this.deferImmediateTurnLearning = false,
    this.onTurnTrajectoryCaptured,
  });

  static const SessionLifecyclePolicy interactiveDefault =
      SessionLifecyclePolicy();

  final SessionExecutionCategory executionCategory;
  final ExecutionPriority defaultPriority;

  /// Forces `saveSessionSnapshot` at turn boundary even in Mode A (`!isBotMode`).
  final bool forcePersistSnapshotOnTurnEnd;

  /// Leaves this session untouched during `ChatWorkspaceRebindService.rebind`.
  final bool preserveOnWorkspaceSwitch;

  /// Suppresses immediate `jobScheduler.onTurnCompleted` telemetry & 3-minute idle timer,
  /// delivering [CapturedTurnTrajectory] to [onTurnTrajectoryCaptured] instead.
  final bool deferImmediateTurnLearning;

  final void Function(CapturedTurnTrajectory record)? onTurnTrajectoryCaptured;
}

typedef SessionLifecyclePolicyResolver = SessionLifecyclePolicy Function(
  SessionKey sessionKey,
  ExecutionRoots roots,
);
