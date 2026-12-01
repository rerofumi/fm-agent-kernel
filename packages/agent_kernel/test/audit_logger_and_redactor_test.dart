import 'dart:convert';
import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('SecretRedactor [D-004]', () {
    test('redacts Bearer tokens, registered API keys, and secret JSON fields to <REDACTED>', () {
      final redactor = SecretRedactor()
        ..registerFromEnvironment(<String, String>{
          'OPENROUTER_API_KEY': 'sk-or-v1-secret-openrouter-value',
          'OLLAMA_API_KEY': 'ollama_live_token_987654',
          'PATH': r'C:\Windows\System32',
        });

      final rawMsg =
          'HTTP 401 Authorization: Bearer sk-or-v1-secret-openrouter-value '
          'and key ollama_live_token_987654 failed';
      final masked = redactor.redactString(rawMsg);
      expect(masked, isNot(contains('sk-or-v1-secret-openrouter-value')));
      expect(masked, isNot(contains('ollama_live_token_987654')));
      expect(masked, contains('<REDACTED>'));

      final bearerFallback = redactor.redactString(
        'Header Authorization: Bearer some_unregistered_bearer_xyz123',
      );
      expect(bearerFallback, isNot(contains('some_unregistered_bearer_xyz123')));
      expect(bearerFallback, contains('Bearer <REDACTED>'));

      final maskedJson = redactor.redactJson(<String, dynamic>{
        'headers': <String, dynamic>{
          'Authorization': 'Bearer another-secret-jwt',
          'x-api-key': 'raw-secret-key',
        },
        'promptTokens': 1200,
        'cachedTokens': 900,
      }) as Map<String, dynamic>;

      final headers = maskedJson['headers'] as Map<String, dynamic>;
      expect(headers['Authorization'], equals('Bearer <REDACTED>'));
      expect(headers['x-api-key'], equals('<REDACTED>'));
      expect(maskedJson['promptTokens'], equals(1200));
      expect(maskedJson['cachedTokens'], equals(900));
    });

    test(
      'preserves opaque cryptographic reasoning blobs byte-for-byte while redacting adjacent plaintext and secrets',
      () {
        final redactor = SecretRedactor()
          ..registerSecret('my-registered-secret-token');

        const encContentWithSk =
            'gAAAAABnXYZ_sk-1234567890abcdefghij_my-registered-secret-token_END==';
        const signatureWithSk =
            'sig_sk-or-v1-abcdefgh12345678_my-registered-secret-token';
        const thoughtSigCamel = 'tsig_sk-9876543210zyxwvutsrq_camel';
        const thoughtSigSnake = 'tsig_sk-1122334455aabbccdd_snake';
        const reasoningEncryptedData =
            'encdata_sk-abcdef1234567890_my-registered-secret-token';

        final payload = <String, dynamic>{
          'rawReasoningDetails': <String, dynamic>{
            'format': 'openai-responses-v1',
            'output': <Map<String, dynamic>>[
              <String, dynamic>{
                'type': 'reasoning',
                'id': 'rs_1',
                'encrypted_content': encContentWithSk,
                'summary': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'type': 'summary_text',
                    'text':
                        'Checking key sk-1234567890abcdefghij and my-registered-secret-token',
                  },
                ],
                'api_key': 'raw-adjacent-api-key',
              },
              <String, dynamic>{
                'type': 'reasoning.encrypted',
                'data': reasoningEncryptedData,
                'thought': 'Internal thought with sk-1234567890abcdefghij',
                'api_key': 'secret-in-encrypted-obj',
              },
              <String, dynamic>{
                'type': 'thinking',
                'signature': signatureWithSk,
                'thoughtSignature': thoughtSigCamel,
                'thought_signature': thoughtSigSnake,
                'text': 'Plaintext with my-registered-secret-token',
              },
            ],
          },
          // Non-reasoning.encrypted object `data` MUST still be redacted.
          'otherObject': <String, dynamic>{
            'type': 'plain',
            'data': 'Should redact sk-1234567890abcdefghij here',
          },
        };

        final redacted = redactor.redactJson(payload) as Map<String, dynamic>;
        final rawDetails =
            redacted['rawReasoningDetails'] as Map<String, dynamic>;
        final output = rawDetails['output'] as List<dynamic>;

        final reasoningItem = output[0] as Map<String, dynamic>;
        expect(reasoningItem['encrypted_content'], equals(encContentWithSk));
        final summary0 =
            (reasoningItem['summary'] as List<dynamic>).first as Map<String, dynamic>;
        expect(summary0['text'], isNot(contains('sk-1234567890abcdefghij')));
        expect(summary0['text'], isNot(contains('my-registered-secret-token')));
        expect(summary0['text'], contains('<REDACTED>'));
        expect(reasoningItem['api_key'], equals('<REDACTED>'));

        final encryptedObj = output[1] as Map<String, dynamic>;
        expect(encryptedObj['data'], equals(reasoningEncryptedData));
        expect(encryptedObj['thought'], isNot(contains('sk-1234567890abcdefghij')));
        expect(encryptedObj['thought'], contains('<REDACTED>'));
        expect(encryptedObj['api_key'], equals('<REDACTED>'));

        final thinkingObj = output[2] as Map<String, dynamic>;
        expect(thinkingObj['signature'], equals(signatureWithSk));
        expect(thinkingObj['thoughtSignature'], equals(thoughtSigCamel));
        expect(thinkingObj['thought_signature'], equals(thoughtSigSnake));
        expect(thinkingObj['text'], isNot(contains('my-registered-secret-token')));
        expect(thinkingObj['text'], contains('<REDACTED>'));

        final otherObj = redacted['otherObject'] as Map<String, dynamic>;
        expect(otherObj['data'], isNot(contains('sk-1234567890abcdefghij')));
        expect(otherObj['data'], contains('<REDACTED>'));
      },
    );
  });

  group('AuditLogger & .agent_os/.gitignore [D-003], [D-010]', () {
    late Directory workspaceDir;

    setUp(() {
      workspaceDir = Directory.systemTemp.createTempSync('audit_ws_');
    });

    tearDown(() {
      if (workspaceDir.existsSync()) {
        workspaceDir.deleteSync(recursive: true);
      }
    });

    test('creates .agent_os/.gitignore (*\\n) and writes redacted syscalls.jsonl & llm_io.jsonl', () async {
      final redactor = SecretRedactor()..registerSecret('my-secret-ollama-key');
      final logger = AuditLogger(
        workspaceHostRoot: workspaceDir.path,
        sessionId: 'sess_audit_01',
        redactor: redactor,
      );

      final gitignore = File(p.join(workspaceDir.path, '.agent_os', '.gitignore'));
      expect(gitignore.existsSync(), isTrue);
      expect(gitignore.readAsStringSync(), equals('*\n'));

      await logger.logSyscall(
        SyscallAuditRecord(
          seq: 1,
          timestamp: DateTime.utc(2026, 11, 19, 12, 0, 0),
          sessionId: 'sess_audit_01',
          pid: 1,
          ring: ProtectionRing.ring2,
          syscallName: 'sys_exec',
          argsSummary: const <String, dynamic>{
            'command': 'curl -H "Authorization: Bearer my-secret-ollama-key"',
          },
          approvalRequired: false,
          decision: AuditDecision.allowed,
          ok: true,
          truncated: false,
          durationMs: 12,
          jjChangeId: 'vnzyzqllrmrm',
          jjOpId: 'de3a916ace23',
        ),
      );

      await logger.logLlmIo(
        LlmIoAuditRecord(
          seq: 1,
          turnIndex: 0,
          timestamp: DateTime.utc(2026, 11, 19, 12, 0, 1),
          sessionId: 'sess_audit_01',
          provider: 'ollama-cloud',
          model: 'gpt-oss:120b',
          endpoint: 'https://ollama.com/api/chat',
          ok: false,
          errorCode: 'EPROVIDER',
          promptTokens: 0,
          completionTokens: 0,
          totalTokens: 0,
          cachedTokens: null,
          durationMs: 35,
          toolCallsCount: 0,
          requestDebug: const <String, dynamic>{
            'authHeader': 'Bearer my-secret-ollama-key',
          },
        ),
      );
      await logger.flush();

      final syscallsLines = File(logger.syscallsLogPath).readAsLinesSync();
      expect(syscallsLines, hasLength(1));
      expect(syscallsLines.first, isNot(contains('my-secret-ollama-key')));
      expect(syscallsLines.first, contains('<REDACTED>'));
      final parsedSyscall =
          jsonDecode(syscallsLines.first) as Map<String, dynamic>;
      expect(parsedSyscall['decision'], equals('ALLOWED'));
      expect(parsedSyscall['jjChangeId'], equals('vnzyzqllrmrm'));
      expect(parsedSyscall['jjOpId'], equals('de3a916ace23'));

      final llmLines = File(logger.llmIoLogPath).readAsLinesSync();
      expect(llmLines, hasLength(1));
      expect(llmLines.first, isNot(contains('my-secret-ollama-key')));
      expect(llmLines.first, contains('<REDACTED>'));
      final parsedLlm = jsonDecode(llmLines.first) as Map<String, dynamic>;
      expect(parsedLlm['cachedTokens'], isNull);
      expect(parsedLlm['errorCode'], equals('EPROVIDER'));
      expect(parsedLlm['pid'], equals(1));
      expect(parsedLlm['ring'], equals('ring2'));
      expect(parsedLlm['evictedPagesInStep'], equals(0));
    });

    test('writes Stage 2 process attribution and paging telemetry fields ([D-207], [D-215])', () async {
      final logger = AuditLogger(
        workspaceHostRoot: workspaceDir.path,
        sessionId: 'sess_audit_stage2',
      );

      await logger.logSyscall(
        SyscallAuditRecord(
          seq: 2,
          timestamp: DateTime.utc(2026, 11, 20, 0, 0, 0),
          sessionId: 'sess_audit_stage2',
          pid: 2,
          parentPid: 1,
          processName: 'explorer-2',
          ring: ProtectionRing.ring3,
          syscallName: 'sys_read_lines',
          argsSummary: const <String, dynamic>{'path': '/workspace/lib/a.dart'},
          approvalRequired: false,
          decision: AuditDecision.allowed,
          ok: true,
          truncated: false,
          durationMs: 5,
        ),
      );

      await logger.logLlmIo(
        LlmIoAuditRecord(
          seq: 2,
          turnIndex: 3,
          timestamp: DateTime.utc(2026, 11, 20, 0, 0, 1),
          sessionId: 'sess_audit_stage2',
          pid: 2,
          parentPid: 1,
          processName: 'explorer-2',
          ring: ProtectionRing.ring3,
          provider: 'local-ollama',
          model: 'gemma4:12b',
          ok: true,
          promptTokens: 4200,
          completionTokens: 180,
          totalTokens: 4380,
          cachedTokens: 3100,
          cacheHitRate: 0.7381,
          durationMs: 420,
          toolCallsCount: 1,
          effectiveWindowTokens: 32768,
          evictedPagesInStep: 2,
          residentCleanPages: 3,
          evictedCleanPages: 2,
          stalePagesCount: 1,
        ),
      );
      await logger.flush();

      final parsedSyscall = jsonDecode(
        File(logger.syscallsLogPath).readAsLinesSync().single,
      ) as Map<String, dynamic>;
      expect(parsedSyscall['pid'], equals(2));
      expect(parsedSyscall['parentPid'], equals(1));
      expect(parsedSyscall['processName'], equals('explorer-2'));
      expect(parsedSyscall['ring'], equals('ring3'));

      final parsedLlm = jsonDecode(
        File(logger.llmIoLogPath).readAsLinesSync().single,
      ) as Map<String, dynamic>;
      expect(parsedLlm['pid'], equals(2));
      expect(parsedLlm['parentPid'], equals(1));
      expect(parsedLlm['processName'], equals('explorer-2'));
      expect(parsedLlm['ring'], equals('ring3'));
      expect(parsedLlm['effectiveWindowTokens'], equals(32768));
      expect(parsedLlm['evictedPagesInStep'], equals(2));
      expect(parsedLlm['residentCleanPages'], equals(3));
      expect(parsedLlm['evictedCleanPages'], equals(2));
      expect(parsedLlm['stalePagesCount'], equals(1));
    });
  });
}
