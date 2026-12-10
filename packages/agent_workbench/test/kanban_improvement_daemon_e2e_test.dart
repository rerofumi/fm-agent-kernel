import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_workbench/agent_workbench.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/workbench_test_support.dart';

Future<Map<String, dynamic>> _httpJson(
  HttpClient client,
  String method,
  String url, {
  String? csrfToken,
  String? origin,
  Map<String, dynamic>? body,
}) async {
  final uri = Uri.parse(url);
  final req = await client.openUrl(method, uri);
  if (csrfToken != null) {
    req.headers.set('X-CSRF-Token', csrfToken);
  }
  if (origin != null) {
    req.headers.set('Origin', origin);
  }
  if (body != null) {
    req.headers.contentType = ContentType.json;
    req.write(jsonEncode(body));
  }
  final resp = await req.close();
  final raw = await utf8.decoder.bind(resp).join();
  final decoded = raw.trim().isEmpty
      ? <String, dynamic>{}
      : Map<String, dynamic>.from(jsonDecode(raw) as Map);
  return <String, dynamic>{
    'status': resp.statusCode,
    'body': decoded,
  };
}

String _extractCsrfFromHtml(String html) {
  final match = RegExp(
    r'''<meta\s+name="csrf-token"\s+content="([^"]+)"\s*/?>''',
  ).firstMatch(html);
  if (match == null) {
    throw StateError('Missing <meta name="csrf-token"> in HTML');
  }
  return match.group(1)!;
}

ProcessResult _runJj(String dir, List<String> args) {
  return Process.runSync(
    'jj',
    <String>['--no-pager', ...args],
    workingDirectory: dir,
    runInShell: false,
    environment: const <String, String>{
      'JJ_CONFIG': '',
      'JJ_USER': 'WP5 E2E',
      'JJ_EMAIL': 'wp5-e2e@example.com',
    },
  );
}

void _initJjRepo(Directory dir) {
  expect(
    _runJj(dir.path, const <String>['git', 'init', '--colocate']).exitCode,
    0,
  );
  _runJj(
    dir.path,
    const <String>['config', 'set', '--repo', 'user.name', 'WP5 E2E'],
  );
  _runJj(
    dir.path,
    const <String>[
      'config',
      'set',
      '--repo',
      'user.email',
      'wp5-e2e@example.com',
    ],
  );
  File(p.join(dir.path, 'README.md')).writeAsStringSync('# Target Repo\n');
  expect(_runJj(dir.path, const <String>['describe', '-m', 'seed']).exitCode, 0);
  expect(_runJj(dir.path, const <String>['new', '-m', 'wip']).exitCode, 0);
}

Future<T> _pollUntil<T>(
  Future<T?> Function() probe, {
  Duration timeout = const Duration(seconds: 25),
  Duration interval = const Duration(milliseconds: 120),
  String description = 'condition',
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    final val = await probe();
    if (val != null) {
      return val;
    }
    await Future<void>.delayed(interval);
  }
  throw TimeoutException('Timed out waiting for $description', timeout);
}

void main() {
  final repoRoot = resolveRepoRoot();
  final daemonScript = p.join(
    repoRoot,
    'packages',
    'agent_acp',
    'bin',
    'agent_os_daemon.dart',
  );

  group('WP-5 KanbanServer x Real agent_os_daemon Improvement E2E [REQ-01..REQ-08]', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_wp5_impr_e2e_');
    });

    tearDown(() => safeDeleteDir(tempRoot, maxAttempts: 8));

    test(
      'full-stack HTTP/WS E2E: auto-approve allow_once, 4-context model precedence & cwd .env, split step limits, silent tool meta, step-limit pause/continueRun, auto-review done & pending fallback + manual rerun, CSRF 403 & clean shutdown',
      () async {
        final targetRepo = Directory(p.join(tempRoot.path, 'target_repo'))
          ..createSync();
        final botHome = Directory(p.join(tempRoot.path, 'bot_home'))
          ..createSync();
        _initJjRepo(targetRepo);
        _initJjRepo(botHome);

        // Parent target repo .agent_os/.env enables openai policy for cwd-aware persona diagnostics.
        Directory(p.join(targetRepo.path, '.agent_os'))
            .createSync(recursive: true);
        File(p.join(targetRepo.path, '.agent_os', '.env')).writeAsStringSync(
          'OPENAI_API_KEY=sk-e2e-target-repo-only-key\n',
        );

        // Seed already-bootstrapped bot home with 3 profiles.
        File(p.join(botHome.path, 'SOUL.md'))
            .writeAsStringSync('# Default Partner\n');
        File(p.join(botHome.path, 'AGENTS.md'))
            .writeAsStringSync('# Agents\n');
        File(p.join(botHome.path, 'MEMORY.md'))
            .writeAsStringSync('# Memory\n');
        File(p.join(botHome.path, 'WORKSPACE.md'))
            .writeAsStringSync('# Workspace\n');
        File(p.join(botHome.path, 'profile.yaml')).writeAsStringSync('''
display_name: Partner Lead
preferred_model: local-ollama/partner-model
''');

        void seedProfile(String id, String soul, String profileYaml) {
          final dir = Directory(p.join(botHome.path, 'profiles', id))
            ..createSync(recursive: true);
          File(p.join(dir.path, 'SOUL.md')).writeAsStringSync(soul);
          File(p.join(dir.path, 'AGENTS.md'))
              .writeAsStringSync('# Agents ($id)\n');
          File(p.join(dir.path, 'MEMORY.md')).writeAsStringSync('# Memory\n');
          File(p.join(dir.path, 'WORKSPACE.md'))
              .writeAsStringSync('# Workspace\n');
          File(p.join(dir.path, 'profile.yaml'))
              .writeAsStringSync(profileYaml);
        }

        seedProfile(
          'implementer',
          '# Implementer\nIMPL_SOUL_MARKER\n',
          '''
display_name: Implementer Bot
preferred_model: local-ollama/impl-model
fallback_model: local-ollama/impl-fallback
''',
        );
        seedProfile(
          'reviewer',
          '# Reviewer\nREVIEWER_SOUL_MARKER\n',
          '''
display_name: Reviewer Bot
preferred_model: local-ollama/rev-model
''',
        );
        seedProfile(
          'architect',
          '# Architect\nARCH_SOUL_MARKER\n',
          '''
display_name: Architect Bot
preferred_model: openai/gpt-5.4
fallback_model: local-ollama/arch-fallback
''',
        );

        expect(
          _runJj(botHome.path, const <String>['describe', '-m', 'seed profiles'])
              .exitCode,
          0,
        );
        expect(
          _runJj(botHome.path, const <String>['new', '-m', 'working']).exitCode,
          0,
        );

        // Deterministic local loopback Ollama mock server recording all invoked models.
        final recordedCalls = <Map<String, dynamic>>[];
        var approvalTxStarted = false;
        var pauseCardStep = 0;
        var allowPendingReviewApprove = false;

        final mockOllama =
            await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final ollamaUrl = 'http://127.0.0.1:${mockOllama.port}/v1';
        addTearDown(() => mockOllama.close(force: true));

        mockOllama.listen((HttpRequest req) async {
          if (req.uri.path != '/api/chat' || req.method != 'POST') {
            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..write('{}');
            await req.response.close();
            return;
          }
          final body = jsonDecode(await utf8.decoder.bind(req).join())
              as Map<String, dynamic>;
          final model = body['model']?.toString() ?? '';
          final messages =
              (body['messages'] as List).cast<Map<dynamic, dynamic>>();
          final sysText = messages.first['content']?.toString() ?? '';
          final allUserText = messages
              .where((m) => m['role'] == 'user')
              .map((m) => m['content']?.toString() ?? '')
              .join('\n');
          final lastUserText = messages
                  .lastWhere(
                    (m) => m['role'] == 'user',
                    orElse: () => const <dynamic, dynamic>{},
                  )['content']
                  ?.toString() ??
              '';
          final lastIsTool = messages.isNotEmpty && messages.last['role'] == 'tool';
          final toolCount = messages.where((m) => m['role'] == 'tool').length;

          recordedCalls.add(<String, dynamic>{
            'model': model,
            'sysHead': sysText.length > 140 ? sysText.substring(0, 140) : sysText,
            'lastUser': lastUserText.length > 160
                ? lastUserText.substring(0, 160)
                : lastUserText,
            'lastIsTool': lastIsTool,
            'lastTool': lastIsTool ? messages.last['content']?.toString() : null,
            'toolCount': toolCount,
          });

          Map<String, dynamic> replyMsg;

          // Group chat intent-check gate (returns SPEAK for implementer, PASS for others).
          if (lastUserText.contains('Respond with ONLY one word') ||
              (lastUserText.contains('SPEAK') && lastUserText.contains('PASS'))) {
            final shouldSpeak = sysText.contains('IMPL_SOUL_MARKER') &&
                !allUserText.contains('SILENT_TOOL_GROUP_DONE');
            replyMsg = <String, dynamic>{
              'role': 'assistant',
              'content': shouldSpeak ? 'SPEAK' : 'PASS',
            };
          }
          // 1. Approval trigger prompt for REQ-01
          else if (lastUserText.contains('E2E_NEED_APPROVAL')) {
            if (!approvalTxStarted) {
              approvalTxStarted = true;
              replyMsg = <String, dynamic>{
                'role': 'assistant',
                'content': '',
                'tool_calls': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'function': <String, dynamic>{
                      'name': 'sys_tx_begin',
                      'arguments': <String, dynamic>{
                        'description': 'E2E approval test tx',
                      },
                    },
                  },
                ],
              };
            } else if (!lastIsTool ||
                (messages.last['content']
                        ?.toString()
                        .contains('"alreadyActive"') ??
                    false)) {
              replyMsg = <String, dynamic>{
                'role': 'assistant',
                'content': '',
                'tool_calls': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'function': <String, dynamic>{
                      'name': 'sys_request_approval',
                      'arguments': <String, dynamic>{
                        'syscall': 'sys_tx_squash',
                        'reason': 'E2E verify auto-approve toggle',
                      },
                    },
                  },
                ],
              };
            } else {
              replyMsg = const <String, dynamic>{
                'role': 'assistant',
                'content': 'APPROVAL_TURN_DONE',
              };
            }
          }
          // 2. Group chat silent tool call scenario for REQ-05
          else if (lastUserText.contains('E2E_GROUP_SILENT_TOOL')) {
            if (!lastIsTool) {
              replyMsg = <String, dynamic>{
                'role': 'assistant',
                'content': '',
                'tool_calls': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'function': <String, dynamic>{
                      'name': 'sys_read_lines',
                      'arguments': <String, dynamic>{
                        'path': '/workspace/README.md',
                        'startLine': 1,
                        'endLine': 5,
                      },
                    },
                  },
                ],
              };
            } else {
              replyMsg = const <String, dynamic>{
                'role': 'assistant',
                'content': 'SILENT_TOOL_GROUP_DONE: README inspected.',
              };
            }
          }
          // 3. Step-limit pause & continueRun card (`card_pause`) for REQ-06 + REQ-02 + REQ-07
          else if (allUserText.contains('E2E_PAUSE_CARD')) {
            if (sysText.contains('REVIEWER_SOUL_MARKER')) {
              if (toolCount == 0) {
                replyMsg = <String, dynamic>{
                  'role': 'assistant',
                  'content': '',
                  'tool_calls': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'function': <String, dynamic>{
                        'name': 'sys_board_transition',
                        'arguments': <String, dynamic>{
                          'cardId': 'card_pause',
                          'toState': 'done',
                          'comment': 'LGTM from auto review on card_pause',
                        },
                      },
                    },
                  ],
                };
              } else {
                replyMsg = const <String, dynamic>{
                  'role': 'assistant',
                  'content': 'Approved card_pause.',
                };
              }
            } else {
              pauseCardStep += 1;
              if (pauseCardStep == 1) {
                replyMsg = <String, dynamic>{
                  'role': 'assistant',
                  'content': '',
                  'tool_calls': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'function': <String, dynamic>{
                        'name': 'sys_write_file',
                        'arguments': <String, dynamic>{
                          'path': '/workspace/pause_artifact.txt',
                          'content': 'created before step limit pause\n',
                          'createOnly': true,
                        },
                      },
                    },
                  ],
                };
              } else if (pauseCardStep == 2) {
                replyMsg = <String, dynamic>{
                  'role': 'assistant',
                  'content': '',
                  'tool_calls': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'function': <String, dynamic>{
                        'name': 'sys_read_lines',
                        'arguments': <String, dynamic>{
                          'path': '/workspace/pause_artifact.txt',
                          'startLine': 1,
                          'endLine': 5,
                        },
                      },
                    },
                  ],
                };
              } else if (pauseCardStep == 3) {
                // Step 3 exceeds kanbanMaxStepsPerTurn=2 before continueRun.
                replyMsg = <String, dynamic>{
                  'role': 'assistant',
                  'content': '',
                  'tool_calls': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'function': <String, dynamic>{
                        'name': 'sys_read_lines',
                        'arguments': <String, dynamic>{
                          'path': '/workspace/README.md',
                          'startLine': 1,
                          'endLine': 5,
                        },
                      },
                    },
                  ],
                };
              } else {
                replyMsg = const <String, dynamic>{
                  'role': 'assistant',
                  'content': 'Implemented pause_artifact.txt after continueRun.',
                };
              }
            }
          }
          // 4. Auto-review no-transition fallback + manual rerun (`card_rev_pending`) for REQ-07
          else if (allUserText.contains('E2E_PENDING_REVIEW_CARD')) {
            if (sysText.contains('REVIEWER_SOUL_MARKER')) {
              if (allowPendingReviewApprove && toolCount == 0) {
                replyMsg = <String, dynamic>{
                  'role': 'assistant',
                  'content': '',
                  'tool_calls': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'function': <String, dynamic>{
                        'name': 'sys_board_transition',
                        'arguments': <String, dynamic>{
                          'cardId': 'card_rev_pending',
                          'toState': 'done',
                          'comment': 'Manual rerun approved card_rev_pending',
                        },
                      },
                    },
                  ],
                };
              } else if (allowPendingReviewApprove) {
                replyMsg = const <String, dynamic>{
                  'role': 'assistant',
                  'content': 'Manual rerun complete.',
                };
              } else {
                // Deliberately return review findings text without calling sys_board_transition.
                replyMsg = const <String, dynamic>{
                  'role': 'assistant',
                  'content':
                      'Detailed review findings: edge case looks fine but waiting for human confirmation.',
                };
              }
            } else {
              replyMsg = const <String, dynamic>{
                'role': 'assistant',
                'content': 'Implementation complete for pending review test.',
              };
            }
          }
          // 5. Default 1on1 reply
          else {
            replyMsg = <String, dynamic>{
              'role': 'assistant',
              'content': 'Reply using $model',
            };
          }

          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType =
                ContentType('application', 'x-ndjson', charset: 'utf-8')
            ..writeln(
              jsonEncode(<String, dynamic>{
                'model': model,
                'message': replyMsg,
                'done': true,
                'prompt_eval_count': 25,
                'eval_count': 10,
              }),
            );
          await req.response.close();
        });

        final bridge = await KanbanAcpBridge.spawn(
          executable: Platform.resolvedExecutable,
          arguments: <String>[
            'run',
            daemonScript,
            '--bot-home',
            botHome.path,
            '--model',
            'local-ollama/cli-model',
            '--default-model',
            'local-ollama/default-model',
            '--ollama-url',
            ollamaUrl,
          ],
          cwd: targetRepo.path,
          botHome: botHome.path,
          permissionPolicy: 'interactive',
        );
        await bridge.connect();

        final outBuf = StringBuffer();
        final errBuf = StringBuffer();
        final server = await KanbanServer.start(
          bridge: bridge,
          port: 0,
          out: outBuf,
          err: errBuf,
        );
        var serverClosed = false;
        addTearDown(() async {
          if (!serverClosed) {
            await server.shutdown();
          }
        });

        // (a) KANBAN_READY & CSRF non-exposure + GET / + WS snapshot
        expect(
          outBuf.toString().trim(),
          equals('KANBAN_READY url=http://127.0.0.1:${server.port}/'),
        );
        expect(outBuf.toString(), isNot(contains(server.csrfToken)));
        expect(errBuf.toString(), isNot(contains(server.csrfToken)));

        final http = HttpClient();
        addTearDown(() => http.close(force: true));

        final htmlReq = await http.getUrl(Uri.parse(server.url));
        final htmlResp = await htmlReq.close();
        expect(htmlResp.statusCode, HttpStatus.ok);
        final html = await utf8.decoder.bind(htmlResp).join();
        final csrf = _extractCsrfFromHtml(html);
        expect(csrf, equals(server.csrfToken));

        // CSRF 403 checks on new endpoints
        for (final route in const <String>[
          'api/permissions/policy',
          'api/settings/runtime',
          'api/board/review',
        ]) {
          final res = await _httpJson(
            http,
            'POST',
            '${server.url}$route',
            body: const <String, dynamic>{},
          );
          expect(res['status'], HttpStatus.forbidden, reason: 'CSRF missing on $route');
        }

        final wsEvents = <Map<String, dynamic>>[];
        final ws = await WebSocket.connect(
          'ws://127.0.0.1:${server.port}/ws?token=$csrf',
          headers: <String, dynamic>{'Origin': 'http://127.0.0.1:${server.port}'},
        );
        addTearDown(() => ws.close());
        ws.listen((dynamic raw) {
          if (raw is String) {
            wsEvents.add(Map<String, dynamic>.from(jsonDecode(raw) as Map));
          }
        });

        await _pollUntil<bool>(
          () async => wsEvents.any((e) => e['type'] == 'snapshot') ? true : null,
          description: 'initial WS snapshot',
        );

        // (c) REQ-02 & REQ-03: cwd-aware persona diagnostics, 1on1 setModel & resetToAuto
        final state0 = await _httpJson(
          http,
          'GET',
          '${server.url}api/state',
          csrfToken: csrf,
        );
        expect(state0['status'], HttpStatus.ok);
        expect(state0['body']['autoApprove'], isFalse);
        expect(state0['body']['permissionPolicy'], equals('interactive'));
        final personas0 = (state0['body']['personas'] as List)
            .cast<Map<dynamic, dynamic>>();
        final arch0 = personas0.firstWhere((p) => p['personaId'] == 'architect');
        expect(arch0['baseEffectiveModel'], equals('openai/gpt-5.4'));
        expect(
          arch0['baseModelResolutionLayer'],
          equals('persona_preferred_model'),
        );
        final impl0 =
            personas0.firstWhere((p) => p['personaId'] == 'implementer');
        expect(impl0['baseEffectiveModel'], equals('local-ollama/impl-model'));

        // Set 1on1 GUI model for implementer -> verify call -> resetToAuto -> verify profile restored
        final setModelRes = await _httpJson(
          http,
          'POST',
          '${server.url}api/model',
          csrfToken: csrf,
          body: const <String, dynamic>{
            'personaId': 'implementer',
            'model': 'local-ollama/gui-model',
          },
        );
        expect(setModelRes['status'], HttpStatus.ok);

        recordedCalls.clear();
        final chatGui = await _httpJson(
          http,
          'POST',
          '${server.url}api/chat/send',
          csrfToken: csrf,
          body: const <String, dynamic>{
            'targetPersonaId': 'implementer',
            'contextId': 'chat:direct:implementer',
            'message': 'Hello with GUI model',
          },
        );
        expect(chatGui['status'], HttpStatus.ok);
        expect(
          recordedCalls.any((c) => c['model'] == 'gui-model'),
          isTrue,
          reason: 'Expected gui-model in $recordedCalls',
        );

        final resetModelRes = await _httpJson(
          http,
          'POST',
          '${server.url}api/model',
          csrfToken: csrf,
          body: const <String, dynamic>{
            'personaId': 'implementer',
            'resetToAuto': true,
          },
        );
        expect(resetModelRes['status'], HttpStatus.ok);

        recordedCalls.clear();
        final chatAuto = await _httpJson(
          http,
          'POST',
          '${server.url}api/chat/send',
          csrfToken: csrf,
          body: const <String, dynamic>{
            'targetPersonaId': 'implementer',
            'contextId': 'chat:direct:implementer',
            'message': 'Hello after reset to auto',
          },
        );
        expect(chatAuto['status'], HttpStatus.ok);
        expect(
          recordedCalls.any((c) => c['model'] == 'impl-model'),
          isTrue,
          reason: 'Expected impl-model after resetToAuto in $recordedCalls',
        );

        // (d) REQ-04: split runtime step limits GET/POST + validation
        final rtGet0 = await _httpJson(
          http,
          'GET',
          '${server.url}api/settings/runtime',
          csrfToken: csrf,
        );
        expect(rtGet0['status'], HttpStatus.ok);
        expect(rtGet0['body']['chatMaxStepsPerTurn'], equals(64));
        expect(rtGet0['body']['kanbanMaxStepsPerTurn'], equals(200));

        final rtBad = await _httpJson(
          http,
          'POST',
          '${server.url}api/settings/runtime',
          csrfToken: csrf,
          body: const <String, dynamic>{'kanbanMaxStepsPerTurn': 1001},
        );
        expect(rtBad['status'], HttpStatus.badRequest);

        final rtSet = await _httpJson(
          http,
          'POST',
          '${server.url}api/settings/runtime',
          csrfToken: csrf,
          body: const <String, dynamic>{
            'chatMaxStepsPerTurn': 16,
            'kanbanMaxStepsPerTurn': 2,
          },
        );
        expect(rtSet['status'], HttpStatus.ok);
        expect(rtSet['body']['chatMaxStepsPerTurn'], equals(16));
        expect(rtSet['body']['kanbanMaxStepsPerTurn'], equals(2));

        // (b) REQ-01: auto-approve ON drains pendingPermissions with allow_once, then OFF restores manual wait
        Map<String, dynamic>? earlyTurn1;
        final pendingTurn1 = _httpJson(
          http,
          'POST',
          '${server.url}api/chat/send',
          csrfToken: csrf,
          body: const <String, dynamic>{
            'targetPersonaId': 'implementer',
            'contextId': 'chat:direct:implementer',
            'message': 'E2E_NEED_APPROVAL first',
          },
        ).then((res) {
          earlyTurn1 = res;
          return res;
        });

        await _pollUntil<bool>(
          () async {
            if (earlyTurn1 != null) {
              throw StateError(
                'pendingTurn1 finished early without approval wait: $earlyTurn1; calls=$recordedCalls',
              );
            }
            final st = await _httpJson(
              http,
              'GET',
              '${server.url}api/state',
              csrfToken: csrf,
            );
            final pending = (st['body']['pendingPermissions'] as List?) ?? const [];
            return pending.isNotEmpty ? true : null;
          },
          timeout: const Duration(seconds: 12),
          description: 'pending permission in interactive mode',
        );

        final enableAuto = await _httpJson(
          http,
          'POST',
          '${server.url}api/permissions/policy',
          csrfToken: csrf,
          body: const <String, dynamic>{'autoApprove': true},
        );
        expect(enableAuto['status'], HttpStatus.ok);
        expect(enableAuto['body']['autoApprove'], isTrue);
        expect(enableAuto['body']['permissionPolicy'], equals('allow_once'));
        expect(enableAuto['body']['resolvedCount'], equals(1));

        final turn1Res = await pendingTurn1;
        expect(turn1Res['status'], HttpStatus.ok);

        // Next approval turn while autoApprove=true passes automatically & emits permission_auto_approved
        final wsLenBeforeAuto = wsEvents.length;
        final turn2Res = await _httpJson(
          http,
          'POST',
          '${server.url}api/chat/send',
          csrfToken: csrf,
          body: const <String, dynamic>{
            'targetPersonaId': 'implementer',
            'contextId': 'chat:direct:implementer',
            'message': 'E2E_NEED_APPROVAL second auto',
          },
        );
        expect(turn2Res['status'], HttpStatus.ok);
        expect(
          wsEvents
              .skip(wsLenBeforeAuto)
              .any((e) => e['type'] == 'permission_auto_approved'),
          isTrue,
        );

        // Turn OFF auto-approve -> next approval MUST pause again (no allow_always cache leak!)
        final disableAuto = await _httpJson(
          http,
          'POST',
          '${server.url}api/permissions/policy',
          csrfToken: csrf,
          body: const <String, dynamic>{'autoApprove': false},
        );
        expect(disableAuto['status'], HttpStatus.ok);
        expect(disableAuto['body']['autoApprove'], isFalse);

        final pendingTurn3 = _httpJson(
          http,
          'POST',
          '${server.url}api/chat/send',
          csrfToken: csrf,
          body: const <String, dynamic>{
            'targetPersonaId': 'implementer',
            'contextId': 'chat:direct:implementer',
            'message': 'E2E_NEED_APPROVAL third manual',
          },
        );

        final reqId3 = await _pollUntil<String>(
          () async {
            final st = await _httpJson(
              http,
              'GET',
              '${server.url}api/state',
              csrfToken: csrf,
            );
            final pending = (st['body']['pendingPermissions'] as List?) ?? const [];
            if (pending.isEmpty) return null;
            return (pending.first as Map)['requestId']?.toString();
          },
          description: 'manual permission wait after turning auto-approve OFF',
        );

        final respond3 = await _httpJson(
          http,
          'POST',
          '${server.url}api/permissions/respond',
          csrfToken: csrf,
          body: <String, dynamic>{
            'requestId': reqId3,
            'optionId': 'allow_once',
          },
        );
        expect(respond3['status'], HttpStatus.ok);
        expect((await pendingTurn3)['status'], HttpStatus.ok);

        // (e) REQ-05: Group chat silent tool call + speaking_state + _meta['fm_agent_os/tool']
        final wsLenBeforeGroup = wsEvents.length;
        final groupRes = await _httpJson(
          http,
          'POST',
          '${server.url}api/chat/group/send',
          csrfToken: csrf,
          body: const <String, dynamic>{
            'message': '@implementer E2E_GROUP_SILENT_TOOL please inspect README',
            'defaultResponderPersonaId': 'implementer',
            'maxBotTurns': 2,
          },
        );
        expect(groupRes['status'], HttpStatus.ok);

        await _pollUntil<bool>(
          () async {
            final slice = wsEvents.skip(wsLenBeforeGroup);
            return slice.any((e) =>
                    e['type'] == 'chat_event' &&
                    ((e['eventKind'] == 'speaking_state' &&
                            e['activity'] == 'idle') ||
                        e['eventKind'] == 'group_round_finished'))
                ? true
                : null;
          },
          timeout: const Duration(seconds: 10),
          description: 'group chat idle/finished WS event',
        );

        final groupWs = wsEvents.skip(wsLenBeforeGroup).toList();
        expect(
          groupWs.any((e) =>
              e['type'] == 'chat_event' &&
              e['eventKind'] == 'speaking_state' &&
              e['activity'] == 'speaking'),
          isTrue,
          reason: 'Expected speaking_state(speaking) chat_event in group WS stream: $groupWs',
        );
        expect(
          groupWs.any((e) =>
              e['type'] == 'chat_event' &&
              ((e['eventKind'] == 'speaking_state' && e['activity'] == 'idle') ||
                  e['eventKind'] == 'group_round_finished')),
          isTrue,
          reason: 'Expected speaking_state(idle) clear chat_event in group WS stream',
        );
        expect(
          groupWs.any((e) {
            if (e['type'] != 'session_update') return false;
            final params = e['params'];
            final upd = params is Map ? params['update'] : e['update'];
            if (upd is! Map || upd['sessionUpdate'] != 'tool_call') return false;
            final meta = upd['_meta'];
            if (meta is! Map) return false;
            final toolMeta = meta['fm_agent_os/tool'];
            return toolMeta is Map && toolMeta['syscallName'] == 'sys_read_lines';
          }),
          isTrue,
          reason: 'Expected tool_call with _meta[fm_agent_os/tool] in group WS stream',
        );
        expect(
          groupWs.any((e) {
            if (e['type'] != 'session_update') return false;
            final params = e['params'];
            final upd = params is Map ? params['update'] : e['update'];
            return upd is Map &&
                upd['sessionUpdate'] == 'tool_call_update' &&
                upd['status'] == 'completed';
          }),
          isTrue,
          reason: 'Expected tool_call_update(completed) in group WS stream',
        );

        // (f) REQ-06 + REQ-02 + REQ-07: kanbanMaxStepsPerTurn=2 -> STEP_LIMIT_REACHED -> continueRun -> auto-review done
        recordedCalls.clear();
        final createPause = await _httpJson(
          http,
          'POST',
          '${server.url}api/board/create',
          csrfToken: csrf,
          body: const <String, dynamic>{
            'cardId': 'card_pause',
            'title': 'Step Limit Pause & Auto Review Card',
            'description': 'E2E_PAUSE_CARD',
            'acceptanceCriteria': 'Create pause_artifact.txt and pass review',
            'assigneePersonaId': 'implementer',
            'reviewerPersonaId': 'reviewer',
            'autoStart': true,
          },
        );
        expect(createPause['status'], HttpStatus.ok);

        Map<String, dynamic>? lastObservedPauseCard;
        final pausedCard = await _pollUntil<Map<String, dynamic>>(
          () async {
            final st = await _httpJson(
              http,
              'GET',
              '${server.url}api/state',
              csrfToken: csrf,
            );
            final cards = (st['body']['cards'] as List).cast<Map<dynamic, dynamic>>();
            for (final c in cards) {
              if (c['cardId'] == 'card_pause') {
                lastObservedPauseCard = Map<String, dynamic>.from(c);
                final cardState = c['rawState'] ?? c['state'];
                if (cardState == 'needs_input') {
                  return lastObservedPauseCard;
                }
                if (cardState == 'failed' || cardState == 'done') {
                  throw StateError(
                    'card_pause reached unexpected terminal state: $lastObservedPauseCard; calls=$recordedCalls',
                  );
                }
              }
            }
            return null;
          },
          timeout: const Duration(seconds: 12),
          description:
              'card_pause transitioning to needs_input (last=$lastObservedPauseCard)',
        ).catchError((Object e) {
          throw StateError(
            '$e; lastCard=$lastObservedPauseCard; calls=$recordedCalls',
          );
        });
        expect(
          (pausedCard['pendingInput'] as Map?)?['escalationReason'],
          equals('STEP_LIMIT_REACHED'),
        );
        // Verify implementer profile model was used (not gemma4:12b / cli-model).
        expect(
          recordedCalls.any((c) => c['model'] == 'impl-model'),
          isTrue,
        );
        expect(
          recordedCalls.any((c) => c['model'] == 'gemma4:12b'),
          isFalse,
        );

        // Raise kanbanMaxStepsPerTurn dynamically without restart, then one-click continueRun!
        final rtRaise = await _httpJson(
          http,
          'POST',
          '${server.url}api/settings/runtime',
          csrfToken: csrf,
          body: const <String, dynamic>{'kanbanMaxStepsPerTurn': 12},
        );
        expect(rtRaise['status'], HttpStatus.ok);

        recordedCalls.clear();
        final continueRes = await _httpJson(
          http,
          'POST',
          '${server.url}api/board/answer',
          csrfToken: csrf,
          body: const <String, dynamic>{
            'cardId': 'card_pause',
            'continueRun': true,
          },
        );
        expect(continueRes['status'], HttpStatus.ok);

        final doneCard = await _pollUntil<Map<String, dynamic>>(
          () async {
            final st = await _httpJson(
              http,
              'GET',
              '${server.url}api/state',
              csrfToken: csrf,
            );
            final cards = (st['body']['cards'] as List).cast<Map<dynamic, dynamic>>();
            for (final c in cards) {
              if (c['cardId'] == 'card_pause' &&
                  (c['rawState'] ?? c['state']) == 'done') {
                return Map<String, dynamic>.from(c);
              }
            }
            return null;
          },
          description: 'card_pause completing and auto-reviewing to done',
        );
        expect(
          recordedCalls.any((c) => c['model'] == 'rev-model'),
          isTrue,
          reason: 'Expected reviewer profile model rev-model in $recordedCalls',
        );
        final doneLog =
            (doneCard['discussionLog'] as List).cast<Map<dynamic, dynamic>>();
        expect(
          doneLog.any(
            (e) => e['message'].toString().contains('LGTM from auto review'),
          ),
          isTrue,
        );

        // (g) REQ-07: Auto-review no-transition fallback (discussionLog saved) + manual POST /api/board/review
        final createPendingRev = await _httpJson(
          http,
          'POST',
          '${server.url}api/board/create',
          csrfToken: csrf,
          body: const <String, dynamic>{
            'cardId': 'card_rev_pending',
            'title': 'Auto Review Findings Fallback Card',
            'description': 'E2E_PENDING_REVIEW_CARD',
            'acceptanceCriteria': 'Verify findings persistence and manual rerun',
            'assigneePersonaId': 'implementer',
            'reviewerPersonaId': 'reviewer',
            'autoStart': true,
          },
        );
        expect(createPendingRev['status'], HttpStatus.ok);

        final pendingRevCard = await _pollUntil<Map<String, dynamic>>(
          () async {
            final st = await _httpJson(
              http,
              'GET',
              '${server.url}api/state',
              csrfToken: csrf,
            );
            final cards = (st['body']['cards'] as List).cast<Map<dynamic, dynamic>>();
            for (final c in cards) {
              if (c['cardId'] == 'card_rev_pending' &&
                  c['diagnosticReason'] == 'AUTO_REVIEW_DECISION_PENDING') {
                return Map<String, dynamic>.from(c);
              }
            }
            return null;
          },
          description: 'card_rev_pending reaching AUTO_REVIEW_DECISION_PENDING',
        );
        expect(
          pendingRevCard['rawState'] ?? pendingRevCard['state'],
          equals('review'),
        );
        final pendingLog = (pendingRevCard['discussionLog'] as List)
            .cast<Map<dynamic, dynamic>>();
        expect(
          pendingLog.any(
            (e) => e['message'].toString().contains('Detailed review findings'),
          ),
          isTrue,
        );

        // Trigger manual re-review -> transitions to done
        allowPendingReviewApprove = true;
        final manualReviewRes = await _httpJson(
          http,
          'POST',
          '${server.url}api/board/review',
          csrfToken: csrf,
          body: const <String, dynamic>{
            'cardId': 'card_rev_pending',
            'wait': true,
          },
        );
        expect(manualReviewRes['status'], HttpStatus.ok);
        expect(
          (manualReviewRes['body']['card'] as Map?)?['state'],
          equals('done'),
        );

        // (h) REQ-08: Clean shutdown
        await ws.close();
        await server.shutdown();
        serverClosed = true;
      },
      timeout: const Timeout(Duration(seconds: 120)),
    );
  });
}
