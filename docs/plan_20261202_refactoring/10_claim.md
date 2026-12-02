# 10_claim — 要望・背景・当初の課題と不確実性

## 1. 利用者からの要望（原文）

> `@[docs/plan_20261202_refactoring/refactoring_audit.md] に書かれている Phase1 は実施済みです。残りのリファクタリング Phase2, 3, 4 を実施するためのプランを fm-dev-plan skill を使って full tier でプラン作成してください。実際のコードを見ながら計画してください`

- **対象リポジトリ**: `e:/programming/AI_generative/fm-agent-kernel`
- **基準ソース版**: Git HEAD `d7f0417c54f74dde9152847a9992e303132519c9`（Phase 1 完了コミット `a7366d1` 反映済み）
- **プロセス区分**: `Full`（パッケージ境界再編、Ring 0 ドメイン分離、単一台帳化、God クラス分割、CLI・Web UI・テスト基盤の広範囲変更を伴うため利用者指定により `Full` 適用）

---

## 2. 対象者と背景

- **対象者**: FM Agent OS の開発者・保守者、および同 OS の CLI（`acp_cli_client`）・ACP デーモン（`agent_os_daemon`）・ローカル 3 ペイン統合 Web ワークベンチ（`acp_kanban_app`）を利用するユーザー。
- **背景**:
  - FM Agent OS は Stage 1〜3 およびマルチペルソナ・カンバン統合開発を経て、現在 4 パッケージ（本番 `lib/` 計 **129 ファイル・81,255 物理行**、テスト `test/` 計 **99 ファイル・70,502 物理行**）の規模に成長している。
  - [refactoring_audit.md](refactoring_audit.md) にて洗い出された課題のうち、**Phase 1（`plan_20261202_phase1_bugfix_and_common_foundation`）は既に完了済み**であり、秘密マスクの暗号署名保護整合・ソートキャッシュ化、`AuditLogger` / `StdioMcpTransport` の Future ポイズニング解消、`packages/agent_drivers/lib/src/common/` 8 クラス抽出、`SharedDaemonLauncher` 導入、未使用 `step1_harness.dart` 削除が現行 HEAD に反映されている。
  - 一方で、残る **Phase 2（コアロジック統合＆God クラス分割）・Phase 3（パッケージ境界・台帳アーキテクチャ刷新）・Phase 4（CLI・UI・テスト基盤の近代化）** は未着手であり、仕様乖離を伴う重複配線や 1,500〜4,300 行超の巨大モノリシックファイル、正規表現テスト頼みのパッケージ境界、二重インメモリ DAG 台帳、テストコードの大規模重複が残存している。

---

## 3. 実コード確認に基づく現状の課題（Phase 1 完了後の残課題）

現行ソースコード（HEAD `d7f0417c`）を直接精査した結果、監査レポート作成時点からの変化を含め、以下の課題が現存していることを確認した。

1. **未解消の重複配線・仕様乖離バグ（監査レポート §2 の残項目 #4・#7）**:
   - **#4 Bootstrap / LLM Router / Context 合成の多重実装による乖離**:
     - `RetrospectiveRunner._resolveRouter`（`packages/agent_runtime/lib/src/retrospective_runner.dart`）が、`KernelBootstrap.create` と異なり `modelPolicy.resolveOpenAiCompatBaseUrl()` フォールバックおよび `OllamaDriver` の `keepAlive` 引数を渡し忘れている。
     - `ContextInspectionService.inspectOffline`（`packages/agent_runtime/lib/src/context_inspection_service.dart`）が、Stage 1 における `CapRight.memManage` 付与および Mode A の構造化停止ツールスキーマ条件で `KernelBootstrap` と食い違っており、さらに `KernelBootstrap` 自身も初回構築と `reloadContext` でコンテキスト合成ロジックを重複保持している。
   - **#7 Ollama `/api/show` の二重通信と接続エラーコード不統一**:
     - `OllamaDriver._resolveThinkingCapability` と `ContextWindowResolver._probeOllamaShow` が別々のキャッシュで同一モデルに `POST /api/show` を重複発行している。
     - ネットワーク接続失敗時、他プロバイダドライバ（OpenAI / OpenAI-Compat / Gemini）は `SyscallError(reason: 'PROVIDER_UNREACHABLE')` を返すが、`OllamaDriver` のみ `reason: 'CONNECTION_FAILED'` を返している。
2. **巨大モノリシックファイル（God Classes）と横断重複の残存（Phase 2・4 対象）**:
   - 上位ファイルが依然として極端に大きい（物理行数実測：`acp_server.dart` 4,378 行、`jj_driver.dart` 4,074 行、`board_coordinator.dart` 3,494 行、`isolate_worker_host.dart` 2,509 行、`acp_cli_runner.dart` 2,280 行、`kanban_acp_bridge.dart` 1,992 行、`kernel_bootstrap.dart` 1,987 行、`host_fs_driver.dart` 1,913 行、`process_runner.dart` 1,765 行、`context_pager.dart` 1,713 行、`skill_mutation_driver.dart` 1,679 行、`board_card.dart` 1,658 行、`vfs_namespace.dart` 1,524 行、`gemini_driver.dart` 1,462 行、`kanban_ui_script.dart` 1,436 行）。
   - LLM ドライバ 4 ファイルに `_sendWithCancellation` / `_withStreamCancellation` が完全コピーされ、SSE デコード・応答組み立て・プロバイダエンドポイント解決が分散している。
   - `JjDriver` があるにもかかわらず、`jj_driver.dart` 以外の本番 9 ファイル（`workspace_page_freshness_checker.dart`, `bootstrap_commit_driver.dart`, `growth_revert_driver.dart`, `shared_skill_promoter.dart`, `skill_telemetry_updater.dart`, `actor_session_manager.dart`, `background_job_scheduler.dart`, `board_coordinator.dart`, `retrospective_runner.dart`）が直接 `Process.run` で `jj` CLI を起動している。
   - Syscall 引数検証・`fromJson` マップ読取・ACP JSON-RPC パラメータ検証の手書きボイラープレート、親子 ReAct ループのターン記録、3 箇所の Trajectory アキュムレータが重複している。
3. **直線的 4 パッケージ構造による境界の歪みと二重 DAG 台帳（Phase 3 対象）**:
   - `agent_acp` 内にエンジン非依存の Kanban Workbench（`lib/src/kanban/*`）が同居しているため、正規表現テスト `E3-4` で import 禁止を監視し、`lib/src/wire/*` に `WireSecretRedactor` や `WireJsonRpcPeer` を重複保持せざるを得なくなっている（JSON-RPC 2.0 実装も `wire_json_rpc_peer.dart`, `json_rpc_peer.dart`, `stdio_mcp_client.dart` の 3 重構造）。
   - `agent_kernel ← agent_drivers ← agent_runtime ← agent_acp` の一直線構造のため、`agent_drivers` の永続化ストアやローダーが参照する上位ドメインモデル（`BoardCard`, `StackedTaskNode`, `PersonaManifest`, `ContextSlotInput`, `StopReason`, `ExecutionRoots`, `SessionKey`, `SkillMaturityEvaluator`）が Ring 0（`agent_kernel`）に置かれている。また `AuditLogger` と `IoPayloadCapper` が直接 `dart:io` ファイル追記を持っている。
   - `BoardCoordinator`（`_cards`）と `StackedTaskManager`（`StackedTaskRegistry`）が同一の `jj` ワークスペース DAG を二重にインメモリ保持し、双方向コールバックで同期しており、`BoardCard` も可変フィールドを多数抱えている。
4. **Web UI 生文字列管理とテストスイート重複・Windows フレーク要因（Phase 4 対象）**:
   - Kanban Web UI が Dart 生文字列リテラル（`kanban_ui_script.dart` 1,436 行等）として直書きされており、WebSocket 更新時にも毎回不要な重複 REST/RPC 再取得が走っている。
   - 全 4 パッケージの `test/`（99 ファイル）に共通ハーネス（`test/support/`）がなく、`_initJjRepo`・Fake `LlmDriver`・`_StreamPair` 等が多数コピーされ、`agent_drivers/test` には Windows で `jj` 直後にロック競合しやすいリトライなし `deleteSync(recursive: true)` が残っている。

---

## 4. 当初の仮説と整理すべき不確実性（意思決定ポイント）

- **仮説**:
  - Phase 2（同一パッケージ内のロジック統合・God クラス分割）→ Phase 3（`agent_wire` / `agent_workbench` / ドメイン分離と単一 DAG 台帳化）→ Phase 4（CLI・Web UI アセット生成・`test/support/` 整備）の順で段階的に実施することで、既存の外部動作・プロトコル互換・アーキテクチャ純度（`E3-1`〜`E3-5`）を維持したまま安全に構造刷新できる。
- **不確実性・利用者判断が必要な論点**:
  1. **Ring 0 ドメイン分離のパッケージ構成方針（`B-01`）**: 実コードの import グラフ上、分離対象の全 8 ドメイン要素はいずれも `agent_drivers` から参照されているため、循環依存なしで全要素を Ring 0 から外すには `packages/agent_domain` 新設が必要となる一方、パッケージ数増加を避ける代替案（振る舞いクラスのみ `agent_runtime` 移設等）もあり得る。
  2. **`packages/agent_workbench` 分離時の CLI 起動パス互換（`B-02`）**: AOT 出力 `build/acp_kanban_app.exe` を維持した上で、`dart run packages/agent_acp/bin/acp_kanban_app.dart` の互換シムを `agent_acp` に残す（`agent_acp -> agent_workbench` 依存が発生）か、`packages/agent_workbench/bin/acp_kanban_app.dart` へ完全移設するか。
  3. **レガシー／単一実装 API の扱い（`B-03`）**: 本番未参照だが既存テストから参照されている同期 `ContextPager.prepareFrameForModel`・単一実装サブインターフェース 3 組・未実装 `sys_proc_control` 分岐を、完全削除してテストを更新するか、薄い互換委譲として残すか。
  4. **合格に必須な検証の重さの上限と対象外（`B-04`）**: 全パッケージ `dart analyze` / `dart test`・純度テストに加え、Windows AOT 3 バイナリ再ビルド（`mise run build`）＋クリーン PATH 単体起動検証（`E1`）やローカル実ブラウザ UI 観測（`E2`）を必須ゲートに含めるか。
