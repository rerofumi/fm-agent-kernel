# 設計仕様書（`40_specification.md`）：`SharedBoard` の Ring 1 分離とマルチサービス運用基盤

- **プラン**: `docs/plan_20261220_ring1_shared_board/`（`tier: Full`） / **基準版**: Git `HEAD` `a8cc6e4`（Step 1 完了時点）
- **入力正本**: [10_claim.md](./10_claim.md) / [20_app_requirement.md](./20_app_requirement.md) / [30_requirement.md](./30_requirement.md)
- **詳細設計仕様書（分割正本）**:
  1. [42_spec_shared_board_and_host_facades.md](./42_spec_shared_board_and_host_facades.md)（`[REQ-01]`〜`[REQ-04]`：`[D-2301]`〜`[D-2307]`）
  2. [42_spec_cli_inspect_purity_and_docs.md](./42_spec_cli_inspect_purity_and_docs.md)（`[REQ-05]`〜`[REQ-09]`：`[D-2308]`〜`[D-2314]`）

---

## 1. 設計概要とスコープ境界

Step 1 で確立した Ring 0 汎用 Service Call IPC 基盤・単一ソース `ServiceManifest`・`agent_kanban` を参照パターンとして、2 つ目の本番サービス **`SharedBoard`** をコア層から新設パッケージ **`packages/agent_shared_board`** へ完全分離する。これにより、**Ring 0 (`packages/agent_kernel/`) 差分 0 行** のままコア固定 syscall 数を **48 → 45** へ削減し、2 本番サービス（重量 `kanban` / 軽量 `shared_board`）の実態に基づくホスト契約分割・1-exe マルチサービス CLI 運用・トークン診断・`E3-6` 自動境界検査・新規サービス切り出し標準手順を定着させる。

- **対象（Step 2）**:
  - `packages/agent_shared_board` 新設（9 パッケージ化）、コア 4 パッケージからの `SharedBoard` 完全撤去、コア固定 syscall **45 種**（`kAcpSyscallCatalog` **44 種**）確定。
  - `SharedBoardSystemService` の単一 `ServiceManifest(serviceId: 'shared_board')` 宣言（3 `direct` `shared_board_*` ＋ 3 `legacyAliases` `sys_shared_board_*` ＋ 5 RPC ＋ 1 通知 ＋ `botHomeReadOnlySubpaths: ['shared_boards']`）。
  - 永続互換・VFS Read-Only 保護・`extraGroupChatActionHints` へのプロンプト移設・`workspace_switch` 再束縛・CLI `/board` および Pure-Wire `agent_workbench` 互換。
  - `SystemServiceHost` の全 **27 メンバー**（16 getter + 11 method）の 4 狭小ファサード（`ServiceHostCore`, `ServiceHostWorkspace`, `ServiceHostRuntime`, `ServiceHostExtensions`）分割と `ServiceHostContext` 導入（`SystemEventBus` は Step 3 移管）。
  - `ServiceProfile`（`full` / `coding` / `core`）と `--enable-service` / `--disable-service` / `--no-kanban` 互換、未知値 `exitCode = 64`、4 構成マトリクス自動テスト。
  - `context inspect` におけるサービス別 Segment 0 推定トークン消費量（JSON / テキスト / オフラインゼロ HTTP）。
  - `E3-1`（9 パッケージ）、`E3-6`（コア 5 + `agent_workbench` → 全 Ring 1 非依存 ＋ Ring 1 相互 import ゼロ）、`E3-7`（`SharedBoardSystemService` 追加）。
  - 3 AOT `.exe` 再ビルド・SDK 除外クリーン `PATH` 検証・As-Built 5 文書更新および新規 Ring 1 サービス切り出し標準手順（プレイブック）の定着。
- **対象外（Step 3〜4 / 範囲外）**: `packages/agent_kernel/` 変更、`SystemEventBus`（Plane 3）、`Observer` / `Growth`、`SharedBoard` 自体の機能拡張（OS プロセス間ロック・認証付き `actorId` 等）、別 `.exe` 分割・稼働中ホットマウント。

---

## 2. 全体アーキテクチャと 9 パッケージ依存 DAG

```mermaid
flowchart TD
    subgraph Core["Core 5 パッケージ（Ring 1 依存 0・E3-6 強制）"]
        wire["agent_wire<br/>(AcpMethods.sharedBoard* 互換維持)"]
        kernel["agent_kernel<br/>(Ring 0 TCB・差分 0 行)"]
        domain["agent_domain<br/>(SharedBoardDocument 撤去)"]
        drivers["agent_drivers<br/>(SharedBoardStore 撤去)"]
        runtime["agent_runtime<br/>(コア 45 syscall・狭小ファサード・ServiceRegistry)"]
    end

    subgraph Ring1["Ring 1 System Services（相互 import 0・E3-6 強制）"]
        kanban["agent_kanban<br/>(重量: Core+Workspace+Runtime+Extensions)"]
        sboard["agent_shared_board [NEW]<br/>(軽量: Core+Workspace のみ)"]
    end

    subgraph Root["単一 Composition Root"]
        acp["agent_acp<br/>(ServiceProfile 解決・AcpServer 組み立て)"]
    end

    wb["agent_workbench<br/>(Pure-Wire / agent_wire のみ依存)"]

    kernel --> wire
    domain --> kernel
    drivers --> domain
    drivers --> kernel
    drivers --> wire
    runtime --> drivers
    runtime --> domain
    runtime --> kernel

    kanban --> runtime
    sboard --> runtime
    acp --> runtime
    acp --> kanban
    acp --> sboard
    wb --> wire
```

---

## 3. 設計項目定義カタログ（`D-2301`〜`D-2314`）

> [!IMPORTANT]
> Step 1（`D-2201`〜`D-2221`）と重複しない `D-2301`〜`D-2314` を不変 ID として採番する。詳細シグネチャ・ファイル一覧・確認手順は各 `42_spec_*.md` を正本とする。

### 3.1 `agent_shared_board` 分離・Manifest・互換・狭小ファサード（[42_spec_shared_board_and_host_facades.md](./42_spec_shared_board_and_host_facades.md)）

D-2301: `packages/agent_shared_board` 新設（9 パッケージ化）、`pubspec.yaml` / `mise.toml` 組み込み、公開 API エクスポート、`agent_kanban` 非依存
D-2302: コア 4 パッケージ（`agent_domain` / `agent_drivers` / `agent_runtime` / `agent_acp`）からの `SharedBoard` 完全撤去、コア固定 syscall 48 → 45（`kAcpSyscallCatalog` 47 → 44）、`packages/agent_kernel/` 差分 0 行維持
D-2303: `SharedBoardSystemService` の単一 `ServiceManifest(serviceId: 'shared_board', version: '1.0.0')` 宣言（3 `direct` `shared_board_*`・3 `legacyAliases` `sys_shared_board_*`・5 RPC・1 通知・`applyIoCap: false`・アクセスガード）
D-2304: 永続互換（`<bot_home>/shared_boards/*.md`, `_active.json`, `AsyncMutex`, persistence-before-notification）と `botHomeReadOnlySubpaths: ['shared_boards']` による VFS Read-Only 保護
D-2305: `agent_prompts.dart` 内の `` `sys_shared_board_*` `` 直書き撤去と `SharedBoardSystemService` の `ServiceSessionContribution.extraGroupChatActionHints` への移設配線
D-2306: `SharedBoardCoordinatorRegistry` の `SharedBoardSystemService` 所有化、`workspace_switch` 時の再束縛（`onBeforeWorkspaceSwitch`）、CLI `/board`・Pure-Wire `agent_workbench` 互換、非マウント時 Fail-Closed（`-32601`）と破棄時後始末
D-2307: `SystemServiceHost` 全 27 メンバーの 4 狭小ファサード（`ServiceHostCore` / `ServiceHostWorkspace` / `ServiceHostRuntime` / `ServiceHostExtensions`）＋ `ServiceHostContext` 分割（`SystemEventBus` なし）、`SharedBoardSystemService` 最小権限化、`KanbanSystemService` と既存モックの整合

### 3.2 CLI プロファイル・トークン診断・`E3-6`・ビルド・文書（[42_spec_cli_inspect_purity_and_docs.md](./42_spec_cli_inspect_purity_and_docs.md)）

D-2308: `ServiceProfile`（`full` / `coding` / `core`）と共通 CLI 解決ヘルパ `ServiceProfileResolver`（`--profile`, `--enable-service`, `--disable-service`, `--no-kanban` 互換、後勝ち増減、未知値 `exitCode = 64`）
D-2309: `AcpServerConfig` のサービス解決優先順位（プログラム明示指定 `services` ＞ プロファイル＋増減）と 4 構成マトリクス自動テスト・実バイナリ観測
D-2310: `ServiceRegistry.buildMountedServicesReport()` 拡張によるサービス別 Segment 0 推定トークン消費量算出（`estimatedToolSchemaTokens`, `estimatedServiceIndexTokens`, `estimatedPromptHintTokens` 等）と `TokenEstimator` 再利用
D-2311: `ContextInspectionReport.toJson()`・`ContextInspectFormatter.formatText`・オフライン `context inspect` でのサービス別推定トークン表示とプロファイル連携
D-2312: `stage3_architecture_and_purity_test.dart` の `E3-1`（9 パッケージ）・`E3-6`（コア 5＋`agent_workbench` → 全 Ring 1 非依存＋Ring 1 相互 import ゼロ）・`E3-7`（`SharedBoardSystemService` Manifest 契約＆JSON ラウンドトリップ追加）
D-2313: Windows 単体 AOT 3 バイナリ再ビルド（`mise run build`）、`mise run check`（9 パッケージ analyze/test + `web:check`）、SDK 除外クリーン `PATH` 起動・NDJSON 純粋性検証
D-2314: As-Built 5 文書（`docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md`）同期と `docs/service_architect.md` への「新規 Ring 1 サービス切り出し／追加の標準手順（プレイブック）」定着

---

## 4. 優先順位・副作用境界・不変条件（一元定義）

1. **サービス構成の解決優先順位（競合時の勝敗規則）**:
   - **最優先**: `AcpServerConfig.services`（プログラム明示指定。`null` 以外ならプロファイル・フラグ・`enableKanban` をすべて上書き）。
   - **次点**: `serviceProfile`（`--profile <full|coding|core>`、既定 `full`）をベース集合とし、CLI 引数の出現順に `--enable-service <id>` / `--disable-service <id>` / `--no-kanban`（`= --disable-service kanban`）を **後勝ち** で適用する（`[D-2308]`, `[D-2309]`）。
   - **互換維持**: 既存の `enableKanban: false` がプログラム指定された場合（かつ `services == null`）は `kanban` をベースから除外する（`[D-2309]`）。
2. **副作用境界**:
   - `SharedBoard` の永続書込は `_boardMutex` 内で `AtomicFileWriter` により完了させ、`_fm_agent_os/shared_board_event` の配信は **必ず `_boardMutex` 解放後** に行う（persistence-before-notification、`[D-2304]`）。
   - `shared_board_list` / `shared_board_read` は `effect: read`, `opensPassGateOnMutation: false` とし、`[PASS]` 抑制を維持する（`[D-2303]`）。
   - `onBeforeWorkspaceSwitch` による切替検証・準備はセッション再束縛とアクティブスコープ確定前に実行し、失敗時は Fail-Closed で切替全体を中断する（`[D-2306]`）。
3. **最小権限と依存境界**:
   - `SharedBoardSystemService` は `ServiceHostCore` と `ServiceHostWorkspace` のみを保持し、`ServiceHostRuntime` / `ServiceHostExtensions` への参照を禁止する（`[D-2307]`）。
   - `agent_shared_board` と `agent_kanban` の相互 import は 0 件、コア 5 パッケージ＋`agent_workbench` から両パッケージへの依存・import・固有シンボルは 0 件（`[D-2312]`）。

---

## 5. 失敗時・状態失効時の安全側挙動サマリ

| 区分 | 発生条件 | 安全側（Fail-Fast / Fail-Closed）の挙動 |
| :--- | :--- | :--- |
| **CLI 不正指定** | 未知の `--profile` / `--enable-service` / `--disable-service` ID | 起動せず `stderr` に許可一覧を出力し `exitCode = 64` で即終了（`[D-2308]`）。 |
| **非マウント時** | `--profile core` / `--disable-service shared_board` 等 | 5 種 RPC は `-32601`、`shared_board_*` / `sys_shared_board_*` / `sys_service_call` はハンドラ未到達で拒否、VFS 保護・グループチャット案内・トークン寄与は 0（`[D-2303]`, `[D-2306]`, `[D-2311]`）。 |
| **アクセス違反** | Ring 3 子ワーカー・相談セッション・Mode A・非 Task Phase | 従来どおり `SyscallAccessGuard` により Fail-Closed 拒否（`[D-2303]`）。 |
| **状態失効** | `workspace_switch`・`/reload`・スナップショット復元 | 現行マウント構成と新 `agentHomeDir` に基づき `SharedBoardCoordinator` / `ServiceCommandResolver` / グループチャットヒントを再束縛し、旧ボットホームの参照をセッションに残さない（`[D-2305]`, `[D-2306]`）。 |
| **破棄済み参照** | `dispose()` 後の `SharedBoardCoordinator` / 通知呼出 | `_disposed` ガードによりイベント送出・通知送信を抑止し、`dispose()` は冪等で例外隔離される（`[D-2306]`）。 |

---

## 6. 要求（`REQ-01`〜`REQ-09`）トレーサビリティマトリクス

| 要求 ID | 正本定義要約 | 対応設計 ID | 詳細仕様書 | 主な証跡 |
| :---: | :--- | :--- | :--- | :---: |
| `[REQ-01]` | `agent_shared_board` 新設・コア撤去・45 syscall・Ring 0 差分 0 行 | `[D-2301]`, `[D-2302]` | `42_spec_shared_board_*` §1, §2 | `E1`, `E3` |
| `[REQ-02]` | `ServiceManifest('shared_board')`・正規名・`legacyAliases`・ガード | `[D-2303]` | `42_spec_shared_board_*` §3 | `E1`, `E3` |
| `[REQ-03]` | 永続互換・VFS 保護・プロンプト移設・CLI/Web 互換・`workspace_switch` | `[D-2304]`, `[D-2305]`, `[D-2306]` | `42_spec_shared_board_*` §4〜§6 | `E1`, `E3` |
| `[REQ-04]` | `SystemServiceHost` 狭小ファサード分割・最小権限化・Kanban 整合 | `[D-2307]` | `42_spec_shared_board_*` §7 | `E1`, `E3` |
| `[REQ-05]` | CLI `--profile` / `--enable/disable-service` / `--no-kanban`・4 構成 | `[D-2308]`, `[D-2309]` | `42_spec_cli_inspect_*` §1, §2 | `E1`, `E2` |
| `[REQ-06]` | `context inspect` のサービス別 Segment 0 推定トークン表示 | `[D-2310]`, `[D-2311]` | `42_spec_cli_inspect_*` §3 | `E1`, `E2` |
| `[REQ-07]` | `E3-1`（9 pkg）・`E3-6`（全 Ring 1 非依存＋相互 import 0）・`E3-7` | `[D-2312]` | `42_spec_cli_inspect_*` §4 | `E1`, `E3` |
| `[REQ-08]` | 3 `.exe` AOT 再ビルド・`mise run check`・クリーン `PATH` 検証 | `[D-2313]` | `42_spec_cli_inspect_*` §5 | `E1`, `E2` |
| `[REQ-09]` | As-Built 5 文書更新・新規 Ring 1 サービス切り出し標準手順定着 | `[D-2314]` | `42_spec_cli_inspect_*` §6 | `E3` |
