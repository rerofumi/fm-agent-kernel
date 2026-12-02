# 42_spec_phase3_packages_and_ledger — Phase 3 詳細設計（パッケージ物理分離・Ring 0 純粋化・単一 DAG 台帳）

- 親仕様書: [40_specification.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/40_specification.md)
- 対象要求: `REQ-06` 〜 `REQ-08`（確定合意 `B-01`, `B-02` 含む）
- 定義する設計ID: `[D-1316]` 〜 `[D-1323]`

---

## 1. `REQ-06`: `packages/agent_wire` 通信・純粋ユーティリティ基盤の創設

D-1316: `packages/agent_wire` 創設と単一 NDJSON JSON-RPC 2.0 チャネル/ピアへの 3 実装統合
- **対応 REQ**: `REQ-06`
- **新規パッケージ構成**:
  - `packages/agent_wire/pubspec.yaml`（`dependencies: path: ^1.9.0` のみ。`agent_*` への依存ゼロ）
  - `packages/agent_wire/lib/agent_wire.dart`（公開バレル）
  - `packages/agent_wire/lib/src/`:
    - `wire_async_mutex.dart`（ポイズン安全な FIFO 非再入 `WireAsyncMutex`。`agent_drivers` の `AsyncMutex` からも委譲または `typedef` 共有可能）
    - `json_rpc_peer.dart`（単一 NDJSON JSON-RPC 2.0 双方向ピア `JsonRpcPeer`、エラー型 `JsonRpcException`、`JsonRpcPeerClosedException`、`JsonRpcErrorCodes`、互換 `typedef WireJsonRpcPeer = JsonRpcPeer`）
- **単一 `JsonRpcPeer` の共通機能契約**:
  1. **NDJSON フレーミング＆BOM 除去**: 入力は `Utf8Decoder(allowMalformed: true)` → `LineSplitter`、先頭行の UTF-8 BOM（`\uFEFF`）自動除去、空行無視。出力は `SecretRedactor` 適用（有効化時）後に `jsonEncode` + `\n` で厳密 1 行出力し、内部に **`stdout` 直接参照を一切持たない**（`E3-3` 遵守、呼び出し元が `StreamSink<List<int>>` または行ライター関数を注入）。
  2. **書き込み直列化とポイズン安全性（Phase 1 `[D-1203]` 維持）**: `WireAsyncMutex` により複数並行応答・通知・リクエスト送信のフレーム混線を防ぎ、`flush` 連動やカスタム `writeLineOverride`（故障注入テスト用）をサポートする。1 回の書込失敗が起きても内部ミューテックスが永久ロック・Rejected 化しない。
  3. **ID 採番戦略（`JsonRpcIdStrategy`）**:
     - `JsonRpcIdStrategy.prefixedString('rpc_')`（ACP Server/CLI・Kanban Bridge 互換: `'rpc_1'`, `'rpc_2'`, ...）
     - `JsonRpcIdStrategy.sequentialInt()`（MCP `stdio` 互換: `1`, `2`, ...）
  4. **タイムアウト・キャンセル・切断時一括失敗**:
     - `sendRequest(method, {params, Duration? timeout, Future<void>? onCancel, bool Function()? isCancelled, FutureOr<void> Function(Object id)? onCancelledNotify})` を提供。
     - 入力 EOF・ストリームエラー・`close()` 時は保留中の全 `Completer` を即座に `JsonRpcPeerClosedException` で一括失敗させ、デッドロックを防止する。
- **3 利用箇所の適応方法**:
  1. **`packages/agent_acp`（`AcpServer`, `AcpCliRunner`）**: 旧 `lib/src/wire/wire_json_rpc_peer.dart` と `lib/src/json_rpc_peer.dart` の二重アダプタを撤廃し、`agent_wire` の `JsonRpcPeer` を直接利用する（`CancellationToken` 連携用の軽量拡張メソッド `sendRequestWithToken` のみ提供）。
  2. **`packages/agent_workbench`（`KanbanAcpBridge`）**: `package:agent_wire/agent_wire.dart` の `JsonRpcPeer` を直接利用する。
  3. **`packages/agent_drivers`（`StdioMcpTransport`）**: 独自の `_pendingRequests` / `_nextRequestId` / `_handleStdoutLine` / `_stdinWriteMutex` を撤去し、`JsonRpcPeer(idStrategy: JsonRpcIdStrategy.sequentialInt(), redactOutgoing: false, ...)` に委譲する（MCP `notifications/cancelled` 送出は `onCancelledNotify` フックで維持し、Win32 Job Object 隔離・環境変数サニタイズ・`stderr` 100 行リングバッファ・`McpTransportException` 変換のみを `StdioMcpTransport` に残す）。

D-1317: `SecretRedactor`・`CommandSplitter`・`McpServerSpec`・`ReasoningEffort` 定数・`SharedDaemonLauncher` 共有化
- **対応 REQ**: `REQ-06`
- **配置先（`packages/agent_wire/lib/src/`）**:
  1. **`secret_redactor.dart`**:
     - `agent_kernel/lib/src/audit_logger.dart` の `SecretRedactor` と `agent_acp/lib/src/wire/wire_redactor.dart` の `WireSecretRedactor` を **単一クラス `SecretRedactor`** に統合する（互換 `typedef WireRedactor = SecretRedactor; typedef WireSecretRedactor = SecretRedactor;`）。
     - Phase 1 `[D-1201]` で確立した「`_sortedSecretsCache` 遅延ソートキャッシュ（新規登録時のみ失効）」と「`[D-817] §5.3` 暗号署名・暗号化思考ブロブ（`signature`, `thoughtSignature`, `thought_signature`, `encrypted_content`, および `type == 'reasoning.encrypted'` 内 `data`）のバイト単位非破壊保護」を唯一の実装として保持する。
  2. **`command_splitter.dart`**: `splitWireCommandArgs`（Windows バックスラッシュ保持・`\"` エスケープ整合）と `parseWireMcpServerSpec` を提供。
  3. **`mcp_server_spec.dart`**: `WireMcpServerSpec` と `agent_kernel` の `McpServerSpec` / `McpEnvVar` を単一の不変モデル `McpServerSpec` / `McpEnvVar` に統合する（`toWireJson()` は ACP `'type': 'stdio'` 形式、`toJson({bool redactEnvValues = true})` は監査向け `<REDACTED>` マスク形式の両方を備える）。
  4. **`reasoning_effort_wire.dart`**: `wireReasoningEffortLevels`（7 段階順序リスト）、`wireReasoningEffortAllowedTokens`（`default` + 7 段階）、検証・正規化関数を一元定義し、`agent_kernel` の `ReasoningEffort` enum もこの定数表を参照する。
  5. **`shared_daemon_launcher.dart`**:
     - `[D-915]`・Phase 1 `[D-1211]` の解決優先順（①明示 `--daemon` は不在時 fail-closed `null`、②Dart VM 時は `devScript -> buildExe -> siblingExe`、③単体 AOT `.exe` 時は `siblingExe -> buildExe`）を維持する。
     - **パッケージ移動対応の探索強化**: `packages/agent_workbench/bin/acp_kanban_app.dart` やサブディレクトリをカレントとして実行された場合でも確実に解決できるよう、`currentDir` と `Platform.script` の双方から最大 6 階層親ディレクトリへ遡及走査し、`<ancestor>/packages/agent_acp/bin/agent_os_daemon.dart`（開発スクリプト）および `<ancestor>/build/agent_os_daemon.exe`（ビルド済みバイナリ）の両方を解決する。

---

## 2. `REQ-07`: `packages/agent_workbench` の独立パッケージ化（`B-02`）

D-1318: `packages/agent_workbench` 分離と `bin/acp_kanban_app.dart` 完全移設（`B-02`）
- **対応 REQ**: `REQ-07`（確定合意 `B-02`）
- **パッケージ構成と移設対応**:
  - `packages/agent_workbench/pubspec.yaml`: `dependencies` は `agent_wire: ^0.1.0`, `args: ^2.5.0`, `path: ^1.9.0` のみ（`agent_kernel` / `agent_domain` / `agent_drivers` / `agent_runtime` / `agent_acp` への依存は `dependencies`・`dev_dependencies` ともに **0 件**）。
  - 移設ファイル:
    - `packages/agent_acp/bin/acp_kanban_app.dart` → `packages/agent_workbench/bin/acp_kanban_app.dart`（**旧 `packages/agent_acp/bin/acp_kanban_app.dart` はシムを残さず完全削除**し、`agent_acp -> agent_workbench` 依存も作らない）。
    - `packages/agent_acp/lib/src/kanban/{kanban_acp_bridge,kanban_cli_runner,kanban_csrf,kanban_server,kanban_ui_assets,kanban_ui_script,kanban_ui_styles}.dart` → `packages/agent_workbench/lib/src/...` および公開バレル `packages/agent_workbench/lib/agent_workbench.dart`。
    - 全 5 本の Kanban テストファイル（`kanban_unit_and_security_test.dart`, `kanban_workbench_ui_test.dart`, `kanban_workbench_server_test.dart`, `kanban_daemon_e2e_test.dart`, `kanban_bot_workbench_e2e_test.dart` — いずれも実コード上エンジン Dart import 0 件であることを確認済み）を `packages/agent_workbench/test/` へ移設し、`_resolvePackageRoot()` / `_resolveRepoRoot()` の探索基準を `packages/agent_workbench` / ルート `pubspec.yaml` に更新する。
  - `mise.toml` 更新: `[tasks."build:kanban"]` のコンパイル元を `dart compile exe packages/agent_workbench/bin/acp_kanban_app.dart -o build/acp_kanban_app.exe` に更新する（出力成果物 `build/acp_kanban_app.exe` と全 CLI フラグは不変）。

D-1319: `agent_acp` 非依存化に伴う `E3-4` 純粋性検査の静的走査・実行時テスト二段構成
- **対応 REQ**: `REQ-07`（確定合意 `B-02`）
- **課題と解決構造**:
  - 現行 `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` L6 は `import 'package:agent_acp/src/kanban/kanban_ui_assets.dart';` により `kanbanIndexHtml` 定数を直接参照しているが、`B-02` により `agent_acp` は `agent_workbench` に依存しないため Dart import を行えない。
  - そこで `E3-4` 検証を以下の **二段構成（漏れゼロ・逆依存ゼロ）** に再設計する:
    1. **ワークスペース横断・静的アーキテクチャ検査（`packages/agent_acp/test/stage3_architecture_and_purity_test.dart`）**:
       - `kanban_ui_assets.dart` の Dart import を削除し、ファイルシステム経由で `<repoRoot>/packages/agent_workbench/` を直接検査する。
       - (a) `packages/agent_workbench/pubspec.yaml` の `dependencies` / `dev_dependencies` に `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`, `agent_acp` が含まれないこと。
       - (b) `packages/agent_workbench/bin/acp_kanban_app.dart` および `packages/agent_workbench/lib/**` の全推移的 Dart import グラフにエンジンパッケージ import が 0 件であり、`packages/agent_acp/bin/acp_kanban_app.dart` が存在しないこと。
       - (c) `packages/agent_workbench/lib/**`（および Phase 4 後の `web/**`）の全 UI ソース文字列に外部 `https?://` URL が 0 件であり、HTTP バインドが `InternetAddress.loopbackIPv4` のみであること。
    2. **パッケージ内・実行時アセット純度検査（`packages/agent_workbench/test/kanban_workbench_ui_test.dart`）**:
       - `package:agent_workbench` 内部から `kanbanIndexHtml`（レンダリング済み HTML 文字列）および実 HTTP `GET /` 応答を直接検査し、`RegExp(r'https?://', caseSensitive: false)` マッチ 0 件、CSP ヘッダ付与、インラインイベント属性ゼロ、CSRF トークン注入を実行時検証する。

---

## 3. `REQ-08`: `packages/agent_domain` 分離・Ring 0 I/O 排除・単一ワークスペース DAG 台帳

D-1320: `packages/agent_domain` 創設と上位ドメイン 8 要素の Ring 0 からの分離（`B-01`）
- **対応 REQ**: `REQ-08`（確定合意 `B-01`）
- **`packages/agent_domain` へ移設する全 8 要素**:
  1. `board_card.dart`（`BoardCard`, `BoardCardState`, `BoardStateMachine`, `CardBudget`, `PendingInputPrompt`, `BoardDiscussionEntry` 等）
  2. `stacked_task.dart`（`StackedTaskNode`, `StackedTaskState`, `StackedTaskRegistry`）
  3. `persona_manifest.dart`（`PersonaManifest` 等の純粋ペルソナ定義マニフェスト型。なお `ModelResolver` / `ReasoningEffortResolver` は Phase 2 `[D-1301]` で分離した `packages/agent_runtime/lib/src/model_resolver.dart` に留まり、`package:agent_runtime/agent_runtime.dart` の export 互換を維持する）
  4. `context_assembler.dart`（6 スロット `ContextAssembler`, `ContextSlotInput`, `AssembledSystemContext`）
  5. `stop_reason.dart`（`StopReason`, `InputRequestSpec`, `BlockReportSpec`）
  6. `execution_roots.dart`（`ExecutionRoots`, `SessionRunPhase`）
  7. `session_key.dart`（`SessionKey` のみ。なお `execution_priority.dart` の `ExecutionPriority` は `pcb.dart` および `syscall_gate.dart` が直接参照するため `agent_kernel` に残す）
  8. `skill_maturity_evaluator.dart`（`skill_registry.dart` から分離する **`SkillMaturityEvaluator` のみ**）
- **`skill_registry.dart` の厳密な分割境界（実コード全参照照合済み）**:
  - **Ring 0 `packages/agent_kernel/lib/src/skill_registry.dart` に残す型**: `SkillMaturity`, `SkillScope`, `SkillTelemetryStats`, `SkillManifest`, `SkillLoadSkip`, `SkillRegistry`。理由: Ring 0 の `VfsNamespace`（`/skills` マウント解決）および `CSpace` 必須 Capability フィルタ（`listAccessibleBy` / `resolveAccessibleBy`）がこれらを直接参照するため。
  - **`packages/agent_domain/lib/src/skill_maturity_evaluator.dart` へ移す型**: `SkillMaturityEvaluator`（`tentative <-> verified` 昇格・降格閾値ポリシークラス；本番参照は `agent_drivers/.../skill_telemetry_updater.dart` のみ、テスト参照は `phase1_to_3_kernel_contracts_test.dart` のみ）。
- **逆依存禁止と import 更新規則**:
  - `agent_kernel` は `agent_domain` に**絶対に依存せず、re-export も行わない**。
  - `agent_drivers`, `agent_runtime`, `agent_acp` は `pubspec.yaml` に `agent_domain: ^0.1.0` を追加し、各公開バレルから `export 'package:agent_domain/agent_domain.dart';` を行う。
  - 旧 `packages/agent_kernel/test/` 内のドメイン専用単体テスト（`board_state_machine` / `context_assembler` / `persona_manifest` / `SkillMaturityEvaluator` 等）は `packages/agent_domain/test/` へ移設する。

D-1321: `AuditLogSink`・`PayloadSpillBackend` 抽象化による Ring 0 ホストファイル I/O 排除
- **対応 REQ**: `REQ-08`
- **変更対象ファイル**:
  - `packages/agent_kernel/lib/src/audit_logger.dart`: `dart:io` import を完全削除。抽象インターフェース `abstract interface class AuditLogSink { Future<void> appendRecord({required String sessionId, required String fileName, required String encodedJsonLine}); Future<void> flush(); }` と、テスト・ヘッドレス既定用の `InMemoryAuditLogSink` / `NoopAuditLogSink` を定義。`AuditLogger` は連番採番・`SecretRedactor` 適用・JSON シリアライズ・ポイズン安全な直列化キューのみを担い、書込先を `AuditLogSink` に委譲する。
  - `packages/agent_kernel/lib/src/io_payload_capper.dart`: `dart:io` import を完全削除。抽象インターフェース `abstract interface class PayloadSpillBackend { String? writeSpillSync({required String syscallName, required String fieldSuffix, required String content}); }` と `NoopPayloadSpillBackend` を定義。
  - 新規 `packages/agent_drivers/lib/src/audit/file_audit_log_sink.dart` および `file_payload_spill_backend.dart`: ホスト `.agent_os/logs/<safeSessionId>/`・`.agent_os/io_spill/` への実ファイル書込を実装し、`KernelBootstrap` / `RetrospectiveRunner` が注入する。
- **Phase 1 `[D-1203]`〜`[D-1205]` 安全契約の 100% 維持**:
  1. `FileAuditLogSink` は初回書込時のみ `.agent_os/.gitignore`（`*`）を生成しフラグキャッシュする（毎回同期 I/O しない）。
  2. `sessionId` / `syscallName` / `fieldSuffix` の `"."`・`".."`・空文字・制御文字サニタイズヘルパ `sanitizeSinglePathSegment(...)` を `agent_kernel` 側で共通適用し、どの Sink 実装でもディレクトリトラバーサルが起きないことを保証する。
  3. 1 回の Sink 書込失敗で後続 `logSyscall` / `logLlmIo` がポイズニングされず、`SyscallGate.invoke` の `finally` でも監査例外を隔離して本来の `SyscallResult` を返す。

D-1322: `BoardCard` 完全イミュータブル化（全 `final`・不変コレクション・`copyWith`）
- **対応 REQ**: `REQ-08`
- **変更対象ファイル**:
  - `packages/agent_domain/lib/src/board_card.dart`
  - 更新 `board_card_markdown_codec.dart`, `board_card_store.dart`, `board/*`
- **構造と IF**:
  - `BoardCard` の全フィールド（`title`, `state`, `baseChangeId`, `workingChangeId`, `commitId`, `lastSyncedOpId`, `hasConflicts`, `conflictedFiles`, `assigneePersonaId`, `reviewerPersonaId`, `assignedModel`, `assignedReasoningEffort`, `reworkCount`, `replanCount`, `budget`, `implementedByPersonaIds`, `pendingInput`, `diagnosticReason`, `description`, `acceptanceCriteria`, `discussionLog`, `updatedAtUtc` 等）をすべて **`final`** に変更する。
  - コレクションフィールド（`conflictedFiles`, `implementedByPersonaIds`, `discussionLog`）はコンストラクタ内で `List.unmodifiable(...)` でラップし、外部からの破壊的 `.add(...)` / `.clear()` を型・実行時の両面で禁止する。
  - 既存のミューテータメソッドは純粋な新インスタンス返却メソッドへ置き換える:
    - `withAppendedDiscussion(BoardDiscussionEntry entry) -> BoardCard`
    - `withRecordedImplementer(String personaId) -> ({BoardCard card, bool changed})`
    - nullable フィールドの明示 `null` クリア（例: `pendingInput` や `diagnosticReason` の解除）に対応したセンチネル方式の完全 `copyWith(...)` を提供する。

D-1323: 単一 `WorkspaceTaskLedger`（SSOT）による `BoardCoordinator` と `StackedTaskManager` ファサード統合
- **対応 REQ**: `REQ-08`
- **変更対象ファイル**:
  - 新規 `packages/agent_runtime/lib/src/board/workspace_task_ledger.dart`（Phase 2 `[D-1312]` の `board_ledger_ops.dart` を昇格）
  - 更新 `packages/agent_domain/lib/src/stacked_task.dart`（必要に応じた不変射影補助）、`packages/agent_drivers/lib/src/jj/*`（`stackedTaskRegistry` 可変参照の撤去と不変カスケード結果返却への純化）、`packages/agent_runtime/lib/src/kernel_bootstrap.dart`（`syncWorkingCopySnapshotForPcb` 台帳配線）、`packages/agent_runtime/lib/src/board/board_coordinator.dart`、`packages/agent_runtime/lib/src/stacked_task_manager.dart`、`packages/agent_acp/lib/src/server/*`
  - 更新対象テスト: `packages/agent_drivers/test/jj_workspace_merge_stacked_test.dart`、`packages/agent_runtime/test/reasoning_effort_runtime_integration_test.dart`（旧 `syncFromTaskNode` / `onTaskMutated` 直接呼び出しの単一台帳 API への移行）ほか積層・カンバン関連テスト
- **単一 SSOT 構造・層間接続・双方向同期の完全撤廃**:
  1. **単一真実源（`WorkspaceTaskLedger`）と双方向コールバック撤廃**:
     - タスク／カードのメモリ正本は `WorkspaceTaskLedger` 内の `Map<String, BoardCard> _cards`（全要素イミュータブル `[D-1322]`）と親子隣接インデックス **ただ 1 つ** とする。
     - 旧 `BoardCoordinator.syncFromTaskNode`、`StackedTaskManager.onTaskMutated`、`StackedTaskManager.onTaskRemoved`、`StackedTaskManager.attachBoardSyncCallbacks`、`StackedTaskManager.notifyTaskMutated` の双方向コールバック機構を **完全削除** する。
  2. **逆依存ゼロ・ロック階層順守（`Level 1 -> Level 2`）の `JjDriver` 接続と自動カスケード反映経路**:
     - `JjDriver`（下位 `packages/agent_drivers`）からは可変フィールド `StackedTaskRegistry? stackedTaskRegistry` と `syncWorkingCopySnapshotForPcb` 内の暗黙的インプレース `StackedTaskNode` 書き換え責務を撤去し、`agent_runtime` に一切逆依存しない純粋 VCS 操作＋不変結果値返却 API のみを提供する:
       - `syncWorkingCopySnapshotForPcb(ProcessControlBlock pcb)` は純粋に単一ワークスペースの `jj` スナップショット取得と `pcb.jjContext` / `txContext` 更新のみを行う。
       - `syncTaskWorkspaceAndCascade({required StackedTaskNode taskNode, required List<StackedTaskNode> descendants})`（および `integrateWorkerChangesIntoTask`）は入力された親・子孫リストに対して `update-stale` / 競合検査を行い、親自身の更新値と各子孫の不変 `StackedCascadeTaskResult`（`taskId`, `workingChangeId`, `commitId`, `hasConflicts`, `conflictedFiles`, `state`）および最新 `opId` を返す（単体ドライバテスト `jj_workspace_merge_stacked_test.dart` も `agent_domain` の純粋型のみで完結する）。
     - 本番ランタイム（`KernelBootstrap`）では、`HostFsDriver` および `Win32JobExecDriver` の `syncWorkingCopySnapshotForPcb` コールバック（`kernel_bootstrap.dart` L1086, L1094）に **`WorkspaceTaskLedger.syncWorkingCopyAndCascadeForPcb(pcb, jjDriver)`** を配線する（台帳未接続の単体利用時は `jjDriver.syncWorkingCopySnapshotForPcb` へフォールスルー）。このメソッドは必ず **Level 1 `WorkspaceTaskLedger._cardMutex` を先に取得 → 台帳から対象カード（未該当なら通常 `jjDriver.syncWorkingCopySnapshotForPcb(pcb)` を実行）と BFS トポロジカル順の子孫スナップショットリストを読み出し → 順方向で Level 2 `jjDriver`（`JjDriver._mutex`）のカスケード同期を実行 → 返却された不変結果で `_cards`（`BoardCard.copyWith`）と `BoardCardStore` を原子的に更新** する。これにより逆依存ゼロ・`Level 1 -> Level 2` ロック順序厳守・ファイル変更時の自動子孫カスケード反映を同時に満たす。
  3. **Mode A と Mode B/C の統一永続化ポリシー**:
     - `WorkspaceTaskLedger` は `BoardCardStore`（Mode B/C: `<botHome>/board/cards/<id>/card.md`、Mode A カンバン利用時: `<cwd>/.agent_os/kanban/cards/<id>.json`、純粋インメモリ Mode A テスト時: `InMemoryBoardCardStore`）を単一バックエンドとして持つ。
     - Mode A の `sys_task_stack` / `_fm_agent_os/stack_*` で作成されたタスクも `BoardCard`（`assigneePersonaId: null`）として同一台帳に登録されるため、`stack_*` RPC と `board_*` RPC・`boundTask` 実行が変換ずれゼロで同じレコードを参照する。
  4. **`StackedTaskManager` の薄いファサード化**:
     - `StackedTaskManager`（および `sys_task_stack` システムコール）の公開メソッド署名・返却 JSON 形式（`task: StackedTaskNode.toJson()`, `cascadedTasks`）は 100% 維持しつつ、内部実装はすべて `WorkspaceTaskLedger` の `createTaskOrCard` / `updateTaskMetadata` / `editTaskFileAndCascade` / `syncAndCascade` / `integrateWorkers` / `deleteLeafTask` への委譲とする。
  5. **クラッシュ/再起動復元とカスケード `rebase`・失敗時失効扱い**:
     - **再起動復元（`restoreAndReconcile`）**: ①`in_progress -> paused` 安全降格 → ②親→子 BFS トポロジカル順登録（孤立親・循環は `blocked` + `BROKEN_PARENT_LINK` 隔離、破損ファイルはディスク未上書き隔離）→ ③`jj workspace list` 照合・`update-stale`・必要に応じた `reattachCardWorkspace`、回復不能時は `blocked` + `WORKSPACE_MISSING_ON_RESTORE` とする。
     - **トポロジカル順カスケード `rebase` と失敗時ロールバック・失効規則**: 親タスク変更後の子孫カスケード中に特定の子孫 `D` で `rebaseRevision` / `update-stale` がコマンドエラーとなった場合、それ以前に正常確定した親・上位子孫の最新 `commitId` / `lastSyncedOpId` は永続保存を維持し、失敗した `D` 以降の子孫は古い `commitId` を最新と誤認しないよう `diagnosticReason` 付きで失敗を返却し、マージ競合発生ノードは非破壊で `BoardCardState.conflict`（`hasConflicts: true`, `conflictedFiles` 記録）へ遷移させる。

---

## 4. Phase 3 受入確認手順（`30_requirement.md` 対応）

1. **`REQ-06` 確認（`E1 + E3`）**:
   - `packages/agent_wire/pubspec.yaml` にエンジン依存がないこと、単一 `JsonRpcPeer` / `SecretRedactor` の単体テスト（BOM 除去、`int` / `'rpc_$n'` ID、タイムアウト、切断時未決 Completer 一括失敗、書込失敗後の非ポイズニング、`[D-817] §5.3` 署名保護）と、ACP・Kanban Bridge・`StdioMcpTransport` の全既存テストが pass することを確認する。
   - カレントディレクトリを `packages/agent_workbench` 等に変えた状態で `SharedDaemonLauncher.resolve` が `packages/agent_acp/bin/agent_os_daemon.dart` と `build/agent_os_daemon.exe` を解決する単体テストを実行する。
2. **`REQ-07` 確認（`E1 + E3`）**:
   - `packages/agent_acp/bin/acp_kanban_app.dart` が存在せず `packages/agent_workbench/bin/acp_kanban_app.dart` が存在すること、`agent_workbench/pubspec.yaml` の依存が `agent_wire, args, path` のみであること、`agent_acp/test/stage3_architecture_and_purity_test.dart`（静的 `E3-4`）と `agent_workbench/test/` 全 5 テストスイート（実行時 `E3-4` 含む）および `mise run build:kanban` が pass することを確認する。
3. **`REQ-08` 確認（`E1 + E3`）**:
   - `packages/agent_kernel/lib/` 内での `dart:io` import が `vfs_namespace.dart`（読取専用パス・シンボリックリンク実体解決 `[D-008]`）のみであり、`vfs_namespace.dart` 以外の全ファイルで `dart:io` import **0 件**、かつ `agent_kernel/lib/` 全体でホストファイル書込・`Process`・`HttpClient`・`HttpServer`・`Socket`・`stdout`・`dart:ffi`・`agent_domain` import が **0 件** であること（`E3-1` 拡張テストで確認）。
   - `BoardCard` に非 `final` フィールドが **0 件** であり、コレクション変更試行が `UnsupportedError` となる単体テストが pass すること。
   - `syncFromTaskNode` / `onTaskMutated` / `onTaskRemoved` / `attachBoardSyncCallbacks` / `notifyTaskMutated` および `JjDriver.stackedTaskRegistry` がコードベースから消滅しており、Mode A / Mode B/C の積層作成・`HostFsDriver` 書込および親編集時の自動カスケード `rebase`・競合検知・デーモン再起動復元・職務分掌・予算超過テストが全件 pass することを確認する。
