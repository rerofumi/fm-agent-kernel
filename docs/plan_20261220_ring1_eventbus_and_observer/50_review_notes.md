# 50. 計画レビュー所見・対応履歴（50_review_notes.md）

- **対象プラン**: `docs/plan_20261220_ring1_eventbus_and_observer/`（区分: `Full`, 計画版 `r1`, 指摘対応モード: `通常`）
- **レビュー担当**: `fm-dev-reviewer`（`PT-05`）
- **基準ソース版**: Git `HEAD` `cfbaba5`（作業ツリー: `docs/plan_index.md` 変更・本プラン新規ディレクトリのみ）
- **次工程**: `implement`（Wave 1 `WP-1` から着手）
- **レビュー対象文書**: `10_claim.md`, `20_app_requirement.md`, `30_requirement.md`, `40_specification.md`, `42_spec_eventbus_and_publishers.md`, `42_spec_observer_and_benchmarks.md`, `41_work_packages.md`, `env_manifest.md`, `60_review_packet.md`, `90_status.md`（参照専用）

---

## 1. 総合評価と進行可否

- **総合判断**: **条件付き進行可（`Must-fix` 2 件の解消を `ready` 前に推奨 / Wave 1 `WP-1` 自体は依存しないため設計自体は成立）**
  - `REQ-01`〜`REQ-08`、`D-2401`〜`D-2412`、Wave 1〜4 の基本構造および **Ring 0（`packages/agent_kernel/`）差分 0 行** の実現可能性は、基準 commit `cfbaba5` の実コード照合により確認済み。
  - 一方、`ServiceProfile.full` / `kKnownBuiltinServiceIds` に `'observer'` を追加する変更に対し、**既存テスト 3 本のハードコード期待値追従（`RV-001`）** および **`context_inspect_subcommand.dart` の `observer` マウント追従（`RV-002`）** が `40_specification.md` §5.2・`41_work_packages.md` `WP-3A` の編集対象から抜け落ちている。通常モードの `Must-fix` として計画文書側で補完してから `ready` へ進めること。

---

## 2. 照合確認済み項目（実コード `cfbaba5` 一致・問題なし）

| 観点 | 照合結果 | 根拠（実コード参照） |
| :--- | :--- | :--- |
| **Ring 0 差分 0 行の成立性（`REQ-02`）** | 一致・成立 | `AuditLogSink` は `abstract interface class`（`packages/agent_kernel/lib/src/audit_logger.dart` L14）、`FileAuditLogSink` は `packages/agent_runtime/lib/src/bootstrap/bootstrap_driver_wiring.dart` L95 で注入済み。`ProcessRunner.onTurnCompleted` は `packages/agent_runtime/lib/src/kernel_bootstrap.dart` L602 で配線済み。 |
| **イベントペイロードの実フィールド一致** | 一致 | `SyscallAuditRecord`（`audit_logger.dart` L115-L185）、`LlmIoAuditRecord`（同 L242-L315）、`AgentTurnResult`（`packages/agent_runtime/lib/src/runner/agent_loop_events.dart` L127-L190）の全参照フィールドが実在。 |
| **既存 `ServiceHostCore` / `SystemServiceHost` 実装箇所** | 一致（全 4 ファイル 5 クラス） | `git grep` で検出した 4 ファイル（`acp_server.dart`, `kanban_system_service_lifecycle_test.dart`, `service_registry_validation_test.dart`, `shared_board_system_service_test.dart`）が `41_work_packages.md` §3.3 と完全一致。 |
| **コマンド 0 件サービスの `ServiceRegistry` 互換性** | 一致・0 トークン | `ServiceRegistry.buildServiceIndexBlock`（`service_registry.dart` L652-L685）と `buildMountedServicesReport`（同 L839-L903）は `commands: const []` のサービスに対し空文字列／`estimatedServiceIndexTokens: 0` / `estimatedSegment0Tokens: 0` を返す。 |
| **既存 Ring 1 イベント発生元（`REQ-03`）** | 一致 | `KanbanSystemService._forwardBoardEvent`（`kanban_system_service.dart` L480-L498）および `SharedBoardSystemService._emitEvent`（`shared_board_system_service.dart` L140-L145）のガード・ペイロード・通知経路が設計書と一致。 |
| **全セッション `eventBus` 共有配線** | 一致 | `AcpBootstrapWiring.customizeDecompositionBootstrapConfig`（L83）および `customizeBootstrapConfig`（L285）の実在を確認。 |
| **反例・失敗時・状態失効後の仕様** | 十分 | 購読者例外隔離（`stderr` 記録）、配信中 `cancel()`（スナップショット＋`isCancelled` チェック）、`ScopedEventBus.dispose()` / `SystemEventBus.dispose()` の冪等 no-op、`AuditLogSink` 永続化失敗時の例外伝播＆イベント不配信、`syscallTotal == 0` のゼロ除算ガード（`0.0`）、非マウント時 `-32601` Fail-Closed がすべて仕様化済み。 |
| **ID 一意性・トレーサビリティ** | 一致 | `REQ-01`〜`REQ-08`、`D-2401`〜`D-2412` に重複・欠落なし。`41_work_packages.md` §4.1/§4.2 の逆引きも完全一致。 |

---

## 3. 指摘一覧（`RV-001`〜`RV-004`）

### `RV-001` — `Must-fix`: 既存テスト 3 本が `full` プロファイルの期待集合 `['kanban', 'shared_board']` をハードコードしているが、`40`/`41` の編集範囲から抜け落ちている

```text
所見ID: RV-001
分類 / 対象版 / 対象箇所: Must-fix / cfbaba5 (計画 r1) / 40_specification.md §5.2、41_work_packages.md WP-3A（編集対象ファイル範囲・手順）
Evidence class / Evidence: E3（実コード照合）
  - packages/agent_acp/test/service_profile_resolver_test.dart: L10, L13, L21, L75
    (`equals(<String>['kanban', 'shared_board'])`, `equals(<String>{'kanban', 'shared_board'})`)
  - packages/agent_acp/test/four_config_matrix_test.dart: L123
    (`expectedMounted: const <String>['kanban', 'shared_board']`)
  - packages/agent_acp/test/context_inspect_tokens_test.dart: L105, L108, L122
    (`equals(<String>['kanban', 'shared_board'])`, 全サービス `estimatedToolSchemaTokens > 0`, `'--- Mounted Services (2) ---'`)
未実施・未解決: `ServiceProfile.full` / `kKnownBuiltinServiceIds` に `'observer'` を追加すると、上記 3 テストのハードコード期待値と確実に不一致になる。しかし `40_specification.md` §5.2 および `41_work_packages.md` §2/§3.2/§5 `WP-3A` の書き込み許可範囲にこれら 3 ファイルが含まれていない。
次の作業への影響: `WP-3A` 完了後の `WP-4A`（`mise run check`）で上記 3 テストが失敗し、`implement` 中に許可範囲外編集の調整（差し戻し）が発生する。
対応候補 / 解消を確認する方法:
  1. `40_specification.md` §5.2 に上記 3 テストファイルを追加する。
  2. `41_work_packages.md` の `WP-3A`（§2 表、§3.2 排他範囲、§5 実施手順）に上記 3 テストの期待値更新（`['kanban', 'observer', 'shared_board']` 等への追従、および `context_inspect_tokens_test.dart` の `observer` 0 トークン検証）を明記する。
  （Wave 1 `WP-1` はこれらを変更しないため、`WP-1` 自体は影響を受けない。）
```

### `RV-002` — `Must-fix`: `context_inspect_subcommand.dart` が `40`/`42`/`41` の編集対象から抜け落ちており、`context inspect --profile full` とデーモンで `mountedServices` が不一致になる

```text
所見ID: RV-002
分類 / 対象版 / 対象箇所: Must-fix / cfbaba5 (計画 r1) / 40_specification.md §5.2、42_spec_observer_and_benchmarks.md D-2409、41_work_packages.md WP-3A
Evidence class / Evidence: E3（実コード照合）
  - packages/agent_acp/lib/src/cli/context_inspect_subcommand.dart: L159-L164
    (`services: [if (..contains('kanban')) KanbanSystemService(), if (..contains('shared_board')) SharedBoardSystemService()]`)
未実施・未解決: `ServiceProfile.full` に `'observer'` を追加する設計だが、オフライン診断コマンド `acp_cli_client context inspect` のサービス構築リストに `ObserverSystemService()` が追加される記述・編集許可がない。
次の作業への影響: 同じ `--profile full` を指定しても、`agent_os_daemon.exe` は 3 サービス（`kanban`, `observer`, `shared_board`）をマウントする一方、`acp_cli_client.exe context inspect` は 2 サービス（`kanban`, `shared_board`）のみ報告する不一致が生じる（`REQ-04` の Segment 0 トークン増分 0 のオフライン観測および `REQ-07` との整合崩れ）。
対応候補 / 解消を確認する方法:
  1. `40_specification.md` §5.2、`42_spec_observer_and_benchmarks.md` `D-2409`、`41_work_packages.md` `WP-3A` の編集対象・手順に `packages/agent_acp/lib/src/cli/context_inspect_subcommand.dart` を追加し、`resolvedServices.enabledServiceIds.contains('observer')` 時に `ObserverSystemService()` をマウントするよう明記する。
  2. 併せて `RV-001` の `context_inspect_tokens_test.dart` で、`observer` がマウントされつつ `estimatedToolSchemaTokens == 0` / `estimatedServiceIndexTokens == 0` / `estimatedSegment0Tokens == 0` であることを検証する。
```

### `RV-003` — `Suggest`: `41_work_packages.md` §1.3 見出しの「8 WP」表記を「9 WP」へ統一

```text
所見ID: RV-003
分類 / 対象版 / 対象箇所: Suggest / cfbaba5 (計画 r1) / 41_work_packages.md §1.3 見出し（L30）
Evidence class / Evidence: E3（文書照合）
  - 41_work_packages.md L30: `### 1.3 全 WP 境界で dart analyze エラー・警告 0 件を維持する 4-Wave（8 WP）設計`
  - 実際の WP 数: WP-1, WP-2A, WP-2B, WP-2C, WP-3A, WP-3B, WP-3C, WP-4A, WP-4B（計 9 WP）。`90_status.md` および `60_review_packet.md` は `9 WP` と記載。
未実施・未解決: 軽微な件数誤記。
次の作業への影響: なし（実装進行を阻害しない）。
対応候補 / 解消を確認する方法: `41_work_packages.md` L30 を `4-Wave（9 WP）設計` に修正（通常モードのため見送り可、`RV-001`/`RV-002` 修正時に同時反映推奨）。
```

### `RV-004` — `Suggest`: `AcpServer.dispose()` におけるサービス `dispose()` → `SystemEventBus.dispose()` の順序検証を結合テストへ明記

```text
所見ID: RV-004
分類 / 対象版 / 対象箇所: Suggest / cfbaba5 (計画 r1) / 42_spec_observer_and_benchmarks.md §4（REQ-04 `observer_integration_test.dart`）
Evidence class / Evidence: E3（文書照合）
未実施・未解決: `AcpServer.dispose()` 時に各サービスの `ScopedEventBus.dispose()` が完了した後に `AcpRuntimeContainer.dispose()` が本体 `SystemEventBus.dispose()` を呼ぶこと、およびその後のイベント発行が例外なく no-op になることが仕様上は定義されているが、`observer_integration_test.dart` の期待項目としては明記されていない。
次の作業への影響: なし（任意改善）。
対応候補 / 解消を確認する方法: `observer_integration_test.dart` の検証観点に「`AcpServer.dispose()` 後の再 `publish` / 二重 `dispose` が例外なく no-op」を 1 行追記（通常モードのため見送り可）。
```

---

## 4. `90_status.md` への反映材料

- `PT-05` を `done` へ更新（成果: `50_review_notes.md` 作成、指摘 4 件：`Must-fix` 2 件［`RV-001`, `RV-002`］、`Suggest` 2 件［`RV-003`, `RV-004`］）。
- `Critical`: 0 件 / `Must-fix`: 2 件（`RV-001`, `RV-002`） / `Suggest`: 2 件（`RV-003`, `RV-004`）。
- 通常モードに従い、`RV-001`・`RV-002` を `40_specification.md` / `42_spec_observer_and_benchmarks.md` / `41_work_packages.md` へ反映し、差分確認後に計画 `ready` へ進めることを推奨。

---

## 5. 差分再レビュー結果（`PT-07` — `PT-06A`/`PT-06B` 修正確認）

- **対象版**: 基準 `cfbaba5` / 計画版 `r1`（`PT-06A`・`PT-06B` 反映後）
- **確認範囲**: `40_specification.md` §5.2、`42_spec_observer_and_benchmarks.md` `D-2409`・§4、`41_work_packages.md` §1.3 L30・§2・§3.2・§5 `WP-3A`
- **保持範囲**: `PT-05` §2 で照合確認済みの他項目（`REQ-01`〜`REQ-08`、Ring 0 差分 0 行、`D-2401`〜`D-2408` / `D-2410`〜`D-2412`、`WP-1`〜`WP-2C` / `WP-3B`〜`WP-4B`）は変更なしのため保持。

| 所見ID | 初回レベル | 再レビュー状態 | 確認根拠 |
| :--- | :---: | :---: | :--- |
| `RV-001` | `Must-fix` | **解消（Closed）** | `40_specification.md` §5.2、`42_spec_observer_and_benchmarks.md` `D-2409`・§4、`41_work_packages.md` §2/§3.2/§5 `WP-3A` に `service_profile_resolver_test.dart`・`four_config_matrix_test.dart`・`context_inspect_tokens_test.dart` の期待値追従と確認コマンドが漏れなく反映されていることを確認。 |
| `RV-002` | `Must-fix` | **解消（Closed）** | `40_specification.md` §5.2、`42_spec_observer_and_benchmarks.md` `D-2409`、`41_work_packages.md` §2/§3.2/§5 `WP-3A` に `packages/agent_acp/lib/src/cli/context_inspect_subcommand.dart` での `ObserverSystemService()` 条件マウントが反映されていることを確認。 |
| `RV-003` | `Suggest` | **解消（Closed）** | `41_work_packages.md` §1.3 L30 が `4-Wave（9 WP）設計` へ修正されていることを確認。 |
| `RV-004` | `Suggest` | **見送り（Deferred）** | 通常モードのため任意改善として見送り記録を維持（進行阻害なし）。 |

- **最終結論**: **残存阻害 0 件（`Critical: 0 / Must-fix: 0`）。`implement` 工程（Wave 1 `WP-1`）へ進行可（`ready` 可）。**
- **`90_status.md` 反映材料**: `PT-07` を `done` へ更新し、残存阻害 `Critical: 0 / Must-fix: 0`（`RV-001`〜`RV-003` 解消、`RV-004` は `Suggest` 見送り）、計画 `r1` を `ready` として返却可。
