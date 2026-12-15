# 42_spec_blob_validation_and_exif.md — 詳細仕様②：`SessionKey.contextId` スコープ `FileMediaBlobStore`・OOM 防止 base64 バリデータ・純 Dart 無劣化 EXIF 除去・base64 非露出境界（`[D-1702]`, `[D-1709]`, `[D-1704]`, `[D-1710]`）

- **親設計書**: [40_specification.md](./40_specification.md)
- **対象要求 ID**: `REQ-02`, `REQ-05`（技術引き継ぎ事項 `A-02`, `A-07`, `A-08`）
- **参照チートシート**: [docs/cheatsheet/llm_vision_multimodal.md](../cheatsheet/llm_vision_multimodal.md) §5, §6.2
- **主対象パッケージ**: `packages/agent_domain`, `packages/agent_drivers`, `packages/agent_kernel`

---

## 1. `SessionKey.contextId` 衝突ゼロエンコーダと `FileMediaBlobStore`

D-1702: `SessionKey.contextId` 衝突ゼロ単一ディレクトリエンコーダと `FileMediaBlobStore`（`stateRootDir` 準拠・アトミック冪等保存・symlink Fail-Closed・台帳レス `100 MiB / 50 枚` バッチ純増クオータ・VFS 遮断・`WebResearcher` 非保持）

- **対応 REQ**: `REQ-02`（`A-02`）
- **変更・新設ファイル**:
  - `packages/agent_domain/lib/src/session_key.dart`（`encodeContextDirectoryName` 静的メソッド＆`encodedContextDirectoryName` ゲッター追加）
  - `packages/agent_drivers/lib/src/media/file_media_blob_store.dart`（新設）
  - `packages/agent_drivers/lib/agent_drivers.dart`（`export 'src/media/file_media_blob_store.dart';` 追加）
  - `packages/agent_runtime/lib/src/kernel_bootstrap.dart`（`FileMediaBlobStore(stateRootDir: stateRootDir)` 生成・配線、`WebResearcher` 遮断）

### 1.1 `SessionKey.encodeContextDirectoryName`（衝突ゼロ・トラバーサル不可の単一セグメント規則）

`sanitizeSinglePathSegment` 単体では `chat:direct:a` と `chat_direct_a` が同一文字列に潰れ、`JsonlDirtySwapStore.safeSessionId` は `..` を残すため、`SessionKey.encodedFileStem`（`session_key.dart:57-71`）と同型の **`<safeContextPrefix>__<sha256_12>`** 規則を `SessionKey` に定義する：

```dart
/// Encodes [contextId] into a deterministic, collision-free, single directory segment
/// `<safeContextPrefix>__<sha256_12>` (only `[a-zA-Z0-9_-]`, never `.` or `..` or separators; [D-1702]).
static String encodeContextDirectoryName(String contextId) {
  final normalized = contextId.trim();
  if (normalized.isEmpty) {
    throw ArgumentError.value(
      contextId,
      'contextId',
      'contextId must not be empty.',
    );
  }
  final safePrefix = _sanitizeStemPart(normalized, maxLen: 32);
  final hash12 =
      sha256.convert(utf8.encode(normalized)).toString().substring(0, 12);
  return '${safePrefix}__$hash12';
}

String get encodedContextDirectoryName => encodeContextDirectoryName(contextId);
```

- **安全性保証**:
  - `_sanitizeStemPart` は `[^a-zA-Z0-9_-]`（`:`・`/`・`\`・`.`・空白・NUL 含む全特殊文字）をすべて `_` へ置換し連続 `_` と先頭末尾 `_` を正規化（空時は `'x'`）するため、出力文字集合は厳密に `[a-zA-Z0-9_-]` のみに限定され、`.`・`..`・末尾ドット（Windows NTFS 罠）・パス区切り文字が **1 文字も出現しない**。
  - 末尾の `__<sha256_12>` は正規化前 `normalized` の UTF-8 SHA-256 先頭 12 hex（48 bit）であるため、`chat:direct:a` と `chat_direct_a`、`../a` と `.._a` 等の置換衝突はゼロである。

### 1.2 保存ルート・モード別分離・コンテキスト共有／隔離マトリクス

`FileMediaBlobStore` は `stateRootDir`（`[D-803]` §2.2 に従い Mode B / Mode C は `agentHomeDir`、Mode A は `targetWorkspaceDir`）のみを基点とし、以下のパスへ格納する：

`<stateRootDir>/.agent_os/media/<encodedContextId>/<sha256>.<ext>`

- **Mode C 外部ターゲット非汚染**: Mode C（`agentHomeDir != targetWorkspaceDir`）では `stateRootDir == agentHomeDir` となるため、外部開発対象リポジトリ（`targetWorkspaceDir`）配下に `.agent_os/media` が作られることは一切ない。
- **隔離とゼロコピー共有**:
  - 1:1 チャット（`chat:direct:kurumi` vs `chat:direct:chato`）、Mode A（`session:<id>`）、カンバンカード（`card:<cardId>`）はすべて異なる `<encodedContextId>` ディレクトリへ物理隔離される。
  - グループチャット（`contextId == 'chat:group'`）では全参加ペルソナ（`kurumi::chat:group`, `chato::chat:group` 等）が同一 `<encoded('chat:group')>` ディレクトリを参照するため、入口での **1 回の検証・EXIF 除去・保存のみで全ペルソナからゼロコピー共有** される。

### 1.3 アトミック書き込み・冪等性・symlink Fail-Closed 読み書き・台帳レスバッチクオータ

1. **入力検証とパス境界・symlink Fail-Closed**:
   - `sha256` は `^[0-9a-f]{64}$`、`mimeType` は `'image/png' | 'image/jpeg' | 'image/webp'` を必須検証し、違反時は `EINVAL: INVALID_MEDIA_REF` を返す。
   - `mediaRoot = p.normalize(p.absolute(p.join(stateRootDir, '.agent_os', 'media')))`、`contextDir = p.normalize(p.join(mediaRoot, encodeContextDirectoryName(contextId)))`、`blobPath = p.normalize(p.join(contextDir, '$sha256.$ext'))` を算出する。
   - **境界＆非 symlink 強制（書込・読込・存在確認すべて共通）**:
     - `!p.isWithin(mediaRoot, contextDir) || !p.isWithin(contextDir, blobPath)` の場合は即座に `EPERM: MEDIA_PATH_ESCAPE`（`recoverable: false`）で拒否する。
     - `dotAgentOsDir`（`<stateRootDir>/.agent_os`）、`mediaRoot`、`contextDir`、および `blobPath`（存在時）のそれぞれに対して `FileSystemEntity.isLinkSync(path)`（Windows NTFS ジャンクション／シンボリックリンク検知）を検査し、1 箇所でもリンクであれば `EPERM: MEDIA_SYMLINK_DENIED`（`recoverable: false`）で Fail-Closed 拒否する。さらに既存ファイルが存在する場合は `FileStat.statSync(blobPath).type == FileSystemEntityType.file`（通常ファイル）であることを確認する。
2. **台帳レス `100 MiB / 50 枚` バッチ純増事前クオータ（`putBlobsBatch`）**:
   - プロセス内共有の `static final Map<String, AsyncMutex> _contextMutexes`（`HostPathUtils.platformKey(contextDir)` キー）で同一コンテキストへの並列書込を直列化する。
   - ロック獲得後、書込を 1 バイトも行う前に `contextDir`（存在時、`followLinks: false`）を走査する：
     - `FileSystemEntity.isLinkSync(entity.path)` が見つかった場合は不正リンク混入として `EPERM: MEDIA_SYMLINK_DENIED` で拒否する。
     - `.tmp.` を含む一時ファイル名を除外し、正規 Blob ファイル（`^[0-9a-f]{64}\.(png|jpg|webp)$`）の既存集合 `existingByName: Map<String, int>`（ファイル名 → サイズ）から `existingCount` と `existingTotalBytes` を集計する。
   - 今回の `items` をファイル名（`$sha256.$ext`）で重複排除し、`!existingByName.containsKey(fileName)` である新規ファイル群 `netNewItems` のみから `netNewCount` と `netNewBytes` を算出する（**同一コンテキスト内の既存同一 `sha256` 再添付は純増 `0 枚 / 0 B`**）。
   - **`existingCount + netNewCount > 50` または `existingTotalBytes + netNewBytes > 104857600`（`100 MiB`）** の場合：
     - ディスクへ **1 ファイルも書き込まず**、`SyscallError(code: SyscallErrorCode.edquot, reason: 'MEDIA_QUOTA_EXCEEDED', message: 'Context media quota exceeded (.../50 blobs, .../104857600 bytes).', recoverable: false)` を返す。
3. **アトミック保存と冪等スキップ**:
   - クオータ通過後、`ensureAgentOsGitignoreSync(stateRootDir)` を実行し、`netNewItems` のみを `AtomicFileWriter.writeBytesAtomic(blobPath, item.strippedBytes)` で書き込む（失敗時は `AtomicFileWriter` が `.tmp` を削除し、書込済み新規ファイルがあればロールバック削除して無汚染を保つ）。既に `existingByName` に存在する同一内容は書込を冪等スキップする。
4. **VFS 遮断と `WebResearcher` 隔離**:
   - `.agent_os` は `VfsNamespace._protectedDirs`（`vfs_namespace.dart:197-201`）に含まれているため、エージェントの `sys_read_lines`, `sys_write_file`, `sys_edit_block`, `sys_glob`, `sys_grep` から `/workspace/.agent_os/media` へのアクセスはすべて `EACCES` / `EPERM` で遮断される。
   - `WebResearcher` 子 Isolate（`ChildWorkerLaunchConfig` / `SubAgentWorker`）は `MediaBlobStore` 参照を一切保持せず、ホスト側の `LlmChatSyscallExecutor` および `sys_mem_pagein` でも `pcb.profile == ProcessProfileId.webResearcher` に対して `MediaBlobStore` 解決を `null`（アクセス禁止）とする。

---

## 2. OOM 防止インライン Base64 入力バリデータ

D-1709: インライン base64 入力バリデータ（`uri`/`data:` 拒否・`base64Decode` 前 `6,990,508` chars/枚 ＆ 4 枚/`12 MiB` OOM 早期拒否・解像度 `1..4096`/`16 MP`/`20:1` 境界）

- **対応 REQ**: `REQ-05`
- **新設ファイル**:
  - `packages/agent_drivers/lib/src/media/inline_image_ingestor.dart`（新設；`agent_drivers.dart` から export）

### 2.1 数値上限と `base64Decode` 前の早期拒否パイプライン

`InlineImageIngestor.ingestBatch` は ACP `session/prompt`（`[D-1706]`）と `_fm_agent_os/group_chat_send`（`[D-1713]`）の単一共通入口として、全画像アイテムに対し以下の順序で検査する：

| 検査順序 | 検査条件・定数 | 違反時の `SyscallError`（すべて `recoverable: false`） |
| :---: | :--- | :--- |
| **1. 枚数上限** | `1 <= rawBlocks.length <= 4`（`maxImagesPerTurn = 4`） | `EINVAL: TOO_MANY_IMAGES`（`"At most 4 images may be attached per turn."`） |
| **2. `uri` 拒否** | ブロック内に `'uri'`（または `resource.uri` 画像参照）が non-null で存在する場合（空文字含む） | `EINVAL: IMAGE_URI_NOT_SUPPORTED`（`"External or file image URIs are not supported; pass inline base64 data."`） |
| **3. 宣言 MIME 検査** | `mimeType` が文字列であり、trim + 小文字化後に `'image/png' \| 'image/jpeg' \| 'image/webp'` のいずれかに一致（`image/svg+xml`, `image/gif` 等は即拒否） | `EINVAL: INVALID_IMAGE_FORMAT` |
| **4. `data:` 混入拒否** | `data` が文字列であり、先頭空白を除いた先頭が `'data:'`（大文字小文字不問）で始まらないこと | `EINVAL: INVALID_IMAGE_BASE64`（`"Do not include a data:...;base64, prefix; pass raw base64."`） |
| **5. `base64Decode` 前 OOM 文字数ガード** | ① 生文字列長 `data.length > 7340032`（空白込みハード上限）で即拒否（巨大空白文字列走査 DoS 防止）。<br>② ASCII 空白（`0x20`, `\t`, `\r`, `\n`）のみを単一パスで除外しながら非空白文字数を数え、**1 枚あたり `cleanChars == 0` または `cleanChars > 6990508`**（`= ceil(5,242,880 / 3) * 4`）の時点で **`base64Decode` を呼ばずに即拒否**。<br>③ ターン内の累積 `totalCleanChars > 16777216`（`= (12,582,912 / 3) * 4`）の時点で **`base64Decode` を呼ばずに即拒否**。<br>④ `cleanChars % 4 != 0` または標準 Base64 文字集合外は即拒否。 | 1 枚超過: `EINVAL: IMAGE_TOO_LARGE`<br>ターン合計超過: `EINVAL: TURN_IMAGE_BYTES_EXCEEDED`<br>不正文字/長: `EINVAL: INVALID_IMAGE_BASE64` |
| **6. デコード後実バイト上限** | `base64Decode(cleanBase64)` 実行後（例: `6,990,508` chars でパディング無しの `5,242,881` B を捕捉）：<br>・1 枚: `1 <= decoded.length <= 5242880`（**`5 MiB`**）<br>・ターン合計: `sum(decoded.length) <= 12582912`（**`12 MiB`**） | 1 枚超過: `EINVAL: IMAGE_TOO_LARGE`<br>ターン合計超過: `EINVAL: TURN_IMAGE_BYTES_EXCEEDED` |
| **7. コンテナ実体＆寸法・比率検証** | `[D-1704]` の純 Dart パーサでコンテナ実体 MIME が宣言 `mimeType` と一致し、抽出寸法（WebP `VP8X` はキャンバス寸法と内部ビットストリーム寸法の**両方**）が以下をすべて満たすこと：<br>・`1 <= width <= 4096` かつ `1 <= height <= 4096`<br>・`width * height <= 16777216`（**`16 MP`**）<br>・整数交差乗算 **`width <= height * 20 && height <= width * 20`**（アスペクト比 **`<= 20:1`**、浮動小数点誤差ゼロ） | 寸法/画素/比率違反: `EINVAL: IMAGE_DIMENSIONS_EXCEEDED`<br>構造破損/MIME 偽装/アニメ WebP: `EINVAL: INVALID_IMAGE_FORMAT` |
| **8. 無劣化ストリップ＆バッチ保存** | `[D-1704]` でメタデータ除去後のバイト列に対し SHA-256 と `mediaId = img_<sha16>` を算出し（`caption` は `redactor.redactString` 適用）、全枚分の検証が通った後にのみ `blobStore.putBlobsBatch` を 1 回呼ぶ。 | クオータ超過: `EDQUOT: MEDIA_QUOTA_EXCEEDED` |

---

## 3. 純 Dart 画像コンテナ検証・無劣化 EXIF/メタデータ除去・`Orientation` パーサ

D-1704: 純 Dart 画像コンテナ実体検証・無劣化 EXIF/メタデータストリッパ（PNG `IHDR`/CRC-32/`IEND`、JPEG `SOFn` `0xC4/C8/CC` 除外/`SOS` 停止、WebP RIFF 偶数パディング/`VP8X` `~0x0C`/寸法クロスチェック）＆ EXIF `Orientation` (`0x0112`) 共通パーサ

- **対応 REQ**: `REQ-05`（`A-07`、[docs/cheatsheet/llm_vision_multimodal.md](../cheatsheet/llm_vision_multimodal.md) §5, §6.2 #3）
- **新設ファイル**:
  - `packages/agent_drivers/lib/src/media/pure_dart_image_sanitizer.dart`（新設；外部パッケージ・FFI 追加ゼロ、`dart:typed_data` のみで動作）

### 3.1 PNG 検証＆無劣化ストリッパ（W3C PNG 3rd Ed. 準拠）

1. **シグネチャ＆先頭 `IHDR` 必須検査**:
   - `bytes.length >= 33` かつ先頭 8 bytes が `89 50 4E 47 0D 0A 1A 0A`。
   - Offset `8` の先頭チャンクが `Type == 'IHDR'` かつ `Length == 13` であること。`width = bd.getUint32(16, Endian.big)`, `height = bd.getUint32(20, Endian.big)`（`width == 0 || height == 0` は拒否）。
2. **チャンク境界・CRC-32・アニメーション拒否・終端一致**:
   - チャンク数上限 `maxChunks = 16384`。各チャンクで `length > 0x7FFFFFFF` または `offset + 12 + length > bytes.length`、または `Type` 4 bytes が ASCII 英字（`0x41..0x5A` / `0x61..0x7A`）外なら即 `EINVAL: INVALID_IMAGE_FORMAT`。
   - **CRC-32 一致検査**: IEEE 802.3 多項式 `0xEDB88320`（256 エントリ静的テーブル）で **`Type (4B) + Data (length B)`** の CRC-32 を計算し、チャンク末尾 `uint32BE` と不一致なら破損・改ざん画像として即拒否する。
   - APNG アニメーションチャンク（`'acTL'`, `'fcTL'`, `'fdAT'`）が出現した場合は静止画外として拒否する。
   - `IEND` 到達前に最低 1 個の `IDAT` が存在し、`IEND` は `Length == 0`（CRC `0xAE426082`）であり、**`IEND` 直後のオフセットが `bytes.length` と完全一致すること（末尾ポリグロット付加の拒否）** を必須とする。
3. **EXIF `Orientation` 抽出と無劣化除去チャンク**:
   - `'eXIf'` チャンクが存在する場合は除去前に §3.4 の共通 EXIF パーサで `Orientation` を抽出する。
   - **`'eXIf'`, `'tEXt'`, `'zTXt'`, `'iTXt'`（XMP `XML:com.adobe.xmp` を含む）** の 4 種を出力バッファから完全除外し、描画・色空間チャンク（`IHDR`, `PLTE`, `tRNS`, `gAMA`, `cHRM`, `sRGB`, `iCCP`, `sBIT`, `pHYs`, `IDAT`, `IEND` 等）は元のチャンクバイト列をそのままコピーする。

### 3.2 JPEG 検証＆無劣化ストリッパ（ITU-T T.81 準拠）

1. **シグネチャとマーカー走査ガード**:
   - `bytes.length >= 4` かつ先頭 2 bytes が `0xFF 0xD8` (`SOI`)、3 バイト目が `0xFF`。
   - 最大走査セグメント数上限 `maxSegments = 4096`（悪性細切れマーカーによる CPU DoS 防止）。
   - 各マーカー先頭で `0xFF` の連続パディング（`FF FF ... m`）を合法スキップし、`m == 0x00` または非 `0xFF` 開始に遭遇した場合は即拒否。
   - 単独マーカー（長さ無し）は `0xD8` (`SOI`), `0xD9` (`EOI` — `SOS` 前の出現は不正), `0x01` (`TEM`), `0xD0..0xD7` (`RSTn`) のみ。それ以外は `segLen = uint16BE(pos)` を読み、**`segLen < 2 || pos + segLen > bytes.length`** なら即 `EINVAL: INVALID_IMAGE_FORMAT`。
2. **`SOFn` 寸法取得（`0xC4` / `0xC8` / `0xCC` 厳格除外・縦先横後）**:
   - 有効 `SOFn` マーカーは `0xC0..0xCF` のうち **`0xC4` (`DHT`: ハフマンテーブル)、`0xC8` (`JPG` 予約)、`0xCC` (`DAC`: 算術符号条件) を除外した 13 個**（`0xC0..0xC3, 0xC5..0xC7, 0xC9..0xCB, 0xCD..0xCF`）のみとする。
   - `segLen >= 8` を検証し、ペイロード（`segLen` 2B 直後）から **`height = uint16BE(payloadPos + 1)`（先）、`width = uint16BE(payloadPos + 3)`（後）** を取得する（`height == 0 || width == 0` は拒否）。
3. **EXIF 抽出・`APP1`/`COM` 除去・色空間保持・`SOS` 停止**:
   - **`APP1` (`0xE1`)**: ペイロード先頭 6 bytes が `"Exif\0\0"` (`45 78 69 66 00 00`) の場合は §3.4 で `Orientation` を読み取った上で、**全 `APP1` セグメント（Exif および Adobe XMP を両方含む）を出力から完全除去**する。
   - **`COM` (`0xFE`)**: 全コメントセグメントを出力から完全除去する。
   - **色空間保護**: `APP0` (`0xE0`, JFIF)、**`APP2` (`0xE2`, ICC プロファイル)**、**`APP14` (`0xEE`, Adobe YCbCr/CMYK/YCCK フラグ)**、量子化／ハフマンテーブル（`DQT`, `DHT`, `DRI`, `SOFn`）はそのまま保持する。
   - **`SOS` (`0xDA`) 到達時**: `SOS` 到達時点で有効な `SOFn` 寸法が未取得なら拒否。ファイル末尾側に `EOI` (`0xFF 0xD9`) が存在すること（途中切断でないこと）を確認した上で、**`SOS` マーカー先頭からファイル末尾までをマーカー走査せずそのままバイナリコピーして終了**する。

### 3.3 WebP 検証＆無劣化ストリッパ（RFC 9649 & RFC 6386 準拠）

1. **RIFF / WEBP コンテナヘッダ検証**:
   - `bytes.length >= 20`、offset `0..3 == 'RIFF'`、offset `8..11 == 'WEBP'`。
   - `riffSize = uint32LE(4)` が `riffSize >= 12`、**`(riffSize & 1) == 0`（偶数）**、かつ **`8 + riffSize == bytes.length`**（切断および末尾ポリグロット拒否）を満たすこと。
2. **RIFF チャンク走査・奇数長パディング・アニメ WebP 拒否・寸法クロスチェック**:
   - Offset `12` から `maxChunks = 4096` 上限で走査。各チャンク `[fourCC: 4B][chunkSize: uint32LE][payload: chunkSize B][pad: (chunkSize & 1) B]` について `pos + 8 + chunkSize + (chunkSize & 1) <= bytes.length` を厳格検証し、最終的に `pos == bytes.length` で終端すること。
   - **アニメーション WebP 拒否**: `'VP8X'` の `(flags & 0x02) != 0`（`ANIMATION_FLAG`）、または `'ANIM'` / `'ANMF'` チャンクが 1 個でも出現した場合は即 `EINVAL: INVALID_IMAGE_FORMAT`。
   - **3 レイアウト寸法取得と `VP8X` デコンプレッションボム防止クロスチェック**:
     - `'VP8 '`（4 文字目スペース `0x20`）: `chunkSize >= 10`, `(p[0] & 0x01) == 0`, `p[3..5] == [0x9D, 0x01, 0x2A]`, `w = uint16LE(p, 6) & 0x3FFF`, `h = uint16LE(p, 8) & 0x3FFF`。
     - `'VP8L'`: `chunkSize >= 5`, `p[0] == 0x2F`, `bits = uint32LE(p, 1)`, `((bits >> 29) & 0x07) == 0`（version 0 必須）, `w = (bits & 0x3FFF) + 1`, `h = ((bits >> 14) & 0x3FFF) + 1`。
     - `'VP8X'`: 先頭チャンク（offset `12`, `chunkSize == 10`）必須。`canvasW = 1 + (p[4] | (p[5] << 8) | (p[6] << 16))`, `canvasH = 1 + (p[7] | (p[8] << 8) | (p[9] << 16))`。`VP8X` 使用時も後続に最低 1 個の `'VP8 '` または `'VP8L'` チャンクが存在することを必須とし、**`canvasW x canvasH` と内部ビットストリーム寸法 `bitstreamW x bitstreamH` の両方が `[D-1709]` の寸法・画素数・アスペクト比制限（かつ `bitstreamW <= canvasW && bitstreamH <= canvasH`）を満たすことをクロスチェック**する（`ImageAttachmentRef` に記録する最終寸法は `VP8X` 時は `canvasW x canvasH`、非 `VP8X` 時はビットストリーム寸法）。
3. **WebP 無劣化除去と RIFF 再構築の 3 必須手順**:
   - ① `'EXIF'` チャンクがあれば除去前に §3.4 で `Orientation` を抽出し、**`'EXIF'` および `'XMP '`（4 文字目は ASCII スペース `0x20`）チャンク本体と奇数 `chunkSize` 時の直後 1B パディング**を出力から除外する。
   - ② `'VP8X'` チャンクが存在する場合、出力用コピーのペイロード先頭バイト `p[0]` から **`EXIF_FLAG (0x08)` と `XMP_FLAG (0x04)` を必ずクリア（`p[0] = p[0] & ~0x0C`）** する。
   - ③ 保持チャンク書き出し時は `chunkSize` 奇数チャンクの末尾 `0x00` パディング 1B を維持し、最後に RIFF ヘッダ offset `4..7`（`uint32LE`）へ **`out.length - 8`** を書き戻す。

### 3.4 EXIF TIFF `Orientation` (`0x0112`) 共通パーサ仕様

JPEG `APP1`・PNG `eXIf`・WebP `EXIF` のすべてから呼ばれる共通関数 `int? tryParseExifOrientation(Uint8List exifChunkPayload)`：
1. 先頭 6 bytes が `45 78 69 66 00 00` (`"Exif\0\0"`) なら `tiffStart = 6`、それ以外は `tiffStart = 0`（生 TIFF 両対応）。`exifChunkPayload.length - tiffStart < 8` なら `null`。
2. `tiffStart..tiffStart+1` が `"II"` (`0x49, 0x49`) なら `Endian.little`、`"MM"` (`0x4D, 0x4D`) なら `Endian.big`、それ以外は `null`。
3. `uint16(tiffStart + 2) == 0x002A` を確認し、`ifd0Offset = uint32(tiffStart + 4)` が `>= 8` かつ `tiffStart + ifd0Offset + 2 <= exifChunkPayload.length` であることを確認する。
4. `entryCount = uint16(tiffStart + ifd0Offset)`（上限 `min(entryCount, 512)`）をループし、`entryPos = tiffStart + ifd0Offset + 2 + i * 12`（`entryPos + 12 <= exifChunkPayload.length`）を読む：
   - `tag = uint16(entryPos) == 0x0112` のとき、`fieldType = uint16(entryPos + 2)`, `count = uint32(entryPos + 4)` を確認する。
   - **`fieldType == 3` (`SHORT`) かつ `count == 1` のとき**: TIFF 4B 値欄の左詰め規則に従い、Little-Endian でも Big-Endian でも **`val = uint16(entryPos + 8, endian)`** を読む（`fieldType == 4` `LONG` かつ `count == 1` の非準拠カメラのみ `uint32(entryPos + 8, endian)`）。
   - `val` が `2..8` なら `val` を返し、`1` または範囲外は `null` を返す。
5. 内部 EXIF オフセットが破損していても例外を送出せず `null` を返し、呼び出し元ストリッパがそのメタデータチャンクごと安全に削除する。

---

## 4. `SecretRedactor` 境界と全ログ・通知・履歴における Base64 `0` B 保証

D-1710: `SecretRedactor` 構造化フィールド保護境界と全監査ログ（`llm_io.jsonl`, `syscalls.jsonl`）・ACP 通知・`ChatTimelineEntry`・エラー応答での base64 `0` バイト構造保証

- **対応 REQ**: `REQ-01`, `REQ-05`, `REQ-06`, `REQ-07`, `REQ-08`（`A-08`）
- **変更対象ファイル**:
  - `packages/agent_drivers/lib/src/session/session_snapshot_store.dart`（`redactTurnPreservingSignatures`）
  - `packages/agent_drivers/lib/src/memory/jsonl_dirty_swap_store.dart`（`writeBackTurnGroups`）
  - `packages/agent_drivers/lib/src/session/chat_timeline_store.dart`（`_redactEntry` での `metadata['images']` 構造化フィールド保護）
  - `packages/agent_drivers/lib/src/llm/llm_chat_syscall_executor.dart`（`requestDebug` への `imageCount`, `imageTotalBytes`, `mediaIds` 出力のみ）
  - `packages/agent_acp/lib/src/acp_event_mapper.dart`（`formatToolTitle` での `sys_mem_pagein` `mediaId` 表示、通知への base64 非混入）

### 4.1 `SecretRedactor` 適用対象と除外対象の厳格分離

| データ種別 | `SecretRedactor` の扱い | 理由・実装箇所 |
| :--- | :--- | :--- |
| **画像バイナリ（`Uint8List`）および LLM 送信直前 base64 文字列** | **適用禁止（除外）** | バイナリ／base64 文字列への文字列置換は画像コンテナを破壊するため、`FileMediaBlobStore` および各 `LlmDriver.buildRequestBody` は `SecretRedactor` を通さない。 |
| **`ImageAttachmentRef` の構造化フィールド**（`mediaId`, `sha256`, `mimeType`, `byteLength`, `width`, `height`, `sourceKind`, `metadataStripped`, `exifOrientation`） | **適用禁止（不変保持）** | 短い秘密値登録時の hex 偶然一致による `sha256` / `mediaId` 破損（`FormatException`）を防ぐため、`SessionSnapshotStore`・`JsonlDirtySwapStore`・`ChatTimelineStore._redactEntry`（`metadata['images']` 配列要素）のすべてで `ImageAttachmentRef.redactCaption(redactor)` 相当の選択的赤字化を行う。 |
| **`ImageAttachmentRef.caption`・ユーザー本文・ツール引数・エラーメッセージ** | **全経路で `redactString` 必須** | `InlineImageIngestor` 受付時、`SessionSnapshotStore.save`、`JsonlDirtySwapStore`、`ChatTimelineStore.append`、`AuditLogger`、`throwSyscallRpcError` の全経路で秘密情報を `<REDACTED>` にマスクする。 |

### 4.2 全出力チャネルにおける Base64 `0` バイト構造保証

1. **`llm_io.jsonl` (`LlmIoAuditRecord.requestDebug`)**:
   - `LlmChatSyscallExecutor` は `ProjectedPrompt` から集めた投影対象画像メタのみを集計し、`requestDebug` には以下のみを記録する（バイナリマップ `resolvedImages` は `LlmIoAuditRecord` に一切渡らない）：
     ```json
     {
       "messageCount": 4,
       "toolsCount": 18,
       "imageCount": 1,
       "imageTotalBytes": 184320,
       "mediaIds": ["img_0123456789abcdef"]
     }
     ```
     （※`imageCount == 0` のステップでは既存互換のため `imageCount` / `imageTotalBytes` / `mediaIds` キー自体を省略するか `imageCount == 0` 時は既存キーのみとする → 既存テスト完全非回帰のため **`projectedImages.isNotEmpty` のときのみ上記 3 キーを追加** する）。
2. **`syscalls.jsonl` (`SyscallAuditRecord`)**:
   - `sys_llm_chat` の `args` には `model`, `turnIndex`, `sessionUuid` 等しか入らず、`sys_mem_pagein` の `args` / `resultSummary` / 戻り値にも `mediaId` とメタ数値のみが入るため base64 は `0` バイト。
3. **ACP `session/update` 通知 (`AcpEventMapper`)**:
   - `AgentTurnStartedEvent` に追加する `List<ImageAttachmentRef> userImages` はメタ参照のみであり、`AcpEventMapper` は `session/update` へ base64 を一切送出しない。`formatToolTitle('sys_mem_pagein', args)` は `args['mediaId'] != null ? 'Page in media ${args['mediaId']}' : 'Page in ${args['pageId'] ?? ''}'` を返す。
4. **`ChatTimelineEntry` / RPC エラー応答**:
   - `ChatTimelineEntry.metadata['images']` は `ImageAttachmentRef.toJson()` リストのみを格納する。バリデーション失敗時のエラーメッセージにも入力 `data` 文字列をエコーバックしない（長さや理由コードのみ記載）。

---

## 5. `REQ-02`・`REQ-05` の具体的確認手順（[30_requirement.md](./30_requirement.md) §2 対応）

| 対象 REQ / 受入条件 | 確認手段・テストファイル（予定） | 具体的な検証操作と期待結果 |
| :--- | :--- | :--- |
| **`REQ-02` (1)** `encodedContextId` 非衝突・トラバーサル遮断・Mode A/B/C 保存先・1:1 隔離＆`chat:group` 共有 | `E1`: `packages/agent_drivers/test/file_media_blob_store_test.dart` | ① `chat:direct:a` vs `chat_direct_a` が別ディレクトリ名になること、② `../`, `..\`, `...`, `foo.`, `/`, `\x00` 入力でも `[a-zA-Z0-9_-]` 単一セグメントに収まること、③ Mode C（`agentHomeDir != cwd`）で `cwd` 側に `.agent_os/media` が作られず `agentHomeDir` 側にのみ保存されること、④ `chat:direct:p1` と `chat:direct:p2` が隔離され `chat:group` が複数ペルソナ間で同一 Blob を共有することを検証する。 |
| **`REQ-02` (2)(3)** アトミック冪等保存・symlink Fail-Closed・台帳レス `100 MiB / 50 枚` バッチクオータ | `E1`: `file_media_blob_store_test.dart` | ① `.agent_os/.gitignore` 生成、同一 SHA-256 重複保存時の冪等スキップ、`.tmp` 非残留、不正 `sha256` 拒否、symlink/ジャンクション差し替え時の `EPERM: MEDIA_SYMLINK_DENIED` 拒否、② `50 枚` 保存成功 → 新規 `51 枚目`（および `49 枚` 状態への新規 2 枚バッチ）が `EDQUOT: MEDIA_QUOTA_EXCEEDED` となり途中書込 `0` 個であること、既存同一 SHA-256 再送時は 50 枚上限でも成功すること、③ `100 MiB` ちょうど成功 vs `100 MiB + 1 B` が `EDQUOT` 無汚染拒否となることを検証する。 |
| **`REQ-02` (4)** VFS `.agent_os/media` 遮断と `WebResearcher` 非保持 | `E1`: `file_media_blob_store_test.dart`<br>`E3`: コード＆テスト照合 | `HostFsDriver`（`readLines`, `writeFile`, `glob`, `grep`）で `/workspace/.agent_os/media/...` が保護ディレクトリ拒否されること、および `WebResearcher` 起動構成（`ChildWorkerLaunchConfig` / `pcb.profile == ProcessProfileId.webResearcher`）が `MediaBlobStore` を一切参照できないことを検証する。 |
| **`REQ-05` (1)(2)** `base64Decode` 前文字数上限・枚数・合計・寸法・アスペクト比・偽装/アニメ拒否 | `E1`: `packages/agent_drivers/test/image_validation_and_sanitizer_test.dart` | ① `5 MiB`（受理）vs `5 MiB + 1 B`・`6,990,512` chars 超文字列の `base64Decode` 前早期拒否、`4 枚` vs `5 枚`、合計 `12 MiB` vs `12 MiB + 1 B`、② `1x1` / `4096x4096`（16 MP ちょうど受理）vs `0px` / `4097x100` / `4097x4096`、`2000x100`（20:1 受理）vs `2001x100`（拒否）、WebP `VP8X` キャンバス偽装（`100x100` キャンバス＋内部 `5000x5000` `VP8L`）拒否、③ MIME 偽装、SVG、GIF、アニメ WebP（`0x02` フラグおよびフラグ無し `ANIM`/`ANMF`）、APNG、破損チャンク長/CRC 不一致、`uri` 指定（`IMAGE_URI_NOT_SUPPORTED`）、`data:` プレフィックス混入の `EINVAL` 拒否を検証する。 |
| **`REQ-05` (3)** 純 Dart 無劣化 EXIF / メタデータ除去と `Orientation`（`"II"`/`"MM"`）抽出 | `E1`: `image_validation_and_sanitizer_test.dart` | ① JPEG（`DHT` `0xFFC4` 先行＋GPS/`Orientation=6` Big-Endian `"MM"` & Little-Endian `"II"` `APP1`＋XMP `APP1`＋`COM`＋`ICC APP2`）で `APP1`/`COM` が完全消失し `APP2` と `SOS` 以降ピクセルバイトが 100% 保持され `exifOrientation == 6`（`Orientation=1` 時は `null`）となること、② PNG（`eXIf`, `tEXt`, `zTXt`, `iTXt`）除去後のチャンク整合、③ WebP（奇数長 `EXIF`＋`XMP `＋`VP8X` `0x0C` フラグ）除去後にパディング整合・`VP8X` `0x0C` クリア・`riffSize == out.length - 8` が成立することを検証する。 |
| **`REQ-05` (4)** `SecretRedactor` 境界と全出力 base64 `0` B 保証 | `E1`: `packages/agent_acp/test/acp_image_prompt_and_group_chat_test.dart`<br>`E3`: `LlmChatSyscallExecutor` 構造照合 | 秘密文字列入り `caption` と特徴的ピクセル列を持つ画像を送信し、`llm_io.jsonl`・`syscalls.jsonl`・ACP `session/update`・`ChatTimelineEntry`・スナップショット・エラー応答の全出力文字列中に画像 base64 部分文字列が **`0` 件** であり、`caption` 内の秘密文字列が `<REDACTED>` にマスクされ、`sha256`/`mediaId` が破損しないことを検証する。 |
