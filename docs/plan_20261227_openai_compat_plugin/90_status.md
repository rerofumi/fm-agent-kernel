tier: Light
state: done
worklog: disabled

# 90_status.md — OpenAI-Compat プロバイダのプリセットテーブル化と複数動的プラグイン化

- **plan**: `docs/plan_20261227_openai_compat_plugin/plan.md`（`r2` 採用・完了）
- **env_manifest**: `docs/plan_20261227_openai_compat_plugin/env_manifest.md`（受け入れ完了版へ最新化済み）

## 現在の進行

| 項目 | 内容 |
| --- | --- |
| 現在の工程 / 担当 | implement / Lv.2 implement leader（トップ agent）→ Lv.1 process へ完了返却済み |
| 担当leaderの実行参照 | トップ agent（会話 `addda65d-0aa4-4ee8-b6fd-876578119bae`） |
| 呼び出し元 / 返却先 | Lv.1 process（トップ agent）/ 利用者 |
| 工程の結果 | **`complete`**（`REQ-01`〜`REQ-07` 全 7 件独立受け入れ `pass`・`release` 完了処理済み） |
| 採用計画 | `r2`（`docs/plan_20261227_openai_compat_plugin/plan.md`、基準親コミット `30be3fe5` / change `rrxyukru`、独立レビュー `abe04f09-3cfe-44b7-a384-730eb08d5e01` `ready` 承認済み、`RV-006` 運用メモ適用） |
| 改訂案 | なし |
| 再計画要求 | なし |
| 指摘対応モード | 通常 |
| 現在の作業 / 次の作業 | 全工程完了（未了作業なし） / なし（`mise run build`・`jj commit` 等は必要時に利用者判断で任意実施。同一作業コピーに並行別作業の `packages/agent_kanban/` 8 ファイルが存在するため分離推奨） |
| 保留理由 / 再開条件 | なし |
| 反復累積カウント | 差し戻し・確認再実行: `REQ-01`〜`REQ-07` 各 0/3（上限 3）。ゴール全体 RP: 0/2（上限 2） |

## 作業追跡

| 作業 | 参照REQ・WP | 対象版 | 担当役・子agent実行参照 | 状況 | 成果・次の条件 |
| --- | --- | --- | --- | --- | --- |
| （未了作業なし・全完了行は履歴節へ移動済み） | — | `30be3fe5`+`kqlznlww` (`af4cbf0f`) | Lv.2 implement leader | done | 全工程 `complete` |

## REQ の実装・受け入れ

| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| REQ-01 | 組み込み OpenAI-Compat 3 種をプリセットテーブル＋汎用ドライバ／ストラテジ化し既存クラス互換を維持 | `D-3202` | 今回実装 | 既存ドライバ／ストラテジテスト＋プリセット新規テスト実行 | E1, E3 | WP-2 | implemented | `open_ai_compat_preset.dart:"final class OpenAiCompatProviderPreset"`・既存 3 Driver 継承互換照合・重点 15 テスト `+146/146` pass | pass（Lv.3 acceptance `56fe7c00-9d37-42bf-a31b-fb79bedc0b52`, `30be3fe5`+`kqlznlww`） |
| REQ-02 | `providerBaseUrls` マップ統合と CLI `--provider-url <id>=<url>` 追加・転送＋既存 8 フラグ互換 | `D-3203` | 今回実装 | `agent_wire` / `agent_drivers` / `agent_acp` / `agent_workbench` のユニット・CLI テスト実行 | E1, E3 | WP-1/WP-2/WP-3/WP-4a/WP-4b | implemented | `provider_url_arg_parser.dart:"final class ProviderUrlArgParser"`・`agent_os_daemon.dart:"'provider-url'"`・重点 15 テスト `+146/146` pass | pass（Lv.3 acceptance `56fe7c00-9d37-42bf-a31b-fb79bedc0b52`, `30be3fe5`+`kqlznlww`） |
| REQ-03 | `LlmProviderId` 値オブジェクト化（案 A: 任意妥当 ID 受理＋下流で未宣言拒否） | `D-3201` | 今回実装 | `context_memory_and_llm_test.dart`・`lead_agent_loop_test.dart`・ポリシーテスト実行 | E1, E3 | WP-1/WP-4a | implemented | `llm_driver.dart:"final class LlmProviderId"`・`tryParseBuiltin`・`INVALID_PROVIDER_ID`・重点 15 テスト `+146/146` pass | pass（Lv.3 acceptance `56fe7c00-9d37-42bf-a31b-fb79bedc0b52`, `30be3fe5`+`kqlznlww`） |
| REQ-04 | `models.json` `"providers"` 動的 `openai-compat` 宣言・生秘密キー禁止・`apiKeyEnv` 検証・Redactor 登録 | `D-3204` | 今回実装 | `open_ai_compat_preset_and_dynamic_providers_test.dart`・`models_config_and_catalog_test.dart` 実行 | E1, E3 | WP-2 | implemented | `models_config.dart:"_forbiddenSecretKeys"`・`RAW_API_KEY_FORBIDDEN_IN_MODELS_JSON`・`INVALID_PROVIDER_API_KEY_ENV`・重点 15 テスト `+146/146` pass | pass（Lv.3 acceptance `56fe7c00-9d37-42bf-a31b-fb79bedc0b52`, `30be3fe5`+`kqlznlww`） |
| REQ-05 | 動的 `openai-compat` の推論・カタログ・コンテキスト長・キュー・ReasoningEffort・Vision・オフライン診断対応 | `D-3205` | 今回実装 | `agent_drivers` / `agent_runtime` 統合テスト実行 | E1, E3 | WP-2/WP-4a/WP-4b | implemented | `context_window_resolver.dart`・`provider_execution_queue.dart`・`llm_runtime_factory.dart` 照合・重点 15 テスト `+146/146` pass | pass（Lv.3 acceptance `56fe7c00-9d37-42bf-a31b-fb79bedc0b52`, `30be3fe5`+`kqlznlww`） |
| REQ-06 | 動的 `openai-compat` の Decision オフライン診断（0 HTTP / 0 DNS）と評価（SSRF・両方言・Redactor）対応 | `D-3206` | 今回実装 | `decision_driver_multi_provider_test.dart`・`decision_service_evaluate_and_rank_test.dart` 実行 | E1, E3 | WP-2/WP-3/WP-4b | implemented | `decision_availability_resolver.dart:"Map<String, String> providerBaseUrls"`・`decision_driver.dart:"isOpenAiCompatFamily"`・重点 15 テスト `+146/146` pass | pass（Lv.3 acceptance `56fe7c00-9d37-42bf-a31b-fb79bedc0b52`, `30be3fe5`+`kqlznlww`） |
| REQ-07 | `mise run check` エラー・警告ゼロおよび 14 パッケージ DAG 境界維持 | `D-3207` | 今回実装 | `mise run check` および `stage3_architecture_and_purity_test.dart` 実行 | E1 | WP-5 | implemented | `mise run analyze` 0 issues・`web:check` OK・`stage3` `+10/10`・全 14 pkg 機能回帰 0 件（並列負荷 3 件は単独 `+14/14` pass） | pass（Lv.3 acceptance `56fe7c00-9d37-42bf-a31b-fb79bedc0b52`, `30be3fe5`+`kqlznlww`） |

## 履歴

| 作業 | 参照REQ・WP | 対象版 | 担当役・子agent実行参照 | 状況 | 成果・次の条件 |
| --- | --- | --- | --- | --- | --- |
| プラン初期化（ディレクトリ・`90_status.md` 作成） | 全体 | `30be3fe5` | Lv.2 plan leader（トップ agent） | done | `docs/plan_index.md` 登録済み |
| 要求整理・全14パッケージ影響範囲調査 | REQ-01〜REQ-07 | `30be3fe5` | Lv.3 requirement（`4555cb3e-3538-42d8-9555-eddc0553f91f`） | done | 全14パッケージ影響範囲・維持条件・REQ-01〜07確定 |
| Light `plan.md`（`r1`）設計・WP分割作成 | REQ-01〜REQ-07 / WP-1〜WP-5 | `30be3fe5` | Lv.3 architect（`cff5d7b2-44f6-4a34-a52f-15d261408495`） | done | `plan.md`（`r1`）保存・実体照合済み |
| 独立計画レビュー（`plan.md` `r1`） | REQ-01〜REQ-07 | `30be3fe5` | Lv.3 reviewer（`abe04f09-3cfe-44b7-a384-730eb08d5e01`） | done | `Critical: 0 / Must-fix: 3 (RV-001〜003) / Suggest: 2 (RV-004〜005)` |
| `plan.md`（`r2`）改訂（`RV-001`〜`RV-003` 解消・`RV-004`/`005` 記録） | REQ-01〜REQ-07 / WP-1〜WP-5 | `30be3fe5` | Lv.3 architect（`cff5d7b2-44f6-4a34-a52f-15d261408495`） | done | `plan.md`（`r2`）保存済み |
| 独立計画レビュー差分再確認（`plan.md` `r2`） | REQ-01〜REQ-07 / RV-001〜RV-005 | `30be3fe5` | Lv.3 reviewer（`abe04f09-3cfe-44b7-a384-730eb08d5e01`） | done | **`ready` 承認**（`Critical: 0 / Must-fix: 0 / Suggest: 1 [RV-006]`）。`env_manifest.md` 初版作成済み |
| WP-1 実装（`agent_wire` + `agent_kernel`） | REQ-02, REQ-03 / WP-1 | `30be3fe5`+`kqlznlww` | Lv.3 develop（`ee81dc15-c199-48a5-b8f9-515e6c1bd45e`） | done | 6 ファイル実装、`dart analyze` 0 issues、`+263` pass |
| WP-2 実装（`agent_drivers` 全域） | REQ-01, REQ-02, REQ-04, REQ-05, REQ-06 / WP-2 | `30be3fe5`+`kqlznlww` | Lv.3 develop（`c1c5bdcf-ab74-46ee-b0da-75fd6ac81ec7`） | done | 17 ファイル実装、`dart analyze` 0 issues、重点 `+61` pass |
| WP-2 補足（既存 2 テストファイルの `.env` 隔離修正） | REQ-07 / WP-2 | `30be3fe5`+`kqlznlww` | Lv.3 develop（`c1c5bdcf-ab74-46ee-b0da-75fd6ac81ec7`） | done | `agent_drivers/test` `+380` 全件 pass、`dart analyze` 0 issues |
| WP-3 実装（`agent_decision`） | REQ-02, REQ-06 / WP-3 | `30be3fe5`+`kqlznlww` | Lv.3 develop（`14cec7eb-6da2-43de-a5b7-3346685a6624`） | done | 3 ファイル実装、`dart analyze` 0 issues、`+11` pass |
| WP-4a 実装（`agent_runtime` + `agent_growth` + `agent_workbench`） | REQ-02, REQ-03, REQ-05 / WP-4a | `30be3fe5`+`kqlznlww` | Lv.3 develop（`119c2801-254d-4065-b96d-dd4fffc8de5c`） | done | 12 ファイル実装、`dart analyze` 0 issues、`runtime`+`growth` `+255`・CLI `+11` pass |
| WP-4b 実装（`agent_acp` 統合＆CLI `--provider-url`） | REQ-02, REQ-05, REQ-06 / WP-4b | `30be3fe5`+`kqlznlww` | Lv.3 develop（`f1f9064f-1067-42d3-bb98-ca0ff7077569`） | done | 10 ファイル実装、`dart analyze` 0 issues、`agent_acp/test` `+250` pass |
| WP-5 独立検証（`mise run check`・DAG 境界・§5 全件） | REQ-01〜REQ-07 / WP-5 | `30be3fe5`+`kqlznlww` (`7af92ed7`) | Lv.3 tester（`04427c4d-7b7d-451b-8f32-df15709839ae`） | done | `analyze` 0 issues・`web:check` OK・§5 15 ファイル `+146/146`・`stage3` `+10/10`・変更 8 pkg 全 0 fail |
| 独立受け入れ判定（`REQ-01`〜`REQ-07`・`env_manifest.md` 照合） | REQ-01〜REQ-07 | `30be3fe5`+`kqlznlww` (`ec1ad55c`) | Lv.3 acceptance（`56fe7c00-9d37-42bf-a31b-fb79bedc0b52`） | done | **全 7 REQ `pass`**（`Critical: 0 / Must-fix: 0 / Suggest: 1`） |
| 完了処理（`env_manifest.md` 最新化・現行ドキュメント 4 ファイル最小同期・`.planworks/` 確認） | REQ-01〜REQ-07 | `30be3fe5`+`kqlznlww` (`af4cbf0f`) | Lv.3 release（`68662983-2ad5-4817-bf0a-722542468fd6`） | done | `env_manifest.md` 最新化、`docs/{reference,ref_kernel,ref_cli,ref_app}.md` 同期、`.planworks/` 残留 0 件確認完了 |
