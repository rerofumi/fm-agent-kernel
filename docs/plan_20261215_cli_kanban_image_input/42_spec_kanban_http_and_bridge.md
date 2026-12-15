# 42_spec_kanban_http_and_bridge.md — kanban-app HTTP API / bridge の設計詳細と確認手順

- **親設計書**: [40_specification.md](./40_specification.md)（[D-011]〜[D-017]）
- **対象 REQ**: `REQ-04`、`REQ-06`（HTTP 側）、`REQ-07`
- **対象ファイル**: `packages/agent_workbench/lib/src/kanban_server.dart`, `kanban_acp_bridge.dart`, `kanban_acp_bridge_renewal.dart`
- **無変更**: `kanban_csrf.dart`、CSRF/Origin 検査、`_sendJson`（redactor 経由）、ループバック限定バインド、他の `/api/*` ルート、すべての daemon 側コード

---

## 1. 共通の入力契約（[D-013]）

両ルートは同じヘルパ（例: `List<Map<String, dynamic>> _readImagePayloads(Map<String, dynamic> body)`）で `images` を読む。

| 条件 | 振る舞い |
| --- | --- |
| `images` キーなし / `null` | 空リスト（添付なし、現行と完全に同じ経路） |
| `images` が `List` でない | `FormatException('Field "images" must be an array.')` → 既存の `FormatException` ハンドラで **HTTP 400** `{'error': ...}`、daemon へ送らない |
| 要素が `Map` でない | `FormatException('Each entry of "images" must be an object.')` → **HTTP 400** |
| 要素の `mimeType` / `data` が `String` でない（または欠落） | `FormatException('Each entry of "images" must have string "mimeType" and "data".')` → **HTTP 400** |
| 要素に他のキー（`uri`・`caption`・`type` 等）がある | **無視して捨て、`{'mimeType','data'}` の 2 キーだけを転送する**（許可キーのみ。これにより不正な `uri` が daemon へ届く経路が構造的に存在しない） |
| 枚数・サイズ・MIME の妥当性 | HTTP 層では検査しない（daemon が正本。拒否は `_sendRpcError` の既存マップで 400 等になる） |

- ルート固有の追加検査は「`message` が空かつ `images` が空なら 400」の 1 点のみ（`REQ-04` 条件 3）。
- エラー応答の形は既存の `FormatException` 経路と同じ `{'error': <message>}`（新しいエラー形を作らない）。

## 2. `POST /api/chat/send`（[D-011]）

現行（`kanban_server.dart` L521-536）を次の形にする。

```dart
case '/api/chat/send':
  final message = (_optionalString(body, 'message') ?? '').trim();
  final images = _readImagePayloads(body);
  if (message.isEmpty && images.isEmpty) {
    throw const FormatException('Missing required "message" or "images".');
  }
  final res = await _bridge.sendChatPrompt(
    message: message,
    images: images,
    targetPersonaId: body['targetPersonaId'] as String?,
    contextId: (body['contextId'] as String?) ?? 'chat:main',
    modelOverride: (body['model'] as String?) ?? (body['modelOverride'] as String?),
    reasoningEffortOverride: _optionalString(body, 'reasoningEffort') ??
        _optionalString(body, 'reasoningEffortOverride'),
  );
  await _sendJson(response, HttpStatus.ok, res);
  return;
```

- `message` の読み取りを `(body['message'] as String?)` から `_optionalString(body, 'message')` に変える（非文字列は現行の 500 ではなく **400** `Field "message" must be a string.` になる。グループ側と統一）。正しい文字列を送る既存リクエストの振る舞いは不変。
- 応答フィールド（`ok` / `sessionId` / `personaId` / `contextId` / `runPhase` / `needsBootstrap` / `turnSummary` / 任意 `stopReason`）は一切変えない（`REQ-04` 条件 5）。

## 3. `POST /api/chat/group/send`（[D-012]）

現行（L743-768）の `message` 必須判定を次の形に変える。

```dart
final message = (_optionalString(body, 'message') ?? '').trim();
final images = _readImagePayloads(body);
if (message.isEmpty && images.isEmpty) {
  throw const FormatException('Missing required "message" or "images".');
}
// 既存の maxBotTurns 検査（1..30）はそのまま
final res = await _bridge.sendGroupChat(
  message: message,
  images: images,
  maxBotTurns: maxBotTurns,
  defaultResponderPersonaId: _optionalString(body, 'defaultResponderPersonaId'),
  interrupt: body['interrupt'] == true,
);
```

- `maxBotTurns` の検査とエラー文面、`interrupt` の扱いは変更しない。
- グループラウンドの応答（`botTurnsExecuted`・`maxBotTurns`・`passCount`・`stopReason`・`speakers` 等）も変更しない。

## 4. `_readJsonBody` の本文サイズ上限（[D-014] / A-02 解決）

### 4.1 上限値の導出

| 項目 | 値 | 導出 |
| --- | --- | --- |
| 1 ターンのデコード後合計上限（サーバ正本） | `12,582,912`（12 MiB） | `InlineImageIngestor.maxTotalDecodedBytesPerTurn` |
| 同 base64 文字数上限（サーバ正本） | `16,777,216` | `InlineImageIngestor.maxTotalCleanBase64CharsPerTurn`（＝ 12 MiB の base64 は丁度 `ceil(12582912/3)*4 = 16,777,216`） |
| **本文サイズ上限** | `16,777,216 + 2 * 1024 * 1024 = 18,874,368`（丁度 18 MiB） | 16 MiB の base64（ASCII 1 文字 = 1 バイト）+ JSON エンベロープ（`message` 等他フィールド）用の余裕 2 MiB |

- `agent_workbench` は `agent_drivers` に依存できない（E3-4）ため、値を import できない。`kanban_server.dart` に **公開の定数 1 個** として置き、コメントでサーバ正本（クラス名と定数名）を明示する：

```dart
/// Maximum accepted JSON request body size for all `/api/*` mutating requests ([D-014]).
///
/// Derived from the daemon-side contract (the single source of truth):
/// `InlineImageIngestor.maxTotalCleanBase64CharsPerTurn` = 16,777,216 base64 chars
/// (== `maxTotalDecodedBytesPerTurn` 12,582,912 bytes) plus 2 MiB of JSON envelope
/// headroom. `agent_workbench` must not import `agent_drivers` (E3-4), so the number
/// is restated here and kept in sync with the server contract.
static const int maxJsonBodyBytes = 16777216 + 2 * 1024 * 1024; // 18,874,368 (18 MiB)
```

- これは新しい性能・スループット目標ではなく、**サーバ上限から逆算した入力境界**である（`30_requirement.md` A-02）。

### 4.2 読み取り実装

```dart
Future<Map<String, dynamic>> _readJsonBody(HttpRequest request) async {
  if (request.contentLength > KanbanServer.maxJsonBodyBytes) {
    throw const _JsonBodyTooLargeException();
  }
  final builder = BytesBuilder(copy: false);
  await for (final chunk in request) {
    builder.add(chunk);
    if (builder.length > KanbanServer.maxJsonBodyBytes) {
      throw const _JsonBodyTooLargeException();
    }
  }
  final raw = utf8.decode(builder.takeBytes());
  if (raw.trim().isEmpty) return <String, dynamic>{};
  final decoded = jsonDecode(raw);
  if (decoded is! Map) {
    throw const FormatException('Request body must be a JSON object.');
  }
  return Map<String, dynamic>.from(decoded);
}
```

- `_JsonBodyTooLargeException` は `kanban_server.dart` 内のプライベート例外。`_handleRequest` の `try/catch` で **`FormatException` より前**に捕まえ、`_sendJson(response, HttpStatus.requestEntityTooLarge, <String, dynamic>{'error': 'Request body exceeds the maximum allowed size (<N> bytes).'})` を返す。応答書式は他の 4xx （`{'error': ...}`）と揃える。
- 送信中に上限を超えた場合は `await for` を抜ける（サブスクリプションがキャンセルされる）ので、残りのストリームでメモリを増やさない。413 送信前に `response.persistentConnection = false` を設定し、未消費の本文がキープアライブ接続に残って次リクエストと混ざるのを防ぐ。
- UTF-8 不正は現行と同じく `utf8.decode` の `FormatException` → 400。空ボディ（`{}`）の扱いも現行と同じ。
- **タイムアウトは新設しない**（40 §9 の判断）。`HttpServer` はリクエストごとに並行処理するため、送信の遅い接続が他の API をブロックしない。メモリは上限で有界。
- 影響範囲: `_readJsonBody` は `POST`/`PUT`/`DELETE` の全 `/api/*` で使われるため、上限は全変更系 API に一律に適用される。既存テストの本文はすべて数 KiB なので非回帰。

## 5. `KanbanAcpBridge.sendChatPrompt` の変換（[D-015]）

`kanban_acp_bridge.dart` の署名を次に拡張する（既存呼び出しは既定値で無変更）。

```dart
Future<Map<String, dynamic>> sendChatPrompt({
  required String message,
  List<Map<String, dynamic>> images = const <Map<String, dynamic>>[],
  String? targetPersonaId,
  String contextId = 'chat:main',
  String? modelOverride,
  String? reasoningEffortOverride,
}) async {
  _requireSessionId();
  final trimmedMessage = message.trim();
  if (trimmedMessage.isEmpty && images.isEmpty) {
    throw const WireJsonRpcException(
      WireJsonRpcErrorCodes.invalidParams,
      'Chat message must not be empty.',
    );
  }
  // ... 既存の routing / context 解決 / meta 組み立ては不変 ...
  final promptBlocks = <Map<String, dynamic>>[
    if (trimmedMessage.isNotEmpty)
      <String, dynamic>{'type': 'text', 'text': trimmedMessage},
    for (final img in images)
      <String, dynamic>{
        'type': 'image',
        'mimeType': img['mimeType'] as String,
        'data': img['data'] as String,
      },
  ];
  final raw = await _peer.sendRequest('session/prompt', <String, dynamic>{
    'sessionId': chatSid,
    'prompt': promptBlocks,
    '_meta': meta,
  });
```

- ルーティング（`targetPersonaId` / `chat:direct:` / `@mention` 解決）と `_meta` の内容は一切変えない。`trimmedMessage` が空のとき `_mentionPattern.firstMatch('')` は null なので、ペルソナ解決は既定のまま（画像のみターンで誤ルーティングしない）。
- `prompt` の内容は **添付なしなら現行と同一の 1 要素 text ブロック**（非回帰）。
- 戻り値（`ok` / `sessionId` / `personaId` / `contextId` / `runPhase` / `needsBootstrap` / `turnSummary` / `stopReason`）は不変。**画像バイトを戻り値に含めない**（[D-017]）。
- `images` の引数型に engine 系の型（`ImageAttachmentRef` 等）を使わない（E3-4）。`List<Map<String, dynamic>>` のままで境界を守る。

## 6. `KanbanAcpBridge.sendGroupChat` の変換（[D-016]）

`kanban_acp_bridge_renewal.dart` の `sendGroupChat` を次に拡張する。

```dart
Future<Map<String, dynamic>> sendGroupChat({
  required String message,
  List<Map<String, dynamic>> images = const <Map<String, dynamic>>[],
  int maxBotTurns = 6,
  String? defaultResponderPersonaId,
  bool interrupt = false,
}) async {
  final sid = _requireSessionId();
  final trimmedMessage = message.trim();
  if (trimmedMessage.isEmpty && images.isEmpty) {
    throw const WireJsonRpcException(
      WireJsonRpcErrorCodes.invalidParams,
      'Group chat message must not be empty.',
    );
  }
  // ... 既存の _isGroupChatActive 制御は不変 ...
  final raw = await _peer.sendRequest(
    '_fm_agent_os/group_chat_send',
    <String, dynamic>{
      'sessionId': sid,
      if (isBotMode) 'agentHomeDir': _botHome,
      'cwd': _cwd,
      'message': trimmedMessage,
      if (images.isNotEmpty)
        'images': <Map<String, dynamic>>[
          for (final img in images)
            <String, dynamic>{
              'mimeType': img['mimeType'] as String,
              'data': img['data'] as String,
            },
        ],
      'maxBotTurns': maxBotTurns,
      if (trimmedDefaultResponder != null && trimmedDefaultResponder.isNotEmpty)
        'defaultResponderPersonaId': trimmedDefaultResponder,
      'interrupt': interrupt,
    },
  );
```

- 添付なしでは `images` キー自体を付けない（現行の引数集合と完全一致、`REQ-04` 条件 6）。
- 画像のみのときは `message: ''` を送る（サーバの `GroupChatOrchestrator.sendGroupMessage` は「本文も画像も空」だけ拒否するので、画像があれば受理される）。
- `_fm_agent_os/group_chat_send` の他の引数（`sessionId` / `agentHomeDir` / `cwd` / `maxBotTurns` / `defaultResponderPersonaId` / `interrupt`）は変えない。
- 既存 `_isGroupChatActive` の設定 / 解除と `finally` の順序は変えない。

## 7. 非露出と読み出し経路なし（[D-017] / A-03・A-04 解決）

1. `_sendJson` の `_bridge.redactor.redactJson(body)` 経路は **1 行も変えない**（`REQ-04` 条件 5、`REQ-07` 条件 3）。
2. 本設計が追加する応答フィールドは 0 個（既存フィールドの再利用のみ）。したがって応答 JSON に画像 base64 が入ることはなく、`redactString` が base64 を `<REDACTED>` に置換する事故も起きない。
3. リクエスト側の `images`（base64）は `_readJsonBody` → `_readImagePayloads` → bridge → `_peer.sendRequest` と素通しで、**`redactor` を適用しない**（適用すると画像が壊れる）。現行の `message` も同じくリクエスト側は redact されない。
4. 画像バイトを返す経路を新設しない: `/api/chat/history` は `_bridge.getChatHistory` の戻り値（`ChatTimelineEntry.toJson`、`metadata.images` は `ImageAttachmentRef.toJson` の **メタのみ**）をそのまま返す現行経路のみ。新規エンドポイント・daemon RPC の追加は 0。
5. `agent_workbench` 側で `stateRootDir` / `.agent_os/media/<encodedContextId>/<sha256>.<ext>` の解決やファイル読み取りを行わない（`REQ-07` 条件 5）。
6. 413 のエラー文は上限値の整数のみを含み、リクエストの内容を反響しない。
7. `/api/chat/send`・`/api/chat/group/send` のエラー応答（400 / 502 相当の 500 / `_sendRpcError` マップ）にも画像データを含めない（`WireJsonRpcException.message` は daemon のメッセージで base64 を含まない）。

## 8. 確認手順（E1 / E2）

### 8.1 E1: HTTP テスト（`REQ-04` 条件 1〜6、`REQ-07` 条件 2）

置き場所の例: `packages/agent_workbench/test/kanban_workbench_server_test.dart` への追加、または新規 `kanban_chat_image_server_test.dart`。既存のテストハーネス（mock daemon を繋いだ `KanbanAcpBridge` + `KanbanServer.start`、`loopbackHttpJsonRequest`）と `X-CSRF-Token` ヘッダを使う。

| # | リクエスト | 期待結果 |
| --- | --- | --- |
| 1 | `POST /api/chat/send` `{message:'hi', images:[{mimeType:'image/png', data:<b64>}]}` | 200。mock daemon が受けた `session/prompt` の `prompt` が 2 要素（text と `{type:'image',mimeType:'image/png',data:<b64>}`）。応答 JSON の文字列全体に `<b64>` が含まれない。応答に `ok` / `sessionId` / `personaId` / `contextId` / `turnSummary` が存在 |
| 2 | `POST /api/chat/send` `{images:[{mimeType:'image/jpeg', data:<b64>}]}`（`message` なし） | 200。`prompt` は image 1 要素のみ（text ブロックなし） |
| 3 | `POST /api/chat/send` `{}` / `{message:'   '}` | 400、daemon への受領 0 件 |
| 4 | `POST /api/chat/send` `{message:'hi', images:'nope'}` | 400（`Field "images" must be an array.`）、daemon 0 件 |
| 5 | `POST /api/chat/send` `{message:'hi', images:['x']}` | 400（`Each entry of "images" must be an object.`）、daemon 0 件 |
| 6 | `{message:'hi', images:[{mimeType:'image/png'}]}`（`data` 無し） | 400、daemon 0 件 |
| 7 | `{message:'hi', images:[{mimeType:'image/png', data:<b64>, uri:'file:///etc/passwd'}]}` | 200、daemon が受けた要素に **`uri` キーが無い**（許可キーのみ転送されるため捨てられる） |
| 8 | `POST /api/chat/group/send` `{images:[{mimeType:'image/png', data:<b64>}]}` | 200。`_fm_agent_os/group_chat_send` の `images` が 1 要素（キーは `mimeType` / `data`）、`message == ''` |
| 9 | `POST /api/chat/group/send` `{message:'hi'}` | 200。`group_chat_send` の引数に `images` キーが **無い** |
| 10 | `POST /api/chat/group/send` `{}` | 400、daemon 0 件 |
| 11 | 既存の CSRF テスト（トークン無し 403 / 不正 Origin 403） | 既存アサーションがそのまま pass |
| 12 | `POST /api/chat/send` に `KanbanServer.maxJsonBodyBytes + 1` バイトの JSON（`{"message":"aaaa..."}`） | 413、`{'error': ...}` に上限値の整数を含む、daemon 0 件 |
| 13 | 直後の正常な `POST /api/chat/send`（別接続） | 200（413 でサーバが壊れない） |

- 1 の `<b64>` は既知の小さい PNG バイト列の `base64Encode`（テスト内で生成）。
- 12 は 1 回のみの大きな確保（文字列 1 個）で行い、リポジトリに大きな fixture を置かない。
- 既存テスト（`kanban_workbench_server_test.dart`, `kanban_renewal_server_api_test.dart`, `kanban_improvement_bridge_and_server_test.dart`）が非回帰で pass すること。特に `/api/chat/send` / `/api/chat/group/send` の 400・409 写像テスト（`EINVAL`→400、`ECONFLICT`→409 等）は変更しない。

### 8.2 E2: 実 daemon 観測（`REQ-04` 条件 1・2）

`kanban_improvement_daemon_e2e_test.dart` の方式（実 daemon プロセス + `KanbanServer`）で、小さい PNG 1 枚の base64 を `images` に載せて `POST /api/chat/send` を 1 回送る。確認するのは、`200` が返ること、`GET /api/chat/history?mode=single` の最新エントリに `metadata.images` があること、`.agent_os/media/<encodedContextId>/<sha256>.png` が生成されていること。履歴応答 JSON に画像 base64 が含まれないことも併せて検査する。一時 workspace・PNG・state-root 等の一時物は `.planworks/` 配下に置き、`WP-4` 完了後に削除する（残す価値があるものは `docs/cheatsheet/` へ取り込む）。

## 9. 対象外・実装上の注意

- カード・ボード経路（`/api/cards`, `/api/cards/run`, `/api/cards/edit`, `/api/board/*`）への画像追加は行わない（`B-4=4a`）。
- `GET /` の HTML・CSP・セキュリティヘッダ、`/ws` ハンドシェイク検査、ループバック限定バインド（`InternetAddress.loopbackIPv4`）は一切変更しない（E3-4 の `loopbackIPv4` 検査も不変）。
- WS 通知（`_broadcastWs`・`_emitEvent`）に画像関連の新規フィールドを追加しない（`REQ-07` 条件 2）。
- 応答の `turnSummary` は daemon の `session/prompt` 結果をそのまま包む現行のまま（新規フィールドを足さない）。
- 413 の新規例外を `FormatException` のサブクラスにしないこと（捕獲順に依存する暗黙の挙動を避けるため）。
- `_readJsonBody` の変更は全変更系 `/api/*` に影響するため、変更後に既存の HTTP テスト全体（少なくとも 3 ファイル）を実行して非回帰を確認する。
- テストで mock daemon が `images` を受けたことの確認には、既存の bridge ハーネスが記録する `session/prompt` / `group_chat_send` の params を使う（新規の記録機構を製品コードへ入れない）。
