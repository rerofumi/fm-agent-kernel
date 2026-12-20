# 10. 当初の要望・背景・課題（10_claim.md）

- **プラン**: `docs/plan_20261220_ring1_shared_board/`
- **プロセス区分**: `Full`（新規ワークスペースパッケージ `packages/agent_shared_board` 追加、コア syscall 体系 48 → 45 変更、`SystemServiceHost` 契約分割、CLI 起動プロファイル導入を伴うため）
- **参照ロードマップ**: [04_ring1_development_steps.md](../plan_20261220_ring1_service_architect/04_ring1_development_steps.md) §1, §3（Step 2）
- **基準ソース版**: Git `HEAD` `a8cc6e4`（Step 1 完了時点）

---

## 1. 背景と当初の要望

### 1.1 利用者の依頼内容

Step 1（`docs/plan_20261220_ring1_service_ipc/`）において、Ring 0 の汎用 Service Call IPC 基盤（`sys_service_list`, `sys_service_describe`, `sys_service_call`）、単一ソースの `ServiceManifest` / `ServiceRegistry`、`ToolCallNormalizer`、3 段階 Exposure Tier、および最初の本番サービス `packages/agent_kanban` の完全移行が完了した。

本プラン（**Step 2**）では、`SharedBoard`（共有 Markdown ボード機能）をコア層から新設の Ring 1 サービスパッケージ `packages/agent_shared_board` へ切り出し、以下を達成することを目的とする。

1. **`packages/agent_kanban` を参照パターンとした Ring 1 サービス切り出しの確立**:
   - Step 1 の `agent_kanban` を手本として 2 つ目の本番サービス（`shared_board`）を同じ手順で切り出し、**「Ring 1 サービスモジュールの開発・切り出し工程が一巡して確立された状態」** にする。
2. **Ring 0 無変更での本番サービス追加の実証**:
   - `packages/agent_kernel/` を **1 行も変更せず** に、`SharedBoard` をコアから完全分離できることを実証する。
   - `agent_runtime` のコア `SyscallCatalog` から `sys_shared_board_*` 3 種を撤去し、コア固定 syscall 数を **48 → 45** に確定させる。
3. **2 本番サービスの実態に基づくホスト契約・CLI 運用・境界検査の整備**:
   - 重量級の `agent_kanban` と軽量級の `agent_shared_board` の 2 実例を見比べ、`SystemServiceHost` を役割別の狭小ファサードへ分割する。
   - `--profile <full|coding|core>` および `--enable-service <id>` / `--disable-service <id>` による 1-exe マルチサービス CLI 運用を導入し、4 構成マトリクスで動作を検証する。
   - `acp_cli_client context inspect` にサービス別の Segment 0 推定トークン消費量表示を追加する。
   - `E3-6` 自動検査を「コア 5 パッケージ → 全 Ring 1 パッケージ非依存」かつ「Ring 1 パッケージ同士の相互 import ゼロ」へ拡張する。

---

## 2. 対象者・利用場面

| 対象者 | 主な利用場面 |
| :--- | :--- |
| **FM Agent OS 開発者** | 新規 Ring 1 サービスを追加・切り出す際に、確立された `kanban` / `shared_board` の手順と `E3-6` ガードレールに従って安全に開発する。 |
| **CLI / Web ワークベンチ利用者** | 単一 `agent_os_daemon.exe` のまま、`--profile` や `--enable-service` / `--disable-service` で必要なサービスだけを有効化して運用し、`context inspect` でサービス別トークン消費量を把握する。 |
| **Ring 2 エージェント（Bot Mode / Group Chat）** | 従来どおり共有 Markdown ボードの参照・作成・追記・置換・クリアを正規ツール `shared_board_list` / `shared_board_read` / `shared_board_write`（および互換 `legacyAliases`）で安全に行う。 |

---

## 3. 当初の課題と不確実性（現行コード調査で判明した事実）

### 3.1 現行コードで確認済みの事実（基準 `a8cc6e4`）

1. **`packages/agent_kernel/` に `shared_board` 実装コードは存在しない**:
   - `packages/agent_kernel/lib/` 内にあるのは `syscall_contracts.dart` のドキュメントコメント例（`'svc:shared_board'`）のみで、テスト `resource_scope_capability_isolation_test.dart` のダミースコープ文字列を含め、Ring 0 のコード変更 **0 行** で完遂できる前提が成立している。
2. **`SharedBoard` 関連コードはコア 4 パッケージに分散している**:
   - `agent_domain`: `lib/src/shared_board_document.dart`
   - `agent_drivers`: `lib/src/shared_board/shared_board_store.dart`
   - `agent_runtime`: `lib/src/shared_board/{shared_board_coordinator,shared_board_syscalls}.dart`、`syscall_catalog.dart`（3 件登録・計 48 件）、`session_context_compiler.dart`（`'/workspace/shared_boards'` 保護と `defaultSharedBoardCapHandle`）、`bootstrap_config.dart`、`kernel_bootstrap.dart`、`actor_session_manager.dart`、`prompts/agent_prompts.dart`（グループチャットプロンプト内の `` `sys_shared_board_*` `` 直書き）
   - `agent_acp`: `acp_syscall_catalog.dart`（3 件登録・計 47 件）、`server/shared_board_rpc_handlers.dart`（5 RPC）、`acp_runtime_container.dart`、`acp_host_interfaces.dart`、`acp_workspace_scope_state.dart`、`acp_server.dart`、`server/workspace_rpc_handlers.dart`
   - なお `agent_wire`（`AcpMethods.sharedBoard*` 5 種・`AcpNotifications.sharedBoardEvent`）および Pure-Wire `agent_workbench` は通信定数・UI クライアントでありそのまま互換維持する。
3. **`SystemServiceHost` の過剰な露出**:
   - 現行 `packages/agent_runtime/lib/src/services/system_service.dart` の `SystemServiceHost` は単一インターフェースに `actorManager`, `jobScheduler`, `repoLockRegistry`, `providerQueue`, `modelCatalogService`, `personaInspectionService`, `processSignalDispatcher` 等を一括公開しており、軽量な `agent_shared_board` にとって不要な内部特権が丸見えになっている。
4. **CLI 起動フラグと診断出力の現状**:
   - `packages/agent_acp/bin/agent_os_daemon.dart` は `--no-kanban` フラグのみを持ち、`--profile` / `--enable-service` / `--disable-service` は未実装。
   - `ServiceRegistry.buildMountedServicesReport()` および `ContextInspectFormatter` はサービス別 Tier 内訳・権限を出力しているが、**サービス別の Segment 0 推定トークン消費量**は未出力。
5. **自動ガードレールの現状**:
   - `pubspec.yaml` と `mise.toml` は 8 パッケージ構成。
   - `stage3_architecture_and_purity_test.dart` の `E3-6` は `agent_kanban` の非依存検査のみ。

### 3.2 留意すべき制約・境界

- **`SystemEventBus`（Plane 3）は Step 3 のスコープ**:
  - `03_ring1_inprocess_design_and_operations.md` §5.2 の `ServiceHostCore` 例には `eventBus` が記載されているが、`04_ring1_development_steps.md` §3.2 により `SystemEventBus` は Step 3 の対象であるため、Step 2 の `ServiceHostCore` には含めない（将来の Step 3 で追加する）。
- **単一 daemon 内直列化の前提維持**:
  - `docs/cheatsheet/shared_board_cli_ops.md` に記録されたとおり、`SharedBoardCoordinator._boardMutex` は単一 `agent_os_daemon` プロセス内直列化であり、複数 daemon プロセス間ファイルロックや認証ベース `actorId` は Step 2 の対象外（既存仕様をそのまま維持）。
- **Step 1 で確立した 1-exe 構成の厳守**:
  - 別 `.exe` 分割は行わず、9 パッケージを `build/agent_os_daemon.exe`・`build/acp_cli_client.exe`・`build/acp_kanban_app.exe` の 3 `.exe` へ AOT コンパイルする。

---

## 4. 未決事項・仮説

- 現時点で利用者の製品判断待ち（B）に該当するブロッカーはない。
- `workspace_switch` 時の `SharedBoardCoordinator` 再束縛や、`agent_prompts.dart` 内の `` `sys_shared_board_*` `` 案内を `ServiceSessionContribution.extraGroupChatActionHints` へ寄せる具体的な配線方法、および狭小ファサード分割の正確な型階層は、次工程の `fm-dev-architect`（`40_specification.md`）で設計確定する。
