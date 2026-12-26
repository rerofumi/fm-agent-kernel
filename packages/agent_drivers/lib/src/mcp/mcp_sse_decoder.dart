import 'dart:async';
import 'dart:convert';

import 'package:agent_kernel/agent_kernel.dart';

import 'mcp_transport.dart';

/// A single WHATWG Server-Sent Event decoded from a Streamable HTTP MCP response ([D-2802]).
class McpSseEvent {
  const McpSseEvent({
    this.event,
    this.id,
    required this.data,
  });

  final String? event;
  final String? id;
  final String data;
}

/// Pure-Dart WHATWG-compliant Server-Sent Events decoder for MCP Streamable HTTP ([D-2802]).
///
/// Unlike [LlmSseDecoder] (which yields on every single `data:` line), this decoder
/// buffers multi-line `data:` fields and dispatches on blank lines (or stream EOF),
/// ignores `:` comments, preserves `event:` and `id:` fields, and enforces a strict
/// cumulative byte limit ([maxBytes], default 4 MiB).
class McpSseDecoder {
  const McpSseDecoder({
    this.maxBytes = defaultMaxBytes,
  });

  static const int defaultMaxBytes = 4 * 1024 * 1024;

  final int maxBytes;

  /// Decodes a raw byte stream into WHATWG [McpSseEvent]s with cumulative byte capping.
  Stream<McpSseEvent> decodeBytes(Stream<List<int>> byteStream) async* {
    final boundedBytes = _capBytes(byteStream, maxBytes);
    final lines = boundedBytes
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter());

    final dataLines = <String>[];
    String? currentEvent;
    String? currentId;

    await for (final line in lines) {
      if (line.isEmpty) {
        if (dataLines.isNotEmpty) {
          yield McpSseEvent(
            event: currentEvent,
            id: currentId,
            data: dataLines.join('\n'),
          );
          dataLines.clear();
          currentEvent = null;
          currentId = null;
        }
        continue;
      }

      if (line.startsWith(':')) {
        // Comment / keep-alive line; ignore per WHATWG SSE specification.
        continue;
      }

      final colonIdx = line.indexOf(':');
      final String field;
      String value;
      if (colonIdx == -1) {
        field = line;
        value = '';
      } else {
        field = line.substring(0, colonIdx);
        value = line.substring(colonIdx + 1);
        if (value.startsWith(' ')) {
          value = value.substring(1);
        }
      }

      switch (field) {
        case 'data':
          dataLines.add(value);
        case 'event':
          currentEvent = value;
        case 'id':
          currentId = value;
        default:
          break;
      }
    }

    if (dataLines.isNotEmpty) {
      yield McpSseEvent(
        event: currentEvent,
        id: currentId,
        data: dataLines.join('\n'),
      );
    }
  }

  static Stream<List<int>> _capBytes(
    Stream<List<int>> source,
    int maxBytes,
  ) async* {
    var totalBytes = 0;
    await for (final chunk in source) {
      totalBytes += chunk.length;
      if (totalBytes > maxBytes) {
        throw McpTransportException(
          code: SyscallErrorCode.eio,
          reason: 'MCP_HTTP_RESPONSE_TOO_LARGE',
          message:
              'MCP HTTP SSE response exceeded maximum allowed size of $maxBytes bytes.',
          recoverable: false,
        );
      }
      yield chunk;
    }
  }
}
