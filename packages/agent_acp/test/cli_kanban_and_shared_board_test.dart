import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_acp/agent_acp.dart';
import 'package:agent_acp/src/cli/cli_kanban_and_board_commands.dart';
import 'package:agent_acp/src/cli/cli_mode_and_session_state.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_wire/agent_wire.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/acp_test_support.dart';

Future<void> _waitForCondition(
  Future<bool> Function() predicate, {
  Duration timeout = const Duration(seconds: 15),
  Duration pollInterval = const Duration(milliseconds: 50),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (await predicate()) {
      return;
    }
    await Future<void>.delayed(pollInterval);
  }
  fail('Condition not met within ${timeout.inMilliseconds}ms.');
}

void _writePersonaProfile(
  Directory botHome,
  String personaId, {
  required String displayName,
}) {
  final dir = Directory(p.join(botHome.path, 'profiles', personaId))
    ..createSync(recursive: true);
  File(p.join(dir.path, 'profile.yaml')).writeAsStringSync(
    'display_name: "$displayName"\n'
    'preferred_model: "local-ollama/test-model"\n',
  );
  File(p.join(dir.path, 'SOUL.md')).writeAsStringSync('# $displayName\n');
}

void main() {
  group('CliKanbanAndBoardCommands /kanban (Mode B & Mode C) [D-1607]', () {
    test(
      'Mode B (botHome == cwd, default persona): create, list, update, transition, show discussionLog, and pre-validation',
      () async {
        final botHome = initTempJjRepo(
          prefix: 'fm_wp3_mode_b_',
          initialFiles: <String, String>{
            'SOUL.md': '# Default Bot Soul\n',
            'notes.txt': 'v1\n',
          },
          initialCommit: true,
        );

        final fakeLlm = ScriptedFakeLlmDriver(
          onChat: (request, cancelToken) {
            return <LlmStreamEvent>[
              makeLlmDoneEvent(
                content: 'Implemented Mode B task cleanly.\nSecond line detail.',
              ),
            ];
          },
        );

        final pair = InMemoryAcpStreamPair();
        final server = AcpServer(
          peer: JsonRpcPeer(input: pair.serverIn, output: pair.serverOut),
          config: AcpServerConfig(
            startupModel: 'local-ollama/test-model',
            defaultAgentHomeDir: botHome.path,
            bootstrapFactory: (cfg) => KernelBootstrap.create(
              cfg.copyWith(
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.localOllama: fakeLlm,
                },
                contextWindowSource: const FixedContextWindowSource(),
              ),
            ),
          ),
        );
        final client = JsonRpcPeer(
          input: pair.clientIn,
          output: pair.clientOut,
          onRequest: (method, params) async {
            if (method == 'session/request_permission') {
              return const <String, dynamic>{
                'outcome': <String, dynamic>{
                  'outcome': 'selected',
                  'optionId': 'allow_once',
                },
              };
            }
            throw JsonRpcException(
              JsonRpcErrorCodes.methodNotFound,
              'Unhandled client request: $method',
            );
          },
        );
        addTearDown(() async {
          await server.dispose();
          await client.close();
          await pair.close();
        });

        final newRes = await client.sendRequest(
          'session/new',
          <String, dynamic>{
            'cwd': botHome.path,
            'mcpServers': const <Object>[],
            '_meta': <String, dynamic>{
              'fm_agent_os/agentHomeDir': botHome.path,
              'fm_agent_os/personaId': 'default',
              'fm_agent_os/contextId': 'chat:direct:default',
            },
          },
        ) as Map<String, dynamic>;

        final state = CliSessionState(
          cliMode: ResolvedCliMode.bot,
          cwd: botHome.path,
          agentHomeDir: botHome.path,
        )..sessionId = newRes['sessionId'] as String;

        Future<(CliLineAction, String)> runCmd(String line) async {
          final out = StringBuffer();
          final handler = CliKanbanAndBoardCommands(
            out: out,
            peer: client,
            state: state,
          );
          final action = await handler.handleKanban(line);
          return (action, out.toString());
        }

        // 1. Create card in Mode B
        final (createAct, createOut) = await runCmd(
          '/kanban create "Mode B Task" --id card_b1 --desc "Fix notes" '
          '--ac "All checks pass" --assignee @default',
        );
        expect(createAct.failed, isFalse, reason: createOut);
        expect(createOut, contains('[Kanban Create] cardId=card_b1'));
        expect(createOut, contains('state=backlog'));
        expect(createOut, contains('assignee=default'));

        // 2. List with state filter + invalid state pre-rejection
        final (listAct, listOut) = await runCmd('/kanban list --state backlog');
        expect(listAct.failed, isFalse, reason: listOut);
        expect(listOut, contains('[Kanban] mode=mode_b cards=1'));
        expect(listOut, contains('card_b1 [backlog]'));

        final (badStateAct, badStateOut) =
            await runCmd('/kanban list --state not_a_real_state');
        expect(badStateAct.failed, isTrue);
        expect(badStateOut, contains('EINVAL: INVALID_CARD_STATE'));

        // 3. Update model & clear back to auto/default
        final (updAct1, updOut1) = await runCmd(
          '/kanban update card_b1 --model local-ollama/test-model --effort high',
        );
        expect(updAct1.failed, isFalse, reason: updOut1);
        expect(updOut1, contains('model=local-ollama/test-model'));

        final (updAct2, updOut2) = await runCmd(
          '/kanban update card_b1 --model default --effort default',
        );
        expect(updAct2.failed, isFalse, reason: updOut2);
        expect(updOut2, contains('model=(auto)'));

        // 4. Transition to ready with multi-line comment -> autonomous run completes to review
        final (transAct, transOut) = await runCmd(
          '/kanban transition card_b1 ready --comment "Kickoff line 1\nKickoff line 2"',
        );
        expect(transAct.failed, isFalse, reason: transOut);
        expect(transOut, contains('[Kanban Transition] cardId=card_b1'));
        expect(transOut, contains('backlog -> ready'));

        await _waitForCondition(() async {
          final res = await client.sendRequest(
            '_fm_agent_os/board_list',
            <String, dynamic>{
              'sessionId': state.sessionId,
              'agentHomeDir': botHome.path,
              'cwd': botHome.path,
            },
          ) as Map<String, dynamic>;
          final cards = (res['cards'] as List<dynamic>)
              .cast<Map<String, dynamic>>();
          final c = cards.firstWhere((e) => e['cardId'] == 'card_b1');
          return c['state'] == 'review' && res['isIdle'] == true;
        });

        // 5. Show card -> full discussionLog preserved chronologically
        final (showAct, showOut) = await runCmd('/kanban show card_b1');
        expect(showAct.failed, isFalse, reason: showOut);
        expect(showOut, contains('[Kanban Card] card_b1 [review]'));
        expect(showOut, contains('discussionLog ('));
        expect(showOut, contains('Kickoff line 1'));
        expect(showOut, contains('Kickoff line 2'));
        expect(showOut, contains('Implementation completed; ready for review.'));
      },
    );

    test(
      'Mode C (botHome != cwd, implementer/reviewer): STEP_LIMIT -> continue -> needs_input -> answer -> review -> show discussionLog, next, and error/SoD cases',
      () async {
        final botHome = initTempJjRepo(
          prefix: 'fm_wp3_mode_c_home_',
          initialFiles: <String, String>{
            'SOUL.md': '# Bot Home Soul\n',
          },
          initialCommit: true,
        );
        _writePersonaProfile(botHome, 'implementer', displayName: 'Impl');
        _writePersonaProfile(botHome, 'reviewer', displayName: 'Rev');

        final targetRepo = initTempJjRepo(
          prefix: 'fm_wp3_mode_c_target_',
          initialFiles: <String, String>{
            'app.txt': 'hello\n',
          },
          initialCommit: true,
        );

        var implCallCount = 0;
        var revCallCount = 0;
        final fakeLlm = ScriptedFakeLlmDriver(
          onChat: (request, cancelToken) {
            final allText =
                request.prompt.messages.map((m) => m.content).join('\n');
            // Reviewer persona call
            if (allText.contains('# Rev') ||
                allText.contains('Automated Code Review')) {
              revCallCount++;
              if (revCallCount == 1) {
                return <LlmStreamEvent>[
                  makeLlmDoneEvent(
                    content: 'Approving card after full check.',
                    toolCalls: <LlmToolCallSpec>[
                      LlmToolCallSpec(
                        id: 'tc_rev_approve',
                        name: 'sys_board_transition',
                        arguments: <String, dynamic>{
                          'cardId': 'card_c1',
                          'toState': 'done',
                          'comment':
                              'Approved after full check.\nAll AC verified.',
                        },
                      ),
                    ],
                  ),
                ];
              }
              return <LlmStreamEvent>[
                makeLlmDoneEvent(
                  content: 'Review complete: Approved after full check.',
                ),
              ];
            }

            // Implementer persona calls (with kanbanMaxStepsPerTurn: 2):
            // Call 1: sys_write_file (records implementer in implementedByPersonaIds)
            // Call 2: sys_read_file -> consumes step 2 -> hits STEP_LIMIT_REACHED
            // Call 3 (after continue): sys_ask_user -> needs_input (USER_QUESTION)
            // Call 4 (after answer): finish cleanly -> transitions to review
            implCallCount++;
            if (implCallCount == 1) {
              return <LlmStreamEvent>[
                makeLlmDoneEvent(
                  content: 'Writing workspace file first.',
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_write_1',
                      name: 'sys_write_file',
                      arguments: <String, dynamic>{
                        'path': '/workspace/feature_c1.txt',
                        'content': 'hello v2\n',
                      },
                    ),
                  ],
                ),
              ];
            }
            if (implCallCount == 2) {
              return <LlmStreamEvent>[
                makeLlmDoneEvent(
                  content: 'Verifying written file.',
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_read_2',
                      name: 'sys_read_file',
                      arguments: <String, dynamic>{
                        'path': '/workspace/feature_c1.txt',
                      },
                    ),
                  ],
                ),
              ];
            }
            if (implCallCount == 3) {
              return <LlmStreamEvent>[
                makeLlmDoneEvent(
                  content: 'Need clarification from human.',
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_ask_1',
                      name: 'sys_request_input',
                      arguments: <String, dynamic>{
                        'question': 'Which output format?',
                        'options': <String>['A', 'B'],
                        'contextSummary':
                            'Need output format before finalizing.',
                      },
                    ),
                  ],
                ),
              ];
            }
            return <LlmStreamEvent>[
              makeLlmDoneEvent(
                content: 'Completed implementation using Option A.',
              ),
            ];
          },
        );

        final pair = InMemoryAcpStreamPair();
        final server = AcpServer(
          peer: JsonRpcPeer(input: pair.serverIn, output: pair.serverOut),
          config: AcpServerConfig(
            startupModel: 'local-ollama/test-model',
            defaultAgentHomeDir: botHome.path,
            maxStepsPerTurn: 2,
            kanbanMaxStepsPerTurn: 2,
            bootstrapFactory: (cfg) => KernelBootstrap.create(
              cfg.copyWith(
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.localOllama: fakeLlm,
                },
                contextWindowSource: const FixedContextWindowSource(),
              ),
            ),
          ),
        );
        final client = JsonRpcPeer(
          input: pair.clientIn,
          output: pair.clientOut,
          onRequest: (method, params) async {
            if (method == 'session/request_permission') {
              return const <String, dynamic>{
                'outcome': <String, dynamic>{
                  'outcome': 'selected',
                  'optionId': 'allow_once',
                },
              };
            }
            throw JsonRpcException(
              JsonRpcErrorCodes.methodNotFound,
              'Unhandled client request: $method',
            );
          },
        );
        addTearDown(() async {
          await server.dispose();
          await client.close();
          await pair.close();
        });

        final newRes = await client.sendRequest(
          'session/new',
          <String, dynamic>{
            'cwd': targetRepo.path,
            'mcpServers': const <Object>[],
            '_meta': <String, dynamic>{
              'fm_agent_os/agentHomeDir': botHome.path,
              'fm_agent_os/personaId': 'default',
              'fm_agent_os/contextId': 'chat:direct:default',
            },
          },
        ) as Map<String, dynamic>;

        final state = CliSessionState(
          cliMode: ResolvedCliMode.bot,
          cwd: targetRepo.path,
          agentHomeDir: botHome.path,
        )..sessionId = newRes['sessionId'] as String;

        Future<(CliLineAction, String)> runCmd(String line) async {
          final out = StringBuffer();
          final handler = CliKanbanAndBoardCommands(
            out: out,
            peer: client,
            state: state,
          );
          final action = await handler.handleKanban(line);
          return (action, out.toString());
        }

        // Create card_c1 in Mode C with implementer (reviewer assigned later via /kanban review)
        final (c1Act, c1Out) = await runCmd(
          '/kanban create "Mode C Feature" --id card_c1 '
          '--assignee @implementer',
        );
        expect(c1Act.failed, isFalse, reason: c1Out);
        expect(c1Out, contains('assignee=implementer'));
        expect(c1Out, contains('reviewer=(none)'));

        final (listAct, listOut) = await runCmd('/kanban list --cwd-only');
        expect(listAct.failed, isFalse, reason: listOut);
        expect(listOut, contains('[Kanban] mode=mode_c cards=1'));

        // Transition to ready -> hits STEP_LIMIT_REACHED (needs_input)
        final (trAct, trOut) = await runCmd('/kanban transition card_c1 ready');
        expect(trAct.failed, isFalse, reason: trOut);

        await _waitForCondition(() async {
          final res = await client.sendRequest(
            '_fm_agent_os/board_list',
            <String, dynamic>{
              'sessionId': state.sessionId,
              'agentHomeDir': botHome.path,
              'cwd': targetRepo.path,
            },
          ) as Map<String, dynamic>;
          final cards = (res['cards'] as List<dynamic>)
              .cast<Map<String, dynamic>>();
          final c = cards.firstWhere((e) => e['cardId'] == 'card_c1');
          return c['state'] == 'needs_input' && res['isIdle'] == true;
        });

        final (showStepAct, showStepOut) = await runCmd('/kanban show card_c1');
        expect(showStepAct.failed, isFalse, reason: showStepOut);
        expect(showStepOut, contains('escalationReason: STEP_LIMIT_REACHED'));
        expect(showStepOut, contains('implementedBy: implementer'),
            reason: showStepOut);

        // Continue after step limit -> hits sys_ask_user (USER_QUESTION)
        final (contAct, contOut) = await runCmd(
          '/kanban continue card_c1 --text "Continue step" --wait',
        );
        expect(contAct.failed, isFalse, reason: contOut);
        expect(contOut, contains('[Kanban Continue] cardId=card_c1'));
        expect(contOut, contains('state=needs_input'));
        expect(contOut, contains('waited=true'));

        // Answer needs_input -> finishes implementation -> transitions to review
        final (ansAct, ansOut) = await runCmd(
          '/kanban answer card_c1 "Use option A" --option A --wait',
        );
        expect(ansAct.failed, isFalse, reason: ansOut);
        expect(ansOut, contains('[Kanban Answer] cardId=card_c1'));
        expect(ansOut, contains('waited=true'));

        await _waitForCondition(() async {
          final res = await client.sendRequest(
            '_fm_agent_os/board_list',
            <String, dynamic>{
              'sessionId': state.sessionId,
              'agentHomeDir': botHome.path,
              'cwd': targetRepo.path,
            },
          ) as Map<String, dynamic>;
          final cards = (res['cards'] as List<dynamic>)
              .cast<Map<String, dynamic>>();
          final c = cards.firstWhere((e) => e['cardId'] == 'card_c1');
          return c['state'] == 'review' && res['isIdle'] == true;
        });

        // Segregation-of-Duties violation: implementer attempts self-approval review -> done
        final (sodAct, sodOut) = await runCmd(
          '/kanban transition card_c1 done --actor-type bot --actor-persona implementer',
        );
        expect(sodAct.failed, isTrue, reason: sodOut);
        expect(sodOut, contains('[Kanban Error]'));
        expect(sodOut, contains('EPERM'));
        expect(sodOut, contains('SEGREGATION_OF_DUTIES_VIOLATION'));

        // Run automated review via /kanban review --wait -> done
        final (revAct, revOut) = await runCmd(
          '/kanban review card_c1 --reviewer @reviewer --wait',
        );
        expect(revAct.failed, isFalse, reason: revOut);
        expect(revOut, contains('[Kanban Review] cardId=card_c1'));
        expect(revOut, contains('state=done'));
        expect(revOut, contains('waited=true'));

        // /kanban show outputs full chronological discussionLog including review comment
        final (showDoneAct, showDoneOut) = await runCmd('/kanban show card_c1');
        expect(showDoneAct.failed, isFalse, reason: showDoneOut);
        expect(showDoneOut, contains('[Kanban Card] card_c1 [done]'));
        expect(showDoneOut, contains('Approved after full check.'));
        expect(showDoneOut, contains('All AC verified.'));

        // /kanban next dispatches another ready card
        final (c2Act, c2Out) = await runCmd(
          '/kanban create "Next Ready Task" --id card_c2 --assignee @implementer',
        );
        expect(c2Act.failed, isFalse, reason: c2Out);
        // Move card_c2 to ready while keeping it queued or test /kanban next
        final (tr2Act, _) = await runCmd('/kanban transition card_c2 ready');
        expect(tr2Act.failed, isFalse);

        // Error cases: non-existent cardId, non-existent persona, invalid state
        final (noCardShowAct, noCardShowOut) =
            await runCmd('/kanban show does_not_exist');
        expect(noCardShowAct.failed, isTrue);
        expect(noCardShowOut, contains('ENOENT: CARD_NOT_FOUND'));

        final (noCardTrAct, noCardTrOut) =
            await runCmd('/kanban transition does_not_exist ready');
        expect(noCardTrAct.failed, isTrue);
        expect(noCardTrOut, contains('ENOENT'));

        final (badPersonaAct, badPersonaOut) = await runCmd(
          '/kanban create "Bad Assignee" --assignee @ghost_persona',
        );
        expect(badPersonaAct.failed, isTrue);
        expect(badPersonaOut, contains('PERSONA_NOT_FOUND'));

        final (unclosedAct, unclosedOut) =
            await runCmd('/kanban create "unclosed quote');
        expect(unclosedAct.failed, isTrue);
        expect(unclosedOut, contains('[Kanban Error]'));
      },
    );

    test(
      '/kanban next and duplicate continue ECONFLICT via mock peer + Single mode fail-closed',
      () async {
        final pair = InMemoryAcpStreamPair();
        final serverPeer = JsonRpcPeer(
          input: pair.serverIn,
          output: pair.serverOut,
          onRequest: (method, params) async {
            if (method == '_fm_agent_os/board_transition' &&
                params['dispatchNextReady'] == true) {
              return <String, dynamic>{
                'dispatchedNextReady': true,
                'card': <String, dynamic>{
                  'cardId': 'card_ready_9',
                  'state': 'in_progress',
                  'assigneePersonaId': 'implementer',
                },
              };
            }
            if (method == '_fm_agent_os/board_answer_input' &&
                params['continueRun'] == true) {
              throw const JsonRpcException(
                JsonRpcErrorCodes.serverError,
                'ECONFLICT: CARD_ALREADY_RUNNING: Card is already running.',
                data: <String, dynamic>{
                  'code': 'ECONFLICT',
                  'reason': 'CARD_ALREADY_RUNNING',
                },
              );
            }
            throw JsonRpcException(
              JsonRpcErrorCodes.methodNotFound,
              'Unexpected method: $method',
            );
          },
        );
        final clientPeer = JsonRpcPeer(
          input: pair.clientIn,
          output: pair.clientOut,
        );
        addTearDown(() async {
          await serverPeer.close();
          await clientPeer.close();
          await pair.close();
        });

        final botState = CliSessionState(
          cliMode: ResolvedCliMode.bot,
          cwd: '/repo',
          agentHomeDir: '/bot',
        )..sessionId = 'sess_mock';

        final nextOut = StringBuffer();
        final nextHandler = CliKanbanAndBoardCommands(
          out: nextOut,
          peer: clientPeer,
          state: botState,
        );
        final nextAct = await nextHandler.handleKanban('/kanban next --cwd-only');
        expect(nextAct.failed, isFalse);
        expect(
          nextOut.toString(),
          contains('[Kanban Next] Dispatched cardId=card_ready_9 state=in_progress assignee=implementer'),
        );

        final conflictOut = StringBuffer();
        final conflictHandler = CliKanbanAndBoardCommands(
          out: conflictOut,
          peer: clientPeer,
          state: botState,
        );
        final conflictAct =
            await conflictHandler.handleKanban('/kanban continue card_ready_9');
        expect(conflictAct.failed, isTrue);
        expect(conflictOut.toString(), contains('[Kanban Error]'));
        expect(conflictOut.toString(), contains('ECONFLICT:CARD_ALREADY_RUNNING'));

        // Single mode fail-closed
        final singleState = CliSessionState(
          cliMode: ResolvedCliMode.single,
          cwd: '/repo',
        );
        final singleOut = StringBuffer();
        final singleHandler = CliKanbanAndBoardCommands(
          out: singleOut,
          peer: clientPeer,
          state: singleState,
        );
        final singleAct = await singleHandler.handleKanban('/kanban list');
        expect(singleAct.failed, isTrue);
        expect(singleOut.toString(), contains('Multi-Persona Bot mode'));
      },
    );
  });

  group('CliKanbanAndBoardCommands /board (Roundtrip, D-3, D-2) [D-1608]', () {
    test(
      'roundtrip, safe defaults (mode=append, setActive=false, created), empty append, consecutive serialization, D-3 non-exposure, and error cases against real AcpServer',
      () async {
        final botHome = initTempJjRepo(
          prefix: 'fm_wp3_board_home_',
          initialFiles: <String, String>{
            'SOUL.md': '# Board Bot\n',
          },
          initialCommit: true,
        );
        final workFilesDir = createTempTestDir('fm_wp3_board_files_');

        final pair = InMemoryAcpStreamPair();
        final server = AcpServer(
          peer: JsonRpcPeer(input: pair.serverIn, output: pair.serverOut),
          config: AcpServerConfig(
            startupModel: 'local-ollama/test-model',
            defaultAgentHomeDir: botHome.path,
          ),
        );
        final client = JsonRpcPeer(
          input: pair.clientIn,
          output: pair.clientOut,
          onRequest: (method, params) async {
            if (method == 'session/request_permission') {
              return const <String, dynamic>{
                'outcome': <String, dynamic>{
                  'outcome': 'selected',
                  'optionId': 'allow_once',
                },
              };
            }
            throw JsonRpcException(
              JsonRpcErrorCodes.methodNotFound,
              'Unhandled client request: $method',
            );
          },
        );
        addTearDown(() async {
          await server.dispose();
          await client.close();
          await pair.close();
        });

        final newRes = await client.sendRequest(
          'session/new',
          <String, dynamic>{
            'cwd': botHome.path,
            'mcpServers': const <Object>[],
            '_meta': <String, dynamic>{
              'fm_agent_os/agentHomeDir': botHome.path,
              'fm_agent_os/personaId': 'default',
              'fm_agent_os/contextId': 'chat:direct:default',
            },
          },
        ) as Map<String, dynamic>;

        final state = CliSessionState(
          cliMode: ResolvedCliMode.bot,
          cwd: botHome.path,
          agentHomeDir: botHome.path,
        )..sessionId = newRes['sessionId'] as String;

        Future<(CliLineAction, String)> runBoard(String line) async {
          final out = StringBuffer();
          final handler = CliKanbanAndBoardCommands(
            out: out,
            peer: client,
            state: state,
          );
          final action = await handler.handleBoard(line);
          return (action, out.toString());
        }

        // 1. Initial list
        final (list0Act, list0Out) = await runBoard('/board list');
        expect(list0Act.failed, isFalse, reason: list0Out);
        expect(list0Out, contains('[Shared Board] active=(none) count=0'));

        // Seed an active baseline board so we can verify setActive=false leaves it unchanged
        final baseFile = File(p.join(workFilesDir.path, 'base.md'))
          ..writeAsStringSync('base board body');
        final (baseAct, baseOut) = await runBoard(
          '/board append base_01 --file "${baseFile.path}" --title "Base" --set-active',
        );
        expect(baseAct.failed, isFalse, reason: baseOut);
        expect(baseOut, contains('activeBoardId=base_01'));

        // 2. Append to non-existent memo_01 -> created=true, setActive=false (active remains base_01)
        // Includes Japanese, multiline, leading/trailing spaces, and D-3 secret marker.
        const secretMarker = 'SECRET_BOARD_BODY_MARKER_9941';
        const part1 = '  先頭スペース付き日本語行\n$secretMarker\n末尾スペース付き  ';
        final f1 = File(p.join(workFilesDir.path, 'p1.md'))
          ..writeAsStringSync(part1);

        final (app1Act, app1Out) = await runBoard(
          '/board append memo_01 --file "${f1.path}" --title "議事メモ"',
        );
        expect(app1Act.failed, isFalse, reason: app1Out);
        expect(app1Out, contains('[Shared Board Append] boardId=memo_01'));
        expect(app1Out, contains('created=true'));
        expect(app1Out, contains('activeBoardId=base_01'));
        // [D-3] Strictly 0 occurrences of secretMarker in append output
        expect(app1Out, isNot(contains(secretMarker)));

        // 3. Read memo_01 --raw -> exact character-for-character match (no trim, no extra newline)
        final (read1Act, read1Out) = await runBoard('/board read memo_01 --raw');
        expect(read1Act.failed, isFalse);
        expect(read1Out, equals(part1));
        expect(read1Out, contains(secretMarker));

        // 4. Append part2 -> created=false, auto-newline between part1 and part2
        const part2 = '追記パート2\n  インデント行  ';
        final f2 = File(p.join(workFilesDir.path, 'p2.md'))
          ..writeAsStringSync(part2);

        final (app2Act, app2Out) = await runBoard(
          '/board append memo_01 --file "${f2.path}"',
        );
        expect(app2Act.failed, isFalse, reason: app2Out);
        expect(app2Out, contains('created=false'));
        expect(app2Out, isNot(contains(secretMarker)));
        expect(app2Out, isNot(contains('追記パート2')));

        final (read2Act, read2Out) = await runBoard('/board read memo_01 --raw');
        expect(read2Act.failed, isFalse);
        expect(read2Out, equals('$part1\n$part2'));

        // 5. Empty file append -> body unchanged
        final emptyFile = File(p.join(workFilesDir.path, 'empty.md'))
          ..writeAsBytesSync(const <int>[]);
        final (emptyAct, emptyOut) = await runBoard(
          '/board append memo_01 --file "${emptyFile.path}"',
        );
        expect(emptyAct.failed, isFalse, reason: emptyOut);
        expect(emptyOut, contains('created=false'));

        final (readAfterEmptyAct, readAfterEmptyOut) =
            await runBoard('/board read memo_01 --raw');
        expect(readAfterEmptyAct.failed, isFalse);
        expect(readAfterEmptyOut, equals('$part1\n$part2'));

        // 6. Multiple consecutive appends to same daemon -> zero lost writes
        final expectedParts = <String>['$part1\n$part2'];
        for (var i = 1; i <= 4; i++) {
          final chunk = ' 連続追記#$i（日本語） ';
          final f = File(p.join(workFilesDir.path, 'seq_$i.md'))
            ..writeAsStringSync(chunk);
          final (seqAct, seqOut) = await runBoard(
            '/board append memo_01 --file "${f.path}"',
          );
          expect(seqAct.failed, isFalse, reason: seqOut);
          expect(seqOut, isNot(contains(chunk)));
          expectedParts.add(chunk);
        }
        final (readSeqAct, readSeqOut) =
            await runBoard('/board read memo_01 --raw');
        expect(readSeqAct.failed, isFalse);
        expect(readSeqOut, equals(expectedParts.join('\n')));

        // 7. /board active memo_01 -> D-3 non-exposure, then /board active & /board read (omitted ID)
        final (actSetAct, actSetOut) = await runBoard('/board active memo_01');
        expect(actSetAct.failed, isFalse, reason: actSetOut);
        expect(actSetOut, contains('[Shared Board Active] activeBoardId=memo_01'));
        expect(actSetOut, isNot(contains(secretMarker)));

        final (actGetAct, actGetOut) = await runBoard('/board active');
        expect(actGetAct.failed, isFalse, reason: actGetOut);
        expect(actGetOut, contains('[Shared Board Active] activeBoardId=memo_01'));

        final (readActiveAct, readActiveOut) = await runBoard('/board read');
        expect(readActiveAct.failed, isFalse, reason: readActiveOut);
        expect(readActiveOut, contains('[Shared Board Read] boardId=memo_01'));
        expect(readActiveOut, contains('active=true'));
        expect(readActiveOut, contains(secretMarker));
        expect(readActiveOut, contains('[End Shared Board: memo_01]'));

        // 8. Error cases: non-existent ID, invalid ID, missing --file, missing file, invalid UTF-8
        final (noReadAct, noReadOut) = await runBoard('/board read no_such');
        expect(noReadAct.failed, isTrue);
        expect(noReadOut, contains('ENOENT'));

        final (noActAct, noActOut) = await runBoard('/board active no_such');
        expect(noActAct.failed, isTrue);
        expect(noActOut, contains('ENOENT'));

        final (badIdAct, badIdOut) = await runBoard('/board read ../bad');
        expect(badIdAct.failed, isTrue);
        expect(badIdOut, contains('EINVAL'));

        final (noFileFlagAct, noFileFlagOut) =
            await runBoard('/board append memo_01');
        expect(noFileFlagAct.failed, isTrue);
        expect(noFileFlagOut, contains('Usage: /board append'));

        final missingPath = p.join(workFilesDir.path, 'does_not_exist.md');
        final (missingFileAct, missingFileOut) = await runBoard(
          '/board append memo_01 --file "$missingPath"',
        );
        expect(missingFileAct.failed, isTrue);
        expect(missingFileOut, contains('ENOENT: FILE_NOT_FOUND'));

        // Invalid UTF-8 bytes with trailing ASCII secret fragment -> must NOT expose fragment!
        const utf8Fragment = 'UTF8_SECRET_FRAGMENT_8821';
        final badUtf8File = File(p.join(workFilesDir.path, 'bad_utf8.bin'))
          ..writeAsBytesSync(<int>[
            0xFF,
            0xFE,
            0xC3,
            0x28,
            ...utf8.encode(utf8Fragment),
          ]);
        final (badUtf8Act, badUtf8Out) = await runBoard(
          '/board append memo_01 --file "${badUtf8File.path}"',
        );
        expect(badUtf8Act.failed, isTrue);
        expect(badUtf8Out, contains('EINVAL: INVALID_UTF8'));
        expect(badUtf8Out, isNot(contains(utf8Fragment)));
      },
    );

    test(
      '[D-2 & D-3] /board append --timeout-ms 80 returns TIMEOUT: UNKNOWN_OUTCOME with strictly 1 RPC frame sent (0 retries) and 0 body leakage',
      () async {
        final workFilesDir = createTempTestDir('fm_wp3_timeout_');
        const secretBody = 'SECRET_BOARD_BODY_MARKER_9941_TIMEOUT';
        final payloadFile = File(p.join(workFilesDir.path, 'slow.md'))
          ..writeAsStringSync(secretBody);

        var saveRequestCount = 0;
        final pair = InMemoryAcpStreamPair();
        final slowMockServer = JsonRpcPeer(
          input: pair.serverIn,
          output: pair.serverOut,
          onRequest: (method, params) async {
            if (method == '_fm_agent_os/shared_board_save') {
              saveRequestCount++;
              // Delay well beyond --timeout-ms 80
              await Future<void>.delayed(const Duration(milliseconds: 350));
              return <String, dynamic>{
                'activeBoardId': null,
                'created': true,
                'board': <String, dynamic>{
                  'boardId': 'memo_slow',
                  'title': 'Slow',
                  'contentMarkdown': secretBody,
                  'charCount': secretBody.length,
                  'updatedAtUtc': '2026-12-12T00:00:00Z',
                },
              };
            }
            throw JsonRpcException(
              JsonRpcErrorCodes.methodNotFound,
              'Unexpected method: $method',
            );
          },
        );
        final clientPeer = JsonRpcPeer(
          input: pair.clientIn,
          output: pair.clientOut,
        );
        addTearDown(() async {
          await slowMockServer.close();
          await clientPeer.close();
          await pair.close();
        });

        final state = CliSessionState(
          cliMode: ResolvedCliMode.bot,
          cwd: workFilesDir.path,
          agentHomeDir: workFilesDir.path,
        )..sessionId = 'sess_timeout';

        final out = StringBuffer();
        final handler = CliKanbanAndBoardCommands(
          out: out,
          peer: clientPeer,
          state: state,
        );

        final action = await handler.handleBoard(
          '/board append memo_slow --file "${payloadFile.path}" --timeout-ms 80',
        );
        expect(action.failed, isTrue);
        final output = out.toString();
        expect(output, contains('TIMEOUT: UNKNOWN_OUTCOME'));
        expect(output, contains('automatic retry is disabled'));
        expect(output, isNot(contains(secretBody)));

        // Wait briefly to confirm no delayed retry frame is ever sent.
        await Future<void>.delayed(const Duration(milliseconds: 150));
        expect(
          saveRequestCount,
          equals(1),
          reason: 'D-2 forbids any automatic retry after TimeoutException.',
        );
      },
    );
  });
}
