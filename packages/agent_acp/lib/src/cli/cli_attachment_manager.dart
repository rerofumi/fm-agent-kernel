import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import 'cli_mode_and_session_state.dart';

/// Manages CLI local image attachments (`/attach`, `/attachments`, `/detach`,
/// `/send`) and send-time Base64 content block assembly ([D-001]..[D-010], [D-1922]).
class CliAttachmentManager {
  const CliAttachmentManager({
    required this.out,
    required this.state,
  });

  final StringSink out;
  final CliSessionState state;

  /// Handles `/attach <path>` ([D-002], [D-003], [D-010]).
  Future<CliLineAction> handleAttach(String trimmed) async {
    final rawArg = trimmed.substring('/attach'.length).trim();
    if (rawArg.isEmpty) {
      out.writeln(
        '[Attach Error] (EINVAL: MISSING_PATH) Usage: /attach <path>',
      );
      return const CliLineAction(failed: true);
    }
    var rawPath = rawArg;
    if (rawPath.length >= 2) {
      final first = rawPath[0];
      final last = rawPath[rawPath.length - 1];
      if (first == last && (first == '"' || first == "'")) {
        rawPath = rawPath.substring(1, rawPath.length - 1);
      }
    }
    if (rawPath.isEmpty ||
        rawPath.contains('"') ||
        rawPath.startsWith("'") ||
        rawPath.endsWith("'")) {
      out.writeln(
        '[Attach Error] (EINVAL: INVALID_PATH) Invalid image path: $rawArg',
      );
      return const CliLineAction(failed: true);
    }
    final resolved = p.normalize(p.absolute(rawPath));
    final maxImages = InlineImageIngestor.maxImagesPerTurn;
    if (state.attachments.length >= maxImages) {
      out.writeln(
        '[Attach Error] (EINVAL: TOO_MANY_IMAGES) At most $maxImages images may be attached per turn (${state.attachments.length} already attached).',
      );
      return const CliLineAction(failed: true);
    }
    if (FileSystemEntity.typeSync(resolved) != FileSystemEntityType.file) {
      out.writeln(
        '[Attach Error] (ENOENT: FILE_NOT_FOUND) Image file does not exist or is not a regular file: $resolved',
      );
      return const CliLineAction(failed: true);
    }
    int byteLength;
    try {
      byteLength = File(resolved).lengthSync();
    } on FileSystemException {
      out.writeln(
        '[Attach Error] (EIO: FILE_UNREADABLE) Cannot read image file: $resolved',
      );
      return const CliLineAction(failed: true);
    }
    if (byteLength == 0) {
      out.writeln(
        '[Attach Error] (EINVAL: EMPTY_FILE) Image file is empty: $resolved',
      );
      return const CliLineAction(failed: true);
    }
    if (byteLength > InlineImageIngestor.maxDecodedBytesPerImage) {
      out.writeln(
        '[Attach Error] (EINVAL: IMAGE_TOO_LARGE) Image is $byteLength bytes; per-image limit is ${InlineImageIngestor.maxDecodedBytesPerImage} bytes.',
      );
      return const CliLineAction(failed: true);
    }
    final ext = _attachmentExtension(resolved);
    final mimeType = _attachmentMimeForExtension(ext);
    if (mimeType == null ||
        !ImageAttachmentRef.allowedMimeTypes.contains(mimeType)) {
      final shownExt = ext.isEmpty ? '(none)' : '.$ext';
      out.writeln(
        '[Attach Error] (EINVAL: INVALID_IMAGE_FORMAT) Unsupported image extension "$shownExt". Supported: .png, .jpg, .jpeg, .webp',
      );
      return const CliLineAction(failed: true);
    }
    final totalWithNew = state.attachments.fold<int>(
          0,
          (sum, a) => sum + a.byteLength,
        ) +
        byteLength;
    if (totalWithNew > InlineImageIngestor.maxTotalDecodedBytesPerTurn) {
      out.writeln(
        '[Attach Error] (EINVAL: TURN_IMAGE_BYTES_EXCEEDED) Total attached bytes would be $totalWithNew; per-turn limit is ${InlineImageIngestor.maxTotalDecodedBytesPerTurn} bytes.',
      );
      return const CliLineAction(failed: true);
    }
    try {
      final handle = File(resolved).openSync();
      handle.closeSync();
    } on FileSystemException {
      out.writeln(
        '[Attach Error] (EACCES: FILE_UNREADABLE) Cannot read image file: $resolved',
      );
      return const CliLineAction(failed: true);
    }
    state.attachments.add(
      CliAttachment(
        path: resolved,
        mimeType: mimeType,
        byteLength: byteLength,
      ),
    );
    out.writeln(
      '[Attach] Added ${p.basename(resolved)} ($mimeType, $byteLength bytes). Attached ${state.attachments.length}/$maxImages.',
    );
    return const CliLineAction();
  }

  /// Handles `/attachments` ([D-004]).
  CliLineAction handleAttachments() {
    if (state.attachments.isEmpty) {
      out.writeln('[Attachments] No images attached.');
      return const CliLineAction();
    }
    out.writeln(
      '[Attachments] ${state.attachments.length}/${InlineImageIngestor.maxImagesPerTurn}',
    );
    for (var i = 0; i < state.attachments.length; i++) {
      final attachment = state.attachments[i];
      out.writeln(
        '  ${i + 1}. ${attachment.path} (${attachment.mimeType}, ${attachment.byteLength} bytes)',
      );
    }
    return const CliLineAction();
  }

  /// Handles `/detach` and `/detach <index>` ([D-004]).
  CliLineAction handleDetach(String trimmed) {
    final arg = trimmed.substring('/detach'.length).trim();
    if (arg.isEmpty) {
      if (state.attachments.isEmpty) {
        out.writeln('[Attach] No attachments to clear.');
        return const CliLineAction();
      }
      final cleared = state.attachments.length;
      state.attachments.clear();
      out.writeln('[Attach] Cleared $cleared attachment(s).');
      return const CliLineAction();
    }
    final tokens = arg.split(RegExp(r'\s+'));
    if (tokens.length != 1) {
      out.writeln(
        '[Attach Error] (EINVAL: INVALID_INDEX) Usage: /detach [index]',
      );
      return const CliLineAction(failed: true);
    }
    final index = int.tryParse(tokens.first);
    if (index == null) {
      out.writeln(
        '[Attach Error] (EINVAL: INVALID_INDEX) Usage: /detach [index]',
      );
      return const CliLineAction(failed: true);
    }
    if (index < 1 || index > state.attachments.length) {
      out.writeln(
        '[Attach Error] (EINVAL: INVALID_INDEX) Attachment index $index is out of range (1..${state.attachments.length}).',
      );
      return const CliLineAction(failed: true);
    }
    final removed = state.attachments.removeAt(index - 1);
    out.writeln(
      '[Attach] Removed ${removed.path}. Attached ${state.attachments.length}/${InlineImageIngestor.maxImagesPerTurn}.',
    );
    return const CliLineAction();
  }

  /// Handles `/send` (image-only turn trigger) ([D-005]).
  CliLineAction handleSend() {
    if (state.attachments.isEmpty) {
      out.writeln(
        '[Attach Error] (EINVAL: NO_ATTACHMENTS) No images attached. Use /attach <path> first.',
      );
      return const CliLineAction(failed: true);
    }
    return const CliLineAction(sendAttachmentsOnly: true);
  }

  /// Re-validates and encodes pending CLI attachments right before sending
  /// ([D-006], [D-008]). Returns an empty block list when nothing is attached.
  Future<({List<Map<String, dynamic>> blocks, String? error})>
      buildImagePayload() async {
    if (state.attachments.isEmpty) {
      return (blocks: const <Map<String, dynamic>>[], error: null);
    }
    final blocks = <Map<String, dynamic>>[];
    for (final attachment in state.attachments) {
      final path = attachment.path;
      if (FileSystemEntity.typeSync(path) != FileSystemEntityType.file) {
        return (
          blocks: const <Map<String, dynamic>>[],
          error:
              '(ENOENT: ATTACHMENT_CHANGED) Attached file is no longer available: $path',
        );
      }
      int actualLength;
      try {
        actualLength = File(path).lengthSync();
      } on FileSystemException {
        return (
          blocks: const <Map<String, dynamic>>[],
          error: '(EIO: FILE_UNREADABLE) Cannot read image file: $path',
        );
      }
      if (actualLength != attachment.byteLength) {
        return (
          blocks: const <Map<String, dynamic>>[],
          error:
              '(EINVAL: ATTACHMENT_CHANGED) Attached file changed since /attach (${attachment.byteLength} → $actualLength bytes): $path. Re-run /attach.',
        );
      }
      List<int> bytes;
      try {
        bytes = await File(path).readAsBytes();
      } on FileSystemException {
        return (
          blocks: const <Map<String, dynamic>>[],
          error: '(EIO: FILE_UNREADABLE) Cannot read image file: $path',
        );
      }
      blocks.add(<String, dynamic>{
        'type': 'image',
        'mimeType': attachment.mimeType,
        'data': base64Encode(bytes),
      });
    }
    return (blocks: blocks, error: null);
  }

  String _attachmentExtension(String resolvedPath) {
    final base = p.basename(resolvedPath);
    final dot = base.lastIndexOf('.');
    if (dot <= 0) {
      return '';
    }
    return base.substring(dot + 1).toLowerCase();
  }

  String? _attachmentMimeForExtension(String ext) {
    switch (ext) {
      case 'png':
        return 'image/png';
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      case 'webp':
        return 'image/webp';
      default:
        return null;
    }
  }
}
