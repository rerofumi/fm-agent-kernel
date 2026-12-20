import 'package:agent_runtime/agent_runtime.dart';
import 'package:test/test.dart';

void main() {
  group('SystemEventBus ([D-2401], [D-2402])', () {
    test('accepts JSON-compatible payloads and deep-clones per delivery', () {
      final fixedTime = DateTime.utc(2026, 12, 20, 12, 0, 0);
      final bus = SystemEventBus(clock: () => fixedTime.toLocal());
      final received = <SystemEvent>[];

      bus.subscribe('kernel.test', (event) {
        event.payload['mutated'] = true;
        (event.payload['nested'] as Map<String, dynamic>)['k'] = 'changed';
        (event.payload['list'] as List<dynamic>).add(99);
        received.add(event);
      });
      bus.subscribe('kernel.test', received.add);

      final source = <String, dynamic>{
        'nullVal': null,
        'boolVal': true,
        'intVal': 42,
        'doubleVal': 3.5,
        'stringVal': 'hello',
        'nested': <String, dynamic>{'k': 'orig'},
        'list': <dynamic>[1, 'two', false],
      };

      expect(bus.publishKernel('kernel.test', source), isTrue);
      source['stringVal'] = 'after';

      expect(received, hasLength(2));
      expect(received[0].timestamp.isUtc, isTrue);
      expect(received[0].sourceServiceId, 'kernel');
      expect(received[1].payload['mutated'], isNull);
      expect((received[1].payload['nested'] as Map<String, dynamic>)['k'], 'orig');
      expect(received[1].payload['list'], <dynamic>[1, 'two', false]);
      expect(received[1].payload['stringVal'], 'hello');

      final json = received[1].toJson();
      expect(json['topic'], 'kernel.test');
      expect(json['sourceServiceId'], 'kernel');
      expect(json['timestamp'], fixedTime.toIso8601String());
    });

    test('rejects non-JSON-compatible payloads with ArgumentError', () {
      final bus = SystemEventBus();

      expect(
        () => bus.publishKernel('kernel.test', <String, dynamic>{'x': double.nan}),
        throwsArgumentError,
      );
      expect(
        () => bus.publishKernel(
          'kernel.test',
          <String, dynamic>{'x': double.infinity},
        ),
        throwsArgumentError,
      );
      expect(
        () => bus.publishKernel(
          'kernel.test',
          <String, dynamic>{'x': double.negativeInfinity},
        ),
        throwsArgumentError,
      );
      expect(
        () => bus.publishKernel('kernel.test', <String, dynamic>{'x': Object()}),
        throwsArgumentError,
      );
      expect(
        () => bus.publishKernel('kernel.test', <String, dynamic>{'x': () {}}),
        throwsArgumentError,
      );
      expect(
        () => bus.publishKernel(
          'kernel.test',
          <String, dynamic>{
            'badMap': <int, String>{1: 'one'},
          },
        ),
        throwsArgumentError,
      );
    });

    test('enforces topic ownership across kernel and scoped services', () {
      final bus = SystemEventBus();

      expect(() => bus.scopeFor('kernel'), throwsArgumentError);
      expect(() => bus.scopeFor('Invalid-Id'), throwsArgumentError);
      expect(() => bus.scopeFor('a'), throwsArgumentError);

      expect(
        () => bus.publishKernel('kanban.card_created', const <String, dynamic>{}),
        throwsArgumentError,
      );
      expect(
        () => bus.publishKernel('kernel.', const <String, dynamic>{}),
        throwsArgumentError,
      );

      final kanbanScope = bus.scopeFor('kanban');
      expect(
        () => kanbanScope.publish('kernel.turn.completed', const <String, dynamic>{}),
        throwsArgumentError,
      );
      expect(
        () => kanbanScope.publish(
          'shared_board.board_updated',
          const <String, dynamic>{},
        ),
        throwsArgumentError,
      );

      final seen = <SystemEvent>[];
      bus.subscribe('kanban.*', seen.add);
      expect(
        kanbanScope.publish('kanban.card_created', <String, dynamic>{'id': 'c1'}),
        isTrue,
      );
      expect(seen, hasLength(1));
      expect(seen.single.sourceServiceId, 'kanban');
      expect(seen.single.topic, 'kanban.card_created');
    });

    test('matches exact, prefix wildcard, and global wildcard; rejects invalid patterns', () {
      final bus = SystemEventBus();
      final exact = <String>[];
      final prefix = <String>[];
      final all = <String>[];

      bus.subscribe('kanban.card_created', (e) => exact.add(e.topic));
      bus.subscribe('kanban.*', (e) => prefix.add(e.topic));
      bus.subscribe('*', (e) => all.add(e.topic));

      expect(() => bus.subscribe('', (_) {}), throwsArgumentError);
      expect(() => bus.subscribe('kanban.', (_) {}), throwsArgumentError);
      expect(() => bus.subscribe('UPPER.case', (_) {}), throwsArgumentError);
      expect(() => bus.subscribe('no_dot', (_) {}), throwsArgumentError);

      final kanban = bus.scopeFor('kanban');
      kanban.publish('kanban.card_created', const <String, dynamic>{});
      kanban.publish('kanban.card_updated', const <String, dynamic>{});
      bus.publishKernel('kernel.turn.completed', const <String, dynamic>{});

      expect(exact, <String>['kanban.card_created']);
      expect(prefix, <String>['kanban.card_created', 'kanban.card_updated']);
      expect(
        all,
        <String>[
          'kanban.card_created',
          'kanban.card_updated',
          'kernel.turn.completed',
        ],
      );
    });

    test('delivers synchronously in FIFO order', () {
      final bus = SystemEventBus();
      final log = <String>[];

      bus.subscribe('kernel.*', (e) => log.add('s1:${e.payload['seq']}'));
      bus.subscribe('kernel.step', (e) => log.add('s2:${e.payload['seq']}'));

      bus.publishKernel('kernel.step', <String, dynamic>{'seq': 1});
      bus.publishKernel('kernel.step', <String, dynamic>{'seq': 2});

      expect(log, <String>['s1:1', 's2:1', 's1:2', 's2:2']);
    });

    test('isolates subscriber errors and logs via onSubscriberError', () {
      final errors = <String>[];
      final bus = SystemEventBus(onSubscriberError: errors.add);
      final received = <String>[];

      bus.subscribe('kernel.evt', (_) => throw StateError('boom'));
      bus.subscribe('kernel.evt', (e) => received.add(e.topic));

      expect(bus.publishKernel('kernel.evt', const <String, dynamic>{}), isTrue);
      expect(received, <String>['kernel.evt']);
      expect(errors, hasLength(1));
      expect(errors.single, contains('boom'));
      expect(errors.single, contains('kernel.evt'));
    });

    test('supports cancel() safely during synchronous dispatch', () {
      final bus = SystemEventBus();
      final log = <String>[];
      late SystemEventSubscription sub2;

      bus.subscribe('kernel.evt', (_) {
        log.add('s1');
        sub2.cancel();
      });
      sub2 = bus.subscribe('kernel.evt', (_) => log.add('s2'));
      bus.subscribe('kernel.evt', (_) => log.add('s3'));

      bus.publishKernel('kernel.evt', const <String, dynamic>{});
      bus.publishKernel('kernel.evt', const <String, dynamic>{});

      expect(sub2.isCancelled, isTrue);
      sub2.cancel(); // idempotent
      expect(log, <String>['s1', 's3', 's1', 's3']);
    });

    test('ScopedEventBus.dispose() cancels only owned subscriptions', () {
      final bus = SystemEventBus();
      final scopeA = bus.scopeFor('observer');
      final scopeB = bus.scopeFor('kanban');
      final seenA = <String>[];
      final seenB = <String>[];

      final subA = scopeA.subscribe('*', (e) => seenA.add(e.topic));
      final subB = scopeB.subscribe('*', (e) => seenB.add(e.topic));

      scopeA.dispose();
      scopeA.dispose(); // idempotent

      expect(scopeA.isDisposed, isTrue);
      expect(subA.isCancelled, isTrue);
      expect(scopeB.isDisposed, isFalse);
      expect(subB.isCancelled, isFalse);
      expect(bus.isDisposed, isFalse);

      expect(scopeA.publish('observer.ping', const <String, dynamic>{}), isFalse);
      final noop = scopeA.subscribe('*', (_) {});
      expect(noop.isCancelled, isTrue);

      expect(scopeB.publish('kanban.card_created', const <String, dynamic>{}), isTrue);
      expect(seenA, isEmpty);
      expect(seenB, <String>['kanban.card_created']);
    });

    test('SystemEventBus.dispose() is idempotent and turns publish/subscribe into no-ops', () async {
      final bus = SystemEventBus();
      final seen = <String>[];
      final sub = bus.subscribe('*', (e) => seen.add(e.topic));

      await bus.dispose();
      await bus.dispose();

      expect(bus.isDisposed, isTrue);
      expect(sub.isCancelled, isTrue);
      expect(bus.publishKernel('kernel.after', const <String, dynamic>{}), isFalse);

      final noop = bus.subscribe('*', (_) {});
      expect(noop.isCancelled, isTrue);
      expect(seen, isEmpty);
    });
  });
}
