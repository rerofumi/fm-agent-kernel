# 40_specification.md — 全体設計（CLI / kanban-app 画像入力対応）

- **プラン**: `docs/plan_20261215_cli_kanban_image_input/`（区分 Full）
- **要求の正本**: [30_requirement.md](./30_requirement.md)（`REQ-01`〜`REQ-09` すべて `今回実装`）／利用場面: [20_app_requirement.md](./20_app_requirement.md)
- **サーバ側正本（無変更）**: `docs/plan_20261215_image_input/` の `42_spec_drivers_vision_and_acp_chat.md` §3・§4、`42_spec_blob_validation_and_exif.md`
- **設計詳細**: `42_spec_cli_attachments.md` / `42_spec_kanban_http_and_bridge.md` / `42_spec_kanban_web_ui.md` / `42_spec_verification_and_docs.md`
- **基準ソース版**: `73670d2d0c00c628ab368db604a152d11e1ba15c`（＋空チェンジ `318a68a742a18e039b0deb3b398ed9f4fe7facc4`）
- **未決の解消**: 区分 A の `A-01`〜`A-08` は本設計で解消した（§10）。`A-09` は `B-4=4a` により不要。

---

## 1. 設計の前提

1. **検証の正本は daemon**: 画像の枚数・サイズ・解像度・形式・EXIF 除去・クオータは daemon 側 `InlineImageIngestor` / `FileMediaBlobStore` が唯一の正本であり、クライアントは同じ検査を再実装しない（`30_requirement.md` §0）。クライアントが受け持つのは **「巨大な base64 を作らない事前検査」** と **「サーバエラー（`-32602` / `-32000`）の提示」** だけである。
2. **画像バイトは上り方向にのみ流れる**: クライアント → daemon の一方向のみ。下り方向（HTTP 応答・WS・CLI 出力・履歴）に base64 は一切流れない（`B-3=3a`、`REQ-07`）。
3. **新規の数値目標を作らない**: 導入する入力境界（本文サイズ上限、UI の枚数・サイズ上限）はすべてサーバ側既存定数から導出し、独自の性能・品質目標を新設しない。
4. **daemon / カーネル / ドライバは無変更**: `packages/agent_kernel`・`agent_domain`・`agent_drivers`・`agent_runtime`・`agent_acp/lib/src/server/**` は変更しない。本設計は `agent_acp/lib/src/cli/**`、`agent_workbench/lib/src/kanban_*.dart`、`agent_workbench/web/**`、`agent_workbench/lib/src/kanban_ui_assets.dart`（生成物）、`docs/ref_cli.md` / `docs/ref_app.md` のみを触る。
5. **新規依存なし**: 追加パッケージを増やさない。`agent_workbench` は `agent_wire` のみに依存する（E3-4）。

## 2. 全体構造（コンポーネント境界）

```text
[CLI: acp_cli_client]
  REPL / --batch-file / --batch-commands の 1 行
        │
        ├─( / 始まり )→ CliSlashCommandHandler.tryHandle()
        │      /attach  /attachments  /detach  → CliSessionState.attachments を更新（RPC なし）
        │      /send                          → CliLineAction(sendAttachmentsOnly: true)
        │
        └─( それ以外 / 上の信号 )→ AcpCliRunner._dispatchLine() → _dispatchTurn()
               ├ group  → _fm_agent_os/group_chat_send  { message, images:[{mimeType,data}] }
               └ single/direct → session/prompt { sessionId, prompt:[ text?, {type:image,mimeType,data}* ] }
                                        │
                                        ▼  stdio JSON-RPC（無変更）
[daemon: agent_os_daemon]  InlineImageIngestor.ingestBatch（検証・EXIF 除去・Blob 保存・上限・クオータ）
        │ 成功時: chat_history へ metadata.images（メタのみ）
        │ 失敗時: -32602(EINVAL) / -32000(EDQUOT)、副作用 0
        ▲
[kanban-app: acp_kanban_app]
  Web UI (web/**)                          KanbanServer (kanban_server.dart)
   file選択 / D&D / data: プレビュー  ──►  POST /api/chat/send , /api/chat/group/send
   { message?, images:[{mimeType,data}] }      _readJsonBody（本文サイズ上限 [D-014]）
   ◄── 履歴 metadata.images のメタ表示          _handleMutatingApi（[D-011][D-012][D-013]）
                                              KanbanAcpBridge.sendChatPrompt（[D-015]）
                                              KanbanAcpBridge.sendGroupChat（[D-016]）
                                              _sendJson（SecretRedactor 経由・base64 非搭載 [D-017]）
```

**責務の分界**: CLI は「添付バッファの管理」と「1 行入力の振り分け」、kanban は「HTTP 入力境界」と「RPC 変換」、Web UI は「選択・プレビュー・送信・履歴表示」。画像の妥当性判定は daemon に集約する。

## 3. 設計項目（安定 ID の定義と参照）

下の各項目は実装・移管・対象外を個別に判断する単位であり、ID は改訂で振り直さない。本文中で他項目に言及するときは `[D-nnn]` と括弧付きで書く（定義は行頭 `D-nnn: <項目名>`、参照は `[D-nnn]`）。

D-001: CLI 添付バッファの保持場所とライフサイクル
D-002: `/attach <path>` の引数解析規則（引用符・空白・バックスラッシュ）
D-003: `/attach` の事前検査と拒否理由
D-004: `/attachments` と `/detach`
D-005: `/send`（画像のみターン）の起動方式（`CliLineAction.sendAttachmentsOnly`）
D-006: `_dispatchLine` / `_dispatchTurn` の責務分担と `session/prompt` ペイロード
D-007: グループチャット送信ペイロード（`group_chat_send` の `images`）
D-008: 添付の保持・クリア・失効時の再検査
D-009: CLI のエラー表示と base64 非露出
D-010: 上限定数のサーバ正本参照（`InlineImageIngestor.*` / `ImageAttachmentRef.allowedMimeTypes`）
D-011: `/api/chat/send` の `images` 受理と `message` 任意化
D-012: `/api/chat/group/send` の `images` 受理と `message` 任意化
D-013: `images` の型検証と 400 応答（許可キーのみ転送）
D-014: `_readJsonBody` の本文サイズ上限と 413
D-015: bridge `sendChatPrompt` の変換
D-016: bridge `sendGroupChat` の変換
D-017: 応答 redactor 経路の維持と base64 非搭載・読み出し経路なし
D-018: Web UI 添付 UI の DOM と JS 配置（既存 8 ファイルへ収める）
D-019: Web UI の MIME 決定と拡張子フォールバック
D-020: Web UI プレビュー方式と CSP 不変更（`data:` URL）
D-021: Web UI の送信ペイロードと成功／失敗時の状態
D-022: 履歴 `metadata.images` のメタ表示
D-023: アセット再生成と `web:check`
D-024: 現行文書の更新（`docs/ref_cli.md` / `docs/ref_app.md`）

### 3.1 項目一覧（対応 REQ・詳細・変更箇所）

| 項目（参照） | 対応 REQ | 詳細 | 主な変更箇所 |
| --- | --- | --- | --- |
| [D-001] | `REQ-01`, `REQ-02`, `REQ-03` | `42_spec_cli_attachments.md` §1 | `cli_mode_and_session_state.dart` |
| [D-002] | `REQ-01`, `REQ-02`, `REQ-03` | 同 §2.1 | `cli_slash_commands.dart` |
| [D-003] | `REQ-03` | 同 §2.2 | `cli_slash_commands.dart` |
| [D-004] | `REQ-01`, `REQ-02` | 同 §3 | `cli_slash_commands.dart` |
| [D-005] | `REQ-01`, `REQ-02` | 同 §4.1 | `cli_mode_and_session_state.dart`, `cli_slash_commands.dart` |
| [D-006] | `REQ-01` | 同 §4.2・§4.3・§5 | `acp_cli_runner.dart` |
| [D-007] | `REQ-02` | 同 §6 | `acp_cli_runner.dart` |
| [D-008] | `REQ-01`, `REQ-03` | 同 §7 | `cli_slash_commands.dart`, `acp_cli_runner.dart` |
| [D-009] | `REQ-03`, `REQ-07` | 同 §8 | `cli_slash_commands.dart`, `acp_cli_runner.dart` |
| [D-010] | `REQ-03`, `REQ-05`, `REQ-08` | 本ファイル §4.2、`42_spec_kanban_web_ui.md` §1.3・§2 | `cli_slash_commands.dart`, `01_state_and_api.js` |
| [D-011] | `REQ-04` | `42_spec_kanban_http_and_bridge.md` §2 | `kanban_server.dart` |
| [D-012] | `REQ-04` | 同 §3 | `kanban_server.dart` |
| [D-013] | `REQ-04`, `REQ-07` | 同 §1 | `kanban_server.dart` |
| [D-014] | `REQ-04`, `REQ-05`, `REQ-07` | 同 §4 | `kanban_server.dart` |
| [D-015] | `REQ-04` | 同 §5 | `kanban_acp_bridge.dart` |
| [D-016] | `REQ-04` | 同 §6 | `kanban_acp_bridge_renewal.dart` |
| [D-017] | `REQ-06`, `REQ-07` | 同 §7、本ファイル §4.3 | `kanban_server.dart`, `kanban_acp_bridge.dart` |
| [D-018] | `REQ-05`, `REQ-08` | `42_spec_kanban_web_ui.md` §1 | `web/index.html`, `web/styles.css`, `web/js/04_pane_center_chat.js`, `web/js/08_ws_and_init.js` |
| [D-019] | `REQ-05`, `REQ-07` | 同 §2 | `web/js/01_state_and_api.js` |
| [D-020] | `REQ-05` | 同 §3 | `web/js/04_pane_center_chat.js` |
| [D-021] | `REQ-05` | 同 §4・§4.1 | `web/js/04_pane_center_chat.js` |
| [D-022] | `REQ-06` | 同 §5 | `web/js/04_pane_center_chat.js` |
| [D-023] | `REQ-05`, `REQ-08` | 同 §6 | `kanban_ui_assets.dart`（生成物） |
| [D-024] | `REQ-09` | `42_spec_verification_and_docs.md` §3 | `docs/ref_cli.md`, `docs/ref_app.md` |

## 4. 全経路で共通の契約

### 4.1 画像要素の Wire 形

- **`session/prompt`**: `prompt` 配列の要素 `{'type': 'image', 'mimeType': <image/png|image/jpeg|image/webp>, 'data': <生 base64>}`。`uri` キーを付けない、`data:` 接頭辞を付けない。`caption` は今回付けない（キャプション入力 UI は `20_app_requirement.md` §4.2 項目 7 で対象外）。
- **`_fm_agent_os/group_chat_send`**: `images` 配列の要素は同じ Map（`type` キーは不要。付けても `InlineImageInput.fromRawBlock` が受理するが、両経路とも `{'mimeType', 'data'}` の 2 キーで送る）。
- **base64**: `dart:convert` の `base64Encode` / ブラウザの `FileReader.readAsDataURL` の結果から `data:` 接頭辞を除去したもの。改行を含まない 1 行の RFC 4648 Base64（標準アルファベット、パディング付き）。
- **本文が空のケース**: 画像 1〜4 枚なら送信可能。CLI は `/send`、kanban は `message: ''` + `images`。CLI の `prompt` 配列は、本文が空のとき `text` ブロックを入れず image ブロックのみにする（`extractPromptInput` は空 text を無視するので両者同義だが、ペイロードを最小にする）。

### 4.2 上限値の正本と参照方法（[D-010] / A-08 解決）

| 定数 | 値 | 場所 | 参照可否 |
| --- | --- | --- | --- |
| `InlineImageIngestor.maxImagesPerTurn` | `4` | `packages/agent_drivers/lib/src/media/inline_image_ingestor.dart` | `agent_drivers/lib/agent_drivers.dart` が `src/media/inline_image_ingestor.dart` を export している（公開済み） |
| `InlineImageIngestor.maxDecodedBytesPerImage` | `5242880`（5 MiB） | 同上 | 同上 |
| `InlineImageIngestor.maxTotalDecodedBytesPerTurn` | `12582912`（12 MiB） | 同上 | 同上 |
| `InlineImageIngestor.maxTotalCleanBase64CharsPerTurn` | `16777216` | 同上 | 同上 |
| `ImageAttachmentRef.allowedMimeTypes` | `{'image/png','image/jpeg','image/webp'}` | `packages/agent_kernel/lib/src/memory/media_types.dart` | `agent_kernel/lib/agent_kernel.dart` が export（公開済み） |

- **`agent_acp`（CLI）**: すでに `agent_drivers` / `agent_kernel` に依存する（`packages/agent_acp/pubspec.yaml`）。したがって CLI 側の事前検査は `package:agent_drivers/agent_drivers.dart` の `InlineImageIngestor.*` と `package:agent_kernel/agent_kernel.dart` の `ImageAttachmentRef.allowedMimeTypes` を **直接参照**する。**定数の公開追加・再定義は行わない**（値の二重管理ゼロ）。現行の `lib/src/cli/*.dart` は `agent_drivers` を import していないが、依存は宣言済みなので新規依存の追加にはならない（`REQ-08` 条件 5 / E3-4 は `agent_workbench` のみを対象とする）。
- **`agent_workbench`（HTTP 層 / Web UI）**: E3-4 により engine 系パッケージを import できないため、上記定数は **参照できない**。そこで、HTTP サーバ側はサーバ契約値から導出したコメント付きのローカル定数 1 個だけを持ち（[D-014]）、ブラウザ JS 側は 4 枚 / 5 MiB をコメント付きローカル定数として持つ（[D-019]）。これは「値を二重管理しない」原則の例外だが、パッケージ隔離（E3-4）とブラウザに Dart の import 経路が無いことによる**やむを得ない重複**であり、コメントで正本（`InlineImageIngestor`）を明示する。

### 4.3 非露出と redactor の境界（[D-017] / A-03 / A-04 解決）

- `KanbanServer._sendJson` は `_bridge.redactor.redactJson(body)` を通す現行経路を **そのまま維持**する（変更しない）。
- 本設計の応答には画像 base64 を **一切載せない**（`turnSummary` / `appendedEntries` / 履歴エントリの `metadata.images` はすべてメタのみ）。したがって `redactString` が base64 を `<REDACTED>` に置換して破壊するリスクのある経路は存在しない（`A-03` の懸念は構造的に回避される）。
- `SecretRedactor` は応答側にのみ適用される。**リクエスト側（`images` の base64）は redactor を通さず素のまま daemon へ転送する**（現行の `_readJsonBody` → bridge 経路と同じ。ここに redactor を挟むと画像が壊れるので挟まない）。
- **読み出し経路を設けない（[D-017] / A-04）**: `/api/chat/history` を含め、画像バイトを返すエンドポイントを新設しない。`stateRootDir` の解決（Mode A `targetWorkspaceDir` / Mode B/C `agentHomeDir`）や `.agent_os/media/<encodedContextId>/<sha256>.<ext>` のパス計算を `agent_workbench` 側で行わない。daemon のメソッド表（`acp_server.dart`）に media 系 RPC を追加しない。ローカルファイルを読む新経路も作らない。

### 4.4 エラー提示と HTTP ステータスの対応

| 発生源 | 形 | クライアントの提示 |
| --- | --- | --- |
| CLI 事前検査 | RPC を送らない | `[Attach Error] (<CODE>: <REASON>) <message>` + `CliLineAction(failed: true)` |
| daemon `EINVAL` | JSON-RPC `-32602` | CLI: `[Prompt Error -32602] <message>` / `[Group Chat Error -32602] <message>`（既存形式） |
| daemon `EDQUOT: MEDIA_QUOTA_EXCEEDED` | JSON-RPC `-32000` | 同上（`-32000`） |
| kanban HTTP 入力不正 | `400` + `{'error': ...}` | UI: `showToast('チャット送信エラー: ' + err.message, 'error')`（既存 `api()` の抽出経路） |
| kanban HTTP 本文超過 | `413` + `{'error': ...}` | 同上 [D-014] |
| bridge RPC 失敗 | `_sendRpcError` の既存マップ（`400/403/404/409`） | 同上 |

### 4.5 添付バッファ（状態）の保持と失効

- **CLI**: `CliSessionState.attachments`（プロセス内メモリのみ。永続化しない）。
- **Web UI**: `04_pane_center_chat.js` のモジュール内配列（ページ内メモリのみ）。
- **失効条件と振る舞い**:
  - CLI: 添付後にファイルが削除／内容変更された場合、送信時に再検査してエラーにし、RPC を送らない。添付リストは **そのまま保持**する（ユーザーが `/detach` で除去するか `/attach` で入れ直す）。
  - CLI: `/workspace switch`（`cwd`・Bot ホーム切替）では添付をクリアしない。添付はパスとメタの集合であり、ターゲット非依存であるため。
  - Web UI: ワークスペース切替・ペイン再描画では添付をクリアしない（送信成功時のみクリア [D-021]）。ページ再読み込みでは失われる（永続化しない）。

## 5. 変更箇所（新規ファイルは作らない）

| ファイル | 変更概要 | 対応 D-ID |
| --- | --- | --- |
| `packages/agent_acp/lib/src/cli/cli_mode_and_session_state.dart` | `CliAttachment` 値クラス、`CliSessionState.attachments`、`CliLineAction.sendAttachmentsOnly` | [D-001] [D-005] |
| `packages/agent_acp/lib/src/cli/cli_slash_commands.dart` | `/attach`・`/attachments`・`/detach`・`/send` の `tryHandle` 枝、ヘルプ行 | [D-002] [D-003] [D-004] [D-005] |
| `packages/agent_acp/lib/src/cli/acp_cli_runner.dart` | `_dispatchLine` を `_dispatchTurn` に分離、image ブロック生成、`group_chat_send` の `images`、成功時クリア | [D-006] [D-007] [D-008] |
| `packages/agent_workbench/lib/src/kanban_server.dart` | `/api/chat/send`・`/api/chat/group/send` の `images`/`message`、`images` 型検証、`_readJsonBody` 上限 | [D-011] [D-012] [D-013] [D-014] |
| `packages/agent_workbench/lib/src/kanban_acp_bridge.dart` | `sendChatPrompt` に `List<Map<String, dynamic>> images = const []` 引数、`prompt` 組み立て | [D-015] |
| `packages/agent_workbench/lib/src/kanban_acp_bridge_renewal.dart` | `sendGroupChat` に `images` 引数、`message` 空許容 | [D-016] |
| `packages/agent_workbench/web/index.html` | 添付バー（ファイル選択 input・ボタン・プレビュー・注記） | [D-018] |
| `packages/agent_workbench/web/styles.css` | 添付バー・プレビュー・履歴チップのスタイル | [D-018] [D-022] |
| `packages/agent_workbench/web/js/01_state_and_api.js` | 添付定数、MIME 決定、配列バッファ | [D-018] [D-019] |
| `packages/agent_workbench/web/js/04_pane_center_chat.js` | 追加・削除・プレビュー描画・送信・履歴チップ | [D-020] [D-021] [D-022] |
| `packages/agent_workbench/web/js/08_ws_and_init.js` | 添付ボタン・file input・D&D イベント登録 | [D-018] [D-021] |
| `packages/agent_workbench/lib/src/kanban_ui_assets.dart` | `mise run web:embed` による再生成（手編集禁止） | [D-023] |
| `docs/ref_cli.md` / `docs/ref_app.md` | 画像添付コマンド・添付 UI・API 変更点 | [D-024] |
| テスト（各パッケージ `test/`） | §8 の確認手順参照 | — |

**無変更**: `kanban_csrf.dart`（CSP 不変 [D-020]）、`embed_web_assets.dart` と `expectedWebJsFiles`（8 ファイル固定 [D-018]）、`kanban_server.dart` の CSRF/Origin 検査・`_sendJson`・ループバック限定、すべての daemon 側コード。

## 6. 今回実装しないもの（再確認）

- カンバンカード・ボード・共有ボード経路への画像添付（`/api/cards`, `/api/cards/run`, `/api/board/*`, CLI `/kanban` `/board`）——`B-4=4a` により対象外。当該経路のハンドラには触れない。
- 画像バイトの再表示（配信エンドポイント新設、daemon 読み出し RPC、UI のサムネイル再構成）——`B-3=3a`。
- クライアント側の画像変換（縮小・再エンコード・サムネイル生成・回転補正）・外部 URI 取得・キャプション UI・スクリーンショット入力。
- daemon 側の検証ロジック・定数の変更、新規外部依存、新規性能目標。
- 実ブラウザ手動確認（`B-5=5a`。実施すれば記録し、未実施でも合格条件にしない）。

## 7. `42_spec_*` マップと REQ→確認手順

| 文書 | 受け持つ REQ | 内容 |
| --- | --- | --- |
| [`42_spec_cli_attachments.md`](./42_spec_cli_attachments.md) | `REQ-01`, `REQ-02`, `REQ-03`（＋`REQ-07` の CLI 部分） | 添付コマンド、`_dispatchLine`/`_dispatchTurn`、ペイロード変換、事前検査、失効時の振る舞い、CLI の E1/E2 手順 |
| [`42_spec_kanban_http_and_bridge.md`](./42_spec_kanban_http_and_bridge.md) | `REQ-04`, `REQ-06`（HTTP 部分）, `REQ-07` | HTTP 入力契約、型検証、本文サイズ上限（`A-02`）、bridge 変換、非露出、HTTP の E1 手順 |
| [`42_spec_kanban_web_ui.md`](./42_spec_kanban_web_ui.md) | `REQ-05`, `REQ-06`, `REQ-08`（アセット同期） | 添付 UI、プレビュー、送信、履歴チップ、JS 配置、静的アサーション手順 |
| [`42_spec_verification_and_docs.md`](./42_spec_verification_and_docs.md) | `REQ-07`, `REQ-08`, `REQ-09` | 非露出・純度・ビルド・E2 実 daemon 観測の手順、文書更新節の確定 |

### REQ → 設計項目 → 確認手順の追跡

| REQ | 主な設計項目 | 確認手順（要約） | 証跡 |
| --- | --- | --- | --- |
| `REQ-01` | [D-001] [D-002] [D-004] [D-005] [D-006] [D-008] | CLI E1: mock daemon で `/attach` → 本文行、`/attach` → `/send` の 2 ケースの `prompt` を受領検証（`42_spec_cli_attachments.md` §9.1）。E2: 実 daemon で 1 ターン観測 | E1, E2 |
| `REQ-02` | [D-001] [D-005] [D-007] | CLI E1: mock daemon で `/use group` の `group_chat_send` の `images` を受領検証（同 §9.1）。E2: 画像付きグループ送信 | E1, E2 |
| `REQ-03` | [D-003] [D-008] [D-009] [D-010] | CLI E1: 存在しないパス / 5 枚目 / 5 MiB 超 / 12 MiB 超 / 未知拡張子 / 送信直前のファイル削除、RPC 0 回と `/attachments` 不変を検証（同 §9.2） | E1 |
| `REQ-04` | [D-011] [D-012] [D-013] [D-014] [D-015] [D-016] | HTTP E1: 受理 200 / `message` 空 + `images` / 両方空 400 / `images` 非配列 400 / 要素非 Map 400 / 413 / 応答フィールド非回帰 / daemon 送信 payload 捕捉（`42_spec_kanban_http_and_bridge.md` §8） | E1, E2 |
| `REQ-05` | [D-018] [D-019] [D-020] [D-021] [D-023] | UI E1: HTML/JS 静的アサーション + GET / 配信検証（`42_spec_kanban_web_ui.md` §7） | E1 |
| `REQ-06` | [D-017] [D-022] | UI 静的アサーション + `/api/chat/history` 応答に `metadata.images` が含まれる HTTP 検証（同 §7） | E1 |
| `REQ-07` | [D-009] [D-010] [D-013] [D-014] [D-017] [D-019] | CLI 出力全文の base64 非含有検査、HTTP 応答検査、コード照合（`42_spec_verification_and_docs.md` §1） | E1, E3 |
| `REQ-08` | 上記全体 | `analyze` / `web:check` / `test` / `build` / 3 `.exe` クリーン `PATH` / E3-1〜E3-5（同 §2） | E1, E2, E3 |
| `REQ-09` | [D-024] | 文書と実装の照合（同 §3） | E3 |

## 8. 検証方針（要求の正本は `30_requirement.md` §4）

- **合格必須**: E1（自動テスト、`analyze` / `web:check` / `test` / `build`）＋ E2（実 daemon に対する画像付き 1 ターン観測）＋ E3（構造・依存・文書照合）。E4 は使用しない（追加の評価基準なし）。
- **既存テストの拡張方針**: 新規テストファイルを増やすことは必須としないが、下の 4 点セットを `packages/agent_acp/test/` と `packages/agent_workbench/test/` の既存構成に倣って追加する（`cli_*_test.dart` の mock daemon 方式、`kanban_workbench_server_test.dart` の `loopbackHttpJsonRequest` 方式、`kanban_workbench_ui_test.dart` の静的アサーション方式）。
- **非回帰**: 添付なしの既存テスト全件が pass すること。既存アサーション（`expectedWebJsFiles` 8 件、`kanban_csrf.dart` の CSP 文字列、`/help` の `contains` 判定）を壊さない。
- **対象外**: 実ブラウザ手動、E2E 全件再実行、性能測定（`30_requirement.md` §4.2）。
- **確認の実行単位**: 各 `42_spec_*` の「確認手順」節にコマンド・アサーション・期待結果を列挙した。

## 9. 採用理由と代替案（横断）

| 判断 | 採用案 | 却下案と理由 |
| --- | --- | --- |
| CLI の添付バッファ位置 | `CliSessionState` に置く（スラッシュコマンドハンドラとランナーの双方から同一参照） | (a) `CliSlashCommandHandler` のインスタンスフィールド: `_dispatchLine` が `state` しか受け取らず、送信側が参照できない。 (b) ファイルへ永続化: 不要な状態永続化と非露出リスク |
| 添付の実体を保持するか | `/attach` ではパスとメタ（サイズ・MIME）のみ保持し、**送信時に読み取る** | `/attach` 時にバイト列をメモリ保持: 最大 12 MiB（base64 16 MiB）をセッション全体で保持し続けることになり、ファイル差し替えも検知できない。送信時読み取りなら失効を確実に検出できる |
| CLI 事前検査の境界 | 存在・読取・拡張子→MIME・枚数・単体サイズ・ターン合計サイズ | コンテナ署名や寸法の事前検査: サーバの検証（`InlineImageIngestor`）の再実装になり `30_requirement.md` §0 の「重複実装しない」に反する |
| 画像のみターンの起動 | `/send` を `CliLineAction.sendAttachmentsOnly` 信号にして `_dispatchLine` がターン送出する | (a) `tryHandle` から直接 RPC: ターン描画・`turnActive`・mid-turn ハンドラ登録が二重化する。 (b) 空行で送信（`1b`）: `B-1=1a` で不採用、かつ REPL ／バッチの空行読み飛ばし仕様を壊す |
| `prompt` の空 text ブロック | 本文が空なら `text` ブロックを入れない | 常に入れる: `extractPromptInput` は空 text を捨てるので動作は同じだが、ペイロードが冗長 |
| HTTP の `images` 検証 | 型（配列 / 要素 Map）と「message と images が両方空」だけをサーバで見る | 枚数・サイズ・MIME の検証を HTTP 層で再実装: daemon が正本。二重実装は拒否メッセージの不一致を生む（枚数・サイズは UI で事前に検出し、残りは daemon の `-32602` / `-32000` を提示） |
| 本文サイズ上限 | `_readJsonBody` に一箇所だけ上限を置き、超過は 413 | ルート別の上限: `/api/*` の本文読み取りは共通経路なので二重化になる。無制限のまま: 悪意でない巨大入力でもメモリが膨らむ（`A-02`） |
| 本文読み取りのタイムアウト | **新設しない**（サイズ上限のみ） | タイムアウト値の新設は合意済みの契約から導出できない新しい数値目標になる（§1 前提 3）。また `HttpServer` はリクエストごとに並行処理するため、滞留接続が他の API をブロックしない。メモリはサイズ上限で有界（§5 [D-014]） |
| Web UI プレビュー | `FileReader.readAsDataURL` の `data:` URL を `<img src>` に使う（CSP `img-src 'self' data:` の範囲内、CSP は不変更） | (a) `URL.createObjectURL` の `blob:`: CSP に `blob:` が無くブロックされる。 (b) CSP に `blob:` を追加: `kanban_csrf.dart` と CSP アサーションを緩めることになり、セキュリティ境界を広げる |
| 新規 JS ファイル | 既存 8 ファイルへ収める（[D-018]） | 9 番目の JS 追加: `embed_web_assets.dart` の `expectedWebJsFiles` と `kanban_workbench_ui_test.dart` の固定リストを書き換える必要があり、`A-05` のリスクを取る価値がない |
| 履歴表示 | `metadata.images` のメタ（枚数・MIME・寸法）だけをチップ表示 | `metadata` を無視: `REQ-06` 未達。画像バイトの再構成: `B-3=3a` で不採用 |
| 上限値の共有 | CLI は `InlineImageIngestor.*` を直接 import、workbench 側はコメント付きローカル定数 | `agent_workbench` から `agent_drivers` を import する案: E3-4 の依存境界に違反する |

## 10. 区分 A（未決）の解消結果と残課題

### 10.1 A-01〜A-08 の解消

| ID | 解消結果 | 参照 |
| --- | --- | --- |
| **A-01** | `tryHandle` の `/` 分岐先頭（`/quit` の直後付近）に `/attach`・`/attachments`・`/detach`・`/send` を追加する。`_botOnlyCommands` に **追加しない**（全モードで使える）。パスは「`/attach` の後続全体を trim し、前後の引用符 1 対だけを剥がす。バックスラッシュはエスケープ解釈しない。空白で分割しない」規則で解析する | [D-002] / `42_spec_cli_attachments.md` §2 |
| **A-02** | `_readJsonBody` に上限 `16777216 + 2*1024*1024` バイト（`InlineImageIngestor.maxTotalCleanBase64CharsPerTurn` 相当の 16 MiB base64 + エンベロープ余裕 2 MiB = 18,874,368 バイト、丁度 18 MiB）を置き、超過は `HttpStatus.requestEntityTooLarge`（413）で拒否して daemon へ送らない。既知の `Content-Length` は即時拒否、チャンク送信は累積カウントで中断。タイムアウトは新設しない | [D-014] / `42_spec_kanban_http_and_bridge.md` §4 |
| **A-03** | `_sendJson` の `redactJson` 経路は不変更。応答には画像 base64 を一切載せないため、redactor がバイトを破壊する経路が存在しない。リクエスト（上り）は redactor を通さない | [D-017] / 本ファイル §4.3 |
| **A-04** | 画像バイトの読み出し経路を設けない。`stateRootDir` の解決規則（Mode A / Mode B・C）と `.agent_os/media/...` パスは `agent_workbench` で一切扱わない（`agent_wire` の公開 API に media 系は無く、追加もしない） | [D-017] / 本ファイル §4.3 |
| **A-05** | 新規 JS を作らず、添付 UI を既存 8 ファイル（`01_state_and_api.js` と `04_pane_center_chat.js`）へ収める。`expectedWebJsFiles` と `embed_web_assets.dart` は無変更で、`web:embed` と `web:check` だけを実行する | [D-018] / `42_spec_kanban_web_ui.md` §1・§6 |
| **A-06** | `File.type` が空または非対応のとき、ファイル名拡張子（小文字）で `.png`→`image/png` / `.jpg`・`.jpeg`→`image/jpeg` / `.webp`→`image/webp` にフォールバックし、未知拡張子は **選択時に拒否して理由を表示**する。送信 payload には常に確定した `mimeType` を入れる | [D-019] / `42_spec_kanban_web_ui.md` §2 |
| **A-07** | `FileReader.readAsDataURL` の `data:` URL をプレビューに使う。`kanban_csrf.dart` の CSP（`img-src 'self' data:`）は **不変更** | [D-020] / `42_spec_kanban_web_ui.md` §3 |
| **A-08** | `agent_drivers/lib/agent_drivers.dart` が `src/media/inline_image_ingestor.dart` を export 済みで、`InlineImageIngestor` の上限定数は公開済み。したがって CLI は `package:agent_drivers/agent_drivers.dart` を直接参照し、**新規の export 追加や `agent_acp` 側の再定義はしない**（MIME は `package:agent_kernel/agent_kernel.dart` の `ImageAttachmentRef.allowedMimeTypes`）。ブラウザ側の 4 枚 / 5 MiB は JS のコメント付きローカル定数とし、正本をコメントで示す | [D-010] / 本ファイル §4.2 |

### 10.2 残課題・未確認事項

1. **ブラウザ実機での `FileReader.readAsDataURL` と `<img src="data:...">` の動作**（A-07）: CSP 的には `img-src 'self' data:` で許可されるが、実ブラウザでの目視確認は `B-5=5a` により合格必須外。未確認。必要なら `fm-dev-tester` または `cheatsheet` による小規模観測を行う（判断条件: UI 静的アサーションと HTTP 検証が pass しており、`B-5=5a` の範囲では追加観測は不要）。
2. **大量添付時のブラウザメモリ**: ターン合計上限 12 MiB で base64 文字列が最大約 16 MiB メモリに載る。ストリーミング送信 API が無いため受容する（新規の性能目標は設けない）。
3. **既存 `--verbose` 出力との関係**: `--verbose` は起動情報と daemon stderr のみを出す（`acp_cli_runner.dart`）ため base64 は出ない。実装後に E1 の「出力全文に base64 が含まれない」検査で確認する。
4. **`/api/chat/send` の 18 MiB 上限導入による既存利用への影響**: 既存テストはすべて小さい本文のため非回帰。18 MiB を超える本文を投げる正規の使い方は現行コードでも成功し得るが、実運用では想定しない（`REQ-04` 条件 6 の非回帰範囲は添付なしの通常リクエスト）。

## 11. 添付状態の遷移（両クライアント共通の考え方）

```text
[空]
  │ 追加（CLI: /attach <path> / UI: ファイル選択・D&D）
  │   事前検査 NG → 理由を表示し [空] のまま（RPC なし・状態不変）
  ▼
[1〜4 枚保持]
  │ 追加（上限内）→ [1〜4 枚保持]
  │ 追加（5 枚目）→ 拒否、現在の保持内容は不変
  │ 解除（CLI: /detach [n] / UI: 削除ボタン）→ 減る
  │ 送信（CLI: 本文行 or /send / UI: 送信ボタン）
  │   事前検査 NG・ファイル失効・RPC/HTTP エラー → 理由を表示し [1〜4 枚保持] を維持（再送可能）
  │   成功 → [空]
  ▼
[空]（次のターンへ持ち越さない）
```

- 失敗時に保持する理由: `20_app_requirement.md` S7（失敗しても CLI は添付状態を変化させず、kanban UI は送信前の添付・本文を保持する）。
- サーバー側の無汚染（タイムライン 0 件・Blob 0 個・LLM 0 回）は daemon 側の既存保証（直前プラン `42_spec_drivers_vision_and_acp_chat.md` §3.2・§4.1）に依存し、クライアント側で再実装しない。

## 12. 実装時に参照する現行コードの事実（確認済み）

| 事実 | 根拠 |
| --- | --- |
| `CliSlashCommandHandler.tryHandle` は `/` で始まる行を先に処理し、未知は `[Command Error] Unknown slash command` + `failed: true` | `cli_slash_commands.dart` L109 以降、L293-296 |
| `_botOnlyCommands = {'/use','/personas','/kanban','/board'}` で非 Bot モードの早期拒否 | 同 L43-48、L124-130 |
| REPL は空行を読み飛ばす（`trimmed.isEmpty → continue`）、バッチは `--batch-file` と `_loadBatchInputs` で空行と `#` 行をスキップ | `acp_cli_runner.dart` L828-835、L417-425、L910-934 |
| `_dispatchLine` は `tryHandle` → `group` なら `_dispatchGroupChatTurn` → それ以外は `session/prompt`（`prompt: [{'type':'text','text': trimmed}]`） | 同 L937-1001 |
| `_dispatchGroupChatTurn` は `sessionId?` / `agentHomeDir?` / `cwd` / `message` を送る | 同 L1030-1063 |
| `CliLineAction({this.shouldQuit = false, this.failed = false})` | `cli_mode_and_session_state.dart` L47-55 |
| `session/prompt` の `extractPromptInput` は `type == 'image'` の生 Map を収集し、`uri` / `data:` 接頭辞は `InlineImageIngestor` が拒否 | `session_rpc_handlers.dart` L1310-1347、`inline_image_ingestor.dart` L100-115 |
| `_fm_agent_os/group_chat_send` は既に `images`（Map のリスト）を受理し、`message` は省略可能 | `chat_rpc_handlers.dart` L111-145 |
| `/api/chat/send`・`/api/chat/group/send` は現行 `message` 必須（空で `FormatException` → 400） | `kanban_server.dart` L521-536、L743-768 |
| `_readJsonBody` は `utf8.decoder.bind(request).join()` + `jsonDecode`、`FormatException` は 400 `{'error': ...}`、上限・タイムアウトなし | 同 L979-990、L228-233 |
| `_sendJson` は `_bridge.redactor.redactJson(body)` を通す | 同 L999-1010 |
| `sendChatPrompt` / `sendGroupChat` は空メッセージを `WireJsonRpcException(invalidParams)` で拒否 | `kanban_acp_bridge.dart` L511-524、`kanban_acp_bridge_renewal.dart` L134-147 |
| CSP は `img-src 'self' data:`、`connect-src 'self' ws://127.0.0.1:<port>` | `kanban_csrf.dart` L34-48 |
| `submitChatMessage()` は空本文で即 return し、現行は送信前に `input.value = ''` を実行している（失敗時に本文が失われる） | `web/js/04_pane_center_chat.js` L776-848 |
| `api(path, method, body)` は `X-CSRF-Token` 付与とエラー抽出を担う（`parsed.reason + ': ' + parsed.error` または `parsed.error`） | `web/js/01_state_and_api.js` L122-144 |
| `renderCenterChat()` は `entry.kind` / `entry.text` のみを使う（`metadata` は未使用） | `web/js/04_pane_center_chat.js` L636-670 |
| `ChatTimelineEntry.toJson` は `metadata` を含む、要素は `ImageAttachmentRef.toJson`（`mediaId` / `mimeType` / `byteLength` / `width` / `height` 等） | `chat_timeline_entry.dart` L80-90、`media_types.dart` L164-176 |
| `expectedWebJsFiles` は 8 ファイル固定で不一致は `StateError`、UI テストも同じ 8 件を固定アサート | `tool/embed_web_assets.dart` L5-14、`kanban_workbench_ui_test.dart` L142-155 |
| UI テストは `innerHTML/outerHTML/insertAdjacentHTML/DOMParser` の JS 使用と HTML のインラインイベント属性（`onclick=` 等）を禁止 | `kanban_workbench_ui_test.dart` L114-128 |
| E3-4 は `agent_workbench` の engine 系 5 依存禁止、`kanban_ui_*` は `kanban_ui_assets.dart` 単体、web/lib の `http(s)://` 0 件、`loopbackIPv4` 限定を検査 | `stage3_architecture_and_purity_test.dart` L361-470 |
| `mise run analyze` / `web:embed` / `web:check` / `test` / `build` が存在 | `mise.toml` L13-95 |
