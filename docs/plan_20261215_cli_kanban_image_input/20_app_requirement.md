# 20_app_requirement.md — 利用場面・代表入力と操作・成功時の結果・対象環境・範囲

- **プラン**: `docs/plan_20261215_cli_kanban_image_input/`
- **関連**: [10_claim.md](./10_claim.md) / [30_requirement.md](./30_requirement.md) / [90_status.md](./90_status.md)

---

## 1. 対象環境

| 項目 | 内容 |
| --- | --- |
| OS / シェル | Windows 11 / PowerShell（`mise.toml` のタスク実行が前提） |
| ランタイム | Dart 3.14.1（`mise.toml` の `[tools]`）、単体 AOT 3 `.exe`（`build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe`） |
| 構成 | Dart Pub Workspaces 7 パッケージ、jj リポジトリ |
| daemon | `agent_os_daemon`（stdio JSON-RPC）。CLI / kanban-app は既存の stdio 経路で接続 |
| kanban-app | `acp_kanban_app`（`127.0.0.1` ループバック限定、`HttpServer`）＋ 同梱 Web UI（`web/**` が原本） |
| 画像入力 | ローカルファイル（PNG / JPEG / WebP）。1〜4 枚、5 MiB/枚、12 MiB/ターン（サーバ側上限） |
| 添付操作（確定） | CLI: `/attach <path>`（複数回で最大 4 枚）、`/attachments` 一覧、`/detach` 解除、画像のみターンは `/send`。kanban UI: ファイル選択ボタン＋ドラッグ＆ドロップ、送信前のサムネイルプレビュー（B-1=1a / B-2=2a） |
| セキュリティ | 既存の CSRF / Origin 検査（`/api/*`）、`img-src 'self' data:` の CSP、`--permission-policy`、既存の承認フローを変更しない |

## 2. 利用場面（現行動作 → 改善後）

### S1 CLI Single Agent モード: 画像を見せて質問する

- **現行**: `/attach` 等の手段が無く、画像を渡せない（`/rpc session/prompt --file payload.json` の手書き base64 のみ）。
- **改善後**: REPL で `/attach <path>` を実行して添付し（複数回で最大 4 枚、`/attachments` で一覧、`/detach` で解除）、本文を入力して送信すると、`session/prompt` の `prompt` に text ブロックと image ブロック（`mimeType` + 生 base64 `data`）が並ぶ。daemon は併記・画像のみのいずれも受理し、モデルが画像を参照して応答する。**画像のみを送るときは、本文を書かずに `/send` を実行する**（空行の読み飛ばしは従来どおり）。送信後、添付はクリアされ次の発言へ持ち越さない。
- **代表入力**: 800x600 の PNG 1 枚（`/attach shot.png`）＋ 本文「この UI の崩れを指摘して」。画像のみの例: `/attach shot.png` → `/send`。

### S2 CLI Multi-Persona Bot モード 1:1（`/use <personaId>`）

- **現行**: S1 と同じ（画像を渡せない）。
- **改善後**: 添付操作は S1 と同一（`/attach <path>` / `/attachments` / `/detach`、画像のみは `/send`）。宛先は `session/prompt`（`chat:direct:<personaId>`）。daemon は `<stateRootDir>/.agent_os/media/<encodedContextId>/<sha256>.<ext>` に保存し、`_fm_agent_os/chat_history` の `metadata.images` にメタが残る。

### S3 CLI グループチャット（`/use group`、Mode B/C）

- **現行**: `_dispatchGroupChatTurn` が `message` のみを送る。
- **改善後**: 添付操作は S1 と同一（画像のみは `/send`）。送信時に `_fm_agent_os/group_chat_send` の `images` 配列へ載り、daemon は `chat:group` スコープへ保存して各参加ペルソナへ投影する（Vision 非対応モデル混在時の振る舞いはサーバ側既存仕様のまま）。

### S4 CLI バッチ実行（`--batch-file` / `--batch-commands`）

- **現行**: 1 行 1 入力。画像付きの入力行は書けない。
- **改善後**: 添付は `/attach <path>`、画像のみ送信は `/send` の 1 行で書けるため、バッチで「`/attach` → 本文行」や「`/attach` → `/send`」を再現できる。`#` コメント行・空行の読み飛ばしは現行を維持する。

### S5 kanban 1:1 チャットで画像を添付して送る

- **現行**: `#chat-input` にテキストのみ。`/api/chat/send` は `message` 必須（空で HTTP 400）。送信後に画像の痕跡は残らない。
- **改善後**: **ファイル選択ボタン又はドラッグ＆ドロップ**で添付し（4 枚上限、超過は拒否して理由を表示）、送信前に**サムネイルプレビュー（CSP `img-src 'self' data:` の範囲、方式は設計）、削除ボタン、ファイル名・サイズ表示**が出る。「送信」で、ブラウザが画像を base64 化して `/api/chat/send` の `images` に載せ、bridge が `session/prompt` の image ブロックへ変換する。本文が空でも画像 1〜4 枚なら送信できる。送信後は添付欄とプレビューがクリアされ、履歴には `metadata.images` によるメタ（枚数・MIME・寸法など）だけが残る（画像そのものは再表示しない）。

### S6 kanban グループチャットで画像を添付して議題を出す

- **現行**: `/api/chat/group/send` は `message` 必須、`sendGroupChat` も `message` のみ送信。
- **改善後**: S5 と同じ添付操作（ファイル選択 + ドラッグ＆ドロップ + サムネイルプレビュー）で `/api/chat/group/send` の `images` が `_fm_agent_os/group_chat_send` の `images` へ渡り、参加ペルソナが画像を参照して発言する。

### S7 誤った添付（エラー時・境界値の振る舞い）

- **現行**: 添付手段自体が無い。
- **改善後**: クライアントが事前に検出できる誤り（存在しない／読めないファイル、4 枚超過、明らかなサイズ超過、非対応形式）は送信せずにエラー表示する。サーバ側で拒否された場合（`EINVAL` / JSON-RPC `-32602`、`EDQUOT: MEDIA_QUOTA_EXCEEDED` / `-32000`）はその内容を表示し、履歴・タイムラインにターンが増えず、daemon 側に Blob も残らない（サーバ側で保証済み）。失敗しても CLI は添付状態を変化させず（`/attachments` で保持を確認できる）、kanban UI は送信前の添付・本文を保持するので、そのまま修正して再送できる。

### S8 送信済み画像の確認

- **現行**: クライアントが画像を送れないため、履歴に画像関連の情報は出ない。
- **改善後**: 履歴エントリの `metadata.images` を使い、添付の存在・枚数・MIME・寸法がチップ又は枚数表示で分かる（画像バイトの再表示は行わない）。

## 3. 代表入力・操作と成功時の結果（まとめ）

| # | 入力・操作 | 成功時に観測できる結果 |
| --- | --- | --- |
| 1 | CLI: `/attach <path>` で画像 1 枚を添付し本文を送信 | `session/prompt` の `prompt` に image ブロック（`mimeType` + 生 base64、`data:` 接頭辞なし、`uri` なし）と text ブロックが並ぶ |
| 2 | CLI: 本文空で画像 1〜4 枚を送信（`/send`） | 画像のみのターンが受理され応答が返る |
| 3 | CLI: group ターゲットで同じ操作（`/attach` → 本文行又は `/send`） | `group_chat_send` の `images` に同じ構造の要素が入り、グループラウンドが完走する |
| 4 | kanban: ファイル選択／ドラッグ＆ドロップで添付 + 「送信」 | `/api/chat/send` が 200 を返し、履歴取得で該当エントリに `metadata.images` が付く |
| 5 | kanban: グループで添付 + 「送信」 | `/api/chat/group/send` が 200 を返し、議事が進行する |
| 6 | CLI / kanban: 存在しないパス、5 枚目、非対応形式 | RPC を送らずにエラー表示、または daemon の構造化エラーが表示され、履歴も追加されない |

## 4. 範囲

### 4.1 今回含む

- `packages/agent_acp` の CLI 入力導線（`bin/acp_cli_client.dart`, `lib/src/cli/*`）
- `packages/agent_workbench` の HTTP API（`kanban_server.dart`）と ACP ブリッジ（`kanban_acp_bridge.dart` / `kanban_acp_bridge_renewal.dart`）
- kanban Web UI の原本 `packages/agent_workbench/web/**` と生成物 `lib/src/kanban_ui_assets.dart`（`mise run web:embed` で整合を取る）
- 現行文書 `docs/ref_cli.md` / `docs/ref_app.md` の該当節

### 4.2 今回含まない（対象外）

1. カーネル・ドライバ・ACP サーバ側の画像入力実装（直前プランで完了済み、今回は無変更を前提とする）。
2. 画像バリデーション上限・EXIF 除去・クオータの再実装や別値の導入（サーバが正本）。
3. クライアント側での画像変換（縮小・再エンコード・サムネイル生成・回転補正）。
4. 外部画像 URI（`http(s)://` / `file://`）の取得（サーバ契約が `uri` を拒否）。
5. スクリーンショット・syscall 由来の画像入力（直前プランの後続移管）。
6. カンバンカード・ボード・共有ボード操作への画像添付（**対象外。B-4=4a によりチャット入力に限定**）。
7. 画像キャプションの編集 UI（サーバは任意 `caption` を受理するが、クライアントの入力欄は今回作らない）。
8. 実クラウド LLM API への課金ライブ通信検証（直前プランで対象外）。
9. 新しい性能・品質の数値目標（利用者からの改善要求が無いため新設しない）。
10. 送信済み画像の画像バイトの再表示（配信エンドポイントの新設や daemon の読み出し RPC 追加。B-3=3a によりメタのみ表示とする）。

## 5. 省いてよいもの（再現・評価の対象外）

- モデルの視覚理解の正しさ（画像の内容に関する回答の正確さ）は評価対象にしない。確認するのは「クライアントが画像を正しく送り、daemon が受理し、履歴に残る」まで。
- 実ブラウザでの手動操作確認は**対象外（B-5=5a）**。合格に必須とする確認は E1（自動テスト・`analyze` / `web:check` / `test` / `build`）＋ E2（実 daemon に対する画像付き 1 ターンの観測）＋ E3（構造・依存・文書照合）。手動で実施した場合は記録するが、未実施でも合格条件にしない（EX 扱いにはしない）。
