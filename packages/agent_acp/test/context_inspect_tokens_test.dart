import 'dart:convert';
import 'dart:io';

import 'package:agent_acp/src/cli/context_inspect_formatter.dart';
import 'package:agent_acp/src/cli/context_inspect_subcommand.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/acp_test_support.dart';

void main() {
  group('ContextInspectFormatter & offline context inspect tokens [D-2311]', () {
    test('formatText prints ~N tok [tools=X, index=Y] for each mounted service', () {
      final formatted = ContextInspectFormatter.formatText(<String, dynamic>{
        'executionRoots': <String, dynamic>{
          'mode': 'mode_b',
          'targetWorkspaceDir': '/bot',
          'agentHomeDir': '/bot',
          'personaId': 'default',
          'personaDir': '/bot',
          'isTargetDerivedFromAgentHome': false,
          'stateRootDir': '/bot',
        },
        'modelResolution': <String, dynamic>{
          'effectiveModel': 'local-ollama/test',
          'selectedLayer': 'cli',
        },
        'slots': const <Object>[],
        'skills': const <String, dynamic>{},
        'cacheEligibility': const <String, dynamic>{},
        'mountedServices': const <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'kanban',
            'version': '1.0.0',
            'commandCounts': <String, int>{
              'direct': 6,
              'discoverable': 1,
              'hidden': 0,
            },
            'estimatedToolSchemaTokens': 405,
            'estimatedServiceIndexTokens': 15,
            'estimatedSegment0Tokens': 420,
            'grantedScopes': <String>['svc:kanban'],
            'grantedRights': <String>['read', 'writeCow'],
          },
          <String, dynamic>{
            'id': 'shared_board',
            'version': '1.0.0',
            'commandCounts': <String, int>{
              'direct': 3,
              'discoverable': 0,
              'hidden': 0,
            },
            'estimatedToolSchemaTokens': 210,
            'estimatedServiceIndexTokens': 0,
            'estimatedSegment0Tokens': 210,
            'grantedScopes': <String>['svc:shared_board'],
            'grantedRights': <String>['read', 'writeCow'],
          },
        ],
      });

      expect(
        formatted,
        contains(
          '  * kanban v1.0.0 (direct=6, discoverable=1, hidden=0, ~420 tok [tools=405, index=15]) scopes=[svc:kanban] rights=[read, writeCow]',
        ),
      );
      expect(
        formatted,
        contains(
          '  * shared_board v1.0.0 (direct=3, discoverable=0, hidden=0, ~210 tok [tools=210, index=0]) scopes=[svc:shared_board] rights=[read, writeCow]',
        ),
      );
    });

    test('offline context inspect respects --profile, --enable-service, --disable-service, --no-kanban', () async {
      final botHome = initTempJjRepo(
        prefix: 'fm_ctx_tok_',
        initialFiles: <String, String>{'SOUL.md': '# Inspect Bot\n'},
        initialCommit: true,
      );

      Future<(int, String, String)> runInspect(List<String> args) async {
        final out = StringBuffer();
        final err = StringBuffer();
        final cmd = ContextInspectSubcommand(out: out, err: err);
        final code = await cmd.run(<String>[
          '--bot-home',
          botHome.path,
          '--model',
          'local-ollama/test-model',
          ...args,
        ]);
        return (code, out.toString(), err.toString());
      }

      // full (JSON)
      final (fullCode, fullJsonStr, fullErr) =
          await runInspect(<String>['--profile', 'full', '--json']);
      expect(fullCode, 0, reason: fullErr);
      final fullJson = jsonDecode(fullJsonStr) as Map<String, dynamic>;
      final fullServices = (fullJson['mountedServices'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(
        fullServices.map((e) => e['id']).toList(),
        equals(<String>[
          'auto_approval',
          'conference',
          'decision',
          'growth',
          'kanban',
          'mcp_hub',
          'observer',
          'shared_board',
          'tool_assist',
          'verification',
        ]),
      );
      var conferenceIndexTokens = 0;
      for (final svc in fullServices) {
        if (svc['id'] == 'observer' ||
            svc['id'] == 'growth' ||
            svc['id'] == 'tool_assist' ||
            svc['id'] == 'auto_approval') {
          expect(svc['estimatedToolSchemaTokens'], 0);
          expect(svc['estimatedServiceIndexTokens'], 0);
          expect(svc['estimatedSegment0Tokens'], 0);
        } else if (svc['id'] == 'verification') {
          expect(
            svc['commandCounts'],
            equals(<String, dynamic>{
              'direct': 0,
              'discoverable': 2,
              'hidden': 0,
            }),
          );
          expect(svc['directTools'], isEmpty);
          expect(
            svc['discoverableCommands'],
            equals(<String>['verification_run', 'verification_status']),
          );
          expect(svc['estimatedToolSchemaTokens'], 0);
          expect(svc['estimatedServiceIndexTokens'], greaterThan(0));
          expect(
            svc['estimatedSegment0Tokens'],
            equals(svc['estimatedServiceIndexTokens']),
          );
          expect(svc['grantedScopes'], equals(<String>['svc:verification']));
          expect(svc['grantedRights'], equals(<String>['read']));
        } else if (svc['id'] == 'decision') {
          // Unconfigured decision model: 0 Segment 0 tokens (tools=0, index=0) and no svc:decision grant ([D-3006], [D-3011]).
          expect(
            svc['commandCounts'],
            equals(<String, dynamic>{
              'direct': 0,
              'discoverable': 2,
              'hidden': 0,
            }),
          );
          expect(svc['directTools'], isEmpty);
          expect(
            svc['discoverableCommands'],
            equals(<String>['evaluate', 'rank']),
          );
          expect(svc['estimatedToolSchemaTokens'], 0);
          expect(svc['estimatedServiceIndexTokens'], 0);
          expect(svc['estimatedSegment0Tokens'], 0);
          expect(svc['grantedScopes'], isEmpty);
          expect(svc['grantedRights'], isEmpty);
        } else if (svc['id'] == 'conference') {
          expect(
            svc['commandCounts'],
            equals(<String, dynamic>{
              'direct': 0,
              'discoverable': 1,
              'hidden': 0,
            }),
          );
          expect(svc['directTools'], isEmpty);
          expect(
            svc['discoverableCommands'],
            equals(<String>['conference_convene']),
          );
          expect(svc['estimatedToolSchemaTokens'], 0);
          expect(svc['estimatedServiceIndexTokens'], greaterThan(0));
          expect(
            svc['estimatedSegment0Tokens'],
            equals(svc['estimatedServiceIndexTokens']),
          );
          expect(svc['grantedScopes'], equals(<String>['svc:conference']));
          expect(svc['grantedRights'], equals(<String>['read']));
          conferenceIndexTokens = svc['estimatedServiceIndexTokens'] as int;
        } else if (svc['id'] == 'mcp_hub') {
          expect(
            svc['commandCounts'],
            equals(<String, dynamic>{
              'direct': 0,
              'discoverable': 4,
              'hidden': 0,
            }),
          );
          expect(svc['directTools'], isEmpty);
          expect(
            svc['discoverableCommands'],
            equals(<String>[
              'call_tool',
              'describe_tool',
              'list_servers',
              'search_tools',
            ]),
          );
          expect(svc['estimatedToolSchemaTokens'], 0);
          expect(svc['estimatedServiceIndexTokens'], greaterThan(0));
          expect(
            svc['estimatedSegment0Tokens'],
            equals(svc['estimatedServiceIndexTokens']),
          );
          expect(svc['grantedScopes'], equals(<String>['svc:mcp_hub']));
          expect(
            svc['grantedRights'],
            equals(<String>['mcpCall', 'read']),
          );
        } else {
          expect(svc['estimatedToolSchemaTokens'], greaterThan(0));
        }
        expect(
          svc['estimatedSegment0Tokens'],
          equals(
            (svc['estimatedToolSchemaTokens'] as int) +
                (svc['estimatedServiceIndexTokens'] as int),
          ),
        );
      }

      // coding (JSON) -> 8 services (no growth/conference); Segment 0 total excludes conference index row
      final (codingCode, codingJsonStr, codingErr) =
          await runInspect(<String>['--profile', 'coding', '--json']);
      expect(codingCode, 0, reason: codingErr);
      final codingJson = jsonDecode(codingJsonStr) as Map<String, dynamic>;
      final codingServices = (codingJson['mountedServices'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(
        codingServices.map((e) => e['id']).toList(),
        equals(<String>[
          'auto_approval',
          'decision',
          'kanban',
          'mcp_hub',
          'observer',
          'shared_board',
          'tool_assist',
          'verification',
        ]),
      );
      final fullSeg0Total = fullServices.fold<int>(
        0,
        (sum, svc) => sum + (svc['estimatedSegment0Tokens'] as int),
      );
      final codingSeg0Total = codingServices.fold<int>(
        0,
        (sum, svc) => sum + (svc['estimatedSegment0Tokens'] as int),
      );
      expect(fullSeg0Total, equals(codingSeg0Total + conferenceIndexTokens));

      // full (text) contains token breakdown
      final (textCode, textOut, textErr) =
          await runInspect(<String>['--profile', 'full']);
      expect(textCode, 0, reason: textErr);
      expect(textOut, contains('--- Mounted Services (10) ---'));
      expect(
        textOut,
        matches(
          RegExp(r'\* auto_approval v1\.0\.0 .*~0 tok \[tools=0, index=0\]'),
        ),
      );
      expect(
        textOut,
        matches(
          RegExp(r'\* conference v1\.0\.0 .*~\d+ tok \[tools=0, index=\d+\]'),
        ),
      );
      expect(
        textOut,
        matches(RegExp(r'\* decision v1\.0\.0 .*~0 tok \[tools=0, index=0\]')),
      );
      expect(
        textOut,
        matches(RegExp(r'\* growth v1\.0\.0 .*~0 tok \[tools=0, index=0\]')),
      );
      expect(textOut, matches(RegExp(r'\* kanban v1\.0\.0 .*~\d+ tok \[tools=\d+, index=\d+\]')));
      expect(
        textOut,
        matches(
          RegExp(r'\* mcp_hub v1\.0\.0 .*~\d+ tok \[tools=0, index=\d+\]'),
        ),
      );
      expect(
        textOut,
        matches(RegExp(r'\* observer v1\.0\.0 .*~0 tok \[tools=0, index=0\]')),
      );
      expect(
        textOut,
        matches(RegExp(r'\* shared_board v1\.0\.0 .*~\d+ tok \[tools=\d+, index=\d+\]')),
      );
      expect(
        textOut,
        matches(
          RegExp(r'\* tool_assist v1\.0\.0 .*~0 tok \[tools=0, index=0\]'),
        ),
      );
      expect(
        textOut,
        matches(
          RegExp(r'\* verification v1\.0\.0 .*~\d+ tok \[tools=0, index=\d+\]'),
        ),
      );

      // core (text) -> none
      final (coreCode, coreOut, coreErr) =
          await runInspect(<String>['--profile', 'core']);
      expect(coreCode, 0, reason: coreErr);
      expect(coreOut, contains('Mounted Services: none'));

      // --disable-service shared_board -> 9 services
      final (noSbCode, noSbJsonStr, noSbErr) = await runInspect(<String>[
        '--profile',
        'full',
        '--disable-service',
        'shared_board',
        '--json',
      ]);
      expect(noSbCode, 0, reason: noSbErr);
      final noSbJson = jsonDecode(noSbJsonStr) as Map<String, dynamic>;
      expect(
        (noSbJson['mountedServices'] as List<dynamic>)
            .cast<Map<String, dynamic>>()
            .map((e) => e['id'])
            .toList(),
        equals(<String>[
          'auto_approval',
          'conference',
          'decision',
          'growth',
          'kanban',
          'mcp_hub',
          'observer',
          'tool_assist',
          'verification',
        ]),
      );

      // --no-kanban -> 9 services
      final (noKCode, noKJsonStr, noKErr) =
          await runInspect(<String>['--no-kanban', '--json']);
      expect(noKCode, 0, reason: noKErr);
      final noKJson = jsonDecode(noKJsonStr) as Map<String, dynamic>;
      expect(
        (noKJson['mountedServices'] as List<dynamic>)
            .cast<Map<String, dynamic>>()
            .map((e) => e['id'])
            .toList(),
        equals(<String>[
          'auto_approval',
          'conference',
          'decision',
          'growth',
          'mcp_hub',
          'observer',
          'shared_board',
          'tool_assist',
          'verification',
        ]),
      );

      // When .agent_os/models.json configures a valid decision model, decision
      // reports direct=0, discoverable=2, tools=0, index>0 and svc:decision grant ([D-3011]).
      final modelsFile = File(p.join(botHome.path, '.agent_os', 'models.json'));
      modelsFile.parent.createSync(recursive: true);
      modelsFile.writeAsStringSync(
        jsonEncode(<String, dynamic>{
          'decision': 'local-ollama/d3:4b',
        }),
      );
      final (cfgCode, cfgJsonStr, cfgErr) =
          await runInspect(<String>['--profile', 'coding', '--json']);
      expect(cfgCode, 0, reason: cfgErr);
      final cfgJson = jsonDecode(cfgJsonStr) as Map<String, dynamic>;
      final cfgServices = (cfgJson['mountedServices'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final decConfigured =
          cfgServices.singleWhere((e) => e['id'] == 'decision');
      expect(
        decConfigured['commandCounts'],
        equals(<String, dynamic>{
          'direct': 0,
          'discoverable': 2,
          'hidden': 0,
        }),
      );
      expect(decConfigured['estimatedToolSchemaTokens'], 0);
      expect(decConfigured['estimatedServiceIndexTokens'], greaterThan(0));
      expect(
        decConfigured['estimatedSegment0Tokens'],
        equals(decConfigured['estimatedServiceIndexTokens']),
      );
      expect(decConfigured['grantedScopes'], equals(<String>['svc:decision']));
      expect(decConfigured['grantedRights'], equals(<String>['read']));

      // unknown profile / service -> exitCode 64
      final (badProfCode, _, badProfErr) =
          await runInspect(<String>['--profile', 'nope']);
      expect(badProfCode, 64);
      expect(badProfErr, contains('Unknown --profile'));

      final (badSvcCode, _, badSvcErr) =
          await runInspect(<String>['--enable-service', 'nope']);
      expect(badSvcCode, 64);
      expect(badSvcErr, contains('Unknown --enable-service'));
    });
  });
}
