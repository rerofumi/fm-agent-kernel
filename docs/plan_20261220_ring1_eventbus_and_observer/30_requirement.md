# 30. 要求・受け入れ条件・検証範囲（30_requirement.md）

- **プラン**: `docs/plan_20261220_ring1_eventbus_and_observer/`
- **関連文書**: [10_claim.md](./10_claim.md) / [20_app_requirement.md](./20_app_requirement.md) / [90_status.md](./90_status.md)
- **基準ソース版**: Git `HEAD` `cfbaba5`

---

## 1. 要求一覧（`REQ-01`〜`REQ-08`）

| ID | 状態 | 要求・根拠 | 受け入れ条件 | 確認方法 / 証跡区分 |
| :--- | :---: | :--- | :--- | :--- |
| **REQ-01** | `今回実装` | **軽量インプロセス `SystemEventBus`（Plane 3）の実装と `ServiceHostCore` 統合**<br/>根拠: [10_claim.md](./10_claim.md) §1.1・[04_ring1_development_steps.md](../plan_20261220_ring1_service_architect/04_ring1_development_steps.md) §4.1 | 1. **データ契約と JSON 互換**: `packages/agent_runtime` に `SystemEvent`（`topic`, `sourceServiceId`, `timestamp`, JSON 互換 `payload`）と `SystemEventBus` を実装すること。非 JSON 互換ペイロードを拒否（または検証）できること。<br/>2. **トピック所有権強制**: `<serviceId>.*` トピックは当該 `sourceServiceId` のみ発行でき、`kernel.*` トピックはコアのみが発行できること。権限のない発行は拒否（例外またはエラー）されること。<br/>3. **配信順序・例外隔離・寿命管理**: 同一トピック内の配信順序が維持されること。ある購読者のコールバックが例外を投げても、例外は購読者単位で隔離（`stderr` へ記録）され、発行元処理および他購読者の配信を阻害しないこと。`Subscription` / `dispose()` 時に購読が確実に解除されること。<br/>4. **`ServiceHostCore` 統合**: `ServiceHostCore` に `eventBus`（最小権限・`SystemEventBus` または発行／購読をスコープ制限したインターフェース）を提供し、`stdout` 汚染ゼロ（`E3-3` 維持）であること。 | 1. `packages/agent_runtime/test/` における単体テスト（JSON 互換・トピック所有権・配信順序・購読者例外隔離・`dispose()` 解除・`stderr` 隔離）の実行（`E1`）。<br/>2. `system_service.dart` および `SystemEventBus` 実装コードの照合（`E3`）。 |
| **REQ-02** | `今回実装` | **コアイベント配信（ターン完了・syscall 監査結果・KV キャッシュ／ページング統計）と Ring 0 無変更の実証**<br/>根拠: [10_claim.md](./10_claim.md) §3.1・[04_ring1_development_steps.md](../plan_20261220_ring1_service_architect/04_ring1_development_steps.md) §4.1 | 1. **Ring 0 差分 0 行**: `packages/agent_kernel/` 配下のファイルが基準 commit `cfbaba5` から **1 行も変更されていない** こと（`git diff cfbaba5 -- packages/agent_kernel/` が空）。コア固定 syscall 数が **45 種**（`kAcpSyscallCatalog` **44 種**）で不変であること。<br/>2. **`AuditLogSink` ラッパーによる配信**: `bootstrap_driver_wiring.dart` で `AuditLogger` に注入される `AuditLogSink` をラップ（tee）し、既存 `syscalls.jsonl` / `llm_io.jsonl` の永続化挙動を壊さずに、`kernel.*` トピックで syscall 監査結果（`sessionId`, `personaId`, `syscallName`, `serviceId`, `serviceCommand`, `invokedViaAlias`, `decision`, `ok`, `errorReason`, `durationMs`）および LLM I/O・KV キャッシュ／ページング統計（`sessionId`, `personaId`, `provider`, `model`, `promptTokens`, `completionTokens`, `totalTokens`, `cachedTokens`, `cacheHitRate`, `evictedPagesInStep`, `residentCleanPages`, `evictedCleanPages`, `stalePagesCount`, `swappedDirtyPagesInStep`, `cacheMissWarning`）を配信すること。<br/>3. **ターン完了イベント配信**: `ProcessRunner.onTurnCompleted` 既存フック（`kernel_bootstrap.dart` 配線）経由で `kernel.*` ターン完了イベントを配信すること。<br/>4. **秘密情報保護**: `AuditLogger` が `SecretRedactor` 適用済みのレコードを `AuditLogSink` へ渡す経路を維持し、生シークレットがイベントへ漏洩しないこと。 | 1. `packages/agent_runtime/test/` における結合テスト（`AuditLogSink` ラッパー経由配信＋ファイル永続化互換＋`ProcessRunner` ターン完了イベント＋シークレットマスク）の実行（`E1`）。<br/>2. `git diff cfbaba5 -- packages/agent_kernel/` の空確認と `coreEntries == 45` / `kAcpSyscallCatalog == 44` の確認（`E1`, `E3`）。 |
| **REQ-03** | `今回実装` | **既存 Ring 1 サービス（`kanban` / `shared_board`）主要イベントの `SystemEventBus` 配信**<br/>根拠: [20_app_requirement.md](./20_app_requirement.md) 利用場面 ①・[04_ring1_development_steps.md](../plan_20261220_ring1_service_architect/04_ring1_development_steps.md) §4.1 | 1. **`kanban.*` イベント配信**: `KanbanSystemService` が既存の `_fm_agent_os/board_event` ACP 通知を維持しつつ、`BoardEvent` 発生時（永続化完了・`_cardMutex` 解放後）に `kanban.*` トピックで JSON 互換イベントを `SystemEventBus` へ配信すること（カード作成・更新・遷移・完了・統合等の主要 `BoardEventKind`）。<br/>2. **`shared_board.*` イベント配信**: `SharedBoardSystemService` が既存の `_fm_agent_os/shared_board_event` ACP 通知を維持しつつ、`SharedBoardEvent` 発生時（永続化完了・`_boardMutex` 解放後）に `shared_board.*` トピックで JSON 互換イベントを `SystemEventBus` へ配信すること（`board_created`, `board_updated`, `board_cleared`, `board_activated`, `board_deleted`）。<br/>3. **非依存の維持**: `agent_kanban` および `agent_shared_board` は `agent_observer` の存在を一切知らず（import・シンボル参照 0 件）、`observer` が非マウントでも既存動作・テストが 100% 維持されること。 | 1. `packages/agent_kanban/test/`・`packages/agent_shared_board/test/` におけるイベント配信・persistence-before-emit・ACP 通知互換テストの実行（`E1`）。<br/>2. `observer` 未マウント構成での回帰テスト実行（`E1`）。 |
| **REQ-04** | `今回実装` | **`Observer` Ring 1 サービス（`packages/agent_observer` / `hidden`・LLM ツール 0 件）と集計機能**<br/>根拠: [10_claim.md](./10_claim.md) §1.1・[04_ring1_development_steps.md](../plan_20261220_ring1_service_architect/04_ring1_development_steps.md) §4.1 | 1. **10 パッケージ化と最小権限**: `packages/agent_observer` を新設し、ルート `pubspec.yaml` と `mise.toml` に登録する。依存はコアパッケージのみとし、`agent_kanban` / `agent_shared_board` への依存は **0 件**。マウント時は `ServiceHostCore`（`eventBus` 含む）のみを参照し、`ServiceHostWorkspace` / `Runtime` / `Extensions` は参照しないこと。<br/>2. **`hidden`・LLM ツール 0 件**: `ServiceManifest(serviceId: 'observer')` において公開コマンド 0 件（または `hidden` のみ・`direct` / `discoverable` ともに 0 件）とし、Segment 0 のツール定義・サービス索引・推定トークン消費量への寄与が **0** であること。<br/>3. **リアルタイム集計**: `SystemEventBus` 購読のみで、セッション別・ペルソナ別・サービス別の以下を集計できること：<br/>　a) トークン消費（`promptTokens`, `completionTokens`, `totalTokens`, `cachedTokens`）<br/>　b) KV キャッシュヒット率・ページング統計<br/>　c) `INVALID_ARGS` 率（分母 0 の安全処理を含む）およびエラー件数<br/>　d) 同一ツール反復呼び出し兆候の検出<br/>　e) 受信した `kanban.*` / `shared_board.*` 主要イベント件数<br/>4. **RPC・`status`・CLI 診断**: `_fm_agent_os/observer/*` 読み取り専用 RPC（`Manifest.rpcMethods` 宣言済み）で集計結果を参照できること。`_fm_agent_os/status` では `serviceStatus.observer` 等の名前空間キーでサマリーを返すこと。`acp_cli_client` に診断参照手段（または `status` 出力確認）を備えること。<br/>5. **着脱可能性**: `ServiceProfile.full` / `kKnownBuiltinServiceIds` に `observer` を登録し、`--disable-service observer` 指定時は既存サービスへ影響なく非マウントとなり、`_fm_agent_os/observer/*` RPC が `-32601` で Fail-Closed 拒否されること。 | 1. `packages/agent_observer/test/`（イベント購読集計・ゼロ除算境界・反復呼び出し兆候・`dispose()` 購読解除・最小モックホスト）の実行（`E1`）。<br/>2. `packages/agent_acp/test/`（`observer` 有効／`--disable-service observer` 無効・Segment 0 トークン増分 0・RPC `-32601`・`status` 反映）の実行（`E1`）。<br/>3. ビルド済みバイナリでの `_fm_agent_os/status` / `observer` RPC / CLI 診断観測（`E2`）。 |
| **REQ-05** | `今回実装` | **実 LLM 露出方式計測（`direct` vs `discoverable`）の手順整備・`docs/cheatsheet/` 定着・条件付き実測**<br/>根拠: [10_claim.md](./10_claim.md) §1.1・[04_ring1_development_steps.md](../plan_20261220_ring1_service_architect/04_ring1_development_steps.md) §4.1 | 1. **決定論的比較集計の確認**: `Observer` の集計出力および `llm_io.jsonl` / `syscalls.jsonl` を用いて、`direct` と `discoverable` の成功率・ReAct ステップ数・Segment 0 トークン・KV キャッシュヒット率を算出する手順（および必要に応じたオフライン集計スクリプト／テスト）が決定論的 fixture で検証済みであること。<br/>2. **`docs/cheatsheet/` 定着**: 計測手順・評価指標・比較結果（実測できた場合）または未実測時の理由・再実行手順・判断基準を `docs/cheatsheet/`（および `index.md`）に記録すること。<br/>3. **既定 Tier 微調整の原則**: 実測根拠が得られた場合のみ既定 Tier 設定の微調整を適用・記録する。実行環境にローカル Ollama / クラウド LLM API 認証がない場合は、無理に推測で Tier 既定値を変更せず、**`EX`（理由・代替の決定論的検証・残るリスク・実測再開条件）** として明記すること。 | 1. 決定論的 JSONL fixture による比較指標算出の確認（`E1`）。<br/>2. `docs/cheatsheet/` の記録内容照合（`E3`）。<br/>3. 実 LLM 環境がある場合は実測ログ観測（`E2`）、ない場合は承認済み `EX` として記録。 |
| **REQ-06** | `今回実装` | **`E3-1` / `E3-6` / `E3-7` 境界・契約検査の 10 パッケージ対応拡張**<br/>根拠: [10_claim.md](./10_claim.md) §3.1・[04_ring1_development_steps.md](../plan_20261220_ring1_service_architect/04_ring1_development_steps.md) §4.3 | 1. `stage3_architecture_and_purity_test.dart` の `E3-1` が **10 パッケージ** ワークスペースを検証すること。<br/>2. `E3-6` が以下を自動検証すること：<br/>　a) コア 5 パッケージおよび `agent_workbench` が全 Ring 1 パッケージ（`agent_kanban`, `agent_shared_board`, `agent_observer`）への依存・import・固有シンボル・ワイヤリテラルを持たないこと。<br/>　b) Ring 1 パッケージ 3 種（`agent_kanban` ⇄ `agent_shared_board` ⇄ `agent_observer`）同士の `pubspec.yaml` 依存・`package:` import が **0 件** であること。<br/>3. `E3-7` の `ServiceManifest` 契約検査・JSON ラウンドトリップ検査に `ObserverSystemService` を追加し全件合格すること。 | 1. `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` の実行（`E1`）。<br/>2. 境界検査コードの実内容照合（`E3`）。 |
| **REQ-07** | `今回実装` | **Windows 単体 AOT 3 バイナリ再ビルド（`mise run build` / `mise run check`）と SDK 除外クリーン `PATH` 検証**<br/>根拠: 既存 3 `.exe` 配布制約 | 1. `mise run build` により `build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe` の 3 AOT バイナリがエラーなく再ビルドされること。<br/>2. `mise run check`（`web:check`、全 10 パッケージ `dart analyze` エラー・警告 0 件、全 10 パッケージ `dart test` 全件通過）が成功すること。<br/>3. `dart` / `mise` 除外クリーン `PATH` 環境で、3 `.exe` の `--help`、`agent_os_daemon.exe` の `stdout` 100% NDJSON 純粋性（`E3-3` 維持）、`acp_cli_client.exe context inspect` ゼロ HTTP 実行、`acp_kanban_app.exe` の `KANBAN_READY` 起動往復がすべて合格すること。 | 1. `mise run build` および `mise run check` の実行（`E1`）。<br/>2. クリーン `PATH` 環境での実バイナリ起動・NDJSON 純粋性観測（`E1`, `E2`）。 |
| **REQ-08** | `今回実装` | **As-Built 文書（`docs/{service_architect,architect,ref_kernel,ref_cli}.md` 等）同期**<br/>根拠: `document-roles.md` current docs 原則 | Step 3 実装完了後の確定仕様（As-Built）に合わせて関連現行文書（`service_architect.md`, `architect.md`, `ref_kernel.md`, `ref_cli.md`）が矛盾なく更新され、10 パッケージ構成・コア 45 syscall・`SystemEventBus`（Plane 3）・`Observer`（`hidden`・ツール 0 件・RPC・CLI 診断・`--disable-service observer`）が明記されていること（未実装の Step 4 は予定として区別）。 | 更新された現行文書と実装コード・CLI 出力・テスト結果との突合確認（`E3`）。 |

---

## 2. 非機能要求・適用制約・維持条件

1. **合意にない新規数値目標の不新設**:
   - 利用者からの速度・メモリ上限・イベントスループット等の新規数値目標要求はないため、仮の性能数値閾値は新設しない。
2. **厳守すべき既存の安全性・アーキテクチャ維持条件**:
   - **Ring 0 (`packages/agent_kernel/`) 差分 0 行** および `E3-1` 純粋性維持。
   - **コア固定 45 syscall**（`kAcpSyscallCatalog` 44 記述子）不変維持。
   - **`JjDriver` 単一ミューテックス直列化（`E3-2`）** 維持。
   - **デーモン `stdout` 100% NDJSON 純粋性（`E3-3`）** 維持（購読者例外ログは `stderr` のみ）。
   - **Web ワークベンチ Pure-Wire・ループバック限定（`E3-4`）** 維持（`agent_workbench` は `agent_wire` のみ依存）。
   - **本番 CLI バックドアゼロ・秘密情報マスク（`E3-5`）** 維持。
   - **Prefix KV キャッシュ単調性**: `observer` 導入によって Segment 0 トークンを 1 トークンも増やさないこと。

---

## 3. 後続ステップ移管・対象外事項

| 項目 | 仕分け | 理由・移管先 |
| :--- | :---: | :--- |
| `Growth` の Ring 1 分離（`packages/agent_growth`）と `BoardLearningHooks` の `SystemEventBus` 購読化 | `後続移管` | **Step 4** のスコープ（[04_ring1_development_steps.md](../plan_20261220_ring1_service_architect/04_ring1_development_steps.md) §5）。 |
| `BackgroundJobScheduler` の汎用ジョブ記述子化 | `後続移管` | **Step 4** のスコープ。 |
| Web Workbench 上の大規模な新規ダッシュボード UI 構築 | `対象外` | まずは RPC・CLI 診断・ステータス出力に絞る（§4.2）。 |
| エージェントのツール呼び出しへの自動介入・書き換え（`ToolAssist`） | `対象外` | 観測が固まった Step 5 以降で扱う（§4.2）。 |
| 別 `.exe` 分割・稼働中ホットマウント／アンマウント | `対象外` | 1-exe Framekernel 原則に基づく。 |

---

## 4. 検証範囲（Verification Scope）と検証対象外

### 4.1 今回の検証対象に含めるもの
- 全 10 パッケージでの `dart analyze`、`web:check`、全単体・結合・E2E テストの通過（`E1`）。
- `git diff cfbaba5 -- packages/agent_kernel/` による Ring 0 差分 0 行確認とコア 45 syscall 不変確認（`E1`, `E3`）。
- `SystemEventBus` の単体検証（JSON 互換・トピック所有権・配信順序・購読者例外隔離・`dispose()` 解除）（`E1`）。
- コア（`AuditLogSink` ラッパー経由の syscall 監査・KV キャッシュ／ページング統計＋`onTurnCompleted`）および `kanban` / `shared_board` 主要イベント配信・永続化互換・`observer` 非マウント回帰（`E1`）。
- `ObserverSystemService` の集計・RPC・`status`・CLI 診断・`--disable-service observer` 着脱・Segment 0 トークン増分 0（`E1`, `E2`）。
- 決定論的 fixture による `direct` vs `discoverable` 比較指標算出確認と `docs/cheatsheet/` 記録（`E1`, `E3`；実 LLM 計測は環境条件付き `E2` / `EX`）。
- `E3-1`〜`E3-7`（10 パッケージ、コア 5 非依存、Ring 1 3 サービス相互 import 0 件、`ObserverSystemService` Manifest 契約）（`E1`, `E3`）。
- `mise run build`（3 `.exe`）＋ `mise run check` ＋ SDK 除外クリーン `PATH` 起動観測＋ As-Built 文書突合（`E1`, `E2`, `E3`）。

### 4.2 今回の検証対象外（Out-of-Scope）
- ローカル Ollama / クラウド LLM API が利用不可・未認証環境における実 LLM 推論テスト（`REQ-05` の `EX` 扱い）。
- 非 Windows OS でのビルド・実行検証。
- 新規の負荷・性能ベンチマーク計測、人間によるブラウザ目視 UI デザイン確認。
