# レビュー案内（60_review_packet.md）— `plan_20270101_ring1_tool_assist_approval_verification`

- **プラン**: `docs/plan_20270101_ring1_tool_assist_approval_verification/`（区分: `Full` / `worklog: disabled`）
- **対象版**: 基準ソース版 `commitId=225cc101566f`（`changeId=qwzoqxrstlto`、`packages/**` 変更 0 件）
- **新規の利用者判断事項**: **なし**（3 サービスセット導入・各サービスの初回スコープ・3 択 UI 統合・Ring 0 差分 0 行・自律完結方針はすべて 2027-01-01 の対話で合意済み）

## 1. 何が変わるか（利用者視点）

単一 `agent_os_daemon.exe`・Ring 0（`packages/agent_kernel`）差分 0 行・コア固定 43 syscall のまま、14 → **17 パッケージ**（本番 Ring 1 サービス 7 → **10 種**）へ拡張し、以下の 3 サービスをセット導入します。

1. **`agent_tool_assist`**（`hidden`・`0 tok`・`full`/`coding` 既定 ON）:
   - `sys_edit_block` の `oldText` 不一致時に、VFS 読取権限内＋`SecretRedactor` 保護で最類似ブロックの行範囲・抜粋を自動提示。
   - Stage 1 `EINVAL` や未知サービスコマンドに対して最小修正ヒントを自動付与。
   - 連続失敗によるスラッシングに対し、第 1 段階 `LlmHookAppendTailNote`（KV Prefix 不変）ソフト警告 → 第 2 段階 `SyscallHook` `HookBlock` の 2 段階 Doom-Loop Breaker で無駄なステップ浪費を遮断。
2. **`agent_auto_approval`**（`hidden`・`0 tok`・`full`/`coding` 既定 ON・Ring 0 state 0）:
   - `.agent_os/models.json` の既存 `"decision"` 設定（＋任意の `"autoApproval"` 静的設定、Bot モデル非流用）を使い、`RuntimeDecisionEvaluationPort` 経由で判定可能かつ高確信安全の範囲のみ自動許可（`allow_once` 相当）。判定不能・不確実・未設定・エラー・除外操作時は完全 Fail-Closed で人間承認へフォールバック。
   - CLI / Daemon の `--permission-policy`・`/permission` に `decision` を追加し、Web UI 統合設定ダイアログ「実行・承認」を **3 択（手動 / AI判定 / 全自動）** に統合（トップバーレイアウトシフト 0、`decision` 未設定時は選択不可表示、Web 10 ファイル固定）。
3. **`agent_verification`**（`discoverable` 2 コマンド `verification_run` / `verification_status`・`ws-verify-*`・`full`/`coding` 既定 ON）:
   - VFS Read-Only 保護された `.agent_os/services/verification/suites.json`（未配置時は自動スキップ 0 実行）を隔離 `ws-verify-*`＋Win32 Job Object で承認プロンプトなし・任意引数注入禁止で決定論的実行。
   - モード A（`TxHook.onTxSquash` 同期 Pre-Squash ゲート）、モード B（カンバン `review` 遷移連動非同期 `BackgroundJobPort`）、モード C（オンデマンド `verification_run` / `verification_status`）の 3 発動モードを提供。

## 2. 範囲・対象外・制約

- **今回実装**: `REQ-01`〜`REQ-15`（全 15 件・未確定 0 件）
- **後続移管**: `REQ-16`（`agent_verification` の Cross-Model LLM 独立コードレビュー）
- **対象外**: `REQ-17`（外部クラウド API 実課金検証、Web UI `verification` 専用管理パネル新設）
- **不変制約**: `packages/agent_kernel` 差分 0 行、コア 43 syscall 固定、10 Ring 1 サービス間相互 import 0 件（90 順序対 `E3-6`）、`agent_workbench` Pure-Wire（`E3-4`・10 ファイル・外部 URL 0）。

## 3. 正本ドキュメントへの案内

- 要望・背景: [10_claim.md](./10_claim.md)
- 利用場面・範囲: [20_app_requirement.md](./20_app_requirement.md)
- 要求・受入条件（正本）: [30_requirement.md](./30_requirement.md)
- 全体設計・設計 ID マップ: [40_specification.md](./40_specification.md)
- サービス別詳細設計: [42_spec_tool_assist.md](./42_spec_tool_assist.md) / [42_spec_auto_approval.md](./42_spec_auto_approval.md) / [42_spec_verification.md](./42_spec_verification.md)
- WP 分解（7 WP・4 Wave）: [41_work_packages.md](./41_work_packages.md)
- 独立計画レビュー所見: [50_review_notes.md](./50_review_notes.md)
- 環境宣言: [env_manifest.md](./env_manifest.md)
- 進捗管理正本: [90_status.md](./90_status.md)
