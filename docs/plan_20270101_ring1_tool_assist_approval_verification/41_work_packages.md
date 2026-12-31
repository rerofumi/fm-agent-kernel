# 作業パッケージ分解（41_work_packages.md）

> 対象プラン: `docs/plan_20270101_ring1_tool_assist_approval_verification/`（区分: `Full`）
> 基準ソース版: `commitId=225cc101566f`（`changeId=qwzoqxrstlto`、`packages/**` 変更 0 件。直近親 `@- = 9496042aa186 / ptnknvkynxsk` もドキュメントのみ変更）
> 入力正本: [30_requirement.md](./30_requirement.md) / [40_specification.md](./40_specification.md) / [42_spec_tool_assist.md](./42_spec_tool_assist.md) / [42_spec_auto_approval.md](./42_spec_auto_approval.md) / [42_spec_verification.md](./42_spec_verification.md)
> 環境宣言: [env_manifest.md](./env_manifest.md)

本書は `REQ-01`〜`REQ-15`（`今回実装` 15 件。`REQ-16` は後続移管、`REQ-17` は対象外）を、**共有ツリー上で同一ファイルを複数 WP が同時編集しない厳格な排他並列 Wave 構成**へ分解する。優先順位・副作用境界・失敗時／失効時挙動の判断規則は設計正本（`40`/`42` の `[D-*]`）を参照し、本書で再定義しない。

---

## 1. Wave 構成と排他並列マップ

```mermaid
flowchart LR
  W1["Wave 1: WP-1\n17パッケージ構成同期・共通基盤配線"] --> G1{"Gate 1\npub:get / analyze / 基盤テスト"}
  G1 --> W2A["Wave 2: WP-2A\npackages/agent_tool_assist"]
  G1 --> W2B["Wave 2: WP-2B\npackages/agent_auto_approval"]
  G1 --> W2C["Wave 2: WP-2C\npackages/agent_verification"]
  W2A --> G2{"Gate 2\n3サービス単体・統合テスト / analyze"}
  W2B --> G2
  W2C --> G2
  G2 --> W3A["Wave 3: WP-3A\npackages/agent_acp"]
  G2 --> W3B["Wave 3: WP-3B\npackages/agent_workbench"]
  W3A --> G3{"Gate 3\nacp & workbench テスト / web:check"}
  W3B --> G3
  G3 --> W4["Wave 4: WP-4\n全体回帰 / AOT 3 .exe / E2スモーク"]
```

- **並列実行制約**:
  - **Wave 2（`WP-2A` / `WP-2B` / `WP-2C`）**: 互いに別パッケージ・相互 import 0 件（`E3-6`）・ルート `pubspec.yaml` / `mise.toml` / `pubspec.lock` は Wave 1 で確定済みのため、共有ツリー上で **3 並列排他実行** 可能（1 本ずつ直列実行でも同一手順で成立）。
  - **Wave 3（`WP-3A` / `WP-3B`）**: `packages/agent_acp/**` と `packages/agent_workbench/**` は完全別パッケージ（`agent_workbench` は `agent_wire` のみ依存する Pure-Wire 構造、`E3-4`）かつ `packages/agent_acp/pubspec.yaml` の依存追加と `pub:get` を Wave 1 で先行完了させるため、**2 並列排他実行** 可能。
  - **Ring 0 編集禁止（全 Wave 共通）**: `packages/agent_kernel/**` はいかなる WP も編集禁止（差分 0 行）。
  - **ツールチェーン（全 Wave 共通）**: 全 `dart` / ビルド / テスト / 解析コマンドは必ずリポジトリルートで `mise run <task>` または `mise exec -- dart <args...>` 経由で実行する。

---

## 2. WP サマリ表と REQ 対応マトリクス

### 2.1 WP 一覧表

| WP | Wave | 担当役 | 目的・対応 REQ | 排他所有範囲（編集可） | 成果・完了条件 | 依存・統合・確認 |
| :--- | :---: | :--- | :--- | :--- | :--- | :--- |
| **WP-1** | 1 | `develop` | 17 パッケージ構成同期（スケルトン登録含む）と共通基盤配線 / `REQ-01`, `REQ-07`, `REQ-15` | `pubspec.yaml`, `mise.toml`, `packages/agent_acp/pubspec.yaml`, 新規 3 パッケージ最小スケルトン, `packages/agent_wire/**`, `packages/agent_drivers/**`, `packages/agent_runtime/**` | 17 パッケージ解決・新規 3 RPC 定数・`ModelsConfig.autoApproval`・`ApprovalInterceptor` 配線完了。`mise run pub:get && mise run analyze` 合格、基盤 3 パッケージテスト合格 | 開始条件なし（即開始可）。Gate 1 通過後に Wave 2 解放 |
| **WP-2A** | 2 | `develop` | `agent_tool_assist` 3 本柱実装と単体／統合テスト / `REQ-03`, `REQ-04`, `REQ-05`, `REQ-06` | `packages/agent_tool_assist/**` | `[D-4101]`〜`[D-4104]` 実装と 4 テストファイル合格、`E3-3`/`E3-6` 違反 0 | 依存: `WP-1`（Gate 1）。`WP-2B`/`WP-2C` と並列可。引き渡し: `WP-3A` |
| **WP-2B** | 2 | `develop` | `agent_auto_approval` 評価器・RPC 実装と単体／統合テスト / `REQ-07`, `REQ-08` | `packages/agent_auto_approval/**` | `[D-4201]`, `[D-4203]`, `[D-4204]`（RPC）実装と 2 テストファイル（全 8 分岐）合格、`E3-3`/`E3-6` 違反 0 | 依存: `WP-1`（Gate 1）。`WP-2A`/`WP-2C` と並列可。引き渡し: `WP-3A` |
| **WP-2C** | 2 | `develop` | `agent_verification` 3 発動モード実装と実 `jj` 単体／統合テスト / `REQ-11`, `REQ-12`, `REQ-13`, `REQ-14` | `packages/agent_verification/**` | `[D-4301]`〜`[D-4305]` 実装と 4 テストファイル（実 `jj` `ws-verify-*` 回収含む）合格、`E3-3`/`E3-6` 違反 0 | 依存: `WP-1`（Gate 1）。`WP-2A`/`WP-2B` と並列可。引き渡し: `WP-3A` |
| **WP-3A** | 3 | `develop` | `agent_acp` 3 サービスマウント・10 サービス化・CLI/Daemon `decision` 統合・契約テスト追従 / `REQ-01`, `REQ-02`, `REQ-07`, `REQ-08`, `REQ-09`, `REQ-14` | `packages/agent_acp/**`（`pubspec.yaml` は `WP-1` で更新済み） | 10 サービスプロファイル・`InterceptingApprovalHandler`・`--permission-policy decision`・`/permission decision`・`context inspect`・既存 6 テスト追従（`acp_cli_profile_forwarding_test.dart`, `context_inspect_tokens_test.dart` 含む）＋新規統合テスト合格 | 依存: `WP-2A`, `WP-2B`, `WP-2C`（Gate 2）。`WP-3B` と並列可。引き渡し: `WP-4` |
| **WP-3B** | 3 | `develop` | `agent_workbench` 10 サービス同期・API 3 択対応・Web UI 3 択承認統合・`web:embed`・テスト追従 / `REQ-01`, `REQ-02`, `REQ-10` | `packages/agent_workbench/**` | `KanbanCliRunner` 10 サービス化・`/api/state` & `/api/permissions/policy` 3 択対応・Web UI 3 択（10 ファイル・0 URL）・`mise run web:check` 合格・既存 2 テスト追従＋新規テスト合格 | 依存: `WP-2A`, `WP-2B`, `WP-2C`（Gate 2）。`WP-3A` と並列可。引き渡し: `WP-4` |
| **WP-4** | 4 | `tester`（修正時 `develop`） | 全体回帰・AOT 3 `.exe` ビルド・自律 E2 スモーク検証 / `REQ-01`, `REQ-02`, `REQ-09`, `REQ-10`, `REQ-11`, `REQ-15` | 検証専用（プロダクトコード原則非編集。一時ファイルは `.planworks/` のみ） | `jj diff` Ring 0 空確認、`mise run check` 全合格、`mise run build` 3 `.exe` 成功、AOT 3 `.exe` 自律 E2 スモーク全合格・一時資産片付け完了 | 依存: `WP-3A`, `WP-3B`（Gate 3）。完了後に独立 `fm-dev-acceptance` へ引き渡し |

### 2.2 REQ → 設計 ID → WP 対応表（抜け漏れ照合）

| REQ | 状態 | 対象設計 ID | 担当 WP（実装／検証） | 証跡区分 |
| :--- | :---: | :--- | :--- | :---: |
| `REQ-01` | 今回実装 | `[D-4001]` | `WP-1`, `WP-3A`, `WP-3B`, `WP-4` | E1・E3 |
| `REQ-02` | 今回実装 | `[D-4002]` | `WP-3A`, `WP-3B`, `WP-4` | E1・E2 |
| `REQ-03` | 今回実装 | `[D-4101]` | `WP-2A`, `WP-3A`（`context inspect`） | E1・E3 |
| `REQ-04` | 今回実装 | `[D-4102]` | `WP-2A` | E1 |
| `REQ-05` | 今回実装 | `[D-4103]` | `WP-2A` | E1 |
| `REQ-06` | 今回実装 | `[D-4104]` | `WP-2A` | E1 |
| `REQ-07` | 今回実装 | `[D-4201]`, `[D-4202]` | `WP-1`, `WP-2B`, `WP-3A` | E1・E3 |
| `REQ-08` | 今回実装 | `[D-4203]` | `WP-2B`, `WP-3A` | E1 |
| `REQ-09` | 今回実装 | `[D-4204]` | `WP-3A`, `WP-4` | E1・E2 |
| `REQ-10` | 今回実装 | `[D-4205]` | `WP-3B`, `WP-4` | E1・E2 |
| `REQ-11` | 今回実装 | `[D-4301]`, `[D-4302]` | `WP-2C`, `WP-4` | E1・E2 |
| `REQ-12` | 今回実装 | `[D-4303]` | `WP-2C` | E1 |
| `REQ-13` | 今回実装 | `[D-4304]` | `WP-2C` | E1 |
| `REQ-14` | 今回実装 | `[D-4305]` | `WP-2C`, `WP-3A` | E1 |
| `REQ-15` | 今回実装 | `[D-4003]` | `WP-1`, `WP-3A`, `WP-3B`, `WP-4` | E1・E2 |
| `REQ-16` | 後続移管 | — | （対象外：Cross-Model LLM レビュー） | — |
| `REQ-17` | 対象外 | — | （対象外：外部クラウド実課金・Web UI `verification` パネル新設） | — |

---

## 3. 各 WP の詳細仕様

### WP-1: 17 パッケージ構成同期・共通基盤配線（Wave 1）

- **WP-ID / 目的 / 対応 REQ**: `WP-1` / 17 パッケージ構成同期（新規 3 パッケージ最小スケルトン登録含む）および `agent_wire` / `agent_drivers` / `agent_runtime` の共通契約配線 / `REQ-01`, `REQ-07`, `REQ-15`（`[D-4001]`, `[D-4003]`, `[D-4201]`, `[D-4202]`）
- **必要な入力・参照版**:
  - 基準版 `225cc101566f`（作業ツリー `@- = 9496042aa186`）
  - [40_specification.md](./40_specification.md) §2, §5, §6
  - [42_spec_auto_approval.md](./42_spec_auto_approval.md) §1.2, §2
- **変更する範囲と維持する振る舞い**:
  - 変更対象（排他所有）:
    1. `pubspec.yaml`（`workspace:` に `packages/agent_tool_assist`, `packages/agent_auto_approval`, `packages/agent_verification` を追加）
    2. `mise.toml`（`pub:get` / `analyze` / `test` の記述・`build:daemon` / `build:cli` の `sources`・`test` タスク引数へ新規 3 パッケージを追加）
    3. 新規 3 パッケージの最小スケルトン作成:
       - `packages/agent_tool_assist/{pubspec.yaml,lib/agent_tool_assist.dart,test/placeholder_test.dart}`（依存: `agent_kernel`, `agent_runtime`, `path`）
       - `packages/agent_auto_approval/{pubspec.yaml,lib/agent_auto_approval.dart,test/placeholder_test.dart}`（依存: `agent_kernel`, `agent_drivers`, `agent_runtime`, `agent_wire`）
       - `packages/agent_verification/{pubspec.yaml,lib/agent_verification.dart,test/placeholder_test.dart}`（依存: `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`, `agent_wire`, `path`）
    4. `packages/agent_acp/pubspec.yaml`（新規 3 パッケージへの path 依存を先行登録し、Wave 2/3 での `pubspec.lock` 競合を防止）
    5. `packages/agent_wire/lib/src/acp_protocol_constants.dart`（`_fm_agent_os/auto_approval/status`, `_fm_agent_os/auto_approval/set_mode`, `_fm_agent_os/verification/status` 定数追加）
    6. `packages/agent_drivers/lib/src/llm/models_config.dart`（`AutoApprovalStaticConfig` と `ModelsConfig.autoApproval` パース、生 API キー拒否、範囲外フォールバック）＋ `packages/agent_drivers/test/models_config_and_catalog_test.dart` へテスト追加
    7. `packages/agent_runtime/lib/src/services/approval_interceptor.dart`（新規：`ApprovalInterceptor` インターフェース）、`packages/agent_runtime/lib/src/services/system_service.dart`（`ServiceHostExtensions.registerApprovalInterceptor` 追加）、`packages/agent_runtime/lib/agent_runtime.dart`（export 追加）
  - 維持する振る舞い:
    - `packages/agent_kernel/**` は一切変更しない（差分 0 行）。
    - コア 5 パッケージから全 10 Ring 1 パッケージへの依存 0 件。
    - 既存 `.agent_os/models.json`（`"autoApproval"` 省略時）の既存動作・パース結果を 100% 維持。
- **作る成果**: 17 パッケージ解決済みワークスペース、`pubspec.lock` 同期、新規 3 RPC 定数、`AutoApprovalStaticConfig`、`ApprovalInterceptor` ポート。
- **開始条件・依存**: なし（`implement` 開始直後に着手可能）。
- **完了条件・確認方法**:
  - `mise run pub:get && mise run analyze` が警告・エラー 0 で合格すること（E1）。
  - `mise exec -- dart test packages/agent_wire/test packages/agent_drivers/test packages/agent_runtime/test` が全合格すること（E1）。
  - `jj diff --from 225cc101566f --to @ -- packages/agent_kernel` が空出力であること（E3）。
- **統合先・後続への引き渡し**: Gate 1 通過後、`WP-2A` / `WP-2B` / `WP-2C` へ 17 パッケージ共通基盤を引き渡す（各スケルトンの `placeholder_test.dart` は Wave 2 各 WP で実テストへ置換・削除する）。
- **未実施・未解決**: なし。

---

### WP-2A: `packages/agent_tool_assist` 実装とテスト（Wave 2・並列可）

- **WP-ID / 目的 / 対応 REQ**: `WP-2A` / `agent_tool_assist` 3 本柱（近傍アンカー・`EINVAL` 訂正・2 段階 Doom-Loop Breaker）の実装と単体／統合テスト / `REQ-03`, `REQ-04`, `REQ-05`, `REQ-06`（`[D-4101]`〜`[D-4104]`）
- **必要な入力・参照版**:
  - `WP-1` 完了後の作業ツリー
  - [42_spec_tool_assist.md](./42_spec_tool_assist.md) 全文（§1〜§5）
  - [40_specification.md](./40_specification.md) §4〜§6
- **変更する範囲と維持する振る舞い**:
  - 変更対象（排他所有）: `packages/agent_tool_assist/**` のみ（`lib/`, `test/`、`placeholder_test.dart` 削除含む）。
  - 維持する振る舞い:
    - `hidden`（`commands: []`・Segment 0 増分 `0 tok`）。
    - `HookAfterReplace` を一切返さず、Stage 2/4 権限・承認エラー（`EPERM`, `EACCES`, `ECANCELLED`）に非介入。
    - `stdout` 直接参照 0 件（`E3-3`）、他 Ring 1 パッケージへの依存・import 0 件（`E3-6`）。
- **作る成果**:
  - `packages/agent_tool_assist/lib/agent_tool_assist.dart`
  - `packages/agent_tool_assist/lib/src/{tool_assist_system_service,tool_assist_session_state,edit_block_anchor_suggester,einval_hint_suggester,doom_loop_breaker}.dart`
  - `packages/agent_tool_assist/test/{tool_assist_service_test,edit_block_anchor_suggester_test,einval_hint_suggester_test,doom_loop_breaker_test}.dart`（確認項目は `42_spec_tool_assist.md` §5 を参照）
- **開始条件・依存**: `WP-1` 完了（Gate 1 通過）。`WP-2B`・`WP-2C` と完全排他並列実行可。
- **完了条件・確認方法**:
  - `mise exec -- dart test packages/agent_tool_assist/test` 全合格（E1）。
  - `mise run analyze` で `packages/agent_tool_assist` に警告・エラー 0（E1）。
  - `lib/` 内の `stdout` 参照 0 件・他 Ring 1 パッケージ import 0 件（E3）。
- **統合先・後続への引き渡し**: Gate 2 通過後、`WP-3A`（`AcpServer` マウントおよび `ServiceManifestSnapshotProvider` 注入）へ引き渡す。
- **未実施・未解決**: なし。

---

### WP-2B: `packages/agent_auto_approval` 実装とテスト（Wave 2・並列可）

- **WP-ID / 目的 / 対応 REQ**: `WP-2B` / `agent_auto_approval` サービス契約・Decision 評価器・完全 Fail-Closed フォールバック・Plane 2 RPC ハンドラの実装と単体／統合テスト / `REQ-07`, `REQ-08`（`[D-4201]`, `[D-4203]`, `[D-4204]` の RPC 部分）
- **必要な入力・参照版**:
  - `WP-1` 完了後の作業ツリー（`ApprovalInterceptor`, `ModelsConfig.autoApproval`, 新規 RPC 定数）
  - [42_spec_auto_approval.md](./42_spec_auto_approval.md) §1, §3, §4.1, §6
  - [40_specification.md](./40_specification.md) §4〜§6
- **変更する範囲と維持する振る舞い**:
  - 変更対象（排他所有）: `packages/agent_auto_approval/**` のみ（`lib/`, `test/`、`placeholder_test.dart` 削除含む）。
  - 維持する振る舞い:
    - `hidden`（`commands: []`・Segment 0 増分 `0 tok`）。
    - `agent_decision` を直接 import せず `ServiceHostRuntime.decisionEvaluationPort` のみ使用（`E3-6`）。
    - 実行中 Bot モデル非流用、自動許可時は `allowOnce` のみ返却（`allowAlways` 禁止）、判定不能・不確実・固定除外・未設定・失敗・タイムアウト・キャンセル時は全例 Fail-Closed（`null`）。
    - `stdout` 直接参照 0 件（`E3-3`）。
- **作る成果**:
  - `packages/agent_auto_approval/lib/agent_auto_approval.dart`
  - `packages/agent_auto_approval/lib/src/{auto_approval_system_service,auto_approval_evaluator,auto_approval_rpc_handlers}.dart`
  - `packages/agent_auto_approval/test/{auto_approval_service_test,auto_approval_evaluator_test}.dart`（全 8 分岐・監査イベント確認項目は `42_spec_auto_approval.md` §6 を参照）
- **開始条件・依存**: `WP-1` 完了（Gate 1 通過）。`WP-2A`・`WP-2C` と完全排他並列実行可。
- **完了条件・確認方法**:
  - `mise exec -- dart test packages/agent_auto_approval/test` 全合格（E1）。
  - `mise run analyze` で `packages/agent_auto_approval` に警告・エラー 0（E1）。
  - `lib/` 内の `stdout` 参照 0 件・他 Ring 1 パッケージ（特に `agent_decision`）import 0 件（E3）。
- **統合先・後続への引き渡し**: Gate 2 通過後、`WP-3A`（`AcpServer` マウント・`InterceptingApprovalHandler` 接続・CLI/Daemon 同期）へ引き渡す。
- **未実施・未解決**: なし。

---

### WP-2C: `packages/agent_verification` 実装とテスト（Wave 2・並列可）

- **WP-ID / 目的 / 対応 REQ**: `WP-2C` / `agent_verification` の宣言的スイート `suites.json`・`ws-verify-*` 無菌室隔離実行・モード A/B/C・RPC/状態照会の実装と単体／統合テスト / `REQ-11`, `REQ-12`, `REQ-13`, `REQ-14`（`[D-4301]`〜`[D-4305]`）
- **必要な入力・参照版**:
  - `WP-1` 完了後の作業ツリー（新規 RPC 定数）
  - [42_spec_verification.md](./42_spec_verification.md) 全文（§1〜§4）
  - [40_specification.md](./40_specification.md) §4〜§6
- **変更する範囲と維持する振る舞い**:
  - 変更対象（排他所有）: `packages/agent_verification/**` のみ（`lib/`, `test/`、`placeholder_test.dart` 削除含む）。
  - 維持する振る舞い:
    - `discoverable` 2 コマンド（`verification_run`, `verification_status`）、`ownedWorkspacePrefixes: {'ws-verify-'}`、`botHomeReadOnlySubpaths: ['services/verification']`。
    - `suites.json` 未配置時は全モード 0 実行自動スキップ。任意引数注入・未宣言スイート指定は `EINVAL` 拒否。
    - `agent_kanban` を直接 import せず `SystemEventBus` + `BackgroundJobPort` で疎結合連携（`E3-6`）。
    - 隔離実行後の `ws-verify-*` は `try / finally` で必ず `forget` + 削除し、対象作業ツリーを変更しない。`stdout` 直接参照 0 件（`E3-3`）。
- **作る成果**:
  - `packages/agent_verification/lib/agent_verification.dart`
  - `packages/agent_verification/lib/src/{verification_system_service,verification_suites_config,verification_sandbox_runner,verification_report_store,verification_command_specs}.dart`
  - `packages/agent_verification/test/{verification_sandbox_and_config_test,verification_pre_squash_hook_test,verification_review_event_test,verification_commands_and_rpc_test}.dart`（確認項目は `42_spec_verification.md` §4 を参照）
- **開始条件・依存**: `WP-1` 完了（Gate 1 通過）。`WP-2A`・`WP-2B` と完全排他並列実行可。
- **完了条件・確認方法**:
  - `mise exec -- dart test packages/agent_verification/test` 全合格（実 `jj` 一時リポジトリでの `ws-verify-*` 作成・Win32 Job Object 実行・回収 0 件残存確認を含む）（E1・E2）。
  - `mise run analyze` で `packages/agent_verification` に警告・エラー 0（E1）。
  - `lib/` 内の `stdout` 参照 0 件・他 Ring 1 パッケージ（特に `agent_kanban`）import 0 件（E3）。
- **統合先・後続への引き渡し**: Gate 2 通過後、`WP-3A`（`AcpServer` マウントおよび `context inspect` 反映）へ引き渡す。
- **未実施・未解決**: なし。

---

### WP-3A: `packages/agent_acp` 配線・CLI/Daemon 統合・契約テスト追従（Wave 3・並列可）

- **WP-ID / 目的 / 対応 REQ**: `WP-3A` / Composition Root（`AcpServer`）への 3 サービスマウント、10 サービス起動プロファイル化、`InterceptingApprovalHandler` 接続、CLI/Daemon `--permission-policy decision` & `/permission decision` 統合、`context inspect` 同期、既存契約テスト追従 / `REQ-01`, `REQ-02`, `REQ-07`, `REQ-08`, `REQ-09`, `REQ-14`（`[D-4001]`, `[D-4002]`, `[D-4201]`, `[D-4204]`, `[D-4305]`）
- **必要な入力・参照版**:
  - Gate 2 完了後の作業ツリー（`WP-2A`, `WP-2B`, `WP-2C` の公開 API）
  - [40_specification.md](./40_specification.md) §2〜§6
  - [42_spec_auto_approval.md](./42_spec_auto_approval.md) §1.2, §4, §6
- **変更する範囲と維持する振る舞い**:
  - 変更対象（排他所有）: `packages/agent_acp/**` のみ（棚卸しファイル一覧は `40_specification.md` §6.2 を参照）:
    - `lib/src/server/service_profile_resolver.dart`（10 サービス ID・`full` 10 / `coding` 8 / `core` 0・help 同期）
    - `lib/src/acp_server.dart`, `lib/src/acp_bootstrap_wiring.dart`（3 サービス生成マウント、`ApprovalInterceptor` 単一スロット登録、`InterceptingApprovalHandler` ラップ、`ToolAssistSystemService` への `ServiceManifestSnapshotProvider` 注入、`initialApprovalMode`）
    - `lib/src/cli/context_inspect_subcommand.dart`（10 サービスオフライン検査）
    - `lib/src/cli/cli_permission_and_stdin.dart`, `lib/src/cli/cli_session_control_commands.dart`, `lib/src/cli/acp_cli_runner.dart`, `bin/agent_os_daemon.dart`（`--permission-policy decision` / `/permission decision` / `needStdinReader` 拡張）
    - 既存契約テスト 6 ファイル追従（`stage3_architecture_and_purity_test.dart`, `service_profile_resolver_test.dart`, `acp_rpc_router_and_syscall_catalog_test.dart`, `four_config_matrix_test.dart`, `acp_cli_profile_forwarding_test.dart`, `context_inspect_tokens_test.dart`）
    - 新規テスト `packages/agent_acp/test/auto_approval_cli_integration_test.dart`
  - 維持する振る舞い:
    - 既存の `--profile full|coding|core`, `--no-kanban`, 既存 7 サービス、既存 `--permission-policy` 値（`interactive`, `allow_once`, `allow_always`, `reject_once`, 順序・ルール指定）の完全後方互換。
    - コア 43 syscall（42 記述子）不変、Ring 0 差分 0 行、全 10 Ring 1 相互 import 0 件（90 順序対、`E3-6`）。
- **作る成果**: 10 サービス稼働 `AcpServer`、CLI/Daemon `decision` 承認統合、17 パッケージ DAG 契約テスト更新（既存 6 ファイル追従）、CLI 統合テスト。
- **開始条件・依存**: `WP-2A`, `WP-2B`, `WP-2C` 全完了（Gate 2 通過）。`WP-3B` と完全排他並列実行可。
- **完了条件・確認方法**:
  - `mise exec -- dart test packages/agent_acp/test` 全合格（17 パッケージ `E3-4`/`E3-6`・43 syscall 不変・+3 RPC・10 サービスプロファイル・`acp_cli_profile_forwarding_test.dart` ヘルプ表記追従・`context_inspect_tokens_test.dart` 10 サービス構成追従・CLI `decision` 統合を含む）（E1）。
  - `mise run analyze` で `packages/agent_acp` に警告・エラー 0（E1）。
- **統合先・後続への引き渡し**: Gate 3 通過後、`WP-4`（全体回帰・AOT ビルド・E2 スモーク）へ引き渡す。
- **未実施・未解決**: なし。

---

### WP-3B: `packages/agent_workbench` 配線・Web UI 3 択承認統合（Wave 3・並列可）

- **WP-ID / 目的 / 対応 REQ**: `WP-3B` / `KanbanCliRunner` の 10 サービス ID・`--permission-policy` 同期、Bridge/Server の `/api/state` & `/api/permissions/policy` 3 択拡張、Web UI 統合設定ダイアログ「実行・承認」3 択スイッチ統合、`mise run web:embed` 同期、既存テスト追従 / `REQ-01`, `REQ-02`, `REQ-10`（`[D-4001]`, `[D-4002]`, `[D-4205]`）
- **必要な入力・参照版**:
  - Gate 2 完了後の作業ツリー（`agent_wire` 新規 RPC 定数）
  - [40_specification.md](./40_specification.md) §2, §3, §6
  - [42_spec_auto_approval.md](./42_spec_auto_approval.md) §5, §6
- **変更する範囲と維持する振る舞い**:
  - 変更対象（排他所有）: `packages/agent_workbench/**` のみ（棚卸しファイル一覧は `40_specification.md` §6.2 を参照）:
    - `lib/src/kanban_cli_runner.dart`（10 サービス ID 同期、`--permission-policy interactive|decision|allow_once` 受理、未知値終了コード `64`）
    - `lib/src/bridge_transport_state.dart`, `lib/src/bridge_permission_broker.dart`, `lib/src/bridge_snapshot_builder.dart`, `lib/src/kanban_acp_bridge.dart`（`decisionApproval` キャッシュ・`/api/permissions/policy` 3 択対応・`autoApprove` 後方互換維持・未設定時 HTTP 400/409 拒否）
    - `web/{index.html,styles.css,js/01_state_and_api.js,js/03_pane_left_and_header.js,js/08_ws_and_init.js}`（`#approval-policy-group` 3 択ラジオ、`#approval-mode-decision` disabled＆理由表示、トップバー `#btn-runtime-limits` 3 態テキスト更新・ゼロレイアウトシフト）
    - `lib/src/kanban_ui_assets.dart`（必ず `mise run web:embed` で再生成。手編集禁止）
    - 既存テスト 2 ファイル追従（`kanban_cli_runner_profile_test.dart`, `kanban_improvement_ui_test.dart`）＋ 新規 `packages/agent_workbench/test/auto_approval_workbench_test.dart`
  - 維持する振る舞い:
    - Pure-Wire（`agent_wire` のみ依存、`E3-4`）。
    - HTTP ルート 52 ルート（10 GET + 42 POST）増減 0、CSRF 構成不変、`autoApprove: true|false` 後方互換。
    - `packages/agent_workbench/web/` 既存 10 ファイル構成維持、外部 URL ゼロ、トップバー高さ（44px）・1 行構成不変。
- **作る成果**: 10 サービス同期済み Workbench、3 択承認 Bridge/API/Web UI、埋め込みアセット同期、Workbench テスト群。
- **開始条件・依存**: `WP-2A`, `WP-2B`, `WP-2C` 全完了（Gate 2 通過）。`WP-3A` と完全排他並列実行可。
- **完了条件・確認方法**:
  - `mise run web:embed && mise run web:check` 合格（E1）。
  - `mise exec -- dart test packages/agent_workbench/test` 全合格（52 ルート維持・10 ファイル維持・3 択 API/UI・`autoApprove` 互換を含む）（E1）。
  - `mise run analyze` で `packages/agent_workbench` に警告・エラー 0（E1）。
- **統合先・後続への引き渡し**: Gate 3 通過後、`WP-4`（全体回帰・AOT ビルド・E2 スモーク）へ引き渡す。
- **未実施・未解決**: なし。

---

### WP-4: 全体統合検証・AOT 3 `.exe` ビルド・自律 E2 スモーク（Wave 4・統合ゲート）

- **WP-ID / 目的 / 対応 REQ**: `WP-4` / 全 17 パッケージ統合回帰検証、Ring 0 非変更照合、AOT 3 `.exe` ビルド、およびビルド済み 3 `.exe` を用いた自律 E2 スモーク検証 / `REQ-01`, `REQ-02`, `REQ-09`, `REQ-10`, `REQ-11`, `REQ-15`（全 15 REQ の統合確認、`[D-4001]`, `[D-4002]`, `[D-4003]`）
- **必要な入力・参照版**:
  - Gate 3 完了後の作業ツリー（`WP-1`〜`WP-3B` 全完了）
  - [30_requirement.md](./30_requirement.md) §1〜§3
  - [40_specification.md](./40_specification.md) §7
  - [env_manifest.md](./env_manifest.md)
- **変更する範囲と維持する振る舞い**:
  - 変更対象: 原則プロダクトコード編集なし（検証用一時リポジトリ・一時スクリプトは `.planworks/` 配下のみに作成し、検証完了後に削除する）。回帰・不具合を発見した場合は原因と再現手順を leader へ返却し、該当パッケージ所有 WP 担当（`develop`）へ差し戻す。
  - 維持する振る舞い: 稼働中 `build/*.exe` を残さない、外部クラウド API への実課金リクエスト 0 件。
- **作る成果**: 全 17 パッケージ E1 実行結果、AOT 3 `.exe` ビルド成果物（`build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`）、自律 E2 スモーク観測記録（コマンド・期待と実際）。
- **開始条件・依存**: `WP-3A`, `WP-3B` 全完了（Gate 3 通過）。
- **完了条件・確認方法**:
  1. **Ring 0 非変更照合（E3）**: `jj diff --from 225cc101566f --to @ -- packages/agent_kernel` が空出力。
  2. **全体静的解析・Web 整合・全テスト（E1）**: `mise run check` が全 17 パッケージで警告・エラー 0・全テスト合格。
  3. **AOT 3 `.exe` ビルド（E1）**: 稼働中 `build/*.exe` プロセスなしを確認後、`mise run build` が成功し 3 `.exe` が更新されること。
  4. **AOT 3 `.exe` 自律 E2 スモーク（E2）**:
     - `build/acp_cli_client.exe context inspect --profile full|coding|core --json` で 10/8/0 サービス構成・Segment 0 トークン内訳（`tool_assist` 0 tok, `auto_approval` 0 tok）、未知フラグ終了コード `64` を観測。
     - `build/agent_os_daemon.exe` + `build/acp_cli_client.exe --permission-policy decision`（ローカル loopback モック Decision サーバー接続）で高確信安全の非対話通過と Fail-Closed フォールバックを観測。
     - `build/acp_kanban_app.exe` 実 HTTP サーバー（＋必要時 Headless Edge）で `/api/state` / `/api/permissions/policy` 3 択切替、`decision` 未設定時の 400/409 拒否＆UI `disabled` 表示、トップバー高さ不変（レイアウトシフト 0）を観測。
     - 実 `jj` 一時リポジトリ（`.planworks/`）＋ `suites.json` で `ws-verify-*` 隔離実行と終了後 `jj workspace list` 残存 0 件を観測。
  5. **後片付け**: テスト起動プロセス全終了、`.planworks/` 一時ファイル削除。
- **統合先・後続への引き渡し**: Lv.2 `implement` leader へ証跡を返却し、独立 Lv.3 `fm-dev-acceptance` による `REQ-01`〜`REQ-15` の受け入れ判定へ引き渡す。
- **未実施・未解決**: なし。

---

## 4. 統合・差し戻し・終了ルール

1. **WP 完了 ≠ REQ 受け入れ合格**: 各 WP の完了報告は `Implementer state: implemented` の根拠であり、`REQ-01`〜`REQ-15` の `Acceptance: pass` は Wave 4 完了後に独立した `fm-dev-acceptance` が `30_requirement.md` と `env_manifest.md` に照らして判定する。
2. **並列実行時の安全弁**: Wave 2（3 並列）および Wave 3（2 並列）では、各担当は自 WP の排他所有範囲外を編集してはならない。共有インターフェース（`agent_wire` / `agent_drivers` / `agent_runtime` / `pubspec.yaml` / `mise.toml`）の修正が必要になった場合は独断で編集せず、Lv.2 `implement` leader へ差し戻して Wave 1 相当の直列更新を行ってから再開する。
3. **現行文書反映（リリース工程）**: 全 `REQ-01`〜`REQ-15` が `pass` になった後、`fm-dev-release` により現行ドキュメント（`README.md`, `docs/architect.md`, `docs/reference.md`, `docs/ref_kernel.md`, `docs/ref_cli.md`, `docs/ref_app.md` の必要箇所）および `docs/plan_index.md` へ確定事項を反映する。
