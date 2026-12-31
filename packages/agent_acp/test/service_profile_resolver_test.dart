import 'package:agent_acp/agent_acp.dart';
import 'package:args/args.dart';
import 'package:test/test.dart';

void main() {
  group('ServiceProfileResolver [D-2308], [D-2512], [D-2713], [D-2814], [D-3015], [D-4002]', () {
    test('defaults to full profile with sorted 10 built-in services', () {
      final resolved = ServiceProfileResolver.resolveFromArgs(const <String>[]);
      expect(resolved.profile, ServiceProfile.full);
      expect(
        resolved.enabledServiceIds,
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
      expect(
        resolved.enabledServiceIdSet,
        equals(<String>{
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
        }),
      );
    });

    test('supports full, coding, and core presets including --profile= form', () {
      expect(
        ServiceProfileResolver.resolveFromArgs(<String>['--profile', 'full'])
            .enabledServiceIds,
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
      expect(
        ServiceProfileResolver.resolveFromArgs(<String>['--profile=coding'])
            .profile,
        ServiceProfile.coding,
      );
      expect(
        ServiceProfileResolver.resolveFromArgs(<String>['--profile', 'coding'])
            .enabledServiceIds,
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
      expect(
        ServiceProfileResolver.resolveFromArgs(<String>['--profile=core'])
            .enabledServiceIds,
        isEmpty,
      );
      expect(
        ServiceProfileResolver.resolveFromArgs(<String>[
          '--profile',
          'full',
          '--disable-service',
          'growth',
        ]).enabledServiceIds,
        equals(<String>[
          'auto_approval',
          'conference',
          'decision',
          'kanban',
          'mcp_hub',
          'observer',
          'shared_board',
          'tool_assist',
          'verification',
        ]),
      );
      expect(
        ServiceProfileResolver.resolveFromArgs(<String>[
          '--profile',
          'full',
          '--disable-service',
          'growth',
          '--disable-service',
          'conference',
        ]).enabledServiceIds,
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
      expect(
        ServiceProfileResolver.resolveFromArgs(<String>[
          '--profile',
          'full',
          '--disable-service',
          'decision',
        ]).enabledServiceIds,
        equals(<String>[
          'auto_approval',
          'conference',
          'growth',
          'kanban',
          'mcp_hub',
          'observer',
          'shared_board',
          'tool_assist',
          'verification',
        ]),
      );
      expect(
        ServiceProfileResolver.resolveFromArgs(<String>[
          '--profile',
          'core',
          '--enable-service',
          'growth',
        ]).enabledServiceIds,
        equals(<String>['growth']),
      );
      expect(
        ServiceProfileResolver.resolveFromArgs(<String>[
          '--profile',
          'core',
          '--enable-service',
          'conference',
        ]).enabledServiceIds,
        equals(<String>['conference']),
      );
      expect(
        ServiceProfileResolver.resolveFromArgs(<String>[
          '--profile',
          'core',
          '--enable-service',
          'mcp_hub',
        ]).enabledServiceIds,
        equals(<String>['mcp_hub']),
      );
      expect(
        ServiceProfileResolver.resolveFromArgs(<String>[
          '--profile',
          'core',
          '--enable-service',
          'decision',
        ]).enabledServiceIds,
        equals(<String>['decision']),
      );
      expect(
        ServiceProfileResolver.resolveFromArgs(<String>[
          '--profile',
          'core',
          '--enable-service',
          'tool_assist',
          '--enable-service',
          'auto_approval',
          '--enable-service',
          'verification',
        ]).enabledServiceIds,
        equals(<String>['auto_approval', 'tool_assist', 'verification']),
      );
    });

    test('applies strict left-to-right last-write-wins across flags', () {
      // enable then disable -> removed
      expect(
        ServiceProfileResolver.resolveFromArgs(<String>[
          '--profile',
          'core',
          '--enable-service',
          'kanban',
          '--disable-service',
          'kanban',
        ]).enabledServiceIds,
        isEmpty,
      );

      // enable then disable growth -> removed
      expect(
        ServiceProfileResolver.resolveFromArgs(<String>[
          '--profile',
          'core',
          '--enable-service',
          'growth',
          '--disable-service',
          'growth',
        ]).enabledServiceIds,
        isEmpty,
      );

      // disable then enable -> enabled
      expect(
        ServiceProfileResolver.resolveFromArgs(<String>[
          '--profile',
          'core',
          '--disable-service',
          'shared_board',
          '--enable-service=shared_board',
        ]).enabledServiceIds,
        equals(<String>['shared_board']),
      );

      // enable then disable conference -> removed
      expect(
        ServiceProfileResolver.resolveFromArgs(<String>[
          '--profile',
          'core',
          '--enable-service',
          'conference',
          '--disable-service',
          'conference',
        ]).enabledServiceIds,
        isEmpty,
      );

      // --no-kanban then --enable-service kanban -> kanban re-enabled
      expect(
        ServiceProfileResolver.resolveFromArgs(<String>[
          '--profile',
          'full',
          '--no-kanban',
          '--enable-service',
          'kanban',
        ]).enabledServiceIds,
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

      // enable then disable decision -> removed
      expect(
        ServiceProfileResolver.resolveFromArgs(<String>[
          '--profile',
          'core',
          '--enable-service',
          'decision',
          '--disable-service',
          'decision',
        ]).enabledServiceIds,
        isEmpty,
      );

      // --enable-service kanban then --no-kanban -> kanban removed
      expect(
        ServiceProfileResolver.resolveFromArgs(<String>[
          '--profile',
          'core',
          '--enable-service',
          'kanban',
          '--no-kanban',
        ]).enabledServiceIds,
        isEmpty,
      );
    });

    test('ignores unrelated args and stops scanning after --', () {
      final resolved = ServiceProfileResolver.resolveFromArgs(<String>[
        '--model',
        'local-ollama/test',
        '--profile',
        'core',
        '--enable-service',
        'shared_board',
        '--',
        '--enable-service',
        'kanban',
        '--profile',
        'bogus',
      ]);
      expect(resolved.profile, ServiceProfile.core);
      expect(resolved.enabledServiceIds, equals(<String>['shared_board']));
    });

    test('throws FormatException on unknown profile, unknown ID, empty, or missing value', () {
      expect(
        () => ServiceProfileResolver.resolveFromArgs(<String>[
          '--profile',
          'enterprise',
        ]),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => ServiceProfileResolver.resolveFromArgs(<String>['--profile']),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => ServiceProfileResolver.resolveFromArgs(<String>[
          '--enable-service',
          'unknown_svc',
        ]),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => ServiceProfileResolver.resolveFromArgs(<String>[
          '--disable-service=',
        ]),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => ServiceProfileResolver.resolveFromArgs(<String>[
          '--enable-service',
        ]),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => ServiceProfileResolver.resolveFromArgs(<String>[
          '--disable-service',
        ]),
        throwsA(isA<FormatException>()),
      );
    });

    test('addProfileFlags registers all four flags compatible with ArgParser', () {
      final parser = ArgParser();
      ServiceProfileResolver.addProfileFlags(parser);
      final parsed = parser.parse(<String>[
        '--profile',
        'core',
        '--enable-service',
        'kanban',
        '--disable-service',
        'shared_board',
        '--no-kanban',
      ]);
      expect(parsed.option('profile'), 'core');
      expect(parsed.multiOption('enable-service'), equals(<String>['kanban']));
      expect(
        parsed.multiOption('disable-service'),
        equals(<String>['shared_board']),
      );
      expect(parsed.flag('no-kanban'), isTrue);
    });
  });
}
