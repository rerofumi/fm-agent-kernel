import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory tempDir;
  late String fixtureScriptPath;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('fm_stdio_mcp_poison_');
    fixtureScriptPath = p.join(
      Directory.current.path,
      'test',
      'fixtures',
      'mock_stdio_mcp_server.dart',
    );
    if (!File(fixtureScriptPath).existsSync()) {
      fixtureScriptPath = p.join(
        Directory.current.path,
        'packages',
        'agent_drivers',
        'test',
        'fixtures',
        'mock_stdio_mcp_server.dart',
      );
    }
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('StdioMcpTransport does not poison write queue after a transient write failure ([D-1205])', () async {
    var writeAttempt = 0;
    final spec = McpServerSpec(
      name: 'poison_test_server',
      command: Platform.resolvedExecutable,
      args: <String>[fixtureScriptPath],
    );

    final transport = StdioMcpTransport(
      spec: spec,
      workspaceHostRoot: tempDir.path,
      writeLineOverride: (encodedLine, defaultWrite) async {
        writeAttempt++;
        if (writeAttempt == 1) {
          throw const FileSystemException('Simulated transient stdin failure');
        }
        await defaultWrite(encodedLine);
      },
    );
    addTearDown(transport.close);

    await transport.start();

    // First write fails transiently and surfaces McpTransportException to the caller.
    await expectLater(
      transport.sendRequest(
        'initialize',
        params: const <String, dynamic>{
          'protocolVersion': '2025-11-25',
          'capabilities': <String, dynamic>{},
          'clientInfo': <String, dynamic>{'name': 'test', 'version': '0.1.0'},
        },
        timeout: const Duration(seconds: 5),
      ),
      throwsA(
        isA<McpTransportException>().having(
          (e) => e.reason,
          'reason',
          'MCP_WRITE_FAILED',
        ),
      ),
    );

    // Subsequent write must NOT be poisoned and should receive a valid JSON-RPC response.
    final initResult = await transport.sendRequest(
      'initialize',
      params: const <String, dynamic>{
        'protocolVersion': '2025-11-25',
        'capabilities': <String, dynamic>{},
        'clientInfo': <String, dynamic>{'name': 'test', 'version': '0.1.0'},
      },
      timeout: const Duration(seconds: 5),
    );

    expect(writeAttempt, 2);
    expect(initResult['protocolVersion'], isNotNull);
  });
}
