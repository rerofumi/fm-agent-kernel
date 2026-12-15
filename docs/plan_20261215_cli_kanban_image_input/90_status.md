tier: Full
state: planned
worklog: disabled

# 進捗管理正本（90_status.md）— `plan_20261215_cli_kanban_image_input`

## 基本情報

- **プランディレクトリ**: `docs/plan_20261215_cli_kanban_image_input/`
- **区分**: `Full`（利用者指定。`acp_cli_client` と `acp_kanban_app` の 2 アプリ横断で、カーネルの画像入力機能を利用可能にする UI / I/O / プロトコル / 検証を計画するため）
- **元要望**: カーネルへ追加済みの画像入力機能を利用できるよう、CLI（`acp_cli_client`）と kanban-app（`acp_kanban_app`）を更新する
- **直前プラン**: `docs/plan_20261215_image_input/`（カーネル・ドライバ・ACP・グループチャット画像入力。CLI / kanban-app の画像添付 UI は対象外として明示）
- **環境宣言**: `docs/plan_20261215_cli_kanban_image_input/env_manifest.md`（作成済み）
- **指摘対応モード**: 通常（既定：`Critical` / `Must-fix` のみ修正対象、`Suggest` は `50_review_notes.md` に記録して見送り可）
- **おまかせ合意**: 未指定（今回の区分 B は利用者回答 B-1=1a / B-2=2a / B-3=3a / B-4=4a / B-5=5a で明示確定）
- **反復上限（元のゴールに対して初回計画時に固定・累積）**:
  - 同一 REQ への差し戻し・確認再実行: REQ ごと累積 3 回
  - 再計画 `RP`: ゴール全体で累積 2 回（ゴール不変の検証手段差し替えは RP 回数に数えない）

## 現在の進行

| 項目 | 内容 |
| --- | --- |
| 現在の工程 / 担当 | `plan` / Lv.2 plan leader（トップ agent、`pid=1`） |
| 呼び出し元 / 返却先 | 利用者 / 利用者 |
| 工程の結果 | **`ready`**（初回計画版 `r1`。`PT-01`・`PT-01b`・`PT-02`・`PT-03`・`PT-04` 完了。独立レビュー `Critical` 0 / `Must-fix` 0 / `Suggest` 5（leader が明確化として反映）、`env_manifest.md`・`60_review_packet.md` 作成済み。次工程 `implement` へ返却） |
| 基準ソース版 | 製品コード: `73670d2d0c00c628ab368db604a152d11e1ba15c`（「image reading implement」）／その上の空チェンジ `318a68a742a18e039b0deb3b398ed9f4fe7facc4`。計画文書は作業チェンジ `zusnnrpkoqwz` に保存済み |
| 採用計画 | **初回計画版 `r1`**（`ready` 確定版。復元参照: 作業チェンジ `zusnnrpkoqwz`、`env_manifest.md`、`60_review_packet.md`） |
| 現在の作業 / 次の作業 | 全計画作業完了（稼働中子 agent 0 件、`PT-01`〜`PT-04` は履歴へ移記済み）。利用者へ `ready` 返却、次工程 `fm-dev-implement`（`WP-1`〜`WP-6`）の開始待ち |
| 保留理由 / 再開条件 | なし（実装は未着手。次工程の開始条件は揃っている） |
| 反復累積カウント | REQ 差し戻し・確認再実行: 0/3 / ゴール全体 RP: 0/2 |

## 計画成果物マップ（Full 区分）

| 文書 | 担当役 | 保存先 | 状態 |
| --- | --- | --- | --- |
| 要望・背景・仮説 | `fm-dev-requirement` | `docs/plan_20261215_cli_kanban_image_input/10_claim.md` | 完成・保存済み（`PT-01`） |
| 利用場面・範囲・対象外 | `fm-dev-requirement` | `docs/plan_20261215_cli_kanban_image_input/20_app_requirement.md` | 改訂・保存済み（`PT-01` + `PT-01b`、B-1〜B-5 反映済み） |
| 要求・受入条件・確認方法 | `fm-dev-requirement` | `docs/plan_20261215_cli_kanban_image_input/30_requirement.md` | 改訂・保存済み（`PT-01` + `PT-01b`、B-1〜B-5 反映済み・判断待ち 0 件） |
| 全体設計・詳細仕様 | `fm-dev-architect` | `docs/plan_20261215_cli_kanban_image_input/{40_specification.md,42_spec_cli_attachments.md,42_spec_kanban_http_and_bridge.md,42_spec_kanban_web_ui.md,42_spec_verification_and_docs.md}` | 完成・保存済み（`PT-02`、A-01〜A-08 解消） |
| ワークパッケージ・依存・手順 | `fm-dev-taskplanner` | `docs/plan_20261215_cli_kanban_image_input/41_work_packages.md` | 完成・保存済み（`PT-03`、WP-1〜WP-6） |
| レビュー所見・対応履歴 | `fm-dev-reviewer` / leader | `docs/plan_20261215_cli_kanban_image_input/50_review_notes.md` | 完成・保存済み（`PT-04`、Critical 0 / Must-fix 0 / Suggest 5・leader 対応記録含む） |
| 利用者向けレビュー案内 | Lv.2 plan leader | `docs/plan_20261215_cli_kanban_image_input/60_review_packet.md` | 完成・保存済み（`ready` 時） |
| 環境宣言 | Lv.2 plan leader | `docs/plan_20261215_cli_kanban_image_input/env_manifest.md` | 完成・保存済み（`ready` 時） |
| 進捗管理正本 | Lv.2 plan leader | `docs/plan_20261215_cli_kanban_image_input/90_status.md` | 更新済み（`ready`） |

## 依頼中・予定作業

| 作業ID | 作業 / 対象文書・問い | 担当役 / 子agent実行参照 | 開始条件 | 状況 | 成果・次の条件 |
| --- | --- | --- | --- | --- | --- |
| `PT-01` | 要求整理（`10_claim.md`, `20_app_requirement.md`, `30_requirement.md`） | `fm-dev-requirement`（explorer / `pid=3`, `logicalTaskId=pt01-requirement`、`doc_chunk` 8 件を IPC 返却し leader が保存） | 90 作成済み | 完了 | REQ-01〜REQ-09、未決 A-01〜A-09・B-1〜B-5 → 利用者回答受領（H-02） |
| `PT-01b` | 区分 B 回答の要求文書反映（`30_requirement.md`, `20_app_requirement.md`） | `fm-dev-requirement`（explorer / `pid=4`, `logicalTaskId=pt01b-requirement-revision`、`doc_chunk` 9 件 + erratum 1 件を IPC 返却） | 利用者回答受領 | 完了 | 20/30 へ B-1=1a〜B-5=5a を反映済み（判断待ち 0 件） |
| `PT-02` | 設計（`40_specification.md`, `42_spec_*.md` 4 文書） | `fm-dev-architect`（explorer / `pid=5`, `logicalTaskId=pt02-architect`、`doc_chunk` 17 件 + erratum 1 件を IPC 返却） | `PT-01b` 完了 | 完了 | D-001〜D-024、A-01〜A-08 解消（A-09 不要）、残課題は 40 §10.2 の 4 点（実ブラウザ目視は B-5=5a で対象外） |
| `PT-03` | WP・依存・確認手順（`41_work_packages.md`） | `fm-dev-taskplanner`（explorer / `pid=6`, `logicalTaskId=pt03-taskplanner`、`doc_chunk` 4 件を IPC 返却） | `PT-02` 完了 | 完了 | WP-1〜WP-6、REQ→WP 対応、依存 DAG、所有権表、E2 実施ポイント、共通制約。未決 0 件・調査 WP 不要 |
| `PT-04` | 独立計画レビュー（`50_review_notes.md`） | `fm-dev-reviewer`（explorer / 初回 `pid=7` は `MAX_STEPS_EXCEEDED`、再試行 `pid=8` `logicalTaskId=pt04-reviewer` が成功、`doc_chunk` 3 件を IPC 返却） | `PT-01b`〜`PT-03` 完了 | 完了 | 進行可能（`ready` 可）。Critical 0 / Must-fix 0 / Suggest 5（RV-001〜RV-005、leader が明確化として反映）。未確認は WP-4 等で確認 |

次工程（未起動・本計画工程の範囲外）: `WP-1`〜`WP-6` を `fm-dev-implement` が展開する（`41_work_packages.md` §10）。計画工程では実装・テスト実行・受け入れを実施していない。

## 未決事項（区分 B・利用者回答により解消済み）

利用者回答（2026-12-15）: **B-1=1a、B-2=2a、B-3=3a、B-4=4a、B-5=5a**。`PT-01b` で `30_requirement.md` / `20_app_requirement.md` へ反映済み。区分 A（`A-01`〜`A-08`）は `PT-02` で解消済み（`40_specification.md` §10.1）、`A-09` は `B-4=4a` により不要。未決は 0 件。

| ID | 判断事項 | 採用案（回答） | 影響 |
| --- | --- | --- | --- |
| `B-1` | CLI の添付操作方式と画像のみターンの送り方 | **`1a` 採用**: `/attach <path>` + 本文送信、画像のみは `/send`（空行仕様は変えない） | `REQ-01` 条件2, `REQ-02` 条件2 |
| `B-2` | kanban UI の添付操作と送信前プレビュー | **`2a` 採用**: ファイル選択ボタン + D&D + サムネイルプレビュー | `REQ-05` 条件1・2 |
| `B-3` | 送信済み画像の再表示方式 | **`3a` 採用**: `metadata.images` によるメタのみ表示（daemon 変更なし） | `REQ-06` 全体 |
| `B-4` | 画像添付を広げる範囲 | **`4a` 採用**: チャット入力（CLI 1:1/group、kanban 1:1/group）に限定 | スコープ全体（`A-09` は不要） |
| `B-5` | 合格に必須とする確認の上限 | **`5a` 採用**: E1 + 実 daemon E2 + E3（実ブラウザ手動は対象外） | 検証範囲全体 |

## REQ の実装・受け入れ

（初回計画のため未確定・実装未実施。製品 REQ の `pass` は実装後の独立 `fm-dev-acceptance` 判定に基づく）

| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `REQ-01` | CLI（1:1 / Single Agent）でローカル画像を添付して 1 ターン送信（`/attach` + 本文送信、画像のみは `/send`） | D-001, D-002, D-004, D-005, D-006, D-008 | 今回実装 | mock daemon 受領検証 + 実 daemon 観測 | E1, E2 | WP-1 (+WP-4) | todo | - | - |
| `REQ-02` | CLI グループチャット（group ターゲット）で同じ添付操作で送信（`/attach` + `/send`） | D-001, D-005, D-007 | 今回実装 | mock daemon `images` 検証 + 実 daemon 観測 | E1, E2 | WP-1 (+WP-4) | todo | - | - |
| `REQ-03` | CLI 添付の事前検査とエラー提示（非汚染、上限定数はサーバ正本と一致） | D-003, D-008, D-009, D-010 | 今回実装 | 異常系・境界値の自動テスト | E1 | WP-1 | todo | - | - |
| `REQ-04` | kanban HTTP API が `images` を受理し `message` 任意化（1:1 / group） | D-011〜D-016 | 今回実装 | HTTP テスト + 送信 payload 捕捉 + 実 daemon 観測 | E1, E2 | WP-2 (+WP-4) | todo | - | - |
| `REQ-05` | kanban Web UI で画像を添付して送信（ファイル選択 + D&D + サムネイルプレビュー） | D-018〜D-021, D-023 | 今回実装 | UI 静的アサーション + HTTP レベル検証 | E1 | WP-3 | todo | - | - |
| `REQ-06` | 送信済み画像が履歴で識別できる（`metadata.images` のメタのみ表示） | D-017, D-022 | 今回実装 | 静的アサーション + 履歴 HTTP レベル検証 | E1 | WP-3 | todo | - | - |
| `REQ-07` | base64・秘密情報の非露出とセキュリティ境界の維持 | D-009, D-010, D-013, D-014, D-017, D-019 | 今回実装 | CLI 出力検査 + HTTP 応答検査 + コード照合 | E1, E3 | WP-1 / WP-2 / WP-3 / WP-5 | todo | - | - |
| `REQ-08` | 非回帰・純度・ビルド・アセット同期の維持（analyze / web:check / test / build / 3 .exe / E3） | D-001〜D-024 + `42_spec_verification_and_docs.md` §2 | 今回実装 | 実行結果 + 構造照合 + クリーン PATH 起動 | E1, E2, E3 | WP-3 / WP-4 | todo | - | - |
| `REQ-09` | 現行文書 `docs/ref_cli.md` / `docs/ref_app.md` の更新 | D-024 | 今回実装 | 文書と実装の照合 | E3 | WP-5 | todo | - | - |

## 履歴

```text
H-01 / PT-01（要求整理・10_claim.md / 20_app_requirement.md / 30_requirement.md）:
担当 / 実行参照 / 対象版: fm-dev-requirement / explorer pid=3 logicalTaskId=pt01-requirement / 基準 73670d2d0c00c628ab368db604a152d11e1ba15c＋空チェンジ 318a68a7
結果 / 証跡への参照: 3 文書完成・保存済み（REQ-01〜REQ-09、未決 A-01〜A-09・B-1〜B-5）。環境制約: workspace_worker 起動は sanitized PATH に dart 不在で PUB_GET_OFFLINE_FAILED となったため、explorer（read-only）で専門作業を実施し `sys_send`（doc_chunk 8 件）で返却、leader が `sys_write_file` で保存した。
未了・次の引き渡し: 区分 B（B-1〜B-5）の利用者回答待ち → 回答受領（H-02）。

H-02 / 利用者回答（区分 B-1〜B-5 の確定）:
担当 / 実行参照 / 対象版: 利用者 / 利用者メッセージ / 2026-12-15
結果 / 証跡への参照: B-1=1a（`/attach` + 本文送信、画像のみ `/send`）、B-2=2a（ファイル選択 + D&D + サムネイルプレビュー）、B-3=3a（`metadata.images` メタのみ表示）、B-4=4a（チャット入力のみ）、B-5=5a（E1 + 実 daemon E2 + E3、実ブラウザ手動は対象外）。
未了・次の引き渡し: PT-01b（fm-dev-requirement による要求文書への回答反映）へ引き渡し。

H-03 / PT-01b（区分 B 回答の要求文書反映・30_requirement.md / 20_app_requirement.md）:
担当 / 実行参照 / 対象版: fm-dev-requirement / explorer pid=4 logicalTaskId=pt01b-requirement-revision / 作業チェンジ zusnnrpkoqwz（B 回答反映前）
結果 / 証跡への参照: 20_app_requirement.md（10,285 B）と 30_requirement.md（28,075 B）を改訂・保存。B-1=1a〜B-5=5a を §2 受け入れ条件・§4 検証範囲・§5 適用制約・§6.2 確定表へ反映し、判断待ち表現を 0 件化（erratum 3 点と誤字も補正）。A-01〜A-08 は PT-02 へ引き継ぎ、A-09 は不要と明記。
未了・次の引き渡し: PT-02（fm-dev-architect）へ A-01〜A-08 と確定済み 20/30 を引き渡す。

H-04 / PT-02（設計・40_specification.md / 42_spec_cli_attachments.md / 42_spec_kanban_http_and_bridge.md / 42_spec_kanban_web_ui.md / 42_spec_verification_and_docs.md）:
担当 / 実行参照 / 対象版: fm-dev-architect / explorer pid=5 logicalTaskId=pt02-architect / 作業チェンジ zusnnrpkoqwz＋確定済み 20/30
結果 / 証跡への参照: 5 文書完成・保存済み（D-001〜D-024、A-01〜A-08 解消、変更ファイル 12 点・新規ファイルなし、E1/E2/E3 手順を各 42_spec に明記）。残課題は 40 §10.2 の 4 点（実ブラウザ目視は B-5=5a で合格必須外、他は受容・確認手順あり）。erratum（40 §3 の D-ID 定義形式）を適用済み。
未了・次の引き渡し: PT-03（fm-dev-taskplanner）へ WP 分解を引き渡す。

H-05 / PT-03（WP・依存・確認手順・41_work_packages.md）:
担当 / 実行参照 / 対象版: fm-dev-taskplanner / explorer pid=6 logicalTaskId=pt03-taskplanner / 作業チェンジ zusnnrpkoqwz＋確定済み 20/30/40/42_spec
結果 / 証跡への参照: 41_work_packages.md（41,336 B）を保存。WP-1〜WP-6（WP-1 CLI、WP-2 HTTP/bridge、WP-3 Web UI、WP-4 統合検証、WP-5 文書/E3、WP-6 受け入れ引き渡し）、REQ→WP 対応表、依存 DAG（WP-1/2/3 並列可・WP-4 合流）、編集ファイル所有権表、E2 実施ポイント 2 件、共通制約 11 項目、調査 WP 不要（未決 0 件）を明記。REQ 表 WP 列を更新。
未了・次の引き渡し: PT-04（fm-dev-reviewer）へ独立計画レビューを引き渡す。

H-06 / PT-04（独立計画レビュー・50_review_notes.md）:
担当 / 実行参照 / 対象版: fm-dev-reviewer / 初回 explorer pid=7（MAX_STEPS_EXCEEDED・未返却）→ 再試行 explorer pid=8 logicalTaskId=pt04-reviewer・doc_chunk 3 件 / 作業チェンジ zusnnrpkoqwz＋計画文書 20/30/40/41/42_spec
結果 / 証跡への参照: 50_review_notes.md（30,813 B）を保存。総合判定は進行可能（ready 可）、Critical 0 / Must-fix 0 / Suggest 5（RV-001〜RV-005）。実コード確認 8 論点（CLI スラッシュコマンド・_dispatchLine/空行・kanban_server 2 ルート/_readJsonBody/_sendJson・bridge 署名・CSP・expectedWebJsFiles 8 件・E3-4・InlineImageIngestor 定数値）と WP 分解・検証範囲・制約を確認。未確認 U-1〜U-7（E2 実 daemon・mise run 実行・既存テスト非回帰 等、実装工程で確認）。初回試行の MAX_STEPS_EXCEEDED は履歴注記に記録。
未了・次の引き渡し: Suggest 5 件の採否を leader が記録し、env_manifest.md・60_review_packet.md を作成して ready 返却。

H-07 / leader 最終化（Suggest 対応・env_manifest.md・60_review_packet.md・ready）:
担当 / 実行参照 / 対象版: Lv.2 plan leader（トップ agent）/ 作業チェンジ zusnnrpkoqwz
結果 / 証跡への参照: RV-001〜RV-005 を意味変更のない明確化として 30/41/42_spec 2 文書へ反映（50 §8 に記録、再レビュー不要）。env_manifest.md（9,088 B）と 60_review_packet.md（11,811 B）を作成。未決 0 件、計画工程の成果物 10〜90 が揃い、工程結果 ready。
未了・次の引き渡し: 利用者へ ready を返却。次工程 fm-dev-implement（WP-1〜WP-6）は未起動。
```
