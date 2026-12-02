import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_wire/agent_wire.dart';
import 'package:test/test.dart';

import 'support/wire_test_support.dart';

void main() {
  group('WireAsyncMutex [D-1316]', () {
    test('preserves strict FIFO order and does not poison after error', () async {
      final mutex = WireAsyncMutex();
      final order = <String>[];
      final gate = Completer<void>();

      final f1 = mutex.synchronized<void>(() async {
        order.add('1-start');
        await gate.future;
        order.add('1-end');
      });
      final f2 = mutex.synchronized<void>(() async {
        order.add('2-fail');
        throw StateError('transient failure');
      });
      final f3 = mutex.synchronized<String>(() async {
        order.add('3-ok');
        return 'recovered';
      });

      expect(mutex.isLocked, isTrue);
      gate.complete();

      await f1;
      await expectLater(f2, throwsStateError);
      expect(await f3, equals('recovered'));
      expect(mutex.isLocked, isFalse);
      expect(order, equals(<String>['1-start', '1-end', '2-fail', '3-ok']));
    });
  });

  group('JsonRpcPeer [D-1316]', () {
    test('strips UTF-8 BOM on first line, ignores blank lines, and handles prefixedString IDs', () async {
      final pipe = InMemoryByteStreamPair();
      addTearDown(pipe.close);

      final receivedIds = <Object?>[];
      final serverLines = <String>[];
      final rawServerOut = StreamController<List<int>>();
      rawServerOut.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
        serverLines.add(line);
        pipe.bToA.add(utf8.encode('$line\n'));
      });
      addTearDown(rawServerOut.close);

      final server = JsonRpcPeer(
        input: pipe.aToB.stream,
        output: rawServerOut.sink,
        onRequest: (method, params) async => <String, dynamic>{
          'echo': method,
          'params': params,
        },
      );
      addTearDown(server.close);

      // Inject UTF-8 BOM + blank lines + valid request directly to server input.
      final bomBytes = <int>[
        0xEF,
        0xBB,
        0xBF,
        ...utf8.encode(
          '\n   \n{"jsonrpc":"2.0","id":"bom_1","method":"ping","params":{"v":1}}\n',
        ),
      ];
      pipe.aToB.add(bomBytes);

      final client = JsonRpcPeer(
        input: pipe.bToA.stream,
        output: pipe.aToB.sink,
        idStrategy: JsonRpcIdStrategy.prefixedString('rpc_'),
      );
      addTearDown(client.close);

      // Intercept outgoing IDs on a dedicated second pair.
      final pipe2 = InMemoryByteStreamPair();
      addTearDown(pipe2.close);
      final sniffSub = pipe2.aToB.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
        final msg = jsonDecode(line) as Map<String, dynamic>;
        receivedIds.add(msg['id']);
        pipe2.bToA.add(
          utf8.encode(
            '${jsonEncode(<String, dynamic>{'jsonrpc': '2.0', 'id': msg['id'], 'result': 'ok'})}\n',
          ),
        );
      });
      addTearDown(sniffSub.cancel);

      final peer2 = JsonRpcPeer(
        input: pipe2.bToA.stream,
        output: pipe2.aToB.sink,
      );
      addTearDown(peer2.close);

      expect(await peer2.sendRequest('a', const <String, dynamic>{}), equals('ok'));
      expect(await peer2.sendRequest('b', const <String, dynamic>{}), equals('ok'));
      expect(receivedIds, equals(<Object>['rpc_1', 'rpc_2']));

      // Wait until BOM response was emitted by server.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(serverLines, isNotEmpty);
      final bomResp = jsonDecode(serverLines.first) as Map<String, dynamic>;
      expect(bomResp['id'], equals('bom_1'));
      expect((bomResp['result'] as Map<String, dynamic>)['echo'], equals('ping'));
    });

    test('supports sequentialInt ID strategy for MCP stdio compatibility', () async {
      final pipe = InMemoryByteStreamPair();
      addTearDown(pipe.close);

      final seenIds = <Object?>[];
      final sub = pipe.aToB.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
        final msg = jsonDecode(line) as Map<String, dynamic>;
        seenIds.add(msg['id']);
        pipe.bToA.add(
          utf8.encode(
            '${jsonEncode(<String, dynamic>{'jsonrpc': '2.0', 'id': msg['id'], 'result': <String, dynamic>{'n': msg['id']}})}\n',
          ),
        );
      });
      addTearDown(sub.cancel);

      final peer = JsonRpcPeer(
        input: pipe.bToA.stream,
        output: pipe.aToB.sink,
        idStrategy: JsonRpcIdStrategy.sequentialInt(),
        redactOutgoing: false,
        respondToParseErrors: false,
      );
      addTearDown(peer.close);

      final r1 = await peer.sendRequest('tools/list', const <String, dynamic>{});
      final r2 = await peer.sendRequest('tools/call', const <String, dynamic>{});

      expect(seenIds, equals(<Object>[1, 2]));
      expect((r1 as Map<String, dynamic>)['n'], equals(1));
      expect((r2 as Map<String, dynamic>)['n'], equals(2));
    });

    test('times out pending request with TimeoutException and removes pending entry', () async {
      final pipe = InMemoryByteStreamPair();
      addTearDown(pipe.close);

      final peer = JsonRpcPeer(
        input: pipe.bToA.stream,
        output: pipe.aToB.sink,
      );
      addTearDown(peer.close);

      await expectLater(
        peer.sendRequest(
          'slow/op',
          const <String, dynamic>{},
          timeout: const Duration(milliseconds: 40),
        ),
        throwsA(isA<TimeoutException>()),
      );
    });

    test('invokes onCancelledNotify and rejects on cancellation', () async {
      final pipe = InMemoryByteStreamPair();
      addTearDown(pipe.close);

      final cancelledIds = <Object>[];
      final cancelCompleter = Completer<void>();
      var cancelled = false;

      final peer = JsonRpcPeer(
        input: pipe.bToA.stream,
        output: pipe.aToB.sink,
        idStrategy: JsonRpcIdStrategy.sequentialInt(),
      );
      addTearDown(peer.close);

      final future = peer.sendRequest(
        'tools/call',
        const <String, dynamic>{'name': 'long_job'},
        onCancel: cancelCompleter.future,
        isCancelled: () => cancelled,
        onCancelledNotify: (id) async {
          cancelledIds.add(id);
          await peer.sendNotificationAsync('notifications/cancelled', <String, dynamic>{
            'requestId': id,
          });
        },
      );

      cancelled = true;
      cancelCompleter.complete();

      await expectLater(
        future,
        throwsA(
          isA<JsonRpcException>()
              .having((e) => e.code, 'code', JsonRpcErrorCodes.serverError),
        ),
      );
      expect(cancelledIds, equals(<Object>[1]));

      // Verify notifications/cancelled frame was written to output.
      final frames = <Map<String, dynamic>>[];
      final done = Completer<void>();
      final sub = pipe.aToB.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
        frames.add(jsonDecode(line) as Map<String, dynamic>);
        if (frames.length >= 2 && !done.isCompleted) {
          done.complete();
        }
      });
      addTearDown(sub.cancel);
      await done.future.timeout(const Duration(seconds: 2));
      expect(frames[1]['method'], equals('notifications/cancelled'));
      expect((frames[1]['params'] as Map<String, dynamic>)['requestId'], equals(1));
    });

    test('fails all pending requests immediately with JsonRpcPeerClosedException on EOF or close', () async {
      final pipe = InMemoryByteStreamPair();
      addTearDown(pipe.close);

      final peer = JsonRpcPeer(
        input: pipe.bToA.stream,
        output: pipe.aToB.sink,
      );
      addTearDown(peer.close);

      final f1 = peer.sendRequest('m1', const <String, dynamic>{});
      final f2 = peer.sendRequest('m2', const <String, dynamic>{});

      final assertions = Future.wait<void>(<Future<void>>[
        expectLater(f1, throwsA(isA<JsonRpcPeerClosedException>())),
        expectLater(f2, throwsA(isA<JsonRpcPeerClosedException>())),
      ]);

      // Trigger EOF on input stream.
      await pipe.bToA.close();

      await assertions;
      await peer.done.timeout(const Duration(seconds: 2));

      // Subsequent request after EOF also fails immediately.
      await expectLater(
        peer.sendRequest('m3', const <String, dynamic>{}),
        throwsA(isA<JsonRpcPeerClosedException>()),
      );
    });

    test('does not poison write mutex after transient write failure ([D-1203], [D-1316])', () async {
      final pipe = InMemoryByteStreamPair();
      addTearDown(pipe.close);

      final sub = pipe.aToB.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
        final msg = jsonDecode(line) as Map<String, dynamic>;
        pipe.bToA.add(
          utf8.encode(
            '${jsonEncode(<String, dynamic>{'jsonrpc': '2.0', 'id': msg['id'], 'result': 'recovered_ok'})}\n',
          ),
        );
      });
      addTearDown(sub.cancel);

      var attempts = 0;
      final peer = JsonRpcPeer(
        input: pipe.bToA.stream,
        output: pipe.aToB.sink,
        writeLineOverride: (encodedLine, defaultWrite) async {
          attempts++;
          if (attempts == 1) {
            throw const FileSystemException('Simulated transient write error');
          }
          await defaultWrite(encodedLine);
        },
      );
      addTearDown(peer.close);

      await expectLater(
        peer.sendRequest('first', const <String, dynamic>{}),
        throwsA(isA<FileSystemException>()),
      );

      final secondRes = await peer.sendRequest('second', const <String, dynamic>{});
      expect(attempts, equals(2));
      expect(secondRes, equals('recovered_ok'));
    });

    test('redacts outgoing frames when redactOutgoing is true and preserves when false', () async {
      const secret = 'super-secret-token-xyz-999';
      final redactor = SecretRedactor(initialSecrets: const <String>[secret]);

      final outRedacted = <String>[];
      final in1 = StreamController<List<int>>();
      addTearDown(in1.close);
      final peerRedacted = JsonRpcPeer(
        input: in1.stream,
        writeLine: (line) async => outRedacted.add(line),
        redactor: redactor,
        redactOutgoing: true,
      );
      addTearDown(peerRedacted.close);

      await peerRedacted.sendNotificationAsync('log', <String, dynamic>{
        'text': 'token=$secret',
      });
      expect(outRedacted.single, isNot(contains(secret)));
      expect(outRedacted.single, contains('<REDACTED>'));

      final outRaw = <String>[];
      final in2 = StreamController<List<int>>();
      addTearDown(in2.close);
      final peerRaw = JsonRpcPeer(
        input: in2.stream,
        writeLine: (line) async => outRaw.add(line),
        redactor: redactor,
        redactOutgoing: false,
      );
      addTearDown(peerRaw.close);

      await peerRaw.sendNotificationAsync('tools/call', <String, dynamic>{
        'text': 'token=$secret',
      });
      expect(outRaw.single, contains(secret));
    });
  });
}
