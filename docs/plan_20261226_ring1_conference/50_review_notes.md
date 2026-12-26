# 50. 計画レビュー所見・対応履歴（50_review_notes.md）

- **対象プラン**: `docs/plan_20261226_ring1_conference/`（区分: `Full` / 指摘対応モード: `通常` / `worklog: disabled`）
- **レビュー対象版**: 初回計画版 `r1`（`PT-05` 独立計画レビュー・基準ソース版: `git HEAD 28162b6` / `28162b62b8d2da8427771afdbbd087007f4511e6`）
- **対象文書**: `10_claim.md`, `20_app_requirement.md`, `30_requirement.md`, `40_specification.md`, `42_spec_core_decoupling_and_conference_service.md`, `42_spec_protocols_and_convene.md`, `42_spec_rpc_cli_workbench_and_purity.md`, `41_work_packages.md`, `60_review_packet.md`, `env_manifest.md`（`90_status.md` は参照のみ）
- **次に進みたい作業**: 計画 `ready` を確定し、`fm-dev-implement` 工程の Wave 1（`WP-1A`）〜 Wave 4（`WP-4B`）へ進行できる状態かどうかの判定。

---

## 1. 初回独立計画レビュー結論（`PT-05`・計画版 `r1`）

### 1.1 総合判定と進行可能範囲

- **判定結論**: **`ready`（進行阻害事項 0 件 — 初回計画版 `r1` のまま `fm-dev-implement` Wave 1 `WP-1A` へ即座に進行可能）**
  - **`Critical`**: **0 件**
  - **`Must-fix`**: **0 件**
  - **`Suggest`**: **3 件**（`RV-001`, `RV-002`, `RV-003` — 通常モードのため修正ループ不要・見送り `Deferred` 可、実装時の参考メモとして記録）
  - **未確認事項（進行阻害となるもの）**: **0 件**
- **進められる範囲と根拠**:
  - **全 9 要件（`REQ-01`〜`REQ-09`）・全 14 設計項目（`D-2701`〜`D-2714`）・4 Wave / 8 WP（`WP-1A`〜`WP-4B`）一式**:
    1. 利用者判断事項 `B-1`〜`B-5` はすべて合意解決済みであり、`10` / `20` / `30` / `40` / `42`×3 / `41` / `60` / `env_manifest` 間の転記漏れ・矛盾・ID 重複は **0 件**。
    2. 基準コード `28162b6`（全 11 パッケージ・221 テストファイル）に対する独立 `git grep`・シグネチャ突合・反例追跡の結果、Wave 1（10/11 pkg 閉鎖）→ Wave 2（12 pkg 化・11/12 pkg 閉鎖）→ Wave 3（`agent_acp` 統合で全 12/12 pkg 閉鎖、`WP-3B` ∥ `WP-3C` 排他並列）→ Wave 4（3 AOT `.exe` 再ビルド＆クリーン `PATH` 観測 → As-Built 5 文書同期）の各 Gate におけるコンパイル閉鎖・既存テスト追従に漏れがないことを確認した。
    3. `delphi` Stage 1 の `preRoundTranscript` 不変スナップショットによる同調遮断と `chat:group` リアルタイム出力の両立（同一ペルソナが Stage 1 と Stage 2 の双方に参加する場合の `pcb.memory` / `committedMediaIds` 重複抑止、`VISION_NOT_SUPPORTED` 混在時の `lastCommittedImageIndexByPersona` 非更新保護、次ラウンド履歴引き継ぎを含む）、`debate` の 1/2/3/4+ 名ロール割当と縮退境界、および `conference_convene` の 3 層再帰遮断・インメモリ短命 `KernelBootstrap` 無汚染・単一スロット `ProviderExecutionQueue` 非デッドロックがいずれも実コード構造上で破綻なく成立することを確認した。
- **開始条件**:
  - `implement` 工程移行後、直ちに **Wave 1 `WP-1A`** を開始可能（先行調査 WP 不要）。
  - 全工程を通じて `packages/agent_kernel/` 差分 **0 行**・コア固定 **45 syscall**（`kAcpSyscallCatalog` 44）不変・フル構成 **60 RPC** ルート維持、および `41_work_packages.md` §1.3・§3.2 の Gate G1〜G4 とツール独占規約（`dart pub get` は `WP-2A` / `WP-3A`、`mise run web:embed` は `WP-3C`、`mise run build` は `WP-4A` がそれぞれ単独所有）を遵守すること。

### 1.2 所見一覧サマリ

| 所見ID | 指摘レベル | 対象箇所 | 要約 | 通常モードでの扱い |
| :--- | :---: | :--- | :--- | :---: |
| **`RV-001`** | `Suggest` | `42_spec_protocols_and_convene` `[D-2709]` §4.1, `WP-1A` | `deriveChildSession(kind: personaConsult)` は内部で `isGroupChatSession: false` にリセットするため、`deriveIsolatedReadOnlyChildConfig` では後段 `.copyWith(isGroupChatSession: ...)` 上書きと `KernelBootstrap.create` スコープのランタイム依存束縛を行う実装注意メモ | 見送り可（`WP-1A` 実装参考） |
| **`RV-002`** | `Suggest` | `42_spec_core_decoupling_and_conference_service` `[D-2702]` §2.2-5, `42_spec_protocols_and_convene` `[D-2708]` §3.2, `WP-1A` | `KernelBootstrap.create` の `ServiceCommandBindingContext` 生成時に `config.sessionContextIdProvider` から `sessionKey` を補完すると、`ActorSessionManager` 非経由の単体ハーネスでも第 3 層の `sessionKey.isGroupChatContext` 検査が機能し堅牢性が向上 | 見送り可（`WP-1A` 任意補強） |
| **`RV-003`** | `Suggest` | `42_spec_rpc_cli_workbench_and_purity` `[D-2710]` §1.2 L47 / `[D-2711]` §2.1, `WP-3A` | 60 RPC 内訳括弧書きの旧コア数表記（実コードは旧コア 28 → 新コア 26 ＋ 5 サービス 34 ＝ 60 ルートで結論一致）の軽微な算術メモ、および `CliSessionRenderer` バックグラウンド `group_round_finished` 表示への `protocol` 併記案 | 見送り可（`Deferred` / `WP-3A` 任意反映） |

---

## 2. 独立照合結果（実コード `28162b6`・環境宣言・ID 一意性・反例検算）

| 照合項目 | 手段 | 結果 | 根拠（実測・検索アンカー） |
| :--- | :--- | :---: | :--- |
| 基準ソース版・ツリー清浄性 | `git rev-parse HEAD`, `git status --short` | **照合済み（一致）** | `28162b62b8d2da8427771afdbbd087007f4511e6`、既存ソース未変更（`docs/plan_index.md` と `docs/plan_20261226_*` のみ） |
| ツールチェーン版（`env_manifest.md`） | `dart --version`, `mise --version` | **照合済み（一致）** | Dart `3.14.1 (stable)` / `mise 2026.12.15 windows-x64 (2026-12-21)`（`jj` 版文字列はサンドボックス `%APPDATA%\jj` 制限による未照合が `env_manifest.md` に明記済み） |
| 基準テスト資産件数（`env_manifest.md`） | `Get-ChildItem packages -Recurse -Filter "*_test.dart"` | **照合済み（一致）** | 全 11 パッケージ計 **221 ファイル**（`acp:39, domain:4, drivers:48, growth:7, kanban:32, kernel:29, observer:2, runtime:35, shared_board:2, wire:6, workbench:17`）が `env_manifest.md` と完全一致 |
| 基準 3 `.exe` サイズ・SHA-256（`env_manifest.md`） | `Get-Item` + `Get-FileHash -Algorithm SHA256` | **照合済み（一致）** | `agent_os_daemon.exe` (`13732352` / `4B2939FB...`)、`acp_cli_client.exe` (`8295424` / `29057A5E...`)、`acp_kanban_app.exe` (`8128000` / `D35A559A...`) 全件完全一致 |
| ID 一意性（`REQ` / `D-27xx` / `WP`） | 全計画文書＋`docs/` 横断正規表現走査 | **照合済み（一致）** | `REQ-01`〜`REQ-09`（9 件）、`D-2701`〜`D-2714`（14 件）、`WP-1A`〜`WP-4B`（8 件）すべて定義重複 **0 件**・他プランとの ID 衝突 **0 件** |
| 撤去・移設シンボルの全数棚卸し | `git grep`（`GroupChat*`, `groupChatOrchestrator`, `buildGroup*`, `consult:`, `retro:`） | **照合済み（一致）** | `lib/`・`test/` の全ヒット箇所（`agent_kanban/test/board_step_limit_resume_and_auto_review_test.dart` L335、`service_registry_validation_test.dart` L332、`syscall_catalog_and_access_guard_test.dart` L97、`renewal_stores_and_browser_test.dart`、`04_pane_center_chat.js` 含む）が `40` §5・`41` §3.3 に漏れなく割当済み |
| `SystemServiceHost` 実装全数 | `git grep "SystemServiceHost\|ServiceHostExtensions\|AcpRuntimeServicesHost"` | **照合済み（一致）** | 全 5 クラス（`AcpServer`, `_ScopedSystemServiceHost`, `_CapturingSystemServiceHost`, `_MockSystemServiceHost`, `_FullStubSystemServiceHost`）が `[D-2703]` §3.1・`WP-1A`/`WP-3A` と完全一致 |
| AcpServer 60 RPC ルート数検算 | 全パッケージ `lib/` の `registerRequest` 実数カウント＋`acp_rpc_router_and_syscall_catalog_test.dart` 突合 | **照合済み（一致）** | 現行コア 28（`Session 11 + VCS 3 + Context/Persona 8 + Workspace 2 + Chat 4`）＋ Ring 1 32（`kanban 20 + shared_board 5 + observer 2 + growth 5`）＝ **60**。移設後は新コア 26（`Chat 2`）＋ Ring 1 34（既存 32 ＋ `conference 2`）＝ **60 ルート完全一致** |
| `delphi` / `debate` アルゴリズム・履歴／画像反例検算 | `group_chat_orchestrator.dart` 実コード突合＋ラウンド横断トレース | **照合済み（一致）** | ① Stage 1 はペルソナ別 `ManagedActorSession`＋不変 `preRoundTranscript`＋`.agent_os/` VFS 拒否により当該ラウンド他者回答混入 **0 件**、② 同一ペルソナが Stage 1→Stage 2 連続登壇時も `committedMediaIds` ＆ `lastCommittedImageIndexByPersona` により画像二重送信 **0 件**、③ `VISION_NOT_SUPPORTED` スキップ・統合役／裁定役フォールバック・`(N, M)` 全境界に論理破綻なし |
| `conference_convene` 再帰遮断・非デッドロック検算 | `kernel_bootstrap.dart`・`service_registry.dart`・`persona_consult_runner.dart`・`stage3_architecture_and_purity_test.dart` 実読解 | **照合済み（一致）** | ① `_BoundServiceCommandResolver` で `resolveCommand` のみ `bindingContextProvider` を参照する設計は `E3-7` L1078（`list/describe` 時ダミー provider）とも 100% 整合、② 親 `SyscallGate` 実行中は `QueuedLlmDriver` の LLM リース解放済みのため `maxConcurrent == 1` でも直列参加ターンがデッドロックしない、③ `ActorSessionManager` 非使用のため `.agent_os/sessions/` 残留 0・`GrowthCoordinator` 発火 0 |
| `E3-6` 禁止正規表現の誤爆検査 | コア 5 pkg＋`agent_workbench` の `lib/` 全ファイルに対する正規表現走査 | **照合済み（一致）** | 削除対象（`group_chat_orchestrator.dart`, `AgentPrompts.buildGroup*`）・`///` コメント（`E3-6` はコメント除去後に判定）・`agent_wire` 定数定義を除き誤爆 **0 件** |
| CLI `/use` ＆ Pure-Wire Workbench 互換 | `cli_mode_and_routing_test.dart`, `cli_personas_history_workspace_test.dart`, `kanban_cli_runner.dart`, `kanban_workbench_ui_test.dart` 実読解 | **照合済み（一致）** | CLI 既存部分文字列アサート（`[Target] current=group (chat:group)`, `Switched to group chat (chat:group).`, `stopReason=...`）と 100% 互換、`--profile coding` 起動時の `@default` フォールバックおよび Workbench `createElement`/`<select id="group-protocol">` 純粋性（`E3-4`）も完全整合 |

---

## 3. 詳細所見（`Suggest` 3 件・阻害事項 0 件）

### `RV-001`（`Suggest`・任意改善／実装時注意メモ）

```text
所見ID: RV-001
分類 / 対象版 / 対象箇所: Suggest / 計画版 r1（基準 28162b6） / 42_spec_protocols_and_convene.md [D-2709] §4.1、41_work_packages.md §5（WP-1A）
Evidence class / Evidence: E3 /
  - packages/agent_runtime/lib/src/bootstrap/bootstrap_config.dart:"isGroupChatSession: isIsolatedStage1"
  - packages/agent_runtime/lib/src/kernel_bootstrap.dart:"consultConfigCustomizer: (baseConsult) => config"
  - docs/plan_20261226_ring1_conference/42_spec_protocols_and_convene.md:"deriveChildSession(kind: DerivedSessionKind.personaConsult, ...) をベースに"
  - docs/plan_20261226_ring1_conference/42_spec_protocols_and_convene.md:"isGroupChatSession: true かつ isConsultSession: true"
未実施・未解決:
  [D-2709] §4.1 の事後条件（`isConsultSession: true` かつ `isGroupChatSession: true`、親の `llmRouter` / `providerExecutionQueue` / `repoLockRegistry` / `clock` 継承）は明確で矛盾はないが、実コード `28162b6` には実装時に注意すべき内部挙動が 2 点ある：
  1) `KernelBootstrapConfig.deriveChildSession`（`bootstrap_config.dart` L1383）は `kind == DerivedSessionKind.personaConsult`（`isIsolatedStage1 == true`）のとき、引数 `isGroupChatSession` に `true` を渡しても内部の三項演算子で `isGroupChatSession: false` に強制リセットする。
  2) `KernelBootstrap` インスタンス自体は元の `KernelBootstrapConfig`（`providerExecutionQueue` や `repoLockRegistry`）をフィールド保持しておらず、`PersonaConsultRunner`（`kernel_bootstrap.dart` L757-783）のように `KernelBootstrap.create(config)` 内のクロージャで `config` および `drivers.llmRouter` 等を束縛している。
次の作業への影響:
  計画改訂は不要（`WP-1A` は既に `packages/agent_runtime/lib/**` を排他所有している）。`WP-1A` 実装者が `deriveChildSession` の引数だけで `isGroupChatSession: true` になると誤認しないよう留意すればよい。
対応候補 / 解消を確認する方法:
  `WP-1A` で `KernelBootstrap.deriveIsolatedReadOnlyChildConfig` を実装する際、`KernelBootstrap.create(config)` スコープ内で構築したビルダークロージャを経由させ、`config.deriveChildSession(kind: DerivedSessionKind.personaConsult, ...)` の戻り値に対して後段の `.copyWith(isGroupChatSession: isGroupChatSession, llmRouter: drivers.llmRouter, envLoader: drivers.envLoader, redactor: effectiveRedactor, execPolicy: effectiveExecPolicy, ollamaMetadataClient: drivers.ollamaMetadataClient, contextWindowSource: drivers.contextWindowSource, clock: effectiveClock, ...)` で `isGroupChatSession` を確実に設定し、単体テストで `derived.isConsultSession == true && derived.isGroupChatSession == true` をアサートする。
```

### `RV-002`（`Suggest`・任意改善）

```text
所見ID: RV-002
分類 / 対象版 / 対象箇所: Suggest / 計画版 r1（基準 28162b6） / 42_spec_core_decoupling_and_conference_service.md [D-2702] §2.2-5、42_spec_protocols_and_convene.md [D-2708] §3.2、41_work_packages.md §5（WP-1A）
Evidence class / Evidence: E3 /
  - packages/agent_runtime/lib/src/kernel_bootstrap.dart:"final boundServiceResolver = effectiveServiceRegistry?.bindSession("
  - docs/plan_20261226_ring1_conference/42_spec_protocols_and_convene.md:"sessionContext.sessionKey?.isGroupChatContext == true 検査を実行し"
未実施・未解決:
  現行 `kernel_bootstrap.dart` L509-514 の `ServiceCommandBindingContext` 生成では `sessionKey` が省略（`null`）されている。通常の `ActorSessionManager` / `SessionSnapshotMapper` / `ChatWorkspaceRebindService` 経路および `ConferenceConveneRunner` では `bootstrap.isGroupChatSession == true` が設定されるため `SyscallAccessGuard.denyGroupChat()` により `REQ-06` AC2 は既に 100% 満たされるが、`config.sessionContextIdProvider` が指定されている場合に `ServiceCommandBindingContext.sessionKey` も補完しておくと、`ActorSessionManager` を介さず `sessionContextIdProvider: () => 'conference:...'` のみを与えたカスタムテストハーネスでも `[D-2708]` §3.2 第 3 層の `sessionContext.sessionKey?.isGroupChatContext` 検査がそのまま機能する。
次の作業への影響:
  現行仕様のままでも `REQ-06` の受入条件を阻害しない任意の多層防御補強。
対応候補 / 解消を確認する方法:
  必要に応じ `WP-1A` の `kernel_bootstrap.dart` 編集時に、`config.sessionContextIdProvider?.call()?.trim()` が非空であれば `SessionKey` を構築して `ServiceCommandBindingContext.sessionKey` へ渡す。
```

### `RV-003`（`Suggest`・任意改善）

```text
所見ID: RV-003
分類 / 対象版 / 対象箇所: Suggest / 計画版 r1（基準 28162b6） / 42_spec_rpc_cli_workbench_and_purity.md [D-2710] §1.2・[D-2711] §2.1、41_work_packages.md §5（WP-3A）
Evidence class / Evidence: E3 /
  - docs/plan_20261226_ring1_conference/42_spec_rpc_cli_workbench_and_purity.md:"コア 33 ＋ kanban 20 ＋ shared_board 5 ＋ observer 2 ＋ growth 5 − 旧コア group_chat_* 2 ＋ conference 2 ＝ 60 ルート不変"
  - packages/agent_acp/test/acp_rpc_router_and_syscall_catalog_test.dart:"AcpServer registers all 60 client->daemon RPC routes"
  - packages/agent_acp/lib/src/cli/cli_session_renderer.dart:"case 'group_round_finished':"
未実施・未解決:
  要件・動作に影響しない軽微な記載・表示の整理点が 2 点ある：
  1) `42_spec_rpc_cli_workbench_and_purity.md` L47 の括弧書き内訳にある「コア 33」は Step 4（`growth` 5 RPC 分離）以前の数値であり、基準版 `28162b6` の実数は「旧コア 28（`Session 11 + VCS 3 + Context/Persona 8 + Workspace 2 + Chat 4`）→ 新コア 26（`Chat 2`）＋ `kanban` 20 ＋ `shared_board` 5 ＋ `observer` 2 ＋ `growth` 5 ＋ `conference` 2 ＝ **60 ルート**」である（合計 **60 ルート**および移設対象 2 ルート自体は完全に正しい）。
  2) CLI でバックグラウンド通知として `group_round_finished` を描画する `CliSessionRenderer`（`cli_session_renderer.dart` L296、`WP-3A` の所有範囲 `packages/agent_acp/lib/**` 内）にも、`CliTurnExecutor`（`[D-2711]` §2.1-3）と揃えて `protocol=${params['protocol'] ?? 'brainstorm'}` を出力すると CLI 表示がより一貫する。
次の作業への影響:
  いずれも合意要件・テスト成立性を一切阻害しない（通常モードのため見送り `Deferred` 可）。
対応候補 / 解消を確認する方法:
  計画文書の改訂ループは不要。`2)` は必要に応じ `WP-3A` 実装時に `cli_session_renderer.dart` へ併せて反映できる。
```

---

## 4. `90_status.md` への反映材料（Lv.2 `plan leader` 向け）

- **対象版 / 作業**: 初回計画版 `r1`（基準 `git HEAD 28162b6`） / `PT-05`（初回独立計画レビュー）
- **レビュー結果**: **`ready`**（`Critical`: **0 件** / `Must-fix`: **0 件** / `Suggest`: **3 件**［`RV-001`〜`RV-003`、通常モードに従い見送り `Deferred` 可］ / 未確認阻害事項: **0 件**）。`50_review_notes.md` 保存済み。
- **`90_status.md` 更新材料**:
  1. `PT-05`（`fm-dev-reviewer`）を `done` として完了履歴へ記録する（証跡: `docs/plan_20261226_ring1_conference/50_review_notes.md:"1. 初回独立計画レビュー結論（PT-05・計画版 r1）"`）。
  2. `REQ-01`〜`REQ-09` の `WP` 列に `41_work_packages.md` §4.1 の担当 WP（`REQ-01: WP-1A, WP-3A, WP-3C` / `REQ-02: WP-2A, WP-2B, WP-3A` / `REQ-03: WP-2A` / `REQ-04: WP-2A, WP-3A, WP-3C, WP-4A` / `REQ-05: WP-3A, WP-4A` / `REQ-06: WP-1A, WP-2B, WP-3A` / `REQ-07: WP-1A, WP-3B, WP-4A` / `REQ-08: WP-2A, WP-3B, WP-4A` / `REQ-09: WP-4B`）を転記し、環境宣言パスを `docs/plan_20261226_ring1_conference/env_manifest.md` に確定する。
  3. `plan` 工程の結果を **`ready`**（利用可能な計画版 `r1`、基準ソース版 `git HEAD 28162b6`）として確定し、次の工程 **`fm-dev-implement`（Wave 1 `WP-1A` から開始）** へ引き渡す。

---

## 5. 実装工程の help・方針転換記録（`worklog: disabled` のため本書へ記録）

### `WP-3B` `E3-6` `kanban-word` 検出（`packages/agent_runtime/lib/src/prompts/agent_prompts.dart`）

- 症状: `dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart -n "Stage 3 E3"` で `E3-6` の既存検査 `kanban-word (kanban)` が `packages/agent_runtime/lib/src/prompts/agent_prompts.dart` の `groupChatExecutionPolicyNote` 内 `"(such as Kanban cards)"` を検出し 1 件失敗（他 `E3-1/2/3/4/5/7` および新設 `conference` 検査は全合格）。
- 試したこと: `WP-3B` が `28162b6` 時点の `agent_prompts.dart` 由来であることを確認し、権限外編集および `E3-6` 緩和を避けて help を発火。再現コマンド: `dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart -n "E3-6"`。
- 疑っている外的要因: モジュール（コア `agent_runtime` の既存プロンプト文言に Ring 1 語句 `"Kanban"` が残存）。
- 無効になった資産: なし（`WP-3B` の `stage3_architecture_and_purity_test.dart` 変更は有効保持）。
- 方針転換: Lv.2 implement leader 決定 — `E3-6` を一切緩和せず、`WP-1A` 担当の既存 `fm-dev-develop` へ `packages/agent_runtime/lib/src/prompts/agent_prompts.dart` の `"(such as Kanban cards)"` をコア純粋表現 `"(such as task/board cards)"` へ改める局所修正を委譲し、完了後に `WP-3B` で `Stage 3 E3` を再確認する（既存テストに `"Kanban cards"` 文字列アサート 0 件を `git grep` で確認済み）。

### `WP-3C` `kanban_improvement_ui_test.dart` 基準版由来残置アサート（`is-active-turn`）

- 症状: `dart test packages/agent_workbench/test` が `+116 -1` で 1 件失敗（`packages/agent_workbench/test/kanban_improvement_ui_test.dart` L139 `expect(chatJs, contains('is-active-turn'));`）。
- 試したこと: `git log -S "is-active-turn"` および `git show 28162b6:packages/agent_workbench/web/js/04_pane_center_chat.js` を照合し、先行コミット `7d512ba`（`cli profile and kanban bugfix implementation`）で `.group-participant-chip.is-active-turn` が撤去された際にテスト側アサートのみが残置されていたことを確認。
- 疑っている外的要因: 基準版 `28162b6` 由来の残置テストアサート（`WP-3C` の実装変更とは無関係だが `WP-4A` の `mise run check` 全 12 pkg 合格を阻害）。
- 無効になった資産: なし。
- 方針転換: Lv.2 implement leader 決定 — `packages/agent_workbench/test/` は `WP-3C` の排他所有範囲内であるため、`WP-3C` 担当の既存 `fm-dev-develop` にて `kanban_improvement_ui_test.dart` L139 の残置アサート `expect(chatJs, contains('is-active-turn'));` を撤去追従（理由コメント付与）し、`dart test packages/agent_workbench/test` 全 117 件合格を確認する。
