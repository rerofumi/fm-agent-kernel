import 'package:agent_domain/agent_domain.dart';
import 'package:agent_kernel/agent_kernel.dart';

import 'mcp_hub_config.dart';

/// Result of evaluating persona/server/tool ACL and approval policy ([D-2809]).
class McpHubAclDecision {
  const McpHubAclDecision.allow({
    required this.approvalPolicy,
  }) : allowed = true,
       error = null;

  const McpHubAclDecision.deny(SyscallError this.error)
    : allowed = false,
      approvalPolicy = McpApprovalPolicy.deny;

  final bool allowed;
  final SyscallError? error;
  final McpApprovalPolicy approvalPolicy;
}

/// Evaluates Ring / session-type boundaries and per-persona MCP server & tool ACLs
/// with Fail-Closed semantics ([D-2809]).
class McpHubAclEvaluator {
  const McpHubAclEvaluator();

  /// Normalizes a persona identifier (`null`/empty resolves to `'default'`).
  static String resolvePersonaId(String? personaId) {
    final trimmed = personaId?.trim() ?? '';
    return trimmed.isEmpty ? 'default' : trimmed;
  }

  /// Second-line Fail-Closed guard verifying Ring 2 task-phase interactive/autonomous
  /// session eligibility. Rejects Ring 3 workers, group chat, conference, consult,
  /// bootstrap, retrospective, and memory consolidation phases ([D-2809] §1).
  SyscallError? evaluateSessionBoundary({
    required ProtectionRing ring,
    required SessionRunPhase runPhase,
    required bool isGroupChatSession,
    required bool isConsultSession,
  }) {
    if (ring != ProtectionRing.ring2 ||
        runPhase != SessionRunPhase.task ||
        isGroupChatSession ||
        isConsultSession) {
      return SyscallError(
        code: SyscallErrorCode.eperm,
        reason: 'MCP_HUB_SESSION_FORBIDDEN',
        message:
            'MCP Hub access is forbidden in this execution context '
            '(ring=${ring.name}, phase=${runPhase.wireValue}, '
            'groupChat=$isGroupChatSession, consult=$isConsultSession).',
        recoverable: false,
      );
    }
    return null;
  }

  /// Evaluates whether [personaId] is permitted to see or connect to [server] ([D-2809] §2).
  ///
  /// Evaluation order:
  /// 1. When [acl] is `null`: all registered servers are allowed with [server.approvalPolicy].
  /// 2. When `acl.personas[personaId]` exists:
  ///    - `denyServers` always wins over `allowServers`.
  ///    - If `allowServers != null` and does not contain `server.name`: denied.
  /// 3. When `acl.personas[personaId]` does not exist:
  ///    - `acl.defaultPolicy == 'deny'` -> denied; `'allow'` -> allowed.
  McpHubAclDecision evaluateServerAccess({
    required McpHubAclConfig? acl,
    required McpHubServerEntry server,
    String? personaId,
  }) {
    final effectivePersona = resolvePersonaId(personaId);
    if (acl == null) {
      return McpHubAclDecision.allow(approvalPolicy: server.approvalPolicy);
    }

    final rule = acl.personas[effectivePersona];
    if (rule == null) {
      if (acl.defaultPolicy == 'deny') {
        return McpHubAclDecision.deny(
          SyscallError(
            code: SyscallErrorCode.eperm,
            reason: 'MCP_SERVER_ACCESS_DENIED',
            message:
                'Persona "$effectivePersona" is denied access to MCP server '
                '"${server.name}" by default ACL policy.',
            recoverable: false,
          ),
        );
      }
      return McpHubAclDecision.allow(approvalPolicy: server.approvalPolicy);
    }

    if (rule.denyServers.contains(server.name)) {
      return McpHubAclDecision.deny(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'MCP_SERVER_ACCESS_DENIED',
          message:
              'Persona "$effectivePersona" is explicitly denied access to MCP '
              'server "${server.name}".',
          recoverable: false,
        ),
      );
    }

    if (rule.allowServers != null && !rule.allowServers!.contains(server.name)) {
      return McpHubAclDecision.deny(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'MCP_SERVER_ACCESS_DENIED',
          message:
              'Persona "$effectivePersona" is not allowed to access MCP server '
              '"${server.name}".',
          recoverable: false,
        ),
      );
    }

    final effectiveApproval =
        (server.approvalPolicy == McpApprovalPolicy.deny ||
                rule.approvalPolicy == McpApprovalPolicy.deny)
            ? McpApprovalPolicy.deny
            : (rule.approvalPolicy ?? server.approvalPolicy);

    return McpHubAclDecision.allow(approvalPolicy: effectiveApproval);
  }

  /// Evaluates server access AND optional per-server `allowTools` restrictions ([D-2809] §2).
  McpHubAclDecision evaluateToolAccess({
    required McpHubAclConfig? acl,
    required McpHubServerEntry server,
    required String toolName,
    String? personaId,
  }) {
    final serverDecision = evaluateServerAccess(
      acl: acl,
      server: server,
      personaId: personaId,
    );
    if (!serverDecision.allowed) {
      return serverDecision;
    }

    if (acl != null) {
      final effectivePersona = resolvePersonaId(personaId);
      final rule = acl.personas[effectivePersona];
      final allowedToolsByServer = rule?.allowTools;
      if (allowedToolsByServer != null &&
          allowedToolsByServer.containsKey(server.name)) {
        final allowedTools = allowedToolsByServer[server.name]!;
        if (!allowedTools.contains(toolName)) {
          return McpHubAclDecision.deny(
            SyscallError(
              code: SyscallErrorCode.eperm,
              reason: 'MCP_TOOL_ACCESS_DENIED',
              message:
                  'Persona "$effectivePersona" is not allowed to use tool '
                  '"$toolName" on MCP server "${server.name}".',
              recoverable: false,
            ),
          );
        }
      }
    }

    return serverDecision;
  }

  /// Filters [servers] to only those permitted for [personaId].
  List<McpHubServerEntry> filterAllowedServers({
    required McpHubAclConfig? acl,
    required Iterable<McpHubServerEntry> servers,
    String? personaId,
  }) {
    return servers
        .where(
          (entry) => evaluateServerAccess(
            acl: acl,
            server: entry,
            personaId: personaId,
          ).allowed,
        )
        .toList(growable: false);
  }

  /// Filters [tools] on [server] to only those permitted for [personaId].
  List<McpToolDescriptor> filterAllowedTools({
    required McpHubAclConfig? acl,
    required McpHubServerEntry server,
    required Iterable<McpToolDescriptor> tools,
    String? personaId,
  }) {
    return tools
        .where(
          (tool) => evaluateToolAccess(
            acl: acl,
            server: server,
            toolName: tool.name,
            personaId: personaId,
          ).allowed,
        )
        .toList(growable: false);
  }
}
