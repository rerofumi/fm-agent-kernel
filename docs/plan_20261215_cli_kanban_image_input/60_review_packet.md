# 60_review_packet.md — 利用者向けレビュー案内（CLI / kanban-app 画像入力対応）

- **プランディレクトリ**: `docs/plan_20261215_cli_kanban_image_input/`
- **計画版 / 状態**: 初回計画版 `r1` / **`ready`**（独立計画レビュー `PT-04` の結果: `Critical` 0 件 / `Must-fix` 0 件 / `Suggest` 5 件。`Suggest` 5 件は leader が意味変更のない明確化として反映）
- **区分**: `Full`（利用者指定）/ `worklog: disabled`
- **基準ソース版**: 製品コード `73670d2d0c00c628ab368db604a152d11e1ba15c`（「image reading implement」）＋空チェンジ `318a68a742a18e039b0deb3b398ed9f4fe7facc4`（計画文書は作業チェンジ `zusnnrpkoqwz`）

---

## 1. 利用者の判断事項（最初にご確認ください）

- **実装開始前に必要な新規のご判断**: **なし（`0` 件）**
  - ご回答いただいた区分 B はすべて要求・設計・WP に反映済みです（**B-1=1a / B-2=2a / B-3=3a / B-4=4a / B-5=5a**）。
  - 区分 A（`A-01`〜`A-08`）は設計で解消済み、`A-09` は `B-4=4a` により不要、未決は 0 件です。
  - 独立計画レビュー（`PT-04`）で進行を妨げる所見はありません（`Critical` / `Must-fix` 0 件）。このまま次工程 `fm-dev-implement`（`WP-1` から着手）へ進行可能です。

- **設計で確定した主要判断（確認のみ・変更希望がある場合のみお知らせください）**:

| 論点 | 確定した設計（採用） | 理由・利用者への効果 |
| :--- | :--- | :--- |
| **CLI 画像添付（B-1=1a）** | `/attach <path>`（複数回で最大 4 枚）、`/attachments` 一覧、`/detach [index]` 解除、画像のみターンは `/send`。本文行送信で本文＋画像。空行読み飛ばしは従来どおり | 既存 REPL・`--batch-file` と完全整合。既存の空行仕様を壊さない |
| **CLI 事前検査（REQ-03）** | 存在・読取・拡張子→MIME・枚数・単体サイズ・ターン合計サイズを送信前に検査し RPC を送らない。上限定数は `agent_drivers` の `InlineImageIngestor` 定数を直接参照（再定義しない） | OOM と無駄な RPC を防ぎ、サーバ検証の二重実装をしない。値の二重管理なし |
| **kanban HTTP API（REQ-04）** | `/api/chat/send`・`/api/chat/group/send` が任意 `images`（`{mimeType, data}` の Map 配列）を受理し、`message` を任意化（両方空なら 400）。`images` 型検証 400、本文サイズ上限 18 MiB（サーバ上限 16,777,216 base64 文字＋JSON エンベロープ 2 MiB から導出）超過は 413 | `session/prompt` / `group_chat_send` の既存契約へ最小変換。既存 CSRF/Origin・`_sendJson` redactor 経路・loopback 限定は不変 |
| **kanban Web UI（B-2=2a / B-3=3a）** | ファイル選択ボタン＋ドラッグ＆ドロップ、送信前にサムネイルプレビュー（`FileReader.readAsDataURL` の `data:` URL、CSP `img-src 'self' data:` は不変）、削除ボタン、4 枚上限。履歴は `metadata.images` のメタのみ表示（画像バイト再表示なし）。既存 8 JS ファイルへ収め `mise run web:embed` → `web:check` | CSP を緩めずセキュリティ境界を維持。新規 JS ファイル・新規依存なし。画像バイトの下り経路を作らない |
| **検証上限（B-5=5a）** | 合格必須は **E1（自動テスト・`analyze` / `web:check` / `test` / `build`）＋ E2（実 daemon の画像付き 1 ターン観測 2 件）＋ E3（構造・依存・文書照合）**。実ブラウザ手動は対象外（実施すれば記録） | この環境で決定論的に完結し、人手待ちを発生させない |

---

## 2. 誰のどんな操作・結果がどう変わるか

1. **CLI から画像を見せて質問できる（`REQ-01`, `REQ-02`, `REQ-03`）**
   - REPL または `--batch-file` / `--batch-commands` で `/attach shot.png` → 本文送信（または `/send` で画像のみ）とすると、`session/prompt` の `prompt` 配列に image ブロック（`mimeType` + 生 base64、`data:` 接頭辞なし、`uri` なし）が入り、daemon が検証・EXIF 除去・Blob 保存・モデル投影を行う。
   - Single Agent モード・Bot モード 1:1・グループチャット（`group_chat_send` の `images`）のすべてで同じ添付操作が使える。送信成功後は添付がクリアされ、失敗時は保持される。
   - 存在しないパス、4 枚超過、5 MiB 超過、非対応形式、添付後のファイル削除・変更は、RPC を送らずに `[Attach Error] ...` で表示される。
2. **kanban-app のブラウザから画像を添付して送信できる（`REQ-04`, `REQ-05`）**
   - 中央ペインのチャット入力に「画像を添付」ボタンとドラッグ＆ドロップが加わり、送信前にサムネイル・ファイル名・サイズが表示される。本文が空でも画像 1〜4 枚で送信できる。
   - `/api/chat/send` と `/api/chat/group/send` が `images` を受理し、既存の `session/prompt` / `group_chat_send` 契約へ渡す。添付なしの既存リクエストは完全に非回帰。
3. **送信済み画像が履歴で分かる（`REQ-06`）**
   - 履歴エントリの `metadata.images` を使い、`🖼 N 枚` と各画像の `mimeType WxH`・バイト数のチップが表示される（画像バイトの再表示は行わない）。
4. **非露出・純度・現行文書を維持する（`REQ-07`, `REQ-08`, `REQ-09`）**
   - CLI 出力・HTTP 応答・WS 通知に画像 base64 を含めない。`agent_workbench` の engine 依存 0・web 資産の `http(s)://` 禁止・`loopbackIPv4` 限定・`kanban_csrf.dart` の CSP 不変を維持。
   - `docs/ref_cli.md` と `docs/ref_app.md` に確定した操作・API・制約を追記する（`docs/ref_kernel.md` / `acp_protocol.md` は daemon 無変更のため対象外）。

---

## 3. 範囲・対象外・維持制約

- **今回実装範囲**: `REQ-01`〜`REQ-09`（`D-001`〜`D-024`、`WP-1`〜`WP-6`: `{WP-1 || WP-2 || WP-3} -> WP-4 -> WP-5 -> WP-6`、編集ファイル所有権の重複 0 件）。変更予定ファイル 13 点（新規製品ファイルなし）＋テスト。
- **対象外（今回実装・検証に含めないもの）**:
  1. カンバンカード・ボード・共有ボード操作への画像添付（`B-4=4a`）
  2. 送信済み画像の画像バイト再表示（配信エンドポイント新設・daemon 読み出し RPC 追加なし、`B-3=3a`）
  3. クライアント側の画像変換（縮小・再エンコード・回転補正）、外部画像 URI 取得、キャプション編集 UI
  4. 実ブラウザ手動操作確認（`B-5=5a`）、E2E 全件再実行、性能・スループット測定、E4 評価
  5. カーネル・ドライバ・ACP サーバ側の変更、新規外部依存、新しい性能数値目標
- **必須維持制約**: daemon/kernel/drivers/runtime 無変更、新規依存なし（`pubspec.yaml` 無変更）、`kanban_csrf.dart` の CSP 不変、web 資産と `kanban_ui_assets.dart` に `http(s)://`・`xmlns=` を書かない、`loopbackIPv4` 限定、`embed_web_assets.dart` と `expectedWebJsFiles`（8 ファイル固定）不変。

---

## 4. 独立レビューの結論と実装時の確認点

- **独立計画レビュー（[50_review_notes.md](./50_review_notes.md) `PT-04`）の結論**: **進行可能（`ready` へ進めてよい）**。`Critical` 0 / `Must-fix` 0 / `Suggest` 5（`RV-001`〜`RV-005`）。
  - 実コード確認 8 論点（CLI スラッシュコマンド／`_dispatchLine` と空行読み飛ばし／`kanban_server` 2 ルートと `_readJsonBody`・`_sendJson`／bridge 2 メソッド署名／CSP／`expectedWebJsFiles` 8 件／E3-4 の検査／`InlineImageIngestor` 定数値）がすべて設計と一致。
  - `Suggest` 5 件は leader が意味変更のない明確化として反映済み（E2 一時物の `.planworks/` 置き場、REQ ID 引用時のプラン名併記、E2 対象 REQ の明記、`FILE_UNREADABLE` 重複検査の注記、「受容」根拠の補記）。
- **未確認（実装工程で確認、進行は妨げない）**: 実 daemon E2 観測（`WP-4`）、`mise run` 群の実行結果（`WP-3` / `WP-4`）、既存 CLI/UI テストの非回帰（`WP-1` / `WP-3`）、18 MiB 上限導入後の `/api/*` 全体非回帰（`WP-4`）、3 `.exe` 再生成（`WP-4`）。実ブラウザ `data:` URL 描画は `B-5=5a` により合格必須外（未確認のままでも合格条件にしない）。
- **実装時の注意**:
  - `web/**` と `kanban_ui_assets.dart` に `http(s)://` / `xmlns=` を書かない。`kanban_server.dart` に `anyIPv4` / `0.0.0.0` を書かない。web JS に `innerHTML` 等を書かない。HTML にインラインイベント属性を書かない。CSS に `grid-template-columns: repeat(3` を書かない。
  - `WP-3` は `mise run web:embed` → `mise run web:check` を必須手順とする（`kanban_ui_assets.dart` は手編集しない）。
  - REQ ID は本プランの `30_requirement.md` を指す。直前プラン（`plan_20261215_image_input`）の REQ と同一 ID のため、引用時はプラン名を併記する。
  - 実行環境の sanitized `PATH` に `dart` が無い場合は `mise exec -- dart ...` を使う（計画上の正は `mise run ...`）。

---

## 5. 正本文書への案内リンク

| 文書 | 役割 | リンク |
| :--- | :--- | :--- |
| 要望・背景・現行コード調査 | 元要望、カーネル側既存契約、CLI/kanban 現状、仮説・不確実性（`PT-01`） | [10_claim.md](./10_claim.md) |
| 利用場面・範囲 | シナリオ S1〜S8、対象環境、範囲・対象外（`PT-01` / `PT-01b`） | [20_app_requirement.md](./20_app_requirement.md) |
| 要求・受入条件正本 | `REQ-01`〜`REQ-09` の受入条件・確認方法（E1/E2/E3）・検証範囲・未決（`PT-01b`） | [30_requirement.md](./30_requirement.md) |
| 全体設計 | コンポーネント境界、`D-001`〜`D-024`、共通契約、変更箇所、採用理由、A-01〜A-08 解消（`PT-02`） | [40_specification.md](./40_specification.md) |
| 詳細仕様①（CLI） | `/attach` 解析、事前検査、`/send`、`_dispatchLine`/`_dispatchTurn`、ペイロード、E1/E2 手順（`D-001`〜`D-010`） | [42_spec_cli_attachments.md](./42_spec_cli_attachments.md) |
| 詳細仕様②（HTTP/bridge） | `images` 入力契約、`message` 任意化、本文 18 MiB 上限（413）、bridge 変換、非露出、E1/E2 手順（`D-011`〜`D-017`） | [42_spec_kanban_http_and_bridge.md](./42_spec_kanban_http_and_bridge.md) |
| 詳細仕様③（Web UI） | 添付バー DOM、MIME フォールバック、`data:` プレビュー、送信・履歴チップ、静的アサーション手順（`D-018`〜`D-023`） | [42_spec_kanban_web_ui.md](./42_spec_kanban_web_ui.md) |
| 詳細仕様④（検証・文書） | 非露出・純度・ビルド確認手順、E3-1〜E3-5、現行文書の更新節（`D-017`, `D-024`） | [42_spec_verification_and_docs.md](./42_spec_verification_and_docs.md) |
| ワークパッケージ計画 | `WP-1`〜`WP-6`、REQ→WP 対応、依存 DAG、編集ファイル所有権、E2 実施ポイント（`PT-03`） | [41_work_packages.md](./41_work_packages.md) |
| 独立レビュー所見 | `PT-04` の判定・所見 `RV-001`〜`RV-005`・leader 対応記録・未確認 | [50_review_notes.md](./50_review_notes.md) |
| 環境宣言 | 基準ソース版・計画文書の版参照と照合方法 | [env_manifest.md](./env_manifest.md) |
| 進捗管理正本 | 現在の工程・成果物マップ・REQ 受入表・履歴 | [90_status.md](./90_status.md) |
