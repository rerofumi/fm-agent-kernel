import 'dart:io';

import 'package:agent_auto_approval/agent_auto_approval.dart'
    show AutoApprovalSystemService;
import 'package:agent_conference/agent_conference.dart'
    show ConferenceSystemService;
import 'package:agent_decision/agent_decision.dart' show DecisionSystemService;
import 'package:agent_growth/agent_growth.dart' show GrowthSystemService;
import 'package:agent_kanban/agent_kanban.dart' show KanbanSystemService;
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_mcp_hub/agent_mcp_hub.dart' show McpHubSystemService;
import 'package:agent_observer/agent_observer.dart' show ObserverSystemService;
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_shared_board/agent_shared_board.dart'
    show SharedBoardSystemService;
import 'package:agent_tool_assist/agent_tool_assist.dart'
    show ToolAssistSystemService;
import 'package:agent_verification/agent_verification.dart'
    show VerificationSystemService;
import 'package:agent_wire/agent_wire.dart';
import 'package:args/args.dart';

import '../server/service_profile_resolver.dart';
import 'context_inspect_formatter.dart';

/// Offline `acp_cli_client context inspect` subcommand with strictly ZERO HTTP
/// calls (`TA-05`, `E3-5`, `[D-1602]` §2.2, `[D-1922]`).
class ContextInspectSubcommand {
  const ContextInspectSubcommand({
    required this.out,
    required this.err,
  });

  final StringSink out;
  final StringSink err;

  /// Builds the [ArgParser] for `context inspect`.
  static ArgParser buildArgParser() {
    final parser = ArgParser()
      ..addOption(
        'mode',
        defaultsTo: 'auto',
        help: 'CLI mode: auto | single | bot (defaults to auto).',
      )
      ..addOption(
        'cwd',
        abbr: 'c',
        help: 'Target Jujutsu (.jj) repository directory.',
      )
      ..addOption(
        'bot-home',
        help: 'Bot Home (.jj) directory (Mode B/C).',
      )
      ..addOption(
        'persona',
        help: 'Sub-persona ID under <bot-home>/profiles/<id> (Mode C).',
      )
      ..addOption(
        'model',
        abbr: 'm',
        help: 'Explicit CLI model override in <provider>/<model> format.',
      )
      ..addOption(
        'default-model',
        help: 'Fallback default model in <provider>/<model> format.',
      )
      ..addOption(
        'reasoning-effort',
        help:
            'Explicit CLI reasoning effort (default|off|minimal|low|medium|high|xhigh|max).',
      )
      ..addMultiOption(
        'skills-dir',
        splitCommas: false,
        help: 'External skill directory (repeatable; earlier entries win).',
      )
      ..addFlag(
        'json',
        negatable: false,
        help: 'Emit structured JSON instead of human-readable text.',
      )
      ..addFlag(
        'help',
        abbr: 'h',
        negatable: false,
        help: 'Show usage for context inspect.',
      );
    ServiceProfileResolver.addProfileFlags(parser);
    return parser;
  }

  /// Executes `context inspect` with [subArgs] and returns the process exit code.
  Future<int> run(List<String> subArgs) async {
    final parser = buildArgParser();

    final ArgResults parsed;
    try {
      parsed = parser.parse(subArgs);
    } on FormatException catch (e) {
      err.writeln('Argument error: ${e.message}');
      err.writeln(parser.usage);
      return 64;
    }

    if (parsed.flag('help')) {
      out.writeln(
        'Usage: acp_cli_client context inspect [--mode auto|single|bot] [--cwd <dir>] [--bot-home <dir>] [--persona <id>] [--model <id>] [--reasoning-effort <level>] [--json] [--profile full|coding|core] [--enable-service <id>] [--disable-service <id>] [--no-kanban]',
      );
      out.writeln(parser.usage);
      return 0;
    }

    final ResolvedServiceProfile resolvedServices;
    try {
      resolvedServices = ServiceProfileResolver.resolveFromArgs(subArgs);
    } on FormatException catch (e) {
      err.writeln('Argument error: ${e.message}');
      return 64;
    }

    final ResolvedWorkspaceMode resolved;
    try {
      resolved = WorkspaceModeResolver.resolve(
        rawMode: parsed.option('mode'),
        rawBotHome: parsed.option('bot-home'),
        rawCwd: parsed.option('cwd'),
        rawPersona: parsed.option('persona'),
      );
    } on FormatException catch (e) {
      err.writeln(e.message);
      return 64;
    }

    final rawModel = parsed.option('model');
    final rawDefaultModel = parsed.option('default-model');
    final rawReasoningEffort = parsed.option('reasoning-effort');
    String? cliExplicitReasoningEffort;
    if (rawReasoningEffort != null && rawReasoningEffort.trim().isNotEmpty) {
      final check = ReasoningEffort.parseOptional(
        rawReasoningEffort,
        fieldName: '--reasoning-effort',
      );
      if (!check.ok) {
        err.writeln(
          'Invalid --reasoning-effort "$rawReasoningEffort": ${check.error!.message}',
        );
        return 64;
      }
      cliExplicitReasoningEffort = check.value!.effort?.wireValue;
    }
    final skillsDirs = parsed
        .multiOption('skills-dir')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);

    final req = ContextInspectionRequest(
      cwd: resolved.cwd,
      agentHomeDir: resolved.botHome,
      personaId: resolved.personaId,
      cliExplicitModel: (rawModel != null && rawModel.trim().isNotEmpty)
          ? rawModel.trim()
          : null,
      startupFallbackModel:
          (rawDefaultModel != null && rawDefaultModel.trim().isNotEmpty)
              ? rawDefaultModel.trim()
              : null,
      cliExplicitReasoningEffort: cliExplicitReasoningEffort,
      skillsDirs: skillsDirs,
      skillsDirEnv: Platform.environment['AGENT_OS_SKILLS_DIR'],
      services: <SystemService>[
        if (resolvedServices.enabledServiceIds.contains('kanban'))
          KanbanSystemService(),
        if (resolvedServices.enabledServiceIds.contains('shared_board'))
          SharedBoardSystemService(),
        if (resolvedServices.enabledServiceIds.contains('observer'))
          ObserverSystemService(),
        if (resolvedServices.enabledServiceIds.contains('growth'))
          GrowthSystemService(),
        if (resolvedServices.enabledServiceIds.contains('conference'))
          ConferenceSystemService(),
        if (resolvedServices.enabledServiceIds.contains('mcp_hub'))
          McpHubSystemService(),
        if (resolvedServices.enabledServiceIds.contains('decision'))
          DecisionSystemService(),
        if (resolvedServices.enabledServiceIds.contains('tool_assist'))
          ToolAssistSystemService(),
        if (resolvedServices.enabledServiceIds.contains('auto_approval'))
          AutoApprovalSystemService(),
        if (resolvedServices.enabledServiceIds.contains('verification'))
          VerificationSystemService(),
      ],
    );

    final res = const ContextInspectionService().inspect(req);
    if (!res.ok) {
      final error = res.error!;
      err.writeln(
        '[Context Inspect Error] (${error.code.codeName}: ${error.reason}) ${error.message}',
      );
      return error.code == SyscallErrorCode.einval ||
              error.code == SyscallErrorCode.enoent
          ? 64
          : 1;
    }

    final jsonMap = res.value!.toJson();
    if (parsed.flag('json')) {
      out.writeln(ContextInspectFormatter.formatJson(jsonMap));
    } else {
      out.writeln(ContextInspectFormatter.formatText(jsonMap));
    }
    return 0;
  }
}
