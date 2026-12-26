# 進捗正本（`90_status.md`）— Step 2-2: `agent_mcp_hub`（オンデマンド MCP ブローカ・ツール検疫 Ring 1 サービス）

```text
tier: Full
state: done
worklog: disabled
```

- 計画ディレクトリ: `docs/plan_20261226_ring1_mcp_hub/`
- 基準ソース版: `git HEAD 092e7fd`（`092e7fdf8b787507c2e143afd939a0ad35d5ac4d`、作業ツリークリーン［本プラン文書・`docs/plan_index.md`・`docs/cheatsheet/{mcp_and_supervisor_signals,index}.md` 除く］）
- 参照元ロードマップ: `docs/plan_20261226_ring1_nextgen_services/`（`01`〜`03`）、`docs/service_architect.md`、`docs/cheatsheet/mcp_and_supervisor_signals.md`
- 計画モード / 指摘対応モード: `通常`（`Critical` / `Must-fix` のみ修正対象、`Suggest` は `50_review_notes.md` に記録して見送り）
- 使用サブエージェントモデル: `inherit`（leader と同一モデル）
- 環境宣言: `docs/plan_20261226_ring1_mcp_hub/env_manifest.md`

---

## 現在の進行

| 項目 | 内容 |
| --- | --- |
| 現在の工程 / 担当 | `implement`（`complete`・完了済み） / `Lv.2 implement leader`（トップ agent 兼任） |
| 担当 leader の実行参照 | 会話 `b9bad151-795d-42e9-87ba-825d0a3e3696` |
| 呼び出し元 / 返却先 | `Lv.1 process` / 利用者 |
| 工程の結果 | **`complete`**（`WP-1A`〜`WP-4B` 全 9 WP 実装・検証・As-Built 5 文書同期完了、独立受け入れ `fm-dev-acceptance`［`acee8c31-68b5-4242-a267-61725d4c15a1`］にて **`REQ-01`〜`REQ-09` 全 9 件 `pass`**［`Critical: 0 / Must-fix: 0 / Suggest: 1`］） |
| 採用計画 | **`r1`**（基準ソース版 `git HEAD 092e7fd` / `092e7fdf8b787507c2e143afd939a0ad35d5ac4d`、`docs/plan_20261226_ring1_mcp_hub/{10_claim,20_app_requirement,30_requirement,40_specification,41_work_packages,42_spec_*,50_review_notes,60_review_packet,env_manifest}.md`、`50_review_notes.md` §5 `PT-05b` `ready` 承認済み） |
| 改訂案 | なし |
| 再計画要求 | なし |
| 現在の作業 / 次の作業 | 全工程完了（未了作業 0 件・稼働中 subagent 0 件・Ring 0 差分 0 行維持） / なし（利用者へ最終完了報告を返却） |
| 保留理由 / 再開条件 | なし |
| 反復累積カウント | REQ ごとの差し戻し・確認再実行: `0/3`（上限: 各 REQ 累積 3 回）。ゴール全体の再計画 `RP`: `0/2`（上限: 累積 2 回） |

---

## 解決済み判断事項（`B-1`〜`B-6`・利用者合意済み）

- `B-1`: **案 2**（コアから `sys_mcp_list_tools` / `sys_mcp_call` を完全撤去し 43 syscall 化、`mcp_hub` へ完全一本化。Ring 0 差分 0 行と両立）
- `B-2`: **案 1**（宣言的設定ファイル `.agent_os/services/mcp_hub/servers.json` & Bot Home `services/mcp_hub/servers.json`［VFS Read-Only］＋ 既存 `--mcp-server` / `session/new` `mcpServers` 統合）
- `B-3`: **案 2**（`stdio` ＋ `Streamable HTTP` 同時対応、`PT-01c` ローカル実測完了・cheatsheet §1.5 反映済み）
- `B-4`: **案 2**（`full`［6 サービス］と `coding`［4 サービス］の双方に既定組み込み、`core` 0 不変、`--enable/disable-service mcp_hub` 対応）
- `B-5`: **案 1**（Plane 2 RPC 4 ルート `_fm_agent_os/mcp_hub/{status,servers,reload,disconnect}`［フル 64 RPC］＋ `serviceStatus.mcp_hub` ＋ CLI `/mcp` ＋ Workbench ランチャー `_allowedServiceIds` 6 種対応、Web UI パネルは後続移管）
- `B-6`: **案 1**（ローカルモック `stdio` ＆ `Streamable HTTP` 自動検証 ＋ 13 pkg `mise run check` ＋ Ring 0 差分 0 行・`E3-1`〜`E3-7` ＋ 3 `.exe` クリーン `PATH` 観測、`E1`/`E2`/`E3` 完結・`EX` 不要）

---

## 実装工程の作業追跡

（未了の実装・検証・受け入れ作業は 0 件。完了した `WP-1A`〜`WP-4B` および独立受け入れ判定はすべて末尾の「完了履歴」へ移動済み）

---

## REQ の実装・受け入れ

| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |
| --- | --- | --- | :---: | --- | :---: | --- | :---: | --- | --- |
| `REQ-01` | `packages/agent_mcp_hub` 新設とオンデマンド・ライフサイクル管理（Lazy Spawn/Connect・共有・Clock DI アイドル回収・`tools/list_changed`・0 残留） | `D-2804, D-2806, D-2807` | `今回実装` | `agent_mcp_hub` 単体・結合テスト＆Manifest 照合 | `E1`, `E3` | `WP-1A, WP-1B, WP-2A, WP-2B` | `implemented` | `packages/agent_mcp_hub/pubspec.yaml:"name: agent_mcp_hub"`, `packages/agent_mcp_hub/test/mcp_hub_broker_lifecycle_test.dart:"McpHubBroker Streamable HTTP lifecycle"` | **`pass`**（`fm-dev-acceptance` / `acee8c31-68b5-4242-a267-61725d4c15a1` / `r1`） |
| `REQ-02` | `Streamable HTTP` トランスポート（JSON/SSE・`MCP-Protocol-Version`/`Mcp-Session-Id`・`HTTP DELETE`・`headers` マスク・SSRF 防御・ACP `mcpCapabilities` 宣伝） | `D-2801, D-2802, D-2803, D-2804, D-2807, D-2813` | `今回実装` | ローカル `HttpServer` モック＆ACP テスト＋実装照合 | `E1`, `E2`, `E3` | `WP-1A, WP-2A, WP-3A` | `implemented` | `packages/agent_drivers/test/streamable_http_mcp_transport_test.dart:"StreamableHttpMcpTransport"`, `packages/agent_acp/test/mcp_hub_service_integration_test.dart:"mcpCapabilities"` | **`pass`**（`fm-dev-acceptance` / `acee8c31-68b5-4242-a267-61725d4c15a1` / `r1`） |
| `REQ-03` | Progressive Disclosure `discoverable` コマンド群（`list_servers` / `search_tools` / `describe_tool` / `call_tool`）と Ring 0 承認・構造化監査・Quota 単一消費 | `D-2810` | `今回実装` | `sys_service_*` 往復・承認署名隔離・監査テスト＋実装照合 | `E1`, `E2`, `E3` | `WP-2B, WP-3A` | `implemented` | `packages/agent_mcp_hub/test/mcp_hub_progressive_disclosure_and_service_test.dart:"60-tool search_tools, describe_tool, call_tool approval signature isolation"` | **`pass`**（`fm-dev-acceptance` / `acee8c31-68b5-4242-a267-61725d4c15a1` / `r1`） |
| `REQ-04` | ペルソナ別サーバー ACL・実行セッション種別遮断・宣言的設定ファイル（VFS Read-Only 保護）と既存入力ソース統合 | `D-2806, D-2808, D-2809` | `今回実装` | 設定読込・VFS 保護・ACL・遮断テスト＋実装照合 | `E1`, `E3` | `WP-1B, WP-2A, WP-2B, WP-3A` | `implemented` | `packages/agent_mcp_hub/lib/src/mcp_hub_system_service.dart:"botHomeReadOnlySubpaths: const <String>['services/mcp_hub']"`, `packages/agent_mcp_hub/lib/src/mcp_hub_acl.dart:"MCP_HUB_SESSION_FORBIDDEN"`, `packages/agent_acp/test/mcp_hub_service_integration_test.dart:"CLI --mcp-server stays in shared broker scope"` | **`pass`**（`fm-dev-acceptance` / `acee8c31-68b5-4242-a267-61725d4c15a1` / `r1`） |
| `REQ-05` | 外部 MCP 出力・ツール説明文の検疫（`env`/`headers` 秘密マスク・`IoPayloadCapper` 上限＆スピル・非信頼データ境界タグ付け＆サニタイズ） | `D-2801, D-2808, D-2811` | `今回実装` | 検疫・秘密マスク・境界タグテスト＋実装照合 | `E1`, `E3` | `WP-1A, WP-2A, WP-2B` | `implemented` | `packages/agent_mcp_hub/lib/src/mcp_output_quarantine.dart:"<untrusted_mcp_output server="`, `packages/agent_mcp_hub/test/mcp_hub_config_acl_and_quarantine_test.dart:"McpOutputQuarantine & IoPayloadCapper"` | **`pass`**（`fm-dev-acceptance` / `acee8c31-68b5-4242-a267-61725d4c15a1` / `r1`） |
| `REQ-06` | コアからの `sys_mcp_list_tools` / `sys_mcp_call` 完全撤去（コア 43 syscall / `kAcpSyscallCatalog` 42 記述子化・`mcp_hub` 一本化・Ring 0 差分 0 行） | `D-2804, D-2805` | `今回実装` | 43 syscall / 非マウント Fail-Closed テスト＆Ring 0 diff 空確認 | `E1`, `E3` | `WP-1A, WP-1B, WP-3A, WP-4A` | `implemented` | `packages/agent_runtime/test/syscall_catalog_and_access_guard_test.dart:"expect(SyscallCatalog.coreEntries, hasLength(43));"`, Ring 0 diff 0 行＆`sys_mcp_*` 0 件 | **`pass`**（`fm-dev-acceptance` / `acee8c31-68b5-4242-a267-61725d4c15a1` / `r1`） |
| `REQ-07` | Plane 2 管理 RPC・`serviceStatus.mcp_hub`・`mcp_hub.*` EventBus・CLI `/mcp`・確定 3 段階プロファイル（`core` 0 / `coding` 4 / `full` 6）・Workbench ランチャー対応 | `D-2812, D-2813, D-2814` | `今回実装` | RPC/CLI/プロファイル/`context inspect` 自動＆実観測 | `E1`, `E2` | `WP-1A, WP-2B, WP-3A, WP-3C, WP-4A` | `implemented` | `packages/agent_acp/test/four_config_matrix_test.dart:"full (--profile full: all 6 services)"`, `packages/agent_workbench/test/kanban_cli_runner_profile_test.dart:"full (all 6)"`, クリーン `PATH` 実観測 | **`pass`**（`fm-dev-acceptance` / `acee8c31-68b5-4242-a267-61725d4c15a1` / `r1`） |
| `REQ-08` | Ring 0 差分 0 行・`E3-1`〜`E3-7` 13 パッケージ拡張・Windows 単体 AOT 3 バイナリ再ビルド（`mise run build`/`check`）＆SDK 除外クリーン `PATH` 検証 | `D-2805, D-2815` | `今回実装` | `stage3_architecture_and_purity_test`・`build`/`check`・クリーン `PATH` 実観測 | `E1`, `E2`, `E3` | `WP-1B, WP-2A, WP-3B, WP-4A` | `implemented` | `docs/plan_20261226_ring1_mcp_hub/env_manifest.md:"B45467C769215ADC1F1F20616FFA04C2804F1D0CC8432064F23AB152AEBDBB6E"`, `stage3_*` 10/10, 13 pkg `+1417/1417` | **`pass`**（`fm-dev-acceptance` / `acee8c31-68b5-4242-a267-61725d4c15a1` / `r1`・Suggest 1 件: `mise.toml` `[tasks.test]` 並列度検討） |
| `REQ-09` | As-Built 5 文書（`docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md`）同期 | `D-2815` | `今回実装` | 更新文書と実装・`--help`・テスト結果の突合 | `E3` | `WP-4B` | `implemented` | `docs/service_architect.md:"Step 2-2（✅ 実装済み"`, `docs/architect.md:"13 パッケージ"`, `docs/ref_kernel.md:"43 種"`, `docs/ref_cli.md:"/mcp"`, `docs/ref_app.md:"全 6 Ring 1 サービス"` | **`pass`**（`fm-dev-acceptance` / `acee8c31-68b5-4242-a267-61725d4c15a1` / `r1`） |

---

## 完了履歴

```text
履歴ID / 対象（作業・REQ/WP・文書）: PT-01 / 現行 MCP 実装 E3 調査・10_claim.md・20_app_requirement.md・30_requirement.md 初稿・未決 B-1〜B-6 抽出
担当 / 実行参照 / 対象版: fm-dev-requirement / f14c4bf0-bf58-4f43-8c5e-111a5847b8e4 / git HEAD 092e7fd
結果 / 証跡への参照: done（E3: docs/plan_20261226_ring1_mcp_hub/10_claim.md:"現行コードベース", 30_requirement.md）。未決判断事項 B-1〜B-6 抽出完了
未了・次の引き渡し: 利用者へ B-1〜B-6 確認（needs_input）→ 回答受領後に PT-01b・PT-01c へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: PT-01b / 利用者確定判断（B-1: 案2, B-2: 案1, B-3: 案2, B-4: 案2, B-5: 案1, B-6: 案1）の 10/20/30 最終確定反映
担当 / 実行参照 / 対象版: fm-dev-requirement / f14c4bf0-bf58-4f43-8c5e-111a5847b8e4 / git HEAD 092e7fd
結果 / 証跡への参照: done（E3: docs/plan_20261226_ring1_mcp_hub/10_claim.md:"解決済み判断事項記録", 30_requirement.md:"REQ-01"）。REQ-01〜REQ-09 全 9 件今回実装確定・未決 B = 0 件
未了・次の引き渡し: なし → PT-02（fm-dev-architect）へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: PT-01c / Streamable HTTP MCP ローカル実測・SSRF/既存ドライバ境界調査・docs/cheatsheet/mcp_and_supervisor_signals.md 更新
担当 / 実行参照 / 対象版: fm-dev-cheatsheet / a93811a0-6272-4f4c-8aba-2a4ec450f292 / git HEAD 092e7fd
結果 / 証跡への参照: done（E1/E2/E3: docs/cheatsheet/mcp_and_supervisor_signals.md:"ローカルで確認した実行結果（Windows dart:io Streamable HTTP MCP 往復実測・2026-12-26）", docs/cheatsheet/index.md:"ローカル stdio / Streamable HTTP 実測"）。exit=0、.planworks/ 清掃確認済み
未了・次の引き渡し: なし → PT-02（fm-dev-architect）へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: PT-02 / 40_specification.md・42_spec_{wire_drivers_and_core_cleanup,mcp_hub_service_and_security,rpc_cli_profiles_and_purity}.md（D-2801〜D-2815）
担当 / 実行参照 / 対象版: fm-dev-architect / f4df3453-fc28-4854-add4-c5aada1eaeab / git HEAD 092e7fd
結果 / 証跡への参照: done（E3: docs/plan_20261226_ring1_mcp_hub/40_specification.md:"設計項目 ID と `REQ` の対応表", 42_spec_*.md 3 本）。D-2801〜D-2815 一意性・全 9 REQ 網羅・機械検索棚卸し完了
未了・次の引き渡し: なし → PT-03（fm-dev-taskplanner）へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: PT-03 / 41_work_packages.md（4-Wave・9 WP・4 Gate・排他ファイル所有権・全ファイル割当総照合）
担当 / 実行参照 / 対象版: fm-dev-taskplanner / 212c5c44-8140-403f-9009-d510272376af / git HEAD 092e7fd
結果 / 証跡への参照: done（E3: docs/plan_20261226_ring1_mcp_hub/41_work_packages.md:"4-Wave（9 WP・4 Gate）設計", "全対象ファイル → 排他担当 WP 割当総照合表"）
未了・次の引き渡し: なし → PT-04 完了後 PT-05（fm-dev-reviewer）へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: PT-04 / env_manifest.md・60_review_packet.md 作成
担当 / 実行参照 / 対象版: Lv.2 plan leader / 690931d0-85e8-4a53-aae3-495a79bc7529 / git HEAD 092e7fd
結果 / 証跡への参照: done（E3: docs/plan_20261226_ring1_mcp_hub/env_manifest.md:"092e7fdf8b787507c2e143afd939a0ad35d5ac4d", docs/plan_20261226_ring1_mcp_hub/60_review_packet.md:"新たな利用者判断事項はなし"）。Dart 3.14.1 / mise 2026.12.15 / 12 pkg 226 テストファイル / 既存 3 .exe SHA-256 採取済み
未了・次の引き渡し: なし → PT-05（fm-dev-reviewer）へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: PT-05 / 初回独立計画レビュー・50_review_notes.md
担当 / 実行参照 / 対象版: fm-dev-reviewer / fe79df02-614f-4ae2-85c9-2bbb4fed9cdf / git HEAD 092e7fd (r1)
結果 / 証跡への参照: done（E3/E4: docs/plan_20261226_ring1_mcp_hub/50_review_notes.md:"初回独立計画レビュー結論"）。not_ready（Critical: 0 / Must-fix: 2 [RV-001, RV-002] / Suggest: 2 [RV-003, RV-004]）
未了・次の引き渡し: RV-001/RV-002 是正のため PT-02b・PT-03b へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: PT-02b / RV-001・RV-002 是正（40_specification.md・42_spec_*.md）
担当 / 実行参照 / 対象版: fm-dev-architect / f4df3453-fc28-4854-add4-c5aada1eaeab / git HEAD 092e7fd (r1)
結果 / 証跡への参照: done（E3: docs/plan_20261226_ring1_mcp_hub/40_specification.md:"acp_bootstrap_wiring", 42_spec_mcp_hub_service_and_security.md:"allowedInConsultSession: false"）
未了・次の引き渡し: なし → PT-05b（差分再レビュー）へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: PT-03b / RV-001 是正（41_work_packages.md：acp_bootstrap_wiring.dart・WP-3A）
担当 / 実行参照 / 対象版: fm-dev-taskplanner / 212c5c44-8140-403f-9009-d510272376af / git HEAD 092e7fd (r1)
結果 / 証跡への参照: done（E3: docs/plan_20261226_ring1_mcp_hub/41_work_packages.md:"mergeMcpServers で事前合体せず"）
未了・次の引き渡し: なし → PT-05b（差分再レビュー）へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: PT-05b / 独立差分再レビュー・50_review_notes.md §5 追記
担当 / 実行参照 / 対象版: fm-dev-reviewer / fe79df02-614f-4ae2-85c9-2bbb4fed9cdf / git HEAD 092e7fd (r1)
結果 / 証跡への参照: done（E3/E4: docs/plan_20261226_ring1_mcp_hub/50_review_notes.md:"差分再レビュー結果（`PT-05b` / 計画版 `r1` 改訂確認）"）。RV-001/RV-002 解消確認・RV-003/RV-004 見送り記録・最終結論 ready（Critical: 0 / Must-fix: 0 / Suggest: 2）
未了・次の引き渡し: 計画 ready 返却完了 → 次担当: Lv.2 implement leader（fm-dev-implement、Wave 1 WP-1A 着手可）

履歴ID / 対象（作業・REQ/WP・文書）: WP-1A / Wire 拡張・Streamable HTTP / SSRF / SSE ドライバ新設・旧 McpServerManager 撤去（REQ-01,02,05,06,07）
担当 / 実行参照 / 対象版: fm-dev-develop / c4c36974-b2c3-4a6f-b82a-54aea254686a / r1 (092e7fd)
結果 / 証跡への参照: done（E1/E3: wire/kernel/domain/drivers analyze=0、wire+drivers +382 テスト合格、Ring 0 差分 0、packages/agent_drivers/test/streamable_http_mcp_transport_test.dart:"StreamableHttpMcpTransport"）
未了・次の引き渡し: なし → WP-1B へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: WP-1B / コア agent_runtime 43 Syscall 純化・sessionMcpServers・kanban/shared_board 追従（REQ-01,04,06,08 / Gate G1）
担当 / 実行参照 / 対象版: fm-dev-develop / a9cd9a5d-38bf-403b-91bf-907c82af7f8b / r1 (WP-1A 後)
結果 / 証跡への参照: done（E1/E3: 11/12 pkg analyze=0、8 pkg +840 テスト合格、Ring 0 差分 0、packages/agent_runtime/test/syscall_catalog_and_access_guard_test.dart:"expect(SyscallCatalog.coreEntries, hasLength(43));"）
未了・次の引き渡し: Gate G1 通過 → WP-2A へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: WP-2A / packages/agent_mcp_hub 新設（13 pkg 登録）・設定/ACL/検疫・McpHubBroker（REQ-01,02,04,05,08）
担当 / 実行参照 / 対象版: fm-dev-develop / 7a578986-28f1-4f25-9c73-874d21769d22 / r1 (Gate G1 後)
結果 / 証跡への参照: done（E1/E3: 13 pkg dart pub get 成功、agent_mcp_hub analyze=0、2 スイート 12/12 合格、Ring 0 差分 0、packages/agent_mcp_hub/test/mcp_hub_broker_lifecycle_test.dart:"McpHubBroker Streamable HTTP lifecycle"）
未了・次の引き渡し: なし → WP-2B へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: WP-2B / McpHubSystemService・4 コマンド・4 管理 RPC・サービス結合テスト（REQ-01,03,04,05,07 / Gate G2）
担当 / 実行参照 / 対象版: fm-dev-develop / 08971485-f9aa-4e78-aa0b-a6f0f80d26ba / r1 (WP-2A 後)
結果 / 証跡への参照: done（E1/E3: 12/13 pkg analyze=0、agent_mcp_hub 全 3 スイート +20 合格、Ring 0 差分 0、packages/agent_mcp_hub/test/mcp_hub_progressive_disclosure_and_service_test.dart:"60-tool search_tools, describe_tool, call_tool approval signature isolation"）
未了・次の引き渡し: Gate G2 通過 → WP-3A へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: WP-3A / packages/agent_acp Composition Root 統合・42 記述子・3 段階プロファイル・CLI /mcp（REQ-02,03,04,06,07 / Gate G3）
担当 / 実行参照 / 対象版: fm-dev-develop / e41ba33e-dc28-42d9-9d54-840a2da0716b / r1 (Gate G2 後)
結果 / 証跡への参照: done（E1/E3: 全 13 pkg ルート analyze=0、agent_acp/test 217/217 合格、フル 64 RPC・42 記述子、Ring 0 差分 0、packages/agent_acp/test/mcp_hub_service_integration_test.dart:"CLI --mcp-server stays in shared broker scope"）
未了・次の引き渡し: Gate G3 通過 → WP-3B ∥ WP-3C へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: WP-3B / stage3_architecture_and_purity_test.dart 13 pkg・6 Ring 1（30 順序対）拡張（REQ-06,08 / Gate G4）
担当 / 実行参照 / 対象版: fm-dev-develop / 45fdd56d-699d-4c22-acf3-a1ed532c8f91 / r1 (Gate G3 後)
結果 / 証跡への参照: done（E1/E3: stage3_* analyze=0、静的 E3-* 7/7 合格、Ring 0 差分 0、packages/agent_acp/test/stage3_architecture_and_purity_test.dart:"6 Ring 1 mutual imports are 0 (30 ordered pairs)"）
未了・次の引き渡し: Gate G4 合流通過 → WP-4A へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: WP-3C / agent_workbench KanbanCliRunner 6 サービス化・Workbench 全テスト（REQ-07 / Gate G4）
担当 / 実行参照 / 対象版: fm-dev-develop / 281e15da-4def-443b-9bc2-19497ed8845e / r1 (Gate G3 後)
結果 / 証跡への参照: done（E1/E3: agent_workbench analyze=0、agent_workbench/test +117/117 合格［実デーモン E2E 含む］、Ring 0 差分 0、packages/agent_workbench/test/kanban_cli_runner_profile_test.dart:"full (all 6)"）
未了・次の引き渡し: Gate G4 合流通過 → WP-4A へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: WP-4A / 3 AOT .exe 再ビルド・stage3_* 全件・全 13 pkg テスト・クリーン PATH 観測・Ring 0 最終確認（REQ-06,07,08）
担当 / 実行参照 / 対象版: fm-dev-tester / 99219a72-ff8a-45b0-990f-8faec15b71b1 / r1 (Gate G4 後)
結果 / 証跡への参照: done（E1/E2/E3: mise run build 3 .exe 再ビルド・SHA-256 採取［docs/plan_20261226_ring1_mcp_hub/env_manifest.md:"B45467C769215ADC1F1F20616FFA04C2804F1D0CC8432064F23AB152AEBDBB6E"］、stage3_* 10/10、web:check OK、13 pkg analyze=0、dart test --concurrency=4 +1417/1417、クリーン PATH 4 観測、Ring 0 差分 0、231 テストファイル。Suggest 1 件: 既定並列度 mise run check 時の既存 jj 負荷テスト 2 件 30s タイムアウト）
未了・次の引き渡し: なし → WP-4B へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: WP-4B / As-Built 現行 5 文書同期（REQ-09）
担当 / 実行参照 / 対象版: fm-dev-release / 60d25779-1fc6-4758-b3d0-003f43e81c53 / r1 (WP-4A 後)
結果 / 証跡への参照: done（E3: docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md 5 文書同期・実装＆実出力突合済み、packages/・build/ 無変更）
未了・次の引き渡し: なし → 独立受け入れ判定（fm-dev-acceptance）へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: ACC-01 / 最終独立受け入れ判定（REQ-01〜REQ-09 全 9 件）
担当 / 実行参照 / 対象版: fm-dev-acceptance / acee8c31-68b5-4242-a267-61725d4c15a1 / r1 (WP-1A〜WP-4B 完了後)
結果 / 証跡への参照: done（E1/E2/E3: env_manifest.md 独立照合全一致、代表 76 テスト独立再実行合格、dart analyze=0、web:check OK、クリーン PATH 3 .exe 実観測、As-Built 5 文書突合完了。REQ-01〜REQ-09 全 9 件 pass［Critical: 0 / Must-fix: 0 / Suggest: 1］）
未了・次の引き渡し: 全要件 pass 確定 → 90_status.md done・docs/plan_index.md 同期・完了報告へ
```
