# 42. 詳細設計書：Core Runtime（`agent_runtime`）・統合検証・As-Built 文書（`42_spec_runtime_and_verification.md`）

- **親仕様**: [40_specification.md](./40_specification.md)
- **対象 REQ**: `REQ-03`, `REQ-04`, `REQ-05`, `REQ-06`, `REQ-07`
- **対象設計 ID**: `D-2908`〜`D-2913`
- **対象パッケージ**: `packages/agent_runtime`, `docs/`（および全体回帰対象 全 13 パッケージ）

---

## 1. `ServiceSessionContribution` 拡張と `ServiceRegistry` 決定論的合成（`REQ-04`）

D-2908: `ServiceSessionContribution` 3 種 Hook 寄与口と `ServiceRegistry` 決定論的合成・自動帰属・冪等適用

### 1.1 `ServiceSessionContribution` 拡張（`packages/agent_runtime/lib/src/services/system_service.dart`）

`ServiceSessionContribution` に以下の 3 フィールドを追加する（すべて既定値 `const []` により既存 6 本番サービスのソース互換 100% 維持）：

```dart
class ServiceSessionContribution {
  const ServiceSessionContribution({
    // ... 既存フィールド変更なし ...
    this.extraSyscallHooks = const <SyscallHook>[],
    this.extraTxHooks = const <TxHook>[],
    this.extraLlmHooks = const <LlmHook>[],
  });

  final List<SyscallHook> extraSyscallHooks;
  final List<TxHook> extraTxHooks;
  final List<LlmHook> extraLlmHooks;
}
```

### 1.2 `ServiceRegistry.applyContributionsToConfig` 合成アルゴリズム（`packages/agent_runtime/lib/src/services/service_registry.dart`）

1. 既存 `base.serviceSyscallHooks` / `base.serviceTxHooks` / `base.serviceLlmHooks` を可変コピーして初期化する。
2. 既に `serviceId` 昇順でソート済みの `_sortedManifestServices` を走査する（マウント順に一切依存しない）。
3. `if (!nextApplied.add(sid)) continue;` により、`appliedServiceIds` で既に適用済みのサービスを冪等にスキップする（重複登録ゼロ）。
4. `contribution = service.contributeToSession(ctx)` から 3 種 Hook を取り出し、**偽装防止アンラップ＋所有 `serviceId` 強制ラップ**を行って追加する：
   ```dart
   for (final hook in contribution.extraSyscallHooks) {
     nextServiceSyscallHooks.add(
       ServiceAttributedSyscallHook(
         serviceId: sid,
         delegate: unwrapAttributedSyscallHook(hook),
       ),
     );
   }
   for (final txHook in contribution.extraTxHooks) {
     nextServiceTxHooks.add(
       ServiceAttributedTxHook(
         serviceId: sid,
         delegate: unwrapAttributedTxHook(txHook),
       ),
     );
   }
   for (final llmHook in contribution.extraLlmHooks) {
     nextServiceLlmHooks.add(
       ServiceAttributedLlmHook(
         serviceId: sid,
         delegate: unwrapAttributedLlmHook(llmHook),
       ),
     );
   }
   ```
5. `base.copyWith(...)` へ `serviceSyscallHooks: List<SyscallHook>.unmodifiable(nextServiceSyscallHooks)`・`serviceTxHooks: List<TxHook>.unmodifiable(nextServiceTxHooks)`・`serviceLlmHooks: List<LlmHook>.unmodifiable(nextServiceLlmHooks)` を渡して返却する。
6. **Segment 0 増分 `0 tok` の保証**: コマンドが空（または `hidden` のみ）のミドルウェア型サービスをマウントした場合、`buildDirectToolSchemas` は空リスト、`buildServiceIndexBlock` は空文字、`buildMountedServicesReport` の `estimatedSegment0Tokens` は `0` となる（既存の `ServiceRegistry` 実装が既にこれを満たしており、本変更でも維持される）。

---

## 2. `KernelBootstrapConfig` 分離と `KernelBootstrap.create` 合成配線（`REQ-04`, `REQ-05`）

D-2909: `KernelBootstrapConfig` のセッション固有／サービス寄与 Hook 分離と `KernelBootstrap.create` 合成実行順

### 2.1 `RuntimeCollaboratorsConfig` / `KernelBootstrapConfig` 拡張（`packages/agent_runtime/lib/src/bootstrap/bootstrap_config.dart`）

`RuntimeCollaboratorsConfig` に以下の 3 フィールドを追加し、`KernelBootstrapConfig` のフラットコンストラクタ・getter・`copyWith` へ透過接続する：
- `final List<SyscallHook> serviceSyscallHooks;`（既定 `const <SyscallHook>[]`）
- `final List<TxHook> serviceTxHooks;`（既定 `const <TxHook>[]`）
- `final List<LlmHook> serviceLlmHooks;`（既定 `const <LlmHook>[]`）

既存の `hooks` / `txHooks` / `llmHooks` は「セッション固有 Hook（`TrajectoryCollectorHook`, `AcpSyscallObserverHook`, `CardImplementationTrackerHook`, テスト用個別フック等）」の責務をそのまま維持する。

### 2.2 `KernelBootstrap.create` における合成順と `onHookError` 配線（`packages/agent_runtime/lib/src/kernel_bootstrap.dart`）

1. **決定論的合成順（[40_specification.md](./40_specification.md) §3.1 準拠）**:
   - `effectiveHooks`:
     ```dart
     final effectiveHooks = <SyscallHook>[
       if (config.enableAntiGitHabitGuard &&
           !config.hooks.any((h) => h is AntiGitHabitGuardHook))
         AntiGitHabitGuardHook(),
       if (existingTracker == null) skillUsageTracker,
       ...config.hooks,
       ...config.serviceSyscallHooks,
     ];
     ```
   - `effectiveTxHooks`: `<TxHook>[...config.txHooks, ...config.serviceTxHooks]`
   - `effectiveLlmHooks`: `<LlmHook>[...config.llmHooks, ...config.serviceLlmHooks]`
2. **`onHookError` の `stderr` 診断出力（`E3-3` stdout NDJSON 純粋性厳守）**:
   ```dart
   void onHookError({
     required String hookName,
     String? serviceId,
     required String hookPoint,
     required bool failClosed,
     required Object error,
     required StackTrace stackTrace,
   }) {
     final owner = serviceId != null ? ' service=$serviceId' : '';
     final mode = failClosed ? 'fail_closed' : 'fail_open';
     final safeErr = effectiveRedactor.redactString(error.toString());
     stderr.writeln(
       '[hook_error][$mode] hook=$hookName$owner point=$hookPoint: $safeErr',
     );
   }
   ```
   この `onHookError` を `SyscallGate(..., txHooks: effectiveTxHooks, onHookError: onHookError)` および `buildLlmChatSyscallDefinition(..., llmHooks: effectiveLlmHooks, onHookError: onHookError)` の双方へ渡す。

---

## 3. `deriveChildSession` 継承マトリクスと全セッション経路棚卸し（`REQ-05`）

D-2910: `KernelBootstrapConfig.deriveChildSession` 継承マトリクスと全セッション生成・復元経路の棚卸し

### 3.1 `DerivedSessionKind` 全 4 種 × Hook 継承／隔離マトリクス

`KernelBootstrapConfig.deriveChildSession`（`bootstrap_config.dart`）において、既存の `inheritsServiceContributions`（`autonomousTaskExecution` / `rehydratedActor` で `true`、`personaConsult` / `retrospective` で `false`）と完全同期する：

| `DerivedSessionKind` | セッション固有 `hooks` / `txHooks` / `llmHooks` | サービス寄与 `serviceSyscallHooks` / `serviceTxHooks` / `serviceLlmHooks` | 根拠 |
| :--- | :---: | :---: | :--- |
| `autonomousTaskExecution` | リセット（引数 `hooks:` 明示時のみ採用） | **継承** | `B-4` 案 1 / `REQ-05` |
| `rehydratedActor` | リセット（引数 `hooks:` 明示時のみ採用） | **継承** | `B-4` 案 1 / `REQ-05` |
| `personaConsult` | リセット（引数 `hooks:` 明示時のみ採用） | **隔離（空 `const []`）** | `B-4` 案 1 / `REQ-05` |
| `retrospective` | リセット（引数 `hooks:` 明示時のみ採用） | **隔離（空 `const []`）** | `B-4` 案 1 / `REQ-05` |

### 3.2 全セッション生成・復元・再バインド経路の棚卸し結果（機械検索ベース・漏れゼロ）

`git grep "KernelBootstrapConfig("` で特定した全 7 箇所の到達確認：

| 経路 | 実装箇所 | サービス寄与 Hook の到達方式 | 判定 |
| :--- | :--- | :--- | :---: |
| ① 通常チャット新規生成 | `ActorSessionManager.openOrRestoreSession` → `AcpBootstrapWiring.customizeBootstrapConfig` | `serviceRegistry.applyContributionsToConfig` が `serviceSyscallHooks`/`serviceTxHooks`/`serviceLlmHooks` を設定。`ActorSessionManager` の `finalConfig = effectiveConfig.copyWith(hooks: effectiveHooks)` はセッション固有 `hooks` のみを触るためサービス寄与 Hook は完全保持。 | 正常到達 |
| ② スナップショット復元・アイドル再ロード | `SessionSnapshotMapper.materializeFromSnapshot` → `AcpBootstrapWiring.customizeBootstrapConfig` | ① と同様に `applyContributionsToConfig` で設定され、`copyWith(hooks: effectiveHooks)` でも保持される。 | 正常到達 |
| ③ 動的ワークスペース再バインド | `ChatWorkspaceRebindService.rebind` → `AcpBootstrapWiring.customizeBootstrapConfig` | ① と同様に `applyContributionsToConfig` で設定され、`copyWith(...)` でも保持される。 | 正常到達 |
| ④ カンバン自律タスク／レビュー実行 | `BoardCardSessionBinder.attachCardRuntimeToConfig` → `KanbanSystemService.applyContributionToConfig` → `deriveChildSession(autonomousTaskExecution)` | `existingRegistry.applyContributionsToConfig` で全マウント済みサービスの Hook が設定され、`deriveChildSession(autonomousTaskExecution)` で `service*Hooks` が自動継承される（さらに後続 `copyWith` は `service*Hooks` を上書きしない）。 | 正常到達 |
| ⑤ ペルソナ相談（`sys_ask_persona`） | `PersonaConsultRunner` / `KernelBootstrap.isolatedReadOnlyChildConfigFactory` → `deriveChildSession(personaConsult)` | `inheritsServiceContributions == false` により自動隔離（空）。 | 正常隔離 |
| ⑥ 振り返り（`RetrospectiveRunner`） | `RetrospectiveRunner` → `deriveChildSession(retrospective)` | `inheritsServiceContributions == false` により自動隔離（空）。 | 正常隔離 |
| ⑦ 補助読取解析（`TaskDecompositionService`） | `AcpBootstrapWiring.customizeDecompositionBootstrapConfig` | 意図的にサービス非適用の一時解析セッション（既存仕様維持）。 | 対象外・正常 |

---

## 4. `EventBusAuditLogSink` の `hookInterventions` 透過配信（`REQ-03`）

D-2911: `EventBusAuditLogSink` の `hookInterventions` 透過配信契約（`kernel.syscall.audited` / `kernel.llm.io`）

`packages/agent_runtime/lib/src/bootstrap/event_bus_audit_log_sink.dart` の `_buildSyscallPayload` および `_buildLlmIoPayload` に以下を追加する：

```dart
if (record['hookInterventions'] is List &&
    (record['hookInterventions'] as List).isNotEmpty)
  'hookInterventions': record['hookInterventions'],
```

- `AuditLogger` が既に `SecretRedactor` 適用済みの JSON 行を永続化（Persistence-before-emit）してから `EventBusAuditLogSink` がデコードするため、秘密マスク済みかつ永続ログと完全一致する `hookInterventions` が `SystemEventBus` へ透過配信される。
- 介入 0 件時はキー自体を省略し、既存購読者および `event_bus_core_publishers_test.dart` と 100% 後方互換を維持する。

---

## 5. モック Ring 1 サービス 3 種による統合契約実証と全体回帰手順（`REQ-06`）

D-2912: モック Ring 1 サービス 3 種統合契約テスト・不変条件検証・3 `.exe` AOT クリーン `PATH` 回帰手順

### 5.1 テスト専用モック Ring 1 サービス 3 種（`packages/agent_runtime/test/ring1_hook_v2_integration_test.dart`・新規）

本番コードおよび 6 本番サービスには一切追加せず、テストファイル内のみで以下 3 種の `SystemService` モックを定義・同時マウントする（あえて逆順 `[mock_verification, mock_tool_assist, mock_governor]` でマウントし、`serviceId` 昇順 `[mock_governor, mock_tool_assist, mock_verification]` で決定論的に合成・実行されることも検証する）：

| モックサービス（`serviceId`） | `ServiceManifest` コマンド構成 | 寄与 Hook | 実証する契約 |
| :--- | :--- | :--- | :--- |
| **`mock_governor`** | コマンド 0 件（`hidden` 相当・Segment 0 増分 `0 tok`） | `extraLlmHooks`: Soft Cap 到達時に `LlmHookAppendTailNote`（秘密値混入ケース含む）、Hard Cap 到達時に `LlmHookBlock(reason: 'BUDGET_EXCEEDED')`、障害注入モードで `afterLlmResponse` 例外送出 | `extraLlmHooks` 配線、Soft/Hard Cap 動作、Tail Note 秘密マスク＆Segment 0/1 不変、Fail-Open 例外隔離＆クオータ計上保証、Segment 0 増分 `0 tok` |
| **`mock_tool_assist`** | コマンド 0 件（`hidden` 相当・Segment 0 増分 `0 tok`） | `extraSyscallHooks`: Stage 5 失敗＆Stage 1 `EINVAL` 失敗時に `HookAfterEnrichError(hint: ..., details: ...)` 返却（あえて他サービス ID `kanban` を偽装ラップして返却するテストケースも含む）<br/>`extraLlmHooks`: 連続失敗検知後に `LlmHookAppendTailNote` 注入 | `HookAfterEnrichError` の Stage 5 ＆ Stage 1 `EINVAL` 実発火、Stage 2 権限拒否での非発火、所有 `serviceId` 偽装防止（監査に必ず `'mock_tool_assist'` が記録されること）、Segment 0 増分 `0 tok` |
| **`mock_verification`** | コマンド 0 件（`hidden` 相当・Segment 0 増分 `0 tok`） | `extraTxHooks`: `sys_tx_squash` で品質検証 NG 時に `HookBlock(reason: 'VERIFY_FAILED')` 返却、障害注入モードで未捕捉例外送出 | `extraTxHooks` 配線、Stage 4 承認ハンドラ未呼出での即差し戻し、`onTxSquash` Fail-Closed（`EPERM: HOOK_ERROR`）、`deriveChildSession(autonomousTaskExecution)` 派生先での実発火 |

### 5.2 テストマトリクス（`E1` / `E2` / `E3`）

1. **単体・結合テスト（`E1`）**:
   - `packages/agent_kernel/test/hook_v2_contracts_test.dart`
   - `packages/agent_drivers/test/llm_hook_v2_resilience_test.dart`
   - `packages/agent_runtime/test/derive_child_session_and_primitives_test.dart`（4 種 `DerivedSessionKind` × 3 種サービス寄与 Hook ＋セッション固有 Hook マトリクス拡張）
   - `packages/agent_runtime/test/event_bus_core_publishers_test.dart`（`hookInterventions` 透過配信・0 件時省略）
   - `packages/agent_runtime/test/ring1_hook_v2_integration_test.dart`（3 種モック同時マウント E2E・逆順マウント決定論的順序・`appliedServiceIds` 冪等・Segment 0 増分 `0 tok`・偽装防止・`deriveChildSession` 実発火・監査＆EventBus 帰属）
2. **不変条件・全 13 パッケージ品質ゲート（`E1`）**:
   - `mise run check`（`web:check` + 全 13 パッケージ `dart analyze` エラー・警告 0 件 + 全 13 パッケージ `dart test` 全件通過）
   - `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` 通過により、コア 43 syscall（`kAcpSyscallCatalog` 42 記述子）不変・13 パッケージ・6 本番サービス・64 RPC・`E3-1`〜`E3-7` 維持を確認。
3. **3 `.exe` AOT 再ビルド＆SDK 除外クリーン `PATH` 起動回帰（`E1` / `E2`）**:
   - `mise run build` により `agent_os_daemon.exe`, `acp_cli_client.exe`, `acp_kanban_app.exe` の 3 `.exe` を再ビルド（`E1`）。
   - Dart SDK を除外したクリーン `PATH` 環境で 3 `.exe` を実起動し、`stdout` 100% NDJSON 純粋性（`agent_os_daemon.exe` の `initialize` / `_fm_agent_os/status` 等）および `acp_cli_client.exe context inspect` ゼロ HTTP 回帰を実観測する（`E2`）。

---

## 6. As-Built 現行 3 文書の Hook V2 契約同期（`REQ-07`）

D-2913: As-Built 現行 3 文書（`service_architect.md`, `architect.md`, `ref_kernel.md`）Hook V2 契約同期

実装・検証完了後、以下の現行 3 文書を As-Built 状態へ同期する（未実装の Phase C 本番サービス `agent_tool_assist` / `agent_verification` / `agent_governor` を実装済みと誤記しないこと）：
1. `docs/ref_kernel.md`: `HookAfterEnrichError` 契約（不変フィールド・上限・`SecretRedactor`）・Stage 1 `EINVAL` 早期失敗の Stage 6 通知境界・フェーズ別ハイブリッド例外隔離規約（事前系 Fail-Closed `EPERM: HOOK_ERROR` / 事後系 Fail-Open＆`afterLlmResponse` クオータ計上保証）・`ServiceAttributed*Hook`・`HookInterventionRecord`（0 件時省略）を追記。
2. `docs/service_architect.md`: `ServiceSessionContribution` の `extraSyscallHooks` / `extraTxHooks` / `extraLlmHooks`、`ServiceRegistry.applyContributionsToConfig` の `serviceId` 昇順ラップ・冪等合成、`deriveChildSession` のサービス寄与 Hook 継承マトリクス、`EventBusAuditLogSink` の `hookInterventions` 透過配信を追記。
3. `docs/architect.md`: Hook V2 基盤の実装済みステータスと 3 層責務境界のサマリを同期。
