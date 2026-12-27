import 'dart:io';

import 'package:agent_wire/agent_wire.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('ProviderUrlArgParser [D-3203]', () {
    test('parseSingle splits on first = and preserves query strings with =', () {
      final parsed = ProviderUrlArgParser.parseSingle(
        'my-vllm=http://127.0.0.1:8000/v1?api-version=2025-01&foo=bar',
      );
      expect(parsed.providerId, equals('my-vllm'));
      expect(
        parsed.baseUrl,
        equals('http://127.0.0.1:8000/v1?api-version=2025-01&foo=bar'),
      );
    });

    test('parseSingle trims surrounding whitespace and accepts valid ID boundaries', () {
      final minId = ProviderUrlArgParser.parseSingle(' a = http://127.0.0.1:8000 ');
      expect(minId.providerId, equals('a'));
      expect(minId.baseUrl, equals('http://127.0.0.1:8000'));

      final maxId = 'a${'b_1-' * 15}xyz'; // 1 + 60 + 3 = 64 chars
      expect(maxId.length, equals(64));
      final parsedMax = ProviderUrlArgParser.parseSingle('$maxId=https://gw.example/v1');
      expect(parsedMax.providerId, equals(maxId));
      expect(parsedMax.baseUrl, equals('https://gw.example/v1'));
    });

    test('parseSingle rejects malformed specs with FormatException', () {
      final invalidSpecs = <String>[
        '',
        'my-vllm',
        '=http://127.0.0.1:8000/v1',
        '   =http://127.0.0.1:8000/v1',
        'my-vllm=',
        'my-vllm=   ',
        'MyVllm=http://127.0.0.1:8000/v1',
        '-bad=http://127.0.0.1:8000/v1',
        '_bad=http://127.0.0.1:8000/v1',
        'bad.id=http://127.0.0.1:8000/v1',
        'bad id=http://127.0.0.1:8000/v1',
        '${'a' * 65}=http://127.0.0.1:8000/v1',
      ];

      for (final spec in invalidSpecs) {
        expect(
          () => ProviderUrlArgParser.parseSingle(spec),
          throwsFormatException,
          reason: 'Expected FormatException for "$spec"',
        );
      }
    });

    test('parseAll applies entries left-to-right with last-write-wins', () {
      final parsed = ProviderUrlArgParser.parseAll(const <String>[
        'local-ollama=http://127.0.0.1:11434',
        'my-vllm=http://127.0.0.1:8000/v1',
        'local-ollama=http://127.0.0.1:11435',
      ]);

      expect(
        parsed,
        equals(const <String, String>{
          'local-ollama': 'http://127.0.0.1:11435',
          'my-vllm': 'http://127.0.0.1:8000/v1',
        }),
      );
    });

    test('parseAll returns empty map for empty input and throws on invalid item', () {
      expect(ProviderUrlArgParser.parseAll(const <String>[]), isEmpty);
      expect(
        () => ProviderUrlArgParser.parseAll(const <String>[
          'my-vllm=http://127.0.0.1:8000/v1',
          'BAD_ID=http://127.0.0.1:8001/v1',
        ]),
        throwsFormatException,
      );
    });
  });

  group('SharedDaemonLauncher.resolve providerUrls forwarding [D-3203]', () {
    late Directory tempDir;
    late File fakeDaemon;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('agent_wire_launcher_');
      fakeDaemon = File(p.join(tempDir.path, 'agent_os_daemon.exe'))
        ..writeAsStringSync('stub');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('forwards repeatable --provider-url alongside legacy --ollama-url', () {
      final spec = SharedDaemonLauncher.resolve(
        explicitDaemonPath: fakeDaemon.path,
        ollamaUrl: 'http://127.0.0.1:11434',
        providerUrls: const <String>[
          'my-vllm=http://127.0.0.1:8001/v1',
          '   ',
          ' local-ollama=http://127.0.0.1:11435 ',
        ],
      );

      expect(spec, isNotNull);
      expect(spec!.executable, equals(p.normalize(p.absolute(fakeDaemon.path))));
      expect(
        spec.arguments,
        equals(const <String>[
          '--ollama-url',
          'http://127.0.0.1:11434',
          '--provider-url',
          'my-vllm=http://127.0.0.1:8001/v1',
          '--provider-url',
          'local-ollama=http://127.0.0.1:11435',
        ]),
      );
    });
  });
}
