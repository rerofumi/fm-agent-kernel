import 'package:agent_wire/agent_wire.dart' show WireAsyncMutex;

export 'package:agent_wire/agent_wire.dart' show WireAsyncMutex;

/// Strict FIFO asynchronous mutex with poison-safe lock release ([D-014], [D-1207], [D-1316]).
typedef AsyncMutex = WireAsyncMutex;
