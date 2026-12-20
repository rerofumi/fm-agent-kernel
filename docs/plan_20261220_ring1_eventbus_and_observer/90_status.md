# 進捗正本（`90_status.md`）— Step 3: `SystemEventBus`（Plane 3）導入 ＋ `Observer` サービス実装 ＆ LLM 露出計測

```text
tier: Full
state: done
worklog: disabled
```

- 計画ディレクトリ: `docs/plan_20261220_ring1_eventbus_and_observer/`
- 基準ソース版: `git HEAD cfbaba5`（作業ツリークリーン・未コミット変更なし［計画文書と `docs/plan_index.md` 除く］）
- 参照元ロードマップ: `docs/plan_20261220_ring1_service_architect/04_ring1_development_steps.md`（§4 Step 3）、`docs/service_architect.md`
- 計画モード / 指摘対応モード: `通常`（`Critical` / `Must-fix` のみ修正対象、`Suggest` は `50_review_notes.md` に記録して見送り可）
- 使用サブエージェントモデル: `Gemini Helium (Medium)`（利用者指定）
- 環境宣言: `docs/plan_20261220_ring1_eventbus_and_observer/env_manifest.md`

---

## 現在の進行

| 項目 | 内容 |
| --- | --- |
| 現在の工程 / 担当 | `implement`（返却済み・`complete`） / `Lv.2 implement leader`（トップ agent 兼任） |
| 担当 leader の実行参照 | 会話 `b169512e-7455-4cc6-817c-467bbae37cc7`（`fm-dev-process` 経由 `fm-dev-implement` 実行） |
| 呼び出し元 / 返却先 | `Lv.1 process` / `Lv.1 process`（利用者へ最終返却） |
| 工程の結果 | **`complete`**（Wave 1〜4 全 9 WP・`WP-3A-fix1`・独立受け入れ判定 `ACC-01` 全 8 要件 `REQ-01`〜`REQ-08` `pass`・As-Built 4 文書＆`docs/cheatsheet/` 反映・`env_manifest.md` 更新すべて完了） |
| 採用計画 | 採用済み初回計画版 `r1`: `docs/plan_20261220_ring1_eventbus_and_observer/` 一式（基準ソース `git HEAD cfbaba5`、`PT-07` 独立レビュー完了・残存阻害 0 件） |
| 改訂案 | なし |
| 再計画要求 | なし |
| 現在の作業 / 次の作業 | 全工程完了（未了作業 0 件） / なし（利用者へ完了報告済み） |
| 保留理由 / 再開条件 | なし |
| 反復累積カウント | REQ ごとの差し戻し・確認再実行: `REQ-07 = 1/3`、他 REQ `0/3`（上限: 各 REQ 累積 3 回）。ゴール全体の再計画 `RP`: `0/2`（上限: 累積 2 回） |

---

## 実装工程の作業追跡

（未了の実装・検証・受け入れ・完了作業は 0 件。完了した `WP-1`〜`WP-4B`・`WP-3A-fix1`・`ACC-01` は末尾の「完了履歴」へ移動済み）

---

## 計画工程の作業追跡

（未了の計画作業は 0 件。完了した `PT-01`〜`PT-07` は末尾の「完了履歴」へ移動済み）

---

## REQ の実装・受け入れ

| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |
| --- | --- | --- | :---: | --- | :---: | :---: | :---: | --- | --- |
| `REQ-01` | 軽量インプロセス `SystemEventBus`（Plane 3）の実装と `ServiceHostCore` 統合 | `D-2401`, `D-2402` | `今回実装` | JSON 互換・所有権・順序・例外隔離・`dispose()` 解除の単体テストと実装照合 | `E1`, `E3` | `WP-1, WP-3A` | `implemented` | `system_event_bus.dart:"final class SystemEventBus"`, `acp_server.dart:"_ScopedSystemServiceHost"`, 独立実行 54/54 pass | `pass`（`fm-dev-acceptance` `ACC-01` / `cfbaba5`+作業ツリー） |
| `REQ-02` | コアイベント配信（ターン完了・syscall 監査結果・KV キャッシュ／ページング統計）と Ring 0 無変更 | `D-2403`, `D-2404` | `今回実装` | `AuditLogSink` ラッパー／`onTurnCompleted` 結合テスト、`git diff cfbaba5 -- packages/agent_kernel/` 空確認、`45/44` 確認 | `E1`, `E3` | `WP-1, WP-3A, WP-4A` | `implemented` | `event_bus_audit_log_sink.dart:"final class EventBusAuditLogSink"`, `acp_bootstrap_wiring.dart:"_container.eventBus"`, Ring 0 差分 0 行・独立実行 54/54 pass | `pass`（`fm-dev-acceptance` `ACC-01` / `cfbaba5`+作業ツリー） |
| `REQ-03` | 既存 Ring 1（`kanban` / `shared_board`）主要イベントの `SystemEventBus` 配信 | `D-2405`, `D-2406` | `今回実装` | 各サービス結合テスト（persistence-before-emit・ACP 通知互換・`observer` 非マウント回帰） | `E1`, `E3` | `WP-2A, WP-2B` | `implemented` | `kanban_system_service.dart:"kanban."`, `shared_board_system_service.dart:"shared_board."`, 独立実行 54/54 pass | `pass`（`fm-dev-acceptance` `ACC-01` / `cfbaba5`+作業ツリー） |
| `REQ-04` | `Observer` Ring 1 サービス（`packages/agent_observer` / `hidden`・LLM ツール 0 件）と集計・RPC・`status`・CLI 診断・着脱 | `D-2407`, `D-2408`, `D-2409` | `今回実装` | 単体テスト、ACP 着脱／Segment 0 トークン 0／RPC `-32601` テスト、ビルド済みバイナリ観測 | `E1`, `E2`, `E3` | `WP-2C, WP-3A, WP-4A` | `implemented` | `observer_system_service.dart:"commands: <ServiceCommandSpec>[]"`, `observer_rpc_handlers.dart:"_fm_agent_os/observer/summary"`, クリーン `PATH` 観測・独立実行 54/54 pass | `pass`（`fm-dev-acceptance` `ACC-01` / `cfbaba5`+作業ツリー） |
| `REQ-05` | 実 LLM 露出方式計測（`direct` vs `discoverable`）の手順整備・`docs/cheatsheet/` 定着・条件付き実測 | `D-2410` | `今回実装` | 決定論的 fixture 集計テスト、`docs/cheatsheet/` 照合、実 LLM 環境有無に応じ `E2` または `EX` | `E1`, `E2`, `E3` | `WP-2C, WP-3C` | `implemented` | `exposure_benchmark_analyzer.dart:"final class ExposureBenchmarkAnalyzer"`, `docs/cheatsheet/ring1_tool_exposure_benchmarks.md:"3.2 実測結果表"` (`gemma4:12b` `E2` 実測済), 独立実行 54/54 pass | `pass`（`fm-dev-acceptance` `ACC-01` / `cfbaba5`+作業ツリー） |
| `REQ-06` | `E3-1` / `E3-6` / `E3-7` 境界・契約検査の 10 パッケージ対応拡張 | `D-2411` | `今回実装` | `stage3_architecture_and_purity_test.dart` 実行と検査コード照合 | `E1`, `E3` | `WP-3B, WP-4A` | `implemented` | `stage3_architecture_and_purity_test.dart:"10-package workspace"`, 独立実行 10/10 含む 54/54 pass | `pass`（`fm-dev-acceptance` `ACC-01` / `cfbaba5`+作業ツリー） |
| `REQ-07` | Windows 単体 AOT 3 バイナリ再ビルド（`mise run build` / `mise run check`）と SDK 除外クリーン `PATH` 検証 | `D-2412` | `今回実装` | `mise run build` / `mise run check` とクリーン `PATH` 実バイナリ起動・NDJSON 純粋性観測 | `E1`, `E2` | `WP-2C, WP-3A, WP-4A` | `implemented` | 3 `.exe` SHA-256 独立一致、`dart analyze` 0、`web:check`・全 1289 テスト合格（並列 1287 + `-j 1` 22/22）、クリーン `PATH` 独立観測合格 | `pass`（`fm-dev-acceptance` `ACC-01` / `cfbaba5`+作業ツリー） |
| `REQ-08` | As-Built 文書（`docs/{service_architect,architect,ref_kernel,ref_cli}.md` 等）同期 | `D-2412` | `今回実装` | 実装コード・CLI 出力・テスト結果との突合 | `E3` | `WP-4B` | `implemented` | `docs/{service_architect,architect,ref_kernel,ref_cli}.md` 同期・独立突合一致（10 pkg・60 RPC・Step 4 予定区別） | `pass`（`fm-dev-acceptance` `ACC-01` / `cfbaba5`+作業ツリー） |

---

## 完了履歴

```text
履歴ID / 対象（作業・REQ/WP・文書）: PT-01 / 現行コード調査・10_claim.md・20_app_requirement.md・30_requirement.md（REQ-01〜REQ-08）
担当 / 実行参照 / 対象版: fm-dev-requirement / 3f9491d5-a0a6-4565-b0e1-9c099c7363dd (Gemini Helium (Medium)) / git HEAD cfbaba5
結果 / 証跡への参照: done（E3: 10_claim.md:"AuditLogSink", 30_requirement.md:"REQ-01"〜"REQ-08"）。Ring 0 差分 0 行可を確認、未決 B なし
未了・次の引き渡し: なし → PT-02 (fm-dev-architect) へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: PT-02 / 40_specification.md・42_spec_eventbus_and_publishers.md・42_spec_observer_and_benchmarks.md（D-2401〜D-2412）
担当 / 実行参照 / 対象版: fm-dev-architect / fa427c35-44e9-438b-8836-9fb1352634c3 (Gemini Helium (Medium)) / git HEAD cfbaba5
結果 / 証跡への参照: done（E3: 40_specification.md:"D-2401"〜"D-2412", 42_spec_eventbus_and_publishers.md, 42_spec_observer_and_benchmarks.md）
未了・次の引き渡し: なし → PT-03 (fm-dev-taskplanner) へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: PT-03 / 41_work_packages.md（4 Wave / 9 WP・排他所有権・既存モック 4 ファイル 5 クラス追従表）
担当 / 実行参照 / 対象版: fm-dev-taskplanner / 2c18a27c-a7be-4b25-ad39-fee99c511723 (Gemini Helium (Medium)) / git HEAD cfbaba5
結果 / 証跡への参照: done（E3: 41_work_packages.md:"WP-1"〜"WP-4B", "全 4 ファイル（5 クラス）"）
未了・次の引き渡し: なし → PT-04 (Lv.2 plan leader) へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: PT-04 / env_manifest.md・60_review_packet.md
担当 / 実行参照 / 対象版: Lv.2 plan leader / 3ff60e68-5f4d-4c5c-a1cc-a30f1c144079 / git HEAD cfbaba5
結果 / 証跡への参照: done（env_manifest.md:"cfbaba5", 60_review_packet.md:"新たな判断事項はなし"）
未了・次の引き渡し: なし → PT-05 (fm-dev-reviewer) へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: PT-05 / 初回独立計画レビュー・50_review_notes.md
担当 / 実行参照 / 対象版: fm-dev-reviewer / d46dea9f-db5d-4ba9-a325-d5dc3fd5d467 (Gemini Helium (Medium)) / git HEAD cfbaba5 (r1)
結果 / 証跡への参照: done（E3: 50_review_notes.md:"RV-001"〜"RV-004"）。Critical: 0 / Must-fix: 2 (RV-001, RV-002) / Suggest: 2 (RV-003, RV-004)
未了・次の引き渡し: RV-001・RV-002 解消のため PT-06A / PT-06B へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: PT-06A / RV-001・RV-002 解消（40_specification.md §5.2, 42_spec_observer_and_benchmarks.md D-2409・§4）
担当 / 実行参照 / 対象版: fm-dev-architect / fa427c35-44e9-438b-8836-9fb1352634c3 (Gemini Helium (Medium)) / git HEAD cfbaba5
結果 / 証跡への参照: done（E3: 40_specification.md:"context_inspect_subcommand.dart", 42_spec_observer_and_benchmarks.md:"service_profile_resolver_test.dart"）
未了・次の引き渡し: なし → PT-07 (fm-dev-reviewer) へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: PT-06B / RV-001・RV-002・RV-003 解消（41_work_packages.md §1.3 L30, §2, §3.2, §5 WP-3A）
担当 / 実行参照 / 対象版: fm-dev-taskplanner / 2c18a27c-a7be-4b25-ad39-fee99c511723 (Gemini Helium (Medium)) / git HEAD cfbaba5
結果 / 証跡への参照: done（E3: 41_work_packages.md:"4-Wave（9 WP）設計", "context_inspect_subcommand.dart"）
未了・次の引き渡し: なし → PT-07 (fm-dev-reviewer) へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: PT-07 / 独立差分再レビュー・50_review_notes.md §5 追記
担当 / 実行参照 / 対象版: fm-dev-reviewer / d46dea9f-db5d-4ba9-a325-d5dc3fd5d467 (Gemini Helium (Medium)) / git HEAD cfbaba5 (r1 修正後)
結果 / 証跡への参照: done（E3: 50_review_notes.md:"残存阻害 0 件"）。RV-001〜RV-003 解消（Closed）、RV-004 見送り（Deferred）、Critical: 0 / Must-fix: 0
未了・次の引き渡し: 計画 ready 返却完了 → 次担当: Lv.2 implement leader（Wave 1 WP-1 着手可）

履歴ID / 対象（作業・REQ/WP・文書）: WP-1 / SystemEventBus・コア配信・既存 4 箇所追従（REQ-01, REQ-02）
担当 / 実行参照 / 対象版: fm-dev-develop / 540fff82-68a5-426e-9e90-70ecb0ad6206 (Gemini Helium (Medium)) / cfbaba5+作業ツリー
結果 / 証跡への参照: done（E1/E3: system_event_bus.dart, event_bus_audit_log_sink.dart, 9 pkg dart analyze 0, 対象 42/42 + 再実行 9/9 pass, Ring 0 差分 0）
未了・次の引き渡し: Gate G1 通過 → Wave 2（WP-2A ∥ WP-2B ∥ WP-2C）へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: WP-2A / KanbanSystemService kanban.* 配信（REQ-03）
担当 / 実行参照 / 対象版: fm-dev-develop / 50a59027-29bd-4357-bec4-2ad76d4dda8c (Gemini Helium (Medium)) / Gate G1 完了ツリー
結果 / 証跡への参照: done（E1/E3: kanban_system_service.dart:"kanban.", kanban_system_event_bus_test.dart, dart analyze 0, agent_observer 参照 0）
未了・次の引き渡し: Gate G2 通過 → WP-3A へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: WP-2B / SharedBoardSystemService shared_board.* 配信（REQ-03）
担当 / 実行参照 / 対象版: fm-dev-develop / 6303f7d2-9752-4b50-873a-703cc26f6a71 (Gemini Helium (Medium)) / Gate G1 完了ツリー
結果 / 証跡への参照: done（E1/E3: shared_board_system_service.dart:"shared_board.", shared_board_system_service_test.dart 16/16 pass, agent_observer 参照 0）
未了・次の引き渡し: Gate G2 通過 → WP-3A へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: WP-2C / packages/agent_observer 新設・10 pkg 化・Analyzer（REQ-04, REQ-05, REQ-07）
担当 / 実行参照 / 対象版: fm-dev-develop / 042474ac-9345-4525-854a-08be5d178669 (Gemini Helium (Medium)) / Gate G1 完了ツリー
結果 / 証跡への参照: done（E1/E3: packages/agent_observer/**, pubspec.yaml, mise.toml, dart pub get 成功, dart analyze 0, 10/10 pass, 他 Ring 1/stdout 0）
未了・次の引き渡し: Gate G2 通過 → WP-3A へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: WP-3A (+ WP-3A-fix1) / agent_acp 統合配線・observer 着脱・CLI /observer・結合＆既存追従テスト（REQ-01, REQ-02, REQ-04, REQ-07）
担当 / 実行参照 / 対象版: fm-dev-develop / 6b094e80-ced5-4059-9910-7d1f54af8840 (Gemini Helium (Medium)) / Gate G2 完了ツリー
結果 / 証跡への参照: done（E1/E3: acp_server.dart:"_ScopedSystemServiceHost", cli_observer_commands.dart, observer_integration_test.dart 他 17/17 + 追従 2 テスト 13/13 pass, Ring 0 差分 0）
未了・次の引き渡し: Gate G3 通過 → WP-3B ∥ WP-3C・WP-4A 再確認へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: WP-3B / stage3_architecture_and_purity_test.dart 10 pkg 対応拡張（REQ-06）
担当 / 実行参照 / 対象版: fm-dev-develop / bc595dc5-1382-4454-b2ab-2fa7d04b5366 (Gemini Helium (Medium)) / Gate G3 完了ツリー
結果 / 証跡への参照: done（E1/E3: stage3_architecture_and_purity_test.dart:"10-package workspace", dart analyze 0）
未了・次の引き渡し: Gate G4 通過 → WP-4A へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: WP-3C / 実 LLM 露出方式計測（direct vs discoverable）と docs/cheatsheet/ 定着（REQ-05）
担当 / 実行参照 / 対象版: fm-dev-cheatsheet / a6df52f8-abd4-4196-b4d6-1c6713c55b2d (Gemini Helium (Medium)) / Gate G3 完了ツリー
結果 / 証跡への参照: done（E1/E2/E3: ローカル Ollama gemma4:12b 実測 E2 完了、docs/cheatsheet/ring1_tool_exposure_benchmarks.md:"3.2 実測結果表", docs/cheatsheet/index.md 登録、既定 Tier 変更なし）
未了・次の引き渡し: Gate G4 通過 → WP-4A へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: WP-4A / 3 .exe AOT 再ビルド・stage3_*・mise run check・クリーン PATH 観測・Ring 0 差分 0（REQ-02, REQ-04, REQ-06, REQ-07）
担当 / 実行参照 / 対象版: fm-dev-tester / 0c18f683-5b69-4aef-8f4a-063efcff1311 (Gemini Helium (Medium)) / Gate G4 + WP-3A-fix1 ツリー
結果 / 証跡への参照: done（E1/E2: 3 .exe SHA-256 確定、stage3_* 10/10、web:check、10 pkg analyze 0、全 1289 テスト合格［並列 1287 + -j 1 22/22］、クリーン PATH 全項目合格、Ring 0 差分 0）
未了・次の引き渡し: WP-4B へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: WP-4B / As-Built 現行文書 4 本同期（REQ-08）
担当 / 実行参照 / 対象版: fm-dev-release / c7a11a5b-b39b-4836-96a6-a50806b7cafd (Gemini Helium (Medium)) / WP-4A 完了ツリー
結果 / 証跡への参照: done（E3: docs/{service_architect,architect,ref_kernel,ref_cli}.md 同期、60 insertions / 37 deletions、packages/・build/ 追加変更 0）
未了・次の引き渡し: env_manifest.md 更新 → 独立 ACC-01 へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: ACC-01 / 独立最終受け入れ判定（REQ-01〜REQ-08）
担当 / 実行参照 / 対象版: fm-dev-acceptance / 79d91d46-a97b-4a98-82aa-2b9d0ccf2790 (Gemini Helium (Medium)) / cfbaba5+作業ツリー
結果 / 証跡への参照: pass（全 8 要件 REQ-01〜REQ-08 pass、Critical: 0 / Must-fix: 0 / Suggest: 0、3 .exe SHA-256 独立一致、Ring 0 差分 0、10 pkg analyze 0、中核 8 テスト 54/54 独立合格、クリーン PATH 独立観測合格）
未了・次の引き渡し: なし（implement complete → Lv.1 process にて plan_index.md 転記・全体完了）
```
