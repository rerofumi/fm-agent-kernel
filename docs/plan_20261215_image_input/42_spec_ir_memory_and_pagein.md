# 42_spec_ir_memory_and_pagein.md — 詳細仕様①：Ring 0 Canonical IR・`[D-817]` スナップショット／Dirty Swap 互換・案 B 単一ステップ投影・`sys_mem_pagein` 過去画像再投影（`[D-1701]`, `[D-1708]`, `[D-1703]`, `[D-1711]`）

- **親設計書**: [40_specification.md](./40_specification.md)
- **対象要求 ID**: `REQ-01`, `REQ-03`, `REQ-04`（技術引き継ぎ事項 `A-01`, `A-02`, `A-03`, `A-04`, `A-05`）
- **参照チートシート**: [docs/cheatsheet/llm_vision_multimodal.md](../cheatsheet/llm_vision_multimodal.md) §4, §6
- **主対象パッケージ**: `packages/agent_kernel`, `packages/agent_drivers`, `packages/agent_runtime`

---

## 1. Ring 0 画像メタ参照型・`MediaBlobStore` 抽象 IF・Canonical IR 拡張

D-1701: Ring 0 画像メタ参照型（`ImageAttachmentRef`, `MediaBlobStore`, `VisionCapability`）と Canonical IR（`CanonicalUserTurn`, `EphemeralTailSegment` 2 スロット分離, `ProjectedMessage`）拡張

- **対応 REQ**: `REQ-01`, `REQ-03`, `REQ-04`（`A-02`, `A-04`）
- **変更・新設ファイル**:
  - `packages/agent_kernel/lib/src/memory/media_types.dart`（新設）
  - `packages/agent_kernel/lib/src/memory/page_types.dart`（`CanonicalUserTurn.images`, `EphemeralTailSegment` 2 スロット追加）
  - `packages/agent_kernel/lib/src/context_memory.dart`（`VirtualContextMemory.appendUserTurn` `images` 引数追加、`ProjectedMessage.images` 追加、`media_types.dart` re-export）
  - `packages/agent_kernel/lib/agent_kernel.dart`（`export 'src/memory/media_types.dart';` 追加）

### 1.1 Ring 0 純度制約（`E3-1` 厳守）

1. `packages/agent_kernel/lib/src/memory/media_types.dart` は Dart 標準の `dart:collection`, `dart:typed_data` とパッケージ内の `../json_map_reader.dart`, `../syscall_error.dart`、`package:agent_wire/agent_wire.dart` (`SecretRedactor`) のみを import する。
2. `dart:io`、`package:agent_domain`、`stdout` 識別子、および `stage3_architecture_and_purity_test.dart` の `E3-1` 禁止メソッド名（`.writeAsString(`, `.writeAsBytes(`, `.openWrite(`, `.create(`, `.delete(`, `.rename(`, `.copy(`）は一切使用しない（`MediaBlobStore` のメソッド名も `putBlobsBatch` / `putBlob` / `readBlob` / `existsBlob` とし、禁止語彙との衝突を構造的に排除する）。
3. Ring 0 の全 IR 型（`ImageAttachmentRef`, `CanonicalUserTurn`, `EphemeralTailSegment`, `ProjectedMessage`, `DirtySwapRecord`）は生バイト配列や base64 文字列フィールドを一切保持しない。

### 1.2 `VisionCapability`・`ImageAttachmentRef`・`MediaBlobStore` 型定義

```dart
/// 3-state model vision support classification used by 2-stage capability checks ([D-1701], [D-1712]).
enum VisionCapability {
  supported,
  unsupported,
  unknown,
}

/// Immutable content-addressed metadata reference to a validated, EXIF-stripped image blob ([D-1701]).
///
/// Never stores raw image bytes or base64 payloads inside Ring 0 IR.
final class ImageAttachmentRef {
  factory ImageAttachmentRef({
    required String mediaId,
    required String sha256,
    required String mimeType,
    required int byteLength,
    required int width,
    required int height,
    String sourceKind = 'inline_base64',
    String? caption,
    bool metadataStripped = true,
    int? exifOrientation,
  }) {
    final cleanId = mediaId.trim();
    if (!_mediaIdPattern.hasMatch(cleanId)) {
      throw FormatException('Invalid ImageAttachmentRef.mediaId "$mediaId".');
    }
    final cleanSha = sha256.trim();
    if (!_sha256LowerHexPattern.hasMatch(cleanSha)) {
      throw FormatException(
        'ImageAttachmentRef.sha256 must be 64 lowercase hex characters.',
      );
    }
    if (!allowedMimeTypes.contains(mimeType)) {
      throw FormatException(
        'Unsupported ImageAttachmentRef.mimeType "$mimeType".',
      );
    }
    if (byteLength <= 0 || width <= 0 || height <= 0) {
      throw const FormatException(
        'ImageAttachmentRef byteLength, width, and height must be > 0.',
      );
    }
    final cleanSource = sourceKind.trim();
    if (cleanSource.isEmpty) {
      throw const FormatException(
        'ImageAttachmentRef.sourceKind must not be empty.',
      );
    }
    int? normalizedOrientation;
    if (exifOrientation != null) {
      if (exifOrientation < 1 || exifOrientation > 8) {
        throw FormatException(
          'ImageAttachmentRef.exifOrientation must be in 1..8 (got $exifOrientation).',
        );
      }
      // Orientation == 1 (normal top-left) is normalized to null per REQ-01 / REQ-05.
      normalizedOrientation = exifOrientation == 1 ? null : exifOrientation;
    }
    final cleanCaption =
        (caption == null || caption.trim().isEmpty) ? null : caption;
    return ImageAttachmentRef._(
      mediaId: cleanId,
      sha256: cleanSha,
      mimeType: mimeType,
      byteLength: byteLength,
      width: width,
      height: height,
      sourceKind: cleanSource,
      caption: cleanCaption,
      metadataStripped: metadataStripped,
      exifOrientation: normalizedOrientation,
    );
  }

  const ImageAttachmentRef._({
    required this.mediaId,
    required this.sha256,
    required this.mimeType,
    required this.byteLength,
    required this.width,
    required this.height,
    required this.sourceKind,
    required this.caption,
    required this.metadataStripped,
    required this.exifOrientation,
  });

  static const Set<String> allowedMimeTypes = <String>{
    'image/png',
    'image/jpeg',
    'image/webp',
  };

  static final RegExp _mediaIdPattern = RegExp(r'^img_[a-zA-Z0-9_-]{8,64}$');
  static final RegExp _sha256LowerHexPattern = RegExp(r'^[0-9a-f]{64}$');

  /// Deterministically derives `mediaId` (`img_<first16HexOfSha256>`) from stripped blob SHA-256.
  static String deriveMediaIdFromSha256(String sha256LowerHex) {
    if (!_sha256LowerHexPattern.hasMatch(sha256LowerHex)) {
      throw FormatException('Invalid sha256 "$sha256LowerHex".');
    }
    return 'img_${sha256LowerHex.substring(0, 16)}';
  }

  /// Fixed canonical file extension for [mimeType] (`png` | `jpg` | `webp`).
  static String extensionForMimeType(String mimeType) {
    return switch (mimeType) {
      'image/png' => 'png',
      'image/jpeg' => 'jpg',
      'image/webp' => 'webp',
      _ => throw FormatException('Unsupported image mimeType "$mimeType".'),
    };
  }

  final String mediaId;
  final String sha256;
  final String mimeType;
  final int byteLength;
  final int width;
  final int height;
  final String sourceKind;
  final String? caption;
  final bool metadataStripped;

  /// Original EXIF Orientation (`2..8`) detected prior to metadata stripping, or `null` when `1`/absent.
  final int? exifOrientation;

  String get shortSha8 => sha256.substring(0, 8);
  String get fileExtension => extensionForMimeType(mimeType);
  String get blobFileName => '$sha256.$fileExtension';

  /// Redacts only free-text [caption] while preserving all structured identifiers and dimensions ([D-1710]).
  ImageAttachmentRef redactCaption(SecretRedactor redactor) {
    if (caption == null) {
      return this;
    }
    return ImageAttachmentRef._(
      mediaId: mediaId,
      sha256: sha256,
      mimeType: mimeType,
      byteLength: byteLength,
      width: width,
      height: height,
      sourceKind: sourceKind,
      caption: redactor.redactString(caption!),
      metadataStripped: metadataStripped,
      exifOrientation: exifOrientation,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'mediaId': mediaId,
        'sha256': sha256,
        'mimeType': mimeType,
        'byteLength': byteLength,
        'width': width,
        'height': height,
        'sourceKind': sourceKind,
        if (caption != null) 'caption': caption,
        'metadataStripped': metadataStripped,
        if (exifOrientation != null) 'exifOrientation': exifOrientation,
      };

  factory ImageAttachmentRef.fromJson(Map<String, dynamic> json) {
    final mediaId = json['mediaId'];
    final sha256 = json['sha256'];
    final mimeType = json['mimeType'];
    final byteLength = json['byteLength'];
    final width = json['width'];
    final height = json['height'];
    final sourceKind = json['sourceKind'] ?? 'inline_base64';
    final caption = json['caption'];
    final metadataStripped = json['metadataStripped'] ?? true;
    final exifOrientation = json['exifOrientation'];

    if (mediaId is! String ||
        sha256 is! String ||
        mimeType is! String ||
        byteLength is! int ||
        width is! int ||
        height is! int ||
        sourceKind is! String ||
        (caption != null && caption is! String) ||
        metadataStripped is! bool ||
        (exifOrientation != null && exifOrientation is! int)) {
      throw const FormatException('Invalid ImageAttachmentRef JSON field types.');
    }
    return ImageAttachmentRef(
      mediaId: mediaId,
      sha256: sha256,
      mimeType: mimeType,
      byteLength: byteLength,
      width: width,
      height: height,
      sourceKind: sourceKind,
      caption: caption as String?,
      metadataStripped: metadataStripped,
      exifOrientation: exifOrientation as int?,
    );
  }
}

/// Single validated blob write item passed to [MediaBlobStore.putBlobsBatch].
final class MediaBlobWriteItem {
  const MediaBlobWriteItem({
    required this.ref,
    required this.strippedBytes,
  });

  final ImageAttachmentRef ref;
  final Uint8List strippedBytes;
}

/// Host-I/O-free Ring 0 contract for context-scoped image blob persistence and resolution ([D-1701], [D-1702]).
abstract interface class MediaBlobStore {
  /// Atomically persists [items] under [contextId] after pre-validating context quota.
  /// On quota failure (`EDQUOT: MEDIA_QUOTA_EXCEEDED`) or I/O failure, writes `0` net-new files.
  Future<SyscallResult<List<ImageAttachmentRef>>> putBlobsBatch({
    required String contextId,
    required List<MediaBlobWriteItem> items,
  });

  /// Convenience single-blob wrapper delegating to [putBlobsBatch].
  Future<SyscallResult<ImageAttachmentRef>> putBlob({
    required String contextId,
    required MediaBlobWriteItem item,
  });

  /// Reads raw stripped bytes for ([contextId], [sha256], [mimeType]), returning
  /// `ENOENT: MEDIA_BLOB_NOT_FOUND` if missing or `EPERM` on symlink/boundary violation.
  Future<SyscallResult<Uint8List>> readBlob({
    required String contextId,
    required String sha256,
    required String mimeType,
  });

  /// Checks whether the backing blob exists and passes boundary/non-symlink checks.
  Future<SyscallResult<bool>> existsBlob({
    required String contextId,
    required String sha256,
    required String mimeType,
  });
}
```

- **Ring 0 同梱実装**:
  - `NoopMediaBlobStore`: `putBlobsBatch` / `putBlob` / `readBlob` は `EIO: MEDIA_BLOB_STORE_UNAVAILABLE`（`existsBlob` は `false`）を返すデフォルト安全実装。
  - `InMemoryMediaBlobStore`: `(contextId, blobFileName) -> Uint8List` をメモリ保持し、`maxBytesPerContext = 104857600`（100 MiB）・`maxBlobsPerContext = 50` の同一バッチ純増クオータロジックを備える Ring 0 単体テスト用実装（削除補助メソッド名は `removeBlobForTest` / `clearAllForTest` とし `.delete(` を避ける）。

### 1.3 `CanonicalUserTurn`・`EphemeralTailSegment`（2 スロット分離）・`ProjectedMessage` 拡張

1. **`CanonicalUserTurn`**（`page_types.dart`、`RV-001` 対応：`const` 無名コンストラクタ維持＋`.withImages` 分離）:
   ```dart
   class CanonicalUserTurn extends CanonicalTurn {
     const CanonicalUserTurn({required this.text})
         : images = const <ImageAttachmentRef>[];

     CanonicalUserTurn.withImages({
       required this.text,
       List<ImageAttachmentRef> images = const <ImageAttachmentRef>[],
     }) : images = List<ImageAttachmentRef>.unmodifiable(images);

     final String text;
     final List<ImageAttachmentRef> images;
     // ...
   }
   ```
   - **無名コンストラクタ `const CanonicalUserTurn({required this.text})`** は引数を追加せず `const` のまま維持し、`images = const <ImageAttachmentRef>[]`（Dart 定数空リスト＝変更不能）で初期化する。これにより変更禁止の既存テスト（`new_providers_driver_test.dart`, `session_snapshot_and_job_store_test.dart` 等）にある `const CanonicalUserTurn(text: ...)` が無変更で `dart analyze` を通過する。
   - **名前付きコンストラクタ `CanonicalUserTurn.withImages(...)`** は `List<ImageAttachmentRef>.unmodifiable(images)` を強制し、`REQ-01 (1)` の変更不能保証を満たす。
   - `VirtualContextMemory.appendUserTurn(String text, {List<ImageAttachmentRef> images = const <ImageAttachmentRef>[]})` は `images.isEmpty ? CanonicalUserTurn(text: text) : CanonicalUserTurn.withImages(text: text, images: images)` でターンを生成する。
2. **`EphemeralTailSegment` の 2 スロット明確分離（`A-04`）**:
   - **スロット① `currentUserImages`（Step 1 初期ユーザー入力画像）**:
     - `LeadAgent.runTurn` 開始時に当ターンの新規添付画像（最大 4 枚）がセットされる。
     - Step 1 の `sys_llm_chat` 成功直後に `MemoryTurnRecorder.commitInitialUserPromptIfNeeded` が `memory.appendUserTurn(committedInput, images: currentUserImages)`（画像非空時は `CanonicalUserTurn.withImages(...)`）として Segment 1 へコミットし、`currentUserImages = const []` にクリアする。
   - **スロット② `pagedInImages`（`sys_mem_pagein` 次 1 ステップ限定再投影画像）**:
     - Step N（`N >= 1`）のツール実行中に `sys_mem_pagein({"mediaId": "<mediaId>"})` が呼ばれた際、`enqueuePagedInImage(ImageAttachmentRef ref)`（1 ステップ上限 `maxProjectedImagesPerStep == 4`、同一ステップ内の同一 `mediaId` 再指定は冪等スキップ、5 枚目は `EDQUOT: STEP_IMAGE_LIMIT_EXCEEDED`）で予約される。
     - 直後の **Step N+1 の `sys_llm_chat`（Segment 2）でのみ** 実体投影され、Step N+1 の `sys_llm_chat` 成功直後に **Segment 1 へ新規 `CanonicalUserTurn` を追加することなく** `clearPagedInImages()` ＋ `memory.invalidateTokenAnchor()` で自動クリアされる。
   - **共通ヘルパプロパティ・メソッド**:
     - `List<ImageAttachmentRef> get activeProjectedImages`: `currentUserImages` と `pagedInImages` を `mediaId` 重複排除で結合（上限 4 枚）した不変リストを返す。
     - `bool get hasInitialUserTurnPending => currentUserInput != null || currentUserImages.isNotEmpty;`（Step 1 コミット前のみ `true`、Step 2+ の `sys_mem_pagein` 再投影時は `false`）。
     - `String? renderTailContent()`: 従来通り `dynamicContextSummary` と `currentUserInput` のみを結合する（`CanonicalUserTurn.text` へのコミット原文を汚染しない）。
     - `String? renderProjectedTailText()`: `renderTailContent()` に加え、`pagedInImages` が非空なら各画像の `[PagedInImage <mediaId>: <mimeType> <width>x<height> — Re-projected for this step only via sys_mem_pagein; inspect visual content now.]` を、さらに `activeProjectedImages` 内に `exifOrientation != null`（`2..8`）の画像があれば `[ImageNote <mediaId>: EXIF Orientation=<n> was stripped; pixels are stored unrotated.]` を決定論的順序で末尾結合する（すべて空なら `null`）。
     - `void clearAllEphemeral()`: `dynamicContextSummary = null; currentUserInput = null; currentUserImages = const []; pagedInImages = const [];` を一括実行する。
3. **`ProjectedMessage`**（`context_memory.dart`）:
   - `List<ImageAttachmentRef> images = const <ImageAttachmentRef>[]`（`List.unmodifiable`）を追加する。Segment 0、Segment 1（スタブ投影含む）、アシスタント／ツールメッセージでは常に空リスト `const []` であり、Segment 2（`segmentIndex == 2`）かつ実体投影対象があるステップでのみ `1..4` 要素を持つ。

---

## 2. `[D-817]` セッションスナップショット互換と `DirtySwapRecord` 拡張

D-1708: `[D-817]` `SessionSnapshotStore` 後方互換（`schemaVersion == 1`・`redactTurnPreservingSignatures`・Blob 欠損時非クラッシュ Resume）と `DirtySwapRecord` / `DeterministicDirtyPageSummarizer` 拡張

- **対応 REQ**: `REQ-01`, `REQ-04`, `REQ-05`（`A-03`）
- **変更対象ファイル**:
  - `packages/agent_kernel/lib/src/memory/page_types.dart`（`CanonicalUserTurn.toJson` / `fromJson`）
  - `packages/agent_drivers/lib/src/session/session_snapshot_store.dart`（`redactTurnPreservingSignatures`）
  - `packages/agent_kernel/lib/src/memory/dirty_page_swapper.dart`（`DirtySwapRecord`, `DirtyPageSwapper.buildDirtySwapRecord`, `DeterministicDirtyPageSummarizer`）
  - `packages/agent_drivers/lib/src/memory/jsonl_dirty_swap_store.dart`（`images` 構造化フィールド保護付き赤字化）
  - `packages/agent_drivers/lib/src/memory/workspace_page_freshness_checker.dart`（`_formatSwappedRecords` での画像スタブ併記）

### 2.1 `[D-817]` セッションスナップショット完全後方互換と破損検知

1. **`schemaVersion` 据え置き**: `SessionSnapshotHeader.currentSchemaVersion == 1` を変更しない。
2. **`CanonicalUserTurn.toJson()` / `fromJson()`**:
   - `toJson()`:
     ```dart
     Map<String, dynamic> toJson() => <String, dynamic>{
           'turnType': 'user',
           'text': text,
           if (images.isNotEmpty)
             'images': images.map((img) => img.toJson()).toList(growable: false),
         };
     ```
     `images.isEmpty` 時は `'images'` キー自体を出力せず、既存スナップショット JSONL と 1 バイトも違わない出力を維持する。
   - `fromJson()`:
     - `'images'` キーが存在しない、値が `null`、または空配列の場合は `CanonicalUserTurn(text: text)`（`images == const <ImageAttachmentRef>[]`）として復元し、1 要素以上ある場合は `CanonicalUserTurn.withImages(text: text, images: parsedImages)` で `List.unmodifiable` として復元する。
     - `'images'` が `List` でない場合、要素が `Map` でない場合、または `ImageAttachmentRef.fromJson` が不正値（非 64 桁 hex `sha256`、許可外 `mimeType`、`<= 0` 寸法、`1..8` 外 `exifOrientation` 等）を検出した場合は `FormatException` を送出し、`SessionSnapshotStore._loadFile` が既存の catch 節（`session_snapshot_store.dart:809`）で `EIO: CORRUPTED_SESSION_SNAPSHOT`（`recoverable: false`）として Fail-Closed 拒否する。
3. **`redactTurnPreservingSignatures` の `images` 保全（脱落防止）**:
   - `session_snapshot_store.dart:35-37` の `CanonicalUserTurn` 分岐を以下に更新する：
     ```dart
     CanonicalUserTurn() => turn.images.isEmpty
         ? CanonicalUserTurn(text: redactor.redactString(turn.text))
         : CanonicalUserTurn.withImages(
             text: redactor.redactString(turn.text),
             images: turn.images
                 .map((img) => img.redactCaption(redactor))
                 .toList(growable: false),
           ),
     ```
   - これによりスナップショット保存時に `images` が消失せず、`caption` のみ秘密マスクされ、`mediaId` / `sha256` / `mimeType` / 寸法 / `exifOrientation` は無改変で保存される。
4. **Blob ファイル外部削除後の Resume 非クラッシュ保証（状態失効時の振る舞い）**:
   - `SessionSnapshotStore.loadBySessionKey` / `loadBySessionId` および `ActorSessionManager._materializeFromSnapshot` は JSONL 上の `ImageAttachmentRef` メタデータのみを Segment 1 へ復元し、Resume 時点ではディスク上の `.agent_os/media/` Blob 存在を前提としない。
   - したがって Blob が外部削除された後でもセッション Resume と以降の通常テキスト対話（Segment 1 は `[ImageRef ...]` 文字列投影のみ）はクラッシュせず正常継続する。失効した過去画像を `sys_mem_pagein` で再投影しようとした時点でのみ `ENOENT: MEDIA_BLOB_NOT_FOUND`（`recoverable: true`）を返す（§4.3）。

### 2.2 `DirtySwapRecord`・`JsonlDirtySwapStore`・`DeterministicDirtyPageSummarizer` 拡張

1. **`DirtySwapRecord`**:
   - `List<ImageAttachmentRef> images = const <ImageAttachmentRef>[]`（`List.unmodifiable`）を追加する。
   - `toJson()` は `if (images.isNotEmpty) 'images': images.map((e) => e.toJson()).toList(growable: false)` のみ出力する。
   - `fromJson()` は `'images'` 欠落／`null` を空配列とし、非 `List` や不正要素は `FormatException`（`JsonlDirtySwapStore` で `EIO: SWAP_CORRUPTED`）を送出する。
   - `DirtyPageSwapper.buildDirtySwapRecord` の `CanonicalUserTurn` 分岐で `images: turn.images` を引き継ぐ。
2. **`JsonlDirtySwapStore.writeBackTurnGroups` の構造化フィールド保護**:
   - `record.toJson()` 全体に単純な `redactor.redactJson` をかけると、万一短い環境変数秘密値が hex 部分文字列と偶然一致した際に `sha256` が `<REDACTED>` 化され `SWAP_CORRUPTED` を起こすリスクがある（`[D-1710]`）。
   - そのため `record` の `'images'` 配列は `record.images.map((img) => img.redactCaption(redactor).toJson()).toList(growable: false)` で `caption` のみを赤字化した上で再セットする。
3. **`DeterministicDirtyPageSummarizer` と `_formatSwappedRecords`**:
   - `DeterministicDirtyPageSummarizer.summarize`: 退避対象の `CanonicalUserTurn.images` が 1 枚以上ある場合、要約行に決定論的メタ一覧 `- Attached images: <mediaId> (<mimeType> <width>x<height>), ... — re-inspect via sys_mem_pagein({"mediaId": "<mediaId>"})` を出力する。
   - `workspace_page_freshness_checker.dart` の `_formatSwappedRecords`: `r.images.isNotEmpty` のとき `CanonicalIrProjector.formatImageRefStub` を併記し、`pageId` で Dirty Swap テキストを復元した際にも退避ターン内の `mediaId` を確認できるようにする。

---

## 3. 案 B メモリ寿命・スタブ書式・4 契約ガード・512px タイル式トークン見積り

D-1703: 案 B 単一ステップ Segment 2 投影・`CanonicalIrProjector` 機械スタブ＆`[ImageNote]`・4 契約ガード・`TokenEstimator.estimateImageTokens` 512px タイル式

- **対応 REQ**: `REQ-03`, `REQ-04`（`A-01`, `A-04`）
- **変更対象ファイル**:
  - `packages/agent_kernel/lib/src/context_memory.dart`（`CanonicalIrProjector` スタブ生成・Segment 2 画像投影）
  - `packages/agent_kernel/lib/src/memory/token_estimator.dart`（`estimateImageTokens`, `estimateTurnTokens`, `estimateEphemeralSegmentTokens`）
  - `packages/agent_drivers/lib/src/llm/llm_chat_syscall_executor.dart`（`_prepareContextFrame` Case A/B 条件統一、`_appendEphemeralTailNote` `images` 引継ぎ）
  - `packages/agent_runtime/lib/src/memory_turn_recorder.dart`（`commitInitialUserPromptIfNeeded` での `currentUserImages` コミット＆`pagedInImages` 1 ステップ自動クリア＋`invalidateTokenAnchor()`）
  - `packages/agent_runtime/lib/src/process_runner.dart`（`LeadAgent.runTurn` `userImages` 引数・`finally` `clearAllEphemeral()`）
  - `packages/agent_runtime/lib/src/worker/isolate_worker_host.dart`（子終了時 `clearAllEphemeral()`）

### 3.1 `CanonicalIrProjector` の決定論的機械スタブ書式（原文非汚染）

1. **スタブ生成関数 `CanonicalIrProjector.formatImageRefStub(ImageAttachmentRef ref)`**:
   - `exifOrientation == null` のとき:
     `[ImageRef <mediaId>: <mimeType> <width>x<height> (<byteLength> bytes, sha256: <shortSha8>) — Visual content was projected on turn Step 1; binary omitted from history. Call sys_mem_pagein({"mediaId":"<mediaId>"}) to re-inspect for 1 step.]`
   - `exifOrientation != null`（`2..8`）のとき:
     `[ImageRef <mediaId>: <mimeType> <width>x<height> (<byteLength> bytes, sha256: <shortSha8>, exif_orientation: <exifOrientation>) — Visual content was projected on turn Step 1; binary omitted from history. Call sys_mem_pagein({"mediaId":"<mediaId>"}) to re-inspect for 1 step.]`
2. **Segment 1 `CanonicalUserTurn` 投影 `CanonicalIrProjector.renderUserTurnContent(CanonicalUserTurn turn)`**:
   - `turn.images.isEmpty` → `turn.text`（既存と完全同一）。
   - `turn.images.isNotEmpty` かつ `turn.text.isEmpty`（画像のみターン） → `stubs` のみ（先頭に空改行を付けず、かつ空文字 `user` メッセージを作らない）。
   - `turn.images.isNotEmpty` かつ `turn.text.isNotEmpty`（テキスト＋画像併記） → `'${turn.text}\n\n$stubs'`。
   - Segment 1 の `ProjectedMessage` は常に `images: const <ImageAttachmentRef>[]` となる（Segment 0 + 過去 Segment 1 の Wire JSON が不変となり KV Prefix Cache が 100% 保全される）。
3. **Segment 2 `EphemeralTailSegment` 投影**:
   - `final tailText = memory.ephemeralSegment.renderProjectedTailText();`
   - `final tailImages = memory.ephemeralSegment.activeProjectedImages;`
   - `if (tailText != null || tailImages.isNotEmpty)` のとき、`ProjectedMessage(role: ProjectedRole.user, content: tailText ?? '', images: tailImages, segmentIndex: 2)` を末尾に追加する。

### 3.2 4 つの必須契約ガード（実装落とし穴の完全封鎖）

| ガード # | 対象箇所 | 強制する不変契約 |
| :---: | :--- | :--- |
| **Guard 1** | `LlmChatSyscallExecutor._appendEphemeralTailNote`（`llm_chat_syscall_executor.dart:1237-1247`） | `LlmHookAppendTailNote` で既存 `segmentIndex == 2` の `ProjectedMessage` を再構築する際、必ず **`images: existingTail.images`** を引き継ぐ。Pre-LLM Hook 発火時に添付・再投影画像が消失しない。 |
| **Guard 2** | `CanonicalIrProjector.project` ＆ `LlmChatSyscallExecutor._prepareContextFrame`（`llm_chat_syscall_executor.dart:640`） | `_prepareContextFrame` の `pendingPageDelta` 分岐を `if (pcb.memory.ephemeralSegment.hasInitialUserTurnPending)` に統一する。<br>・**Step 1（画像のみターン含む）**: `hasInitialUserTurnPending == true` → **Case A**（`dynamicContextSummary` に追記し Step 1 コミットと一致させる）。<br>・**Step 2+（`sys_mem_pagein` 再投影ステップ含む）**: `hasInitialUserTurnPending == false` → **Case B**（Segment 1 末尾へ `appendContextNoticeTurn` で単調追記し、再投影スロット自動クリア後もデルタ通知が失われず過去プレフィックスも不変）。 |
| **Guard 3** | `MemoryTurnRecorder.commitInitialUserPromptIfNeeded`（`memory_turn_recorder.dart:76-94`） | ① `alreadyCommitted == false`（Step 1 成功直後）: `committedImages = memory.ephemeralSegment.currentUserImages` と `hadPagedIn = memory.ephemeralSegment.pagedInImages.isNotEmpty` を取得し、`memory.appendUserTurn(committedInput, images: committedImages)` 実行後に `clearAllEphemeral()` し、**`committedImages.isNotEmpty \|\| hadPagedIn` なら必ず `memory.invalidateTokenAnchor()` を呼ぶ**。<br>② `alreadyCommitted == true`（Step 2+ 成功直後）: **`memory.ephemeralSegment.pagedInImages.isNotEmpty` なら Segment 1 へユーザーターンを追加せず、`memory.ephemeralSegment.clearPagedInImages()` と `memory.invalidateTokenAnchor()` を即座に実行する**（次のツールループで別画像を `sys_mem_pagein` する場合とも非干渉）。 |
| **Guard 4** | `LeadAgent.runTurn` `finally`（`process_runner.dart:1080-1081`）および `IsolateWorkerHost` 終了処理 | `pcb.memory.ephemeralSegment.clearAllEphemeral()` を無条件呼び出しし、`dynamicContextSummary`・`currentUserInput`・`currentUserImages`・`pagedInImages` の全 4 フィールドを確実にクリアする。Step 1 や再投影ステップでの LLM エラー・キャンセル・タイムアウト時に次ターンへ画像が一切漏洩しない。 |

### 3.3 保守的 512px タイル式トークン見積り（`TokenEstimator`）

[docs/cheatsheet/llm_vision_multimodal.md](../cheatsheet/llm_vision_multimodal.md) §4.2 で妥当性確認済みの純 Dart 保守的 512px タイル式（`[D-1705]` での `OpenAiDriver` `"detail": "high"` 明示指定と対になる安全側見積り）を `TokenEstimator` に実装する：

```dart
/// Conservatively estimates visual prompt tokens for [image] using the 512px tile ceiling
/// (`255..2805` tokens per image; [D-1703]).
int estimateImageTokens(ImageAttachmentRef image) {
  var scaledW = image.width.toDouble();
  var scaledH = image.height.toDouble();
  final maxSide = math.max(scaledW, scaledH);
  if (maxSide > 2048.0) {
    final scale = 2048.0 / maxSide;
    scaledW *= scale;
    scaledH *= scale;
  }
  final tilesX = math.max(1, (scaledW / 512.0).ceil());
  final tilesY = math.max(1, (scaledH / 512.0).ceil());
  return 85 + 170 * (tilesX * tilesY);
}
```

- **境界値**:
  - `1x1` / `512x512` → `1 * 1 = 1` タイル → `85 + 170 = 255` tokens
  - `1024x1024` → `2 * 2 = 4` タイル → `85 + 680 = 765` tokens
  - `2048x2048` / `4096x4096`（長辺 2048px スケール後 `2048x2048`） → `4 * 4 = 16` タイル → `85 + 2720 = 2805` tokens
- **セグメント別計上規則**:
  - **Segment 2 (`estimateEphemeralSegmentTokens`)**: `tailText = ephemeral.renderProjectedTailText()` と `tailImages = ephemeral.activeProjectedImages` の双方が空なら `0`。それ以外は `estimateTextTokens(tailText ?? '') + sum(tailImages.map(estimateImageTokens)) + messageOverheadTokens` を返す。これにより画像添付ステップ／`sys_mem_pagein` 再投影ステップの事前高水位退避と `EDQUOT: CONTEXT_FRAME_EXCEEDED` 予算ガードが正確に作動する。
  - **Segment 1 (`estimateTurnTokens(CanonicalUserTurn)`)**: `estimateTextTokens(CanonicalIrProjector.renderUserTurnContent(turn)) + messageOverheadTokens` のみを計上する（Step 2 以降に画像バイナリ非送信となった履歴ターンへ視覚トークンを二重計上しない）。

---

## 4. `sys_mem_pagein` による過去画像の単一ステップ Segment 2 再投影

D-1711: `sys_mem_pagein` 過去画像単一ステップ Segment 2 再投影・`CapRight.memManage`＋自コンテキスト履歴所属 Fail-Closed 認可・既存 `pg_XXXX` 完全後方互換

- **対応 REQ**: `REQ-04`（Phase 1.5 ① 同梱、`A-04`, `A-05`）
- **変更対象ファイル**:
  - `packages/agent_drivers/lib/src/memory/workspace_page_freshness_checker.dart`（`buildMemPageinToolSchema`, `buildMemPageinSyscallDefinition`）
  - `packages/agent_runtime/lib/src/kernel_bootstrap.dart`（`buildMemPageinSyscallDefinition` への `mediaBlobStore` & `contextIdProvider` 注入）
  - `packages/agent_runtime/lib/src/prompts/agent_prompts.dart`（`leadStage2Instruction` / `leadStage3Instruction` の `sys_mem_pagein` 説明更新）

### 4.1 ツールスキーマと排他引数バリデーション（`pageId` 100% 後方互換）

1. **`buildMemPageinToolSchema()`**:
   ```dart
   SyscallToolSchema buildMemPageinToolSchema() {
     return SyscallToolSchema(
       name: 'sys_mem_pagein',
       description:
           'Reload an evicted/stale Clean Page or swapped Dirty Page by pageId (e.g. "pg_0003"), '
           'OR re-project a previously attached image from conversation history into Segment 2 for the next 1 LLM step by mediaId (e.g. "img_0123456789abcdef"), '
           'without mutating earlier conversation history.',
       parametersJsonSchema: const <String, dynamic>{
         'type': 'object',
         'properties': <String, dynamic>{
           'pageId': <String, dynamic>{
             'type': 'string',
             'description':
                 'Clean Page or SummaryPage identifier shown in [PageOut ...], [SummaryPage ...], or [Context Page Directory] (e.g. "pg_0003"). Mutually exclusive with mediaId.',
           },
           'mediaId': <String, dynamic>{
             'type': 'string',
             'description':
                 'Image identifier shown in an [ImageRef img_...] history stub (e.g. "img_0123456789abcdef") to visually re-inspect on the next LLM step. Mutually exclusive with pageId.',
           },
         },
         'additionalProperties': false,
       },
     );
   }
   ```
2. **`validateArgs` の厳格排他規則（既存テスト `INVALID_PAGE_ID` 完全維持）**:
   - `hasPageId = args.containsKey('pageId') && args['pageId'] != null`
   - `hasMediaId = args.containsKey('mediaId') && args['mediaId'] != null`
   - **両方指定（`hasPageId && hasMediaId`）**: `EINVAL: AMBIGUOUS_PAGEIN_TARGET`（`recoverable: true`、`"Specify either pageId or mediaId, not both."`）。
   - **両方未指定（`!hasPageId && !hasMediaId`）**: `EINVAL: INVALID_PAGE_ID`（`recoverable: true`、既存引数欠落時のエラーコード・reason と互換）。
   - **`hasPageId` のみ**: `args['pageId']` が非空文字列かつ `^pg_[0-9]+$` に一致することを検証し、不一致時は従来通り **`EINVAL: INVALID_PAGE_ID`** を返す（`page_freshness_and_window_test.dart:395` 完全非回帰）。
   - **`hasMediaId` のみ**: `args['mediaId']` が非空文字列かつ `^img_[a-zA-Z0-9_-]{8,64}$` に一致することを検証し、不一致時は `EINVAL: INVALID_MEDIA_ID`（`recoverable: true`）を返す。

### 4.2 セキュリティ境界（`CapRight.memManage`・`WebResearcher` 遮断・自コンテキスト履歴所属確認）

`mediaId` が指定された場合、`buildMemPageinSyscallDefinition` の `handler` は以下の順序で Fail-Closed 検証を行う：

1. **Stage 2 `CapRight.memManage` 検査**: `SyscallDefinition.requiredRight == CapRight.memManage` により、`SyscallGate` が `WebResearcher` や制限付き CSpace からの呼び出しを Stage 2 で `EPERM: CAPABILITY_DENIED` 拒否する。さらにハンドラ先頭でも `execContext.pcb.profile == ProcessProfileId.webResearcher` または `mediaBlobStore == null` の場合は `EPERM: MEDIA_ACCESS_DENIED` / `EIO: MEDIA_BLOB_STORE_UNAVAILABLE` で拒否する。
2. **自コンテキスト履歴所属確認（他コンテキスト横断参照の完全遮断）**:
   - まず呼び出し元 `execContext.pcb.memory.historySegment.turns` を走査し、`CanonicalUserTurn.images` 内に `img.mediaId == mediaId` を持つ `ImageAttachmentRef` が存在するか探す。
   - Segment 1 に見つからない場合（Dirty Page Swap で退避済みの場合）かつ `dirtySwapBackend != null` のときのみ、**自セッション（`sessionId: execContext.context.sessionId`）** のスワップレコードを照合する：
     - `dirtySwapBackend.readSwappedPages(sessionId: execContext.context.sessionId, pid: execContext.pcb.pid, pcb: execContext.pcb)`（および `memory.pageTable.pages` 内の `swapMeta?.pid` が異なる場合はその `pid`）から返る `DirtySwapRecord.images` 内に `img.mediaId == mediaId` があるか探す。
   - **いずれにも存在しない場合**: ディスク上の `MediaBlobStore` を一切プローブせず（存在有無オラクル防止）、即座に `ENOENT: MEDIA_NOT_IN_CONTEXT_HISTORY`（`recoverable: true`, `"Media \"$mediaId\" does not exist in this session's conversation history."`）で Fail-Closed 拒否する。これにより、たとえ別コンテキスト（他ペルソナの `chat:direct:*` 等）に実在する `mediaId` や推測したハッシュを指定しても 100% 拒否される。
3. **1 ステップ上限（最大 4 枚）検査**:
   - 既に `memory.ephemeralSegment.pagedInImages` に同じ `mediaId` が入っている場合は冪等成功とする。
   - 新規追加で `memory.ephemeralSegment.activeProjectedImages.length >= 4` となる場合は、予約を追加せず `EDQUOT: STEP_IMAGE_LIMIT_EXCEEDED`（`recoverable: true`, `"At most 4 images can be projected in a single LLM step."`）を返す。
4. **Blob 実体存在確認（状態失効・外部削除時の明示エラー）**:
   - `contextId = contextIdProvider()` に対して `mediaBlobStore.existsBlob(contextId: contextId, sha256: matchedRef.sha256, mimeType: matchedRef.mimeType)` を実行する。
   - `!existsRes.ok`（symlink 検知等）ならそのエラーを返し、`existsRes.value == false`（Blob 外部削除・欠損）ならクラッシュせず **`ENOENT: MEDIA_BLOB_NOT_FOUND`**（`recoverable: true`, `"Backing image blob for \"$mediaId\" is no longer available on disk."`）を返す。

### 4.3 再投影予約と `CanonicalToolResultTurn`（base64 `0` B）

検証をすべて通過した場合：
1. `memory.ephemeralSegment.enqueuePagedInImage(matchedRef)` を呼び出し、**直後の次の 1 `sys_llm_chat` ステップ（Segment 2）** に実体投影を予約する（Segment 1 の過去ターンは 1 バイトも変更しない）。
2. `resultSummaryBuilder`（`syscalls.jsonl` 用）は `{'mediaId': mediaId, 'source': 'media_blob', 'mimeType': matchedRef.mimeType}` を返す。
3. `sys_mem_pagein` の戻り値（Segment 1 の `CanonicalToolResultTurn` に JSON 文字列として記録される内容）には **base64 を 1 バイトも含めず**、以下の構造化メタ確認のみを返す：
   ```json
   {
     "mediaId": "img_0123456789abcdef",
     "source": "media_blob",
     "mimeType": "image/png",
     "width": 1280,
     "height": 720,
     "byteLength": 184320,
     "sha256": "0123456789abcdef...",
     "exifOrientation": 6,
     "projectedForNextStep": true,
     "notice": "Image img_0123456789abcdef is scheduled for visual projection in Segment 2 on the next LLM step only and will auto-clear immediately afterwards."
   }
   ```
   （※`exifOrientation` は non-null 時のみ出力）

---

## 5. `REQ-01`・`REQ-03`・`REQ-04` の具体的確認手順（[30_requirement.md](./30_requirement.md) §2 対応）

| 対象 REQ / 受入条件 | 確認手段・テストファイル（予定） | 具体的な検証操作と期待結果 |
| :--- | :--- | :--- |
| **`REQ-01` (1)** Ring 0 型不変性・base64 非保持・`E3-1` 純度 | `E1`: `packages/agent_kernel/test/image_ir_and_projection_test.dart`<br>`E3`: `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` | `ImageAttachmentRef`（`exifOrientation: 1` → `null` 正規化、`2..8` 保持、範囲外／不正 `sha256`／未許可 MIME で `FormatException`）、`const CanonicalUserTurn(text: ...)` の既存 `const` 互換と `CanonicalUserTurn.withImages(...).images`、`EphemeralTailSegment`、`ProjectedMessage.images` の `List.unmodifiable` 不変性および `InMemoryMediaBlobStore` 往復を単体検証し、`stage3_architecture_and_purity_test.dart` `E3-1` が pass することを確認する。 |
| **`REQ-01` (2)** `[D-817]` `schemaVersion == 1` 後方互換・`caption` 赤字化・Blob 欠損時 Resume | `E1`: `packages/agent_drivers/test/session_snapshot_image_compat_test.dart` | ① `images` 無しの旧形式スナップショット読込成功＆`images.isEmpty` 時に `'images'` キー非出力、② 画像＋API キー入り `caption` 付きターンの `SessionSnapshotStore.save` → `load` で `images` が保持され `caption` のみ `<REDACTED>` となり `sha256`/`mediaId` が無改変であること、③ 不正 `'images'` 型混入スナップショットが `EIO: CORRUPTED_SESSION_SNAPSHOT` で拒否されること、④ 保存後に `.agent_os/media/` の Blob ファイルを削除してもセッション Resume と後続テキストターンがクラッシュせず成功することを検証する。 |
| **`REQ-01` (3)** `DirtySwapRecord` JSONL 往復＆画像要約 | `E1`: `packages/agent_drivers/test/dirty_swap_image_summary_test.dart` | 画像付き `CanonicalUserTurn` を含むターン群を `JsonlDirtySwapStore` へ Dirty Swap 退避・再読込し、`DirtySwapRecord.images` が保全され（旧 JSONL 欠落時も空配列互換）、`DeterministicDirtyPageSummarizer` が `mediaId`, `mimeType`, `width x height` を出力することを検証する。 |
| **`REQ-03` (1)(2)(3)** 案 B 寿命・スタブ書式・`[ImageNote]`・4 契約ガード | `E1`: `packages/agent_runtime/test/image_turn_lifecycle_and_guards_test.dart` | ① Step 1（画像＋ツール呼出＋`LlmHookAppendTailNote` 発火）で Segment 2 に `images` が維持され、`commitInitialUserPromptIfNeeded` 直後に `lastActualPromptTokens` アンカーが `null` に無効化され、Step 2 および次ターンでは Segment 1 が `[ImageRef ... sys_mem_pagein ...]` テキストのみ（`images` 0 枚）となり過去プレフィックスが完全一致すること、② 画像のみターン（`userInput == ""`）＋ `pendingPageDelta` 同時発生時および `exifOrientation: 6` 時の `[ImageNote]` / `exif_orientation: 6` 出力、③ Step 1 失敗・キャンセル時に `finally` で全一時画像スロットがクリアされ次ターンへ漏洩しないことを検証する。 |
| **`REQ-03` (4)** 512px タイル見積りと `CONTEXT_FRAME_EXCEEDED` | `E1`: `packages/agent_kernel/test/image_ir_and_projection_test.dart` | `1x1` (`255`), `512x512` (`255`), `1024x1024` (`765`), `2048x2048` (`2805`), `4096x4096` (`2805`) の算出値、Segment 1 コミット後のスタブ文字列長見積りへの低下、および狭小コンテキスト予算下での事前ページング／`EDQUOT: CONTEXT_FRAME_EXCEEDED` 発動を検証する。 |
| **`REQ-04` (1)(2)(3)** `sys_mem_pagein` 過去画像再投影・自動クリア・所属認可・`pg_XXXX` 非回帰 | `E1`: `packages/agent_runtime/test/image_mem_pagein_reprojection_test.dart`<br>`E1`: `packages/agent_drivers/test/page_freshness_and_window_test.dart`<br>`E2`: ローカルモック HTTP＋実デーモン観測 | ① 次ターン・Dirty Swap 退避後・Resume 後に `sys_mem_pagein({"mediaId": ...})` を呼ぶと `CanonicalToolResultTurn` に base64 が `0` B であり、直後の Step N+1 Segment 2 のみ画像バイナリが再送され、Step N+2 で Segment 1 へ余分な UserTurn を作らず自動クリア＋`invalidateTokenAnchor()` されること、② 既存 `pg_XXXX` 全テスト pass、③ 両方指定／不正 ID `EINVAL`、同一ステップ 5 枚目拒否、`CapRight.memManage` 不在 `EPERM`、他コンテキスト／未登場 `mediaId` の `ENOENT` 拒否、Blob 外部削除後の `ENOENT: MEDIA_BLOB_NOT_FOUND` を検証し、`E2` 実デーモンでも再投影ラウンドトリップを観測する。 |
