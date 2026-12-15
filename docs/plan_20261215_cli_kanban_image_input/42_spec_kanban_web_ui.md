# 42_spec_kanban_web_ui.md — kanban Web UI の設計詳細と確認手順

- **親設計書**: [40_specification.md](./40_specification.md)（[D-018]〜[D-023]）
- **対象 REQ**: `REQ-05`, `REQ-06`, `REQ-08`（アセット同期）
- **対象ファイル**: `packages/agent_workbench/web/index.html`, `web/styles.css`, `web/js/01_state_and_api.js`, `web/js/04_pane_center_chat.js`, `web/js/08_ws_and_init.js`, `lib/src/kanban_ui_assets.dart`（再生成のみ）
- **無変更**: `kanban_csrf.dart`（CSP・セキュリティヘッダ）、`tool/embed_web_assets.dart` と `expectedWebJsFiles`（8 ファイル固定）、新規 JS / CSS ファイルの追加なし

---

## 1. 添付 UI の DOM と JS 配置（[D-018] / A-05 解決）

### 1.1 なぜ既存 8 ファイルへ収めるか

`tool/embed_web_assets.dart` の `expectedWebJsFiles` は 8 ファイル固定で、不一致は `StateError`、かつ `kanban_workbench_ui_test.dart` も同じ 8 件を固定アサートする。9 番目の JS を追加すると両方を書き換える必要があり、`A-05` のリスクを取る利得がない。よって:

| 追加するもの | 置き場所 |
| --- | --- |
| 添付定数・MIME 決定・添付バッファ配列 | `web/js/01_state_and_api.js`（既存の状態宣言・`escapeHtml` と同じファイル） |
| 添付バー DOM（ファイル選択 input、ボタン、ヒント、プレビュー、注記） | `web/index.html` の `<form id="chat-form">` 内の先頭（`<textarea id="chat-input">` の直前） |
| 添付バーのスタイル | `web/styles.css`（`.chat-form` ブロックの直後） |
| 追加・削除・プレビュー描画・送信・履歴チップ | `web/js/04_pane_center_chat.js` |
| イベント登録（ボタン・file input・D&D） | `web/js/08_ws_and_init.js` の既存 init 関数内（`#chat-form` の submit 登録の近くに追加） |

### 1.2 `index.html` に追加するマークアップ

```html
<div id="chat-attachment-bar" class="chat-attachment-bar">
  <input id="chat-attach-input" type="file" accept="image/png,image/jpeg,image/webp" multiple class="hidden" />
  <div class="chat-attachment-row">
    <button id="btn-chat-attach" type="button" class="subtle small">画像を添付</button>
    <span id="chat-attachment-hint" class="muted-text">最大 4 枚 / 1 枚 5 MiB / 合計 12 MiB（ファイル選択またはドラッグ＆ドロップ）</span>
  </div>
  <div id="chat-attachment-preview" class="chat-attachment-preview hidden"></div>
  <div id="chat-attachment-note" class="muted-text" aria-live="polite"></div>
</div>
```

- **インラインイベント属性は使わない**（既存テストが `on(click|error|load|submit|change|input|keydown|keyup|mouseover)\s*=` を禁止している）。すべて `addEventListener` で結線する。
- 外部 URL・`xmlns` を書かない（E3-4）。`accept` の値に `https://` 等を含めない。
- `id` は上の 6 個（`chat-attachment-bar` / `chat-attach-input` / `btn-chat-attach` / `chat-attachment-hint` / `chat-attachment-preview` / `chat-attachment-note`）。既存の `chat-form` / `chat-input` / `chat-send-btn` / `chat-cancel-btn` は変更しない。
- `type="button"` を明示する（`<form>` 内で submit を誘発しないため）。

### 1.3 `web/js/01_state_and_api.js` に追加する宣言（[D-010] / [D-019]）

```js
// Image attachment limits mirror the daemon contract
// (`InlineImageIngestor` in packages/agent_drivers: maxImagesPerTurn = 4,
// maxDecodedBytesPerImage = 5242880, maxTotalDecodedBytesPerTurn = 12582912).
// The browser cannot import the Dart package, so the numbers are restated
// here and must stay in sync with it.
const CHAT_ATTACHMENT_MAX_COUNT = 4;
const CHAT_ATTACHMENT_MAX_BYTES = 5242880;
const CHAT_ATTACHMENT_MAX_TOTAL_BYTES = 12582912;
const CHAT_ATTACHMENT_MIME_BY_EXT = {
  png: 'image/png', jpg: 'image/jpeg', jpeg: 'image/jpeg', webp: 'image/webp'
};
// Pending (pre-send) attachments: { key, name, size, mimeType, dataUrl }.
const pendingChatAttachments = [];
// In-flight FileReader counters to enforce limits synchronously across multi-select / rapid drops.
let pendingChatAttachmentReadCount = 0;
let pendingChatAttachmentReadBytes = 0;
```

- これらはバンドル全体が 1 個の IIFE（`(() => { ... })();`）に連結されるため、`04_*` / `08_*` からそのまま参照できる（既存の `let growthTimelineStale = true;` 等と同じ流儀）。
- 新しい状態を `window.*` に露出させない（既存テストの `window.__fmWorkbenchHelpers` リストにも追加しない）。

## 2. MIME 決定と拡張子フォールバック（[D-019] / A-06 解決）

`01_state_and_api.js` に次の純関数を追加する（サーバの MIME ホワイトリスト `ImageAttachmentRef.allowedMimeTypes` と同じ 3 種だけを返す）。

```js
function resolveChatAttachmentMimeType(file) {
  const declared = String((file && file.type) || '').trim().toLowerCase();
  if (declared === 'image/png' || declared === 'image/jpeg' || declared === 'image/webp') {
    return declared;
  }
  const name = String((file && file.name) || '').toLowerCase();
  const dot = name.lastIndexOf('.');
  const ext = dot >= 0 ? name.slice(dot + 1) : '';
  return CHAT_ATTACHMENT_MIME_BY_EXT[ext] || '';
}
```

| `File.type` | 拡張子 | 結果 |
| --- | --- | --- |
| `image/png` / `image/jpeg` / `image/webp` | 何でも | 宣言値を採用 |
| 空 / `application/octet-stream` / その他 | `.png` / `.jpg` / `.jpeg` / `.webp` | 拡張子から決定（`A-06` のフォールバック） |
| 何でも | それ以外 / 拡張子なし | `''` → **選択時に拒否**し、`showToast('未対応の画像形式です（PNG / JPEG / WebP のみ）: ' + name, 'error')` |

- 宣言 `File.type` が `image/gif` 等の非対応 MIME でも、拡張子が `.gif` なら `''` になり拒否される（サーバ契約と一致）。
- 確定した `mimeType` を添付要素に保存し、**送信 payload には常にこの確定値を使う**（空の `File.type` を送らない）。

## 3. プレビュー方式と CSP 不変更（[D-020] / A-07 解決）

- **採用**: `FileReader.readAsDataURL(file)` の結果から `,` 以降の生 base64 を抽出し、`/^[A-Za-z0-9+/=]+$/` を検証したうえで、§2 で確定した `mimeType` を用いて `'data:' + mimeType + ';base64,' + base64` に正規化した `dataUrl` を保持し、サムネイルの `<img src>` に使う（Windows 等で `File.type` が空または `application/octet-stream` の場合、`FileReader.readAsDataURL` は `data:application/octet-stream;base64,...` 等を返すため、正規化しないと検証正規表現に弾かれてサムネイルが表示されなくなる）。
- **CSP は変更しない**: `kanban_csrf.dart` の `img-src 'self' data:` の範囲内で成立する。`blob:` / `URL.createObjectURL` は使わない（CSP に `blob:` が無いため）。
- **既存の前提確認（実コード根拠）**: `01_state_and_api.js` の `renderAvatarInto()` が既に `^data:image\/(png|jpeg|webp|gif);base64,[A-Za-z0-9+/=]+$` を検証して `img.src` に代入しており、同じ CSP の下でアイコン表示に使われている。`08_ws_and_init.js` の `pf-icon-file` も `FileReader.readAsDataURL` を使う既存の流儀であり、新しい仕組みは導入しない。
- プレビュー描画（`04_pane_center_chat.js` の `renderChatAttachmentPreview()`）の規則:
  - `preview.replaceChildren()` → 0 件なら `classList.add('hidden')`、それ以外は `hidden` を外す。
  - 各要素は `document.createElement('div')`（`class="chat-attachment-item"`）→ 子に `img`（`class="chat-attachment-thumb"`、`src` は **上記の data URL 検証正規表現を通ったもののみ**、`alt` はファイル名）、名前とサイズのテキスト（`textContent`、例: `shot.png (123456 bytes)`）、削除ボタン（`<button type="button" class="chat-attachment-remove">`、`textContent = '×'`、`addEventListener('click', ...)`）。
  - `innerHTML` / `outerHTML` / `insertAdjacentHTML` / `DOMParser` を一切使わない（既存テストの禁止パターン）。
- スタイル（`styles.css`）: `.chat-attachment-bar { display: flex; flex-direction: column; gap: 4px; }`、`.chat-attachment-row { display: flex; align-items: center; gap: 6px; flex-wrap: wrap; }`、`.chat-attachment-preview { display: flex; gap: 6px; flex-wrap: wrap; }`、`.chat-attachment-item { display: flex; align-items: center; gap: 4px; border: 1px solid var(--border); border-radius: 6px; padding: 2px 4px; }`、`.chat-attachment-thumb { width: 56px; height: 56px; object-fit: cover; border-radius: 4px; }`、`.chat-attachment-remove { background: transparent; border: 1px solid var(--border); border-radius: 4px; cursor: pointer; }`、`.chat-form.is-dragover { outline: 1px dashed var(--accent); }`。
  - **既存 CSS アサーションを壊さない**: `kanbanUiStyles` に `grid-template-columns: repeat(3` を含めない（既存テストが `isNot(contains(...))`）。今回の追加はすべて `flex` で書く。既存の `flex-wrap: nowrap` 文字列は消さない。

## 4. 送信ペイロードと成功／失敗時の状態（[D-021]）

`04_pane_center_chat.js` の `submitChatMessage()` を次のように変える。

1. `const message = input.value.trim(); const attachments = pendingChatAttachments.slice();`
2. `if (!message && attachments.length === 0) return;`（現行の「空なら送らない」を維持しつつ、画像のみを許可 ＝`REQ-05` 条件 4）。
3. `const images = attachments.map(a => ({
     mimeType: a.mimeType,
     data: a.dataUrl.slice(a.dataUrl.indexOf(',') + 1)
   }));`（**`data:` 接頭辞を除去**した生 base64。`images` は添付があるときだけ payload に含める）。
4. グループ: `api('/api/chat/group/send', 'POST', {
     message, ...(images.length ? { images } : {}),
     maxBotTurns: maxTurns, defaultResponderPersonaId: ..., interrupt
   })`。シングル: `api('/api/chat/send', 'POST', {
     message, ...(images.length ? { images } : {}),
     targetPersonaId: ..., contextId: ctxId
   })`。
5. **成功時のみ**クリアする: `input.value = ''` と `clearChatAttachments()` を `await api(...)` の後に移す（現行は await の前に `input.value = ''` を実行しているため、失敗時に本文が失われる。`REQ-05` 条件 5 のためこの順序を変える）。シングル側の楽観的ローカルエントリ（`local_u_<ts>`）の `text` は `message || ('[Attached ' + attachments.length + ' image(s)]')` とし、画像のみ送信時に空バブルが一瞬表示されるのを防ぐ。グループ側の `chat-attachment-note` に進行中表示を出す場合は `try/finally` で必ず戻す。
6. **失敗時**（`catch`）: `showToast(...)`（既存の文言）を出し、本文（`input.value`）と `pendingChatAttachments` はそのまま保持する。シングル側の楽観的ローカルエントリ（`local_u_<ts>` で押し込んだ `user_message`）は、失敗時に **そのエントリを除去して `renderCenterChat()` を再描画**する（未送信メッセージがローカルにだけ残るのを防ぐ）。
7. 送信後（成功・失敗とも）に `renderChatAttachmentPreview()` を呼んで表示を同期する。

- 添付なしリクエストの payload は `images` キーが無い点を含めて現行と完全に同一（`REQ-04` 条件 6 の非回帰）。
- `api()` は既存の `X-CSRF-Token` 付与とエラー抽出をそのまま使う（新規ヘッダ・新規フェッチ経路を作らない）。413 の場合は `err.message` に上限値入りのエラー文が出て、上の `catch` でトースト表示される。
- 添付バーのドラッグ＆ドロップ（`08_ws_and_init.js`）: `#chat-form` に `dragover`（`ev.preventDefault()` + `classList.add('is-dragover')`）、`dragleave`（クラス除去）、`drop`（`ev.preventDefault()` + クラス除去 + `addChatAttachmentFiles(ev.dataTransfer && ev.dataTransfer.files)`）を登録する。
- ファイル選択（`08_ws_and_init.js`）: `#btn-chat-attach` の `click` で `document.getElementById('chat-attach-input')?.click()`、`#chat-attach-input` の `change` で `addChatAttachmentFiles(ev.target.files)` の後に `ev.target.value = ''`（同じファイルを再度選べるようにする。既存 `pf-icon-file` と同じ）。

### 4.1 `addChatAttachmentFiles(fileList)` の規則（`04_pane_center_chat.js`）

1. 入力は `FileList`（`null`/空なら何もしない）。順番に処理する。
2. **枚数（非同期読込中の予約を含む）**: `pendingChatAttachments.length + pendingChatAttachmentReadCount >= CHAT_ATTACHMENT_MAX_COUNT` なら `showToast('画像は最大 4 枚まで添付できます', 'error')` を出して中断（それ以上のファイルは採用しない）。複数ファイル一括選択・連続 D&D でも 4 枚を超えないよう、`FileReader` 起動前に `pendingChatAttachmentReadCount` を同期的にインクリメントし、`load`/`error` 完了時にデクリメントする。
3. **形式**: `resolveChatAttachmentMimeType(file)` が空なら `showToast('未対応の画像形式です（PNG / JPEG / WebP のみ）: ' + name, 'error')` を出して中断。
4. **サイズ（単体）**: `file.size > CHAT_ATTACHMENT_MAX_BYTES` なら `showToast('画像は 1 枚 5 MiB 以下にしてください: ' + name, 'error')` を出して中断。
5. **0 バイト**: `file.size === 0` は `showToast('空のファイルは添付できません: ' + name, 'error')` で中断。
6. **サイズ（ターン合計）**: 確定済み添付の合計バイト数 + `pendingChatAttachmentReadBytes` + `file.size` > `CHAT_ATTACHMENT_MAX_TOTAL_BYTES` なら `showToast('添付画像の合計は 12 MiB 以下にしてください: ' + name, 'error')` を出して中断。
7. 採用するファイルは `pendingChatAttachmentReadCount += 1`・`pendingChatAttachmentReadBytes += file.size` を同期的に予約してから `FileReader` で `readAsDataURL` を開始する。`load` 時は予約を解放し、`rawDataUrl` から `,` 以降の base64 を抽出・検証して `'data:' + mimeType + ';base64,' + base64` へ正規化したうえで、上限再確認（`pendingChatAttachments.length < CHAT_ATTACHMENT_MAX_COUNT` 等）を通過した場合のみ `{ key, name, size, mimeType, dataUrl }` を `pendingChatAttachments` に追加し、`renderChatAttachmentPreview()` を呼ぶ。`error` 時は予約を解放しトーストを出して追加しない。
8. 採用した件数を `#chat-attachment-note` に `textContent` で表示する（例: `2 枚添付中`）。
9. 拒否された場合は **先に採用した分を維持**し、拒否したファイルだけを採用しない（既存の添付を失わない）。

## 5. 履歴の `metadata.images` 表示（[D-022] / `REQ-06`）

`renderCenterChat()`（`04_pane_center_chat.js`）のエントリ描画ループで、`body`（`entry.text`）の直後に添付チップ行を追加する。

- 対象は `entry.metadata && Array.isArray(entry.metadata.images) && entry.metadata.images.length > 0` のエントリのみ。無いエントリの描画は現行と同一（`REQ-06` 条件 3）。
- 生成する DOM は `document.createElement('div')`（`class="chat-attachment-chips"`）内に `document.createElement('span')`（`class="chat-attachment-chip"`）を並べ、すべて `textContent` で文字を入れる。
  - 先頭: `🖼 N 枚`（N = `metadata.images.length`）。
  - 各画像: `<mimeType> <width>x<height>`（欠落時はその項目を省く）。`byteLength` があれば `(N bytes)` を添える。
  - 例: `🖼 2 枚` / `image/png 800x600 (123456 bytes)` / `image/jpeg 1024x768`。
- **画像バイトは一切扱わない**（`metadata.images` の要素に base64 は含まれない。`img` 要素は作らない）。配信エンドポイントの新設や daemon RPC 追加もしない（`B-3=3a`）。
- ローカルの楽観的エントリ（`local_u_...`）には `metadata` を付けない（履歴取得でサーバのエントリに置き換わる）。
- スタイル: `.chat-attachment-chips { display: flex; gap: 4px; flex-wrap: wrap; margin-top: 2px; }`、`.chat-attachment-chip { font-size: 11px; color: var(--muted); border: 1px solid var(--border); border-radius: 10px; padding: 0 6px; }`。
- 履歴エントリの取得経路は既存の `GET /api/chat/history`（`refreshActiveChatHistory()`）のままで、`ChatTimelineEntry.toJson` が `metadata` を含む（現行仕様）。サーバ側の変更は不要。

## 6. アセット再生成と `web:check`（[D-023] / `REQ-05` 条件 6・`REQ-08` 条件 2）

1. `web/index.html`・`web/styles.css`・`web/js/*.js` を編集する。
2. `mise run web:embed` で `packages/agent_workbench/lib/src/kanban_ui_assets.dart` を再生成する（手編集しない。生成物は LF 専用）。
3. `mise run web:check` が成功する（`kanban_ui_assets.dart` と `web/**` が一致）。
4. **8 ファイル構成は不変**（`expectedWebJsFiles` に変更なし、`tool/embed_web_assets.dart` は無変更）。
5. 追加する文字列に `http://` / `https://` / `xmlns=` を含めない（E3-4 のファイルスキャンと `kanbanIndexHtml` 検査に引っかかる）。

## 7. 確認手順（E1）

### 7.1 UI 静的アサーション（`packages/agent_workbench/test/kanban_workbench_ui_test.dart` と同形式）

既存テストファイルへ追加、または同じ手法のテストを新設する（`web/js/*.js` を直接読んで `contains` / `isNot(contains(...))` を検証する形式）。

| # | 対象 | アサーション |
| --- | --- | --- |
| 1 | `web/index.html` | `id="chat-attachment-bar"`, `id="chat-attach-input"`, `id="btn-chat-attach"`, `id="chat-attachment-preview"`, `id="chat-attachment-note"`, `type="file"`, `accept="image/png,image/jpeg,image/webp"`, `multiple` を含む |
| 2 | `kanbanIndexHtml` | `http(s)://` が 0 件、`xmlns=` が 0 件、インラインイベント属性の禁止パターンが 0 件（既存テストがそのまま pass） |
| 3 | `web/js/01_state_and_api.js` | `CHAT_ATTACHMENT_MAX_COUNT = 4`, `CHAT_ATTACHMENT_MAX_BYTES = 5242880`, `CHAT_ATTACHMENT_MAX_TOTAL_BYTES = 12582912`, `function resolveChatAttachmentMimeType(file)` を含む |
| 4 | `web/js/04_pane_center_chat.js` | `function addChatAttachmentFiles(`, `function renderChatAttachmentPreview(`, `function clearChatAttachments(`, `FileReader`, `readAsDataURL`, `dataUrl.indexOf(',')`, `chat-attachment-chip`, `metadata.images` を含む |
| 5 | `kanbanUiScript` | `innerHTML` / `outerHTML` / `insertAdjacentHTML` / `DOMParser` が 0 件（既存アサーション維持）。`URL.createObjectURL` を含まない |
| 6 | `web/js/08_ws_and_init.js` | `chat-attach-input`, `btn-chat-attach`, `'dragover'`, `'drop'`, `addChatAttachmentFiles(` を含む |
| 7 | `kanbanUiStyles` | `chat-attachment-bar` / `chat-attachment-preview` / `chat-attachment-thumb` / `chat-attachment-chip` を含む。`grid-template-columns: repeat(3` を含まない（既存アサーション維持） |
| 8 | `embed_web_assets.dart` | `expectedWebJsFiles` の 8 件固定アサーションが無変更で pass |
| 9 | `kanban_ui_assets.dart` | `web:check` および既存の「bundle と一致」テストが pass |

### 7.2 HTTP レベルの検証（`REQ-05` 条件 3・`REQ-06` 条件 1・2）

1. 既存の `kanban_workbench_ui_test.dart` の統合テスト（GET / + `KanbanServer` 起動）に、添付 UI のアンカー（`id="chat-attachment-bar"` 等）の検証を追加する。
2. `GET /api/chat/history` の応答に `metadata.images` が含まれること: 既存のテストハーネス（mock daemon が返す履歴に `metadata: {images: [{mimeType: 'image/png', width: 800, height: 600, byteLength: 1234}]}` を持つエントリを含める）で `GET /api/chat/history?mode=single` を呼び、応答 JSON の `entries[0].metadata.images[0].mimeType == 'image/png'` を検証する（`42_spec_kanban_http_and_bridge.md` §8.1 の送信テストと組み合わせてもよい）。
3. 送信ペイロードの HTTP 検証: 既存テストの `POST /api/chat/send` に `images` を載せたケース（`42_spec_kanban_http_and_bridge.md` §8.1 #1）で、`api()` 経由のリクエストが受理されることを確認する。

### 7.3 対象外

実ブラウザでの手動操作（ファイル選択ダイアログ、D&D、サムネイルの目視）は `B-5=5a` により合格必須に含めない。実施した場合は証跡として記録する。

## 8. 制約・実装上の注意

- プレビューと履歴チップのすべての文字は `textContent` で設定する（ファイル名に HTML を含む場合の XSS 防止）。
- 画像要素の `src` は data URL 検証正規表現を通ったもののみ設定する。
- 既存の `showToast`（`01_state_and_api.js`）をエラー表示に使う（新しい通知部品を作らない）。
- `#chat-input` の `keydown`（Ctrl+Enter）経路は既存の `submitChatMessage()` 呼び出しのままなので、キーボードからの画像のみ送信も自動的に可能になる（追加のキー処理は不要）。
- グループチャットの進行中フラグ（`groupChatRunning`）とボタン無効化の現行ロジックは変えない。
- `window.__fmWorkbenchHelpers` の既存ヘルパーリスト（7 件）は変えない（追加もしない）。
