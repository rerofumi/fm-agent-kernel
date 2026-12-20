tier: Full
state: planned
worklog: disabled

# 90_status.md — Step 2: SharedBoard Ring 1 分離とマルチサービス CLI 運用

## 現在の進行

| 項目 | 内容 |
| --- | --- |
| 現在の工程 / 担当 | `plan`（返却済み・`ready`） / `Lv.2 plan`（トップエージェント兼任） |
| 担当 leader の実行参照 | 会話 `b7b90de9-3afb-4745-855b-8ad79177966a` |
| 呼び出し元 / 返却先 | 利用者 / 利用者 |
| 工程の結果 | **`ready`**（初回計画版 `r1` 完了・独立レビュー `PT-04` / 差分再確認 `PT-06` 通過・残存 `Critical` / `Must-fix` 0 件） |
| 採用計画 | 未採用（`implement` 開始時に `r1` を採用） |
| 利用可能な計画版 | `r1`（対象ソース基準 commit: `a8cc6e4`、計画文書一式 `docs/plan_20261220_ring1_shared_board/` および `env_manifest.md` 参照） |
| 改訂案 | なし |
| 再計画要求 | なし |
| 指摘対応モード | 通常（`Critical` / `Must-fix` のみ修正、`Suggest` は `50_review_notes.md` に記録して見送り可） |
| 反復累積カウント | REQ ごとの差し戻し・確認再実行: 0/3（各 REQ 既定上限 3 回） / ゴール全体の RP: 0/2（既定上限 2 回） |
| 現在の作業 / 次の作業 | 計画工程 `r1` 完了・返却済み / 次工程: `fm-dev-implement` による `WP-1`（Wave 1: 狭小ファサード分割＋推定トークン算出拡張）から `WP-4B` までの実装および独立 `fm-dev-acceptance` |
| 保留理由 / 再開条件 | なし（利用者の承認・`implement` 実行指示により `WP-1` を即時開始可能） |
| 環境宣言 | `docs/plan_20261220_ring1_shared_board/env_manifest.md` |

## 成果物と担当

| 文書 | 保存先 | 主な担当 | 状態 |
| --- | --- | --- | --- |
| Claim | `docs/plan_20261220_ring1_shared_board/10_claim.md` | `fm-dev-requirement` | 確定（`r1`） |
| App Requirement | `docs/plan_20261220_ring1_shared_board/20_app_requirement.md` | `fm-dev-requirement` | 確定（`r1`） |
| Requirement | `docs/plan_20261220_ring1_shared_board/30_requirement.md` | `fm-dev-requirement` | 確定（`r1`, `REQ-01`〜`REQ-09`） |
| Specification | `docs/plan_20261220_ring1_shared_board/40_specification.md`, `42_spec_shared_board_and_host_facades.md`, `42_spec_cli_inspect_purity_and_docs.md` | `fm-dev-architect` | 確定（`r1`, `D-2301`〜`D-2314`） |
| Work Packages | `docs/plan_20261220_ring1_shared_board/41_work_packages.md` | `fm-dev-taskplanner` | 確定（`r1`, 4-Wave / 7-WP） |
| Review Notes | `docs/plan_20261220_ring1_shared_board/50_review_notes.md` | `fm-dev-reviewer` | 確定（`PT-04` + `PT-06` 通過・残存阻害 0 件） |
| Review Packet | `docs/plan_20261220_ring1_shared_board/60_review_packet.md` | `Lv.2 plan` | 確定（`r1`） |
| Env Manifest | `docs/plan_20261220_ring1_shared_board/env_manifest.md` | `Lv.2 plan` | 確定（`r1`） |

## 稼働中の作業（未了）

| 作業ID | 作業内容 | 参照REQ・WP / 文書 | 担当役・実行参照 | 状況 | 成果・次の条件 |
| --- | --- | --- | --- | --- | --- |
| （計画工程の未了作業なし） | `implement` 工程引き渡し待ち | `WP-1`〜`WP-4B` / `41_work_packages.md` | 次担当: `Lv.2 implement` | 待機 | 利用者の `implement` 開始指示で `r1` を採用し `WP-1` を開始（先行調査 WP 不要） |

## REQ の実装・受け入れ

| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| REQ-01 | `packages/agent_shared_board` 新設（9 パッケージ化）・コア完全分離・コア 45 syscall・Ring 0 差分 0 行 | `D-2301, D-2302` | 今回実装 | パッケージ／カタログ自動テスト・`git diff`・コード照合 | E1, E3 | WP-2, WP-3A | todo | — | unverified |
| REQ-02 | `ServiceManifest(serviceId: 'shared_board')` 単一宣言・`shared_board_*` 正規名・`legacyAliases` 透過互換 | `D-2303` | 今回実装 | 3 経路・Quota・監査・ガード・Gate・EventMapper 自動テスト＋コード照合 | E1, E3 | WP-2, WP-3A | todo | — | unverified |
| REQ-03 | 永続互換・VFS Read-Only 保護・プロンプト移設・CLI `/board`・Web ワークベンチ互換・非マウント Fail-Closed | `D-2304, D-2305, D-2306` | 今回実装 | CLI / Runtime / Workbench E2E・VFS・`workspace_switch` 自動テスト | E1 | WP-2, WP-3A, WP-3C | todo | — | unverified |
| REQ-04 | 2 本番サービス実態に基づく `SystemServiceHost` 狭小ファサード分割（`Core`/`Workspace`/`Runtime`/`Extensions`） | `D-2307` | 今回実装 | 最小モックホストテスト・Kanban ライフサイクルテスト・コード照合 | E1, E3 | WP-1, WP-2, WP-3A | todo | — | unverified |
| REQ-05 | 1-exe 起動プロファイル（`--profile`, `--enable-service`, `--disable-service`, `--no-kanban` 互換）と 4 構成マトリクス | `D-2308, D-2309` | 今回実装 | 4 構成マトリクス自動テスト・実バイナリ起動 `status` 観測 | E1, E2 | WP-3B, WP-4A | todo | — | unverified |
| REQ-06 | `acp_cli_client context inspect` のサービス別 Segment 0 推定トークン消費量表示 | `D-2310, D-2311` | 今回実装 | `context inspect` JSON/テキスト自動テスト＋実バイナリ出力観測 | E1, E2 | WP-1, WP-3B, WP-4A | todo | — | unverified |
| REQ-07 | `E3-1`（9 パッケージ）・`E3-6` 拡張（全 Ring 1 非依存＋Ring 1 相互 import ゼロ）・`E3-7` Manifest 契約検査 | `D-2312` | 今回実装 | `stage3_architecture_and_purity_test.dart` 実行＋コード照合 | E1, E3 | WP-3C, WP-4A | todo | — | unverified |
| REQ-08 | `mise run build`（3 `.exe`）＋ `mise run check`（9 パッケージ）＋ SDK 除外クリーン `PATH` 検証 | `D-2313` | 今回実装 | ビルド・全テスト・クリーン `PATH` 3 `.exe` 実観測 | E1, E2 | WP-4A | todo | — | unverified |
| REQ-09 | As-Built 5 文書同期＋新規 Ring 1 サービス切り出し標準手順（プレイブック）の定着 | `D-2314` | 今回実装 | 5 文書と実装・CLI 出力・テスト結果の突合 | E3 | WP-4B | todo | — | unverified |

## 履歴

```text
履歴ID / 対象（作業・REQ/WP・文書）: PT-01 / REQ-01〜REQ-09 / 10_claim.md, 20_app_requirement.md, 30_requirement.md
担当 / 実行参照 / 対象版: fm-dev-requirement / 38a5f50d-ac27-4a17-8067-df621819e2c7 (Gemini Helium Medium) / 基準 a8cc6e4
結果 / 証跡への参照: 完了（3 文書保存・照合済み、Ring 0 差分 0 行成立確認、未決ブロッカーなし） / docs/plan_20261220_ring1_shared_board/{10_claim,20_app_requirement,30_requirement}.md
未了・次の引き渡し: なし / PT-02 (fm-dev-architect) へ引き渡し済み
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: PT-02 / REQ-01〜REQ-09, D-2301〜D-2314 / 40_specification.md, 42_spec_shared_board_and_host_facades.md, 42_spec_cli_inspect_purity_and_docs.md
担当 / 実行参照 / 対象版: fm-dev-architect / c332fef8-cb5a-43f5-a199-66e2227013d5 (Gemini Helium Medium) / 基準 a8cc6e4
結果 / 証跡への参照: 完了（D-2301〜D-2314 確定・SystemServiceHost 全 27 メンバー分類・照合済み） / docs/plan_20261220_ring1_shared_board/{40_specification,42_spec_shared_board_and_host_facades,42_spec_cli_inspect_purity_and_docs}.md
未了・次の引き渡し: なし / PT-03 (fm-dev-taskplanner) へ引き渡し済み
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: PT-03 / REQ-01〜REQ-09, WP-1〜WP-4B / 41_work_packages.md
担当 / 実行参照 / 対象版: fm-dev-taskplanner / 9fe01ee6-41b5-4b1a-a282-cbfb886c941e (Gemini Helium Medium) / 基準 a8cc6e4
結果 / 証跡への参照: 完了（4-Wave / 7-WP 分解・WP-3B ∥ WP-3C 排他設計・照合済み） / docs/plan_20261220_ring1_shared_board/41_work_packages.md
未了・次の引き渡し: なし / PT-04 (fm-dev-reviewer) へ引き渡し済み
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: PT-04 / 全 7 計画文書 / 50_review_notes.md
担当 / 実行参照 / 対象版: fm-dev-reviewer / c96d0d0d-ee2e-4401-9abd-690495a7bf75 (Gemini Helium Medium) / 基準 a8cc6e4
結果 / 証跡への参照: 完了（条件付き進行可: Must-fix 3 件 RV-001〜RV-003、Suggest 2 件 RV-004〜RV-005、E3-6 コメント除外整合 OK） / docs/plan_20261220_ring1_shared_board/50_review_notes.md:"RV-001"
未了・次の引き渡し: RV-001〜RV-003 解消 / PT-05a, PT-05b へ引き渡し済み
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: PT-05a & PT-05b / RV-001〜RV-003 / 42_spec_*.md, 41_work_packages.md
担当 / 実行参照 / 対象版: fm-dev-architect (c332fef8-cb5a-43f5-a199-66e2227013d5) ∥ fm-dev-taskplanner (9fe01ee6-41b5-4b1a-a282-cbfb886c941e) / 基準 a8cc6e4
結果 / 証跡への参照: 完了（RV-001: acp_renewal_rpc_test.dart 追加、RV-002: WireJsonParamsReader/SHARED_BOARD_REQUIRES_BOT_HOME 移植方針明記、RV-003: server/service_profile_resolver.dart 配置確定・agent_acp.dart export 追加） / docs/plan_20261220_ring1_shared_board/{42_spec_shared_board_and_host_facades,42_spec_cli_inspect_purity_and_docs,41_work_packages}.md
未了・次の引き渡し: なし / PT-06 (fm-dev-reviewer 差分再確認) へ引き渡し済み
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: PT-06 / RV-001〜RV-003 差分再確認 / 50_review_notes.md §4
担当 / 実行参照 / 対象版: fm-dev-reviewer / c96d0d0d-ee2e-4401-9abd-690495a7bf75 (Gemini Helium Medium) / 基準 a8cc6e4
結果 / 証跡への参照: 完了（RV-001〜RV-003 全件解消・残存 Critical/Must-fix 0 件・最終結論 ready） / docs/plan_20261220_ring1_shared_board/50_review_notes.md:"最終進行可否結論"
未了・次の引き渡し: なし / 利用者へ計画版 r1 (ready) を返却
```
