tier: Full
state: done
worklog: disabled

# 90_status.md — 進捗正本（`plan_20261129_profiles_and_skills`）

## 合意事項・運用モード

- **プロセス区分**: `Full`（新規システムコール・`CapRight.skillGrow`・`VfsNamespace` 多層 ACL・`ContextAssembler`・5階層スキル探索・リポジトリ共有 `JjDriver` ロック・プロバイダ別優先度実行キュー・永続バックグラウンドジョブと事後内省・永続 Suspend/Resume・ACP `_fm_agent_os/*` 拡張を含むアーキテクチャ拡張）
- **今回の計画範囲**: [`00_nextplan.md`](./00_nextplan.md) の **Phase 1・Phase 2・Phase 3** の実装および確認を対象とする。
  - **Phase 1 相当**: コンテキスト合成（`ExecutionRoots`, `PersonaManifest`, `ContextAssembler`, 6 スロット前処理・トランケート・Segment 2 劣化通知）、`.jj/repo` 同一性判定によるカード用ワークスペース誤読防止、`VfsNamespace` 多層 ACL（`deniedSubpaths` / `readOnlySubpaths`、`withSkillsMount` / `withWorkspaceHostRoot` / `boundTask` 完全継承）、5 階層スキル探索＋CSpace 権限フィルタ＋Run 内本文スナップショット一貫性、`ModelResolver` 6 段階優先順、`context inspect` 診断（ACP RPC・CLI サブコマンド・`/context`）。
  - **Phase 2 相当**: 親ターン終了（`PARENT_TURN_ENDED`）から独立した永続バックグラウンドジョブキュー（`.agent_os/jobs/`）、決定論的 `TrajectoryDistiller`、`CapRight.skillGrow` とスキル・記憶専用システムコール群＋Kernel Validator（CSpace 昇格禁止・サイズ上限・類似度乱立ガード・統計自動管理）、隔離 `ws-retro-<jobId>` での `RetrospectiveRunner` と `[growth:<personaId>]` 自動統合、Bootstrap（誕生）モード。
  - **Phase 3 相当**: `JjRepositoryLockRegistry`（`.jj/repo` 実体単位の共有 `AsyncMutex`）、セッション横断で衝突しない `jj workspace` 命名（`ws-<sessionShort>-p<pid>`, `ws-retro-<jobId>` 等）、ペルソナ単位の内省直列化と First-Class Conflict 保留ガード、`SessionKey(personaId, contextId)` による `ActorSessionManager`、`ProviderExecutionQueue`（プロバイダ別並列度セマフォ＋`sys_llm_chat` ステップ境界優先割り込み）、構造化停止（`StopReason.needsInput` / `blocked` / `replanRequired`, `sys_request_input`, `sys_report_blocked`）とデーモン再起動をまたぐ永続 Suspend / Resume（`.agent_os/sessions/`）。
  - **後続移管（今回対象外）**: [`00_nextplan.md`](./00_nextplan.md) の **Phase 4**（`board/cards/<cardId>/card.md` カンバン永続化と `StackedTaskManager` 再起動復元、職務分掌ガード `SEGREGATION_OF_DUTIES_VIOLATION`、カード予算と代表 Bot 調整予算の二階層分離、`sys_ask_persona` / `sys_dispatch_card` / `sys_board_transition`、および 3 ペイン統合 Web ワークベンチ UI）は次回の別プランへ移管する。
  - **維持条件（回帰防止）**: 既存の全 4 パッケージ自動テスト（57 ファイル・383 件）、自動純粋性検査 `E3-1`〜`E3-5`（`stage3_architecture_and_purity_test.dart`）、モード A（`--bot-home` 未指定の従来 CLI / ACP コーディングエージェント）の 100% 後方互換、7 LLM プロバイダのプロンプトキャッシュ最適化、および 3 本の単体 AOT `.exe` ビルドを維持すること。
- **細部判断方針**: 未指定（通常運用：通常の設計・実装判断は専門役と leader の担当範囲で進め、目的・範囲・期待結果・維持条件を変える矛盾や曖昧さが生じた場合は選択肢と影響を示して `needs_input` で利用者に確認する）
- **指摘対応モード / 反復上限**: `通常` モード（`Critical` / `Must-fix` を修正対象、`Suggest` は `50_review_notes.md` に記録して見送り可）/ 元のゴールに対する累積上限: 同一 REQ への差し戻し・確認再実行は REQ ごと累積 `3` 回、ゴール全体の再計画 `RP` は累積 `2` 回
- **環境宣言ファイル**: `docs/plan_20261129_profiles_and_skills/env_manifest.md`

## 現在の進行

| 項目 | 内容 |
| --- | --- |
| 現在の工程 / 担当 | `implement`（完了・返却済み） / `Lv.2 implement leader`（トップ agent 兼任） |
| 担当leaderの実行参照 | `conversation://36df1dd3-a45a-4753-8e9a-999d4d2761da` |
| 呼び出し元 / 返却先 | `Lv.1 process` / `Lv.1 process`（利用者へ完了返却） |
| 工程の結果 | **`complete`**（`REQ-01`〜`REQ-13` 全 13 件 `ACC-01` 独立受け入れ `pass`、`Critical: 0` / `Must-fix: 0` / `Suggest: 1` [`ACC-S1` 見送り記録]、`REL-01` 現行文書・cheatsheet 反映完了、製品コード無変更確認済み） |
| 基準ソース版 | Git/Jujutsu colocated `HEAD` commit `90e64b458d1318ff2e45654059387f6f2d6e9e1f`（製品コード `packages/*` は `95a387a8a0c90cd4c60e7f6a3947dd9b6680eb5b` と完全一致） |
| 採用計画 | **`r1`**（採用済み。commit `90e64b458d1318ff2e45654059387f6f2d6e9e1f` ＋ [`env_manifest.md`](./env_manifest.md) §2・§5 で一意復元可能） |
| 利用可能な計画版 | **`r1`**（採用・完了済み） |
| 改訂案 | なし |
| 再計画要求 | なし |
| 現在の作業 / 次の作業 | 稼働中の実装・検証・受入・完了処理子 agent なし（`WP-1`〜`WP-7`・`ACC-01`・`REL-01` 全完了・履歴移管済み） / **本プラン完了**（Phase 4 `REQ-14`〜`REQ-17` は合意済み範囲どおり後続の別プランへ移管） |
| 保留理由 / 再開条件 | なし（完了日: `2026-11-29`） |
| 反復累積カウント | REQ ごとの差し戻し・確認再実行: 全 REQ `0 / 3`。ゴール全体の `RP`: `0 / 2` |

## REQの実装・受け入れ

| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `REQ-01` | 3 運用モードの `ExecutionRoots` 解決・`.jj/repo` 同一性判定（誤読防止）・`.env`/`models.json` 二層フォールバック | `D-801, D-802, D-803` | `今回実装` | 派生ワークスペース/外部リポジトリ同一性・設定優先順・不正パス拒否の自動テスト＋実機 `context inspect` 観測 | `E1, E2` | `WP-1, WP-2, WP-4, WP-6, WP-7` | `implemented` | `docs/plan_20261129_profiles_and_skills/55_verification_evidence.md:"WP-7-STEP2-REGRESSION-AND-E3"`, `:"WP-7-E2-1-CONTEXT-INSPECT"` | `pass`（`ACC-01` `fm-dev-acceptance`, `conversation://34dd38b4-53e5-44c3-b629-84db32aea96c`, `r1/90e64b45+WP-1..6+AOT`） |
| `REQ-02` | `VfsNamespace` 多層 Path ACL（`deniedSubpaths` / `readOnlySubpaths`）とフェーズ別アクセス境界強制 | `D-801, D-804` | `今回実装` | 直接参照/親 `glob`・`grep` 非露出・書込拒否・symlink/junction 迂回防止・`deriveForChild`/`withSkillsMount`/`withWorkspaceHostRoot`/`boundTask` 単調継承の自動テスト | `E1` | `WP-1, WP-2, WP-4, WP-5, WP-6, WP-7` | `implemented` | `docs/plan_20261129_profiles_and_skills/55_verification_evidence.md:"WP-7-STEP2-REGRESSION-AND-E3"`（NTFS `mklink /J` 含む全通過） | `pass`（`ACC-01` `fm-dev-acceptance`, `conversation://34dd38b4-53e5-44c3-b629-84db32aea96c`, `r1/90e64b45+WP-1..6+AOT`） |
| `REQ-03` | `PersonaManifest` 抽出・6 スロット `ContextAssembler`・前処理/トランケート通知・プロンプトキャッシュ世代維持 | `D-801, D-805` | `今回実装` | 6 スロット合成・Frontmatter/HTML コメント前処理・上限 `+1` トランケート＆Segment 2 通知・世代更新境界テスト＋`agent_kernel` 純粋性確認 | `E1, E3` | `WP-1, WP-2, WP-4, WP-6, WP-7` | `implemented` | `docs/plan_20261129_profiles_and_skills/55_verification_evidence.md:"WP-7-STEP2-REGRESSION-AND-E3"`, `:"WP-7-STEP2-E3-STRUCTURAL"` | `pass`（`ACC-01` `fm-dev-acceptance`, `conversation://34dd38b4-53e5-44c3-b629-84db32aea96c`, `r1/90e64b45+WP-1..6+AOT`） |
| `REQ-04` | 5 階層スキル探索（First-Win）・CSpace 権限フィルタ一貫適用・Run 内本文スナップショット一貫性・利用追跡 | `D-801, D-806` | `今回実装` | 5 階層優先順・代表スキル非継承・CSpace 一貫除外・Run 中ホスト更新時の `sha256`/本文不変＆次 Run 反映・利用追跡テスト | `E1` | `WP-1, WP-3, WP-4, WP-6, WP-7` | `implemented` | `docs/plan_20261129_profiles_and_skills/55_verification_evidence.md:"WP-7-STEP2-REGRESSION-AND-E3"` | `pass`（`ACC-01` `fm-dev-acceptance`, `conversation://34dd38b4-53e5-44c3-b629-84db32aea96c`, `r1/90e64b45+WP-1..6+AOT`） |
| `REQ-05` | `ModelResolver` 6 段階優先順＋`ModelPolicy` 強制および LLM 不要の `context inspect` 診断（ACP・CLI・`/context`） | `D-801, D-807` | `今回実装` | 6 段階優先順・ポリシー拒否/`fallbackModel` テスト＋ビルド済み CLI/ACP `context inspect` オフライン実観測 | `E1, E2` | `WP-1, WP-2, WP-4, WP-6, WP-7` | `implemented` | `docs/plan_20261129_profiles_and_skills/55_verification_evidence.md:"WP-7-STEP2-REGRESSION-AND-E3"`, `:"WP-7-E2-1-CONTEXT-INSPECT"` | `pass`（`ACC-01` `fm-dev-acceptance`, `conversation://34dd38b4-53e5-44c3-b629-84db32aea96c`, `r1/90e64b45+WP-1..6+AOT`） |
| `REQ-06` | 親ターン終了（`PARENT_TURN_ENDED`）から独立した永続 `BackgroundJobQueue`（`.agent_os/jobs/`）と決定論的 `TrajectoryDistiller` | `D-801, D-808, D-809` | `今回実装` | 親ターン回収後のジョブ独立完走・発火粒度境界・摩擦抽出＆秘密マスク・デーモン再起動時の未完ジョブ回復テスト | `E1` | `WP-3, WP-5, WP-6, WP-7` | `implemented` | `docs/plan_20261129_profiles_and_skills/55_verification_evidence.md:"WP-7-STEP2-REGRESSION-AND-E3"` | `pass`（`ACC-01` `fm-dev-acceptance`, `conversation://34dd38b4-53e5-44c3-b629-84db32aea96c`, `r1/90e64b45+WP-1..6+AOT`） |
| `REQ-07` | `CapRight.skillGrow` とスキル・記憶専用システムコール 7 種および Kernel Validator（昇格禁止・上限・類似度乱立防止・統計保護） | `D-801, D-804, D-810` | `今回実装` | 7 syscall 正常系・非保持 `EPERM`・200文字/300行境界・CSpace 昇格拒否・類似乱立拒否・Frontmatter 偽装除去テスト＋権限構造確認 | `E1, E3` | `WP-1, WP-3, WP-5, WP-7` | `implemented` | `docs/plan_20261129_profiles_and_skills/55_verification_evidence.md:"WP-7-STEP2-REGRESSION-AND-E3"`, `:"WP-7-STEP2-E3-STRUCTURAL"` | `pass`（`ACC-01` `fm-dev-acceptance`, `conversation://34dd38b4-53e5-44c3-b629-84db32aea96c`, `r1/90e64b45+WP-1..6+AOT`） |
| `REQ-08` | 隔離 `RetrospectiveRunner`（`ws-retro-<jobId>`）・`[growth:<personaId>]` 自動統合・`tentative -> verified` 自動昇格・CLI 成長確認 | `D-801, D-805, D-806, D-808, D-811, D-814` | `今回実装` | 内省統合・`ws` 回収・`success_count >= 3` & `>= 75%` 昇格境界・手戻り時 `[Suspect Tentative Skill]` 注入テスト＋実デーモン成長観測 | `E1, E2` | `WP-1, WP-3, WP-5, WP-6, WP-7` | `implemented` | `docs/plan_20261129_profiles_and_skills/55_verification_evidence.md:"WP-7-STEP2-REGRESSION-AND-E3"`, `:"WP-7-E2-3-RETROSPECTIVE-GROWTH"` | `pass`（`ACC-01` `fm-dev-acceptance`, `conversation://34dd38b4-53e5-44c3-b629-84db32aea96c`, `r1/90e64b45+WP-1..6+AOT`） |
| `REQ-09` | 未初期化 Bot ホーム（`SOUL.md` 不在）の Bootstrap（誕生）モードと `sys_persona_bootstrap_commit` | `D-801, D-804, D-812` | `今回実装` | 未初期化自動検知・初回コミット `[genesis:default]`＆通常モード遷移・初期化済み再実行 `EPERM` 拒否テスト＋実機観測 | `E1, E2` | `WP-3, WP-4, WP-5, WP-6, WP-7` | `implemented` | `docs/plan_20261129_profiles_and_skills/55_verification_evidence.md:"WP-7-STEP2-REGRESSION-AND-E3"`, `:"WP-7-E2-2-BOOTSTRAP-GENESIS"` | `pass`（`ACC-01` `fm-dev-acceptance`, `conversation://34dd38b4-53e5-44c3-b629-84db32aea96c`, `r1/90e64b45+WP-1..6+AOT`） |
| `REQ-10` | `JjRepositoryLockRegistry`（`.jj/repo` 実体共有ロック）・セッション横断一意ワークスペース命名・同一ペルソナ内省直列化＆競合保留ガード | `D-801, D-808, D-811, D-813, D-814` | `今回実装` | マルチセッション並列ワーカー＋内省での `jj op log` 無分岐・同一ペルソナ直列化・手編集競合 `conflict_pending` 保留テスト＋`E3-2` 確認 | `E1, E3` | `WP-2, WP-4, WP-5, WP-6, WP-7` | `implemented` | `docs/plan_20261129_profiles_and_skills/55_verification_evidence.md:"WP-7-STEP2-REGRESSION-AND-E3"`, `:"WP-7-STEP2-E3-STRUCTURAL"` | `pass`（`ACC-01` `fm-dev-acceptance`, `conversation://34dd38b4-53e5-44c3-b629-84db32aea96c`, `r1/90e64b45+WP-1..6+AOT`） |
| `REQ-11` | `SessionKey(personaId, contextId)` `ActorSessionManager` とプロバイダ別優先度付き `ProviderExecutionQueue`（ステップ境界割り込み） | `D-801, D-815, D-816` | `今回実装` | 異セッション並行実行・アイドル退避復元・並列度 `1` での 1 ステップ境界 `high` 先行割り込み・キャンセル離脱テスト＋実デーモン観測 | `E1, E2` | `WP-1, WP-2, WP-4, WP-5, WP-6, WP-7` | `implemented` | `docs/plan_20261129_profiles_and_skills/55_verification_evidence.md:"WP-7-STEP2-REGRESSION-AND-E3"`, `:"WP-7-E2-4-PRIORITY-PREEMPTION"` | `pass`（`ACC-01` `fm-dev-acceptance`, `conversation://34dd38b4-53e5-44c3-b629-84db32aea96c`, `r1/90e64b45+WP-1..6+AOT`） |
| `REQ-12` | 構造化停止理由（`StopReason` / `sys_request_input` / `sys_report_blocked`）と `agent_os_daemon` 再起動をまたぐ永続 Suspend / Resume | `D-801, D-803, D-806, D-815, D-817` | `今回実装` | 構造化停止・`.agent_os/sessions/` 4 種 `CanonicalTurn` JSONL 往復整合・署名非破壊マスク・異常系テスト＋実 `agent_os_daemon.exe` 終了＆再起動（`pid1 != pid2`）を挟む `needsInput` Resume 完走観測 | `E1, E2` | `WP-1, WP-3, WP-4, WP-5, WP-6, WP-7` | `implemented` | `docs/plan_20261129_profiles_and_skills/55_verification_evidence.md:"WP-7-STEP2-REGRESSION-AND-E3"`, `:"WP-7-E2-5-DAEMON-RESTART-RESUME"` | `pass`（`ACC-01` `fm-dev-acceptance`, `conversation://34dd38b4-53e5-44c3-b629-84db32aea96c`, `r1/90e64b45+WP-1..6+AOT`） |
| `REQ-13` | 既存全機能・モード A 100% 後方互換・7 プロバイダキャッシュ最適化・`E3-1`〜`E3-5` 純粋性・全 3 本の単体 AOT `.exe` ビルド完結 | `D-801, D-802, D-803, D-805, D-807, D-813, D-816, D-818` | `今回実装` | `dart analyze` 0 件・全 4 パッケージ `dart test`・`E3-1`〜`E3-5` 純粋性検査・AOT 3 `.exe` ビルド＆SDK 除外単体起動/NDJSON 純度検証 | `E1, E3` | `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7` | `implemented` | `docs/plan_20261129_profiles_and_skills/55_verification_evidence.md:"WP-7-STEP1-AOT-BUILD"`, `:"WP-7-STEP2-REGRESSION-AND-E3"`, `:"WP-7-STEP2-STAGE3-PURITY"` | `pass`（`ACC-01` `fm-dev-acceptance`, `conversation://34dd38b4-53e5-44c3-b629-84db32aea96c`, `r1/90e64b45+WP-1..6+AOT`；`ACC-S1 / Suggest` 見送り記録あり） |
| `REQ-14` | カンバンカード永続化（`board/cards/<cardId>/card.md`）と `StackedTaskManager` 終了時ワークスペース保持・再起動復元 | - | `後続移管` | -（Phase 4 後続プランへ移管） | `-` | - | - | - | `-` |
| `REQ-15` | カンバン職務分掌ガード（`SEGREGATION_OF_DUTIES_VIOLATION`）と差し戻し上限自動エスカレーション | - | `後続移管` | -（Phase 4 後続プランへ移管） | `-` | - | - | - | `-` |
| `REQ-16` | カード予算（`CardBudget` / `uncachedPromptTokens`）と代表 Bot 調整予算の二階層分離会計 | - | `後続移管` | -（Phase 4 後続プランへ移管） | `-` | - | - | - | `-` |
| `REQ-17` | ペルソナ間連携システムコール（`sys_ask_persona`, `sys_dispatch_card`, `sys_board_transition`）と 3 ペイン統合 Web ワークベンチ UI | - | `後続移管` | -（Phase 4 後続プランへ移管） | `-` | - | - | - | `-` |

## 復元用履歴（計画工程 `PT-01`〜`PT-09` 完了記録）

```text
PT-01 / 要望・利用場面・要求＆受入条件の策定（10_claim.md, 20_app_requirement.md, 30_requirement.md / REQ-01〜REQ-17）:
担当 / 実行参照 / 対象版: fm-dev-requirement / conversation://808e8d6f-26ef-4b95-8597-57738d734ee6 / commit 95a387a8a0c90cd4c60e7f6a3947dd9b6680eb5b
結果 / 証跡への参照: done（REQ-01〜REQ-13 を今回実装、REQ-14〜REQ-17 を後続移管として一意確定、区分 B = 0 件） / 10_claim.md, 20_app_requirement.md, 30_requirement.md
未了・次の引き渡し: なし（PT-03, PT-04 へ引き渡し完了）

PT-02 / 技術・環境実測調査（Windows jj .jj/repo ポインタ実体・JSONL セッション Resume 整合条件・E3-1〜E3-5 純粋性境界）:
担当 / 実行参照 / 対象版: fm-dev-cheatsheet / conversation://83e22bb2-80d6-4948-8349-16f4abf083c5 / commit 95a387a8a0c90cd4c60e7f6a3947dd9b6680eb5b
結果 / 証跡への参照: done（A-01〜A-03 実測確認完了、一時ディレクトリ清掃済み） / docs/cheatsheet/personas_skills_and_session_resume.md, docs/cheatsheet/index.md
未了・次の引き渡し: なし（PT-04, PT-05 へ引き渡し完了）

PT-03 / 受入条件に対する検証可能性・試験方法の点検と観測アンカー補強（30_requirement.md / REQ-01〜REQ-13）:
担当 / 実行参照 / 対象版: fm-dev-tester / conversation://5f93fd70-5129-4c8e-b921-b3163c5ee80f / commit 95a387a8a0c90cd4c60e7f6a3947dd9b6680eb5b
結果 / 証跡への参照: done（ベースライン dart analyze & 純粋性テスト pass、TA-01〜TA-08 抽出、REQ-08/11/12 確認方法補強） / 30_requirement.md
未了・次の引き渡し: なし（PT-04, PT-05 へ引き渡し完了）

PT-04 / アーキテクチャ・IF・状態遷移・失効境界の仕様策定（40_specification.md, 42_spec_*.md 3 本 / D-801〜D-818）:
担当 / 実行参照 / 対象版: fm-dev-architect / conversation://32c0f8b9-0eb9-4881-acb4-6daf8b8d02de / commit 95a387a8a0c90cd4c60e7f6a3947dd9b6680eb5b
結果 / 証跡への参照: done（D-801〜D-818 全 18 件一意定義、実コード表記統一補完済み） / 40_specification.md, 42_spec_context_and_skills.md, 42_spec_retrospective_and_bootstrap.md, 42_spec_actor_queue_and_resume.md
未了・次の引き渡し: なし（PT-05, PT-06 へ引き渡し完了）

PT-05 / ワークパッケージ分解・依存順序・並列編集境界の策定（41_work_packages.md / WP-1〜WP-7）:
担当 / 実行参照 / 対象版: fm-dev-taskplanner / conversation://81558879-0123-4433-b78b-c0a484d03dc2 / commit 95a387a8a0c90cd4c60e7f6a3947dd9b6680eb5b
結果 / 証跡への参照: done（WP-1〜WP-7 分解、WP-2 ∩ WP-3 = ∅ 確認、TA-08 AOT 先行再ビルド規定） / 41_work_packages.md
未了・次の引き渡し: なし（PT-06 へ引き渡し完了）

PT-06 / 初回独立計画レビュー（50_review_notes.md / 計画 r1 初回版）:
担当 / 実行参照 / 対象版: fm-dev-reviewer / conversation://2e216447-126a-4769-b135-377aef4f8f16 / commit 95a387a8a0c90cd4c60e7f6a3947dd9b6680eb5b
結果 / 証跡への参照: done（Critical: 0, Must-fix: 3 [RV-001〜RV-003], Suggest: 3 [RV-004〜RV-006]） / 50_review_notes.md (§1, §4, §6, §7)
未了・次の引き渡し: Must-fix 3 件の限定改訂を PT-07, PT-08 へ引き渡し

PT-07 / Must-fix（RV-001〜RV-003）に対する分割設計書の限定改訂（42_spec_context_and_skills.md, 42_spec_actor_queue_and_resume.md）:
担当 / 実行参照 / 対象版: fm-dev-architect / conversation://32c0f8b9-0eb9-4881-acb4-6daf8b8d02de / commit 95a387a8a0c90cd4c60e7f6a3947dd9b6680eb5b
結果 / 証跡への参照: done（7 LlmProviderId・ProviderModelsConfig・router.chatStream、withSkillsMount/withWorkspaceHostRoot & boundTask ACL 継承、4 派生 CanonicalTurn & 署名非破壊 SecretRedactor 整合反映） / 42_spec_context_and_skills.md, 42_spec_actor_queue_and_resume.md
未了・次の引き渡し: PT-09 差分再レビューへ引き渡し完了

PT-08 / Must-fix（RV-002, RV-003）に伴う作業計画の限定改訂（41_work_packages.md / WP-1, WP-3, WP-6, REQ-02）:
担当 / 実行参照 / 対象版: fm-dev-taskplanner / conversation://81558879-0123-4433-b78b-c0a484d03dc2 / commit 95a387a8a0c90cd4c60e7f6a3947dd9b6680eb5b
結果 / 証跡への参照: done（WP-1/WP-6 & REQ-02 boundTask ACL 継承、WP-1/WP-3 全 4 種 CanonicalTurn & 選択的 Redact 対象反映） / 41_work_packages.md
未了・次の引き渡し: PT-09 差分再レビューへ引き渡し完了

PT-09 / 差分再レビュー（RV-001〜RV-003 解消確認・維持条件再確認・env_manifest.md 再照合 / 50_review_notes.md）:
担当 / 実行参照 / 対象版: fm-dev-reviewer / conversation://2e216447-126a-4769-b135-377aef4f8f16 / commit 95a387a8a0c90cd4c60e7f6a3947dd9b6680eb5b + env_manifest.md (r1)
結果 / 証跡への参照: done（RV-001〜RV-003 全件解消確認、未解消 Critical: 0 / 未解消 Must-fix: 0 / 新規: 0、Suggest: 3 記録保持、env_manifest.md 13 文書 SHA-256 一致確認 → ready 判定） / 50_review_notes.md, env_manifest.md
未了・次の引き渡し: 計画 r1 ready として利用者（および次工程 implement）へ返却
```

## 復元用履歴（実装工程 `WP-1`〜`WP-7` / `ACC-01` / `REL-01` 完了記録）

```text
WP-1 / Ring 0 packages/agent_kernel 純粋契約・多層 ACL・合成・復元基盤（REQ-01,02,03,04,05,07,08,11,12,13）:
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://62ea4cf5-adb9-463f-b17d-aa61ddbbc79f / commit 90e64b458d1318ff2e45654059387f6f2d6e9e1f + WP-1
結果 / 証跡への参照: done（新規 6＋変更 10＋テスト 3、dart analyze 0 件、agent_kernel/test +119 pass、E3-1〜E3-5 +5 pass） / packages/agent_kernel/
未了・次の引き渡し: なし（WP-2 & WP-3 へ引き渡し完了）

WP-2 / packages/agent_drivers 共有 jj ロック・一意 WS 命名・設定/ACL・ProviderExecutionQueue（共有ツリー並列 A / REQ-01,02,03,05,10,11,13）:
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://0637bcd6-03e9-4a1b-8406-41ecde77f371 / commit 90e64b45 + WP-1..2
結果 / 証跡への参照: done（新規 6＋変更 11＋テスト 4、担当 dart analyze 0 件、担当＋関連テスト +66 pass、E3-1〜E3-5 +5 pass） / packages/agent_drivers/
未了・次の引き渡し: なし（統合担当 WP-4 へ引き渡し完了）

WP-3 / packages/agent_drivers 5 階層スキル・7 syscall＆Validator・永続ジョブ/セッションストア（共有ツリー並列 B / REQ-04,06,07,08,09,12,13）:
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://106146f2-f644-4364-a74a-ebecde77a4ae / commit 90e64b45 + WP-1,3
結果 / 証跡への参照: done（新規 6＋変更 4＋テスト 3、担当 dart analyze 0 件、担当＋関連テスト +30 pass、E3-1〜E3-5 +5 pass） / packages/agent_drivers/
未了・次の引き渡し: なし（統合担当 WP-4 へ引き渡し完了）

WP-4 / packages/agent_runtime コアセッション統合・WP-2 & WP-3 統合担当（REQ-01..05,09..13）:
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://200d9a3d-5c72-48a6-9172-faedf5582035 / commit 90e64b45 + WP-1..4
結果 / 証跡への参照: done（新規 3＋変更 6＋テスト 4、dart analyze 0 件、agent_drivers/test +179 pass、agent_runtime/test +92 pass、E3-1〜E3-5 +5 pass） / packages/agent_runtime/
未了・次の引き渡し: なし（WP-5 へ引き渡し完了）

WP-5 / packages/agent_runtime 常駐オーケストレーション（REQ-02,06,07,08,09,10,11,12,13）:
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://304eb3da-1107-4064-a143-87663aa2c6d4 / commit 90e64b45 + WP-1..5
結果 / 証跡への参照: done（新規 4＋変更 1＋テスト 3、dart analyze 0 件、agent_runtime/test +105 pass、E3-1〜E3-5 +5 pass） / packages/agent_runtime/
未了・次の引き渡し: なし（WP-6 へ引き渡し完了）

WP-6 / packages/agent_acp デーモン単一共有配線・ACP _fm_agent_os/* 拡張・CLI 統合＋AOT 3 .exe（REQ-01..06,08..13）:
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://253e3e2d-888f-4841-84da-e08c2ceae372 / commit 90e64b45 + WP-1..6
結果 / 証跡への参照: done（新規 1＋変更 4＋テスト 2、dart analyze 0 件、AOT 3 .exe ビルド成功、agent_acp/test +67 pass） / packages/agent_acp/, build/*.exe
未了・次の引き渡し: なし（WP-7 へ引き渡し完了）

WP-7 / 独立総合検証（AOT 3 .exe 先行再ビルド・全 4 パッケージ回帰・E3 照合・実バイナリ E2-1〜E2-5 観測 / REQ-01〜REQ-13）:
担当 / 実行参照 / 対象版: fm-dev-tester / conversation://bcf0c488-bff7-489d-a926-7b19c3fcbf0f / commit 90e64b45 + WP-1..6 + AOT 3 .exe (env_manifest.md §5 SHA-256)
結果 / 証跡への参照: done（AOT 3 .exe 再ビルド、dart analyze 0 件、全 4 パッケージ 76 ファイル 470 件全通過、E3-1〜E3-5＆SDK 除外起動通過、E2-1〜E2-5 全通過、.planworks/wp7_e2/ 清掃済み） / 55_verification_evidence.md, env_manifest.md
未了・次の引き渡し: なし（ACC-01 へ引き渡し完了）

ACC-01 / 独立受け入れ判定（REQ-01〜REQ-13 合否判定・env_manifest.md 独立照合）:
担当 / 実行参照 / 対象版: fm-dev-acceptance / conversation://34dd38b4-53e5-44c3-b629-84db32aea96c / commit 90e64b45 + WP-1..6 + WP-7 AOT 3 .exe
結果 / 証跡への参照: done（REQ-01〜REQ-13 全 13 件 pass、Critical: 0, Must-fix: 0, Suggest: 1 [ACC-S1]、env_manifest.md・AOT 3 .exe SHA-256・470 件独立再実行・E3 構造照合すべて一致、read-only 厳守） / 55_verification_evidence.md, env_manifest.md
未了・次の引き渡し: なし（REL-01 へ引き渡し完了）

REL-01 / 完了処理（現行文書反映・cheatsheet 知見追記・ACC-S1 記録・引き渡し整理）:
担当 / 実行参照 / 対象版: fm-dev-release / conversation://6267ecd4-08ae-4cb3-8e0b-b0083b89810a / commit 90e64b45 + WP-1..6 + WP-7 AOT 3 .exe（製品コード無変更）
結果 / 証跡への参照: done（README.md 現行反映、docs/cheatsheet/personas_skills_and_session_resume.md 実測知見追記、50_review_notes.md へ ACC-S1 記録、相対リンク 24/24 検査合格、git commit/push 未実施） / README.md, docs/cheatsheet/personas_skills_and_session_resume.md, 50_review_notes.md
未了・次の引き渡し: なし（本プラン complete・state: done 確定）
```
