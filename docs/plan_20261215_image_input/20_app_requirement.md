# 20_app_requirement.md — 利用場面・代表操作・成功結果・スコープ定義（Agent Kernel 画像入力＆仮想コンテキストメモリ管理拡張）

- **プラン**: `docs/plan_20261215_image_input/`
- **当初要望・根本原因調査**: [10_claim.md](./10_claim.md)
- **詳細要求・受け入れ条件（正本）**: [30_requirement.md](./30_requirement.md)
- **進捗管理正本**: [90_status.md](./90_status.md)

---

## 1. 対象環境・起動形態・適用制約

- **実行 OS**: Windows 11 (64-bit) — Win32 Job Object FFI（`kernel32.dll`）および NTFS パス正規化・ジャンクション／シンボリックリンク境界検査を含む。
- **ツールチェイン・パッケージ構成**:
  - `mise` + Dart SDK `3.14.1`（Pub Workspaces 7 パッケージ構成: `agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`, `agent_acp`, `agent_workbench`）
  - Jujutsu (`jj`) `0.47.x`（`0.46.0` 互換、colocated リポジトリ、隔離ワークスペース対応）
  - **外部画像ライブラリ・ネイティブ FFI 追加禁止**: 画像のフォーマット検証・寸法取得・EXIF/メタデータ無劣化除去はすべて純 Dart 標準ライブラリ（および既存 `crypto` / `path`）のみで実装し、新規の外部 Pub パッケージ依存や画像用ネイティブバイナリ／FFI を一切追加しない。
- **対応する実行形態**:
  1. **ACP 標準サーバー (`agent_os_daemon` / `AcpServer`)**:
     - Mode A（単一リポジトリ・単体エージェント）および Mode B / Mode C（マルチペルソナ Bot Home）における `initialize` / `session/new` / `session/prompt`。
  2. **マルチペルソナ・グループチャット (`_fm_agent_os/group_chat_send`)**:
     - Mode B / Mode C Bot Home における複数ペルソナ協調議論（`contextId == 'chat:group'`）。
  3. **単体 AOT 3 `.exe` ＆ `dart run` 両対応維持**:
     - `build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe`（クリーン `PATH` 下の単体起動）および `dart run`、`embed_web_assets.dart --check`（`web:check`）の完全維持。

---

## 2. コンテキスト別 Blob スコープと仮想メモリ投影ライフサイクル

### 2.1 `SessionKey.contextId` スコープによる Blob 格納とクオータ境界

すべての入力画像は、検証および無劣化 EXIF/メタデータ除去を経た後の SHA-256 ハッシュをファイル名とし、`SessionKey(personaId, contextId)` の **`contextId` スコープ** ごとに以下のパスへアトミック保存される：

`<stateRootDir>/.agent_os/media/<encodedContextId>/<sha256>.<ext>`

| 実行モード / 対話形態 | `stateRootDir`（`[D-803]`） | `SessionKey(personaId, contextId)` 例 | Blob 共有・隔離の振る舞い | コンテキスト累計クオータ |
| :--- | :--- | :--- | :--- | :--- |
| **Mode A 単体対話** | `targetWorkspaceDir` (`cwd`) | `mode_a :: session:<sessionId>`（または明示 `contextId`） | セッション（`contextId`）ごとに独立ディレクトリへ隔離 | 同一 `encodedContextId` 内で累計 **`100 MiB`** または **`50 枚`**（超過時は `EDQUOT: MEDIA_QUOTA_EXCEEDED`） |
| **Mode B / C 1:1 チャット** | `agentHomeDir`（Mode C でも対象リポジトリは非汚染） | `kurumi :: chat:direct:kurumi`<br>`chato :: chat:direct:chato` | ペルソナ別の 1:1 コンテキストごとに独立ディレクトリへ完全隔離（他 1:1 コンテキストからの横断参照不可） | 同上（各 `chat:direct:<persona>` ごとに `100 MiB / 50 枚`） |
| **Mode B / C グループチャット** | `agentHomeDir` | `kurumi :: chat:group`<br>`chato :: chat:group`<br>`tillhi :: chat:group` | 全参加ペルソナが同一 `contextId == 'chat:group'` を共有するため、**1 回の検証・EXIF 除去・保存で全ペルソナからゼロコピー共有** | `chat:group` コンテキスト全体で `100 MiB / 50 枚`（台帳レスで一貫集計） |
| **カンバンカード（予約互換）** | Mode B/C: `agentHomeDir`<br>Mode A: `workspaceRoot` | `<persona> :: card:<cardId>` | カード（`card:<cardId>`）単位で独立ディレクトリへ隔離可能 | 各 `card:<cardId>` ごとに `100 MiB / 50 枚` |

### 2.2 案 B（単一ステップ Segment 2 投影）＋ `sys_mem_pagein` オンデマンド再投影のライフサイクル

| 時点 | Segment 0（System） | Segment 1（Append-Only History） | Segment 2（Ephemeral Tail） | LLM Wire 送信と Prefix Cache への影響 |
| :--- | :--- | :--- | :--- | :--- |
| **① 画像付きターン Step 1** | 不変 | 過去ターンのみ（不変） | 動的サマリ＋当ターン入力テキスト＋**当ターン添付画像（実体投影対象）** | Segment 2 の末尾 `user` メッセージのみマルチモーダル配列（画像バイナリ base64 付き）で送信。Segment 0 + 過去 Segment 1 の KV Prefix Cache は完全ヒット。 |
| **② 同ターン Step 2 以降 & 次ターン以降** | 不変 | 当ターン `CanonicalUserTurn` がコミット済み（投影時は原文＋**`[ImageRef <mediaId>: ...]` テキストスタブのみ**、base64 0 B） | 空（Step 1 成功直後にクリア＋`invalidateTokenAnchor()` 済み） | 画像バイナリは一切再送されず、テキストのみの String メッセージとして送信。Segment 0 + Segment 1 全体の KV Prefix Cache が維持される。 |
| **③ 過去ターン画像の `sys_mem_pagein` 呼び出し（Step N）** | 不変 | `sys_mem_pagein({"mediaId": "<mediaId>"})` の `CanonicalToolResultTurn`（メタ確認 JSON のみ、base64 0 B）が末尾に追記 | 次の 1 ステップ用に指定 `<mediaId>` の `ImageAttachmentRef` を一時セット | Segment 1 の過去スタブや過去ターンは 1 バイトも書き換えない（Prefix Cache 不変）。 |
| **④ 再投影ステップ（Step N+1）とその直後** | 不変 | Step N までの履歴（不変） | **再投影された過去画像（実体投影）**＋再投影識別ラベル | **Step N+1 の 1 回だけ** Segment 2 で画像バイナリを再送して視覚確認。Step N+1 成功直後に Segment 2 再投影スロットを自動クリア＋`invalidateTokenAnchor()` し、Step N+2 以降は再びテキストのみに戻る。 |

---

## 3. 代表利用シナリオ（現行動作 vs 改善後の成功結果）

### シナリオ S1: ACP `session/prompt` による画像付き質問・画像のみ投稿と Step 2+ Prefix Cache 維持（`REQ-01`, `REQ-03`, `REQ-07`）
- **場面**: 外部 ACP クライアント（`tsukaishi` 等）が `initialize` で `promptCapabilities.image == true` を確認し、`session/prompt` の `prompt` 配列に `{ "type": "text", "text": "このエラー画面の原因を調べて" }` と `{ "type": "image", "mimeType": "image/png", "data": "<base64>" }` を入れて送信する（またはテキストなしの画像ブロック単体で送信する）。エージェントは Step 1 で画像を見てから `sys_read_lines` を呼び、Step 2 でコードと突き合わせて最終回答を返す。
- **現行動作**:
  - `initialize` に `image: true` が無く、`type == 'image'` は無視され、画像のみ投稿は `Invalid params: prompt must contain at least one non-empty text block.` で拒否される。
- **成功時の期待結果**:
  1. `effectiveSession` 確定後に画像が検証・EXIF 除去されて `<stateRootDir>/.agent_os/media/<encodedContextId>/<sha256>.png` に保存され、`ChatTimelineEntry` にメタ参照のみが記録される（画像のみ時は `text: "[Attached 1 image(s)]"`）。
  2. **Step 1** の LLM リクエストでは、Segment 2 の末尾ユーザーメッセージにテキストと PNG 画像がプロバイダ固有の Wire 形式で含まれ、モデルが画像内容を読み取って `sys_read_lines` を呼び出す。
  3. **Step 2**（および次ターン）の LLM リクエストでは、画像バイナリは一切送信されず、Segment 1 のユーザーターンは原文＋`[ImageRef img_...: image/png WxH (... bytes, sha256: ...) — ... Call sys_mem_pagein({"mediaId":"img_..."}) to re-inspect ...]` のプレーンテキスト String となり、トークン見積りもスタブ文字列分に正確に下がって KV Prefix Cache が維持される。

### シナリオ S2: `sys_mem_pagein` による過去画像（および Dirty Swap 退避済み画像）のオンデマンド再投影（`REQ-04`）
- **場面**: 画像を送ってから数ターン（または大量のファイル読取による Dirty Page Swap 発生後）が経過し、ユーザーが「最初に貼ったスクショの右上の数値と今の設定値を比べて」と指示する。エージェントは履歴内の `[ImageRef <mediaId>: ...]`（または `[SummaryPage ...]`）を見て `sys_mem_pagein({"mediaId": "<mediaId>"})` を呼び出す。
- **現行動作**:
  - `sys_mem_pagein` は `pageId: "pg_XXXX"` の Clean Page / Dirty Swap テキスト復元専用であり、画像再投影機能は存在しない。
- **成功時の期待結果**:
  1. エージェントが `sys_mem_pagein({"mediaId": "<mediaId>"})` を呼ぶと、カーネルが `CapRight.memManage` と「当該 `mediaId` がこのプロセスの自コンテキスト履歴（Segment 1 または自セッション Dirty Swap）に属していること」および Blob 実体の存在を検証する。
  2. `CanonicalToolResultTurn` には base64 を含まないメタ確認結果のみが記録され、**直後の次の 1 LLM ステップ（Segment 2）でのみ** 対象画像のバイナリが再投影される。エージェントは画像を視覚的に再確認して正確な比較回答を返し、そのステップ完了直後に Segment 2 の再投影画像は自動クリアされる（Segment 0 + Segment 1 の過去履歴は 1 バイトも書き換わらない）。
  3. 他コンテキスト（別の 1:1 ペルソナチャット等）の `mediaId` や未投影の架空 `mediaId` を指定した場合は Fail-Closed で拒否され、万一ディスク上の Blob ファイルが外部削除されていた場合もクラッシュせず `ENOENT` 明示エラーが返る。また既存の `sys_mem_pagein({"pageId": "pg_0002"})` は従来通り 100% 動作する。

### シナリオ S3: グループチャット（`_fm_agent_os/group_chat_send`）での画像共有議論と Vision 非対応混在時の安全継続（`REQ-02`, `REQ-08`）
- **場面**: マルチペルソナ Bot Home（例: `@kurumi`［Vision 対応モデル］、`@chato`［Vision 対応モデル］、`@legacy_text`［Vision 非対応モデル］）のグループチャット（`chat:group`）へ、ユーザーが UI スクショ画像付きメッセージ（または画像のみ）を投稿する。`@kurumi` が画像を見て発言し `@chato` にメンションを回し、その後ラウンドロビン意図確認（`checking_intent`）へ入る。
- **現行動作**:
  - `_fm_agent_os/group_chat_send` は画像を受け付けられず、また仮にエラーが出ると `GroupChatOrchestrator` は 1 人のエラーでラウンド全体を即異常終了させる。
- **成功時の期待結果**:
  1. 画像は 1 回だけ検証・EXIF 除去され、`<agentHomeDir>/.agent_os/media/<encoded('chat:group')>/<sha256>.<ext>` に保存される。`chat:group` タイムラインのユーザー発言エントリにメタ参照が記録される。
  2. `@kurumi` のターン Step 1 で未読の投稿画像が Segment 2 に実体投影されて視覚確認でき、続いてメンションされた `@chato` のターン Step 1 でも同じ Blob がゼロコピーで Segment 2 に実体投影されて視覚確認できる。両者の Segment 1 にはそれぞれ `[ImageRef <mediaId>: ...]` が残り、以降のターンでは再送されず、必要時に各自のセッションから `sys_mem_pagein` で再確認できる。
  3. ラウンドロビン `checking_intent` で Vision 非対応の `@legacy_text` に順番が回った際、画像を黙って剥がしてテキストだけで幻覚発言させることも、ラウンド全体をエラー停止させることもせず、`@legacy_text` の画像未読ターンを安全にスキップしてラウンドを正常収束（`converged_all_pass` 等）させる。一方、ユーザーが `@legacy_text` のみを明示メンションして画像を送り有効な Vision 対応応答者が 1 人もいない場合は、隠蔽せず `VISION_NOT_SUPPORTED` の明示通知／エラーで安全停止する。

### シナリオ S4: 不正フォーマット・サイズ超過・クオータ超過・URI 指定に対する OOM 前の早期拒否と無汚染保証（`REQ-02`, `REQ-05`, `REQ-07`, `REQ-08`）
- **場面**: クライアントが ① 5 MiB を超える巨大 base64、② 1 ターン 5 枚または合計 12 MiB 超、③ 4097px 超／16MP 超／25:1 の極端アスペクト比、④ SVG やアニメーション WebP、拡張子/MIME を `image/png` と偽装した HTML/壊れた JPEG、⑤ `uri: "https://..."` や `file://...`、`data:image/png;base64,...` プレフィックス混入、⑥ コンテキスト累計 100 MiB または 50 枚超過の画像を `session/prompt` または `group_chat_send` に送信する。
- **成功時の期待結果**:
  1. サイズ超過 base64 は **`base64Decode` を実行する前の文字数検査** で即座に `EINVAL` 拒否され、ヒープ OOM スパイクを起こさない。
  2. ①〜⑤ は明確な `EINVAL`（`IMAGE_URI_NOT_SUPPORTED` / `INVALID_IMAGE_FORMAT` / サイズ・枚数・寸法超過理由付き）、⑥ は `EDQUOT: MEDIA_QUOTA_EXCEEDED` で拒否される。
  3. いずれの失敗時も、**`ChatTimelineStore` への書き込みは `0` 件、`.agent_os/media/` への新規 Blob 残留（および `.tmp` 残骸）は `0` 個、セッションメモリ汚染は `0` 件、LLM API リクエストは `0` 回** の完全無汚染状態が保たれる。

### シナリオ S5: 純 Dart 無劣化 EXIF 除去・`Orientation` 注記・`SecretRedactor` 境界と全監査ログ base64 0 B（`REQ-05`）
- **場面**: GPS 座標やカメラシリアル番号を含む JPEG EXIF（`APP1`）＋ `Orientation = 6`、秘密トークン文字列を含む PNG `tEXt` チャンクや WebP `EXIF`/`XMP ` チャンクを持つ画像が入力される。
- **成功時の期待結果**:
  1. ピクセルデータを再エンコード劣化させることなく、コンテナチャンク操作のみで EXIF / XMP / テキストメタデータチャンクが完全除去された状態で Blob 保存・LLM 送信される。
  2. 除去前に `Orientation = 6` が検知され、Step 1 Segment 2 の `[ImageNote ...]` および Segment 1 の `[ImageRef ..., exif_orientation: 6 ...]` に未回転ピクセルである旨の注記が付与される（`Orientation == 1` または未設定時は注記なし）。
  3. `llm_io.jsonl`（`requestDebug`）、`syscalls.jsonl`、ACP `session/update`、セッションスナップショット、`ChatTimelineEntry`、エラー応答のいずれにも **base64 画像データが 1 バイトも出力されず**（`imageCount`, `imageTotalBytes`, `mediaIds` のみ）、`caption` 等の自由テキストに含まれる秘密情報は `SecretRedactor` で確実にマスクされる。

### シナリオ S6: 全 7 LLM プロバイダへの適切な Wire 投影と 2 段構え Vision Capability 判定（`REQ-06`）
- **場面**: 利用者が `openai`（Responses API）、`openrouter` / `nous-portal` / `openai-compat`（Chat Completions）、`gemini`（`v1beta`）、`local-ollama` / `ollama-cloud`（`/api/chat`）の各プロバイダで画像ターンを実行する。また Vision 非対応モデル（カタログ／`/api/show` で既知の非対応モデル、および事前未知だが送信時に HTTP 400/422 を返すモデル）に対して画像ターンを実行する。
- **成功時の期待結果**:
  1. 各プロバイダの公式マルチモーダル Wire 形式へ正確に変換され、かつ **画像が付いていないメッセージ（Segment 0、過去のテキストターン、Segment 1 の `[ImageRef]` スタブターン）は既存の String 形式のまま** 送信される。
  2. カタログ（OpenRouter / Nous Portal `input_modalities`、Ollama `/api/tags` `capabilities`）または `OllamaMetadataClient`（`/api/show` キャッシュ共有）等で **既知の Vision 非対応モデル** は、HTTP リクエストを送る前に `EINVAL: VISION_NOT_SUPPORTED`（`recoverable: false`）で即座に拒否される。
  3. 事前未知（`VisionCapability.unknown`）のモデルが HTTP 400 または 422 で画像を拒否した場合は、`OllamaDriver` を含む全ドライバで `EPROVIDER: VISION_NOT_SUPPORTED`（`recoverable: false`）へ正規化され、**無意味なリトライを `0` 回に抑止** して即座に呼び出し元へ返却される（画像を捨ててテキストだけ送るサイレント握りつぶしは絶対に行わない）。

---

## 4. スコープ定義（今回実装・後続移管・対象外）

### 4.1 今回の対象範囲（`今回実装`: 全 9 REQ）
1. Ring 0 Canonical IR 拡張（`ImageAttachmentRef`, `MediaBlobStore` IF, `VisionCapability`, `CanonicalUserTurn.images`, `EphemeralTailSegment`, `ProjectedMessage`）と `[D-817]` スナップショット／`DirtySwapRecord` 後方互換（`REQ-01`）
2. `SessionKey.contextId` スコープの `FileMediaBlobStore`（衝突ゼロ `<safePrefix>__<sha256_12>` パス制御、1:1 隔離＆`chat:group` ゼロコピー共有、台帳レス `100 MiB / 50 枚` クオータ `EDQUOT: MEDIA_QUOTA_EXCEEDED`、symlink Fail-Closed、VFS 遮断）（`REQ-02`）
3. 案 B メモリ寿命（当ターン Step 1 Segment 2 実体投影 → `commitInitialUserPromptIfNeeded` クリア＋`invalidateTokenAnchor()` → Step 2+ Segment 1 `[ImageRef]` スタブ投影、4 契約ガード）と保守的 512px タイル式トークン見積り（`REQ-03`）
4. `sys_mem_pagein` による過去画像（Segment 1 / Dirty Swap）の単一ステップ Segment 2 再投影、自動クリア、既存 `pg_XXXX` 完全互換、および `CapRight.memManage`＋自コンテキスト所属認可（Phase 1.5 ① 同梱）（`REQ-04`）
5. 画像バリデーション・数値上限（`base64Decode` 前 OOM 早期拒否：5 MiB/枚・4 枚・12 MiB/ターン、4096px・16MP・20:1、PNG/JPEG/WebP 限定・アニメ WebP/SVG/URI 拒否）・純 Dart 無劣化 EXIF/メタデータ除去・`Orientation != 1` 注記・`SecretRedactor` 境界と全ログ base64 0 B 保証（`REQ-05`）
6. 全 7 LLM プロバイダ画像 Wire 投影（画像付きメッセージのみ配列化の最小変更原則）と 2 段構え Vision Capability 判定・エラー正規化（事前 `EINVAL: VISION_NOT_SUPPORTED`／HTTP 400・422 `EPROVIDER: VISION_NOT_SUPPORTED` リトライ 0 回、サイレント握りつぶし禁止）（`REQ-06`）
7. ACP `initialize`（`promptCapabilities.image: true`）・`session/prompt` 画像抽出（画像のみターン許可）、`effectiveSession` 確定後かつタイムライン書込前の無汚染検証・保存順序、`ChatTimelineEntry` メタ記録（`REQ-07`）
8. グループチャット（`_fm_agent_os/group_chat_send` / `GroupChatOrchestrator`）の画像添付・無汚染順序・複数ペルソナ未読画像 Step 1 投影＆`sys_mem_pagein` 連携・Vision 非対応混在時の安全スキップ／明示通知制御（Phase 1.5 ② 同梱）（`REQ-08`）
9. 7 パッケージ Pure-Wire 境界（`E3-1`〜`E3-5`）・外部画像パッケージ／FFI 追加ゼロ・デーモン `stdout` 純度・既存テスト非回帰・単体 AOT 3 `.exe` ＆ `web:check` 維持（`REQ-09`）

### 4.2 後続移管（Deferred to Subsequent Plans — 理由付き明示分離）
1. **EXIF `Orientation` に基づくピクセル物理回転（旧 Phase 1.5 ③）**:
   - **理由**: JPEG 等のピクセル物理回転には純 Dart でのフル画像デコード・非可逆再エンコード（または外部画像パッケージ導入）が必要となり、「外部画像パッケージ・FFI 追加ゼロ」「無劣化チャンクストリップ」「低メモリ・OOM 防止」の今回制約とトレードオフになるため。今回は EXIF 除去前に `Orientation != 1`（`2..8`）を検知してモデルへテキスト注記（`[ImageNote ...]` / `exif_orientation`）を付与することで実用性を担保し、物理回転は後続移管とする。
2. **スクリーンショット等のツール結果画像・画面キャプチャ syscall（旧 Phase 2：`CanonicalToolResultTurn` 画像 / `CapRight.uiCapture` / Tier 1〜3 / Ring 2 `ApprovalGate`）**:
   - **理由**: OS ウィンドウ／画面撮影には Win32 GDI/DXGI 等の新規ホストドライバ、専用 Capability（`CapRight.uiCapture`）、撮影対象 Tier 分類、送信先モデル（ローカル vs クラウド）を明示した Ring 2 承認 UI フローの別枠設計が必要であるため。なお、`role: "tool"` 画像非対応プロバイダでもツール結果画像を扱える基盤となる「`sys_mem_pagein` と同型の単一ステップ Segment 2 画像投影パイプライン」は今回の `REQ-03` / `REQ-04` で確立される。

### 4.3 対象外（Out of Scope — 今回実装・検証に含めないもの）
1. **`acp_cli_client` および `agent_workbench` Web UI の画像添付・プレビュー表示フロントエンド UI**:
   - **理由**: 利用者合意により、今回の範囲は外部クライアント（`tsukaishi` 等）や JSON-RPC 呼び出しを受け付けるサーバー／カーネル／ドライバ／ACP 契約（`session/prompt` および `_fm_agent_os/group_chat_send`）までとし、CLI スラッシュコマンドでのローカル画像添付糖衣構文や Web ワークベンチ上のファイルピッカー・ドラッグ＆ドロップ・サムネイル描画 UI の実装は対象外とする（※既存 UI アセット整合 `web:check` と 3 `.exe` ビルドの非回帰維持は `REQ-09` に含む）。
2. **外部画像 URL / ホストファイルパス参照（`uri: "https://..."`, `"file://..."`）のフェッチ機能、および外部有償クラウド LLM API への実課金ライブ通信テスト**:
   - **理由**: SSRF および任意ホストファイル読取（VFS バイパス）を構造的に防ぐためインライン base64 のみを受理仕様とし（`uri` は `EINVAL: IMAGE_URI_NOT_SUPPORTED` で明示拒否）、検証はローカルループバック HTTP モックサーバー・フェイクドライバ・実デーモンプロセス `E2` 観測と単体／統合テスト `E1`・純度検査 `E3` で決定論的に完結させる。
