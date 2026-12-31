import 'dart:async';
import 'dart:io';

import 'package:agent_acp/agent_acp.dart';
import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_wire/agent_wire.dart';
import 'package:args/args.dart';
import 'package:path/path.dart' as p;

Future<void> main(List<String> args) async {
  await runZonedGuarded<Future<void>>(
    () => _runDaemon(args),
    (Object error, StackTrace stackTrace) {
      stderr.writeln('[agent_os_daemon] Unhandled error: $error');
      stderr.writeln(stackTrace);
      exitCode = 1;
    },
    zoneSpecification: ZoneSpecification(
      // Enforce strict stdout purity ([D-018]): redirect any print() to stderr.
      print: (Zone self, ZoneDelegate parent, Zone zone, String line) {
        stderr.writeln(line);
      },
    ),
  );
}

Future<void> _runDaemon(List<String> args) async {
  final parser = ArgParser()
    ..addOption(
      'model',
      abbr: 'm',
      help: 'Explicit startup model in <provider>/<model> format.',
    )
    ..addOption(
      'default-model',
      help:
          'Fallback default model in <provider>/<model> format when persona/CLI model is omitted.',
    )
    ..addOption(
      'reasoning-effort',
      help:
          'Explicit startup reasoning effort (default|off|minimal|low|medium|high|xhigh|max).',
    )
    ..addOption(
      'bot-home',
      help: 'Default Bot Home (.jj) repository directory for persona sessions.',
    )
    ..addOption(
      'fallback-cwd',
      help:
          'Fallback (.jj) repository directory used when session/new receives a non-jj cwd (e.g. ACP client registration probes). Also used as a lower-priority fallback for .agent_os/{.env,models.json}.',
    )
    ..addOption(
      'ollama-url',
      help: 'Override Local Ollama base URL (e.g. http://192.168.0.5:11434/v1).',
    )
    ..addOption(
      'openrouter-url',
      help: 'Override OpenRouter base URL.',
    )
    ..addOption(
      'ollama-cloud-url',
      help: 'Override Ollama Cloud base URL.',
    )
    ..addOption(
      'openai-url',
      help: 'Override OpenAI base URL.',
    )
    ..addOption(
      'gemini-url',
      help: 'Override Gemini base URL.',
    )
    ..addOption(
      'nous-url',
      help: 'Override Nous Portal base URL.',
    )
    ..addOption(
      'opencode-go-url',
      help: 'Override OpenCode Go base URL.',
    )
    ..addOption(
      'openai-compat-url',
      help: 'Override OpenAI-compatible local LLM base URL.',
    )
    ..addMultiOption(
      'provider-url',
      splitCommas: false,
      help:
          'Override provider base URL in <providerId>=<baseUrl> format (repeatable; takes precedence over legacy --*-url flags, last-write-wins).',
    )
    ..addOption(
      'system-file',
      help: 'Optional UTF-8 file appended to Segment 0 system instruction.',
    )
    ..addOption(
      'max-steps',
      defaultsTo: '64',
      help: 'Maximum ReAct steps per turn for chat sessions (1..1000).',
    )
    ..addOption(
      'kanban-max-steps',
      help:
          'Maximum ReAct steps per turn for Kanban tasks/reviews (1..1000; defaults to max(200, maxSteps)).',
    )
    ..addOption(
      'max-syscalls',
      help:
          'Maximum total syscalls per LeadAgent turn (positive integer; defaults to max(256, maxSteps * 8)).',
    )
    ..addMultiOption(
      'skills-dir',
      splitCommas: false,
      help:
          'External directory containing <skill>/SKILL.md packages (repeatable; earlier entries win).',
    )
    ..addOption(
      'max-context-tokens',
      help: 'Session-wide effective context window cap (positive integer).',
    )
    ..addMultiOption(
      'mcp-server',
      splitCommas: false,
      help:
          'Register an MCP server (stdio/http JSON object or "name=command [args...]").',
    )
    ..addOption(
      'permission-policy',
      help:
          'Initial daemon-side approval mode: interactive | decision | allow_once (defaults to .agent_os/models.json autoApproval.defaultMode or interactive).',
    )
    ..addFlag(
      'help',
      abbr: 'h',
      negatable: false,
      help: 'Print usage to stderr.',
    );
  ServiceProfileResolver.addProfileFlags(parser);

  final ArgResults parsed;
  try {
    parsed = parser.parse(args);
  } on FormatException catch (e) {
    stderr.writeln('Argument error: ${e.message}');
    stderr.writeln(parser.usage);
    exitCode = 64;
    return;
  }

  if (parsed.flag('help')) {
    stderr.writeln(
      'FM Agent OS (束石 / Tsuka-Ishi) — ACP v1 stdio Daemon (agent_os_daemon)',
    );
    stderr.writeln(parser.usage);
    return;
  }

  final ResolvedServiceProfile resolvedServices;
  try {
    resolvedServices = ServiceProfileResolver.resolveFromArgs(args);
  } on FormatException catch (e) {
    stderr.writeln('Argument error: ${e.message}');
    exitCode = 64;
    return;
  }

  final rawPermissionPolicy = parsed.option('permission-policy');
  String? explicitApprovalMode;
  if (rawPermissionPolicy != null && rawPermissionPolicy.trim().isNotEmpty) {
    final normalized = rawPermissionPolicy.trim();
    if (!AutoApprovalStaticConfig.validModes.contains(normalized)) {
      stderr.writeln(
        'Invalid --permission-policy "$rawPermissionPolicy": expected one of ${AutoApprovalStaticConfig.validModes.join(', ')}.',
      );
      exitCode = 64;
      return;
    }
    explicitApprovalMode = normalized;
  }

  final maxSteps = int.tryParse(parsed.option('max-steps') ?? '64');
  if (maxSteps == null ||
      maxSteps < LeadAgent.minAllowedStepsPerTurn ||
      maxSteps > LeadAgent.maxAllowedStepsPerTurn) {
    stderr.writeln('Invalid --max-steps: ${parsed.option('max-steps')}');
    exitCode = 64;
    return;
  }

  int? kanbanMaxSteps;
  final rawKanbanMaxSteps = parsed.option('kanban-max-steps');
  if (rawKanbanMaxSteps != null && rawKanbanMaxSteps.trim().isNotEmpty) {
    kanbanMaxSteps = int.tryParse(rawKanbanMaxSteps.trim());
    if (kanbanMaxSteps == null ||
        kanbanMaxSteps < LeadAgent.minAllowedStepsPerTurn ||
        kanbanMaxSteps > LeadAgent.maxAllowedStepsPerTurn) {
      stderr.writeln('Invalid --kanban-max-steps: $rawKanbanMaxSteps');
      exitCode = 64;
      return;
    }
  }

  int? maxSyscalls;
  final rawMaxSyscalls = parsed.option('max-syscalls');
  if (rawMaxSyscalls != null && rawMaxSyscalls.trim().isNotEmpty) {
    maxSyscalls = int.tryParse(rawMaxSyscalls.trim());
    if (maxSyscalls == null || maxSyscalls < 1) {
      stderr.writeln('Invalid --max-syscalls: $rawMaxSyscalls');
      exitCode = 64;
      return;
    }
  }

  final startupModel = parsed.option('model');
  if (startupModel != null && startupModel.trim().isNotEmpty) {
    final check = ModelIdentifier.parse(startupModel);
    if (!check.ok) {
      stderr.writeln('Invalid --model "$startupModel": ${check.error!.message}');
      exitCode = 64;
      return;
    }
  }

  final defaultModel = parsed.option('default-model');
  if (defaultModel != null && defaultModel.trim().isNotEmpty) {
    final check = ModelIdentifier.parse(defaultModel);
    if (!check.ok) {
      stderr.writeln(
        'Invalid --default-model "$defaultModel": ${check.error!.message}',
      );
      exitCode = 64;
      return;
    }
  }

  String? startupReasoningEffort;
  final rawReasoningEffort = parsed.option('reasoning-effort');
  if (rawReasoningEffort != null && rawReasoningEffort.trim().isNotEmpty) {
    final check = ReasoningEffort.parseOptional(
      rawReasoningEffort,
      fieldName: '--reasoning-effort',
    );
    if (!check.ok) {
      stderr.writeln(
        'Invalid --reasoning-effort "$rawReasoningEffort": ${check.error!.message}',
      );
      exitCode = 64;
      return;
    }
    startupReasoningEffort = check.value!.effort?.wireValue;
  }

  final rawBotHome = parsed.option('bot-home');
  final botHomeDir = (rawBotHome != null && rawBotHome.trim().isNotEmpty)
      ? p.normalize(p.absolute(rawBotHome.trim()))
      : null;

  final rawFallbackCwd = parsed.option('fallback-cwd');
  final fallbackCwdDir =
      (rawFallbackCwd != null && rawFallbackCwd.trim().isNotEmpty)
          ? p.normalize(p.absolute(rawFallbackCwd.trim()))
          : null;
  if (fallbackCwdDir != null) {
    final fallbackCheck =
        const JjRepositoryIdentityResolver().tryResolve(fallbackCwdDir);
    if (!fallbackCheck.ok) {
      stderr.writeln(
        'Invalid --fallback-cwd "$rawFallbackCwd": ${fallbackCheck.error!.message}',
      );
      exitCode = 64;
      return;
    }
  }

  String? systemInstruction;
  final systemFile = parsed.option('system-file');
  if (systemFile != null && systemFile.trim().isNotEmpty) {
    final file = File(p.normalize(p.absolute(systemFile.trim())));
    if (!file.existsSync()) {
      stderr.writeln('System instruction file not found: ${file.path}');
      exitCode = 64;
      return;
    }
    systemInstruction = file.readAsStringSync().trim();
  }

  final redactor = SecretRedactor()..registerFromEnvironment(Platform.environment);
  final envLoader = LlmEnvLoader(
    redactor: redactor,
    agentHomeDir: botHomeDir,
    fallbackConfigDir: fallbackCwdDir,
  );
  final modelsLoadResult = ModelsConfigLoader(
    agentHomeDir: botHomeDir,
    fallbackConfigDir: fallbackCwdDir,
  ).load();
  for (final warning in modelsLoadResult.warnings) {
    stderr.writeln('[models_config] $warning');
  }

  final Map<String, String> providerBaseUrls;
  try {
    providerBaseUrls = ProviderUrlArgParser.parseAll(
      parsed.multiOption('provider-url'),
    );
  } on FormatException catch (e) {
    stderr.writeln('Argument error: ${e.message}');
    exitCode = 64;
    return;
  }

  final openAiCompatUrl = parsed.option('openai-compat-url');
  final startupPolicy = ModelPolicy(
    config: modelsLoadResult.config,
    envLoader: envLoader,
    explicitOpenAiCompatBaseUrl: openAiCompatUrl,
    providerBaseUrls: providerBaseUrls,
  );

  final hasStartupModel = startupModel != null && startupModel.trim().isNotEmpty;
  final hasDefaultModel = defaultModel != null && defaultModel.trim().isNotEmpty;
  if (hasStartupModel) {
    final startupPolicyErr = startupPolicy.validateModel(
      ModelIdentifier.parse(startupModel).value!,
    );
    if (startupPolicyErr != null) {
      stderr.writeln('Invalid --model "$startupModel": ${startupPolicyErr.message}');
      exitCode = 64;
      return;
    }
  }
  if (hasDefaultModel) {
    final defaultPolicyErr = startupPolicy.validateModel(
      ModelIdentifier.parse(defaultModel).value!,
    );
    if (defaultPolicyErr != null) {
      stderr.writeln(
        'Invalid --default-model "$defaultModel": ${defaultPolicyErr.message}',
      );
      exitCode = 64;
      return;
    }
  }
  if (!hasStartupModel && !hasDefaultModel && botHomeDir == null) {
    final targetStartupModel =
        ModelIdentifier.parse(ModelResolver.stage1DefaultModelId).value!;
    final startupPolicyErr = startupPolicy.validateModel(targetStartupModel);
    if (startupPolicyErr != null) {
      stderr.writeln(
        'Default startup model "${ModelResolver.stage1DefaultModelId}" is disabled or excluded by .agent_os/models.json. Specify an allowed model via --model <providerId>/<modelName>.',
      );
      exitCode = 64;
      return;
    }
  }

  int? maxContextTokens;
  final rawMaxCtx = parsed.option('max-context-tokens');
  if (rawMaxCtx != null && rawMaxCtx.trim().isNotEmpty) {
    maxContextTokens = int.tryParse(rawMaxCtx.trim());
    if (maxContextTokens == null || maxContextTokens <= 0) {
      stderr.writeln('Invalid --max-context-tokens: $rawMaxCtx');
      exitCode = 64;
      return;
    }
  }

  final mcpServers = <McpServerSpec>[];
  for (final rawMcp in parsed.multiOption('mcp-server')) {
    if (rawMcp.trim().isEmpty) {
      continue;
    }
    try {
      mcpServers.add(parseWireMcpServerSpec(rawMcp, redactor: redactor));
    } on FormatException catch (e) {
      stderr.writeln('Invalid --mcp-server: ${e.message}');
      exitCode = 64;
      return;
    }
  }

  final catalogService = ModelCatalogService(
    redactor: redactor,
    localOllamaBaseUrl: parsed.option('ollama-url'),
    ollamaCloudBaseUrl: parsed.option('ollama-cloud-url'),
    openRouterBaseUrl: parsed.option('openrouter-url'),
    openAiBaseUrl: parsed.option('openai-url'),
    geminiBaseUrl: parsed.option('gemini-url'),
    nousPortalBaseUrl: parsed.option('nous-url'),
    openCodeGoBaseUrl: parsed.option('opencode-go-url'),
    openAiCompatBaseUrl: openAiCompatUrl,
    providerBaseUrls: providerBaseUrls,
    onWarning: (msg) => stderr.writeln('[model_catalog] $msg'),
  );

  // JsonRpcPeer is the ONLY component holding `stdout` ([D-018]).
  final peer = JsonRpcPeer(
    input: stdin,
    output: stdout,
    redactor: redactor,
    onProtocolError: (msg) => stderr.writeln('[acp-rpc] $msg'),
  );

  final skillsDirs = parsed
      .multiOption('skills-dir')
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList(growable: false);

  final server = AcpServer(
    peer: peer,
    config: AcpServerConfig(
      startupModel: startupModel,
      startupFallbackModel: defaultModel,
      startupReasoningEffort: startupReasoningEffort,
      defaultAgentHomeDir: botHomeDir,
      fallbackCwd: fallbackCwdDir,
      systemInstruction: systemInstruction,
      localOllamaBaseUrl: parsed.option('ollama-url'),
      ollamaCloudBaseUrl: parsed.option('ollama-cloud-url'),
      openRouterBaseUrl: parsed.option('openrouter-url'),
      openAiBaseUrl: parsed.option('openai-url'),
      geminiBaseUrl: parsed.option('gemini-url'),
      nousPortalBaseUrl: parsed.option('nous-url'),
      openCodeGoBaseUrl: parsed.option('opencode-go-url'),
      openAiCompatBaseUrl: openAiCompatUrl,
      providerBaseUrls: providerBaseUrls,
      modelCatalogService: catalogService,
      maxStepsPerTurn: maxSteps,
      kanbanMaxStepsPerTurn: kanbanMaxSteps,
      enableKanban: resolvedServices.enabledServiceIds.contains('kanban'),
      enabledServiceIds: resolvedServices.enabledServiceIdSet,
      maxSyscallsPerTurn: maxSyscalls,
      skillsDirs: skillsDirs,
      skillsDirEnv: Platform.environment['AGENT_OS_SKILLS_DIR'],
      maxContextTokens: maxContextTokens,
      mcpServers: mcpServers,
      initialApprovalMode:
          explicitApprovalMode ?? modelsLoadResult.config.autoApproval.defaultMode,
    ),
  );

  // Model catalog resolution is deferred until the first `session/new` (`TA-05`).

  await peer.done;
  server.cancelActiveTurns('stdin EOF');
  await peer.waitForInFlightHandlers();
  await server.dispose();
  catalogService.close();
  await peer.close();
  await stdout.flush();
  await stderr.flush();
  exitCode = 0;
}
