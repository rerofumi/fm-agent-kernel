# 20. 利用場面・アプリケーション要求（20_app_requirement.md）

- **プラン**: `docs/plan_20261221_ring1_growth_and_jobs/`
- **関連文書**: [10_claim.md](./10_claim.md) / [30_requirement.md](./30_requirement.md)
- **基準ソース版**: Git `HEAD` `63c66d6`

---

## 1. 利用場面と代表シナリオ

### 利用場面 ①：汎用バックグラウンドジョブ実行ポートの共通利用と既存ジョブ互換復旧

- **誰が**: `GrowthSystemService`（本番サービス）および任意の Ring 1 サービス（自動テスト用の軽量モックサービス含む）。
- **代表操作**:
  1. ある Ring 1 サービス（例: `growth` またはテスト用サービス `mock_worker`）が、汎用ジョブ記述子（サービス ID・ジョブ種別文字列・スコープキー・JSON 互換ペイロード）とハンドラ・クラッシュ復旧フックを登録し、永続ジョブ投入またはアイドル遅延トリガ登録を行う。
  2. 同一スコープキーに対して複数ジョブを連続投入し、また実行中に `dispose()` によるデーモン終了を発生させる。
  3. 既存の `schemaVersion: 1` 永続ファイル（`<agentHomeDir>/.agent_os/jobs/job_<jobId>.json`、`kind: "retrospective" | "memory_consolidate" | "telemetry_only"`、`status: "running" | "pending" | "conflict_pending"`）が残る Bot Home に対してデーモンを再起動する。
- **成功時の結果**:
  - 永続ジョブは `<agentHomeDir>/.agent_os/jobs/job_<jobId>.json` へ原子書込（`*.tmp.*` + `flush` + `rename`）され、同一スコープキー内では投入順（FIFO）に直列実行される。
  - `dispose()` 時は待機タイマーがキャンセルされ、実行中のジョブは安全に中断されたうえで `status: "pending"` へ原子的に巻き戻る。
  - 起動時クラッシュ復旧では、既存の `schemaVersion: 1` 成長ジョブおよび新規の汎用ジョブの双方を後方互換で読み込み、マウント済み・ハンドラ登録済みサービスのジョブのみリカバリ（`growth` では二重統合防止・古い `ws-retro-*` 掃除・リトライ上限 `< 2`）して再実行する。
  - 該当サービスが非マウント（ハンドラ未登録）のジョブファイルは、実行・改変・削除されずにディスク上へ安全に保持される。

### 利用場面 ②：`Growth` サービスによる自律成長サイクルと `SystemEventBus` 疎結合連携（`--profile full`）

- **誰が**: Bot モード（Mode B/C）で作業する利用者・運用者、Ring 2 エージェント、および `kanban` / `growth` サービス。
- **代表操作**:
  1. 通常チャットで実質的な作業ターン（`sys_write_file` / `sys_edit_block` / `sys_exec` 等）を完了し、雑談ターン・`suspended` ターン・Mode A ターンと区別された状態でアイドル遅延（既定 3 分、テストでは Clock DI 短縮）を経過させる（またはセッション退避／`/rollback`／`/reflect` を実行する）。
  2. カンバンで `card:*` 実装ターンを実行後、レビューを経て `review -> done` 承認またはリワーク差戻し（`review -> in_progress` 等）を確定する。
  3. 事後内省完了後に、アクティブセッションで新スキルが反映されること、またコンフリクト発生時は `conflict_pending` として本流 `@` を汚さず安全保留されることを確認する。
  4. CLI `/growth`・`/reflect`、ACP RPC（`_fm_agent_os/reflect`, `growth_status`, `growth_timeline`, `growth_revert`, `skill_promote_shared`）、または Web Workbench（`/api/growth/*`, `/api/skills/promote`）から履歴閲覧・リバート・共有スキル昇格を実行する。
- **成功時の結果**:
  - コア（セッション開始・ターン完了・セッション退避・`/rollback`）および `agent_kanban`（`BoardLearningHooks` 確定遷移）は `BackgroundJobScheduler` や `agent_growth` を直接呼ばず、Plane 3 **`SystemEventBus`** へ JSON 互換イベントを発行する。
  - `GrowthSystemService` は `SystemEventBus` を購読して非 LLM スキルテレメトリ更新（`tentative -> verified` 自動昇格含む）、chitchat 除外、アイドル遅延トリガ、`TrajectoryDistiller` 蒸留、隔離 `ws-retro-<jobId>` 内での `CapRight.skillGrow` 内省、`[growth:<personaId>]` 本流統合、`SkillsLearnedCallback` 相当のアクティブセッション即時反映（実行中ターンは `markPendingContextUpdates` で KV キャッシュ保護）、および `_fm_agent_os/growth_event` 通知を従来仕様どおり完遂する。
  - `GrowthSystemService` の通常セッション向け公開コマンドは **0 件（`exposureTier: hidden`）** であり、Segment 0 のツール定義・推定トークン増分は **`0`** のまま維持される。
  - `workspace_switch` で進行中／待機中成長ジョブが残る Bot Home をデタッチしようとした場合、`hasActiveBotHomeJobs` により `ECONFLICT: BOT_JOBS_ACTIVE` で Fail-Closed 拒否される。

### 利用場面 ③：成長無効構成（`--profile core` / `--profile coding` / `--disable-service growth`）での裏側 LLM 推論ゼロ運用

- **誰が**: 裏側での自動内省や追加 LLM 消費を避けたい CLI / デーモン運用者・コーディング利用者。
- **代表操作**:
  1. `agent_os_daemon.exe --profile coding`（協調ボード＋観測あり・`growth` なし）、`--profile core`（純粋コーディング・Ring 1 0 件）、または `--profile full --disable-service growth` で起動し、Bot モードで実質ターン実行・`/rollback`・カンバンカード `review -> done` 遷移（`kanban` 有効時）を行う。
  2. クライアントから `_fm_agent_os/reflect`, `growth_status`, `growth_timeline`, `growth_revert`, `skill_promote_shared`、および `_fm_agent_os/skills_list` を呼び出す。
  3. 既存の `pending` 成長ジョブが残る Bot Home に対して `--disable-service growth` で起動し、また Web Workbench から `/api/state` を取得する。
- **成功時の結果**:
  - 通常ターン・`/rollback`・カンバン遷移のいずれもエラーなく完了し、**バックグラウンド内省ジョブの投入・裏側 LLM 推論・`ws-retro-*` 作成・スキルテレメトリ書込が一切発生しない**。
  - 既存ディスク上の未完了成長ジョブは実行も破壊もされずに保持される。
  - 成長 5 RPC はすべて JSON-RPC **`-32601 Method not found`** で Fail-Closed 拒否される一方、コア常設の `_fm_agent_os/skills_list` および `sys_skill_list` / `sys_skill_read` は引き続き正常動作する。
  - Pure-Wire Web Workbench の `/api/state` スナップショット取得はクラッシュせず正常完了する。

---

## 2. 現行動作と変更後の対比

| 観点 | 現行（Step 3 完了時点 `63c66d6`） | 変更後（Step 4 完了時点） |
| :--- | :--- | :--- |
| パッケージ数 | 10 パッケージ | **11 パッケージ**（`packages/agent_growth` 新設） |
| コア固定 syscall 数 | `SyscallCatalog.coreEntries`: **45**（`kAcpSyscallCatalog`: **44**） | **45**（`kAcpSyscallCatalog`: **44**・不変） |
| Ring 0 (`packages/agent_kernel/`) | 変更なし（Step 3 完了時点） | **差分 0 行（一切変更なし）** |
| AcpServer フル構成 RPC 数 | **60 ルート**（成長 5 RPC はコア常設） | **60 ルート**（成長 5 RPC は Ring 1 `growth` 登録、`skills_list` はコア常設維持） |
| 永続ジョブ種別・実行基盤 | `BackgroundJobKind` 3 種固定 enum ＋ `BackgroundJobScheduler` に成長ロジック直書き | 汎用ジョブ記述子＋汎用永続ジョブ実行ポート（既存 `schemaVersion: 1` 後方互換維持、任意 Ring 1 サービス利用可） |
| `ServiceHostRuntime` | 成長特化の具体クラス `BackgroundJobScheduler` を直接公開 | 成長特化参照を撤去し、汎用ジョブポート／狭小契約へ整理 |
| `agent_kanban` 学習連携 | `BoardLearningHooks` が `BackgroundJobScheduler` を直接呼出 | `SystemEventBus`（`kanban.*`）発行へ移行（`agent_kanban` ⇄ `agent_growth` 相互依存 **0 件**） |
| コアセッション・ロールバック連携 | `ActorSessionManager` / `VcsRpcHandlers` が `BackgroundJobScheduler` を直接呼出 | `SystemEventBus`（`kernel.*`）配信へ移行（`growth` 非マウント時は完全ノーオペ） |
| 自律成長モジュール配置 | `agent_domain` / `agent_drivers` / `agent_runtime` / `agent_acp` に分散 | `packages/agent_growth`（`GrowthSystemService`, `hidden`・LLM ツール 0 件・Segment 0 増分 0）へ集約（基本スキル読込・Bootstrap はコア残留） |
| 起動プロファイル / サービス着脱 | `kKnownBuiltinServiceIds`: `{'kanban', 'shared_board', 'observer'}`（`coding` / `core` ともに 0 件、成長は常時有効・停止不可） | `kKnownBuiltinServiceIds` に `'growth'` 追加。`core = {}`（純粋コーディング）・`coding = {'kanban', 'shared_board', 'observer'}`（協調ボード＋観測・裏側 LLM ゼロ）・`full = {'kanban', 'shared_board', 'observer', 'growth'}`（自律成長フル・既定）の 3 段階切替＋`--enable/disable-service growth` で個別着脱 |
| `E3-1` / `E3-6` / `E3-7` | 10 パッケージ・3 Ring 1 相互非依存 | **11 パッケージ・4 Ring 1 相互非依存（コア 5＋Workbench の成長シンボルゼロ）・`GrowthSystemService` Manifest 契約検査** |

---

## 3. 対象環境・範囲・省くもの

- **対象環境**: Windows 11 (64-bit) / Dart SDK `3.14.1` / `jj` / 3 AOT `.exe`（`build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`）。
- **今回の範囲（In Scope）**:
  - 汎用永続バックグラウンドジョブ実行ポート・キュー・記述子（既存 `schemaVersion: 1` 後方互換維持）。
  - コア（セッション／ターン／ロールバック）および `agent_kanban`（`BoardLearningHooks`）の `SystemEventBus`（Plane 3）疎結合化。
  - `packages/agent_growth`（`GrowthSystemService`, `exposureTier: hidden`・LLM ツール 0 件）新設と既存自律成長・内省・テレメトリ・成熟度評価・リバート・共有スキル昇格・5 RPC・通知の移設（既存仕様 100% 維持）。
  - `ServiceProfile`（`core = {}`, `coding = {'kanban', 'shared_board', 'observer'}`, `full = {'kanban', 'shared_board', 'observer', 'growth'}`）および `--enable-service growth` / `--disable-service growth` 配線と構成マトリクス自動テスト。
  - Ring 0 無変更・コア 45 syscall 不変・`E3-1` / `E3-6` / `E3-7` の 11 パッケージ拡張。
  - `mise run build`（3 `.exe`）＋ `mise run check` ＋ SDK 除外クリーン `PATH` 観測 ＋ As-Built 文書同期。
- **省くもの（Out of Scope / 後続移管）**:
  - 内省プロンプト（`retrospectiveInstruction`）やスキル学習アルゴリズム・成熟度昇格閾値自体の刷新（既存仕様を 100% 維持）。
  - 定期ニュース収集・外部 CI 連動・Cron 定期実行などの新規スケジュールタスク実装（Step 5+ 別プラン）。
  - `ToolAssist` / `Conference` / `Verification` 等の Step 5 以降サービス実装。
  - 別 `.exe` 分割・稼働中ホットマウント／アンマウント・Web Workbench の新規ダッシュボード UI 刷新。
