import 'dart:async';
import 'dart:io';

/// Immutable JSON-compatible event envelope delivered across Plane 3 [SystemEventBus] ([D-2401]).
final class SystemEvent {
  SystemEvent({
    required this.topic,
    required this.sourceServiceId,
    required DateTime timestamp,
    required Map<String, dynamic> payload,
  })  : timestamp = timestamp.toUtc(),
        payload = _cloneJsonMap(payload);

  /// Dotted event topic (e.g. `'kernel.syscall.audited'`, `'kanban.card_completed'`).
  final String topic;

  /// Originating service id (`'kernel'` or `^[a-z][a-z0-9_]{1,31}$`).
  final String sourceServiceId;

  /// Event timestamp normalized to UTC.
  final DateTime timestamp;

  /// Deep-cloned JSON-compatible payload map isolated per delivery.
  final Map<String, dynamic> payload;

  /// Serializes this event into a JSON-compatible map.
  Map<String, dynamic> toJson() => <String, dynamic>{
        'topic': topic,
        'sourceServiceId': sourceServiceId,
        'timestamp': timestamp.toUtc().toIso8601String(),
        'payload': _cloneJsonMap(payload),
      };
}

/// Callback signature invoked synchronously in FIFO order for matching [SystemEvent]s ([D-2401]).
typedef SystemEventHandler = void Function(SystemEvent event);

/// Cancellable handle returned by [SystemEventBus.subscribe] and [SystemEventPort.subscribe] ([D-2401]).
abstract interface class SystemEventSubscription {
  /// Whether this subscription has been cancelled.
  bool get isCancelled;

  /// Idempotently cancels this subscription so it receives no further events.
  void cancel();
}

/// Service-facing Plane 3 event bus surface exposing scoped publish/subscribe ([D-2401], [D-2402]).
abstract interface class SystemEventPort {
  /// Identifier of the owning service whose `<serviceId>.*` topic namespace may be published.
  String get sourceServiceId;

  /// Whether this port (or its underlying bus) has been disposed.
  bool get isDisposed;

  /// Validates and synchronously publishes [payload] to [topic] under [sourceServiceId].
  ///
  /// Throws [ArgumentError] on topic ownership violation, invalid topic syntax,
  /// or non-JSON-compatible payload values. Returns `false` as a no-op once disposed.
  bool publish(String topic, Map<String, dynamic> payload);

  /// Subscribes [handler] to an exact topic, a `<prefix>.*` wildcard, or `'*'`.
  ///
  /// Throws [ArgumentError] on invalid pattern syntax. Returns an already-cancelled
  /// no-op subscription if this port (or its underlying bus) has been disposed.
  SystemEventSubscription subscribe(
    String topicOrPrefix,
    SystemEventHandler handler,
  );
}

/// Lightweight in-process Plane 3 event bus with JSON validation, topic ownership
/// enforcement, synchronous FIFO delivery, and per-subscriber error isolation ([D-2401]).
final class SystemEventBus {
  SystemEventBus({
    DateTime Function()? clock,
    void Function(String message)? onSubscriberError,
  })  : _clock = clock ?? DateTime.now,
        _onSubscriberError = onSubscriberError ?? _defaultErrorSink;

  /// Canonical topic grammar: `<segment>(.<segment>)+`.
  static final RegExp topicPattern =
      RegExp(r'^[a-z][a-z0-9_]{1,31}(\.[a-z0-9_]+)+$');

  /// Canonical service identifier grammar.
  static final RegExp serviceIdPattern = RegExp(r'^[a-z][a-z0-9_]{1,31}$');

  static final RegExp _prefixPattern =
      RegExp(r'^[a-z][a-z0-9_]{1,31}(\.[a-z0-9_]+)*$');

  static void _defaultErrorSink(String message) {
    stderr.writeln(message);
  }

  final DateTime Function() _clock;
  final void Function(String message) _onSubscriberError;
  final List<_BusSubscription> _subscriptions = <_BusSubscription>[];
  bool _disposed = false;

  /// Whether this bus has been disposed.
  bool get isDisposed => _disposed;

  /// Publishes a `kernel.*` event with `sourceServiceId` fixed to `'kernel'` ([D-2401]).
  ///
  /// Throws [ArgumentError] if [topic] is invalid or does not start with `'kernel.'`,
  /// or if [payload] contains non-JSON-compatible values.
  /// Returns `false` as a no-op once disposed.
  bool publishKernel(String topic, Map<String, dynamic> payload) {
    if (_disposed) {
      return false;
    }
    if (!topicPattern.hasMatch(topic) || !topic.startsWith('kernel.')) {
      throw ArgumentError.value(
        topic,
        'topic',
        'Kernel events must match topicPattern and start with "kernel.".',
      );
    }
    return _publishInternal(
      sourceServiceId: 'kernel',
      topic: topic,
      payload: payload,
    );
  }

  /// Creates a service-scoped [ScopedEventBus] restricted to publishing `<serviceId>.*` ([D-2402]).
  ///
  /// Throws [ArgumentError] if [serviceId] is `'kernel'` or does not match [serviceIdPattern].
  ScopedEventBus scopeFor(String serviceId) {
    if (serviceId == 'kernel' || !serviceIdPattern.hasMatch(serviceId)) {
      throw ArgumentError.value(
        serviceId,
        'serviceId',
        'Service ID must match serviceIdPattern and must not be "kernel".',
      );
    }
    return ScopedEventBus._(this, serviceId);
  }

  /// Subscribes [handler] to an exact topic, `<prefix>.*` wildcard, or `'*'` ([D-2401]).
  SystemEventSubscription subscribe(
    String pattern,
    SystemEventHandler handler,
  ) {
    return _subscribeInternal(pattern, handler);
  }

  /// Idempotently cancels all subscriptions and disables further publishing ([D-2401]).
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    final snapshot = List<_BusSubscription>.of(_subscriptions);
    _subscriptions.clear();
    for (final sub in snapshot) {
      sub._markCancelledSilently();
    }
  }

  SystemEventSubscription _subscribeInternal(
    String pattern,
    SystemEventHandler handler, {
    void Function(_BusSubscription sub)? onCancel,
  }) {
    _validatePattern(pattern);
    if (_disposed) {
      return _NoopSubscription.instance;
    }
    final sub = _BusSubscription(
      bus: this,
      pattern: pattern,
      handler: handler,
      onCancel: onCancel,
    );
    _subscriptions.add(sub);
    return sub;
  }

  void _removeSubscription(_BusSubscription sub) {
    _subscriptions.remove(sub);
  }

  bool _publishInternal({
    required String sourceServiceId,
    required String topic,
    required Map<String, dynamic> payload,
  }) {
    if (_disposed) {
      return false;
    }
    if (!topicPattern.hasMatch(topic)) {
      throw ArgumentError.value(
        topic,
        'topic',
        'Topic must match $topicPattern.',
      );
    }
    // Validate and snapshot once so caller mutations after publish cannot leak.
    final validatedPayload = _validateAndCloneJsonMap(payload, 'payload');
    final timestamp = _clock().toUtc();

    // Snapshot subscriber list for re-entrancy safety during synchronous FIFO delivery.
    final snapshot = List<_BusSubscription>.of(_subscriptions);
    for (final sub in snapshot) {
      if (_disposed) {
        break;
      }
      if (sub.isCancelled || !sub.matches(topic)) {
        continue;
      }
      final event = SystemEvent(
        topic: topic,
        sourceServiceId: sourceServiceId,
        timestamp: timestamp,
        payload: validatedPayload,
      );
      try {
        sub.handler(event);
      } on Object catch (error) {
        _onSubscriberError(
          '[system_event_bus] subscriber error on "$topic": $error',
        );
      }
    }
    return true;
  }

  static void _validatePattern(String pattern) {
    if (pattern == '*') {
      return;
    }
    if (pattern.endsWith('.*')) {
      final prefix = pattern.substring(0, pattern.length - 2);
      if (prefix.isNotEmpty && _prefixPattern.hasMatch(prefix)) {
        return;
      }
      throw ArgumentError.value(
        pattern,
        'pattern',
        'Invalid wildcard topic pattern.',
      );
    }
    if (!topicPattern.hasMatch(pattern)) {
      throw ArgumentError.value(
        pattern,
        'pattern',
        'Pattern must be "*", "<prefix>.*", or a valid topic.',
      );
    }
  }
}

/// Service-scoped [SystemEventPort] enforcing `<sourceServiceId>.*` publish ownership
/// and tracking owned subscriptions for isolated [dispose] ([D-2402]).
final class ScopedEventBus implements SystemEventPort {
  ScopedEventBus._(this._bus, this.sourceServiceId);

  final SystemEventBus _bus;

  @override
  final String sourceServiceId;

  final Set<_BusSubscription> _owned = <_BusSubscription>{};
  bool _disposed = false;

  @override
  bool get isDisposed => _disposed || _bus.isDisposed;

  @override
  bool publish(String topic, Map<String, dynamic> payload) {
    if (isDisposed) {
      return false;
    }
    if (!SystemEventBus.topicPattern.hasMatch(topic) ||
        !topic.startsWith('$sourceServiceId.')) {
      throw ArgumentError.value(
        topic,
        'topic',
        'Service "$sourceServiceId" may only publish "$sourceServiceId.*" topics.',
      );
    }
    return _bus._publishInternal(
      sourceServiceId: sourceServiceId,
      topic: topic,
      payload: payload,
    );
  }

  @override
  SystemEventSubscription subscribe(
    String topicOrPrefix,
    SystemEventHandler handler,
  ) {
    if (isDisposed) {
      return _NoopSubscription.instance;
    }
    final sub = _bus._subscribeInternal(
      topicOrPrefix,
      handler,
      onCancel: _owned.remove,
    );
    if (sub is _BusSubscription) {
      _owned.add(sub);
    }
    return sub;
  }

  /// Idempotently cancels all subscriptions created through this scope without disposing the backing bus.
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    final snapshot = List<_BusSubscription>.of(_owned);
    _owned.clear();
    for (final sub in snapshot) {
      sub.cancel();
    }
  }
}

final class _BusSubscription implements SystemEventSubscription {
  _BusSubscription({
    required this.bus,
    required this.pattern,
    required this.handler,
    this.onCancel,
  }) : _prefix = pattern.endsWith('.*')
            ? pattern.substring(0, pattern.length - 1)
            : null;

  final SystemEventBus bus;
  final String pattern;
  final String? _prefix;
  final SystemEventHandler handler;
  final void Function(_BusSubscription sub)? onCancel;
  bool _cancelled = false;

  @override
  bool get isCancelled => _cancelled;

  bool matches(String topic) {
    if (pattern == '*') {
      return true;
    }
    final prefix = _prefix;
    if (prefix != null) {
      return topic.startsWith(prefix);
    }
    return topic == pattern;
  }

  @override
  void cancel() {
    if (_cancelled) {
      return;
    }
    _cancelled = true;
    bus._removeSubscription(this);
    onCancel?.call(this);
  }

  void _markCancelledSilently() {
    if (_cancelled) {
      return;
    }
    _cancelled = true;
    onCancel?.call(this);
  }
}

final class _NoopSubscription implements SystemEventSubscription {
  const _NoopSubscription._();

  static const _NoopSubscription instance = _NoopSubscription._();

  @override
  bool get isCancelled => true;

  @override
  void cancel() {}
}

Map<String, dynamic> _validateAndCloneJsonMap(
  Map<String, dynamic> source,
  String path,
) {
  final out = <String, dynamic>{};
  source.forEach((key, value) {
    out[key] = _validateAndCloneJsonValue(value, '$path.$key');
  });
  return out;
}

Object? _validateAndCloneJsonValue(Object? value, String path) {
  if (value == null || value is bool || value is String || value is int) {
    return value;
  }
  if (value is double) {
    if (!value.isFinite) {
      throw ArgumentError.value(
        value,
        path,
        'Non-finite double values (NaN / Infinity) are not JSON-compatible.',
      );
    }
    return value;
  }
  if (value is List) {
    final cloned = <dynamic>[];
    for (var i = 0; i < value.length; i++) {
      cloned.add(_validateAndCloneJsonValue(value[i], '$path[$i]'));
    }
    return cloned;
  }
  if (value is Map) {
    final cloned = <String, dynamic>{};
    value.forEach((key, entryValue) {
      if (key is! String) {
        throw ArgumentError.value(
          key,
          path,
          'Map keys must be String for JSON compatibility.',
        );
      }
      cloned[key] = _validateAndCloneJsonValue(entryValue, '$path.$key');
    });
    return cloned;
  }
  throw ArgumentError.value(
    value,
    path,
    'Value of type ${value.runtimeType} is not JSON-compatible.',
  );
}

Map<String, dynamic> _cloneJsonMap(Map<String, dynamic> source) {
  final out = <String, dynamic>{};
  source.forEach((key, value) {
    out[key] = _cloneJsonValue(value);
  });
  return out;
}

Object? _cloneJsonValue(Object? value) {
  if (value is List) {
    return value.map<dynamic>(_cloneJsonValue).toList(growable: true);
  }
  if (value is Map) {
    final out = <String, dynamic>{};
    value.forEach((k, v) {
      out[k as String] = _cloneJsonValue(v);
    });
    return out;
  }
  return value;
}
