import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:agent_auto_approval/agent_auto_approval.dart';
import 'package:agent_conference/agent_conference.dart';
import 'package:agent_decision/agent_decision.dart';
import 'package:agent_growth/agent_growth.dart';
import 'package:agent_kanban/agent_kanban.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_mcp_hub/agent_mcp_hub.dart';
import 'package:agent_observer/agent_observer.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_shared_board/agent_shared_board.dart';
import 'package:agent_tool_assist/agent_tool_assist.dart';
import 'package:agent_verification/agent_verification.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/acp_test_support.dart';

List<File> _dartFilesIn(Directory dir) {
  if (!dir.existsSync()) {
    return const <File>[];
  }
  return dir
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .toList(growable: false);
}

String _stripLineComments(String source) {
  final out = StringBuffer();
  for (final line in const LineSplitter().convert(source)) {
    final trimmed = line.trimLeft();
    if (trimmed.startsWith('//') || trimmed.startsWith('///')) {
      continue;
    }
    out.writeln(line);
  }
  return out.toString();
}

String _stripDartCommentsPreservingStrings(String source) {
  final out = StringBuffer();
  var i = 0;
  final n = source.length;
  while (i < n) {
    final c = source[i];
    final next = i + 1 < n ? source[i + 1] : '';
    if (c == '/' && next == '/') {
      i += 2;
      while (i < n && source[i] != '\n') {
        i++;
      }
      continue;
    }
    if (c == '/' && next == '*') {
      i += 2;
      while (i + 1 < n && !(source[i] == '*' && source[i + 1] == '/')) {
        if (source[i] == '\n') out.write('\n');
        i++;
      }
      i += 2;
      continue;
    }
    if (c == 'r' && (next == "'" || next == '"')) {
      out.write(c);
      i++;
      final q = source[i];
      out.write(q);
      i++;
      while (i < n && source[i] != q) {
        out.write(source[i]);
        i++;
      }
      if (i < n) {
        out.write(source[i]);
        i++;
      }
      continue;
    }
    if (c == "'" || c == '"') {
      final triple = i + 2 < n && source[i + 1] == c && source[i + 2] == c;
      final delim = triple ? c * 3 : c;
      out.write(delim);
      i += delim.length;
      while (i < n) {
        if (source.startsWith(delim, i)) {
          out.write(delim);
          i += delim.length;
          break;
        }
        if (source[i] == '\\' && i + 1 < n) {
          out.write(source[i]);
          out.write(source[i + 1]);
          i += 2;
          continue;
        }
        out.write(source[i]);
        i++;
      }
      continue;
    }
    out.write(c);
    i++;
  }
  return out.toString();
}

Map<String, String> _buildSdkExcludedEnv() {
  final env = Map<String, String>.from(Platform.environment);
  env.remove('OPENROUTER_API_KEY');

  final jjWhich = Process.runSync('where.exe', const <String>['jj']);
  final jjDirs = <String>{};
  if (jjWhich.exitCode == 0) {
    for (final line
        in const LineSplitter().convert(jjWhich.stdout as String)) {
      final trimmed = line.trim();
      if (trimmed.isNotEmpty) {
        final resolved = File(trimmed).resolveSymbolicLinksSync();
        jjDirs.add(p.dirname(resolved));
      }
    }
  }

  final sysRoot = env['SystemRoot'] ?? r'C:\Windows';
  final cleanPathEntries = <String>[
    p.join(sysRoot, 'System32'),
    sysRoot,
    p.join(sysRoot, 'System32', 'Wbem'),
    ...jjDirs.where(
      (d) =>
          !d.toLowerCase().contains('mise') &&
          !d.toLowerCase().contains('dart'),
    ),
  ];
  env['PATH'] = cleanPathEntries.join(';');
  return env;
}

void main() {
  final repoRoot = resolveRepoRoot();
  final buildDir = p.join(repoRoot, 'build');
  final daemonExe = p.join(buildDir, 'agent_os_daemon.exe');
  final cliExe = p.join(buildDir, 'acp_cli_client.exe');
  final kanbanExe = p.join(buildDir, 'acp_kanban_app.exe');

  group('Stage 3 E3 Automated Architecture & Purity Checks [D-301]..[D-324]',
      () {
    test(
        'E3-1 [D-301], [D-1316], [D-1320], [D-1321], [D-1328], [D-2312], [D-2411], [D-2513], [D-2714], [D-2815], [D-3016], [D-4001]: 17-package workspace & agent_wire, agent_kernel & agent_domain enforce purity boundaries',
        () {
      final rootPubspec =
          File(p.join(repoRoot, 'pubspec.yaml')).readAsStringSync();
      for (final pkg in const <String>[
        'packages/agent_wire',
        'packages/agent_kernel',
        'packages/agent_domain',
        'packages/agent_drivers',
        'packages/agent_runtime',
        'packages/agent_kanban',
        'packages/agent_shared_board',
        'packages/agent_observer',
        'packages/agent_growth',
        'packages/agent_conference',
        'packages/agent_mcp_hub',
        'packages/agent_decision',
        'packages/agent_tool_assist',
        'packages/agent_auto_approval',
        'packages/agent_verification',
        'packages/agent_acp',
        'packages/agent_workbench',
      ]) {
        expect(
          rootPubspec,
          contains(pkg),
          reason: 'Root pubspec.yaml workspace must include $pkg ([D-1328], [D-2714], [D-2815], [D-3016], [D-4001])',
        );
      }

      final wireDir = Directory(p.join(repoRoot, 'packages', 'agent_wire'));
      final wirePubspec =
          File(p.join(wireDir.path, 'pubspec.yaml')).readAsStringSync();
      for (final forbiddenDep in const <String>[
        'http:',
        'win32:',
        'ffi:',
        'yaml:',
        'html:',
        'agent_kernel:',
        'agent_domain:',
        'agent_drivers:',
        'agent_runtime:',
        'agent_acp:',
        'agent_workbench:',
        'agent_kanban:',
        'agent_shared_board:',
        'agent_observer:',
        'agent_growth:',
        'agent_conference:',
        'agent_mcp_hub:',
        'agent_decision:',
        'agent_tool_assist:',
        'agent_auto_approval:',
        'agent_verification:',
      ]) {
        expect(
          wirePubspec,
          isNot(contains(forbiddenDep)),
          reason: 'agent_wire pubspec.yaml must not depend on $forbiddenDep',
        );
      }

      final kernelDir = Directory(p.join(repoRoot, 'packages', 'agent_kernel'));
      final kernelPubspec =
          File(p.join(kernelDir.path, 'pubspec.yaml')).readAsStringSync();
      for (final forbiddenDep in const <String>[
        'http:',
        'win32:',
        'ffi:',
        'yaml:',
        'html:',
        'agent_domain:',
        'agent_drivers:',
        'agent_runtime:',
        'agent_acp:',
        'agent_workbench:',
        'agent_kanban:',
        'agent_shared_board:',
        'agent_observer:',
        'agent_growth:',
        'agent_conference:',
        'agent_mcp_hub:',
        'agent_decision:',
        'agent_tool_assist:',
        'agent_auto_approval:',
        'agent_verification:',
      ]) {
        expect(
          kernelPubspec,
          isNot(contains(forbiddenDep)),
          reason: 'agent_kernel pubspec.yaml must not depend on $forbiddenDep',
        );
      }

      final domainDir = Directory(p.join(repoRoot, 'packages', 'agent_domain'));
      final domainPubspec =
          File(p.join(domainDir.path, 'pubspec.yaml')).readAsStringSync();
      for (final forbiddenDep in const <String>[
        'http:',
        'win32:',
        'ffi:',
        'yaml:',
        'html:',
        'agent_drivers:',
        'agent_runtime:',
        'agent_acp:',
        'agent_workbench:',
        'agent_kanban:',
        'agent_shared_board:',
        'agent_observer:',
        'agent_growth:',
        'agent_conference:',
        'agent_mcp_hub:',
        'agent_decision:',
        'agent_tool_assist:',
        'agent_auto_approval:',
        'agent_verification:',
      ]) {
        expect(
          domainPubspec,
          isNot(contains(forbiddenDep)),
          reason: 'agent_domain pubspec.yaml must not depend on $forbiddenDep',
        );
      }

      final commonForbiddenPatterns = <RegExp>[
        RegExp(r"import\s+'dart:ffi'"),
        RegExp(r"import\s+'dart:mirrors'"),
        RegExp(r"import\s+'package:http/"),
        RegExp(r"import\s+'package:win32/"),
        RegExp(r"import\s+'package:yaml/"),
        RegExp(r"import\s+'package:html/"),
        RegExp(r"import\s+'package:agent_drivers/"),
        RegExp(r"import\s+'package:agent_runtime/"),
        RegExp(r"import\s+'package:agent_kanban/"),
        RegExp(r"import\s+'package:agent_shared_board/"),
        RegExp(r"import\s+'package:agent_observer/"),
        RegExp(r"import\s+'package:agent_growth/"),
        RegExp(r"import\s+'package:agent_conference/"),
        RegExp(r"import\s+'package:agent_mcp_hub/"),
        RegExp(r"import\s+'package:agent_decision/"),
        RegExp(r"import\s+'package:agent_tool_assist/"),
        RegExp(r"import\s+'package:agent_auto_approval/"),
        RegExp(r"import\s+'package:agent_verification/"),
        RegExp(r"import\s+'package:agent_acp/"),
        RegExp(r"import\s+'package:agent_workbench/"),
        RegExp(r'\bHttpClient\b|\bHttpServer\b'),
        RegExp(r"(?<![.\w'])\bstdout\b(?![\w'])"),
      ];

      final wireForbiddenPatterns = <RegExp>[
        ...commonForbiddenPatterns,
        RegExp(r"import\s+'package:agent_kernel/"),
        RegExp(r"import\s+'package:agent_domain/"),
      ];

      final kernelForbiddenPatterns = <RegExp>[
        ...commonForbiddenPatterns,
        RegExp(r"import\s+'package:agent_domain/"),
        RegExp(r"export\s+'package:agent_domain/"),
        // Ring 0 TCB must never perform host writes, process spawning, or socket I/O ([D-1321]).
        RegExp(
          r'\.\s*(writeAsString|writeAsStringSync|writeAsBytes|writeAsBytesSync|openWrite|create|createSync|delete|deleteSync|rename|renameSync|copy|copySync)\s*\(',
        ),
        RegExp(r'\bProcess\s*\.\s*(run|runSync|start)\b'),
        RegExp(r'\b(Socket|ServerSocket|RawSocket|RawDatagramSocket)\b'),
      ];

      final domainForbiddenPatterns = <RegExp>[
        ...commonForbiddenPatterns,
        RegExp(r"import\s+'dart:io'"),
      ];

      final allowedKernelDartIoFile = p.normalize(
        p.join(kernelDir.path, 'lib', 'src', 'vfs_namespace.dart'),
      );
      final dartIoImport = RegExp(r"import\s+'dart:io'");

      final violations = <String>[];
      for (final file
          in _dartFilesIn(Directory(p.join(wireDir.path, 'lib')))) {
        final code = _stripLineComments(file.readAsStringSync());
        for (final pat in wireForbiddenPatterns) {
          if (pat.hasMatch(code)) {
            violations.add('${p.relative(file.path, from: repoRoot)}: ${pat.pattern}');
          }
        }
      }
      for (final file
          in _dartFilesIn(Directory(p.join(kernelDir.path, 'lib')))) {
        final normPath = p.normalize(file.path);
        final code = _stripLineComments(file.readAsStringSync());
        if (normPath != allowedKernelDartIoFile && dartIoImport.hasMatch(code)) {
          violations.add(
            '${p.relative(file.path, from: repoRoot)}: forbidden dart:io import outside vfs_namespace.dart',
          );
        }
        for (final pat in kernelForbiddenPatterns) {
          if (pat.hasMatch(code)) {
            violations.add('${p.relative(file.path, from: repoRoot)}: ${pat.pattern}');
          }
        }
      }
      for (final file
          in _dartFilesIn(Directory(p.join(domainDir.path, 'lib')))) {
        final code = _stripLineComments(file.readAsStringSync());
        for (final pat in domainForbiddenPatterns) {
          if (pat.hasMatch(code)) {
            violations.add('${p.relative(file.path, from: repoRoot)}: ${pat.pattern}');
          }
        }
      }
      expect(violations, isEmpty, reason: 'E3-1 violations: $violations');
    });

    test(
        'E3-2 [D-308]: child Isolate code does not replicate JjDriver; host owns single JjDriver._mutex',
        () {
      final childBootstrap = File(
        p.join(
          repoRoot,
          'packages',
          'agent_runtime',
          'lib',
          'src',
          'worker',
          'child_isolate_bootstrap.dart',
        ),
      ).readAsStringSync();
      final subAgentWorker = File(
        p.join(
          repoRoot,
          'packages',
          'agent_runtime',
          'lib',
          'src',
          'sub_agent_worker.dart',
        ),
      ).readAsStringSync();

      expect(childBootstrap, isNot(contains('JjDriver')));
      expect(childBootstrap, isNot(contains('jj_driver')));
      expect(subAgentWorker, isNot(contains('JjDriver')));
      expect(subAgentWorker, isNot(contains('jj_driver')));

      final jjDriver = File(
        p.join(
          repoRoot,
          'packages',
          'agent_drivers',
          'lib',
          'src',
          'jj',
          'jj_driver.dart',
        ),
      ).readAsStringSync();
      final mutexDeclMatches =
          RegExp(r'final\s+AsyncMutex\s+_mutex\b').allMatches(jjDriver).toList();
      expect(
        mutexDeclMatches,
        hasLength(1),
        reason: 'JjDriver must own exactly one AsyncMutex _mutex',
      );
      expect(
        jjDriver,
        contains('JJ_DRIVER_LOCK_REENTRY_FORBIDDEN'),
        reason:
            'JjDriver must enforce Zone non-reentry detection ([D-2006], [D-2017])',
      );
    });

    test(
        'E3-3 [D-324], [D-1316], [D-2815], [D-3016]: daemon/engine path (including agent_mcp_hub & agent_decision) has 0 direct stdout refs outside agent_wire JsonRpcPeer',
        () {
      final allowedStdoutFiles = <String>{
        p.normalize(
          p.join(
            repoRoot,
            'packages',
            'agent_wire',
            'lib',
            'src',
            'json_rpc_peer.dart',
          ),
        ),
      };
      final daemonEntry = p.normalize(
        p.join(repoRoot, 'packages', 'agent_acp', 'bin', 'agent_os_daemon.dart'),
      );

      final engineDirs = <Directory>[
        Directory(p.join(repoRoot, 'packages', 'agent_wire', 'lib')),
        Directory(p.join(repoRoot, 'packages', 'agent_kernel', 'lib')),
        Directory(p.join(repoRoot, 'packages', 'agent_domain', 'lib')),
        Directory(p.join(repoRoot, 'packages', 'agent_drivers', 'lib')),
        Directory(p.join(repoRoot, 'packages', 'agent_runtime', 'lib')),
        Directory(p.join(repoRoot, 'packages', 'agent_kanban', 'lib')),
        Directory(p.join(repoRoot, 'packages', 'agent_shared_board', 'lib')),
        Directory(p.join(repoRoot, 'packages', 'agent_observer', 'lib')),
        Directory(p.join(repoRoot, 'packages', 'agent_growth', 'lib')),
        Directory(p.join(repoRoot, 'packages', 'agent_conference', 'lib')),
        Directory(p.join(repoRoot, 'packages', 'agent_mcp_hub', 'lib')),
        Directory(p.join(repoRoot, 'packages', 'agent_decision', 'lib')),
        Directory(p.join(repoRoot, 'packages', 'agent_tool_assist', 'lib')),
        Directory(p.join(repoRoot, 'packages', 'agent_auto_approval', 'lib')),
        Directory(p.join(repoRoot, 'packages', 'agent_verification', 'lib')),
      ];

      final acpEngineFiles = <File>[
        ..._dartFilesIn(Directory(p.join(repoRoot, 'packages', 'agent_acp', 'lib')))
            .where(
          (f) => !f.path.contains('${p.separator}cli${p.separator}'),
        ),
        File(daemonEntry),
      ];

      // Match direct dart:io `stdout` sink usage (not `proc.stdout`, `'...stdout...'` strings, or JSON `'stdout': stdout` String fields).
      final directStdoutSink = RegExp(
        r"""\bstdout\s*\.\s*(write|writeln|add|addStream|flush|close)\b|(?<!'stdout')(?<!"stdout"):\s*stdout\b""",
      );
      final violations = <String>[];

      for (final file in <File>[
        for (final d in engineDirs) ..._dartFilesIn(d),
        ...acpEngineFiles,
      ]) {
        final norm = p.normalize(file.path);
        if (allowedStdoutFiles.contains(norm)) {
          continue;
        }
        final code = _stripLineComments(file.readAsStringSync());
        if (norm == daemonEntry) {
          // Only `output: stdout,` (passed to JsonRpcPeer) and `await stdout.flush();` are permitted.
          for (final line in const LineSplitter().convert(code)) {
            if (directStdoutSink.hasMatch(line) &&
                !line.contains('output: stdout') &&
                !line.contains('stdout.flush()')) {
              violations.add('agent_os_daemon.dart: $line');
            }
          }
          continue;
        }
        if (directStdoutSink.hasMatch(code)) {
          violations.add(p.relative(norm, from: repoRoot));
        }
      }
      expect(violations, isEmpty, reason: 'E3-3 stdout violations: $violations');
    });

    test(
        'E3-4 [D-322], [D-323], [D-1318], [D-1319], [D-2815], [D-3016]: agent_workbench has 0 engine/Ring 1 deps/imports, no agent_acp shim, 0 external CDN URLs, loopbackIPv4 only',
        () {
      final acpPkgRoot = p.join(repoRoot, 'packages', 'agent_acp');
      final wirePkgRoot = p.join(repoRoot, 'packages', 'agent_wire');
      final workbenchPkgRoot = p.join(repoRoot, 'packages', 'agent_workbench');

      // (a) Pubspec dependency isolation: agent_workbench <-> engine/agent_acp mutually independent.
      final workbenchPubspec =
          File(p.join(workbenchPkgRoot, 'pubspec.yaml')).readAsStringSync();
      for (final forbiddenDep in const <String>[
        'agent_kernel:',
        'agent_domain:',
        'agent_drivers:',
        'agent_runtime:',
        'agent_acp:',
        'agent_kanban:',
        'agent_shared_board:',
        'agent_observer:',
        'agent_growth:',
        'agent_conference:',
        'agent_mcp_hub:',
        'agent_decision:',
        'agent_tool_assist:',
        'agent_auto_approval:',
        'agent_verification:',
      ]) {
        expect(
          workbenchPubspec,
          isNot(contains(forbiddenDep)),
          reason: 'agent_workbench pubspec.yaml must not depend on $forbiddenDep',
        );
      }
      final acpPubspec =
          File(p.join(acpPkgRoot, 'pubspec.yaml')).readAsStringSync();
      expect(
        acpPubspec,
        isNot(contains('agent_workbench:')),
        reason: 'agent_acp pubspec.yaml must not depend on agent_workbench (B-02)',
      );

      // (b) Complete migration (B-02): old agent_acp/bin/acp_kanban_app.dart & lib/src/kanban/ must not exist.
      expect(
        File(p.join(acpPkgRoot, 'bin', 'acp_kanban_app.dart')).existsSync(),
        isFalse,
        reason: 'Old packages/agent_acp/bin/acp_kanban_app.dart forwarding shim is forbidden (B-02)',
      );
      expect(
        Directory(p.join(acpPkgRoot, 'lib', 'src', 'kanban')).existsSync(),
        isFalse,
        reason: 'Old packages/agent_acp/lib/src/kanban/ directory must be removed (B-02)',
      );
      final workbenchEntry =
          p.normalize(p.join(workbenchPkgRoot, 'bin', 'acp_kanban_app.dart'));
      expect(
        File(workbenchEntry).existsSync(),
        isTrue,
        reason: 'Missing packages/agent_workbench/bin/acp_kanban_app.dart',
      );

      // (c) Transitive import graph from packages/agent_workbench/{bin/acp_kanban_app.dart, lib/**}.
      final queue = <String>[
        workbenchEntry,
        ..._dartFilesIn(Directory(p.join(workbenchPkgRoot, 'lib')))
            .map((f) => p.normalize(f.path)),
      ];
      final visited = <String>{};
      final forbiddenHits = <String>[];
      final importRegex = RegExp(r'''(?:import|export)\s+['"]([^'"]+)['"]''');

      while (queue.isNotEmpty) {
        final current = queue.removeLast();
        if (!visited.add(current)) {
          continue;
        }
        final content = File(current).readAsStringSync();
        for (final m in importRegex.allMatches(content)) {
          final uri = m.group(1)!;
          if (uri.startsWith('package:agent_kernel') ||
              uri.startsWith('package:agent_domain') ||
              uri.startsWith('package:agent_drivers') ||
              uri.startsWith('package:agent_runtime') ||
              uri.startsWith('package:agent_kanban') ||
              uri.startsWith('package:agent_shared_board') ||
              uri.startsWith('package:agent_observer') ||
              uri.startsWith('package:agent_growth') ||
              uri.startsWith('package:agent_conference') ||
              uri.startsWith('package:agent_mcp_hub') ||
              uri.startsWith('package:agent_decision') ||
              uri.startsWith('package:agent_tool_assist') ||
              uri.startsWith('package:agent_auto_approval') ||
              uri.startsWith('package:agent_verification') ||
              uri.startsWith('package:agent_acp')) {
            forbiddenHits.add('${p.relative(current, from: repoRoot)} -> $uri');
            continue;
          }
          String? nextPath;
          if (uri.startsWith('package:agent_workbench/')) {
            nextPath = p.normalize(
              p.join(
                workbenchPkgRoot,
                'lib',
                uri.substring('package:agent_workbench/'.length),
              ),
            );
          } else if (uri.startsWith('package:agent_wire/')) {
            nextPath = p.normalize(
              p.join(wirePkgRoot, 'lib', uri.substring('package:agent_wire/'.length)),
            );
          } else if (!uri.contains(':')) {
            nextPath = p.normalize(p.join(p.dirname(current), uri));
          }
          if (nextPath != null && File(nextPath).existsSync()) {
            queue.add(nextPath);
          }
        }
      }

      expect(visited.length, greaterThanOrEqualTo(8));
      expect(forbiddenHits, isEmpty);

      // (d) TA-P4-06 / [D-919] / [D-1319] / [D-1325]: filesystem scan of UI asset sources under agent_workbench/lib/ and web/.
      // Runtime composition & HTTP GET / checks live in packages/agent_workbench/test/kanban_workbench_ui_test.dart.
      final urlPattern = RegExp(r'https?://', caseSensitive: false);
      final workbenchLibDir = Directory(p.join(workbenchPkgRoot, 'lib'));
      final uiFiles = _dartFilesIn(workbenchLibDir)
          .where((f) => p.basename(f.path).startsWith('kanban_ui_'))
          .toList(growable: false);
      expect(
        uiFiles.map((f) => p.basename(f.path)).toList(),
        equals(<String>['kanban_ui_assets.dart']),
        reason:
            'Legacy kanban_ui_script.dart / kanban_ui_styles.dart must be consolidated into single generated kanban_ui_assets.dart ([D-1325]).',
      );
      for (final uiFile in uiFiles) {
        final content = uiFile.readAsStringSync();
        expect(
          urlPattern.allMatches(content),
          isEmpty,
          reason:
              'External http(s):// URL found in ${p.relative(uiFile.path, from: repoRoot)}',
        );
      }
      final webDir = Directory(p.join(workbenchPkgRoot, 'web'));
      expect(
        webDir.existsSync(),
        isTrue,
        reason: 'Expected packages/agent_workbench/web/ real web asset directory ([D-1325]).',
      );
      final webFiles =
          webDir.listSync(recursive: true).whereType<File>().toList(growable: false);
      expect(
        webFiles.length,
        greaterThanOrEqualTo(7),
        reason: 'Expected index.html, styles.css, and 5 js/*.js files under packages/agent_workbench/web/.',
      );
      for (final entity in webFiles) {
        final content = entity.readAsStringSync();
        expect(
          urlPattern.allMatches(content),
          isEmpty,
          reason:
              'External http(s):// URL found in ${p.relative(entity.path, from: repoRoot)}',
        );
      }

      final serverCode = File(
        p.join(workbenchPkgRoot, 'lib', 'src', 'kanban_server.dart'),
      ).readAsStringSync();
      expect(serverCode, contains('InternetAddress.loopbackIPv4'));
      expect(serverCode, isNot(contains('anyIPv4')));
      expect(serverCode, isNot(contains('0.0.0.0')));
    });

    test(
        'E3-5 [D-315], [D-324], [D-1318], [D-1324], [D-2815]: production 3 binary CLIs and split CLI/workbench modules have 0 SSRF relaxation flags or crash-injection backdoors',
        () {
      final acpCliDir = Directory(
        p.join(repoRoot, 'packages', 'agent_acp', 'lib', 'src', 'cli'),
      );
      final acpCliDartFiles = _dartFilesIn(acpCliDir);
      final acpCliNames = acpCliDartFiles.map((f) => p.basename(f.path)).toSet();
      for (final requiredSplit in const <String>[
        'acp_cli_runner.dart',
        'cli_slash_commands.dart',
        'cli_session_renderer.dart',
        'cli_permission_and_stdin.dart',
        'cli_mcp_commands.dart',
      ]) {
        expect(
          acpCliNames,
          contains(requiredSplit),
          reason: 'Missing split CLI module $requiredSplit ([D-1324], [D-2813]).',
        );
      }

      final workbenchSrcFiles = _dartFilesIn(
        Directory(p.join(repoRoot, 'packages', 'agent_workbench', 'lib', 'src')),
      );
      expect(workbenchSrcFiles, isNotEmpty);

      final cliFiles = <File>[
        File(p.join(repoRoot, 'packages', 'agent_acp', 'bin', 'agent_os_daemon.dart')),
        File(p.join(repoRoot, 'packages', 'agent_acp', 'bin', 'acp_cli_client.dart')),
        File(p.join(repoRoot, 'packages', 'agent_workbench', 'bin', 'acp_kanban_app.dart')),
        ...acpCliDartFiles,
        ...workbenchSrcFiles,
      ];
      final backdoorPatterns = <RegExp>[
        RegExp(r'allow[-_]?private[-_]?ip', caseSensitive: false),
        RegExp(r'allow-private-network', caseSensitive: false),
        RegExp(r'disable[-_]?ssrf', caseSensitive: false),
        RegExp(r'no[-_]?ssrf', caseSensitive: false),
        RegExp(r'inject[-_]?crash', caseSensitive: false),
        RegExp(r'fault[-_]?inject', caseSensitive: false),
        RegExp(r'crash[-_]?inject', caseSensitive: false),
      ];
      final hits = <String>[];
      for (final file in cliFiles) {
        expect(file.existsSync(), isTrue, reason: 'Missing CLI file: ${file.path}');
        final content = file.readAsStringSync();
        for (final pat in backdoorPatterns) {
          if (pat.hasMatch(content)) {
            hits.add('${p.relative(file.path, from: repoRoot)}: ${pat.pattern}');
          }
        }
      }
      expect(hits, isEmpty, reason: 'Backdoor flags detected: $hits');
    });
    test(
        'E3-6 [D-2312], [D-2411], [D-2513], [D-2714], [D-2815], [D-3016], [D-4001]: Core 5 + agent_workbench have zero Ring 1 dependencies/symbols/wire literals & 10 Ring 1 mutual imports are 0 (90 ordered pairs)',
        () {
      const corePackages = <String>[
        'agent_wire',
        'agent_kernel',
        'agent_domain',
        'agent_drivers',
        'agent_runtime',
      ];
      const ring1Packages = <String>[
        'agent_kanban',
        'agent_shared_board',
        'agent_observer',
        'agent_growth',
        'agent_conference',
        'agent_mcp_hub',
        'agent_decision',
        'agent_tool_assist',
        'agent_auto_approval',
        'agent_verification',
      ];

      // Check 1: pubspec.yaml (core 5 + agent_workbench) has zero Ring 1 deps.
      final pubspecViolations = <String>[];
      final ring1PubspecRe = RegExp(
        r'\b(agent_kanban|agent_shared_board|agent_observer|agent_growth|agent_conference|agent_mcp_hub|agent_decision|agent_tool_assist|agent_auto_approval|agent_verification)\s*:',
      );
      for (final pkg in <String>[...corePackages, 'agent_workbench']) {
        final pubspec = File(
          p.join(repoRoot, 'packages', pkg, 'pubspec.yaml'),
        ).readAsStringSync();
        if (ring1PubspecRe.hasMatch(pubspec)) {
          pubspecViolations.add(pkg);
        }
      }
      expect(
        pubspecViolations,
        isEmpty,
        reason: 'Ring 1 dependency found: $pubspecViolations',
      );

      // Check 2: legacy lib/src/{board,shared_board,growth,chat} directories are gone.
      for (final pkg in const <String>[
        'agent_domain',
        'agent_drivers',
        'agent_runtime',
      ]) {
        for (final legacySubdir in const <String>[
          'board',
          'shared_board',
          'growth',
          'chat',
        ]) {
          expect(
            Directory(
              p.join(repoRoot, 'packages', pkg, 'lib', 'src', legacySubdir),
            ).existsSync(),
            isFalse,
            reason: 'Legacy lib/src/$legacySubdir must not exist in $pkg',
          );
        }
      }

      // Check 3: comment-stripped forbidden imports/identifiers/wire literals.
      final forbiddenPatterns = <String, RegExp>{
        'import': RegExp(
          r'''package:(agent_kanban|agent_shared_board|agent_observer|agent_growth|agent_conference|agent_mcp_hub|agent_decision|agent_tool_assist|agent_auto_approval|agent_verification)\b''',
        ),
        'domain/runtime': RegExp(
          r'\b(BoardCard\w*|BoardColumn\w*|BoardIntegrationStatus|BoardActorType|BoardStateMachine|BoardTransition\w*|BoardDiscussion\w*|PendingInputPrompt|CardBudget|AoDevCard\w*|MainlineMerge\w*|RebaseUnstartedCardResult|StackedTask\w*|StackedCascade\w*|WorkspaceTaskLedger|BoardCoordinator\w*|BoardEvent\w*|BoardMainline\w*|PlanSquash\w*|PlanStatusMainline\w*|BoardCardStore|FileSystemBoardCardStore|BoardCardMarkdownCodec|BoardCardFrontmatter\w*|JjMainline\w*|JjPlanSquash\w*|TaskDecompositionService|TaskBoundTurnRunner|ChatNotificationBridge|KanbanSystemService|KanbanRpc\w*|KanbanPrompts|kanbanMaxSteps\w*|SharedBoardDocument|SharedBoardStore|SharedBoardCoordinator\w*|SharedBoardEvent\w*|SharedBoardRpcHandlers|SharedBoardSystemService|sysSharedBoard\w*|sharedBoardCoordinator\w*|sharedBoardRegistry|ObserverSystemService|ObserverAggregator|ObserverRpc\w*)\b',
        ),
        'growth-domain/runtime': RegExp(
          r'\b(GrowthSystemService|GrowthCoordinator|GrowthRpcHandlers|GrowthStatusInspector|GrowthEvent|GrowthTimelineEntry|GrowthTimelineSnapshot|GrowthRevertDriver|GrowthRevertResult|SharedSkillPromoter|SkillTelemetryUpdater|SkillMaturityEvaluator|SkillMutationDriver|SkillMutationValidator|SkillMemoryOps|RetrospectiveRunner|RetrospectiveJobExecutor|RetrospectiveRunResult|RetroVcsIntegrator|RetroJobRecoveryService|RetroWorkspaceNaming|TrajectoryDistiller|DistilledTrajectory|TrajectoryDistillInput|DistilledActivatedSkill|BackgroundJobScheduler|BackgroundJobKind|GrowthPrompts)\b',
        ),
        'conference-domain/runtime': RegExp(
          r'\b(ConferenceSystemService|ConferenceCoordinator|ConferenceRpcHandlers|ConferencePrompts|ConferenceProtocol|ConferenceConvene\w*|GroupChatOrchestrator|GroupChatEvent|GroupChatResult|buildGroupMentionTurnPrompt|buildGroupRoundRobinIntentPrompt)\b',
        ),
        'mcp-hub-domain/runtime': RegExp(
          r'\b(McpHubSystemService|McpHubBroker|McpHubConfigLoader|McpHubEffectiveConfig|McpHubAclEvaluator|McpHubRpcHandlers|McpOutputQuarantine)\b',
        ),
        // Ring 1 Decision service symbols only; intentionally excludes core-layer
        // DecisionDriver / DecisionModelConfig / RuntimeDecisionEvaluationPort ([D-3016]).
        'decision-domain/runtime': RegExp(
          r'\b(DecisionSystemService|DecisionAvailabilityResolver|DecisionTargetResolver|OwnSessionIoSpillReader|DecisionRankBatcher|DecisionCommandSpecs|DecisionRpcHandlers)\b',
        ),
        'tool-assist-domain/runtime': RegExp(
          r'\b(ToolAssistSystemService|ToolAssistSyscallHook|ToolAssistLlmHook|ToolAssistSessionState|EditBlockAnchorSuggester|EinvalHintSuggester|DoomLoopBreaker)\b',
        ),
        'auto-approval-domain/runtime': RegExp(
          r'\b(AutoApprovalSystemService|AutoApprovalEvaluator|AutoApprovalRpcHandlers)\b',
        ),
        'verification-domain/runtime': RegExp(
          r'\b(VerificationSystemService|VerificationPreSquashTxHook|VerificationSandboxRunner|VerificationSuitesConfigLoader|VerificationReportStore)\b',
        ),
        'old-methods': RegExp(
          r'\b(allocateCardWorkspace|reattachCardWorkspace|removeCardWorkspace|allocateTaskWorkspace|removeTaskWorkspace|syncTaskWorkspaceAndCascade|integrateWorkerChangesIntoTask|diffForTask|cardWorkspaceName|cardWorkspaceRoot|taskWorkspaceName|taskWorkspaceRoot)\b',
        ),
        'growth-old-methods': RegExp(
          r'\b(retroWorkspaceName|retroWorkspaceRoot|retrospectiveInstruction)\b',
        ),
        'wire': RegExp(
          r'''['"](_fm_agent_os/board_|_fm_agent_os/stack_|_fm_agent_os/observer/|sys_board_|sys_dispatch_card|sys_task_stack|kanban_board_|kanban_dispatch_card|kanban_task_stack|svc:kanban|cap_svc_kanban|--kanban-max-steps|ws-card-|ws-task-|sys_shared_board_|shared_board_(list|read|write)|svc:shared_board|cap_svc_shared_board|svc:observer)''',
        ),
        'growth-wire': RegExp(
          r'(ws-retro-|svc:growth|cap_svc_growth)',
        ),
        'conference-wire': RegExp(
          r'''(['"]conference_convene['"]|svc:conference|cap_svc_conference)''',
        ),
        'mcp-hub-wire': RegExp(
          r'(svc:mcp_hub|cap_svc_mcp_hub)',
        ),
        'decision-wire': RegExp(
          r'(svc:decision|cap_svc_decision)',
        ),
        'verification-wire': RegExp(
          r'(ws-verify-|svc:verification|cap_svc_verification)',
        ),
        'kanban-word': RegExp(r'kanban', caseSensitive: false),
      };
      // agent_wire legitimately defines AcpMethods.sharedBoard* / AcpNotifications.sharedBoardEvent,
      // AcpMethods.{reflect,growth*,skillPromoteShared} / AcpNotifications.growthEvent,
      // AcpMethods.{groupChatSend,groupChatCancel} / AcpNotifications.chatEvent,
      // AcpMethods.mcpHub*, AcpMethods.decisionStatus, AcpMethods.autoApproval*,
      // and AcpMethods.verificationStatus constants.
      final sharedBoardWireCore4 = RegExp(r'''['"]_fm_agent_os/shared_board_''');
      final growthRpcWireCore4 = RegExp(
        r'''['"](_fm_agent_os/(reflect|growth_status|growth_timeline|growth_revert|skill_promote_shared|growth_event))['"]''',
      );
      final conferenceRpcWireCore4 = RegExp(
        r'''['"]_fm_agent_os/group_chat_(send|cancel)['"]''',
      );
      final mcpHubRpcWireCore4 = RegExp(r'''['"]_fm_agent_os/mcp_hub/''');
      final decisionRpcWireCore4 = RegExp(r'''['"]_fm_agent_os/decision/''');
      final autoApprovalRpcWireCore4 =
          RegExp(r'''['"]_fm_agent_os/auto_approval/''');
      final verificationRpcWireCore4 =
          RegExp(r'''['"]_fm_agent_os/verification/''');
      final violations = <String>[];
      for (final pkg in corePackages) {
        for (final file
            in _dartFilesIn(Directory(p.join(repoRoot, 'packages', pkg, 'lib')))) {
          final stripped =
              _stripDartCommentsPreservingStrings(file.readAsStringSync());
          for (final entry in forbiddenPatterns.entries) {
            if (entry.value.hasMatch(stripped)) {
              violations.add(
                '${p.relative(file.path, from: repoRoot)}: ${entry.key} (${entry.value.pattern})',
              );
            }
          }
          if (pkg != 'agent_wire' && sharedBoardWireCore4.hasMatch(stripped)) {
            violations.add(
              '${p.relative(file.path, from: repoRoot)}: shared-board-wire (${sharedBoardWireCore4.pattern})',
            );
          }
          if (pkg != 'agent_wire' && growthRpcWireCore4.hasMatch(stripped)) {
            violations.add(
              '${p.relative(file.path, from: repoRoot)}: growth-rpc-wire (${growthRpcWireCore4.pattern})',
            );
          }
          if (pkg != 'agent_wire' && conferenceRpcWireCore4.hasMatch(stripped)) {
            violations.add(
              '${p.relative(file.path, from: repoRoot)}: conference-rpc-wire (${conferenceRpcWireCore4.pattern})',
            );
          }
          if (pkg != 'agent_wire' && mcpHubRpcWireCore4.hasMatch(stripped)) {
            violations.add(
              '${p.relative(file.path, from: repoRoot)}: mcp-hub-rpc-wire (${mcpHubRpcWireCore4.pattern})',
            );
          }
          if (pkg != 'agent_wire' && decisionRpcWireCore4.hasMatch(stripped)) {
            violations.add(
              '${p.relative(file.path, from: repoRoot)}: decision-rpc-wire (${decisionRpcWireCore4.pattern})',
            );
          }
          if (pkg != 'agent_wire' && autoApprovalRpcWireCore4.hasMatch(stripped)) {
            violations.add(
              '${p.relative(file.path, from: repoRoot)}: auto-approval-rpc-wire (${autoApprovalRpcWireCore4.pattern})',
            );
          }
          if (pkg != 'agent_wire' && verificationRpcWireCore4.hasMatch(stripped)) {
            violations.add(
              '${p.relative(file.path, from: repoRoot)}: verification-rpc-wire (${verificationRpcWireCore4.pattern})',
            );
          }
        }
      }

      // Check 3b: agent_workbench/lib must also have zero conference, mcp_hub, decision, tool_assist, auto_approval & verification domain/runtime/wire references.
      final workbenchConferencePatterns = <String, RegExp>{
        'import': forbiddenPatterns['import']!,
        'conference-domain/runtime':
            forbiddenPatterns['conference-domain/runtime']!,
        'conference-wire': forbiddenPatterns['conference-wire']!,
        'mcp-hub-domain/runtime': forbiddenPatterns['mcp-hub-domain/runtime']!,
        'mcp-hub-wire': forbiddenPatterns['mcp-hub-wire']!,
        'decision-domain/runtime': forbiddenPatterns['decision-domain/runtime']!,
        'decision-wire': forbiddenPatterns['decision-wire']!,
        'decision-rpc-wire': decisionRpcWireCore4,
        'tool-assist-domain/runtime':
            forbiddenPatterns['tool-assist-domain/runtime']!,
        'auto-approval-domain/runtime':
            forbiddenPatterns['auto-approval-domain/runtime']!,
        'verification-domain/runtime':
            forbiddenPatterns['verification-domain/runtime']!,
        'verification-wire': forbiddenPatterns['verification-wire']!,
      };
      for (final file in _dartFilesIn(
        Directory(p.join(repoRoot, 'packages', 'agent_workbench', 'lib')),
      )) {
        final stripped =
            _stripDartCommentsPreservingStrings(file.readAsStringSync());
        for (final entry in workbenchConferencePatterns.entries) {
          if (entry.value.hasMatch(stripped)) {
            violations.add(
              '${p.relative(file.path, from: repoRoot)}: ${entry.key} (${entry.value.pattern})',
            );
          }
        }
      }

      // Check 4: Ring 1 packages (10 services -> 90 ordered pairs) have zero mutual pubspec dependencies or package: imports.
      final mutualViolations = <String>[];
      var checkedPairs = 0;
      for (final pkgA in ring1Packages) {
        final pubspecA = File(
          p.join(repoRoot, 'packages', pkgA, 'pubspec.yaml'),
        ).readAsStringSync();
        for (final pkgB in ring1Packages) {
          if (pkgA == pkgB) {
            continue;
          }
          checkedPairs++;
          if (RegExp('\\b$pkgB\\s*:').hasMatch(pubspecA)) {
            mutualViolations.add('$pkgA/pubspec.yaml -> $pkgB');
          }
          final importB = RegExp('package:$pkgB\\b');
          for (final file in _dartFilesIn(
            Directory(p.join(repoRoot, 'packages', pkgA, 'lib')),
          )) {
            final stripped =
                _stripDartCommentsPreservingStrings(file.readAsStringSync());
            if (importB.hasMatch(stripped)) {
              mutualViolations.add(
                '${p.relative(file.path, from: repoRoot)} -> package:$pkgB',
              );
            }
          }
        }
      }
      expect(
        checkedPairs,
        equals(90),
        reason: 'Must check all 90 ordered pairs across 10 Ring 1 packages ([D-4001])',
      );
      expect(violations, isEmpty, reason: 'E3-6 violations: $violations');
      expect(
        mutualViolations,
        isEmpty,
        reason: 'E3-6 Ring 1 mutual violations: $mutualViolations',
      );
    });

    test(
        'E3-7 [D-2219], [D-2312], [D-2411], [D-2513], [D-2714], [D-2815], [D-3016], [REQ-08.2]: ServiceManifest contract & JSON round-trip checks pass for KanbanSystemService, SharedBoardSystemService, ObserverSystemService, GrowthSystemService, ConferenceSystemService, McpHubSystemService, DecisionSystemService, and test services',
        () async {
      final serviceIdRe = RegExp(r'^[a-z][a-z0-9_]{1,31}$');

      void assertJsonRoundTrip(Object? value, String label) {
        final encoded = jsonEncode(value);
        final decoded = jsonDecode(encoded);
        expect(
          decoded,
          equals(value),
          reason: '$label must round-trip cleanly through jsonDecode(jsonEncode(x))',
        );
      }

      void verifyManifestContract(ServiceManifest manifest) {
        // (a) serviceId regex, non-empty metadata, unique command names.
        expect(
          serviceIdRe.hasMatch(manifest.serviceId),
          isTrue,
          reason: 'Invalid serviceId: "${manifest.serviceId}"',
        );
        expect(
          manifest.serviceId,
          isNot(equals('sys')),
          reason: 'serviceId must not be reserved "sys"',
        );
        expect(manifest.version.trim(), isNotEmpty);
        expect(manifest.description.trim(), isNotEmpty);
        expect(manifest.whenToUse.trim(), isNotEmpty);
        assertJsonRoundTrip(
          manifest.toManifestSchemaJson(),
          '${manifest.serviceId}.manifest.toManifestSchemaJson',
        );

        final seenNames = <String>{};
        for (final cmd in manifest.commands) {
          expect(
            seenNames.add(cmd.name),
            isTrue,
            reason: 'Duplicate command name "${cmd.name}" in ${manifest.serviceId}',
          );

          // (b) effect == read must not open pass gate or require mutating rights.
          if (cmd.effect == ServiceCommandEffect.read) {
            expect(
              cmd.opensPassGateOnMutation,
              isFalse,
              reason: '${manifest.serviceId}.${cmd.name}: read command must not open pass gate on mutation',
            );
            expect(
              cmd.requiredRight,
              isNot(equals(CapRight.writeCow)),
              reason: '${manifest.serviceId}.${cmd.name}: read command must not require CapRight.writeCow',
            );
            expect(
              cmd.requiredRight,
              isNot(equals(CapRight.vcsTx)),
              reason: '${manifest.serviceId}.${cmd.name}: read command must not require CapRight.vcsTx',
            );
          }

          // (c) All non-hidden commands must have non-empty description, object inputSchema, non-null example.
          if (cmd.exposureTier != ServiceExposureTier.hidden) {
            expect(
              cmd.description.trim(),
              isNotEmpty,
              reason: '${manifest.serviceId}.${cmd.name}: description required',
            );
            expect(
              cmd.inputSchema['type'],
              equals('object'),
              reason: '${manifest.serviceId}.${cmd.name}: inputSchema.type must be "object"',
            );
            expect(
              cmd.example,
              isNotNull,
              reason: '${manifest.serviceId}.${cmd.name}: non-hidden command requires non-null example',
            );
            // (d) example and inputSchema must be JSON-round-trippable.
            assertJsonRoundTrip(
              cmd.inputSchema,
              '${manifest.serviceId}.${cmd.name}.inputSchema',
            );
            assertJsonRoundTrip(
              cmd.example,
              '${manifest.serviceId}.${cmd.name}.example',
            );
          }
        }
      }

      // Production KanbanSystemService + lightweight test service manifest.
      final tempDir = createTempTestDir('fm_wp4a_manifest_contract_');
      addTearDown(() => safeDeleteDir(tempDir));
      final boardStore = BoardCardStore(
        targetWorkspaceDir: tempDir.path,
      );
      final coordinator = BoardCoordinator(
        defaultTargetWorkspaceDir: tempDir.path,
        store: boardStore,
      );
      final kanbanService = KanbanSystemService(
        standaloneBoardCoordinatorProvider: () => coordinator,
      );
      final sharedBoardRegistry = SharedBoardCoordinatorRegistry();
      final sharedBoardService = SharedBoardSystemService(
        coordinatorRegistry: sharedBoardRegistry,
      );
      final observerService = ObserverSystemService();
      final growthService = GrowthSystemService();
      final conferenceService = ConferenceSystemService();
      final mcpHubService = McpHubSystemService();
      addTearDown(mcpHubService.dispose);
      final decisionService = DecisionSystemService();
      addTearDown(decisionService.dispose);
      final toolAssistService = ToolAssistSystemService();
      addTearDown(toolAssistService.dispose);
      final autoApprovalService = AutoApprovalSystemService();
      addTearDown(autoApprovalService.dispose);
      final verificationService = VerificationSystemService();
      addTearDown(verificationService.dispose);
      final testEchoService = _ManifestContractEchoService();

      verifyManifestContract(kanbanService.manifest);
      verifyManifestContract(sharedBoardService.manifest);
      verifyManifestContract(observerService.manifest);
      verifyManifestContract(growthService.manifest);
      verifyManifestContract(conferenceService.manifest);
      verifyManifestContract(mcpHubService.manifest);
      verifyManifestContract(decisionService.manifest);
      verifyManifestContract(toolAssistService.manifest);
      verifyManifestContract(autoApprovalService.manifest);
      verifyManifestContract(verificationService.manifest);
      verifyManifestContract(testEchoService.manifest);

      // ObserverSystemService must expose zero LLM commands (hidden read-only telemetry service, [D-2407]/[D-2411]).
      final observerManifest = observerService.manifest;
      expect(
        observerManifest.commands,
        isEmpty,
        reason: 'ObserverSystemService must expose 0 commands',
      );
      expect(
        observerManifest.commands
            .where((c) => c.exposureTier == ServiceExposureTier.direct)
            .length,
        equals(0),
        reason: 'ObserverSystemService direct command count must be 0',
      );
      expect(
        observerManifest.commands
            .where((c) => c.exposureTier == ServiceExposureTier.discoverable)
            .length,
        equals(0),
        reason: 'ObserverSystemService discoverable command count must be 0',
      );
      assertJsonRoundTrip(
        observerManifest.rpcMethods.toList()..sort(),
        'observer.manifest.rpcMethods',
      );

      // GrowthSystemService must expose zero LLM commands (hidden autonomous growth service, [D-2508]/[D-2513]).
      final growthManifest = growthService.manifest;
      expect(growthManifest.serviceId, equals('growth'));
      expect(
        growthManifest.commands,
        isEmpty,
        reason: 'GrowthSystemService must expose 0 commands',
      );
      expect(
        growthManifest.commands
            .where((c) => c.exposureTier == ServiceExposureTier.direct)
            .length,
        equals(0),
        reason: 'GrowthSystemService direct command count must be 0',
      );
      expect(
        growthManifest.commands
            .where((c) => c.exposureTier == ServiceExposureTier.discoverable)
            .length,
        equals(0),
        reason: 'GrowthSystemService discoverable command count must be 0',
      );
      expect(
        growthManifest.commands
            .where((c) => c.exposureTier == ServiceExposureTier.hidden)
            .length,
        equals(0),
        reason: 'GrowthSystemService hidden command count must be 0',
      );
      expect(
        growthManifest.ownedWorkspacePrefixes,
        contains('ws-retro-'),
      );
      expect(
        growthManifest.rpcMethods,
        hasLength(5),
      );
      expect(
        growthManifest.rpcMethods,
        containsAll(const <String>[
          '_fm_agent_os/reflect',
          '_fm_agent_os/growth_status',
          '_fm_agent_os/growth_timeline',
          '_fm_agent_os/growth_revert',
          '_fm_agent_os/skill_promote_shared',
        ]),
      );
      assertJsonRoundTrip(
        growthManifest.rpcMethods.toList()..sort(),
        'growth.manifest.rpcMethods',
      );
      expect(
        growthManifest.rpcNotifications,
        contains('_fm_agent_os/growth_event'),
      );
      assertJsonRoundTrip(
        growthManifest.rpcNotifications.toList()..sort(),
        'growth.manifest.rpcNotifications',
      );

      // ConferenceSystemService contract: 1 discoverable command (`conference_convene`),
      // ownedSessionKeyPrefixes {'chat:group', 'conference:'}, 2 RPC methods, 1 notification ([D-2704], [D-2714]).
      final conferenceManifest = conferenceService.manifest;
      expect(conferenceManifest.serviceId, equals('conference'));
      expect(
        conferenceManifest.ownedSessionKeyPrefixes,
        equals(const <String>{'chat:group', 'conference:'}),
      );
      expect(
        conferenceManifest.rpcMethods,
        equals(const <String>{
          '_fm_agent_os/group_chat_send',
          '_fm_agent_os/group_chat_cancel',
        }),
      );
      assertJsonRoundTrip(
        conferenceManifest.rpcMethods.toList()..sort(),
        'conference.manifest.rpcMethods',
      );
      expect(
        conferenceManifest.rpcNotifications,
        equals(const <String>{'_fm_agent_os/chat_event'}),
      );
      assertJsonRoundTrip(
        conferenceManifest.rpcNotifications.toList()..sort(),
        'conference.manifest.rpcNotifications',
      );
      expect(
        conferenceManifest.commands
            .where((c) => c.exposureTier == ServiceExposureTier.direct)
            .length,
        equals(0),
        reason: 'ConferenceSystemService direct command count must be 0',
      );
      final conferenceDiscoverable = conferenceManifest.commands
          .where((c) => c.exposureTier == ServiceExposureTier.discoverable)
          .toList(growable: false);
      expect(
        conferenceDiscoverable.map((c) => c.name).toList(),
        equals(const <String>['conference_convene']),
        reason:
            'ConferenceSystemService must expose exactly 1 discoverable command: conference_convene',
      );
      expect(
        conferenceManifest.commands
            .where((c) => c.exposureTier == ServiceExposureTier.hidden)
            .length,
        equals(0),
        reason: 'ConferenceSystemService hidden command count must be 0',
      );

      // McpHubSystemService contract: 4 discoverable commands (`list_servers`, `search_tools`,
      // `describe_tool`, `call_tool`), direct: 0, hidden: 0, botHomeReadOnlySubpaths ['services/mcp_hub'],
      // 4 Plane 2 management RPC methods ([D-2806], [D-2810], [D-2812], [D-2815]).
      final mcpHubManifest = mcpHubService.manifest;
      expect(mcpHubManifest.serviceId, equals('mcp_hub'));
      expect(
        mcpHubManifest.botHomeReadOnlySubpaths,
        contains('services/mcp_hub'),
      );
      expect(
        mcpHubManifest.rpcMethods,
        equals(const <String>{
          '_fm_agent_os/mcp_hub/status',
          '_fm_agent_os/mcp_hub/servers',
          '_fm_agent_os/mcp_hub/reload',
          '_fm_agent_os/mcp_hub/disconnect',
        }),
      );
      assertJsonRoundTrip(
        mcpHubManifest.rpcMethods.toList()..sort(),
        'mcp_hub.manifest.rpcMethods',
      );
      expect(
        mcpHubManifest.commands
            .where((c) => c.exposureTier == ServiceExposureTier.direct)
            .length,
        equals(0),
        reason: 'McpHubSystemService direct command count must be 0',
      );
      final mcpHubDiscoverable = mcpHubManifest.commands
          .where((c) => c.exposureTier == ServiceExposureTier.discoverable)
          .toList(growable: false);
      expect(
        mcpHubDiscoverable.map((c) => c.name).toList(),
        equals(const <String>[
          'list_servers',
          'search_tools',
          'describe_tool',
          'call_tool',
        ]),
        reason:
            'McpHubSystemService must expose exactly 4 discoverable commands: list_servers, search_tools, describe_tool, call_tool',
      );
      expect(
        mcpHubManifest.commands
            .where((c) => c.exposureTier == ServiceExposureTier.hidden)
            .length,
        equals(0),
        reason: 'McpHubSystemService hidden command count must be 0',
      );

      // DecisionSystemService contract: 2 discoverable commands (`evaluate`, `rank`),
      // direct: 0, hidden: 0, 1 Plane 2 read-only status RPC (`_fm_agent_os/decision/status`) ([D-3006], [D-3007], [D-3015], [D-3016]).
      final decisionManifest = decisionService.manifest;
      expect(decisionManifest.serviceId, equals('decision'));
      expect(
        decisionManifest.rpcMethods,
        equals(const <String>{'_fm_agent_os/decision/status'}),
      );
      assertJsonRoundTrip(
        decisionManifest.rpcMethods.toList()..sort(),
        'decision.manifest.rpcMethods',
      );
      expect(
        decisionManifest.commands
            .where((c) => c.exposureTier == ServiceExposureTier.direct)
            .length,
        equals(0),
        reason: 'DecisionSystemService direct command count must be 0',
      );
      final decisionDiscoverable = decisionManifest.commands
          .where((c) => c.exposureTier == ServiceExposureTier.discoverable)
          .toList(growable: false);
      expect(
        decisionDiscoverable.map((c) => c.name).toList(),
        equals(const <String>['evaluate', 'rank']),
        reason:
            'DecisionSystemService must expose exactly 2 discoverable commands: evaluate, rank',
      );
      expect(
        decisionManifest.commands
            .where((c) => c.exposureTier == ServiceExposureTier.hidden)
            .length,
        equals(0),
        reason: 'DecisionSystemService hidden command count must be 0',
      );

      // ToolAssistSystemService contract: hidden (0 commands, 0 RPCs, 0 tok Segment 0) ([D-4101]).
      final toolAssistManifest = toolAssistService.manifest;
      expect(toolAssistManifest.serviceId, equals('tool_assist'));
      expect(toolAssistManifest.commands, isEmpty);
      expect(toolAssistManifest.rpcMethods, isEmpty);

      // AutoApprovalSystemService contract: hidden (0 commands, 2 RPCs, 0 tok Segment 0) ([D-4201]).
      final autoApprovalManifest = autoApprovalService.manifest;
      expect(autoApprovalManifest.serviceId, equals('auto_approval'));
      expect(autoApprovalManifest.commands, isEmpty);
      expect(
        autoApprovalManifest.rpcMethods,
        equals(const <String>{
          '_fm_agent_os/auto_approval/status',
          '_fm_agent_os/auto_approval/set_mode',
        }),
      );
      assertJsonRoundTrip(
        autoApprovalManifest.rpcMethods.toList()..sort(),
        'auto_approval.manifest.rpcMethods',
      );

      // VerificationSystemService contract: 2 discoverable commands, ws-verify-* prefix, 1 RPC ([D-4301]).
      final verificationManifest = verificationService.manifest;
      expect(verificationManifest.serviceId, equals('verification'));
      expect(
        verificationManifest.ownedWorkspacePrefixes,
        equals(const <String>{'ws-verify-'}),
      );
      expect(
        verificationManifest.botHomeReadOnlySubpaths,
        contains('services/verification'),
      );
      expect(
        verificationManifest.rpcMethods,
        equals(const <String>{'_fm_agent_os/verification/status'}),
      );
      expect(
        verificationManifest.commands
            .where((c) => c.exposureTier == ServiceExposureTier.direct),
        isEmpty,
      );
      expect(
        verificationManifest.commands
            .where((c) => c.exposureTier == ServiceExposureTier.discoverable)
            .map((c) => c.name)
            .toList(),
        equals(const <String>['verification_run', 'verification_status']),
      );

      final registry = ServiceRegistry(<SystemService>[
        kanbanService,
        sharedBoardService,
        observerService,
        growthService,
        conferenceService,
        mcpHubService,
        decisionService,
        toolAssistService,
        autoApprovalService,
        verificationService,
        testEchoService,
      ]);

      final cspace = CapabilityTable(
        initialEntries: <CapabilityEntry>[
          CapabilityEntry(
            handle: const CapHandle('cap_svc_kanban'),
            resourceScope: 'svc:kanban',
            rights: const <CapRight>{CapRight.read, CapRight.writeCow},
          ),
          CapabilityEntry(
            handle: const CapHandle('cap_svc_shared_board'),
            resourceScope: 'svc:shared_board',
            rights: const <CapRight>{CapRight.read, CapRight.writeCow},
          ),
          CapabilityEntry(
            handle: const CapHandle('cap_svc_observer'),
            resourceScope: 'svc:observer',
            rights: const <CapRight>{CapRight.read},
          ),
          CapabilityEntry(
            handle: const CapHandle('cap_svc_growth'),
            resourceScope: 'svc:growth',
            rights: const <CapRight>{CapRight.read, CapRight.writeCow},
          ),
          CapabilityEntry(
            handle: const CapHandle('cap_svc_conference'),
            resourceScope: 'svc:conference',
            rights: const <CapRight>{CapRight.read},
          ),
          CapabilityEntry(
            handle: const CapHandle('cap_svc_mcp_hub'),
            resourceScope: 'svc:mcp_hub',
            rights: const <CapRight>{CapRight.read, CapRight.mcpCall},
          ),
          CapabilityEntry(
            handle: const CapHandle('cap_svc_decision'),
            resourceScope: 'svc:decision',
            rights: const <CapRight>{CapRight.read},
          ),
          CapabilityEntry(
            handle: const CapHandle('cap_svc_echo_check'),
            resourceScope: 'svc:echo_check',
            rights: const <CapRight>{CapRight.read, CapRight.writeCow},
          ),
        ],
      );
      final pcb = ProcessControlBlock(
        pid: 1,
        name: 'manifest_contract_probe',
        ring: ProtectionRing.ring1,
        cspace: cspace,
        quota: const ResourceQuota(maxTotalSyscalls: 50),
        namespace: VfsNamespace(workspaceHostRoot: tempDir.path),
        memory: VirtualContextMemory(
          sessionId: 'sess_manifest_contract',
          systemInstruction: PinnedSystemInstruction(
            instruction: 'System',
            tools: const <SyscallToolSchema>[],
          ),
        ),
      );
      final serviceResolver = registry.bindSession(
        () => throw StateError('Not used for list/describe'),
      );

      // (d) sys_service_list output round-trip.
      final listedServices = serviceResolver.listVisibleServices(pcb);
      final listPayload = <String, dynamic>{
        'services': <Map<String, dynamic>>[
          for (final s in listedServices) s.toJson(),
        ],
      };
      assertJsonRoundTrip(listPayload, 'sys_service_list');
      final listedIds = listedServices.map((s) => s.id).toList();
      expect(
        listedIds,
        containsAll(<String>[
          'conference',
          'decision',
          'echo_check',
          'kanban',
          'mcp_hub',
          'shared_board',
        ]),
      );
      expect(
        listedIds,
        isNot(contains('growth')),
        reason: 'Hidden GrowthSystemService must not be exposed in sys_service_list',
      );
      expect(
        listedIds,
        isNot(contains('observer')),
        reason: 'Hidden ObserverSystemService must not be exposed in sys_service_list',
      );
      expect(
        serviceResolver.describeVisibleService(
          callerPcb: pcb,
          serviceId: 'growth',
        ),
        isNull,
        reason: 'Hidden GrowthSystemService must not be described via sys_service_describe',
      );

      // (d) sys_service_describe (overview & single command detail) output round-trip.
      for (final svc in <SystemService>[
        kanbanService,
        sharedBoardService,
        conferenceService,
        mcpHubService,
        decisionService,
        testEchoService,
      ]) {
        final sid = svc.manifest.serviceId;
        final overview = serviceResolver.describeVisibleService(
          callerPcb: pcb,
          serviceId: sid,
        );
        expect(overview, isNotNull, reason: 'Expected overview for $sid');
        assertJsonRoundTrip(overview!.toJson(), 'sys_service_describe($sid)');

        for (final cmd in svc.manifest.commands) {
          if (cmd.exposureTier == ServiceExposureTier.hidden) {
            expect(
              serviceResolver.describeVisibleService(
                callerPcb: pcb,
                serviceId: sid,
                command: cmd.name,
              ),
              isNull,
              reason: 'Hidden command $sid.${cmd.name} must not be described',
            );
            continue;
          }
          final detail = serviceResolver.describeVisibleService(
            callerPcb: pcb,
            serviceId: sid,
            command: cmd.name,
          );
          expect(detail, isNotNull, reason: 'Expected detail for $sid.${cmd.name}');
          assertJsonRoundTrip(
            detail!.toJson(),
            'sys_service_describe($sid, ${cmd.name})',
          );
        }
      }

      // (d) Representative command response payloads round-trip cleanly.
      assertJsonRoundTrip(
        <String, dynamic>{
          'cards': <Map<String, dynamic>>[
            for (final c in await coordinator.store.loadAll()) c.toJson(),
          ],
        },
        'kanban.board_list representative response',
      );
      final listedBoards = await sharedBoardRegistry
          .getOrCreate(agentHomeDir: tempDir.path)
          .listBoards();
      assertJsonRoundTrip(
        <String, dynamic>{
          'activeBoardId': listedBoards.activeBoardId,
          'boards': <Map<String, dynamic>>[
            for (final b in listedBoards.boards) b.toJson(),
          ],
        },
        'shared_board.shared_board_list representative response',
      );
      assertJsonRoundTrip(
        <String, dynamic>{
          'ok': true,
          'conveneId': 'conv_probe_1',
          'protocol': 'delphi',
          'participants': <String>['architect', 'reviewer'],
          'speakers': <String>['architect', 'reviewer'],
          'botTurnsExecuted': 3,
          'maxBotTurns': 4,
          'stopReason': 'completed',
          'conclusion': 'Recommend SQLite WAL for indexed queries.',
          'transcript': <Map<String, dynamic>>[
            <String, dynamic>{
              'stage': 'stage1_independent',
              'personaId': 'architect',
              'text': 'SQLite WAL supports concurrent reads.',
            },
          ],
          'usage': <String, dynamic>{
            'promptTokens': 120,
            'completionTokens': 45,
            'totalTokens': 165,
          },
        },
        'conference.conference_convene representative response',
      );
      assertJsonRoundTrip(
        <String, dynamic>{
          'servers': <Map<String, dynamic>>[
            <String, dynamic>{
              'name': 'docs_mcp',
              'transportType': 'http',
              'status': 'idle',
              'cachedToolCount': 0,
              'approvalPolicy': 'ask',
            },
          ],
        },
        'mcp_hub.list_servers representative response',
      );
      assertJsonRoundTrip(
        <String, dynamic>{
          'server': 'docs_mcp',
          'tool': 'search_docs',
          'isError': false,
          'content':
              '<untrusted_mcp_output server="docs_mcp" tool="search_docs">\nok\n</untrusted_mcp_output>',
        },
        'mcp_hub.call_tool representative response',
      );
      assertJsonRoundTrip(
        <String, dynamic>{
          'model': 'local-ollama/d3:4b',
          'provider': 'local-ollama',
          'wireFormat': 'systemone',
          'targetSummary': <String, dynamic>{
            'kind': 'vfs_file',
            'path': '/workspace/lib/main.dart',
            'charCount': 128,
            'imageCount': 0,
            'truncated': false,
          },
          'answers': <String, dynamic>{
            'has_issue': <String, dynamic>{
              'kind': 'predicate',
              'probability': 0.87,
              'verdict': true,
              'confidence': 0.74,
            },
          },
          'usage': <String, dynamic>{
            'httpRequests': 1,
            'promptTokens': 64,
            'costMicroUsd': 0,
          },
        },
        'decision.evaluate representative response',
      );
      assertJsonRoundTrip(
        <String, dynamic>{
          'model': 'local-ollama/d3:4b',
          'provider': 'local-ollama',
          'wireFormat': 'systemone',
          'totalCandidates': 2,
          'evaluatedCandidates': 2,
          'ranked': <Map<String, dynamic>>[
            <String, dynamic>{
              'rank': 1,
              'candidateId': 'c0',
              'ref': '/workspace/lib/a.dart',
              'score': 0.91,
              'verdict': true,
            },
          ],
          'usage': <String, dynamic>{
            'httpRequests': 1,
            'promptTokens': 96,
            'costMicroUsd': 0,
          },
        },
        'decision.rank representative response',
      );
      assertJsonRoundTrip(
        <String, dynamic>{
          'service': 'echo_check',
          'id': testEchoService.manifest.commands
              .firstWhere((c) => c.name == 'item_get')
              .example!['id'],
        },
        'echo_check.item_get representative response',
      );
    });

  });

  group('Stage 3 E1 AOT 3-Binary Standalone & NDJSON Purity [D-324]', () {
    test(
        'all 3 built .exe binaries start standalone with dart/mise excluded from PATH',
        () async {
      expect(File(daemonExe).existsSync(), isTrue, reason: 'Missing $daemonExe');
      expect(File(cliExe).existsSync(), isTrue, reason: 'Missing $cliExe');
      expect(File(kanbanExe).existsSync(), isTrue, reason: 'Missing $kanbanExe');

      final sdkExcludedEnv = _buildSdkExcludedEnv();
      // Confirm dart & mise are genuinely unreachable in sdkExcludedEnv.
      expect(
        Process.runSync(
          'where.exe',
          const <String>['dart'],
          environment: sdkExcludedEnv,
          includeParentEnvironment: false,
        ).exitCode,
        isNot(equals(0)),
      );
      expect(
        Process.runSync(
          'where.exe',
          const <String>['mise'],
          environment: sdkExcludedEnv,
          includeParentEnvironment: false,
        ).exitCode,
        isNot(equals(0)),
      );

      // 1. --help on all 3 binaries
      final helpOutputs = <String, String>{};
      for (final exe in <String>[daemonExe, cliExe, kanbanExe]) {
        final helpRes = Process.runSync(
          exe,
          const <String>['--help'],
          environment: sdkExcludedEnv,
          includeParentEnvironment: false,
        );
        expect(
          helpRes.exitCode,
          equals(0),
          reason: '$exe --help failed: ${helpRes.stderr}',
        );
        helpOutputs[exe] = '${helpRes.stdout}\n${helpRes.stderr}';
      }
      expect(helpOutputs[daemonExe], contains('--no-kanban'));
      expect(helpOutputs[daemonExe], contains('growth'));
      expect(helpOutputs[daemonExe], contains('conference'));
      expect(helpOutputs[daemonExe], contains('mcp_hub'));
      expect(helpOutputs[daemonExe], contains('decision'));
      expect(helpOutputs[daemonExe], contains('coding'));
      expect(helpOutputs[cliExe], contains('--no-kanban'));
      expect(helpOutputs[cliExe], contains('conference'));
      expect(helpOutputs[cliExe], contains('mcp_hub'));
      expect(helpOutputs[cliExe], contains('decision'));
      expect(helpOutputs[kanbanExe], contains('conference'));
      expect(helpOutputs[kanbanExe], contains('mcp_hub'));
      expect(helpOutputs[kanbanExe], contains('decision'));

      final ctxInspectHelpRes = Process.runSync(
        cliExe,
        const <String>['context', 'inspect', '--help'],
        environment: sdkExcludedEnv,
        includeParentEnvironment: false,
      );
      expect(
        ctxInspectHelpRes.exitCode,
        equals(0),
        reason: 'context inspect --help failed: ${ctxInspectHelpRes.stderr}',
      );
      final ctxInspectHelpText =
          '${ctxInspectHelpRes.stdout}\n${ctxInspectHelpRes.stderr}';
      expect(ctxInspectHelpText, contains('growth'));
      expect(ctxInspectHelpText, contains('conference'));
      expect(ctxInspectHelpText, contains('mcp_hub'));
      expect(ctxInspectHelpText, contains('decision'));
      expect(ctxInspectHelpText, contains('coding'));

      // 2. agent_os_daemon.exe initialize -> board_list roundtrip (default mount)
      final tempProbeDir = createTempTestDir('fm_wp9_no_kanban_probe_');
      addTearDown(() => safeDeleteDir(tempProbeDir));
      final daemonProc = await Process.start(
        daemonExe,
        const <String>[],
        environment: sdkExcludedEnv,
        includeParentEnvironment: false,
      );
      final daemonStdout = <String>[];
      daemonProc.stdout
          .transform(const Utf8Decoder())
          .transform(const LineSplitter())
          .listen(daemonStdout.add);
      daemonProc.stdin.writeln(
        jsonEncode(<String, dynamic>{
          'jsonrpc': '2.0',
          'id': 1,
          'method': 'initialize',
          'params': <String, dynamic>{'protocolVersion': 1},
        }),
      );
      daemonProc.stdin.writeln(
        jsonEncode(<String, dynamic>{
          'jsonrpc': '2.0',
          'id': 2,
          'method': '_fm_agent_os/board_list',
          'params': <String, dynamic>{
            'cwd': tempProbeDir.path,
          },
        }),
      );
      daemonProc.stdin.writeln(
        jsonEncode(<String, dynamic>{
          'jsonrpc': '2.0',
          'id': 3,
          'method': '_fm_agent_os/decision/status',
          'params': <String, dynamic>{
            'cwd': tempProbeDir.path,
          },
        }),
      );
      await daemonProc.stdin.flush();
      await daemonProc.stdin.close();
      expect(
        await daemonProc.exitCode.timeout(const Duration(seconds: 10)),
        equals(0),
      );
      expect(daemonStdout, hasLength(3));
      final daemonFramesById = <Object?, Map<String, dynamic>>{};
      for (final line in daemonStdout) {
        final frame = jsonDecode(line) as Map<String, dynamic>;
        expect(frame['jsonrpc'], equals('2.0'));
        daemonFramesById[frame['id']] = frame;
      }
      final initFrame = daemonFramesById[1];
      expect(
        initFrame,
        isNotNull,
        reason: 'Missing initialize (id=1) response: $daemonStdout',
      );
      final initResult = initFrame!['result'] as Map<String, dynamic>;
      expect(initResult['protocolVersion'], 1);
      final initCapabilities =
          initResult['agentCapabilities'] as Map<String, dynamic>;
      expect(
        initCapabilities['mcpCapabilities'],
        equals(const <String, dynamic>{'http': true, 'sse': false}),
        reason:
            'Default daemon with mcp_hub mounted must advertise mcpCapabilities {http: true, sse: false} ([D-2813], [D-2815])',
      );
      final boardFrame = daemonFramesById[2];
      expect(
        boardFrame,
        isNotNull,
        reason: 'Missing board_list (id=2) response: $daemonStdout',
      );
      expect(
        boardFrame!['error'],
        isNull,
        reason: 'Default daemon must serve Ring 1 board_list RPC: $boardFrame',
      );
      expect(
        (boardFrame['result'] as Map<String, dynamic>)['cards'],
        isA<List<dynamic>>(),
      );
      final decisionStatusFrame = daemonFramesById[3];
      expect(
        decisionStatusFrame,
        isNotNull,
        reason: 'Missing _fm_agent_os/decision/status (id=3) response: $daemonStdout',
      );
      expect(
        decisionStatusFrame!['error'],
        isNull,
        reason:
            'Default daemon must serve Ring 1 _fm_agent_os/decision/status RPC: $decisionStatusFrame',
      );
      final decisionStatusResult =
          decisionStatusFrame['result'] as Map<String, dynamic>;
      expect(decisionStatusResult['serviceId'], equals('decision'));
      expect(decisionStatusResult['configured'], isFalse);
      expect(decisionStatusResult['available'], isFalse);

      // 2b. --no-kanban daemon fails closed with -32601 for board/stack RPCs.
      final noKanbanProc = await Process.start(
        daemonExe,
        const <String>['--no-kanban'],
        environment: sdkExcludedEnv,
        includeParentEnvironment: false,
      );
      final noKanbanStdout = <String>[];
      noKanbanProc.stdout
          .transform(const Utf8Decoder())
          .transform(const LineSplitter())
          .listen(noKanbanStdout.add);
      noKanbanProc.stdin.writeln(
        jsonEncode(<String, dynamic>{
          'jsonrpc': '2.0',
          'id': 1,
          'method': 'initialize',
          'params': <String, dynamic>{'protocolVersion': 1},
        }),
      );
      noKanbanProc.stdin.writeln(
        jsonEncode(<String, dynamic>{
          'jsonrpc': '2.0',
          'id': 2,
          'method': '_fm_agent_os/board_list',
          'params': <String, dynamic>{
            'sessionId': 'sess_probe',
            'cwd': tempProbeDir.path,
          },
        }),
      );
      noKanbanProc.stdin.writeln(
        jsonEncode(<String, dynamic>{
          'jsonrpc': '2.0',
          'id': 3,
          'method': '_fm_agent_os/stack_list',
          'params': <String, dynamic>{
            'sessionId': 'sess_probe',
            'cwd': tempProbeDir.path,
          },
        }),
      );
      await noKanbanProc.stdin.flush();
      await noKanbanProc.stdin.close();
      expect(
        await noKanbanProc.exitCode.timeout(const Duration(seconds: 10)),
        equals(0),
      );
      expect(noKanbanStdout, hasLength(3));
      expect(
        ((jsonDecode(noKanbanStdout[0]) as Map<String, dynamic>)['result']
            as Map<String, dynamic>)['protocolVersion'],
        1,
      );
      final noBoardFrame = jsonDecode(noKanbanStdout[1]) as Map<String, dynamic>;
      expect(
        (noBoardFrame['error'] as Map<String, dynamic>)['code'],
        equals(-32601),
      );
      final noStackFrame = jsonDecode(noKanbanStdout[2]) as Map<String, dynamic>;
      expect(
        (noStackFrame['error'] as Map<String, dynamic>)['code'],
        equals(-32601),
      );

      // 2c. --disable-service growth fails closed with -32601 for growth RPCs while core skills_list succeeds ([D-2514]).
      final tempGrowthProbeRepo = createTempTestDir('fm_wp4a_growth_probe_');
      addTearDown(() => safeDeleteDir(tempGrowthProbeRepo));
      final growthProbeJjInit = Process.runSync(
        'jj',
        const <String>['--no-pager', 'git', 'init', '--colocate'],
        workingDirectory: tempGrowthProbeRepo.path,
        environment: sdkExcludedEnv,
        includeParentEnvironment: false,
      );
      expect(
        growthProbeJjInit.exitCode,
        equals(0),
        reason: '${growthProbeJjInit.stderr}',
      );
      File(p.join(tempGrowthProbeRepo.path, 'SOUL.md'))
          .writeAsStringSync('# Probe Bot\n');

      final noGrowthProc = await Process.start(
        daemonExe,
        const <String>['--disable-service', 'growth'],
        environment: sdkExcludedEnv,
        includeParentEnvironment: false,
      );
      final noGrowthStdout = <String>[];
      noGrowthProc.stdout
          .transform(const Utf8Decoder())
          .transform(const LineSplitter())
          .listen(noGrowthStdout.add);
      noGrowthProc.stdin.writeln(
        jsonEncode(<String, dynamic>{
          'jsonrpc': '2.0',
          'id': 1,
          'method': 'initialize',
          'params': <String, dynamic>{'protocolVersion': 1},
        }),
      );
      for (final entry in const <(int, String)>[
        (2, '_fm_agent_os/growth_status'),
        (3, '_fm_agent_os/reflect'),
        (4, '_fm_agent_os/growth_timeline'),
        (5, '_fm_agent_os/growth_revert'),
        (6, '_fm_agent_os/skill_promote_shared'),
      ]) {
        noGrowthProc.stdin.writeln(
          jsonEncode(<String, dynamic>{
            'jsonrpc': '2.0',
            'id': entry.$1,
            'method': entry.$2,
            'params': <String, dynamic>{
              'cwd': tempGrowthProbeRepo.path,
            },
          }),
        );
      }
      noGrowthProc.stdin.writeln(
        jsonEncode(<String, dynamic>{
          'jsonrpc': '2.0',
          'id': 7,
          'method': '_fm_agent_os/skills_list',
          'params': <String, dynamic>{
            'cwd': tempGrowthProbeRepo.path,
          },
        }),
      );
      await noGrowthProc.stdin.flush();
      await noGrowthProc.stdin.close();
      expect(
        await noGrowthProc.exitCode.timeout(const Duration(seconds: 10)),
        equals(0),
      );
      expect(noGrowthStdout, hasLength(7));
      expect(
        ((jsonDecode(noGrowthStdout[0]) as Map<String, dynamic>)['result']
            as Map<String, dynamic>)['protocolVersion'],
        1,
      );
      for (var i = 1; i <= 5; i++) {
        final growthErrFrame =
            jsonDecode(noGrowthStdout[i]) as Map<String, dynamic>;
        expect(
          (growthErrFrame['error'] as Map<String, dynamic>)['code'],
          equals(-32601),
          reason:
              'Disabled growth RPC #${i + 1} must return -32601: $growthErrFrame',
        );
      }
      final skillsListFrame =
          jsonDecode(noGrowthStdout[6]) as Map<String, dynamic>;
      expect(skillsListFrame['id'], 7);
      expect(
        skillsListFrame['error'],
        isNull,
        reason: 'Core skills_list must remain available without growth: $skillsListFrame',
      );
      expect(skillsListFrame['result'], isA<Map<String, dynamic>>());

      // 2d. context inspect --profile full --json vs --profile coding --json reports
      // growth (0 tokens) and conference (discoverable 1, index-only tokens in full; absent in coding) ([D-2514], [D-2714]).
      final ctxInspectRes = Process.runSync(
        cliExe,
        <String>[
          'context',
          'inspect',
          '--bot-home',
          tempGrowthProbeRepo.path,
          '--model',
          'local-ollama/test-model',
          '--profile',
          'full',
          '--json',
        ],
        environment: sdkExcludedEnv,
        includeParentEnvironment: false,
      );
      expect(
        ctxInspectRes.exitCode,
        equals(0),
        reason: 'context inspect failed: ${ctxInspectRes.stderr}',
      );
      final ctxInspectJson =
          jsonDecode(ctxInspectRes.stdout as String) as Map<String, dynamic>;
      final mountedServices = (ctxInspectJson['mountedServices'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final growthEntry = mountedServices.firstWhere(
        (m) => m['id'] == 'growth',
        orElse: () => throw StateError(
          'Expected growth in mountedServices: $mountedServices',
        ),
      );
      expect(growthEntry['estimatedSegment0Tokens'], equals(0));
      expect(growthEntry['estimatedToolSchemaTokens'], equals(0));
      expect(growthEntry['estimatedServiceIndexTokens'], equals(0));

      final conferenceEntry = mountedServices.firstWhere(
        (m) => m['id'] == 'conference',
        orElse: () => throw StateError(
          'Expected conference in mountedServices: $mountedServices',
        ),
      );
      final confCounts =
          conferenceEntry['commandCounts'] as Map<String, dynamic>;
      expect(confCounts['direct'], equals(0));
      expect(confCounts['discoverable'], equals(1));
      expect(confCounts['hidden'], equals(0));
      expect(conferenceEntry['estimatedToolSchemaTokens'], equals(0));
      expect(
        conferenceEntry['estimatedServiceIndexTokens'],
        greaterThan(0),
      );
      expect(
        conferenceEntry['estimatedSegment0Tokens'],
        equals(conferenceEntry['estimatedServiceIndexTokens']),
      );

      final mcpHubEntry = mountedServices.firstWhere(
        (m) => m['id'] == 'mcp_hub',
        orElse: () => throw StateError(
          'Expected mcp_hub in mountedServices: $mountedServices',
        ),
      );
      final mcpHubCounts =
          mcpHubEntry['commandCounts'] as Map<String, dynamic>;
      expect(mcpHubCounts['direct'], equals(0));
      expect(mcpHubCounts['discoverable'], equals(4));
      expect(mcpHubCounts['hidden'], equals(0));
      expect(mcpHubEntry['estimatedToolSchemaTokens'], equals(0));
      expect(mcpHubEntry['estimatedServiceIndexTokens'], greaterThan(0));
      expect(
        mcpHubEntry['estimatedSegment0Tokens'],
        equals(mcpHubEntry['estimatedServiceIndexTokens']),
      );

      final decisionUnconfiguredEntry = mountedServices.firstWhere(
        (m) => m['id'] == 'decision',
        orElse: () => throw StateError(
          'Expected decision in mountedServices: $mountedServices',
        ),
      );
      expect(decisionUnconfiguredEntry['estimatedToolSchemaTokens'], equals(0));
      expect(decisionUnconfiguredEntry['estimatedServiceIndexTokens'], equals(0));
      expect(decisionUnconfiguredEntry['estimatedSegment0Tokens'], equals(0));

      // Configured decision in .agent_os/models.json reports discoverable: 2, index > 0, toolSchema: 0 (0 HTTP, [D-3011], [D-3016]).
      final tempDecisionConfiguredDir =
          createTempTestDir('fm_wp4b_decision_cfg_probe_');
      addTearDown(() => safeDeleteDir(tempDecisionConfiguredDir));
      final decisionCfgJjInit = Process.runSync(
        'jj',
        const <String>['--no-pager', 'git', 'init', '--colocate'],
        workingDirectory: tempDecisionConfiguredDir.path,
        environment: sdkExcludedEnv,
        includeParentEnvironment: false,
      );
      expect(
        decisionCfgJjInit.exitCode,
        equals(0),
        reason: '${decisionCfgJjInit.stderr}',
      );
      File(p.join(tempDecisionConfiguredDir.path, 'SOUL.md'))
          .writeAsStringSync('# Decision Probe Bot\n');
      File(p.join(tempDecisionConfiguredDir.path, '.agent_os', 'models.json'))
        ..createSync(recursive: true)
        ..writeAsStringSync(jsonEncode(<String, dynamic>{
          'decision': 'local-ollama/d3:4b',
        }));

      final ctxInspectDecisionCfgRes = Process.runSync(
        cliExe,
        <String>[
          'context',
          'inspect',
          '--cwd',
          tempDecisionConfiguredDir.path,
          '--bot-home',
          tempDecisionConfiguredDir.path,
          '--model',
          'local-ollama/test-model',
          '--profile',
          'full',
          '--json',
        ],
        environment: sdkExcludedEnv,
        includeParentEnvironment: false,
      );
      expect(
        ctxInspectDecisionCfgRes.exitCode,
        equals(0),
        reason:
            'context inspect (configured decision) failed: ${ctxInspectDecisionCfgRes.stderr}',
      );
      final ctxInspectDecisionCfgJson =
          jsonDecode(ctxInspectDecisionCfgRes.stdout as String)
              as Map<String, dynamic>;
      final decisionCfgMounted =
          (ctxInspectDecisionCfgJson['mountedServices'] as List<dynamic>)
              .cast<Map<String, dynamic>>();
      final decisionConfiguredEntry = decisionCfgMounted.firstWhere(
        (m) => m['id'] == 'decision',
        orElse: () => throw StateError(
          'Expected decision in configured mountedServices: $decisionCfgMounted',
        ),
      );
      final decisionCounts =
          decisionConfiguredEntry['commandCounts'] as Map<String, dynamic>;
      expect(decisionCounts['direct'], equals(0));
      expect(decisionCounts['discoverable'], equals(2));
      expect(decisionCounts['hidden'], equals(0));
      expect(decisionConfiguredEntry['estimatedToolSchemaTokens'], equals(0));
      expect(
        decisionConfiguredEntry['estimatedServiceIndexTokens'],
        greaterThan(0),
      );
      expect(
        decisionConfiguredEntry['estimatedSegment0Tokens'],
        equals(decisionConfiguredEntry['estimatedServiceIndexTokens']),
      );

      final ctxInspectCodingRes = Process.runSync(
        cliExe,
        <String>[
          'context',
          'inspect',
          '--bot-home',
          tempGrowthProbeRepo.path,
          '--model',
          'local-ollama/test-model',
          '--profile',
          'coding',
          '--json',
        ],
        environment: sdkExcludedEnv,
        includeParentEnvironment: false,
      );
      expect(
        ctxInspectCodingRes.exitCode,
        equals(0),
        reason: 'context inspect --profile coding failed: ${ctxInspectCodingRes.stderr}',
      );
      final ctxInspectCodingJson =
          jsonDecode(ctxInspectCodingRes.stdout as String) as Map<String, dynamic>;
      final codingMountedServices =
          (ctxInspectCodingJson['mountedServices'] as List<dynamic>)
              .cast<Map<String, dynamic>>();
      expect(
        codingMountedServices.any((m) => m['id'] == 'conference'),
        isFalse,
        reason:
            'conference must not be mounted in --profile coding: $codingMountedServices',
      );
      expect(
        codingMountedServices.any((m) => m['id'] == 'mcp_hub'),
        isTrue,
        reason:
            'mcp_hub must be mounted in --profile coding (5 services): $codingMountedServices',
      );
      expect(
        codingMountedServices.any((m) => m['id'] == 'decision'),
        isTrue,
        reason:
            'decision must be mounted in --profile coding (5 services): $codingMountedServices',
      );

      final ctxInspectCoreRes = Process.runSync(
        cliExe,
        <String>[
          'context',
          'inspect',
          '--bot-home',
          tempGrowthProbeRepo.path,
          '--model',
          'local-ollama/test-model',
          '--profile',
          'core',
          '--json',
        ],
        environment: sdkExcludedEnv,
        includeParentEnvironment: false,
      );
      expect(
        ctxInspectCoreRes.exitCode,
        equals(0),
        reason: 'context inspect --profile core failed: ${ctxInspectCoreRes.stderr}',
      );
      final ctxInspectCoreJson =
          jsonDecode(ctxInspectCoreRes.stdout as String) as Map<String, dynamic>;
      final coreMountedServices =
          (ctxInspectCoreJson['mountedServices'] as List<dynamic>)
              .cast<Map<String, dynamic>>();
      expect(
        coreMountedServices,
        isEmpty,
        reason:
            '--profile core must mount 0 Ring 1 services (including no mcp_hub): $coreMountedServices',
      );

      // 2e. --disable-service conference and --profile coding fail closed with -32601
      // for group_chat_send / group_chat_cancel while keeping stdout 100% pure NDJSON ([D-2714]).
      for (final daemonFlags in const <List<String>>[
        <String>['--disable-service', 'conference'],
        <String>['--profile', 'coding'],
      ]) {
        final noConfProc = await Process.start(
          daemonExe,
          daemonFlags,
          environment: sdkExcludedEnv,
          includeParentEnvironment: false,
        );
        final noConfStdout = <String>[];
        noConfProc.stdout
            .transform(const Utf8Decoder())
            .transform(const LineSplitter())
            .listen(noConfStdout.add);
        noConfProc.stdin.writeln(
          jsonEncode(<String, dynamic>{
            'jsonrpc': '2.0',
            'id': 1,
            'method': 'initialize',
            'params': <String, dynamic>{'protocolVersion': 1},
          }),
        );
        noConfProc.stdin.writeln(
          jsonEncode(<String, dynamic>{
            'jsonrpc': '2.0',
            'id': 2,
            'method': '_fm_agent_os/group_chat_send',
            'params': <String, dynamic>{
              'agentHomeDir': tempGrowthProbeRepo.path,
              'message': 'hello group',
            },
          }),
        );
        noConfProc.stdin.writeln(
          jsonEncode(<String, dynamic>{
            'jsonrpc': '2.0',
            'id': 3,
            'method': '_fm_agent_os/group_chat_cancel',
            'params': <String, dynamic>{
              'agentHomeDir': tempGrowthProbeRepo.path,
            },
          }),
        );
        await noConfProc.stdin.flush();
        await noConfProc.stdin.close();
        expect(
          await noConfProc.exitCode.timeout(const Duration(seconds: 10)),
          equals(0),
          reason: 'daemon $daemonFlags exited non-zero',
        );
        expect(noConfStdout, hasLength(3));
        for (final line in noConfStdout) {
          final decoded = jsonDecode(line);
          expect(decoded, isA<Map<String, dynamic>>());
          expect((decoded as Map<String, dynamic>)['jsonrpc'], equals('2.0'));
        }
        final sendErrFrame =
            jsonDecode(noConfStdout[1]) as Map<String, dynamic>;
        expect(
          (sendErrFrame['error'] as Map<String, dynamic>)['code'],
          equals(-32601),
          reason:
              'group_chat_send with $daemonFlags must return -32601: $sendErrFrame',
        );
        final cancelErrFrame =
            jsonDecode(noConfStdout[2]) as Map<String, dynamic>;
        expect(
          (cancelErrFrame['error'] as Map<String, dynamic>)['code'],
          equals(-32601),
          reason:
              'group_chat_cancel with $daemonFlags must return -32601: $cancelErrFrame',
        );
      }

      // 2f. --disable-service mcp_hub and --profile core omit mcpCapabilities on initialize
      // and fail closed with -32601 for all 4 _fm_agent_os/mcp_hub/* RPCs while keeping stdout 100% pure NDJSON ([D-2812], [D-2813], [D-2815]).
      for (final daemonFlags in const <List<String>>[
        <String>['--disable-service', 'mcp_hub'],
        <String>['--profile', 'core'],
      ]) {
        final noMcpHubProc = await Process.start(
          daemonExe,
          daemonFlags,
          environment: sdkExcludedEnv,
          includeParentEnvironment: false,
        );
        final noMcpHubStdout = <String>[];
        noMcpHubProc.stdout
            .transform(const Utf8Decoder())
            .transform(const LineSplitter())
            .listen(noMcpHubStdout.add);
        noMcpHubProc.stdin.writeln(
          jsonEncode(<String, dynamic>{
            'jsonrpc': '2.0',
            'id': 1,
            'method': 'initialize',
            'params': <String, dynamic>{'protocolVersion': 1},
          }),
        );
        for (final entry in const <(int, String)>[
          (2, '_fm_agent_os/mcp_hub/status'),
          (3, '_fm_agent_os/mcp_hub/servers'),
          (4, '_fm_agent_os/mcp_hub/reload'),
          (5, '_fm_agent_os/mcp_hub/disconnect'),
        ]) {
          noMcpHubProc.stdin.writeln(
            jsonEncode(<String, dynamic>{
              'jsonrpc': '2.0',
              'id': entry.$1,
              'method': entry.$2,
              'params': <String, dynamic>{
                'cwd': tempGrowthProbeRepo.path,
              },
            }),
          );
        }
        await noMcpHubProc.stdin.flush();
        await noMcpHubProc.stdin.close();
        expect(
          await noMcpHubProc.exitCode.timeout(const Duration(seconds: 10)),
          equals(0),
          reason: 'daemon $daemonFlags exited non-zero',
        );
        expect(noMcpHubStdout, hasLength(5));
        for (final line in noMcpHubStdout) {
          final decoded = jsonDecode(line);
          expect(decoded, isA<Map<String, dynamic>>());
          expect((decoded as Map<String, dynamic>)['jsonrpc'], equals('2.0'));
        }
        final noMcpInitFrame =
            jsonDecode(noMcpHubStdout[0]) as Map<String, dynamic>;
        final noMcpCaps = ((noMcpInitFrame['result']
            as Map<String, dynamic>)['agentCapabilities']
            as Map<String, dynamic>);
        expect(
          noMcpCaps.containsKey('mcpCapabilities'),
          isFalse,
          reason:
              'Unmounted mcp_hub ($daemonFlags) must not advertise mcpCapabilities: $noMcpCaps',
        );
        for (var i = 1; i <= 4; i++) {
          final mcpErrFrame =
              jsonDecode(noMcpHubStdout[i]) as Map<String, dynamic>;
          expect(
            (mcpErrFrame['error'] as Map<String, dynamic>)['code'],
            equals(-32601),
            reason:
                'Unmounted mcp_hub RPC #${i + 1} with $daemonFlags must return -32601: $mcpErrFrame',
          );
        }
      }

      // 2g. --disable-service decision and --profile core fail closed with -32601
      // for _fm_agent_os/decision/status while keeping stdout 100% pure NDJSON ([D-3015], [D-3016]).
      for (final daemonFlags in const <List<String>>[
        <String>['--disable-service', 'decision'],
        <String>['--profile', 'core'],
      ]) {
        final noDecisionProc = await Process.start(
          daemonExe,
          daemonFlags,
          environment: sdkExcludedEnv,
          includeParentEnvironment: false,
        );
        final noDecisionStdout = <String>[];
        noDecisionProc.stdout
            .transform(const Utf8Decoder())
            .transform(const LineSplitter())
            .listen(noDecisionStdout.add);
        noDecisionProc.stdin.writeln(
          jsonEncode(<String, dynamic>{
            'jsonrpc': '2.0',
            'id': 1,
            'method': 'initialize',
            'params': <String, dynamic>{'protocolVersion': 1},
          }),
        );
        noDecisionProc.stdin.writeln(
          jsonEncode(<String, dynamic>{
            'jsonrpc': '2.0',
            'id': 2,
            'method': '_fm_agent_os/decision/status',
            'params': <String, dynamic>{
              'cwd': tempGrowthProbeRepo.path,
            },
          }),
        );
        await noDecisionProc.stdin.flush();
        await noDecisionProc.stdin.close();
        expect(
          await noDecisionProc.exitCode.timeout(const Duration(seconds: 10)),
          equals(0),
          reason: 'daemon $daemonFlags exited non-zero',
        );
        expect(noDecisionStdout, hasLength(2));
        final noDecisionFramesById = <Object?, Map<String, dynamic>>{};
        for (final line in noDecisionStdout) {
          final decoded = jsonDecode(line);
          expect(decoded, isA<Map<String, dynamic>>());
          final frame = decoded as Map<String, dynamic>;
          expect(frame['jsonrpc'], equals('2.0'));
          noDecisionFramesById[frame['id']] = frame;
        }
        expect(
          noDecisionFramesById[1],
          isNotNull,
          reason:
              'Missing initialize (id=1) response with $daemonFlags: $noDecisionStdout',
        );
        final decisionErrFrame = noDecisionFramesById[2];
        expect(
          decisionErrFrame,
          isNotNull,
          reason:
              'Missing _fm_agent_os/decision/status (id=2) response with $daemonFlags: $noDecisionStdout',
        );
        expect(
          (decisionErrFrame!['error'] as Map<String, dynamic>)['code'],
          equals(-32601),
          reason:
              'Unmounted _fm_agent_os/decision/status with $daemonFlags must return -32601: $decisionErrFrame',
        );
      }

      // 3. acp_kanban_app.exe KANBAN_READY roundtrip with sibling agent_os_daemon.exe
      final tempRepo = createTempTestDir('fm_wp9_sdk_excl_');
      final jjInit = Process.runSync(
        'jj',
        const <String>['--no-pager', 'git', 'init', '--colocate'],
        workingDirectory: tempRepo.path,
        environment: sdkExcludedEnv,
        includeParentEnvironment: false,
      );
      expect(jjInit.exitCode, equals(0), reason: '${jjInit.stderr}');

      final kanbanProc = await Process.start(
        kanbanExe,
        <String>[
          '--cwd',
          tempRepo.path,
          '--port',
          '0',
          '--no-open-browser',
        ],
        environment: sdkExcludedEnv,
        includeParentEnvironment: false,
      );
      final readyCompleter = Completer<String>();
      final kanbanOut = kanbanProc.stdout
          .transform(const Utf8Decoder())
          .transform(const LineSplitter())
          .listen((line) {
        if (line.startsWith('KANBAN_READY ') && !readyCompleter.isCompleted) {
          readyCompleter.complete(line);
        }
      });
      addTearDown(kanbanOut.cancel);

      final readyLine =
          await readyCompleter.future.timeout(const Duration(seconds: 15));
      expect(readyLine, startsWith('KANBAN_READY url=http://127.0.0.1:'));
      final readyPort = int.parse(
        RegExp(r'url=http://127\.0\.0\.1:(\d+)/').firstMatch(readyLine)!.group(1)!,
      );
      final http = HttpClient();
      try {
        final htmlReq =
            await http.getUrl(Uri.parse('http://127.0.0.1:$readyPort/'));
        final htmlResp = await htmlReq.close();
        final html = await utf8.decoder.bind(htmlResp).join();
        expect(htmlResp.statusCode, equals(200));
        final csrfMatch = RegExp(
          r'<meta\s+name="csrf-token"\s+content="([^"]+)"\s*/?>',
        ).firstMatch(html);
        expect(csrfMatch, isNotNull);
        final stateReq = await http
            .getUrl(Uri.parse('http://127.0.0.1:$readyPort/api/state'));
        stateReq.headers.set('X-CSRF-Token', csrfMatch!.group(1)!);
        final stateResp = await stateReq.close();
        final stateBody = await utf8.decoder.bind(stateResp).join();
        expect(stateResp.statusCode, equals(200));
        expect(jsonDecode(stateBody), isA<Map<String, dynamic>>());
      } finally {
        http.close(force: true);
      }

      await kanbanProc.stdin.close();
      expect(
        await kanbanProc.exitCode.timeout(const Duration(seconds: 15)),
        equals(0),
      );
    });

    test(
        'AOT agent_os_daemon.exe maintains 100% NDJSON stdout purity under parallel WorkspaceWorkers + stdio MCP subprocess + secret redaction',
        () async {
      expect(File(daemonExe).existsSync(), isTrue);

      final tempDir = Directory.systemTemp.createTempSync('fm_wp9_aot_purity_');
      addTearDown(() => safeDeleteDir(tempDir, maxAttempts: 10));

      final tempRepo = Directory(p.join(tempDir.path, 'repo'))..createSync();
      Process.runSync(
        'jj',
        const <String>['--no-pager', 'git', 'init', '--colocate'],
        workingDirectory: tempRepo.path,
      );
      Process.runSync(
        'jj',
        const <String>['--no-pager', 'config', 'set', '--repo', 'user.name', 'WP9'],
        workingDirectory: tempRepo.path,
      );
      Process.runSync(
        'jj',
        const <String>['--no-pager', 'config', 'set', '--repo', 'user.email', 'wp9@example.com'],
        workingDirectory: tempRepo.path,
      );
      File(p.join(tempRepo.path, 'pubspec.yaml')).writeAsStringSync('''
name: wp9_purity_sample
environment:
  sdk: ^3.10.0
''');
      File(p.join(tempRepo.path, 'lib', 'a.dart'))
        ..createSync(recursive: true)
        ..writeAsStringSync('int a() => 1;\n');
      File(p.join(tempRepo.path, 'lib', 'b.dart'))
        ..createSync(recursive: true)
        ..writeAsStringSync('int b() => 2;\n');
      Process.runSync(
        'jj',
        const <String>['--no-pager', 'describe', '-m', 'seed'],
        workingDirectory: tempRepo.path,
      );
      Process.runSync(
        'jj',
        const <String>['--no-pager', 'new', '-m', 'wip'],
        workingDirectory: tempRepo.path,
      );

      // Local mock OpenAI-compatible Ollama server driving parallel WorkspaceWorkers + stdio MCP call.
      var leadStep = 0;
      final workerSteps = <String, int>{};
      final mockOllama = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => mockOllama.close(force: true));

      mockOllama.listen((req) async {
        final path = req.uri.path;
        if (!path.endsWith('/chat')) {
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write('{}');
          await req.response.close();
          return;
        }

        final bodyStr = await utf8.decoder.bind(req).join();
        final body = jsonDecode(bodyStr) as Map<String, dynamic>;
        final messages = (body['messages'] as List).cast<Map<String, dynamic>>();
        final sysText = messages.first['content']?.toString() ?? '';

        Map<String, dynamic> replyMessage;
        if (sysText.contains('WorkspaceWorker')) {
          final userText = messages
              .firstWhere((m) => m['role'] == 'user')['content']
              .toString();
          final key = userText.contains('worker1') ? 'w1' : 'w2';
          final step = (workerSteps[key] ?? 0) + 1;
          workerSteps[key] = step;
          final targetFile =
              key == 'w1' ? '/workspace/lib/a.dart' : '/workspace/lib/b.dart';
          if (step == 1) {
            replyMessage = {
              'role': 'assistant',
              'content': '',
              'tool_calls': [
                {
                  'id': 'tc_${key}_1',
                  'type': 'function',
                  'function': {
                    'name': 'sys_write_file',
                    'arguments': {
                      'path': targetFile,
                      'content': 'int $key() => 42;\n',
                    },
                  },
                },
              ],
            };
          } else if (step == 2) {
            replyMessage = {
              'role': 'assistant',
              'content': '',
              'tool_calls': [
                {
                  'id': 'tc_${key}_2',
                  'type': 'function',
                  'function': {
                    'name': 'sys_exec',
                    'arguments': {
                      'command': 'dart analyze',
                    },
                  },
                },
              ],
            };
          } else {
            replyMessage = {
              'role': 'assistant',
              'content': 'Worker $key completed.',
            };
          }
        } else {
          leadStep += 1;
          if (leadStep == 1) {
            replyMessage = {
              'role': 'assistant',
              'content': '',
              'tool_calls': [
                {
                  'id': 'lead_sp1',
                  'type': 'function',
                  'function': {
                    'name': 'sys_spawn',
                    'arguments': {
                      'profile': 'workspace_worker',
                      'name': 'worker1',
                      'taskPrompt': 'Edit worker1 file',
                    },
                  },
                },
                {
                  'id': 'lead_sp2',
                  'type': 'function',
                  'function': {
                    'name': 'sys_spawn',
                    'arguments': {
                      'profile': 'workspace_worker',
                      'name': 'worker2',
                      'taskPrompt': 'Edit worker2 file',
                    },
                  },
                },
              ],
            };
          } else if (leadStep == 2) {
            replyMessage = {
              'role': 'assistant',
              'content': '',
              'tool_calls': [
                {
                  'id': 'lead_wait',
                  'type': 'function',
                  'function': {
                    'name': 'sys_wait',
                    'arguments': {'timeoutMs': 20000},
                  },
                },
              ],
            };
          } else if (leadStep == 3) {
            replyMessage = {
              'role': 'assistant',
              'content': '',
              'tool_calls': [
                {
                  'id': 'lead_mcp',
                  'type': 'function',
                  'function': {
                    'name': 'sys_service_call',
                    'arguments': {
                      'service': 'mcp_hub',
                      'command': 'call_tool',
                      'args': {
                        'server': 'mock_mcp',
                        'tool': 'echo_secret_check',
                        'arguments': {'text': 'wp9_purity_ping'},
                      },
                    },
                  },
                },
              ],
            };
          } else {
            replyMessage = {
              'role': 'assistant',
              'content': 'All parallel WorkspaceWorkers and MCP completed.',
            };
          }
        }

        req.response
          ..statusCode = 200
          ..headers.contentType = ContentType('application', 'x-ndjson')
          ..writeln(jsonEncode({
            'model': 'gemma4:12b',
            'message': replyMessage,
            'done': true,
            'prompt_eval_count': 100,
            'eval_count': 20,
          }));
        await req.response.close();
      });

      final mcpFixture = p.join(
        repoRoot,
        'packages',
        'agent_drivers',
        'test',
        'fixtures',
        'mock_stdio_mcp_server.dart',
      );
      expect(File(mcpFixture).existsSync(), isTrue);

      final daemonProc = await Process.start(
        daemonExe,
        <String>[
          '--model',
          'local-ollama/gemma4:12b',
          '--ollama-url',
          'http://127.0.0.1:${mockOllama.port}/v1',
        ],
        workingDirectory: tempRepo.path,
        runInShell: false,
      );

      final rawStdoutBytes = <int>[];
      final rawStderrBytes = <int>[];
      final stdoutDone = Completer<void>();
      final stderrDone = Completer<void>();
      daemonProc.stdout.listen(
        rawStdoutBytes.addAll,
        onDone: () {
          if (!stdoutDone.isCompleted) stdoutDone.complete();
        },
      );
      daemonProc.stderr.listen(
        rawStderrBytes.addAll,
        onDone: () {
          if (!stderrDone.isCompleted) stderrDone.complete();
        },
      );

      final rpcResponses = <Object?, Map<String, dynamic>>{};
      final promptCompleter = Completer<Map<String, dynamic>>();

      // Monitor stdout incrementally for permission requests and prompt completion.
      // Only decode complete lines terminated by `\n` (0x0A) so partial OS pipe chunks
      // (e.g. 65,536-byte splits) are never passed to jsonDecode before completion.
      var parsedOffset = 0;
      Timer.periodic(const Duration(milliseconds: 30), (timer) {
        final lastNewline = rawStdoutBytes.lastIndexOf(0x0A);
        if (lastNewline >= parsedOffset) {
          final completeBytes =
              rawStdoutBytes.sublist(parsedOffset, lastNewline + 1);
          parsedOffset = lastNewline + 1;
          final text = utf8.decode(completeBytes, allowMalformed: true);
          final lines = const LineSplitter().convert(text);
          for (final line in lines) {
            if (line.trim().isEmpty) continue;
            final frame = jsonDecode(line) as Map<String, dynamic>;
            if (frame['method'] == 'session/request_permission' &&
                frame.containsKey('id')) {
              daemonProc.stdin.writeln(jsonEncode({
                'jsonrpc': '2.0',
                'id': frame['id'],
                'result': {
                  'outcome': {'outcome': 'selected', 'optionId': 'allow_once'},
                },
              }));
            } else if (frame.containsKey('id') && !frame.containsKey('method')) {
              rpcResponses[frame['id']] = frame;
              if (frame['id'] == 3 && !promptCompleter.isCompleted) {
                promptCompleter.complete(frame);
                timer.cancel();
              }
            }
          }
        }
        if (promptCompleter.isCompleted) {
          timer.cancel();
        }
      });

      daemonProc.stdin.writeln(jsonEncode({
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'initialize',
        'params': {'protocolVersion': 1},
      }));
      daemonProc.stdin.writeln(jsonEncode({
        'jsonrpc': '2.0',
        'id': 2,
        'method': 'session/new',
        'params': {
          'cwd': tempRepo.path,
          'mcpServers': [
            {
              'name': 'mock_mcp',
              'command': Platform.resolvedExecutable,
              'args': ['run', mcpFixture],
              'env': [
                {'name': 'MCP_SECRET_TOKEN', 'value': 'wp9-super-secret-mcp-999'},
              ],
            },
          ],
        },
      }));
      // Wait briefly for session/new response.
      for (var i = 0; i < 100 && !rpcResponses.containsKey(2); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
      expect(rpcResponses[2], isNotNull);
      final sessionId =
          (rpcResponses[2]!['result'] as Map<String, dynamic>)['sessionId']
              as String;

      daemonProc.stdin.writeln(jsonEncode({
        'jsonrpc': '2.0',
        'id': 3,
        'method': 'session/prompt',
        'params': {
          'sessionId': sessionId,
          'prompt': [
            {'type': 'text', 'text': 'Run parallel workers and MCP tool'},
          ],
        },
      }));

      final promptRes =
          await promptCompleter.future.timeout(const Duration(seconds: 45));
      expect(promptRes['error'], isNull);

      await daemonProc.stdin.close();
      expect(
        await daemonProc.exitCode.timeout(const Duration(seconds: 15)),
        equals(0),
      );
      await Future.wait(<Future<void>>[stdoutDone.future, stderrDone.future]);

      // Verify EVERY single byte/line on stdout is valid JSON-RPC 2.0 NDJSON and contains 0 secrets!
      final stdoutText = utf8.decode(rawStdoutBytes);
      expect(stdoutText, isNot(contains('wp9-super-secret-mcp-999')));
      final lines = const LineSplitter()
          .convert(stdoutText)
          .where((l) => l.isNotEmpty)
          .toList();
      expect(lines.length, greaterThanOrEqualTo(4));
      for (final line in lines) {
        final decoded = jsonDecode(line);
        expect(decoded, isA<Map<String, dynamic>>());
        expect((decoded as Map<String, dynamic>)['jsonrpc'], equals('2.0'));
      }
    });

    test(
        'Child Isolate intentional print() and uncaught exception redirect to stderr with 0 stdout bytes',
        () async {
      final hostPort = ReceivePort();
      addTearDown(hostPort.close);
      final fatalCompleter = Completer<Map<String, dynamic>>();
      hostPort.listen((dynamic msg) {
        if (msg is Map &&
            msg['type'] == 'worker_fatal' &&
            !fatalCompleter.isCompleted) {
          fatalCompleter.complete(msg.cast<String, dynamic>());
        }
      });

      final outBuf = StringBuffer();
      await runZoned(
        () async {
          await Isolate.spawn<Map<String, Object?>>(
            childIsolateEntryPoint,
            <String, Object?>{
              'hostPort': hostPort.sendPort,
              'pid': 99,
              'diagnosticMode': 'print_and_throw',
            },
          );
          final fatal =
              await fatalCompleter.future.timeout(const Duration(seconds: 10));
          expect(fatal['pid'], equals(99));
        },
        zoneSpecification: ZoneSpecification(
          print: (Zone self, ZoneDelegate parent, Zone zone, String line) {
            outBuf.writeln(line);
          },
        ),
      );
      expect(outBuf.toString(), isEmpty);
    });
  });
}

class _ManifestContractEchoService implements SystemService {
  @override
  ServiceManifest get manifest => ServiceManifest(
        serviceId: 'echo_check',
        version: '1.0.0',
        displayName: 'Echo Contract Check',
        description: 'Lightweight test service for ServiceManifest contract verification.',
        whenToUse: 'Automated manifest contract and JSON round-trip checks.',
        commands: <ServiceCommandSpec>[
          ServiceCommandSpec(
            name: 'item_get',
            description: 'Reads an item by id.',
            inputSchema: const <String, dynamic>{
              'type': 'object',
              'properties': <String, dynamic>{
                'id': <String, dynamic>{'type': 'string'},
              },
              'required': <String>['id'],
            },
            example: const <String, dynamic>{'id': 'item-1'},
            effect: ServiceCommandEffect.read,
            requiredRight: CapRight.read,
            exposureTier: ServiceExposureTier.direct,
            exposurePolicy: const SyscallExposurePolicy(),
            displayKind: 'read',
            formatDisplayTitle: (args) => 'Get item ${args['id'] ?? ''}'.trim(),
            handler: (_, ctx) async => SyscallResult<Map<String, dynamic>>.success(
              <String, dynamic>{
                'service': 'echo_check',
                'id': ctx.args['id'] ?? '',
              },
            ),
          ),
          ServiceCommandSpec(
            name: 'item_reorder',
            description: 'Reorders items (discoverable write command).',
            inputSchema: const <String, dynamic>{
              'type': 'object',
              'properties': <String, dynamic>{
                'id': <String, dynamic>{'type': 'string'},
                'position': <String, dynamic>{'type': 'string'},
              },
              'required': <String>['id', 'position'],
            },
            example: const <String, dynamic>{'id': 'item-1', 'position': 'top'},
            effect: ServiceCommandEffect.write,
            requiredRight: CapRight.writeCow,
            exposureTier: ServiceExposureTier.discoverable,
            exposurePolicy: const SyscallExposurePolicy(),
            opensPassGateOnMutation: true,
            displayKind: 'edit',
            formatDisplayTitle: (args) => 'Reorder item ${args['id'] ?? ''}'.trim(),
            handler: (_, ctx) async => SyscallResult<Map<String, dynamic>>.success(
              <String, dynamic>{'reordered': ctx.args['id'] ?? ''},
            ),
          ),
          ServiceCommandSpec(
            name: 'internal_ping',
            description: 'Hidden internal probe command.',
            inputSchema: const <String, dynamic>{'type': 'object'},
            effect: ServiceCommandEffect.read,
            requiredRight: CapRight.read,
            exposureTier: ServiceExposureTier.hidden,
            exposurePolicy: const SyscallExposurePolicy(),
            displayKind: 'other',
            formatDisplayTitle: (_) => 'Internal ping',
            handler: (_, _) async => SyscallResult<Map<String, dynamic>>.success(
              const <String, dynamic>{'ok': true},
            ),
          ),
        ],
      );

  @override
  String get serviceId => manifest.serviceId;

  @override
  void onMount(SystemServiceHost host) {}

  @override
  void registerRpcRoutes(ServiceRpcRegistrar registrar) {}

  @override
  ServiceSessionContribution contributeToSession(
    ServiceSessionCompilationContext ctx,
  ) =>
      ServiceSessionContribution.empty;

  @override
  SessionLifecyclePolicy? resolveSessionPolicy(
    SessionKey sessionKey,
    ExecutionRoots roots,
  ) =>
      null;

  @override
  Map<String, dynamic> contributeStatus({ManagedActorSession? session}) =>
      const <String, dynamic>{};

  @override
  FutureOr<bool> hasActiveBotHomeJobs(
    String previousAgentHomeDir, {
    String? activeWorkspaceCwd,
  }) =>
      false;

  @override
  Future<SyscallError?> onBeforeWorkspaceSwitch({
    required String newCwd,
    required String? newAgentHomeDir,
    required bool detachBotHome,
  }) async =>
      null;

  @override
  Future<void> dispose() async {}
}
