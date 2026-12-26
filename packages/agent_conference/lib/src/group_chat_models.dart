import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';

import 'conference_protocol.dart';

/// Real-time event emitted by `GroupChatOrchestrator` for `_fm_agent_os/chat_event`
/// (`message_appended`, `speaking_state`, `system_notice`) ([D-1407], [D-2705], [D-2706]).
class GroupChatEvent {
  const GroupChatEvent({
    required this.eventKind,
    required this.agentHomeDir,
    this.streamContextId = ChatTimelineStore.groupStreamContextId,
    this.protocol = 'brainstorm',
    this.entry,
    this.personaId,
    this.activity,
    required this.botTurnCount,
    required this.maxBotTurns,
    this.stopReason,
    required this.timestampUtc,
  });

  final String eventKind;
  final String agentHomeDir;
  final String streamContextId;
  final String protocol;
  final ChatTimelineEntry? entry;
  final String? personaId;
  final String? activity;
  final int botTurnCount;
  final int maxBotTurns;
  final String? stopReason;
  final String timestampUtc;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'eventKind': eventKind,
        'agentHomeDir': agentHomeDir,
        'streamContextId': streamContextId,
        'protocol': protocol,
        if (entry != null) 'entry': entry!.toJson(),
        'personaId': personaId,
        if (activity != null) 'activity': activity,
        'botTurnCount': botTurnCount,
        'maxBotTurns': maxBotTurns,
        if (stopReason != null) 'stopReason': stopReason,
        'timestampUtc': timestampUtc,
      };
}

/// Terminal outcome of a single `GroupChatOrchestrator.sendGroupMessage` discussion round
/// ([D-1407], [D-2705], [D-2706]).
class GroupChatResult {
  GroupChatResult({
    this.protocol = ConferenceProtocol.brainstorm,
    required this.stopReason,
    required this.botTurnCount,
    required this.maxBotTurns,
    required this.passCount,
    required List<ChatTimelineEntry> appendedEntries,
    this.error,
  }) : appendedEntries = List<ChatTimelineEntry>.unmodifiable(appendedEntries);

  final ConferenceProtocol protocol;
  final String stopReason;
  final int botTurnCount;
  final int maxBotTurns;
  final int passCount;
  final List<ChatTimelineEntry> appendedEntries;
  final SyscallError? error;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'protocol': protocol.wireValue,
        'stopReason': stopReason,
        'botTurnCount': botTurnCount,
        'maxBotTurns': maxBotTurns,
        'passCount': passCount,
        'appendedEntries':
            appendedEntries.map((e) => e.toJson()).toList(growable: false),
        if (error != null) 'error': error!.toJson(),
      };
}
