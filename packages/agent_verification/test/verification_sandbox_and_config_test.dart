import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_verification/agent_verification.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'verification_test_support.dart';

void main() {
  group('REQ-11 / D-4301: suites.json parsing, validation, VFS RO, and injection rejection', () {
    test('missing suites.json returns notConfigured (auto-skip 0 executions)', () async {
      final tempDir = await Directory.systemTemp.createTemp('verify_cfg_missing_');
      try {
        final result = VerificationSuitesConfigLoader.loadForWorkspace(tempDir.path);
        expect(result.configured, isFalse);
        expect(result.ok, isFalse);
        expect(result.config, isNull);
        expect(result.error, isNull);
      } finally {
        await safeDeleteTempDir(tempDir);
      }
    });

    test('parses valid suites.json and infers mainRepoRoot from isolated workspace cwd', () async {
      final tempDir = await Directory.systemTemp.createTemp('verify_cfg_valid_');
      try {
        writeSuitesJson(tempDir, <String, dynamic>{
          'version': 1,
          'suites': <String, dynamic>{
            'fast': <String, dynamic>{
              'timeoutMs': 45000,
              'steps': <Map<String, dynamic>>[
                <String, dynamic>{
                  'name': 'analyze',
                  'executable': 'mise',
                  'args': <String>['run', 'analyze'],
                  'workingDir': 'packages/app',
                  'timeoutMs': 20000,
                },
              ],
            },
            'standard': <String, dynamic>{
              'steps': <Map<String, dynamic>>[
                <String, dynamic>{
                  'name': 'check',
                  'executable': 'mise',
                  'args': <String>['run', 'check'],
                },
              ],
            },
          },
        });

        final isolatedWsCwd = p.join(tempDir.path, '.agent_os', 'ws', 'ws-card-1');
        final result = VerificationSuitesConfigLoader.loadForWorkspace(isolatedWsCwd);
        expect(result.configured, isTrue);
        expect(result.ok, isTrue);
        expect(result.config!.availableSuites, equals(<String>['fast', 'standard']));
        expect(
          HostPathUtils.pathsEqual(result.config!.mainRepoRoot, tempDir.path),
          isTrue,
        );

        final fast = result.config!.suiteByName('fast')!;
        expect(fast.timeoutMs, equals(45000));
        expect(fast.steps.single.toVirtualWorkingDir(), equals('/workspace/packages/app'));

        final standard = result.config!.suiteByName('standard')!;
        expect(standard.steps.single.toVirtualWorkingDir(), equals('/workspace'));
      } finally {
        await safeDeleteTempDir(tempDir);
      }
    });

    test('rejects malformed JSON and invalid schemas Fail-Closed (EINVAL)', () {
      const invalidCases = <String, String>{
        'malformed JSON': '{bad json',
        'wrong version': '{"version": 2, "suites": {}}',
        'unknown top-level key': '{"version": 1, "suites": {}, "extra": true}',
        'invalid suite name': '{"version": 1, "suites": {"BadName": {"steps": [{"name": "a", "executable": "dart"}]}}}',
        'empty steps': '{"version": 1, "suites": {"fast": {"steps": []}}}',
        'shell wrapper cmd.exe': '{"version": 1, "suites": {"fast": {"steps": [{"name": "s", "executable": "cmd.exe"}]}}}',
        'shell wrapper pwsh': '{"version": 1, "suites": {"fast": {"steps": [{"name": "s", "executable": "pwsh"}]}}}',
        'shell wrapper powershell': '{"version": 1, "suites": {"fast": {"steps": [{"name": "s", "executable": "powershell.exe"}]}}}',
        'executable traversal': '{"version": 1, "suites": {"fast": {"steps": [{"name": "s", "executable": "../evil.exe"}]}}}',
        'workingDir traversal': '{"version": 1, "suites": {"fast": {"steps": [{"name": "s", "executable": "dart", "workingDir": "../outside"}]}}}',
        'workingDir absolute': '{"version": 1, "suites": {"fast": {"steps": [{"name": "s", "executable": "dart", "workingDir": "/etc"}]}}}',
        'workingDir protected .agent_os': '{"version": 1, "suites": {"fast": {"steps": [{"name": "s", "executable": "dart", "workingDir": ".agent_os/services"}]}}}',
        'timeout below min': '{"version": 1, "suites": {"fast": {"steps": [{"name": "s", "executable": "dart", "timeoutMs": 50}]}}}',
        'timeout above max': '{"version": 1, "suites": {"fast": {"steps": [{"name": "s", "executable": "dart", "timeoutMs": 999999}]}}}',
        'unknown step key': '{"version": 1, "suites": {"fast": {"steps": [{"name": "s", "executable": "dart", "env": {}}]}}}',
      };

      for (final entry in invalidCases.entries) {
        final res = VerificationSuitesConfigLoader.parseJsonString(
          entry.value,
          configPath: 'suites.json',
          mainRepoRoot: 'repo',
        );
        expect(res.configured, isTrue, reason: entry.key);
        expect(res.ok, isFalse, reason: entry.key);
        expect(res.error!.code, equals(SyscallErrorCode.einval), reason: entry.key);
        expect(
          res.error!.reason,
          equals('INVALID_VERIFICATION_SUITES_CONFIG'),
          reason: entry.key,
        );
      }
    });

    test('VFS protects .agent_os/services/verification/suites.json and Bot Home services/verification', () async {
      final tempDir = await Directory.systemTemp.createTemp('verify_vfs_ro_');
      try {
        final ns = VfsNamespace(
          workspaceHostRoot: tempDir.path,
          readOnlySubpaths: VerificationSystemService.kBotHomeReadOnlySubpaths,
        );

        // Ring 0 protected segment blocks .agent_os/services/verification/suites.json.
        final suitesRes = ns.resolveVirtualPath(
          '/workspace/.agent_os/services/verification/suites.json',
          checkProtected: true,
        );
        expect(suitesRes.ok, isFalse);
        expect(suitesRes.error!.code, equals(SyscallErrorCode.eacces));

        // Bot Home readOnlySubpaths marks /workspace/services/verification/* read-only.
        expect(
          ns.isReadOnlyVirtualPath('/workspace/services/verification/reports/latest.json'),
          isTrue,
        );
      } finally {
        await safeDeleteTempDir(tempDir);
      }
    });

    test('validateVerificationRunArgs rejects arbitrary argument/command injection', () {
      expect(
        validateVerificationRunArgs(<String, dynamic>{'suite': 'fast'}),
        isNull,
      );

      for (final injectedKey in const <String>[
        'executable',
        'args',
        'env',
        'workingDir',
        'rev',
      ]) {
        final err = validateVerificationRunArgs(<String, dynamic>{
          'suite': 'fast',
          injectedKey: 'malicious',
        });
        expect(err, isNotNull, reason: 'should reject $injectedKey');
        expect(err!.code, equals(SyscallErrorCode.einval));
        expect(err.reason, equals('FORBIDDEN_VERIFICATION_ARGUMENT'));
      }
    });
  });

  group('REQ-11 / D-4302: real jj ws-verify-* sandbox execution and guaranteed cleanup', () {
    test('executes passing suite in ws-verify-* via Win32JobExecDriver, redacts secrets, and cleans up', () async {
      final repoDir = await createTempVerificationJjRepo();
      try {
        final runner = VerificationSandboxRunner();
        final revRes = await runner.resolveTargetRevision(
          mainRepoRoot: repoDir.path,
          sourceWorkspaceRoot: repoDir.path,
        );
        expect(revRes.ok, isTrue);

        final suite = VerificationSuiteSpec(
          name: 'fast',
          steps: <VerificationStepSpec>[
            VerificationStepSpec(
              name: 'pass_step',
              executable: testDartExecutable,
              args: const <String>['scripts/pass.dart'],
            ),
            VerificationStepSpec(
              name: 'secret_step',
              executable: testDartExecutable,
              args: const <String>['scripts/secret_pass.dart'],
            ),
          ],
        );

        final report = await runner.runSuite(
          mainRepoRoot: repoDir.path,
          suite: suite,
          targetRev: revRes.value!,
          mode: 'on_demand',
        );

        expect(report.status, equals(VerificationRunStatus.passed));
        expect(report.steps, hasLength(2));
        expect(report.steps[0].exitCode, equals(0));
        expect(report.steps[0].stdout, contains('PASS_OK'));
        expect(report.steps[0].stdout, contains('ws-verify-'));
        // SecretRedactor must redact raw API key from stdout.
        expect(
          report.steps[1].stdout,
          isNot(contains('sk-or-v1-1234567890abcdefghijklmnopqrstuvwxyz')),
        );
        expect(report.steps[1].stdout, contains('<REDACTED>'));

        // Zero ws-verify-* workspaces must remain after run.
        expect(await listVerifyWorkspaces(repoDir), isEmpty);
        final wsDir = Directory(p.join(repoDir.path, '.agent_os', 'ws'));
        if (wsDir.existsSync()) {
          final leftover = wsDir
              .listSync()
              .where((e) => p.basename(e.path).startsWith('ws-verify-'))
              .toList();
          expect(leftover, isEmpty);
        }
      } finally {
        await safeDeleteTempDir(repoDir);
      }
    });

    test('fail-fast stops remaining steps on non-zero exit and still cleans up ws-verify-*', () async {
      final repoDir = await createTempVerificationJjRepo();
      try {
        final runner = VerificationSandboxRunner();
        final revRes = await runner.resolveTargetRevision(
          mainRepoRoot: repoDir.path,
          sourceWorkspaceRoot: repoDir.path,
        );
        expect(revRes.ok, isTrue);

        final suite = VerificationSuiteSpec(
          name: 'fast',
          steps: <VerificationStepSpec>[
            VerificationStepSpec(
              name: 'failing_step',
              executable: testDartExecutable,
              args: const <String>['scripts/fail.dart'],
            ),
            VerificationStepSpec(
              name: 'unreachable_step',
              executable: testDartExecutable,
              args: const <String>['scripts/marker.dart'],
            ),
          ],
        );

        final report = await runner.runSuite(
          mainRepoRoot: repoDir.path,
          suite: suite,
          targetRev: revRes.value!,
          mode: 'on_demand',
        );

        expect(report.status, equals(VerificationRunStatus.failed));
        expect(report.steps, hasLength(1), reason: 'fail-fast must skip step 2');
        expect(report.steps.single.exitCode, equals(2));
        expect(
          report.steps.single.stderr,
          isNot(contains('sk-or-v1-abcdefghijklmnopqrstuvwxyz0123456789')),
        );
        expect(File(p.join(repoDir.path, 'should_not_run.txt')).existsSync(), isFalse);
        expect(await listVerifyWorkspaces(repoDir), isEmpty);
      } finally {
        await safeDeleteTempDir(repoDir);
      }
    });

    test('cleanupOrphanWorkspaces removes stale ws-verify-* workspaces', () async {
      final repoDir = await createTempVerificationJjRepo();
      try {
        final driver = JjDriver.forWorkspace(repoDir.path);
        final staleName = 'ws-verify-orphan1';
        final staleRoot = p.join(repoDir.path, '.agent_os', 'ws', staleName);
        final alloc = await driver.allocateNamedWorkspace(
          workspaceName: staleName,
          workspaceRoot: staleRoot,
        );
        expect(alloc.ok, isTrue);
        expect(await listVerifyWorkspaces(repoDir), contains(staleName));

        final runner = VerificationSandboxRunner();
        final cleaned = await runner.cleanupOrphanWorkspaces(
          mainRepoRoot: repoDir.path,
        );
        expect(cleaned, greaterThanOrEqualTo(1));
        expect(await listVerifyWorkspaces(repoDir), isEmpty);
        expect(Directory(staleRoot).existsSync(), isFalse);
      } finally {
        await safeDeleteTempDir(repoDir);
      }
    });
  });
}
