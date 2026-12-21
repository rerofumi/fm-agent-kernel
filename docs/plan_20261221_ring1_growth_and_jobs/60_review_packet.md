# 60. レビューパケット（60_review_packet.md）

- **対象プラン**: `docs/plan_20261221_ring1_growth_and_jobs/`（区分: `Full` / 計画版 `r2`［初回レビュー `PT-05` `Must-fix` 4 件反映済み］ / `worklog: disabled`）
- **基準ソース版**: Git `HEAD` `63c66d6`（Step 3 完了時点・10 パッケージ・コア固定 45 syscall［`kAcpSyscallCatalog` 44］・AcpServer 60 RPC）
- **参照ロードマップ**: [04_ring1_development_steps.md](../plan_20261220_ring1_service_architect/04_ring1_development_steps.md) §5（Step 4）、[docs/service_architect.md](../service_architect.md)

---

## 1. 誰のどんな操作・結果が変わるか（エグゼクティブサマリ）

Step 4 では、1-exe（3 `.exe`）構成・**Ring 0（`packages/agent_kernel/`）差分 0 行・コア固定 45 syscall 不変**・既存自律成長仕様 100% 維持のまま、現在コア層と密結合している **自律成長・事後内省（`Growth`）** を 11 パッケージ目の独立 Ring 1 サービス **`packages/agent_growth`（`hidden`・LLM ツール 0 件・Segment 0 増分 0）** へ分離し、同時に **永続バックグラウンドジョブ実行基盤** を任意の Ring 1 サービスが利用できる共通ポートへ汎用化します。

| 利用者・ロール | 変更される操作・振る舞い | 得られる結果 |
| :--- | :--- | :--- |
| **CLI / デーモン運用者** | `agent_os_daemon.exe`（および `acp_cli_client context inspect`）で `--profile core / coding / full` と `--enable-service growth` / `--disable-service growth` を指定して起動 | 1 本の `.exe` のまま **`core`（純粋コーディング 0 件）／`coding`（協調ボード＋観測あり・`growth` なし・裏側 LLM 推論ゼロ）／`full`（自律成長フル 4 件・既定）** の 3 段階を切り替え可能。`growth` 無効時は成長 5 RPC が `-32601` Fail-Closed となり、裏側 LLM 内省・`ws-retro-*` 作成・スキルテレメトリ書込が一切発生しない（既存の未完了ジョブファイルも破壊しない）。 |
| **Bot モード / Workbench 利用者（`--profile full`）** | 通常チャット・`/rollback`・カンバン `review -> done` / リワーク遷移・`/growth`・`/reflect`・Web Workbench の Growth 画面操作 | 既存自律成長仕様（`CapRight.skillGrow` 隔離・`ws-retro-*`・`conflict_pending`・`growth_revert`・共有スキル昇格・`SkillsLearnedCallback` 即時反映・60 RPC・`_fm_agent_os/skills_list` コア常設）が 100% 互換のまま動作し、通常セッションの Segment 0 トークン増分は `0`。 |
| **FM Agent OS 開発者** | 汎用 `BackgroundJobPort` / `ScopedBackgroundJobPort` へのジョブ登録・投入、および `SystemEventBus`（Plane 3）による疎結合購読 | `agent_kanban`（`BoardLearningHooks`）とコアが `BackgroundJobScheduler` / `agent_growth` を一切知らなくなり、`E3-6` が全 4 Ring 1 パッケージ間の相互 import 0 件とコア 5＋Workbench の成長シンボルゼロを常時保証。Step 5+ サービスが永続バックグラウンドジョブ基盤をそのまま再利用可能。 |

---

## 2. 今回の範囲・対象外・主要な制約

- **今回実装する範囲（`REQ-01`〜`REQ-08` 全 8 件）**:
  1. **汎用バックグラウンドジョブ基盤（`REQ-01` / `D-2501`〜`D-2503`）**: `BackgroundJobStore` の `schemaVersion: 2` 汎用記述子化＋既存 `schemaVersion: 1` ロスレス互換読込、`BackgroundJobEngine` / `ScopedBackgroundJobPort`（スコープ単位 FIFO・Clock DI アイドル遅延・クラッシュ復旧委譲・`dispose()` `pending` 原子復帰・未登録ジョブ非破壊保持・`trackTask`/`drainTrackedTasks`）、`ServiceHostRuntime.backgroundJobs` 刷新。
  2. **`SystemEventBus` 疎結合化（`REQ-02` / `D-2504`〜`D-2506`）**: コア（`ActorSessionManager` / `ChatWorkspaceRebindService` / `VcsRpcHandlers` / `SessionPromptRpcHandlers`）から `kernel.bot_home.attached` / `kernel.session.*` を配信（既存 `Observer` 購読の `kernel.turn.completed` は無変更維持）。`agent_kanban`（`BoardLearningHooks`）から `kanban.learning_confirmed` を配信。共有軽量観測型を `turn_trajectory_collector.dart` へ分離残留。
  3. **`packages/agent_growth` 新設と完全移設（`REQ-03`, `REQ-04` / `D-2507`〜`D-2511`）**: 11 パッケージ目として全 16 成長モジュールを移設、`GrowthSystemService`（`hidden`・コマンド 0 件・`ws-retro-`・成長 5 RPC・`_fm_agent_os/growth_event`）と `GrowthCoordinator` を実装。基本スキル読込・Bootstrap・`_fm_agent_os/skills_list` はコア残留。Pure-Wire `agent_workbench` の `/api/state` 非マウント耐性をテスト確認。
  4. **3 段階プロファイル・境界検査・3 `.exe` ビルド・As-Built 文書（`REQ-05`〜`REQ-08` / `D-2512`〜`D-2515`）**: `ServiceProfile`（`core` / `coding` / `full`）・構成マトリクス、`E3-1`/`E3-3`/`E3-4`/`E3-6`/`E3-7` 11 パッケージ拡張、`mise run build` / `mise run check` / クリーン `PATH` 観測、現行 5 文書（`docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md`）同期。
- **対象外（厳守）**:
  - 内省プロンプト（`retrospectiveInstruction`）・学習アルゴリズム・成熟度昇格閾値の刷新。
  - 定期ニュース収集・外部 CI 連動・Cron 定期実行などの新規スケジュールタスク実装。
  - Step 5 以降サービス（`ToolAssist` / `Conference` / `Verification`）、別 `.exe` 分割、ホットマウント、Workbench 大規模 UI 刷新。
- **絶対不変制約**:
  - `packages/agent_kernel/` 差分 **0 行**、コア固定 **45 syscall**（`kAcpSyscallCatalog` 44）不変、フル構成 **60 RPC** 不変、3 単体 AOT `.exe` 配布維持、`E3-1`〜`E3-7` 全合格。

---

## 3. 判断事項

### 解決済み判断（計画中に利用者合意済み）
- **`B-1`（`--profile coding` の既定マウントサービス集合）**: 利用者判断により **案 2** を採用済み。
  - `core` = `{}`（純粋コーディング・0 件）
  - `coding` = `{'kanban', 'shared_board', 'observer'}`（協調ボード＋観測あり・`growth` なし・裏側 LLM 推論ゼロ）
  - `full` = `{'kanban', 'shared_board', 'observer', 'growth'}`（自律成長フル・4 件・既定）
  - 伴う影響として、現行 `service_profile_resolver_test.dart` の `coding` 期待値と `docs/ref_cli.md` / `docs/service_architect.md` を更新する。

### 新たな判断事項
- **新たな利用者判断事項はなし**（未決 `B` = 0 件）。

---

## 4. 未確認事項と影響・検証方針

- **未確認の技術的前提**: **なし**（新規外部依存・外部 API・OS FFI の追加はなく、現行コード `63c66d6` と既存 cheatsheet 群で技術成立性を確認済みのため先行調査 WP は不要）。
- **検証区分**: 全 8 要件（`REQ-01`〜`REQ-08`）を **`E1` / `E2` / `E3` のみ（`EX` 不要）** で検証完結。実クラウド LLM / 実機 Ollama による内省プロンプト品質評価は既存プロンプト不変のため対象外とし、決定論的モック LLM ドライバ＋ローカル実 `jj` リポジトリで全内省経路を検証する。

---

## 5. 正本へのリンク一覧

| 文書 | 役割 |
| :--- | :--- |
| [10_claim.md](./10_claim.md) | 要望・背景・実コード調査結果・解決済み判断 `B-1` |
| [20_app_requirement.md](./20_app_requirement.md) | 3 利用場面・現行と変更後の対比・範囲と対象外 |
| [30_requirement.md](./30_requirement.md) | `REQ-01`〜`REQ-08` の受け入れ条件・確認方法・検証範囲（**受入条件の正本**） |
| [40_specification.md](./40_specification.md) | 全体構造・11 パッケージ DAG・`D-2501`〜`D-2515` マップ・優先順位／副作用境界／状態失効規約 |
| [42_spec_generic_jobs_and_eventbus.md](./42_spec_generic_jobs_and_eventbus.md) | 詳細設計 1: 汎用ジョブ記述子＆エンジン・`ServiceHostRuntime`・`kernel.*`/`kanban.*` 疎結合 |
| [42_spec_agent_growth_service.md](./42_spec_agent_growth_service.md) | 詳細設計 2: `packages/agent_growth` 移設マップ・`GrowthSystemService`・`GrowthCoordinator`・5 RPC・Composition Root |
| [42_spec_acp_profiles_and_purity.md](./42_spec_acp_profiles_and_purity.md) | 詳細設計 3: 3 段階プロファイル・`E3-1`〜`E3-7` 拡張・3 `.exe` ビルド・As-Built 文書同期 |
| [41_work_packages.md](./41_work_packages.md) | 4 Wave・9 WP 分解・ボトムアップ閉鎖順序・排他ファイル所有権・既存テスト総網羅表 |
| [50_review_notes.md](./50_review_notes.md) | 独立計画レビュー所見・対応履歴（`PT-05` 初回レビュー・`PT-07` 差分再レビュー） |
| [env_manifest.md](./env_manifest.md) | 環境宣言（基準 `63c66d6`・ツールチェーン・テスト資産・照合方法） |
| [90_status.md](./90_status.md) | 進捗管理正本 |

---

## 6. 今回固有の確認ポイント（レビュー観点）

1. **段階的コンパイル閉鎖（`WP-1A → WP-1B → WP-2A ∥ WP-2B → WP-3A → WP-3B ∥ WP-3C → WP-4A → WP-4B`）**: `BackgroundJobStore` v2 化・`ServiceHostRuntime.backgroundJobs` 置換・旧成長 16 ファイル撤去に伴う中間コンパイル破綻や `pubspec.lock` 競合が、ボトムアップ順序と排他所有権により確実に防げているか。
2. **同期 EventBus と非同期テレメトリ／ジョブ永続化の整合**: `BackgroundJobEngine.trackTask / drainTrackedTasks` および読み取り専用の全サービス横断バリア `BackgroundJobPort.drainAllTrackedTasks()` により、`runPrompt` / `onTxRollback` / `BoardLearningHooks` 直後の `SKILL.md` / `job_*.json` 参照競合を防ぎつつ、重い LLM 内省の非同期実行と `growth` 非マウント時 0ms no-op を両立できるか。
3. **既存 `schemaVersion: 1` 後方互換と未登録サービスジョブ保護**: `--disable-service growth` や `--profile coding` 起動時にディスク上の既存 `v1` / `v2` 成長ジョブを実行・改変・削除せず、また `workspace_switch` の Bot Home デタッチを不当にブロックしないか。
4. **`E3-6` Check 4（4 Ring 1 相互 import 0 件）と `E3-6` コア成長シンボル禁止の誤爆回避**: `kanban_growth_eventbus_integration_test.dart` の `packages/agent_acp/test/` 配置、`TurnTrajectoryCollector` の残留、および `CapRight.skillGrow` / `SessionRunPhase.retrospective` / `AcpMethods` 定数との衝突回避が矛盾なく設計されているか。
