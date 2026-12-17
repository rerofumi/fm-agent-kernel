import 'package:agent_domain/agent_domain.dart';
import 'package:agent_kernel/agent_kernel.dart';

/// All 7 monotonic session counters required for lossless daemon-restart Resume ([D-817] §5.3, [D-1911]).
class SessionSnapshotCounters {
  const SessionSnapshotCounters({
    required this.leadTurnCounter,
    required this.canonicalCallSeq,
    required this.memoryCurrentTurnNumber,
    required this.pageNextHistorySeq,
    required this.pageNextSwapSeq,
    required this.swappedDirtyPagesTotal,
    required this.syscallGateSeqCounter,
  });

  factory SessionSnapshotCounters.fromJson(Map<String, dynamic> json) {
    int readReqInt(String key, {int min = 0}) {
      final raw = json[key];
      if (raw is! num || raw.toInt() < min) {
        throw FormatException(
          'SessionSnapshotCounters.$key must be an integer >= $min.',
        );
      }
      return raw.toInt();
    }

    return SessionSnapshotCounters(
      leadTurnCounter: readReqInt('leadTurnCounter'),
      canonicalCallSeq: readReqInt('canonicalCallSeq'),
      memoryCurrentTurnNumber: readReqInt('memoryCurrentTurnNumber'),
      pageNextHistorySeq: readReqInt('pageNextHistorySeq', min: 1),
      pageNextSwapSeq: readReqInt('pageNextSwapSeq', min: 1),
      swappedDirtyPagesTotal: readReqInt('swappedDirtyPagesTotal'),
      syscallGateSeqCounter: readReqInt('syscallGateSeqCounter'),
    );
  }

  final int leadTurnCounter;
  final int canonicalCallSeq;
  final int memoryCurrentTurnNumber;
  final int pageNextHistorySeq;
  final int pageNextSwapSeq;
  final int swappedDirtyPagesTotal;
  final int syscallGateSeqCounter;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'leadTurnCounter': leadTurnCounter,
        'canonicalCallSeq': canonicalCallSeq,
        'memoryCurrentTurnNumber': memoryCurrentTurnNumber,
        'pageNextHistorySeq': pageNextHistorySeq,
        'pageNextSwapSeq': pageNextSwapSeq,
        'swappedDirtyPagesTotal': swappedDirtyPagesTotal,
        'syscallGateSeqCounter': syscallGateSeqCounter,
      };
}

/// Workspace binding stored in a session snapshot header ([D-817] §5.3).
class SessionWorkspaceBinding {
  const SessionWorkspaceBinding({
    required this.jjWorkspaceName,
    required this.jjWorkspaceRoot,
  });

  factory SessionWorkspaceBinding.fromJson(Map<String, dynamic> json) {
    final name = json['jjWorkspaceName'];
    final root = json['jjWorkspaceRoot'];
    if (name is! String ||
        name.trim().isEmpty ||
        root is! String ||
        root.trim().isEmpty) {
      throw const FormatException(
        'SessionWorkspaceBinding requires non-empty jjWorkspaceName and jjWorkspaceRoot.',
      );
    }
    return SessionWorkspaceBinding(
      jjWorkspaceName: name,
      jjWorkspaceRoot: root,
    );
  }

  final String jjWorkspaceName;
  final String jjWorkspaceRoot;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'jjWorkspaceName': jjWorkspaceName,
        'jjWorkspaceRoot': jjWorkspaceRoot,
      };
}

/// Persisted model and reasoning effort selection state for a session ([D-817] §5.3, [D-1006]).
class SessionModelState {
  const SessionModelState({
    this.sessionSelectedModel,
    this.cliExplicitModel,
    this.sessionSelectedReasoningEffort,
    this.cliExplicitReasoningEffort,
  });

  factory SessionModelState.fromJson(Map<String, dynamic> json) {
    return SessionModelState(
      sessionSelectedModel: json['sessionSelectedModel'] as String?,
      cliExplicitModel: json['cliExplicitModel'] as String?,
      sessionSelectedReasoningEffort:
          _normalizeOptionalReasoningEffort(json['sessionSelectedReasoningEffort']),
      cliExplicitReasoningEffort:
          _normalizeOptionalReasoningEffort(json['cliExplicitReasoningEffort']),
    );
  }

  static String? _normalizeOptionalReasoningEffort(Object? raw) {
    if (raw is! String) {
      return null;
    }
    return ReasoningEffort.tryParse(raw)?.wireValue;
  }

  final String? sessionSelectedModel;
  final String? cliExplicitModel;
  final String? sessionSelectedReasoningEffort;
  final String? cliExplicitReasoningEffort;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'sessionSelectedModel': sessionSelectedModel,
        'cliExplicitModel': cliExplicitModel,
        if (sessionSelectedReasoningEffort != null)
          'sessionSelectedReasoningEffort': sessionSelectedReasoningEffort,
        if (cliExplicitReasoningEffort != null)
          'cliExplicitReasoningEffort': cliExplicitReasoningEffort,
      };
}

/// Persisted suspend/resume state in a session snapshot header ([D-817] §5.3).
class SessionSuspendState {
  const SessionSuspendState({
    required this.suspended,
    this.stopReasonDetail,
    this.pendingInput,
    this.blockReport,
  });

  factory SessionSuspendState.fromJson(Map<String, dynamic> json) {
    final suspended = json['suspended'];
    if (suspended is! bool) {
      throw const FormatException('SessionSuspendState.suspended must be bool.');
    }
    final rawStop = json['stopReasonDetail'];
    final stopReason =
        rawStop is String ? StopReason.tryParse(rawStop) : null;

    final rawPending = json['pendingInput'];
    final pendingInput = rawPending is Map
        ? PendingInputRequest.fromJson(_toStringKeyMap(rawPending))
        : null;

    final rawBlock = json['blockReport'];
    final blockReport = rawBlock is Map
        ? BlockReport.fromJson(_toStringKeyMap(rawBlock))
        : null;

    return SessionSuspendState(
      suspended: suspended,
      stopReasonDetail: stopReason,
      pendingInput: pendingInput,
      blockReport: blockReport,
    );
  }

  final bool suspended;
  final StopReason? stopReasonDetail;
  final PendingInputRequest? pendingInput;
  final BlockReport? blockReport;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'suspended': suspended,
        'stopReasonDetail': stopReasonDetail?.wireName,
        'pendingInput': pendingInput?.toJson(),
        'blockReport': blockReport?.toJson(),
      };
}

/// Line 1 (`recordType: "header"`) of a session snapshot JSONL file ([D-817] §5.3).
class SessionSnapshotHeader {
  SessionSnapshotHeader({
    this.schemaVersion = currentSchemaVersion,
    required this.savedAtUtc,
    required this.sessionId,
    required this.sessionUuid,
    required this.sessionKey,
    required this.modeId,
    required this.executionRoots,
    required this.workspaceBinding,
    required this.jjTxContext,
    required this.counters,
    required this.modelState,
    required this.quotaUsage,
    required this.suspendState,
    List<String> pendingGrowthNotices = const <String>[],
  }) : pendingGrowthNotices = List<String>.unmodifiable(pendingGrowthNotices);

  static const int currentSchemaVersion = 1;

  factory SessionSnapshotHeader.fromJson(Map<String, dynamic> json) {
    if (json['recordType'] != 'header') {
      throw const FormatException(
        'First JSONL line must have recordType="header".',
      );
    }
    final schemaVersion = (json['schemaVersion'] as num?)?.toInt();
    if (schemaVersion != currentSchemaVersion) {
      throw FormatException(
        'Unsupported SessionSnapshotHeader.schemaVersion: $schemaVersion.',
      );
    }
    final savedAtUtc = json['savedAtUtc'];
    final sessionId = json['sessionId'];
    final sessionUuid = json['sessionUuid'];
    final modeId = json['modeId'];
    if (savedAtUtc is! String ||
        sessionId is! String ||
        sessionId.trim().isEmpty ||
        sessionUuid is! String ||
        sessionUuid.trim().isEmpty ||
        modeId is! String) {
      throw const FormatException(
        'SessionSnapshotHeader missing required string fields.',
      );
    }

    final rawKey = json['sessionKey'];
    final rawRoots = json['executionRoots'];
    final rawBinding = json['workspaceBinding'];
    final rawTx = json['jjTxContext'];
    final rawCounters = json['counters'];
    final rawModel = json['modelState'];
    final rawQuota = json['quotaUsage'];
    final rawSuspend = json['suspendState'];
    if (rawKey is! Map ||
        rawRoots is! Map ||
        rawBinding is! Map ||
        rawTx is! Map ||
        rawCounters is! Map ||
        rawModel is! Map ||
        rawQuota is! Map ||
        rawSuspend is! Map) {
      throw const FormatException(
        'SessionSnapshotHeader missing required structured sections.',
      );
    }

    final rawNotices = json['pendingGrowthNotices'];
    final notices = rawNotices is List
        ? rawNotices.whereType<String>().toList(growable: false)
        : const <String>[];

    return SessionSnapshotHeader(
      schemaVersion: schemaVersion!,
      savedAtUtc: savedAtUtc,
      sessionId: sessionId,
      sessionUuid: sessionUuid,
      sessionKey: SessionKey.fromJson(_toStringKeyMap(rawKey)),
      modeId: modeId,
      executionRoots: ExecutionRoots.fromJson(_toStringKeyMap(rawRoots)),
      workspaceBinding:
          SessionWorkspaceBinding.fromJson(_toStringKeyMap(rawBinding)),
      jjTxContext: JjTxContext.fromJson(_toStringKeyMap(rawTx)),
      counters: SessionSnapshotCounters.fromJson(_toStringKeyMap(rawCounters)),
      modelState: SessionModelState.fromJson(_toStringKeyMap(rawModel)),
      quotaUsage: QuotaConsumption.fromJson(_toStringKeyMap(rawQuota)),
      suspendState: SessionSuspendState.fromJson(_toStringKeyMap(rawSuspend)),
      pendingGrowthNotices: notices,
    );
  }

  final int schemaVersion;
  final String savedAtUtc;
  final String sessionId;
  final String sessionUuid;
  final SessionKey sessionKey;
  final String modeId;
  final ExecutionRoots executionRoots;
  final SessionWorkspaceBinding workspaceBinding;
  final JjTxContext jjTxContext;
  final SessionSnapshotCounters counters;
  final SessionModelState modelState;
  final QuotaConsumption quotaUsage;
  final SessionSuspendState suspendState;
  final List<String> pendingGrowthNotices;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'recordType': 'header',
        'schemaVersion': schemaVersion,
        'savedAtUtc': savedAtUtc,
        'sessionId': sessionId,
        'sessionUuid': sessionUuid,
        'sessionKey': sessionKey.toJson(),
        'modeId': modeId,
        'executionRoots': executionRoots.toJson(),
        'workspaceBinding': workspaceBinding.toJson(),
        'jjTxContext': jjTxContext.toJson(),
        'counters': counters.toJson(),
        'modelState': modelState.toJson(),
        'quotaUsage': quotaUsage.toJson(),
        'suspendState': suspendState.toJson(),
        'pendingGrowthNotices': pendingGrowthNotices,
      };
}

/// Complete persisted snapshot of an actor session ([D-817] §5.3).
class SessionSnapshot {
  SessionSnapshot({
    required this.header,
    required Iterable<CanonicalTurn> turns,
    required Iterable<ContextPage> pages,
  })  : turns = List<CanonicalTurn>.unmodifiable(turns),
        pages = List<ContextPage>.unmodifiable(
          pages.where((p) => p.pageId != 'pg_0000'),
        );

  final SessionSnapshotHeader header;
  final List<CanonicalTurn> turns;
  final List<ContextPage> pages;
}

/// Entry in `<stateRootDir>/.agent_os/sessions/index.json` ([D-815], [D-817]).
class SessionIndexEntry {
  const SessionIndexEntry({
    required this.sessionId,
    required this.canonicalKey,
    required this.encodedFileStem,
    required this.updatedAtUtc,
    required this.suspended,
  });

  factory SessionIndexEntry.fromJson(Map<String, dynamic> json) {
    final sessionId = json['sessionId'];
    final canonicalKey = json['canonicalKey'];
    final stem = json['encodedFileStem'];
    final updatedAtUtc = json['updatedAtUtc'];
    if (sessionId is! String ||
        canonicalKey is! String ||
        stem is! String ||
        updatedAtUtc is! String) {
      throw const FormatException(
        'SessionIndexEntry missing required string fields.',
      );
    }
    return SessionIndexEntry(
      sessionId: sessionId,
      canonicalKey: canonicalKey,
      encodedFileStem: stem,
      updatedAtUtc: updatedAtUtc,
      suspended: (json['suspended'] as bool?) ?? false,
    );
  }

  final String sessionId;
  final String canonicalKey;
  final String encodedFileStem;
  final String updatedAtUtc;
  final bool suspended;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'sessionId': sessionId,
        'canonicalKey': canonicalKey,
        'encodedFileStem': encodedFileStem,
        'updatedAtUtc': updatedAtUtc,
        'suspended': suspended,
      };
}

Map<String, dynamic> _toStringKeyMap(Map<dynamic, dynamic> raw) {
  return raw.map<String, dynamic>(
    (Object? k, Object? v) => MapEntry<String, dynamic>(k.toString(), v),
  );
}
