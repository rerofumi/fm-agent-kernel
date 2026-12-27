import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';

import 'acp_rpc_params.dart';

/// Handles persona inspection & lifecycle management RPCs ([D-1921]):
/// `persona_list`, `persona_inspect`, `persona_create`, `persona_update`, and `persona_delete`.
class PersonaRpcHandlers {
  const PersonaRpcHandlers(this.host);

  final AcpServerHost host;

  static const Set<String> _manifestParamKeys = <String>{
    'displayName',
    'icon',
    'preferredModel',
    'fallbackModel',
    'preferredReasoningEffort',
    'temperature',
    'allowedTools',
    'writableSubpaths',
  };

  /// Lists all personas in Bot Home, Bootstrap requirement, effective models, and skill counts with ZERO HTTP calls ([D-912] §4.1, [D-1504], [D-1513]).
  Future<Map<String, dynamic>> onPersonaList(
    Map<String, dynamic> params,
  ) async {
    final reader = AcpRpcParams(params);
    final homeDir = await host.resolveOptionalAgentHomeDir(params);
    final cwd = reader.optionalNonEmptyString('cwd') ??
        host.resolveActiveWorkspaceCwd(params);

    Map<String, String?>? directChatSelectedModels;
    if (homeDir != null && homeDir.trim().isNotEmpty) {
      final collected = <String, String?>{};
      for (final active in host.actorManager.activeSessions) {
        final roots = active.bootstrap.executionRoots;
        if (!roots.isBotMode || roots.agentHomeDir == null) {
          continue;
        }
        if (!acpPathsEqual(roots.agentHomeDir!, homeDir)) {
          continue;
        }
        final pid = roots.personaId ?? 'default';
        if (active.sessionKey.contextId.toLowerCase() ==
            'chat:direct:${pid.toLowerCase()}') {
          collected[pid] = active.bootstrap.modelResolver.sessionSelectedModel;
        }
      }

      final snapshotStore = SessionSnapshotStore(stateRootDir: homeDir);
      for (final pid in listPersonaIdsInBotHome(homeDir)) {
        if (collected.containsKey(pid)) {
          continue;
        }
        final key = SessionKey(personaId: pid, contextId: 'chat:direct:$pid');
        final snapPath = snapshotStore.snapshotFilePathForKey(key);
        if (!File(snapPath).existsSync()) {
          continue;
        }
        final snapRes = await snapshotStore.loadBySessionKey(key);
        if (snapRes.ok && snapRes.value != null) {
          final savedModel = snapRes.value!.header.modelState.sessionSelectedModel;
          if (savedModel != null && savedModel.trim().isNotEmpty) {
            collected[pid] = savedModel.trim();
          }
        }
      }
      directChatSelectedModels = collected;
    }

    return host.personaInspectionService.listPersonas(
      agentHomeDir: homeDir,
      cwd: cwd,
      activeSessions: host.actorManager.activeSessions,
      startupModel: host.config.startupModel,
      startupFallbackModel: host.config.startupFallbackModel,
      startupReasoningEffort: host.config.startupReasoningEffort,
      skillsDirs: host.config.skillsDirs,
      skillsDirEnv: host.config.skillsDirEnv,
      openAiCompatBaseUrl: host.config.openAiCompatBaseUrl,
      providerBaseUrls: host.config.effectiveProviderBaseUrls,
      directChatSessionSelectedModels: directChatSelectedModels,
    );
  }

  /// Inspects a specific persona's 4 definition files, manifest, effective model, skills, and proposals with ZERO HTTP calls ([D-912] §4.1).
  Future<Map<String, dynamic>> onPersonaInspect(
    Map<String, dynamic> params,
  ) async {
    final homeDir = await host.resolveRequiredAgentHomeDir(
      params,
      missingReason: 'PERSONA_INSPECT_REQUIRES_BOT_HOME',
    );
    final reader = AcpRpcParams(params);
    final personaId = reader.requireString('personaId');
    final cwd = reader.optionalNonEmptyString('cwd') ??
        host.resolveActiveWorkspaceCwd(params);

    final res = await host.personaInspectionService.inspectPersona(
      agentHomeDir: homeDir,
      personaId: personaId,
      cwd: cwd,
      startupModel: host.config.startupModel,
      startupFallbackModel: host.config.startupFallbackModel,
      startupReasoningEffort: host.config.startupReasoningEffort,
      skillsDirs: host.config.skillsDirs,
      skillsDirEnv: host.config.skillsDirEnv,
      openAiCompatBaseUrl: host.config.openAiCompatBaseUrl,
      providerBaseUrls: host.config.effectiveProviderBaseUrls,
    );
    if (!res.ok) {
      throwSyscallRpcError(
        res.error!,
        mapEnoentToInvalidParams: true,
      );
    }
    return res.value!;
  }

  /// Creates a new sub-profile under `<agentHomeDir>/profiles/<personaId>/` ([D-1405], [D-1414]).
  Future<Map<String, dynamic>> onPersonaCreate(
    Map<String, dynamic> params,
  ) async {
    final homeDir = await host.resolveRequiredAgentHomeDir(
      params,
      missingReason: 'PERSONA_MANAGE_REQUIRES_BOT_HOME',
    );
    final reader = AcpRpcParams(params);
    final personaId = reader.requireString('personaId');
    final cwd =
        reader.optionalNonEmptyString('cwd') ?? host.activeWorkspaceCwd ?? homeDir;

    final displayName = reader.optionalString('displayName', trim: true);
    final icon = reader.optionalString('icon', trim: true);
    final preferredModel = reader.optionalNonEmptyString('preferredModel');
    final fallbackModel = reader.optionalNonEmptyString('fallbackModel');
    final rawEffort =
        reader.optionalString('preferredReasoningEffort', trim: true);
    final temperature = reader.optionalDouble('temperature');
    final allowedTools = reader.optionalStringList(
      'allowedTools',
      trimItems: true,
      allowEmptyItems: false,
    );
    final writableSubpaths = reader.optionalStringList(
      'writableSubpaths',
      trimItems: true,
      allowEmptyItems: false,
    );
    final soulMd = reader.optionalString('soulMd');
    final agentsMd = reader.optionalString('agentsMd');
    final memoryMd = reader.optionalString('memoryMd');
    final workspaceMd = reader.optionalString('workspaceMd');

    final manifest = PersonaManifest(
      personaId: personaId,
      displayName: displayName,
      icon: icon,
      preferredModel: preferredModel,
      fallbackModel: fallbackModel,
      temperature: temperature,
      allowedTools: allowedTools,
      writableSubpaths: writableSubpaths,
    );

    final policy = host.resolvePolicyForBoardScope(
      agentHomeDir: homeDir,
      cwd: cwd,
    );

    final res = await host.personaManagementService.createPersona(
      agentHomeDir: homeDir,
      personaId: personaId,
      manifest: manifest,
      rawPreferredReasoningEffort: rawEffort,
      soulMd: soulMd,
      agentsMd: agentsMd,
      memoryMd: memoryMd,
      workspaceMd: workspaceMd,
      modelPolicy: policy,
    );
    if (!res.ok) {
      throwSyscallRpcError(res.error!, mapEnoentToInvalidParams: true);
    }

    final mutation = res.value!;
    final inspectRes = await host.personaInspectionService.inspectPersona(
      agentHomeDir: homeDir,
      personaId: mutation.personaId,
      cwd: cwd,
      startupModel: host.config.startupModel,
      startupFallbackModel: host.config.startupFallbackModel,
      startupReasoningEffort: host.config.startupReasoningEffort,
      skillsDirs: host.config.skillsDirs,
      skillsDirEnv: host.config.skillsDirEnv,
      openAiCompatBaseUrl: host.config.openAiCompatBaseUrl,
      providerBaseUrls: host.config.effectiveProviderBaseUrls,
    );

    return <String, dynamic>{
      'created': true,
      'reloadedSessionCount': mutation.reloadedSessionCount,
      'persona': inspectRes.ok
          ? inspectRes.value!
          : <String, dynamic>{
              'personaId': mutation.personaId,
            },
    };
  }

  /// Updates an existing persona (`default` or `profiles/<personaId>/`) and triggers
  /// automatic `context_reload` ([D-1405], [D-1414]).
  Future<Map<String, dynamic>> onPersonaUpdate(
    Map<String, dynamic> params,
  ) async {
    final homeDir = await host.resolveRequiredAgentHomeDir(
      params,
      missingReason: 'PERSONA_MANAGE_REQUIRES_BOT_HOME',
    );
    final reader = AcpRpcParams(params);
    final personaId = reader.requireString('personaId');
    final cwd =
        reader.optionalNonEmptyString('cwd') ?? host.activeWorkspaceCwd ?? homeDir;

    final hasManifestField = _manifestParamKeys.any(params.containsKey);
    PersonaManifest? mergedManifest;
    String? rawEffort;

    if (hasManifestField) {
      // Load existing manifest so unspecified fields remain intact on partial update.
      PersonaManifest? existingManifest;
      final canonical =
          resolveExistingPersonaIdInBotHome(homeDir, personaId);
      if (canonical != null) {
        final rootsRes = ExecutionRootsResolver.resolve(
          cwd: cwd,
          agentHomeDir: homeDir,
          personaId: canonical,
        );
        if (rootsRes.ok) {
          final loaded = const PersonaContextLoader().load(rootsRes.value!);
          if (loaded.ok) {
            existingManifest = loaded.value!.manifest;
          }
        }
      }

      final displayName = params.containsKey('displayName')
          ? reader.optionalString('displayName', trim: true)
          : existingManifest?.displayName;
      final icon = params.containsKey('icon')
          ? reader.optionalString('icon', trim: true)
          : existingManifest?.icon;
      final preferredModel = params.containsKey('preferredModel')
          ? reader.optionalNonEmptyString('preferredModel')
          : existingManifest?.preferredModel;
      final fallbackModel = params.containsKey('fallbackModel')
          ? reader.optionalNonEmptyString('fallbackModel')
          : existingManifest?.fallbackModel;
      final temperature = params.containsKey('temperature')
          ? reader.optionalDouble('temperature')
          : existingManifest?.temperature;
      final allowedTools = params.containsKey('allowedTools')
          ? reader.optionalStringList(
              'allowedTools',
              trimItems: true,
              allowEmptyItems: false,
            )
          : existingManifest?.allowedTools;
      final writableSubpaths = params.containsKey('writableSubpaths')
          ? reader.optionalStringList(
              'writableSubpaths',
              trimItems: true,
              allowEmptyItems: false,
            )
          : existingManifest?.writableSubpaths;

      ReasoningEffort? existingEffort =
          existingManifest?.preferredReasoningEffort;
      if (params.containsKey('preferredReasoningEffort')) {
        rawEffort = reader.optionalString(
          'preferredReasoningEffort',
          trim: true,
        );
        if (rawEffort == null || rawEffort.isEmpty) {
          existingEffort = null;
          rawEffort = null;
        }
      }

      mergedManifest = PersonaManifest(
        personaId: canonical ?? personaId,
        displayName: displayName,
        icon: icon,
        preferredModel: preferredModel,
        fallbackModel: fallbackModel,
        preferredReasoningEffort: existingEffort,
        temperature: temperature,
        allowedTools: allowedTools,
        writableSubpaths: writableSubpaths,
      );
    }

    final soulMd = reader.optionalString('soulMd');
    final agentsMd = reader.optionalString('agentsMd');
    final memoryMd = reader.optionalString('memoryMd');
    final workspaceMd = reader.optionalString('workspaceMd');

    final policy = host.resolvePolicyForBoardScope(
      agentHomeDir: homeDir,
      cwd: cwd,
    );

    final res = await host.personaManagementService.updatePersona(
      agentHomeDir: homeDir,
      personaId: personaId,
      manifest: mergedManifest,
      rawPreferredReasoningEffort: rawEffort,
      soulMd: soulMd,
      agentsMd: agentsMd,
      memoryMd: memoryMd,
      workspaceMd: workspaceMd,
      modelPolicy: policy,
    );
    if (!res.ok) {
      throwSyscallRpcError(res.error!, mapEnoentToInvalidParams: true);
    }

    final mutation = res.value!;
    final inspectRes = await host.personaInspectionService.inspectPersona(
      agentHomeDir: homeDir,
      personaId: mutation.personaId,
      cwd: cwd,
      startupModel: host.config.startupModel,
      startupFallbackModel: host.config.startupFallbackModel,
      startupReasoningEffort: host.config.startupReasoningEffort,
      skillsDirs: host.config.skillsDirs,
      skillsDirEnv: host.config.skillsDirEnv,
      openAiCompatBaseUrl: host.config.openAiCompatBaseUrl,
      providerBaseUrls: host.config.effectiveProviderBaseUrls,
    );

    return <String, dynamic>{
      'updated': true,
      'reloadedSessionCount': mutation.reloadedSessionCount,
      'persona': inspectRes.ok
          ? inspectRes.value!
          : <String, dynamic>{
              'personaId': mutation.personaId,
            },
    };
  }

  /// Archives `<agentHomeDir>/profiles/<personaId>` into `.agent_os/archived_profiles/` ([D-1405], [D-1414]).
  Future<Map<String, dynamic>> onPersonaDelete(
    Map<String, dynamic> params,
  ) async {
    final homeDir = await host.resolveRequiredAgentHomeDir(
      params,
      missingReason: 'PERSONA_MANAGE_REQUIRES_BOT_HOME',
    );
    final reader = AcpRpcParams(params);
    final personaId = reader.requireString('personaId');

    final res = await host.personaManagementService.deletePersona(
      agentHomeDir: homeDir,
      personaId: personaId,
    );
    if (!res.ok) {
      throwSyscallRpcError(res.error!, mapEnoentToInvalidParams: true);
    }

    final mutation = res.value!;
    return <String, dynamic>{
      'deleted': true,
      'personaId': mutation.personaId,
      'reloadedSessionCount': mutation.reloadedSessionCount,
      if (mutation.archivedPath != null) 'archivedPath': mutation.archivedPath,
    };
  }
}
