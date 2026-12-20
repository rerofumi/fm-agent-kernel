tier: Full
state: done
worklog: disabled

# 90_status.md — Step 2: SharedBoard Ring 1 分離とマルチサービス CLI 運用

## 現在の進行

| 項目 | 内容 |
| --- | --- |
| 現在の工程 / 担当 | `implement`（完了・`complete`） / `Lv.2 implement`（トップエージェント兼任） |
| 担当 leader の実行参照 | 会話 `073315d3-de13-4c5c-9f6a-46c3cffdf58f` |
| 呼び出し元 / 返却先 | `Lv.1 process`（トップエージェント兼任） / 利用者 |
| 工程の結果 | **`complete`**（`WP-1`〜`WP-4B` 実装・検証・As-Built 5 文書同期完了、独立 `fm-dev-acceptance` による `REQ-01`〜`REQ-09` 全 9 件 **`pass`**、残存 `Critical` / `Must-fix` / `Suggest` 0 件） |
| 採用計画 | `r1`（ソース基準 commit `a8cc6e4`、計画文書確定 commit `aef69d3`、`docs/plan_20261220_ring1_shared_board/` 一式） |
| 利用可能な計画版 | `r1`（採用・完了済み） |
| 改訂案 | なし |
| 再計画要求 | なし |
| 指摘対応モード | 通常（`Critical` / `Must-fix` のみ修正、`Suggest` は `50_review_notes.md` に記録して見送り可） |
| 反復累積カウント | REQ ごとの差し戻し・確認再実行: `REQ-01` = 1/3, `REQ-05` = 1/3（他 REQ 0/3、各 REQ 既定上限 3 回） / ゴール全体の RP: 0/2（既定上限 2 回） |
| 現在の作業 / 次の作業 | 全工程完了（未了作業なし） / 利用者へ完了報告を返却 |
| 保留理由 / 再開条件 | なし |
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
| （未了作業なし） | 全工程完了（`WP-1`〜`WP-4B`・`ACC-01` 完了） | `REQ-01`〜`REQ-09` | 完了 | 完了 | なし（`docs/plan_index.md` へ `done` / `2026-12-20` 転記済み） |

## REQ の実装・受け入れ

| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| REQ-01 | `packages/agent_shared_board` 新設（9 パッケージ化）・コア完全分離・コア 45 syscall・Ring 0 差分 0 行 | `D-2301, D-2302` | 今回実装 | パッケージ／カタログ自動テスト・`git diff`・コード照合 | E1, E3 | WP-2, WP-3A | implemented | WP-2, WP-3A, IMP-05-fix 完了（旧 5 ファイル削除・`coreEntries == 45` / `kAcpSyscallCatalog == 44`・9 pkg `dart analyze` 0 件・Ring 0 差分 0 行、`pubspec.yaml:"packages/agent_shared_board"`） | pass（`fm-dev-acceptance` `12fd631c`, `r1`, 独立再実行・コード照合一致） |
| REQ-02 | `ServiceManifest(serviceId: 'shared_board')` 単一宣言・`shared_board_*` 正規名・`legacyAliases` 透過互換 | `D-2303` | 今回実装 | 3 経路・Quota・監査・ガード・Gate・EventMapper 自動テスト＋コード照合 | E1, E3 | WP-2, WP-3A | implemented | WP-2, WP-3A 完了（`shared_board_system_service.dart:"ServiceManifest"`, `shared_board_system_service_test.dart`, `acp_rpc_router_and_syscall_catalog_test.dart` 合格） | pass（`fm-dev-acceptance` `12fd631c`, `r1`, 独立再実行 21/21・コード照合一致） |
| REQ-03 | 永続互換・VFS Read-Only 保護・プロンプト移設・CLI `/board`・Web ワークベンチ互換・非マウント Fail-Closed | `D-2304, D-2305, D-2306` | 今回実装 | CLI / Runtime / Workbench E2E・VFS・`workspace_switch` 自動テスト | E1 | WP-2, WP-3A, WP-3C | implemented | WP-2, WP-3A, WP-4A 完了（`cli_kanban_and_shared_board_test.dart`, `shared_board_system_service.dart:"kGroupChatHint"`, `agent_workbench` 102/102 合格含む全 1,254 件合格） | pass（`fm-dev-acceptance` `12fd631c`, `r1`, 独立再実行＋`env_manifest.md:"WP-4A 完了"` 照合） |
| REQ-04 | 2 本番サービス実態に基づく `SystemServiceHost` 狭小ファサード分割（`Core`/`Workspace`/`Runtime`/`Extensions`） | `D-2307` | 今回実装 | 最小モックホストテスト・Kanban ライフサイクルテスト・コード照合 | E1, E3 | WP-1, WP-2, WP-3A | implemented | WP-1, WP-2, WP-3A 完了（`system_service.dart:"ServiceHostCore"`, `shared_board_system_service.dart:"mountWith"`, Kanban 162/162 合格） | pass（`fm-dev-acceptance` `12fd631c`, `r1`, 独立再実行 21/21・最小権限照合一致） |
| REQ-05 | 1-exe 起動プロファイル（`--profile`, `--enable-service`, `--disable-service`, `--no-kanban` 互換）と 4 構成マトリクス | `D-2308, D-2309` | 今回実装 | 4 構成マトリクス自動テスト・実バイナリ起動 `status` 観測 | E1, E2 | WP-3B, WP-4A | implemented | WP-3B (14/14), IMP-05-fix (10/10), WP-4A クリーン `PATH` 6 構成 `status`＋未知値 `exitCode=64` 観測済（`service_profile_resolver.dart:"ServiceProfileResolver"`） | pass（`fm-dev-acceptance` `12fd631c`, `r1`, 独立再実行＋クリーン `PATH` `exitCode=64` 観測） |
| REQ-06 | `acp_cli_client context inspect` のサービス別 Segment 0 推定トークン消費量表示 | `D-2310, D-2311` | 今回実装 | `context inspect` JSON/テキスト自動テスト＋実バイナリ出力観測 | E1, E2 | WP-1, WP-3B, WP-4A | implemented | WP-1, WP-3B, WP-4A クリーン `PATH` ゼロ HTTP 実観測（`phase=task`: `kanban ~2681 tok`, `shared_board ~582 tok`） | pass（`fm-dev-acceptance` `12fd631c`, `r1`, 独立再実行＋クリーン `PATH` ゼロ HTTP 観測） |
| REQ-07 | `E3-1`（9 パッケージ）・`E3-6` 拡張（全 Ring 1 非依存＋Ring 1 相互 import ゼロ）・`E3-7` Manifest 契約検査 | `D-2312` | 今回実装 | `stage3_architecture_and_purity_test.dart` 実行＋コード照合 | E1, E3 | WP-3C, WP-4A | implemented | WP-3C, WP-4A `stage3_architecture_and_purity_test.dart` 10/10 全件合格（`stage3_architecture_and_purity_test.dart:"ring1Packages"`） | pass（`fm-dev-acceptance` `12fd631c`, `r1`, 独立再実行 10/10 合格・コード照合一致） |
| REQ-08 | `mise run build`（3 `.exe`）＋ `mise run check`（9 パッケージ）＋ SDK 除外クリーン `PATH` 検証 | `D-2313` | 今回実装 | ビルド・全テスト・クリーン `PATH` 3 `.exe` 実観測 | E1, E2 | WP-4A | implemented | WP-4A 3 `.exe` ビルド・`web:check`・9 pkg `dart analyze` 0 件・全 9 pkg 1,254/1,254 合格・クリーン `PATH` E2 観測済（`env_manifest.md:"WP-4A 完了"`） | pass（`fm-dev-acceptance` `12fd631c`, `r1`, 3 `.exe` SHA-256 独立一致＋クリーン `PATH` 観測） |
| REQ-09 | As-Built 5 文書同期＋新規 Ring 1 サービス切り出し標準手順（プレイブック）の定着 | `D-2314` | 今回実装 | 5 文書と実装・CLI 出力・テスト結果の突合 | E3 | WP-4B | implemented | WP-4B 完了（`docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md` 同期＋`docs/service_architect.md:"## 10. 新規 Ring 1 サービス切り出し"`、`packages/`/`build/` 無変更） | pass（`fm-dev-acceptance` `12fd631c`, `r1`, 5 文書直接読解突合一致） |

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

```text
履歴ID / 対象（作業・REQ/WP・文書）: IMP-01 / WP-1 (REQ-04, REQ-06 / D-2307, D-2310, D-2311)
担当 / 実行参照 / 対象版: fm-dev-develop / 2be5705b-aea2-4482-9e27-a5a8ccfdfbc1 (Gemini Helium Medium) / r1 (基準 a8cc6e4 + WP-1 差分)
結果 / 証跡への参照: 完了（4 狭小ファサード＋ServiceHostContext＋buildMountedServicesReport トークン算出＋ContextInspectionService 配線。dart analyze 0 件、service_registry_validation_test +10、既存 agent_runtime/agent_kanban 全件合格、Ring 0 差分 0 行） / packages/agent_runtime/lib/src/services/system_service.dart:"ServiceHostCore", packages/agent_runtime/lib/src/services/service_registry.dart:"estimatedSegment0Tokens"
未了・次の引き渡し: なし / IMP-02 (WP-2) へ引き渡し済み
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: IMP-02 / WP-2 (REQ-01〜REQ-04 / D-2301, D-2303〜D-2307)
担当 / 実行参照 / 対象版: fm-dev-develop / 75e1ef8e-c38c-49cf-b559-434a2ad47faf (Gemini Helium Medium) / r1 (基準 a8cc6e4 + WP-1/WP-2 差分)
結果 / 証跡への参照: 完了（packages/agent_shared_board 新設・9 パッケージ化・mise.toml 更新・単一 ServiceManifest & 最小権限実装。dart pub get 成功、9 pkg dart analyze 0 件、agent_shared_board/test +13 全件合格、Ring 0 差分 0 行） / packages/agent_shared_board/lib/src/shared_board_system_service.dart:"SharedBoardSystemService", packages/agent_shared_board/test/shared_board_system_service_test.dart:"mountWith"
未了・次の引き渡し: なし / IMP-03 (WP-3A) へ引き渡し済み
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: IMP-03 / WP-3A (REQ-01〜REQ-04 / D-2302〜D-2307)
担当 / 実行参照 / 対象版: fm-dev-develop / c6cef4a7-a890-4a0b-beff-050a8b9347b1 (Gemini Helium Medium) / r1 (基準 a8cc6e4 + WP-1/2/3A 差分、Gate G1 通過)
結果 / 証跡への参照: 完了（コア 4 pkg から旧 SharedBoard 5 ファイル完全撤去、coreEntries 48→45 / kAcpSyscallCatalog 47→44 確定、agent_prompts.dart 直書き撤去、AcpServer マウント＆onBeforeWorkspaceSwitch 再束縛、9 pkg dart analyze 0 件、対象テスト全件合格、Ring 0 / agent_wire / agent_workbench 差分 0 行） / packages/agent_runtime/lib/src/syscalls/syscall_catalog.dart:"coreEntries", packages/agent_acp/lib/src/acp_server.dart:"SharedBoardSystemService"
未了・次の引き渡し: なし / Gate G1 通過・IMP-04a (WP-3B) ∥ IMP-04b (WP-3C) へ引き渡し済み
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: IMP-04a & IMP-04b / WP-3B ∥ WP-3C (REQ-03, REQ-05〜REQ-07 / D-2308, D-2309, D-2311, D-2312)
担当 / 実行参照 / 対象版: fm-dev-develop (WP-3B: b2801a37-252a-4c94-851a-6f40852c1287) ∥ fm-dev-develop (WP-3C: d6982731-5fac-4296-b5d9-9071e584d37e) (Gemini Helium Medium) / r1 (Gate G2 合流ツリー)
結果 / 証跡への参照: 完了（排他ファイル交差 ∅・Ring 0 差分 0 行確認。WP-3B: ServiceProfileResolver / AcpServerConfig.enabledServiceIds / ContextInspectFormatter トークン表示・新規 3 テスト 14/14 合格。WP-3C: E3-1(9 pkg)/E3-6(相互 import 0)/E3-7(SharedBoardSystemService) 3/3 合格） / packages/agent_acp/lib/src/server/service_profile_resolver.dart:"ServiceProfileResolver", packages/agent_acp/test/stage3_architecture_and_purity_test.dart:"ring1Packages"
未了・次の引き渡し: 並列実行中にタイムアウトした agent_workbench daemon E2E 4 件を WP-4A の mise run build → mise run check で再確認 / IMP-05 (WP-4A) へ引き渡し済み
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: IMP-05 & IMP-05-fix / WP-4A (REQ-03, REQ-05〜REQ-08 / D-2309, D-2311〜D-2313) & 旧期待値テスト 2 件修正
担当 / 実行参照 / 対象版: fm-dev-tester (b416480e-57d5-49e8-b125-4d573cd54870) + fm-dev-develop (cf59cbb1-2077-4827-8996-8d532bf802cb) (Gemini Helium Medium) / r1 (WP-4A 完了ツリー、3 .exe SHA-256 確定)
結果 / 証跡への参照: 完了（mise run build exit 0・3 .exe 再生成、stage3_* 10/10 合格、web:check OK、9 pkg dart analyze 0 件、全 9 pkg 1,254/1,254 テスト合格 [旧期待値 2 件修正後 10/10 独立確認＋Timeout 5 件 --timeout 4x/--ignore-timeouts 完走確認]、クリーン PATH 3 .exe E2 観測・context inspect phase=bootstrap/task 実測完了、Ring 0 差分 0 行） / docs/plan_20261220_ring1_shared_board/env_manifest.md:"WP-4A 完了"
未了・次の引き渡し: なし / IMP-06 (WP-4B) へ引き渡し済み
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: IMP-06 / WP-4B (REQ-09 / D-2314)
担当 / 実行参照 / 対象版: fm-dev-release / d76dbf61-1f11-4a80-ba33-dc22c3f78c2f (Gemini Helium Medium) / r1 (WP-4B 完了ツリー、packages/build 無変更)
結果 / 証跡への参照: 完了（As-Built 5 文書同期・docs/service_architect.md §10 7 ステッププレイブック新設・Step 3/4 未実装予定区別・packages/build 無変更・Ring 0 差分 0 行） / docs/service_architect.md:"§10 新規 Ring 1 サービス切り出し"
未了・次の引き渡し: なし / ACC-01 (fm-dev-acceptance) へ引き渡し済み
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: ACC-01 / REQ-01〜REQ-09 独立最終受け入れ判定 & env_manifest.md 独立照合
担当 / 実行参照 / 対象版: fm-dev-acceptance / 12fd631c-edca-4d80-8a47-036c86f8807a (Gemini Helium Medium) / r1 (基準 a8cc6e4 / HEAD aef69d3 上の WP-1〜WP-4B 完了ツリー)
結果 / 証跡への参照: 完了（全 9 要件 REQ-01〜REQ-09 すべて pass、Critical/Must-fix/Suggest 0 件。代表テスト 57/57 独立再実行・クリーン PATH ゼロ HTTP context inspect & exitCode=64 スポット観測・As-Built 5 文書直接読解突合・Ring 0 差分 0 行・3 .exe SHA-256 独立一致照合） / docs/plan_20261220_ring1_shared_board/env_manifest.md:"独立受け入れ完了"
未了・次の引き渡し: なし / 90_status.md を state: done・plan_index.md を done (2026-12-20) へ更新し利用者へ complete 返却
```
