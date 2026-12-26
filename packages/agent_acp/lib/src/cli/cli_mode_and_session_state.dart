import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_wire/agent_wire.dart';

/// Active normal-text dispatch target kind for the ACP CLI client ([D-1603]).
enum CliTargetKind {
  /// Single Agent mode (`mode_a`): single `session/prompt`.
  single,

  /// Multi-Persona Bot mode (`mode_b` / `mode_c`) group chat: `_fm_agent_os/group_chat_send`.
  group,

  /// Multi-Persona Bot mode (`mode_b` / `mode_c`) 1:1 persona chat: `chat:direct:<personaId>`.
  direct,
}

/// Cached state snapshot for a persona 1:1 (or baseline `'default'`) session ([D-1603]).
class CliPersonaSessionEntry {
  CliPersonaSessionEntry({
    required this.personaId,
    required this.contextId,
    required this.sessionId,
    this.currentModel,
    List<Map<String, dynamic>> modelOptions = const <Map<String, dynamic>>[],
    this.currentReasoningEffort = ReasoningEffort.defaultToken,
    List<Map<String, dynamic>> reasoningEffortOptions =
        const <Map<String, dynamic>>[],
    this.jjChangeId,
    this.jjOpId,
    this.txState,
    this.totalTokensUsed = 0,
  })  : modelOptions = List<Map<String, dynamic>>.from(modelOptions),
        reasoningEffortOptions =
            List<Map<String, dynamic>>.from(reasoningEffortOptions);

  final String personaId;
  final String contextId;
  String sessionId;
  String? currentModel;
  List<Map<String, dynamic>> modelOptions;
  String currentReasoningEffort;
  List<Map<String, dynamic>> reasoningEffortOptions;
  String? jjChangeId;
  String? jjOpId;
  String? txState;
  int totalTokensUsed;
}

/// One locally attached image pending for the next outgoing turn ([D-001]).
///
/// Holds only path and metadata; file bytes are read at send time so that
/// post-attach file changes are detected instead of silently sending stale bytes.
class CliAttachment {
  const CliAttachment({
    required this.path,
    required this.mimeType,
    required this.byteLength,
  });

  /// Normalized absolute path (`p.normalize(p.absolute(...))`).
  final String path;

  /// `image/png` | `image/jpeg` | `image/webp`.
  final String mimeType;

  /// File length captured at `/attach` time (bytes).
  final int byteLength;
}

/// Outcome of dispatching a single REPL/batch input line ([D-1324], [D-1603]).
class CliLineAction {
  const CliLineAction({
    this.shouldQuit = false,
    this.failed = false,
    this.sendAttachmentsOnly = false,
  });

  final bool shouldQuit;
  final bool failed;

  /// Signals `/send`: dispatch a turn carrying only the attached images ([D-005]).
  final bool sendAttachmentsOnly;
}

/// Safely converts a dynamic JSON map to `Map<String, dynamic>`.
Map<String, dynamic> cliAsStringMap(Object? value) {
  if (value is Map) {
    return Map<String, dynamic>.from(value);
  }
  return const <String, dynamic>{};
}

/// Shared mutable CLI mode, target routing, and multi-session cache state
/// tracked across ACP requests and notifications ([D-1603], [D-1604], [D-1606], [D-1610], [D-1611]).
class CliSessionState {
  /// Supported group-chat discussion protocols for `/use group <protocol>` ([D-2711]).
  static const Set<String> allowedGroupProtocols = <String>{
    'brainstorm',
    'delphi',
    'debate',
  };

  CliSessionState({
    required this.cliMode,
    required this.cwd,
    this.agentHomeDir,
    this.quiet = false,
    this.conferenceEnabled = true,
    CliTargetKind? targetKind,
    this.activeDirectPersonaId,
    this.explicitContextId,
    this.maxContextTokens,
    List<Map<String, dynamic>> mcpServersWire = const <Map<String, dynamic>>[],
  })  : targetKind = targetKind ??
            (cliMode.isBotMode
                ? (conferenceEnabled
                    ? CliTargetKind.group
                    : CliTargetKind.direct)
                : CliTargetKind.single),
        mcpServersWire =
            List<Map<String, dynamic>>.unmodifiable(mcpServersWire);

  ResolvedCliMode cliMode;
  String cwd;
  String? agentHomeDir;
  bool quiet;

  /// Whether the Ring 1 `conference` service is enabled for this CLI session ([D-2711]).
  bool conferenceEnabled;

  /// Active group-chat discussion protocol (`brainstorm` | `delphi` | `debate`; [D-2711]).
  String groupProtocol = 'brainstorm';

  CliTargetKind targetKind;
  String? activeDirectPersonaId;

  final String? explicitContextId;
  final int? maxContextTokens;
  final List<Map<String, dynamic>> mcpServersWire;

  // Active projected session fields.
  String? sessionId;
  String? currentModel;
  List<Map<String, dynamic>> modelOptions = <Map<String, dynamic>>[];
  String currentReasoningEffort = ReasoningEffort.defaultToken;
  List<Map<String, dynamic>> reasoningEffortOptions = <Map<String, dynamic>>[];
  String? jjChangeId;
  String? jjOpId;
  String? txState;
  int totalTokensUsed = 0;
  String? lastUsageSummary;

  // Turn and notification control flags.
  bool turnActive = false;
  bool groupTurnActive = false;

  /// Suppresses duplicate rendering of `_fm_agent_os/workspace_event` while
  /// `/workspace switch` is actively running its own response rendering ([D-1611]).
  bool suppressWorkspaceEventNotice = false;

  /// Baseline representative `'default'` persona session held in Bot mode ([D-1603]).
  CliPersonaSessionEntry? baselineDefaultSession;

  /// Cached 1:1 persona sessions keyed by `personaId.toLowerCase()` ([D-1603], [D-1604]).
  final Map<String, CliPersonaSessionEntry> directSessionsByLowerPersona =
      <String, CliPersonaSessionEntry>{};

  /// Locally attached images pending for the next outgoing turn ([D-001]).
  final List<CliAttachment> attachments = <CliAttachment>[];

  bool get isBotMode => cliMode.isBotMode;

  /// Kernel execution mode wire value (`mode_a` | `mode_b` | `mode_c`).
  String get kernelModeWire {
    final home = agentHomeDir;
    if (!isBotMode || home == null || home.trim().isEmpty) {
      return 'mode_a';
    }
    return WorkspaceModeResolver.pathsEqual(home, cwd) ? 'mode_b' : 'mode_c';
  }

  /// Currently bound persona session entry (`direct` entry or `baselineDefaultSession` in `group`).
  CliPersonaSessionEntry? get boundEntry {
    switch (targetKind) {
      case CliTargetKind.single:
        return null;
      case CliTargetKind.group:
        return baselineDefaultSession;
      case CliTargetKind.direct:
        final active = activeDirectPersonaId;
        if (active == null || active.trim().isEmpty) {
          return baselineDefaultSession;
        }
        return directSessionsByLowerPersona[active.toLowerCase()];
    }
  }

  /// Active context identifier for display/diagnostics.
  String? get activeContextId {
    switch (targetKind) {
      case CliTargetKind.single:
        return explicitContextId;
      case CliTargetKind.group:
        return 'chat:group';
      case CliTargetKind.direct:
        return boundEntry?.contextId ??
            (activeDirectPersonaId != null
                ? 'chat:direct:$activeDirectPersonaId'
                : explicitContextId);
    }
  }

  /// Human-readable target summary for banners, `/workspace status`, and `/use`.
  String get targetSummary {
    switch (targetKind) {
      case CliTargetKind.single:
        return 'single (mode_a)';
      case CliTargetKind.group:
        return 'group (chat:group)';
      case CliTargetKind.direct:
        final pId = activeDirectPersonaId ?? 'default';
        final ctx = boundEntry?.contextId ?? 'chat:direct:$pId';
        return '@$pId ($ctx)';
    }
  }

  /// Formats the dynamic REPL prompt for the current mode and target ([D-1606] §6.2).
  String formatReplPrompt() {
    if (cliMode == ResolvedCliMode.single) {
      return '> ';
    }
    if (targetKind == CliTargetKind.direct) {
      final pId = activeDirectPersonaId ?? 'default';
      return '[bot:@$pId]> ';
    }
    return '[bot:group]> ';
  }

  String? get defaultEffortLabel {
    for (final opt in reasoningEffortOptions) {
      if (opt['value'] == ReasoningEffort.defaultToken) {
        final name = opt['name'];
        if (name is String && name.trim().isNotEmpty) {
          return name.trim();
        }
      }
    }
    return null;
  }

  String formatEffortBannerSummary() {
    if (currentReasoningEffort == ReasoningEffort.defaultToken) {
      final label = defaultEffortLabel;
      return label != null ? 'default ($label)' : 'default';
    }
    return currentReasoningEffort;
  }

  /// Saves current projected session fields back into the currently bound
  /// [CliPersonaSessionEntry] (when in Bot mode) ([D-1603] §3.2).
  void syncProjectedToBoundEntry() {
    final entry = boundEntry;
    if (entry == null) {
      return;
    }
    if (sessionId != null && sessionId!.isNotEmpty) {
      entry.sessionId = sessionId!;
    }
    entry.currentModel = currentModel;
    entry.modelOptions = List<Map<String, dynamic>>.from(modelOptions);
    entry.currentReasoningEffort = currentReasoningEffort;
    entry.reasoningEffortOptions =
        List<Map<String, dynamic>>.from(reasoningEffortOptions);
    entry.jjChangeId = jjChangeId;
    entry.jjOpId = jjOpId;
    entry.txState = txState;
    entry.totalTokensUsed = totalTokensUsed;
  }

  /// Loads projected session fields from [entry] ([D-1603] §3.2).
  void loadProjectedFromEntry(CliPersonaSessionEntry entry) {
    sessionId = entry.sessionId;
    currentModel = entry.currentModel;
    modelOptions = List<Map<String, dynamic>>.from(entry.modelOptions);
    currentReasoningEffort = entry.currentReasoningEffort;
    reasoningEffortOptions =
        List<Map<String, dynamic>>.from(entry.reasoningEffortOptions);
    jjChangeId = entry.jjChangeId;
    jjOpId = entry.jjOpId;
    txState = entry.txState;
    totalTokensUsed = entry.totalTokensUsed;
  }

  /// Registers [entry] in [directSessionsByLowerPersona] (and [baselineDefaultSession]
  /// when `personaId` is `'default'`). Optionally activates it immediately.
  void registerDirectSession(
    CliPersonaSessionEntry entry, {
    bool activate = false,
  }) {
    final key = entry.personaId.toLowerCase();
    directSessionsByLowerPersona[key] = entry;
    if (key == 'default') {
      baselineDefaultSession = entry;
    }
    if (activate) {
      activateDirectEntry(entry);
    }
  }

  /// Switches the active target to 1:1 [entry], preserving the outgoing bound
  /// entry's projected fields first ([D-1603], [D-1604]).
  void activateDirectEntry(CliPersonaSessionEntry entry) {
    syncProjectedToBoundEntry();
    final key = entry.personaId.toLowerCase();
    directSessionsByLowerPersona[key] = entry;
    if (key == 'default') {
      baselineDefaultSession = entry;
    }
    targetKind = CliTargetKind.direct;
    activeDirectPersonaId = entry.personaId;
    loadProjectedFromEntry(entry);
  }

  /// Switches the active target to `group`, preserving the outgoing bound
  /// entry's projected fields and projecting [baselineDefaultSession] ([D-1603], [D-1604]).
  void activateGroupTarget() {
    syncProjectedToBoundEntry();
    targetKind = CliTargetKind.group;
    activeDirectPersonaId = null;
    if (baselineDefaultSession != null) {
      loadProjectedFromEntry(baselineDefaultSession!);
    }
  }

  /// Evicts [personaId] from [directSessionsByLowerPersona] upon `persona_deleted`
  /// notification. If [personaId] is currently active in 1:1 mode, falls back to
  /// `group` target and restores [baselineDefaultSession] projection ([D-1611]).
  ///
  /// Returns `true` if a cached entry or active target was affected.
  bool evictDeletedPersona(String personaId) {
    final key = personaId.trim().toLowerCase();
    if (key.isEmpty) {
      return false;
    }
    final removed = directSessionsByLowerPersona.remove(key);
    if (baselineDefaultSession != null &&
        baselineDefaultSession!.personaId.toLowerCase() == key) {
      baselineDefaultSession = null;
    }
    final wasActiveDirect = targetKind == CliTargetKind.direct &&
        activeDirectPersonaId != null &&
        activeDirectPersonaId!.toLowerCase() == key;
    if (wasActiveDirect) {
      if (conferenceEnabled) {
        targetKind = CliTargetKind.group;
        activeDirectPersonaId = null;
        if (baselineDefaultSession != null) {
          loadProjectedFromEntry(baselineDefaultSession!);
        }
      } else {
        targetKind = CliTargetKind.direct;
        activeDirectPersonaId =
            baselineDefaultSession?.personaId ?? 'default';
        if (baselineDefaultSession != null) {
          loadProjectedFromEntry(baselineDefaultSession!);
        }
      }
      return true;
    }
    return removed != null;
  }

  /// Drops all non-primary cached persona sessions after a same-Bot-Home
  /// `/workspace switch` (matching daemon `rebindChatSessionsWorkspace` eviction) ([D-1610]).
  void retainOnlyActiveDirectSessionForSameBotHome() {
    syncProjectedToBoundEntry();
    CliPersonaSessionEntry? retained = boundEntry;
    if (retained == null && sessionId != null) {
      for (final entry in directSessionsByLowerPersona.values) {
        if (entry.sessionId == sessionId) {
          retained = entry;
          break;
        }
      }
    }
    directSessionsByLowerPersona.clear();
    if (retained != null) {
      final key = retained.personaId.toLowerCase();
      directSessionsByLowerPersona[key] = retained;
      baselineDefaultSession = key == 'default' ? retained : null;
    } else {
      baselineDefaultSession = null;
    }
  }

  void updateConfigOptions(Object? rawOptions) {
    final snapshot = WireConfigOptionsSnapshot.parse(rawOptions);
    if (!snapshot.isValidList) {
      return;
    }
    if (snapshot.hasModelEntry) {
      currentModel = snapshot.modelCurrentValue;
      if (snapshot.modelOptionMaps.isNotEmpty) {
        modelOptions = List<Map<String, dynamic>>.from(snapshot.modelOptionMaps);
      }
    }
    if (snapshot.hasReasoningEffortEntry) {
      final val = snapshot.reasoningEffortCurrentValue?.trim();
      if (val != null && val.isNotEmpty) {
        currentReasoningEffort = val;
      }
      if (snapshot.reasoningEffortOptionMaps.isNotEmpty) {
        reasoningEffortOptions = List<Map<String, dynamic>>.from(
          snapshot.reasoningEffortOptionMaps,
        );
      }
    }
    syncProjectedToBoundEntry();
  }

  void updateJjMeta(Map<String, dynamic> meta) {
    if (meta.isEmpty) {
      return;
    }
    jjChangeId = (meta['jjChangeId'] as String?) ?? jjChangeId;
    jjOpId = (meta['jjOpId'] as String?) ?? jjOpId;
    txState = (meta['txState'] as String?) ?? txState;
    syncProjectedToBoundEntry();
  }

  void applyTurnSummary(Map<String, dynamic> summary) {
    if (summary.isEmpty) {
      return;
    }
    jjChangeId = (summary['jjChangeId'] as String?) ?? jjChangeId;
    jjOpId = (summary['jjOpId'] as String?) ?? jjOpId;
    txState = (summary['txState'] as String?) ?? txState;
    totalTokensUsed =
        (summary['totalTokensUsed'] as num?)?.toInt() ?? totalTokensUsed;
    syncProjectedToBoundEntry();
  }

  /// Applies a `_fm_agent_os/status` response map to projected fields and syncs
  /// to the bound entry ([D-1610], [D-1613]).
  void applyStatusSnapshot(Map<String, dynamic> status) {
    if (status.isEmpty) {
      return;
    }
    if (status['configOptions'] != null) {
      updateConfigOptions(status['configOptions']);
    }
    final model = status['model'] as String?;
    if (model != null && model.trim().isNotEmpty) {
      currentModel = model.trim();
    }
    final selectedEffort = status['selectedReasoningEffort'] as String?;
    if (selectedEffort != null && selectedEffort.trim().isNotEmpty) {
      currentReasoningEffort = selectedEffort.trim();
    }
    jjChangeId = (status['jjChangeId'] as String?) ?? jjChangeId;
    jjOpId = (status['jjOpId'] as String?) ?? jjOpId;
    txState = (status['txState'] as String?) ?? txState;
    totalTokensUsed =
        (status['totalTokensUsed'] as num?)?.toInt() ?? totalTokensUsed;
    syncProjectedToBoundEntry();
  }
}
