# 進捗正本（`90_status.md`）— Ring 1 `agent_decision` ＆ マルチプロバイダ Decisions ドライバ導入計画

```text
tier: Full
state: done
worklog: disabled
```

- 計画ディレクトリ: `docs/plan_20261226_ring1_decision/`
- 基準ソース版: `git HEAD 41491cc`（`41491ccb16167c4d6752b54142f1d7b09581ca21`、計画開始時点の作業ツリークリーン）
- 参照元資料: `docs/service_architect.md`、`docs/architect.md`、`docs/plan_20261226_ring1_nextgen_services/`（`01`〜`03`）、`docs/cheatsheet/llm_providers_extended.md`、`docs/cheatsheet/llm_vision_multimodal.md`
- 計画モード / 指摘対応モード: `通常`（`Critical` / `Must-fix` のみ修正対象、`Suggest` は `50_review_notes.md` に記録して見送り）
- 使用サブエージェントモデル: `inherit`（leader と同一モデル）
- 環境宣言: `docs/plan_20261226_ring1_decision/env_manifest.md`

---

## 現在の進行

| 項目 | 内容 |
| --- | --- |
| 現在の工程 / 担当 | `implement`（完了・返却済み） / `Lv.2 implement leader`（トップ agent 兼任） |
| 担当 leader の実行参照 | 会話 `6300260b-fca1-4e87-ad2d-0b820c1976e8` |
| 呼び出し元 / 返却先 | `Lv.1 process`（トップ agent 兼任） / 利用者 |
| 工程の結果 | **`complete`**（`REQ-01`〜`REQ-09` 全 9 件について独立受け入れ `fm-dev-acceptance`［`35efe335-9b7a-4453-94d8-89e60167ac05`］が `pass` 判定、`EX: 0`, `Critical/Must-fix/Suggest: 0`、As-Built 現行 5 文書同期 `WP-5B` 完了） |
| 採用計画 | 初回計画版 `r1`（`ready` — 基準ソース版 `git HEAD 41491cc`［`41491ccb16167c4d6752b54142f1d7b09581ca21`］、保存資料 `docs/plan_20261226_ring1_decision/` 一式、独立再レビュー `PT-05b` 承認済み） |
| 改訂案 | なし |
| 再計画要求 | なし |
| 現在の作業 / 次の作業 | 全工程完了（稼働中・未回収の子 agent 0 件、完了済み作業はすべて「完了履歴」へ移動済み） / 完了報告および成果・証跡を利用者へ返却して終了 |
| 保留理由 / 再開条件 | なし |
| 反復累積カウント | REQ ごとの差し戻し・確認再実行: `REQ-07 = 1/3`（その他 `0/3`、上限: 各 REQ 累積 3 回）。ゴール全体の再計画 `RP`: `0/2`（上限: 累積 2 回） |

---

## 利用者合意済みの前提・スコープ制約

- **区分・保存先**: `Full`（`worklog: disabled`）、技術調査は `docs/cheatsheet/llm_decisions_api.md`（および `index.md` / `link.md`）へ記録。
- **対象プロバイダ方針**: 新規プロバイダ ID（`typesafe` 等）は追加せず、現在実装済みの 7 プロバイダ（`local-ollama`, `ollama-cloud`, `openrouter`, `openai`, `gemini`, `openai-compat`, `nous-portal`）が提供する Decisions 系 API を利用可能にする。TypeSafe Jev / Cloudflare Clef / vLLM 等を `openai-compat` でどこまで吸収できるかを `PT-01a` で精査し仕様へ反映する。
- **マルチモーダル範囲**: 音声入力はフォーマット・尺・スロット排他制約があり用途が限定されるため**対象外（後続移管）**とし、今回は**テキスト＋画像（PNG / JPEG / WebP）のみ**を対象とする。
- **基本設計制約**:
  - VFS パス（や `io_spill`、`jj diff`、画像参照等）を渡してドライバ側で直接読み取り評価する「コンテキスト無汚染の高速選別・スコアリング」を主軸とする。
  - システム共通の Decision モデルを `.agent_os/models.json` で指定できるようにする。
  - モデル未指定時（オプション未使用時）は `ServiceSessionContribution.empty` 等により Segment 0 トークン増分 `0 tok`・空振りゼロ・システム全体への悪影響ゼロを保証する。
  - Ring 0（`packages/agent_kernel/`）変更 0 行・コア固定 43 syscall 不変を維持する。

---

## 解決済み判断事項（`B-1`〜`B-5`・利用者合意確定）

技術調査 `A-1`・`A-2` は `PT-01a`（[docs/cheatsheet/llm_decisions_api.md](../cheatsheet/llm_decisions_api.md)）で解消済み。利用者回答により以下 5 点が確定した：

- `B-1`（段階範囲）: **案 2 採用** — 本プラン内で `DecisionDriver` ＋ エージェント向け `agent_decision` サービスに加え、**`Conference` 発言者ゲートおよび `Growth` 内省トリアージの OS 内部配線も同時実装**する（`E3-6` Ring 1 サービス間相互 import `0` 件［42 順序対］および Ring 0 差分 `0` 行を厳守するため、`agent_runtime` / `ServiceHostRuntime` のオプショナル評価ポート経由で疎結合に結線し、未設定・障害時は既存フローへ Fail-Open フォールバックさせる）。
- `B-2`（`models.json` スキーマ）: **案 1 採用** — トップレベル `"decision"` で短縮文字列（`"local-ollama/d3:4b"`）と詳細オブジェクト（`enable`?, `model`, `baseUrl`?, `apiKeyEnv`?, `wireFormat`?: `auto`|`systemone`|`openai_decisions`, `maxQuestionsPerCall`?, `maxConcurrency`?）の両対応とする（生 API キー直書き禁止）。
- `B-3`（公開コマンド・Tier・許可範囲）: **案 1 採用** — `discoverable`（`direct: 0`）で `evaluate`＋`rank` の 2 コマンド構成とし、Ring 2 ＋ 非 `WebResearcher` Ring 3（`Explorer`/`WorkspaceWorker`/`ConflictResolver`）＋ `chat:group`/`conference:*` ＋ `consult:*` で無承認 Read-Only 許可（`WebResearcher`, `Bootstrap`, `Retrospective`, `MemoryConsolidate` は遮断）。
- `B-4`（起動プロファイル・診断範囲）: **案 1 採用** — `full`（7 サービス）と `coding`（5 サービス）の双方に既定組込（`core` 0 維持・未設定時 `0 tok`）、3 バイナリ＋`context inspect` で `--enable/disable-service decision` 対応、`context inspect`＋`serviceStatus.decision`＋`decision.*` EventBus＋読み取り専用 `_fm_agent_os/decision/status` 1 RPC（フル構成 65 RPC）のみ実装（CLI `/decision`・Web UI パネルは対象外）。
- `B-5`（必須検証範囲）: **案 1 採用** — ローカル `HttpServer` モック全プロバイダ Wire・画像・ACL・未設定 `0 tok`・OS 内部配線（有効時＆Fail-Open 時）検証 ＋ 14 pkg `mise run check` ＋ Ring 0 diff 0 行＆`E3-1`〜`E3-7`（42 順序対）＋ 3 `.exe` クリーン `PATH` 観測で `E1`/`E2`/`E3` 完結（`EX` なし）。

---

## 実装工程の作業追跡

（実装工程の未了作業はありません。完了した全作業 `WP-1A`〜`WP-5B` および独立受け入れ判定は下記の「完了履歴」へ移動済みです。）

---

## REQ の実装・受け入れ

| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |
| --- | --- | --- | :---: | --- | :---: | --- | :---: | --- | --- |
| `REQ-01` | マルチプロバイダ `DecisionDriver` 基盤と 6 プロバイダ Wire 変換（`openai-compat` 2 方言吸収）・`nous-portal` 0 HTTP Fail-Fast（`recoverable: false`）・静止画/チャンク単位 Queue/Redactor/SSRF 統合 | `D-3002, D-3003, D-3004, D-3005` | `今回実装` | ローカル `HttpServer` モックによる全 6 プロバイダ（＋両方言）テキスト・画像 Wire 往復、`nous-portal` 拒否、SSRF/秘密マスク/Queue 単体・結合テスト＋実装照合 | `E1`, `E3` | `WP-1A, WP-1B, WP-5A` | `implemented` | `packages/agent_drivers/test/decision_driver_multi_provider_test.dart:"Multi-provider DecisionDriver wire codecs"`, `packages/agent_drivers/lib/src/decision/decision_models.dart:"sealed class DecisionAnswer"`, `WP-1B`/`WP-5A` (`agent_drivers` +412・全 14 pkg 1,492 テスト合格) | `pass`（`fm-dev-acceptance` / `35efe335-9b7a-4453-94d8-89e60167ac05`, 採用版 `r1`） |
| `REQ-02` | `.agent_os/models.json` トップレベル `"decision"`（短縮文字列＋詳細オブジェクト両対応・4 段階解決・`"providers"` 省略対応・生キー拒否・`openai-compat` 独立共存）とチャット非対応 Decision 専用ファミリ一覧除外（兼務 `gpt-6-luna` 維持） | `D-3001, D-3002` | `今回実装` | `ModelsConfig` パース・優先順・生キー拒否・独立共存テスト、および `ModelCatalogService`/`ModelFamilyCatalog` 除外＆`gpt-6-luna` 維持テスト＋実装照合 | `E1`, `E3` | `WP-1A, WP-5A` | `implemented` | `packages/agent_drivers/lib/src/llm/models_config.dart:"RAW_API_KEY_FORBIDDEN_IN_MODELS_JSON"`, `packages/agent_drivers/lib/src/llm/model_family_catalog.dart:"static bool isExcludedDecisionOnlyFamily(String modelId)"`, `packages/agent_drivers/test/decision_models_config_and_catalog_test.dart:"ModelFamilyCatalog & ModelCatalogService Decision non-pollution [D-3002]"` | `pass`（`fm-dev-acceptance` / `35efe335-9b7a-4453-94d8-89e60167ac05`, 採用版 `r1`） |
| `REQ-03` | 新規 Ring 1 `packages/agent_decision`（`serviceId: 'decision'`）と未設定・資格情報欠落時 `0 tok`/0 HTTP/空振りゼロ保証＆実行時到達不能 `recoverable: true` ソフトフォールバック | `D-3006, D-3007, D-3011` | `今回実装` | 未設定/無効/キー欠落時の `context inspect` `0 tok`・非露出・直接呼出 `EPERM` テスト、設定有効時公開テスト、到達不能時フォールバック `hint` テスト＋実装照合 | `E1`, `E2`, `E3` | `WP-2A, WP-3A, WP-4A, WP-5A` | `implemented` | `packages/agent_decision/lib/src/decision_system_service.dart:"final class DecisionSystemService"`, `packages/agent_decision/test/decision_service_evaluate_and_rank_test.dart:"unconfigured models.json returns empty contribution, 0 tok in context inspect"`, `packages/agent_acp/test/decision_service_integration_test.dart:"DecisionSystemService ACP integration"` | `pass`（`fm-dev-acceptance` / `35efe335-9b7a-4453-94d8-89e60167ac05`, 採用版 `r1`） |
| `REQ-04` | コンテキスト無汚染の参照渡しバルク選別・多問 Rubric 採点（`discoverable` 2 コマンド `evaluate` / `rank`：VFS パス/`glob`・自セッション `io_spill`・`jj diff`・VFS 画像/`mediaId`）と自由記述テキスト 0 文字応答 | `D-3005, D-3007, D-3008` | `今回実装` | `evaluate`/`rank` 全参照種別・EXIF 除去・`topK`/`minScore` 決定論ソート・自由文 0 文字検疫・質問チャンク分割＆部分失敗 Fail-Closed テスト＋実装照合 | `E1`, `E3` | `WP-1B, WP-3A, WP-5A` | `implemented` | `packages/agent_decision/lib/src/resolvers/own_session_io_spill_reader.dart:"final class OwnSessionIoSpillReader"`, `packages/agent_decision/test/decision_service_evaluate_and_rank_test.dart:"unconfigured models.json returns empty contribution, 0 tok in context inspect"`, `packages/agent_decision/test/decision_security_acl_and_quota_test.dart:"Mode C reads own-session io_spill from botHome (not external repo)"` | `pass`（`fm-dev-acceptance` / `35efe335-9b7a-4453-94d8-89e60167ac05`, 採用版 `r1`） |
| `REQ-05` | VFS Path ACL（`checkProtected: true`・`deniedSubpaths`）・自セッション `io_spill`/`mediaId` 厳格隔離・許可 Ring/セッション境界（Ring 2 + 非 `WebResearcher` Ring 3 + `chat:group`/`conference:*` + `consult:*`）・`QuotaLedger`（`recordActualPromptTokensAnchor` 非更新）＆監査統合 | `D-3008, D-3009, D-3010` | `今回実装` | 保護パス/`deniedSubpaths`/symlink/他セッション `io_spill`・`mediaId` 拒否、許可/遮断 Ring・セッションマトリクス、子 Quota 精算＆アンカー非変更、監査帰属テスト＋実装照合 | `E1`, `E3` | `WP-2A, WP-3A, WP-4A, WP-5A` | `implemented` | `packages/agent_runtime/lib/src/services/service_registry.dart:"deriveAttenuatedChildServiceCapabilities"`, `packages/agent_decision/test/decision_security_acl_and_quota_test.dart:"Mode C reads own-session io_spill from botHome (not external repo)"`, `packages/agent_acp/test/decision_service_integration_test.dart:"DecisionSystemService ACP integration"` | `pass`（`fm-dev-acceptance` / `35efe335-9b7a-4453-94d8-89e60167ac05`, 採用版 `r1`） |
| `REQ-06` | 起動プロファイル（`full` 7 / `coding` 5 / `core` 0）・3 バイナリ `--enable/disable-service decision`・ゼロ HTTP `context inspect`・`serviceStatus.decision`・`decision.*` EventBus・読取専用 `_fm_agent_os/decision/status` RPC（フル 65 RPC）連携 | `D-3011, D-3015` | `今回実装` | プロファイル・`context inspect`・Status/EventBus/`_fm_agent_os/decision/status`（65 RPC・非マウント `-32601`）・Workbench フラグ転送テスト＋3 `.exe` 実観測 | `E1`, `E2` | `WP-1A, WP-2A, WP-3A, WP-4A, WP-4C, WP-5A` | `implemented` | `packages/agent_acp/lib/src/server/service_profile_resolver.dart:"full (all 7)"`, `packages/agent_workbench/lib/src/kanban_cli_runner.dart:"'decision'"`, `packages/agent_acp/test/decision_service_integration_test.dart:"DecisionSystemService ACP integration"`, `WP-5A`＆独立受け入れ クリーン `PATH` 3 `.exe` `E2` 実観測（4a〜4d 全合格） | `pass`（`fm-dev-acceptance` / `35efe335-9b7a-4453-94d8-89e60167ac05`, 採用版 `r1`） |
| `REQ-07` | Ring 0 差分 0 行・コア固定 43 syscall・14 pkg `E3-1`〜`E3-7`（7 Ring 1 = 42 順序対）拡張・3 AOT `.exe` 再ビルド＆SDK 除外クリーン `PATH` 検証 | `D-3016` | `今回実装` | `git diff 41491cc -- packages/agent_kernel/` 空確認、`stage3_architecture_and_purity_test`、`mise run build/check`、クリーン `PATH` 3 `.exe` 実起動観測 | `E1`, `E2`, `E3` | `WP-2A, WP-4B, WP-5A` | `implemented` | `packages/agent_acp/test/stage3_architecture_and_purity_test.dart:"Must check all 42 ordered pairs across 7 Ring 1 packages ([D-3016])"`, `docs/plan_20261226_ring1_decision/env_manifest.md:"A9FEDA8B19484BE49D1D2655B6FE81AE9DBD21075DD2BC738F49602D28CF342E"`, `WP-5A`＆独立受け入れ (`stage3_*` 10/10・全 14 pkg 1,492 テスト合格・Ring 0 diff 0 行・239 テストファイル) | `pass`（`fm-dev-acceptance` / `35efe335-9b7a-4453-94d8-89e60167ac05`, 採用版 `r1`） |
| `REQ-08` | As-Built 現行 5 文書（`docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md`）同期 | `D-3016` | `今回実装` | 更新された現行 5 文書と実装コード・cheatsheet・CLI `--help`・テスト結果との突合確認 | `E3` | `WP-5B` | `implemented` | `docs/service_architect.md:"14 パッケージ構成・239 テストファイル"`, `docs/architect.md:"全 **42** 順序対を自動検査"`, `docs/ref_kernel.md:"_fm_agent_os/decision/status"`, `docs/ref_cli.md:"--- Mounted Services (7) ---"`, `docs/ref_app.md:"全 **7** Ring 1 サービス"` | `pass`（`fm-dev-acceptance` / `35efe335-9b7a-4453-94d8-89e60167ac05`, 採用版 `r1`） |
| `REQ-09` | OS 内部疎結合配線（`ServiceHostRuntime` 評価ポート・`Conference` `brainstorm` ラウンドロビン発言者意図ゲート・`Growth` 事後内省トリアージ［明示 `reflect`／ロールバック／`suspectTentativeSkills`／`card_rework` 強制バイパス］）と未設定 0 HTTP ＆障害時完全 Fail-Open フォールバック | `D-3012, D-3013, D-3014` | `今回実装` | `agent_conference` 発言者ゲート＆非介入（`@mention`/`delphi`/`debate`）テスト、`agent_growth` トリアージ＆強制バイパステスト、未設定 0 HTTP＆障害時 Fail-Open テスト、`E3-6` 相互 import 0 件確認 | `E1`, `E3` | `WP-2A, WP-3A, WP-3B, WP-3C, WP-4A, WP-4B, WP-5A` | `implemented` | `packages/agent_runtime/lib/src/services/decision_evaluation_port.dart:"abstract interface class RuntimeDecisionEvaluationPort"`, `packages/agent_conference/test/conference_convene_and_service_test.dart:"Brainstorm round-robin Decision intent gate & Fail-Open ([D-3012], [D-3013])"`, `packages/agent_growth/test/growth_system_service_test.dart:"retrospective triage via RuntimeDecisionEvaluationPort ([D-3012], [D-3014])"`, `packages/agent_acp/test/decision_service_integration_test.dart:"internal RuntimeDecisionEvaluationPort wires Conference brainstorm gate"` | `pass`（`fm-dev-acceptance` / `35efe335-9b7a-4453-94d8-89e60167ac05`, 採用版 `r1`） |

---

## 完了履歴

| 履歴ID | 対象（作業 / 参照REQ・WP / 文書） | 対象版 | 担当役・実行参照 | 結果 / 証跡への参照 | 未了・次の引き渡し |
| --- | --- | --- | --- | --- | --- |
| `PT-01a` | 既存プロバイダ別 Decisions API 仕様・画像 Wire・`openai-compat` 吸収範囲・現行コード干渉調査（`docs/cheatsheet/{llm_decisions_api,index,link}.md`） | `git HEAD 41491cc` | `fm-dev-cheatsheet` / `166bf1cc-1e7a-4bde-afeb-8e6f361ea08b` | `done`: `docs/cheatsheet/llm_decisions_api.md:"## 2. プロバイダ別 Decisions API 仕様比較"`、`docs/cheatsheet/link.md:"## 10. LLM Decisions / System One API"`（正規一次 URL 13 件、`A-1`/`A-2` 解消） | 未了なし → `PT-01c`, `PT-02` へ引き渡し |
| `PT-01b` | 現行 Ring 1 / `models.json` / 画像 Blob 実装 E3 照合と `10_claim.md`・`20_app_requirement.md`・`30_requirement.md` 初稿作成・`B-1`〜`B-5` 抽出 | `git HEAD 41491cc` | `fm-dev-requirement` / `2e4621f5-9217-41b7-88f2-2b5fd79acf2f` | `done`: `10`/`20`/`30` 初稿作成・判断事項 `B-1`〜`B-5` 整理 | 利用者確認（`ask_question`）を経て `PT-01c` へ引き渡し |
| `PT-01c` | 利用者判断 `B-1`〜`B-5`（`B-1: 案2` `Conference`/`Growth` OS 内部配線含む）および `PT-01a` 知見の確定反映（`10_claim.md`, `20_app_requirement.md`, `30_requirement.md`） | `git HEAD 41491cc` | `fm-dev-requirement` / `2e4621f5-9217-41b7-88f2-2b5fd79acf2f` | `done`: `docs/plan_20261226_ring1_decision/30_requirement.md:"## 2. 要求・受け入れ条件一覧"`（`REQ-01`〜`REQ-09` 全 9 件 `今回実装` 確定、未決 `A`/`B` = 0 件） | 未了なし → `PT-02` へ引き渡し |
| `PT-02` | 全体統合仕様および分割詳細仕様 3 本策定（`40_specification.md`, `42_spec_*.md` 3 本、`D-3001`〜`D-3016`） | `git HEAD 41491cc` | `fm-dev-architect` / `1b82a9c0-5dcd-4e02-a4de-8a1cda338729` | `done`: `docs/plan_20261226_ring1_decision/40_specification.md:"## 2. 設計項目 ID マップ（`D-3001`〜`D-3016`）"`（全 16 ID リポジトリ全体一意・新規 20 件＋既存編集 50 件特定） | 未了なし → `PT-03` へ引き渡し |
| `PT-03` | ワークパッケージ分解・排他ファイル所有権・Wave/Gate 計画（`41_work_packages.md`；`WP-1A`〜`WP-5B`） | `git HEAD 41491cc` | `fm-dev-taskplanner` / `14203f75-d98f-42db-89f9-dbeef0b9c253` | `done`: `docs/plan_20261226_ring1_decision/41_work_packages.md:"## 2. WP 一覧サマリ表"`（5 Wave / 11 WP、全 70 ファイル排他割当・同一 Wave 重複 0 件・全 Gate `dart analyze` = 0 閉鎖） | 未了なし → `PT-04` へ引き渡し |
| `PT-04` | 環境宣言（`env_manifest.md`）および利用者向けレビュー資料（`60_review_packet.md`）作成、`90_status.md` REQ→WP 対応付け | `git HEAD 41491cc` | `Lv.2 plan leader` / `35bb2643-2d64-4c4d-87fc-5b89e2ef11b0` | `done`: `docs/plan_20261226_ring1_decision/env_manifest.md:"# 環境宣言（Environment Manifest）— `plan_20261226_ring1_decision`"`、`docs/plan_20261226_ring1_decision/60_review_packet.md:"# 60. レビューパケット"` | 未了なし → `PT-05` へ引き渡し |
| `PT-05` | 初回独立計画レビューと `50_review_notes.md` 作成（`REQ-01`〜`REQ-09`・`D-3001`〜`D-3016`・`WP-1A`〜`WP-5B` 全域） | `git HEAD 41491cc` | `fm-dev-reviewer` / `0a53f694-59d3-42ed-9274-afd12118050b` | `done`（`needs_fix`）: `docs/plan_20261226_ring1_decision/50_review_notes.md:"## 1. 初回計画レビュー（`r1` / `PT-05`）総括・判定"`（`env_manifest.md` 全項目独立一致、`Must-fix` 2 件 `RV-001`, `RV-002`、`Suggest` 3 件 `RV-003`〜`RV-005`） | `RV-001` → `PT-06a`, `RV-002` → `PT-06b` へ引き渡し |
| `PT-06a` | `RV-001` 差分修正（`42_spec_decision_service_and_security.md` §3.1(2) `[D-3008]` Mode C `io_spill` 解決基底＆§7 Mode C テスト明記；`REQ-04`, `REQ-05` / `WP-3A`） | `git HEAD 41491cc` | `fm-dev-architect` / `1b82a9c0-5dcd-4e02-a4de-8a1cda338729` | `done`: `docs/plan_20261226_ring1_decision/42_spec_decision_service_and_security.md:"(spillBackend is FilePayloadSpillBackend ? spillBackend.workspaceHostRoot : null) ?? ioCapper.workspaceHostRoot ?? sessionContext.bootstrap.executionRoots.stateRootDir"` | 未了なし → `PT-05b` へ引き渡し |
| `PT-06b` | `RV-002` 差分修正（`60_review_packet.md` §1(1)(2) 質問型・上限問数・`evaluate`/`rank` 対象種別・未設定時 `0 tok` 表記の正本整合） | `git HEAD 41491cc` | `Lv.2 plan leader` / `35bb2643-2d64-4c4d-87fc-5b89e2ef11b0` | `done`: `docs/plan_20261226_ring1_decision/60_review_packet.md:"画像なし最大 `128` 問・画像あり最大 `64` 問の Rubric 採点：質問型 `predicate` / `choice` / `score`"` | 未了なし → `PT-05b` へ引き渡し |
| `PT-05b` | 独立差分再レビュー（`RV-001`・`RV-002` 解消確認および `50_review_notes.md` §6 最終判定記録） | `git HEAD 41491cc` | `fm-dev-reviewer` / `0a53f694-59d3-42ed-9274-afd12118050b` | `done`（**`ready`**）: `docs/plan_20261226_ring1_decision/50_review_notes.md:"## 6. 差分再レビュー（`r1` 修正反映 / `PT-05b`）総括・最終判定"`（残存 `Critical` 0 件・`Must-fix` 0 件、`Suggest` 3 件記録保持・見送り） | 未了なし → `Lv.2 implement leader`（Wave 1 `WP-1A`）へ引き渡し可能 |
| `WP-1A` | Wave 1 前半: Wire 定数・`ModelsConfig.decision`・カタログ非汚染（`REQ-02`, `REQ-01` AC3, `REQ-06` AC3c） | `git HEAD 41491cc` (採用版 `r1`) | `fm-dev-develop` / `dbea72c8-de0d-4720-8e6f-c8e187337f6c` | `done`: 6 本編集、`dart analyze` = 0、`wire`/`drivers` +399 全緑、Ring 0 diff 0 行 | 未了なし → `WP-1B` へ引渡 |
| `WP-1B` | Wave 1 後半: Canonical IR・6 プロバイダ `DecisionDriver`・SSRF・Queue（`REQ-01`, `REQ-04` AC3） | `git HEAD 41491cc` + `WP-1A` (採用版 `r1`) | `fm-dev-develop` / `5bb762eb-89ee-4646-bbbd-cda58972a3db` | `done`: 9 本作成・編集、Gate G1 通過（13 pkg `analyze` = 0、`wire`/`drivers` +412 全緑、Ring 0 diff 0 行） | 未了なし → `WP-2A` へ引渡 |
| `WP-2A` | Wave 2: 14 pkg 登録・`RuntimeDecisionEvaluationPort` 全 7 Host 追従・汎用減衰委譲（`REQ-03`, `REQ-05`, `REQ-06`, `REQ-07`, `REQ-09`） | Gate G1 ツリー (採用版 `r1`) | `fm-dev-develop` / `e1b5e9f7-8c0d-4255-a088-69da775ceeb0` | `done`: 21 本＋`pubspec.lock` 更新、Gate G2 通過（`dart pub get` 成功、14 pkg `analyze` = 0、4 pkg +444 全緑、Ring 0 diff 0 行） | 未了なし → Wave 3 解放 |
| `WP-3A` | Wave 3 (並列 1/3): `packages/agent_decision` 本体・ACL・Quota・2 テスト（`REQ-03`, `REQ-04`, `REQ-05`, `REQ-06` AC3, `REQ-09`） | Gate G2 ツリー (共有ツリー排他) | `fm-dev-develop` / `6f9f2af2-4f82-40b1-a8ef-9a2f46e05a61` | `done`: 10 本作成・更新、`analyze` = 0、`decision` +9 全緑、他 Ring 1/アンカー/stdout 参照 0 件、Ring 0 diff 0 行 | 未了なし → Gate G3 合流 |
| `WP-3B` | Wave 3 (並列 2/3): `agent_conference` `brainstorm` 発言者意図ゲート（`REQ-09` AC1/AC2/AC4） | Gate G2 ツリー (共有ツリー排他) | `fm-dev-develop` / `20d792be-662e-4ea0-8e0f-a19590de18a0` | `done`: 3 本編集、`analyze` = 0、`conference` +32 全緑、`agent_decision` import 0 件、Ring 0 diff 0 行 | 未了なし → Gate G3 合流 |
| `WP-3C` | Wave 3 (並列 3/3): `agent_growth` 自動 `retrospective` トリアージ（`REQ-09` AC1/AC3/AC4） | Gate G2 ツリー (共有ツリー排他) | `fm-dev-develop` / `d7ecce8f-f383-4908-9adf-8d54a81d0925` | `done`: 3 本編集、`analyze` = 0、`growth` +41 全緑、`agent_decision` import 0 件、Ring 0 diff 0 行 | 未了なし → Gate G3 合流 |
| `WP-4A` | Wave 4 前半: `agent_acp` Composition Root 統合・7/5/0 プロファイル・65 RPC・契約テスト 9 本追従（`REQ-03`, `REQ-05`, `REQ-06`, `REQ-09`） | Gate G3 ツリー (採用版 `r1`) | `fm-dev-develop` / `d4c4f980-f025-4064-8701-bfe1f7222254` | `done`: 14 本編集・新規、Gate G4a 通過（14 pkg `analyze` = 0、`agent_acp` 41 スイート +222 全緑、Ring 0 diff 0 行） | 未了なし → `WP-4B` ∥ `WP-4C` 解放 |
| `WP-4B` | Wave 4 後半 (並列 1/2): `stage3_architecture_and_purity_test.dart` 14 pkg・42 順序対・クリーン `PATH` 拡張（`REQ-07`, `REQ-09`） | Gate G4a ツリー (共有ツリー排他) | `fm-dev-develop` / `1a76e664-5f64-40ff-9d8c-b2bc158ddccb` | `done`: 1 本編集、`analyze` = 0、静的 `E3-1`〜`E3-7` 全 7 件（42 順序対）全緑、Ring 0 diff 0 行 | 未了なし → Gate G4 通過 |
| `WP-4C` | Wave 4 後半 (並列 2/2): Pure-Wire `agent_workbench` `KanbanCliRunner` 7 サービス ID 対応（`REQ-06` AC1） | Gate G4a ツリー (共有ツリー排他) | `fm-dev-develop` / `83880edc-eb68-44c7-9eb0-2980df58ad68` | `done`: 2 本編集、`analyze` = 0、`workbench` 18 スイート +117 全緑、`web:check` 緑、Ring 0 diff 0 行 | 未了なし → Gate G4 通過 |
| `WP-5A` (初回) | Wave 5 前半: 3 AOT `.exe` 再ビルド・`stage3_*`・全 14 pkg `mise run check`・クリーン `PATH` `E2` 実観測（`REQ-06`, `REQ-07`） | Gate G4 ツリー (採用版 `r1`) | `fm-dev-tester` / `bd000385-c529-4254-a01d-993cda06aa7e` | `failed` (1/3): Stage 1(3 `.exe` SHA-256)・4(クリーン `PATH` E2)・5(Ring 0=0行/239件)全合格、14 pkg `+1491 -1`。`stage3_architecture_and_purity_test.dart:1717` 応答順序仮定バグ 1 件検出 | `WP-4B` へ局所修正差し戻し |
| `WP-4B` (修正 1/3) | `stage3_architecture_and_purity_test.dart` JSON-RPC 応答 `id` ルックアップ化（`REQ-07`） | Gate G4 ツリー + 3 `.exe` 再ビルド済み | `fm-dev-develop` / `1a76e664-5f64-40ff-9d8c-b2bc158ddccb` | `done`: 1 本修正、`analyze` = 0、`stage3_*` +10 全緑、Ring 0 diff 0 行 | 未了なし → `WP-5A` 差分再確認へ |
| `WP-5A` (再確認 1/3) | `stage3_*` 全 10 件再実行・3 `.exe` SHA-256 保持確認（`REQ-06`, `REQ-07`） | `WP-4B` 修正後ツリー (採用版 `r1`) | `fm-dev-tester` / `bd000385-c529-4254-a01d-993cda06aa7e` | `done`: Gate G5 完全通過（`analyze` = 0、`stage3_*` 10/10、全 1,492 テスト緑、3 `.exe` SHA-256 確定、Ring 0 diff 0 行） | 未了なし → `WP-5B` へ引渡 |
| `WP-5B` | Wave 5 後半: As-Built 現行 5 文書（`docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md`）同期（`REQ-08`） | Gate G5 通過後ツリー (採用版 `r1`) | `fm-dev-release` / `381f11e1-799e-4915-b114-6aa60420d7b9` | `done`: 5 文書 `E3` 突合完了、Gate G6 通過（`packages/`/`build/` 無変更、Ring 0 diff 0 行） | 未了なし → 独立受け入れへ引渡 |
| `ACC-01` | 最終独立受け入れ判定（`REQ-01`〜`REQ-09` 全 9 件・`env_manifest.md` 独立照合） | Gate G6 通過後ツリー (採用版 `r1`) | `fm-dev-acceptance` / `35efe335-9b7a-4453-94d8-89e60167ac05` | `done`（全 9 件 **`pass`**）: `env_manifest.md` 3 `.exe` SHA-256・239 テストファイル・Ring 0 0 行独立一致、主要スイート＆クリーン `PATH` `E2`＆5 文書 `E3` 独立検証合格（`Critical/Must-fix/Suggest: 0`） | 未了なし → `done` / `complete` |
