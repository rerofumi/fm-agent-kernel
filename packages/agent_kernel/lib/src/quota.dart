import 'pcb.dart';
import 'syscall_error.dart';

/// Resource quota policy assigned to a process ([D-005], [D-214], [D-907]).
class ResourceQuota {
  const ResourceQuota({
    this.maxChildProcesses = 0,
    this.maxSyscallCountPerTurn = 64,
    this.maxTotalSyscalls,
    this.maxTotalTokens,
    this.maxUncachedPromptTokens,
    this.maxCostMicroUsd,
    this.maxWallTimeMs,
  }) : assert(maxChildProcesses >= 0),
       assert(maxSyscallCountPerTurn > 0),
       assert(maxTotalSyscalls == null || maxTotalSyscalls > 0),
       assert(maxUncachedPromptTokens == null || maxUncachedPromptTokens > 0),
       assert(maxWallTimeMs == null || maxWallTimeMs > 0);

  /// Stage 1 safety lock default: zero child agent processes permitted.
  static const ResourceQuota stage1Default = ResourceQuota();

  /// Stage 2 LeadAgent default: up to 8 concurrent child processes permitted ([D-214]).
  static const ResourceQuota stage2Default = ResourceQuota(
    maxChildProcesses: 8,
    maxSyscallCountPerTurn: 64,
  );

  /// Maximum number of concurrent child agent processes permitted (`0` in Stage 1).
  final int maxChildProcesses;

  /// Maximum number of syscalls allowed within a single agent turn.
  final int maxSyscallCountPerTurn;

  /// Optional lifetime syscall limit across the entire process execution (Stage 2).
  final int? maxTotalSyscalls;

  /// Optional total token budget across the session / process lifetime.
  final int? maxTotalTokens;

  /// Optional uncached prompt token budget excluding prompt cache hits ([D-907]).
  final int? maxUncachedPromptTokens;

  /// Optional cost budget in micro-USD across the session / process lifetime.
  final int? maxCostMicroUsd;

  /// Optional wall-clock execution time limit in milliseconds (Stage 2).
  final int? maxWallTimeMs;
}

/// Internal descriptor capturing per-dimension quota rules while preserving
/// exact error reasons, messages, and details keys ([D-1903]).
final class _QuotaDimensionSpec {
  const _QuotaDimensionSpec({
    required this.argName,
    required this.allowZeroDonationRequest,
    required this.readMax,
    required this.readUsed,
    required this.writeUsed,
    required this.readDonatedOut,
    required this.writeDonatedOut,
    required this.exceededReason,
    required this.usedKey,
    required this.donatedOutKey,
    required this.committedKey,
    required this.maxKey,
    required this.unitSuffix,
    required this.exceededLabel,
    required this.insufficientParentReason,
    required this.insufficientParentBudgetLabel,
    required this.insufficientParentAvailableLabel,
    required this.availableKey,
    this.insufficientParentHint,
    this.parentExhaustedMessagePrefix,
  });

  final String argName;
  final bool allowZeroDonationRequest;
  final int? Function(ResourceQuota q) readMax;
  final int Function(QuotaConsumption u) readUsed;
  final void Function(QuotaConsumption u, int next) writeUsed;
  final int Function(QuotaConsumption u) readDonatedOut;
  final void Function(QuotaConsumption u, int next) writeDonatedOut;

  final String exceededReason;
  final String usedKey;
  final String donatedOutKey;
  final String committedKey;
  final String maxKey;
  final String unitSuffix;
  final String exceededLabel;
  final String insufficientParentReason;
  final String insufficientParentBudgetLabel;
  final String insufficientParentAvailableLabel;
  final String availableKey;
  final String? insufficientParentHint;
  final String? parentExhaustedMessagePrefix;

  int committed(QuotaConsumption usage) =>
      readUsed(usage) + readDonatedOut(usage);

  int? available(QuotaConsumption usage, ResourceQuota quota) {
    final maxVal = readMax(quota);
    if (maxVal == null) {
      return null;
    }
    return maxVal - readUsed(usage) - readDonatedOut(usage);
  }

  SyscallError? checkExceeded(QuotaConsumption usage, ResourceQuota quota) {
    final maxVal = readMax(quota);
    if (maxVal == null) {
      return null;
    }
    final used = readUsed(usage);
    final donatedOut = readDonatedOut(usage);
    final totalCommitted = used + donatedOut;
    if (totalCommitted < maxVal) {
      return null;
    }
    return SyscallError(
      code: SyscallErrorCode.edquot,
      reason: exceededReason,
      message:
          '$exceededLabel ($totalCommitted/$maxVal$unitSuffix, used=$used, donatedOut=$donatedOut).',
      recoverable: false,
      details: <String, dynamic>{
        usedKey: used,
        donatedOutKey: donatedOut,
        committedKey: totalCommitted,
        maxKey: maxVal,
      },
    );
  }

  SyscallError? validateRequestedDonation(int? requested) {
    if (requested == null) {
      return null;
    }
    if (allowZeroDonationRequest) {
      if (requested < 0) {
        return SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_QUOTA_ARG',
          message: '$argName must be non-negative.',
          recoverable: true,
        );
      }
      return null;
    }
    if (requested <= 0) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_QUOTA_ARG',
        message: '$argName must be a positive integer.',
        recoverable: true,
      );
    }
    return null;
  }

  SyscallResult<({int donated, int? childMax})> planDonation({
    required QuotaConsumption parentUsage,
    required ResourceQuota parentQuota,
    required int? requested,
    required int Function(int parentAvailable) defaultCandidate,
  }) {
    final parentAvailable = available(parentUsage, parentQuota);
    if (parentAvailable == null) {
      return SyscallResult<({int donated, int? childMax})>.success((
        donated: 0,
        childMax: requested,
      ));
    }

    if (parentExhaustedMessagePrefix != null && parentAvailable <= 0) {
      return SyscallResult<({int donated, int? childMax})>.failure(
        SyscallError(
          code: SyscallErrorCode.edquot,
          reason: insufficientParentReason,
          message:
              '$parentExhaustedMessagePrefix (available=$parentAvailable).',
          recoverable: true,
          details: <String, dynamic>{
            availableKey: parentAvailable,
            maxKey: readMax(parentQuota),
          },
        ),
      );
    }

    final candidate = requested ?? defaultCandidate(parentAvailable);
    final invalidCandidate = allowZeroDonationRequest
        ? (candidate < 0 || candidate > parentAvailable)
        : (candidate <= 0 || candidate > parentAvailable);
    if (invalidCandidate) {
      return SyscallResult<({int donated, int? childMax})>.failure(
        SyscallError(
          code: SyscallErrorCode.edquot,
          reason: insufficientParentReason,
          message:
              'Requested child $insufficientParentBudgetLabel budget ($candidate$unitSuffix) exceeds parent available $insufficientParentAvailableLabel ($parentAvailable$unitSuffix).',
          recoverable: true,
          hint: insufficientParentHint,
          details: <String, dynamic>{
            argName: candidate,
            availableKey: parentAvailable,
          },
        ),
      );
    }

    return SyscallResult<({int donated, int? childMax})>.success((
      donated: candidate,
      childMax: candidate,
    ));
  }

  void reserveDonation(QuotaConsumption parentUsage, int donated) {
    writeDonatedOut(parentUsage, readDonatedOut(parentUsage) + donated);
  }

  ({int consumed, int returned}) settleChildDimension({
    required QuotaConsumption parentUsage,
    required QuotaConsumption childUsage,
    required int donated,
  }) {
    final safeDonated = donated < 0 ? 0 : donated;
    final rawConsumed = readUsed(childUsage);
    final safeConsumed = rawConsumed < 0 ? 0 : rawConsumed;

    final nextDonatedOut = readDonatedOut(parentUsage) - safeDonated;
    writeDonatedOut(parentUsage, nextDonatedOut < 0 ? 0 : nextDonatedOut);
    writeUsed(parentUsage, readUsed(parentUsage) + safeConsumed);

    final returned = safeDonated > 0 ? safeDonated - safeConsumed : 0;
    return (consumed: safeConsumed, returned: returned);
  }
}

final _QuotaDimensionSpec _tokenDimension = _QuotaDimensionSpec(
  argName: 'requestedTokens',
  allowZeroDonationRequest: false,
  readMax: (q) => q.maxTotalTokens,
  readUsed: (u) => u.totalTokensUsed,
  writeUsed: (u, next) => u.totalTokensUsed = next,
  readDonatedOut: (u) => u.donatedTokensOut,
  writeDonatedOut: (u, next) => u.donatedTokensOut = next,
  exceededReason: 'TOKEN_QUOTA_EXCEEDED',
  usedKey: 'totalTokensUsed',
  donatedOutKey: 'donatedTokensOut',
  committedKey: 'committedTokens',
  maxKey: 'maxTotalTokens',
  unitSuffix: '',
  exceededLabel: 'Token quota exceeded',
  insufficientParentReason: 'INSUFFICIENT_PARENT_TOKEN_QUOTA',
  insufficientParentBudgetLabel: 'token',
  insufficientParentAvailableLabel: 'tokens',
  availableKey: 'availableTokens',
  insufficientParentHint:
      'Requested child token budget exceeds parent available tokens; pass a smaller maxTotalTokens or perform inspection directly.',
);

final _QuotaDimensionSpec _uncachedPromptTokenDimension = _QuotaDimensionSpec(
  argName: 'requestedUncachedPromptTokens',
  allowZeroDonationRequest: false,
  readMax: (q) => q.maxUncachedPromptTokens,
  readUsed: (u) => u.uncachedPromptTokensUsed,
  writeUsed: (u, next) => u.uncachedPromptTokensUsed = next,
  readDonatedOut: (u) => u.donatedUncachedPromptTokensOut,
  writeDonatedOut: (u, next) => u.donatedUncachedPromptTokensOut = next,
  exceededReason: 'UNCACHED_TOKEN_QUOTA_EXCEEDED',
  usedKey: 'uncachedPromptTokensUsed',
  donatedOutKey: 'donatedUncachedPromptTokensOut',
  committedKey: 'committedUncachedPromptTokens',
  maxKey: 'maxUncachedPromptTokens',
  unitSuffix: '',
  exceededLabel: 'Uncached prompt token quota exceeded',
  insufficientParentReason: 'UNCACHED_TOKEN_QUOTA_EXCEEDED',
  insufficientParentBudgetLabel: 'uncached prompt token',
  insufficientParentAvailableLabel: 'uncached prompt tokens',
  availableKey: 'availableUncachedPromptTokens',
  parentExhaustedMessagePrefix: 'Parent uncached prompt token quota exhausted',
);

final _QuotaDimensionSpec _costDimension = _QuotaDimensionSpec(
  argName: 'requestedCostMicroUsd',
  allowZeroDonationRequest: true,
  readMax: (q) => q.maxCostMicroUsd,
  readUsed: (u) => u.costMicroUsdUsed,
  writeUsed: (u, next) => u.costMicroUsdUsed = next,
  readDonatedOut: (u) => u.donatedCostMicroUsdOut,
  writeDonatedOut: (u, next) => u.donatedCostMicroUsdOut = next,
  exceededReason: 'COST_QUOTA_EXCEEDED',
  usedKey: 'costMicroUsdUsed',
  donatedOutKey: 'donatedCostMicroUsdOut',
  committedKey: 'committedCostMicroUsd',
  maxKey: 'maxCostMicroUsd',
  unitSuffix: ' micro-USD',
  exceededLabel: 'Cost quota exceeded',
  insufficientParentReason: 'INSUFFICIENT_PARENT_COST_QUOTA',
  insufficientParentBudgetLabel: 'cost',
  insufficientParentAvailableLabel: 'cost',
  availableKey: 'availableCostMicroUsd',
  insufficientParentHint:
      'Requested child cost budget exceeds parent available budget; pass a smaller maxCostMicroUsd or perform inspection directly.',
);

final List<_QuotaDimensionSpec> _quotaDimensions = <_QuotaDimensionSpec>[
  _tokenDimension,
  _uncachedPromptTokenDimension,
  _costDimension,
];

/// Mutable resource consumption tracker attached to a PCB ([D-005], [D-214], [D-907]).
class QuotaConsumption {
  QuotaConsumption({
    this.syscallCountInTurn = 0,
    this.totalSyscallsExecuted = 0,
    this.totalTokensUsed = 0,
    this.uncachedPromptTokensUsed = 0,
    this.costMicroUsdUsed = 0,
    this.activeChildProcesses = 0,
    this.donatedTokensOut = 0,
    this.donatedUncachedPromptTokensOut = 0,
    this.donatedCostMicroUsdOut = 0,
    this.startedAtUtc,
  });

  int syscallCountInTurn;
  int totalSyscallsExecuted;
  int totalTokensUsed;

  /// Cumulative non-cached prompt tokens (`max(0, promptTokens - cachedTokens)`) ([D-907]).
  int uncachedPromptTokensUsed;

  int costMicroUsdUsed;
  int activeChildProcesses;

  /// Token budget currently reserved/donated out to active child processes.
  int donatedTokensOut;

  /// Uncached prompt token budget currently reserved/donated out to active child processes ([D-907]).
  int donatedUncachedPromptTokensOut;

  /// Cost budget (micro-USD) currently reserved/donated out to active child processes.
  int donatedCostMicroUsdOut;

  /// UTC timestamp when the process started running (used for `maxWallTimeMs`).
  DateTime? startedAtUtc;

  /// Resets per-turn counters at a new user input turn boundary.
  void resetTurn() {
    syscallCountInTurn = 0;
  }

  /// Marks the process start time if not yet recorded.
  void markStarted([DateTime? nowUtc]) {
    startedAtUtc ??= (nowUtc ?? DateTime.now()).toUtc();
  }

  /// Remaining unreserved token budget under [quota], or `null` if unlimited.
  int? availableTokens(ResourceQuota quota) =>
      _tokenDimension.available(this, quota);

  /// Remaining unreserved uncached prompt token budget under [quota], or `null` if unlimited ([D-907]).
  int? availableUncachedPromptTokens(ResourceQuota quota) =>
      _uncachedPromptTokenDimension.available(this, quota);

  /// Remaining unreserved micro-USD cost budget under [quota], or `null` if unlimited.
  int? availableCostMicroUsd(ResourceQuota quota) =>
      _costDimension.available(this, quota);

  /// Checks whether another syscall invocation is allowed under [quota] ([D-005], [D-214], [D-907], [D-1903]).
  SyscallError? checkBeforeSyscall(ResourceQuota quota, {DateTime? nowUtc}) {
    if (syscallCountInTurn >= quota.maxSyscallCountPerTurn) {
      return SyscallError(
        code: SyscallErrorCode.edquot,
        reason: 'SYSCALL_QUOTA_EXCEEDED',
        message:
            'Turn syscall quota exceeded ($syscallCountInTurn/${quota.maxSyscallCountPerTurn}).',
        recoverable: false,
        hint:
            'Stop issuing further tool calls in this turn and summarize progress.',
        details: <String, dynamic>{
          'syscallCountInTurn': syscallCountInTurn,
          'maxSyscallCountPerTurn': quota.maxSyscallCountPerTurn,
        },
      );
    }
    if (quota.maxTotalSyscalls != null &&
        totalSyscallsExecuted >= quota.maxTotalSyscalls!) {
      return SyscallError(
        code: SyscallErrorCode.edquot,
        reason: 'TOTAL_SYSCALL_QUOTA_EXCEEDED',
        message:
            'Lifetime syscall quota exceeded ($totalSyscallsExecuted/${quota.maxTotalSyscalls}).',
        recoverable: false,
        hint: 'Lifetime syscall limit reached; conclude with gathered findings.',
        details: <String, dynamic>{
          'totalSyscallsExecuted': totalSyscallsExecuted,
          'maxTotalSyscalls': quota.maxTotalSyscalls,
        },
      );
    }
    for (final spec in _quotaDimensions) {
      final error = spec.checkExceeded(this, quota);
      if (error != null) {
        return error;
      }
    }
    if (quota.maxWallTimeMs != null && startedAtUtc != null) {
      final elapsedMs = (nowUtc ?? DateTime.now())
          .toUtc()
          .difference(startedAtUtc!)
          .inMilliseconds;
      if (elapsedMs >= quota.maxWallTimeMs!) {
        return SyscallError(
          code: SyscallErrorCode.edquot,
          reason: 'WALL_TIME_QUOTA_EXCEEDED',
          message:
              'Wall-clock execution quota exceeded (${elapsedMs}ms/${quota.maxWallTimeMs}ms).',
          recoverable: false,
          details: <String, dynamic>{
            'elapsedMs': elapsedMs,
            'maxWallTimeMs': quota.maxWallTimeMs,
          },
        );
      }
    }
    return null;
  }

  /// Increments both the per-turn and lifetime syscall counters.
  void recordSyscall() {
    syscallCountInTurn += 1;
    totalSyscallsExecuted += 1;
  }

  /// Accumulates LLM token, uncached prompt token, and cost usage ([D-907]).
  void recordUsage({
    int tokens = 0,
    int uncachedPromptTokens = 0,
    int costMicroUsd = 0,
  }) {
    totalTokensUsed += tokens;
    uncachedPromptTokensUsed +=
        uncachedPromptTokens < 0 ? 0 : uncachedPromptTokens;
    costMicroUsdUsed += costMicroUsd;
  }

  /// Serializes cumulative quota consumption for persistent Suspend / Resume ([D-817], [D-907]).
  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'totalSyscallsExecuted': totalSyscallsExecuted,
      'totalTokensUsed': totalTokensUsed,
      'uncachedPromptTokensUsed': uncachedPromptTokensUsed,
      'costMicroUsdUsed': costMicroUsdUsed,
      if (startedAtUtc != null)
        'startedAtUtc': startedAtUtc!.toUtc().toIso8601String(),
    };
  }

  /// Restores cumulative quota consumption in-place from a snapshot JSON map ([D-817], [D-907]).
  ///
  /// Transient per-turn and active-child reservation counters are reset to `0`.
  void restoreFromJson(Map<String, dynamic> json) {
    int readNonNegativeInt(String key) {
      final raw = json[key];
      if (raw == null) {
        return 0;
      }
      if (raw is! num || raw.toInt() < 0) {
        throw FormatException(
          'QuotaConsumption.$key must be a non-negative integer.',
        );
      }
      return raw.toInt();
    }

    totalSyscallsExecuted = readNonNegativeInt('totalSyscallsExecuted');
    totalTokensUsed = readNonNegativeInt('totalTokensUsed');
    uncachedPromptTokensUsed = readNonNegativeInt('uncachedPromptTokensUsed');
    costMicroUsdUsed = readNonNegativeInt('costMicroUsdUsed');
    syscallCountInTurn = 0;
    activeChildProcesses = 0;
    donatedTokensOut = 0;
    donatedUncachedPromptTokensOut = 0;
    donatedCostMicroUsdOut = 0;

    final rawStarted = json['startedAtUtc'];
    if (rawStarted is String && rawStarted.trim().isNotEmpty) {
      startedAtUtc = DateTime.parse(rawStarted).toUtc();
    } else if (rawStarted == null) {
      startedAtUtc = null;
    } else {
      throw const FormatException(
        'QuotaConsumption.startedAtUtc must be an ISO-8601 string or null.',
      );
    }
  }

  /// Constructs a [QuotaConsumption] from a snapshot JSON map ([D-817], [D-907]).
  factory QuotaConsumption.fromJson(Map<String, dynamic> json) {
    final usage = QuotaConsumption();
    usage.restoreFromJson(json);
    return usage;
  }
}

/// Record of an active quota reservation donated from a parent to a child ([D-214], [D-907]).
class QuotaDonation {
  const QuotaDonation({
    required this.parentPid,
    required this.childPid,
    required this.donatedTokens,
    this.donatedUncachedPromptTokens = 0,
    required this.donatedCostMicroUsd,
    required this.childQuota,
  });

  final Pid parentPid;
  final Pid childPid;
  final int donatedTokens;
  final int donatedUncachedPromptTokens;
  final int donatedCostMicroUsd;
  final ResourceQuota childQuota;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'parentPid': parentPid,
      'childPid': childPid,
      'donatedTokens': donatedTokens,
      'donatedUncachedPromptTokens': donatedUncachedPromptTokens,
      'donatedCostMicroUsd': donatedCostMicroUsd,
      'maxTotalTokens': childQuota.maxTotalTokens,
      'maxUncachedPromptTokens': childQuota.maxUncachedPromptTokens,
      'maxCostMicroUsd': childQuota.maxCostMicroUsd,
      'maxWallTimeMs': childQuota.maxWallTimeMs,
      'maxTotalSyscalls': childQuota.maxTotalSyscalls,
    };
  }
}

/// Settlement summary produced once when a child terminates and returns unused budget ([D-214], [D-907]).
class QuotaSettlement {
  const QuotaSettlement({
    required this.parentPid,
    required this.childPid,
    required this.donatedTokens,
    required this.consumedTokens,
    required this.returnedTokens,
    this.donatedUncachedPromptTokens = 0,
    this.consumedUncachedPromptTokens = 0,
    this.returnedUncachedPromptTokens = 0,
    required this.donatedCostMicroUsd,
    required this.consumedCostMicroUsd,
    required this.returnedCostMicroUsd,
  });

  final Pid parentPid;
  final Pid childPid;
  final int donatedTokens;
  final int consumedTokens;
  final int returnedTokens;
  final int donatedUncachedPromptTokens;
  final int consumedUncachedPromptTokens;
  final int returnedUncachedPromptTokens;
  final int donatedCostMicroUsd;
  final int consumedCostMicroUsd;
  final int returnedCostMicroUsd;
}

/// Hierarchical quota donation and conservation-law settlement ledger ([D-214], [D-907], [D-1903]).
///
/// Guarantees that:
/// 1. Parent + active children can never exceed the parent's initial token/uncached-prompt/cost budget
///    because donated amounts are atomically reserved in `donatedTokensOut`,
///    `donatedUncachedPromptTokensOut`, and `donatedCostMicroUsdOut`.
/// 2. On child exit, `settleChildExit` runs at most once per child PID, releasing the
///    reservation and charging only actual child consumption to the parent (automatically
///    returning `donated - consumed` to the parent's available budget).
class QuotaLedger {
  static const int defaultChildTokenDonation = 16384;

  final Map<Pid, QuotaDonation> _activeDonations = <Pid, QuotaDonation>{};
  final Set<Pid> _settledChildren = <Pid>{};

  /// Returns active (unsettled) donation for [childPid], if any.
  QuotaDonation? activeDonationFor(Pid childPid) => _activeDonations[childPid];

  /// Whether [childPid] has already been settled.
  bool isSettled(Pid childPid) => _settledChildren.contains(childPid);

  /// Atomically reserves a sub-budget from [parent] for [childPid] ([D-214] §5.2, [D-907] §6.1, [D-1903]).
  SyscallResult<QuotaDonation> donateToChild({
    required ProcessControlBlock parent,
    required Pid childPid,
    int? requestedTokens,
    int? requestedUncachedPromptTokens,
    int? requestedCostMicroUsd,
    int? maxWallTimeMs,
    int? maxTotalSyscalls,
    int maxSyscallCountPerTurn = 64,
  }) {
    if (_activeDonations.containsKey(childPid) ||
        _settledChildren.contains(childPid)) {
      return SyscallResult<QuotaDonation>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'DUPLICATE_CHILD_QUOTA_DONATION',
          message: 'Quota donation for child pid=$childPid already exists.',
          recoverable: false,
        ),
      );
    }

    final argErrors = <SyscallError?>[
      _tokenDimension.validateRequestedDonation(requestedTokens),
      _uncachedPromptTokenDimension.validateRequestedDonation(
        requestedUncachedPromptTokens,
      ),
      _costDimension.validateRequestedDonation(requestedCostMicroUsd),
      if (maxWallTimeMs != null && maxWallTimeMs <= 0)
        const SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_QUOTA_ARG',
          message: 'maxWallTimeMs must be a positive integer.',
          recoverable: true,
        ),
      if (maxTotalSyscalls != null && maxTotalSyscalls <= 0)
        const SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_QUOTA_ARG',
          message: 'maxTotalSyscalls must be a positive integer.',
          recoverable: true,
        ),
    ];
    for (final error in argErrors) {
      if (error != null) {
        return SyscallResult<QuotaDonation>.failure(error);
      }
    }

    if (parent.quota.maxChildProcesses == 0) {
      return const SyscallResult<QuotaDonation>.failure(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'STAGE1_SINGLE_PROCESS_LOCK',
          message:
              'Parent process is not allowed to spawn children (maxChildProcesses = 0).',
          recoverable: false,
        ),
      );
    }
    if (parent.quotaUsage.activeChildProcesses >=
        parent.quota.maxChildProcesses) {
      return SyscallResult<QuotaDonation>.failure(
        SyscallError(
          code: SyscallErrorCode.edquot,
          reason: 'CHILD_PROCESS_QUOTA_EXCEEDED',
          message:
              'Active child limit reached (${parent.quotaUsage.activeChildProcesses}/${parent.quota.maxChildProcesses}).',
          recoverable: true,
          hint: 'Wait for running child processes before spawning another.',
        ),
      );
    }

    // 1. Plan token donation against parent's unreserved available tokens.
    final tokenPlan = _tokenDimension.planDonation(
      parentUsage: parent.quotaUsage,
      parentQuota: parent.quota,
      requested: requestedTokens,
      defaultCandidate: (avail) =>
          avail < defaultChildTokenDonation ? avail : defaultChildTokenDonation,
    );
    if (!tokenPlan.ok) {
      return SyscallResult<QuotaDonation>.failure(tokenPlan.error!);
    }

    // 2. Plan uncached prompt token donation against parent's unreserved available budget ([D-907]).
    final uncachedPlan = _uncachedPromptTokenDimension.planDonation(
      parentUsage: parent.quotaUsage,
      parentQuota: parent.quota,
      requested: requestedUncachedPromptTokens,
      defaultCandidate: (avail) =>
          requestedTokens != null && requestedTokens < avail
              ? requestedTokens
              : avail,
    );
    if (!uncachedPlan.ok) {
      return SyscallResult<QuotaDonation>.failure(uncachedPlan.error!);
    }

    // 3. Plan cost donation against parent's unreserved available cost.
    final costPlan = _costDimension.planDonation(
      parentUsage: parent.quotaUsage,
      parentQuota: parent.quota,
      requested: requestedCostMicroUsd,
      defaultCandidate: (avail) => avail,
    );
    if (!costPlan.ok) {
      return SyscallResult<QuotaDonation>.failure(costPlan.error!);
    }

    final tokenAlloc = tokenPlan.value!;
    final uncachedAlloc = uncachedPlan.value!;
    final costAlloc = costPlan.value!;

    // 4. Atomically reserve budget across all 3 dimensions and increment active child count on parent.
    _tokenDimension.reserveDonation(parent.quotaUsage, tokenAlloc.donated);
    _uncachedPromptTokenDimension.reserveDonation(
      parent.quotaUsage,
      uncachedAlloc.donated,
    );
    _costDimension.reserveDonation(parent.quotaUsage, costAlloc.donated);
    parent.quotaUsage.activeChildProcesses += 1;

    final donation = QuotaDonation(
      parentPid: parent.pid,
      childPid: childPid,
      donatedTokens: tokenAlloc.donated,
      donatedUncachedPromptTokens: uncachedAlloc.donated,
      donatedCostMicroUsd: costAlloc.donated,
      childQuota: ResourceQuota(
        maxChildProcesses: 0,
        maxSyscallCountPerTurn: maxSyscallCountPerTurn,
        maxTotalSyscalls: maxTotalSyscalls,
        maxTotalTokens: tokenAlloc.childMax,
        maxUncachedPromptTokens: uncachedAlloc.childMax,
        maxCostMicroUsd: costAlloc.childMax,
        maxWallTimeMs: maxWallTimeMs,
      ),
    );
    _activeDonations[childPid] = donation;
    return SyscallResult<QuotaDonation>.success(donation);
  }

  /// Settles a terminated child's actual usage back into [parent] exactly once ([D-214] §5.2, [D-907] §6.1, [D-1903]).
  ///
  /// Returns `null` if [child] has no active donation or was already settled (idempotent guard).
  QuotaSettlement? settleChildExit({
    required ProcessControlBlock parent,
    required ProcessControlBlock child,
  }) {
    final donation = _activeDonations.remove(child.pid);
    if (donation == null) {
      return null;
    }
    _settledChildren.add(child.pid);

    final tokenSettle = _tokenDimension.settleChildDimension(
      parentUsage: parent.quotaUsage,
      childUsage: child.quotaUsage,
      donated: donation.donatedTokens,
    );
    final uncachedSettle = _uncachedPromptTokenDimension.settleChildDimension(
      parentUsage: parent.quotaUsage,
      childUsage: child.quotaUsage,
      donated: donation.donatedUncachedPromptTokens,
    );
    final costSettle = _costDimension.settleChildDimension(
      parentUsage: parent.quotaUsage,
      childUsage: child.quotaUsage,
      donated: donation.donatedCostMicroUsd,
    );

    if (parent.quotaUsage.activeChildProcesses > 0) {
      parent.quotaUsage.activeChildProcesses -= 1;
    }

    return QuotaSettlement(
      parentPid: parent.pid,
      childPid: child.pid,
      donatedTokens: donation.donatedTokens,
      consumedTokens: tokenSettle.consumed,
      returnedTokens: tokenSettle.returned,
      donatedUncachedPromptTokens: donation.donatedUncachedPromptTokens,
      consumedUncachedPromptTokens: uncachedSettle.consumed,
      returnedUncachedPromptTokens: uncachedSettle.returned,
      donatedCostMicroUsd: donation.donatedCostMicroUsd,
      consumedCostMicroUsd: costSettle.consumed,
      returnedCostMicroUsd: costSettle.returned,
    );
  }
}
