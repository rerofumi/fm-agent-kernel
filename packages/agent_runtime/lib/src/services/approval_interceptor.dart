import 'package:agent_kernel/agent_kernel.dart';

/// Narrow daemon-side extension port allowing a mounted Ring 1 service
/// (`AutoApprovalSystemService`) to intercept [ApprovalRequest]s before
/// falling through to human approval ([D-4201]).
abstract interface class ApprovalInterceptor {
  /// Returns `ApprovalDecision.allowOnce()` ONLY when high-confidence safe;
  /// returns `null` to fail-closed and fall through to human approval (`AcpApprovalHandler`).
  Future<ApprovalDecision?> tryAutoApprove(
    ApprovalRequest request, {
    required String cwd,
    String? agentHomeDir,
    CancellationToken? cancelToken,
  });
}
