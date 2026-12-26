# 42. 詳細設計書：Ring 0（`agent_kernel`）および Drivers（`agent_drivers`）（`42_spec_kernel_and_drivers.md`）

- **親仕様**: [40_specification.md](./40_specification.md)
- **対象 REQ**: `REQ-01`, `REQ-02`, `REQ-03`
- **対象設計 ID**: `D-2901`〜`D-2907`
- **対象パッケージ**: `packages/agent_kernel`, `packages/agent_drivers`

---

## 1. `HookAfterEnrichError` 契約と安全なマージ規約（`REQ-01`）

D-2901: `HookAfterEnrichError` 契約・不変条件・FIFO マージ／上限キャップ・`SecretRedactor` 強制

### 1.1 型・コンストラクタ契約（`packages/agent_kernel/lib/src/syscall_hook.dart`）

`sealed class HookAfterResult` に 3 つ目のバリアント `HookAfterEnrichError` を追加する：

```dart
/// Enriches a failed syscall result (`!result.ok`) with recovery hints and/or
/// non-destructive diagnostic details without altering TCB-protected error fields ([D-2901]).
///
/// TCB invariants enforced by [SyscallGate]:
/// - Ignored when `result.ok == true`.
/// - Never alters `result.ok`, `SyscallError.code`, `reason`, `message`, or `recoverable`.
/// - `hint` is appended FIFO (newline-joined) up to [SyscallGate.maxEnrichedHintChars].
/// - `details` is merged non-destructively (existing keys are never overwritten) up to
///   [SyscallGate.maxEnrichedDetailsKeys] and [SyscallGate.maxEnrichedDetailValueChars].
/// - [SecretRedactor] is unconditionally enforced after merging.
class HookAfterEnrichError extends HookAfterResult {
  HookAfterEnrichError({
    this.hint,
    Map<String, dynamic>? details,
  }) : details = details == null
           ? null
           : Map<String, dynamic>.unmodifiable(details);

  final String? hint;
  final Map<String, dynamic>? details;
}
```

### 1.2 マージ・上限キャップ・`SecretRedactor` 適用アルゴリズム（`packages/agent_kernel/lib/src/syscall_gate.dart`）

防御的上限値（`SyscallGate` の定数として公開し、テストから参照可能にする）：
- `static const int maxEnrichedHintChars = 2048;`
- `static const int maxEnrichedDetailsKeys = 16;`
- `static const int maxEnrichedDetailValueChars = 1024;`
- 切り詰めサフィックス: `static const String _truncationSuffix = '...[truncated]';`（14 文字）

Stage 6 内で `transformed is HookAfterEnrichError` を受け取ったときの処理手順：
1. **成功結果の無視**: `result.ok == true` または `result.error == null` の場合は一切適用せず、介入記録も作らず次へ進む。
2. **秘密マスク前処理**:
   - `rawHint = transformed.hint?.trim()` → 非空なら `redactedHint = redactor.redactString(rawHint)`。
   - `rawDetails = transformed.details` → 非空なら `redactedDetails = redactor.redactJson(rawDetails) as Map<String, dynamic>`。
3. **`hint` FIFO 連結＆上限キャップ**:
   - 既存 `existingHint = currentError.hint`。
   - `redactedHint != null && redactedHint.isNotEmpty` のとき：
     - `existingHint == null || existingHint.isEmpty` なら `candidate = redactedHint`、それ以外は `candidate = '$existingHint\n$redactedHint'`。
     - `candidate.length > maxEnrichedHintChars` のとき、先頭 `maxEnrichedHintChars - _truncationSuffix.length` 文字 + `_truncationSuffix` に決定論的切り詰め（ただし `existingHint` 自体が既に上限以上であれば追加せず現行維持）。
     - 結果が `existingHint` と異なれば `mutated = true`。
4. **`details` 非破壊追記＆上限キャップ**:
   - `mergedDetails = currentError.details == null ? <String, dynamic>{} : Map<String, dynamic>.from(currentError.details!)`。
   - `redactedDetails` の各 `(key, value)` を挿入順で走査：
     - `mergedDetails.containsKey(key)` → **スキップ（既存キー上書き禁止）**。
     - `mergedDetails.length >= maxEnrichedDetailsKeys` → **ループ終了（キー数上限）**。
     - 値サイズ検証：
       - `value is String`: `value.length > maxEnrichedDetailValueChars` なら先頭 `maxEnrichedDetailValueChars - _truncationSuffix.length` 文字 + `_truncationSuffix` に切り詰め。
       - 非 `String` 値: `jsonEncode(value)` を試行し、エンコード失敗または文字数 `> maxEnrichedDetailValueChars` の場合は安全のためスキップ。
     - `mergedDetails[key] = safeValue; mutated = true;`
5. **不変フィールド厳守での再構築＋全体 `redactError`**:
   - `mutated == true` のときのみ、以下で `SyscallError` を再構築し `_pipeline.redactError(...)` を通して `result = SyscallResult<Map<String, dynamic>>.failure(...)` へ反映する：
     - `code: currentError.code`（不変）
     - `reason: currentError.reason`（不変）
     - `message: currentError.message`（不変）
     - `recoverable: currentError.recoverable`（不変）
     - `hint: nextHint`
     - `details: mergedDetails.isEmpty ? null : Map<String, dynamic>.unmodifiable(mergedDetails)`
   - 同時に `[D-2905]` の `HookInterventionRecord(hookName: hook.name, serviceId: resolveHookServiceId(hook), hookPoint: 'transformAfterSyscall', action: 'enrich_error')` を追記する。

---

## 2. Stage 1 `EINVAL` 早期失敗時の Stage 6 通知境界（`REQ-01`）

D-2902: Stage 1 `EINVAL` 早期失敗時の Stage 6 通知・`HookAfterEnrichError` 適用境界

### 2.1 `SyscallPolicyEvaluation` の明示フラグ契約（`packages/agent_kernel/lib/src/syscall_policy_pipeline.dart`）

`SyscallPolicyEvaluation.failure` に以下を追加する：
- `final bool eligibleForStage6OnEarlyFailure;`（既定 `false`）
- `final SyscallHookContext? hookContext;`（従来 `failure` コンストラクタでは常に `null` だったが、Stage 1 早期通知対象時のみ生成して渡す）
- `final List<HookInterventionRecord> hookInterventions;`（既定 `const <HookInterventionRecord>[]`）

### 2.2 Stage 6 通知の許可／除外マトリクス（厳格分岐表）

| 失敗発生ステージ・条件 | `error.code` / `reason` | `eligibleForStage6OnEarlyFailure` | 根拠 |
| :--- | :--- | :---: | :--- |
| Stage 1: 未知 syscall（`definition == null` かつ `STAGE1_SINGLE_PROCESS_LOCK` 以外） | `EINVAL: UNKNOWN_SYSCALL` | **`true`** | `REQ-01` AC4 (`B-2` 案 1) |
| Stage 1: 通常 syscall の `definition.validateArgs` が `EINVAL` 返却 | `EINVAL: *` | **`true`** | `REQ-01` AC4 (`B-2` 案 1) |
| Stage 1: `sys_service_call` 外側エンベロープ不正（余剰キー・`service`/`command` 形式不正・`args` 非 Map） | `EINVAL: INVALID_SERVICE_*` | **`true`** | `REQ-01` AC4 (`B-2` 案 1) |
| Stage 1: `sys_service_call` 内側 `resolved.validateArgs` が `EINVAL` 返却 | `EINVAL: *` | **`true`** | `REQ-01` AC4 (`B-2` 案 1) |
| Stage 1: `sys_spawn` シングルプロセスロック | `EPERM: STAGE1_SINGLE_PROCESS_LOCK` | **`false`** | 権限／構成制限のため除外 |
| Stage 1: `sys_service_call` 未公開／未知／未マウントコマンド（`resolved == null`） | `ENOENT: SERVICE_COMMAND_NOT_AVAILABLE` | **`false`** | 非公開コマンド名漏洩防止（`REQ-01` AC4） |
| Stage 2: クオータ超過 | `EDQUOT: *` | **`false`** | `REQ-01` AC4 |
| Stage 2: CSpace 権限拒否 | `EPERM: CAPABILITY_DENIED` | **`false`** | `REQ-01` AC4 |
| Stage 2: `checkPreconditions` 失敗（`EINVAL` 含む） | 任意 | **`false`** | Stage 2 事前条件失敗は除外 |
| Stage 3 / 3.5: `HookBlock`・`HOOK_ERROR`・Target Lock・`HookModifyArgs` 再検証失敗 | `EPERM` / `EINVAL` | **`false`** | Stage 3/3.5 拒否は除外（`REQ-01` AC4） |
| Stage 4: `RingDecision.deny` / `TTY_MONOPOLY_DENIED` / `DENIED_BY_USER` / `CANCELLED` | `EPERM` / `EACCES` / `ECANCELLED` | **`false`** | Stage 4 拒否は除外（`REQ-01` AC4） |
| Stage 5: ハンドラ実行失敗・未捕捉ドライバ例外 | 任意（`!result.ok`） | **通常どおり Stage 6 実行** | 既存 Stage 6 経路＋`[D-2901]` 適用 |

### 2.3 `SyscallGate.invoke` の制御フロー

`precheck = await _pipeline.evaluateStages1To4(...)` の直後：
1. `hookInterventions.addAll(precheck.hookInterventions);`
2. `if (!precheck.ok)`:
   - `decision = precheck.errorDecision ?? AuditDecision.deniedByPolicy;`
   - `result = SyscallResult<Map<String, dynamic>>.failure(precheck.error!);`
   - `if (precheck.eligibleForStage6OnEarlyFailure && precheck.hookContext != null)` のときのみ、共通メソッド `result = await _runStage6AfterHooks(hookContext: precheck.hookContext!, initialResult: result, interventions: hookInterventions);` を実行する。
   - その後 `return result;`（Stage 7 は `!result.ok` のため自動スキップ、Stage 8 `finally` で `decision: INVALID_ARGS` と `hookInterventions` を含む `SyscallAuditRecord` を記録）。
3. `sys_request_approval` 内部の `precheckTarget`（`isApprovalPrecheck: true`）では Stage 6 を実行しない（実 syscall 実行時の `SyscallGate.invoke` のみ対象）。

---

## 3. Ring 0 Hook 例外隔離規約（`REQ-02`）

D-2903: `SyscallPolicyPipeline`（Stage 3/3.5）Fail-Closed 例外隔離＆`SyscallGate`（Stage 6）Fail-Open 例外隔離

### 3.1 `HookErrorCallback` と Ring 0 純粋性（`E3-1`）

`packages/agent_kernel` は `dart:io` を import できないため、`syscall_hook.dart` に純粋コールバック型を定義する：

```dart
/// Diagnostic callback notified when a [SyscallHook], [TxHook], or [LlmHook]
/// throws an uncaught exception ([D-2903], [D-2906]).
typedef HookErrorCallback = void Function({
  required String hookName,
  String? serviceId,
  required String hookPoint,
  required bool failClosed,
  required Object error,
  required StackTrace stackTrace,
});
```

`SyscallGate` および `SyscallPolicyPipeline` はオプショナル `HookErrorCallback? onHookError` を受け取る。コールバック自体が例外を投げた場合は無言隔離（`try { ... } catch (_) {}`）し、カーネル実行を壊さない。

### 3.2 事前系 Fail-Closed 隔離（`SyscallPolicyPipeline`）

以下の 3 呼び出し箇所すべてを個別に `try { ... } on Object catch (e, st)` で包む：
1. Stage 3 通常 syscall: `await hook.beforeSyscall(hookContext)`（`hookPoint: 'beforeSyscall'`）
2. Stage 3 `sys_service_call`: `await hook.beforeSyscall(hookContext)`（`hookPoint: 'beforeSyscall'`）
3. Stage 3.5 `sys_tx_squash`: `await txHook.onTxSquash(hookContext)`（`hookPoint: 'onTxSquash'`）

捕捉時の振る舞い（3 箇所共通）：
- `serviceId = resolveHookServiceId(hook)`
- `redactedDetail = _formatRedactedHookException(e)`（`redactor.redactString('${e.runtimeType}: $e')` を最大 256 文字へ決定論的切り詰め）
- `hookInterventions.add(HookInterventionRecord(hookName: hook.name, serviceId: serviceId, hookPoint: hookPoint, action: 'error_fail_closed', reason: redactedDetail))`
- `onHookError?.call(hookName: hook.name, serviceId: serviceId, hookPoint: hookPoint, failClosed: true, error: e, stackTrace: st)`
- 即時 `SyscallPolicyEvaluation.failure` を返却：
  - `error`: `redactError(SyscallError(code: SyscallErrorCode.eperm, reason: 'HOOK_ERROR', message: 'Hook "${hook.name}" failed with an unhandled exception at $hookPoint: $e', recoverable: false, details: <String, dynamic>{'hookName': hook.name, if (serviceId != null) 'serviceId': serviceId, 'hookPoint': hookPoint, 'errorType': e.runtimeType.toString()}))`
  - `errorDecision`: `AuditDecision.hookBlocked`
  - `eligibleForStage6OnEarlyFailure`: `false`
  - `hookInterventions`: 累積介入リスト

### 3.3 事後系 Fail-Open 隔離（`SyscallGate` Stage 6）

`_runStage6AfterHooks` は既存の単一ループ順序（`for (final hook in _hooks)` 内で `transformAfterSyscall` → `afterSyscall`）を維持しつつ、各呼び出しの `catch (e, st)` を無言握りつぶしから以下に格上げする：
- `transformAfterSyscall` 例外時：
  - `hookInterventions.add(HookInterventionRecord(hookName: hook.name, serviceId: resolveHookServiceId(hook), hookPoint: 'transformAfterSyscall', action: 'error_fail_open', reason: _formatRedactedHookException(e)))`
  - `onHookError?.call(..., hookPoint: 'transformAfterSyscall', failClosed: false, error: e, stackTrace: st)`
  - 直前までの `result` をそのまま保持し、同一フックの `afterSyscall` および後続フックへ継続。
- `afterSyscall` 例外時：
  - `hookInterventions.add(HookInterventionRecord(hookName: hook.name, serviceId: resolveHookServiceId(hook), hookPoint: 'afterSyscall', action: 'error_fail_open', reason: _formatRedactedHookException(e)))`
  - `onHookError?.call(..., hookPoint: 'afterSyscall', failClosed: false, error: e, stackTrace: st)`
  - 完了済み `result` を破棄せず後続フックおよび Stage 7/8 へ継続。

---

## 4. Hook 所有 `serviceId` 帰属契約（`REQ-03`, `REQ-04`）

D-2904: Hook 所有 `serviceId` 帰属契約（`ServiceAttributed*Hook` ラッパー・偽装防止・`E3-1` 純粋性維持）

`packages/agent_kernel/lib/src/syscall_hook.dart` に以下の 3 つの `final class` ラッパーと抽出／アンラップ補助関数を定義する（`dart:io` 非依存・`E3-1` 純粋）：

```dart
final class ServiceAttributedSyscallHook implements SyscallHook {
  ServiceAttributedSyscallHook({
    required this.serviceId,
    required this.delegate,
  }) {
    if (serviceId.trim().isEmpty) {
      throw ArgumentError.value(serviceId, 'serviceId', 'Must be non-empty.');
    }
  }

  final String serviceId;
  final SyscallHook delegate;

  @override
  String get name => delegate.name;

  @override
  Future<HookBeforeResult> beforeSyscall(SyscallHookContext context) =>
      delegate.beforeSyscall(context);

  @override
  Future<HookAfterResult> transformAfterSyscall(
    SyscallHookContext context,
    SyscallResult<Map<String, dynamic>> result,
  ) => delegate.transformAfterSyscall(context, result);

  @override
  Future<void> afterSyscall(
    SyscallHookContext context,
    SyscallResult<Map<String, dynamic>> result,
  ) => delegate.afterSyscall(context, result);
}
```

同様に `ServiceAttributedTxHook implements TxHook` および `ServiceAttributedLlmHook implements LlmHook` を定義する。

補助関数：
- `String? resolveHookServiceId(Object hook)`: `ServiceAttributedSyscallHook` / `ServiceAttributedTxHook` / `ServiceAttributedLlmHook` なら `serviceId` を返し、それ以外は `null` を返す。
- `SyscallHook unwrapAttributedSyscallHook(SyscallHook hook)`（同様に `TxHook`, `LlmHook` 版）：ネストされた `ServiceAttributed*Hook` を `while` ループで剥がして最内層の実装フックを返す。`ServiceRegistry.applyContributionsToConfig`（`[D-2908]`）がこれを必ず呼んでから `manifest.serviceId` で再ラップすることで、サービスによる他 `serviceId` 偽装を構造的に不可能にする。

---

## 5. 構造化監査スキーマ拡張（`REQ-03`）

D-2905: `HookInterventionRecord` と `SyscallAuditRecord` / `LlmIoAuditRecord` 後方互換スキーマ拡張

### 5.1 `HookInterventionRecord`（`packages/agent_kernel/lib/src/audit_logger.dart`）

```dart
/// Structured record describing a single Hook intervention (block, rewrite,
/// enrichment, tail note, text replacement, or isolated exception) ([D-2905]).
class HookInterventionRecord {
  const HookInterventionRecord({
    required this.hookName,
    this.serviceId,
    required this.hookPoint,
    required this.action,
    this.reason,
  });

  final String hookName;
  final String? serviceId;
  final String hookPoint;
  final String action;
  final String? reason;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'hookName': hookName,
    if (serviceId != null) 'serviceId': serviceId,
    'hookPoint': hookPoint,
    'action': action,
    if (reason != null) 'reason': reason,
  };

  factory HookInterventionRecord.fromJson(Map<String, dynamic> json) {
    return HookInterventionRecord(
      hookName: json['hookName'] as String,
      serviceId: json['serviceId'] as String?,
      hookPoint: json['hookPoint'] as String,
      action: json['action'] as String,
      reason: json['reason'] as String?,
    );
  }
}
```

### 5.2 記録対象イベントと `action` 値一覧

| `hookPoint` | 発火条件 | `action` | `reason` |
| :--- | :--- | :--- | :--- |
| `beforeSyscall` | `HookBlock` 返却 | `'block'` | `hookResult.reason` |
| `beforeSyscall` | `HOOK_TARGET_MUTATION_FORBIDDEN` 検知 | `'block'` | `'HOOK_TARGET_MUTATION_FORBIDDEN'` |
| `beforeSyscall` | `HookModifyArgs` 適用 | `'modify_args'` | `null` |
| `beforeSyscall` | 未捕捉例外（Fail-Closed） | `'error_fail_closed'` | Redact＆256 文字キャップ済み例外要約 |
| `onTxSquash` | `HookBlock` 返却 | `'block'` | `hookResult.reason` |
| `onTxSquash` | `HookModifyArgs` 適用 | `'modify_args'` | `null` |
| `onTxSquash` | 未捕捉例外（Fail-Closed） | `'error_fail_closed'` | Redact＆256 文字キャップ済み例外要約 |
| `transformAfterSyscall` | `HookAfterReplace` 適用（`result.ok == true` 時のみ） | `'replace_output'` | `null` |
| `transformAfterSyscall` | `HookAfterEnrichError` 実追記発生（`result.ok == false` 時のみ） | `'enrich_error'` | `null` |
| `transformAfterSyscall` | 未捕捉例外（Fail-Open） | `'error_fail_open'` | Redact＆256 文字キャップ済み例外要約 |
| `afterSyscall` | 未捕捉例外（Fail-Open） | `'error_fail_open'` | Redact＆256 文字キャップ済み例外要約 |
| `beforeLlmRequest` | `LlmHookAppendTailNote` 実追記発生 | `'append_tail_note'` | `null` |
| `beforeLlmRequest` | `LlmHookBlock` 返却 | `'block'` | `block.reason` |
| `beforeLlmRequest` | 未捕捉例外（Fail-Closed） | `'error_fail_closed'` | Redact＆256 文字キャップ済み例外要約 |
| `afterLlmResponse` | `LlmHookAfterReplaceText` 適用 | `'replace_text'` | `null` |
| `afterLlmResponse` | `LlmHookAfterBlock` 返却 | `'block'` | `block.reason` |
| `afterLlmResponse` | 未捕捉例外（Fail-Open） | `'error_fail_open'` | Redact＆256 文字キャップ済み例外要約 |

### 5.3 `SyscallAuditRecord` / `LlmIoAuditRecord` への後方互換追加

- 両クラスにオプショナルフィールド `final List<HookInterventionRecord>? hookInterventions;`（既定 `null`）を追加する。
- `toJson()` では `if (hookInterventions != null && hookInterventions!.isNotEmpty) 'hookInterventions': hookInterventions!.map((e) => e.toJson()).toList(growable: false),` を出力し、**`null` または空リスト時はキー自体を出力しない**（既存 JSONL および全既存テストと 100% 後方互換）。
- `SyscallAuditRecord.fromJson` は `json['hookInterventions'] is List` のときのみ復元し、キー不在・空リスト時は `null` とする。
- `AuditLogger.logSyscall` / `logLlmIo` は既存どおりレコード全体の JSON マップへ `redactor.redactJson(json)` を適用するため、`hookInterventions` 内の全文字列も確実に秘密マスクされる。

---

## 6. `LlmChatSyscallExecutor` の例外隔離とクオータ計上絶対保証（`REQ-02`, `REQ-03`）

D-2906: `LlmChatSyscallExecutor` の `LlmHook` 例外隔離と `afterLlmResponse` 例外時クオータ計上・監査絶対保証

### 6.1 コンストラクタ・ヘルパ拡張（`packages/agent_drivers/lib/src/llm/llm_chat_syscall_executor.dart`）

- `LlmChatSyscallExecutor` および `buildLlmChatSyscallDefinition` にオプショナル引数 `HookErrorCallback? onHookError` を追加する。
- `_LlmAuditAttemptState` に `final List<HookInterventionRecord> hookInterventions = <HookInterventionRecord>[];` を追加し、`_emitTerminalLlmIoAudit` で `hookInterventions: state.hookInterventions.isEmpty ? null : List<HookInterventionRecord>.unmodifiable(state.hookInterventions)` を `LlmIoAuditRecord` へ渡す。

### 6.2 `beforeLlmRequest` Fail-Closed 隔離（Step 4）

`_runBeforeLlmHooks` 内の `await hook.beforeLlmRequest(hookCtx)` を `try / on Object catch (e, st)` で包む：
- 捕捉時：
  - `serviceId = resolveHookServiceId(hook)`
  - `reasonSummary = _formatRedactedHookException(e)`（`auditLogger.redactor.redactString(...)` + 256 文字キャップ）
  - `interventions.add(HookInterventionRecord(hookName: hook.name, serviceId: serviceId, hookPoint: 'beforeLlmRequest', action: 'error_fail_closed', reason: reasonSummary))`
  - `_notifyHookError(hookName: hook.name, serviceId: serviceId, hookPoint: 'beforeLlmRequest', failClosed: true, error: e, stackTrace: st)`
  - `SyscallError(code: SyscallErrorCode.eperm, reason: 'HOOK_ERROR', message: auditLogger.redactor.redactString('LlmHook "${hook.name}" failed with an unhandled exception at beforeLlmRequest: $e'), recoverable: false, details: <String, dynamic>{'hookName': hook.name, if (serviceId != null) 'serviceId': serviceId, 'hookPoint': 'beforeLlmRequest', 'errorType': e.runtimeType.toString()})` を `blockedError` として即時返却（プロバイダ API 呼出を抑止）。
- `LlmHookBlock` 返却時は `action: 'block', reason: reason` を `interventions` へ追加し、既存どおり `EPERM: HOOK_BLOCKED`（`details` に `if (serviceId != null) 'serviceId': serviceId` も追加）で即時返却。

### 6.3 `afterLlmResponse` Fail-Open 隔離とクオータ計上・監査絶対保証（Step 7〜8）

1. `_runAfterLlmHooks` 内の `await hook.afterLlmResponse(afterHookCtx, effectiveResponse)` を個別に `try / on Object catch (e, st)` で包む：
   - 捕捉時：
     - `serviceId = resolveHookServiceId(hook)`
     - `interventions.add(HookInterventionRecord(hookName: hook.name, serviceId: serviceId, hookPoint: 'afterLlmResponse', action: 'error_fail_open', reason: _formatRedactedHookException(e)))`
     - `_notifyHookError(hookName: hook.name, serviceId: serviceId, hookPoint: 'afterLlmResponse', failClosed: false, error: e, stackTrace: st)`
     - `effectiveResponse`（直前までの有効な LLM 応答）を破棄せず後続フックへ継続する。
   - `LlmHookAfterReplaceText` 時は `action: 'replace_text'`、`LlmHookAfterBlock` 時は `action: 'block', reason: reason` を `interventions` へ記録する。
2. **多層防御（Defense-in-Depth）によるクオータ計上＆`llm_io.jsonl` 絶対保証**:
   - Step 6（`invokeWithQueue`）成功直後に `usageRecorded = false` を持ち、`auditState` へ `usage`・`endpoint`・`durationMs`・`toolCallsCount` を先行記録する。
   - Step 7〜8 の通常経路（`afterOutcome.isBlocked` 経路および成功経路）で `_recordUsageAndAnchor(...)` を実行したら `usageRecorded = true` とする。
   - `finally` ブロック先頭（`_emitTerminalLlmIoAudit` より前）で `if (completedUsage != null && !usageRecorded)` なら必ず `_recordUsageAndAnchor(...)` を実行する。これにより、仮に将来 Step 7〜8 のどこで予期せぬ例外が発生しても、消費済みトークン・コストのクオータ計上と `llm_io.jsonl` 記録が 100% 保証される。

---

## 7. `LlmHookAppendTailNote` の保護契約（`REQ-02`, `REQ-03`）

D-2907: `LlmHookAppendTailNote` のサイズ上限・`SecretRedactor` 強制・Segment 0/1 不変保護と介入記録

`LlmChatSyscallExecutor` に以下の定数を定義する：
- `static const int maxTailNoteChars = 2048;`（単一フック 1 回あたりの追記上限）
- `static const int maxTotalTailNoteChars = 4096;`（1 LLM リクエスト内の複数フック合算追記上限）

`_runBeforeLlmHooks` で `LlmHookAppendTailNote(:final note)` を処理する手順：
1. `redacted = auditLogger.redactor.redactString(note).trim()`。空文字列なら何もしない（介入記録なし）。
2. 単一上限適用：`redacted.length > maxTailNoteChars` なら先頭 `maxTailNoteChars - 14` 文字 + `'...[truncated]'` へ切り詰め。
3. 累積上限適用：`remainingBudget = maxTotalTailNoteChars - appendedTailNoteChars`。`remainingBudget <= 0` なら追記スキップ。`effectiveNote.length > remainingBudget` なら残り予算に合わせて決定論的切り詰め（`remainingBudget > 14` なら末尾 `'...[truncated]'`）。
4. `_appendEphemeralTailNote(projected, effectiveNote)` を呼び出し、**Segment 2 末尾メッセージのみ**へ追記する（`segmentIndex == 0` および `segmentIndex == 1` のメッセージ・`tools` 配列は一切変更しない）。
5. `appendedTailNoteChars += effectiveNote.length` を更新し、`HookInterventionRecord(hookName: hook.name, serviceId: resolveHookServiceId(hook), hookPoint: 'beforeLlmRequest', action: 'append_tail_note')` を記録する。

---

## 8. 具体的な確認手順（`REQ-01`, `REQ-02`, `REQ-03` 対応）

### 8.1 `packages/agent_kernel/test/hook_v2_contracts_test.dart`（新規・`E1`）

| テストケース | 検証対象 REQ / ID | 期待結果 |
| :--- | :--- | :--- |
| `HookAfterEnrichError` 正常系＋不変フィールド保護 | `REQ-01` / `[D-2901]` | Stage 5 失敗時に `hint`/`details` が追記され、`ok == false`・`code`・`reason`・`message`・`recoverable` が完全不変。`result.ok == true` では無視される。 |
| `HookAfterEnrichError` 複数フック FIFO・非破壊・上限・秘密マスク | `REQ-01` / `[D-2901]` | 2 フックの `hint` が `\n` 連結され 2,048 文字で切り詰め。既存 `details` キーが上書きされず、16 キー上限・値 1,024 文字上限・`SecretRedactor` マスクが適用される。 |
| Stage 1 `EINVAL` 通知 vs Stage 2/3/3.5/4 非通知境界 | `REQ-01` / `[D-2902]` | `UNKNOWN_SYSCALL`・通常 `validateArgs` `EINVAL`・`sys_service_call` 外側/内側 `EINVAL` で Stage 6（`HookAfterEnrichError` + `afterSyscall`）が発火。一方 `CAPABILITY_DENIED`・`EDQUOT`・`ENOENT: SERVICE_COMMAND_NOT_AVAILABLE`・Stage 2 `checkPreconditions`・Stage 3 `HookBlock`・Stage 3.5 `onTxSquash` `HookBlock`・Stage 4 `RingDecision.deny`/`DENIED_BY_USER` では Stage 6 未発火。 |
| Stage 3/3.5 Fail-Closed 例外隔離＆Stage 6 Fail-Open 例外隔離 | `REQ-02` / `[D-2903]` | `beforeSyscall`（通常＆`sys_service_call`）・`onTxSquash` 例外で `EPERM: HOOK_ERROR`（`decision: HOOK_BLOCKED`）・承認/ドライバ未実行・秘密マスク・`onHookError(failClosed: true)` 呼出。`transformAfterSyscall`・`afterSyscall` 例外で完了済み結果保持・後続フック継続・`onHookError(failClosed: false)` 呼出。 |
| `ServiceAttributed*Hook` 帰属・偽装防止アンラップ | `REQ-03`, `REQ-04` / `[D-2904]` | `resolveHookServiceId` がラップ済みのみ `serviceId` を返し、`unwrapAttributed*Hook` が多重ラップを剥がす。 |
| `SyscallAuditRecord` / `LlmIoAuditRecord` 後方互換＆`hookInterventions` | `REQ-03` / `[D-2905]` | 介入 0 件時 `toJson().containsKey('hookInterventions') == false`。ブロック・引数変更・出力置換・エラー補強・例外隔離時に `hookInterventions` 配列が出力され、`fromJson` ラウンドトリップ一致・秘密値マスク確認。 |

### 8.2 `packages/agent_drivers/test/llm_hook_v2_resilience_test.dart`（新規・`E1`）

| テストケース | 検証対象 REQ / ID | 期待結果 |
| :--- | :--- | :--- |
| `beforeLlmRequest` 未捕捉例外の Fail-Closed 隔離 | `REQ-02`, `REQ-03` / `[D-2906]` | `EPERM: HOOK_ERROR` 返却、LLM プロバイダ未呼出（呼出回数 0）、秘密値マスク、`llm_io.jsonl` に `action: 'error_fail_closed'` と `serviceId` 記録。 |
| `afterLlmResponse` 未捕捉例外の Fail-Open 継続＆クオータ計上保証 | `REQ-02`, `REQ-03` / `[D-2906]` | 例外を投げるフック 1 の後にフック 2 が継続実行され、LLM 応答返却成功、`pcb.quotaUsage.totalTokensUsed`・`costMicroUsdUsed` が実消費分だけ必ず加算され、`llm_io.jsonl` に `action: 'error_fail_open'` 記録。 |
| `LlmHookAppendTailNote` 秘密マスク・上限キャップ・Segment 0/1 不変 | `REQ-02`, `REQ-03` / `[D-2907]` | 秘密値を含む Tail Note が `<REDACTED>` へマスクされ、単一 2,048 / 累積 4,096 文字で切り詰められ、Segment 0/1 メッセージと `tools` がビット単位で不変、`llm_io.jsonl` に `action: 'append_tail_note'` 記録。 |
