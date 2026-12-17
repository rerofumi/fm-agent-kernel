# 40_specification — 全 7 パッケージ内部構造リファクタリング全体統合仕様書

- **プラン**: `docs/plan_20261217_lib_refactoring/`（区分: `Full`） / **基準版**: Git `HEAD` `503ba4c1cba242646ae194ce47cbd29fc98279f6`
- **対象要求**: `REQ-01` 〜 `REQ-10`（全 10 件） / **設計項目**: `[D-1901]` 〜 `[D-1925]`（全 25 件）

---

## 1. アーキテクチャ全体方針とパッケージ依存境界

外部挙動・ワイヤ契約・システムコール契約・永続スキーマ・単体 AOT 3 バイナリを **一切変更せず**、GodClass の単一責務分解、重複制御のパターン集約、拡張ホットスポットの宣言的カタログ化を下位層順の 5 Wave で段階実施する。

```mermaid
flowchart TD
  W["agent_wire (Wave 1: Wire 定数・リーダ)"]
  K["agent_kernel (Wave 1: Quota・Memory・VFS・Gate)"]
  D["agent_domain (Wave 1: BoardCard 6 分割・StateMachine)"]
  DR["agent_drivers (Wave 2: LLM/Model 戦略・Jj/Exec/PageIn/Codec)"]
  RT["agent_runtime (Wave 3-4: Ledger UoW・9 台帳サービス・SyscallCatalog)"]
  ACP["agent_acp (Wave 5: AcpRpcRouter・Syscall 表示カタログ・CliSlashRegistry)"]
  WB["agent_workbench (Wave 5: Bridge 6 分割・KanbanApiRouter / Engine 非依存)"]
  K --> D
  W & K & D --> DR
  W & K & D & DR --> RT
  W & K & D & DR & RT --> ACP
  W --> WB
```

1. **外部契約不変**: ACP v1 `stdio`、全 `_fm_agent_os/*` RPC、全 Syscall JSON スキーマ／エラーコード、`KanbanServer` HTTP/WS・CSRF/CSP、`web/` 10 ファイルと `kanban_ui_assets.dart` の一致、全永続データ（`.agent_os/**`, `card.md`, `shared_boards/**`）、および `<REDACTED>` マスク＋暗号署名保全（`[D-817] §5.3`）を 100% 維持する。
2. **公開 12 バレル＆テスト直接参照 17 `lib/src/` パス互換**: 全 7 パッケージの公開バレル 12 本（7 メインバレル＋`agent_drivers` 5 サブバレル `fs_jj_drivers`, `llm_drivers`, `mcp_drivers`, `skill_drivers`, `web_drivers`）と既存 11 テストファイル・25 import 文が参照する 17 本の `lib/src/` パス（`[D-1925]`）を維持する。パッケージ間 `lib/src/` 参照は 0 件を保つ。
3. **Facade / `export` バレル維持**: 分解対象クラス（`WorkspaceTaskLedger`, `KanbanAcpBridge`, `AcpServer`, 3 大 RPC ハンドラ, `CliSlashCommandHandler`, `CliKanbanAndBoardCommands`, `JjMainlineMergeOps`, `board_card.dart`, `page_types.dart` 等）は公開シグネチャ不変の薄い Facade または再エクスポートバレルとして残し、既存 151 テストファイルを緩和なしで通過させる。

---

## 2. 安定設計 ID マップ（`[D-1901]` 〜 `[D-1925]` 全 25 件）

| 設計ID | 対応REQ | Wave / 対象パッケージ | 適用パターン・設計要約 | 詳細設計正本 |
| :--- | :--- | :--- | :--- | :--- |
| `[D-1901]` | `REQ-01` | Wave 1 / `agent_wire` | `AcpMethods` / `AcpNotifications` / `AcpMetaKeys` 定数と `WireConfigOptionsSnapshot` 3 重解析統合 | `42_spec_wave1_*` §2 |
| `[D-1902]` | `REQ-01` | Wave 1 / `agent_wire` | 例外ファクトリ注入型 `WireJsonParamsReader`（JSON-RPC `-32602` / HTTP 400 `FormatException`） | `42_spec_wave1_*` §2 |
| `[D-1903]` | `REQ-02` | Wave 1 / `agent_kernel` | `quota.dart` 3 次元クォータ記述子 `_QuotaDimensionSpec` による検証・寄付・精算演算集約 | `42_spec_wave1_*` §3 |
| `[D-1904]` | `REQ-02` | Wave 1 / `agent_kernel` | `memory/page_types.dart`（20 型）の単方向 3 分割と `ContextPageDirectoryFormatter` 分離 | `42_spec_wave1_*` §3 |
| `[D-1905]` | `REQ-02` | Wave 1 / `agent_kernel` | `VfsNamespace` 純粋正規化／ACL 分離（単一 `dart:io` 厳守）と `SyscallGate` パイプライン 3 分割 | `42_spec_wave1_*` §3 |
| `[D-1906]` | `REQ-03` | Wave 1 / `agent_domain` | `board_card.dart`（11 型）の `src/board/` 6 分割・`copyWith` 圧縮・`BoardStateMachine` パイプライン化 | `42_spec_wave1_*` §4 |
| `[D-1907]` | `REQ-04` | Wave 2 / `agent_drivers` | `LlmProviderStrategy`（7 プロバイダ戦略）と `ModelFamilyCatalog` / `ModelFamilySpec` 宣言表集約 | `42_spec_wave2_*` §2 |
| `[D-1908]` | `REQ-04` | Wave 2 / `agent_drivers` | `LlmWireJsonCodec` 共通デコーダと `GatewayOpenAiCompatDriver`（OpenRouter/Nous 共通基底） | `42_spec_wave2_*` §2 |
| `[D-1909]` | `REQ-04` | Wave 2 / `agent_drivers` | `LlmChatSyscallExecutor`（単一終端監査）・`GeminiDriver`（キャッシュ分離）・`OpenAiDriver`（SSE 分離） | `42_spec_wave2_*` §2 |
| `[D-1910]` | `REQ-05` | Wave 2 / `agent_drivers` | `JjMainlineMergeOps` 2 分割（`JjMainlineCardIntegrator` / `JjPlanSquashOps`）と `JjCliRunner` 集約 | `42_spec_wave2_*` §3 |
| `[D-1911]` | `REQ-05` | Wave 2 / `agent_drivers` | `SysExecClassifier` ルール分離・`sys_mem_pagein` Strategy 化・スキル／セッション永続化分割 | `42_spec_wave2_*` §3 |
| `[D-1912]` | `REQ-03`, `REQ-05` | Wave 2 / `agent_drivers`, `agent_domain` | `BoardCard.toJson()` と `BoardCardMarkdownCodec` の `BoardCardFrontmatterSchema` 自動同期＆網羅検証 | `42_spec_wave2_*` §3 |
| `[D-1913]` | `REQ-06` | Wave 3 / `agent_runtime` | `LedgerStateStore` と `LedgerTransaction`（Unit of Work：永続化先行・ロック解放後 FIFO 配信） | `42_spec_wave3_4_*` §2 |
| `[D-1914]` | `REQ-06` | Wave 3 / `agent_runtime` | `WorkspaceTaskLedger` 9 責務サービス分解・`CardMutationValidator` 共通化・全公開メンバ Facade | `42_spec_wave3_4_*` §2 |
| `[D-1915]` | `REQ-06` | Wave 3 / `agent_runtime` | `PersonaDirectoryRouter` 分離（依存逆転解消）、`BoardTransitionSubscriber`、`AuditedApprovalExecutor`、`BoardEventBusRunner` 分割 | `42_spec_wave3_4_*` §2 |
| `[D-1916]` | `REQ-07` | Wave 4 / `agent_runtime` | `SyscallCatalog`（権限・スキーマ・露出フィルタ・PassGate 一元導出）と `SyscallAccessGuard` 合成 | `42_spec_wave3_4_*` §3 |
| `[D-1917]` | `REQ-07` | Wave 4 / `agent_runtime` | `KernelBootstrapConfig.deriveChildSession` と `WorkspaceScopedRegistry<T>` / `DrainableAsyncQueue` | `42_spec_wave3_4_*` §3 |
| `[D-1918]` | `REQ-07` | Wave 4 / `agent_runtime` | `ActorSessionManager`（SnapshotMapper / Rebind 分離）と `GroupChatOrchestrator` 共通ターンテンプレート | `42_spec_wave3_4_*` §3 |
| `[D-1919]` | `REQ-07` | Wave 4 / `agent_runtime` | `KernelBootstrap`・`IsolateWorkerHost`・`SupervisedTaskRunner`・`BackgroundJobScheduler`・`RetrospectiveRunner`・`ProcessRunner` 分解 | `42_spec_wave3_4_*` §3 |
| `[D-1920]` | `REQ-08` | Wave 5 / `agent_acp` | `AcpServer` 4 モジュール分離・役割別 Host IF・自己登録 `AcpRpcRouter`・`AcpSyscallObserverHook` 統合 | `42_spec_wave5_*` §2 |
| `[D-1921]` | `REQ-08` | Wave 5 / `agent_acp` | Session / Board / ContextGrowth RPC 分割と `AcpEventMapper` の `AcpSyscallDescriptor` カタログ化 | `42_spec_wave5_*` §2 |
| `[D-1922]` | `REQ-08` | Wave 5 / `agent_acp` | CLI `CliSlashRegistry`（ヘルプ＆Bot 制約導出）・`CliArgsCursor`・`CliTurnExecutor` とコマンド分割 | `42_spec_wave5_*` §2 |
| `[D-1923]` | `REQ-09` | Wave 5 / `agent_workbench` | `KanbanAcpBridge` の `part` 廃止と `BridgeTransportState` コンポジション 6 コンポーネント分解 | `42_spec_wave5_*` §3 |
| `[D-1924]` | `REQ-09` | Wave 5 / `agent_workbench` | `KanbanServer` 全 50 ルートの `KanbanApiRouter`・`WireJsonParamsReader`・`KanbanRpcErrorStatusMapper` | `42_spec_wave5_*` §3 |
| `[D-1925]` | `REQ-10` | Wave 1〜5 横断 | 公開 12 バレル＆17 `lib/src/` パス互換表、段階検証・AOT 3 `.exe` 再ビルドゲート、`docs/architect.md` 同期 | `42_spec_wave5_*` §4 |

---

## 3. 横断アーキテクチャ不変契約（単一正本要約）

### 3.1 単方向ロック階層と永続化・通知境界
逆順ロック取得およびロック保持中の外部待機（人間承認・LLM 推論）を厳禁とし、単方向階層を厳守する。
- **`Level 0`（ロック外）**: LLM 推論、`ApprovalGate.evaluate` 承認待機、`BoardEvent` / `TeamEvent` / チャット通知配信、`BoardTransitionSubscriber` 実行。
- **`Level 1`（`LedgerStateStore._cardMutex`）**: 台帳カード DAG 操作、`BoardCardStore.save` / `delete`、インメモリ `_cards` / `_childrenByParent` 更新。
- **`Level 2`（`JjDriver._mutex` / `JjRepositoryLockRegistry`）**: 同一 `.jj/repo` 単位の VCS 排他操作。
- **`Level 3`（`JjCliRunner`）**: ロック非保持の `jj` サブプロセス単発実行。
- **Persistence-Before-Swap & Post-Unlock Notification**: `LedgerTransaction` は `store.save` / `delete` 成功後にのみインメモリ状態を更新し、`_cardMutex` 解放後に蓄積イベント・遷移フックを FIFO 発火する（再入デッドロックゼロ）。

### 3.2 Stage 3 純粋性・セキュリティ静的検査ガード（`E3-1`〜`E3-5`）
- **`E3-1`**: 基盤 3 パッケージは上位依存・禁止外部パッケージ・`dart:ffi`・`HttpClient`・`HttpServer`・標準出力参照 0 件。`agent_kernel/lib/` で `import 'dart:io'` が許されるのは **`lib/src/vfs_namespace.dart` 1 ファイルのみ**（`vfs/*.dart` は `caseInsensitive` 引数の純 Dart）。`agent_domain/lib/` は `dart:io` 0 件。
- **`E3-2`**: `child_isolate_bootstrap.dart` と `sub_agent_worker.dart` は同パスでコメント含め `JjDriver` / `jj_driver` 0 件。`jj_driver.dart` は単一 `final AsyncMutex _mutex` 宣言を維持。
- **`E3-3`**: `agent_acp/lib/src/cli/**`、`json_rpc_peer.dart`、`bin/agent_os_daemon.dart` 初期化渡し以外の全 `lib/` で直接 `stdout` 参照 0 件（CLI 分割ファイルは必ず `lib/src/cli/` 配下に配置）。
- **`E3-4`**: `agent_workbench` はエンジン／ACP 依存 0 件、`kanban_ui_*` ファイルは `kanban_ui_assets.dart` 1 本のみ、`kanban_server.dart` は `InternetAddress.loopbackIPv4` を直接保持し禁止ワイルドカード IP 表現 0 件。`reasoning_effort_wire.dart` は `package:` import 0 件・`stdout` 0 件。
- **`E3-5`**: `agent_acp/lib/src/cli/` に必須 4 ファイル（`acp_cli_runner.dart`, `cli_slash_commands.dart`, `cli_session_renderer.dart`, `cli_permission_and_stdin.dart`）を維持。本番 3 `bin/*.dart`・`cli/**`・`agent_workbench/lib/src/**`（コメント含む）に SSRF 緩和・クラッシュ／フォールト注入を表す禁止バックドア語を記述しない。

### 3.3 失敗時・キャンセル時・状態失効時の共通原則
1. **保存失敗非汚染・VCS ロールバック**: `store.save` 失敗時はメモリ無変更＆イベント 0 件。本線統合競合・Plan Squash 途中失敗時は `opRestore(preOpId)` で本線 `@` を無傷復元し、競合はカード側ワークスペースのみに隔離する。
2. **承認前ロック非保持＋承認後 Stale 再検証**: `AuditedApprovalExecutor` はロック外で承認待機し、承認通過後に台帳状態を再検証してドリフト時は `ECONFLICT: PLAN_SQUASH_STALE_STATE` で中断する。
3. **退避セッション自動再結線**: アイドル退避済み `sessionId` 着信時は JSONL からカウンタ・`PageTable` を復元し、`AcpEventMapper` / `AcpApprovalHandler` を自動再結線する。
4. **LLM 1 回フォールバックと単一終端監査**: Gemini 明示キャッシュ 404/400 時と OpenAI 暗号化推論 400 時は各 1 回限りフォールバック再送し、`LlmChatSyscallExecutor` は `try/finally` で Case A ロールバックと単一終端 `LlmIoAuditRecord` 出力を保証する。
5. **旧 AOT `.exe` 失効更新**: CLI / Workbench は `build/agent_os_daemon.exe` を優先起動するため、最終受け入れ検証前に必ず `mise run build` で 3 `.exe` を再生成して旧バイナリを失効更新する。

---

## 4. 適用デザインパターンと 4 大拡張ホットスポット解消サマリ

| 拡張ホットスポット | Before（現状） | After（適用パターン・変更集約先） |
| :--- | :--- | :--- |
| **1. 新規 Syscall 追加** | 6〜7 ファイル（スキーマ、権限表、PCB 露出フィルタ、Bootstrap、PassGate、`AcpEventMapper` 3 `switch`）を個別修正 | **Descriptor Registry + Guard Composition**: `SyscallCatalog`（`[D-1916]`）＋`SyscallAccessGuard` と `kAcpSyscallCatalog`（`[D-1921]`）の 2 カタログ登録から自動導出 |
| **2. 新規 LLM プロバイダ／モデル追加** | 最大 9 ファイルの `switch (provider)`・プレフィックス表・7 個の `*BaseUrl` リレーを修正 | **Strategy + Declarative Spec Table**: `LlmProviderStrategy` / `ModelFamilyCatalog`（`[D-1907]`）と `GatewayOpenAiCompatDriver`（`[D-1908]`）へ局所化 |
| **3. 新規 RPC / CLI / HTTP ルート追加** | `AcpServer` 55 分岐 `switch`、Bridge `part`、`KanbanServer` 40 分岐 `switch`、CLI 210 行 `if-else` を編集 | **Self-Registering Router + Command Spec**: `AcpMethods`（`[D-1901]`）＋`AcpRpcRouter`（`[D-1920]`）、`CliSlashRegistry`（`[D-1922]`）、`KanbanApiRouter`（`[D-1924]`） |
| **4. `BoardCard` 項目追加・台帳更新** | 20 `clear*` 付き `copyWith`＋`BoardCardMarkdownCodec` 手書き出力＋台帳 30 箇所の手書き保存／ロック後通知 | **Unit of Work + Schema Sync + Facade**: `BoardCardFrontmatterSchema`（`[D-1912]`）、`LedgerTransaction`（`[D-1913]`）、9 サービス＋`CardMutationValidator`（`[D-1914]`） |

---

## 5. 段階的確認方針と分割詳細設計書（`42_spec_*.md`）案内マップ

### 5.1 検証ゲート（`30_requirement.md` §3 準拠）
- **各 Wave 節目（`E1`）**: `mise run analyze` → `mise run web:check` → `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "Stage 3 E3"` → `mise run test`（新規単体テスト＋既存 151 テスト緩和なし pass）。
- **最終統合・AOT 検証（`E1` + `E3`）**: `mise run check` → **`mise run build`**（AOT 3 `.exe` 再生成） → `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（クリーン `PATH` 単体起動・NDJSON 純度・秘密マスク検証）＋公開 12 バレル／17 `lib/src/` パス差分照合（`E3`）。対象外: 外部ライブ LLM（`E2`）、実ブラウザ操作（`E2`）、性能計測（`E4`）。

### 5.2 分割詳細設計書インデックス
1. `42_spec_wave1_foundation_wire_kernel_domain.md`（`REQ-01`〜`REQ-03` / `[D-1901]`〜`[D-1906]`）: `agent_wire` / `agent_kernel` / `agent_domain` 詳細設計。
2. `42_spec_wave2_drivers_catalogs_and_splits.md`（`REQ-03`〜`REQ-05` / `[D-1907]`〜`[D-1912]`）: `agent_drivers` LLM カタログ・非 LLM 分割・`card.md` 同期詳細設計。
3. `42_spec_wave3_4_runtime_ledger_and_catalog.md`（`REQ-06`〜`REQ-07` / `[D-1913]`〜`[D-1919]`）: `agent_runtime` 台帳 UoW 解体・`SyscallCatalog`・実行系分解詳細設計。
4. `42_spec_wave5_acp_cli_and_workbench.md`（`REQ-08`〜`REQ-10` / `[D-1920]`〜`[D-1925]`）: `agent_acp` / `agent_workbench` 整理・横断互換マトリクス詳細設計。
