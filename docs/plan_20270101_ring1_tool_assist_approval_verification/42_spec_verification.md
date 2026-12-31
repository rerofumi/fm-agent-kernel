# 詳細設計: `agent_verification`（42_spec_verification.md）

> 対象 REQ: `REQ-11`, `REQ-12`, `REQ-13`, `REQ-14`
> 全体構成: [40_specification.md](./40_specification.md)

## 1. サービス契約・`suites.json` スキーマ・VFS 保護境界

D-4301: VerificationSystemService 契約・suites.json スキーマ・VFS 保護・未配置スキップ・注入禁止

### 1.1 パッケージ構成とマニフェスト

- **パッケージ**: `packages/agent_verification`（依存: `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`, `agent_wire`, `path`。**`agent_kanban` 等 Ring 1 他パッケージへの直接依存 0 件**、`E3-6` 厳守）
- **クラス**: `VerificationSystemService implements SystemService`
- **`ServiceManifest`**:
  - `serviceId: 'verification'`
  - `version: '1.0.0'`
  - `description: 'Sterile jj workspace deterministic verification suites and pre-squash quality gate.'`
  - `whenToUse: 'Run declared verification suites (fast/standard/full) or inspect latest verification status.'`
  - `commands`: 2 件（いずれも `exposureTier: ServiceExposureTier.discoverable`）:
    1. `verification_run`（`effect: read`, `requiredRight: CapRight.read` — 隔離 `ws-verify-*` 上での読取的検査実行であり対象作業ツリーを変更しない）
    2. `verification_status`（`effect: read`, `requiredRight: CapRight.read`）
  - `rpcMethods: const <String>{'_fm_agent_os/verification/status'}`
  - `ownedWorkspacePrefixes: const <String>{'ws-verify-'}`
  - `botHomeReadOnlySubpaths: const <String>['services/verification']`（Bot Home 側に検証レポートを配置する場合の RO 保護）

### 1.2 `suites.json` 配置・VFS 保護・未配置スキップ

- **配置パス**: `<targetRepoRoot>/.agent_os/services/verification/suites.json`（`sessionCwd` が `.agent_os/ws/<wsName>` 配下の隔離ワークスペースである場合は、既存 `ModelsConfigLoader` と同様に `inferredMainRepoRoot(cwd)` へフォールバック解決する）。
- **VFS 保護（`REQ-11`）**:
  - 対象リポジトリの `.agent_os` セグメントは Ring 0 `VfsPathNormalizer.protectedSegments` に既に登録されており、エージェントの VFS syscall（`sys_write_file`, `sys_edit_block`, `sys_rm` 等）による読み書き・改ざんは **Ring 0 で無条件拒否（`EPERM`）** される。
  - さらに `ServiceManifest.botHomeReadOnlySubpaths: ['services/verification']` により Bot Home 配下のレポート領域も改ざん不能にする。
- **未配置時の自動スキップ**:
  - `suites.json` が存在しない場合、モード A / B / C いずれもエラーにせず **自動スキップ（0 コマンド実行）** とし、イベント `verification.skipped(reason: 'SUITES_NOT_CONFIGURED')` を publish する。
  - 存在するが JSON 構文不正・スキーマ不正の場合は Fail-Closed として構造化エラー（`EINVAL: INVALID_VERIFICATION_SUITES_CONFIG`）を返す。

### 1.3 `suites.json` スキーマと任意引数注入禁止

```json
{
  "version": 1,
  "suites": {
    "fast": {
      "timeoutMs": 60000,
      "steps": [
        {
          "name": "analyze",
          "executable": "mise",
          "args": ["run", "analyze"],
          "workingDir": ".",
          "timeoutMs": 30000
        }
      ]
    },
    "standard": {
      "timeoutMs": 180000,
      "steps": [
        { "name": "check", "executable": "mise", "args": ["run", "check"] }
      ]
    }
  }
}
```

- **バリデーション規則**:
  - スイート名: `^[a-z][a-z0-9_-]{0,31}$`（最大 16 スイート）。
  - 各ステップ: `name`（非空）, `executable`（非空、シェルラッパーやパス区切り `..` を含む相対脱出不可）, `args`（`List<String>`、任意）, `workingDir`（任意、対象ワークスペース内の相対パスのみ、`..`・絶対パス拒否）, `timeoutMs`（`100..600000`、省略時 `60000`）。
  - **任意引数注入禁止**: エージェント（`verification_run`）が渡せるのは宣言済み `suite` 名（および任意 `rev` 指定は禁止または現セッション対象のみ）であり、`executable`・`args`・`env`・`workingDir` の上書きや追加引数はスキーマおよびバリデータで一切受け付けない（未知フィールド・未宣言スイートは `EINVAL` 拒否）。

---

## 2. 無菌室 `ws-verify-*` 隔離実行と確実回収

D-4302: 無菌室 ws-verify-* 作成・Win32JobExecDriver 隔離実行・確実回収・残骸掃除

### 2.1 実行パイプライン（`VerificationSandboxRunner`）

1. **対象リビジョン解決**:
   - モード A（`TxHook.onTxSquash`）: `context.jjContext` の現在ワークスペースの `@` をスナップショットし、その `change_id`（または commit ID）を対象 rev とする。
   - モード B（カンバン `review` 遷移）: 対象カードのワークスペース（またはイベントに含まれる `changeId` / `workspaceName`）から対象 rev を解決する（解決不能時はスキップ記録）。
   - モード C（`verification_run`）: 呼び出し元セッションの現在ワークスペース `@` のスナップショット rev を対象とする。
2. **隔離ワークスペース作成（`ws-verify-<runId>`）**:
   - ワークスペース名は `ws-verify-${runId}`（`JjDriver.validWorkspaceNamePattern` 適合、`ownedWorkspacePrefixes: {'ws-verify-'}` 範囲内）。
   - `JjDriver.forWorkspace(mainRepoRoot, lockRegistry: host.repoLockRegistry, jjExecutable: host.jjExecutable)` の `allocateNamedWorkspace(workspaceName: wsName, workspaceRoot: wsRoot, baseChangeId: targetRev)` で `.agent_os/ws/<wsName>` に隔離 CoW ワークスペースを作成する。
3. **Win32 Job Object 無承認実行**:
   - 作成した隔離ワークスペースルートで `Win32JobExecDriver.forWorkspace(wsRoot)` を構築する（`buildSanitizedEnvironment()` により秘密環境変数は自動除去）。
   - `suites.json` の `steps` を宣言順に実行する。`Win32JobExecDriver.execute(...)` の `workingDir` には `/workspace` 仮想パス（`suites.json` の相対 `workingDir` が `"."` なら `'/workspace'`、サブディレクトリ `<rel>` なら `'/workspace/<rel>'`）を渡す。Ring 1 サービス内部から直接呼ぶため、**人間承認プロンプトは一切発生しない**（VFS 保護済み `suites.json` の宣言コマンドのみ実行）。
   - 各ステップの `exitCode`, `stdout`, `stderr`, `timedOut`, `durationMs` を取得し、`SecretRedactor` でマスク＋上限文字数（各ステップ要約 2048 文字）へ丸める。
   - 1 ステップでも `exitCode != 0` または `timedOut == true` となった時点でスイート失敗と判定し、残ステップを打ち切る（fail-fast）。
4. **確実なクリーンアップ（`try / finally`）**:
   - 成否・例外・タイムアウト・キャンセルにかかわらず `finally` で既存の `JjDriver.removeNamedWorkspace(workspaceName: wsName, workspaceRoot: wsRoot)` を呼び出し、`jj workspace forget` と物理ディレクトリ削除を確実に完了する。
   - **クラッシュ残骸回収**: `onMount` / `dispose` 時および次回実行時に、実行中でない孤立 `ws-verify-*` ワークスペースが残存していればベストエフォートで `forget` + 削除する。

---

## 3. 3 発動モードの詳細設計

### 3.1 モード A: `TxHook.onTxSquash` 同期 Pre-Squash ゲート

D-4303: モード A TxHook.onTxSquash 同期 Pre-Squash ゲート（fast 失敗時 HookBlock）

- `VerificationSystemService.contributeToSession(ctx)` は、`!ctx.isOfflineInspection` の場合に `extraTxHooks: [VerificationPreSquashTxHook(...)]` を寄与する。
- `onTxSquash(SyscallHookContext context)` の動作（Stage 3.5 — Stage 4 人間承認より必ず前）:
  - ※ `sys_request_approval(syscall: 'sys_tx_squash', ...)` 経由の事前承認検査（`context.isApprovalPrecheck == true`）でも Fail-Closed 保護のため同様に `fast` 検証を実行し、失敗時は事前承認プロンプトを出さずに `HookBlock` で差し戻す（実実行時はその時点のスナップショットで再検証）。
  1. 対象リポジトリの `suites.json` をロードする。
  2. `suites.json` 未配置、または `'fast'` スイート未定義の場合: `verification.skipped` を publish し、`const HookAllow()` を返す（通常どおり Stage 4 承認へ進む）。
  3. `'fast'` スイート定義済みの場合: `VerificationSandboxRunner` で同期的に `ws-verify-*` 検証を実行し、結果をレポートストアへ保存する。
  4. **合格時**: `const HookAllow()` を返し、Stage 4 人間承認へ進む。
  5. **不合格時（または設定不正・実行エラー時）**:
     - `HookBlock(reason: 'VERIFICATION_FAST_FAILED', message: 'Pre-squash verification suite "fast" failed at step "<stepName>" (exitCode=<code>).', hint: '<redactedFailureSummary>\nFix the errors and retry sys_tx_squash.')` を返す。
     - Ring 0 `SyscallPolicyPipeline` が即座に `EPERM: HOOK_BLOCKED` で短絡し、**Stage 4 `ApprovalHandler` は 0 回呼出**となる（`REQ-12`）。

### 3.2 モード B: カンバン `review` 遷移連動非同期検証

D-4304: モード B カンバン review 遷移連動非同期検証（kanban.card_transitioned → BackgroundJobPort）

- **疎結合購読（`agent_kanban` 直接 import 0 件）**:
  - `onMount(SystemServiceHost host)` で以下を登録する:
    1. `host.backgroundJobs.registerHandler('verification_suite', _handleBackgroundVerificationJob)`
    2. `host.eventBus.subscribe('kanban.card_transitioned', _onKanbanCardTransitioned)`
- **イベント判定**:
  - 受信イベントの `payload['state']`（または `payload['toState']`）が `'review'` の場合のみ反応する（既存 `agent_kanban` の `kanban.card_transitioned` は `payload['state']` と `payload['cardId']` を持つ）。
  - `suites.json` 未配置または `'standard'` スイート未定義の場合はジョブをエンキューせず `verification.skipped` を publish して即座に終了する。
- **非同期ジョブ実行と永続レポート**:
  - `host.backgroundJobs.enqueue(agentHomeDir: effectiveHome, jobType: 'verification_suite', scopeKey: 'card:$cardId', payload: {'suite': 'standard', 'cardId': cardId, 'cwd': repoRoot, 'rev': rev})` を登録する（`agentHomeDir` が無い Mode A では `host.backgroundJobs.trackTask(...)` で非同期実行）。
  - 実行開始時に `verification.started`、終了時にレポート永続保存（`<agentHomeDir>/services/verification/reports/<runId>.json` または `<repoRoot>/.agent_os/services/verification/reports/<runId>.json`、最新インデックス `latest.json` 更新）の後に `verification.completed` を publish する。
  - `dispose()` 時は `SystemEventSubscription.cancel()` と `BackgroundJobPort.dispose()` により新規発火を止め、稼働中ジョブを安全にキャンセル・`ws-verify-*` 回収する。
  - `hasActiveBotHomeJobs` は `host.backgroundJobs.inFlightJobCount > 0` を返す。

### 3.3 モード C: オンデマンドコマンドと状態照会

D-4305: モード C discoverable コマンド verification_run / verification_status・RPC・状態照会

1. **`verification_run`（`discoverable`）**:
   - `inputSchema`: `{"type": "object", "properties": {"suite": {"type": "string", "description": "Declared suite name from suites.json (e.g. fast, standard, full)."}}, "required": ["suite"], "additionalProperties": false}`
   - `example`: `{"suite": "fast"}`
   - 動作:
     - `suites.json` 未配置 → `{status: 'skipped', reason: 'SUITES_NOT_CONFIGURED', suite}` を正常返却。
     - 未宣言スイート名または未知引数 → `EINVAL: UNKNOWN_VERIFICATION_SUITE` で拒否。
     - 宣言済みスイート → `ws-verify-*` で隔離実行し、レポート保存＋`{runId, suite, status: 'passed'|'failed', targetRev, durationMs, steps: [...]}` を返却。
2. **`verification_status`（`discoverable`）**:
   - `inputSchema`: `{"type": "object", "properties": {"runId": {"type": "string"}, "suite": {"type": "string"}, "limit": {"type": "integer", "minimum": 1, "maximum": 20}}, "additionalProperties": false}`
   - `example`: `{"limit": 5}`
   - 動作: 最新または指定 `runId` / `suite` の検証結果・進行中ジョブ一覧を返す。
3. **Plane 2 RPC `_fm_agent_os/verification/status` および `contributeStatus`**:
   - `_fm_agent_os/verification/status`: `{mounted: true, configured: bool, availableSuites: [...], inFlightCount: int, latestRun: {...}, recentRuns: [...]}` を返す。
   - `_fm_agent_os/status` の `serviceStatus.verification`: `{configured, availableSuites, inFlightCount, latestStatus, latestRunId}` を返す。

---

## 4. 確認手順（`REQ-11`〜`REQ-14`）

| 対象 REQ | 確認テスト・手順 | 期待結果 | 証跡区分 |
| :--- | :--- | :--- | :---: |
| `REQ-11` | `packages/agent_verification/test/verification_sandbox_and_config_test.dart`: `suites.json` パース・不正構文拒否・未配置自動スキップ（0 実行）・VFS `.agent_os/services/verification/suites.json` 書込 `EPERM` 拒否・任意引数注入 `EINVAL` 拒否・実 `jj` 一時リポジトリでの `ws-verify-*` 作成→Win32 Job Object 実行→終了後クリーンアップ（`jj workspace list` に残存 0 件） | 全ケース合格・`ws-verify-*` 残存 0 件 | E1・E2 |
| `REQ-12` | `packages/agent_verification/test/verification_pre_squash_hook_test.dart`: `SyscallGate` + `TxHook.onTxSquash` 統合テストで、`fast` 失敗時に `HookBlock(VERIFICATION_FAST_FAILED)` が返り `PolicyApprovalHandler.recordedRequests` が 0 件であること、`fast` 成功時および `suites.json` 未配置時は `HookAllow` で Stage 4 承認へ進むこと | 全ケース合格・失敗時承認呼出 0 回 | E1 |
| `REQ-13` | `packages/agent_verification/test/verification_review_event_test.dart`: `SystemEventBus` へ `kanban.card_transitioned(state: 'review')` を擬似発火し、実 `BackgroundJobEngine` 経由で `standard` が非同期実行され永続レポート保存＋`verification.started`/`verification.completed` が配信されること、`suites.json` 未配置時は 0 実行スキップ、`agent_kanban` 非依存（`E3-6`）を確認 | 全ケース合格・`E3-6` 違反 0 件 | E1 |
| `REQ-14` | `packages/agent_verification/test/verification_commands_and_rpc_test.dart`: `sys_service_describe('verification')` で 2 コマンド取得、`sys_service_call` で `verification_run`（成功・失敗・未宣言スイート `EINVAL`・未配置スキップ）および `verification_status` 実行、`_fm_agent_os/verification/status` と `_fm_agent_os/status` の `serviceStatus.verification` 照会 | 全ケース合格 | E1 |
