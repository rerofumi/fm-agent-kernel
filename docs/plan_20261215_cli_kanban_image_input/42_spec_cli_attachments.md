# 42_spec_cli_attachments.md — CLI 画像添付の設計詳細と確認手順

- **親設計書**: [40_specification.md](./40_specification.md)（[D-001]〜[D-010]）
- **対象 REQ**: `REQ-01`, `REQ-02`, `REQ-03`（＋`REQ-07` の CLI 出力部分）
- **対象ファイル**: `packages/agent_acp/lib/src/cli/cli_mode_and_session_state.dart`, `cli_slash_commands.dart`, `acp_cli_runner.dart`
- **無変更**: `bin/acp_cli_client.dart`、`lib/src/server/**`、他 CLI コマンド（`/rpc`・`/history`・`/use` 等）

---

## 1. 添付バッファ（[D-001] / [D-010]）

`cli_mode_and_session_state.dart` に **値クラス `CliAttachment`**（新規）と **`CliSessionState.attachments`**（新規、既存フィールドの末尾に追加）を定義する。

```dart
/// One locally attached image pending for the next outgoing turn ([D-001]).
///
/// Holds only path and metadata; file bytes are read at send time so that
/// post-attach file changes are detected instead of silently sending stale bytes.
class CliAttachment {
  const CliAttachment({
    required this.path,
    required this.mimeType,
    required this.byteLength,
  });

  final String path;      // p.normalize(p.absolute(...)) 済みの絶対パス
  final String mimeType;  // image/png | image/jpeg | image/webp
  final int byteLength;   // /attach 時のファイル長（バイト）
}
```

- `CliSessionState` に `final List<CliAttachment> attachments = <CliAttachment>[];` を置く（スラッシュコマンドと `_dispatchLine` の双方が同じ `CliSessionState` を参照するため、追加の引き回しが不要）。
- 永続化しない（プロセス終了で消える）。ターゲット（single / group / direct）に依存しない。
- **上限値の参照（[D-010] / A-08 解決）**: `cli_slash_commands.dart` に `import 'package:agent_drivers/agent_drivers.dart';` を追加し、`InlineImageIngestor.maxImagesPerTurn` / `maxDecodedBytesPerImage` / `maxTotalDecodedBytesPerTurn` を直接使う。MIME の許可集合は `package:agent_kernel/agent_kernel.dart` の `ImageAttachmentRef.allowedMimeTypes`（既に両方への依存が pubspec に存在）。**定数の再定義・新規 export は行わない**。

## 2. `/attach <path>`（[D-002] / [D-003]）

### 2.1 引数解析規則（[D-002] / A-01 解決）

1. `trimmed.startsWith('/attach')` かつ（完全一致または `'/attach '`）でマッチさせる（`/attach` を prefix に持つ別コマンドを作らない）。`cmdToken` による判定ではなく `trimmed == '/attach' || trimmed.startsWith('/attach ')` で行う（`/rpc --file` と同形式）。
2. 引数は `trimmed.substring('/attach'.length).trim()` で取得する。**空白で分割しない**（パス中の空白をそのまま許容）。
3. 引数が空 → `[Attach Error] (EINVAL: MISSING_PATH) Usage: /attach <path>`. `failed: true`。
4. 引数の先頭と末尾が**同一の引用符**（`"` または `'`）で、長さ 2 以上の場合、その 1 対だけを剥がす（`"a b.png"` と `'a b.png'`）。それ以外は何もしない。
5. **バックスラッシュはエスケープ解釈しない**（`C:\Users\me\shot.png` はそのままの文字列として扱う）。これは Windows パスと `"` の両立のための確定規則。
6. `p.normalize(p.absolute(rawPath))` で解決する（プロセス CWD 基準。既存の `/rpc --file`・`/board append --file` と同一規則）。
7. 剥がした後のパスが空、または `"` を含む場合、あるいは片側だけに `"` / `'` が残る不整合な引用符の場合はエラー（`O'Brien` のようにファイル名・ユーザ名途中に含まれるアポストロフィ `'` は許容する）。

**受理例**: `/attach shot.png` / `/attach .\shots\\my shot.png` / `/attach "C:\My Shots\a b.png"` / `/attach C:\shots\a.png`（バックスラッシュはそのまま）。
**`--batch-file` との整合**: バッチ行は前後の空白のみが trim される（`acp_cli_runner.dart` の loader）ため、引用符付きパスもそのまま書ける。

### 2.2 事前検査（[D-003]）— 順序と拒否メッセージ

下の順で検査し、1 つでも該当したら **添付バッファを一切変更せず** `failed: true` を返して終わる（RPC は送らない）。

| # | 検査 | 拒否時の出力 | 根拠 |
| --- | --- | --- | --- |
| 1 | `attachments.length >= InlineImageIngestor.maxImagesPerTurn` | `[Attach Error] (EINVAL: TOO_MANY_IMAGES) At most <max> images may be attached per turn (<n> already attached).` | `REQ-03` 条件 2 |
| 2 | `FileSystemEntity.typeSync(resolved) != FileSystemEntityType.file` | `[Attach Error] (ENOENT: FILE_NOT_FOUND) Image file does not exist or is not a regular file: <resolved>` | `REQ-03` 条件 1 |
| 3 | `File(resolved).lengthSync()` が `FileSystemException` を投げる | `[Attach Error] (EIO: FILE_UNREADABLE) Cannot read image file: <resolved>` | `REQ-03` 条件 1 |
| 4 | サイズが `0` | `[Attach Error] (EINVAL: EMPTY_FILE) Image file is empty: <resolved>` | 空ファイルは必ず失敗するため早期に弾く |
| 5 | サイズ > `maxDecodedBytesPerImage` | `[Attach Error] (EINVAL: IMAGE_TOO_LARGE) Image is <n> bytes; per-image limit is <max> bytes.` | `REQ-03` 条件 2 |
| 6 | 拡張子（末尾 `.` 以降を小文字化）が `png` / `jpg` / `jpeg` / `webp` でない | `[Attach Error] (EINVAL: INVALID_IMAGE_FORMAT) Unsupported image extension "<.ext>". Supported: .png, .jpg, .jpeg, .webp` | 非対応形式の事前検査（`20` S7、`A-06` と同じ規則） |
| 7 | 現在の合計 + 本サイズ > `maxTotalDecodedBytesPerTurn` | `[Attach Error] (EINVAL: TURN_IMAGE_BYTES_EXCEEDED) Total attached bytes would be <n>; per-turn limit is <max> bytes.` | `REQ-03` 条件 2（定数はサーバ正本と同じ。4×5 MiB = 20 MiB > 12 MiB のため必用） |
| 8 | `File(resolved).openSync()` が `FileSystemException`（読み取り不可）。成功時は **即座に `.closeSync()` を呼んでハンドルを閉じる**（Windows のファイルロック防止） | `[Attach Error] (EACCES: FILE_UNREADABLE) Cannot read image file: <resolved>` | `REQ-03` 条件 1 |

- 拡張子→MIME: `.png` → `image/png`、`.jpg` / `.jpeg` → `image/jpeg`、`.webp` → `image/webp`。確定した MIME は `ImageAttachmentRef.allowedMimeTypes` に属することを確認する（属さない場合は #6 で拒否済み）。
- **コンテナ署名・寸法・EXIF は検査しない**（サーバが正本。`30_requirement.md` §0）。
- 成功時出力: `[Attach] Added <basename> (<mimeType>, <byteLength> bytes). Attached <n>/<max>.`
- サイズ検査は `lengthSync()` と `openSync()` のみで済み、`/attach` ではファイル内容をメモリに読まない（[D-001]）。
- **`A-06` はブラウザ向けの規則だが、CLI でも同じ拡張子規則を使う**（サーバ契約と一貫し、別の許可集合を作らない）。
- #3 は `lengthSync()` 段階、#8 は `openSync()` 段階の同一理由の重複検査であり、どちらも `FILE_UNREADABLE` で `REQ-03` 条件 1 を満たす（読めないパスは #2〜#7 を通過した後に #8 へ到達する場合は TOCTOU のみ）。

## 3. `/attachments` と `/detach`（[D-004]）

| コマンド | 動作 | 出力 |
| --- | --- | --- |
| `/attachments` | 保持中一覧を表示（RPC なし） | 0 件: `[Attachments] No images attached.` / 1 件以上: `[Attachments] <n>/<max>` の後に各行 `  <i>. <path> (<mimeType>, <byteLength> bytes)`（`i` は 1 始まり） |
| `/detach` | 全解除（RPC なし） | 0 件時: `[Attach] No attachments to clear.` / それ以外: `[Attach] Cleared <n> attachment(s).` |
| `/detach <n>` | `n`（1 始まり）番目を削除 | 成功: `[Attach] Removed <path>. Attached <n>/<max>.` / 非整数: `[Attach Error] (EINVAL: INVALID_INDEX) Usage: /detach [index]`（`failed: true`） / 範囲外: `[Attach Error] (EINVAL: INVALID_INDEX) Attachment index <n> is out of range (1..<len>).`（`failed: true`） |

- 先頭が `/attachments` と `/detach` の完全一致または空白区切りで判定する。`/detach` の引数は `split(RegExp(r'\s+'))` で 3 トークン以上の余分な引数があれば Usage エラー。
- `_botOnlyCommands` に **入れない**（Single / Bot 両モードで利用可、ヘルプも両モードに追記する）。

## 4. `/send` と `_dispatchLine` / `_dispatchTurn` の責務（[D-005] / [D-006]）

### 4.1 `/send`（画像のみターン）

- `CliLineAction` に `final bool sendAttachmentsOnly;` を追加（既定 `false`）。既存呼び出し（`const CliLineAction()`, `CliLineAction(failed: ...)`, `const CliLineAction(shouldQuit: true)`）は無変更で成立する。
- `tryHandle` 内の**ターン送出が不要な枝より後**（`/detach` の直後）で `/send` を処理する：
  - `state.attachments.isEmpty` → `[Attach Error] (EINVAL: NO_ATTACHMENTS) No images attached. Use /attach <path> first.` + `failed: true`（RPC 0 回）。
  - それ以外 → `const CliLineAction(sendAttachmentsOnly: true)`（RPC は打たない）。
- **空行の読み飛ばしは変更しない**（REPL ループの `trimmed.isEmpty → continue` とバッチ loader の空行/`#` スキップはそのまま）。`B-1=1a` の「画像のみは明示コマンド `/send`」はこの仕組みで成立する。
- バッチ例: `--batch-commands "/attach shot.png\n/send\n/quit"` → 画像のみ 1 ターン。`--batch-file` でも同じ 3 行を書くだけ。

### 4.2 `_dispatchLine` の分離

`acp_cli_runner.dart` の `_dispatchLine(String line, {...})` を次の形にし、現在の本体（group / single の分岐）を `_dispatchTurn(String message, {...})` へ移す（シグネチャ・描画・`turnActive`・mid-turn ハンドラ登録・戻り値の意味は現行のまま）。

```dart
final trimmed = line.trim();
final slashAction = await slashCommands.tryHandle(trimmed);
if (slashAction != null) {
  if (!slashAction.sendAttachmentsOnly) return slashAction;
  return _dispatchTurn('', peer: ..., state: ..., ...);
}
return _dispatchTurn(trimmed, peer: ..., state: ..., ...);
```

### 4.3 画像ブロックの生成（[D-006]）

両ターン分岐の共通ヘルパを `AcpCliRunner` に置く（例: `_buildImagePayload`）。戻り値は生成された `List<Map<String, dynamic>>`（送信用）と、失敗時のエラー文。

1. `state.attachments` が空なら空リストを返す（ファイル I/O なし）。
2. 各 `CliAttachment` について送信直前に再検査する（[D-008]）:
   - `FileSystemEntity.typeSync(a.path) != FileSystemEntityType.file` → `(ENOENT: ATTACHMENT_CHANGED) Attached file is no longer available: <path>`
   - `File(a.path).lengthSync() != a.byteLength` → `(EINVAL: ATTACHMENT_CHANGED) Attached file changed since /attach (<expected> → <actual> bytes): <path>. Re-run /attach.`
   - 上記 `lengthSync()` または下記 `readAsBytes()` が `FileSystemException` を投げた場合は `try/catch` で捕捉し、`(EIO: FILE_UNREADABLE) Cannot read image file: <path>` を返す（未捕捉例外で CLI を終了させない）。
3. `base64Encode(await File(a.path).readAsBytes())` で符号化する（`dart:convert` の `base64Encode` は改行なし）。
4. 要素は `{'type': 'image', 'mimeType': a.mimeType, 'data': b64}`。**`uri` は入れない・`data:` 接頭辞は付けない**。
5. 失敗時はエラー文を返し、**RPC を送らず**、`state.attachments` を変更しない（`[Attach Error] (<CODE>: <REASON>) <message>` を 1 行出す）。

## 5. `session/prompt` ペイロード（[D-006]）

```dart
final blocks = <Map<String, dynamic>>[
  if (message.isNotEmpty) <String, dynamic>{'type': 'text', 'text': message},
  ...imageBlocks,
];
if (blocks.isEmpty) { /* /send と事前検査で到達不能。念のため [Attach Error] で failed */ }
final raw = await peer.sendRequest('session/prompt', <String, dynamic>{
  'sessionId': state.sessionId,
  'prompt': blocks,
});
```

- **添付なしの非回帰**: `attachments.isEmpty` のとき `blocks` は `[{'type':'text','text': message}]` となり、キー集合（`sessionId` / `prompt`）も現行と一致する（`REQ-01` 条件 4）。
- 画像のみのときは text ブロックを入れない（`extractPromptInput` は空 text を捨てるのでサーバの解釈は同じ）。
- 送信成功（`sendRequest` が例外を投げずに返った）直後に `state.attachments.clear()` する。`JsonRpcException`（`-32602` / `-32000`）や事前検査失敗では **クリアしない**（[D-008]）。

## 6. グループチャット（[D-007]）

`_dispatchGroupChatTurn(String message, {...})`（現行引数 `trimmed` を `message` に改名）のリクエストを次の形にする。

```dart
final raw = await peer.sendRequest(
  '_fm_agent_os/group_chat_send',
  <String, dynamic>{
    if (state.sessionId != null) 'sessionId': state.sessionId,
    if (state.agentHomeDir != null) 'agentHomeDir': state.agentHomeDir,
    'cwd': state.cwd,
    'message': message,
    if (imageBlocks.isNotEmpty)
      'images': imageBlocks
          .map((b) => <String, dynamic>{'mimeType': b['mimeType'], 'data': b['data']})
          .toList(growable: false),
  },
);
```

- **添付なしの非回帰**: `images` キー自体を付けないため、引数集合は現行と同一（`REQ-02` 条件 4）。
- 画像のみのときは `message: ''` を送る。サーバの `GroupChatOrchestrator.sendGroupMessage` は「本文も画像も空」のときだけ `EINVAL: EMPTY_MESSAGE` なので、画像 1〜4 枚なら受理される（`REQ-02` 条件 2）。
- 成功後に `state.attachments.clear()`（`sendRequest` が例外を投げずに返った時点）。
- 既存の出力処理（`appendedEntries` の `[@personaId] text` 表示、`[Group Round] ...` 行、`stopReason == 'error'` で `failed: true`）は変更しない。

## 7. 保持・クリア・失効時の振る舞い（[D-008]）

| 局面 | `state.attachments` | RPC | 根拠 |
| --- | --- | --- | --- |
| `/attach` 事前検査 NG | 不変 | 0 回 | `REQ-03` 条件 1 |
| 送信直前の再検査 NG（削除・内容変更） | 不変（`/detach` で除去するか `/attach` で追加し直す） | 0 回 | `REQ-03` 条件 1、状態失効後の振る舞い |
| daemon が `-32602` / `-32000` | 不変 | 1 回（拒否される） | `REQ-03` 条件 3、`20` S7 |
| `sendRequest` が成功（`stopReason` が何であれ） | **クリア** | 1 回 | `REQ-01` 条件 3 |
| 送信後の次のテキスト行 | 空のまま（持ち越さない） | 1 回（text のみ） | `REQ-01` 条件 3・4 |
| `/workspace switch`・`/use` によるターゲット切替 | **不変** | — | 添付はパスとメタの集合でターゲット非依存 |
| `/quit` / `/exit` | 破棄 | — | メモリのみ |

- 状態失効（ファイル削除・内容変更）後もプロセスは継続し、**`/attach` で入れ直すか `/detach` で除去すれば次の送信が可能**（`REQ-03` 条件 4）。
- 再送（同じ文面で再実行）は、添付が保持されている限りそのままもう一度送信するだけで成立する。
- 履歴・タイムラインの非汚染（`ChatTimelineStore` 追記 0 件、Blob 0 個、LLM 0 回）は daemon 側の既存保証に依存する（クライアント側では再実装しない）。

## 8. エラー表示と base64 非露出（[D-009]）

- 事前検査・再検査のエラーは `out.writeln('[Attach Error] (<CODE>: <REASON>) <message>')` の 1 行（既存の `[RPC Error]` / `[Board Error]` と同形式）で出し、`const CliLineAction(failed: true)` を返す。
- daemon の拒否は既存のまま（`[Prompt Error -32602] ...` / `[Group Chat Error -32000] ...`）。**新しいエラー表示経路・ログ経路を追加しない**。
- 出力に含めてよいのは **パス・MIME・バイト数のみ**。base64 は一切出さない（`/attachments`・`/attach` 成功行・エラー文のすべて）。
- `--verbose` は起動情報と daemon stderr のみを出す現行仕様のまま（リクエスト JSON をダンプする経路は無い）。
- 出力先は既存の `out`（`CliSlashCommandHandler.out` / `_out`）を使い、標準エラーへの新規出力は増やさない。

## 9. 確認手順（`REQ-01` / `REQ-02` / `REQ-03`）

### 9.1 E1: mock daemon 駆動 CLI テスト（`REQ-01` 条件 1〜4、`REQ-02` 条件 1〜4）

置き場所の例: `packages/agent_acp/test/cli_image_attachment_test.dart`（既存 `cli_mode_and_routing_test.dart` と同じ「一時ディレクトリへ mock daemon スクリプトを書いて `AcpCliRunner` を実行する」形式、または同ファイルへ追加）。mock daemon は受信した `session/prompt` / `_fm_agent_os/group_chat_send` の params をファイルへ記録する。

| # | 操作 | 期待結果（アサーション） |
| --- | --- | --- |
| 1 | `--batch-commands "/attach <png>\n<本文>\n/quit"` | `session/prompt` の `prompt` が 2 要素。要素 0 は `{'type':'text','text':<本文>}`、要素 1 は `{'type':'image','mimeType':'image/png','data':<base64>}`。`data == base64Encode(File bytes)`、`data` が `data:` で始まらない、要素 1 に `uri` キーがない |
| 2 | `--batch-commands "/attach <a.png>\n/attach <b.png>\n/send\n/quit"` | `prompt` が **2 要素で両方 image**（text ブロックなし）、それぞれの `mimeType`・`data` が各ファイルと一致 |
| 3 | 上の 2 の続きに本文行をもう 1 行（`2` の直後に `hello` を追加） | 2 ターン目の `prompt` は **text 1 要素のみ**（添付は持ち越されない） |
| 4 | `--bot-home <dir> --batch-commands "/use group\n/attach <png>\n/send\n/quit"` | `group_chat_send` params の `images` が 1 要素で、キーは `mimeType` と `data` のみ、`message == ''` |
| 5 | `--batch-commands "<本文>\n/quit"`（添付なし） | `prompt` が 1 要素の text ブロックのみ。group 側も `images` キーが **存在しない** |
| 6 | `/attachments`（0 件、2 件） | `[Attachments] No images attached.` / `[Attachments] 2/4` と 2 行の一覧（パス・MIME・バイト数を含む） |
| 7 | `/detach 1` → `/attachments` → `/detach` → `/attachments` | 1 件減る / `[Attach] Cleared 1 attachment(s).` / 0 件表示 |
| 8 | 添付ありで本文行を送信し、後続のテキスト行を送信 | 1 ターン目に image ブロック、2 ターン目は text のみ（`REQ-01` 条件 3・4） |
| 9 | `/help` | 出力に `/attach` / `/attachments` / `/detach` / `/send` を含む（既存の `contains('[Single Agent Mode (mode_a) Commands]')` 等のアサーションは維持） |

### 9.2 E1: 異常系・境界値（`REQ-03` 条件 1〜4）

すべて「**RPC が 0 回**」「**`/attachments` の内容が変わらない**」を合わせてアサートする。

| # | 入力 | 期待出力（先頭一致） |
| --- | --- | --- |
| 1 | `/attach <存在しない.png>` | `[Attach Error] (ENOENT: FILE_NOT_FOUND)` |
| 2 | `/attach <ディレクトリ>` | `[Attach Error] (ENOENT: FILE_NOT_FOUND)` |
| 3 | 4 枚添付後に 5 枚目 | `[Attach Error] (EINVAL: TOO_MANY_IMAGES)`、`/attachments` は 4 件のまま |
| 4 | ちょうど 5 MiB（`5242880` bytes）のファイル | 受理（境界内）。`5242881` bytes は `(EINVAL: IMAGE_TOO_LARGE)` |
| 5 | 3 枚の合計が 12 MiB を超える組み合わせ（`RandomAccessFile.truncate` でスパースに作成してよい。内容は検査されない） | 3 枚目で `(EINVAL: TURN_IMAGE_BYTES_EXCEEDED)` |
| 6 | 拡張子 `.gif` / `.txt` / 拡張子なし | `[Attach Error] (EINVAL: INVALID_IMAGE_FORMAT)` |
| 7 | 空ファイル（`0` bytes） | `[Attach Error] (EINVAL: EMPTY_FILE)` |
| 8 | `/attach "<a b.png>"`（空白を含むパスを引用符で囲む） | 受理（引用符が剥がれて解決される）。引用符なしの `/attach <a b.png>` も同じファイルとして受理される |
| 9 | `/attach C:\\...\\a.png`（バックスラッシュ） | 受理（エスケープ解釈されない） |
| 10 | `/send`（添付 0 件） | `[Attach Error] (EINVAL: NO_ATTACHMENTS)`、RPC 0 回 |
| 11 | `/attach <png>` → ファイル削除 → 本文送信 | `[Attach Error] (ENOENT: ATTACHMENT_CHANGED)`、RPC 0 回、`/attachments` は保持したまま |
| 12 | `/attach <png>` → 内容書換（サイズ変更） → 本文送信 | `[Attach Error] (EINVAL: ATTACHMENT_CHANGED)`、RPC 0 回、保持したまま。その後 `/attach` し直して送信すると成功する |
| 13 | mock daemon が `-32602`（`EINVAL`）を返す | `[Prompt Error -32602] ...`（既存形式）で表示し、添付は保持される。続く `/quit` が正常終了する |
| 14 | mock daemon が `-32000`（`EDQUOT: MEDIA_QUOTA_EXCEEDED`）を返す | `[Prompt Error -32000] ...`（既存形式）で表示し、添付保持、プロセス継続 |
| 15 | 成功した画像付き送信の stdout + stderr（`--verbose` 付きでも） | **テスト用画像の base64 文字列を 1 文字も含まない**（`REQ-07` 条件 1） |

- アサーションのため、mock daemon は `session/prompt` の受領回数と params をファイルに記録する形にする（既存 mock と同じ手法）。
- 画像はテスト内で生成する（例: 既知の最小 PNG バイト列を一時ファイルへ書き出す）。

### 9.3 E2: 実 daemon 観測（`REQ-01` / `REQ-02`）

1. 一時 workspace（`jj` リポジトリ）と PNG ファイル（例: 800x600）を用意する。一時 workspace・PNG・state-root 等の一時物は `.planworks/` 配下に置き、`WP-4` 完了後に削除する（残す価値があるものは `docs/cheatsheet/` へ取り込む）。
2. 実 daemon をソース実行（既存テストと同じく `dart run packages/agent_acp/bin/agent_os_daemon.dart`）し、CLI を `--batch-commands "/attach <png>\nこの画像の内容は？\n/quit"` で 1 ターン実行する。
3. **観測する成果物**:
   - `<stateRootDir>/.agent_os/media/<encodedContextId>/<sha256>.png` が生成されている（`<encodedContextId>` は Mode A の `chat:direct:mode_a`）。
   - `_fm_agent_os/chat_history` の該当エントリに `metadata.images` があり、要素に `mimeType: image/png`・`width`・`height`・`byteLength` が入る（base64 は含まれない）。
   - `text` は本文（画像のみターンなら `[Attached 1 image(s)]`）。
4. **注意**: タイムライン追記と Blob 保存は LLM 呼出より前に完了するサーバ側順序（直前プラン §3.2）のため、クラウド API キーが未設定でも上記 2 成果物は観測できる。LLM 応答の `stopReason` は環境依存のため合否判定に使わない。
5. グループ版（`REQ-02` E2）: `--bot-home` を用意し、`/use group` → `/attach <png>` → `/send` を実行し、`chat:group` スコープの Blob 生成と `chat:group` 履歴の `metadata.images` を観測する（ペルソナの Vision 非対応時の振る舞いはサーバ側既存仕様のまま。この観測では発言完了を要求しない）。

## 10. 実装上の注意・対象外

- `_dispatchLine` の分離は **振る舞いを変えないリファクタ**とする。`renderer.resetTurnDisplay()`・`state.turnActive`・`slashCommands.attachMidTurnHandler(stdinRouter)`・`finally` の解除・`[Prompt Error ...]` / `[Group Chat Error ...]` の文言を変えない。
- `--fail-on-error` / `--fail-fast` との相互作用: 添付エラーは `failed: true` を返すため、両フラグ有効時は既存と同じく終了コード 1 になる（新規の扱いを追加しない）。
- `/rpc session/prompt --file payload.json` による手書き base64 経路は現行のまま（影響させない。`/rpc` は添付バッファを参照しない）。
- `/history` の CLI 表示は変更しない（`REQ-06` は kanban UI の要求。CLI 履歴表示の追加は今回の範囲外）。
- スクリーンショット・カード・ボード経路への添付は対象外（`B-4=4a`）。
- テスト用の巨大ファイル生成はスパースファイル（`RandomAccessFile.truncate`）で行い、リポジトリに大きい fixture を置かない。
