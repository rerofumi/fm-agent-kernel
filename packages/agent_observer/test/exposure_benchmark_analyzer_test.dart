import 'dart:convert';

import 'package:agent_observer/agent_observer.dart';
import 'package:test/test.dart';

void main() {
  group('ExposureBenchmarkAnalyzer ([D-2410])', () {
    const analyzer = ExposureBenchmarkAnalyzer();

    test('computes deterministic metrics and deltas for direct vs discoverable', () {
      final directLlmLines = <String>[
        jsonEncode(<String, dynamic>{
          'promptTokens': 1200,
          'completionTokens': 100,
          'cachedTokens': 800,
          'cacheHitRate': 0.66,
        }),
        '',
        'not-json-line',
        jsonEncode(<String, dynamic>{
          'promptTokens': 1300,
          'completionTokens': 120,
          'cachedTokens': 1000,
          'cacheHitRate': 0.78,
        }),
      ];
      final directSyscallLines = <String>[
        jsonEncode(<String, dynamic>{
          'syscallName': 'kanban_board_get',
          'ok': true,
        }),
        jsonEncode(<String, dynamic>{
          'syscallName': 'kanban_card_update',
          'ok': false,
          'errorCode': 'INVALID_ARGS',
          'invokedViaAlias': true,
        }),
      ];

      final discoverableLlmLines = <String>[
        jsonEncode(<String, dynamic>{
          'promptTokens': 700,
          'completionTokens': 80,
          'cachedTokens': 420,
          'cacheHitRate': 0.60,
        }),
        jsonEncode(<String, dynamic>{
          'promptTokens': 750,
          'completionTokens': 90,
          'cachedTokens': 450,
          'cacheHitRate': 0.60,
        }),
        jsonEncode(<String, dynamic>{
          'promptTokens': 800,
          'completionTokens': 110,
          'cachedTokens': 480,
          'cacheHitRate': 0.60,
        }),
      ];
      final discoverableSyscallLines = <String>[
        jsonEncode(<String, dynamic>{
          'syscallName': 'sys_service_describe',
          'ok': true,
        }),
        jsonEncode(<String, dynamic>{
          'syscallName': 'sys_service_call',
          'ok': true,
        }),
        jsonEncode(<String, dynamic>{
          'syscallName': 'sys_service_call',
          'ok': true,
        }),
        jsonEncode(<String, dynamic>{
          'syscallName': 'sys_service_call',
          'ok': true,
        }),
      ];

      final direct = analyzer.analyzeJsonLines(
        llmIoLines: directLlmLines,
        syscallLines: directSyscallLines,
        mode: 'direct',
        segment0EstimatedTokens: 900,
        taskSucceeded: true,
      );
      final discoverable = analyzer.analyzeJsonLines(
        llmIoLines: discoverableLlmLines,
        syscallLines: discoverableSyscallLines,
        mode: 'discoverable',
        segment0EstimatedTokens: 320,
        taskSucceeded: true,
      );

      expect(direct.reactSteps, 2);
      expect(direct.promptTokens, 2500);
      expect(direct.completionTokens, 220);
      expect(direct.cachedTokens, 1800);
      expect(direct.avgCacheHitRate, closeTo(0.72, 1e-9));
      expect(direct.syscallTotal, 2);
      expect(direct.invalidArgsCount, 1);
      expect(direct.invalidArgsRate, closeTo(0.5, 1e-9));
      expect(direct.legacyAliasCalls, 1);
      expect(direct.serviceDescribeCalls, 0);
      expect(direct.serviceCallCalls, 0);

      expect(discoverable.reactSteps, 3);
      expect(discoverable.promptTokens, 2250);
      expect(discoverable.completionTokens, 280);
      expect(discoverable.cachedTokens, 1350);
      expect(discoverable.avgCacheHitRate, closeTo(0.60, 1e-9));
      expect(discoverable.syscallTotal, 4);
      expect(discoverable.invalidArgsCount, 0);
      expect(discoverable.invalidArgsRate, 0.0);
      expect(discoverable.serviceDescribeCalls, 1);
      expect(discoverable.serviceCallCalls, 3);
      expect(discoverable.legacyAliasCalls, 0);

      final comparison = analyzer.compare(
        direct: direct,
        discoverable: discoverable,
      );
      expect(comparison.stepDelta, 1);
      expect(comparison.segment0TokenDelta, -580);
      expect(comparison.cacheHitRateDelta, closeTo(-0.12, 1e-9));
      expect(comparison.invalidArgsRateDelta, closeTo(-0.5, 1e-9));

      final jsonRoundTrip =
          jsonDecode(jsonEncode(comparison.toJson())) as Map<String, dynamic>;
      expect(jsonRoundTrip['stepDelta'], 1);
      expect(jsonRoundTrip['segment0TokenDelta'], -580);
    });

    test('handles empty JSONL safely (division-by-zero & null cacheHitRate)', () {
      final emptyDirect = analyzer.analyzeJsonLines(
        llmIoLines: const <String>[],
        syscallLines: const <String>[],
        mode: 'direct',
        segment0EstimatedTokens: 500,
        taskSucceeded: false,
      );
      final emptyDiscoverable = analyzer.analyzeJsonLines(
        llmIoLines: const <String>[],
        syscallLines: const <String>[],
        mode: 'discoverable',
        segment0EstimatedTokens: 200,
        taskSucceeded: false,
      );

      expect(emptyDirect.reactSteps, 0);
      expect(emptyDirect.avgCacheHitRate, isNull);
      expect(emptyDirect.invalidArgsRate, 0.0);

      final comparison = analyzer.compare(
        direct: emptyDirect,
        discoverable: emptyDiscoverable,
      );
      expect(comparison.cacheHitRateDelta, isNull);
      expect(comparison.invalidArgsRateDelta, 0.0);
    });

    test('rejects invalid benchmark mode', () {
      expect(
        () => analyzer.analyzeJsonLines(
          llmIoLines: const <String>[],
          syscallLines: const <String>[],
          mode: 'hidden',
          segment0EstimatedTokens: 0,
          taskSucceeded: false,
        ),
        throwsArgumentError,
      );
    });
  });
}
