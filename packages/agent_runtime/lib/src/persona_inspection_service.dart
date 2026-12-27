import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import 'actor_session_manager.dart';
import 'persona/persona_directory_router.dart';
import 'context_inspection_service.dart';
import 'kernel_bootstrap.dart';
import 'model_resolver.dart';

/// Runtime service for zero-HTTP persona enumeration, persona file/skill/proposal inspection,
/// and session/offline skill listing extracted from `AcpServer` ([D-912], [D-1311]).
class PersonaInspectionService {
  const PersonaInspectionService({
    ContextInspectionService contextInspectionService =
        const ContextInspectionService(),
  }) : _contextInspectionService = contextInspectionService;

  final ContextInspectionService _contextInspectionService;

  /// Lists all personas in Bot Home, Bootstrap requirement, effective models, and skill counts
  /// with strictly ZERO HTTP calls ([D-912] §4.1, [D-1311], [D-1504]).
  Map<String, dynamic> listPersonas({
    required String? agentHomeDir,
    String? cwd,
    Iterable<ManagedActorSession> activeSessions =
        const <ManagedActorSession>[],
    String? startupModel,
    String? startupFallbackModel,
    String? startupReasoningEffort,
    List<String> skillsDirs = const <String>[],
    String? skillsDirEnv,
    String? openAiCompatBaseUrl,
    Map<String, String> providerBaseUrls = const <String, String>{},
    Map<String, String?>? directChatSessionSelectedModels,
  }) {
    if (agentHomeDir == null || agentHomeDir.trim().isEmpty) {
      return const <String, dynamic>{
        'botMode': false,
        'needsBootstrap': false,
        'personas': <Map<String, dynamic>>[],
      };
    }

    final homeDir = p.normalize(p.absolute(agentHomeDir.trim()));
    final effectiveCwd = (cwd != null && cwd.trim().isNotEmpty)
        ? p.normalize(p.absolute(cwd.trim()))
        : homeDir;
    final needsBootstrap = !File(p.join(homeDir, 'SOUL.md')).existsSync();
    final personaIds = listPersonaIdsInBotHome(homeDir);
    const skillLoader = SkillDirectoryLoader();
    const personaLoader = PersonaContextLoader();
    final sharedSkillsDir = p.join(homeDir, 'shared', 'skills');
    final sharedRegistry = skillLoader.loadFromScopedRoots(
      <ScopedSkillRoot>[
        ScopedSkillRoot(rootPath: sharedSkillsDir, scope: SkillScope.shared),
      ],
      captureSnapshot: false,
    );
    final sharedCount = sharedRegistry.allSkills.length;
    final allProposals = loadProposalJsonMaps(homeDir);
    final normHomeCmp = Platform.isWindows ? homeDir.toLowerCase() : homeDir;

    final entries = <Map<String, dynamic>>[];
    for (final personaId in personaIds) {
      final personaDir = personaId == 'default'
          ? homeDir
          : p.normalize(p.join(homeDir, 'profiles', personaId));

      PersonaManifest? manifest;
      var baseEffectiveModel = startupModel ??
          startupFallbackModel ??
          ModelResolver.stage1DefaultModelId;
      var baseModelResolutionLayer = startupModel != null
          ? ModelResolutionLayer.cliExplicitModel.wireValue
          : (startupFallbackModel != null
              ? ModelResolutionLayer.startupFallbackModel.wireValue
              : ModelResolutionLayer.defaultModel.wireValue);
      String? modelPolicyWarning;
      var effectiveReasoningEffort =
          ReasoningEffort.tryParse(startupReasoningEffort)?.wireValue;

      final inspectRes = _contextInspectionService.inspect(
        ContextInspectionRequest(
          cwd: effectiveCwd,
          agentHomeDir: homeDir,
          personaId: personaId,
          cliExplicitModel: startupModel,
          startupFallbackModel: startupFallbackModel,
          cliExplicitReasoningEffort: startupReasoningEffort,
          skillsDirs: skillsDirs,
          skillsDirEnv: skillsDirEnv,
          explicitOpenAiCompatBaseUrl: openAiCompatBaseUrl,
          providerBaseUrls: providerBaseUrls,
        ),
      );
      if (inspectRes.ok && inspectRes.value != null) {
        final report = inspectRes.value!;
        manifest = report.personaManifest;
        baseEffectiveModel = report.effectiveModel.canonicalId;
        baseModelResolutionLayer = report.selectedModelLayer.wireValue;
        effectiveReasoningEffort = report.requestedReasoningEffort?.wireValue;
      } else {
        // Fallback load manifest so policy-blocked or non-jj cwd cases never drop manifest to null ([D-1504]).
        final fallbackRoots = ExecutionRoots(
          targetWorkspaceDir: effectiveCwd,
          agentHomeDir: homeDir,
          personaId: personaId,
          personaDir: personaDir,
          isTargetDerivedFromAgentHome: HostPathUtils.pathsEqual(
            effectiveCwd,
            homeDir,
            makeAbsolute: true,
          ),
        );
        final personaRes = personaLoader.load(fallbackRoots);
        if (personaRes.ok && personaRes.value != null) {
          manifest = personaRes.value!.manifest;
        }
        modelPolicyWarning = inspectRes.error?.message;
        baseModelResolutionLayer = 'policy_blocked';
        final configuredModel =
            manifest?.preferredModel ?? manifest?.fallbackModel;
        baseEffectiveModel = configuredModel ??
            startupModel ??
            startupFallbackModel ??
            ModelResolver.stage1DefaultModelId;
        effectiveReasoningEffort =
            manifest?.preferredReasoningEffort?.wireValue ??
                effectiveReasoningEffort;
      }

      final configuredModel =
          manifest?.preferredModel ?? manifest?.fallbackModel;

      final activeContexts = <String>[];
      String? activeDirectChatSelectedModel;
      final expectedDirectContext = 'chat:direct:$personaId';
      for (final active in activeSessions) {
        final r = active.bootstrap.executionRoots;
        if (!r.isBotMode || r.agentHomeDir == null) {
          continue;
        }
        final activeHome = p.normalize(p.absolute(r.agentHomeDir!));
        final activeHomeCmp =
            Platform.isWindows ? activeHome.toLowerCase() : activeHome;
        final activePersona = r.personaId ?? 'default';
        if (activeHomeCmp == normHomeCmp &&
            activePersona.toLowerCase() == personaId.toLowerCase()) {
          activeContexts.add(active.sessionKey.contextId);
          if (active.sessionKey.contextId.toLowerCase() ==
              expectedDirectContext.toLowerCase()) {
            activeDirectChatSelectedModel =
                active.bootstrap.modelResolver.sessionSelectedModel;
          }
        }
      }

      String? sessionSelectedModel;
      if (directChatSessionSelectedModels != null &&
          directChatSessionSelectedModels.containsKey(personaId)) {
        final raw = directChatSessionSelectedModels[personaId]?.trim();
        sessionSelectedModel = (raw != null && raw.isNotEmpty) ? raw : null;
      } else {
        final raw = activeDirectChatSelectedModel?.trim();
        sessionSelectedModel = (raw != null && raw.isNotEmpty) ? raw : null;
      }

      final directChatEffectiveModel =
          sessionSelectedModel ?? baseEffectiveModel;
      final directChatModelResolutionLayer = sessionSelectedModel != null
          ? ModelResolutionLayer.sessionSelected.wireValue
          : baseModelResolutionLayer;

      final personalRegistry = skillLoader.loadFromScopedRoots(
        <ScopedSkillRoot>[
          ScopedSkillRoot(
            rootPath: p.join(personaDir, 'skills'),
            scope: SkillScope.persona,
          ),
        ],
        captureSnapshot: false,
      );
      final personalSkills = personalRegistry.allSkills;
      final verifiedCount = personalSkills
          .where(
            (s) =>
                s.maturity == SkillMaturity.verified ||
                s.maturity == SkillMaturity.core,
          )
          .length;

      final pendingProposals = allProposals
          .where((prop) {
            final propPersona = (prop['personaId'] as String?)?.trim() ?? '';
            final propStatus = (prop['status'] as String?)?.trim() ?? 'proposed';
            return propPersona.toLowerCase() == personaId.toLowerCase() &&
                propStatus == 'proposed';
          })
          .length;

      entries.add(<String, dynamic>{
        'personaId': personaId,
        'displayName': (manifest?.displayName != null &&
                manifest!.displayName!.trim().isNotEmpty)
            ? manifest.displayName!.trim()
            : (personaId == 'default' ? 'Partner Lead' : personaId),
        'icon': manifest?.icon,
        'roleDescription': extractPersonaRoleSummary(personaDir, personaId),
        'effectiveModel': baseEffectiveModel,
        'effectiveModelLayer': baseModelResolutionLayer,
        'modelResolutionLayer': baseModelResolutionLayer,
        'baseEffectiveModel': baseEffectiveModel,
        'baseModelResolutionLayer': baseModelResolutionLayer,
        'sessionSelectedModel': sessionSelectedModel,
        'directChatEffectiveModel': directChatEffectiveModel,
        'directChatModelResolutionLayer': directChatModelResolutionLayer,
        'modelPolicyWarning': modelPolicyWarning,
        'configuredModel': configuredModel,
        'preferredReasoningEffort':
            manifest?.preferredReasoningEffort?.wireValue,
        'effectiveReasoningEffort': effectiveReasoningEffort,
        'manifest': manifest?.toJson(),
        'personalSkillCount': personalSkills.length,
        'verifiedSkillCount': verifiedCount,
        'sharedSkillCount': sharedCount,
        'pendingProposalCount': pendingProposals,
        'activeSessions': activeContexts,
      });
    }

    return <String, dynamic>{
      'botMode': true,
      'agentHomeDir': homeDir,
      'needsBootstrap': needsBootstrap,
      'personas': entries,
    };
  }

  /// Inspects a specific persona's 4 definition files, manifest, effective model,
  /// skills, and proposals with strictly ZERO HTTP calls ([D-912] §4.1, [D-1311]).
  Future<SyscallResult<Map<String, dynamic>>> inspectPersona({
    required String agentHomeDir,
    required String personaId,
    String? cwd,
    String? startupModel,
    String? startupFallbackModel,
    String? startupReasoningEffort,
    List<String> skillsDirs = const <String>[],
    String? skillsDirEnv,
    String? openAiCompatBaseUrl,
    Map<String, String> providerBaseUrls = const <String, String>{},
  }) async {
    final homeDir = p.normalize(p.absolute(agentHomeDir.trim()));
    final trimmedPersonaId = personaId.trim();
    final canonicalPersonaId = resolveExistingPersonaIdInBotHome(
      homeDir,
      trimmedPersonaId,
    );
    if (canonicalPersonaId == null) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'PERSONA_NOT_FOUND',
          message:
              'ENOENT: PERSONA_NOT_FOUND: Persona "$trimmedPersonaId" does not exist in "$homeDir".',
        ),
      );
    }

    final effectiveCwd =
        (cwd != null && cwd.trim().isNotEmpty) ? cwd.trim() : homeDir;

    final inspectRes = _contextInspectionService.inspect(
      ContextInspectionRequest(
        cwd: effectiveCwd,
        agentHomeDir: homeDir,
        personaId: canonicalPersonaId,
        cliExplicitModel: startupModel,
        startupFallbackModel: startupFallbackModel,
        cliExplicitReasoningEffort: startupReasoningEffort,
        skillsDirs: skillsDirs,
        skillsDirEnv: skillsDirEnv,
        explicitOpenAiCompatBaseUrl: openAiCompatBaseUrl,
        providerBaseUrls: providerBaseUrls,
      ),
    );
    if (!inspectRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(inspectRes.error!);
    }
    final report = inspectRes.value!;

    final redactor = SecretRedactor()
      ..registerFromEnvironment(Platform.environment);
    LlmEnvLoader(
      sessionCwd: effectiveCwd,
      agentHomeDir: homeDir,
      redactor: redactor,
    );

    final personaDir = canonicalPersonaId == 'default'
        ? homeDir
        : p.normalize(p.join(homeDir, 'profiles', canonicalPersonaId));
    final fsDriver = HostFsDriver(
      namespace: VfsNamespace(workspaceHostRoot: homeDir),
    );

    final filesMap = <String, dynamic>{
      'WORKSPACE.md': await inspectPersonaFile(
        fsDriver: fsDriver,
        homeDir: homeDir,
        hostPath: p.join(homeDir, 'WORKSPACE.md'),
        redactor: redactor,
      ),
      'SOUL.md': await inspectPersonaFile(
        fsDriver: fsDriver,
        homeDir: homeDir,
        hostPath: p.join(personaDir, 'SOUL.md'),
        redactor: redactor,
      ),
      'AGENTS.md': await inspectPersonaFile(
        fsDriver: fsDriver,
        homeDir: homeDir,
        hostPath: p.join(personaDir, 'AGENTS.md'),
        redactor: redactor,
      ),
      'MEMORY.md': await inspectPersonaFile(
        fsDriver: fsDriver,
        homeDir: homeDir,
        hostPath: p.join(personaDir, 'MEMORY.md'),
        redactor: redactor,
      ),
    };

    final personalSkills = inspectSkillsDirectory(
      p.join(personaDir, 'skills'),
      scope: SkillScope.persona,
      redactor: redactor,
    );
    final sharedSkills = inspectSkillsDirectory(
      p.join(homeDir, 'shared', 'skills'),
      scope: SkillScope.shared,
      redactor: redactor,
    );

    final proposals = loadProposalJsonMaps(
      homeDir,
      personaFilter: canonicalPersonaId,
      redactor: redactor,
    );

    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'personaId': canonicalPersonaId,
      'agentHomeDir': homeDir,
      'icon': report.personaManifest?.icon,
      'manifest': report.personaManifest?.toJson(),
      'effectiveModel': report.effectiveModel.canonicalId,
      'modelResolutionReason': report.selectedModelLayer.wireValue,
      'reasoningEffortResolution': report.reasoningEffortResolution,
      'files': filesMap,
      'personalSkills': personalSkills,
      'sharedSkills': sharedSkills,
      'proposals': proposals,
    });
  }

  /// Lists accessible, capability-hidden, and skipped skills for a live session ([D-806], [D-1311]).
  Map<String, dynamic> listSkillsForSession({
    required String sessionId,
    required KernelBootstrap bootstrap,
  }) {
    final registry = bootstrap.skillRegistry;
    final accessible = registry.listAccessibleBy(
      bootstrap.pcb.cspace,
      bootstrap.namespace,
    );
    final accessibleNames =
        accessible.map((s) => s.name.toLowerCase()).toSet();

    final accessibleJson = accessible
        .map(
          (s) => <String, dynamic>{
            'name': s.name,
            'description': s.description,
            'maturity': s.maturity.wireValue,
            'scope': s.scope.wireValue,
            'version': s.version,
            'stats': s.stats.toJson(),
            'sourcePath': s.hostFilePath,
            'snapshotSha256': s.snapshotSha256,
            'requiredCapabilities':
                s.requiredCapabilities.map((c) => c.name).toList(),
          },
        )
        .toList(growable: false);

    final hiddenByCap = <Map<String, dynamic>>[];
    for (final s in registry.allSkills) {
      if (!accessibleNames.contains(s.name.toLowerCase())) {
        hiddenByCap.add(<String, dynamic>{
          'name': s.name,
          'sourcePath': s.hostFilePath,
          'requiredCapabilities':
              s.requiredCapabilities.map((c) => c.name).toList(),
        });
      }
    }

    final skippedJson = registry.skipped
        .map(
          (d) => <String, dynamic>{
            'sourcePath': d.sourcePath,
            'reason': d.reason,
            'message': d.message,
          },
        )
        .toList(growable: false);

    return <String, dynamic>{
      'sessionId': sessionId,
      'accessible': accessibleJson,
      'hiddenByCapabilities': hiddenByCap,
      'skipped': skippedJson,
    };
  }

  /// Lists skills offline via [ContextInspectionService] when no active `sessionId` is supplied ([D-806], [D-1311]).
  SyscallResult<Map<String, dynamic>> listSkillsOffline(
    ContextInspectionRequest request,
  ) {
    final inspectRes = _contextInspectionService.inspect(request);
    if (!inspectRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(inspectRes.error!);
    }
    final inspectMap = inspectRes.value!.toJson();
    final skillsMap = inspectMap['skills'] is Map
        ? Map<String, dynamic>.from(inspectMap['skills'] as Map)
        : const <String, dynamic>{};
    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'accessible': skillsMap['accessible'] ?? const <Object>[],
      'hiddenByCapabilities':
          skillsMap['hiddenByCapabilities'] ?? const <Object>[],
      'skipped': skillsMap['skipped'] ?? const <Object>[],
    });
  }

  /// Extracts a short role summary line from `AGENTS.md` (falls back to default lead label).
  static String extractPersonaRoleSummary(
    String personaDir,
    String personaId,
  ) {
    final agentsFile = File(p.join(personaDir, 'AGENTS.md'));
    if (agentsFile.existsSync()) {
      try {
        for (final line
            in const LineSplitter().convert(agentsFile.readAsStringSync())) {
          final trimmed = line.trim();
          if (trimmed.isEmpty ||
              trimmed.startsWith('#') ||
              trimmed.startsWith('---')) {
            continue;
          }
          return trimmed.length > 160 ? trimmed.substring(0, 160) : trimmed;
        }
      } on Object {
        // Ignore unreadable AGENTS.md during listing.
      }
    }
    return personaId == 'default' ? 'Root coordinator bot' : '';
  }

  /// Reads, hashes, and redacts a persona definition file (`WORKSPACE.md` / `SOUL.md` / `AGENTS.md` / `MEMORY.md`).
  static Future<Map<String, dynamic>> inspectPersonaFile({
    required HostFsDriver fsDriver,
    required String homeDir,
    required String hostPath,
    required SecretRedactor redactor,
  }) async {
    final file = File(hostPath);
    if (!file.existsSync()) {
      return <String, dynamic>{
        'exists': false,
        'path': hostPath,
        'charCount': 0,
        'sha256': null,
        'content': '',
      };
    }
    var raw = '';
    try {
      raw = await file.readAsString();
    } on Object {
      raw = '';
    }
    String? digest;
    try {
      final relPosix =
          p.relative(hostPath, from: homeDir).replaceAll('\\', '/');
      if (!relPosix.startsWith('..')) {
        final readRes = await fsDriver.readLines(
          path: '/workspace/$relPosix',
          startLine: 1,
          endLine: 1,
        );
        if (readRes.ok && readRes.value != null) {
          digest = readRes.value!['sha256'] as String?;
        }
      }
    } on Object {
      digest = null;
    }
    final redacted = redactor.redactString(raw);
    return <String, dynamic>{
      'exists': true,
      'path': hostPath,
      'charCount': redacted.length,
      'sha256': digest,
      'content': redacted,
    };
  }

  /// Loads and inspects all skills under [skillsDirPath], including body markdown and auxiliary resource files.
  static List<Map<String, dynamic>> inspectSkillsDirectory(
    String skillsDirPath, {
    required SkillScope scope,
    required SecretRedactor redactor,
  }) {
    const loader = SkillDirectoryLoader();
    final registry = loader.loadFromScopedRoots(
      <ScopedSkillRoot>[
        ScopedSkillRoot(rootPath: skillsDirPath, scope: scope),
      ],
      captureSnapshot: true,
    );
    final out = <Map<String, dynamic>>[];
    for (final manifest in registry.allSkills) {
      var bodyMarkdown = '';
      try {
        final raw = File(manifest.hostFilePath).readAsStringSync();
        final parsed = SkillFrontmatterCodec.parse(raw);
        bodyMarkdown = parsed.ok ? parsed.document!.bodyMarkdown : raw;
      } on Object {
        bodyMarkdown = '';
      }
      final resourceFiles = <String>[];
      final skillDir = Directory(manifest.hostDirectoryPath);
      if (skillDir.existsSync()) {
        try {
          for (final entity
              in skillDir.listSync(recursive: true, followLinks: false)) {
            if (entity is! File) {
              continue;
            }
            final rel = p
                .relative(entity.path, from: skillDir.path)
                .replaceAll('\\', '/');
            if (rel != 'SKILL.md') {
              resourceFiles.add(rel);
            }
          }
          resourceFiles.sort();
        } on Object {
          // Best-effort resource listing.
        }
      }
      out.add(<String, dynamic>{
        'name': manifest.name,
        'description': redactor.redactString(manifest.description),
        'maturity': manifest.maturity.wireValue,
        'scope': manifest.scope.wireValue,
        'version': manifest.version,
        'requiredCapabilities': manifest.requiredCapabilities
            .map((c) => c.name)
            .toList(growable: false),
        'stats': manifest.stats.toJson(),
        'bodyMarkdown': redactor.redactString(bodyMarkdown),
        'resourceFiles': resourceFiles,
      });
    }
    return out;
  }

  /// Loads `shared_skill_*.json` proposal documents from `<homeDir>/board/proposals`.
  static List<Map<String, dynamic>> loadProposalJsonMaps(
    String homeDir, {
    String? personaFilter,
    SecretRedactor? redactor,
  }) {
    final proposalsDir = Directory(p.join(homeDir, 'board', 'proposals'));
    if (!proposalsDir.existsSync()) {
      return const <Map<String, dynamic>>[];
    }
    final files = <File>[];
    try {
      for (final entity in proposalsDir.listSync(followLinks: false)) {
        if (entity is! File) {
          continue;
        }
        final base = p.basename(entity.path);
        if (!base.startsWith('shared_skill_') || !base.endsWith('.json')) {
          continue;
        }
        if (personaFilter != null) {
          final prefix = 'shared_skill_${personaFilter.toLowerCase()}_';
          if (!base.toLowerCase().startsWith(prefix)) {
            continue;
          }
        }
        files.add(entity);
      }
    } on FileSystemException {
      return const <Map<String, dynamic>>[];
    }
    files.sort((a, b) => a.path.compareTo(b.path));

    final result = <Map<String, dynamic>>[];
    for (final file in files) {
      try {
        final decoded = jsonDecode(file.readAsStringSync());
        if (decoded is Map) {
          final map = Map<String, dynamic>.from(decoded);
          map.putIfAbsent('fileName', () => p.basename(file.path));
          result.add(
            redactor != null
                ? Map<String, dynamic>.from(redactor.redactJson(map) as Map)
                : map,
          );
        }
      } on Object {
        // Ignore malformed proposal files without crashing inspection.
      }
    }
    return result;
  }
}
