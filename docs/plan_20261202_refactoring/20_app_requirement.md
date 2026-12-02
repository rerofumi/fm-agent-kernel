# 20_app_requirement — 利用場面・代表操作・成功結果・範囲定義

## 1. 対象環境と前提

- **OS / シェル**: Windows 11 64-bit / PowerShell（`sys_exec` および MCP 子プロセス管理で Win32 Job Object `kernel32.dll` FFI を使用）
- **ツールチェーン**:
  - `mise` + Dart SDK `3.14.1`（パッケージ SDK 制約 `^3.10.0`、Pub Workspaces 使用）
  - Jujutsu (`jj`) CLI（colocated git / `--no-colocate` 隔離ワークスペース・`--ignore-working-copy`・`--at-op`・`update-stale` 対応）
- **対象システム構成**:
  - パッケージ構成: 現行 4 パッケージから、純粋基盤・ドメイン・UI 境界をコンパイラ強制する **7 パッケージ構成**（`agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`, `agent_acp`, `agent_workbench`）へ再編
  - 3 本の実行エントリポイントと AOT 成果物:
    - `packages/agent_acp/bin/agent_os_daemon.dart` → `build/agent_os_daemon.exe`
    - `packages/agent_acp/bin/acp_cli_client.dart` → `build/acp_cli_client.exe`
    - `packages/agent_workbench/bin/acp_kanban_app.dart` → `build/acp_kanban_app.exe`（`agent_acp` から完全移設）
  - 3 運用モード（Mode A: 単体リポジトリ CLI/カンバン、Mode B: 代表 Bot ホーム、Mode C: サブペルソナ）
  - 計 45 種の実装済みシステムコール、ACP v1 `stdio` プロトコル＋`_fm_agent_os/*` 拡張 RPC

---

## 2. Phase 1 完了済み事項との境界（再実施しない前提基盤）

以下の項目は `plan_20261202_phase1_bugfix_and_common_foundation`（コミット `a7366d1`）にて実装・独立受入完了済みであることを現行コードで確認しており、本プランではその成果を前提基盤として維持・発展させる。

| 領域 | Phase 1 完了済みの状態（現行 HEAD `d7f0417c`） | Phase 2〜4 で引き継ぐ作業 |
| --- | --- | --- |
| 秘密マスク（監査 §2 #1） | `SecretRedactor` / `WireSecretRedactor` の `[D-817] §5.3` 暗号署名保護整合・ソート済みキャッシュ化・Kanban 出力境界の単一化が完了 | Phase 3 で `packages/agent_wire` へ `SecretRedactor` を一本化し、2 クラス並存自体を解消 |
| 非同期書込安全性（監査 §2 #2） | `AuditLogger._enqueueAppend` ポイズニング防止・`.gitignore` 初回化・`".."` サニタイズ・`SyscallGate` `finally` 例外防御・`StdioMcpTransport` の `AsyncMutex` 化が完了 | Phase 3 で `AuditLogger` / `IoPayloadCapper` のファイル書込を `AuditLogSink` / `PayloadSpillBackend` 越しに分離 |
| `agent_drivers` 共通基盤（監査 §2 #3・#6） | `packages/agent_drivers/lib/src/common/` に 8 ファイル（`AtomicFileWriter`, `AsyncMutex`, `HostPathUtils`, `Utf8TextGuard`, `YamlFrontmatterParser`, `ShellTokenizer`, `IpAddressGuard`, `Win32JobObject`）創設・適用済み | Phase 2 で LLM 共通基盤・`JjCliRunner`・型付き引数リーダーを追加し、Phase 3 で `CommandSplitter` 等を `agent_wire` と統合 |
| CLI 起動解決・旧ハーネス整理（監査 §2 #5・§6.1） | `SharedDaemonLauncher` 導入（VM/AOT 分岐・オプション転送統一）、`step1_harness.dart` と `agent_runtime` の `args` 依存削除が完了 | Phase 3 で `SharedDaemonLauncher` を `agent_wire` へ移設し、`agent_workbench` 分離後のパス探索と整合 |

---

## 3. 利用場面・代表操作と変更前後の状態・成功結果

本リファクタリングは**外部仕様（ACP v1 プロトコル、45 種 Syscall 契約、CLI オプション、AOT 3 バイナリ出力名、永続ファイル形式、セキュリティ境界）を維持しつつ、仕様乖離バグの解消と内部アーキテクチャ・7 パッケージ境界・テスト基盤の刷新を行う変更**である。

| # | 利用場面・代表操作 | 現行動作（変更前） | 変更後の成功結果 |
| --- | --- | --- | --- |
| **S-1** | **オフライン診断とバックグラウンド内省の実行**（Phase 2: #4 解消）<br>`acp_cli_client context inspect`（Stage 1 指定や Mode A 構造化停止条件含む）および `RetrospectiveRunner`（`models.json` の `openai-compat.baseUrl` や `keepAlive` 設定下）を実行する | `ContextInspectionService` が Stage 1 の `CapRight.memManage` や Mode A 構造化停止スキーマ条件で本番 `KernelBootstrap` と異なる計算を行い、`RetrospectiveRunner` が `resolveOpenAiCompatBaseUrl()` と `keepAlive` を欠落させる | `LlmRuntimeFactory` と `SessionContextCompiler` を共有することで、`KernelBootstrap`（初回・`reloadContext`）・`RetrospectiveRunner`・`ContextInspectionService` が完全に同一の権限・スキーマ・プロバイダ解決規則で動作し、設定乖離が 0 件になる |
| **S-2** | **7 種 LLM プロバイダ推論と Ollama メタデータ解決**（Phase 2: #7 ＆ ドライバ共通化）<br>Ollama モデルでコンテキスト窓解決と `ReasoningEffort` 指定推論を行い、また未起動エンドポイントへの接続失敗を処理する | `ContextWindowResolver` と `OllamaDriver` が別キャッシュで `/api/show` を 2 回呼び、接続失敗時に `OllamaDriver` だけ `CONNECTION_FAILED` を返す。HTTP キャンセル・SSE 解析が 4 ドライバに重複コピーされている | 共通 `LlmHttpTransport` / SSE デコーダ / `ProviderEndpointRegistry` / `OllamaMetadataClient` により、既存キャッシュ契約（`[D-204]` / `[D-1005]`）を守ったまま `/api/show` が共有され、全プロバイダの接続失敗エラーが `PROVIDER_UNREACHABLE` に統一される |
| **S-3** | **Jujutsu (`jj`) 操作・ファイル CAS 編集・コンテキストページング・マルチプロセス ACP 運用**（Phase 2: God クラス分割・`jj` 一元化・レガシー一掃）<br>並列 `WorkspaceWorker`、カンバン自律実行、スキル昇格／成長リバート、ACP 27 種 RPC を実行し、開発者が個別モジュールを変更・単体検証する | 1,500〜4,378 行の巨大ファイルに複数責務が密結合し、9 ファイルが生 `Process.run(jjExecutable, ...)` を直接発行し、手書き引数チェックや移行期デッドコード（同期版 `prepareFrameForModel`、二重サブ IF、`sys_proc_control`）が残存している | 各 God クラスが責務単位の凝集モジュールへ分割され、生 `jj` 呼び出しが `JjCliRunner` / `JjDriver` 公開 API へ集約され（単一 `JjDriver._mutex` 維持）、型付きリーダー導入とレガシー移行コードの完全削除・単一 IF 統合が完了した上で、全 ACP RPC・Syscall・並列ワーカーが従来と同一に動作する |
| **S-4** | **Pub Workspaces 依存解決と Pure-Wire ワークベンチ・Ring 0 カーネルの静的境界検証**（Phase 3: 7 パッケージ再編）<br>`dart pub get` / `dart analyze` を実行し、`agent_workbench`・`agent_domain`・`agent_kernel`・`agent_wire` のパッケージ境界と純度テストを検証する | `kanban/*` は `agent_acp` 内に同居しているため正規表現テスト `E3-4` でしかエンジン import を防げず、`wire_*` のコピー実装と JSON-RPC 3 重実装が存在し、Ring 0 に上位ドメインモデル約 4,000 行が混在している | `packages/agent_wire`・`packages/agent_domain`・`packages/agent_workbench` の新設（計 7 パッケージ）により、**Pub 依存解決と Dart コンパイラ自体が逆依存・エンジン混入をコンパイルエラーで阻止**し、`JsonRpcPeer` / `SecretRedactor` が単一実装に統合され、全 8 ドメイン要素の分離と `AuditLogSink` / `PayloadSpillBackend` 抽象化により Ring 0 が純粋化される |
| **S-5** | **カンバンカードと Stacked Changes タスクの積層・状態遷移・再起動復元**（Phase 3: 単一 DAG 台帳化）<br>`board_create` / `board_transition` および `sys_task_stack` / `/stack` コマンドで親子タスクの作成・編集・カスケード `rebase`・デーモン再起動復元を行う | `BoardCoordinator._cards` と `StackedTaskRegistry` が同じ `jj` ワークスペース DAG を二重保持し、11 箇所の `upsert` と双方向コールバックで同期し、`BoardCard` がミュータブルに書き換えられている | `BoardCard` がイミュータブル値オブジェクト化され、単一のワークスペース DAG 台帳を唯一の情報源（SSOT）として `BoardCoordinator` と `StackedTaskManager`（ファサード）が動作し、Mode A/B/C の永続化互換とカスケード `rebase` が一貫して保たれる |
| **S-6** | **対話 CLI 操作・3 ペイン Kanban Web UI アセット生成・AOT 3 バイナリ単体起動・全テスト実行**（Phase 4: CLI/UI/テスト近代化）<br>開発者が `.js`/`.css`/`.html` アセットからバンドルを生成し、`mise run build` で 3 `.exe` をビルドしてクリーン `PATH` で起動し、Windows 上で全 7 パッケージの `dart test` を実行する | `acp_cli_runner.dart` が 2,280 行の単一ファイル、Web UI が Dart 文字列直書きで WS イベントごとに重複 REST 取得が走り、テスト 99 ファイルにモックとリトライなし `deleteSync` が散在している | CLI ランナーが 4 モジュールに分離され、Web UI が実 `.html`/`.css`/`.js` ソース＋生成スクリプト（外部 URL ゼロ・単一 `.exe` 維持）と必要最小限のイベント別再取得へ整理され、`test/support/` ハーネスにより重複モックと Windows 削除フレークが解消され、AOT 3 `.exe` が `dart`/`mise` 除外 `PATH` で正常動作する |

---

## 4. 今回の範囲と対象外（省くもの）

### 4.1 今回の対象範囲（In-Scope）
1. **Phase 2（コアロジック統合・仕様乖離 #4/#7 解消・God クラス分割・ボイラープレート整理・レガシー完全削除）**:
   - `LlmRuntimeFactory` / `SessionContextCompiler` 抽出と `KernelBootstrap`・`RetrospectiveRunner`・`ContextInspectionService` の統合、`KernelBootstrapConfig` 整理、`ModelResolver` / `ReasoningEffortResolver` 分離。
   - LLM ドライバ共通 `LlmHttpTransport` / SSE デコーダ / 応答アキュムレータ / `ProviderEndpointRegistry` / `OllamaMetadataClient` 抽出、`OllamaDriver` の `PROVIDER_UNREACHABLE` 統一、`LlmChatSyscallExecutor` 整理。
   - 生 `Process.run(jjExecutable, ...)` 9 ファイルの `JjCliRunner` / `JjDriver` 経由への集約。
   - 巨大ファイルのモジュール分割（`acp_server.dart`, `jj_driver.dart`, `board_coordinator.dart`, `isolate_worker_host.dart`, `kernel_bootstrap.dart`, `host_fs_driver.dart`, `skill_mutation_driver.dart`, `context_pager.dart`, `vfs_namespace.dart`, `syscall_gate.dart`）および `MemoryTurnRecorder`・Trajectory アキュムレータ統合。
   - `SyscallArgsReader` / `JsonMapReader` / `AcpRpcParams` 導入、および Stage 1〜3 レガシー移行コード（未実装 `case 'sys_proc_control':` 分岐、単一実装サブインターフェース 3 組、本番未参照の同期版 `ContextPager.prepareFrameForModel`）の完全削除・単一インターフェース統合と参照既存テストの正規 API への更新（`B-03` 合意）。
2. **Phase 3（7 パッケージ境界刷新・単一 DAG 台帳統合・Ring 0 純粋化）**:
   - `packages/agent_wire` 新設と JSON-RPC 2.0 3 重実装・`SecretRedactor`・`CommandSplitter`・`McpServerSpec`・`ReasoningEffort` wire 定数・`SharedDaemonLauncher` の統合。
   - `packages/agent_workbench` の独立パッケージ分離と `packages/agent_workbench/bin/acp_kanban_app.dart` への CLI エントリポイント完全移設（`build/acp_kanban_app.exe` 出力維持、`agent_acp` 側の互換シム廃止・エンジンパッケージ依存ゼロのコンパイラ強制、`B-02` 合意）。
   - `packages/agent_domain` 新設による全 8 ドメイン要素（`board_card`, `stacked_task`, `persona_manifest`, `context_assembler`, `stop_reason`, `execution_roots`, `session_key`, `SkillMaturityEvaluator`）の Ring 0（`agent_kernel`）からの完全分離（`B-01` 合意）、および `AuditLogSink` / `PayloadSpillBackend` インターフェース分離。
   - `BoardCard` の完全イミュータブル化と `BoardCoordinator` ⇄ `StackedTaskManager` の単一 DAG 台帳統合。
3. **Phase 4（CLI・Kanban Web UI・テスト基盤の近代化・全体ビルド検証）**:
   - `acp_cli_runner.dart` の 4 ファイル分割。
   - Kanban Web UI の実 `.html`/`.css`/`.js` ファイル分離＋AOT 埋め込み定数生成ツール（`tool/embed_web_assets.dart`）＋UI リフレッシュ時の重複 RPC 削減。
   - `test/support/` 共通テストハーネス整備と Windows 一時ディレクトリ削除リトライ統一。
   - ルート `pubspec.yaml`（7 パッケージ workspace 定義）、`mise.toml`、`stage3_architecture_and_purity_test.dart`、`README.md` の追従更新、および全 7 パッケージ解析・テスト＋Windows AOT 3 `.exe` ビルド＆クリーン `PATH` 単体起動検証（`B-04` 合意）。

### 4.2 対象外（Out-of-Scope / 今回行わないこと）
1. **新規の製品機能・新システムコール・新 LLM プロバイダの追加**: 現行の 45 種 Syscall、7 種 LLM プロバイダ、ACP RPC メソッド群、3 ペイン UI の機能仕様自体は追加・変更しない。
2. **新規サードパーティ外部パッケージの導入**: ルートおよび各パッケージに既存の依存（`args`, `collection`, `crypto`, `ffi`, `glob`, `html`, `http`, `meta`, `path`, `yaml`, `lints`, `test`）以外の外部パッケージ（npm/Vite 等や `build_runner` 等）は追加しない。
3. **永続データフォーマットの破壊的変更**: `.agent_os/sessions/*.jsonl`, `.agent_os/jobs/*.json`, `<botHome>/board/cards/*/card.md`, `.agent_os/kanban/cards/*.json`, `.agent_os/models.json`, `.agent_os/exec_policy.json`, 監査ログ JSONL の既存スキーマ互換は壊さない。
4. **`VfsNamespace` のホストシンボリックリンク解決 I/O の廃止**: `vfs_namespace.dart` のシンボリックリンク・NTFS ジャンクション実体検査（セキュリティ境界 `[D-008]`）は Ring 0 TCB の必須責務として維持する（I/O インターフェース分離対象は `AuditLogger` と `IoPayloadCapper` とする）。
5. **`agent_drivers` 自体の複数パッケージへの物理分割**: `agent_drivers` は内部サブディレクトリ境界と `src/common/` の整理までとし、ドライバ別の細分化パッケージ分割は行わない。
6. **`packages/agent_acp/bin/acp_kanban_app.dart` 転送シムの残置**: `agent_acp -> agent_workbench` の不要依存を避けるため旧スクリプトパスは廃止し、`packages/agent_workbench/bin/acp_kanban_app.dart` に一本化する（`B-02` 合意）。
7. **実クラウド／実ローカル LLM サーバーへのライブ推論通信、実ブラウザ操作（`E2`）、および新規の性能ベンチマーク数値目標の設定**: 検証は自動テスト・モック HTTP/MCP・AOT 単体起動（`E1`）と実装構造確認（`E3`）で行い、ライブ LLM 通信と実ブラウザ UI 操作は対象外とする（`B-04` 合意）。
