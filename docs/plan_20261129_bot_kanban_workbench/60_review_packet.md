# 60_review_packet.md — 利用者向けレビュー案内・判断事項・正本リンク（マルチペルソナ仮 Bot ＆ カンバン統合ワークベンチ：Phase 4）

- **プラン**: `docs/plan_20261129_bot_kanban_workbench/`（区分: `Full`、対象計画版: `r1`、worklog: `disabled`）
- **対象範囲**: [`docs/plan_20261129_profiles_and_skills/00_nextplan.md`](../plan_20261129_profiles_and_skills/00_nextplan.md) の **Phase 4** 全項目（先行プランから移管された `REQ-14`〜`REQ-17` の全範囲）および利用者指示（「カンバン仮アプリを更新する形で、仮botアプリを作成します。同じ形でdartで起動してHTTPサーバーになる形で良いです」）に基づく **`REQ-01` 〜 `REQ-08`**（全 8 件 `今回実装`、後続移管 `0` 件）
- **指摘対応モード**: `通常`（`Critical` / `Must-fix` を修正対象、`Suggest` は記録保持）

---

## 1. 新たな利用者判断事項の有無

- **新たな利用者判断: 不要（`0` 件）**
  - 既存のカンバン仮アプリ（`packages/agent_acp/bin/acp_kanban_app.dart` および `lib/src/kanban/*`）をそのまま更新し、開発時は `mise exec -- dart run packages/agent_acp/bin/acp_kanban_app.dart --bot-home <botRepo>`、単体配布時は `build/acp_kanban_app.exe --bot-home <botRepo>` の両方で同一のローカル `127.0.0.1` HTTP + WebSocket サーバーとして起動する設計としています。
  - `--bot-home` 未指定時の既存モード A カンバン・CLI・ACP の 100% 後方互換、自動純粋性検査 `E3-1`〜`E3-5`（特に `E3-4` のエンジン import ゼロ・外部 URL `https?://` ゼロ・`127.0.0.1` 限定・CSRF 保護）、および合意にない勝手な性能数値目標を新設しない方針はすべて維持されています。
  - 計画中の技術確認事項（`A-01`〜`A-04`：現行 Pure-Wire 制約・`jj 0.47.1` で `jj backout` 廃止に伴う `jj revert --onto` 2 段階無傷ステージング・`session/update._meta` ルート純度・カード完了時テレメトリ結線・Windows 単一コマンド HTTP/WS `E2` 手順）はすべて実コードと実機 CLI で検証・反映済みです。

---

## 2. 誰の何が変わるか（変更概要）

1. **マルチペルソナ仮 Bot ＆ カンバン利用者（モード B / C）**:
   - **ローカル HTTP/WebSocket 3 ペイン統合 Web アプリ（`REQ-06`, `REQ-07`）**:
     `dart run packages/agent_acp/bin/acp_kanban_app.dart --bot-home <botRepo> [--cwd <targetRepo>]` 1 コマンドでローカル HTTP サーバーが起動し、ブラウザ上で以下の 3 ペインを一気通貫で操作できます：
     - **① Bot Chat & Team Room**: 未初期化 Bot ホームでの Bootstrap（誕生）対話確定、代表 Bot とのストリーミングチャット、`@<personaId>` メンション相談、およびチーム内の相談・起票イベントのリアルタイム表示。
     - **② Kanban Task Board**: 拡張レーン管理、`needs_input` 保留質問へのインライン回答 Resume、実装関与ペルソナ（`implementedByPersonaIds`）・差し戻し回数・`CardBudget`（`uncachedPromptTokens` 含む）表示、`jj diff` 確認、および人間による承認／差し戻し・ツール実行承認。
     - **③ Persona & Growth Timeline**: 各ペルソナ（`default` + `profiles/*`）の `SOUL / AGENTS / MEMORY / WORKSPACE` と所持スキル・成熟度統計の閲覧、`[growth:*]` 成長タイムラインからの非破壊 Revert（巻き戻し）、および `verified` 個人スキルの `shared/skills/` への昇格確定。
   - **カンバン永続化・職務分掌・二階層予算・自律連携（`REQ-01`〜`REQ-05`）**:
     - カードは `<botRepo>/board/cards/<cardId>/card.md`（モード A は `.agent_os/kanban/cards/<cardId>.json`）に原子的保存され、サーバー／デーモン終了時も未完了カードの `ws-card-<cardId>` を保持し、再起動時に非破壊突合して復元します（`in_progress` は安全に `paused` へ降格）。
     - カーネルが編集関与ペルソナを `implementedByPersonaIds` に自動記録（`card.md` への VFS 直接書込改ざんも `EACCES` ブロック）し、実装 Bot 自身による `review -> done` を `EPERM: SEGREGATION_OF_DUTIES_VIOLATION` で拒否、差し戻し上限（既定 3 回）到達時は自動で `needs_input` へエスカレーションします。
     - 代表 Bot の調整予算とカード固有 `CardBudget`（カード内 Ring 3 子ワーカーは既存 `QuotaLedger` で合算精算）・`sys_ask_persona` 相談ミニバケットを分離し、`uncachedPromptTokens` 上限超過時はワークスペース変更を保持したまま `needs_input` で安全停止します。
     - `sys_ask_persona` / `sys_dispatch_card` / `sys_board_transition` と内部 `BoardEventBus` により、カード起票からの自動実装・独立レビュー・`done` 確定時のスキル成熟度（`tentative -> verified`）昇格＆事後内省が自律連携します。
2. **単体リポジトリ・従来カンバン利用者（モード A）**:
   - `--bot-home` 未指定での起動は既存の全 9 REST ルート・`type: 'snapshot'` WebSocket 契約・`stack_*` フォールバックを維持して 100% 後方互換で動作し、かつ対象リポジトリの VCS ツリーを汚さずに `.agent_os/kanban/cards/*.json` での再起動復元が可能になります（`REQ-01`, `REQ-06`, `REQ-08`）。

---

## 3. 作業パッケージ構成（`WP-1` 〜 `WP-7`）

エンジン単方向 DAG に沿った直列チェーン（`WP-1`〜`WP-4`）と、エンジン import ゼロの Pure-Wire 層（`WP-5`：ファイル編集集合が完全に素 `∩ = ∅` のため並列実行も直列実行も可能）を `WP-6` で統合し、最後に独立 `WP-7` で全検証を行います。

1. **`WP-1`（Ring 0 `packages/agent_kernel`）**: `BoardCard` / `BoardStateMachine`、`VfsNamespace.readOnlyExceptionSubpaths`、`ProcessControlBlock.updateQuota`、`uncachedPromptTokens` `QuotaLedger` 保存則
2. **`WP-2`（`packages/agent_drivers`）**: `BoardCardStore`（`card.md` & `.json`）、`JjDriver.allocateCardWorkspace`、`LlmRouter` 非キャッシュトークン計上、`GrowthRevertDriver`（`jj revert --onto` 2段階）、`SharedSkillPromoter` ＆ `SkillTelemetryUpdater` パス限定コミット
3. **`WP-3`（`packages/agent_runtime` Part A）**: デーモン共有 `BoardCoordinator`・`StackedTaskManager` 保持＆再起動突合・ボード VFS ACL・`CardImplementationTrackerHook`・`BoardExecutionRunner`（ポスト Run 予算超過検査含む）
4. **`WP-4`（`packages/agent_runtime` Part B）**: `sys_ask_persona` / `sys_dispatch_card` / `sys_board_transition`（`process_syscalls.dart` Ring 3 除外含む）、`BoardEventBus` + `waitForIdle`、`ActorSessionManager` 既定結線フック、`card:*` 中間抑止と `done`/`rework` 成熟度・内省結線
5. **`WP-5`（`packages/agent_acp/lib/src/kanban` Pure-Wire）**: `KanbanCliRunner`（`--bot-home`・VM `devScript` vs AOT `siblingExe` 解決順）、マルチセッション `KanbanAcpBridge`（`snapshot` 互換・`-32601` フォールバック）、`KanbanServer` 拡張 API、3 ペイン Web UI（XSS 防御・`https?://` ゼロ）
6. **`WP-6`（`packages/agent_acp` デーモン統合 ＆ 3 `.exe` 先行再ビルド）**: `AcpServer` / `AcpEventMapper` 全ワークベンチ RPC・自動起動 `card:*` セッション ACP 結線・モード A 双方向同期・`E3-4` 全 UI スキャン拡張・結合テスト・全 3 本の `dart compile exe` 再ビルド
7. **`WP-7`（独立 `fm-dev-tester` 最終総合検証）**: Step 1 先行 3 `.exe` 再ビルド＆SHA-256 記録 → `dart analyze` 0 件・`E3-1`〜`E3-5`・全 4 パッケージ直列回帰 → `dart run` ＆ `.exe` 単一コマンド自己完結 `E2` 全シナリオ観測（`daemonPid1 != daemonPid2` 再起動復元含む）

---

## 4. 独立計画レビュー反映とリスク管理

- **独立計画レビュー所見の反映（[50_review_notes.md](./50_review_notes.md)）**:
  - `Critical: 0` 件。初回レビューで検出された `Must-fix` 5 件（`RV-001`: `pcb.dart` クオータ更新手段と最終テキスト応答ステップでのポスト Run 予算超過検査、`RV-002`: `process_syscalls.dart` による Ring 3 への連携ツール漏洩防止、`RV-003`: `SkillTelemetryUpdater` / `SharedSkillPromoter` のパス限定コミットによる未コミット `card.md` 巻き込み防止、`RV-004`: `KanbanAcpBridge.getState()` の `type: 'snapshot'` & `session` ネスト・`editCard` 互換維持、`RV-005`: `BoardEventBus` 自動起動セッションへの ACP 自動結線とモード A 双方向同期・Resume 解決）はすべて `40` / `42_spec_*` / `41` に反映・解消確認済みです。
  - 任意改善 `Suggest` 2 件（`RV-006`, `RV-007`）は `通常` モードに基づき [50_review_notes.md](./50_review_notes.md) §4 に見送り記録として保持しています。
- **未確認事項**: 実装開始を阻害する技術的未確認事項は `0` 件です。3 ペイン統合 UI・HTTP/WS サーバーの一気通貫動作および別 PID 再起動復元は `WP-7` および独立 `fm-dev-acceptance` で実観測します。

---

## 5. 正本文書へのリンク

- マスター計画参照: [`00_nextplan.md`](../plan_20261129_profiles_and_skills/00_nextplan.md)
- 要望・利用場面・要求＆受け入れ条件（正本）: [10_claim.md](./10_claim.md) / [20_app_requirement.md](./20_app_requirement.md) / [30_requirement.md](./30_requirement.md)
- 実測技術リファレンス: [bot_kanban_workbench_boundaries.md](../cheatsheet/bot_kanban_workbench_boundaries.md) / [personas_skills_and_session_resume.md](../cheatsheet/personas_skills_and_session_resume.md)
- 全体設計仕様（正本）: [40_specification.md](./40_specification.md)
  - 分割詳細仕様 1（`REQ-01`〜`REQ-03`）: [42_spec_board_sod_and_budget.md](./42_spec_board_sod_and_budget.md)
  - 分割詳細仕様 2（`REQ-04`〜`REQ-05`）: [42_spec_persona_syscalls_and_acp.md](./42_spec_persona_syscalls_and_acp.md)
  - 分割詳細仕様 3（`REQ-06`〜`REQ-08`）: [42_spec_pure_wire_workbench_app.md](./42_spec_pure_wire_workbench_app.md)
- ワークパッケージ計画: [41_work_packages.md](./41_work_packages.md)
- 独立計画レビュー記録: [50_review_notes.md](./50_review_notes.md)
- 環境宣言・進捗正本: [env_manifest.md](./env_manifest.md) / [90_status.md](./90_status.md)
