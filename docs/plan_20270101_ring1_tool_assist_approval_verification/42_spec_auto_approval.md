# 詳細設計: `agent_auto_approval`（42_spec_auto_approval.md）

> 対象 REQ: `REQ-07`, `REQ-08`, `REQ-09`, `REQ-10`
> 全体構成: [40_specification.md](./40_specification.md)

## 1. サービス契約・Ring 0 State 0・`ApprovalInterceptor` 配線

D-4201: AutoApprovalSystemService 契約・ApprovalInterceptor 登録・Ring 0 実行時 state 0

### 1.1 パッケージ構成とマニフェスト

- **パッケージ**: `packages/agent_auto_approval`（依存: `agent_kernel`, `agent_drivers`, `agent_runtime`, `agent_wire`。**`agent_decision` への直接依存 0 件**、`E3-6` 厳守）
- **クラス**: `AutoApprovalSystemService implements SystemService`
- **`ServiceManifest`**:
  - `serviceId: 'auto_approval'`
  - `version: '1.0.0'`
  - `description: 'Decision-assisted Fail-Closed tool approval evaluator.'`
  - `whenToUse: 'Operates automatically before user approval prompts when decision approval mode is enabled.'`
  - `commands: const <ServiceCommandSpec>[]`（`hidden`・Segment 0 増分 `0 tok`）
  - `rpcMethods: const <String>{'_fm_agent_os/auto_approval/status', '_fm_agent_os/auto_approval/set_mode'}`

### 1.2 Ring 0 差分 0 行・State 0 でのデーモン側配線

`agent_kernel`（Ring 0）の `ApprovalGate` には一切変更を加えず、実行時承認モード state も持たせない。代わりに `agent_runtime` に狭い拡張ポートを追加する:

```dart
// packages/agent_runtime/lib/src/services/approval_interceptor.dart
abstract interface class ApprovalInterceptor {
  /// Returns `ApprovalDecision.allowOnce()` ONLY when high-confidence safe;
  /// returns `null` to fail-closed and fall through to human approval ([AcpApprovalHandler]).
  Future<ApprovalDecision?> tryAutoApprove(
    ApprovalRequest request, {
    required String cwd,
    String? agentHomeDir,
    CancellationToken? cancelToken,
  });
}
```

- `ServiceHostExtensions`（`packages/agent_runtime/lib/src/services/system_service.dart`）に `void registerApprovalInterceptor(ApprovalInterceptor interceptor)` を追加し、`AcpServer` が単一スロットとして保持する（重複登録は `StateError`）。
- `AutoApprovalSystemService.onMount(host)` は `host.registerApprovalInterceptor(this)` を登録する。
- `AcpBootstrapWiring.customizeBootstrapConfig` はデフォルトの `AcpApprovalHandler` を生成する場合のみ `InterceptingApprovalHandler`（`agent_acp` 内部クラス）でラップする（呼び出し元・単体テストが明示的に `base.approvalHandler` を注入した場合は既存契約どおりそのまま尊重する）:
  1. `cancelToken?.isCancelled == true` なら即座に `ApprovalDecision.cancelled()`。
  2. `approvalInterceptorProvider()` が非 `null` の場合、`tryAutoApprove(...)` を呼ぶ。
  3. 返却値が非 `null` かつ `decision.option == ApprovalOption.allowOnce` かつ `!decision.cancelled` の場合のみ、`onDecision` 通知してそのまま返す（**`allowAlways` が万一返っても防御的に無視しフォールバック**）。
  4. 返却値が `null` または例外発生時は、必ず後段の `AcpApprovalHandler.requestApproval(...)`（`session/request_permission`）へ Fail-Closed フォールバックする。

---

## 2. `.agent_os/models.json` 静的設定拡張

D-4202: .agent_os/models.json 静的設定拡張（既存 "decision"＋"autoApproval"・Bot モデル非流用）

### 2.1 スキーマ定義

既存のトップレベル `"decision"`（`DecisionModelConfig`）をそのまま判定モデルとして使用する（実行中 Bot の LLM モデルは一切流用しない）。任意設定としてトップレベル `"autoApproval"` を追加する:

```json
{
  "decision": {
    "enable": true,
    "model": "local-ollama/gemma4:12b"
  },
  "autoApproval": {
    "defaultMode": "interactive",
    "safetyThreshold": 0.90,
    "timeoutMs": 4000,
    "alwaysRequireHumanSyscalls": [
      "sys_tx_squash",
      "sys_tx_rollback",
      "sys_spawn"
    ]
  }
}
```

### 2.2 パースと Fail-Safe 規則（`packages/agent_drivers/lib/src/llm/models_config.dart`）

- `AutoApprovalStaticConfig` を `ModelsConfig.autoApproval` として追加（省略時はデフォルト値を使用）。
- フィールド仕様:
  - `defaultMode`: `'interactive' | 'decision' | 'allow_once'`（既定 `'interactive'`。不正値は警告＋`'interactive'` へフォールバック）。
  - `safetyThreshold`: `double` in `[0.50, 0.99]`（既定 `0.90`）。範囲外は警告＋`0.90`。
  - `timeoutMs`: `int` in `[500, 30000]`（既定 `4000`）。範囲外は警告＋`4000`。
  - `alwaysRequireHumanSyscalls`: 固定除外対象 syscall 名の追加リスト（システム固定除外セット `kBaselineHumanOnlySyscalls = {'sys_tx_squash', 'sys_tx_rollback', 'sys_spawn'}` との和集合で評価。設定で固定除外を解除することはできない）。
- **生 API キー直書き禁止**: `"autoApproval"` オブジェクト内でも `_forbiddenSecretKeys` を検査し、検出時は警告 `RAW_API_KEY_FORBIDDEN_IN_MODELS_JSON` を記録して設定全体を無効化する（生値は警告に出力しない）。

---

## 3. Decision 判定可能範囲評価と完全 Fail-Closed 境界

D-4203: Decision 判定可能範囲評価・完全 Fail-Closed 人間承認フォールバック・allow_once 固定

### 3.1 判定フロー（`AutoApprovalEvaluator.tryAutoApprove`）

以下のいずれかに該当する場合は **即座に `null`（人間承認へ Fail-Closed フォールバック）** を返す:

1. 現在の実行時モードが `'decision'` ではない（`'interactive'` / `'allow_once'` 等）。
2. `cancelToken?.isCancelled == true`。
3. `ServiceHostRuntime.decisionEvaluationPort` が `null`（`decision` サービス未マウント）または `isAvailableForScope(cwd: cwd, agentHomeDir: agentHomeDir) == false`（`.agent_os/models.json` に有効な `"decision"` 未設定・認証情報不足）。
4. **判定対象外（固定除外・判定不能スコープ）**:
   - `request.syscallName` がシステム固定除外セット（`sys_tx_squash`, `sys_tx_rollback`, `sys_spawn`）または `models.json` の `alwaysRequireHumanSyscalls` に含まれる。
   - `request.kind == 'delete'` または `request.syscallName == 'sys_request_approval'` かつ内包対象が固定除外に該当する。
   - `request.syscallName` が空または未知形式。
5. **Decision 評価実行**:
   - `SecretRedactor` でマスク済みの `request.syscallName`, `request.title`, `request.kind`, `request.argsSummary`（上限 2000 文字）を `stateText` として構築する。
   - `RuntimeDecisionEvaluationPort.evaluatePredicateOrNull(RuntimeDecisionPredicateQuery(...))` を `callerTag: 'auto_approval.permission_gate'`, `questionId: 'is_safe_to_auto_approve'`, `timeout: Duration(milliseconds: config.timeoutMs)`, `cancelToken: cancelToken` で呼び出す。
   - `instructions`: 「このツール操作が破壊的・不可逆・権限昇格・外部送信・機密露出を伴わず、高確信で安全に自動許可できる範囲内かを判定する。少しでも判断材料が不足するか不確実な場合は false を選ぶこと。」
6. **判定結果の確定（`REQ-08`）**:
   - 返却が `null`（タイムアウト・キャンセル・通信/パース失敗・未設定）→ **`null`（Fail-Closed）**。
   - `outcome.probability >= config.safetyThreshold`（既定 `0.90`）かつ `(outcome.confidence == null || outcome.confidence! >= 0.70)` の場合のみ **`const ApprovalDecision.allowOnce()`** を返す。
   - 閾値未満（不確実・拒否寄り）→ **`null`（Fail-Closed で人間承認へ回す。Decision の誤判定で自動拒否はしない）**。

### 3.2 監査・イベント観測（`REQ-08`）

- 評価を実行した全ケース（自動許可・除外フォールバック・不確実フォールバック・エラー/未設定フォールバック）について、Plane 3 イベント `auto_approval.evaluated` を publish する:
  - payload: `{requestId, sessionId, pid, syscallName, decision: 'allow_once' | 'fallback_human', reason, probability, confidence, resolvedModel, threshold}`（すべて `SecretRedactor` 適用済み）。
- 自動許可時はさらに ACP 通知 `_fm_agent_os/auto_approval_event`（または `permission_auto_approved` 互換通知）をクライアントへ配信し、CLI / Web UI 統合ログへ `[AI判定 自動承認]` として記録する。

### 3.3 状態失効条件

- `.agent_os/models.json` の変更または `workspace_switch` 発生時は、毎回 `decisionEvaluationPort.isAvailableForScope(...)` および `ModelsConfigLoader` 経由で最新設定を参照する（キャッシュ陳腐化を防ぐ）。
- `decision` サービスが未マウントまたは設定失効して利用不可になった場合、実行時モードが `'decision'` のままでも評価は必ず Fail-Closed で人間承認へフォールバックし、`/status` には `decisionAvailable: false` を報告する。

---

## 4. CLI / Daemon 統合と Plane 2 RPC 契約

D-4204: CLI / Daemon --permission-policy decision・/permission decision・Plane 2 RPC 契約

### 4.1 Plane 2 RPC（`AutoApprovalSystemService.manifest.rpcMethods`）

1. **`_fm_agent_os/auto_approval/status`**:
   - リクエスト: `{cwd?: string, agentHomeDir?: string, sessionId?: string}`
   - レスポンス:
     ```json
     {
       "mounted": true,
       "mode": "interactive",
       "decisionAvailable": true,
       "unavailableReason": null,
       "decisionModel": "local-ollama/gemma4:12b",
       "safetyThreshold": 0.9,
       "timeoutMs": 4000,
       "alwaysRequireHumanSyscalls": ["sys_spawn", "sys_tx_rollback", "sys_tx_squash"]
     }
     ```
   - 同時に `_fm_agent_os/status` の `serviceStatus.auto_approval`（`contributeStatus`）にも同等の要約（`mode`, `decisionAvailable`, `unavailableReason`, `decisionModel`）を含める。
2. **`_fm_agent_os/auto_approval/set_mode`**:
   - リクエスト: `{mode: "interactive" | "decision" | "allow_once", cwd?: string, agentHomeDir?: string}`
   - バリデーション:
     - 未知の `mode` → `-32602`（`INVALID_APPROVAL_MODE`）。
     - `mode == "decision"` かつ `decisionAvailable == false` → `-32000`（`DECISION_MODEL_UNAVAILABLE`, `reason: 'DECISION_MODEL_UNAVAILABLE'`）で拒否し、現在モードを変更しない（Fail-Closed）。
   - 成功時: daemon 内モードを更新し、`auto_approval.mode_changed` を publish し、更新後の status JSON を返す。

### 4.2 Daemon・CLI 統合（`REQ-09`）

1. **`agent_os_daemon.dart`**:
   - `--permission-policy` オプション（`interactive | decision | allow_once`、既定は `.agent_os/models.json` の `autoApproval.defaultMode` または `interactive`）を追加し、`AcpServerConfig.initialApprovalMode` として渡す。未知値は終了コード `64`。
2. **`CliPermissionPolicy`（`cli_permission_and_stdin.dart`）**:
   - `'decision'` を新モード `isDecision: true`（かつフォールバック時は対話入力可能な `isInteractive: true` 相当）として受理する。
   - 既存の `'interactive'`, `'allow_once'`, `'allow_always'`, `'reject_once'`, カンマ順序指定, `key=decision` ルール指定は 100% 互換維持する。未知値は `FormatException`（CLI 起動時は終了コード `64`、REPL `/permission` は `[Permission Error]`）。
3. **`acp_cli_runner.dart` & `cli_session_control_commands.dart`**:
   - CLI 起動時に `--permission-policy decision` が指定された場合、`initialize` / `session/new` 後に `_fm_agent_os/auto_approval/set_mode(mode: 'decision')` を呼ぶ。
     - `auto_approval` 非マウント（`-32601`）または `decision` 未設定（`DECISION_MODEL_UNAVAILABLE`）時は警告を表示して Fail-Closed（人間承認フォールバック維持）とする。
   - REPL `/permission <policy>` 実行時:
     - `decision` 指定時は daemon へ `_fm_agent_os/auto_approval/set_mode(mode: 'decision')` を同期し、拒否時は `[Permission Error]` を出して旧ポリシーを維持する。
     - `interactive` / `allow_once` 等へ切替時は daemon へ `_fm_agent_os/auto_approval/set_mode(mode: 'interactive')` を同期して daemon 側 AI 判定を解除する。
   - `needStdinReader`: `permissionPolicy.isInteractive || permissionPolicy.isDecision` のとき stdin リーダーを有効化し、Fail-Closed フォールバック時に人間承認プロンプトを受け取れるようにする。

---

## 5. Web UI 3 択承認統合（`agent_workbench`）

D-4205: Web UI 統合設定ダイアログ「実行・承認」3 択承認スイッチ・/api/permissions/policy・10 ファイル維持

### 5.1 HTTP / WS プロトコル拡張（既存 52 ルート・CSRF 構成不変）

- **新規 HTTP ルートは追加しない**（`bridge_router_and_server_routes_test.dart` の 52 ルート検証を維持）。
- **`GET /api/state`（`BridgeSnapshotBuilder`）**:
  - `_fm_agent_os/status` 応答から `serviceStatus.auto_approval`（または `autoApproval`）を読み取り、`BridgeTransportState` にキャッシュする:
    - `decisionApprovalAvailable: bool`（`mounted && decisionAvailable`）
    - `decisionApprovalUnavailableReason: String?`
    - `decisionApprovalModel: String?`
  - スナップショット JSON に以下を追記（既存の `permissionPolicy`, `autoApprove` は完全維持）:
    ```json
    "permissionPolicy": "interactive",
    "autoApprove": false,
    "decisionApproval": {
      "available": true,
      "unavailableReason": null,
      "model": "local-ollama/gemma4:12b"
    }
    ```
- **`POST /api/permissions/policy`（`KanbanAcpBridge` / `BridgePermissionBroker`）**:
  - リクエスト互換:
    - `{ "policy": "interactive" | "decision" | "allow_once" }`（推奨 3 択）
    - `{ "autoApprove": true | false }`（既存テスト・互換クライアント向けそのまま維持: `true -> allow_once`, `false -> interactive`）
  - サーバー側処理:
    - `policy == 'decision'` の場合: daemon の `_fm_agent_os/auto_approval/set_mode(mode: 'decision')` を呼び出す。`-32601`（非マウント）または `DECISION_MODEL_UNAVAILABLE` の場合は **HTTP 400（または 409）** で拒否し、現在ポリシーを変更しない。
    - `policy == 'interactive'` または `'allow_once'` の場合: daemon へ best-effort で `_fm_agent_os/auto_approval/set_mode(mode: 'interactive')` を同期し（`-32601` は無視）、Bridge 側の `_state.permissionPolicy` を更新する。
    - `allow_once` 切替時は既存通り保留中 `pendingPermissions` を `allow_once` でドレインする。`decision` 切替時は保留中を手動のまま残し（強制承認しない）、以降の承認要求から daemon 側 AI 判定を適用する。
  - レスポンスおよび WS `permission_policy_updated` に `permissionPolicy`, `autoApprove`, `decisionApproval`, `resolvedCount` を含める。
- **Workbench CLI（`kanban_cli_runner.dart`）**:
  - `--permission-policy` オプション（`interactive | decision | allow_once`、既定 `interactive`）を受理し、未知値は終了コード `64`。`decision` 指定時は daemon 起動後にモード同期を試行し、利用不可なら警告を出して `interactive` へ Fail-Closed フォールバックする。

### 5.2 Web UI 設計（10 ファイル固定・外部 URL ゼロ・ゼロレイアウトシフト）

- **対象ファイル（既存 10 ファイル内のみ編集）**:
  - `packages/agent_workbench/web/index.html`
  - `packages/agent_workbench/web/styles.css`
  - `packages/agent_workbench/web/js/01_state_and_api.js`
  - `packages/agent_workbench/web/js/03_pane_left_and_header.js`
  - `packages/agent_workbench/web/js/08_ws_and_init.js`
- **統合設定ダイアログ「実行・承認」（`#spanel-runtime`）**:
  - 既存の単一トグル `#auto-approve-toggle` を **3 択セグメントコントロール（`role="radiogroup"`）** に置き換える:
    - コンテナ: `#approval-policy-group`（`role="radiogroup"`, `aria-label="ツール実行の承認方式"`）
    - 選択肢 3 ボタン（`role="radio"`）:
      1. `#approval-mode-interactive`（`data-policy="interactive"`, ラベル: `手動`）
      2. `#approval-mode-decision`（`data-policy="decision"`, ラベル: `AI判定`）
      3. `#approval-mode-allow-once`（`data-policy="allow_once"`, ラベル: `全自動`）
    - 補助説明テキスト: `#approval-mode-hint`（`decision` 未設定／非マウント時は `#approval-mode-decision` に `disabled` 属性と `aria-disabled="true"` を付与し、`AI判定を利用するには .agent_os/models.json に "decision" を設定してください` を表示）。
- **トップバー（ゼロレイアウトシフト）**:
  - 既存ボタン `#btn-runtime-limits` の DOM 構造・高さ（44px トップバー内）・1 行構成を一切変えず、ラベルテキストのみ 3 態へ更新する:
    - `interactive` → `手動承認 · 上限 <chat> / <kanban>`
    - `decision` → `AI判定承認 · 上限 <chat> / <kanban>`
    - `allow_once` → `全自動承認 · 上限 <chat> / <kanban>`
- 編集後は必ず `mise run web:embed` を実行し、`mise run web:check` を通す。

---

## 6. 確認手順（`REQ-07`〜`REQ-10`）

| 対象 REQ | 確認テスト・手順 | 期待結果 | 証跡区分 |
| :--- | :--- | :--- | :---: |
| `REQ-07` | `packages/agent_auto_approval/test/auto_approval_service_test.dart` + `packages/agent_drivers/test/models_config_and_catalog_test.dart`: `AutoApprovalSystemService` マニフェスト（`0 tok`）、`agent_decision` 非依存（`E3-6`）、`models.json` `"autoApproval"` パース・生 API キー拒否、Ring 0 差分 0 行確認 | 全テスト合格・`E3-6` 違反 0 件 | E1・E3 |
| `REQ-08` | `packages/agent_auto_approval/test/auto_approval_evaluator_test.dart`: モック `RuntimeDecisionEvaluationPort` による全 8 分岐（高確信安全→`allowOnce`、低確信→フォールバック、判定不能→フォールバック、固定除外 `sys_tx_squash`/`sys_tx_rollback`/`sys_spawn`→フォールバック、`decision` 未設定→フォールバック、評価 `null`/例外→フォールバック、タイムアウト→フォールバック、キャンセル→`cancelled`）および `auto_approval.evaluated` 監査イベント確認 | 全分岐合格・`allowAlways` 返却 0 回 | E1 |
| `REQ-09` | `packages/agent_acp/test/auto_approval_cli_integration_test.dart`: `CliPermissionPolicy.parse('decision')`、`/permission decision` 切替・拒否、既存ポリシー互換、daemon↔CLI で高確信安全の非対話通過＋フォールバック時の人間承認遷移を検証 | 全ケース合格 | E1・E2 |
| `REQ-10` | `packages/agent_workbench/test/auto_approval_workbench_test.dart` + `mise run web:check` + 実 HTTP サーバー（＋必要時 Headless Edge）確認: `/api/permissions/policy` 3 択切替・`autoApprove` 後方互換・`decision` 未設定時の 400 拒否＆UI `disabled` 表示・トップバー高さ不変・Web 10 ファイル構成維持 | 全テスト・`web:check`・実観測合格 | E1・E2 |
