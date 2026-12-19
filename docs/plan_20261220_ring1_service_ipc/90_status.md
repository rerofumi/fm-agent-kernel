tier: Full
state: planned
worklog: disabled

# 進捗管理正本（90_status.md）— `plan_20261220_ring1_service_ipc`

## 基本情報

- **プランディレクトリ**: `docs/plan_20261220_ring1_service_ipc/`
- **区分**: `Full`（Ring 0 `agent_kernel`・`agent_runtime`・`agent_kanban`・`agent_acp`・スキル・現行仕様書を横断する汎用 Service Call IPC 基盤構築および Kanban 完全移行のため）
- **基準ソース版**: Git `HEAD` `53b2e3aea3049b26c69a3b444b6eb6a095aa86aa`（`packages/**` 未コミット変更 0 件。先行検討資料 `docs/plan_20261220_ring1_service_architect/01`〜`04` およびベース設計書 `docs/service_architect.md` を入力とする）
- **環境宣言**: `docs/plan_20261220_ring1_service_ipc/env_manifest.md`
- **元要望・合意済み前提**:
  1. `docs/plan_20261220_ring1_service_architect/` の `01`〜`04` および `docs/service_architect.md` に基づき、**Step 1（Ring 1 Service 汎用 IPC 基盤の構築 ＋ `agent_kanban` の新契約完全移行）** の計画を `Full` 区分で策定する。
  2. 単一バイナリ（現行 3 `.exe`: `agent_os_daemon.exe`, `acp_cli_client.exe`, `acp_kanban_app.exe`）構成を維持し、別 `.exe` 分割は行わない。
  3. **案 A（Kanban 移行完結）採用**: Kanban 全 7 操作を `ServiceManifest` へ一本化し、Segment 0 の正規公開ツール名を `kanban_*` へ切り替え、旧 `sys_board_*` / `sys_dispatch_card` / `sys_task_stack` は `legacyAliases` で透過受理する（プロンプト・`ao-dev-kanban` スキルも正規名へ更新）。
  4. **今回の対象外（後続 Step 2〜4 へ分離合意済み）**: `SharedBoard` のパッケージ分離、`SystemEventBus`（Plane 3）導入、`SystemServiceHost` の全面ファサード分割、CLI `--profile` / `--enable-service` / `--disable-service` フラグ追加、`Observer` / `Growth` 実装。
- **指摘対応モード**: 通常（`Critical` / `Must-fix` を解消対象とし、`Suggest` は `50_review_notes.md` に記録したうえで `ready` 進行可）
- **反復上限（初回計画時に固定・累積）**:
  - 同一 REQ への差し戻し・確認再実行: REQ ごと累積 3 回
  - 再計画 `RP`: ゴール全体で累積 2 回（ゴール不変の検証手段差し替えは `RP` 回数に含めない）

## 現在の進行

| 項目 | 内容 |
| --- | --- |
| 現在の工程 / 担当 | `plan`（計画完了・返却済み） / Lv.2 `fm-dev-plan` leader（トップ agent 兼任） |
| 担当 leader の実行参照 | `conversation://849f3c37-2738-4b97-baec-1fdaee2d5e42` |
| 呼び出し元 / 返却先 | 利用者 / 利用者（単独 `fm-dev-plan` 実行のため計画 `ready` 返却で終了し、`implement` は起動しない） |
| 工程の結果 | `ready`（計画版 `r2` 確定。独立計画レビュー `PT-04` 所見 `RV-001`〜`RV-006` 全件解消・独立差分再レビュー `PT-04b` 通過、残存阻害事項 0 件。詳細は `50_review_notes.md` §5 を参照） |
| 採用計画 | 未採用（利用可能な計画版: `r2 ready` — 復元参照: Git `HEAD` `53b2e3aea3049b26c69a3b444b6eb6a095aa86aa` および `env_manifest.md` §2 の全 10 計画文書 SHA-256） |
| 改訂案 | なし（初回計画工程内のレビュー改訂 `r1 -> r2` を確定済み。詳細は `50_review_notes.md`） |
| 再計画要求 | なし |
| 現在の作業 / 次の作業 | 計画工程完了（`ready` 返却済み、計画内の未了作業 0 件） / 次の作業: 利用者確認後、Lv.2 `fm-dev-implement` により計画版 `r2` を採用して Wave 1（`WP-1`: Ring 0 Service Call 解決契約・固定 3 syscall・Gate 5 不変条件）から実装着手可能 |
| 保留理由 / 再開条件 | なし（新規利用者判断不要・未決 A/B 0 件） |
| 反復累積カウント | REQ ごとの差し戻し・確認再実行: 全 REQ `0/3` / ゴール全体の `RP`: `0/2` |

## 計画成果物マップ（Full 区分）

| 文書 | 主な担当役 | 保存先 | 状態 |
| --- | --- | --- | --- |
| `10_claim.md` | `fm-dev-requirement` | `docs/plan_20261220_ring1_service_ipc/10_claim.md` | 確定済み（`15,053` bytes、`r2 ready`） |
| `20_app_requirement.md` | `fm-dev-requirement` | `docs/plan_20261220_ring1_service_ipc/20_app_requirement.md` | 確定済み（`17,516` bytes、`r2 ready`） |
| `30_requirement.md` | `fm-dev-requirement` | `docs/plan_20261220_ring1_service_ipc/30_requirement.md` | 確定済み（`37,384` bytes、`REQ-01`〜`REQ-10`、`r2 ready`） |
| `40_specification.md` | `fm-dev-architect` | `docs/plan_20261220_ring1_service_ipc/40_specification.md` | 確定済み（`15,333` bytes ≤ 15 KiB、`D-2201`〜`D-2221`、`r2 ready`） |
| `42_spec_*.md`（詳細分割設計 3 本） | `fm-dev-architect` | `docs/plan_20261220_ring1_service_ipc/42_spec_{ring0_service_ipc_and_gate,manifest_registry_and_runtime,kanban_migration_acp_and_verification}.md` | 確定済み（`31,995` / `31,598` / `29,652` bytes、`r2 ready`） |
| `41_work_packages.md` | `fm-dev-taskplanner` | `docs/plan_20261220_ring1_service_ipc/41_work_packages.md` | 確定済み（`71,436` bytes、4-Wave / 7 WP、`r2 ready`） |
| `50_review_notes.md` | `fm-dev-reviewer` / leader | `docs/plan_20261220_ring1_service_ipc/50_review_notes.md` | 確定済み（`58,498` bytes、`PT-04` 所見全件解消・`PT-04b` `ready` 判定） |
| `60_review_packet.md` | Lv.2 `plan` leader | `docs/plan_20261220_ring1_service_ipc/60_review_packet.md` | 確定済み（`11,369` bytes、`r2 ready`） |
| `env_manifest.md` | `fm-dev-taskplanner` / leader | `docs/plan_20261220_ring1_service_ipc/env_manifest.md` | 確定済み（全 10 計画文書＋既存 AOT 3 `.exe` SHA-256 記録・照合完了） |
| `90_status.md` | Lv.2 `plan` leader | `docs/plan_20261220_ring1_service_ipc/90_status.md` | 確定済み（計画工程 `ready` 返却済み） |

## 計画工程の作業追跡

計画工程（`PT-01`〜`PT-04b`）の全作業は完了し、未了作業は **`0 件`** です。完了済み作業はすべて「[復元用履歴](#復元用履歴)」の `H-02`〜`H-08` へ移管済みです。次の実装工程（`fm-dev-implement`）では Wave 1 `WP-1` から作業追跡を開始します。

## REQ の実装・受け入れ

| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `REQ-01` | Ring 0 汎用 Service Call 解決契約と固定 3 syscall（コア 45→48 固定）・5 セキュリティ不変条件 | `D-2201, D-2202, D-2203, D-2204, D-2205, D-2206` | 今回実装 | 単体・結合テスト＋Ring 0 実装照合（詳細は `30_requirement.md` §1） | `E1, E3` | `WP-1, WP-2` | `todo` | 未実施（計画中） | `unverified` |
| `REQ-02` | 単一ソース `ServiceManifest` / `ServiceCommandSpec` と `ServiceRegistry`（起動時 Fail-Fast 衝突検査・`serviceId` 昇順決定論的合成） | `D-2207, D-2208` | 今回実装 | 単体テスト＋Registry 実装照合（詳細は `30_requirement.md` §1） | `E1, E3` | `WP-2, WP-3C` | `todo` | 未実施（計画中） | `unverified` |
| `REQ-03` | 3 段階 Exposure Tier・`ToolCallNormalizer`（単一 Gate 通過・Segment 0 不変）・`LeadingPassStreamGate` 述語化・`AcpEventMapper` 統一表示 | `D-2209, D-2210, D-2211, D-2215` | 今回実装 | 単体・結合テスト＋ランタイム／ACP 実装照合（詳細は `30_requirement.md` §1） | `E1, E3` | `WP-2, WP-3C` | `todo` | 未実施（計画中） | `unverified` |
| `REQ-04` | ホスト配線の `appliedServiceIds` 冪等ガード・競合検出・状態失効時（復元／リロード／切替）の再構成 | `D-2212, D-2213` | 今回実装 | 単体・結合テスト＋配線コード照合（詳細は `30_requirement.md` §1） | `E1, E3` | `WP-2, WP-3A, WP-3C` | `todo` | 未実施（計画中） | `unverified` |
| `REQ-05` | `agent_kanban` 全 7 操作の `ServiceManifest` 一本化・正規名 `kanban_*`（6 `direct` ＋ `board_reorder` `discoverable`）・`legacyAliases` 互換 | `D-2214, D-2218` | 今回実装 | `agent_kanban` 全テスト＋`_withKanbanScope` 撤去照合（詳細は `30_requirement.md` §1） | `E1, E3` | `WP-3A, WP-3C` | `todo` | 未実施（計画中） | `unverified` |
| `REQ-06` | `KanbanPrompts` / セッションヒントおよび `misc/skills/`・`.agent_os/skills/` の正規名 `kanban_*` 同期 | `D-2216` | 今回実装 | プロンプト・スキル監査テスト＋差分確認（詳細は `30_requirement.md` §1） | `E1, E3` | `WP-3A, WP-3B` | `todo` | 未実施（計画中） | `unverified` |
| `REQ-07` | 軽量テストモック 2 種共存・隔離実証、`context inspect` / `_fm_agent_os/status` 診断拡張、`--no-kanban`・CLI・Web Workbench 互換 | `D-2217, D-2218` | 今回実装 | ACP・Workbench 自動テスト＋`context inspect` 実実行観測（詳細は `30_requirement.md` §1） | `E1, E2` | `WP-2, WP-3C, WP-4A` | `todo` | 未実施（計画中） | `unverified` |
| `REQ-08` | 純粋性検査（`E3-1`〜`E3-6` 新正規名追加）および `ServiceManifest` 契約・JSON ラウンドトリップ自動検査 | `D-2219` | 今回実装 | `stage3_architecture_and_purity_test.dart` 実行＋検査コード照合（詳細は `30_requirement.md` §1） | `E1, E3` | `WP-4A` | `todo` | 未実施（計画中） | `unverified` |
| `REQ-09` | Windows AOT 3 `.exe` 再ビルド（`mise run build` / `mise run check`）と SDK 除外クリーン `PATH`・`stdout` NDJSON 純粋性検証 | `D-2220` | 今回実装 | ビルド・チェック実行＋クリーン `PATH` 実プロセス観測（詳細は `30_requirement.md` §1） | `E1, E2` | `WP-4A` | `todo` | 未実施（計画中） | `unverified` |
| `REQ-10` | 現行文書 `docs/{architect,service_architect,ref_kernel,ref_cli,ref_app}.md` の Step 1 As-Built 同期 | `D-2221` | 今回実装 | 実装・CLI 出力・テスト結果との突合確認（詳細は `30_requirement.md` §1） | `E3` | `WP-4B` | `todo` | 未実施（計画中） | `unverified` |

## 復元用履歴

- `H-01` / 対象: プラン初期化と `PT-01`（`fm-dev-requirement`）起動およびクォータ上限中断（`10_claim.md`, `20_app_requirement.md`, `30_requirement.md`）
  - 担当 / 実行参照 / 対象版: Lv.2 `fm-dev-plan` leader（`conversation://849f3c37-2738-4b97-baec-1fdaee2d5e42`）→ `fm-dev-requirement` subagent（`conversation://0d5978d9-2742-4ea9-9c47-8ea9d78ef95c`） / Git `HEAD` `53b2e3aea3049b26c69a3b444b6eb6a095aa86aa`
  - 結果 / 証跡への参照: `90_status.md` 初回保存後、`PT-01` が現行コード・既存契約テスト・`misc/skills` と `.agent_os/skills` の差分および `sys_board_*` / `sys_task_stack` 参照箇所の調査（transcript step 1〜71）を実施した直後、`RESOURCE_EXHAUSTED (code 429): Individual quota reached` により停止。プラン内への `10`/`20`/`30` 書き出しはまだ 0 件（中途半端なファイル残留なし）。
  - 未了・次の引き渡し: クォータ復帰に伴い同一 subagent を再開し、`H-02` にて完了。
- `H-02` / 対象: `PT-01` 現行実装・既存契約テストの事実確認（分類 A）と要求・受入条件整理（`REQ-01`〜`REQ-10` / `10_claim.md`, `20_app_requirement.md`, `30_requirement.md`）
  - 担当 / 実行参照 / 対象版: `fm-dev-requirement`（`conversation://0d5978d9-2742-4ea9-9c47-8ea9d78ef95c`） / Git `HEAD` `53b2e3aea3049b26c69a3b444b6eb6a095aa86aa`
  - 結果 / 証跡への参照: `10_claim.md`（`15,053` bytes）、`20_app_requirement.md`（`17,516` bytes）、`30_requirement.md`（`37,384` bytes）保存・照合完了。`REQ-01`〜`REQ-10` 全 10 件を `今回実装` で確定し、未決（分類 A/B）0 件（`env_manifest.md` §2 SHA-256 参照）。
  - 未了・次の引き渡し: なし（`PT-02` へ引き渡し済み）。
- `H-03` / 対象: `PT-02` 全体設計・詳細仕様設計 初版 `r1`（`REQ-01`〜`REQ-10`, `D-2201`〜`D-2221` / `40_specification.md`, `42_spec_*.md` 3 本）
  - 担当 / 実行参照 / 対象版: `fm-dev-architect`（`conversation://a6c62d6d-6ffc-424e-9692-3016a9dc52a4`） / Git `HEAD` `53b2e3aea3049b26c69a3b444b6eb6a095aa86aa`
  - 結果 / 証跡への参照: `40_specification.md`（15 KiB 制限内）および `42_spec_{ring0_service_ipc_and_gate,manifest_registry_and_runtime,kanban_migration_acp_and_verification}.md` を作成し、`REQ-xx` 番号・実在 enum/テストパス照合補完まで完了。
  - 未了・次の引き渡し: なし（`PT-03` へ引き渡し済み）。
- `H-04` / 対象: `PT-03` コンパイル安全 Wave/WP 分解と環境宣言作成 初版 `r1`（`WP-1`〜`WP-4B` / `41_work_packages.md`, `env_manifest.md`）および leader による `60_review_packet.md` 作成
  - 担当 / 実行参照 / 対象版: `fm-dev-taskplanner`（`conversation://09776b99-5a13-4403-a0ba-57d020324e7e`）＋ Lv.2 `fm-dev-plan` leader（`conversation://849f3c37-2738-4b97-baec-1fdaee2d5e42`） / Git `HEAD` `53b2e3aea3049b26c69a3b444b6eb6a095aa86aa`
  - 結果 / 証跡への参照: 4-Wave / 7 WP（`WP-1`, `WP-2`, `WP-3A` ∥ `WP-3B`, `WP-3C`, `WP-4A`, `WP-4B`）、過渡 `ManifestSystemService` コンパイル安全境界、排他ファイル所有権、環境宣言 `env_manifest.md`、および `60_review_packet.md`（`11,369` bytes）を保存・照合完了。
  - 未了・次の引き渡し: なし（`PT-04` 独立計画レビューへ引き渡し済み）。
- `H-05` / 対象: `PT-04` 初回独立計画レビュー（`r1` 全計画文書 / `50_review_notes.md` §1〜§4）
  - 担当 / 実行参照 / 対象版: `fm-dev-reviewer`（`conversation://4a285a29-ca6d-4634-971d-2edb55bf3746`） / Git `HEAD` `53b2e3aea3049b26c69a3b444b6eb6a095aa86aa`（計画版 `r1`）
  - 結果 / 証跡への参照: `50_review_notes.md` 初回判定 `not_ready`（`Critical: 0 件` / `Must-fix: 4 件`［`RV-001`〜`RV-004`］/ `Suggest: 2 件`［`RV-005`〜`RV-006`］）。
  - 未了・次の引き渡し: 全 6 件（`Must-fix` 4 件＋採用 `Suggest` 2 件）を `PT-02b`・`PT-03b` で `r2` 改訂へ反映。
- `H-06` / 対象: `PT-02b` レビュー所見 `RV-001`〜`RV-006` の設計仕様改訂 `r2`（`40_specification.md`, `42_spec_*.md` 3 本）
  - 担当 / 実行参照 / 対象版: `fm-dev-architect`（`conversation://a6c62d6d-6ffc-424e-9692-3016a9dc52a4`） / Git `HEAD` `53b2e3aea3049b26c69a3b444b6eb6a095aa86aa`（計画改訂 `r1 -> r2`）
  - 結果 / 証跡への参照: `40_specification.md`（`15,333` bytes ≤ `15,360` bytes）および `42_spec_*` 3 本へ `RV-001`〜`RV-006` 全 6 件を反映完了（`env_manifest.md` §2 `r2` SHA-256 参照）。
  - 未了・次の引き渡し: なし（`PT-03b` へ引き渡し済み）。
- `H-07` / 対象: `PT-03b` `r2` 設計改訂に伴う WP・境界テスト補完および `env_manifest.md` `r2` SHA-256 更新（`41_work_packages.md`, `env_manifest.md`）
  - 担当 / 実行参照 / 対象版: `fm-dev-taskplanner`（`conversation://09776b99-5a13-4403-a0ba-57d020324e7e`） / Git `HEAD` `53b2e3aea3049b26c69a3b444b6eb6a095aa86aa`（計画改訂 `r1 -> r2`）
  - 結果 / 証跡への参照: `41_work_packages.md`（`71,436` bytes）の `WP-1` / `WP-2` / `WP-3A` / `WP-3B` / `WP-3C` 補完と `env_manifest.md` §2 更新完了。
  - 未了・次の引き渡し: なし（`PT-04b` へ引き渡し済み）。
- `H-08` / 対象: `PT-04b` 独立計画レビュー差分再確認（`r1 -> r2` / `50_review_notes.md` §5）
  - 担当 / 実行参照 / 対象版: `fm-dev-reviewer`（`conversation://4a285a29-ca6d-4634-971d-2edb55bf3746`） / Git `HEAD` `53b2e3aea3049b26c69a3b444b6eb6a095aa86aa`（計画版 `r2`、`env_manifest.md` §2 全 SHA-256 一致確認）
  - 結果 / 証跡への参照: `50_review_notes.md`（`58,498` bytes / `9AA2ABD9679B47495320AA63180D9F7C8ABD71D4ABA3F056ABAC910A37AA1C8F`）にて `RV-001`〜`RV-006` 全 6 件の解消・副作用 0 件を確認し、最終ゲート判定 **`ready`**（未解消 `Critical: 0` / `Must-fix: 0` / 新規指摘 `0`）確定。
  - 未了・次の引き渡し: 計画工程未了 0 件。利用者へ `ready` を返却（次工程 `fm-dev-implement` は Wave 1 `WP-1` から開始可能）。
