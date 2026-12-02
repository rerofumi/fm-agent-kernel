# FM Agent OS リファクタリング洗い出しレポート

全 4 パッケージ（本番コード **125 ファイル・約 73,900 行**、テストコード **92 ファイル・約 60,000 行**）を対象に、重複コード・類似クラス・巨大化したモノリシックファイル・パッケージ境界の歪み・テスト重複を網羅的に調査しました。

> [!IMPORTANT]
> 単なる「コードの見た目整理」にとどまらず、**コピー＆ペーストや多重実装に起因する仕様乖離（Drift）や潜在バグが複数箇所で発生しています**（秘密マスクの署名保護漏れ、Windows アトミック書込リトライ漏れ、`_writeChain` の Future ポイズニング、本番と `context inspect` / 内省ランナー間の設定乖離など）。安全かつ投資対効果の高い順に段階的リファクタリングを進めることを推奨します。

---

## 1. 全体メトリクスと肥大化の根本原因

### 1.1 パッケージ別規模と上位肥大化ファイル（Top 12）

上位 12 ファイルだけで本番コード全体の **約 39%（約 29,000 行）** を占めています。

| 行数 | ファイル | 主な肥大化要因 |
| ---: | :--- | :--- |
| **4,378** | [acp_server.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_acp/lib/src/acp_server.dart) | 27 種の RPC ハンドラ・手動引数検証・直接 PCB 書き換え・ペルソナ FS 走査など 11 責務が 1 クラスに集中 |
| **4,105** | [jj_driver.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_drivers/lib/src/jj/jj_driver.dart) | CLI 実行・4 種の類似ワークスペース確保・CoW トランザクション・多親マージ・Syscall 定義の 7 層混在 |
| **3,499** | [board_coordinator.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_runtime/lib/src/board_coordinator.dart) | カンバン CRUD・クラッシュ復元・EventBus 実行・予算精算・職務分掌 Hook・軌跡蓄積の 6 責務混在 |
| **2,509** | [isolate_worker_host.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_runtime/lib/src/isolate_worker_host.dart) | 子プロセス構築・シグナル制御・Isolate IPC ＆ Segment 1 記録・Supervisor 再試行・Heartbeat タイマー混在 |
| **2,342** | [acp_cli_runner.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_acp/lib/src/cli/acp_cli_runner.dart) | デーモン探索・CLI 引数解析・18 種のスラッシュコマンド・ANSI 描画・stdin 多重ルーターの混在 |
| **1,992** | [kanban_acp_bridge.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_acp/lib/src/kanban/kanban_acp_bridge.dart) | デーモン管理・マルチアクター多重化・Mode A キュー・`stack_*`/`board_*` 二重互換・承認ブローカーの混在 |
| **1,987** | [kernel_bootstrap.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_runtime/lib/src/kernel_bootstrap.dart) | 55 フィールドの設定クラス・7 プロバイダ配線・コンテキスト合成・`reloadContext` の自己重複 |
| **1,940** | [host_fs_driver.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_drivers/lib/src/fs/host_fs_driver.dart) | ワークスペース走査・CRLF 対応 CAS ブロック編集・`/skills` 検査・Syscall スキーマ/検証の混在 |
| **1,765** | [process_runner.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_runtime/lib/src/process_runner.dart) | `ModelResolver` / `ReasoningEffortResolver`（463 行）と `LeadAgent` ReAct ループの同居 |
| **1,713** | [context_pager.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_kernel/lib/src/context_pager.dart) | `PageTable`・トークン見積・Page Directory 文字列生成・同期/非同期ページャの 150 行コピペ混在 |
| **1,685** | [skill_mutation_driver.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_drivers/lib/src/skills/skill_mutation_driver.dart) | スキル検証・Jaccard 類似度・ペルソナ記憶更新・7 種の Syscall 定義の混在 |
| **1,658** | [board_card.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_kernel/lib/src/board_card.dart) | Ring 0 カーネル内に置かれたカンバンモデル・予算モデル・UI 文言入り状態遷移機械 |

### 1.2 構造的な 3 つの根本原因

1. **直線的な 4 パッケージ依存による Ring 0 (`agent_kernel`) への上位ドメイン逆流**
   - `agent_kernel ← agent_drivers ← agent_runtime ← agent_acp` の一直線構造のため、`agent_drivers` 内の永続化ストア（Markdown / JSONL / YAML ローダー）が扱う型を共有する置き場が `agent_kernel` しかありませんでした。
   - 結果として、Ring 0 コア機構（`SyscallGate`, `ProcessControlBlock`, `CapabilityTable`, `VfsNamespace`）から **一度も参照されない上位アプリケーション層・ワークフロー層のコードが約 4,000 行以上 `agent_kernel` に混入**しています。
2. **`agent_acp` への Kanban Workbench 同居と Pure-Wire 制約による二重実装**
   - [stage3_architecture_and_purity_test.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_acp/test/stage3_architecture_and_purity_test.dart#L267-L310) の `E3-4` により、`lib/src/kanban/*` は同一パッケージ内にありながら `agent_kernel` / `agent_drivers` / `agent_runtime` の import を正規表現テストで禁止されています。
   - この制約を回避するため、`lib/src/wire/*` に `WireSecretRedactor`, `WireJsonRpcPeer`, `WireReasoningEffort`, `WireMcpServerSpec`, `splitWireCommandArgs` がコピー実装され、本体側との機能乖離を生んでいます。
3. **`agent_drivers` の「何でも屋（Catch-All）」化（10 ドメイン・約 26,700 行）**
   - LLM 7 プロバイダ、`jj`、HostFS、Win32 Job Object FFI、Web/HTML/SSRF、MCP、Skills、Kanban 永続化、Session スナップショット、Background Job が単一パッケージに同居し、共通基盤（`src/common/`）が存在しないため、各サブフォルダが独自にアトミック書込・パス正規化・NUL 検査・YAML Frontmatter 解析・`Process.run('jj', ...)` を再実装しています。

---

## 2. 重複実装から発生している潜在バグ・仕様乖離（最優先修正対象）

リファクタリングによって即座に解消できる実害・不整合の一覧です。

| # | 箇所 | 発生している重複・乖離の内容 |
| :-: | :--- | :--- |
| **1** | [wire_redactor.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_acp/lib/src/wire/wire_redactor.dart#L85-L112) vs [audit_logger.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_kernel/lib/src/audit_logger.dart#L43-L141) | **暗号署名フィールド保護の片側漏れ＋4 重マスク処理**: `SecretRedactor.redactJson` には `[D-817]` の `signature` / `thoughtSignature` / `encrypted_content` 保護が実装されていますが、95% コピペの `WireSecretRedactor.redactJson` には未反映。さらに 1 イベント送信あたり最大 4 回 `redactJson` が走り、文字列葉ごとに毎回 `_registeredSecrets.toList()..sort()` が再実行されています。 |
| **2** | [audit_logger.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_kernel/lib/src/audit_logger.dart#L430-L446), [stdio_mcp_client.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_drivers/lib/src/mcp/stdio_mcp_client.dart#L342) | **`_writeChain` の Future ポイズニング**: `_writeChain = _writeChain.then(...)` にエラー回復がないため、一時的な I/O 例外が 1 度でも起きると `_writeChain` が永久に Rejected 状態になり、かつ [syscall_gate.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_kernel/lib/src/syscall_gate.dart#L867) の `finally` 内で未捕捉例外となって以降の全 Syscall がクラッシュします。また `AuditLogger._enqueueAppend` は毎回の追記ごとに同期 I/O `ensureAgentOsGitignoreSync` を実行しています。 |
| **3** | `agent_drivers` 内 8 箇所の `_writeFileAtomic` | **Windows アトミック書込リトライ＆一時ファイル掃除の欠落**: [board_card_store.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_drivers/lib/src/board/board_card_store.dart#L371-L404) と [shared_skill_promoter.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_drivers/lib/src/skills/shared_skill_promoter.dart#L523-L555) の 2 箇所のみ Windows ファイルロック時の `rename` バックオフ再試行と `.tmp` 削除を備え、他 6 箇所（[session_snapshot_store.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_drivers/lib/src/session/session_snapshot_store.dart#L956-L964), [background_job_store.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_drivers/lib/src/jobs/background_job_store.dart#L292-L304), [skill_mutation_driver.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_drivers/lib/src/skills/skill_mutation_driver.dart#L1607-L1615) 等）はリトライなし・失敗時 `.tmp` リーク状態です。 |
| **4** | [kernel_bootstrap.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_runtime/lib/src/kernel_bootstrap.dart#L1117-L1220) vs [retrospective_runner.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_runtime/lib/src/retrospective_runner.dart#L741-L859) vs [context_inspection_service.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_runtime/lib/src/context_inspection_service.dart#L258-L265) | **Bootstrap / Router / Context 構築 4 重化による乖離**: ① `RetrospectiveRunner._resolveRouter` が `modelPolicy.resolveOpenAiCompatBaseUrl()` と `OllamaDriver.keepAlive` を渡し忘れ、② `ContextInspectionService` が Stage 1 の `CapRight.memManage` 付与および Mode A の構造化停止スキーマ条件で本番 `KernelBootstrap` と食い違っています。 |
| **5** | [acp_cli_runner.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_acp/lib/src/cli/acp_cli_runner.dart#L217-L247) vs [kanban_cli_runner.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_acp/lib/src/kanban/kanban_cli_runner.dart#L112-L193) | **デーモン探索＆引数転送の非対称バグ**: `KanbanCliRunner` は `[D-915]` 対応（Dart VM 時は開発スクリプト優先＋親ディレクトリ遡及探索）済みですが、`AcpCliRunner` は古い探索のままで古い `build/agent_os_daemon.exe` を誤起動し得ます。逆に `KanbanCliRunner` は `--max-context-tokens` と `--mcp-server` のデーモン起動引数転送が抜けています。 |
| **6** | [wire_command_splitter.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_acp/lib/src/wire/wire_command_splitter.dart#L79), [sys_exec_classifier.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_drivers/lib/src/exec/sys_exec_classifier.dart#L95), [anti_git_habit_guard_hook.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_drivers/lib/src/hooks/anti_git_habit_guard_hook.dart#L561-L572) | **コマンド分割・実行名正規化・IP 検査の不統一**: ① `splitWireCommandArgs` だけ `"..."` 内の `\\` を潰すため Windows 末尾 `\` パスで挙動が変わり、② `AntiGitHabitGuardHook._normalizeExeBase` は `.com` や末尾ドット反復除去・`env -C <dir>` スキップに未対応、③ `SysExecApprovalScope` が [ssrf_guard.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_drivers/lib/src/net/ssrf_guard.dart#L241-L427) を使わず不完全な独自プライベート IP 判定を持っています。 |
| **7** | [ollama_driver.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_drivers/lib/src/llm/ollama_driver.dart#L255-L325) vs [context_window_resolver.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_drivers/lib/src/llm/context_window_resolver.dart#L607-L638) | **Ollama `/api/show` の二重通信＆エラーコード不統一**: 同一モデルに対し別々のキャッシュで 2 回 `POST /api/show` を発行しており、また `OllamaDriver` だけネットワーク失敗時に `PROVIDER_UNREACHABLE` ではなく `CONNECTION_FAILED` を返します。 |

---

## 3. 類似コード・重複クラスの統合ポイント（横断カタログ）

### 3.1 プロトコル・通信・LLM ドライバ層の重複

1. **JSON-RPC 2.0 実装の 3 重化**
   - [wire_json_rpc_peer.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_acp/lib/src/wire/wire_json_rpc_peer.dart#L75-L456)（456 行）、ラッパーの [json_rpc_peer.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_acp/lib/src/json_rpc_peer.dart#L36-L155)（155 行）、そして MCP 用の [stdio_mcp_client.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_drivers/lib/src/mcp/stdio_mcp_client.dart#L250-L460)（`StdioMcpTransport` 内約 210 行）が個別に NDJSON フレーミング・リクエスト ID 相関・切断時 Completer 一括失敗を実装しています。
   - **整理案**: ゼロ外部依存の `packages/agent_wire`（または共通 RPC チャネル）へ一本化し、ID 生成戦略（`int` / `'rpc_$n'`）とリクエストタイムアウトをオプション化して 3 箇所で共用する（約 300 行削減＋BOM 処理等の統一）。

2. **LLM ドライバ 7 種の HTTP / SSE / エンドポイント解決の重複（約 950 行削減可能）**
   - `_sendWithCancellation` と `_withStreamCancellation`（各約 100 行）が [open_ai_compat_driver.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_drivers/lib/src/llm/open_ai_compat_driver.dart#L825-L925)、[openai_driver.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_drivers/lib/src/llm/openai_driver.dart#L1183-L1283)、[gemini_driver.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_drivers/lib/src/llm/gemini_driver.dart#L1334-L1432)、[ollama_driver.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_drivers/lib/src/llm/ollama_driver.dart#L696-L795) の **4 ファイルに 1 行残らず完全コピー**されています。
   - SSE `data:` 行デコードと `[DONE]` 判定が OpenAI / OpenAI-Compat / Gemini の 3 箇所に重複し、さらに各ドライバ内部でも「SSE ストリーミング応答パーサ」と「非ストリーミング JSON 応答パーサ」が同じ完了イベント組み立てロジックを二重に持っています（`OpenAiDriver` は 3 重）。
   - `OpenRouterDriver` / `NousPortalDriver` / `LocalOpenAiCompatDriver` の `resolveApiKey()` はすべて同じ 15 行のオーバーライドで、`OpenAiCompatDriver` 基底クラス側で具体実装すればサブクラスから全削除できます。
   - プロバイダ別の環境変数名・既定 URL・認証ヘッダ解決が **各ドライバ・`ContextWindowResolver`・`ModelCatalogService`・`ModelPolicy` の 4 箇所に分散**しています。
   - **整理案**: `LlmHttpTransport`（共通 HTTP/キャンセル/エラー変換/SSE デコーダ）、`ResponseAccumulator`（Stream/Non-Stream 統一）、`ProviderEndpointRegistry`、`OllamaMetadataClient`（`/api/show` 共有キャッシュ）を抽出。あわせて [llm_router.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_drivers/lib/src/llm/llm_router.dart#L179-L974)（795 行の単一関数内で `LlmIoAuditRecord` を 6 回手動構築）を `LlmChatSyscallExecutor` クラスへ整理。

### 3.2 ランタイム状態管理・ループ・タスク台帳の重複

1. **`BoardCoordinator` ⇄ `StackedTaskManager` の二重インメモリ台帳と双方向コールバック**
   - [board_coordinator.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_runtime/lib/src/board_coordinator.dart#L285-L303) の `_cards` と [stacked_task.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_kernel/lib/src/stacked_task.dart#L196-L327) の `StackedTaskRegistry` が **まったく同じ `jj` ワークスペース DAG** を二重保持しています。`BoardCoordinator` 内の 11 箇所で `stackedTaskRegistry.upsert(savedCard.toStackedTaskNode())` を呼び、逆方向は `onTaskMutated -> syncFromTaskNode` で同期しています。
   - ワークスペース作成・`dart pub get --offline` 実行・トポロジカル順のカスケード `rebase` も `BoardCoordinator` と `StackedTaskManager` に二重実装されています。
   - **整理案**: ワークスペース DAG とタスク実体を単一の台帳サービスに統合し、`StackedTaskManager` は `sys_task_stack` およびレガシー `stack_*` RPC 用の薄いファサードにする。

2. **`LeadAgent`（Ring 2）と `IsolateWorkerHost` + `SubAgentWorker`（Ring 3）の ReAct ターン記録重複**
   - [process_runner.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_runtime/lib/src/process_runner.dart#L951-L1446) と [isolate_worker_host.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_runtime/lib/src/isolate_worker_host.dart#L1451-L1684) の両方に、`SIGSTOP` 境界待機＋`SIGCONT` 制約注入、Segment 2 → Segment 1 初回ユーザー入力コミット、Tool Call ID 正規化、`CleanPageSourceMeta` 付与、中断時の孤立 `tool_call_id` 合成エラー補完（`_appendAbortedToolResults`）が重複実装されています。
   - **整理案**: `MemoryTurnRecorder` ヘルパーを抽出して親子両方のループで共有する。

3. **軌跡（Trajectory）アキュムレータの 3 重実装と生 `jj` CLI 呼び出しの散在**
   - `_CardTrajectoryAccumulator`（`board_coordinator.dart`）、`_PendingSessionTrajectory`（`background_job_scheduler.dart`）、`CardTurnTrajectoryRecord`（`actor_session_manager.dart`）がほぼ同一構造で 3 箇所に存在します。
   - `JjDriver` があるにもかかわらず、`board_coordinator.dart`・`actor_session_manager.dart`・`background_job_scheduler.dart`・`retrospective_runner.dart`・`growth_revert_driver.dart`・`shared_skill_promoter.dart`・`bootstrap_commit_driver.dart`・`skill_telemetry_updater.dart` の **計 8 ファイルが直接 `Process.run('jj', ...)` を呼び出して JSON 行や `diff --stat` / `--summary` を独自パース**しています。
   - **整理案**: 低レベル実行基盤 `JjCliRunner`（および `JjDriver.diffStat` / `changedFilesSummary`）を公開し、ワークスペース外の生 `Process.run('jj', ...)` を一掃する。

### 3.3 ファイル・パス・バリデーション・ボイラープレートの重複

| 重複パターン | 出現箇所数 | 統合提案 |
| :--- | :---: | :--- |
| アトミックファイル書込 (`_writeFileAtomic` 等) | **8 箇所** (`agent_drivers`) | `AtomicFileWriter`（Windows リトライ＋`.tmp` 確実削除）へ一本化 |
| パス同一性比較 (`_pathsEqual`) ＆ Windows `\\?\` 除去 | **6 箇所** (`acp`, `drivers`, `runtime`) | `HostPathUtils`（`resolveRealPath`, `pathsEqual`, `isWithinDirectory`）へ一本化 |
| `VfsNamespace` 内の仮想パス `..` スタック正規化 ＆ ACL 検査 | **5 重 + 2 重** ([vfs_namespace.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_kernel/lib/src/vfs_namespace.dart#L294-L1484)) | `VirtualPath.normalize` と `_evaluateWorkspaceAcl` に統合（約 300 行削減） |
| NUL バイト検査＋厳格 UTF-8 デコード (`_containsNulByte`) | **6 箇所** (`fs`, `net`, `skills`, `jj`) | `Utf8TextGuard.decodeStrictNoNul` に一本化 |
| YAML Frontmatter 切り出し＋`YamlMap` 再帰変換 | **3 箇所** (`skills`, `context`, `board`) | `YamlFrontmatterParser` に一本化（`board -> skills` の不自然な依存も解消） |
| Win32 Job Object FFI ハンドル生成・競合対策・終了処理 | **2 箇所** ([win32_job_exec_driver.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_drivers/lib/src/exec/win32_job_exec_driver.dart), [stdio_mcp_client.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_drivers/lib/src/mcp/stdio_mcp_client.dart)) | `Win32JobObject` クラスへ抽出し `exec` と `mcp` で共有 |
| Syscall 引数の手書き `Map` 型検証ボイラープレート | **約 1,500 行** (`runtime` + `drivers`) | 型付き `SyscallArgsReader` 導入＋ハンドラ内での二重再検証の撤廃 |
| `fromJson` ローカル `readString` / `readInt` 再定義 | **14 ファイル・約 500 行** (`agent_kernel`) | `extension type const JsonMapReader` とジェネリック `parseEnumByWire<T>` に統一 |
| JSON-RPC パラメータ手書き型チェック | **約 650 行** ([acp_server.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_acp/lib/src/acp_server.dart)) | `AcpRpcParams` リーダーと `throwSyscallRpcError` 統一ヘルパーへ集約 |
| 55 フィールド `KernelBootstrapConfig` の手動再構築 | **3 箇所** (`kernel_bootstrap`, `actor_session_manager`) | `LlmConnectionConfig` 等の値オブジェクトへのグループ化＋完全な `copyWith` 整備 |

---

## 4. パッケージ構造とレイヤリングの見直し案

現在の直線的な 4 パッケージ構造では「Ring 0 の純粋性維持」と「Kanban アプリのエンジン非依存性（`E3-4`）」を正規表現テストやコード複製で無理に守っています。Dart Pub Workspaces を活かして以下のように整理すると、**コンパイラ自身が境界を強制できるクリーンな構造**になります。

```mermaid
flowchart TD
    subgraph PureFoundations["純粋基盤層 (外部I/O・FFI・HTTPなし)"]
        WIRE["agent_wire (新設)<br/>JSON-RPC 2.0 / SecretRedactor /<br/>CommandSplitter / ReasoningEffort wire定数"]
        KERNEL["agent_kernel (純粋 Ring 0 TCB)<br/>PCB / Capability / Quota / VfsNamespace /<br/>SyscallGate / ApprovalGate / ContextPager"]
        DOMAIN["agent_domain (新設 または runtime移設)<br/>BoardCard / BoardStateMachine / StackedTask /<br/>PersonaManifest / ContextAssembler / StopReason"]
    end

    subgraph DriversLayer["ドライバ・永続化層"]
        DRIVERS["agent_drivers (内部 common 分離 または サブパッケージ分割)<br/>common / fs / jj / exec / llm / net / mcp / skills / stores"]
    end

    subgraph RuntimeAndApps["ランタイム・UI境界層"]
        RUNTIME["agent_runtime<br/>KernelBootstrap / LeadAgent / IsolateWorkerHost /<br/>ActorSessionManager / BoardCoordinator / PersonaInspection"]
        ACP["agent_acp<br/>AcpServer (分割) / AcpEventMapper /<br/>AcpCliRunner / agent_os_daemon"]
        WORKBENCH["agent_workbench (agent_acpから分離)<br/>KanbanServer / KanbanAcpBridge /<br/>KanbanCliRunner / Web UI Assets"]
    end

    KERNEL --> WIRE
    DOMAIN --> KERNEL
    DRIVERS --> DOMAIN
    DRIVERS --> KERNEL
    DRIVERS --> WIRE
    RUNTIME --> DRIVERS
    ACP --> RUNTIME
    WORKBENCH --> WIRE
```

### パッケージ再編のポイント

1. **`packages/agent_wire`（純粋 Dart SDK のみ・`stdout` 参照ゼロ）の切り出し**
   - `JsonRpcPeer`（`acp_server`, `acp_cli_runner`, `kanban_acp_bridge`, `stdio_mcp_client` で共用）、単一の `SecretRedactor`、Windows 対応 `CommandSplitter`、`McpServerSpec`、`ReasoningEffort` トークン定義を配置。
   - これにより `wire_*` と `agent_kernel` の重複クラス・アダプタ群が全廃されます。
2. **`packages/agent_workbench`（旧 `agent_acp/lib/src/kanban/*` 約 5,000 行）の独立パッケージ化**
   - `pubspec.yaml` の依存を `agent_wire`, `args`, `path` のみに限定することで、`E3-4`（エンジン非依存ルール）が **Pub の依存解決と Dart コンパイラによって 100% 静的に保証**され、`agent_acp` のコード量が約 40% 削減されます。
   - Web UI の巨大生文字列（[kanban_ui_script.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_acp/lib/src/kanban/kanban_ui_script.dart) 1,436 行）も、実 `.js` / `.css` / `.html` ソース＋ビルド時バンドル定数生成（`tool/embed_web_assets.dart`）に変えることで、単一 `.exe` の自己完結性を保ったまま IDE 補完・構文検証・モジュール分割が可能になります。
3. **Ring 0 (`agent_kernel`) のスリム化（約 13,700 行 → 約 8,500 行）**
   - `board_card.dart`, `stacked_task.dart`, `persona_manifest.dart`, `context_assembler.dart`, `stop_reason.dart`, `execution_roots.dart`, `session_key.dart`, `SkillMaturityEvaluator` を `agent_domain`（新パッケージを増やしたくない場合は最低限 `BoardStateMachine` / `ContextAssembler` 等を `agent_runtime`）へ移設。
   - `AuditLogger` と `IoPayloadCapper` に残っている直接 `dart:io` ファイル書き込みを `AuditLogSink` / `PayloadSpillBackend` インターフェース越しに分離し、Ring 0 TCB を完全な純粋カーネルにします。
4. **`agent_drivers` 内の `src/common/` 創設（将来的なサブパッケージ分割の準備）**
   - まずパッケージ内に `lib/src/common/`（`atomic_file_writer.dart`, `async_mutex.dart`, `host_path_utils.dart`, `utf8_text_guard.dart`, `yaml_frontmatter_parser.dart`, `env_loader.dart`, `config_file_loader.dart`, `ip_address_guard.dart`）を作り、`jj -> exec`、`net -> llm`、`board -> skills`、`skills -> jobs` の横断依存を解消します。

---

## 5. 巨大ファイル（God Classes）の具体的な分割マップ

| 対象ファイル（現在行数） | 推奨分割構成 |
| :--- | :--- |
| [acp_server.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_acp/lib/src/acp_server.dart)（4,378 行） | **① `agent_runtime` へ降ろすドメイン処理**: `PersonaInspectionService`（直接 FS を読む `persona_list`/`persona_inspect`）、`boundTask` の PCB 切替、`pid=1` シグナル状態遷移、`StackedTaskManager.updateTask`<br>**② `lib/src/server/` へ分割**: `acp_rpc_params.dart`、`acp_daemon_runtime.dart`（`ModelPolicy` 解決一元化）、`acp_session_registry.dart`、および 4 つのドメイン別 RPC ハンドラ（`session`, `process_and_stack`, `context_and_growth`, `board`） |
| [jj_driver.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_drivers/lib/src/jj/jj_driver.dart)（4,105 行） | `JjDriver` 本体（約 250 行のファサード）＋ `jj_cli_runner.dart`（単一 `_mutex` 所有維持、`E3-2` 準拠）＋ `jj_workspace_manager.dart`（4 種の `allocate*Workspace` を 1 メソッドに統合）＋ `jj_tx_manager.dart` ＋ `jj_stacked_merge_ops.dart` ＋ `jj_syscalls.dart` |
| [board_coordinator.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_runtime/lib/src/board_coordinator.dart)（3,499 行） | `lib/src/board/` 配下へ分割: `board_models.dart`、`board_coordinator_registry.dart`、`board_workspace_reconciler.dart`（DAG 復元・カスケード同期）、`board_event_bus.dart`（自律ディスパッチ実行）、`board_execution_runner.dart`（予算精算＋`CardImplementationTrackerHook`）、`board_coordinator.dart`（CRUD・状態遷移の窓口） |
| [isolate_worker_host.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_runtime/lib/src/isolate_worker_host.dart)（2,509 行） | `isolate_worker_host.dart`（スポーン・IPC ルーティング）＋ `child_supervisor.dart`（`_LogicalSupervisedTask`・再試行判定・予算合算）＋ `managed_child_timers.dart`（一時停止対応 Wall/Heartbeat タイマー）＋ 共通 `memory_turn_recorder.dart` |
| [acp_cli_runner.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_acp/lib/src/cli/acp_cli_runner.dart)（2,342 行） | `acp_cli_runner.dart`（起動・終了）＋ `cli_slash_commands.dart`（18 種の `/` コマンド）＋ `cli_session_renderer.dart`（ANSI ストリーム描画）＋ `cli_permission_and_stdin.dart` |
| [kernel_bootstrap.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_runtime/lib/src/kernel_bootstrap.dart)（1,987 行） | `llm_runtime_factory.dart`（`RetrospectiveRunner` と共有）＋ `session_context_compiler.dart`（`create` / `reloadContext` / `ContextInspectionService` で 100% 共有）＋ `kernel_bootstrap.dart` |
| [host_fs_driver.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_drivers/lib/src/fs/host_fs_driver.dart)（1,940 行） | `vfs_workspace_scanner.dart` ＋ `cas_file_editor.dart`（`SkillMutationDriver.skillPatch` でも再利用可能）＋ `host_fs_syscalls.dart` ＋ `host_fs_driver.dart` |
| [context_pager.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_kernel/lib/src/context_pager.dart)（1,713 行） | `memory/page_table.dart` ＋ `memory/token_budget.dart`（`context_memory.dart` との循環 import 解消）＋ `memory/page_directory_formatter.dart` ＋ `context_pager.dart`（同期/非同期の Clean Page 退避 150 行重複を統合） |
| [process_runner.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_runtime/lib/src/process_runner.dart)（1,765 行） | 先頭 463 行の `ModelResolver` / `ReasoningEffortResolver` を `model_resolver.dart` へ分離 |
| [syscall_gate.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_kernel/lib/src/syscall_gate.dart)（1,251 行） | ビルトイン `sys_request_approval` ハンドラ（約 320 行）を独立クラスへ分離し、Stage 3 / 3.5 Hook 再検証ブロック（41 行完全一致）を共通メソッド化 |

---

## 6. レガシー遺産の整理とテスト基盤（約 60,000 行）の共通化

### 6.1 Stage 1〜3 移行期のデッドコード・シム整理
- **[step1_harness.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_runtime/bin/step1_harness.dart)（595 行）**: リポジトリ内のどのコード・テストからも参照されていない Stage 1 初期検証用 CLI です。削除すると `packages/agent_runtime/pubspec.yaml` から不要な `args` 依存も削除できます。
- **未実装の幻のシステムコール分岐**: [board_coordinator.dart](file:///c:/Users/rero2/develop/fm-agent-kernel/packages/agent_runtime/lib/src/board_coordinator.dart#L3060-L3064) の `case 'sys_proc_control':` は対応する Syscall がワークスペース内のどこにも存在しません。
- **単一実装しかない移行用サブインターフェース**: `JjAuditInfoProvider` vs `JjProcessAuditInfoProvider`（`syscall_gate.dart`）、`PageFreshnessChecker` vs `ProcessAwarePageFreshnessChecker`（`context_pager.dart`）、`SyscallHook` vs `SyscallAfterTransformHook`（`syscall_hook.dart`）はいずれも上位インターフェース 1 本に統合可能です。
- **本番未参照の同期メソッド**: `ContextPager.prepareFrameForModel`（164 行）は非同期版 `prepareFrameForModelAsync` 導入後、本番コードからの呼び出しが 0 件です。

### 6.2 テストスイートの重複解消（推定 2,500 行以上の削減＋Windows フレーク防止）
現在、全 4 パッケージの `test/` 配下に共有ヘルパーディレクトリ（`test/support/`）がほぼ存在せず、同じモックや初期化関数が大量にコピーされています。

- `_initJjRepo` / `_runJjSync`（`jj git init --colocate` ＋ user 設定）: **16 ファイル以上**
- `_ScriptedLlmDriver` / `_CallbackLlmDriver` 等の Fake `LlmDriver`: **計 20 クラス以上**（うち同名 `_ScriptedLlmDriver` だけで 10 ファイル）
- `_StaticWindowSource` / `_FixedContextWindowSource`: **9 ファイル**
- `_StreamPair`（ACP インメモリ双方向ストリーム）: **8 ファイル**
- `_initBotHome` / Windows リトライ付き `_safeDeleteDir`: **5 ファイル**（なお `agent_drivers/test` の 15 ファイル以上はリトライなしの `deleteSync(recursive: true)` を呼んでおり、Windows で `jj` 直後に一時ディレクトリ削除フレークを起こしやすい状態です）

各パッケージ（またはテスト専用内部パッケージ）に `test/support/` ハーネスを整備することで、テストの見通しと Windows 上での安定性が大きく向上します。

---

## 7. 推奨する段階的リファクタリング・ロードマップ

既存の自動テスト（94 ファイル・600 件）およびアーキテクチャ純度テスト（`E3-1`〜`E3-5`）を常にグリーンに保ちながら進められる 4 フェーズ構成です。

> [!TIP]
> 一度に全パッケージを移動するのではなく、**Phase 1（バグ・乖離を伴う重複ユーティリティの統一）→ Phase 2（同一パッケージ内での God クラス分割）→ Phase 3（パッケージ境界の再編）→ Phase 4（テスト基盤整理）** の順で進めると、各 PR / コミットの差分が小さく安全に検証できます。

| フェーズ | 主な実施内容 | リスク | 期待効果 |
| :--- | :--- | :---: | :--- |
| **Phase 1: 乖離バグ解消＆共通基盤抽出** | 1. `SecretRedactor` 統一（署名保護反映＋ソート済みリストキャッシュ＋4 重マスク解消）<br>2. Poison-safe な `AsyncSerialQueue` / `AsyncMutex` 導入（`AuditLogger`, `StdioMcpTransport` 修正）<br>3. `agent_drivers/lib/src/common/` 創設（`AtomicFileWriter`, `HostPathUtils`, `Utf8TextGuard`, `YamlFrontmatterParser`, `ShellTokenizer`, `IpAddressGuard`, `Win32JobObject`）<br>4. `SharedDaemonLauncher` ＆ CLI 共通オプション抽出、`step1_harness.dart` 整理 | 低 | **潜在バグ 7 件を一挙解消**＋約 1,800 行削減 |
| **Phase 2: コアロジック統合＆God クラス分割** | 1. LLM ドライバ共通 `LlmHttpTransport` / SSE デコーダ / `ProviderEndpointRegistry` / `OllamaMetadataClient` 抽出<br>2. `LlmRuntimeFactory` ＆ `SessionContextCompiler` 抽出（`KernelBootstrap` / `RetrospectiveRunner` / `ContextInspectionService` 統一）<br>3. `acp_server.dart`, `jj_driver.dart`, `board_coordinator.dart`, `isolate_worker_host.dart`, `context_pager.dart`, `vfs_namespace.dart` のモジュール分割<br>4. `SyscallArgsReader` / `JsonMapReader` / `AcpRpcParams` 導入 | 中 | 最大ファイルサイズを **4,300 行 → 500〜600 行以下** へ縮小＋約 3,000 行削減 |
| **Phase 3: パッケージ境界・台帳アーキテクチャ刷新** | 1. `packages/agent_wire` と `packages/agent_workbench`（旧 `kanban/*`）の分離（JSON-RPC 3 重実装の統合含む）<br>2. `BoardCoordinator` と `StackedTaskManager` の二重 DAG 台帳一本化（`BoardCard` の完全イミュータブル化）<br>3. Ring 0 (`agent_kernel`) からの上位ドメインモデル分離（`agent_domain` 新設または `agent_runtime` 移設）と `AuditLogSink` / `PayloadSpillBackend` インターフェース化 | 中〜高 | **コンパイラによる境界強制（`E3-1` / `E3-4`）**・Ring 0 TCB 純粋化 |
| **Phase 4: CLI・UI・テスト基盤の近代化** | 1. `acp_cli_runner.dart` の 4 ファイル分割<br>2. Kanban Web UI の実 `.js`/`.css` 分割＋AOT 埋め込みバンドル生成スクリプト化＋UI リフレッシュ時の重複 RPC 削減<br>3. 各パッケージ `test/support/` 共通テストハーネス整備 | 低 | テストコード約 2,500 行削減・UI 保守性＆Windows テスト安定性向上 |
