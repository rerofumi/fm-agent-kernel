import 'package:agent_kernel/agent_kernel.dart';
import 'package:test/test.dart';

void main() {
  group('PromptCacheMissMonitor [D-1102]', () {
    const modelA = ModelIdentifier(
      provider: LlmProviderId.openRouter,
      modelName: 'amazon/ergo-1.0',
    );
    const modelB = ModelIdentifier(
      provider: LlmProviderId.openRouter,
      modelName: 'anthropic/claude-sonnet-4',
    );

    LlmUsageTelemetry usage({
      required int promptTokens,
      int? cachedTokens = 0,
      int? cacheWriteTokens,
    }) {
      return LlmUsageTelemetry(
        promptTokens: promptTokens,
        completionTokens: 50,
        cachedTokens: cachedTokens,
        cacheWriteTokens: cacheWriteTokens,
        durationMs: 100,
      );
    }

    test('enforces promptTokens threshold boundary (16383 vs 16384) and consecutive count (2 vs 3)', () {
      final monitor = PromptCacheMissMonitor();

      // 16383 tokens (below threshold) never fires even after 5 steps.
      for (var i = 0; i < 5; i++) {
        final w = monitor.observe(
          sessionId: 's1',
          pid: 1,
          model: modelA,
          usage: usage(promptTokens: 16383, cachedTokens: 0),
        );
        expect(w, isNull);
      }

      // 16384 tokens (at threshold): steps 1 and 2 do not fire; step 3 fires.
      expect(
        monitor.observe(
          sessionId: 's1',
          pid: 1,
          model: modelA,
          usage: usage(promptTokens: 16384, cachedTokens: 0),
        ),
        isNull,
      );
      expect(
        monitor.observe(
          sessionId: 's1',
          pid: 1,
          model: modelA,
          usage: usage(promptTokens: 16384, cachedTokens: 0),
        ),
        isNull,
      );
      final warning = monitor.observe(
        sessionId: 's1',
        pid: 1,
        model: modelA,
        usage: usage(promptTokens: 16384, cachedTokens: 0),
      );
      expect(warning, isNotNull);
      expect(warning!.provider, equals('openrouter'));
      expect(warning.model, equals('amazon/ergo-1.0'));
      expect(warning.promptTokens, equals(16384));
      expect(warning.consecutiveMisses, equals(3));
      expect(warning.minPromptTokensThreshold, equals(16384));
      expect(warning.consecutiveThreshold, equals(3));
      expect(warning.cacheWriteTokens, isNull);

      final json = warning.toJson();
      expect(json['code'], equals('CONSECUTIVE_PROMPT_CACHE_MISS'));
      expect(json['consecutiveMisses'], equals(3));
      expect(json.containsKey('cacheWriteTokens'), isFalse);
      expect(
        json['message'],
        equals(
          'Prompt cache miss streak (3 consecutive steps with 0 cached tokens at 16384 prompt tokens >= 16384) on openrouter/amazon/ergo-1.0.',
        ),
      );
    });

    test('counts cacheWriteTokens > 0 misses (Anthropic/Bedrock) while avoiding false positive on normal 1-step warmup', () {
      final monitor = PromptCacheMissMonitor();

      // Normal warmup: step 1 writes cache (cached=0), step 2 hits cache -> no warning.
      expect(
        monitor.observe(
          sessionId: 's_warm',
          pid: 1,
          model: modelA,
          usage: usage(
            promptTokens: 45000,
            cachedTokens: 0,
            cacheWriteTokens: 44996,
          ),
        ),
        isNull,
      );
      expect(
        monitor.observe(
          sessionId: 's_warm',
          pid: 1,
          model: modelA,
          usage: usage(
            promptTokens: 46000,
            cachedTokens: 44996,
            cacheWriteTokens: 1000,
          ),
        ),
        isNull,
      );

      // Broken prefix streak: 3 consecutive steps with cached=0 and cacheWriteTokens > 0 -> fires on step 3.
      for (var i = 1; i <= 2; i++) {
        expect(
          monitor.observe(
            sessionId: 's_broken',
            pid: 1,
            model: modelA,
            usage: usage(
              promptTokens: 45000,
              cachedTokens: 0,
              cacheWriteTokens: 44996,
            ),
          ),
          isNull,
        );
      }
      final w = monitor.observe(
        sessionId: 's_broken',
        pid: 1,
        model: modelA,
        usage: usage(
          promptTokens: 45000,
          cachedTokens: 0,
          cacheWriteTokens: 44996,
        ),
      );
      expect(w, isNotNull);
      expect(w!.consecutiveMisses, equals(3));
      expect(w.cacheWriteTokens, equals(44996));
      expect(w.toJson()['cacheWriteTokens'], equals(44996));
    });

    test('throttles repeat notifications to 3, 8, 13 (defaultRepeatInterval = 5)', () {
      final monitor = PromptCacheMissMonitor();
      final firedSteps = <int>[];

      for (var step = 1; step <= 14; step++) {
        final w = monitor.observe(
          sessionId: 's_repeat',
          pid: 1,
          model: modelA,
          usage: usage(promptTokens: 30000, cachedTokens: 0),
        );
        if (w != null) {
          firedSteps.add(step);
          expect(w.consecutiveMisses, equals(step));
        }
      }
      expect(firedSteps, equals(<int>[3, 8, 13]));
    });

    test('resets counter on cache hit recovery, model switch, null/negative cachedTokens (RV-004), and small context', () {
      final monitor = PromptCacheMissMonitor();

      // 1) Recovery reset: 2 misses -> 1 hit -> 2 misses -> no fire; 3rd miss fires.
      for (var i = 0; i < 2; i++) {
        expect(
          monitor.observe(
            sessionId: 's_rec',
            pid: 1,
            model: modelA,
            usage: usage(promptTokens: 20000, cachedTokens: 0),
          ),
          isNull,
        );
      }
      expect(
        monitor.observe(
          sessionId: 's_rec',
          pid: 1,
          model: modelA,
          usage: usage(promptTokens: 20000, cachedTokens: 15000),
        ),
        isNull,
      );
      for (var i = 0; i < 2; i++) {
        expect(
          monitor.observe(
            sessionId: 's_rec',
            pid: 1,
            model: modelA,
            usage: usage(promptTokens: 20000, cachedTokens: 0),
          ),
          isNull,
        );
      }
      final wRec = monitor.observe(
        sessionId: 's_rec',
        pid: 1,
        model: modelA,
        usage: usage(promptTokens: 20000, cachedTokens: 0),
      );
      expect(wRec?.consecutiveMisses, equals(3));

      // 2) Model switch reset: 2 misses on modelA -> switch to modelB -> 2 misses -> no fire.
      for (var i = 0; i < 2; i++) {
        monitor.observe(
          sessionId: 's_sw',
          pid: 1,
          model: modelA,
          usage: usage(promptTokens: 20000, cachedTokens: 0),
        );
      }
      for (var i = 0; i < 2; i++) {
        expect(
          monitor.observe(
            sessionId: 's_sw',
            pid: 1,
            model: modelB,
            usage: usage(promptTokens: 20000, cachedTokens: 0),
          ),
          isNull,
        );
      }

      // 3) cachedTokens == null resets and never fires.
      for (var i = 0; i < 2; i++) {
        monitor.observe(
          sessionId: 's_null',
          pid: 1,
          model: modelA,
          usage: usage(promptTokens: 20000, cachedTokens: 0),
        );
      }
      expect(
        monitor.observe(
          sessionId: 's_null',
          pid: 1,
          model: modelA,
          usage: usage(promptTokens: 20000, cachedTokens: null),
        ),
        isNull,
      );
      for (var i = 0; i < 2; i++) {
        expect(
          monitor.observe(
            sessionId: 's_null',
            pid: 1,
            model: modelA,
            usage: usage(promptTokens: 20000, cachedTokens: 0),
          ),
          isNull,
        );
      }

      // 4) cachedTokens < 0 (RV-004 anomaly) resets and never fires.
      for (var i = 0; i < 2; i++) {
        monitor.observe(
          sessionId: 's_neg',
          pid: 1,
          model: modelA,
          usage: usage(promptTokens: 20000, cachedTokens: 0),
        );
      }
      expect(
        monitor.observe(
          sessionId: 's_neg',
          pid: 1,
          model: modelA,
          usage: usage(promptTokens: 20000, cachedTokens: -5),
        ),
        isNull,
      );
      for (var i = 0; i < 2; i++) {
        expect(
          monitor.observe(
            sessionId: 's_neg',
            pid: 1,
            model: modelA,
            usage: usage(promptTokens: 20000, cachedTokens: 0),
          ),
          isNull,
        );
      }

      // 5) Small context resets streak.
      for (var i = 0; i < 2; i++) {
        monitor.observe(
          sessionId: 's_small',
          pid: 1,
          model: modelA,
          usage: usage(promptTokens: 20000, cachedTokens: 0),
        );
      }
      expect(
        monitor.observe(
          sessionId: 's_small',
          pid: 1,
          model: modelA,
          usage: usage(promptTokens: 10000, cachedTokens: 0),
        ),
        isNull,
      );
      for (var i = 0; i < 2; i++) {
        expect(
          monitor.observe(
            sessionId: 's_small',
            pid: 1,
            model: modelA,
            usage: usage(promptTokens: 20000, cachedTokens: 0),
          ),
          isNull,
        );
      }
    });

    test('isolates state across (sessionId, pid) keys', () {
      final monitor = PromptCacheMissMonitor();

      // 2 misses for (s1, pid=1), 2 misses for (s1, pid=2), 2 misses for (s2, pid=1) -> none fires.
      for (var i = 0; i < 2; i++) {
        expect(
          monitor.observe(
            sessionId: 's1',
            pid: 1,
            model: modelA,
            usage: usage(promptTokens: 20000, cachedTokens: 0),
          ),
          isNull,
        );
        expect(
          monitor.observe(
            sessionId: 's1',
            pid: 2,
            model: modelA,
            usage: usage(promptTokens: 20000, cachedTokens: 0),
          ),
          isNull,
        );
        expect(
          monitor.observe(
            sessionId: 's2',
            pid: 1,
            model: modelA,
            usage: usage(promptTokens: 20000, cachedTokens: 0),
          ),
          isNull,
        );
      }

      // 3rd miss on (s1, pid=2) fires only for that key.
      final wPid2 = monitor.observe(
        sessionId: 's1',
        pid: 2,
        model: modelA,
        usage: usage(promptTokens: 20000, cachedTokens: 0),
      );
      expect(wPid2?.consecutiveMisses, equals(3));

      // (s1, pid=1) is still at 2 until its own 3rd miss.
      final wPid1 = monitor.observe(
        sessionId: 's1',
        pid: 1,
        model: modelA,
        usage: usage(promptTokens: 20000, cachedTokens: 0),
      );
      expect(wPid1?.consecutiveMisses, equals(3));
    });
  });
}
