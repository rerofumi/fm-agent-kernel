import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;

/// Creates an isolated temporary Jujutsu repository with an initial committed file
/// and helper Dart scripts (`pass_script.dart`, `fail_script.dart`, `secret_script.dart`).
Future<Directory> createTempVerificationJjRepo({
  String prefix = 'agent_verification_test_',
}) async {
  final dir = await Directory.systemTemp.createTemp(prefix);
  final env = JjDriver.buildNonInteractiveEnvironment();

  final initRes = await Process.run(
    'jj',
    const <String>['git', 'init'],
    workingDirectory: dir.path,
    environment: env,
    runInShell: false,
  );
  if (initRes.exitCode != 0) {
    throw StateError(
      'Failed to initialize temp jj repo: ${initRes.stderr}',
    );
  }

  // Configure local repo user identity so jj commits never fail in clean environments.
  await Process.run(
    'jj',
    const <String>['config', 'set', '--repo', 'user.name', 'Verification Test'],
    workingDirectory: dir.path,
    environment: env,
    runInShell: false,
  );
  await Process.run(
    'jj',
    const <String>[
      'config',
      'set',
      '--repo',
      'user.email',
      'verification@example.test',
    ],
    workingDirectory: dir.path,
    environment: env,
    runInShell: false,
  );

  // Create helper scripts that verification suites can invoke deterministically.
  final scriptsDir = Directory(p.join(dir.path, 'scripts'))..createSync();
  File(p.join(scriptsDir.path, 'pass.dart')).writeAsStringSync(
    "import 'dart:io';\n"
    "void main(List<String> args) {\n"
    "  stdout.writeln('PASS_OK cwd=\${Directory.current.path}');\n"
    "}\n",
  );
  File(p.join(scriptsDir.path, 'fail.dart')).writeAsStringSync(
    "import 'dart:io';\n"
    "void main(List<String> args) {\n"
    "  stderr.writeln('FAIL_ERR token=sk-or-v1-abcdefghijklmnopqrstuvwxyz0123456789');\n"
    "  exitCode = 2;\n"
    "}\n",
  );
  File(p.join(scriptsDir.path, 'secret_pass.dart')).writeAsStringSync(
    "import 'dart:io';\n"
    "void main(List<String> args) {\n"
    "  stdout.writeln('leaked=sk-or-v1-1234567890abcdefghijklmnopqrstuvwxyz');\n"
    "}\n",
  );
  File(p.join(scriptsDir.path, 'marker.dart')).writeAsStringSync(
    "import 'dart:io';\n"
    "void main(List<String> args) {\n"
    "  File('should_not_run.txt').writeAsStringSync('executed');\n"
    "}\n",
  );

  // Commit initial files so workspace snapshots are clean.
  final commitRes = await Process.run(
    'jj',
    const <String>['commit', '-m', 'initial test fixtures'],
    workingDirectory: dir.path,
    environment: env,
    runInShell: false,
  );
  if (commitRes.exitCode != 0) {
    throw StateError('Failed to commit initial fixtures: ${commitRes.stderr}');
  }

  return dir;
}

/// Writes `.agent_os/services/verification/suites.json` inside [repoDir].
File writeSuitesJson(Directory repoDir, Map<String, dynamic> jsonMap) {
  final file = File(
    p.join(
      repoDir.path,
      '.agent_os',
      'services',
      'verification',
      'suites.json',
    ),
  );
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(jsonMap));
  return file;
}

/// Returns the Dart executable path suitable for `suites.json` steps.
String get testDartExecutable => Platform.resolvedExecutable;

/// Lists all currently registered `ws-verify-*` workspace names in [repoDir].
Future<List<String>> listVerifyWorkspaces(Directory repoDir) async {
  final driver = JjDriver.forWorkspace(repoDir.path);
  final res = await driver.listWorkspaces();
  if (!res.ok || res.value == null) {
    return const <String>[];
  }
  return res.value!
      .map((m) => (m['name'] as String?) ?? '')
      .where((name) => name.startsWith('ws-verify-'))
      .toList(growable: false);
}

/// Minimal test host implementing [ServiceHostCore], [ServiceHostWorkspace], and [ServiceHostRuntime].
final class FakeVerificationServiceHost
    implements ServiceHostCore, ServiceHostWorkspace, ServiceHostRuntime {
  FakeVerificationServiceHost({
    required this.activeWorkspaceCwd,
    this.activeAgentHomeDir,
    SystemEventBus? eventBus,
    BackgroundJobEngine? jobEngine,
    JjRepositoryLockRegistry? lockRegistry,
    DateTime Function()? clock,
  })  : _clock = clock ?? DateTime.now,
        _rootBus = eventBus ?? SystemEventBus(),
        _jobEngine = jobEngine ?? BackgroundJobEngine(),
        repoLockRegistry = lockRegistry ?? JjRepositoryLockRegistry() {
    _scopedBus = _rootBus.scopeFor('verification');
    _jobPort = _jobEngine.scopeFor('verification');
  }

  final DateTime Function() _clock;
  final SystemEventBus _rootBus;
  late final ScopedEventBus _scopedBus;
  final BackgroundJobEngine _jobEngine;
  late final BackgroundJobPort _jobPort;

  @override
  String? activeWorkspaceCwd;

  @override
  String? activeAgentHomeDir;

  @override
  final JjRepositoryLockRegistry repoLockRegistry;

  bool _disposed = false;

  SystemEventBus get rootBus => _rootBus;
  BackgroundJobEngine get jobEngine => _jobEngine;

  @override
  DateTime Function() get clock => _clock;

  @override
  bool get isDisposed => _disposed;

  @override
  SystemEventPort get eventBus => _scopedBus;

  @override
  BackgroundJobPort get backgroundJobs => _jobPort;

  @override
  String get jjExecutable => 'jj';

  @override
  Set<String> get knownAgentHomeDirs => <String>{
        ?activeAgentHomeDir,
      };

  @override
  void sendNotification(String method, Map<String, dynamic> params) {}

  @override
  Future<String?> resolveOptionalAgentHomeDir(
    Map<String, dynamic> params,
  ) async =>
      (params['agentHomeDir'] as String?) ?? activeAgentHomeDir;

  @override
  String? resolveActiveWorkspaceCwd(Map<String, dynamic> params) =>
      (params['cwd'] as String?) ?? activeWorkspaceCwd;

  Future<void> disposeHost() async {
    _disposed = true;
    _scopedBus.dispose();
    await _jobEngine.dispose();
    await _rootBus.dispose();
  }

  // Unused ServiceHostRuntime members throw UnimplementedError if ever touched unexpectedly.
  @override
  ActorSessionManager get actorManager => throw UnimplementedError();
  @override
  ProviderExecutionQueue get providerQueue => throw UnimplementedError();
  @override
  ModelCatalogService get modelCatalogService => throw UnimplementedError();
  @override
  PersonaInspectionService get personaInspectionService =>
      throw UnimplementedError();
  @override
  ProcessSignalDispatcher get processSignalDispatcher =>
      throw UnimplementedError();
  @override
  ActorBootstrapFactory? get bootstrapFactory => null;
  @override
  int get chatMaxStepsPerTurn => 16;
  @override
  int get autonomousMaxStepsPerTurn => 32;
  @override
  ManagedActorSession requireActiveSession(Map<String, dynamic> params) =>
      throw UnimplementedError();
  @override
  Future<ManagedActorSession> requireOrReloadManagedSession(
    Map<String, dynamic> params,
  ) =>
      throw UnimplementedError();
  @override
  ModelPolicy resolvePolicyForScope({
    required String? agentHomeDir,
    required String cwd,
  }) =>
      throw UnimplementedError();
  @override
  KernelBootstrapConfig customizeAuxiliaryBootstrapConfig(
    KernelBootstrapConfig base,
  ) =>
      base;
  @override
  void emitTeamEvent(TeamEvent event, {String? sessionId}) {}
  @override
  void emitChatTaskNotification(ChatTimelineEntry entry) {}
  @override
  RuntimeDecisionEvaluationPort? get decisionEvaluationPort => null;
  @override
  void setDecisionEvaluationPort(RuntimeDecisionEvaluationPort? port) {}
}

/// Simple in-memory [ServiceRpcRegistrar] for unit/integration testing of RPC routes.
final class TestServiceRpcRegistrar implements ServiceRpcRegistrar {
  final Map<String, ServiceRpcRequestHandler> requests =
      <String, ServiceRpcRequestHandler>{};
  final Map<String, ServiceRpcNotificationHandler> notifications =
      <String, ServiceRpcNotificationHandler>{};

  @override
  void registerRequest(String method, ServiceRpcRequestHandler handler) {
    if (requests.containsKey(method)) {
      throw StateError('Duplicate RPC request method: $method');
    }
    requests[method] = handler;
  }

  @override
  void registerNotification(
    String method,
    ServiceRpcNotificationHandler handler,
  ) {
    if (notifications.containsKey(method)) {
      throw StateError('Duplicate RPC notification method: $method');
    }
    notifications[method] = handler;
  }
}

/// Safely deletes a temporary directory on Windows with retry backoff.
Future<void> safeDeleteTempDir(Directory dir) async {
  if (!dir.existsSync()) {
    return;
  }
  await JjWorkspaceManager.deleteDirectoryWithRetry(dir);
}
