# 42_spec_kernel_and_drivers.md — 詳細仕様書（`agent_kernel`・`agent_drivers`）

関連文書:
- 全体仕様・横断優先順位・副作用境界（単一正本）: [40_specification.md](./40_specification.md)
- 要求・受入条件正本: [30_requirement.md](./30_requirement.md)
- 詳細仕様（Runtime / ACP / CLI / Kanban — `[D-1007]`〜`[D-1012]`）: [42_spec_runtime_and_acp.md](./42_spec_runtime_and_acp.md)
- プロバイダ一次資料リファレンス（`PT-02b`）: [llm_reasoning_effort.md](../cheatsheet/llm_reasoning_effort.md)

本書は [40_specification.md](./40_specification.md) で定義された設計 ID `[D-1001]`〜`[D-1006]`（`packages/agent_kernel` および `packages/agent_drivers`）の型・IF・ペイロードマッピング・後方互換・確認手順を実装可能な粒度へ具体化する。横断的な優先順位・副作用境界・失効条件は [40_specification.md](./40_specification.md) §3 を正本とする。

---

## 1. `[D-1001]` 責務境界・純粋性維持（`E3-1`）・共通エラー規約（`[REQ-01]`, `[REQ-07]`）

### 1.1 パッケージ境界と純粋性維持条件
- `packages/agent_kernel` へ外部パッケージ依存・`stdout` 出力・新規 `dart:io` 参照を一切追加しない（`E3-1`）。新規追加する `lib/src/reasoning_effort.dart` は `syscall_error.dart` のみを import する純粋 Dart ファイルとする。
- `packages/agent_drivers` は `agent_kernel` の公開契約のみに依存し、プロバイダ別 wire 射影・Ollama `/api/show` キャッシュ・永続化コーデックを担う。`agent_runtime` / `agent_acp` へ逆依存しない。
- `stdout` 純度（`E3-3`）を維持し、本 2 パッケージ内で標準出力への書込を行わない。

### 1.2 不正 `reasoningEffort` 値の層別拒否規約（副作用前 Fail-Closed）
すべての検証は状態更新・ファイル書込・外部 HTTP 送信の前に実行し、拒否時の副作用を 0 とする（[40_specification.md](./40_specification.md) §3.2）。

| 層 / 入口 | 不正値判定条件 | 拒否形式 |
| :--- | :--- | :--- |
| Syscall (`sys_llm_chat`, `sys_spawn` 等) | 非 `String` または未定義トークン | `SyscallError(code: SyscallErrorCode.einval, reason: 'INVALID_REASONING_EFFORT', recoverable: true)` |
| ペルソナ読込 (`PersonaContextLoader`) | YAML 型違反または未定義トークン | `SyscallError(code: SyscallErrorCode.einval, reason: 'INVALID_PERSONA_MANIFEST', recoverable: true)` |
| モデル JSON / Frontmatter 復元 (`fromJson` / `decode`) | 契約型フィールドの型違反・未定義文字列 | `FormatException('INVALID_REASONING_EFFORT: ...')` |
| CLI 引数 / ACP / Kanban HTTP（参考・詳細 `[D-1010]`〜`[D-1012]`） | 同上 | CLI: `stderr` + 終了コード `64` / ACP: `-32602 InvalidParams` / Kanban: HTTP `400` |

---

## 2. `[D-1002]` `ReasoningEffort` 共通順序型・パース API・決定的最近傍シフト（`[REQ-01]`, `[REQ-02]`）

### 2.1 ファイル配置とエクスポート
- 新規作成: `packages/agent_kernel/lib/src/reasoning_effort.dart`
- 公開エクスポート追加: `packages/agent_kernel/lib/agent_kernel.dart` に `export 'src/reasoning_effort.dart';`

### 2.2 `ReasoningEffort` enum 定義
```dart
enum ReasoningEffort {
  off(0, 'off'),
  minimal(1, 'minimal'),
  low(2, 'low'),
  medium(3, 'medium'),
  high(4, 'high'),
  xhigh(5, 'xhigh'),
  max(6, 'max');

  const ReasoningEffort(this.rank, this.wireValue);

  /// 0 (最小: off) 〜 6 (最大: max) の全順序ランク。
  final int rank;

  /// FM Agent OS 内の正規 wire / JSON / CLI / ACP 文字列。
  final String wireValue;

  /// 未指定リセット・クリアを表す予約トークン。
  static const String defaultToken = 'default';

  /// 許可される 7 段階の正規文字列一覧（昇順）。
  static const List<String> allowedWireValues = <String>[
    'off', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max',
  ];

  /// OpenAI / OpenRouter / OpenAI-Compat wire 表現（off -> "none"）。
  String get openAiWireValue =>
      this == ReasoningEffort.off ? 'none' : wireValue;

  /// 2 段階間の順序距離 `|a.rank - b.rank|`。
  int distanceTo(ReasoningEffort other) => (rank - other.rank).abs();
}
```

### 2.3 パース・正規化 API（`null` / `""` / `"default"` / 不正値の明確な区別）
呼出元（`sys_spawn` や `turnOverride` 等）が「未指定（省略）」と「明示 `"default"`（親継承や下位レイヤの打消し）」を厳密に区別できるよう、3 段階 API を提供する。

```dart
enum ReasoningEffortParseKind {
  omitted,         // null または空白のみ ""
  explicitDefault, // "default"（大文字小文字無視・トリム後）
  value,           // off〜max のいずれか
}

final class ReasoningEffortParseResult {
  const ReasoningEffortParseResult._({required this.kind, this.effort});

  const ReasoningEffortParseResult.omitted()
      : this._(kind: ReasoningEffortParseKind.omitted);
  const ReasoningEffortParseResult.explicitDefault()
      : this._(kind: ReasoningEffortParseKind.explicitDefault);
  const ReasoningEffortParseResult.value(ReasoningEffort effort)
      : this._(kind: ReasoningEffortParseKind.value, effort: effort);

  final ReasoningEffortParseKind kind;
  final ReasoningEffort? effort;

  bool get isOmitted => kind == ReasoningEffortParseKind.omitted;
  bool get isExplicitDefault => kind == ReasoningEffortParseKind.explicitDefault;
}
```

- `static ReasoningEffort? tryParse(String? raw)`:
  - `raw == null` → `null`。`raw.trim().toLowerCase()` が 7 段階の `wireValue` に一致すれば該当 enum、それ以外（`""`, `"default"`, `"none"`, 未知語）は `null` を返す。
- `static SyscallResult<ReasoningEffortParseResult> parseOptional(Object? raw, {String fieldName = 'reasoningEffort'})`:
  - `raw == null` → `success(omitted)`。
  - `raw is! String` → `failure(EINVAL: INVALID_REASONING_EFFORT)`。
  - `normalized = raw.trim().toLowerCase()`:
    - `normalized.isEmpty` → `success(omitted)`。
    - `normalized == defaultToken`（`"default"`） → `success(explicitDefault)`。
    - `tryParse(normalized)` が非 `null` → `success(value(parsed))`。
    - それ以外（`"none"` や `"turbo"` 等） → `failure(SyscallError(code: SyscallErrorCode.einval, reason: 'INVALID_REASONING_EFFORT', recoverable: true, hint: 'Use one of: off, minimal, low, medium, high, xhigh, max, default.'))`。
- `static SyscallResult<ReasoningEffort?> parseStrict(Object? raw, {String fieldName = 'reasoningEffort', bool allowDefault = true})`:
  - `parseOptional` のラッパー。`allowDefault == false` かつ `isExplicitDefault` の場合は `EINVAL: INVALID_REASONING_EFFORT` を返し、それ以外は `success(res.effort)` を返す。

### 2.4 決定的最近傍シフト契約（`B-02`）
```dart
final class ReasoningEffortShiftResult {
  const ReasoningEffortShiftResult({
    required this.requested,
    required this.effective,
  });

  final ReasoningEffort requested;
  final ReasoningEffort effective;
  bool get shifted => requested != effective;
}
```
- `ReasoningEffortShiftResult shiftToNearest(Iterable<ReasoningEffort> supported)`:
  1. `supported` が空の場合は `ArgumentError.value(supported, 'supported', 'Supported ReasoningEffort set must not be empty.')` を送出（呼出側で非対応モデルは `[D-1005]` の `omitUnsupported` として処理する）。
  2. 全候補 `c` について距離 `d = (c.rank - rank).abs()` を計算し、`d` 最小を選択する。
  3. **同距離タイブレーク規則**: `d == bestDist` の場合は **低側（`c.rank < best.rank`）** を決定的に優先する（コスト・遅延増を回避、[40_specification.md](./40_specification.md) §2・§4）。
  - 代表例: `medium(3)` → `{low(2), high(4)}` は距離 1 同士で **`low(2)`**（`shifted: true`）。`off(0)` → `{minimal(1), low(2)}` は **`minimal(1)`**。`max(6)` → `{low(2), medium(3), high(4)}` は **`high(4)`**。

---

## 3. `[D-1003]` `agent_kernel` 8 契約型の拡張仕様（`[REQ-01]`）

既存テストの JSON 出力互換性（`B-01`）を守るため、任意フィールドが `null`（未指定）の場合は **`toJson()` でキーを省略** し、`fromJson()` ではキー欠落時にエラーなく `null` を復元する。

| # | 型名・ファイル | 追加フィールド・コンストラクタ | `copyWith` / 同期 / `toJson` / `fromJson` 契約 |
| :--- | :--- | :--- | :--- |
| 1 | `LlmChatRequest`<br>`lib/src/llm_driver.dart` | `final ReasoningEffort? reasoningEffort;`（任意・既定 `null`） | JSON 変換なし。全 7 ドライバ `buildRequestBody` の入力正本。 |
| 2 | `PersonaManifest`<br>`lib/src/persona_manifest.dart` | `final ReasoningEffort? preferredReasoningEffort;`（任意・既定 `null`） | `fieldSources['preferredReasoningEffort']` に供給元ファイル名を記録。`toJson()`: 非 `null` 時のみ `'preferredReasoningEffort': preferredReasoningEffort!.wireValue`。`fromJson()`: 欠落/`null`→`null`、不正型・未知文字列→`FormatException('INVALID_REASONING_EFFORT: ...')`。 |
| 3 | `SpawnSpec`<br>`lib/src/process_profile.dart` | `final ReasoningEffort? reasoningEffort;`（既定 `null`）<br>`final bool reasoningEffortExplicitDefault;`（既定 `false`）<br>ゲッター `bool get hasExplicitReasoningEffort => reasoningEffort != null \|\| reasoningEffortExplicitDefault;` | `assert(!(reasoningEffortExplicitDefault && reasoningEffort != null))`。省略（`null` & `false`）= 親継承、明示 `"default"`（`null` & `true`）= 親継承打消し・未指定化。`toJson()`: 非 `null` 時は `'reasoningEffort': wireValue`、`explicitDefault` 時は `'reasoningEffort': 'default'`、省略時はキー非出力。 |
| 4 | `ChildRunningSnapshot`<br>`lib/src/process_profile.dart` | `final String? reasoningEffort;`（任意・既定 `null`） | 実行中子の有効抽象 wire 文字列を保持。`toJson()`: 非 `null` 時のみ `'reasoningEffort': reasoningEffort`。 |
| 5 | `StackedTaskNode`<br>`lib/src/stacked_task.dart` | `ReasoningEffort? assignedReasoningEffort;`（可変・既定 `null`） | `StackedTaskRegistry.upsert()` で `existing.assignedReasoningEffort = node.assignedReasoningEffort;` を同期。`toJson()`: 非 `null` 時のみ `'assignedReasoningEffort': assignedReasoningEffort!.wireValue`。 |
| 6 | `BoardCard`<br>`lib/src/board_card.dart` | `ReasoningEffort? assignedReasoningEffort;`（可変・既定 `null`） | `toStackedTaskNode()` で `assignedReasoningEffort` を引き継ぐ。`copyWith()` に `ReasoningEffort? assignedReasoningEffort, bool clearAssignedReasoningEffort = false` を追加。`toJson()`: 非 `null` 時のみ `'assignedReasoningEffort': wireValue`。`fromJson()`: `json['assignedReasoningEffort'] ?? json['assigned_reasoning_effort']` を読み、欠落/`null`/`""`/`"default"`→`null`、不正値→`FormatException`。 |
| 7 | `LlmHookContext`<br>`lib/src/syscall_hook.dart` | `final ReasoningEffort? reasoningEffort;`（任意・既定 `null`） | `beforeLlmRequest` / `afterLlmResponse` の双方へ要求抽象値を伝搬。 |
| 8 | `LlmIoAuditRecord`<br>`lib/src/audit_logger.dart` | `final String? requestedReasoningEffort;`<br>`final String? effectiveReasoningEffort;`<br>`final bool? reasoningEffortShifted;`（すべて既定 `null`） | 未指定ターンは全 3 キーを `toJson()` から省略（現行 JSONL 完全互換）。指定ターンは `requestedReasoningEffort`（要求 `wireValue`）、`effectiveReasoningEffort`（実送出 wire 値文字列: 例 `"low"`, `"none"`, `"false"`, `"true"`、非対応省略時は `"omitted"`）、`reasoningEffortShifted`（`bool`）を出力する。 |

---

## 4. `[D-1004]` `sys_llm_chat` 引数検証・`LlmRouter` 境界・共有 Wire 解決契約（`[REQ-02]`）

### 4.1 `buildLlmChatSyscallDefinition`（`packages/agent_drivers/lib/src/llm/llm_router.dart`）
- **`validateArgs(args)`**:
  - `args['reasoningEffort']` を `ReasoningEffort.parseOptional(args['reasoningEffort'], fieldName: 'reasoningEffort')` で検証する。
  - 失敗時（非 `String`・未知文字列・`"none"` 等）は、ページング・Hook・キュー取得・外部 HTTP 実行の前に即座に `SyscallError(code: SyscallErrorCode.einval, reason: 'INVALID_REASONING_EFFORT')` を返す。
- **`handler(execContext)`**:
  - `parseOptional` 結果の `effort`（省略および `"default"` はいずれも `null`）を取り出し、以下へ伝搬する：
    1. `LlmHookContext(..., reasoningEffort: reasoningEffort)`（`beforeLlmRequest` / `afterLlmResponse` 双方）
    2. `LlmChatRequest(..., reasoningEffort: reasoningEffort)`
  - 監査記録生成箇所（成功 / `beforeLlmRequest` ブロック / `afterLlmResponse` ブロック / `LlmDriverException` / 汎用例外 / 空ストリームの全 6 経路）で、`router.resolveReasoningEffortStatic(model, reasoningEffort)` から得た以下を `LlmIoAuditRecord` へ設定する：
    - `requestedReasoningEffort: wireRes.requested?.wireValue`
    - `effectiveReasoningEffort: wireRes.auditEffectiveValue`
    - `reasoningEffortShifted: wireRes.requested == null ? null : wireRes.shifted`
  - `OllamaDriver.chatStream` が `/api/chat` 送信前に `/api/show` キャッシュを更新するため、`chatStream` 完了直後の `resolveReasoningEffortStatic` 呼び出しにより動的解決済みの実送出値を誤差なく監査記録できる。

### 4.2 共有純粋リゾルバ（`packages/agent_drivers/lib/src/llm/reasoning_effort_mapper.dart`）
`packages/agent_drivers/lib/llm_drivers.dart` から公開エクスポートし、全 7 ドライバ・`LlmRouter`・ゼロ HTTP の `ContextInspectionService`（`[D-1007]`）で同一ロジックを共有する。

```dart
enum ReasoningEffortWireAction {
  notRequested,    // request.reasoningEffort == null（B-01: キー非出力）
  sendEffort,      // 文字列レベル送信（reasoning.effort / thinkingLevel / think / reasoning_effort）
  sendBoolean,     // Ollama boolean 送信（think: false / true）
  omitUnsupported, // 指定ありだがモデル非対応のため省略（OpenAI 非 reasoning / Gemini 2.5 / Ollama 非思考）
}

final class ReasoningEffortWireResolution {
  const ReasoningEffortWireResolution({
    required this.action,
    this.requested,
    this.effectiveEffort,
    this.wireField,
    this.wireValue,
    required this.shifted,
    this.note,
  });

  final ReasoningEffortWireAction action;
  final ReasoningEffort? requested;
  final ReasoningEffort? effectiveEffort;
  final String? wireField;
  final Object? wireValue;
  final bool shifted;
  final String? note;

  /// LlmIoAuditRecord.effectiveReasoningEffort 記録用文字列。
  String? get auditEffectiveValue => switch (action) {
        ReasoningEffortWireAction.notRequested => null,
        ReasoningEffortWireAction.omitUnsupported => 'omitted',
        ReasoningEffortWireAction.sendEffort ||
        ReasoningEffortWireAction.sendBoolean => wireValue?.toString(),
      };
}
```

- `LlmRouter` に `ReasoningEffortWireResolution resolveReasoningEffortStatic(ModelIdentifier model, ReasoningEffort? requested)` を追加する（加えて `ReasoningEffortMapper.resolveStatic(ModelIdentifier model, ReasoningEffort? requested, {OllamaThinkingCapability? cachedOllamaCapability})` を静的純粋関数として公開し、`LlmRouter` インスタンスを持たないオフライン `ContextInspectionService.inspect()` からもゼロ HTTP で呼び出せるようにする）。本メソッドは **一切 HTTP を発行せず**、Ollama のみドライバ内ウォームキャッシュ（期限内のみ）→静的ファミリ表の順で解決する（[40_specification.md](./40_specification.md) §3.2 ゼロ HTTP 境界）。

---

## 5. `[D-1005]` 全 7 プロバイダドライバのペイロードマッピング・最近傍シフト・Ollama `/api/show` 解決（`[REQ-02]`）

**全プロバイダ共通不変条件（`B-01`）**: `request.reasoningEffort == null` の場合、7 ドライバすべてで reasoning/thinking 系キーを一切追加せず、現行と完全同一の JSON ペイロードを出力する。

### 5.1 `OpenAiDriver`（`openai_driver.dart`・`POST /v1/responses`）
- `!OpenAiDriver.isReasoningModel(modelName)`（`gpt-4o`, `gpt-4.1` 等）: `omitUnsupported`（`reasoning` キー非出力、`shifted: true`）。既存 `temperature` 出力を維持。
- `isReasoningModel(modelName)` の場合、モデル名（小文字トリム後）を **最長・最具体プレフィックス優先** で照合し、`shiftToNearest` 結果を `body['reasoning'] = {'effort': effective.openAiWireValue}`（`off`→`"none"`）へ出力する（既存 `include: ['reasoning.encrypted_content']`・`temperature` 省略は不変）：

| 優先順 | モデル判定（小文字） | サポート集合 | 備考 |
| :--- | :--- | :--- | :--- |
| 1 | `o1`, `o3`, `o4`（`o3-mini`, `o4-mini` 等含む） | `[low, medium, high]` | `off`/`minimal`→`low`, `xhigh`/`max`→`high` |
| 2 | `gpt-5.4-pro` | `[medium, high, xhigh]` | `gpt-5.4` より先に判定 |
| 3 | `gpt-5.2`, `gpt-5.4`（および `gpt-5.3`） | `[off, low, medium, high, xhigh]` | `minimal`→`off`（距離 1 同値・低側優先） |
| 4 | `gpt-5.1` | `[off, low, medium, high]` | `minimal`→`off`（同距離低側） |
| 5 | `gpt-5.5`（および `gpt-5.[5-9]`） | `[off, minimal, low, medium, high, xhigh, max]` | 全 7 段階 |
| 6 | その他 `gpt-5*`（`gpt-5`, `gpt-5-mini` 等） | `[minimal, low, medium, high]` | `off`→`minimal` |
| 7 | `gpt-6.1-sol` | `[low, medium, high, xhigh, max]` | `off`/`minimal` 除外・`max` 追加 |
| 8 | `gpt-6-astra`, `gpt-6.2-astra`, `gpt-6.2-sol` | `[minimal, low, medium, high, xhigh, max]` | `off` 除外・`max` 追加 |
| 9 | その他 `gpt-6*` / `gpt-[7-9]*` / `gpt-[1-9]\d+*` | `[off, minimal, low, medium, high, xhigh, max]` | 将来世代フォールバック |

### 5.2 `OpenRouterDriver`（`openrouter_driver.dart`・`POST /api/v1/chat/completions`）
- `OpenAiCompatDriver` に拡張フック `void applyReasoningEffort(Map<String, dynamic> body, LlmChatRequest request)` を設け、`OpenRouterDriver`（および `ReasoningEffortMapper` の `LlmProviderId.openRouter` 分岐）はこれをオーバーライドしてトップレベル `reasoning_effort` を出さず、`slug = modelName.trim().toLowerCase()` に応じたゼロ HTTP の既知サブファミリシフトを適用して HTTP 400（`reasoning.mandatory: true` モデルの `"none"` 拒否等）を回避する（`B-02`）：
  1. **`'openai/'` で始まる場合**: サフィックス `sub = slug.substring('openai/'.length)` に §5.1 OpenAI 判定を適用する。`!OpenAiDriver.isReasoningModel(sub)`（例: `openai/gpt-4o`, `openai/gpt-4.1`）なら `omitUnsupported`（`reasoning` キー非出力、`shifted: true`）、一致するなら §5.1 サポート集合で `shiftToNearest` し `body['reasoning'] = {'effort': effective.openAiWireValue}` を出力する（例: `openrouter/openai/o3` + `off` → `low`、`openrouter/openai/gpt-5.4-pro` + `off` → `medium`）。
  2. **`'google/gemini-'` で始まる場合**: サフィックス `sub = slug.substring('google/'.length)` が §5.3 Gemini 3+ ガードに一致する場合は §5.3 サブファミリ集合で `shiftToNearest` し `body['reasoning'] = {'effort': effective.openAiWireValue}` を出力する（例: `openrouter/google/gemini-3-pro-preview` + `off` → `low`）。Gemini 3+ 以外の `google/*` スラグやその他全 OpenRouter モデルは全 7 段階 `[off..max]` 対応（`off`→`"none"`, `shifted: false`）とし `body['reasoning'] = {'effort': request.reasoningEffort!.openAiWireValue}` を出力する（Gemini ネイティブ `thinkingBudget` は一切生成しないため `B-03` 維持）。

### 5.3 `GeminiDriver`（`gemini_driver.dart`・`v1beta` ネイティブ REST）
- **Gemini 3+ 判定ガード**: `_cleanModelName(modelName)` に対し `RegExp(r'^gemini-(?:[3-9]|[1-9]\d+)(?:$|[.\-_])', caseSensitive: false)` を適用する。
- **非一致モデル（Gemini 2.5 / 2.0 / 1.5 等）**: `omitUnsupported`（`thinkingConfig` 非出力・**`thinkingBudget` 一切非生成**、`B-03`、`shifted: true`）。
- **Gemini 3+ サブファミリ表（具体名優先）**:

| 優先順 | モデル判定（`_cleanModelName` 小文字） | サポート集合 |
| :--- | :--- | :--- |
| 1 | `gemini-3.1-pro*` | `[low, medium, high]` |
| 2 | `gemini-3-pro*`, `gemini-3.0-pro*` | `[low, high]`（`medium`→`low` 同距離低側） |
| 3 | `gemini-3-flash*`, `gemini-3.0-flash*`, `gemini-3.1-flash-lite*`, `gemini-3.5-flash-lite*`, `gemini-3.6-flash*` | `[minimal, low, medium, high]` |
| 4 | `gemini-3.8-flash*`, `gemini-4-carbon*`, `gemini-4-argon*` | `[low, medium, high]` |
| 5 | `gemini-4-neon*`, `gemini-4-hydrogen*` | `[low, medium, high, xhigh]` |
| 6 | その他 `gemini-3+` 汎用フォールバック | `[low, medium, high]` |

- **wire 出力**: 既存 `generationConfig` マップ（なければ新規生成）へ `'thinkingConfig': {'thinkingLevel': effective.wireValue}` をマージする。既存の `temperature`, `maxOutputTokens`, 明示キャッシュ `cachedContent` と競合させない。

### 5.4 `OllamaDriver`（`ollama_driver.dart`・`local-ollama` / `ollama-cloud`・`/api/chat` & `/api/show`）
- **能力モデル `OllamaThinkingCapability`**: `mode ∈ {none, booleanOnly, levels}`, `supportedLevels: List<ReasoningEffort>`, `supportsFalse: bool`。
- **動的 `/api/show` キャッシュ解決**:
  - キー: `(normalizedRootUri.toString(), modelName.trim().toLowerCase())`
  - **正キャッシュ TTL: 10 分** / **負キャッシュ TTL: 30 秒**（HTTP 非 2xx・タイムアウト [上限 5 秒]・例外・`thinking` 欠落時）。テスト用に `DateTime Function()? clock` を注入可能とする。
  - `OllamaThinkingCapability.tryParseShowPayload(Map<String, dynamic> payload)` を純粋関数化し、`ContextWindowResolver._probeOllamaShow` 結果とも共通利用可能とする：`thinking.values` にレベル文字列あり→`levels`（`false` 含むなら `off` も集合へ追加）、`bool` のみ→`booleanOnly`、空リスト `[]`→`none`。
  - `chatStream()` は `request.reasoningEffort != null` かつキャッシュ未ヒット／期限切れ時のみ `/api/show` を呼んでキャッシュ更新してから `buildRequestBody(request, thinkingCapability: cap)` を構築する。同期シグネチャ `buildRequestBody(request)` は後方互換を維持（未指定時はウォームキャッシュ→静的ファミリ表を使用）。
- **静的オフラインモデルファミリ表**（namespace/tag 除去後・小文字判定、`B-04` ＆ サイレント思考オフ防止）:
  - `gpt-oss` → `levels([low, medium, high], supportsFalse: false)`
  - `qwen3.8` → `levels([off, low, medium, xhigh], supportsFalse: true)`
  - `gemma4`, `qwen3.5`, `deepseek3.1` → `booleanOnly`（`[false, true]`）
  - 既知非思考ファミリ（`llama3*`, `mistral`, `codellama`, `phi3`, `gemma2`, `gemma3`, `qwen2.5`, `nomic-embed*`）→ `none`
  - **未知モデルフォールバック** → `booleanOnly`（安全 boolean 射影: 文字列誤送出によるサイレント思考オフを回避）
- **wire 射影規則**:
  - `mode == none`: `omitUnsupported`（`think` キー省略、非思考モデルへの `think: true` 400 エラーを回避）。
  - `mode == booleanOnly`: `off` → `think: false`（`B-04`, `shifted: false`）、非 `off` → `think: true`（`shifted: true`）。
  - `mode == levels`: `shiftToNearest(supportedLevels)` を適用。`effective == off` かつ `supportsFalse`（例: `qwen3.8`）なら `think: false`（`B-04`）、それ以外（例: `gpt-oss` へ `off` 指定→`low` シフト、`B-02`＋`B-04` 残制約）は `think: effective.wireValue`。

### 5.5 `NousPortalDriver` / `LocalOpenAiCompatDriver` / `OpenAiCompatDriver`
- 基底 `OpenAiCompatDriver.buildRequestBody` 末尾で `applyReasoningEffort(body, request)` を呼ぶ。
- 既定実装は `request.reasoningEffort == null` で何もしない（`B-01`）。非 `null` 時はトップレベル `body['reasoning_effort'] = request.reasoningEffort!.openAiWireValue`（`off`→`"none"`, `shifted: false`）を設定する。`NousPortalDriver`・`LocalOpenAiCompatDriver` はこれを継承する。

---

## 6. `[D-1006]` 永続化・読込コーデック後方互換拡張（`[REQ-03]`, `[REQ-04]`）

| 対象ファイル・クラス | 拡張仕様・後方互換契約 |
| :--- | :--- |
| `SessionModelState`<br>`packages/agent_drivers/lib/src/session/session_snapshot_store.dart` | `SessionSnapshotHeader.currentSchemaVersion = 1` を維持。任意フィールド `final String? sessionSelectedReasoningEffort;` と `final String? cliExplicitReasoningEffort;` を追加。`toJson()` は非 `null` 時のみキー出力。`fromJson()` はキー欠落時 `null` 復元、文字列存在時は `ReasoningEffort.tryParse(raw)?.wireValue` で正規化（破損・未知値で起動クラッシュさせない）。再起動時の `cliExplicitReasoningEffort` 非復活契約は `ActorSessionManager`（`[D-1007]`）側で適用する（[40_specification.md](./40_specification.md) §3.3）。 |
| `PersonaContextLoader`<br>`packages/agent_drivers/lib/src/context/persona_context_loader.dart` | `_mergeFirstWinManifest` で `['preferredReasoningEffort', 'preferred_reasoning_effort']` を **`profile.yaml` > `AGENTS.md` > `SOUL.md`** の First-Win 順で抽出。全走査ファイルに対し `ReasoningEffort.parseOptional` を適用し、**不正型・未知文字列は即座に Fail-Closed**（`EINVAL: INVALID_PERSONA_MANIFEST`）。`kind == value` を最初に確定したソースを `fieldSources['preferredReasoningEffort']` へ記録。上位ソースで明示 `"default"` が指定された場合は `preferredReasoningEffort = null` でスロット確定し、下位ソースへのフォールバックを止める。 |
| `BoardCardMarkdownCodec`<br>`packages/agent_drivers/lib/src/board/board_card_markdown_codec.dart` | `encode()`: Frontmatter の `assignedModel:` 直後に `assigned_reasoning_effort: ${_yamlNullableScalar(safe.assignedReasoningEffort?.wireValue)}` を出力。`decode()`: `BoardCard.fromJson(merged)` へ委譲し、`assigned_reasoning_effort` / `assignedReasoningEffort` 双方を受理。旧 `card.md` でキー欠落時はエラーなく `null` 復元、不正文字列時は `FormatException('INVALID_REASONING_EFFORT: ...')` で Fail-Closed。 |

---

## 7. 単体テスト・確認手順一覧（`REQ-01`〜`REQ-04` 該当分）

外部クラウド API 実機疎通は [30_requirement.md](./30_requirement.md) §2 により合格必須ゲート対象外とし、一次資料（`docs/cheatsheet/llm_reasoning_effort.md` §5 未確認事項含む）突合＋モック HTTP 自動テストで検証する。

| 対象 REQ / 設計 ID | テストファイル（新規／追加） | 具体的確認ケース |
| :--- | :--- | :--- |
| **REQ-01** / `[D-1001]`, `[D-1002]`, `[D-1003]` | `packages/agent_kernel/test/reasoning_effort_test.dart`（新規） | ① 7 段階 `rank` 順序・`wireValue`・`openAiWireValue`（`off`→`"none"`）<br>② `tryParse`/`parseOptional`/`parseStrict`: 大文字小文字・空白トリム、`null`/`""`（`omitted`）と `"default"`（`explicitDefault`）の区別、`"none"`・未知文字列・数値型の `EINVAL` 拒否<br>③ `shiftToNearest`: 空集合 `ArgumentError`、各部分集合への最近傍シフト、同距離低側タイブレーク（`medium`→`{low, high}` が `low`）<br>④ 8 契約型（`LlmChatRequest`, `PersonaManifest`, `SpawnSpec`, `ChildRunningSnapshot`, `StackedTaskNode`, `BoardCard`, `LlmHookContext`, `LlmIoAuditRecord`）の JSON 往復・`null` 時キー省略・欠落キー後方互換・`SpawnSpec` 省略 vs `"default"` 区別・`BoardCard.copyWith(clearAssignedReasoningEffort: true)` |
| **REQ-02** / `[D-1004]` | `packages/agent_drivers/test/llm_router_reasoning_effort_test.dart`（新規） | ① `sys_llm_chat` 不正 `reasoningEffort` で副作用 0 の `EINVAL: INVALID_REASONING_EFFORT`<br>② 未指定・`"default"` が `null` として `LlmChatRequest`/`LlmHookContext` へ渡り `LlmIoAuditRecord` の 3 キーが省略されること<br>③ 指定時に `requestedReasoningEffort`/`effectiveReasoningEffort`/`reasoningEffortShifted` が成功・失敗・Hook ブロック経路すべてで記録されること |
| **REQ-02** / `[D-1005]` | `packages/agent_drivers/test/provider_reasoning_effort_test.dart`（新規） | ① 全 7 ドライバで `reasoningEffort == null` 時に現行完全一致 JSON（`B-01`）<br>② `OpenAiDriver`: 非 reasoning（`gpt-4o`/`4.1`）省略、全 9 ファミリ帯のシフト＆`off`→`"none"`<br>③ `OpenRouterDriver`: 汎用モデルの全 7 段階 `reasoning.effort` 出力（`reasoning_effort` 非出力）に加え、既知サブファミリシフト（`openai/o3`+`off`→`low`、`openai/gpt-4o`→`reasoning` 省略、`google/gemini-3-pro-preview`+`off`→`low`、Gemini 3+ 以外の `google/*` は汎用 7 段階・`thinkingBudget` 非生成）<br>④ `GeminiDriver`: 2.5 系で `thinkingConfig`/`thinkingBudget` 非出力（`B-03`）、3+ 各サブファミリのシフト、`temperature`/`maxOutputTokens`/`cachedContent` 共存<br>⑤ `OllamaDriver`: `off`→`think: false`（`B-04`）、`/api/show` 正キャッシュ 10 分／負キャッシュ 30 秒 TTL（モック clock）、`gemma4`/`qwen3.5`/`deepseek3.1`/未知モデルへの安全 boolean 射影（文字列誤送出 0）、`gpt-oss`・`qwen3.8`・非思考モデルの挙動<br>⑥ `NousPortalDriver`/`LocalOpenAiCompatDriver`: `null` 省略、指定時 `reasoning_effort` 出力 |
| **REQ-03**, **REQ-04** / `[D-1006]` | `packages/agent_drivers/test/session_snapshot_and_job_store_test.dart`<br>`packages/agent_drivers/test/execution_roots_and_config_fallback_test.dart`<br>`packages/agent_drivers/test/board_card_store_test.dart`（各追加） | ① `SessionModelState` 保存・復元・旧 `schemaVersion: 1` 欠落時 `null` 復元<br>② `PersonaContextLoader` `camelCase`/`snake_case`・`profile.yaml > AGENTS.md > SOUL.md` First-Win・`default` 下位抑止・不正値 Fail-Closed<br>③ `BoardCardMarkdownCodec` `assigned_reasoning_effort` 往復・旧 `card.md` 欠落時 `null`・不正値 `FormatException` |
| **REQ-01**, **REQ-07** / `[D-1001]` | 既存 `stage3_architecture_and_purity_test.dart` ＆ `dart analyze` / `dart test` | `packages/agent_kernel` 純粋性（`E3-1`）・依存方向・`stdout` 0 件・既存テスト全件パス |
