import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_workbench/agent_workbench.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/workbench_test_support.dart';

String _extractCsrfFromHtml(String html) {
  final match = RegExp(
    r'''<meta\s+name="csrf-token"\s+content="([^"]+)"\s*/?>''',
  ).firstMatch(html);
  if (match == null) {
    throw StateError('Missing <meta name="csrf-token"> in HTML');
  }
  return match.group(1)!;
}

Future<Map<String, dynamic>> _httpJson(
  int port,
  String method,
  String path, {
  String? csrfToken,
  Map<String, dynamic>? body,
}) async {
  final res = await loopbackHttpJsonRequest(
    port,
    method,
    path,
    headers: csrfToken != null
        ? <String, String>{'X-CSRF-Token': csrfToken}
        : null,
    jsonBody: body,
  );
  return <String, dynamic>{
    'status': res.status,
    'body': res.json ?? <String, dynamic>{'raw': res.body},
  };
}

String? _extractFirstMatch(RegExp pattern, String text) {
  final m = pattern.firstMatch(text);
  return m?.group(1);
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

  group(
    'WP-6 Real agent_os_daemon x KanbanServer Mainline Integration E2E [D-1822], [REQ-01..REQ-09]',
    () {
      test(
        'batch_create with dependsOn -> 409 UNMET_CARD_DEPENDENCIES -> auto-promote & rebase catch-up -> conflict B-1 & retry_integrate -> Kind: acceptance Finalizer -> auto-archive -> interactive plan_squash -> restart persistence',
        () async {
          final tempRoot = createTempTestDir('fm_wp6_ml_e2e_');
          final botHomeDir = p.join(tempRoot.path, 'bot_home');
          final targetRepoDir = p.join(tempRoot.path, 'target_repo');

          // 1. Initialize Bot Home (Mode C: isolated from target repo) with pre-bootstrapped personas.
          initJjRepoAt(
            botHomeDir,
            initialFiles: const <String, String>{
              'SOUL.md': '# SOUL\nLead Bot\n',
              'AGENTS.md': '# AGENTS\nCoordinate board tasks.\n',
              'MEMORY.md': '# MEMORY\nInitial.\n',
              'WORKSPACE.md': '# Workspace\nBot Home\n',
              'profiles/implementer/SOUL.md': '# SOUL\nImplementer persona.\n',
              'profiles/implementer/AGENTS.md': '# AGENTS\nImplement tasks.\n',
              'profiles/implementer/MEMORY.md': '# MEMORY\nInitial.\n',
              'profiles/reviewer/SOUL.md': '# SOUL\nIndependent Reviewer persona.\n',
              'profiles/reviewer/AGENTS.md': '# AGENTS\nReview tasks independently.\n',
              'profiles/reviewer/MEMORY.md': '# MEMORY\nInitial.\n',
            },
            initialCommit: true,
            initialCommitMessage: 'seed bot home',
          );

          // 2. Initialize target repo with plan_index.md, 90_status.md, and progress/.
          const planDir = 'docs/plan_20261216_e2e';
          initJjRepoAt(
            targetRepoDir,
            initialFiles: const <String, String>{
              'README.md': '# Mainline E2E Repo\n',
              'docs/plan_index.md':
                  '| plan | tier | summary | state | completed | notes |\n'
                      '| --- | --- | --- | --- | --- | --- |\n'
                      '| `plan_20261216_e2e` | Light | Mainline integration E2E | implementing | — | active |\n',
              '$planDir/90_status.md': 'tier: Light\n'
                  'state: ready\n'
                  'worklog: disabled\n\n'
                  '# 90_status.md\n\n'
                  '## REQの実装・受け入れ\n'
                  '| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |\n'
                  '| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |\n'
                  '| REQ-01 | E2E mainline flow | D-01 | 今回実装 | dart test | E1 | WP-1, WP-2 | todo | - | unverified |\n\n'
                  '## 本流統合状態\n'
                  '- **統合状態**: `未統合`\n',
              '$planDir/progress/seed.md': '# Seed progress\nKEEP_UNTOUCHED\n',
            },
            initialCommit: true,
            initialCommitMessage: 'seed target repo',
          );

          // Track assertions inside deterministic LLM turns.
          var wp1SawPlanFileAtTurn0 = false;
          var wp2SawPlanFileAtTurn0 = false;
          var accSawAllArtifactsAtTurn0 = false;
          final wp1TurnSteps = <String, int>{};

          final mockOllama = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          final ollamaUrl = 'http://127.0.0.1:${mockOllama.port}/v1';
          addTearDown(() => mockOllama.close(force: true));

          // Helper maps updated after card creation so mock LLM matches card IDs reliably.
          String? planCardId;
          String? wp1CardId;
          String? wp2CardId;
          String? accCardId;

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
            final messages =
                (body['messages'] as List).cast<Map<dynamic, dynamic>>();
            final combinedPrompt = messages
                .map((m) => m['content']?.toString() ?? '')
                .join('\n');
            final hasToolResponse = messages.any((m) => m['role'] == 'tool');
            final toolMessages = messages
                .where((m) => m['role'] == 'tool')
                .map((m) => m['content']?.toString() ?? '')
                .toList(growable: false);

            final reviewMatch = RegExp(
              r'# Independent Review Request:\s*([^\s\r\n]+)',
            ).firstMatch(combinedPrompt);
            final assignMatch = RegExp(
              r'# Assigned Board Card:\s*([^\s\r\n]+)',
            ).firstMatch(combinedPrompt);

            late Map<String, dynamic> replyMsg;
            if (reviewMatch != null) {
              final reviewCardId = reviewMatch.group(1)!;
              if (!hasToolResponse) {
                replyMsg = <String, dynamic>{
                  'role': 'assistant',
                  'content': '',
                  'tool_calls': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'function': <String, dynamic>{
                        'name': 'sys_board_transition',
                        'arguments': <String, dynamic>{
                          'cardId': reviewCardId,
                          'toState': 'done',
                          'comment': 'Verified by independent reviewer.',
                        },
                      },
                    },
                  ],
                };
              } else {
                replyMsg = <String, dynamic>{
                  'role': 'assistant',
                  'content': 'Review completed and approved for $reviewCardId.',
                };
              }
            } else if (assignMatch != null) {
              final cardId = assignMatch.group(1)!;
              if (cardId == planCardId) {
                if (!hasToolResponse) {
                  replyMsg = <String, dynamic>{
                    'role': 'assistant',
                    'content': '',
                    'tool_calls': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'function': <String, dynamic>{
                          'name': 'sys_write_file',
                          'arguments': <String, dynamic>{
                            'path': '/workspace/$planDir/plan_notes.md',
                            'content': '# Plan Notes\nReady for WP-1 & WP-2.\n',
                            'createOnly': true,
                          },
                        },
                      },
                    ],
                  };
                } else {
                  replyMsg = const <String, dynamic>{
                    'role': 'assistant',
                    'content': 'Plan documentation written.',
                  };
                }
              } else if (cardId == wp1CardId) {
                final step = (wp1TurnSteps[cardId] ?? 0) + 1;
                wp1TurnSteps[cardId] = step;
                if (step == 1) {
                  replyMsg = <String, dynamic>{
                    'role': 'assistant',
                    'content': '',
                    'tool_calls': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'function': <String, dynamic>{
                          'name': 'sys_read_lines',
                          'arguments': <String, dynamic>{
                            'path': '/workspace/$planDir/plan_notes.md',
                            'startLine': 1,
                            'endLine': 100,
                          },
                        },
                      },
                    ],
                  };
                } else if (step == 2) {
                  if (toolMessages.isNotEmpty &&
                      toolMessages.last.contains('Ready for WP-1 & WP-2')) {
                    wp1SawPlanFileAtTurn0 = true;
                  }
                  replyMsg = <String, dynamic>{
                    'role': 'assistant',
                    'content': '',
                    'tool_calls': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'function': <String, dynamic>{
                          'name': 'sys_write_file',
                          'arguments': <String, dynamic>{
                            'path': '/workspace/wp1_feature.txt',
                            'content': 'wp1 feature\n',
                            'createOnly': true,
                          },
                        },
                      },
                    ],
                  };
                } else if (step == 3) {
                  replyMsg = <String, dynamic>{
                    'role': 'assistant',
                    'content': '',
                    'tool_calls': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'function': <String, dynamic>{
                          'name': 'sys_write_file',
                          'arguments': <String, dynamic>{
                            'path': '/workspace/shared_conflict.txt',
                            'content': 'from wp1\n',
                            'createOnly': true,
                          },
                        },
                      },
                    ],
                  };
                } else {
                  replyMsg = const <String, dynamic>{
                    'role': 'assistant',
                    'content': 'WP-1 implementation complete.',
                  };
                }
              } else if (cardId == wp2CardId) {
                if (!hasToolResponse) {
                  replyMsg = <String, dynamic>{
                    'role': 'assistant',
                    'content': '',
                    'tool_calls': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'function': <String, dynamic>{
                          'name': 'sys_read_lines',
                          'arguments': <String, dynamic>{
                            'path': '/workspace/$planDir/plan_notes.md',
                            'startLine': 1,
                            'endLine': 100,
                          },
                        },
                      },
                    ],
                  };
                } else if (toolMessages.length == 1) {
                  if (toolMessages.first.contains('Ready for WP-1 & WP-2')) {
                    wp2SawPlanFileAtTurn0 = true;
                  }
                  replyMsg = <String, dynamic>{
                    'role': 'assistant',
                    'content': '',
                    'tool_calls': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'function': <String, dynamic>{
                          'name': 'sys_write_file',
                          'arguments': <String, dynamic>{
                            'path': '/workspace/wp2_feature.txt',
                            'content': 'wp2 feature\n',
                            'createOnly': true,
                          },
                        },
                      },
                    ],
                  };
                } else {
                  replyMsg = const <String, dynamic>{
                    'role': 'assistant',
                    'content': 'WP-2 implementation complete.',
                  };
                }
              } else if (cardId == accCardId) {
                if (!hasToolResponse) {
                  replyMsg = <String, dynamic>{
                    'role': 'assistant',
                    'content': '',
                    'tool_calls': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'function': <String, dynamic>{
                          'name': 'sys_read_lines',
                          'arguments': <String, dynamic>{
                            'path': '/workspace/wp1_feature.txt',
                            'startLine': 1,
                            'endLine': 50,
                          },
                        },
                      },
                      <String, dynamic>{
                        'function': <String, dynamic>{
                          'name': 'sys_read_lines',
                          'arguments': <String, dynamic>{
                            'path': '/workspace/wp2_feature.txt',
                            'startLine': 1,
                            'endLine': 50,
                          },
                        },
                      },
                      <String, dynamic>{
                        'function': <String, dynamic>{
                          'name': 'sys_read_lines',
                          'arguments': <String, dynamic>{
                            'path': '/workspace/shared_conflict.txt',
                            'startLine': 1,
                            'endLine': 50,
                          },
                        },
                      },
                      <String, dynamic>{
                        'function': <String, dynamic>{
                          'name': 'sys_read_lines',
                          'arguments': <String, dynamic>{
                            'path': '/workspace/$planDir/90_status.md',
                            'startLine': 1,
                            'endLine': 100,
                          },
                        },
                      },
                    ],
                  };
                } else if (toolMessages.length == 4) {
                  final combinedTools = toolMessages.join('\n');
                  if (combinedTools.contains('wp1 feature') &&
                      combinedTools.contains('wp2 feature') &&
                      combinedTools.contains('merged wp1 + conflict')) {
                    accSawAllArtifactsAtTurn0 = true;
                  }
                  final sha = _extractFirstMatch(
                    RegExp(r'"sha256"\s*:\s*"([0-9a-f]{64})"'),
                    toolMessages.last,
                  );
                  replyMsg = <String, dynamic>{
                    'role': 'assistant',
                    'content': '',
                    'tool_calls': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'function': <String, dynamic>{
                          'name': 'sys_write_file',
                          'arguments': <String, dynamic>{
                            'path': '/workspace/$planDir/90_status.md',
                            'expectedSha256': ?sha,
                            'content': 'tier: Light\n'
                                'state: accepting\n'
                                'worklog: disabled\n\n'
                                '# 90_status.md\n\n'
                                '## REQの実装・受け入れ\n'
                                '| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |\n'
                                '| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |\n'
                                '| REQ-01 | E2E mainline flow | D-01 | 今回実装 | dart test | E1 | WP-1, WP-2 | implemented | verified | pass |\n\n'
                                '## 本流統合状態\n'
                                '- **統合状態**: `待ち`\n',
                          },
                        },
                      },
                    ],
                  };
                } else {
                  replyMsg = const <String, dynamic>{
                    'role': 'assistant',
                    'content': 'Acceptance verification complete.',
                  };
                }
              } else {
                replyMsg = const <String, dynamic>{
                  'role': 'assistant',
                  'content': 'Task complete.',
                };
              }
            } else {
              replyMsg = const <String, dynamic>{
                'role': 'assistant',
                'content': 'Standing by.',
              };
            }

            req.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType =
                  ContentType('application', 'x-ndjson', charset: 'utf-8')
              ..writeln(
                jsonEncode(<String, dynamic>{
                  'model': body['model'],
                  'message': replyMsg,
                  'done': true,
                  'prompt_eval_count': 40,
                  'eval_count': 12,
                }),
              );
            await req.response.close();
          });

          // --- Boot Server #1 (real agent_os_daemon + KanbanServer) ---
          final bridge1 = await KanbanAcpBridge.spawn(
            executable: Platform.resolvedExecutable,
            arguments: <String>[
              'run',
              daemonScript,
              '--bot-home',
              botHomeDir,
              '--model',
              'local-ollama/gemma4:12b',
              '--ollama-url',
              ollamaUrl,
            ],
            cwd: targetRepoDir,
            botHome: botHomeDir,
            permissionPolicy: 'interactive',
          );
          await bridge1.connect();

          final server1 = await KanbanServer.start(
            bridge: bridge1,
            port: 0,
            out: StringBuffer(),
            err: StringBuffer(),
          );
          var server1Stopped = false;
          addTearDown(() async {
            if (!server1Stopped) {
              await server1.shutdown();
            }
          });

          final htmlReq1 = await HttpClient().getUrl(Uri.parse(server1.url));
          final htmlResp1 = await htmlReq1.close();
          final csrf1 = _extractCsrfFromHtml(
            await utf8.decoder.bind(htmlResp1).join(),
          );

          final wsEvents = <Map<String, dynamic>>[];
          final ws1 = await WebSocket.connect(
            'ws://127.0.0.1:${server1.port}/ws?token=$csrf1',
            headers: <String, dynamic>{
              'Origin': 'http://127.0.0.1:${server1.port}',
            },
          );
          ws1.listen((dynamic raw) {
            if (raw is String) {
              wsEvents.add(Map<String, dynamic>.from(jsonDecode(raw) as Map));
            }
          });

          final initState = await _httpJson(
            server1.port,
            'GET',
            '/api/state',
            csrfToken: csrf1,
          );
          expect(initState['status'], HttpStatus.ok);
          final daemonPid1 = initState['body']['daemonPid'] as int;
          expect(daemonPid1, greaterThan(0));

          // Step 1: CSRF missing rejected with 403; batch_create Plan -> (WP-1, WP-2) -> Acceptance.
          final noCsrfRes = await _httpJson(
            server1.port,
            'POST',
            '/api/board/batch_create',
            body: const <String, dynamic>{'items': <Map<String, dynamic>>[]},
          );
          expect(noCsrfRes['status'], HttpStatus.forbidden);

          final batchRes = await _httpJson(
            server1.port,
            'POST',
            '/api/board/batch_create',
            csrfToken: csrf1,
            body: const <String, dynamic>{
              'autoStartFirst': false,
              'items': <Map<String, dynamic>>[
                <String, dynamic>{
                  'tempId': 'plan',
                  'title': 'E2E Plan Card',
                  'acceptanceCriteria': 'Plan: $planDir | Kind: plan',
                  'assigneePersonaId': 'implementer',
                  'reviewerPersonaId': 'reviewer',
                },
                <String, dynamic>{
                  'tempId': 'wp1',
                  'title': 'E2E WP-1 Card',
                  'acceptanceCriteria': 'Plan: $planDir | Kind: wp',
                  'assigneePersonaId': 'implementer',
                  'reviewerPersonaId': 'reviewer',
                  'dependsOnTempIds': <String>['plan'],
                },
                <String, dynamic>{
                  'tempId': 'wp2',
                  'title': 'E2E WP-2 Card',
                  'acceptanceCriteria': 'Plan: $planDir | Kind: wp',
                  'assigneePersonaId': 'implementer',
                  'reviewerPersonaId': 'reviewer',
                  'dependsOnTempIds': <String>['plan'],
                },
                <String, dynamic>{
                  'tempId': 'acc',
                  'title': 'E2E Acceptance Card',
                  'acceptanceCriteria': 'Plan: $planDir | Kind: acceptance',
                  'assigneePersonaId': 'implementer',
                  'reviewerPersonaId': 'reviewer',
                  'dependsOnTempIds': <String>['wp1', 'wp2'],
                },
              ],
            },
          );
          expect(
            batchRes['status'],
            HttpStatus.ok,
            reason: 'batch_create failed: ${batchRes['body']}',
          );
          final createdCards = (batchRes['body']['cards'] as List)
              .cast<Map<String, dynamic>>();
          expect(createdCards.length, 4);

          planCardId = createdCards
              .firstWhere((c) => c['title'] == 'E2E Plan Card')['cardId'] as String;
          wp1CardId = createdCards
              .firstWhere((c) => c['title'] == 'E2E WP-1 Card')['cardId'] as String;
          wp2CardId = createdCards
              .firstWhere((c) => c['title'] == 'E2E WP-2 Card')['cardId'] as String;
          accCardId = createdCards
              .firstWhere((c) => c['title'] == 'E2E Acceptance Card')['cardId'] as String;

          // Create an intentional conflict card (`card_conflict`) on the initial base
          // BEFORE WP-1 merges `shared_conflict.txt`, edit its workspace via POST /api/cards/edit,
          // stage it at `review`, and add it to Acceptance's `dependsOnCardIds`.
          final createConflictRes = await _httpJson(
            server1.port,
            'POST',
            '/api/board/create',
            csrfToken: csrf1,
            body: const <String, dynamic>{
              'cardId': 'card_conflict',
              'title': 'E2E Intentional Conflict WP',
              'acceptanceCriteria': 'Plan: $planDir | Kind: wp',
              'autoStart': false,
            },
          );
          expect(createConflictRes['status'], HttpStatus.ok);

          final editConflictRes = await _httpJson(
            server1.port,
            'POST',
            '/api/cards/edit',
            csrfToken: csrf1,
            body: const <String, dynamic>{
              'taskId': 'card_conflict',
              'relativePath': 'shared_conflict.txt',
              'content': 'from conflict card\n',
            },
          );
          expect(editConflictRes['status'], HttpStatus.ok);

          expect(
            (await _httpJson(
              server1.port,
              'POST',
              '/api/board/transition',
              csrfToken: csrf1,
              body: const <String, dynamic>{
                'cardId': 'card_conflict',
                'toState': 'ready',
              },
            ))['status'],
            HttpStatus.ok,
          );
          expect(
            (await _httpJson(
              server1.port,
              'POST',
              '/api/board/transition',
              csrfToken: csrf1,
              body: const <String, dynamic>{
                'cardId': 'card_conflict',
                'toState': 'in_progress',
              },
            ))['status'],
            HttpStatus.ok,
          );
          expect(
            (await _httpJson(
              server1.port,
              'POST',
              '/api/board/transition',
              csrfToken: csrf1,
              body: const <String, dynamic>{
                'cardId': 'card_conflict',
                'toState': 'review',
              },
            ))['status'],
            HttpStatus.ok,
          );

          // Update Acceptance dependencies to also wait on `card_conflict`.
          final updAccRes = await _httpJson(
            server1.port,
            'POST',
            '/api/board/update',
            csrfToken: csrf1,
            body: <String, dynamic>{
              'cardId': accCardId,
              'dependsOnCardIds': <String>[wp1CardId, wp2CardId, 'card_conflict'],
            },
          );
          expect(updAccRes['status'], HttpStatus.ok);

          // Step 1b: Transitioning WP-1 to ready while Plan is unmet must fail with 409 UNMET_CARD_DEPENDENCIES!
          final unmetRes = await _httpJson(
            server1.port,
            'POST',
            '/api/board/transition',
            csrfToken: csrf1,
            body: <String, dynamic>{
              'cardId': wp1CardId,
              'toState': 'ready',
            },
          );
          expect(unmetRes['status'], HttpStatus.conflict);
          expect(unmetRes['body']['reason'], equals('UNMET_CARD_DEPENDENCIES'));

          // Step 2: Start Plan card -> auto-promotes WP-1 & WP-2 -> both integrate onto mainline!
          final startPlanRes = await _httpJson(
            server1.port,
            'POST',
            '/api/board/transition',
            csrfToken: csrf1,
            body: <String, dynamic>{
              'cardId': planCardId,
              'toState': 'ready',
            },
          );
          expect(startPlanRes['status'], HttpStatus.ok);

          Future<List<Map<String, dynamic>>> pollUntil(
            bool Function(List<Map<String, dynamic>> cards) predicate, {
            String? failReason,
          }) async {
            late List<Map<String, dynamic>> lastCards;
            for (var i = 0; i < 300; i++) {
              final st = await _httpJson(
                server1.port,
                'GET',
                '/api/state',
                csrfToken: csrf1,
              );
              lastCards = (st['body']['cards'] as List)
                  .cast<Map<String, dynamic>>();
              if (predicate(lastCards)) {
                return lastCards;
              }
              await Future<void>.delayed(const Duration(milliseconds: 100));
            }
            fail('${failReason ?? 'Timed out waiting for board state'}: $lastCards');
          }

          final afterWps = await pollUntil(
            (cards) {
              final pCard = cards.firstWhere((c) => c['cardId'] == planCardId);
              final c1 = cards.firstWhere((c) => c['cardId'] == wp1CardId);
              final c2 = cards.firstWhere((c) => c['cardId'] == wp2CardId);
              return pCard['integrationStatus'] == 'integrated' &&
                  c1['integrationStatus'] == 'integrated' &&
                  c1['workspaceArchived'] == true &&
                  c2['integrationStatus'] == 'integrated' &&
                  c2['workspaceArchived'] == true;
            },
            failReason: 'Plan, WP-1, WP-2 did not integrate & auto-archive',
          );

          // Acceptance must STILL be in backlog because `card_conflict` is not yet integrated!
          final accWaiting = afterWps.firstWhere((c) => c['cardId'] == accCardId);
          expect(accWaiting['state'], equals('backlog'));
          expect(
            (accWaiting['unmetDependencyCardIds'] as List),
            equals(<String>['card_conflict']),
          );

          // Verify WP-1 & WP-2 caught up to Plan's mainline commit before their turn 0!
          expect(wp1SawPlanFileAtTurn0, isTrue);
          expect(wp2SawPlanFileAtTurn0, isTrue);
          expect(
            File(p.join(targetRepoDir, 'wp1_feature.txt')).readAsStringSync(),
            equals('wp1 feature\n'),
          );
          expect(
            File(p.join(targetRepoDir, 'wp2_feature.txt')).readAsStringSync(),
            equals('wp2 feature\n'),
          );

          // Verify zero intermediate non-merge empty commits in mainline history
          // AND verify a 2-parent merge commit was created for parallel WPs!
          final emptyMiddleCheck = mustRunJjSync(
            targetRepoDir,
            const <String>[
              'log',
              '--no-graph',
              '-r',
              '(::@- ~ root()) & empty() & ~merges()',
              '--ignore-working-copy',
              '-T',
              'change_id ++ "\\n"',
            ],
          );
          expect((emptyMiddleCheck.stdout as String).trim(), isEmpty);

          final mergesCheck = mustRunJjSync(
            targetRepoDir,
            const <String>[
              'log',
              '--no-graph',
              '-r',
              '(::@- ~ root()) & merges()',
              '--ignore-working-copy',
              '-T',
              'description.first_line() ++ "\\n"',
            ],
          );
          expect((mergesCheck.stdout as String).trim(), isNotEmpty);

          // Step 3: Approve `card_conflict` -> Pattern B-1 conflict -> mainline untouched -> resolve & retry_integrate!
          final conflictDoneRes = await _httpJson(
            server1.port,
            'POST',
            '/api/board/transition',
            csrfToken: csrf1,
            body: const <String, dynamic>{
              'cardId': 'card_conflict',
              'toState': 'done',
              'actorType': 'human',
            },
          );
          expect(conflictDoneRes['status'], HttpStatus.ok);

          final afterConflict = await pollUntil(
            (cards) {
              final c = cards.firstWhere((c) => c['cardId'] == 'card_conflict');
              return c['state'] == 'conflict' &&
                  c['integrationStatus'] == 'conflict';
            },
            failReason: 'card_conflict did not transition to conflict',
          );
          final conflictCard =
              afterConflict.firstWhere((c) => c['cardId'] == 'card_conflict');
          expect(conflictCard['workspaceArchived'], isFalse);
          expect(conflictCard['hasConflicts'], isTrue);
          expect(
            (conflictCard['conflictedFiles'] as List),
            contains('/workspace/shared_conflict.txt'),
          );
          expect(
            Directory(conflictCard['workspaceRoot'] as String).existsSync(),
            isTrue,
          );

          // Mainline `@` must remain conflict-free and keep WP-1's version!
          expect(
            File(p.join(targetRepoDir, 'shared_conflict.txt')).readAsStringSync(),
            equals('from wp1\n'),
          );
          final mainlineConflictFlag = (mustRunJjSync(
            targetRepoDir,
            const <String>['log', '--no-graph', '-r', '@', '-T', 'conflict'],
          ).stdout as String)
              .trim();
          expect(mainlineConflictFlag, equals('false'));

          // Observe `card_integration_failed` board_event on WS.
          expect(
            wsEvents.any(
              (e) =>
                  e['type'] == 'board_event' &&
                  e['kind'] == 'card_integration_failed' &&
                  e['cardId'] == 'card_conflict',
            ),
            isTrue,
          );

          // Retrying while conflicts remain must fail with 409 CARD_STILL_HAS_CONFLICTS.
          final retryBlocked = await _httpJson(
            server1.port,
            'POST',
            '/api/board/retry_integrate',
            csrfToken: csrf1,
            body: const <String, dynamic>{'cardId': 'card_conflict'},
          );
          expect(retryBlocked['status'], HttpStatus.conflict);
          expect(
            retryBlocked['body']['reason'],
            equals('CARD_STILL_HAS_CONFLICTS'),
          );

          // Resolve conflict inside card_conflict workspace and retry integration!
          final resolveEdit = await _httpJson(
            server1.port,
            'POST',
            '/api/cards/edit',
            csrfToken: csrf1,
            body: const <String, dynamic>{
              'taskId': 'card_conflict',
              'relativePath': 'shared_conflict.txt',
              'content': 'merged wp1 + conflict\n',
            },
          );
          expect(resolveEdit['status'], HttpStatus.ok);

          final retryOk = await _httpJson(
            server1.port,
            'POST',
            '/api/board/retry_integrate',
            csrfToken: csrf1,
            body: const <String, dynamic>{'cardId': 'card_conflict'},
          );
          expect(
            retryOk['status'],
            HttpStatus.ok,
            reason: 'retry_integrate failed: ${retryOk['body']}',
          );

          // Step 4: Acceptance auto-promotes, catches up to merged mainline, completes -> Finalizer closes 90_status.md & plan_index.md & all WS auto-archived!
          final afterFinalizer = await pollUntil(
            (cards) {
              final cConf =
                  cards.firstWhere((c) => c['cardId'] == 'card_conflict');
              final cAcc = cards.firstWhere((c) => c['cardId'] == accCardId);
              return cConf['integrationStatus'] == 'integrated' &&
                  cConf['workspaceArchived'] == true &&
                  cAcc['state'] == 'done' &&
                  cAcc['integrationStatus'] == 'integrated' &&
                  cAcc['finalizerCommitId'] != null &&
                  cAcc['workspaceArchived'] == true;
            },
            failReason: 'Acceptance / Finalizer / auto-archive did not complete',
          );
          expect(afterFinalizer.length, 5);
          expect(accSawAllArtifactsAtTurn0, isTrue);
          expect(
            File(p.join(targetRepoDir, 'shared_conflict.txt')).readAsStringSync(),
            equals('merged wp1 + conflict\n'),
          );

          // Verify 90_status.md, docs/plan_index.md, and progress/seed.md.
          final statusMd =
              File(p.join(targetRepoDir, planDir, '90_status.md')).readAsStringSync();
          expect(RegExp(r'^state:\s*done$', multiLine: true).hasMatch(statusMd), isTrue);
          expect(statusMd, contains('- **統合状態**:'));
          expect(statusMd, contains('- **対象 `changeId`**:'));
          expect(statusMd, contains('- **確定 `commitId`**:'));
          expect(statusMd, contains('- **統合手段**:'));
          expect(statusMd, contains('- **統合者**:'));
          expect(statusMd, contains('- **統合後検証結果**:'));

          final planIndexMd =
              File(p.join(targetRepoDir, 'docs', 'plan_index.md')).readAsStringSync();
          expect(
            RegExp(
              r'\|\s*`plan_20261216_e2e`\s*\|\s*Light\s*\|\s*Mainline integration E2E\s*\|\s*done\s*\|\s*\d{4}-\d{2}-\d{2}\s*\|',
            ).hasMatch(planIndexMd),
            isTrue,
          );
          expect(
            File(p.join(targetRepoDir, planDir, 'progress', 'seed.md'))
                .readAsStringSync(),
            equals('# Seed progress\nKEEP_UNTOUCHED\n'),
          );

          // All card workspaces auto-archived -> jj workspace list has only `default`.
          final wsListOut = (mustRunJjSync(
            targetRepoDir,
            const <String>['workspace', 'list'],
          ).stdout as String)
              .trim()
              .split(RegExp(r'\r?\n'))
              .where((l) => l.trim().isNotEmpty)
              .toList(growable: false);
          expect(wsListOut.length, 1);
          expect(wsListOut.first, matches(RegExp(r'^default(?::|\s*\(current\):)')));

          // Step 5: Interactive ApprovalGate plan_squash via WS permission_requested + POST /api/permissions/respond!
          final wsCountBeforePerm = wsEvents.length;
          final squashFuture = _httpJson(
            server1.port,
            'POST',
            '/api/board/plan_squash',
            csrfToken: csrf1,
            body: const <String, dynamic>{
              'planDir': planDir,
              'message': 'feat(e2e): squashed mainline commit',
            },
          );

          Map<String, dynamic>? squashPermEvent;
          for (var i = 0; i < 100; i++) {
            squashPermEvent = wsEvents
                .skip(wsCountBeforePerm)
                .where((e) => e['type'] == 'permission_requested')
                .firstOrNull;
            if (squashPermEvent != null) break;
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
          expect(
            squashPermEvent,
            isNotNull,
            reason: 'Expected permission_requested for POST /api/board/plan_squash',
          );
          final squashPerm =
              squashPermEvent!['permission'] as Map<String, dynamic>;

          final permApproveRes = await _httpJson(
            server1.port,
            'POST',
            '/api/permissions/respond',
            csrfToken: csrf1,
            body: <String, dynamic>{
              'requestId': squashPerm['requestId'],
              'optionId': 'allow_once',
            },
          );
          expect(permApproveRes['status'], HttpStatus.ok);

          final squashRes = await squashFuture;
          expect(
            squashRes['status'],
            HttpStatus.ok,
            reason: 'plan_squash failed: ${squashRes['body']}',
          );
          final squashedChangeId =
              squashRes['body']['squashedChangeId'] as String;
          final squashedCommitId =
              squashRes['body']['squashedCommitId'] as String;
          expect(squashedChangeId, isNotEmpty);
          expect(squashedCommitId, isNotEmpty);

          // Verify mainline `@` sits directly on top of the single squashed commit!
          final atParentChangeId = (mustRunJjSync(
            targetRepoDir,
            const <String>[
              'log',
              '--no-graph',
              '-r',
              '@-',
              '--ignore-working-copy',
              '-T',
              'change_id.short(12)',
            ],
          ).stdout as String)
              .trim();
          expect(squashedChangeId, startsWith(atParentChangeId));

          final logAfterSquash = (mustRunJjSync(
            targetRepoDir,
            const <String>[
              'log',
              '--no-graph',
              '-r',
              '::@- ~ root()',
              '--ignore-working-copy',
              '-T',
              'description.first_line() ++ "\\n"',
            ],
          ).stdout as String)
              .trim()
              .split(RegExp(r'\r?\n'))
              .where((l) => l.trim().isNotEmpty)
              .toList(growable: false);
          // Seed commit + 1 squashed plan commit = 2 commits total below `@`!
          expect(logAfterSquash.length, equals(2));
          expect(
            logAfterSquash.first,
            equals('feat(e2e): squashed mainline commit'),
          );

          // Archived & squashed card diff still resolves cleanly via POST /api/diff!
          final diffAfterSquash = await _httpJson(
            server1.port,
            'POST',
            '/api/diff',
            csrfToken: csrf1,
            body: <String, dynamic>{'taskId': wp1CardId},
          );
          expect(diffAfterSquash['status'], HttpStatus.ok);
          expect(diffAfterSquash['body']['diff'], contains('wp1_feature.txt'));

          // Step 6: Clean shutdown & restart daemon -> archived done cards retain workspaceArchived=true & squashedCommitId without blocked demotion!
          await ws1.close();
          final shutRes = await _httpJson(
            server1.port,
            'POST',
            '/api/shutdown',
            csrfToken: csrf1,
          );
          expect(shutRes['status'], HttpStatus.ok);
          await server1.done.timeout(const Duration(seconds: 15));
          server1Stopped = true;

          final bridge2 = await KanbanAcpBridge.spawn(
            executable: Platform.resolvedExecutable,
            arguments: <String>[
              'run',
              daemonScript,
              '--bot-home',
              botHomeDir,
              '--model',
              'local-ollama/gemma4:12b',
              '--ollama-url',
              ollamaUrl,
            ],
            cwd: targetRepoDir,
            botHome: botHomeDir,
            permissionPolicy: 'interactive',
          );
          await bridge2.connect();
          final server2 = await KanbanServer.start(
            bridge: bridge2,
            port: 0,
            out: StringBuffer(),
            err: StringBuffer(),
          );
          addTearDown(() => server2.shutdown());

          final htmlReq2 = await HttpClient().getUrl(Uri.parse(server2.url));
          final csrf2 = _extractCsrfFromHtml(
            await utf8.decoder.bind(await htmlReq2.close()).join(),
          );
          final stateAfterRestart = await _httpJson(
            server2.port,
            'GET',
            '/api/state',
            csrfToken: csrf2,
          );
          expect(stateAfterRestart['status'], HttpStatus.ok);
          final daemonPid2 = stateAfterRestart['body']['daemonPid'] as int;
          expect(daemonPid2, isNot(equals(daemonPid1)));

          final restoredCards = (stateAfterRestart['body']['cards'] as List)
              .cast<Map<String, dynamic>>();
          expect(restoredCards.length, 5);
          for (final c in restoredCards) {
            expect(c['state'], equals('done'), reason: 'card=${c['cardId']}');
            expect(c['workspaceArchived'], isTrue);
            expect(c['squashedCommitId'], equals(squashedCommitId));
            expect(c['squashedChangeId'], equals(squashedChangeId));
          }

          // No card workspace was recreated on restore.
          final wsListAfterRestart = (mustRunJjSync(
            targetRepoDir,
            const <String>['workspace', 'list'],
          ).stdout as String)
              .trim()
              .split(RegExp(r'\r?\n'))
              .where((l) => l.trim().isNotEmpty)
              .toList(growable: false);
          expect(wsListAfterRestart.length, 1);
          expect(wsListAfterRestart.first, matches(RegExp(r'^default(?::|\s*\(current\):)')));
        },
        timeout: const Timeout(Duration(seconds: 90)),
      );
    },
  );
}
