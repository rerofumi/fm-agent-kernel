# 60_review_packet.md — 利用者向けレビュー案内・判断事項・正本リンク（マルチペルソナ Bot・自己進化スキル・常駐アクター基盤：Phase 1〜3）

- **プラン**: `docs/plan_20261129_profiles_and_skills/`（区分: `Full`、対象計画版: `r1`）
- **対象範囲**: [00_nextplan.md](./00_nextplan.md) の **Phase 1・Phase 2・Phase 3**（`REQ-01`〜`REQ-13`）の実装および確認
- **後続移管（今回対象外）**: **Phase 4**（`REQ-14`〜`REQ-17`：カンバンカード永続化 `board/cards/`、職務分掌ガード、二階層予算分離、`sys_ask_persona` / `sys_dispatch_card` / `sys_board_transition`、3 ペイン統合 Web ワークベンチ UI）は利用者合意に基づき次回の別プランへ移管
- **指摘対応モード**: `通常`（`Critical` / `Must-fix` を修正対象、`Suggest` は記録保持）

---

## 1. 新たな利用者判断事項の有無

- **新たな利用者判断: 不要（`0` 件）**
  - 目的・範囲（Phase 1〜3 を今回 1 回の Full プロセスで実装、Phase 4 を後続移管）、外部作業先にも `.jj` リポジトリ（`jj git init --colocate` 含む）を要求する前提、および勝手な性能数値目標を新設せず Run 内の版の一貫性・Prefix 不変性でキャッシュ品質を検証する方針はすべて合意済みです。
  - 計画中の技術確認事項（`A-01`〜`A-04`：Windows 上の `.jj/repo` ポインタ実体形式、セッション JSONL 永続 Resume と暗号署名保護、`E3-1`〜`E3-5` 純粋性境界、バックドアなし `E2` 試験容易性）はすべて実測・コード照合により解決済みです。

---

## 2. 誰の何が変わるか（変更概要）

1. **従来 CLI / ACP コーディングエージェント利用者（モード A）**:
   - `--bot-home` 未指定での起動は **100% 後方互換**（既存 32 システムコール・全 57 テストファイル非回帰・事後内省ジョブ誤発火ゼロ）を維持します（`REQ-13`）。
   - 開発リポジトリに `AGENTS.md` や `.agents/skills/` が存在する場合は自動的に規約・Tier 1 スキルカタログとして認識され、LLM 通信ゼロの `acp_cli_client.exe context inspect`（および `/context`）で合成結果・実効モデルを確認できます（`REQ-01`, `REQ-03`〜`REQ-05`）。
2. **シングルパートナー Bot ／ マルチペルソナ利用者（モード B / C）**:
   - **安全な人格・対象コードベース分離と多層 ACL**: `<ws>/.jj` 基準の `.jj/repo` 実体解決により、Bot ホーム内派生ワークスペース作業時にサブ Bot が代表 Bot の `AGENTS.md` や `./skills/` を誤読する事故を防ぎます。外部リポジトリ作業時は `.env` / `models.json` が Bot ホームへ透過フォールバックします（`REQ-01`）。また `VfsNamespace` の `deniedSubpaths` / `readOnlySubpaths` により、他ペルソナの記憶不可視化や通常作業中の `SOUL.md` / `skills/` 書込防止をカーネルで機械強制します（`REQ-02`）。
   - **段階的スキル活用・事後内省自己進化・Bootstrap 誕生**: 空の Bot ホームでは Bootstrap 対話から初回 `{SOUL, AGENTS, MEMORY}.md` を誕生コミット（`[genesis:default]`）でき（`REQ-09`）、作業後は親ターン終了（`PARENT_TURN_ENDED`）から独立した永続ジョブ（`.agent_os/jobs/`）と隔離 `ws-retro-<jobId>` 上の `RetrospectiveRunner`（専用 `CapRight.skillGrow` ＋ Kernel Validator）が `[growth:<personaId>]` 来歴付きでスキル・日誌を成長させ、実績に応じて `tentative -> verified` へ自動昇格します（`REQ-06`〜`REQ-08`）。
   - **マルチセッション無競合・ローカル LLM 優先割り込み・再起動 Resume**: デーモン単一の `JjRepositoryLockRegistry` と一意ワークスペース命名・同一ペルソナ内省直列化＆First-Class Conflict `conflict_pending` 保留により `jj op log` 分岐ゼロを保証します（`REQ-10`）。また `ProviderExecutionQueue` が `sys_llm_chat` 1 ステップ境界で高優先度チャットを割り込ませ（`REQ-11`）、`sys_request_input` 等の構造化停止時は `.agent_os/sessions/` JSONL 永続化により **`agent_os_daemon.exe` 再起動後でも文脈と作業チェンジを維持して再開**できます（`REQ-12`）。

---

## 3. 作業パッケージ構成（手戻りゼロの先行配置：`WP-1` 〜 `WP-7`）

Phase 2（事後内省）が依存する共有 `jj` ロックと優先度実行キュー（Phase 3 基盤）を先の WP で完成させることで、暫定実装の手戻りをゼロにしています。

1. **`WP-1`（Ring 0 `agent_kernel` 純粋契約・多層 ACL・状態復元 API）**: 即時着手可能
2. **`WP-2`（`agent_drivers` 共有 `jj` ロック・一意命名・設定/コンテキストローダー・優先度キュー）**: `WP-1` 後（`WP-3` と編集集合が完全に素 `∅` のため並列可）
3. **`WP-3`（`agent_drivers` 5 階層スキルスナップショット・7 専用システムコール＆Validator・永続ストア）**: `WP-1` 後（`WP-2` と並列可）
4. **`WP-4`（`agent_runtime` コアセッション統合・6 段階モデル解決・`context inspect`・Bootstrap・構造化停止）**: `WP-2` & `WP-3` 完了後
5. **`WP-5`（`agent_runtime` `TrajectoryDistiller`・隔離 `RetrospectiveRunner`・`BackgroundJobScheduler`・`ActorSessionManager`）**: `WP-4` 完了後
6. **`WP-6`（`agent_acp` デーモン共有配線・`boundTask` ACL 継承・起動カタログ遅延化・`_fm_agent_os/*` 拡張・CLI 統合・3 `.exe` ビルド）**: `WP-5` 完了後
7. **`WP-7`（独立 `fm-dev-tester` 総合検証：3 `.exe` 先行再ビルド・全テスト回帰・実バイナリ `E2` 5 シナリオ・`E3` 純粋性）**: `WP-6` 完了後

---

## 4. 独立計画レビュー反映と未確認事項・リスク管理

- **独立計画レビュー所見の反映（[50_review_notes.md](./50_review_notes.md)）**:
  - `Critical: 0` 件。指摘された `Must-fix` 3 件（`RV-001`: 7 `LlmProviderId` 既定並列度・`ProviderModelsConfig`・`router.chatStream` 整合、`RV-002`: `VfsNamespace.withSkillsMount`/`withWorkspaceHostRoot` および `AcpServer` `boundTask` 切替時の多層 ACL 継承、`RV-003`: `CanonicalSummaryTurn` を含む全 4 種 `CanonicalTurn`・`DirtySwapMeta`・`QuotaConsumption` と選択的 `SecretRedactor` 対象完全網羅）はすべて設計書・WP 計画へ反映済みです。
  - 任意改善 `Suggest` 3 件（`RV-004`〜`RV-006`）は `通常` モードに基づき [50_review_notes.md](./50_review_notes.md) §6 に記録保持しています。
- 物理的に異なる Windows ドライブ間（例: `C:\` と `E:\`）での実 `jj workspace add` CLI 実行は未実施ですが、`E:\...`・`E:/...`・`\\?\E:\...` の 3 形式の模擬絶対パスポインタに対して解決ロジックが同一キーへ正規化することを実測確認済みです（[personas_skills_and_session_resume.md](../cheatsheet/personas_skills_and_session_resume.md) §4）。
- ビルド済み AOT バイナリでのプロセス Kill ＆再起動 Resume 等は `WP-7` および独立 `fm-dev-acceptance` で実観測します。

---

## 5. 正本文書へのリンク

- マスター計画（Phase 1〜4 全体構想）: [00_nextplan.md](./00_nextplan.md)
- 要望・利用場面・要求＆受け入れ条件（正本）: [10_claim.md](./10_claim.md) / [20_app_requirement.md](./20_app_requirement.md) / [30_requirement.md](./30_requirement.md)
- 実測技術リファレンス: [personas_skills_and_session_resume.md](../cheatsheet/personas_skills_and_session_resume.md)
- 全体設計仕様（正本）: [40_specification.md](./40_specification.md)
  - 分割詳細仕様 1（`REQ-01`〜`REQ-05`）: [42_spec_context_and_skills.md](./42_spec_context_and_skills.md)
  - 分割詳細仕様 2（`REQ-06`〜`REQ-09`）: [42_spec_retrospective_and_bootstrap.md](./42_spec_retrospective_and_bootstrap.md)
  - 分割詳細仕様 3（`REQ-10`〜`REQ-13`）: [42_spec_actor_queue_and_resume.md](./42_spec_actor_queue_and_resume.md)
- ワークパッケージ計画: [41_work_packages.md](./41_work_packages.md)
- 独立計画レビュー記録: [50_review_notes.md](./50_review_notes.md)
- 環境宣言・進捗正本: [env_manifest.md](./env_manifest.md) / [90_status.md](./90_status.md)
