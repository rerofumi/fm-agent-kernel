import 'package:agent_domain/agent_domain.dart';
import 'package:agent_kernel/agent_kernel.dart';

import 'session_snapshot_models.dart';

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
/// `encrypted_content`, and `reasoning.encrypted.data`) ([D-817] §5.3, `PT-02` Q2.3, [D-1911]).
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
/// all other Page Table metadata ([D-817] §5.3, [D-1911]).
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

/// Redacts human-readable text fields in [SessionSnapshotHeader] before saving ([D-817] §5.3, [D-1911]).
SessionSnapshotHeader redactSnapshotHeader(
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
