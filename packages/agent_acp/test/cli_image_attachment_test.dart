import 'dart:convert';
import 'dart:io';

import 'package:agent_acp/agent_acp.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/acp_test_support.dart';

/// Mock daemon recording every received request (method + params) to a JSONL
/// log file so tests can assert the exact wire payloads sent by the CLI.
const String _mockImageDaemonTemplate = r'''
import 'dart:async';
import 'dart:convert';
import 'dart:io';

const String _logPath = r"__LOG_PATH__";
const String _errorConfigPath = r"__ERROR_PATH__";

Map<String, dynamic>? _readErrorConfig(String method) {
  final f = File(_errorConfigPath);
  if (!f.existsSync()) return null;
  try {
    final decoded = jsonDecode(f.readAsStringSync());
    if (decoded is Map && decoded['method'] == method) {
      return Map<String, dynamic>.from(decoded);
    }
  } on Object {
    // ignore malformed config
  }
  return null;
}

Future<void> main(List<String> args) async {
  void sendFrame(Map<String, dynamic> frame) {
    stdout.writeln(jsonEncode(frame));
  }

  void record(String method, Map<String, dynamic> params) {
    try {
      File(_logPath).writeAsStringSync(
        jsonEncode({'method': method, 'params': params}) + '\n',
        mode: FileMode.append,
        flush: true,
      );
    } on Object {
      // Recording is best-effort.
    }
  }

  await for (final line
      in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
    if (line.trim().isEmpty) continue;
    final msg = jsonDecode(line) as Map<String, dynamic>;
    final method = msg['method'] as String?;
    final id = msg['id'];
    final params = msg['params'] is Map
        ? Map<String, dynamic>.from(msg['params'] as Map)
        : <String, dynamic>{};
    if (method == null) continue;
    record(method, params);
    if (id == null) continue;

    switch (method) {
      case 'initialize':
        sendFrame({
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'protocolVersion': 1,
            'agentInfo': {'name': 'mock_image_daemon', 'version': '0.1.0'},
          },
        });
      case 'session/new':
        final meta = params['_meta'] is Map
            ? Map<String, dynamic>.from(params['_meta'] as Map)
            : <String, dynamic>{};
        final personaId =
            (meta['fm_agent_os/personaId'] as String?) ?? 'default';
        sendFrame({
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'sessionId': 'sess_img_$personaId',
            'configOptions': [],
            '_meta': {
              'fm_agent_os/executionRoots': {
                'personaId': personaId,
                if (meta['fm_agent_os/agentHomeDir'] != null)
                  'agentHomeDir': meta['fm_agent_os/agentHomeDir'],
                'targetWorkspaceDir': params['cwd'],
              },
              'fm_agent_os/sessionKey': {
                'personaId': personaId,
                'contextId': 'chat:direct:$personaId',
              },
            },
          },
        });
      case '_fm_agent_os/persona_inspect':
        sendFrame({
          'jsonrpc': '2.0',
          'id': id,
          'result': {'personaId': params['personaId'] ?? 'default'},
        });
      case 'session/prompt':
        final errorConfig = _readErrorConfig('session/prompt');
        if (errorConfig != null) {
          sendFrame({
            'jsonrpc': '2.0',
            'id': id,
            'error': {
              'code': errorConfig['code'],
              'message': errorConfig['message'],
            },
          });
        } else {
          sendFrame({
            'jsonrpc': '2.0',
            'id': id,
            'result': {'stopReason': 'end_turn'},
          });
        }
      case '_fm_agent_os/group_chat_send':
        sendFrame({
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'ok': true,
            'botTurnsExecuted': 1,
            'maxBotTurns': 6,
            'passCount': 0,
            'stopReason': 'single_participant_completed',
            'speakers': ['default'],
            'appendedEntries': [],
          },
        });
      case '_fm_agent_os/mock_fs_mutate':
        final path = params['path'] as String;
        final op = (params['op'] as String?) ?? 'truncate';
        if (op == 'delete') {
          final f = File(path);
          if (f.existsSync()) f.deleteSync();
        } else {
          final size = (params['size'] as int?) ?? 0;
          File(path).writeAsBytesSync(List<int>.filled(size, 0x41));
        }
        sendFrame({
          'jsonrpc': '2.0',
          'id': id,
          'result': {'ok': true},
        });
      default:
        sendFrame({
          'jsonrpc': '2.0',
          'id': id,
          'error': {'code': -32601, 'message': 'Method not found: $method'},
        });
    }
  }
}
''';

class _RunResult {
  _RunResult({
    required this.code,
    required this.out,
    required this.err,
    required this.calls,
  });

  final int code;
  final String out;
  final String err;
  final List<Map<String, dynamic>> calls;

  List<Map<String, dynamic>> callsOf(String method) => calls
      .where((c) => c['method'] == method)
      .toList(growable: false);

  List<Map<String, dynamic>> get promptCalls => callsOf('session/prompt');

  List<Map<String, dynamic>> get groupSendCalls =>
      callsOf('_fm_agent_os/group_chat_send');
}

void main() {
  group('CLI image attachments E1 [WP-1] [REQ-01..REQ-03] [D-001..D-010]', () {
    late Directory tempRoot;
    late Directory attachmentDir;
    late String singleRepoPath;
    late String botHomePath;
    late String logPath;
    late String errorPath;
    late File mockDaemonScript;

    DaemonLaunchSpec mockDaemonSpec(DaemonLaunchSpec _) {
      return DaemonLaunchSpec(
        executable: Platform.resolvedExecutable,
        arguments: <String>['run', mockDaemonScript.path],
      );
    }

    int imageSeed = 0;

    File writeImage(String name, {List<int>? bytes}) {
      imageSeed += 1;
      final data = bytes ??
          <int>[
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
            ...List<int>.generate(40, (i) => (i + imageSeed * 7) % 256),
            ...List<int>.generate(16, (i) => (i * 3 + imageSeed) % 256),
          ];
      final file = File(p.join(attachmentDir.path, name))
        ..createSync(recursive: true);
      file.writeAsBytesSync(data, flush: true);
      return file;
    }

    File writeSparseImage(String name, int size) {
      final file = File(p.join(attachmentDir.path, name));
      final raf = file.openSync(mode: FileMode.write);
      raf.truncateSync(size);
      raf.closeSync();
      return file;
    }

    Future<_RunResult> runCli(
      List<String> args, {
      Map<String, dynamic>? errorConfig,
    }) async {
      if (File(logPath).existsSync()) {
        File(logPath).deleteSync();
      }
      if (errorConfig != null) {
        File(errorPath).writeAsStringSync(jsonEncode(errorConfig));
      } else if (File(errorPath).existsSync()) {
        File(errorPath).deleteSync();
      }
      final out = StringBuffer();
      final err = StringBuffer();
      final code = await AcpCliRunner(
        out: out,
        err: err,
        stdinStream: const Stream<List<int>>.empty(),
        useAnsiColor: false,
        stdinHasTerminal: false,
        daemonLaunchOverride: mockDaemonSpec,
      ).run(args);
      final calls = <Map<String, dynamic>>[];
      final logFile = File(logPath);
      if (logFile.existsSync()) {
        for (final line
            in const LineSplitter().convert(logFile.readAsStringSync())) {
          if (line.trim().isEmpty) continue;
          calls.add(
            Map<String, dynamic>.from(jsonDecode(line) as Map),
          );
        }
      }
      return _RunResult(
        code: code,
        out: out.toString(),
        err: err.toString(),
        calls: calls,
      );
    }

    Map<String, dynamic> paramsOf(Map<String, dynamic> call) {
      return Map<String, dynamic>.from(call['params'] as Map);
    }

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_wp1_image_');
      attachmentDir = Directory(p.join(tempRoot.path, 'images'))
        ..createSync(recursive: true);
      singleRepoPath = p.join(tempRoot.path, 'single_repo');
      botHomePath = p.join(tempRoot.path, 'bot_home');
      initJjRepoAt(
        singleRepoPath,
        initialFiles: {'AGENTS.md': '# Project Rules\n'},
      );
      initJjRepoAt(
        botHomePath,
        initialFiles: {
          'SOUL.md': '# Default Bot\n',
          'profiles/reviewer/profile.yaml':
              'display_name: Reviewer\npreferred_model: local-ollama/gemma4:12b\n',
          'profiles/reviewer/SOUL.md': '# Reviewer\n',
        },
      );
      logPath = p.join(tempRoot.path, 'mock_calls.jsonl');
      errorPath = p.join(tempRoot.path, 'mock_error.json');
      final source = _mockImageDaemonTemplate
          .replaceAll('__LOG_PATH__', logPath)
          .replaceAll('__ERROR_PATH__', errorPath);
      mockDaemonScript = File(p.join(tempRoot.path, 'mock_image_daemon.dart'))
        ..writeAsStringSync(source);
    });

    tearDown(() async {
      await safeDeleteDir(tempRoot);
    });

    test('9.1 #1: /attach + text sends text and image blocks', () async {
      final img = writeImage('a.png');
      final bytes = img.readAsBytesSync();
      final b64 = base64Encode(bytes);
      final r = await runCli(<String>[
        '--cwd',
        singleRepoPath,
        '--batch-commands',
        '/attach ${img.path}\nhello image\n/quit',
      ]);
      expect(r.code, equals(0), reason: '${r.err}\n${r.out}');
      final prompts = r.promptCalls;
      expect(prompts.length, equals(1));
      final prompt =
          paramsOf(prompts.single)['prompt'] as List<dynamic>;
      expect(prompt.length, equals(2));
      expect(prompt[0], equals({'type': 'text', 'text': 'hello image'}));
      final imgBlock = Map<String, dynamic>.from(prompt[1] as Map);
      expect(imgBlock['type'], equals('image'));
      expect(imgBlock['mimeType'], equals('image/png'));
      expect(imgBlock['data'], equals(b64));
      expect((imgBlock['data'] as String).startsWith('data:'), isFalse);
      expect(imgBlock.containsKey('uri'), isFalse);
    });

    test('9.1 #2: two attachments + /send sends two image blocks without text',
        () async {
      final a = writeImage('a.png');
      final b = writeImage('b.jpeg');
      final r = await runCli(<String>[
        '--cwd',
        singleRepoPath,
        '--batch-commands',
        '/attach ${a.path}\n/attach ${b.path}\n/send\n/quit',
      ]);
      expect(r.code, equals(0), reason: '${r.err}\n${r.out}');
      final prompts = r.promptCalls;
      expect(prompts.length, equals(1));
      final prompt = paramsOf(prompts.single)['prompt'] as List<dynamic>;
      expect(prompt.length, equals(2));
      for (final entry in prompt) {
        expect((entry as Map)['type'], equals('image'));
      }
      expect(
        Map<String, dynamic>.from(prompt[0] as Map)['mimeType'],
        equals('image/png'),
      );
      expect(
        Map<String, dynamic>.from(prompt[0] as Map)['data'],
        equals(base64Encode(a.readAsBytesSync())),
      );
      expect(
        Map<String, dynamic>.from(prompt[1] as Map)['mimeType'],
        equals('image/jpeg'),
      );
      expect(
        Map<String, dynamic>.from(prompt[1] as Map)['data'],
        equals(base64Encode(b.readAsBytesSync())),
      );
    });

    test('9.1 #3: attachments are not carried over to the next text turn',
        () async {
      final a = writeImage('a.png');
      final b = writeImage('b.png');
      final r = await runCli(<String>[
        '--cwd',
        singleRepoPath,
        '--batch-commands',
        '/attach ${a.path}\n/attach ${b.path}\n/send\nhello\n/quit',
      ]);
      expect(r.code, equals(0), reason: '${r.err}\n${r.out}');
      final prompts = r.promptCalls;
      expect(prompts.length, equals(2));
      final first = paramsOf(prompts[0])['prompt'] as List<dynamic>;
      expect(first.length, equals(2));
      final second = paramsOf(prompts[1])['prompt'] as List<dynamic>;
      expect(second.length, equals(1));
      expect(second.single, equals({'type': 'text', 'text': 'hello'}));
    });

    test('9.1 #4: group chat /use group + /attach + /send sends images array',
        () async {
      final img = writeImage('a.png');
      final b64 = base64Encode(img.readAsBytesSync());
      final r = await runCli(<String>[
        '--bot-home',
        botHomePath,
        '--batch-commands',
        '/use group\n/attach ${img.path}\n/send\n/quit',
      ]);
      expect(r.code, equals(0), reason: '${r.err}\n${r.out}');
      final sends = r.groupSendCalls;
      expect(sends.length, equals(1));
      final params = paramsOf(sends.single);
      expect(params['message'], equals(''));
      final images = params['images'] as List<dynamic>;
      expect(images.length, equals(1));
      final element = Map<String, dynamic>.from(images.single as Map);
      expect(element.keys.toSet(), equals(<String>{'mimeType', 'data'}));
      expect(element['mimeType'], equals('image/png'));
      expect(element['data'], equals(b64));
    });

    test('9.1 #5: no attachments keeps existing payloads unchanged', () async {
      final single = await runCli(<String>[
        '--cwd',
        singleRepoPath,
        '--batch-commands',
        'hello\n/quit',
      ]);
      expect(single.code, equals(0), reason: '${single.err}\n${single.out}');
      final singlePrompt =
          paramsOf(single.promptCalls.single)['prompt'] as List<dynamic>;
      expect(singlePrompt.length, equals(1));
      expect(singlePrompt.single, equals({'type': 'text', 'text': 'hello'}));

      final group = await runCli(<String>[
        '--bot-home',
        botHomePath,
        '--batch-commands',
        '/use group\nhello\n/quit',
      ]);
      expect(group.code, equals(0), reason: '${group.err}\n${group.out}');
      final groupParams = paramsOf(group.groupSendCalls.single);
      expect(groupParams.containsKey('images'), isFalse);
    });

    test('9.1 #6: /attachments lists 0 and 2 entries', () async {
      final a = writeImage('a.png');
      final b = writeImage('b.png');
      final r = await runCli(<String>[
        '--cwd',
        singleRepoPath,
        '--batch-commands',
        '/attachments\n/attach ${a.path}\n/attach ${b.path}\n/attachments\n/quit',
      ]);
      expect(r.code, equals(0), reason: '${r.err}\n${r.out}');
      expect(r.out, contains('[Attachments] No images attached.'));
      expect(r.out, contains('[Attachments] 2/4'));
      expect(r.out, contains('1. ${a.path} (image/png,'));
      expect(r.out, contains('2. ${b.path} (image/png,'));
    });

    test('9.1 #7: /detach <n> removes one and /detach clears all', () async {
      final a = writeImage('a.png');
      final b = writeImage('b.png');
      final r = await runCli(<String>[
        '--cwd',
        singleRepoPath,
        '--batch-commands',
        '/attach ${a.path}\n/attach ${b.path}\n/detach 1\n/attachments\n/detach\n/attachments\n/quit',
      ]);
      expect(r.code, equals(0), reason: '${r.err}\n${r.out}');
      expect(r.out, contains('[Attach] Removed ${a.path}. Attached 1/4.'));
      expect(r.out, contains('[Attachments] 1/4'));
      expect(r.out, contains('1. ${b.path} (image/png,'));
      expect(r.out, contains('[Attach] Cleared 1 attachment(s).'));
      expect(r.out, contains('[Attachments] No images attached.'));
    });

    test('9.1 #8: attachment applies only to its immediate turn', () async {
      final a = writeImage('a.png');
      final r = await runCli(<String>[
        '--cwd',
        singleRepoPath,
        '--batch-commands',
        '/attach ${a.path}\nfirst\nsecond\n/quit',
      ]);
      expect(r.code, equals(0), reason: '${r.err}\n${r.out}');
      final prompts = r.promptCalls;
      expect(prompts.length, equals(2));
      final first = paramsOf(prompts[0])['prompt'] as List<dynamic>;
      expect(first.length, equals(2));
      expect(first[0], equals({'type': 'text', 'text': 'first'}));
      final second = paramsOf(prompts[1])['prompt'] as List<dynamic>;
      expect(second.length, equals(1));
      expect(second.single, equals({'type': 'text', 'text': 'second'}));
    });

    test('9.1 #9: /help lists the attachment commands in both modes', () async {
      final single = await runCli(<String>[
        '--cwd',
        singleRepoPath,
        '--batch-commands',
        '/help\n/quit',
      ]);
      expect(single.code, equals(0), reason: '${single.err}\n${single.out}');
      expect(
        single.out,
        contains('[Single Agent Mode (mode_a) Commands]'),
      );
      for (final token in <String>['/attach', '/attachments', '/detach', '/send']) {
        expect(single.out, contains(token));
      }
      final bot = await runCli(<String>[
        '--bot-home',
        botHomePath,
        '--batch-commands',
        '/help\n/quit',
      ]);
      expect(bot.code, equals(0), reason: '${bot.err}\n${bot.out}');
      expect(
        bot.out,
        contains('[Multi-Persona Bot Mode (mode_b / mode_c) Commands]'),
      );
      for (final token in <String>['/attach', '/attachments', '/detach', '/send']) {
        expect(bot.out, contains(token));
      }
    });

    test('9.2 #1: missing file is rejected with ENOENT and zero RPC', () async {
      final missing = p.join(attachmentDir.path, 'missing.png');
      final r = await runCli(<String>[
        '--cwd',
        singleRepoPath,
        '--batch-commands',
        '/attach $missing\n/attachments\n/quit',
      ]);
      expect(r.code, equals(0), reason: '${r.err}\n${r.out}');
      expect(r.out, contains('[Attach Error] (ENOENT: FILE_NOT_FOUND)'));
      expect(r.out, contains('[Attachments] No images attached.'));
      expect(r.promptCalls, isEmpty);
    });

    test('9.2 #2: directory path is rejected with ENOENT and zero RPC', () async {
      final r = await runCli(<String>[
        '--cwd',
        singleRepoPath,
        '--batch-commands',
        '/attach ${attachmentDir.path}\n/attachments\n/quit',
      ]);
      expect(r.code, equals(0), reason: '${r.err}\n${r.out}');
      expect(r.out, contains('[Attach Error] (ENOENT: FILE_NOT_FOUND)'));
      expect(r.out, contains('[Attachments] No images attached.'));
      expect(r.promptCalls, isEmpty);
    });

    test('9.2 #3: fifth attachment is rejected with TOO_MANY_IMAGES', () async {
      final files = <File>[
        for (var i = 1; i <= 5; i++) writeImage('f$i.png'),
      ];
      final commands = <String>[
        for (final f in files) '/attach ${f.path}',
        '/attachments',
        '/quit',
      ].join('\n');
      final r = await runCli(<String>[
        '--cwd',
        singleRepoPath,
        '--batch-commands',
        commands,
      ]);
      expect(r.code, equals(0), reason: '${r.err}\n${r.out}');
      expect(r.out, contains('[Attach Error] (EINVAL: TOO_MANY_IMAGES)'));
      expect(r.out, contains('[Attachments] 4/4'));
      expect(r.promptCalls, isEmpty);
    });

    test('9.2 #4: 5 MiB boundary accepted and 5 MiB + 1 rejected', () async {
      final ok = writeSparseImage('big_ok.png', 5242880);
      final tooBig = writeSparseImage('big_ng.png', 5242881);
      final r = await runCli(<String>[
        '--cwd',
        singleRepoPath,
        '--batch-commands',
        '/attach ${ok.path}\n/attach ${tooBig.path}\n/attachments\n/quit',
      ]);
      expect(r.code, equals(0), reason: '${r.err}\n${r.out}');
      expect(r.out, contains('[Attach] Added big_ok.png (image/png, 5242880 bytes). Attached 1/4.'));
      expect(r.out, contains('[Attach Error] (EINVAL: IMAGE_TOO_LARGE)'));
      expect(r.out, contains('[Attachments] 1/4'));
      expect(r.promptCalls, isEmpty);
    });

    test('9.2 #5: total bytes exceeding 12 MiB is rejected on the third file',
        () async {
      final f1 = writeSparseImage('t1.png', 5242880);
      final f2 = writeSparseImage('t2.png', 5242880);
      final f3 = writeSparseImage('t3.png', 3145728);
      final r = await runCli(<String>[
        '--cwd',
        singleRepoPath,
        '--batch-commands',
        '/attach ${f1.path}\n/attach ${f2.path}\n/attach ${f3.path}\n/attachments\n/quit',
      ]);
      expect(r.code, equals(0), reason: '${r.err}\n${r.out}');
      expect(r.out, contains('[Attach Error] (EINVAL: TURN_IMAGE_BYTES_EXCEEDED)'));
      expect(r.out, contains('[Attachments] 2/4'));
      expect(r.promptCalls, isEmpty);
    });

    test('9.2 #6: unsupported extensions are rejected', () async {
      final gif = File(p.join(attachmentDir.path, 'x.gif'))
        ..writeAsBytesSync(<int>[1, 2, 3, 4]);
      final txt = File(p.join(attachmentDir.path, 'x.txt'))
        ..writeAsStringSync('hello');
      final noExt = File(p.join(attachmentDir.path, 'noext'))
        ..writeAsBytesSync(<int>[1, 2, 3, 4]);
      final r = await runCli(<String>[
        '--cwd',
        singleRepoPath,
        '--batch-commands',
        '/attach ${gif.path}\n/attach ${txt.path}\n/attach ${noExt.path}\n/attachments\n/quit',
      ]);
      expect(r.code, equals(0), reason: '${r.err}\n${r.out}');
      final matches = RegExp(r'\(EINVAL: INVALID_IMAGE_FORMAT\)')
          .allMatches(r.out)
          .length;
      expect(matches, equals(3), reason: r.out);
      expect(r.out, contains('[Attachments] No images attached.'));
      expect(r.promptCalls, isEmpty);
    });

    test('9.2 #7: empty file is rejected with EMPTY_FILE', () async {
      final empty = writeImage('empty.png', bytes: const <int>[]);
      final r = await runCli(<String>[
        '--cwd',
        singleRepoPath,
        '--batch-commands',
        '/attach ${empty.path}\n/attachments\n/quit',
      ]);
      expect(r.code, equals(0), reason: '${r.err}\n${r.out}');
      expect(r.out, contains('[Attach Error] (EINVAL: EMPTY_FILE)'));
      expect(r.out, contains('[Attachments] No images attached.'));
      expect(r.promptCalls, isEmpty);
    });

    test('9.2 #8: quoted and unquoted paths with spaces are accepted', () async {
      final spaced = writeImage('a b.png');
      final r = await runCli(<String>[
        '--cwd',
        singleRepoPath,
        '--batch-commands',
        '/attach "${spaced.path}"\n/attachments\n/detach\n/attach ${spaced.path}\n/attachments\n/quit',
      ]);
      expect(r.code, equals(0), reason: '${r.err}\n${r.out}');
      final added = RegExp(r'\[Attach\] Added a b\.png')
          .allMatches(r.out)
          .length;
      expect(added, equals(2), reason: r.out);
      expect(r.out, contains('1. ${spaced.path} (image/png,'));
      expect(r.promptCalls, isEmpty);
    });

    test('9.2 #9: backslash path is accepted without escape interpretation',
        () async {
      final img = writeImage('bs.png');
      final path =
          Platform.isWindows ? img.path.replaceAll('/', '\\') : img.path;
      final r = await runCli(<String>[
        '--cwd',
        singleRepoPath,
        '--batch-commands',
        '/attach $path\n/attachments\n/quit',
      ]);
      expect(r.code, equals(0), reason: '${r.err}\n${r.out}');
      expect(r.out, contains('[Attach] Added bs.png'));
      expect(r.out, contains('[Attachments] 1/4'));
    });

    test('9.2 #10: /send with zero attachments is rejected with zero RPC',
        () async {
      final r = await runCli(<String>[
        '--cwd',
        singleRepoPath,
        '--batch-commands',
        '/send\n/attachments\n/quit',
      ]);
      expect(r.code, equals(0), reason: '${r.err}\n${r.out}');
      expect(r.out, contains('[Attach Error] (EINVAL: NO_ATTACHMENTS)'));
      expect(r.out, contains('[Attachments] No images attached.'));
      expect(r.promptCalls, isEmpty);
    });

    test('9.2 #11: file deleted after /attach fails send with zero RPC',
        () async {
      final img = writeImage('gone.png');
      final mutateJson = jsonEncode(<String, dynamic>{
        'path': img.path,
        'op': 'delete',
      });
      final r = await runCli(<String>[
        '--cwd',
        singleRepoPath,
        '--batch-commands',
        '/attach ${img.path}\n/rpc mock_fs_mutate $mutateJson\nhello\n/attachments\n/quit',
      ]);
      expect(r.code, equals(0), reason: '${r.err}\n${r.out}');
      expect(r.out, contains('[Attach Error] (ENOENT: ATTACHMENT_CHANGED)'));
      expect(r.promptCalls, isEmpty);
      expect(r.out, contains('[Attachments] 1/4'));
    });

    test('9.2 #12: modified file size fails send; re-attach then succeeds',
        () async {
      final img = writeImage('changed.png');
      final mutateJson = jsonEncode(<String, dynamic>{
        'path': img.path,
        'op': 'truncate',
        'size': 999,
      });
      final r = await runCli(<String>[
        '--cwd',
        singleRepoPath,
        '--batch-commands',
        '/attach ${img.path}\n/rpc mock_fs_mutate $mutateJson\nhello\n/attachments\n/detach 1\n/attach ${img.path}\nhello again\n/quit',
      ]);
      expect(r.code, equals(0), reason: '${r.err}\n${r.out}');
      expect(r.out, contains('[Attach Error] (EINVAL: ATTACHMENT_CHANGED)'));
      final prompts = r.promptCalls;
      expect(prompts.length, equals(1));
      final prompt = paramsOf(prompts.single)['prompt'] as List<dynamic>;
      expect(prompt.length, equals(2));
      expect(prompt[0], equals({'type': 'text', 'text': 'hello again'}));
      final imgBlock = Map<String, dynamic>.from(prompt[1] as Map);
      expect(
        imgBlock['data'],
        equals(base64Encode(List<int>.filled(999, 0x41))),
      );
    });

    test('9.2 #13: daemon -32602 keeps attachments and process continues',
        () async {
      final img = writeImage('rej.png');
      final r = await runCli(
        <String>[
          '--cwd',
          singleRepoPath,
          '--batch-commands',
          '/attach ${img.path}\nhello\n/attachments\n/quit',
        ],
        errorConfig: <String, dynamic>{
          'method': 'session/prompt',
          'code': -32602,
          'message': 'EINVAL: image rejected by daemon',
        },
      );
      expect(r.code, equals(0), reason: '${r.err}\n${r.out}');
      expect(
        r.out,
        contains('[Prompt Error -32602] EINVAL: image rejected by daemon'),
      );
      expect(r.out, contains('[Attachments] 1/4'));
      expect(r.promptCalls.length, equals(1));
    });

    test('9.2 #14: daemon -32000 quota error keeps attachments and continues',
        () async {
      final img = writeImage('quota.png');
      final r = await runCli(
        <String>[
          '--cwd',
          singleRepoPath,
          '--batch-commands',
          '/attach ${img.path}\nhello\n/attachments\n/quit',
        ],
        errorConfig: <String, dynamic>{
          'method': 'session/prompt',
          'code': -32000,
          'message': 'EDQUOT: MEDIA_QUOTA_EXCEEDED',
        },
      );
      expect(r.code, equals(0), reason: '${r.err}\n${r.out}');
      expect(
        r.out,
        contains('[Prompt Error -32000] EDQUOT: MEDIA_QUOTA_EXCEEDED'),
      );
      expect(r.out, contains('[Attachments] 1/4'));
      expect(r.promptCalls.length, equals(1));
    });

    test('9.2 #15: successful send never exposes base64 on stdout/stderr',
        () async {
      final img = writeImage('secret.png');
      final b64 = base64Encode(img.readAsBytesSync());
      expect(b64.length, greaterThan(40));
      final r = await runCli(<String>[
        '--cwd',
        singleRepoPath,
        '--verbose',
        '--batch-commands',
        '/attach ${img.path}\nhello\n/quit',
      ]);
      expect(r.code, equals(0), reason: '${r.err}\n${r.out}');
      expect(r.promptCalls.length, equals(1));
      expect(r.out.contains(b64), isFalse);
      expect(r.err.contains(b64), isFalse);
      expect(r.out.contains(b64.substring(0, 32)), isFalse);
      expect(r.err.contains(b64.substring(0, 32)), isFalse);
    });
  });
}
