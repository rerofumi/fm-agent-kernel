import 'dart:convert';
import 'dart:io';

import 'package:agent_domain/agent_domain.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../common/atomic_file_writer.dart';

/// Opaque cryptographic signature/blob keys preserved byte-for-byte inside `rawReasoningDetails` ([D-817] §5.3).
const Set<String> _preservedReasoningSignatureKeys = <String>{
  'signature',
  'thoughtSignature',
  'thought_signature',
  'encrypted_content',
};

/// Plaintext keys inside `rawReasoningDetails` that must be redacted before persisting to disk ([D-817] §5.3).
const Set<String> _redactedReasoningPlaintextKeys = <String>{
  'text',
  'thought',
  'thoughtText',
  'summary',
  'reasoning_content',
};

/// Selectively redacts secrets in a [CanonicalTurn] while preserving opaque cryptographic
/// reasoning signatures byte-for-byte (`signature`, `thoughtSignature`, `thought_signature`,
/// `encrypted_content`, and `reasoning.encrypted.data`) ([D-817] §5.3, `PT-02` Q2.3).
CanonicalTurn redactTurnPreservingSignatures(
  CanonicalTurn turn,
  SecretRedactor redactor,
) {
  return switch (turn) {
    CanonicalUserTurn() => turn.images.isEmpty
        ? CanonicalUserTurn(text: redactor.redactString(turn.text))
        : CanonicalUserTurn.withImages(
            text: redactor.redactString(turn.text),
            images: turn.images
                .map((img) => img.redactCaption(redactor))
                .toList(growable: false),
          ),
    CanonicalAssistantTurn() => CanonicalAssistantTurn(
        originProvider: turn.originProvider,
        originModel: turn.originModel,
        content: redactor.redactString(turn.content),
        thoughtText: turn.thoughtText == null
            ? null
            : redactor.redactString(turn.thoughtText!),
        rawReasoningDetails: _redactRawReasoningDetailsPreservingSignatures(
          turn.rawReasoningDetails,
          redactor,
        ),
        toolCalls: turn.toolCalls
            .map(
              (c) => CanonicalToolCall(
                canonicalCallId: c.canonicalCallId,
                name: c.name,
                arguments: _redactMap(c.arguments, redactor),
              ),
            )
            .toList(growable: false),
      ),
    CanonicalToolResultTurn() => CanonicalToolResultTurn(
        canonicalCallId: turn.canonicalCallId,
        toolName: turn.toolName,
        content: redactor.redactString(turn.content),
        isError: turn.isError,
      ),
    CanonicalSummaryTurn() => CanonicalSummaryTurn(
        summaryPageId: turn.summaryPageId,
        swapBatchId: turn.swapBatchId,
        text: redactor.redactString(turn.text),
      ),
  };
}

/// Selectively redacts secrets in [ContextPage.cleanSource.replayArgs] while preserving
/// all other Page Table metadata ([D-817] §5.3).
ContextPage redactPagePreservingMeta(
  ContextPage page,
  SecretRedactor redactor,
) {
  final meta = page.cleanSource;
  if (meta == null) {
    return page;
  }
  final redactedMeta = meta.copyWith(
    replayArgs: _redactMap(meta.replayArgs, redactor),
  );
  return ContextPage(
    pageId: page.pageId,
    kind: page.kind,
    segmentIndex: page.segmentIndex,
    historyTurnIndex: page.historyTurnIndex,
    createdAtTurn: page.createdAtTurn,
    lastReferencedTurn: page.lastReferencedTurn,
    referenceCount: page.referenceCount,
    dirty: page.dirty,
    pinned: page.pinned,
    resident: page.resident,
    estimatedTokens: page.estimatedTokens,
    originalTokens: page.originalTokens,
    cleanSource: redactedMeta,
    freshness: page.freshness,
    swapMeta: page.swapMeta,
  );
}

Map<String, dynamic> _redactMap(
  Map<String, dynamic> input,
  SecretRedactor redactor,
) {
  final redacted = redactor.redactJson(input);
  if (redacted is Map<String, dynamic>) {
    return redacted;
  }
  return input;
}

Object? _redactRawReasoningDetailsPreservingSignatures(
  Object? value,
  SecretRedactor redactor, {
  bool inEncryptedReasoningObject = false,
}) {
  if (value == null) {
    return null;
  }
  if (value is List) {
    return value
        .map<dynamic>(
          (item) => _redactRawReasoningDetailsPreservingSignatures(
            item,
            redactor,
          ),
        )
        .toList(growable: false);
  }
  if (value is Map) {
    final isEncrypted = value['type'] == 'reasoning.encrypted';
    final out = <String, dynamic>{};
    for (final entry in value.entries) {
      final k = entry.key.toString();
      final v = entry.value;

      // Never alter cryptographic signature or encrypted payload bytes.
      if (_preservedReasoningSignatureKeys.contains(k) ||
          ((isEncrypted || inEncryptedReasoningObject) && k == 'data')) {
        out[k] = v;
        continue;
      }

      if (_redactedReasoningPlaintextKeys.contains(k)) {
        if (v is String) {
          out[k] = redactor.redactString(v);
        } else {
          out[k] = _redactRawReasoningDetailsPreservingSignatures(
            v,
            redactor,
            inEncryptedReasoningObject: isEncrypted,
          );
        }
        continue;
      }

      if (k == 'functionCall' && v is Map) {
        out[k] = redactor.redactJson(v);
        continue;
      }

      if (v is Map || v is List) {
        out[k] = _redactRawReasoningDetailsPreservingSignatures(
          v,
          redactor,
          inEncryptedReasoningObject: isEncrypted,
        );
      } else {
        out[k] = v;
      }
    }
    return out;
  }
  // Top-level or nested primitive outside known plaintext keys: preserve as-is.
  return value;
}

/// All 7 monotonic session counters required for lossless daemon-restart Resume ([D-817] §5.3).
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
      throw const FormatException('First JSONL line must have recordType="header".');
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

/// Atomic JSONL persistence store for Suspend/Resume and idle eviction ([D-815], [D-817]).
///
/// Stores snapshots under `<stateRootDir>/.agent_os/sessions/<encodedFileStem>.jsonl`
/// and maintains `<stateRootDir>/.agent_os/sessions/index.json`.
class SessionSnapshotStore {
  SessionSnapshotStore({
    required this.stateRootDir,
    SecretRedactor? defaultRedactor,
  }) : _defaultRedactor = defaultRedactor ?? SecretRedactor();

  final String stateRootDir;
  final SecretRedactor _defaultRedactor;

  /// Root directory `<stateRootDir>/.agent_os/sessions`.
  String get sessionsDirPath =>
      p.normalize(p.join(stateRootDir, '.agent_os', 'sessions'));

  /// Index file `<stateRootDir>/.agent_os/sessions/index.json`.
  String get indexFilePath => p.join(sessionsDirPath, 'index.json');

  /// Snapshot JSONL file path for [sessionKey].
  String snapshotFilePathForKey(SessionKey sessionKey) =>
      snapshotFilePathForStem(sessionKey.encodedFileStem);

  /// Snapshot JSONL file path for [encodedFileStem].
  String snapshotFilePathForStem(String encodedFileStem) =>
      p.join(sessionsDirPath, '$encodedFileStem.jsonl');

  /// Atomically saves [snapshot] using selective signature-preserving redaction
  /// and updates `index.json`.
  Future<String> save(
    SessionSnapshot snapshot, {
    SecretRedactor? redactor,
  }) async {
    final effectiveRedactor = redactor ?? _defaultRedactor;
    final dir = Directory(sessionsDirPath);
    await dir.create(recursive: true);

    final stem = snapshot.header.sessionKey.encodedFileStem;
    final targetPath = snapshotFilePathForStem(stem);

    final redactedHeader = _redactHeader(snapshot.header, effectiveRedactor);
    final lines = <String>[jsonEncode(redactedHeader.toJson())];

    for (var i = 0; i < snapshot.turns.length; i++) {
      final redactedTurn =
          redactTurnPreservingSignatures(snapshot.turns[i], effectiveRedactor);
      final turnMap = <String, dynamic>{
        'recordType': 'turn',
        'index': i,
        ...redactedTurn.toJson(),
      };
      lines.add(jsonEncode(turnMap));
    }

    for (final page in snapshot.pages) {
      if (page.pageId == 'pg_0000') {
        continue;
      }
      final redactedPage = redactPagePreservingMeta(page, effectiveRedactor);
      final pageMap = <String, dynamic>{
        'recordType': 'page',
        ...redactedPage.toJson(),
      };
      lines.add(jsonEncode(pageMap));
    }

    await _writeTextAtomic(targetPath, '${lines.join('\n')}\n');
    await _updateIndex(
      SessionIndexEntry(
        sessionId: snapshot.header.sessionId,
        canonicalKey: snapshot.header.sessionKey.canonicalKey,
        encodedFileStem: stem,
        updatedAtUtc: snapshot.header.savedAtUtc,
        suspended: snapshot.header.suspendState.suspended,
      ),
    );
    return targetPath;
  }

  /// Loads a persisted snapshot by [sessionKey].
  Future<SyscallResult<SessionSnapshot>> loadBySessionKey(
    SessionKey sessionKey,
  ) {
    return loadByStem(sessionKey.encodedFileStem);
  }

  /// Loads a persisted snapshot by [sessionId] using `index.json` (with fallback scan).
  Future<SyscallResult<SessionSnapshot>> loadBySessionId(
    String sessionId,
  ) async {
    final trimmed = sessionId.trim();
    if (trimmed.isEmpty) {
      return const SyscallResult<SessionSnapshot>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_SESSION_ID',
          message: 'sessionId must not be empty.',
          recoverable: false,
        ),
      );
    }

    final index = await _readIndexMap();
    final stem = index.bySessionId[trimmed];
    if (stem != null) {
      return loadByStem(stem);
    }

    // Fallback scan if index.json was missing or out of sync.
    final dir = Directory(sessionsDirPath);
    if (dir.existsSync()) {
      for (final entity in dir.listSync(followLinks: false)) {
        if (entity is! File || !entity.path.endsWith('.jsonl')) {
          continue;
        }
        final res = await _loadFile(entity);
        if (res.ok && res.value!.header.sessionId == trimmed) {
          return res;
        }
      }
    }

    return SyscallResult<SessionSnapshot>.failure(
      SyscallError(
        code: SyscallErrorCode.enoent,
        reason: 'SESSION_SNAPSHOT_NOT_FOUND',
        message: 'No persisted session snapshot found for sessionId "$trimmed".',
        recoverable: false,
      ),
    );
  }

  /// Loads a persisted snapshot by its [encodedFileStem].
  Future<SyscallResult<SessionSnapshot>> loadByStem(
    String encodedFileStem,
  ) async {
    if (encodedFileStem.isEmpty ||
        encodedFileStem.contains('/') ||
        encodedFileStem.contains(r'\') ||
        encodedFileStem.contains('..')) {
      return SyscallResult<SessionSnapshot>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_SESSION_STEM',
          message: 'Invalid session snapshot stem "$encodedFileStem".',
          recoverable: false,
        ),
      );
    }
    final file = File(snapshotFilePathForStem(encodedFileStem));
    if (!file.existsSync()) {
      return SyscallResult<SessionSnapshot>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'SESSION_SNAPSHOT_NOT_FOUND',
          message:
              'Session snapshot "$encodedFileStem.jsonl" was not found under "$sessionsDirPath".',
          recoverable: false,
        ),
      );
    }
    return _loadFile(file);
  }

  /// Lists all indexed session entries.
  Future<List<SessionIndexEntry>> listIndex() async {
    final index = await _readIndexMap();
    final list = index.entriesByStem.values.toList(growable: false)
      ..sort((a, b) => b.updatedAtUtc.compareTo(a.updatedAtUtc));
    return List<SessionIndexEntry>.unmodifiable(list);
  }

  /// Deletes a persisted session snapshot and removes it from `index.json`.
  Future<bool> deleteBySessionKey(SessionKey sessionKey) async {
    final stem = sessionKey.encodedFileStem;
    final file = File(snapshotFilePathForStem(stem));
    var deleted = false;
    if (file.existsSync()) {
      await file.delete();
      deleted = true;
    }

    final index = await _readIndexMap();
    final removed = index.entriesByStem.remove(stem);
    if (removed != null) {
      index.bySessionId.removeWhere((_, v) => v == stem);
      index.byCanonicalKey.removeWhere((_, v) => v == stem);
      await _writeIndexMap(index);
    }
    return deleted;
  }

  Future<SyscallResult<SessionSnapshot>> _loadFile(File file) async {
    final String raw;
    try {
      raw = await file.readAsString();
    } on FileSystemException catch (e) {
      return SyscallResult<SessionSnapshot>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'CORRUPTED_SESSION_SNAPSHOT',
          message: 'Failed to read session snapshot "${file.path}": ${e.message}',
          recoverable: false,
        ),
      );
    }

    final nonEmptyLines = const LineSplitter()
        .convert(raw)
        .where((line) => line.trim().isNotEmpty)
        .toList(growable: false);
    if (nonEmptyLines.isEmpty) {
      return SyscallResult<SessionSnapshot>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'CORRUPTED_SESSION_SNAPSHOT',
          message: 'Session snapshot "${file.path}" is empty.',
          recoverable: false,
        ),
      );
    }

    try {
      final firstDecoded = jsonDecode(nonEmptyLines.first);
      if (firstDecoded is! Map<String, dynamic>) {
        throw const FormatException('Header line is not a JSON object.');
      }
      final header = SessionSnapshotHeader.fromJson(firstDecoded);

      final turns = <CanonicalTurn>[];
      final pages = <ContextPage>[];

      for (var lineIdx = 1; lineIdx < nonEmptyLines.length; lineIdx++) {
        final decoded = jsonDecode(nonEmptyLines[lineIdx]);
        if (decoded is! Map<String, dynamic>) {
          throw FormatException(
            'Line ${lineIdx + 1} is not a JSON object.',
          );
        }
        final recordType = decoded['recordType'];
        switch (recordType) {
          case 'turn':
            turns.add(CanonicalTurn.fromJson(decoded));
          case 'page':
            pages.add(ContextPage.fromJson(decoded));
          default:
            throw FormatException(
              'Unknown recordType "$recordType" at line ${lineIdx + 1}.',
            );
        }
      }

      return SyscallResult<SessionSnapshot>.success(
        SessionSnapshot(
          header: header,
          turns: turns,
          pages: pages,
        ),
      );
    } on FormatException catch (e) {
      return SyscallResult<SessionSnapshot>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'CORRUPTED_SESSION_SNAPSHOT',
          message: 'Corrupted session snapshot "${file.path}": ${e.message}',
          recoverable: false,
        ),
      );
    } on Object catch (e) {
      return SyscallResult<SessionSnapshot>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'CORRUPTED_SESSION_SNAPSHOT',
          message: 'Failed to parse session snapshot "${file.path}": $e',
          recoverable: false,
        ),
      );
    }
  }

  SessionSnapshotHeader _redactHeader(
    SessionSnapshotHeader header,
    SecretRedactor redactor,
  ) {
    final pending = header.suspendState.pendingInput;
    final redactedPending = pending == null
        ? null
        : PendingInputRequest(
            requestId: pending.requestId,
            question: redactor.redactString(pending.question),
            options: pending.options
                .map(redactor.redactString)
                .toList(growable: false),
            contextSummary: redactor.redactString(pending.contextSummary),
            targetActor: pending.targetActor,
            requestedAtUtc: pending.requestedAtUtc,
          );

    final block = header.suspendState.blockReport;
    final redactedBlock = block == null
        ? null
        : BlockReport(
            reportId: block.reportId,
            reason: redactor.redactString(block.reason),
            blockerType: block.blockerType,
            details: block.details == null
                ? null
                : redactor.redactString(block.details!),
            reportedAtUtc: block.reportedAtUtc,
          );

    return SessionSnapshotHeader(
      schemaVersion: header.schemaVersion,
      savedAtUtc: header.savedAtUtc,
      sessionId: header.sessionId,
      sessionUuid: header.sessionUuid,
      sessionKey: header.sessionKey,
      modeId: header.modeId,
      executionRoots: header.executionRoots,
      workspaceBinding: header.workspaceBinding,
      jjTxContext: header.jjTxContext,
      counters: header.counters,
      modelState: header.modelState,
      quotaUsage: header.quotaUsage,
      suspendState: SessionSuspendState(
        suspended: header.suspendState.suspended,
        stopReasonDetail: header.suspendState.stopReasonDetail,
        pendingInput: redactedPending,
        blockReport: redactedBlock,
      ),
      pendingGrowthNotices: header.pendingGrowthNotices
          .map(redactor.redactString)
          .toList(growable: false),
    );
  }

  Future<_SessionIndexData> _readIndexMap() async {
    final file = File(indexFilePath);
    if (!file.existsSync()) {
      return _SessionIndexData.empty();
    }
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) {
        return _SessionIndexData.empty();
      }
      final bySessionId = <String, String>{};
      final rawBySess = decoded['bySessionId'];
      if (rawBySess is Map) {
        for (final entry in rawBySess.entries) {
          if (entry.value is String) {
            bySessionId[entry.key.toString()] = entry.value as String;
          }
        }
      }
      final byCanonicalKey = <String, String>{};
      final rawByKey = decoded['byCanonicalKey'];
      if (rawByKey is Map) {
        for (final entry in rawByKey.entries) {
          if (entry.value is String) {
            byCanonicalKey[entry.key.toString()] = entry.value as String;
          }
        }
      }
      final entriesByStem = <String, SessionIndexEntry>{};
      final rawEntries = decoded['entries'];
      if (rawEntries is Map) {
        for (final entry in rawEntries.entries) {
          if (entry.value is Map) {
            try {
              entriesByStem[entry.key.toString()] =
                  SessionIndexEntry.fromJson(_toStringKeyMap(entry.value as Map));
            } on FormatException {
              // Skip malformed index entry.
            }
          }
        }
      }
      return _SessionIndexData(
        bySessionId: bySessionId,
        byCanonicalKey: byCanonicalKey,
        entriesByStem: entriesByStem,
      );
    } on Object {
      return _SessionIndexData.empty();
    }
  }

  Future<void> _updateIndex(SessionIndexEntry entry) async {
    final index = await _readIndexMap();
    index.bySessionId[entry.sessionId] = entry.encodedFileStem;
    index.byCanonicalKey[entry.canonicalKey] = entry.encodedFileStem;
    index.entriesByStem[entry.encodedFileStem] = entry;
    await _writeIndexMap(index);
  }

  Future<void> _writeIndexMap(_SessionIndexData index) async {
    final payload = <String, dynamic>{
      'schemaVersion': 1,
      'bySessionId': index.bySessionId,
      'byCanonicalKey': index.byCanonicalKey,
      'entries': <String, dynamic>{
        for (final e in index.entriesByStem.entries) e.key: e.value.toJson(),
      },
    };
    await _writeTextAtomic(
      indexFilePath,
      '${const JsonEncoder.withIndent('  ').convert(payload)}\n',
    );
  }

  static Future<void> _writeTextAtomic(String targetPath, String content) =>
      AtomicFileWriter.writeStringAtomic(targetPath, content);
}

class _SessionIndexData {
  _SessionIndexData({
    required this.bySessionId,
    required this.byCanonicalKey,
    required this.entriesByStem,
  });

  factory _SessionIndexData.empty() => _SessionIndexData(
        bySessionId: <String, String>{},
        byCanonicalKey: <String, String>{},
        entriesByStem: <String, SessionIndexEntry>{},
      );

  final Map<String, String> bySessionId;
  final Map<String, String> byCanonicalKey;
  final Map<String, SessionIndexEntry> entriesByStem;
}

Map<String, dynamic> _toStringKeyMap(Map<dynamic, dynamic> raw) {
  return raw.map<String, dynamic>(
    (Object? k, Object? v) => MapEntry<String, dynamic>(k.toString(), v),
  );
}
