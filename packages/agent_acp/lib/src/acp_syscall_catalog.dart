import 'package:agent_kernel/agent_kernel.dart';

/// Formats a human-readable ACP `tool_call.title` for a syscall invocation ([D-1921]).
typedef AcpToolTitleFormatter = String Function(Map<String, dynamic> args);

/// Builds specialized ACP `tool_call_update.content` blocks for a successful syscall ([D-1921]).
///
/// Returning `null` falls back to the default JSON text block when `resultValue != null`.
typedef AcpToolResultContentBuilder = List<Map<String, dynamic>>? Function({
  required Map<String, dynamic> args,
  required Map<String, dynamic>? resultValue,
  required List<Map<String, dynamic>> approvalContent,
  required String? Function(String? virtualPath) resolveHostForwardSlash,
  required SecretRedactor redactor,
});

/// Builds a standard ACP text content block (`type: "content"` -> `type: "text"`).
Map<String, dynamic> acpTextContentBlock(String text) {
  return <String, dynamic>{
    'type': 'content',
    'content': <String, dynamic>{
      'type': 'text',
      'text': text,
    },
  };
}

/// Declarative ACP display metadata for a single standard syscall ([D-1921]).
class AcpSyscallDescriptor {
  const AcpSyscallDescriptor({
    required this.name,
    required this.kind,
    required this.formatTitle,
    this.isSubprocess = false,
    this.buildResultContent,
  });

  final String name;

  /// ACP `tool_call.kind` value: `'read' | 'search' | 'fetch' | 'edit' | 'think' | 'execute' | 'other'`.
  final String kind;
  final AcpToolTitleFormatter formatTitle;

  /// True for subprocess-lifecycle syscalls (`sys_spawn`, `sys_wait`).
  final bool isSubprocess;

  /// Optional specialized result content formatter for successful invocations.
  final AcpToolResultContentBuilder? buildResultContent;
}

/// Immutable catalog of ACP display metadata for all standard syscalls ([D-1921]).
final Map<String, AcpSyscallDescriptor> kAcpSyscallCatalog =
    Map<String, AcpSyscallDescriptor>.unmodifiable(
  <String, AcpSyscallDescriptor>{
    for (final descriptor in _acpSyscallDescriptors) descriptor.name: descriptor,
  },
);

final List<AcpSyscallDescriptor> _acpSyscallDescriptors =
    <AcpSyscallDescriptor>[
  // ---------------------------------------------------------------------------
  // 1. Host FS (read & CoW write)
  // ---------------------------------------------------------------------------
  AcpSyscallDescriptor(
    name: 'sys_read_lines',
    kind: 'read',
    formatTitle: (args) {
      final path = args['path'] ?? '';
      final start = args['startLine'];
      final end = args['endLine'];
      if (start != null || end != null) {
        return 'Read $path (${start ?? 1}..${end ?? 'end'})';
      }
      return 'Read $path';
    },
  ),
  AcpSyscallDescriptor(
    name: 'sys_glob',
    kind: 'search',
    formatTitle: (args) => 'Glob ${args['pattern'] ?? ''}',
  ),
  AcpSyscallDescriptor(
    name: 'sys_grep',
    kind: 'search',
    formatTitle: (args) => 'Grep "${args['pattern'] ?? ''}"',
  ),
  AcpSyscallDescriptor(
    name: 'sys_edit_block',
    kind: 'edit',
    formatTitle: (args) => 'Edit ${args['path'] ?? ''}',
    buildResultContent: ({
      required args,
      required resultValue,
      required approvalContent,
      required resolveHostForwardSlash,
      required redactor,
    }) {
      final hostPath = resolveHostForwardSlash(args['path'] as String?);
      if (hostPath == null) {
        return null;
      }
      return <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'diff',
          'path': hostPath,
          'oldText': args['oldBlock'] as String?,
          'newText': (args['newBlock'] as String?) ?? '',
        },
      ];
    },
  ),
  AcpSyscallDescriptor(
    name: 'sys_write_file',
    kind: 'edit',
    formatTitle: (args) => 'Write ${args['path'] ?? ''}',
    buildResultContent: ({
      required args,
      required resultValue,
      required approvalContent,
      required resolveHostForwardSlash,
      required redactor,
    }) {
      final hostPath = resolveHostForwardSlash(args['path'] as String?);
      if (hostPath == null) {
        return null;
      }
      return <Map<String, dynamic>>[
        <String, dynamic>{
          'type': 'diff',
          'path': hostPath,
          'oldText': null,
          'newText': (args['content'] as String?) ?? '',
        },
      ];
    },
  ),

  // ---------------------------------------------------------------------------
  // 2. Jujutsu VCS (read & transaction)
  // ---------------------------------------------------------------------------
  AcpSyscallDescriptor(
    name: 'sys_jj_status',
    kind: 'read',
    formatTitle: (_) => 'jj status',
  ),
  AcpSyscallDescriptor(
    name: 'sys_jj_log',
    kind: 'read',
    formatTitle: (args) => 'jj log (${args['revset'] ?? '::@ | @-'})',
  ),
  AcpSyscallDescriptor(
    name: 'sys_jj_diff',
    kind: 'read',
    formatTitle: (args) => 'jj diff (${args['rev'] ?? '@'})',
    buildResultContent: ({
      required args,
      required resultValue,
      required approvalContent,
      required resolveHostForwardSlash,
      required redactor,
    }) {
      final diffText = (resultValue?['diff'] as String?) ?? '';
      return <Map<String, dynamic>>[
        acpTextContentBlock(
          diffText.trim().isEmpty
              ? '(no diff)'
              : redactor.redactString(diffText),
        ),
      ];
    },
  ),
  AcpSyscallDescriptor(
    name: 'sys_jj_conflicts',
    kind: 'read',
    formatTitle: (args) => 'jj conflicts (${args['rev'] ?? '@'})',
  ),
  AcpSyscallDescriptor(
    name: 'sys_tx_begin',
    kind: 'edit',
    formatTitle: (_) => 'Begin jj transaction',
  ),
  AcpSyscallDescriptor(
    name: 'sys_tx_describe',
    kind: 'edit',
    formatTitle: (_) => 'Describe jj working change',
  ),
  AcpSyscallDescriptor(
    name: 'sys_tx_squash',
    kind: 'edit',
    formatTitle: (_) => 'Squash working change into @-',
    buildResultContent: ({
      required args,
      required resultValue,
      required approvalContent,
      required resolveHostForwardSlash,
      required redactor,
    }) {
      if (approvalContent.isNotEmpty) {
        return approvalContent;
      }
      return null;
    },
  ),
  AcpSyscallDescriptor(
    name: 'sys_tx_rollback',
    kind: 'edit',
    formatTitle: (_) => 'Rollback jj transaction',
  ),
  AcpSyscallDescriptor(
    name: 'sys_jj_merge',
    kind: 'edit',
    formatTitle: (_) => 'jj merge',
  ),
  AcpSyscallDescriptor(
    name: 'sys_jj_integrate',
    kind: 'edit',
    formatTitle: (_) => 'jj integrate',
  ),

  // ---------------------------------------------------------------------------
  // 3. Exec & Memory Page-In
  // ---------------------------------------------------------------------------
  AcpSyscallDescriptor(
    name: 'sys_exec',
    kind: 'execute',
    formatTitle: (args) {
      final cmd = (args['command'] as String?) ?? '';
      final rawArgs = args['args'] as List<dynamic>?;
      final full = (rawArgs != null && rawArgs.isNotEmpty)
          ? '$cmd ${rawArgs.join(' ')}'
          : cmd;
      return 'Execute: $full';
    },
    buildResultContent: ({
      required args,
      required resultValue,
      required approvalContent,
      required resolveHostForwardSlash,
      required redactor,
    }) {
      if (resultValue == null) {
        return null;
      }
      final exitCodeVal = resultValue['exitCode'];
      final outStr = ((resultValue['std' 'out'] as String?) ?? '').trimRight();
      final errStr = ((resultValue['stderr'] as String?) ?? '').trimRight();
      final buf = StringBuffer('exitCode=$exitCodeVal');
      if (outStr.isNotEmpty) {
        buf.write('\n$outStr');
      }
      if (errStr.isNotEmpty) {
        buf.write('\n[stderr]\n$errStr');
      }
      return <Map<String, dynamic>>[
        acpTextContentBlock(redactor.redactString(buf.toString())),
      ];
    },
  ),
  AcpSyscallDescriptor(
    name: 'sys_mem_pagein',
    kind: 'read',
    formatTitle: (args) {
      final mediaId = args['mediaId'];
      if (mediaId != null) {
        return 'Page in media $mediaId';
      }
      return 'Page in ${args['pageId'] ?? ''}';
    },
  ),

  // ---------------------------------------------------------------------------
  // 4. Stage 2 Process, IPC, Approval & Web
  // ---------------------------------------------------------------------------
  AcpSyscallDescriptor(
    name: 'sys_spawn',
    kind: 'other',
    isSubprocess: true,
    formatTitle: (args) {
      final profile = args['profile'] ?? 'child';
      final name = args['name'];
      return name is String && name.trim().isNotEmpty
          ? 'Spawn $profile ($name)'
          : 'Spawn $profile';
    },
  ),
  AcpSyscallDescriptor(
    name: 'sys_wait',
    kind: 'other',
    isSubprocess: true,
    formatTitle: (args) {
      final pids = args['pids'];
      return pids is List && pids.isNotEmpty
          ? 'Wait for children (${pids.join(', ')})'
          : 'Wait for children';
    },
  ),
  AcpSyscallDescriptor(
    name: 'sys_exit',
    kind: 'other',
    formatTitle: (args) => 'Exit child process (${args['exitCode'] ?? 0})',
  ),
  AcpSyscallDescriptor(
    name: 'sys_send',
    kind: 'other',
    formatTitle: (args) => 'Send IPC to pid=${args['toPid'] ?? ''}',
  ),
  AcpSyscallDescriptor(
    name: 'sys_recv',
    kind: 'other',
    formatTitle: (_) => 'Receive IPC messages',
  ),
  AcpSyscallDescriptor(
    name: 'sys_kill',
    kind: 'execute',
    formatTitle: (args) =>
        'Signal ${args['signal'] ?? ''} to pid=${args['pid'] ?? ''}',
  ),
  AcpSyscallDescriptor(
    name: 'sys_request_approval',
    kind: 'other',
    formatTitle: (args) => 'Request approval for ${args['syscall'] ?? ''}',
  ),
  AcpSyscallDescriptor(
    name: 'sys_web_search',
    kind: 'search',
    formatTitle: (args) => 'Web search "${args['query'] ?? ''}"',
  ),
  AcpSyscallDescriptor(
    name: 'sys_web_fetch',
    kind: 'fetch',
    formatTitle: (args) => 'Fetch ${args['url'] ?? ''}',
  ),

  // ---------------------------------------------------------------------------
  // 5. Stage 3 MCP & Stacked Task Manager
  // ---------------------------------------------------------------------------
  AcpSyscallDescriptor(
    name: 'sys_mcp_list_tools',
    kind: 'read',
    formatTitle: (args) => 'List MCP tools (${args['server'] ?? 'all'})',
  ),
  AcpSyscallDescriptor(
    name: 'sys_mcp_call',
    kind: 'other',
    formatTitle: (args) => 'MCP ${args['server'] ?? ''}:${args['tool'] ?? ''}',
  ),
  // ---------------------------------------------------------------------------
  // 6. On-demand Skill Read & Growth Tools
  // ---------------------------------------------------------------------------
  AcpSyscallDescriptor(
    name: 'sys_skill_list',
    kind: 'read',
    formatTitle: (_) => 'List skills',
  ),
  AcpSyscallDescriptor(
    name: 'sys_skill_read',
    kind: 'read',
    formatTitle: (args) => 'Read skill ${args['name'] ?? ''}',
  ),
  AcpSyscallDescriptor(
    name: 'sys_skill_noop',
    kind: 'other',
    formatTitle: (_) => 'Skill retrospective no-op',
  ),
  AcpSyscallDescriptor(
    name: 'sys_skill_create',
    kind: 'edit',
    formatTitle: (args) => 'Create skill ${args['name'] ?? ''}',
  ),
  AcpSyscallDescriptor(
    name: 'sys_skill_patch',
    kind: 'edit',
    formatTitle: (args) => 'Patch skill ${args['name'] ?? ''}',
  ),
  AcpSyscallDescriptor(
    name: 'sys_skill_consolidate',
    kind: 'edit',
    formatTitle: (args) =>
        'Consolidate skill ${args['targetName'] ?? args['name'] ?? ''}',
  ),
  AcpSyscallDescriptor(
    name: 'sys_skill_propose_shared',
    kind: 'edit',
    formatTitle: (args) => 'Propose shared skill ${args['name'] ?? ''}',
  ),
  AcpSyscallDescriptor(
    name: 'sys_memory_journal_append',
    kind: 'edit',
    formatTitle: (_) => 'Append memory journal',
  ),
  AcpSyscallDescriptor(
    name: 'sys_memory_consolidate',
    kind: 'edit',
    formatTitle: (_) => 'Consolidate episodic memory',
  ),

  // ---------------------------------------------------------------------------
  // 7. Bootstrap Commit & Structured Stop
  // ---------------------------------------------------------------------------
  AcpSyscallDescriptor(
    name: 'sys_persona_bootstrap_commit',
    kind: 'edit',
    formatTitle: (_) => 'Commit persona bootstrap genesis',
  ),
  AcpSyscallDescriptor(
    name: 'sys_request_input',
    kind: 'think',
    formatTitle: (_) => 'Request user input',
  ),
  AcpSyscallDescriptor(
    name: 'sys_report_blocked',
    kind: 'think',
    formatTitle: (args) => 'Report blocked (${args['blockerType'] ?? 'blocked'})',
  ),

  // ---------------------------------------------------------------------------
  // 8. Bot Mode Persona Collaboration
  //    (Kanban board descriptors are contributed by the mounted Ring 1
  //    Kanban service via `AcpEventMapper.extraSyscallDescriptors`; [D-2010].)
  // ---------------------------------------------------------------------------
  AcpSyscallDescriptor(
    name: 'sys_ask_persona',
    kind: 'think',
    formatTitle: (args) => 'Consult @${args['personaId'] ?? ''}',
  ),

  // ---------------------------------------------------------------------------
  // 9. Bot Mode Shared Markdown Boards
  // ---------------------------------------------------------------------------
  AcpSyscallDescriptor(
    name: 'sys_shared_board_list',
    kind: 'read',
    formatTitle: (_) => 'List shared boards',
  ),
  AcpSyscallDescriptor(
    name: 'sys_shared_board_read',
    kind: 'read',
    formatTitle: (args) {
      final boardId = args['boardId'];
      return boardId is String && boardId.trim().isNotEmpty
          ? 'Read shared board ${boardId.trim()}'
          : 'Read active shared board';
    },
  ),
  AcpSyscallDescriptor(
    name: 'sys_shared_board_write',
    kind: 'edit',
    formatTitle: (args) {
      final mode = (args['mode'] as String?)?.trim();
      final boardId = (args['boardId'] as String?)?.trim();
      final modeLabel = (mode != null && mode.isNotEmpty) ? mode : 'update';
      if (boardId != null && boardId.isNotEmpty) {
        return 'Write shared board $boardId ($modeLabel)';
      }
      return 'Write shared board ($modeLabel)';
    },
  ),

  // ---------------------------------------------------------------------------
  // 10. Fixed Ring 1 Service IPC Core Syscalls ([D-2202], [D-2215])
  // ---------------------------------------------------------------------------
  AcpSyscallDescriptor(
    name: kSysServiceListName,
    kind: 'read',
    formatTitle: (_) => 'List mounted services',
  ),
  AcpSyscallDescriptor(
    name: kSysServiceDescribeName,
    kind: 'read',
    formatTitle: (args) {
      final service = args['service'] ?? '';
      final command = args['command'];
      return 'Describe service $service${command != null ? '.$command' : ''}'
          .trim();
    },
  ),
  AcpSyscallDescriptor(
    name: kSysServiceCallName,
    kind: 'other',
    formatTitle: (args) =>
        'Service ${args['service'] ?? ''}.${args['command'] ?? ''}'.trim(),
  ),
];
