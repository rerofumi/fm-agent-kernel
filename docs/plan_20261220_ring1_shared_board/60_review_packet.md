# 60. レビュー資料（`60_review_packet.md`）— Step 2: `SharedBoard` の Ring 1 分離とマルチサービス CLI 運用

- **プラン**: `docs/plan_20261220_ring1_shared_board/`（Tier: `Full`, 計画版: `r1`, 状態: **`ready`**）
- **基準ソース版**: Git `HEAD` `a8cc6e4`（Step 1 完了時点）
- **独立計画レビュー結論**: `ready`（初回 `PT-04` の `Must-fix` 3 件 `RV-001`〜`RV-003` を解消し、差分再確認 `PT-06` にて残存 `Critical` / `Must-fix` **0 件** を確認済み）

---

## 1. 誰のどんな操作・結果が変わるか（変更の要点）

Step 1 で構築した Ring 0 汎用 Service Call IPC 基盤と `packages/agent_kanban` を手本に、2 つ目の本番サービス **`SharedBoard`** をコア層から新設パッケージ **`packages/agent_shared_board`** へ完全分離します。これにより、**「Ring 1 サービスモジュールの開発・切り出し工程が一巡して確立された状態」** を完成させます。

| 対象者 | 変わる操作・結果 |
| :--- | :--- |
| **FM Agent OS 開発者** | ・`packages/agent_kernel/` を **1 行も変更せず（差分 0 行）** に 2 つ目の本番サービス（9 パッケージ構成）を追加でき、コア固定 syscall 数が **48 → 45**（`kAcpSyscallCatalog` 47 → 44）へ確定する。<br/>・`SystemServiceHost`（全 27 メンバー）が 4 狭小ファサード（`ServiceHostCore` / `ServiceHostWorkspace` / `ServiceHostRuntime` / `ServiceHostExtensions`）へ分割され、軽量サービスは最小権限（`Core` + `Workspace` のみ）で書ける。<br/>・`E3-6` が「コア 5 パッケージ＋`agent_workbench` → 全 Ring 1 非依存」＋「**Ring 1 相互 import ゼロ**（`agent_kanban` ⇄ `agent_shared_board`）」を自動強制する。<br/>・`docs/service_architect.md` に 2 実例に基づく「新規 Ring 1 サービス切り出し／追加の標準手順（プレイブック）」が定着する。 |
| **CLI / デーモン利用者** | ・単一 `agent_os_daemon.exe` のまま、`--profile <full\|coding\|core>`、`--enable-service <id>`、`--disable-service <id>`（後勝ち、未知値 `exitCode = 64`）、および互換 `--no-kanban` で 4 構成マトリクス（なし / Kanban のみ / SharedBoard のみ / 両方）を切り替えられる。<br/>・`acp_cli_client context inspect`（JSON / テキスト / オフラインゼロ HTTP）で、**サービス別の Segment 0 推定トークン消費量**（`estimatedToolSchemaTokens`, `estimatedServiceIndexTokens`, `estimatedSegment0Tokens`）を確認できる。 |
| **Ring 2 エージェント / Web ワークベンチ利用者** | ・正規 `direct` ツール名 `shared_board_list` / `shared_board_read` / `shared_board_write` のみが Segment 0 に公開され、旧 `sys_shared_board_*` は `legacyAliases` で透過受理（監査ログに `invokedViaAlias` 記録）される。<br/>・`<bot_home>/shared_boards/<boardId>.md` の永続互換、VFS Read-Only 保護、CLI `/board`、Pure-Wire `agent_workbench` の共有ボード UI・RPC・通知は **100% 互換維持**（非マウント時は Fail-Closed `-32601`）。 |

### 範囲・対象外・主要な制約

- **対象（In Scope）**: `REQ-01`〜`REQ-09`（`D-2301`〜`D-2314`、4-Wave / 7-WP: `WP-1`, `WP-2`, `WP-3A`, `WP-3B` ∥ `WP-3C`, `WP-4A`, `WP-4B`）。
- **対象外 / 後続移管**:
  - `packages/agent_kernel/` の変更（**差分 0 行**を全 WP 共通不変制約として強制）。
  - `SystemEventBus`（Plane 3）・`ServiceHostCore.eventBus`・`Observer`（→ **Step 3**）。
  - `Growth` の Ring 1 分離・`BackgroundJobScheduler` 汎用化（→ **Step 4**）。
  - `SharedBoard` 自体の機能拡張（OS プロセス間ロック、認証付き `actorId`、外部 Wiki バックエンド等）、別 `.exe` 分割・稼働中ホットマウント。

---

## 2. 判断事項

**新たな判断は不要です。**

- 現行コード（commit `a8cc6e4`）の実体確認により、`packages/agent_kernel/` 差分 0 行での完遂・`E3-6` コメント除外による衝突回避・`extraGroupChatActionHints` 既存配線の活用がすべて成立することを確認済みです。
- 独立計画レビュー（`PT-04`）で検出された `Must-fix` 3 件（`RV-001`〜`RV-003`）はすべて設計・WP 文書へ反映し、差分再確認（`PT-06`）で解消を確認済みです。
- 通常モードの `Suggest` 2 件（`RV-004`: `E3-1` 禁止リスト・`E3-3` `engineDirs` への `agent_shared_board` 対称追加、`RV-005`: `WP-3A` 向け `agent_runtime/test/` 影響 5 ファイル一覧メモ）は [50_review_notes.md](./50_review_notes.md) に記録したうえで見送り（任意参考）としています。

---

## 3. 未確認事項と影響

- **`SyscallArgsReader` の公開状態（軽微）**: `42_spec_shared_board_and_host_facades.md` §1.1 に明記のとおり、`agent_runtime.dart` から未エクスポートの場合は `agent_shared_board` 内で直接読むか既存公開シンボルへ寄せるため実装ブロッカーになりません。
- **実バイナリ（3 `.exe`）のビルドおよびクリーン `PATH` 観測**: `WP-4A` にて `mise run build` → `stage3_*` → `mise run check` → SDK 除外クリーン `PATH` 観測の順序で実測検証します。

---

## 4. 正本ドキュメントへのリンク

- 要望・背景・現行調査事実: [10_claim.md](./10_claim.md)
- 利用場面・代表操作・仕様対比: [20_app_requirement.md](./20_app_requirement.md)
- 要求・受け入れ条件・検証範囲（`REQ-01`〜`REQ-09`）: [30_requirement.md](./30_requirement.md)
- 全体設計仕様書（`D-2301`〜`D-2314`・優先順位・不変条件）: [40_specification.md](./40_specification.md)
  - 詳細設計 1（`agent_shared_board` 分離・Manifest・狭小ファサード）: [42_spec_shared_board_and_host_facades.md](./42_spec_shared_board_and_host_facades.md)
  - 詳細設計 2（CLI プロファイル・トークン診断・`E3-6`・ビルド・文書）: [42_spec_cli_inspect_purity_and_docs.md](./42_spec_cli_inspect_purity_and_docs.md)
- 作業パッケージ計画（4-Wave / 7-WP・排他所有権）: [41_work_packages.md](./41_work_packages.md)
- 独立計画レビュー所見・解消記録: [50_review_notes.md](./50_review_notes.md)
- 環境宣言: [env_manifest.md](./env_manifest.md)
- 進捗正本: [90_status.md](./90_status.md)

---

## 5. 今回固有の確認点（実装・受け入れ時の注目ポイント）

1. **Ring 0 無変更の実証**: すべての WP 完了ゲートおよび受け入れ時に `git diff a8cc6e4 -- packages/agent_kernel/` が空であること。
2. **Wave 3 後半の排他並列**: `WP-3B`（CLI プロファイル・トークン表示・4 構成マトリクス）と `WP-3C`（`stage3_architecture_and_purity_test.dart` のみ）は編集ファイル集合が完全に排他（`∅`）であり、双方とも `pubspec.yaml` / `pubspec.lock` / `build/*` を触らないこと。
3. **サービスモジュール開発工程の確立**: `WP-4B` で `docs/service_architect.md` に定着させる 7 ステップのプレイブックが、`agent_kanban`（重量）と `agent_shared_board`（軽量）の実実装と完全に一致していること。
