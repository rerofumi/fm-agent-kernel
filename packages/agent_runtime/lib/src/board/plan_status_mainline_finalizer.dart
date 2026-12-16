import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

/// Result returned when [PlanStatusMainlineFinalizer] atomically closes
/// `<planDir>/90_status.md` and `docs/plan_index.md` on mainline ([D-1814]).
class PlanFinalizerResult {
  const PlanFinalizerResult({
    required this.finalizerChangeId,
    required this.finalizerCommitId,
    required this.opId,
    required this.targetChangeIds,
    this.alreadyFinalized = false,
  });

  final String finalizerChangeId;
  final String finalizerCommitId;
  final String opId;
  final List<String> targetChangeIds;
  final bool alreadyFinalized;
}

/// Deterministic, zero-LLM mainline finalizer for `Kind: acceptance` plans ([D-1814]).
///
/// Validates 5+1 fail-closed preconditions before touching any file on disk,
/// atomically updates `<planDir>/90_status.md` (`state: accepting -> state: done`
/// and the 6-item `## 本流統合状態` block) plus `docs/plan_index.md` (`done` + UTC date),
/// and commits ONLY those 2 files with `jj commit -m ... -- <paths...>` while leaving
/// `<planDir>/progress/*.md` and any unrelated dirty `@` WIP `H` untouched.
class PlanStatusMainlineFinalizer {
  const PlanStatusMainlineFinalizer({
    required this.clock,
  });

  final DateTime Function() clock;

  static final RegExp _stateAcceptingPattern = RegExp(
    r'^(?:-\s*)?state:\s*accepting\b.*$',
    multiLine: true,
  );
  static final RegExp _stateDonePattern = RegExp(
    r'^(?:-\s*)?state:\s*done\b',
    multiLine: true,
  );
  static final RegExp _targetChangeIdsLinePattern = RegExp(
    r'^-\s*(?:\*\*対象\s*`?changeId`?\*\*|対象\s*`?changeId`?)\s*:\s*(.+)$',
    multiLine: true,
  );
  static final RegExp _reqSectionPattern = RegExp(
    r'^##\s+REQ\s*の実装・受け入れ[^\r\n]*$',
    multiLine: true,
  );
  static final RegExp _mainlineStatusHeadingPattern = RegExp(
    r'^##\s+本流統合状態[^\r\n]*$',
    multiLine: true,
  );
  static final RegExp _currentProgressHeadingPattern = RegExp(
    r'^##\s+(?:現在の進行|現在の状態)[^\r\n]*$',
    multiLine: true,
  );
  static final RegExp _nextH2HeadingPattern = RegExp(
    r'^##\s+',
    multiLine: true,
  );
  static final RegExp _passValuePattern = RegExp(
    r'^pass(?:\s|$|\(|（|:)',
    caseSensitive: false,
  );
  static final RegExp _markdownLinkPattern = RegExp(
    r'^\[([^\]]+)\]\([^)]+\)$',
  );
  static final RegExp _separatorCellPattern = RegExp(r'^:?-{2,}:?$');

  /// Validates and atomically commits plan finalization under [jjDriver.runSerialized].
  ///
  /// Lock hierarchy: callers holding Level 1 (`WorkspaceTaskLedger._cardMutex`)
  /// invoke this method, which acquires Level 2 (`jjDriver.runSerialized`) -> Level 3 (`JjCliRunner`).
  Future<SyscallResult<PlanFinalizerResult>> finalize({
    required BoardCard acceptanceCard,
    required AoDevCardHeader header,
    required List<BoardCard> allCards,
    required JjDriver jjDriver,
  }) async {
    if (!header.isAcceptance) {
      return const SyscallResult<PlanFinalizerResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'PLAN_FINALIZER_FAILED',
          message: 'PlanStatusMainlineFinalizer only applies to Kind: acceptance cards.',
          recoverable: true,
        ),
      );
    }

    // Stage 1: Path boundary validation (no `..`, no symlink escape, regular files).
    final normPlanDir = header.planDir;
    if (!normPlanDir.startsWith('docs/plan_') ||
        normPlanDir.contains('..') ||
        p.isAbsolute(normPlanDir)) {
      return SyscallResult<PlanFinalizerResult>.failure(
        _fail('Plan path "$normPlanDir" violates docs/plan_* boundary.'),
      );
    }

    final hostRoot = p.normalize(p.absolute(jjDriver.workspaceHostRoot));
    final String realHostRoot;
    try {
      realHostRoot = p.normalize(
        Directory(hostRoot).resolveSymbolicLinksSync(),
      );
    } on FileSystemException catch (e) {
      return SyscallResult<PlanFinalizerResult>.failure(
        _fail('Cannot resolve target repository root "$hostRoot": ${e.message}'),
      );
    }

    final planSegments = normPlanDir.split('/');
    final planDirPath = p.joinAll(<String>[hostRoot, ...planSegments]);
    final statusRelPath = '$normPlanDir/90_status.md';
    const planIndexRelPath = 'docs/plan_index.md';
    final statusPath = p.join(planDirPath, '90_status.md');
    final planIndexPath = p.join(hostRoot, 'docs', 'plan_index.md');

    final pathCheckErr = _validateSafeRegularFile(
      filePath: statusPath,
      realHostRoot: realHostRoot,
      displayPath: statusRelPath,
    ) ??
        _validateSafeRegularFile(
          filePath: planIndexPath,
          realHostRoot: realHostRoot,
          displayPath: planIndexRelPath,
        );
    if (pathCheckErr != null) {
      return SyscallResult<PlanFinalizerResult>.failure(pathCheckErr);
    }

    // Stage 2: Read and validate 90_status.md state (`state: accepting` or idempotent `state: done`).
    final String statusContent;
    final String planIndexContent;
    try {
      statusContent = await File(statusPath).readAsString();
      planIndexContent = await File(planIndexPath).readAsString();
    } on Object catch (e) {
      return SyscallResult<PlanFinalizerResult>.failure(
        _fail('Failed to read plan status/index files: $e'),
      );
    }

    final existingFinalizerCommitId = acceptanceCard.finalizerCommitId?.trim();
    if (_stateDonePattern.hasMatch(statusContent) &&
        existingFinalizerCommitId != null &&
        existingFinalizerCommitId.isNotEmpty) {
      return SyscallResult<PlanFinalizerResult>.success(
        PlanFinalizerResult(
          finalizerChangeId: acceptanceCard.finalizerChangeId?.trim() ?? '',
          finalizerCommitId: existingFinalizerCommitId,
          opId: acceptanceCard.integrationOpId?.trim() ?? '',
          targetChangeIds: _collectTargetChangeIds(
            normPlanDir: normPlanDir,
            acceptanceCard: acceptanceCard,
            allCards: allCards,
            statusContent: statusContent,
          ),
          alreadyFinalized: true,
        ),
      );
    }

    if (!_stateAcceptingPattern.hasMatch(statusContent)) {
      return SyscallResult<PlanFinalizerResult>.failure(
        _fail(
          '90_status.md at "$statusRelPath" must have "state: accepting" before finalization.',
        ),
      );
    }

    // Stage 4 (pure, zero side effects): Validate all `今回実装` REQs in `## REQの実装・受け入れ` have `Acceptance: pass`.
    final reqCheckErr = _validateImplementedReqsPass(statusContent);
    if (reqCheckErr != null) {
      return SyscallResult<PlanFinalizerResult>.failure(reqCheckErr);
    }

    // Stage 5 (pure, zero side effects): Validate `docs/plan_index.md` contains exactly 1 row for this plan.
    final planFolderName = p.posix.basename(normPlanDir);
    final utcNow = clock().toUtc();
    final todayYmd =
        '${utcNow.year.toString().padLeft(4, '0')}-${utcNow.month.toString().padLeft(2, '0')}-${utcNow.day.toString().padLeft(2, '0')}';
    final planIndexUpdate = _computeUpdatedPlanIndex(
      planIndexContent: planIndexContent,
      planFolderName: planFolderName,
      todayYmd: todayYmd,
    );
    if (!planIndexUpdate.ok) {
      return SyscallResult<PlanFinalizerResult>.failure(planIndexUpdate.error!);
    }

    // Stage 3 + Stage 6 + Atomic Commit under Level 2 `jjDriver.runSerialized`.
    final targetChangeIds = _collectTargetChangeIds(
      normPlanDir: normPlanDir,
      acceptanceCard: acceptanceCard,
      allCards: allCards,
      statusContent: statusContent,
    );

    final nextStatusContent = _computeUpdatedStatusMd(
      statusContent: statusContent,
      targetChangeIds: targetChangeIds,
      integratedCommitId: acceptanceCard.integratedCommitId,
    );

    return jjDriver.runSerialized(() async {
      final cli = jjDriver.cliRunner;

      final preOpRes = await cli.readCurrentOpId(
        ignoreWorkingCopy: false,
        autoUpdateStale: true,
      );
      if (!preOpRes.ok) {
        return SyscallResult<PlanFinalizerResult>.failure(preOpRes.error!);
      }
      final preOpId = preOpRes.value!;

      // Verify mainline @ and @- are conflict-free.
      final headLogRes = await cli.logJson(
        revset: '@ | (@- ~ root())',
        ignoreWorkingCopy: true,
      );
      if (!headLogRes.ok) {
        return SyscallResult<PlanFinalizerResult>.failure(headLogRes.error!);
      }
      for (final row in headLogRes.value!) {
        if (row['conflict'] == true) {
          return SyscallResult<PlanFinalizerResult>.failure(
            _fail('Mainline @ or @- contains unresolved conflicts.'),
          );
        }
      }

      // Stage 3: Verify all target changeIds are reachable in mainline history and conflict-free.
      for (final changeId in targetChangeIds) {
        final reachRes = await cli.logJson(
          revset: '((::@- ~ root()) | (::@ ~ root())) & (change_id($changeId) ~ root())',
          limit: 2,
          ignoreWorkingCopy: true,
        );
        if (!reachRes.ok) {
          return SyscallResult<PlanFinalizerResult>.failure(reachRes.error!);
        }
        if (reachRes.value!.isEmpty) {
          return SyscallResult<PlanFinalizerResult>.failure(
            _fail(
              'Target changeId "$changeId" for plan "$planFolderName" has not reached mainline history.',
            ),
          );
        }
        if (reachRes.value!.any((r) => r['conflict'] == true)) {
          return SyscallResult<PlanFinalizerResult>.failure(
            _fail(
              'Target changeId "$changeId" in mainline history contains unresolved conflicts.',
            ),
          );
        }
      }

      // Stage 6: Ensure human uncommitted `@` does not have unsaved edits to these 2 files.
      final dirtyCheckRes = await cli.diffSummary(
        rev: '@',
        paths: <String>[statusRelPath, planIndexRelPath],
        ignoreWorkingCopy: true,
      );
      if (!dirtyCheckRes.ok) {
        return SyscallResult<PlanFinalizerResult>.failure(dirtyCheckRes.error!);
      }
      if (dirtyCheckRes.value!.trim().isNotEmpty) {
        return SyscallResult<PlanFinalizerResult>.failure(
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: PendingInputPrompt.reasonMainlineWorkingCopyConflict,
            message:
                'Mainline @ has uncommitted modifications to "$statusRelPath" or "$planIndexRelPath"; refusing to overwrite.',
            recoverable: true,
          ),
        );
      }

      // Atomic write via temp files + path-scoped jj commit.
      try {
        await _atomicWriteString(statusPath, nextStatusContent);
        await _atomicWriteString(planIndexPath, planIndexUpdate.value!);
      } on Object catch (e) {
        await cli.opRestore(opId: preOpId);
        return SyscallResult<PlanFinalizerResult>.failure(
          _fail('Failed to write updated plan status/index files: $e'),
        );
      }

      final commitMsg =
          'finalize(${acceptanceCard.cardId}): close $planFolderName 90_status.md and plan_index.md';
      final commitRes = await cli.commitPaths(
        message: commitMsg,
        paths: <String>[statusRelPath, planIndexRelPath],
      );
      if (!commitRes.ok) {
        await cli.opRestore(opId: preOpId);
        return SyscallResult<PlanFinalizerResult>.failure(commitRes.error!);
      }

      final committedLogRes = await cli.logJson(
        revset: '@- & ~root()',
        limit: 1,
        ignoreWorkingCopy: true,
      );
      if (!committedLogRes.ok || committedLogRes.value!.isEmpty) {
        await cli.opRestore(opId: preOpId);
        return SyscallResult<PlanFinalizerResult>.failure(
          committedLogRes.error ??
              _fail('Failed to inspect finalizer commit at @-.'),
        );
      }
      final fRow = committedLogRes.value!.first;
      final finalizerChangeId = (fRow['change_id'] as String?)?.trim() ?? '';
      final finalizerCommitId = (fRow['commit_id'] as String?)?.trim() ?? '';
      final postOpRes = await cli.readCurrentOpId(ignoreWorkingCopy: true);

      return SyscallResult<PlanFinalizerResult>.success(
        PlanFinalizerResult(
          finalizerChangeId: finalizerChangeId,
          finalizerCommitId: finalizerCommitId,
          opId: postOpRes.ok ? postOpRes.value! : preOpId,
          targetChangeIds: List<String>.unmodifiable(targetChangeIds),
        ),
      );
    });
  }

  /// Updates the `## 本流統合状態` section of `90_status.md` after plan-level squash
  /// using the immutable [squashedChangeId] to avoid SHA-1 self-reference cycles ([D-1815]).
  static String updateStatusMdForPlanSquash(
    String currentContent,
    String squashedChangeId,
  ) {
    final newline = currentContent.contains('\r\n') ? '\r\n' : '\n';
    final normalizedLines = currentContent.split(RegExp(r'\r?\n'));
    var inMainlineSection = false;
    var updatedCommitLine = false;
    var updatedMethodLine = false;

    final commitLine =
        '- **確定 `commitId`**: `change_id:$squashedChangeId`（確定 40 文字 `commitId` はカード討論ログ `plan_squashed` を参照）';
    final methodLine =
        '- **統合手段**: `Plan Squash (1確定コミット圧縮: squashedChangeId=$squashedChangeId)`';

    final out = <String>[];
    for (var i = 0; i < normalizedLines.length; i++) {
      final line = normalizedLines[i];
      if (RegExp(r'^##\s+').hasMatch(line)) {
        if (inMainlineSection) {
          if (!updatedCommitLine) {
            out.add(commitLine);
            updatedCommitLine = true;
          }
          if (!updatedMethodLine) {
            out.add(methodLine);
            updatedMethodLine = true;
          }
        }
        inMainlineSection = _mainlineStatusHeadingPattern.hasMatch(line);
        out.add(line);
        continue;
      }

      if (inMainlineSection) {
        if (RegExp(r'^-\s*(?:\*\*確定\s*`?commitId`?\*\*|確定\s*`?commitId`?)\s*:')
            .hasMatch(line)) {
          out.add(commitLine);
          updatedCommitLine = true;
          continue;
        }
        if (RegExp(r'^-\s*(?:\*\*統合手段\*\*|統合手段)\s*:').hasMatch(line)) {
          out.add(methodLine);
          updatedMethodLine = true;
          continue;
        }
      }
      out.add(line);
    }

    if (inMainlineSection) {
      if (!updatedCommitLine) {
        out.add(commitLine);
      }
      if (!updatedMethodLine) {
        out.add(methodLine);
      }
    }

    return out.join(newline);
  }

  static SyscallError? _validateSafeRegularFile({
    required String filePath,
    required String realHostRoot,
    required String displayPath,
  }) {
    final entityType = FileSystemEntity.typeSync(filePath, followLinks: false);
    if (entityType == FileSystemEntityType.notFound) {
      return _fail('Required file "$displayPath" does not exist.');
    }
    if (entityType == FileSystemEntityType.link ||
        entityType != FileSystemEntityType.file) {
      return _fail(
        'Required path "$displayPath" must be a regular non-symlink file.',
      );
    }
    try {
      final resolved = p.normalize(File(filePath).resolveSymbolicLinksSync());
      final rootPrefix = realHostRoot.endsWith(p.separator)
          ? realHostRoot
          : '$realHostRoot${p.separator}';
      final insideRoot = HostPathUtils.pathsEqual(resolved, realHostRoot) ||
          (Platform.isWindows
              ? resolved.toLowerCase().startsWith(rootPrefix.toLowerCase())
              : resolved.startsWith(rootPrefix));
      if (!insideRoot) {
        return _fail(
          'Path "$displayPath" escapes repository root "$realHostRoot" via symlink.',
        );
      }
    } on FileSystemException catch (e) {
      return _fail('Failed to resolve "$displayPath": ${e.message}');
    }
    return null;
  }

  static List<String> _collectTargetChangeIds({
    required String normPlanDir,
    required BoardCard acceptanceCard,
    required List<BoardCard> allCards,
    required String statusContent,
  }) {
    final result = <String>[];
    final seen = <String>{};

    void addCandidate(String? raw) {
      if (raw == null) {
        return;
      }
      final trimmed = raw.trim();
      if (JjCliRunner.validJjChangeIdPattern.hasMatch(trimmed) &&
          seen.add(trimmed)) {
        result.add(trimmed);
      }
    }

    for (final c in allCards) {
      final h = c.parseAoDevHeader();
      if (h == null || h.planDir != normPlanDir) {
        continue;
      }
      if (c.state == BoardCardState.done &&
          c.integrationStatus == BoardIntegrationStatus.integrated) {
        addCandidate(c.workingChangeId);
      }
    }
    if (acceptanceCard.integrationStatus == BoardIntegrationStatus.integrated) {
      addCandidate(acceptanceCard.workingChangeId);
    }

    final match = _targetChangeIdsLinePattern.firstMatch(statusContent);
    if (match != null) {
      final rawList = match.group(1)!.replaceAll('`', ' ');
      for (final token in rawList.split(RegExp(r'[\s,|<>()]+'))) {
        addCandidate(token);
      }
    }

    return result;
  }

  static SyscallError? _validateImplementedReqsPass(String statusContent) {
    final secMatch = _reqSectionPattern.firstMatch(statusContent);
    if (secMatch == null) {
      return _fail(
        '90_status.md is missing "## REQの実装・受け入れ" section.',
      );
    }
    final afterHeading = statusContent.substring(secMatch.end);
    final lines = afterHeading.split(RegExp(r'\r?\n'));

    final tableLines = <String>[];
    var inTable = false;
    for (final line in lines) {
      final trimmed = line.trim();
      if (!inTable) {
        if (trimmed.isEmpty) {
          continue;
        }
        if (trimmed.startsWith('|')) {
          inTable = true;
          tableLines.add(trimmed);
          continue;
        }
        if (trimmed.startsWith('## ')) {
          break;
        }
        // Ignore short explanatory prose before table, stop if next section.
        continue;
      } else {
        if (trimmed.startsWith('|')) {
          tableLines.add(trimmed);
        } else {
          break;
        }
      }
    }

    if (tableLines.length < 3) {
      return _fail(
        '90_status.md "## REQの実装・受け入れ" table is missing or empty.',
      );
    }

    final headers = _parseMarkdownTableCells(tableLines.first)
        .map((c) => _stripCellDecorations(c).toLowerCase())
        .toList(growable: false);

    final idIdx = headers.indexWhere((h) => h == 'id' || h == 'req');
    final stateIdx = headers.indexWhere((h) => h == '状態');
    final acceptanceIdx = headers.indexWhere((h) => h == 'acceptance');
    if (idIdx < 0 || stateIdx < 0 || acceptanceIdx < 0) {
      return _fail(
        '90_status.md REQ table must contain ID/REQ, 状態, and Acceptance columns.',
      );
    }

    var implementedCount = 0;
    final failedReqs = <String>[];
    for (var i = 1; i < tableLines.length; i++) {
      final cells = _parseMarkdownTableCells(tableLines[i]);
      if (cells.isEmpty ||
          cells.every((c) => _separatorCellPattern.hasMatch(c.trim()))) {
        continue;
      }
      if (cells.length <= idIdx ||
          cells.length <= stateIdx ||
          cells.length <= acceptanceIdx) {
        continue;
      }
      final reqId = _stripCellDecorations(cells[idIdx]);
      final reqState = _stripCellDecorations(cells[stateIdx]);
      final acceptanceVal = _stripCellDecorations(cells[acceptanceIdx]);
      if (reqState == '今回実装') {
        implementedCount += 1;
        if (!_passValuePattern.hasMatch(acceptanceVal)) {
          failedReqs.add(
            '$reqId (Acceptance=${acceptanceVal.isEmpty ? "<empty>" : acceptanceVal})',
          );
        }
      }
    }

    if (implementedCount == 0) {
      return _fail(
        '90_status.md has zero "今回実装" REQ rows to finalize.',
      );
    }
    if (failedReqs.isNotEmpty) {
      return _fail(
        'All "今回実装" REQ rows must be "pass", but found: ${failedReqs.join(', ')}.',
      );
    }
    return null;
  }

  static SyscallResult<String> _computeUpdatedPlanIndex({
    required String planIndexContent,
    required String planFolderName,
    required String todayYmd,
  }) {
    final newline = planIndexContent.contains('\r\n') ? '\r\n' : '\n';
    final lines = planIndexContent.split(RegExp(r'\r?\n'));

    var planCol = -1;
    var stateCol = -1;
    var completedCol = -1;
    var inTable = false;
    final matchedRows = <({int rowIdx, int stateCol, int completedCol})>[];

    for (var i = 0; i < lines.length; i++) {
      final trimmed = lines[i].trim();
      if (!trimmed.startsWith('|')) {
        if (inTable) {
          // Reset in case there are multiple tables in plan_index.md.
          inTable = false;
          planCol = -1;
          stateCol = -1;
          completedCol = -1;
        }
        continue;
      }

      final cells = _parseMarkdownTableCells(trimmed);
      if (!inTable) {
        final normHeaders = cells
            .map((c) => _stripCellDecorations(c).toLowerCase())
            .toList(growable: false);
        final pIdx = normHeaders.indexOf('plan');
        final sIdx = normHeaders.indexOf('state');
        final cIdx = normHeaders.indexOf('completed');
        if (pIdx >= 0 && sIdx >= 0 && cIdx >= 0) {
          inTable = true;
          planCol = pIdx;
          stateCol = sIdx;
          completedCol = cIdx;
        }
        continue;
      }

      if (cells.every((c) => _separatorCellPattern.hasMatch(c.trim()))) {
        continue;
      }
      if (cells.length <= planCol ||
          cells.length <= stateCol ||
          cells.length <= completedCol) {
        continue;
      }

      var planCell = _stripCellDecorations(cells[planCol]);
      final linkMatch = _markdownLinkPattern.firstMatch(planCell);
      if (linkMatch != null) {
        planCell = _stripCellDecorations(linkMatch.group(1)!);
      }
      if (planCell == planFolderName) {
        matchedRows.add(
          (rowIdx: i, stateCol: stateCol, completedCol: completedCol),
        );
      }
    }

    if (matchedRows.length != 1) {
      return SyscallResult<String>.failure(
        _fail(
          'Expected exactly 1 row for "$planFolderName" in docs/plan_index.md, found ${matchedRows.length}.',
        ),
      );
    }

    final matched = matchedRows.first;
    final targetIdx = matched.rowIdx;
    final cells = _parseMarkdownTableCells(lines[targetIdx].trim())
        .map((c) => c.trim())
        .toList(growable: true);
    cells[matched.stateCol] = 'done';
    cells[matched.completedCol] = todayYmd;
    lines[targetIdx] = '| ${cells.join(' | ')} |';

    return SyscallResult<String>.success(lines.join(newline));
  }

  static String _computeUpdatedStatusMd({
    required String statusContent,
    required List<String> targetChangeIds,
    required String? integratedCommitId,
  }) {
    final newline = statusContent.contains('\r\n') ? '\r\n' : '\n';
    var next = statusContent.replaceFirst(_stateAcceptingPattern, 'state: done');

    final changeIdsText =
        targetChangeIds.isEmpty ? '-' : targetChangeIds.join(', ');
    final commitText =
        (integratedCommitId != null && integratedCommitId.trim().isNotEmpty)
            ? integratedCommitId.trim()
            : '-';

    final sixLines = <String>[
      '- **統合状態**: `統合済み`',
      '- **対象 `changeId`**: `$changeIdsText`',
      '- **確定 `commitId`**: `$commitText`',
      '- **統合手段**: `BoardMainlineIntegrator (jj new + PlanStatusMainlineFinalizer)`',
      '- **統合者**: `system:auto_integrator`',
      '- **統合後検証結果**: `全対象changeId本流到達: OK / 全今回実装REQ pass: OK / hasConflicts=false: OK`',
    ];

    final headingMatch = _mainlineStatusHeadingPattern.firstMatch(next);
    if (headingMatch != null) {
      final afterHeadingStart = headingMatch.end;
      final rest = next.substring(afterHeadingStart);
      final nextSecMatch = _nextH2HeadingPattern.firstMatch(rest);
      final bodyBlock = '$newline${sixLines.join(newline)}$newline';
      if (nextSecMatch != null) {
        next = '${next.substring(0, afterHeadingStart)}'
            '$bodyBlock$newline'
            '${rest.substring(nextSecMatch.start)}';
      } else {
        next = '${next.substring(0, afterHeadingStart)}$bodyBlock';
      }
      return next;
    }

    // Insert section right after `## 現在の進行` / `## 現在の状態`, or append at end.
    final insertedSection =
        '## 本流統合状態$newline${sixLines.join(newline)}$newline';
    final progressMatch = _currentProgressHeadingPattern.firstMatch(next);
    if (progressMatch != null) {
      final rest = next.substring(progressMatch.end);
      final nextSecMatch = _nextH2HeadingPattern.firstMatch(rest);
      if (nextSecMatch != null) {
        final insertAt = progressMatch.end + nextSecMatch.start;
        return '${next.substring(0, insertAt)}$insertedSection$newline${next.substring(insertAt)}';
      }
    }

    final trailingSep = next.endsWith('\n') ? newline : '$newline$newline';
    return '$next$trailingSep$insertedSection';
  }

  static List<String> _parseMarkdownTableCells(String trimmedRow) {
    var inner = trimmedRow.trim();
    if (inner.startsWith('|')) {
      inner = inner.substring(1);
    }
    if (inner.endsWith('|')) {
      inner = inner.substring(0, inner.length - 1);
    }
    return inner.split('|');
  }

  static String _stripCellDecorations(String raw) {
    var s = raw.trim();
    var changed = true;
    while (changed) {
      changed = false;
      if (s.startsWith('**') && s.endsWith('**') && s.length >= 4) {
        s = s.substring(2, s.length - 2).trim();
        changed = true;
      } else if (s.startsWith('`') && s.endsWith('`') && s.length >= 2) {
        s = s.substring(1, s.length - 1).trim();
        changed = true;
      }
    }
    return s;
  }

  static Future<void> _atomicWriteString(String path, String content) async {
    final target = File(path);
    final tmpPath =
        '$path.tmp.${DateTime.now().microsecondsSinceEpoch}';
    final tmp = File(tmpPath);
    try {
      await tmp.writeAsString(content, flush: true);
      await tmp.rename(target.path);
    } catch (_) {
      if (tmp.existsSync()) {
        try {
          tmp.deleteSync();
        } catch (_) {}
      }
      rethrow;
    }
  }

  static SyscallError _fail(String message) => SyscallError(
        code: SyscallErrorCode.econflict,
        reason: PendingInputPrompt.reasonPlanFinalizerFailed,
        message: message,
        recoverable: true,
      );
}
