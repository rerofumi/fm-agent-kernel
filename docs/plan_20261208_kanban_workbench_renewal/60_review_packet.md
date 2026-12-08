# 60_review_packet — 利用者向け計画レビュー資料（`plan_20261208_kanban_workbench_renewal` / 計画版 `r1`）

- **プランディレクトリ**: `docs/plan_20261208_kanban_workbench_renewal/`
- **プロセス区分 / 状態**: `Full` / `state: planned`（計画工程結果: **`ready`**、初回計画版 `r1`）
- **基準ソース版**: Git HEAD `f9729a4fbbd6dd7965da2b2c1c380797009baaf3`（`jj` `@-` `unwpszzy f9729a4f`、`packages/**` 未コミット変更 0 件）
- **進捗正本**: [90_status.md](file:///C:/Users/rero2/develop/fm-agent-kernel/docs/plan_20261208_kanban_workbench_renewal/90_status.md)
- **環境宣言**: [env_manifest.md](file:///C:/Users/rero2/develop/fm-agent-kernel/docs/plan_20261208_kanban_workbench_renewal/env_manifest.md)

---

## 1. 何が変わるか（誰のどんな操作・結果が変わるか）

これまでカーネル動作確認・デバッグ用の仮 UI に留まっていた `acp_kanban_app`（`packages/agent_workbench`）および対応するバックエンド（`agent_domain` / `agent_drivers` / `agent_runtime` / `agent_acp`）を刷新し、**複数プロファイル（Bot）との対話・合議・要件分析からカンバン実行・完了通知アクション・自己改善デバッグまでを単一画面で完結できる統合 AI 開発ワークベンチ**へリニューアルします。

| 領域 | 利用者にとっての主な変化と結果 | 対応 REQ / WP |
| --- | --- | --- |
| **3 ペイン統合 UI ＆ プロジェクト / Bot フォルダ動的切替** | ・**左（細め）**：プロファイル一覧。「現在選択中の Bot」と「現在発言・稼働中の Bot」を独立した 2 系統インジケーターで常時表示。<br>・**中央**：シングルチャット／グループチャットをタブ切替（モードごとにヘッダー・アクセント色・背景を明確に区別）。<br>・**右（5 タブ）**：「カンバン」「共有テキスト」「プロファイル設定」「自己改善・スキル」「ログ / プロセス」を切替表示。<br>・ヘッダーからカレントディレクトリ（`cwd`・`.jj` 検証付き）や Bot フォルダ（`--bot-home` 未指定起動時を含む）を**アプリ再起動なしで動的切替**可能。 | `REQ-01`, `REQ-02`<br>`WP-1`〜`WP-7` |
| **プロファイル別シングルチャット ＆ ハイブリッド進行グループチャット** | ・**シングルチャット**：選択プロファイルごとの専用ストリーム（`chat:direct:<personaId>`）に分離し、カンバン実行ログ混線を解消・リロード／再起動後も履歴を復元。対話中の要件分析から他プロファイルへの相談・作業依頼が可能。<br>・**グループチャット（`U-01`）**：全有効プロファイルが参加。`@mention` 指名連鎖を優先し、指名なしで会話が止まった際はラウンドロビンで他 Bot に口を挟む要素があるか確認（無言 `[PASS]` は非表示・ターン消費なし、全員 `PASS` で自然収束）、かつ常に回数上限（`maxBotTurns`）と手動停止ボタンを強制。 | `REQ-03`, `REQ-04`<br>`WP-1`〜`WP-7` |
| **横 1 列 6 カラム（`Blocked` 独立）カンバン・常時ポップアップ編集・順列・分解・完了通知** | ・**横 1 列 6 カラム（`U-03`）**：マトリクス折り返しを廃止し、`Backlog` / `Ready` / `In Progress` / **`Blocked`**（`needs_input`・`blocked`・`conflict`・`failed` を理由バッジ付き集約）/ `Review` / `Done` の横スクロール 1 列構成へ統一。<br>・**常時ダイアログ編集＆順列（`sortOrder`）**：新規作成も登録後のチケット編集も `<dialog>` ポップアップからいつでも実施でき、UI とチャット（`sys_board_update` / `sys_board_reorder`）双方から順列変更可能。<br>・**要件分析＆タスク分解プレビュー（`U-02`）と双方向実行・完了通知**：チャット相談または手動チケットからサブタスク分解案をプレビュー微調整して一括起票。チャット／カンバンどちらからでも実行開始でき、チャット開始タスクの完了・入力待ち停止時には元チャットへ通知カードと次アクション（差分確認・承認・差し戻し・回答 Resume・次タスク開始）を提示。 | `REQ-05`, `REQ-06`<br>`WP-1`〜`WP-7` |
| **共有テキストボード・プロファイル CRUD・自己改善デバッグ進行可視化** | ・**共有テキストボード（`U-04`）**：Bot フォルダ（`<botHome>/shared_boards/*.md`）に複数 Markdown として保存・過去一覧から呼び出し可能。ユーザー編集、全参加 Bot からの読み書き・追記・消去、外部 URL ゼロの内蔵セーフ DOM Markdown 装飾プレビュー切替に対応。<br>・**プロファイル CRUD**：一覧確認・新規作成・編集（アイコン、`profile.yaml`、`{SOUL,AGENTS,MEMORY,WORKSPACE}.md`）を UI から完結し、自動 `context_reload` で即時反映（Bot からの VFS 直接自己改ざん防止 `EACCES` は維持）。<br>・**自己改善デバッグモニター**：スキル昇格／Revert に加え、未蒸留ターン数・アイドルタイマー・稼働中内省ジョブ・直近 `noopReason`・手動 `Reflect Now` をリアルタイム確認可能。 | `REQ-07`, `REQ-08`, `REQ-09`<br>`WP-1`〜`WP-7` |
| **アーキテクチャ純度・セキュリティ・単体 `.exe` 維持** | 7 パッケージ Pure-Wire 境界（`E3-1`〜`E3-5`）、外部依存追加ゼロ、外部 CDN／`https?://` リテラルゼロ、`.innerHTML` ゼロ、全変更 `/api/*` の CSRF トークン検証、職務分掌（実装者≠承認者）、既存 CLI / REST / ACP 後方互換、および Windows 単体 AOT 3 `.exe` と `dart run` 両対応を 100% 維持。 | `REQ-10`<br>`WP-1`〜`WP-7` |

### 対象外・主要な制約
- **対象外**: 共有テキストボードの Git/jj リビジョン差分履歴 UI（`U-04` 合意により対象外）、プロファイル物理削除（誤削除防止のため `active: false` 無効化で運用）、マルチユーザー外部公開（`127.0.0.1` ループバック限定維持）、有償クラウド実 LLM ライブ課金通信や人間目視ブラウザ確認の自動合否ゲート化（自動検証は決定論的フェイク／ローカル HTTP・WS 実プロセス観測 `E1 + E2 + E3` で完結）、根拠なき数値 SLA 設定。

---

## 2. 利用者の判断事項（現在の結論）

**新たな判断事項はありません（未決の判断待ち項目：0 件）。**

事前検討で抽出した 5 件の設計方針（`U-01`：ハイブリッド発言進行＋回数上限、`U-02`：分解案プレビュー確認後の一括起票、`U-03`：独立 `Blocked` を含む横 1 列 6 カラム、`U-04`：Bot フォルダ複数 Markdown 保存・履歴管理対象外、`U-05`：`--bot-home` 未指定時も統一 3 ペイン縮退表示＋Bot フォルダ接続導線）はすべて 2026-12-08 のご回答どおり確定し、[acp_kanban_app_renewal_requirements.md](file:///C:/Users/rero2/develop/fm-agent-kernel/docs/plan_20261208_kanban_workbench_renewal/acp_kanban_app_renewal_requirements.md) §5 および `10`〜`42` の全正本文書へ反映済みです。

---

## 3. 独立計画レビュー結果と未確認事項・残リスク

- **独立計画レビュー結論（`PT-04` 初回 → `PT-06` 差分再レビュー完了）**:
  - 初回レビューで現行コード実装境界との照合から検出された `Must-fix` 5 件（`RV-001`: グループチャット用 `CSpace` での `CapRight.vcsTx` 保持と 3 重ツール除外フィルタ整合、`RV-002`: 動的 `cwd`/`botHome` 切替時の会話履歴引き継ぎ＆旧 `VfsCleanPage` パージ付きクリーン再ブートストラップ、`RV-003`: `BoardEventBusRunner.isCardActive` 公開と `WorkspaceTaskLedger.onCardStateChanged` 一元通知フック、`RV-004`: Mode A `chat:direct:mode_a` 永続化と `chat:direct:*` 先頭 `@mention` 乗っ取り抑止、`RV-005`/`RV-007`: `agent_runtime` 単一層での先頭 `[PASS]` ストリームバッファリング抑止）は `PT-05a`・`PT-05b` で全件解消され、独立差分再レビュー（`PT-06`）にて **残存 `Critical: 0 件` / `Must-fix: 0 件` / 新規阻害指摘 `0 件`** が確認されました。
  - `Suggest` 1 件（`RV-006`：`CardOriginMetadata` の unknown JSON フィールド round-trip 保持）は通常モードに従い必須ゲートへ昇格させず、実装時の参考知見として [50_review_notes.md](file:///C:/Users/rero2/develop/fm-agent-kernel/docs/plan_20261208_kanban_workbench_renewal/50_review_notes.md) §4・§6 に記録保持しています。
- **未確認事項と影響**:
  - 計画段階の未確認事項（A / B）は **0 件** です（調査 WP なし、`WP-1` から直ちに実装開始可能）。

---

## 4. 次工程（`fm-dev-implement`）の進め方

1. **WP 実行順序と並列可能境界**:
   - `WP-1`（`agent_domain` モデル拡張）→ `WP-2`（`agent_drivers` 台帳・共有ボード・プロファイル CRUD・タイムライン・成長スナップショット）→ `WP-3`（`agent_runtime` 新規 Syscall・`[PASS]` ストリームゲート・グループチャット権限フィルタ）→（`WP-4` `agent_acp` オーケストレータ＆RPC ∥ `WP-5` `agent_workbench` ローカル HTTP/WS API：編集ファイル完全非重複のため並列実行可）→ `WP-6`（3 ペイン Web UI・内蔵セーフ Markdown・`embed_web_assets.dart` 再生成）→ `WP-7`（`fm-dev-tester` による AOT 3 `.exe` 最新ビルド＋全 7 パッケージ `E1`/`E2`/`E3` 独立統合検証）。
2. **厳守事項**:
   - Web UI アセット（`packages/agent_workbench/web/**`）では `https?://` リテラル 0 件および `.innerHTML` 0 件を維持し、編集後は必ず `dart run packages/agent_workbench/tool/embed_web_assets.dart` と `--check` を通すこと。
   - `WP-7` の統合検証・`E2` 実プロセス観測に入る前に、必ず `mise run --force build`（または `mise.toml` 準拠 `dart compile exe` 3 本）で `build/*.exe` を最新ソースから再ビルドすること。

---

## 5. 正本文書への案内リンク一覧

- 事前要求検討書（合意事項 `U-01`〜`U-05` 収録）: [acp_kanban_app_renewal_requirements.md](file:///C:/Users/rero2/develop/fm-agent-kernel/docs/plan_20261208_kanban_workbench_renewal/acp_kanban_app_renewal_requirements.md)
- 要望・背景・課題整理: [10_claim.md](file:///C:/Users/rero2/develop/fm-agent-kernel/docs/plan_20261208_kanban_workbench_renewal/10_claim.md)
- 利用場面・対象範囲・対象外: [20_app_requirement.md](file:///C:/Users/rero2/develop/fm-agent-kernel/docs/plan_20261208_kanban_workbench_renewal/20_app_requirement.md)
- 要求・受入条件・検証方法正本（`REQ-01`〜`REQ-10`）: [30_requirement.md](file:///C:/Users/rero2/develop/fm-agent-kernel/docs/plan_20261208_kanban_workbench_renewal/30_requirement.md)
- 全体アーキテクチャ・安定設計 ID マップ（`D-1401`〜`D-1424`）: [40_specification.md](file:///C:/Users/rero2/develop/fm-agent-kernel/docs/plan_20261208_kanban_workbench_renewal/40_specification.md)
- ドメイン・ドライバ・ランタイム詳細仕様（`D-1401`〜`D-1410`）: [42_spec_domain_drivers_and_runtime.md](file:///C:/Users/rero2/develop/fm-agent-kernel/docs/plan_20261208_kanban_workbench_renewal/42_spec_domain_drivers_and_runtime.md)
- ACP デーモン・ワークベンチサーバー詳細仕様（`D-1411`〜`D-1417`）: [42_spec_acp_and_workbench_server.md](file:///C:/Users/rero2/develop/fm-agent-kernel/docs/plan_20261208_kanban_workbench_renewal/42_spec_acp_and_workbench_server.md)
- 3 ペイン Web UI・内蔵セーフ Markdown 詳細仕様（`D-1418`〜`D-1424`）: [42_spec_web_ui_and_markdown.md](file:///C:/Users/rero2/develop/fm-agent-kernel/docs/plan_20261208_kanban_workbench_renewal/42_spec_web_ui_and_markdown.md)
- ワークパッケージ分解・排他所有権・検証手順（`WP-1`〜`WP-7`）: [41_work_packages.md](file:///C:/Users/rero2/develop/fm-agent-kernel/docs/plan_20261208_kanban_workbench_renewal/41_work_packages.md)
- 独立計画レビュー＆差分再レビュー記録: [50_review_notes.md](file:///C:/Users/rero2/develop/fm-agent-kernel/docs/plan_20261208_kanban_workbench_renewal/50_review_notes.md)
- 環境宣言: [env_manifest.md](file:///C:/Users/rero2/develop/fm-agent-kernel/docs/plan_20261208_kanban_workbench_renewal/env_manifest.md)
- 進捗管理正本: [90_status.md](file:///C:/Users/rero2/develop/fm-agent-kernel/docs/plan_20261208_kanban_workbench_renewal/90_status.md)
