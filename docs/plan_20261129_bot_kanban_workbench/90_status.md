tier: Full
state: done
worklog: disabled

# 90_status.md — 進捗正本（`plan_20261129_bot_kanban_workbench`）

## 合意事項・運用モード

- **プロセス区分**: `Full`（先行プラン [`plan_20261129_profiles_and_skills`](../plan_20261129_profiles_and_skills/90_status.md) の区分・設定を継承。カンバンカード永続化 `board/cards/<cardId>/card.md`・`StackedTaskManager` 再起動復元、職務分掌ガード `SEGREGATION_OF_DUTIES_VIOLATION`、二階層実行予算 `CardBudget` / `uncachedPromptTokens`、ペルソナ間連携システムコール `sys_ask_persona` / `sys_dispatch_card` / `sys_board_transition`・内部 `BoardEventBus`、ACP `_fm_agent_os/board_*` / `persona_*` / `growth_*` 拡張、および `acp_kanban_app` を更新した Pure-Wire 仮 Bot＆カンバン統合 HTTP/WebSocket Web アプリケーションを含むアーキテクチャ拡張）
- **今回の計画範囲**: [`docs/plan_20261129_profiles_and_skills/00_nextplan.md`](../plan_20261129_profiles_and_skills/00_nextplan.md) の **Phase 4** 全項目（先行プランの `REQ-14`〜`REQ-17` 後続移管分）および利用者指示（「カンバン仮アプリを更新する形で、仮botアプリを作成します。同じ形でdartで起動してHTTPサーバーになる形で良いです」）の実装・確認（`REQ-01`〜`REQ-08` 全 8 件 `今回実装`、後続移管 `0` 件）。
  - カンバンカード永続化（モード B/C: `<agentHomeDir>/board/cards/<cardId>/card.md`、モード A: `<targetWorkspaceDir>/.agent_os/kanban/cards/<cardId>.json`）、`/workspace/board` 書込保護（`artifacts/` 例外許可）、終了時ワークスペース保持・デーモン再起動整合復元。
  - 職務分掌ガード（`implementedByPersonaIds` カーネル自動記録、`review -> done` の自己承認 `EPERM: SEGREGATION_OF_DUTIES_VIOLATION` ブロック、差し戻し上限到達時の `needs_input` 自動エスカレーション）。
  - 二階層実行予算（カード内親子 `QuotaLedger` 保存則維持＋代表 Bot 調整予算とカード予算 `CardBudget` / 相談ミニバケットの分離、`uncachedPromptTokens` 監視・ポスト Run 超過検査）。
  - ペルソナ間連携プリミティブ（`sys_ask_persona`, `sys_dispatch_card`, `sys_board_transition`）と内部 `BoardEventBus` 自動ディスパッチ、スキル `tentative -> verified` 昇格イベント結線（パス限定コミット）。
  - ACP `_fm_agent_os/*` ワークベンチ RPC 拡張（`persona_list` / `persona_inspect`, `board_*` / `board_answer_input`, `growth_timeline` / `growth_revert`［`jj revert --onto` 2段階無傷保護］, `skill_promote_shared`、および `session/update._meta['fm_agent_os/actor']` ルート純度維持通知）。
  - 既存カンバン仮アプリ（`packages/agent_acp/bin/acp_kanban_app.dart` および `lib/src/kanban/*`、AOT `build/acp_kanban_app.exe` ＆ `dart run` 両対応）の更新による Pure-Wire 仮 Bot＆カンバン統合 HTTP/WebSocket サーバーアプリ（`--bot-home` / `--cwd` 対応、① Bot Chat & Team Room / ② Kanban Task Board / ③ Persona & Growth Timeline の 3 ペイン統合 UI、`127.0.0.1` 限定・外部 URL `https?://` ゼロ・CSRF 保護・エンジン import ゼロ `E3-4` 維持）。
  - **維持条件（回帰防止）**: Phase 1〜3 を含む既存の全 4 パッケージ自動テスト（76 ファイル・470 件）、自動純粋性検査 `E3-1`〜`E3-5`（`stage3_architecture_and_purity_test.dart`）、モード A（`--bot-home` 未指定時の従来 CLI / ACP / 単体リポジトリカンバン）後方互換、7 LLM プロバイダのプロンプトキャッシュ最適化、および 3 本の単体 AOT `.exe` ビルド完結を維持すること。
- **細部判断方針**: 通常運用（通常の設計・実装判断は専門役と leader の担当範囲で進め、目的・範囲・期待結果・維持条件を変える矛盾や曖昧さ［区分 B］が生じた場合は選択肢と影響を示して `needs_input` で利用者に確認する）
- **指摘対応モード / 反復上限**: `通常` モード（`Critical` / `Must-fix` を修正対象、`Suggest` は `50_review_notes.md` に記録して見送り可）/ 元のゴールに対する累積上限: 同一 REQ への差し戻し・確認再実行は REQ ごと累積 `3` 回、ゴール全体の再計画 `RP` は累積 `2` 回
- **環境宣言ファイル**: `docs/plan_20261129_bot_kanban_workbench/env_manifest.md`

## 現在の進行

| 項目 | 内容 |
| --- | --- |
| 現在の工程 / 担当 | `implement`（完了・返却済み） / `Lv.1 process` ＋ `Lv.2 implement leader`（トップ agent 兼任） |
| 担当leaderの実行参照 | `conversation://fc8f0442-0b92-4470-90b0-8333cddb6abe` |
| 呼び出し元 / 返却先 | 利用者（`fm-dev-process` 実装依頼） / 利用者 |
| 工程の結果 | **`complete`**（計画版 `r1` の全 8 要求 `REQ-01`〜`REQ-08` を実装・統合・独立検証［89 ファイル / 543 テスト 0 fail / 0 skip・`dart analyze` 0 件・`E3` 8/8・形態 A/B 実機 `E2-1`〜`E2-3` 全厳格一致］・独立受け入れ `ACC-01` 全 8 件 `pass`［残存 `Critical: 0 / Must-fix: 0`］・完了処理 `REL-01`［`env_manifest.md`・`README.md`・`docs/cheatsheet/` 反映・`.planworks/` 不在照合］まで完了） |
| 基準ソース版 | Git `HEAD` commit `fc5c80e4ff8ef30200560c0beb1e997eaecb5e90` ＋ Phase 4 受入完了作業ツリー（[`env_manifest.md`](./env_manifest.md) §2・§3・§5 参照） |
| 採用計画 | **`r1`**（Git `fc5c80e4ff8ef30200560c0beb1e997eaecb5e90` および [`env_manifest.md`](./env_manifest.md) §2 の全 12 文書 SHA-256 により一意復元可能） |
| 利用可能な計画版 | **`r1`**（採用・完了済み） |
| 改訂案 | なし |
| 再計画要求 | なし |
| 並列実行・統合宣言 | 共有作業ツリー並列（`WP-1` ＆ `WP-5`）は非交差回収・照合完了。直列チェーン `WP-2` → `WP-3` → `WP-4` → 統合 `WP-6` → `WP-7` / `WP-7-fix` / `WP-7-retest` → `ACC-01` → `REL-01` 全完了 |
| 現在の作業 / 次の作業 | 稼働中の作業なし（全工程完了・完了作業はすべて下記履歴節へ移管済み） / 完了報告を利用者へ返却（`git commit` / `git push` 等は未依頼のため利用者判断） |
| 保留理由 / 再開条件 | なし |
| 反復累積カウント | REQ ごとの差し戻し・確認再実行: `REQ-01 = 1 / 3`, `REQ-05 = 1 / 3`, 他 REQ `0 / 3`。ゴール全体の `RP`: `0 / 2` |

## REQの実装・受け入れ

| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `REQ-01` | カンバンカード永続化（モード B/C `board/cards/<cardId>/card.md`・モード A `.agent_os/kanban/cards/<cardId>.json`）と終了時ワークスペース保持・再起動整合復元 | `D-901, D-902, D-903, D-904, D-905` | `今回実装` | 往復シリアライズ・`dispose()` 保持・Stacked カスケード・`in_progress -> paused` 再起動突合・`card.md` ACL 保護テスト＋再起動実観測＋Ring 0 構造確認 | `E1, E2, E3` | `WP-1, WP-2, WP-3, WP-6, WP-7, WP-7-fix` | `implemented` | `55_verification_evidence.md:"WP7-RETEST-STEP2-543"`, `"WP7-RETEST-STEP3-E2"`, `"WP7-STEP4-E3-STRUCT"` | `pass`（`fm-dev-acceptance` `conversation://3ba968eb-45ed-4718-8240-40ae5b131c28`・版 `r1 / fc5c80e4... + WP-1..6 + WP-7-fix`） |
| `REQ-02` | 職務分掌ガード（`implementedByPersonaIds` カーネル自動記録・自己承認 `SEGREGATION_OF_DUTIES_VIOLATION` 拒否）と差し戻し上限 `needs_input` エスカレーション | `D-901, D-902, D-904, D-906` | `今回実装` | `implementedByPersonaIds` 自動記録＆改ざん拒否・自己承認 `EPERM`・`maxReworks`/`maxReplans` 境界テスト＋統合サーバー実観測＋カーネル強制確認 | `E1, E2, E3` | `WP-1, WP-3, WP-4, WP-6, WP-7` | `implemented` | `55_verification_evidence.md:"WP7-RETEST-STEP2-543"`, `"WP7-RETEST-STEP3-E2"`, `"WP7-STEP4-E3-STRUCT"` | `pass`（`fm-dev-acceptance` `conversation://3ba968eb-45ed-4718-8240-40ae5b131c28`・版 `r1 / fc5c80e4... + WP-1..6 + WP-7-fix`） |
| `REQ-03` | 二階層実行予算（カード内親子 `QuotaLedger` 保存則維持＋代表 Bot 調整予算と `CardBudget`／相談ミニバケット分離）および `uncachedPromptTokens` 監視 | `D-901, D-902, D-907, D-908` | `今回実装` | 代表 Bot 非減算・子ワーカー `CardBudget` 精算・ミニバケット上限・`UNCACHED_TOKEN_QUOTA_EXCEEDED` `needs_input` 停止自動テスト | `E1` | `WP-1, WP-2, WP-3, WP-4, WP-7` | `implemented` | `55_verification_evidence.md:"WP7-RETEST-STEP2-543"`, `"WP7-RETEST-STEP3-E2"` | `pass`（`fm-dev-acceptance` `conversation://3ba968eb-45ed-4718-8240-40ae5b131c28`・版 `r1 / fc5c80e4... + WP-1..6 + WP-7-fix`） |
| `REQ-04` | ペルソナ間連携システムコール（`sys_ask_persona`, `sys_dispatch_card`, `sys_board_transition`）と内部 `BoardEventBus` 自動ディスパッチ・スキル成熟度結線 | `D-901, D-909, D-910, D-911` | `今回実装` | `sys_ask_persona` Read-Only/再帰禁止・`sys_dispatch_card` 即時復帰＆`BoardEventBus` 自動実行/レビュー・`@persona`・`done` 成熟度昇格テスト | `E1` | `WP-2, WP-4, WP-6, WP-7` | `implemented` | `55_verification_evidence.md:"WP7-RETEST-STEP2-543"`, `"WP7-RETEST-STEP3-E2"` | `pass`（`fm-dev-acceptance` `conversation://3ba968eb-45ed-4718-8240-40ae5b131c28`・版 `r1 / fc5c80e4... + WP-1..6 + WP-7-fix`） |
| `REQ-05` | ACP `_fm_agent_os/*` ワークベンチ拡張（`persona_*`, `board_*`, `board_answer_input`, `growth_timeline` / `growth_revert`, `skill_promote_shared`、通知識別属性） | `D-901, D-912, D-913, D-914` | `今回実装` | 各 RPC 正常/異常系・再起動またぎ `board_answer_input`・並行カード無傷 `growth_revert`・`verified` 共有昇格・ストリーム属性自動テスト | `E1` | `WP-2, WP-4, WP-6, WP-7, WP-7-fix` | `implemented` | `55_verification_evidence.md:"WP7-RETEST-STEP2-543"`, `"WP7-RETEST-STEP3-E2"` | `pass`（`fm-dev-acceptance` `conversation://3ba968eb-45ed-4718-8240-40ae5b131c28`・版 `r1 / fc5c80e4... + WP-1..6 + WP-7-fix`） |
| `REQ-06` | `acp_kanban_app` 更新による Dart ローカル HTTP/WebSocket 仮 Bot＆カンバン統合サーバー基盤（`--bot-home` 対応・マルチセッション Pure-Wire ブリッジ・モード A 互換） | `D-901, D-915, D-916, D-917, D-920` | `今回実装` | CLI 引数検証・CSRF/Origin `403` 防御・カード実行中の並行チャット非ブロック自動テスト＋`dart run` / `.exe` サーバー実観測 | `E1, E2` | `WP-5, WP-6, WP-7` | `implemented` | `55_verification_evidence.md:"WP7-RETEST-STEP2-543"`, `"WP7-RETEST-STEP3-E2"` | `pass`（`fm-dev-acceptance` `conversation://3ba968eb-45ed-4718-8240-40ae5b131c28`・版 `r1 / fc5c80e4... + WP-1..6 + WP-7-fix`） |
| `REQ-07` | 3 ペイン統合 Web ワークベンチ UI（① Bot Chat & Team Room / ② Kanban Task Board / ③ Persona & Growth Timeline） | `D-901, D-918, D-919` | `今回実装` | 配信 HTML/JS 3 ペイン構造・XSS エスケープ・全 UI アセット/配信文字列 `https?://` ゼロ検査＋一気通貫シナリオ実観測 | `E1, E2, E3` | `WP-5, WP-6, WP-7` | `implemented` | `55_verification_evidence.md:"WP7-RETEST-STEP2-543"`, `"WP7-RETEST-STEP3-E2"`, `"WP7-STEP4-E3-STRUCT"` | `pass`（`fm-dev-acceptance` `conversation://3ba968eb-45ed-4718-8240-40ae5b131c28`・版 `r1 / fc5c80e4... + WP-1..6 + WP-7-fix`） |
| `REQ-08` | 既存全機能非回帰（76 ファイル 470 件）・モード A 100% 互換・7 プロバイダキャッシュ維持・`E3-1`〜`E3-5` 純粋性・単体 AOT 3 `.exe` ＆ `dart run` 両対応完結 | `D-901, D-905, D-915, D-916, D-919, D-920` | `今回実装` | `dart analyze` 0 件・全 4 パッケージ `dart test`・`E3-1`〜`E3-5`（特に `E3-4`）・AOT 3 `.exe` SDK 除外起動＆`dart run` 起動確認 | `E1, E2, E3` | `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7, WP-7-fix` | `implemented` | `55_verification_evidence.md:"WP7-RETEST-STEP1-SHA256"`, `"WP7-RETEST-STEP2-543"`, `"WP7-RETEST-STEP3-E2"`, `"WP7-STEP4-E3-STRUCT"` | `pass`（`fm-dev-acceptance` `conversation://3ba968eb-45ed-4718-8240-40ae5b131c28`・版 `r1 / fc5c80e4... + WP-1..6 + WP-7-fix`） |

## 復元用履歴（計画工程 `PT-01`〜`PT-09` 完了記録）

```text
PT-01 / 要望・利用場面・要求＆受入条件の策定（10_claim.md, 20_app_requirement.md, 30_requirement.md / REQ-01〜REQ-08）:
担当 / 実行参照 / 対象版: fm-dev-requirement / conversation://5d768d81-238a-4d5d-93e4-e948c9291927 / commit 90e64b458d1318ff2e45654059387f6f2d6e9e1f + Phase 1〜3 完了ツリー
結果 / 証跡への参照: done（REQ-01〜REQ-08 全 8 件を今回実装として一意確定、後続移管 0 件、区分 B = 0 件） / 10_claim.md, 20_app_requirement.md, 30_requirement.md
未了・次の引き渡し: なし（PT-03, PT-04 へ引き渡し完了）

PT-02 / 技術・環境実測調査（Pure-Wire E3-4 制約・Phase 1〜3 実 IF 差分・外部 .jj 配線・二階層 QuotaLedger 境界・jj 0.47.1 revert 2段階ステージング実測）:
担当 / 実行参照 / 対象版: fm-dev-cheatsheet / conversation://0fb85ac5-b1cd-4726-ada7-7f4c4fa74c68 / commit 90e64b458d1318ff2e45654059387f6f2d6e9e1f + Phase 1〜3 完了ツリー
結果 / 証跡への参照: done（Q1〜Q5 実コード＆実機 jj 0.47.1 実測確認完了、一時領域清掃済み） / docs/cheatsheet/bot_kanban_workbench_boundaries.md, docs/cheatsheet/index.md
未了・次の引き渡し: なし（PT-04, PT-05 へ引き渡し完了）

PT-03 / 受入条件に対する検証可能性・試験方法の点検と観測アンカー補強（30_requirement.md / REQ-01〜REQ-08）:
担当 / 実行参照 / 対象版: fm-dev-tester / conversation://0b20a16e-237a-4b37-8163-73e039acd3c2 / commit 90e64b458d1318ff2e45654059387f6f2d6e9e1f + Phase 1〜3 完了ツリー
結果 / 証跡への参照: done（ベースライン dart analyze 0 件＆カンバン/純粋性 20 件 pass、単一コマンド HTTP サーバー起動終了 smoke 成功、TA-P4-01〜TA-P4-06 補強、EX = 0 件） / 30_requirement.md
未了・次の引き渡し: なし（PT-04, PT-05 へ引き渡し完了）

PT-04 / アーキテクチャ・IF・状態遷移・失効境界の仕様策定（40_specification.md, 42_spec_*.md 3 本 / D-901〜D-920）:
担当 / 実行参照 / 対象版: fm-dev-architect / conversation://3b2c5b0d-686c-45e8-ad7d-8a0d4c6e7036 / commit 90e64b458d1318ff2e45654059387f6f2d6e9e1f + Phase 1〜3 完了ツリー
結果 / 証跡への参照: done（D-901〜D-920 全 20 件一意定義、未解決事項 0 件） / 40_specification.md, 42_spec_board_sod_and_budget.md, 42_spec_persona_syscalls_and_acp.md, 42_spec_pure_wire_workbench_app.md
未了・次の引き渡し: なし（PT-05, PT-06 へ引き渡し完了）

PT-05 / ワークパッケージ分解・依存順序・並列編集境界の策定（41_work_packages.md / WP-1〜WP-7）:
担当 / 実行参照 / 対象版: fm-dev-taskplanner / conversation://84cbb9f5-54d3-4a27-b323-0e06e0c35196 / commit 90e64b458d1318ff2e45654059387f6f2d6e9e1f + Phase 1〜3 完了ツリー
結果 / 証跡への参照: done（WP-1〜WP-7 分解、WP-1..4 ∩ WP-5 = ∅ 証明、TA-P4-01〜TA-P4-06 ガード組込） / 41_work_packages.md
未了・次の引き渡し: なし（PT-06 へ引き渡し完了）

PT-06 / 初回独立計画レビュー（50_review_notes.md / 計画 r1 初回版）:
担当 / 実行参照 / 対象版: fm-dev-reviewer / conversation://7df6e548-9d06-4b5c-a9c7-55f0d417beb6 / commit 90e64b458d1318ff2e45654059387f6f2d6e9e1f + Phase 1〜3 完了ツリー
結果 / 証跡への参照: done（Critical: 0, Must-fix: 5 [RV-001〜RV-005], Suggest: 2 [RV-006〜RV-007]） / 50_review_notes.md (§1, §2, §4)
未了・次の引き渡し: Must-fix 5 件の限定改訂を PT-07, PT-08 へ引き渡し

PT-07 / Must-fix（RV-001〜RV-005）に対する設計仕様書の限定改訂（40_specification.md, 42_spec_*.md 3 本）:
担当 / 実行参照 / 対象版: fm-dev-architect / conversation://3b2c5b0d-686c-45e8-ad7d-8a0d4c6e7036 / commit 90e64b458d1318ff2e45654059387f6f2d6e9e1f + Phase 1〜3 完了ツリー
結果 / 証跡への参照: done（pcb.dart updateQuota & ポスト Run 予算検査、process_syscalls.dart Ring 3 除外、パス限定 jj commit、snapshot/editCard 互換維持、BoardEventBus ACP 自動結線＆モード A 双方向同期反映） / 40_specification.md, 42_spec_board_sod_and_budget.md, 42_spec_persona_syscalls_and_acp.md, 42_spec_pure_wire_workbench_app.md
未了・次の引き渡し: PT-09 差分再レビューへ引き渡し完了

PT-08 / Must-fix（RV-001〜RV-005）に伴う作業計画の限定改訂（41_work_packages.md / WP-1〜WP-6）:
担当 / 実行参照 / 対象版: fm-dev-taskplanner / conversation://84cbb9f5-54d3-4a27-b323-0e06e0c35196 / commit 90e64b458d1318ff2e45654059387f6f2d6e9e1f + Phase 1〜3 完了ツリー
結果 / 証跡への参照: done（WP-1 pcb.dart、WP-2 skill_telemetry_updater.dart パス限定コミット＆card.md 無傷検証、WP-3 ポスト Run 予算検査、WP-4 process_syscalls.dart、WP-5 snapshot/editCard、WP-6 自動起動セッション ACP 結線＆モード A 同期反映、WP-1..4 ∩ WP-5 = ∅ 維持確認） / 41_work_packages.md
未了・次の引き渡し: PT-09 差分再レビューへ引き渡し完了

PT-09 / 差分再レビュー（RV-001〜RV-005 解消確認・60_review_packet.md & env_manifest.md 独立照合 / 50_review_notes.md）:
担当 / 実行参照 / 対象版: fm-dev-reviewer / conversation://7df6e548-9d06-4b5c-a9c7-55f0d417beb6 / commit 90e64b458d1318ff2e45654059387f6f2d6e9e1f + Phase 1〜3 完了ツリー + env_manifest.md (r1)
結果 / 証跡への参照: done（RV-001〜RV-005 全 5 件解消確認、残存 Critical: 0 / Must-fix: 0 / 新規: 0、Suggest: 2 見送り記録保持、env_manifest.md 全 SHA-256 バイト一致確認 → ready 判定） / 50_review_notes.md, env_manifest.md, 60_review_packet.md
未了・次の引き渡し: 計画 r1 ready として利用者（および次工程 fm-dev-implement）へ返却
```

## 復元用履歴（実装・検証・受け入れ・完了処理 `WP-1`〜`REL-01` 完了記録）

```text
WP-1 / Ring 0 agent_kernel 純粋契約・BoardStateMachine・VFS 例外 ACL・uncachedPromptTokens 保存則（REQ-01, REQ-02, REQ-03, REQ-08 / D-901, D-902, D-904, D-906〜D-908）:
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://bad6399c-04d1-4615-af65-57458193f7a5 / HEAD fc5c80e4ff8ef30200560c0beb1e997eaecb5e90 + WP-1 差分（WP-5 と共有作業ツリー並列）
結果 / 証跡への参照: done（packages/agent_kernel/ 9 ファイル、dart analyze 0 件、agent_kernel/test 140/140 pass、E3 5/5 pass） / packages/agent_kernel/lib/src/board_card.dart, packages/agent_kernel/test/{board_card_and_state_machine,vfs_board_acl_exception,quota_uncached_tokens}_test.dart
未了・次の引き渡し: なし（WP-2 へ引き渡し完了）

WP-5 / Pure-Wire 統合 HTTP/WS サーバー・マルチセッションブリッジ・3 ペイン Web UI（REQ-06, REQ-07, REQ-08 / D-901, D-915〜D-919）:
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://71377937-d2c9-4c85-96f3-14bac8f60396 / HEAD fc5c80e4ff8ef30200560c0beb1e997eaecb5e90 + WP-5 差分（WP-1 と共有作業ツリー並列、∩ = ∅）
結果 / 証跡への参照: done（packages/agent_acp/lib/src/kanban/* ＋テスト 2 本の計 8 ファイル、dart analyze packages/agent_acp 0 件、カンバン 3 テスト 21/21 pass、E3 5/5 pass） / packages/agent_acp/lib/src/kanban/kanban_{cli_runner,acp_bridge,server,ui_assets,ui_styles,ui_script}.dart, packages/agent_acp/test/kanban_workbench_{server,ui}_test.dart
未了・次の引き渡し: なし（統合担当 WP-6 へ引き渡し完了）

WP-2 / agent_drivers 永続 BoardCardStore・JjDriver カード WS 配線・LlmRouter uncachedPromptTokens・GrowthRevertDriver・SharedSkillPromoter（REQ-01, REQ-03〜REQ-05, REQ-08 / D-901, D-903, D-905, D-907, D-911, D-913）:
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://1a1492b2-60be-4136-b1e2-11ab59226ee3 / HEAD fc5c80e4... + WP-1, WP-5, WP-2 差分
結果 / 証跡への参照: done（packages/agent_drivers/ 14 ファイル、dart analyze 0 件、agent_drivers/test 194/194 pass、E3 5/5 pass） / packages/agent_drivers/lib/src/board/*, packages/agent_drivers/lib/src/skills/{growth_revert_driver,shared_skill_promoter,skill_telemetry_updater}.dart, packages/agent_drivers/test/{board_card_store,growth_revert_and_promote_driver}_test.dart
未了・次の引き渡し: なし（WP-3 へ引き渡し完了）

WP-3 / agent_runtime Part A 共有ボード管理・再起動突合・VFS ACL・職務分掌記録・CardBudget 基盤（REQ-01, REQ-02, REQ-03, REQ-08 / D-901, D-904〜D-908）:
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://1f48e917-732f-4ab5-9b01-ef0d81ecaebe / HEAD fc5c80e4... + WP-1〜WP-3, WP-5 差分
結果 / 証跡への参照: done（packages/agent_runtime/ Part A 7 ファイル、dart analyze 0 件、agent_runtime/test 115/115 pass、E3 5/5 pass） / packages/agent_runtime/lib/src/board_coordinator.dart, packages/agent_runtime/test/{board_persistence_and_restore,segregation_of_duties}_test.dart
未了・次の引き渡し: なし（WP-4 へ引き渡し完了）

WP-4 / agent_runtime Part B ペルソナ連携 3 Syscall・相談ミニバケット・BoardEventBus・スキル成熟度結線（REQ-02〜REQ-05, REQ-08 / D-901, D-906, D-908〜D-911, D-913, D-914）:
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://2f9a86c7-1f3b-44e6-8364-2d30ef21245c / HEAD fc5c80e4... + WP-1〜WP-5 差分
結果 / 証跡への参照: done（packages/agent_runtime/ Part B 11 ファイル、dart analyze 0 件、agent_runtime/test 123/123 pass、E3 5/5 pass） / packages/agent_runtime/lib/src/persona_board_syscalls.dart, packages/agent_runtime/test/{two_tier_quota_and_uncached_tokens,persona_syscalls_and_event_bus}_test.dart
未了・次の引き渡し: なし（統合担当 WP-6 へ引き渡し完了）

WP-6 / agent_acp デーモン RPC 拡張・ストリーム識別属性・Pure-Wire×実デーモン結合・E3-4 拡張・単体 AOT 3 .exe 先行再ビルド（REQ-01, REQ-02, REQ-04〜REQ-08 / D-901, D-905, D-906, D-909, D-910, D-912〜D-914, D-919, D-920）:
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://c8acc5b0-8384-44df-8b3d-59d6db2c623e / HEAD fc5c80e4... + WP-1〜WP-6 差分
結果 / 証跡への参照: done（agent_acp RPC/EventMapper/E3-4・retrospective_runner.dart 並行発散防止修正・新規 2 テスト、全 4 pkg 89 ファイル 541/541 pass、dart analyze 0 件、3 .exe 再ビルド SHA-256 照合済み） / packages/agent_acp/lib/src/{acp_server,acp_event_mapper}.dart, packages/agent_acp/test/{acp_workbench_rpc,kanban_bot_workbench_e2e}_test.dart
未了・次の引き渡し: なし（WP-7 独立検証へ引き渡し完了）

WP-7（初回）/ 最終独立総合検証（REQ-01〜REQ-08 / D-901〜D-920）:
担当 / 実行参照 / 対象版: fm-dev-tester / conversation://df1915db-26f9-4078-862d-2496f1e9601a / HEAD fc5c80e4... + WP-1〜WP-6 差分
結果 / 証跡への参照: done（89 ファイル 541/541 pass、stage3 8/8 pass、E2-1 一致、実機 E2 観測にて Must-fix 2 件 [WP7-MF-01, WP7-MF-02] 検出、.planworks/ 清掃済み） / 55_verification_evidence.md:"WP7-DEFECTS-MF"
未了・次の引き渡し: WP7-MF-01 / WP7-MF-02 の局所修正を WP-7-fix へ引き渡し

WP-7-fix / WP7-MF-01（stale card WS 回復）＆ WP7-MF-02（card:* 隔離 jjWorkspaceName バインド）局所修正・回帰テスト追加・3 .exe 再ビルド（REQ-01, REQ-05, REQ-08 / D-905, D-912）:
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://3a97ca87-e4b7-4577-9ca0-03ce5eeff3a0 / HEAD fc5c80e4... + WP-1〜WP-6 + WP-7-fix 差分
結果 / 証跡への参照: done（jj_driver.dart, kernel_bootstrap.dart, actor_session_manager.dart, board_coordinator.dart 修正＋回帰テスト 2 件追加、影響 3 pkg 403/403 pass、dart analyze 0 件、3 .exe 再ビルド SHA-256 照合済み） / packages/agent_drivers/lib/src/jj/jj_driver.dart, packages/agent_runtime/lib/src/board_coordinator.dart
未了・次の引き渡し: なし（WP-7-retest へ引き渡し完了）

WP-7-retest / 差分独立再検証（REQ-01〜REQ-08 / D-901〜D-920）:
担当 / 実行参照 / 対象版: fm-dev-tester / conversation://df1915db-26f9-4078-862d-2496f1e9601a / HEAD fc5c80e4... + WP-1〜WP-6 + WP-7-fix 差分
結果 / 証跡への参照: done（3 .exe 再ビルド＆SHA-256 一致、dart analyze 0 件、stage3 8/8 pass、全 4 pkg 89 ファイル 543/543 pass [0 fail / 0 skip]、形態 A dart run ＆ 形態 B .exe SDK 除外 PATH 双方で E2-1〜E2-3 全厳格一致、WP7-MF-01/WP7-MF-02 解消確認、残存 Must-fix 0 件、.planworks/ 清掃済み） / 55_verification_evidence.md:"WP7-RETEST-FINAL", "WP7-RETEST-STEP1-SHA256", "WP7-RETEST-STEP2-543", "WP7-RETEST-STEP3-E2"
未了・次の引き渡し: なし（独立受け入れ ACC-01 へ引き渡し完了）

ACC-01 / 最終独立受け入れ判定（REQ-01〜REQ-08 全 8 件）:
担当 / 実行参照 / 対象版: fm-dev-acceptance / conversation://3ba968eb-45ed-4718-8240-40ae5b131c28 / HEAD fc5c80e4... + WP-1〜WP-6 + WP-7-fix（完全 read-only）
結果 / 証跡への参照: pass（REQ-01〜REQ-08 全 8 件 pass、Critical: 0 / Must-fix: 0 / Suggest: 1 [ACC-SG-01]、対象版・3 .exe SHA-256・計画 12 文書・89 テストファイル・ID 一意性すべて独立照合一致、独立 19 ファイル 116 テスト pass） / 55_verification_evidence.md:"WP7-RETEST-FINAL"
未了・次の引き渡し: 完了処理 REL-01（ACC-SG-01 env_manifest.md 更新含む）へ引き渡し完了

REL-01 / 完了処理・現行文書反映・引き渡し整備（env_manifest.md, README.md, docs/cheatsheet/）:
担当 / 実行参照 / 対象版: fm-dev-release / conversation://5b379e45-de50-4f8d-bad6-401e8273825e / HEAD fc5c80e4... + WP-1〜WP-6 + WP-7-fix + REL-01 文書更新（コード・テスト・3 .exe 未改変）
結果 / 証跡への参照: done（env_manifest.md [ACC-SG-01 解消]・README.md・docs/cheatsheet/{bot_kanban_workbench_boundaries,acp_protocol,index}.md 更新、.planworks/ 不在・3 .exe SHA-256 ＆計画文書不変照合完了、git commit/push 未実施） / env_manifest.md, README.md, docs/cheatsheet/bot_kanban_workbench_boundaries.md, docs/cheatsheet/acp_protocol.md
未了・次の引き渡し: なし（プロジェクト全工程完了・利用者へ返却）
```
