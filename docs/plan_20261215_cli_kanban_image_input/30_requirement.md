# 30_requirement.md — 要求・受け入れ条件・確認方法・適用制約・未決事項（CLI / kanban-app 画像入力対応）

- **プラン**: `docs/plan_20261215_cli_kanban_image_input/`
- **要望・現状調査**: [10_claim.md](./10_claim.md) / **利用場面・範囲**: [20_app_requirement.md](./20_app_requirement.md)
- **進捗管理正本**: [90_status.md](./90_status.md)
- **直前プラン（サーバ側正本）**: `docs/plan_20261215_image_input/30_requirement.md`（`REQ-01`〜`REQ-09`）、同 `42_spec_drivers_vision_and_acp_chat.md` §3・§4

---

## 0. 前提（REQ の状態・ID 一意性・非機能の規律）

- **REQ の状態**: `REQ-01`〜`REQ-09` の全 9 件を `今回実装` とする（`未確定` 0 件、`REQ` ID の重複 0 件）。
- **区分 B の解消（受け入れ条件の確定）**: 利用者回答（2026-12-15）**B-1=1a / B-2=2a / B-3=3a / B-4=4a / B-5=5a** により区分 B はすべて解消した。**§2 の全 REQ の受け入れ条件と §4 の検証範囲は確定済み**であり、受け入れ確定を待つ項目は残っていない（採用案・回答日・反映先は §6.2）。未決として残るのは §6.1 の区分 A（設計・調査で解けるもの）のみ。
- **非機能の規律**: 利用者から速度・レイテンシ等の改善要求は無いため、**新しい性能数値目標や品質水準は新設しない**。適用するのは、サーバ側既存上限（§1）と、既存の純度・ビルド・アセット同期制約（`REQ-08`）のみ。
- **重複実装しない前提**: 画像の検証規則（枚数・サイズ・解像度・形式・EXIF 除去・クオータ）の正本は daemon 側 `InlineImageIngestor` / `FileMediaBlobStore` にあり、クライアントは同じ検査を再実装しない。クライアントが受け持つのは、巨大 base64 を作らない事前検査と、サーバエラーの提示に限る。

## 1. 適用される既存契約（サーバ側正本・今回は変更しない）

| 項目 | 契約値 | 根拠 |
| --- | --- | --- |
| `session/prompt` 画像ブロック | `{'type': 'image', 'mimeType': 'image/png'\|'image/jpeg'\|'image/webp', 'data': '<生 base64>'}`、任意 `caption` | `docs/ref_kernel.md`、`docs/cheatsheet/acp_protocol.md`、`session_rpc_handlers.dart` の `extractPromptInput` |
| 画像のみターン | テキストが空でも画像 1〜4 枚で受理。テキストも画像も 0 件は `-32602` | 同（`onSessionPrompt` の `userInput.isEmpty && rawImageBlocks.isEmpty` 判定） |
| `group_chat_send` 画像 | 引数 `images` 配列（同じ要素構造）。`message` は任意化され、本文も画像も無い場合のみ拒否 | `docs/ref_kernel.md`、`chat_rpc_handlers.dart`、`packages/agent_runtime/lib/src/chat/group_chat_orchestrator.dart` |
| 枚数・サイズ・形式 | 1〜4 枚/ターン、5 MiB/枚、12 MiB/ターン、4096px、16 MP、20:1、PNG/JPEG/WebP のみ。`uri` と `data:` 接頭辞は拒否 | `inline_image_ingestor.dart`（定数 `maxImagesPerTurn` / `maxDecodedBytesPerImage` / `maxTotalDecodedBytesPerTurn`） |
| 保存先・クオータ | `<stateRootDir>/.agent_os/media/<encodedContextId>/<sha256>.<ext>`、`100 MiB / 50 枚` で `EDQUOT: MEDIA_QUOTA_EXCEEDED` | `docs/ref_kernel.md`、同ファイル |
| 履歴 | `_fm_agent_os/chat_history` の `metadata.images`（メタのみ、base64 非出力）。要素は `ImageAttachmentRef` の JSON で `mimeType` / `width` / `height` / `byteLength` 等を持つ。画像のみ発言の `text` は `[Attached N image(s)]` | `docs/ref_kernel.md`、`packages/agent_domain/lib/src/chat_timeline_entry.dart`（`metadata` が `toJson` に含まれる）、`session_rpc_handlers.dart` の履歴追記 |
| エラー対応 | `EINVAL` → JSON-RPC `-32602`、`EDQUOT` → `-32000` | 直前プラン `42_spec_drivers_vision_and_acp_chat.md` §3.2 |

## 2. 要求一覧と受け入れ条件（`今回実装`）

| ID | 要求・根拠 | 受け入れ条件 | 確認方法 / 証跡区分 |
| --- | --- | --- | --- |
| **REQ-01** | **CLI（1:1 / Single Agent モード）でローカル画像を添付して 1 ターン送信できる**<br>根拠: 元要望、`docs/ref_kernel.md` の `session/prompt` 行、`acp_cli_runner.dart` `_dispatchLine`（現行は text ブロック 1 個のみ）、利用者回答 B-1=1a | 1. `/attach <path>` で添付してから本文行を送信すると、`session/prompt` の `prompt` 配列に `{'type': 'image', 'mimeType': ..., 'data': ...}` が 1〜4 個含まれ、`data` はファイルバイトの標準 base64 と一致し、`data:` 接頭辞と `uri` キーを含まない。<br>2. 本文があるときは text ブロックが共存する。**本文が空で画像 1〜4 枚のときは、明示コマンド `/send` で画像のみのターンとして送信できる**（添付済み状態で本文行を送ると本文＋画像で送信し、空行の読み飛ばしは従来どおり維持する）。<br>3. 送信成功後、添付はクリアされ次の送信に持ち越さない。<br>4. 添付が無いときの送信ペイロード（text ブロック 1 個、`sessionId`、その他既存要素）は現行と同一。 | **E1**: mock daemon が受信した `prompt` を受領検証する自動テスト（既存の `cli_*_test.dart` と同形式）。<br>**E2**: 実 daemon に対して画像付き 1 ターンを実行し、`_fm_agent_os/chat_history` の `metadata.images` と `.agent_os/media/<encodedContextId>/<sha256>.<ext>` の生成を観測。 |
| **REQ-02** | **CLI グループチャット（Mode B/C の group ターゲット）でも同じ添付操作で送信できる**<br>根拠: 元要望、`docs/ref_kernel.md` の `group_chat_send` 行、`acp_cli_runner.dart` `_dispatchGroupChatTurn`（現行は `message` のみ）、利用者回答 B-1=1a | 1. group ターゲット時の送信で、`_fm_agent_os/group_chat_send` の `images` 配列に `{mimeType, data}` の Map が 1〜4 個入る。<br>2. 本文が空でも画像 1〜4 枚のときは `/send` で送信できる（空行の読み飛ばしは従来どおり維持する）。<br>3. 添付操作は REQ-01 と同一（`/attach <path>` を複数回で最大 4 枚、`/attachments` で一覧、`/detach` で解除）。<br>4. 添付が無いときの `group_chat_send` 引数（`sessionId` / `agentHomeDir` / `cwd` / `message`）は現行と同一。 | **E1**: mock daemon で `group_chat_send` の `images` を検証。<br>**E2**: 実 daemon へ画像付きグループ送信を行い、ラウンドの完走と `chat:group` 履歴の `metadata.images` を観測。 |
| **REQ-03** | **CLI の添付に対する事前検査とエラー提示（非汚染）**<br>根拠: §1 のサーバ上限、OOM 回避、`agent_acp` が `agent_drivers` に依存する事実（定数参照可能） | 1. 存在しない／読めないパスを添付しようとした場合、RPC を送らずにエラーを表示し、添付状態を変化させない。<br>2. 1 ターンの添付が 4 枚を超える場合、又は 1 ファイルがデコード後 5 MiB を超えるとクライアントが判断できる場合は、RPC を送らずにエラーを表示する。判定に使う上限値は `InlineImageIngestor` の定数と一致させ、独自値を新設しない（参照方法は A-08）。<br>3. サーバが返した `-32602` / `-32000`（`EINVAL` / `EDQUOT`）は既存のエラー表示形式で表示し、メッセージに base64 を含めない。<br>4. 送信に失敗しても後続の操作（再送信、`/quit`）が継続できる。 | **E1**: 添付操作の異常系・境界値（4 枚 / 5 枚 / 5 MiB 超）とエラー表示の自動テスト。 |
| **REQ-04** | **kanban-app の HTTP API が画像添付を受理する**<br>根拠: 元要望、`kanban_server.dart` の `/api/chat/send`・`/api/chat/group/send`（現行は `message` 必須）、`kanban_acp_bridge.dart` の `sendChatPrompt`、`kanban_acp_bridge_renewal.dart` の `sendGroupChat` | 1. `/api/chat/send` が任意の `images` 配列（`{mimeType, data}` の Map 1〜4 個）を受理し、bridge が `session/prompt` の `prompt` に image ブロックを追加する。<br>2. `/api/chat/group/send` も同様に `images` を受理し、`_fm_agent_os/group_chat_send` の `images` へ渡す。<br>3. `message` は任意化され、`message` が空かつ `images` が空のときだけ HTTP 400 を返す。`message` が空で `images` 1〜4 枚は受理される。<br>4. `images` が配列でない／要素が Map でない場合は HTTP 400 を返し、daemon へ送信しない。<br>5. 既存の CSRF / Origin 検査、ループバック限定、`_sendJson` の redactor 経由、応答の既存フィールド（`ok` / `sessionId` / `personaId` / `contextId` / `turnSummary` 等）を維持する。<br>6. 添付なしの既存リクエスト／応答は完全に非回帰。 | **E1**: `packages/agent_workbench/test/kanban_workbench_server_test.dart` 系の HTTP テスト（受理／400／既存フィールド）＋ HTTP から daemon への送信 payload を捕捉する単体テスト。<br>**E2**: 実 daemon へ画像付き 1 リクエストを投げ、応答と履歴を観測。 |
| **REQ-05** | **kanban Web UI で画像を添付して送信できる（1:1 とグループ）**<br>根拠: 元要望、`web/js/04_pane_center_chat.js` の `submitChatMessage()`（現行は空本文を送らない）、`web/index.html`（添付 UI なし）、CSP `img-src 'self' data:`、利用者回答 B-2=2a | 1. 添付操作は**ファイル選択ボタンとドラッグ＆ドロップ**で、ローカル画像を 1〜4 枚選べる。4 枚を超える追加は UI で拒否し理由を表示する。<br>2. 送信前に**サムネイルプレビュー、削除ボタン、ファイル名・サイズ表示**が表示される。プレビューは CSP（`img-src 'self' data:`）の範囲で表示できること（A-07）。具体的な方式（`data:` URL 等）は設計に委ねる。<br>3. 「送信」で `message`（空可）と `images` が `/api/chat/send` 又は `/api/chat/group/send` へ POST され、成功後に添付欄と送信前プレビューがクリアされる。<br>4. 本文が空で画像がある場合に送信できる。画像も本文も無い場合は送信しない（現行どおり）。<br>5. 失敗時（HTTP 400 / RPC エラー）は既存のエラー表示手段で通知し、送信前の添付・本文を失わない。<br>6. Web アセットは `mise run web:embed` で再生成され、`mise run web:check` が一致する。web 資産内に `http(s)://` の外部 URL を追加しない（E3-4）。 | **E1**: HTML/JS の静的アサーション（既存 `kanban_workbench_ui_test.dart` と同形式）＋ HTML 配信と送信ペイロードの HTTP レベル検証。<br>実ブラウザでの手動操作確認は B-5=5a により合格必須に含めない（対象外。実施すれば記録し、未実施でも合格条件にしない）。 |
| **REQ-06** | **送信済み画像が履歴で識別できる**<br>根拠: `_fm_agent_os/chat_history` が `metadata.images` を返す既存契約、UI が `metadata` を未使用である現状、利用者回答 B-3=3a | 1. 履歴エントリの `metadata.images` を用いて、**添付の存在・枚数・MIME・寸法**が利用者に分かる表示が行われる（例: `🖼 2 枚 / image/png 800x600` のチップ又は枚数表示。具体的な表示形式は設計に委ねる）。<br>2. **画像バイトの再表示は行わない**（配信エンドポイントの新設や daemon の読み出し RPC 追加を伴わない）。<br>3. `metadata.images` を持たない履歴エントリの表示は現行と同一（非回帰）。 | **E1**: UI 静的アサーション（既存 `kanban_workbench_ui_test.dart` と同形式）＋ `/api/chat/history` 応答に `metadata.images` が含まれることの HTTP レベル検証。<br>実ブラウザでの手動操作確認は B-5=5a により対象外（実施すれば記録する）。 |
| **REQ-07** | **base64・秘密情報の非露出とセキュリティ境界の維持**<br>根拠: 直前プラン `REQ-05`/`REQ-10` の非露出契約、`docs/ref_kernel.md` の base64 0 バイト保証、`kanban_csrf.dart` のセキュリティヘッダ | 1. CLI の通常出力・`--verbose` 出力・エラーメッセージに、送信した画像の base64 が含まれない。<br>2. kanban の HTTP 応答・WS 通知・エラー文字列に画像 base64 を含めない。<br>3. 追加する経路は既存の `SecretRedactor` 経路を通り、秘密マスクを弱めない。<br>4. 新規の外部通信・新規依存パッケージ・engine 系パッケージへの依存を追加しない（`REQ-08` と併せて確認）。<br>5. B-3=3a により画像バイトの配信エンドポイントや daemon の読み出し RPC を新設しない。ローカルファイルを読む新経路を作らない。 | **E1**: CLI 出力全文（stdout/stderr、`--verbose` 含む）に base64 が含まれないことの自動テスト、HTTP 応答の検査。<br>**E3**: 新規経路のコード照合（境界・redactor 経由・依存関係）。 |
| **REQ-08** | **非回帰・純度・ビルド・アセット同期の維持**<br>根拠: 直前プラン `REQ-09`、`docs/architect.md`、`stage3_architecture_and_purity_test.dart`、`mise.toml` | 1. `mise run analyze`（7 パッケージ）が `0 issues`。<br>2. `mise run web:check` が成功（`kanban_ui_assets.dart` と `web/**` が一致）。<br>3. `mise run test`（全 7 パッケージ）が `0 fail / 0 skip`。<br>4. `mise run build` が成功し 3 `.exe` が再生成され、`dart` / `mise` を `PATH` から外した環境で起動できる。<br>5. `stage3_architecture_and_purity_test.dart` の E3-1〜E3-5 が pass する（`agent_workbench` の engine 依存 0、web 資産の `http(s)://` 0 件、`loopbackIPv4` のみ、CLI のバックドアフラグ 0 件、daemon stdout 純度）。<br>6. 添付なしの既存 CLI 操作・kanban 操作が非回帰（既存テストが pass）。 | **E1**: analyze / web:check / test / build の実行結果。<br>**E3**: 依存関係と import 境界、web 資産の URL スキャン。<br>**E2**: クリーン `PATH` での 3 `.exe` 起動確認。 |
| **REQ-09** | **現行文書の更新**<br>根拠: `docs/` 直下の現行文書は確認済みの実装・運用に合わせる規則。現状 `docs/ref_cli.md` / `docs/ref_app.md` に画像入力の記載は 0 件 | `docs/ref_cli.md` と `docs/ref_app.md` に、実装で確定した操作・API・制約が記載され、実装と矛盾しない（節の位置は設計に従う）。 | **E3**: 文書と実装の照合。 |

## 3. 根拠マップ（要求 → 根拠の所在）

| # | 根拠 | 対応 REQ | 状態 |
| --- | --- | --- | --- |
| 1 | 利用者の元要望（カーネルの画像入力を cli / kanban-app から使えるようにする） | `REQ-01`, `REQ-02`, `REQ-04`, `REQ-05` | 今回実装 |
| 2 | `docs/ref_kernel.md` / `docs/cheatsheet/acp_protocol.md` が定める ACP 画像入力契約（ブロック形式・上限・`metadata.images`） | `REQ-01`, `REQ-02`, `REQ-03`, `REQ-04`, `REQ-06` | 今回実装 |
| 3 | `docs/ref_kernel.md` / `docs/cheatsheet/acp_protocol.md` が定める `group_chat_send` の `images` 契約 | `REQ-02`, `REQ-04` | 今回実装 |
| 4 | `kanban_csrf.dart` の CSP（`img-src 'self' data:`）と既存セキュリティヘッダ、`/api/*` の CSRF / Origin 検査 | `REQ-05`, `REQ-07` | 今回実装 |
| 5 | `docs/` 現行文書と `docs/cheatsheet/` は確認済み実装に同期させる規律 | `REQ-09` | 今回実装 |
| 6 | 直前プラン `REQ-09` の純度・ビルド・アセット同期制約 | `REQ-08` | 今回実装 |
| 7 | 利用者回答（選択式カード B-1〜B-5、2026-12-15 回答。採用案と反映先は §6.2） | `REQ-01` 条件2、`REQ-02` 条件2、`REQ-05` 条件1・2、`REQ-06` 全体、検証範囲、スコープ | 確定済み |

## 4. 検証範囲

### 4.1 今回の対象・期待結果・方法

- **合格に必須とする確認（B-5=5a）**: **E1（自動テスト: CLI の mock daemon 駆動、HTTP テスト、UI 静的アサーション、`analyze` / `web:check` / `test` / `build`）＋ E2（実 daemon に対する画像付き 1 ターンの観測）＋ E3（構造・依存・文書照合）**を必須とする。実ブラウザでの手動操作確認は必須に含めない（§4.2）。
- **E2 の対象**: E2（実 daemon 観測）の対象は `REQ-01` / `REQ-02` / `REQ-04`（`41_work_packages.md` §7 の 2 観測）。`REQ-05` / `REQ-06` は E1 で確認する。
- **対象**: `packages/agent_acp` の CLI 入力導線と、`packages/agent_workbench` の HTTP API / bridge / Web UI（原本 `web/**` と生成物）。
- **期待結果**: 上の §2 の受け入れ条件。
- **方法と証跡区分**:
  - **正常系**: 画像付き送信が CLI（1:1 / group）と kanban（1:1 / group）の両方で成立し、daemon 側に Blob が作られ、履歴に `metadata.images` が残る（E1 + E2）。
  - **エラー時**: 存在しない／読めないパス、サーバ側拒否（`-32602` / `-32000`）での表示と非汚染（E1）。
  - **境界値**: 1 枚 / 4 枚 / 5 枚目拒否、5 MiB 近傍、本文空＋画像のみ（CLI は `/send`、kanban は画像のみ送信）（E1）。
  - **不正入力**: `images` が配列でない・要素が Map でない HTTP 要求（E1）、`uri` や `data:` 接頭辞をクライアントが送らないことの確認（E1）。
  - **非回帰**: 添付なしの全既存操作、E3-1〜E3-5、`analyze` / `web:check` / `test` / `build`、クリーン `PATH` での 3 `.exe` 起動（E1 + E2 + E3）。
- **E4 の扱い**: 合意した新しい評価基準が無いため `E4` は使用しない（B-5=5a でも使用しない）。

### 4.2 今回の対象外（検証不要・未実施を EX と呼び換えない）

- 実ブラウザでの手動操作確認（リポジトリにブラウザ自動化基盤は無い）。**B-5=5a により合格必須に含めない**（実施すれば記録し、未実施でも合格条件にしない。EX 扱いにはしない）。
- 画像内容に対するモデル応答の正確さの評価（視覚理解の精度は評価対象外）。
- 実クラウド LLM API への課金ライブ通信（直前プランで対象外）。
- E2E 回帰の全件再実行（変更範囲がクライアント 2 パッケージに限られ、daemon 側無変更で影響を局所化できるため、全回帰は行わない。既存テスト全実行で代替する）。
- 性能・スループット測定（新しい数値目標を新設しないため）。

## 5. 適用制約・対象外

- **変更範囲の限定**: `packages/agent_kernel` / `agent_domain` / `agent_drivers` / `agent_runtime` / `agent_acp/lib/src/server/**`（daemon 側）は原則無変更。やむを得ず必要になった場合は、範囲拡大として `replan_required` で plan へ返す。
- **画像添付の範囲（B-4=4a）**: 画像添付は**チャット入力に限定**する（CLI の 1:1 / group、kanban の 1:1 / group）。カンバンカード・ボード・共有ボード操作への添付は**対象外**と確定した。
- **アセット同期**: `packages/agent_workbench/web/**` を編集したら `mise run web:embed` で `kanban_ui_assets.dart` を再生成し、`mise run web:check` を必ず通す。`expectedWebJsFiles`（8 ファイル固定）を超える構成変更は `embed_web_assets.dart` の修正を伴う（A-05）。
- **純度制約（E3-4）**: `agent_workbench` は engine 系 5 パッケージへ依存・import できない（`agent_wire` のみ依存可）。web 資産と `kanban_ui_assets.dart` に `http(s)://` を書けない。`kanban_server.dart` は `InternetAddress.loopbackIPv4` 限定。
- **依存追加の禁止**: 新規外部パッケージ（画像処理ライブラリを含む）の追加は行わない。
- **対象外（要件のスコープ外）**: `20_app_requirement.md` §4.2 の 1〜10 をそのまま適用する（カーネル側無変更、検証上限の再実装、クライアント側画像変換、外部 URI 取得、スクリーンショット画像、カード・ボード系への添付（B-4=4a により対象外）、キャプション編集 UI、実 API 課金検証、新規性能目標、画像バイトの再表示（B-3=3a により実施しない））。

## 6. 未決事項（区分 B は解消済み / 区分 A は設計担当へ引き継ぎ）

### 6.1 区分 A（調査・設計で解けるもの。設計担当 `fm-dev-architect` へ引き継ぐ）

| ID | 問い・事実 | 影響する REQ | 確認・決定のしかた |
| --- | --- | --- | --- |
| **A-01** | CLI の添付コマンド／記法の追加位置と引数解析規則。`cli_slash_commands.dart` の `tryHandle` は `_dispatchLine` の本文処理より先に走る。Bot 専用コマンドの判定テーブル（`isBotOnlyCommand` 等）と、Windows パス（空白・バックスラッシュ・引用符）の解析規則を決める必要がある | `REQ-01`, `REQ-02`, `REQ-03` | 実装前の設計で確定（`cli_slash_commands.dart` と `_dispatchLine` の実読） |
| **A-02** | `kanban_server.dart` の `_readJsonBody` は `utf8.decoder.bind(request).join()` で本文全体を読むだけで、サイズ上限・タイムアウトを持たない。12 MiB の base64 を含む JSON（`/api/chat/send`・`/api/chat/group/send`）を受けたときのメモリと処理時間、拒否時の挙動を確認する。上限を設けるなら「新しい性能目標」ではなく §1 のサーバ上限に合わせた入力境界として設計に明記する | `REQ-04`, `REQ-05`, `REQ-07` | 設計時の確認（必要なら `tester` による小規模観測） |
| **A-03** | `_sendJson` は全応答を `SecretRedactor.redactJson` に通す。`redactString` は登録済み秘密（4 文字以上）を部分一致で `<REDACTED>` に置換し、`_preservedOpaqueBlobFieldNames` は `reasoning.encrypted` の `data` 以外を保存しない。したがって画像バイトを base64 で JSON 応答へ載せる設計は破壊リスクがある（生バイト配信の分岐は B-3=3a により採用しないが、redactor 経由の制約は `REQ-07` として維持する） | `REQ-06`, `REQ-07` | 設計で確定 |
| **A-04** | 画像バイトの読み出し経路は daemon に存在しない（`acp_server.dart` のメソッド表に media 系なし）。読み出し経路を設ける案は B-3=3a により採用しないが、`stateRootDir` の解決規則（Mode A は `targetWorkspaceDir`、Mode B/C は `agentHomeDir`）を `agent_workbench` 側で扱わないことを設計で明示する | `REQ-06` | 設計前の調査（`agent_wire` の公開 API 確認） |
| **A-05** | `tool/embed_web_assets.dart` は `expectedWebJsFiles`（8 ファイル）固定で、追加・改名すると `StateError` になる。新規 JS を作るか既存 8 ファイルへ収めるかを確定する | `REQ-05`, `REQ-08` | 設計で確定 |
| **A-06** | ブラウザからの MIME 宣言。`InlineImageIngestor` は宣言 `mimeType` をホワイトリスト検査するため、クライアントは必ず `image/png` / `image/jpeg` / `image/webp` を送る必要がある。`File.type` が空になる環境（Windows のファイル選択等）での拡張子→MIME フォールバック規則（例: `.png` / `.jpg` / `.jpeg` / `.webp` のみ許可、未知拡張子は選択不可）を確定する | `REQ-05`, `REQ-07` | 設計で確定 |
| **A-07** | プレビュー方式。CSP は `img-src 'self' data:` で `blob:` を含まないため、`URL.createObjectURL` の `blob:` URL は CSP 違反でブロックされる可能性が高い。`FileReader.readAsDataURL` の `data:` URL を使うか、CSP を変更するか（変更は `kanban_csrf.dart` と `kanban_workbench_ui_test.dart` の CSP アサーションに影響）を確定する（方式は設計に委ね、B-2=2a のサムネイルプレビューは CSP の範囲で成立させる） | `REQ-05` | 設計＋小規模観測（必要なら `cheatsheet`） |
| **A-08** | CLI 側の事前検査で参照する定数（`InlineImageIngestor.maxImagesPerTurn` / `maxDecodedBytesPerImage` / `maxTotalDecodedBytesPerTurn`）は `agent_acp` から import 可能（`agent_acp` は `agent_drivers` 依存）だが、`agent_drivers` の公開 API（export）に含まれるかを確認し、含まれない場合は公開するか `agent_acp` 側へ定義するかを判断する（値の二重管理を避ける）。`agent_workbench` は `agent_drivers` に依存できないため、ブラウザ側の上限表示（4 枚）をどう扱うかも併せて確定する | `REQ-03`, `REQ-05`, `REQ-08` | 設計で確定 |
| **A-09**（不要） | **B-4=4a（チャット入力に限定）により不要**。カンバンカード・ボード・共有ボード経路（`/api/cards` / `/api/cards/run` / `/api/board/*` / CLI `/kanban` `/board`）への画像添付は対象外と確定したため、当該経路へ画像が通るかの調査は起動しない | 該当なし（対象外） | B-4 解消済みにより調査不要 |

A-01〜A-08 はそのまま設計担当 `fm-dev-architect` へ引き継ぐ。A-03 / A-04 に含まれていた生バイト配信・読み出し経路を設ける分岐は B-3=3a の採用により発生しない（§6.2）。

### 6.2 区分 B（利用者回答により解消済み）

利用者回答（**2026-12-15**）: **B-1=1a / B-2=2a / B-3=3a / B-4=4a / B-5=5a**。未決の選択式カードは残っていない。

| ID | 判断事項 | 採用案（回答） | 確定した内容 | 反映先 |
| --- | --- | --- | --- | --- |
| **B-1** | CLI の添付操作方式と画像のみターンの送り方 | **1a** | スラッシュコマンド `/attach <path>`（複数回で最大 4 枚）、`/attachments` 一覧、`/detach` 解除。添付済み状態で本文行を送ると本文＋画像で送信。**画像のみターンは明示コマンド `/send`**。空行の従来仕様（読み飛ばし）は変えない | `REQ-01` 条件2、`REQ-02` 条件2 |
| **B-2** | kanban UI の添付操作と送信前プレビュー | **2a** | ファイル選択ボタン＋ドラッグ＆ドロップ。送信前にサムネイルプレビュー（CSP `img-src 'self' data:` の範囲、方式は設計）と削除ボタン、ファイル名・サイズ表示。4 枚上限・超過時拒否・送信成功後クリア | `REQ-05` 条件1・2 |
| **B-3** | 送信済み画像の再表示方式 | **3a** | `metadata.images` を用いたメタのみ表示（枚数・MIME・寸法のチップ又は枚数表示）。画像バイトの再表示（配信エンドポイント新設や daemon RPC 追加）は行わない | `REQ-06` 全体、`REQ-07` 条件5 |
| **B-4** | 画像添付を広げる範囲 | **4a** | チャット入力に限定（CLI の 1:1 / group、kanban の 1:1 / group）。カード・ボード操作への添付は対象外 | §5、`20_app_requirement.md` §4.2 項目6、A-09 は不要 |
| **B-5** | 合格に必須とする確認の上限 | **5a** | 合格必須は E1（自動テスト・`analyze` / `web:check` / `test` / `build`）＋ E2（実 daemon に対する画像付き 1 ターンの観測）＋ E3（構造・依存・文書照合）。実ブラウザでの手動操作確認は対象外（実施すれば記録、未実施でも合格条件にしない）。E4 は使用しない | §4 検証範囲、`REQ-05` / `REQ-06` の確認方法 |

不採用の案（1b 空行で画像のみ送信 / 1c インライン記法 / 2b プレビュー無し / 2c クリップボード貼り付け / 3b ローカル配信エンドポイント新設 / 3c daemon 読み出し RPC 追加 / 4b カード・ボードへの拡張 / 5b 実ブラウザ手動の必須化 / 5c E1 のみ）は今回採用しない。採用案を覆す必要が生じた場合は再計画として扱う。
