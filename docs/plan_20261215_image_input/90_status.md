tier: Full
state: done
worklog: disabled

# 進捗管理正本（90_status.md）— `plan_20261215_image_input`

## 基本情報

- **プランディレクトリ**: `docs/plan_20261215_image_input/`
- **区分**: `Full`（利用者確認済み：Ring 0 `agent_kernel` の Canonical IR・仮想コンテキストメモリ管理拡張［案 B 単一ステップ Segment 2 投影＋`sys_mem_pagein` 過去画像再投影］、`contextId` スコープの `FileMediaBlobStore` と純 Dart 無劣化 EXIF 除去、全 7 LLM プロバイダ画像 Wire 投影・Vision Capability 判定、ACP `session/prompt` およびグループチャット `_fm_agent_os/group_chat_send` 画像対応を複数パッケージ横断で設計・検証するため）
- **元要望・事前検討ログ**: `docs/plan_20261215_image_input/board_1797308068088.md` および利用者合意（`contextId` スコープ採用、Phase 1 + Phase 1.5 ①［`sys_mem_pagein` 画像再投影］＋ ②［グループチャット画像対応］を今回範囲とし、Phase 1.5 ③［EXIF ピクセル回転］と Phase 2［スクリーンショット syscall］は後続移管）
- **環境宣言**: `docs/plan_20261215_image_input/env_manifest.md`
- **指摘対応モード**: 通常（既定：`Critical` / `Must-fix` のみ修正対象、`Suggest` は `50_review_notes.md` に記録して見送り可）
- **おまかせ合意**: 未指定（原則どおり目的・範囲・期待結果・維持条件を変える矛盾や曖昧さ［区分 B］が出た場合は `needs_input` で利用者に確認する。通常の技術的細部設計は合意済み方針の範囲内で根拠とともに記録する）
- **反復上限（元のゴールに対して初回計画時に固定・累積）**:
  - 同一 REQ への差し戻し・確認再実行: REQ ごと累積 3 回
  - 再計画 `RP`: ゴール全体で累積 2 回（ゴール不変の検証手段差し替えは RP 回数に数えない）

## 現在の進行

| 項目 | 内容 |
| --- | --- |
| 現在の工程 / 担当 | `implement` / Lv.2 implement leader（トップ agent `conversation://fd3aed8d-2f92-4531-8b18-3cde09c6fc74`、Lv.1 `fm-dev-process` 兼任） |
| 担当 leader の実行参照 | `conversation://fd3aed8d-2f92-4531-8b18-3cde09c6fc74` |
| 呼び出し元 / 返却先 | 利用者（`fm-dev-process` 指定） / 利用者 |
| 工程の結果 | **`complete`**（`ACC-01` 独立受け入れ判定にて `REQ-01`〜`REQ-09` 全 9 件 `pass`［`EX` 0 / `fail` 0 / `unverified` 0］、`REL-01` 完了処理・`env_manifest.md` 同期・現行文書整合確認完了） |
| 基準ソース版 | Git HEAD `68d454829564f94dfe8303fe0fe5766289755048`（計画文書コミット済み。製品コード `packages/**` は `8c8265d8a046d1d838d0eae5473ab67412ee39fe` と完全同一、未コミット変更 `0` 件、既存テスト `125` ファイル） |
| 採用計画 | **初回計画版 `r1`**（`ready` 確定版を採用。復元・同一性照合参照: Git commit `68d454829564f94dfe8303fe0fe5766289755048`、`docs/plan_20261215_image_input/env_manifest.md`、`docs/plan_20261215_image_input/60_review_packet.md`） |
| 利用可能な計画版 | **初回計画版 `r1`**（採用済み） |
| 改訂案 | なし |
| 再計画要求 | なし |
| 現在の作業 / 次の作業 | 全工程完了（稼働中子 agent `0` 件、`WP-1`〜`WP-7`・`ACC-01`・`REL-01` すべて履歴節 `H-10`〜`H-18` へ移記済み） / 利用者へ `complete` を返却（`git commit` / `push` 等は利用者の判断・指示待ち） |
| 保留理由 / 再開条件 | なし |
| 反復累積カウント | REQ 差し戻し・確認再実行: 全 REQ 0/3 / ゴール全体 RP: 0/2 |

## 計画成果物マップ（Full 区分）

| 文書 | 担当役 | 保存先 | 状態 |
| --- | --- | --- | --- |
| 事前検討ログ | 利用者提示（事前調査正本） | `docs/plan_20261215_image_input/board_1797308068088.md` | 既存・分析完了 |
| マルチモーダル API チートシート | `fm-dev-cheatsheet` | `docs/cheatsheet/llm_vision_multimodal.md`（および `index.md`, `link.md` 更新） | 完成・照合済み（`PT-01`） |
| 要望・背景・仮説 | `fm-dev-requirement` | `docs/plan_20261215_image_input/10_claim.md` | 完成・照合済み（`PT-02`） |
| 利用場面・範囲・対象外 | `fm-dev-requirement` | `docs/plan_20261215_image_input/20_app_requirement.md` | 完成・照合済み（`PT-02`） |
| 要求・受入条件・確認方法 | `fm-dev-requirement` | `docs/plan_20261215_image_input/30_requirement.md` | 完成・`PT-01` 知見同期済み（`PT-02`, `PT-02b`） |
| 全体設計・分割詳細仕様 | `fm-dev-architect` | `docs/plan_20261215_image_input/{40_specification.md,42_spec_ir_memory_and_pagein.md,42_spec_blob_validation_and_exif.md,42_spec_drivers_vision_and_acp_chat.md}` | 完成・`RV-001`/`RV-002` 修正済み（`PT-03`, `PT-03b`） |
| ワークパッケージ・依存・手順 | `fm-dev-taskplanner` | `docs/plan_20261215_image_input/41_work_packages.md` | 完成・`RV-001`/`RV-002` 同期済み（`PT-04`, `PT-04b`） |
| レビュー所見・対応履歴 | `fm-dev-reviewer` / leader | `docs/plan_20261215_image_input/50_review_notes.md` | 完成・`ready` 確認済み（`PT-05`, `PT-05b`） |
| 利用者向けレビュー案内 | Lv.2 plan leader | `docs/plan_20261215_image_input/60_review_packet.md` | 完成・保存済み |
| 環境宣言 | Lv.2 plan leader | `docs/plan_20261215_image_input/env_manifest.md` | 完成・保存済み |
| 進捗管理正本 | Lv.2 plan leader | `docs/plan_20261215_image_input/90_status.md` | `plan` 完了・`ready` 同期済み |

## 依頼中・予定作業（共有作業ツリー・編集範囲排他分離）

| 作業ID | 作業 / 対象文書・問い | 担当役 / 子agent実行参照 | 開始条件 | 状況 | 成果・次の条件 |
| --- | --- | --- | --- | --- | --- |
| （未了作業なし） | `WP-1`〜`WP-7`・`ACC-01`・`REL-01` すべて完了回収・履歴節 `H-10`〜`H-18` へ移記済み | — | 全 9 REQ `pass`・完了処理完了 | 完了 | 利用者へ `complete` を返却して終了 |

## REQ の実装・受け入れ

（※ 初回計画版 `r1` `ready` 確定済み。実装・受け入れは未着手であり、製品 REQ の `pass` は実装後の独立 `fm-dev-acceptance` 判定に基づく）

| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `REQ-01` | Ring 0 Canonical IR 拡張（`ImageAttachmentRef`, `MediaBlobStore` IF, `VisionCapability`, `CanonicalUserTurn.images`, `EphemeralTailSegment`, `ProjectedMessage`）と `[D-817]` スナップショット／`DirtySwapRecord` 後方互換（`redactTurnPreservingSignatures` での `images` 保全・Blob 欠損時 Resume 含む） | `D-1701, D-1708, D-1710` | 今回実装 | IR/Snapshot/DirtySwap 単体テスト＋Ring 0 純度コード照合（詳細は `30_requirement.md` §2 REQ-01） | `E1`, `E3` | `WP-1, WP-2, WP-7` | `implemented` | `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-4: all 7 packages 136 test files 903 passed 0 failed 0 skipped"`, `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-6: E3 purity pubspec unchanged WebResearcher isolated docs synced planworks cleaned"` | `pass`（`ACC-01` `fm-dev-acceptance` / `68d45482`＋WP-1〜7） |
| `REQ-02` | `SessionKey.contextId` スコープの `FileMediaBlobStore`（`<stateRootDir>/.agent_os/media/<encodedContextId>/<sha256>.<ext>` 衝突ゼロパス制御、1:1 隔離＆`chat:group` ゼロコピー共有、台帳レス `100 MiB / 50 枚` クオータ `EDQUOT: MEDIA_QUOTA_EXCEEDED`、symlink Fail-Closed、VFS 遮断、`WebResearcher` 非保持） | `D-1702` | 今回実装 | パス分離・クオータ・symlink・VFS 遮断自動テスト＋`WebResearcher` 構造照合（詳細は `30_requirement.md` §2 REQ-02） | `E1`, `E3` | `WP-1, WP-2, WP-4, WP-6, WP-7` | `implemented` | `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-4: all 7 packages 136 test files 903 passed 0 failed 0 skipped"`, `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-6: E3 purity pubspec unchanged WebResearcher isolated docs synced planworks cleaned"` | `pass`（`ACC-01` `fm-dev-acceptance` / `68d45482`＋WP-1〜7） |
| `REQ-03` | 案 B メモリ寿命（当ターン Step 1 Segment 2 実体投影 → `commitInitialUserPromptIfNeeded` クリア＋`invalidateTokenAnchor()` → Step 2+ Segment 1 `[ImageRef]` スタブ投影、4 契約ガード）と保守的 512px タイル式トークン見積り | `D-1701, D-1703` | 今回実装 | マルチステップ投影・Prefix 不変・`finally` 漏洩防止・タイル見積り自動テスト（詳細は `30_requirement.md` §2 REQ-03） | `E1` | `WP-1, WP-3, WP-4, WP-7` | `implemented` | `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-4: all 7 packages 136 test files 903 passed 0 failed 0 skipped"` | `pass`（`ACC-01` `fm-dev-acceptance` / `68d45482`＋WP-1〜7） |
| `REQ-04` | `sys_mem_pagein` による過去画像（Segment 1 / Dirty Swap）の単一ステップ Segment 2 再投影＋直後自動クリア、既存 `pg_XXXX` 100% 互換、`CapRight.memManage`＋自コンテキスト履歴所属認可＋Blob 欠損時 `ENOENT`（Phase 1.5 ① 同梱） | `D-1701, D-1703, D-1708, D-1711` | 今回実装 | 画像再投影・自動クリア・認可境界・既存 `pg_XXXX` 非回帰テスト＋実デーモン `E2` 観測（詳細は `30_requirement.md` §2 REQ-04） | `E1`, `E2` | `WP-1, WP-2, WP-4, WP-6, WP-7` | `implemented` | `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-4: all 7 packages 136 test files 903 passed 0 failed 0 skipped"`, `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-5: E2 real daemon JIT and clean-PATH AOT all scenarios (a)-(d) passed"`（`HLP-01`: `50_review_notes.md` §6） | `pass`（`ACC-01` `fm-dev-acceptance` / `68d45482`＋WP-1〜7、`HLP-01` 妥当性確認済） |
| `REQ-05` | 画像バリデーション・数値上限（`base64Decode` 前 OOM 早期拒否：5 MiB/枚・4 枚・12 MiB/ターン、4096px・16MP・20:1、PNG/JPEG/WebP 限定・アニメ WebP/SVG/URI 拒否）・純 Dart 無劣化 EXIF/メタ除去（WebP `VP8X` フラグクリア・RIFF 再計算・ビットストリーム寸法検査、JPEG `SOFn` 除外規則、PNG `IHDR` CRC-32 & `IEND` 検証含む）・`Orientation != 1` 注記・`SecretRedactor` 境界と全ログ base64 0 B 保証 | `D-1704, D-1708, D-1709, D-1710` | 今回実装 | 境界値・偽装/破損・EXIF 除去・全ログ base64 0 B 自動テスト＋監査出力構造照合（詳細は `30_requirement.md` §2 REQ-05） | `E1`, `E3` | `WP-1, WP-2, WP-3, WP-5, WP-7` | `implemented` | `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-4: all 7 packages 136 test files 903 passed 0 failed 0 skipped"`, `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-6: E3 purity pubspec unchanged WebResearcher isolated docs synced planworks cleaned"` | `pass`（`ACC-01` `fm-dev-acceptance` / `68d45482`＋WP-1〜7） |
| `REQ-06` | 全 7 LLM プロバイダ画像 Wire 投影（画像付きのみ配列化・テキストのみ既存 String 維持、OpenAI `"detail": "high"` 明示）と 2 段構え Vision Capability 判定・エラー正規化（`OllamaMetadataClient` `showPayload` 直接参照、事前 `EINVAL: VISION_NOT_SUPPORTED`／未知モデル 400・422 ＆ 画像非対応本文 400・422・500・ストリームエラーの `EPROVIDER: VISION_NOT_SUPPORTED` リトライ 0 回、既知 `supported` 無関係 400 保護、サイレント握りつぶし禁止） | `D-1705, D-1710, D-1712` | 今回実装 | 7 ドライバ Wire・カタログ/`/api/show` キャッシュ判定・400/422/500 リトライ 0 回テスト＋モック接続実デーモン `E2` 観測（詳細は `30_requirement.md` §2 REQ-06） | `E1`, `E2` | `WP-1, WP-3, WP-4, WP-5, WP-7` | `implemented` | `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-4: all 7 packages 136 test files 903 passed 0 failed 0 skipped"`, `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-5: E2 real daemon JIT and clean-PATH AOT all scenarios (a)-(d) passed"` | `pass`（`ACC-01` `fm-dev-acceptance` / `68d45482`＋WP-1〜7） |
| `REQ-07` | ACP `initialize`（`promptCapabilities.image: true`）・`session/prompt` 画像抽出（画像のみターン許可）、`effectiveSession` 確定後かつタイムライン書込前の無汚染検証・保存順序、`ChatTimelineEntry` メタ記録 | `D-1706, D-1710` | 今回実装 | ACP ルーティング・無汚染エラー・タイムライン統合テスト＋実デーモン JSON-RPC `E2` 観測（詳細は `30_requirement.md` §2 REQ-07） | `E1`, `E2` | `WP-2, WP-4, WP-5, WP-6, WP-7` | `implemented` | `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-4: all 7 packages 136 test files 903 passed 0 failed 0 skipped"`, `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-5: E2 real daemon JIT and clean-PATH AOT all scenarios (a)-(d) passed"` | `pass`（`ACC-01` `fm-dev-acceptance` / `68d45482`＋WP-1〜7） |
| `REQ-08` | グループチャット（`_fm_agent_os/group_chat_send` / `GroupChatOrchestrator`）の画像添付・無汚染順序・複数ペルソナ未読画像 Step 1 投影＆`sys_mem_pagein` 連携・Vision 非対応混在時の安全スキップ／明示停止制御（Phase 1.5 ② 同梱） | `D-1710, D-1713` | 今回実装 | マルチペルソナ画像連鎖・Vision 非対応混在 3 パターン・無汚染統合テスト＋実デーモン `E2` 観測（詳細は `30_requirement.md` §2 REQ-08） | `E1`, `E2` | `WP-2, WP-4, WP-5, WP-6, WP-7` | `implemented` | `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-4: all 7 packages 136 test files 903 passed 0 failed 0 skipped"`, `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-5: E2 real daemon JIT and clean-PATH AOT all scenarios (a)-(d) passed"` | `pass`（`ACC-01` `fm-dev-acceptance` / `68d45482`＋WP-1〜7） |
| `REQ-09` | 7 パッケージ Pure-Wire 境界（`E3-1`〜`E3-5`）・外部画像パッケージ／FFI 追加ゼロ・デーモン `stdout` 純度・既存テスト非回帰・単体 AOT 3 `.exe` ＆ `web:check` 維持 | `D-1707` | 今回実装 | `web:check`・全 7 パッケージ `dart analyze` & `dart test`・3 `.exe` ビルド＋クリーン `PATH` 単体 `E2` 観測＋`pubspec`/import `E3` 照合（詳細は `30_requirement.md` §2 REQ-09） | `E1`, `E2`, `E3` | `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7` | `implemented` | `docs/plan_20261215_image_input/55_verification_report.md:"WP7-CHECK-1: web:check exit 0 (463717 bytes, LF)"` 〜 `"WP7-CHECK-6: E3 purity pubspec unchanged WebResearcher isolated docs synced planworks cleaned"` | `pass`（`ACC-01` `fm-dev-acceptance` / `68d45482`＋WP-1〜7） |

## 履歴

```text
H-01 / PT-02（要求整理・現行実装境界照合・A/B 判定・REQ-01〜REQ-09 定義 / 10_claim.md, 20_app_requirement.md, 30_requirement.md）:
担当 / 実行参照 / 対象版: fm-dev-requirement / conversation://8764953c-4d13-4958-b9a3-9108b0ae32ed / Git HEAD 8c8265d8a046d1d838d0eae5473ab67412ee39fe
結果 / 証跡への参照: 完了。docs/plan_20261215_image_input/{10_claim.md,20_app_requirement.md,30_requirement.md} を保存・全量実体照合済み。REQ-01〜REQ-09（全 9 件一意、すべて「今回実装」）を確定し、利用者判断待ち（区分 B）= 0 件、設計引き継ぎ技術境界 A-01〜A-08（redactTurnPreservingSignatures での images 保全、DirtySwapRecord 画像メタ保持、contextId 衝突ゼロエンコード、Step 1 初期画像と sys_mem_pagein 再投影画像の Segment 2 スロット分離、グループチャット Vision 非対応混在時の安全スキップ等）を特定。
未了・次の引き渡し: PT-01（fm-dev-cheatsheet）完了後に PT-03（fm-dev-architect による 40_specification.md / 42_spec_*.md 設計策定）へ引き渡し。

H-02 / PT-01（全 7 LLM プロバイダ画像 Wire 仕様・トークン見積り式・純 Dart PNG/JPEG/WebP 無劣化処理仕様の一次資料調査 / docs/cheatsheet/{llm_vision_multimodal.md,index.md,link.md}）:
担当 / 実行参照 / 対象版: fm-dev-cheatsheet / conversation://3a2fac8a-f85c-4a93-8ade-342ee5f9c0bb / Git HEAD 8c8265d8a046d1d838d0eae5473ab67412ee39fe
結果 / 証跡への参照: 完了。docs/cheatsheet/llm_vision_multimodal.md 新規作成、index.md・link.md（一次資料 17 件 HTTP 200 確認）更新・実体照合済み。board_1797308068088.md §3.3/§3.4/§3.5/§7.3 の全項目を裏取りし、① OpenAiDriver Responses API input_image への "detail": "high" 明示指定（gpt-5.5/5.6/6 の auto=original 19,661 tokens 膨張防止）、② OllamaMetadataClient の showPayload 直接参照（thinkingNegativeUntilUtc 非干渉）と Ollama 非対応モデル送信時の HTTP 500（"missing data required for image input"）の VISION_NOT_SUPPORTED 正規化＆既知 supported モデルの無関係 400 保護、③ WebP RIFF 偶数パディング・サイズ再計算・VP8X EXIF/XMP フラグクリア・ビットストリーム寸法クロスチェック、JPEG SOFn 0xC4/C8/CC 除外等の必須実装条件を確定。
未了・次の引き渡し: PT-02b（30_requirement.md の REQ-05/REQ-06 への一次仕様細部同期）および PT-03（fm-dev-architect による 40_specification.md / 42_spec_*.md 設計策定）へ引き渡し。

H-03 / PT-02b（PT-01 一次仕様確認結果の REQ-05 / REQ-06 への文言同期 / 30_requirement.md）:
担当 / 実行参照 / 対象版: fm-dev-requirement / conversation://8764953c-4d13-4958-b9a3-9108b0ae32ed / Git HEAD 8c8265d8a046d1d838d0eae5473ab67412ee39fe
結果 / 証跡への参照: 完了。docs/plan_20261215_image_input/30_requirement.md の REQ-05（PNG/JPEG/WebP コンテナ検証・WebP VP8X フラグクリア・RIFF 再計算・ビットストリーム寸法クロスチェック）および REQ-06（OpenAI input_image "detail": "high"、OllamaMetadataClient showPayload 直接参照、未知非対応 400/422＋画像非対応エラー本文 400/422/500/NDJSON 初回エラーの VISION_NOT_SUPPORTED 正規化＆既知 supported 無関係 400 保護）を同期・実体照合済み。
未了・次の引き渡し: PT-03（fm-dev-architect）の完了を待機。

H-04 / PT-03（全体設計・分割詳細仕様・D-1701〜D-1713 策定 / 40_specification.md, 42_spec_ir_memory_and_pagein.md, 42_spec_blob_validation_and_exif.md, 42_spec_drivers_vision_and_acp_chat.md）:
担当 / 実行参照 / 対象版: fm-dev-architect / conversation://a510822f-b0b9-46e2-a679-a9316d88903a / Git HEAD 8c8265d8a046d1d838d0eae5473ab67412ee39fe
結果 / 証跡への参照: 完了。40_specification.md（14,886 bytes < 15 KB）および 3 本の 42_spec_*.md を保存・実体照合済み。D-1701〜D-1713（全 13 件一意）と REQ-01〜REQ-09 の 100% 網羅、E3-1 正規表現禁止語彙回避（putBlobsBatch/readBlob 等）、EphemeralTailSegment 2 スロット分離（currentUserImages vs pagedInImages）、ImageAttachmentRef.redactCaption による sha256 保護、SessionKey.encodeContextDirectoryName、純 Dart PNG/JPEG/WebP 検証＆無劣化 EXIF 除去、7 ドライバ Wire 投影（OpenAI "detail": "high" 含む）＆ 2 段 Vision 判定（Ollama showPayload 直接参照＆HTTP 500 正規化含む）、グループチャット非 Vision 混在状態機械を確定。
未了・次の引き渡し: PT-04（fm-dev-taskplanner による 41_work_packages.md ワークパッケージ分解）へ引き渡し。

H-05 / PT-04（ワークパッケージ分解・排他ファイル所有権・依存 DAG・確認手順策定 / 41_work_packages.md）:
担当 / 実行参照 / 対象版: fm-dev-taskplanner / conversation://61659672-2498-46e0-8154-e61548d0c5fb / Git HEAD 8c8265d8a046d1d838d0eae5473ab67412ee39fe
結果 / 証跡への参照: 完了。docs/plan_20261215_image_input/41_work_packages.md を保存・実体照合済み。全 54 ファイル（製品 .dart 35 件・新規テスト 11 件・現行文書 7 件・55_verification_report.md 1 件）を WP-1〜WP-7（WP-1 -> {WP-2 || WP-3} -> WP-4 -> WP-5 -> WP-6 -> WP-7）へ排他所有権重複 0 件（バレル agent_drivers.dart=WP-2、llm_drivers.dart=WP-3 分離確認済み）で分解し、各 WP 完了時の単独 dart analyze / dart test 成立性を確認。
未了・次の引き渡し: PT-05（fm-dev-reviewer による独立計画準備完了レビューと 50_review_notes.md 作成）へ引き渡し。

H-06 / PT-05（初回独立計画準備完了レビュー / 50_review_notes.md）:
担当 / 実行参照 / 対象版: fm-dev-reviewer / conversation://92dce339-32e0-4c78-aa59-a111be0b71e1 / Git HEAD 8c8265d8a046d1d838d0eae5473ab67412ee39fe・計画版 r1 候補
結果 / 証跡への参照: 完了（条件付き差し戻し: Critical 0 件 / Must-fix 2 件 [RV-001, RV-002] / Suggest 2 件 [RV-003, RV-004]）。docs/plan_20261215_image_input/50_review_notes.md を保存・実体照合済み。RV-001（CanonicalUserTurn と AgentTurnStartedEvent の const コンストラクタ維持による既存 125 テスト互換と .withImages 分離）および RV-002（GroupChatOrchestrator の lastCommittedImageIndexByPersona 分離と未読 transcript 未コミット画像抽出規則による [PASS] 後・非 Vision スキップ後再メンション・ラウンド跨ぎ反例 3 件の解消）を Must-fix 修正対象とし、RV-003・RV-004 は通常モード規律に従い Suggest 見送り記録保持（ゲート外）とする。
未了・次の引き渡し: PT-03b（fm-dev-architect）および PT-04b（fm-dev-taskplanner）へ限定差分改訂を並列委譲し、完了後に PT-05b（fm-dev-reviewer）で差分再確認を実施する。

H-07 / PT-04b（RV-001・RV-002 Must-fix に対する作業パッケージ同期改訂 / 41_work_packages.md）:
担当 / 実行参照 / 対象版: fm-dev-taskplanner / conversation://61659672-2498-46e0-8154-e61548d0c5fb / Git HEAD 8c8265d8a046d1d838d0eae5473ab67412ee39fe
結果 / 証跡への参照: 完了。docs/plan_20261215_image_input/41_work_packages.md の WP-1, WP-2, WP-4, WP-5 に RV-001（const 無名コンストラクタ維持＋.withImages 分離）および RV-002（lastCommittedImageIndexByPersona 分離＋反例 A/B/C 検証ケース）を同期・実体照合済み。
未了・次の引き渡し: PT-03b（fm-dev-architect）完了後に PT-05b（fm-dev-reviewer 差分再確認）へ引き渡し。

H-08 / PT-03b（RV-001・RV-002 Must-fix に対する設計仕様書限定改訂 / 42_spec_ir_memory_and_pagein.md, 42_spec_drivers_vision_and_acp_chat.md）:
担当 / 実行参照 / 対象版: fm-dev-architect / conversation://a510822f-b0b9-46e2-a679-a9316d88903a / Git HEAD 8c8265d8a046d1d838d0eae5473ab67412ee39fe
結果 / 証跡への参照: 完了。42_spec_ir_memory_and_pagein.md（CanonicalUserTurn の const 無名コンストラクタ維持＋.withImages 分離、fromJson/appendUserTurn/redactTurnPreservingSignatures 整合）および 42_spec_drivers_vision_and_acp_chat.md（AgentTurnStartedEvent の const 無名コンストラクタ維持＋.withImages 分離、GroupChatOrchestrator の lastCommittedImageIndexByPersona 分離と未読 transcript 未コミット画像抽出規則、反例 A/B/C 確認手順追加）を保存・実体照合済み。D-1701〜D-1713 全 13 件一意維持。
未了・次の引き渡し: PT-05b（fm-dev-reviewer による独立差分再確認）へ引き渡し。

H-09 / PT-05b（RV-001・RV-002 解消の独立差分再確認 / 50_review_notes.md）:
担当 / 実行参照 / 対象版: fm-dev-reviewer / conversation://92dce339-32e0-4c78-aa59-a111be0b71e1 / Git HEAD 8c8265d8a046d1d838d0eae5473ab67412ee39fe・初回計画版 r1
結果 / 証跡への参照: 完了（総合ゲート判定 ready: 未解消 Critical 0 件 / 未解消 Must-fix 0 件［RV-001, RV-002 全 2 件解消確認済み］ / Suggest 2 件［RV-003 見送り記録保持、RV-004 RV-002 文言へ包含記録済み］）。改訂 3 文書（42_spec_ir_memory_and_pagein.md, 42_spec_drivers_vision_and_acp_chat.md, 41_work_packages.md）と基準版実コード・既存 125 テストを突合し、新規退行 0 件・無変更文書の適合証跡保持を確認。詳細は docs/plan_20261215_image_input/50_review_notes.md §4・§5 を参照。
未了・次の引き渡し: Lv.2 plan leader が 60_review_packet.md・env_manifest.md・90_status.md・docs/plan_index.md を整備し、利用者へ ready を返却。次工程 fm-dev-implement にて WP-1 から実装開始可能。

H-10 / WP-1（下位基盤：agent_kernel Ring 0 IR・2 スロット Tail・スタブ投影・512px タイル見積り・DirtySwapRecord 拡張・LlmChatRequest ＆ agent_domain SessionKey.encodeContextDirectoryName / REQ-01〜06, REQ-09）:
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://e54491b8-df55-48a7-8d6a-857e79ccadd2 / Git HEAD 68d454829564f94dfe8303fe0fe5766289755048 上の WP-1 差分（計画版 r1）
結果 / 証跡への参照: 完了（Implementer state: implemented）。排他対象 10 ファイル（agent_kernel 7 製品＋1 テスト、agent_domain 1 製品＋1 テスト）のみ変更・新設を git status で照合済み。E1 自己確認: 5 パッケージ dart analyze No issues found!、agent_kernel & agent_domain dart test +202: All tests passed!、E3-1 stage3_architecture_and_purity_test.dart pass。
未了・次の引き渡し: WP-2 および WP-3 を共有作業ツリー上で排他並列実行へ引き渡し。

H-11 / WP-2（agent_drivers メディア・永続化・sys_mem_pagein ドライバ層：並列ストリーム A / REQ-01, REQ-02, REQ-04, REQ-05, REQ-07〜09）:
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://9cefb7a3-72c4-471a-89d9-3bf4c0e169a4 / WP-1 完了ツリー上の WP-2 差分（計画版 r1）
結果 / 証跡への参照: 完了（Implementer state: implemented）。排他対象 12 ファイル（src/media/* 3 件, session_snapshot_store, chat_timeline_store, jsonl_dirty_swap_store, workspace_page_freshness_checker, agent_drivers.dart, 新規テスト 4 件）のみ変更・新設を git status で照合済み。E1 自己確認: agent_drivers/agent_runtime/agent_acp dart analyze No issues found!、新規 4 テスト +21 passed、既存 4 テスト +24 passed、E3-3 pass。
未了・次の引き渡し: WP-3 と合流・差分照合完了。WP-4（agent_runtime 統合）へ引き渡し。

H-12 / WP-3（agent_drivers 全 7 LLM プロバイダ画像 Wire・2 段 Vision 判定＆LlmChatSyscallExecutor 層：並列ストリーム B / REQ-03, REQ-05, REQ-06, REQ-09）:
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://d1b59d9f-25ba-411b-b7ce-4a0467d28773 / WP-1 完了ツリー上の WP-3 差分（計画版 r1）
結果 / 証跡への参照: 完了（Implementer state: implemented）。排他対象 11 ファイル（src/llm/* 9 件, llm_drivers.dart, 新規テスト 1 件）のみ変更・新設を git status で照合済み。E1 自己確認: 担当ファイル・agent_runtime・agent_acp dart analyze No issues found!、新規 15 テスト＋既存 LLM 95 テスト＋E3-3 pass。WP-2 完了後の全体 analyze も 0 issues 確認済み。
未了・次の引き渡し: WP-2 と合流・差分照合完了。WP-4（agent_runtime 統合）へ引き渡し。

H-13 / WP-4（agent_runtime 統合：KernelBootstrap 配線＆WebResearcher 隔離・案 B Guard 3/4・sys_mem_pagein ランタイム統合・GroupChatOrchestrator 画像共有＆非 Vision 状態機械 / REQ-02〜04, REQ-06〜09）:
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://12b693ee-c23f-4204-8fb8-587b3f0eff73 / WP-1〜WP-3 完了ツリー上の WP-4 差分（計画版 r1＋HLP-01 案 A）
結果 / 証跡への参照: 完了（Implementer state: implemented）。途中で HLP-01（agent_prompts_test.dart / context_generation_cache_test.dart の verbatim 定数固定と既存 125 テスト変更禁止制約の矛盾）を help 要請し、Lv.2 leader 決定（案 A: AgentPrompts 定数はベースライン無変更維持、LLM 向け mediaId 案内は buildMemPageinToolSchema() と [ImageRef] スタブで提供。50_review_notes.md §6 記録済み）を反映。排他対象 11 ファイル（agent_runtime 8 製品＋新規テスト 3 件）のみ変更・新設を git status で照合済み。E1 自己確認: agent_runtime & agent_acp dart analyze No issues found!、dart test -j 2 packages/agent_runtime/test +192: All tests passed!（全 33 ファイル 0 fail / 0 skip）、Stage 3 E3 +5: All tests passed!。
未了・次の引き渡し: WP-5（agent_acp サーバー統合）へ引き渡し。

H-14 / WP-5（agent_acp サーバー統合：initialize image:true・session/prompt ルーティング後無汚染保存・group_chat_send 画像 RPC・AcpServer 共有 ModelCatalogService・AcpEventMapper base64 0B / REQ-05〜09）:
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://42f2cdb8-c150-4ee8-8424-a0e5b7bb19cc / WP-1〜WP-4 完了ツリー上の WP-5 差分（計画版 r1）
結果 / 証跡への参照: 完了（Implementer state: implemented）。排他対象 5 ファイル（acp_server.dart, acp_event_mapper.dart, session_rpc_handlers.dart, chat_rpc_handlers.dart, acp_image_prompt_and_group_chat_test.dart）のみ変更・新設を git status で照合済み。E1 自己確認: 全 7 パッケージ dart analyze No issues found!、新規テスト 6 件 pass、dart test -j 2 packages/agent_acp/test +122: All tests passed!（既存 22＋新規 1 の全 23 ファイル、Stage 3 E3-1〜E3-5 含む 0 fail / 0 skip）。
未了・次の引き渡し: WP-6（現行 7 文書 As-Built 同期）へ引き渡し。

H-15 / WP-6（現行ドキュメント As-Built 同期：README 日英・architect・ref_kernel・reference・feature・acp_protocol / REQ-02, REQ-04, REQ-07, REQ-08, REQ-09）:
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://9271bf20-dc4d-4e26-9254-d7caac4dcf5d / WP-1〜WP-5 完了ツリー上の WP-6 差分（計画版 r1）
結果 / 証跡への参照: 完了（Implementer state: implemented）。排他対象 7 文書のみ変更を git diff --stat で照合済み（docs/ref_cli.md, docs/ref_app.md, docs/plan_index.md 無変更、docs/cheatsheet/llm_vision_multimodal.md リンク実在確認、確定実装コードとの定数・RPC・パス突合不一致 0 件、対象外/後続移管機能の誤記 0 件）。
未了・次の引き渡し: WP-7（fm-dev-tester による最終独立統合検証・AOT 3 .exe 再ビルド・実デーモン E2 観測・55_verification_report.md 作成）へ引き渡し。

H-16 / WP-7（最終独立統合検証・AOT 3 .exe 再ビルド・実デーモン E2 観測・E3 最終照合・55_verification_report.md 作成 / REQ-01〜REQ-09 全件）:
担当 / 実行参照 / 対象版: fm-dev-tester / conversation://81dc40c1-9f6f-42fe-800d-7f99fca496fb / Git HEAD 68d454829564f94dfe8303fe0fe5766289755048＋WP-1〜WP-6 完了ツリー（計画版 r1＋HLP-01 案 A）
結果 / 証跡への参照: 完了（Critical 0 / Must-fix 0 / Suggest 0）。① web:check exit 0 (463717 bytes, LF)、② 全 7 pkg dart analyze No issues found!、③ mise run build 単体 AOT 3 .exe 再生成（agent_os_daemon=e10dad1d, acp_cli_client=43137001, acp_kanban_app=eef43491）、④ 全 7 pkg 136 テストファイル +903: All tests passed! (0 fail / 0 skip)、⑤ ローカルループバック HTTP モック＋実デーモン JIT ＆ クリーン PATH 単体 AOT（where dart/mise exit 1 確認済）E2 シナリオ (a)-(d) 全一致（stdout 55/55 行 100% NDJSON、base64 0 件）、⑥ E3 純度・pubspec 無変更・WebResearcher 隔離・WP-6 7 文書整合・.planworks/ 清掃完了。報告書: docs/plan_20261215_image_input/55_verification_report.md (SHA-256 123b5f9421014ca1690a1849f6c973eaecd7a3a1854c8087ed79593b2abfc161)。
未了・次の引き渡し: 90_status.md を state: accepting へ移し、独立 fm-dev-acceptance（ACC-01）へ REQ-01〜REQ-09 の合否判定を引き渡し。

H-17 / ACC-01（独立受け入れ判定 / REQ-01〜REQ-09 全 9 件）:
担当 / 実行参照 / 対象版: fm-dev-acceptance / conversation://5894a7a9-c49c-40e1-883f-26e4330ea7c6 / Git HEAD 68d454829564f94dfe8303fe0fe5766289755048＋WP-1〜WP-7 完了ツリー（採用計画版 r1＋HLP-01 案 A）
結果 / 証跡への参照: 全 9 REQ（REQ-01〜REQ-09）すべて pass（EX 0 件・fail 0 件・unverified 0 件・human-pending 0 件、Critical/Must-fix/Suggest 各 0 件）。read-only で環境宣言・r1 11 文書・55_verification_report.md・3 .exe の SHA-256・136 テストファイル数・pubspec/既存 125 テスト無変更・ID 一意性を独立照合し、web:check / dart analyze / 14 テストファイル (+96 pass) / クリーン PATH 単体 AOT initialize E2 / E3 コード照合・HLP-01 案 A 妥当性を独立確認。
未了・次の引き渡し: 最終完了処理 REL-01（fm-dev-release）へ引き渡し。

H-18 / REL-01（最終完了処理・env_manifest.md 同期・現行文書整合確認・引き渡し準備 / REQ-01〜REQ-09 全 9 件）:
担当 / 実行参照 / 対象版: fm-dev-release / conversation://335df905-b498-4f61-81e2-443495cd57b0 / Git HEAD 68d454829564f94dfe8303fe0fe5766289755048＋WP-1〜WP-7 完了ツリー（採用計画版 r1＋HLP-01 案 A）
結果 / 証跡への参照: 完了。docs/plan_20261215_image_input/env_manifest.md（14,178 B, SHA-256 0ff76d25742ed06bff31160dadcf458f4e78963782fc71458073c9980c2099d1）を complete 状態へ同期。現行 7 文書＋チートシート 3 文書の全相対 Markdown リンク切れ 0 件・製品コード／テスト／pubspec 無変更・3 .exe ＆ 55_verification_report.md SHA-256 一致・.planworks/ 不在を独立照合（git commit/push 等の公開操作は依頼範囲外のため未実施）。
未了・次の引き渡し: なし。Lv.2 implement / Lv.1 process にて 90_status.md（state: done）および docs/plan_index.md（done / 2026-12-15）を更新し、利用者へ complete を返却。
```
