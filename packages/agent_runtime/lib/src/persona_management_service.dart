import 'dart:async';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import 'actor_session_manager.dart';
import 'board/board_coordinator.dart';

/// Lifecycle event kinds emitted by [PersonaManagementService] ([D-1405], [D-1414]).
enum PersonaEventKind {
  personaCreated('persona_created'),
  personaUpdated('persona_updated'),
  personaDeleted('persona_deleted');

  const PersonaEventKind(this.wireValue);

  final String wireValue;
}

/// Real-time notification payload for `_fm_agent_os/persona_event` ([D-1405], [D-1414]).
class PersonaEvent {
  const PersonaEvent({
    required this.kind,
    required this.agentHomeDir,
    required this.personaId,
    required this.reloadedSessionCount,
    required this.timestampUtc,
    this.archivedPath,
  });

  final PersonaEventKind kind;
  final String agentHomeDir;
  final String personaId;
  final int reloadedSessionCount;
  final String timestampUtc;
  final String? archivedPath;

  String get eventKind => kind.wireValue;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'eventKind': kind.wireValue,
        'agentHomeDir': agentHomeDir,
        'personaId': personaId,
        'reloadedSessionCount': reloadedSessionCount,
        'timestampUtc': timestampUtc,
        if (archivedPath != null) 'archivedPath': archivedPath,
      };
}

/// Structured result returned by [PersonaManagementService] mutations ([D-1405]).
class PersonaMutationResult {
  const PersonaMutationResult({
    required this.personaId,
    required this.agentHomeDir,
    required this.reloadedSessionCount,
    required this.event,
    this.archivedPath,
  });

  final String personaId;
  final String agentHomeDir;
  final int reloadedSessionCount;
  final PersonaEvent event;
  final String? archivedPath;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'personaId': personaId,
        'agentHomeDir': agentHomeDir,
        'reloadedSessionCount': reloadedSessionCount,
        if (archivedPath != null) 'archivedPath': archivedPath,
        'event': event.toJson(),
      };
}

/// External active-reference guard invoked by [PersonaManagementService.deletePersona]
/// before any archive side effect ([D-2008]).
///
/// Returns a non-null [SyscallError] (e.g. `ECONFLICT: PERSONA_IN_USE`) to reject
/// deletion with zero side effects, or `null` to allow it. Ring 1 services such as
/// `KanbanSystemService` register a guard during `onMount` that checks unfinished
/// cards assigned to / reviewed by the persona.
typedef PersonaUsageGuard = FutureOr<SyscallError?> Function({
  required String agentHomeDir,
  required String canonicalPersonaId,
});

/// Host-side CRUD service for Bot-home persona profiles with strict zero-side-effect
/// pre-validation, Level 2 Bot-home mutex serialization, active-usage protection,
/// archive deletion, and automatic `context_reload` propagation ([D-1405]).
class PersonaManagementService {
  PersonaManagementService({
    JjRepositoryLockRegistry? repoLockRegistry,
    this.actorSessionManager,
    this.boardCoordinatorProvider,
    List<PersonaUsageGuard> usageGuards = const <PersonaUsageGuard>[],
    PersonaProfileWriter? writer,
    SecretRedactor? redactor,
    DateTime Function()? clock,
    this.onEvent,
  })  : _repoLockRegistry = repoLockRegistry ?? JjRepositoryLockRegistry(),
        _usageGuards = List<PersonaUsageGuard>.of(usageGuards),
        _writer = writer ?? PersonaProfileWriter(redactor: redactor, clock: clock),
        _clock = clock ?? DateTime.now;

  final JjRepositoryLockRegistry _repoLockRegistry;
  final ActorSessionManager? actorSessionManager;

  /// Legacy board-based in-use provider kept for migration compatibility ([D-2008]).
  ///
  /// Deprecated in favour of [usageGuards] / [addUsageGuard]; removal is WP-3B.
  final BoardCoordinator? Function(String agentHomeDir)?
      boardCoordinatorProvider;
  final List<PersonaUsageGuard> _usageGuards;
  final PersonaProfileWriter _writer;
  final DateTime Function() _clock;

  /// Registers an active-reference guard (invoked by Ring 1 services during `onMount`) ([D-2008]).
  void addUsageGuard(PersonaUsageGuard guard) {
    _usageGuards.add(guard);
  }

  /// Currently registered [PersonaUsageGuard]s, in registration order.
  List<PersonaUsageGuard> get usageGuards =>
      List<PersonaUsageGuard>.unmodifiable(_usageGuards);

  /// Optional synchronous listener invoked after persistence and mutex release.
  void Function(PersonaEvent event)? onEvent;

  final StreamController<PersonaEvent> _eventController =
      StreamController<PersonaEvent>.broadcast();
  bool _disposed = false;

  /// Broadcast stream of persona lifecycle events.
  Stream<PersonaEvent> get events => _eventController.stream;

  /// Creates a new sub-profile under `<agentHomeDir>/profiles/<personaId>/` ([D-1405]).
  Future<SyscallResult<PersonaMutationResult>> createPersona({
    required String agentHomeDir,
    required String personaId,
    PersonaManifest? manifest,
    String? rawPreferredReasoningEffort,
    String? soulMd,
    String? agentsMd,
    String? memoryMd,
    String? workspaceMd,
    ModelPolicy? modelPolicy,
  }) async {
    final homeErr = _validateAgentHomeDir(agentHomeDir);
    if (homeErr != null) {
      return SyscallResult<PersonaMutationResult>.failure(homeErr);
    }
    final homeDir = p.normalize(p.absolute(agentHomeDir.trim()));
    final trimmedId = personaId.trim();
    final lowerId = trimmedId.toLowerCase();

    if (trimmedId.isEmpty) {
      return const SyscallResult<PersonaMutationResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_PERSONA_ID',
          message: 'personaId must be a non-empty string.',
          recoverable: true,
        ),
      );
    }

    if (lowerId == 'default') {
      return const SyscallResult<PersonaMutationResult>.failure(
        SyscallError(
          code: SyscallErrorCode.eexist,
          reason: 'PERSONA_ALREADY_EXISTS',
          message: 'Persona "default" already exists in Bot Home.',
          recoverable: true,
        ),
      );
    }

    if (PersonaProfileWriter.reservedPersonaIds.contains(lowerId)) {
      return SyscallResult<PersonaMutationResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'RESERVED_PERSONA_ID',
          message: 'Persona ID "$trimmedId" is reserved and cannot be created.',
          recoverable: true,
        ),
      );
    }

    if (!ExecutionRoots.isValidPersonaId(trimmedId)) {
      return SyscallResult<PersonaMutationResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_PERSONA_ID',
          message:
              'Invalid personaId "$trimmedId". Must match ^[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}\$.',
          recoverable: true,
        ),
      );
    }

    final existing = PersonaProfileWriter.resolveExistingPersonaIdInBotHome(
      homeDir,
      trimmedId,
    );
    if (existing != null) {
      return SyscallResult<PersonaMutationResult>.failure(
        SyscallError(
          code: SyscallErrorCode.eexist,
          reason: 'PERSONA_ALREADY_EXISTS',
          message: 'Persona "$existing" already exists in "$homeDir".',
          recoverable: true,
        ),
      );
    }

    final validatedManifestRes = _validateAndNormalizeManifest(
      personaId: trimmedId,
      manifest: manifest,
      rawPreferredReasoningEffort: rawPreferredReasoningEffort,
      modelPolicy: modelPolicy,
    );
    if (!validatedManifestRes.ok) {
      return SyscallResult<PersonaMutationResult>.failure(
        validatedManifestRes.error!,
      );
    }
    final effectiveManifest =
        validatedManifestRes.value ?? PersonaManifest(personaId: trimmedId);

    final effectiveSoul = (soulMd != null && soulMd.trim().isNotEmpty)
        ? soulMd
        : PersonaProfileWriter.buildDefaultSoulMd(
            personaId: trimmedId,
            displayName: effectiveManifest.displayName,
          );
    final effectiveAgents = agentsMd ?? '';
    final effectiveMemory = memoryMd ?? '';

    final mutex = _lockForHome(homeDir);
    final writeRes = await mutex.synchronized(() async {
      // Re-check existence inside the Bot-home lock to avoid concurrent races.
      final raceExisting =
          PersonaProfileWriter.resolveExistingPersonaIdInBotHome(
        homeDir,
        trimmedId,
      );
      if (raceExisting != null) {
        return SyscallResult<void>.failure(
          SyscallError(
            code: SyscallErrorCode.eexist,
            reason: 'PERSONA_ALREADY_EXISTS',
            message: 'Persona "$raceExisting" already exists in "$homeDir".',
            recoverable: true,
          ),
        );
      }
      return _writer.writeProfileFiles(
        agentHomeDir: homeDir,
        personaId: trimmedId,
        manifest: effectiveManifest,
        soulMd: effectiveSoul,
        agentsMd: effectiveAgents,
        memoryMd: effectiveMemory,
        workspaceMd: workspaceMd,
        ensureSkillsDir: true,
      );
    });
    if (!writeRes.ok) {
      return SyscallResult<PersonaMutationResult>.failure(writeRes.error!);
    }

    final reloaded = actorSessionManager?.reloadActiveSessionsForBotHome(
          homeDir,
          personaId: workspaceMd != null ? null : trimmedId,
        ) ??
        0;

    final event = PersonaEvent(
      kind: PersonaEventKind.personaCreated,
      agentHomeDir: homeDir,
      personaId: trimmedId,
      reloadedSessionCount: reloaded,
      timestampUtc: _clock().toUtc().toIso8601String(),
    );
    _emitEvent(event);

    return SyscallResult<PersonaMutationResult>.success(
      PersonaMutationResult(
        personaId: trimmedId,
        agentHomeDir: homeDir,
        reloadedSessionCount: reloaded,
        event: event,
      ),
    );
  }

  /// Updates an existing persona (`default` or `profiles/<personaId>/`) and triggers
  /// automatic `context_reload` on active sessions ([D-1405]).
  Future<SyscallResult<PersonaMutationResult>> updatePersona({
    required String agentHomeDir,
    required String personaId,
    PersonaManifest? manifest,
    String? rawPreferredReasoningEffort,
    String? soulMd,
    String? agentsMd,
    String? memoryMd,
    String? workspaceMd,
    ModelPolicy? modelPolicy,
  }) async {
    final homeErr = _validateAgentHomeDir(agentHomeDir);
    if (homeErr != null) {
      return SyscallResult<PersonaMutationResult>.failure(homeErr);
    }
    final homeDir = p.normalize(p.absolute(agentHomeDir.trim()));
    final trimmedId = personaId.trim();
    final canonicalId = PersonaProfileWriter.resolveExistingPersonaIdInBotHome(
      homeDir,
      trimmedId,
    );
    if (canonicalId == null) {
      return SyscallResult<PersonaMutationResult>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'PERSONA_NOT_FOUND',
          message: 'Persona "$trimmedId" does not exist in "$homeDir".',
          recoverable: true,
        ),
      );
    }

    final validatedManifestRes = _validateAndNormalizeManifest(
      personaId: canonicalId,
      manifest: manifest,
      rawPreferredReasoningEffort: rawPreferredReasoningEffort,
      modelPolicy: modelPolicy,
    );
    if (!validatedManifestRes.ok) {
      return SyscallResult<PersonaMutationResult>.failure(
        validatedManifestRes.error!,
      );
    }
    final normalizedManifest = validatedManifestRes.value;

    final mutex = _lockForHome(homeDir);
    final writeRes = await mutex.synchronized(
      () => _writer.writeProfileFiles(
        agentHomeDir: homeDir,
        personaId: canonicalId,
        manifest: normalizedManifest,
        soulMd: soulMd,
        agentsMd: agentsMd,
        memoryMd: memoryMd,
        workspaceMd: workspaceMd,
      ),
    );
    if (!writeRes.ok) {
      return SyscallResult<PersonaMutationResult>.failure(writeRes.error!);
    }

    final reloaded = actorSessionManager?.reloadActiveSessionsForBotHome(
          homeDir,
          personaId: workspaceMd != null ? null : canonicalId,
        ) ??
        0;

    final event = PersonaEvent(
      kind: PersonaEventKind.personaUpdated,
      agentHomeDir: homeDir,
      personaId: canonicalId,
      reloadedSessionCount: reloaded,
      timestampUtc: _clock().toUtc().toIso8601String(),
    );
    _emitEvent(event);

    return SyscallResult<PersonaMutationResult>.success(
      PersonaMutationResult(
        personaId: canonicalId,
        agentHomeDir: homeDir,
        reloadedSessionCount: reloaded,
        event: event,
      ),
    );
  }

  /// Archives `<agentHomeDir>/profiles/<personaId>` into `.agent_os/archived_profiles/`
  /// after verifying no active prompts or unfinished cards reference it ([D-1405]).
  Future<SyscallResult<PersonaMutationResult>> deletePersona({
    required String agentHomeDir,
    required String personaId,
  }) async {
    final homeErr = _validateAgentHomeDir(agentHomeDir);
    if (homeErr != null) {
      return SyscallResult<PersonaMutationResult>.failure(homeErr);
    }
    final homeDir = p.normalize(p.absolute(agentHomeDir.trim()));
    final trimmedId = personaId.trim();

    if (trimmedId.toLowerCase() == 'default') {
      return const SyscallResult<PersonaMutationResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'CANNOT_DELETE_DEFAULT_PERSONA',
          message: 'The default persona cannot be deleted.',
          recoverable: true,
        ),
      );
    }
    if (!ExecutionRoots.isValidPersonaId(trimmedId)) {
      return SyscallResult<PersonaMutationResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_PERSONA_ID',
          message: 'Invalid personaId "$trimmedId".',
          recoverable: true,
        ),
      );
    }

    final canonicalId = PersonaProfileWriter.resolveExistingPersonaIdInBotHome(
      homeDir,
      trimmedId,
    );
    if (canonicalId == null) {
      return SyscallResult<PersonaMutationResult>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'PERSONA_NOT_FOUND',
          message: 'Persona "$trimmedId" does not exist in "$homeDir".',
          recoverable: true,
        ),
      );
    }

    // External usage guards ([D-2008]): evaluated before any archive / eviction
    // side effect. A non-null error rejects deletion with zero side effects.
    for (final guard in _usageGuards) {
      final guardError = await guard(
        agentHomeDir: homeDir,
        canonicalPersonaId: canonicalId,
      );
      if (guardError != null) {
        return SyscallResult<PersonaMutationResult>.failure(guardError);
      }
    }

    // Active prompt guard.
    if (actorSessionManager?.hasActivePromptForPersona(homeDir, canonicalId) ==
        true) {
      return SyscallResult<PersonaMutationResult>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'PERSONA_IN_USE',
          message:
              'Persona "$canonicalId" currently has an active running prompt.',
          recoverable: true,
        ),
      );
    }

    // Active / unfinished Kanban card guard.
    final coordinator = boardCoordinatorProvider?.call(homeDir);
    if (coordinator != null) {
      final lowerCanonical = canonicalId.toLowerCase();
      for (final card in coordinator.cards) {
        if (card.state == BoardCardState.done ||
            card.state == BoardCardState.failed) {
          continue;
        }
        final isAssignee =
            card.assigneePersonaId?.trim().toLowerCase() == lowerCanonical;
        final isReviewer =
            card.reviewerPersonaId?.trim().toLowerCase() == lowerCanonical;
        if (isAssignee || isReviewer) {
          return SyscallResult<PersonaMutationResult>.failure(
            SyscallError(
              code: SyscallErrorCode.econflict,
              reason: 'PERSONA_IN_USE',
              message:
                  'Persona "$canonicalId" is assigned to unfinished card "${card.cardId}" (${card.state.wireValue}).',
              recoverable: true,
            ),
          );
        }
      }
    }

    final mutex = _lockForHome(homeDir);
    final archiveRes = await mutex.synchronized(
      () => _writer.archivePersonaDirectory(
        agentHomeDir: homeDir,
        personaId: canonicalId,
        nowUtc: _clock().toUtc(),
      ),
    );
    if (!archiveRes.ok) {
      return SyscallResult<PersonaMutationResult>.failure(archiveRes.error!);
    }

    await actorSessionManager?.evictIdleSessionsForPersona(
      homeDir,
      canonicalId,
    );
    final reloaded =
        actorSessionManager?.reloadActiveSessionsForBotHome(homeDir) ?? 0;

    final event = PersonaEvent(
      kind: PersonaEventKind.personaDeleted,
      agentHomeDir: homeDir,
      personaId: canonicalId,
      reloadedSessionCount: reloaded,
      timestampUtc: _clock().toUtc().toIso8601String(),
      archivedPath: archiveRes.value,
    );
    _emitEvent(event);

    return SyscallResult<PersonaMutationResult>.success(
      PersonaMutationResult(
        personaId: canonicalId,
        agentHomeDir: homeDir,
        reloadedSessionCount: reloaded,
        archivedPath: archiveRes.value,
        event: event,
      ),
    );
  }

  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    await _eventController.close();
  }

  AsyncMutex _lockForHome(String homeDir) {
    if (Directory(p.join(homeDir, '.jj')).existsSync()) {
      return _repoLockRegistry.mutexForWorkspace(homeDir);
    }
    return AsyncMutex();
  }

  SyscallError? _validateAgentHomeDir(String agentHomeDir) {
    final trimmed = agentHomeDir.trim();
    if (trimmed.isEmpty) {
      return const SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'BOT_MODE_REQUIRED',
        message: 'Persona management requires a valid Bot Home directory.',
        recoverable: true,
      );
    }
    final dir = Directory(p.normalize(p.absolute(trimmed)));
    if (!dir.existsSync()) {
      return SyscallError(
        code: SyscallErrorCode.enoent,
        reason: 'BOT_HOME_NOT_FOUND',
        message: 'Bot Home directory "${dir.path}" does not exist.',
        recoverable: true,
      );
    }
    return null;
  }

  SyscallResult<PersonaManifest?> _validateAndNormalizeManifest({
    required String personaId,
    required PersonaManifest? manifest,
    required String? rawPreferredReasoningEffort,
    required ModelPolicy? modelPolicy,
  }) {
    ReasoningEffort? parsedEffort = manifest?.preferredReasoningEffort;
    if (rawPreferredReasoningEffort != null &&
        rawPreferredReasoningEffort.trim().isNotEmpty) {
      final effortRes = ReasoningEffort.parseOptional(
        rawPreferredReasoningEffort,
        fieldName: 'preferredReasoningEffort',
      );
      if (!effortRes.ok) {
        return SyscallResult<PersonaManifest?>.failure(effortRes.error!);
      }
      parsedEffort = effortRes.value!.effort;
    }

    if (manifest == null && parsedEffort == null) {
      return const SyscallResult<PersonaManifest?>.success(null);
    }

    final base = manifest ?? PersonaManifest(personaId: personaId);
    final iconRes = PersonaProfileWriter.validateIcon(base.icon);
    if (!iconRes.ok) {
      return SyscallResult<PersonaManifest?>.failure(iconRes.error!);
    }

    if (base.temperature != null &&
        !PersonaManifest.isValidTemperature(base.temperature!)) {
      return SyscallResult<PersonaManifest?>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_PERSONA_MANIFEST',
          message:
              'Field "temperature" (${base.temperature}) must be between 0.0 and 2.0.',
          recoverable: true,
        ),
      );
    }

    String? normalizedPreferred;
    if (base.preferredModel != null && base.preferredModel!.trim().isNotEmpty) {
      final raw = base.preferredModel!.trim();
      final parsedRes = ModelIdentifier.parse(raw);
      if (!parsedRes.ok) {
        return SyscallResult<PersonaManifest?>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_MODEL',
            message:
                'Invalid preferredModel "$raw". Expected "<provider>/<model>".',
            recoverable: true,
          ),
        );
      }
      final parsed = parsedRes.value!;
      final policyErr = modelPolicy?.validateModel(parsed);
      if (policyErr != null) {
        return SyscallResult<PersonaManifest?>.failure(policyErr);
      }
      normalizedPreferred = parsed.canonicalId;
    }

    String? normalizedFallback;
    if (base.fallbackModel != null && base.fallbackModel!.trim().isNotEmpty) {
      final raw = base.fallbackModel!.trim();
      final parsedRes = ModelIdentifier.parse(raw);
      if (!parsedRes.ok) {
        return SyscallResult<PersonaManifest?>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_MODEL',
            message:
                'Invalid fallbackModel "$raw". Expected "<provider>/<model>".',
            recoverable: true,
          ),
        );
      }
      final parsed = parsedRes.value!;
      final policyErr = modelPolicy?.validateModel(parsed);
      if (policyErr != null) {
        return SyscallResult<PersonaManifest?>.failure(policyErr);
      }
      normalizedFallback = parsed.canonicalId;
    }

    return SyscallResult<PersonaManifest?>.success(
      PersonaManifest(
        personaId: personaId,
        displayName: base.displayName?.trim().isEmpty ?? true
            ? null
            : base.displayName!.trim(),
        icon: iconRes.value,
        preferredModel: normalizedPreferred,
        fallbackModel: normalizedFallback,
        preferredReasoningEffort: parsedEffort,
        temperature: base.temperature,
        allowedTools: base.allowedTools,
        writableSubpaths: base.writableSubpaths,
      ),
    );
  }

  void _emitEvent(PersonaEvent event) {
    if (!_disposed && !_eventController.isClosed) {
      _eventController.add(event);
    }
    if (!_disposed) {
      onEvent?.call(event);
    }
  }
}
