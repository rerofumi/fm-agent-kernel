import 'dart:convert';

/// Human-readable and JSON formatters for `context inspect`, `/skills`, and `/growth` ([D-807], [D-811]).
///
/// Placed strictly under `lib/src/cli/` and NOT exported from `lib/agent_acp.dart`
/// to preserve `E3-3` and `E3-4` architectural boundaries.
final class ContextInspectFormatter {
  const ContextInspectFormatter._();

  /// Formats a `_fm_agent_os/context_inspect` payload as indented JSON.
  static String formatJson(Map<String, dynamic> report) {
    return const JsonEncoder.withIndent('  ').convert(report);
  }

  /// Formats a `_fm_agent_os/context_inspect` payload as a concise diagnostic report.
  static String formatText(Map<String, dynamic> report) {
    final buf = StringBuffer();
    final roots = _asMap(report['executionRoots']);
    final runPhase = report['runPhase'] ?? 'task';
    final generation = report['snapshotGeneration'] ?? 1;
    final manifest = _asMap(report['personaManifest']);
    final slots = _asList(report['slots']);
    final truncationNotice = report['truncationNotice'] as String?;
    final skills = _asMap(report['skills']);
    final modelRes = _asMap(report['modelResolution']);
    final cache = _asMap(report['cacheEligibility']);

    buf.writeln('=== Context Inspection ===');
    buf.writeln('Mode           : ${roots['mode'] ?? 'mode_a'} (phase=$runPhase, generation=$generation)');
    buf.writeln('Target Repo    : ${roots['targetWorkspaceDir'] ?? '(none)'}');
    if (roots['agentHomeDir'] != null) {
      buf.writeln('Bot Home       : ${roots['agentHomeDir']}');
      buf.writeln('Persona        : ${roots['personaId'] ?? 'default'} (${roots['personaDir'] ?? ''})');
      buf.writeln('Derived From   : ${roots['isTargetDerivedFromAgentHome'] ?? false}');
    }
    buf.writeln('State Root     : ${roots['stateRootDir'] ?? roots['targetWorkspaceDir'] ?? '(none)'}');

    if (manifest.isNotEmpty) {
      buf.writeln('');
      buf.writeln('--- Persona Manifest ---');
      buf.writeln('Display Name   : ${manifest['displayName'] ?? '(unset)'}');
      buf.writeln('Preferred Model: ${manifest['preferredModel'] ?? '(unset)'}');
      if (manifest['fallbackModel'] != null) {
        buf.writeln('Fallback Model : ${manifest['fallbackModel']}');
      }
      if (manifest['preferredReasoningEffort'] != null) {
        buf.writeln('Preferred Effort: ${manifest['preferredReasoningEffort']}');
      }
      if (manifest['temperature'] != null) {
        buf.writeln('Temperature    : ${manifest['temperature']}');
      }
    }

    buf.writeln('');
    buf.writeln('--- Model Resolution ---');
    buf.writeln('Effective Model: ${modelRes['effectiveModel'] ?? '(unknown)'}');
    buf.writeln('Selected Layer : ${modelRes['selectedLayer'] ?? '(unknown)'}');
    buf.writeln('Policy Source  : ${modelRes['policySourcePath'] ?? '(defaults)'}');

    final effortRes = _asMap(report['reasoningEffortResolution']);
    if (effortRes.isNotEmpty) {
      final requested = effortRes['requestedEffort'] ?? 'default (unset)';
      final selectedLayer = effortRes['selectedLayer'] ?? 'unspecified';
      final wireField = effortRes['predictedWireField'];
      final wireValue = effortRes['predictedWireValue'];
      final predictedWire = wireField != null
          ? '$wireField=$wireValue'
          : '(omitted)';
      final shifted = effortRes['shifted'] == true;
      buf.writeln('');
      buf.writeln('--- Reasoning Effort ---');
      buf.writeln('Requested      : $requested');
      buf.writeln('Selected Layer : $selectedLayer');
      buf.writeln('Predicted Wire : $predictedWire');
      buf.writeln('Shifted        : $shifted');
    }

    buf.writeln('');
    buf.writeln('--- Context Slots (Segment 0) ---');
    for (final rawSlot in slots) {
      final slot = _asMap(rawSlot);
      final order = slot['order'] ?? '?';
      final slotId = slot['slotId'] ?? 'unknown';
      final included = slot['included'] == true;
      if (!included) {
        buf.writeln('  [$order] $slotId: (omitted)');
        continue;
      }
      final origChars = slot['originalChars'] ?? 0;
      final compChars = slot['compiledChars'] ?? 0;
      final tokens = slot['estimatedTokens'] ?? 0;
      final truncated = slot['truncated'] == true ? ' [TRUNCATED]' : '';
      final src = slot['sourcePath'] != null ? ' src=${slot['sourcePath']}' : '';
      buf.writeln(
        '  [$order] $slotId: $origChars->$compChars chars (~$tokens tok)$truncated$src',
      );
    }
    if (truncationNotice != null && truncationNotice.trim().isNotEmpty) {
      buf.writeln('  Notice: $truncationNotice');
    }

    final accessible = _asList(skills['accessible']);
    final hidden = _asList(skills['hiddenByCapabilities']);
    final skipped = _asList(skills['skipped']);
    final searchRoots = _asList(skills['searchRoots']);

    buf.writeln('');
    buf.writeln(
      '--- Skills (accessible=${accessible.length}, hidden=${hidden.length}, skipped=${skipped.length}) ---',
    );
    for (final root in searchRoots) {
      buf.writeln('  searchRoot: $root');
    }
    for (final rawSkill in accessible) {
      final s = _asMap(rawSkill);
      buf.writeln(
        '  * ${s['name']} [${s['maturity'] ?? 'verified'}/${s['scope'] ?? 'external'} v${s['version'] ?? 1}] - ${s['description'] ?? ''}',
      );
    }
    for (final rawHidden in hidden) {
      final h = _asMap(rawHidden);
      buf.writeln(
        '  ! hidden: ${h['name']} (required=${h['requiredCapabilities'] ?? const <Object>[]})',
      );
    }
    for (final rawSkip in skipped) {
      final sk = _asMap(rawSkip);
      buf.writeln(
        '  - skipped: ${sk['sourcePath'] ?? '(unknown)'} [${sk['reason'] ?? ''}]',
      );
    }

    buf.writeln('');
    buf.writeln('--- Prompt Cache Eligibility ---');
    buf.writeln(
      'Segment 0 Est. : ${cache['estimatedSegment0TotalTokens'] ?? 0} tok '
      '(instruction=${cache['estimatedInstructionTokens'] ?? 0}, tools=${cache['estimatedToolSchemaTokens'] ?? 0})',
    );
    buf.writeln(
      'Min Threshold  : ${cache['providerMinCacheTokens'] ?? 0} tok '
      '(eligible=${cache['meetsMinCacheThreshold'] ?? false})',
    );

    final mountedServices = _asList(report['mountedServices']);
    buf.writeln('');
    if (mountedServices.isEmpty) {
      buf.writeln('Mounted Services: none');
    } else {
      buf.writeln('--- Mounted Services (${mountedServices.length}) ---');
      for (final rawService in mountedServices) {
        final s = _asMap(rawService);
        final counts = _asMap(s['commandCounts']);
        final scopes = _asList(s['grantedScopes']);
        final rights = _asList(s['grantedRights']);
        final direct = counts['direct'] ?? 0;
        final discoverable = counts['discoverable'] ?? 0;
        final hidden = counts['hidden'] ?? 0;
        final scopePart = scopes.isNotEmpty
            ? ' scopes=[${scopes.join(', ')}]'
            : '';
        final rightsPart = rights.isNotEmpty
            ? ' rights=[${rights.join(', ')}]'
            : '';
        final estTotal = s['estimatedSegment0Tokens'];
        final estTools = s['estimatedToolSchemaTokens'];
        final estIndex = s['estimatedServiceIndexTokens'];
        final tokenPart =
            (estTotal != null || estTools != null || estIndex != null)
                ? ', ~${estTotal ?? 0} tok [tools=${estTools ?? 0}, index=${estIndex ?? 0}]'
                : '';
        buf.writeln(
          '  * ${s['id']} v${s['version'] ?? '?'} '
          '(direct=$direct, discoverable=$discoverable, hidden=$hidden$tokenPart)'
          '$scopePart$rightsPart',
        );
      }
    }

    return buf.toString().trimRight();
  }

  /// Formats a `_fm_agent_os/skills_list` response for CLI `/skills`.
  static String formatSkillsList(Map<String, dynamic> response) {
    final accessible = _asList(response['accessible']);
    final hidden = _asList(response['hiddenByCapabilities']);
    final skipped = _asList(response['skipped']);

    final buf = StringBuffer();
    buf.writeln(
      '[Skills] accessible=${accessible.length} hidden=${hidden.length} skipped=${skipped.length}',
    );
    if (accessible.isEmpty) {
      buf.writeln('  (no accessible skills)');
    } else {
      for (final rawSkill in accessible) {
        final s = _asMap(rawSkill);
        final stats = _asMap(s['stats']);
        final statsPart = stats.isNotEmpty
            ? ' stats=(act:${stats['activatedCount'] ?? 0}, ok:${stats['successCount'] ?? 0}, rework:${stats['reworkCount'] ?? 0})'
            : '';
        buf.writeln(
          '  * ${s['name']} [${s['maturity'] ?? 'verified'}/${s['scope'] ?? 'external'} v${s['version'] ?? 1}]$statsPart - ${s['description'] ?? ''}',
        );
      }
    }
    for (final rawHidden in hidden) {
      final h = _asMap(rawHidden);
      buf.writeln('  ! hidden: ${h['name']}');
    }
    for (final rawSkip in skipped) {
      final sk = _asMap(rawSkip);
      buf.writeln('  - skipped: ${sk['sourcePath']} (${sk['reason']})');
    }
    return buf.toString().trimRight();
  }

  /// Formats a `_fm_agent_os/growth_timeline` response for CLI `/growth`.
  static String formatGrowthTimeline(Map<String, dynamic> response) {
    final commits = _asList(response['commits']);
    final conflicts = _asList(response['conflictPendingJobs']);

    final buf = StringBuffer();
    buf.writeln(
      '[Growth Timeline] commits=${commits.length} conflictPending=${conflicts.length}',
    );
    if (commits.isEmpty) {
      buf.writeln('  (no [growth:*] or [genesis:*] commits yet)');
    } else {
      for (final rawCommit in commits) {
        final c = _asMap(rawCommit);
        buf.writeln('  ${c['changeId']}  ${c['description']}');
      }
    }
    if (conflicts.isNotEmpty) {
      buf.writeln('--- Conflict Pending Jobs ---');
      for (final rawJob in conflicts) {
        final j = _asMap(rawJob);
        final result = _asMap(j['result']);
        final files = _asList(result['conflictedFiles']);
        buf.writeln(
          '  ! job=${j['jobId']} persona=${j['personaId']} change=${result['conflictedChangeId'] ?? '(none)'} files=[${files.join(', ')}]',
        );
      }
    }
    return buf.toString().trimRight();
  }

  static Map<String, dynamic> _asMap(Object? value) {
    if (value is Map) {
      return Map<String, dynamic>.from(value);
    }
    return const <String, dynamic>{};
  }

  static List<Object?> _asList(Object? value) {
    if (value is List) {
      return value;
    }
    return const <Object?>[];
  }
}
