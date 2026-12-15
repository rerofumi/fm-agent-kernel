# 10_claim.md — 要望・背景・対象者・当初の課題と仮説（`acp_cli_client` / `acp_kanban_app` 画像入力対応）

- **プラン**: `docs/plan_20261215_cli_kanban_image_input/`
- **区分**: `Full`（利用者指定）
- **直前プラン（完了済み）**: `docs/plan_20261215_image_input/`（`state: done`。カーネル・ドライバ・ACP・グループチャットの画像入力）
- **進捗管理正本**: [90_status.md](./90_status.md)
- **環境**: Windows 11 / PowerShell / Dart 3.14.1（`mise.toml`）/ Dart Pub Workspaces 7 パッケージ / jj

---

## 1. 要望（利用者の元指示・原文）

> カーネルに画像入力を追加しました。この機能を使えるように cli, kanban-app も更新しようと思います。

直前プラン `docs/plan_20261215_image_input/` の `30_requirement.md` は、`acp_cli_client` および `agent_workbench` Web UI の画像添付・プレビュー表示フロントエンド UI を **対象外** と明記して完了している。本プランは、その未着手部分（クライアント 2 アプリの画像入力導線）を引き受ける。

## 2. 背景

### 2.1 カーネル側で既に使える契約（直前プランで実装・検証済み）

| 対象 | 現状の契約 | 根拠（実読確認） |
| --- | --- | --- |
| `initialize` | `agentCapabilities.promptCapabilities` = `{'embeddedContext': true, 'image': true}` | `docs/ref_kernel.md` の `initialize` 行、`docs/cheatsheet/acp_protocol.md`、`packages/agent_acp/lib/src/server/session_rpc_handlers.dart`（`onInitialize`） |
| `session/prompt` | `prompt` に `type: 'image'`（`mimeType` + 生 base64 `data`）を受理。テキスト併記・画像のみの両方可。`uri` 指定と `data:` プレフィックスは拒否 | `docs/ref_kernel.md` の `session/prompt` 行、`session_rpc_handlers.dart` の `extractPromptInput` と画像取り込み呼び出し |
| `_fm_agent_os/group_chat_send` | 引数 `images` 配列（インライン生 base64、テキスト併記・画像のみ可）を受理 | `docs/ref_kernel.md` の同 RPC 行、`packages/agent_acp/lib/src/server/chat_rpc_handlers.dart`（`images` 引数の受理） |
| サーバ側検証・保存 | `packages/agent_drivers/lib/src/media/inline_image_ingestor.dart` の `InlineImageIngestor.ingestBatch` が検証順序 1〜8（ターン枚数 `1..4`、`uri` 拒否、MIME ホワイトリスト、`data:` 拒否、base64 事前長ガード、デコード後バイト上限、コンテナ署名と寸法、EXIF 除去）を実施し、`<stateRootDir>/.agent_os/media/<encodedContextId>/<sha256>.<ext>` へアトミック保存する | 同ファイル（定数 `maxImagesPerTurn = 4`、`maxDecodedBytesPerImage = 5242880`、`maxTotalDecodedBytesPerTurn = 12582912` 等）、`docs/ref_kernel.md` |
| 履歴 | `_fm_agent_os/chat_history` は画像付き発言を `metadata.images` にメタ参照のみ記録（base64 非出力）。画像のみ発言の `text` は `[Attached N image(s)]` | `docs/ref_kernel.md` の `_fm_agent_os/chat_history` 行 |

### 2.2 クライアント側の現状（実コードで確認した事実）

**CLI（`packages/agent_acp`）**

- `lib/src/cli/acp_cli_runner.dart` の `_dispatchLine` は `session/prompt` の `prompt` を `[{'type': 'text', 'text': trimmed}]` の 1 要素で送る。画像ブロックを送る経路は無い。
- 同ファイルの `_dispatchGroupChatTurn` は `_fm_agent_os/group_chat_send` に `sessionId` / `agentHomeDir` / `cwd` / `message` のみを送る。
- 入力は 1 行単位（`StdinLineRouter.readReplLine`）。空行は `trimmed.isEmpty` で読み飛ばされ送信されない。`--batch-file` / `--batch-commands` も 1 行 = 1 入力。
- 添付に相当するスラッシュコマンドは無い。唯一の回避策は `lib/src/cli/cli_slash_commands.dart` の `/rpc <method> [<jsonObject>|--file <path>]` に手書き base64 JSON を渡す方法で、日常操作には使えない。

**kanban-app（`packages/agent_workbench`）**

- `lib/src/kanban_server.dart` の `/api/chat/send` は `message` が空なら `FormatException` を投げて HTTP 400 になる。`/api/chat/group/send` も同様に `message` 必須。
- `lib/src/kanban_acp_bridge.dart` の `sendChatPrompt()` は `message` 必須（空で `WireJsonRpcException(invalidParams, 'Chat message must not be empty.')`）で、`session/prompt` の `prompt` は text ブロック 1 個のみ。
- `lib/src/kanban_acp_bridge_renewal.dart` の `sendGroupChat()` も `message` 必須で、`_fm_agent_os/group_chat_send` へ `message` のみ送信する。
- Web UI（原本 `packages/agent_workbench/web/**`）: `web/index.html` の `#chat-input` はテキストのみ、`web/js/04_pane_center_chat.js` の `submitChatMessage()` は `if (!message) return;` で空本文を送らない。添付ボタン・ドラッグ＆ドロップ・プレビューは存在しない。
- 履歴: `/api/chat/history` は `metadata` を含む entries を返すが、UI は `body.textContent = entry.text` のみを描画し `metadata.images` を使用していない。
- **画像バイトの読み出し経路が daemon に存在しない**: `packages/agent_acp/lib/src/acp_server.dart` のメソッド表に media 系 RPC は無い。
- CSP: `lib/src/kanban_csrf.dart` の `applyHtmlSecurityHeaders` は `default-src 'self'` 配下で `img-src 'self' data:` を許可し、`blob:` を含まない。
- 応答加工: `kanban_server.dart` の `_sendJson` は全応答を `SecretRedactor.redactJson` へ通す。`packages/agent_wire/lib/src/secret_redactor.dart` の `redactString` は登録済み秘密（4 文字以上）を部分一致で `<REDACTED>` に置換し、`_preservedOpaqueBlobFieldNames` は `reasoning.encrypted` の `data` 以外を保存しない。
- アセット: `packages/agent_workbench/web/**` が原本、`lib/src/kanban_ui_assets.dart` は `tool/embed_web_assets.dart` の生成物。同ツールは JS 8 ファイル（`expectedWebJsFiles`）固定・LF 正規化で、`mise run web:check` が同期を検査する。
- 依存境界: `packages/agent_acp/pubspec.yaml` は `agent_drivers` に依存する（`InlineImageIngestor` の定数を参照可能）。`packages/agent_workbench/pubspec.yaml` は `agent_wire` のみで、`packages/agent_acp/test/stage3_architecture_and_purity_test.dart` の `E3-4` が engine 系 5 パッケージへの依存・import と web 資産内の `http(s)://` を禁止している。
- テスト基盤: リポジトリにブラウザ自動化（headless ブラウザ等）は無い。CLI は mock daemon プロセスを起動して `AcpCliRunner` を駆動する形式（例: `packages/agent_acp/test/cli_mode_and_routing_test.dart`）。

## 3. 対象者

| 対象者 | 利用場面 |
| --- | --- |
| CLI 利用者（Single Agent モード） | 端末から画像を見せて質問・指示する |
| CLI 利用者（Multi-Persona Bot モード 1:1 / グループ） | ペルソナに画像を見せて相談し、グループ議題に画像を添える |
| kanban-app 利用者 | ブラウザの 1:1 チャット / グループチャットで画像を添付して送る |
| 保守者 | `docs/ref_cli.md` / `docs/ref_app.md` を読んで新しい操作を使う |

## 4. 当初の課題（現状困っていること）

1. 画像を見せたいときに、手書き base64 JSON を `/rpc --file` で送る以外の手段が無い。
2. 画像のみを送りたい場面（スクリーンショットだけ渡す等）で、CLI は空行を送信せず、kanban は空本文を HTTP 400 で拒否する。
3. kanban UI に添付手段が無く、送信後も履歴に画像の存在が残らない。
4. 添付の誤り（存在しないパス・非対応形式・枚数超過）がクライアントで分からず、`-32602` / `-32000` の RPC エラーとしてしか見えない。

## 5. 仮説（今回の調査で検証する前提）

- **H1**: daemon / kernel / drivers の変更は不要で、プロトコル変更も不要（カーネル側は既に画像受理済み）。
- **H2**: 変更は `packages/agent_acp`（CLI）と `packages/agent_workbench`（HTTP API・Web UI）に閉じる。
- **H3**: 画像バリデーションの正本はサーバ（daemon）にあり、クライアントは同じ検査を重複実装しない。ただし巨大 base64 を作らない事前検査はクライアント責務とする。
- **H4**: 送信済み画像の「メタのみ表示」は daemon 変更なしで実現できる（`metadata.images` は既に履歴へ返る）。実画像の再表示は読み出し経路が無いため追加の仕組みを伴う。

## 6. 不確実性（未確定・`20_app_requirement.md` / `30_requirement.md` で扱う）

| ID | 不確実性 | 扱い |
| --- | --- | --- |
| U1 | CLI の添付操作方式と、画像のみターンの送信方法 | 利用者判断（`30_requirement.md` の B-1） |
| U2 | kanban UI の添付操作・送信前プレビュー仕様 | 利用者判断（B-2） |
| U3 | 送信済み画像の再表示方式（読み出し経路が存在しない） | 利用者判断（B-3）＋ 技術調査（A-03 / A-04） |
| U4 | 合格に必須とする確認の重さ（実ブラウザ手動確認を含めるか） | 利用者判断（B-5） |
| U5 | カード・ボード操作へ画像添付を広げるか | 利用者判断（B-4） |
| U6 | 12 MiB 級の base64 JSON POST を `kanban_server` が受ける際の上限・挙動 | 技術調査（A-02） |
| U7 | `blob:` を使わないプレビュー実装の可否（CSP 制約） | 技術調査（A-07） |

## 7. 参照した既存計画・資料

- 直前プラン: `docs/plan_20261215_image_input/{90_status.md,20_app_requirement.md,30_requirement.md,40_specification.md,42_spec_drivers_vision_and_acp_chat.md}`（§3 ACP `session/prompt`、§4 グループチャット）
- 現行文書: `docs/ref_cli.md`, `docs/ref_app.md`, `docs/ref_kernel.md`, `docs/cheatsheet/acp_protocol.md`, `docs/cheatsheet/llm_vision_multimodal.md`（※ `ref_cli.md` / `ref_app.md` に画像入力の記載は現状 0 件）
- 実コード: `packages/agent_acp/lib/src/cli/*.dart`, `packages/agent_acp/lib/src/server/{session_rpc_handlers.dart,chat_rpc_handlers.dart}`, `packages/agent_acp/lib/src/acp_server.dart`, `packages/agent_drivers/lib/src/media/inline_image_ingestor.dart`, `packages/agent_workbench/lib/src/{kanban_server.dart,kanban_acp_bridge.dart,kanban_acp_bridge_renewal.dart,kanban_csrf.dart}`, `packages/agent_workbench/web/**`, `packages/agent_workbench/tool/embed_web_assets.dart`, `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`, `mise.toml`
