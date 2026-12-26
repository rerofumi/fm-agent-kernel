# 42. 詳細設計 — OS 内部疎結合配線（`Conference` / `Growth`）・プロファイル・RPC・`E3-1`〜`E3-7`・As-Built（`42_spec_os_internal_ports_profiles_and_purity.md`）

- **親仕様書**: [40_specification.md](./40_specification.md)
- **対象 REQ**: `REQ-06`, `REQ-07`, `REQ-08`, `REQ-09`
- **定義する設計項目**: `[D-3012]`〜`[D-3016]`
- **対象パッケージ**: `packages/agent_runtime`, `packages/agent_conference`, `packages/agent_growth`, `packages/agent_decision`, `packages/agent_wire`, `packages/agent_acp`, `packages/agent_workbench`, ルート構成・現行 5 文書

---

## 1. `ServiceHostRuntime` の疎結合内部 Decision 評価ポート契約（`REQ-09`）

D-3012: `ServiceHostRuntime` の疎結合内部 Decision 評価ポート（`RuntimeDecisionEvaluationPort`）契約とマウント連動・全モック互換設計

- **対応 REQ**: `REQ-09` (AC1, AC4)
- **対象ファイル**:
  - `packages/agent_runtime/lib/src/services/decision_evaluation_port.dart`（新規、`agent_runtime.dart` から export）
  - `packages/agent_runtime/lib/src/services/system_service.dart`
  - `packages/agent_acp/lib/src/acp_server.dart`（`AcpServer` および `_ScopedSystemServiceHost`）
  - `packages/agent_decision/lib/src/decision_system_service.dart`
  - 既存テストモック追従（機械検索で特定した全 5 箇所）:
    1. `packages/agent_runtime/test/service_registry_validation_test.dart`（`_FullStubSystemServiceHost`）
    2. `packages/agent_conference/test/conference_convene_and_service_test.dart`（`_FakeConferenceHost`）
    3. `packages/agent_growth/test/growth_system_service_test.dart`（`_FakeRuntimeHost`）
    4. `packages/agent_kanban/test/kanban_system_event_bus_test.dart`（`_CapturingSystemServiceHost`）
    5. `packages/agent_kanban/test/kanban_system_service_lifecycle_test.dart`（`_MockSystemServiceHost`）

### 1.1 `RuntimeDecisionEvaluationPort` の正確な Dart IF

`packages/agent_conference` および `packages/agent_growth` が `packages/agent_decision` を一切 import せずに（`E3-6` 全 42 順序対の相互 import `0` 件、Ring 0 差分 `0` 行）軽量二値ゲート評価を呼び出せるよう、`packages/agent_runtime` に以下の純粋データ型とポート IF を定義する。

```dart
import 'package:agent_kernel/agent_kernel.dart';

/// Bounded internal binary-predicate evaluation request issued by Ring 1
/// orchestrators (`Conference`, `Growth`) via `ServiceHostRuntime` ([D-3012]).
final class RuntimeDecisionPredicateQuery {
  const RuntimeDecisionPredicateQuery({
    required this.callerTag,
    required this.cwd,
    this.agentHomeDir,
    required this.stateText,
    required this.questionId,
    required this.instructions,
    this.trueDescription,
    this.falseDescription,
    this.priority = ExecutionPriority.normal,
    this.timeout = const Duration(seconds: 4),
    this.cancelToken,
  });

  /// Diagnostic origin identifier (e.g. `'conference.round_robin_intent'`, `'growth.retrospective_triage'`).
  final String callerTag;
  final String cwd;
  final String? agentHomeDir;
  final String stateText;
  final String questionId;
  final String instructions;
  final String? trueDescription;
  final String? falseDescription;
  final ExecutionPriority priority;
  final Duration timeout;
  final CancellationToken? cancelToken;
}

/// Normalized result of an internal binary-predicate gate evaluation ([D-3012]).
final class RuntimeDecisionPredicateOutcome {
  const RuntimeDecisionPredicateOutcome({
    required this.probability,
    this.confidence,
    required this.resolvedModel,
    required this.promptTokens,
  });

  final double probability;
  final double? confidence;
  final String resolvedModel;
  final int promptTokens;
}

/// Optional decoupled internal Decision evaluation port exposed on [ServiceHostRuntime] ([D-3012]).
abstract interface class RuntimeDecisionEvaluationPort {
  /// Synchronously checks local `.agent_os/models.json` and env credentials
  /// (strictly 0 HTTP calls) for `(cwd, agentHomeDir)`.
  bool isAvailableForScope({
    required String cwd,
    String? agentHomeDir,
  });

  /// Evaluates [query] through `DecisionDriver` with `ProviderExecutionQueue`
  /// lease arbitration, `SecretRedactor` registration, and [query.timeout].
  ///
  /// Fail-Open contract: returns `null` (and NEVER throws) whenever unmounted,
  /// disposed, unconfigured, missing credentials, cancelled, timed out, or on
  /// any HTTP/transport/parse failure.
  Future<RuntimeDecisionPredicateOutcome?> evaluatePredicateOrNull(
    RuntimeDecisionPredicateQuery query,
  );
}
```

### 1.2 `ServiceHostRuntime` 結線・マウント順非依存・非マウント時 0 HTTP 保証

1. **`ServiceHostRuntime` 拡張**:
   - `RuntimeDecisionEvaluationPort? get decisionEvaluationPort;`
   - `void setDecisionEvaluationPort(RuntimeDecisionEvaluationPort? port);`
2. **マウント連動とマウント順非依存（動的プロバイダ注入）**:
   - `AcpServer` では `DecisionSystemService` がマウントされているときのみ `DecisionSystemService.mountWith` が `runtime.setDecisionEvaluationPort(_internalPort)` を呼び、`DecisionSystemService.dispose()` が `runtime.setDecisionEvaluationPort(null)` で解除する。
   - **`--disable-service decision` や `--profile core` で `decision` が非マウントのときは、たとえ `.agent_os/models.json` に有効な `"decision"` が記述されていても `runtime.decisionEvaluationPort == null` のまま保たれ、内部ゲートからの HTTP 通信も厳密に `0` 回となる**。
   - `AcpServer` のマウント順（`growth` / `conference` が `decision` より先に `onMount` される）に一切依存しないよう、`ConferenceSystemService.mountWith` および `GrowthSystemService.mountWith` は値コピーではなく **関数ゲッター `decisionPortProvider: () => runtime.decisionEvaluationPort`** を `GroupChatOrchestrator` / `GrowthCoordinator` へ渡す。
3. **既存モック互換**:
   - `git grep -n "ServiceHostRuntime\|SystemServiceHost" packages/` で全数特定した全 7 実装クラス（本番 2：`AcpServer`, `_ScopedSystemServiceHost`、テストモック 5：`_FullStubSystemServiceHost`, `_FakeConferenceHost`, `_FakeRuntimeHost`, `_CapturingSystemServiceHost`, `_MockSystemServiceHost`）すべてに `decisionEvaluationPort` / `setDecisionEvaluationPort`（モック既定値 `null`）を明示実装し、`noSuchMethod` スタブ（特に `_FakeConferenceHost`）での実行時 `NoSuchMethodError` を完全に防止する。

---

## 2. `Conference` `brainstorm` ラウンドロビン発言者意図ゲート（`REQ-09`）

D-3013: `Conference` `brainstorm` ラウンドロビン発言者意図ゲート（`GroupChatOrchestrator`）と非介入・未読画像ポインタ維持・Fail-Open 契約

- **対応 REQ**: `REQ-09` (AC2, AC4)
- **対象ファイル**:
  - `packages/agent_conference/lib/src/conference_system_service.dart`
  - `packages/agent_conference/lib/src/group_chat_orchestrator.dart`

### 2.1 介入条件・非介入境界・軽量 `[PASS]` 不変条件

1. **コンストラクタ拡張（後方互換）**:
   - `GroupChatOrchestrator` にオプショナル引数 `this.decisionPortProvider`（`RuntimeDecisionEvaluationPort? Function()?`）、`this.roundRobinIntentThreshold = defaultRoundRobinIntentThreshold`（既定 `0.35`）、`this.decisionGateTimeout = const Duration(seconds: 4)` を追加する（未指定時は `null` で既存動作 100% 互換）。
   - `ConferenceSystemService.mountWith` で `_injectedOrchestrator == null` の場合に `decisionPortProvider: () => runtime.decisionEvaluationPort` を配線する。
2. **厳密な介入対象（`brainstorm` ラウンドロビン意図確認のみ）**:
   - **対象**: `ctx.protocol == ConferenceProtocol.brainstorm` かつ `_executeBrainstormParticipantTurn` の **`mode == _ParticipantTurnMode.roundRobinIntent`（`!isMention`, `addressedByMention == false`）のみ**。
   - **非介入（100% 既存動作維持）**:
     - 明示 `@mention` 指名ターンおよび初回デフォルト応答者ターン（`mode == _ParticipantTurnMode.mention`）
     - `ConferenceProtocol.delphi` および `ConferenceProtocol.debate` の全ステージ・全ターン
3. **ゲート評価フローと未読画像ポインタ保護・完全 Fail-Open**:
   - `_executeBrainstormParticipantTurn` の `!isMention` 分岐において、`_emitSpeakingState(..., activity: 'checking_intent', ...)` 送出直後・**`sessionManager.openOrRestoreSession` / `sessionManager.runPrompt`（生成 LLM 起動）の前** に以下を実行する：
     1. `final port = decisionPortProvider?.call();`
     2. `port == null || !port.isAvailableForScope(cwd: ctx.normCwd, agentHomeDir: ctx.normHome)` の場合: **追加 HTTP `0` 回**でそのまま既存の生成 LLM `[PASS]` 確認フローへ進む。
     3. 利用可能な場合:
        - Bot Home 上の対象ペルソナ定義（`PersonaContextLoader` によるオフライン `SOUL.md` / `ROLE.md` 要約、最大 `1,200` 文字）と未読タイムライン差分（`ctx.transcript.sublist(unseenStart)` の整形テキスト、最大 `6,000` 文字；添付画像メタデータ件数注記を含む）から `stateText` を組み立てる。
        - `try { outcome = await port.evaluatePredicateOrNull(RuntimeDecisionPredicateQuery(callerTag: 'conference.round_robin_intent', cwd: ctx.normCwd, agentHomeDir: ctx.normHome, stateText: stateText, questionId: 'should_speak', instructions: 'Should persona @$speakerPersonaId speak up now with a distinct, non-redundant specialist contribution to this brainstorm discussion instead of passing ([PASS])?', trueDescription: 'The persona has a distinct specialist insight, answer, or correction not yet covered in the recent transcript.', falseDescription: 'Recent messages already cover the point or do not need input from this persona right now.', priority: ExecutionPriority.high, timeout: decisionGateTimeout, cancelToken: ctx.round.cancelSource.token)); } catch (_) { outcome = null; }`
        - `if (ctx.round.cancelSource.token.isCancelled) { ctx.stopReason = 'cancelled'; return _ParticipantTurnOutcome.halt; }`
     4. **閾値未満（`outcome != null && outcome.probability < roundRobinIntentThreshold`）→ 生成 LLM `0` 回の軽量 `[PASS]`**:
        - `sessionManager.openOrRestoreSession` / `runPrompt` を呼ばず（生成 LLM 呼び出し `0` 回・タイムライン書込 `0` 件・`botTurnCount` 消費 `0`）：
        - `ctx.passCount += 1;`
        - `ctx.lastSeenIndexByPersona[speakerPersonaId] = ctx.transcript.length;`
        - **`ctx.lastCommittedImageIndexByPersona[speakerPersonaId]` は一切更新しない**（`[D-1713]` / `RV-002` の既存 `[PASS]` 不変条件を完全維持し、次回 `@mention` 指名時に未読画像が失われないようにする）。
        - `_emitSpeakingState(agentHomeDir: ctx.normHome, protocol: ctx.protocol.wireValue, personaId: speakerPersonaId, activity: 'passed', botTurnCount: ctx.botTurnCount, maxBotTurns: ctx.maxBotTurns);`
        - `return _ParticipantTurnOutcome.passed;`
     5. **閾値以上（`outcome != null && outcome.probability >= roundRobinIntentThreshold`）または `outcome == null`（タイムアウト／HTTP 5xx／接続エラー等の Fail-Open）**:
        - そのまま既存の `openOrRestoreSession` → `runPrompt` フローへ透過的に進む（議論を決して停止・失敗させない）。

---

## 3. `Growth` 事後内省トリアージと必須内省強制バイパス（`REQ-09`）

D-3014: `Growth` 事後内省トリアージ（`GrowthCoordinator`）と必須 3 系統強制バイパス・非 LLM テレメトリ維持・Fail-Open 契約

- **対応 REQ**: `REQ-09` (AC3, AC4)
- **対象ファイル**:
  - `packages/agent_growth/lib/src/growth_system_service.dart`
  - `packages/agent_growth/lib/src/growth_coordinator.dart`

### 3.1 トリアージ適用範囲と絶対バイパス 3 系統

1. **コンストラクタ拡張（後方互換）**:
   - `GrowthCoordinator` にオプショナル引数 `this.decisionPortProvider`（`RuntimeDecisionEvaluationPort? Function()?`）、`this.retrospectiveTriageThreshold = defaultRetrospectiveTriageThreshold`（既定 `0.35`）、`this.decisionTriageTimeout = const Duration(seconds: 4)` を追加し、`GrowthSystemService.mountWith` から `decisionPortProvider: () => runtime.decisionEvaluationPort` を配線する。
2. **必須内省の強制バイパス不変条件（トリアージを一切呼ばず 100% 内省ジョブを実行する経路）**:
   以下の 3 系統（および `memory_consolidate` ジョブ）では **Decision トリアージによるスキップを絶対に行わず、必ず従来どおり `jobPort.enqueue` → `ws-retro-*` 内省を実行** する：
   - **系統 a) 明示 `reflect` 要求**: `triggerReflectNow` および `triggerReflectForPersona`（`triggerReason == 'manual_reflect'`）。
   - **系統 b) ロールバックおよび `suspectTentativeSkills` 非空ターン**: `onRollbackTriggered` / `handleRollbackCompletedEvent`（`triggerReason == 'rollback'`, `distilled.outcome == 'rolled_back'`）、ならびに `distilled.suspectTentativeSkills.isNotEmpty` となる全ケース。
   - **系統 c) `kanban.learning_confirmed` の手戻り**: `outcomeKind == 'card_rework'`（`triggerReason == 'card_rework'`）。
3. **自動 `retrospective` トリアージ（`ws-retro-*` 作成前ゲート）とテレメトリ維持・Fail-Open**:
   - **対象経路**: アイドル満了／セッション退避による `_flushPendingBuffer`（`triggerReason: 'idle_after_task' | 'session_evicted'`）および `handleKanbanLearningConfirmedEvent` の通常完了（`outcomeKind == 'card_done'`, `triggerReason: 'card_done'`）のうち、`distilled.suspectTentativeSkills.isEmpty` の自動 `retrospective` 投入直前。
   - **非 LLM スキルテレメトリ・自動昇格の維持**: `onTurnCompleted` および `handleKanbanLearningConfirmedEvent` 内の `_runTelemetryUpdate`（スキル使用回数・成功数記録および `tentative -> verified` 自動昇格）はトリアージ判定より前に完了しているため、トリアージで `ws-retro-*` 作成・LLM 内省をスキップしても非 LLM スキルテレメトリ更新と自動昇格は **100% 維持** される。
   - **評価と Fail-Open 規則**:
     1. `final port = decisionPortProvider?.call();`
     2. `if (isDisposed)` → `null`。`port == null || !port.isAvailableForScope(cwd: normalizedHome, agentHomeDir: normalizedHome)` の場合は **追加 HTTP `0` 回**で従来どおり `jobPort.enqueue(...)` を実行する。
     3. 利用可能な場合:
        - `DistilledTrajectory.renderPromptMarkdown()`（秘密マスク・トークン上限キャップ済み）を `stateText` として、`port.evaluatePredicateOrNull(RuntimeDecisionPredicateQuery(callerTag: 'growth.retrospective_triage', cwd: normalizedHome, agentHomeDir: normalizedHome, stateText: distilled.renderPromptMarkdown(), questionId: 'has_reusable_learning', instructions: 'Does this completed task trajectory contain non-trivial friction, error recovery, multi-step architectural insight, or reusable domain procedure worth extracting into a persistent skill or episodic memory?', trueDescription: 'Contains reusable workflow lessons, recovered friction/errors, or durable project knowledge worth recording.', falseDescription: 'Routine/trivial execution with no new reusable skill or durable lesson to extract.', priority: ExecutionPriority.low, timeout: decisionTriageTimeout))` を `try/catch` 隔離下で呼び出す。
     4. `outcome != null && outcome.probability < retrospectiveTriageThreshold`:
        - `triageSkippedCount += 1`（`buildCompactStatus()` に `'triageSkippedCount': _triageSkippedCount` として公開）を記録し、`jobPort.enqueue` をスキップして `null` を返す（**隔離 `ws-retro-*` ワークスペース作成 `0` 回・生成 LLM 内省実行 `0` 回**）。
     5. `outcome == null`（エラー／タイムアウト／キャンセル）または `outcome.probability >= retrospectiveTriageThreshold`:
        - **完全 Fail-Open**: 従来どおり `jobPort.enqueue(...)` を実行し、自律成長を決して止めない。

---

## 4. 起動プロファイル・CLI フラグ・`_fm_agent_os/decision/status`（フル 65 RPC）・EventBus（`REQ-06`）

D-3015: 確定 3 段階プロファイル（`full` 7 / `coding` 5 / `core` 0）・CLI フラグ・`_fm_agent_os/decision/status` RPC（フル 65 RPC）・`serviceStatus.decision`・`decision.*` EventBus

- **対応 REQ**: `REQ-06` (AC1, AC2, AC3)
- **対象ファイル**:
  - `packages/agent_wire/lib/src/acp_protocol_constants.dart`
  - `packages/agent_decision/lib/src/rpc/decision_rpc_handlers.dart`（新規）
  - `packages/agent_decision/lib/src/decision_system_service.dart`
  - `packages/agent_acp/pubspec.yaml`（`agent_decision: ^0.1.0` 追加）
  - `packages/agent_acp/lib/src/server/service_profile_resolver.dart`
  - `packages/agent_acp/lib/src/acp_server.dart`
  - `packages/agent_acp/lib/src/cli/context_inspect_subcommand.dart`
  - `packages/agent_workbench/lib/src/kanban_cli_runner.dart`

### 4.1 確定 3 段階プロファイルと全 3 バイナリ CLI フラグ統一

1. **既知サービス ID（7 種）**:
   - `kKnownBuiltinServiceIds`（`service_profile_resolver.dart`）および Pure-Wire `KanbanCliRunner._allowedServiceIds`（`kanban_cli_runner.dart`）を以下の 7 種に更新する：
     `{'kanban', 'shared_board', 'observer', 'growth', 'conference', 'mcp_hub', 'decision'}`
2. **確定プロファイル既定集合**:
   - `ServiceProfile.core`: `{}`（**0 サービス**）
   - `ServiceProfile.coding`: `{'kanban', 'shared_board', 'observer', 'mcp_hub', 'decision'}`（**5 サービス**、昇順: `['decision', 'kanban', 'mcp_hub', 'observer', 'shared_board']`）
   - `ServiceProfile.full`: `{'kanban', 'shared_board', 'observer', 'growth', 'conference', 'mcp_hub', 'decision'}`（**7 サービス・既定**、昇順: `['conference', 'decision', 'growth', 'kanban', 'mcp_hub', 'observer', 'shared_board']`）
3. **ヘルプ文言とマウント配線**:
   - `ServiceProfileResolver.addProfileFlags` および `KanbanCliRunner.buildArgParser` の `--profile` ヘルプを `'Built-in Ring 1 service profile: full (all 7) | coding (kanban+shared_board+observer+mcp_hub+decision, no growth/conference) | core (none).'`、`--enable-service` / `--disable-service` ヘルプに `decision` を追加する（未知 ID・欠落値は全 3 バイナリ＋`context inspect` で `exitCode = 64`）。
   - `AcpServer`（`config.enabledServiceIds` 分岐およびデフォルト分岐）と `ContextInspectSubcommand` に `DecisionSystemService(clock: config.clock)` / `DecisionSystemService()` を追加する。

### 4.2 Plane 2 `_fm_agent_os/decision/status` RPC（フル構成 65 RPC）・`serviceStatus.decision`・`decision.*` EventBus

1. **読み取り専用 `_fm_agent_os/decision/status`（1 ルート追加 → フル構成 65 RPC）**:
   - `AcpMethods.decisionStatus = '_fm_agent_os/decision/status'` を `acp_protocol_constants.dart` に追加し、`DecisionSystemService.manifest.rpcMethods` に `{AcpMethods.decisionStatus}` を宣言する。
   - フル構成 RPC ルート数: コア **26** ＋ Ring 1 **39**（`kanban` 20 + `shared_board` 5 + `observer` 2 + `growth` 5 + `conference` 2 + `mcp_hub` 4 + **`decision` 1**）= **65 RPC ルート**。
   - `decision` 非マウント時（`--profile core` / `--disable-service decision`）は `AcpRpcRouter` が **`-32601 Method not found`** で Fail-Closed 拒否する。
   - リクエスト `params`: `{cwd?: string, agentHomeDir?: string, sessionId?: string}`（アクティブスコープへフォールバック解決、HTTP 通信 **`0` 回**）。
   - レスポンス JSON（**API キー生値・URL `userInfo`・クエリ文字列等の秘密情報は一切含めない**）:
     ```json
     {
       "serviceId": "decision",
       "configured": true,
       "enabled": true,
       "available": true,
       "unavailableReason": null,
       "sourcePath": "<redacted_or_normalized_models_json_path>",
       "model": "local-ollama/d3:4b",
       "provider": "local-ollama",
       "wireFormat": "auto",
       "effectiveWireFormat": "systemone",
       "baseUrlOrigin": "http://127.0.0.1:11434",
       "apiKeyEnv": null,
       "hasApiKey": false,
       "maxQuestionsPerCall": 64,
       "queueBucketId": "local-ollama",
       "stats": {
         "evaluateCalls": 3,
         "rankCalls": 2,
         "internalGateCalls": 5,
         "totalHttpRequests": 10,
         "totalQuestionsEvaluated": 41,
         "totalPromptTokens": 8420,
         "totalCostMicroUsd": 0,
         "errorCount": 0
       }
     }
     ```
2. **`_fm_agent_os/status` (`serviceStatus.decision`)**:
   - `DecisionSystemService.contributeStatus({session})` はアクティブ／セッションスコープに対する `{'serviceStatus': {'decision': {'configured': ..., 'available': ..., 'model': ..., 'effectiveWireFormat': ..., 'evaluateCalls': ..., 'rankCalls': ..., 'internalGateCalls': ..., 'totalHttpRequests': ..., 'totalQuestionsEvaluated': ..., 'errorCount': ...}}}`（HTTP `0` 回・秘密情報ゼロ）を返却する。
3. **`SystemEventBus` (`decision.*`)**:
   - `ScopedEventBus`（所有権 `'decision.*'`）へ以下の秘密マスク済み JSON 互換イベントを配信する（評価対象コンテンツ本文・画像データ・API キーは一切含めない）：
     - `decision.evaluated`: `{source: 'evaluate' | 'rank' | 'internal_gate', callerTag?: string, model: string, provider: string, questionCount: int, candidateCount?: int, httpRequests: int, promptTokens: int, costMicroUsd: int, durationMs: int}`
     - `decision.error`: `{source: 'evaluate' | 'rank' | 'internal_gate', callerTag?: string, model?: string, reason: string, recoverable: bool, message: string (SecretRedactor 適用済み)}`

---

## 5. Ring 0 不変・14 パッケージ `E3-1`〜`E3-7`（42 順序対）・3 `.exe` 検証・As-Built 同期（`REQ-07`, `REQ-08`）

D-3016: Ring 0 差分 0 行・コア 43 syscall 不変・`E3-1`〜`E3-7` 14 パッケージ（7 Ring 1 = 42 順序対）拡張・3 AOT `.exe` クリーン `PATH` 実観測・As-Built 5 文書同期

- **対応 REQ**: `REQ-07` (AC1, AC2, AC3, AC4), `REQ-08`
- **対象ファイル**:
  - `pubspec.yaml`, `mise.toml`（`packages/agent_decision` 追加 — 14 パッケージ構成）
  - `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`
  - 既存契約テスト追従（機械検索で特定済みの全対象：親仕様 [40_specification.md](./40_specification.md) §5.2 参照）
  - `docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md`

### 5.1 アーキテクチャ純粋性検査（`E3-1`〜`E3-7`）の 14 パッケージ拡張仕様

1. **Ring 0 差分 0 行 & コア固定 43 syscall**:
   - `git diff 41491cc -- packages/agent_kernel/` が完全に空（0 行）であること。
   - `SyscallCatalog.coreEntries.length == 43` および `kAcpSyscallCatalog.length == 42` が不変であること。
2. **`stage3_architecture_and_purity_test.dart` の拡張**:
   - **`E3-1`**: ルート `pubspec.yaml` のワークスペース一覧に `packages/agent_decision`（計 14 パッケージ）が含まれ、`agent_wire` / `agent_kernel` / `agent_domain` の `pubspec.yaml` および `lib/` import 禁止リストに `agent_decision` を追加する。
   - **`E3-3`**: `engineDirs` に `packages/agent_decision/lib` を追加し、直接 `stdout` シンク参照が **0 件**であることを強制する。
   - **`E3-4`**: `agent_workbench` の `pubspec.yaml` および推移 import 検査の禁止リストに `agent_decision` を追加する。
   - **`E3-6`**:
     - `ring1Packages` を **7 パッケージ**（`agent_kanban`, `agent_shared_board`, `agent_observer`, `agent_growth`, `agent_conference`, `agent_mcp_hub`, `agent_decision`）へ拡張する。
     - Check 1/3/3b: コア 5 パッケージおよび `agent_workbench` が `package:agent_decision`・Ring 1 サービス固有シンボル（`DecisionSystemService`, `DecisionAvailabilityResolver`, `DecisionTargetResolver`, `OwnSessionIoSpillReader`, `DecisionRankBatcher`, `DecisionCommandSpecs`, `DecisionRpcHandlers`）・サービス固有ワイヤ文字列（`'svc:decision'`, `'cap_svc_decision'`, および `agent_wire` 以外の `'_fm_agent_os/decision/'`）を一切参照しないことを検査する（※コア層に正当に属する `DecisionDriver` / `DecisionModelConfig` / `RuntimeDecisionEvaluationPort` 等とは明確に区別した正規表現とする）。
     - Check 4: 全 7 Ring 1 パッケージ間の相互依存・相互 `package:` import が **全 `7 × 6 = 42` 順序対**（`agent_conference` ⇄ `agent_decision`、`agent_growth` ⇄ `agent_decision` を含む全組）で **0 件**（`expect(checkedPairs, equals(42))`）であることを自動検査する。
   - **`E3-7`**: `DecisionSystemService` の `ServiceManifest`（`serviceId: 'decision'`, `direct: 0`, `discoverable: 2`［`evaluate`, `rank`］, `hidden: 0`, `rpcMethods: {'_fm_agent_os/decision/status'}`）と JSON ラウンドトリップ契約検査を追加する。

### 5.2 SDK 除外クリーン `PATH` 3 AOT `.exe` 実観測と As-Built 5 文書同期

1. **ビルド＆クリーン `PATH` 実観測**:
   - `mise.toml` の `build:daemon`, `build:cli`, `test`（および説明文 `13` → `14`）に `packages/agent_decision` を追加し、`mise run build` と `mise run check` を通過させる。
   - `dart` / `mise` を除外したクリーン `PATH` 環境で以下を検証する：
     - 3 `.exe`（`agent_os_daemon.exe`, `acp_cli_client.exe`, `acp_kanban_app.exe`）および `acp_cli_client.exe context inspect --help` の `--help` 出力に `decision` と 7 サービスプロファイル表記が含まれること。
     - `acp_cli_client.exe context inspect --json`（HTTP 0 回）にて、`.agent_os/models.json` 未設定時は `decision` の `estimatedToolSchemaTokens == 0` かつ `estimatedServiceIndexTokens == 0`、有効設定時は `direct: 0, discoverable: 2, estimatedToolSchemaTokens: 0, estimatedServiceIndexTokens > 0` が観測されること。
     - `agent_os_daemon.exe` の `--disable-service decision` および `--profile core` 起動時に `_fm_agent_os/decision/status` が `-32601` で Fail-Closed となり、`stdout` が 100% 純粋な JSON-RPC 2.0 NDJSON であること。
     - `acp_kanban_app.exe`（既定および `--disable-service decision`）が `KANBAN_READY` で正常起動・応答すること。
2. **As-Built 現行 5 文書同期（`REQ-08`）**:
   - `docs/service_architect.md`, `docs/architect.md`, `docs/ref_kernel.md`, `docs/ref_cli.md`, `docs/ref_app.md` を実装確定仕様へ同期し、14 パッケージ構成・コア固定 43 syscall（`kAcpSyscallCatalog` 42）・Ring 0 差分 0 行・7 本番 Ring 1 サービス（42 順序対）・フル 65 RPC ルート・`agent_decision`（未設定 `0 tok`・`evaluate`/`rank`・意味的データダイオード・ACL／`io_spill`／`mediaId` 境界・許可 Ring／セッション範囲・`_fm_agent_os/decision/status`）・`DecisionDriver` 6 プロバイダ＆`models.json` `"decision"`（兼務 `gpt-6-luna` 扱い含む）・`RuntimeDecisionEvaluationPort` 経由の `Conference` 発言ゲート＆`Growth` 内省トリアージ（強制バイパス＆Fail-Open）・プロファイル（`core` 0 / `coding` 5 / `full` 7）を反映し、後続移管事項（音声入力、`DirtySwap` / `Hook V2` 追加連携等）と明確に区別する。

---

## 6. 確認手順（`REQ-06`, `REQ-07`, `REQ-08`, `REQ-09` 対応）

1. **`Conference` ＆ `Growth` OS 内部配線テスト（`packages/agent_conference/test/` および `packages/agent_growth/test/`、`E1`）**:
   - `GroupChatOrchestrator`: `brainstorm` ラウンドロビン意図確認でのみゲートが呼ばれ、低確率時に生成 LLM 0 回で軽量 `[PASS]` 収束＆未読画像 `lastCommittedImageIndexByPersona` 非更新、高確率時に生成ターン実行、明示 `@mention` および `delphi` / `debate` でゲート非介入、未設定／非マウント時 0 HTTP、Decision タイムアウト／HTTP 500 時に例外なく通常の生成 `[PASS]` 確認へ Fail-Open フォールバックすることを検証する。
   - `GrowthCoordinator`: 自動 `retrospective` で低確率平凡ターンの `ws-retro-*` 作成・内省 LLM がスキップされ非 LLM スキルテレメトリ更新・昇格は維持されること、高確率ターンは内省実行されること、**明示 `reflect`・ロールバック・`suspectTentativeSkills` 非空・`kanban.learning_confirmed` `card_rework` の全系統がトリアージを強制バイパスして必ず内省実行されること**、未設定／非マウント時 0 HTTP、Decision 障害時に Fail-Open で通常内省が実行されることを検証する。
2. **プロファイル・65 RPC・Workbench・純粋性・3 `.exe` 検証（`E1`, `E2`, `E3`）**:
   - `packages/agent_acp/test/decision_service_integration_test.dart`（新規）および更新した既存プロファイル／RPC／純粋性テスト群、`packages/agent_workbench/test/kanban_cli_runner_profile_test.dart`、`mise run build`、`mise run check` を実行する（`E1`）。
   - `git diff 41491cc -- packages/agent_kernel/` が 0 行であること、クリーン `PATH` 上での 3 `.exe` 実起動観測（`E2`）、および現行 5 文書の突合（`E3`）を確認する。
