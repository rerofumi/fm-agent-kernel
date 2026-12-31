# 当初の要望と背景（10_claim.md）

> 基準ソース版: `commitId=225cc101566f`（`changeId=qwzoqxrstlto`、`packages/**` 変更 0 件）
> 対象プラン: `docs/plan_20270101_ring1_tool_assist_approval_verification/`（区分: `Full`）

## 1. 背景と現在の課題

『束石 (Tsuka-Ishi)』（FM Agent OS / `fm-agent-kernel`）は、14 パッケージ・コア固定 43 syscall・7 本番 Ring 1 サービス（`kanban`, `shared_board`, `observer`, `growth`, `conference`, `mcp_hub`, `decision`）に加え、先行プランで **Hook V2 基盤**（`SyscallHook` / `LlmHook` / `TxHook` / `HookAfterEnrichError` / `LlmHookAppendTailNote` / `ServiceSessionContribution`）および **`RuntimeDecisionEvaluationPort`** を整備済みである。

しかし、ローカル／中規模 LLM（例: `local-ollama/gemma4:12b`, `qwen3.8:27b`）や自律カンバン運用を実戦投入する上で、以下の 3 つの実運用上のボトルネックが残っている。

1. **ツール実行エラーによるターン浪費とスラッシング（自己修復の不足）**:
   - `sys_edit_block` のインデントや 1 行ズレによる `oldText` 不一致、Stage 1 `EINVAL` やサービスコマンド引数誤りのたびに、LLM が無駄な `sys_read_lines` 往復や同一引数での連続失敗（スラッシング）を繰り返し、ステップ予算とコンテキストを浪費する。
2. **ツール実行承認の二極化（手動の負担 vs 全自動のリスク）**:
   - 現行の承認方式は実質的に「すべて手動承認（`interactive`）」か「すべて自動承認（`allow_once`）」の二択であり、安全な定型操作まで人間がいちいち承認するか、逆に全自動でリスクを許容するかの選択を迫られる。せっかく Ring 1 `agent_decision` と `RuntimeDecisionEvaluationPort` が存在するにもかかわらず、承認判断の補助に活用できていない。
3. **変更の品質検証の属人化と作業スペース汚染**:
   - エージェントが「完了」と自己申告して `sys_tx_squash` やカンバン `review` 遷移を行っても、静的解析エラーやテスト破壊が残っていることがあり、人間のレビュー・承認負担が膨らむ。また、作業中のワークスペース内でエージェント自身がテストコマンドを走らせると一時ファイル汚染や競合が起きやすい。

## 2. 対象者・利用者

- **日常利用者（開発者・オペレーター）**: `acp_cli_client`（REPL / バッチ）および `acp_kanban_app`（Web ワークベンチ）を通じて、ローカル LLM やクラウド LLM にコーディング・カンバンタスクを自律実行させる利用者。
- **システム管理者・リポジトリメンテナ**: `.agent_os/models.json` や `.agent_os/services/verification/suites.json` により、Decision モデル・承認ポリシー・リポジトリ固有の検証スイートを宣言的に統治する担当者。

## 3. 利用者が求めること（当初要望・合意済みセット構成）

Hook V2 基盤と `RuntimeDecisionEvaluationPort` を活用し、以下の **3 つの Ring 1 サービスをセットで導入** する（Ring 0 差分 0 行・コア 43 syscall 維持）。

1. **`agent_tool_assist`（実行自己修復・ローカル/Mid LLM 補助サービス）**:
   - `hidden`（Segment 0 トークン増分 `0 tok`）・Hook V2 注入により、① `sys_edit_block` ファジー近傍アンカー提示、② Stage 1 `EINVAL`・未知コマンド誤りのピンポイント訂正案、③ 2 段階 Doom-Loop Breaker（ソフト警告 → 実行前ブロック）を初回から 3 本柱すべて同梱する。
2. **`agent_auto_approval`（Decision 自動承認サポートサービス）**:
   - 危険度分類ではなく「`agent_decision`（`RuntimeDecisionEvaluationPort`）で判定可能な範囲か否か」で切り分け、高確信で安全と判定できた範囲のみ自動許可し、判定不能・不確実・未設定・評価失敗時は必ず **Fail-Closed で人間承認へ回す**。
   - 静的設定は `.agent_os/models.json` に集約し、Web UI「実行・承認」の承認方式を **3 択（手動 / AI判定 / 全自動）** に統合、CLI / Daemon の `--permission-policy`・`/permission` にも `decision` を統合する。
3. **`agent_verification`（`jj` CoW 無菌室検証・品質ゲートサービス）**:
   - `.agent_os/services/verification/suites.json`（VFS Read-Only 保護・未配置時は自動スキップ 0 実行）に基づき、`ws-verify-*` 隔離ワークスペース＋Win32 Job Object 隔離下で決定論的コマンド検証を実行する。
   - 初回スコープは ① `TxHook.onTxSquash` 同期 Pre-Squash ゲート（`fast`）、② カンバン `review` 遷移連動非同期 `BackgroundJobPort`（`standard`）、③ オンデマンド `verification_run` / `verification_status` の 3 発動モードを決定論的コマンド検証に絞って実装する。

## 4. 仮説と前提・制約

- **前提（既存基盤）**:
  - `packages/agent_kernel`（Ring 0）には Hook V2 契約（`SyscallHook`, `LlmHook`, `TxHook`, `HookAfterEnrichError`, `LlmHookAppendTailNote`, `HookBlock`, `ServiceAttributed*Hook`）がすでに実装済みであり、Ring 0 を 1 行も変更せずに 3 サービスを構築できる。
  - `packages/agent_runtime` には `ServiceSessionContribution`（Hook 寄与合成）、`RuntimeDecisionEvaluationPort`、`SystemEventBus`、`BackgroundJobPort` が実装済みである。
- **不変制約**:
  - Ring 0（`packages/agent_kernel`）差分 0 行・コア固定 43 syscall 維持。
  - Ring 1 パッケージ相互 import 0 件（`E3-6`）、`agent_workbench` Pure-Wire（`E3-4`・Web 10 ファイル固定・外部 URL ゼロ・ゼロレイアウトシフト）。
  - 失敗の成功偽装・権限チェックバイパス・秘密情報漏洩の厳禁。
  - 受け入れは原則自律完結（人間確認ゲート不要・外部クラウド API 実課金テスト対象外）。
- **後続移管（今回スコープ外として合意済み）**:
  - `agent_verification` における Cross-Model LLM 独立コードレビュー。
  - Web UI における `verification` 専用管理パネルの新設。
