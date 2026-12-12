tier: Full
state: done
worklog: disabled

# 進捗管理正本（90_status.md）— `plan_20261212_cli_multi_persona_mode`

## 基本情報

- **プランディレクトリ**: `docs/plan_20261212_cli_multi_persona_mode/`
- **区分**: `Full`（利用者確認済み：`acp_cli_client` における Single Agent モード［Mode A］／Multi-Persona Bot モード［Mode B/C］の 2 モードアーキテクチャ導入、`agent_wire` での Bot Home 自動検出共通化、`/use` によるグループチャット／1:1 ペルソナ対話の動的切替、カンバン・共有テキストボード・ペルソナ・チャット履歴・ワークスペース・汎用 `/rpc` コマンド群と非同期イベント描画の追加、およびテスト CLI 足回り改善・不具合修正・運用前提文書整備を複数ワークパッケージで設計・検証するため）
- **元要望・合意メモ**: `docs/plan_20261212_cli_multi_persona_mode/00_memo.md`
- **環境宣言**: `docs/plan_20261212_cli_multi_persona_mode/env_manifest.md`
- **指摘対応モード**: 通常（既定：`Critical` / `Must-fix` のみ修正対象、`Suggest` は `50_review_notes.md` に記録して見送り可 ※初回レビュー `PT-04` の `Suggest` 2 件 `RV-001`,`RV-002` を記録保持）
- **おまかせ合意**: **合意済み**（細部のコマンド引数・出力フォーマット・補助オプション等の設計判断はおまかせで進め、「選択肢 → 採用 → 理由 → 残る制約」を下記 `OMK-01`〜`OMK-06` に記録済み。合意にない品質数値目標の新設や明示要求の勝手な縮小は行わない）
- **反復上限（元のゴールに対して初回計画時に固定・累積）**:
  - 同一 REQ への差し戻し・確認再実行: REQ ごと累積 3 回
  - 再計画 `RP`: ゴール全体で累積 2 回（ゴール不変の検証手段差し替えは RP 回数に数えない）

## 現在の進行

| 項目 | 内容 |
| --- | --- |
| 現在の工程 / 担当 | `implement`（完了・返却済み） / Lv.1 process & Lv.2 implement leader（トップ agent `conversation://d5277d23-2f15-4fbf-9723-b4b192387a26`） |
| 担当 leader の実行参照 | `conversation://d5277d23-2f15-4fbf-9723-b4b192387a26` |
| 呼び出し元 / 返却先 | 利用者（`fm-dev-process` 経由） / 利用者 |
| 工程の結果 | **`complete`**（`WP-1`〜`WP-6` 完了・独立受け入れ `ACC-01` にて `REQ-01`〜`REQ-08` 全 8 件 `pass`・完了処理 `REL-01` 完了） |
| 基準ソース版 | Git HEAD `aa53cbd0c4cbc6da99831cc94d3d2b2f73cab0bd`（完了時受け入れ対象版: 左記 HEAD + `WP-1`〜`WP-5` 23 ファイル差分＋最新 AOT 3 `.exe`、詳細は `env_manifest.md`） |
| 採用計画 | **初回計画版 `r1`**（`ready` 確定版を採用・全件完了。復元・同一性照合参照: `docs/plan_20261212_cli_multi_persona_mode/env_manifest.md` および `60_review_packet.md`） |
| 利用可能な計画版 | **初回計画版 `r1`**（採用・完了済み） |
| 改訂案 | なし |
| 再計画要求 | なし |
| 現在の作業 / 次の作業 | 全作業完了（稼働中子 agent `0` 件、`WP-1`〜`WP-6`・`ACC-01`・`REL-01` すべて履歴節 `H-05`〜`H-12` へ移記済み） / 利用者へ完了返却（`git commit` / `git push` 等は別途利用者判断） |
| 保留理由 / 再開条件 | なし |
| 反復累積カウント | REQ 差し戻し・確認再実行: 全 REQ 0/3 / ゴール全体 RP: 0/2 |

## 計画成果物マップ（Full 区分）

| 文書 | 担当役 | 保存先 | 状態 |
| --- | --- | --- | --- |
| 元要望・議論決定メモ | 利用者 / leader 整理 | `docs/plan_20261212_cli_multi_persona_mode/00_memo.md` | 完成・保存済み |
| 要望・背景・仮説 | `fm-dev-requirement` | `docs/plan_20261212_cli_multi_persona_mode/10_claim.md` | 完成・照合済み（`PT-01`） |
| 利用場面・範囲・対象外 | `fm-dev-requirement` | `docs/plan_20261212_cli_multi_persona_mode/20_app_requirement.md` | 完成・照合済み（`PT-01`） |
| 要求・受入条件・確認方法 | `fm-dev-requirement` | `docs/plan_20261212_cli_multi_persona_mode/30_requirement.md` | 完成・照合済み（`PT-01`） |
| 全体設計・分割設計書 | `fm-dev-architect` | `docs/plan_20261212_cli_multi_persona_mode/{40_specification.md,42_spec_mode_and_session_routing.md,42_spec_bot_board_kanban_commands.md,42_spec_cli_foundation_and_docs.md}` | 完成・照合済み（`PT-02`） |
| ワークパッケージ・依存・手順 | `fm-dev-taskplanner` | `docs/plan_20261212_cli_multi_persona_mode/41_work_packages.md` | 完成・照合済み（`PT-03`） |
| レビュー所見・対応履歴 | `fm-dev-reviewer` / leader | `docs/plan_20261212_cli_multi_persona_mode/50_review_notes.md` | 完成・`ready` 確認済み（`PT-04`） |
| 検証証跡レポート | `fm-dev-tester` | `docs/plan_20261212_cli_multi_persona_mode/55_verification_report.md` | 完成・`ACC-01` 独立照合済み（`WP-6`） |
| 利用者向けレビュー案内 | Lv.2 plan leader | `docs/plan_20261212_cli_multi_persona_mode/60_review_packet.md` | 完成・保存済み |
| 環境宣言 | Lv.2 plan leader / `fm-dev-release` | `docs/plan_20261212_cli_multi_persona_mode/env_manifest.md` | 完了時受け入れ対象版へ最新化済み（`REL-01`） |
| 進捗管理正本 | Lv.2 implement leader | `docs/plan_20261212_cli_multi_persona_mode/90_status.md` | 完了・`done` 確定同期済み |

## 依頼中・予定作業

| 作業ID | 作業 / 対象REQ・WP | 担当役 / 子agent実行参照 | 開始条件 | 状況 | 成果・次の条件 |
| --- | --- | --- | --- | --- | --- |
| （未了作業なし） | `WP-1`〜`WP-6`, `ACC-01`, `REL-01` すべて完了回収済み（詳細は下記「履歴」節 `H-05`〜`H-12` を参照） | — | — | 完了 | 全体完了（`state: done`）。利用者へ引き渡し済み |

## REQ の実装・受け入れ

| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `REQ-01` | CLI 2 モード判定（Single［Mode A］／Bot［Mode B/C］）、`agent_wire` での Bot Home 自動検出共通化、`--mode auto\|single\|bot`、バナー／プロンプト／`/help` 分離・モード外コマンド明示拒否 | `D-1601`, `D-1602`, `D-1603`, `D-1606`, `D-1610` | 今回実装 | `agent_wire` 単体テスト＋CLI 自動検出／`--mode` 正常・異常系（exit `64`）／モード外拒否テスト＋実機起動観測（詳細は `30_requirement.md` §2 REQ-01） | `E1`, `E2` | `WP-1, WP-2, WP-4, WP-6` | `implemented` | `docs/plan_20261212_cli_multi_persona_mode/55_verification_report.md:"WP6-E1-ALL-TESTS"`, `"WP6-E2-MODE-A"`, `"WP6-E2-MODE-B"` | `pass`（`fm-dev-acceptance` `ACC-01` / `r1`・`aa53cbd0`+`WP-1..5` / 独立再実行 `+197` pass） |
| `REQ-02` | Bot モード対話ターゲット制御（`--persona` 未指定時 `group`、指定時 `1:1`、`/use` 動的切替＆ペルソナ別セッション保持、`group_chat_send` / `group_chat_cancel`、既存バッチ互換） | `D-1603`, `D-1604`, `D-1605` | 今回実装 | `group` 対話・キャンセル、`/use` 往復セッション保持、不在ペルソナ異常系、既存 `--bot-home` バッチ非回帰テスト＋実機観測（詳細は `30_requirement.md` §2 REQ-02） | `E1`, `E2` | `WP-1, WP-2, WP-4, WP-6` | `implemented` | `docs/plan_20261212_cli_multi_persona_mode/55_verification_report.md:"WP6-E1-ALL-TESTS"`, `"WP6-E2-MODE-A"`, `"WP6-E2-MODE-B"` | `pass`（`fm-dev-acceptance` `ACC-01` / `r1`・`aa53cbd0`+`WP-1..5` / 独立再実行 `+197` pass） |
| `REQ-03` | カンバンタスク CLI 操作（Mode B / Mode C 両対応：`list`, `show`, `create`, `update`, `transition`, `next`, `answer`, `continue`, `review`）と `board_event` 可視化 | `D-1607`, `D-1611` | 今回実装 | Mode B/C 双方での `/kanban` 一連操作・`discussionLog` 表示・`board_event` 描画・職務分掌 `EPERM` 等の異常系テスト＋実機観測（詳細は `30_requirement.md` §2 REQ-03） | `E1`, `E2` | `WP-3, WP-4, WP-6` | `implemented` | `docs/plan_20261212_cli_multi_persona_mode/55_verification_report.md:"WP6-E1-ALL-TESTS"`, `"WP6-E2-MODE-A"`, `"WP6-E2-MODE-B"` | `pass`（`fm-dev-acceptance` `ACC-01` / `r1`・`aa53cbd0`+`WP-1..5` / 独立再実行 `+197` pass） |
| `REQ-04` | 共有テキストボード CLI 操作（`/board list \| read \| append \| active`：既定 `mode=append`・`setActive=false`、`created` 明示、応答・エラー・通知での本文非露出、timeout 再試行なし、`--fail-on-error` 連携） | `D-1608`, `D-1611` | 今回実装 | REPL/batch ラウンドトリップ・連続追記・本文非露出検査・`ENOENT` 非ゼロ終了・timeout 送信 1 回検証テスト＋実機観測（詳細は `30_requirement.md` §2 REQ-04） | `E1`, `E2` | `WP-3, WP-4, WP-6` | `implemented` | `docs/plan_20261212_cli_multi_persona_mode/55_verification_report.md:"WP6-E1-ALL-TESTS"`, `"WP6-E2-MODE-A"`, `"WP6-E2-MODE-B"` | `pass`（`fm-dev-acceptance` `ACC-01` / `r1`・`aa53cbd0`+`WP-1..5` / D-2/D-3 実コード照合＆独立再実行 `+197` pass） |
| `REQ-05` | ペルソナ・チャット履歴・ワークスペース操作（`/personas`, `/history`, `/workspace`）と `chat_event` / `persona_event` / `workspace_event` / `team_event` 可視化 | `D-1605`, `D-1609`, `D-1610`, `D-1611` | 今回実装 | `/personas`（HTTP 0 回）・`/history`・`/workspace switch`（モード連動・異常系副作用ゼロ）・全通知描画テスト＋実機観測（詳細は `30_requirement.md` §2 REQ-05） | `E1`, `E2` | `WP-2, WP-4, WP-6` | `implemented` | `docs/plan_20261212_cli_multi_persona_mode/55_verification_report.md:"WP6-E1-ALL-TESTS"`, `"WP6-E2-MODE-A"`, `"WP6-E2-MODE-B"` | `pass`（`fm-dev-acceptance` `ACC-01` / `r1`・`aa53cbd0`+`WP-1..5` / 独立再実行 `+197` pass） |
| `REQ-06` | テスト CLI 足回り改善と既存不具合修正（未知 `/` fail-closed、汎用 `/rpc`、`/diff` リビジョン判定修正、`/reflect` 整合、`--resume-session` 設定同期、`/answer` mid-turn 制御、`--quiet` / `--fail-fast` / `--batch-file` / `--kanban-max-steps`） | `D-1601`, `D-1612`, `D-1613`, `D-1614` | 今回実装 | 未知 `/` LLM 0 回テスト、`/rpc`・`/diff @-`・`/reflect`・`--resume-session`・`/answer` mid-turn・バッチ補助オプション自動テスト＋実機観測（詳細は `30_requirement.md` §2 REQ-06） | `E1`, `E2` | `WP-1, WP-4, WP-6` | `implemented` | `docs/plan_20261212_cli_multi_persona_mode/55_verification_report.md:"WP6-E1-ALL-TESTS"`, `"WP6-E2-MODE-A"`, `"WP6-E2-MODE-B"` | `pass`（`fm-dev-acceptance` `ACC-01` / `r1`・`aa53cbd0`+`WP-1..5` / 独立再実行 `+197` pass） |
| `REQ-07` | 運用前提・現行ドキュメント＆チートシート整備（`README.md` / `README.en.md` 同義の複数 daemon 非サポート・`read` CI 露出注意・`human/human` 監査限界、`docs/ref_cli.md` 更新、`docs/cheatsheet/` 記録、「未再現＝安全」断定ゼロ） | `D-1615` | 今回実装 | `README.md` / `README.en.md` 同義照合、`docs/ref_cli.md` 実装整合、`docs/cheatsheet/index.md` リンク確認、断定表現 `0` 件照合（詳細は `30_requirement.md` §2 REQ-07） | `E3` | `WP-5, WP-6` | `implemented` | `docs/plan_20261212_cli_multi_persona_mode/55_verification_report.md:"WP6-E3-STRUCTURE-DOCS"`, `README.md:"### 運用上の注意"`, `README.en.md:"### Operational Notes"`, `docs/ref_cli.md:"## 2. CLI オプション一覧と終了コード"`, `docs/cheatsheet/shared_board_cli_ops.md:"別プロセス daemon 間の構造リスクと運用前提"` | `pass`（`fm-dev-acceptance` `ACC-01` / `r1`・`aa53cbd0`+`WP-1..5` / 5 文書・日英同義・リンク・過剰断定 0 件独立照合） |
| `REQ-08` | 7 パッケージ Pure-Wire 境界（`E3-1`〜`E3-5`）・デーモン `stdout` 純度・秘密マスク・既存テスト非回帰・単体 AOT 3 `.exe` ＆ `dart run` 両対応維持 | `D-1601`, `D-1602`, `D-1603`, `D-1606`, `D-1616` | 今回実装 | `web:check`、全 7 パッケージ `dart analyze`、`mise run build`、全 `dart test`（`E3-1`〜`E3-5` 含む）、クリーン `PATH` AOT `.exe` ＆ `dart run` 実観測、依存境界照合（詳細は `30_requirement.md` §2 REQ-08） | `E1`, `E2`, `E3` | `WP-1, WP-2, WP-3, WP-4, WP-6` | `implemented` | `docs/plan_20261212_cli_multi_persona_mode/55_verification_report.md:"WP6-E1-WEB-CHECK"`, `"WP6-E1-ANALYZE"`, `"WP6-E1-AOT-BUILD"`, `"WP6-E1-ALL-TESTS"`, `"WP6-E2-MODE-A"`, `"WP6-E2-MODE-B"`, `"WP6-E3-STRUCTURE-DOCS"` | `pass`（`fm-dev-acceptance` `ACC-01` / `r1`・`aa53cbd0`+`WP-1..5` / 独立 `web:check`/`analyze`/`+197` pass・3 `.exe` SHA-256 一致） |

## おまかせ採用解釈の記録

| ID | 論点 | 選択肢 → 採用 → 理由 → 残る制約 |
| --- | --- | --- |
| `OMK-01` | `--mode` オプションと矛盾指定の fail-closed 規則 | **選択肢**: ①矛盾指定を無視して自動フォールバック ／ ②`--mode auto\|single\|bot`（既定 `auto`）とし、`--mode bot` で Bot Home 不在、または `--mode single` と `--bot-home` / `--persona` 同時指定時は exit `64` で即エラー（Bot Home 内での `--mode single` 単独指定は自動検出抑止＝Mode A 強制起動として許容） → **採用**: ② → **理由**: テスト用モード強制を確実に機能させつつ誤フォールバック事故を防ぐため → **残る制約**: `--mode single` 強制時は `/board` 等はモード外拒否となる |
| `OMK-02` | モード別コマンド分離における `/kanban` と `/stack` の扱い | **選択肢**: ①`/kanban` を Single モードでも開放 ／ ②`/use`, `/personas`, `/kanban`, `/board` を Bot モード（Mode B / Mode C 両方）コマンドとして Single モードでは明示拒否し、Single モードは `/stack` を維持、低レベル検証は共通 `/rpc` で提供、`/workspace switch` でモード連動更新 → **採用**: ② → **理由**: モード分離方針と Mode B/C カンバン対応に合致し既存 `/stack` 互換も保てるため → **残る制約**: Single モードから `board_*` を生検証する際は `/rpc board_list` 等を使う |
| `OMK-03` | Bot モード `group` 既定時の基準セッション保持と既存バッチ互換 | **選択肢**: ①`group` 中はセッションを持たず `/context` 等をエラー化 ／ ②`--persona` 未指定（送信先=`group`）でも代表ペルソナ（`default`）の基準セッションを保持し、通常入力は `group_chat_send` へ送りつつ `/context`, `/reload`, `/skills`, `/growth`, `/status` 等の既存バッチコマンドを後方互換で動作させる → **採用**: ② → **理由**: 既定グループチャット送信と既存 `--bot-home` バッチ非回帰を両立させるため → **残る制約**: `group` 中は各ペルソナの設定モデルが使われる旨を表示で明確化する |
| `OMK-04` | `/board` サブコマンド核と `--file` 入力・安全既定値 | **選択肢**: ①stdin から複数行読込 ／ ②`StdinLineRouter` と競合しない `/board append [boardId] --file <path>`（UTF-8）を標準とし、CLI 既定を `mode=append`, `setActive=false` に固定 → **採用**: ② → **理由**: 承認・mid-turn stdin ルーティングと干渉せず REPL/batch 双方で決定論的かつ安全に追記できるため → **残る制約**: 全般の JSONL バッチ出力策定（元議事録 P1）は合意通り対象外 |
| `OMK-05` | `/diff` のリビジョン vs タスク ID ハイブリッド解決 | **選択肢**: ①常に `rev` 送信 ／ ②明示 `--rev` / `--task` フラグを備えつつ、単一引数 `<arg>` は既知タスク／カードに存在すれば `taskId`、それ以外は `rev` として `_fm_agent_os/jj_diff` に渡す → **採用**: ② → **理由**: 既存 `/diff <taskId>` 互換を維持しつつ `/diff @-` が `TASK_NOT_FOUND` で失敗する既存バグを解消できるため → **残る制約**: タスク ID と同名の jj リビジョンが共存する場合は `--rev` / `--task` で明示する |
| `OMK-06` | `/board read` のヘッダ表示／`--raw` 生出力両立と `--resume-session` コールド復元補強 | **選択肢**: ①常にヘッダなし本文のみ ／ ②既定はメタデータヘッダ＋本文＋終了フッタで複数行バッチ境界を判別可能にし、`--raw` 指定時は余分な文字を一切付加せず `contentMarkdown` を生出力する。併せて新規子デーモン起動時の `--resume-session <id>` 復元のため `AcpServer.requireOrReloadSession` の `hintStateRootDir` 解決と `onStatus` の `configOptions` 返却を最小追加 → **採用**: ② → **理由**: REPL 視認性と厳密一致検証を両立し、ダミーセッション生成なしで `--resume-session`（`REQ-06`）を成立させるため → **残る制約**: ACP 標準メソッド（`session/new` 等）のルートキー集合は一切変更しない |

## 履歴

```text
H-01 / PT-01（要求整理・現行実装事実照合・A/B 判定・REQ-01〜REQ-08 定義 / 10_claim.md, 20_app_requirement.md, 30_requirement.md）:
担当 / 実行参照 / 対象版: fm-dev-requirement / conversation://f4f69a6a-35a1-4f0b-ba71-5152a267690c / Git HEAD aa53cbd0c4cbc6da99831cc94d3d2b2f73cab0bd
結果 / 証跡への参照: 完了。docs/plan_20261212_cli_multi_persona_mode/{10_claim.md,20_app_requirement.md,30_requirement.md} を保存・実体照合済み。REQ-01〜REQ-08（全8件一意、すべて「今回実装」）を確定し、利用者判断待ち（区分 B）= 0 件、おまかせ採用解釈 OMK-01〜OMK-05、設計引き継ぎ技術境界 A-01〜A-05 を特定。
未了・次の引き渡し: PT-02（fm-dev-architect による 40_specification.md / 42_spec_*.md 詳細設計策定）へ引き渡し。

H-02 / PT-02（全体設計・分割詳細仕様・D-1601〜D-1616 策定 / 40_specification.md, 42_spec_mode_and_session_routing.md, 42_spec_bot_board_kanban_commands.md, 42_spec_cli_foundation_and_docs.md）:
担当 / 実行参照 / 対象版: fm-dev-architect / conversation://5cdf79e6-39ae-4409-8977-9bd3a3b8a8e0 / Git HEAD aa53cbd0c4cbc6da99831cc94d3d2b2f73cab0bd
結果 / 証跡への参照: 完了。40_specification.md（14,765 bytes < 15 KB）および 3 本の 42_spec_*.md を保存・実体照合済み。全設計 ID D-1601〜D-1616（16件一意）と REQ-01〜REQ-08 の 100% 網羅、Pure-Wire E3-1〜E3-5 準拠、既存 119 テストとの後方互換（期待値変更不要）を確認し、細部解釈 OMK-06 を記録。
未了・次の引き渡し: PT-03（fm-dev-taskplanner による 41_work_packages.md ワークパッケージ分解）へ引き渡し。

H-03 / PT-03（ワークパッケージ分解・排他ファイル所有権・依存 DAG・確認手順策定 / 41_work_packages.md）:
担当 / 実行参照 / 対象版: fm-dev-taskplanner / conversation://d3d824a7-e695-4d33-b03e-33f11c30d04d / Git HEAD aa53cbd0c4cbc6da99831cc94d3d2b2f73cab0bd
結果 / 証跡への参照: 完了。docs/plan_20261212_cli_multi_persona_mode/41_work_packages.md を保存・実体照合済み。全 23 変更ファイル（製品 12・文書 5・新規テスト 6）を WP-1〜WP-6（WP-1 -> {WP-2 || WP-3} -> WP-4 -> WP-5 -> WP-6）へ排他重複 0 件で分解し、全 WP 完了時点での単独コンパイル成立性を確認。
未了・次の引き渡し: PT-04（fm-dev-reviewer による独立計画レビューと 50_review_notes.md 作成）へ引き渡し。

H-04 / PT-04（独立計画準備完了レビュー / 50_review_notes.md）:
担当 / 実行参照 / 対象版: fm-dev-reviewer / conversation://c9e0f033-16a7-4ecf-8ce8-b8c50a61d1b8 / Git HEAD aa53cbd0c4cbc6da99831cc94d3d2b2f73cab0bd・初回計画版 r1
結果 / 証跡への参照: 完了（総合ゲート判定 ready: Critical 0 件 / Must-fix 0 件 / 任意改善 Suggest 2 件 [RV-001, RV-002]）。全計画文書と基準版実コード・既存 119 テスト・E3-1〜E3-5 純度テストを直接突合し阻害事項 0 件を確認。RV-001・RV-002 は通常モード規律に従い 50_review_notes.md §4 に見送り記録保持（実装時任意補足可）として確定。詳細は docs/plan_20261212_cli_multi_persona_mode/50_review_notes.md を参照。
未了・次の引き渡し: Lv.2 plan leader が 60_review_packet.md・env_manifest.md・90_status.md・docs/plan_index.md を整備し、利用者へ ready を返却。次工程 fm-dev-implement にて WP-1 から実装開始可能。

H-05 / WP-1（先行基盤：agent_wire モード解決＆ランチャ拡張・KanbanCliRunner 委譲・AcpServer resume 補強・CliSessionState / REQ-01, REQ-02, REQ-06, REQ-08）:
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://7c78a194-7d88-4730-ba96-ff97faa0dd03 / Git HEAD aa53cbd0 + WP-1 排他 9 ファイル
結果 / 証跡への参照: 完了（差分照合済み）。dart analyze 3 パッケージ 0 issues、agent_wire/test 25 pass、kanban_workbench_server_test 14 pass、cli_state_and_server_resume_test 5 pass、acp_server_test 9 pass、Stage 3 E3 5 pass（全件 0 fail / 0 skip）。
未了・次の引き渡し: 共有作業ツリーにて WP-2 と WP-3 を 2 並列起動。

H-06 / WP-2（/use・/personas・/history・/workspace コマンドモジュール / REQ-01, REQ-02, REQ-05, REQ-08）:
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://475b03ef-ff07-4abb-a647-698d01ef04d9 / Git HEAD aa53cbd0 + WP-1 + WP-2 排他 2 ファイル
結果 / 証跡への参照: 完了（WP-3 との合流差分照合済み・競合 0 件）。dart analyze 0 issues、cli_personas_history_workspace_test.dart 10 pass、E3-5 1 pass。
未了・次の引き渡し: WP-3 完了後に WP-4 へ合流引き渡し。

H-07 / WP-3（/kanban 9 種 & /board 4 種［D-2/D-3］コマンドモジュール / REQ-03, REQ-04, REQ-08）:
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://150eddec-8f60-4aab-8ed4-22f18c8b1e8a / Git HEAD aa53cbd0 + WP-1 + WP-3 排他 2 ファイル
結果 / 証跡への参照: 完了（WP-2 との合流差分照合済み・競合 0 件）。dart analyze 0 issues、cli_kanban_and_shared_board_test.dart 5 pass、E3-5 1 pass。
未了・次の引き渡し: WP-2 完了後に WP-4 へ合流引き渡し。

H-08 / WP-4（CLI コア 3 ファイル統合・group 対話・全 9 通知・/rpc・4 修正・batch 補助 / REQ-01..06, REQ-08）:
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://d35ee816-f10d-4b77-ba99-3e6303be7866 / Git HEAD aa53cbd0 + WP-1..4 排他 18 ファイル
結果 / 証跡への参照: 完了（差分照合済み）。dart analyze packages/agent_acp 0 issues、新規 CLI 5 スイート 31 pass、既存 CLI 5 スイート無修正 26 pass、Stage 3 E3 5 pass（全件 0 fail / 0 skip）。
未了・次の引き渡し: WP-5（現行文書＆チートシート整備）へ引き渡し。

H-09 / WP-5（README 日英・docs/ref_cli.md・shared_board_cli_ops チートシート整備＆実装突合 / REQ-07）:
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://5c104af6-81df-4596-8a8c-f7fae6ff5bf4 / Git HEAD aa53cbd0 + WP-1..5 全 23 ファイル
結果 / 証跡への参照: 完了（差分照合済み）。buildArgParser 26/26 一致、スラッシュコマンド 32/32 一致、README 日英同義、cheatsheet リンク実在、過剰断定語 0 件。
未了・次の引き渡し: WP-6（fm-dev-tester 全体最終検証）へ引き渡し。

H-10 / WP-6（最終統合検証：全 7 pkg 解析・AOT 3 .exe 再ビルド・全 125 テスト・形態 A/B 実機観測 / REQ-01..08）:
担当 / 実行参照 / 対象版: fm-dev-tester / conversation://af29ab1d-5727-4253-892b-108048f21a9c / Git HEAD aa53cbd0 + WP-1..5 全 23 ファイル＋最新 AOT 3 .exe
結果 / 証跡への参照: 完了。docs/plan_20261212_cli_multi_persona_mode/55_verification_report.md に全証跡を保存（web:check OK、全 7 pkg dart analyze 0 issues、mise run build 3 .exe 再生成、全 125 ファイル --concurrency=4 +830 pass 0 fail / 0 skip、形態 A dart run & 形態 B クリーン PATH 単体 acp_cli_client.exe E2 実機全シナリオ一致、E3 構造・文書照合一致、.planworks/ 残存 0 件）。
未了・次の引き渡し: 独立受け入れ判定 ACC-01（fm-dev-acceptance）へ引き渡し。

H-11 / ACC-01（独立受け入れ判定・環境宣言同一性独立照合 / REQ-01..08 全 8 件）:
担当 / 実行参照 / 対象版: fm-dev-acceptance / conversation://c72f6ff5-2ce8-49b8-b49b-64af81beff92 / Git HEAD aa53cbd0 + WP-1..5 全 23 ファイル＋最新 AOT 3 .exe（採用計画版 r1）
結果 / 証跡への参照: 完了（REQ-01〜REQ-08 全 8 件 pass / Critical 0 / Must-fix 0 / Suggest 0）。計画文書 11 ファイル SHA-256・3 .exe SHA-256・125 テストファイル数・pubspec.yaml & agent_acp.dart 無変更・5 文書過剰断定 0 件・.planworks/ 0 件を独立照合一致し、変更 3 パッケージ全 34 ファイル +197 pass・web:check・dart analyze・acp_cli_client.exe スポット実行を独立再実行確認。
未了・次の引き渡し: 完了処理 REL-01（fm-dev-release）へ引き渡し。

H-12 / REL-01（完了処理・env_manifest.md 完了時最新化・引き渡し最終整合確認）:
担当 / 実行参照 / 対象版: fm-dev-release / conversation://747501cb-cefb-4394-ae29-1cdb03467cdb / 受け入れ対象版（aa53cbd0 + WP-1..5 全 23 ファイル＋最新 AOT 3 .exe）
結果 / 証跡への参照: 完了。docs/plan_20261212_cli_multi_persona_mode/env_manifest.md:"REL-01" を受け入れ対象版・3 .exe SHA-256・125 テスト資産へ最新化し、現行 5 文書全リンク切れ 0 件・.planworks/ 0 件・git status 整合を確認。公開・commit・push は範囲外として未実施。
未了・次の引き渡し: Lv.1 / Lv.2 leader が 90_status.md を done、docs/plan_index.md の state/completed を転記して利用者へ完了返却。
```
