# plan_20261202_phase1_bugfix_and_common_foundation — Phase 1 不具合・仕様乖離修正と共通基盤抽出

- **進捗正本**: [90_status.md](90_status.md)
- **区分**: `Light`（新規パッケージ追加・新規外部依存追加・外部 API 変更・アーキテクチャ変更なし）
- **基準ソース HEAD**: `fa635621f01acb2b7011af5ab4772495c4876cb8`
- **関連資料**: リファクタリング監査レポート Phase 1、`packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（`E3-1`〜`E3-5`）

---

## 1. 目的・背景

全 4 パッケージの監査および現行ソースコードの実確認により、重複実装・コピー実装に起因する**潜在不具合および仕様乖離（Drift）**が複数箇所で確認された。Phase 1 として、新規パッケージや外部依存を増やさず（`Light` tier）、以下の 4 領域の不具合修正・仕様整合・共通基盤抽出を実施する。

1. **秘密マスクの仕様乖離と冗長処理の解消**
   - `packages/agent_kernel/lib/src/audit_logger.dart` の `SecretRedactor.redactJson` には `[D-817] §5.3` の暗号署名・暗号化推論フィールド保護（`signature`, `thoughtSignature`, `thought_signature`, `encrypted_content`, `type == 'reasoning.encrypted'` 内の `data`）が実装されているが、コピー実装である `packages/agent_acp/lib/src/wire/wire_redactor.dart` の `WireSecretRedactor.redactJson` には未反映であり、wire 層を経由する暗号署名・暗号化推論ペイロードが誤マスクされ得る。
   - `SecretRedactor.redactString` / `WireSecretRedactor.redactString` の両方で、呼び出しごとに毎回 `_registeredSecrets.toList(growable: false)..sort(...)` を実行している。
   - `KanbanAcpBridge`（イベント発火時 L1967）と `KanbanServer`（WebSocket 配信時 L175 / L614、エラー/HTTP 応答時 L605 / L667）等で同一イベントや応答に対して `redactJson` が多重に走っている箇所があり、安全性を保ったまま不要な多重走査を整理できる。
2. **非同期直列化キューの Future ポイズニング修正と `AuditLogger` / `SyscallGate` / `IoPayloadCapper` 安全化**
   - `AuditLogger._enqueueAppend`（`audit_logger.dart` L430〜L446）および `StdioMcpTransport._writeJsonLine`（`stdio_mcp_client.dart` L330〜L354）では `_writeChain = _writeChain.then(...)` / `_stdinWriteChain = _stdinWriteChain.then(...)` にエラー回復処理がなく、一時的な I/O 例外が 1 度発生すると後続のすべての書き込みが永久に Rejected 状態となる（Future ポイズニング）。
   - `SyscallGate.invoke`（`syscall_gate.dart` L867）の `finally` ブロック内で `await auditLogger.logSyscall(...)` が未保護のまま呼ばれており、監査ログ書き込み失敗時に未捕捉例外が漏れて Syscall 結果返却や後続処理を破壊する（`[D-004]`）。
   - `AuditLogger._enqueueAppend` は毎回のログ追記ごとに同期 I/O `ensureAgentOsGitignoreSync(workspaceHostRoot)` を実行している。
   - `AuditLogger._safeSessionId`（`audit_logger.dart` L385, L389）および `IoPayloadCapper._writeSpillFile`（`io_payload_capper.dart` L309）は `[^a-zA-Z0-9_.-]` を置換するのみで `.` を許可しているため、`sessionId` 等に `"."` や `".."` が渡された場合にそのまま透過し、親ディレクトリ参照（パストラバーサル）を起こし得る。
3. **`packages/agent_drivers/lib/src/common/` 共通基盤抽出による重複・乖離の一掃**
   - アトミックファイル書込が `agent_drivers` 内 8 箇所に分散しており、`board_card_store.dart` と `shared_skill_promoter.dart` の 2 箇所のみ Windows ファイルロック時の `rename` バックオフリトライと失敗時 `.tmp` 削除を備え、残り 6 箇所（`session_snapshot_store.dart`, `background_job_store.dart`, `skill_mutation_driver.dart`, `skill_telemetry_updater.dart`, `bootstrap_commit_driver.dart`, `host_fs_driver.dart`）はリトライ欠落または失敗時 `.tmp` リーク状態にある。
   - パス比較（`_pathsEqual` 6 箇所）および Windows 拡張長プレフィックス `\\?\` 除去が統一されておらず、`SkillDirectoryLoader` や `HostFsDriver` 等で `\\?\` 未除去による乖離が残っている。
   - NUL バイト検査＋厳格 UTF-8 デコード（6 箇所）、YAML Frontmatter 解析（3 箇所、かつ `board_card_markdown_codec.dart` が `../skills/skill_frontmatter_codec.dart` を直接 import する `board -> skills` 横断依存あり）、Win32 Job Object FFI（`Win32JobExecDriver` と `StdioMcpTransport` の 2 箇所）、FIFO `AsyncMutex`（`jj_driver.dart` 内定義）が重複・局所化している。
   - コマンド分割・実行名正規化・プライベート IP 判定において、`AntiGitHabitGuardHook._normalizeExeBase` は `.com` 除去・末尾ドット反復除去・`env -C <dir>` スキップに未対応であり、`SysExecApprovalScope._isDisallowedOriginHost` は `SsrfGuard` を使わず不完全な独自 IP 判定を持っている。また `splitWireCommandArgs`（`wire_command_splitter.dart` L79）のみ `"..."` 内の `\\` を潰すため、`SysExecCommandNormalizer.splitQuotedCommand` と Windows パス扱いが乖離している。
4. **CLI / Daemon 起動解決の非対称バグ修正と未使用旧ハーネス整理**
   - `KanbanCliRunner.resolveDaemonLaunch` は `[D-915]` 対応（Dart VM 実行時は開発スクリプト優先＋親ディレクトリ遡及探索、AOT `.exe` 実行時は sibling `.exe` 優先）済みだが、`AcpCliRunner.resolveDaemonLaunch` は古い探索順（`siblingExe -> buildExe -> devScript`、親遡及なし）のままで、開発時に古い `build/agent_os_daemon.exe` を誤起動し得る。
   - 一方で `KanbanCliRunner.resolveDaemonLaunch` は、`buildArgParser()` で定義・パース済みの `--max-context-tokens` と `--mcp-server` をデーモン起動引数へ転送し忘れている。
   - `packages/agent_runtime/bin/step1_harness.dart` はリポジトリ内のどのコード・テストからも参照されておらず（Stage 1 初期検証用 CLI）、かつ `packages/agent_runtime/pubspec.yaml` の `args` 依存も同ファイルのみが使用している。

---

## 2. 代表操作と成功結果

| # | 利用場面・代表操作 | 現行動作 | 変更後の成功結果 |
| --- | --- | --- | --- |
| 1 | `WireSecretRedactor.redactJson` に `signature` / `thoughtSignature` / `thought_signature` / `encrypted_content`、または `{"type": "reasoning.encrypted", "data": "..."}` を含む JSON と秘密値（API キー等）を渡す | 暗号署名・暗号化推論フィールドにも `redactString` が適用され、登録秘密や `sk-...` 類似文字列を含む場合に値が破壊される。また毎回の `redactString` でソートが発生し、Kanban 経由では同一オブジェクトに多重 `redactJson` が走る | 暗号署名・暗号化推論フィールドは `SecretRedactor`（`[D-817] §5.3`）と同一規則でバイト単位保護され、それ以外の秘密値・トークンは確実に `<REDACTED>` へマスクされる。登録済み秘密のソート結果は登録時キャッシュされ、Kanban 出力境界でも安全性を保ったまま不要な多重走査が整理される |
| 2 | `AuditLogger` または `StdioMcpTransport` で一時的な I/O 失敗が起きた直後に、次のログ追記・JSON-RPC 送信・`SyscallGate.invoke` を実行する。また `sessionId` に `".."` や `"."` が渡された状態でログ／スピルファイルを書き出す | 1 度の I/O 失敗で `_writeChain` / `_stdinWriteChain` が永久に Rejected になり以降の全操作が失敗し、`SyscallGate.invoke` の `finally` から未捕捉例外が漏れる。また `".."` がパス要素としてそのまま使われ親ディレクトリへ逸脱し得る | 1 度の I/O 失敗後も後続の書き込みチェーンが正常に継続実行される。`SyscallGate.invoke` は監査ログ書き込み失敗時にも未捕捉例外でクラッシュせず Syscall 結果を返す。`ensureAgentOsGitignoreSync` は初回のみ実行され、`".."` / `"."` / 空文字は安全なファイル名・ディレクトリ名へサニタイズされ `.agent_os/{logs,io_spill}/` 配下に隔離される |
| 3 | Windows 環境でファイルロックが発生し得る状況下で各ストア／ドライバがアトミック書込を行う、または `\\?\` 付きパス・NUL バイト含有データ・YAML Frontmatter（スキル／ペルソナ／ボードカード）を処理する | 6 箇所のアトミック書込でリトライがなく失敗時に `.tmp` が残留する。`SkillDirectoryLoader` / `HostFsDriver` で `\\?\` 除去が漏れ、`board` が `skills` の内部ファイルへ直接依存している | `packages/agent_drivers/lib/src/common/` の共通基盤（`AtomicFileWriter`, `AsyncMutex`, `HostPathUtils`, `Utf8TextGuard`, `YamlFrontmatterParser`）へ統一され、全 8 箇所で Windows リトライ＋失敗時 `.tmp` 削除＋衝突防止が動作し、`\\?\` 除去・NUL 検査・YAML Frontmatter 解析が一貫し、`board -> skills` 横断依存が解消される |
| 4 | `AntiGitHabitGuardHook` が `git.com` / `git..` / `env -C /tmp git status` を検査する、`SysExecApprovalScope` がプライベート IP を含む URL を検査する、`splitWireCommandArgs` が `"C:\dir\\"` 等の Windows パスを分割する、`Win32JobExecDriver` / `StdioMcpTransport` が子プロセスを Job Object で管理する | `AntiGitHabitGuardHook` が `.com`・末尾ドット反復・`env -C` を見逃し得る。`SysExecApprovalScope` が `SsrfGuard` と別の不完全な IP 判定を行う。`splitWireCommandArgs` が `"..."` 内の `\\` を潰す。Win32 Job Object FFI が 2 箇所に重複している | `ShellTokenizer` / 実行名正規化・`IpAddressGuard`・`Win32JobObject` が `src/common/` へ統一され、各乖離が解消される。`splitWireCommandArgs` は `"..."` 内の `\"` のみエスケープし `\\` を保持する Windows パス互換動作で `SysExecCommandNormalizer.splitQuotedCommand` と一致する |
| 5 | Dart VM（`dart run`）または AOT `.exe` から `acp_cli_client` / `acp_kanban_app` を起動し、`--max-context-tokens` や `--mcp-server` を指定してデーモンを起動する | `AcpCliRunner` が Dart VM 実行時でも `build/agent_os_daemon.exe` を優先して古いバイナリを起動し得る。`KanbanCliRunner` は `--max-context-tokens` と `--mcp-server` をデーモンへ転送しない | `packages/agent_acp/lib/src/wire/` の共通デーモン起動解決により、両 CLI が `[D-915]` 準拠の VM-vs-AOT 分岐＋親遡及探索と完全なオプション転送（`--max-context-tokens`, `--mcp-server` 含む）を共有する。未使用の旧 `step1_harness.dart` および `agent_runtime` の不要な `args` 依存が除去される |

---

## 3. 範囲・対象外・維持する振る舞い

### 対象範囲
- `packages/agent_kernel`:
  - `lib/src/audit_logger.dart`（`SecretRedactor` ソートキャッシュ化、`AuditLogger._enqueueAppend` のポイズニング防止と `ensureAgentOsGitignoreSync` 初回化、`_safeSessionId` の `"."`/`".."` サニタイズ）
  - `lib/src/syscall_gate.dart`（`finally` 内の `auditLogger.logSyscall` 例外防御）
  - `lib/src/io_payload_capper.dart`（`_writeSpillFile` の `"."`/`".."` サニタイズ）
- `packages/agent_drivers`:
  - `lib/src/common/` の新設（`AtomicFileWriter`, `AsyncMutex`, `HostPathUtils`, `Utf8TextGuard`, `YamlFrontmatterParser`, `ShellTokenizer`, `IpAddressGuard`, `Win32JobObject`）
  - 既存各ドライバ／ストアの共通基盤呼び出しへの差し替え（`board_card_store.dart`, `shared_skill_promoter.dart`, `session_snapshot_store.dart`, `background_job_store.dart`, `skill_mutation_driver.dart`, `skill_telemetry_updater.dart`, `bootstrap_commit_driver.dart`, `host_fs_driver.dart`, `jj_driver.dart`, `stdio_mcp_client.dart`, `skill_directory_loader.dart`, `llm_env_loader.dart`, `models_config.dart`, `exec_policy_config.dart`, `execution_roots_resolver.dart`, `jj_repository_identity.dart`, `web_fetch_driver.dart`, `skill_frontmatter_codec.dart`, `persona_context_loader.dart`, `board_card_markdown_codec.dart`, `sys_exec_classifier.dart`, `anti_git_habit_guard_hook.dart`, `ssrf_guard.dart`, `win32_job_exec_driver.dart` および必要に応じて `jsonl_dirty_swap_store.dart`）
- `packages/agent_runtime`:
  - `bin/step1_harness.dart` の削除、`pubspec.yaml` からの `args` 依存削除
  - `board_coordinator.dart` 等の `_pathsEqual` 呼び出しの `HostPathUtils` 共有（`agent_drivers` 経由で公開される場合）
- `packages/agent_acp`:
  - `lib/src/wire/wire_redactor.dart`（`[D-817] §5.3` 暗号署名保護反映＋ソートキャッシュ化）
  - `lib/src/wire/wire_command_splitter.dart`（`splitWireCommandArgs` の `"..."` 内 `\\` 保持整合）
  - `lib/src/wire/` 配下の共通デーモン起動解決ヘルパ（`SharedDaemonLauncher` 等）追加
  - `lib/src/cli/acp_cli_runner.dart`、`lib/src/kanban/kanban_cli_runner.dart` の共通デーモン起動解決利用および `KanbanCliRunner` の `--max-context-tokens` / `--mcp-server` 転送修正
  - `lib/src/kanban/kanban_acp_bridge.dart`、`lib/src/kanban/kanban_server.dart` 等の過剰重複 `redactJson` パス整理
- 各パッケージの単体・統合・アーキテクチャ純度テストの追加および更新

### 対象外
- 新規パッケージの創設（`agent_wire`, `agent_workbench`, `agent_domain` 等のパッケージ再編は Phase 3 対象）。
- 新規外部依存パッケージの追加（`pubspec.yaml` への依存追加は禁止。`agent_runtime` からの不要な `args` 削除のみ実施）。
- God クラス分割（`acp_server.dart`, `jj_driver.dart`, `board_coordinator.dart`, `isolate_worker_host.dart`, `acp_cli_runner.dart`, `kernel_bootstrap.dart` 等の大規模ファイル分割は Phase 2 対象）。
- LLM ドライバ群の HTTP/SSE 共通化・`RetrospectiveRunner` / `ContextInspectionService` の Bootstrap 統合・Ollama `/api/show` 二重通信解消（Phase 2 対象）。
- 非機能要件としての性能数値目標（スループット、レイテンシ ms 上限、ベンチマーク値等）の新設。
- テストスイート全体の `test/support/` 共通化（Phase 4 対象）。

### 維持する振る舞い（回帰禁止・アーキテクチャ制約）
1. **Stage 3 アーキテクチャ・純度テスト（`packages/agent_acp/test/stage3_architecture_and_purity_test.dart`）の全件維持**:
   - **`E3-1` (`[D-301]`)**: `packages/agent_kernel` は禁止依存（`http`, `win32`, `yaml`, `html`, `agent_drivers`, `agent_runtime`, `agent_acp`, `dart:ffi`, `dart:mirrors`）および `stdout` 参照を 0 件に維持すること。
   - **`E3-2` (`[D-308]`)**: 子 Isolate コードは `JjDriver` を複製せず、`packages/agent_drivers/lib/src/jj/jj_driver.dart` 内に `final AsyncMutex _mutex` 宣言がちょうど 1 件存在すること（`AsyncMutex` クラス定義を `src/common/` へ移設しても `jj_driver.dart` のフィールド宣言と `agent_drivers` からの公開を維持すること）。
   - **`E3-3` (`[D-324]`)**: デーモン／エンジン経路に `JsonRpcPeer` / `WireJsonRpcPeer` 以外の直接 `stdout` 参照が 0 件であること。
   - **`E3-4` (`[D-322]`, `[D-323]`)**: `bin/acp_kanban_app.dart` および `lib/src/kanban/*` の推移的 import グラフに `package:agent_kernel`, `package:agent_drivers`, `package:agent_runtime`, `package:agent_acp/agent_acp.dart` が 0 件であり、外部 `http(s)://` URL が 0 件、バインドが `InternetAddress.loopbackIPv4` のみであること（共通デーモン起動解決ヘルパは必ず `lib/src/wire/` に置き、Pure-Wire 制約を守ること）。
   - **`E3-5` (`[D-315]`, `[D-324]`)**: 本番 3 バイナリ CLI に SSRF 緩和フラグやクラッシュ注入バックドアが 0 件であること。
2. **秘密マスクの安全不変条件**:
   - 過剰な多重 `redactJson` を整理しても、すべての外部出力境界（JSON-RPC、WebSocket、HTTP 応答、監査ログ）で未マスクの秘密情報が 1 件も漏洩しないこと。
3. **既存公開 API・既存テスト互換**:
   - 全 4 パッケージの既存ユニット・統合テスト（`dart test`）および静的解析（`dart analyze`）が全件グリーンであること。

---

## 4. 要求と受け入れ条件・確認方法

※本プランに非機能の数値目標（性能ベンチマーク等）の追加要求はなし。キャッシュ化・同期 I/O 削減・重複走査整理は機能的正しさと構造的呼び出し挙動で検証する。

| ID | 要求・根拠 | 受け入れ条件 | 確認方法 / 証跡区分 |
| --- | --- | --- | --- |
| `REQ-01` | **秘密マスクの暗号署名保護整合・ソートキャッシュ化・過剰多重走査整理を行う**。<br>根拠: 監査レポート Phase 1 #1、`[D-817] §5.3`、`wire_redactor.dart` と `audit_logger.dart` の実コード確認。 | 1. `WireSecretRedactor.redactJson` が `SecretRedactor.redactJson`（`[D-817] §5.3`）と同じ規則で `signature`, `thoughtSignature`, `thought_signature`, `encrypted_content` および `type == 'reasoning.encrypted'` オブジェクト内の `data` フィールドをバイト単位で保護し、それ以外のフィールドや登録秘密・トークン（Bearer / `sk-or-v1-` / `sk-` / 秘密キー名）は従来通り `<REDACTED>` へマスクすること。<br>2. `SecretRedactor` / `WireSecretRedactor` の両方で `_registeredSecrets` の長さ降順ソート済みリストが `registerSecret` 時に更新キャッシュされ、`redactString` ごとのリスト生成・ソートを行わない構造であること。後から `registerSecret` で追加登録した秘密（部分文字列を含む長い秘密優先）も即座に正しくマスクされること。<br>3. `KanbanAcpBridge` / `KanbanServer` 等の過剰な多重 `redactJson` パスが設計上の単一責務境界へ整理されており、HTTP 応答・WebSocket スナップショット／イベント配信・エラー応答のいずれからも秘密情報が漏洩しないこと。 | 自動テスト（`packages/agent_kernel/test/`, `packages/agent_acp/test/`）で (a) `WireSecretRedactor` の暗号署名保護と秘密マスク両立、(b) 追加登録時の長い秘密優先マスク、(c) Kanban HTTP/WS/エラー境界での秘密非漏洩を検証し、実装箇所でキャッシュ構造と多重走査整理を確認 / **E1 + E3** |
| `REQ-02` | **非同期直列化キューの Future ポイズニングを解消し、`AuditLogger` / `SyscallGate` / `IoPayloadCapper` を安全化する**。<br>根拠: 監査レポート Phase 1 #2、`[D-004]`、`audit_logger.dart`・`stdio_mcp_client.dart`・`syscall_gate.dart`・`io_payload_capper.dart` の実コード確認。 | 1. `AuditLogger._enqueueAppend`（`_writeChain`）で 1 回の書き込み失敗が発生しても、そのエラーは呼び出し元へ通知されつつ後続の `logSyscall` / `logLlmIo` / `flush` が永久に Rejected（ポイズニング）されず正常に実行・追記できること。<br>2. `StdioMcpTransport._writeJsonLine`（`_stdinWriteChain`）で 1 回の書き込み失敗が発生しても、内部チェーンがポイズニングされず後続の書き込み試行が前回の失敗を引きずらないこと。<br>3. `SyscallGate.invoke` の `finally` ブロックで `auditLogger.logSyscall(...)` が失敗しても未捕捉例外として外部へ漏れず、`SyscallGate.invoke` は本来の `SyscallResult` を返却して後続の Syscall 実行を継続できること。<br>4. `AuditLogger._enqueueAppend` が毎回の追記ごとに同期 I/O `ensureAgentOsGitignoreSync` を重複実行せず、初回（未確認時）のみ実行する構造であること。<br>5. `AuditLogger._safeSessionId` および `IoPayloadCapper._writeSpillFile` が `"."`・`".."`・空文字・制御文字等を含む `sessionId` / `syscallName` / `fieldSuffix` を透過せず安全な単一ディレクトリ／ファイル名へサニタイズし、必ず `.agent_os/logs/`・`.agent_os/io_spill/` 配下に収まること。 | 自動テスト（`packages/agent_kernel/test/`, `packages/agent_drivers/test/`）で (a) `AuditLogger` / `StdioMcpTransport` の故障注入後の後続書き込み成功、(b) `SyscallGate.invoke` で `AuditLogger` が例外を送出しても `SyscallResult` が返ること、(c) `sessionId = ".."` / `"."` / `""` でのディレクトリ逸脱防止を検証し、実装箇所で `ensureAgentOsGitignoreSync` 初回化を確認 / **E1 + E3** |
| `REQ-03` | **`packages/agent_drivers/lib/src/common/` にファイル・パス・テキスト・YAML の共通基盤を抽出し、重複と仕様乖離を解消する**。<br>根拠: 監査レポート Phase 1 #3、実コードの 8 箇所 `_writeFileAtomic`・6 箇所 `_pathsEqual`・6 箇所 `_containsNulByte`・3 箇所 YAML Frontmatter 確認。 | 1. `AtomicFileWriter` を `src/common/` に新設し、`agent_drivers` 内全 8 箇所のアトミック書込（`board_card_store.dart`, `shared_skill_promoter.dart`, `session_snapshot_store.dart`, `background_job_store.dart`, `skill_mutation_driver.dart`, `skill_telemetry_updater.dart`, `bootstrap_commit_driver.dart`, `host_fs_driver.dart`）を統一すること。全箇所で Windows ファイルロック時の `rename` バックオフリトライ・失敗時 `.tmp` 確実削除・同時書き込み時の一時ファイル名衝突防止が機能すること。<br>2. `AsyncMutex` を `jj_driver.dart` から `src/common/` へ移設し、例外発生時もロック解放と後続 FIFO 実行が壊れない（ポイズン安全）ことを保証した上で、`JjDriver`・`StdioMcpTransport`（および設計で対象としたストア）で共有すること。かつ `jj_driver.dart` 内に `final AsyncMutex _mutex` 宣言 1 件を維持し `E3-2` を満たすこと。<br>3. `HostPathUtils` を `src/common/` に新設し、`agent_drivers`（および `agent_runtime` の参照箇所）の `_pathsEqual` 6 箇所と Windows `\\?\` 拡張長プレフィックス除去を統一すること。`SkillDirectoryLoader`・`HostFsDriver` での `\\?\` 未除去乖離が解消されること。<br>4. `Utf8TextGuard` を `src/common/` に新設し、NUL バイト検査＋厳格 UTF-8 デコード（6 箇所）を統一すること。<br>5. `YamlFrontmatterParser` を `src/common/` に新設し、`SkillFrontmatterCodec`, `PersonaContextLoader`, `BoardCardMarkdownCodec` の 3 箇所を統一すること。`board_card_markdown_codec.dart` から `../skills/skill_frontmatter_codec.dart` への `board -> skills` 横断依存が 0 件になること。 | 自動テスト（`packages/agent_drivers/test/` の共通基盤単体テスト＋既存ストア／ドライバ回帰テスト）および `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（`E3-1`〜`E3-5`）で検証し、`board -> skills` 依存解消と 8 箇所統一を実装確認 / **E1 + E3** |
| `REQ-04` | **コマンド分割・実行名正規化・プライベート IP 判定・Win32 Job Object を共通基盤へ統一し、仕様乖離を修正する**。<br>根拠: 監査レポート Phase 1 #3・#4、`sys_exec_classifier.dart`・`anti_git_habit_guard_hook.dart`・`ssrf_guard.dart`・`win32_job_exec_driver.dart`・`stdio_mcp_client.dart`・`wire_command_splitter.dart` の実コード確認。 | 1. `ShellTokenizer` / 実行名正規化を `packages/agent_drivers/lib/src/common/` に新設し、`SysExecClassifier`・`AntiGitHabitGuardHook` の重複トークナイザ・実行名正規化を統合すること。これにより `AntiGitHabitGuardHook` が `.com` 拡張子・末尾ドット反復（例: `git..` / `git.exe.`）・`env -C <dir>` オプションを正しく正規化・スキップして生 `git` / `jj` を遮断できること。<br>2. `IpAddressGuard` を `packages/agent_drivers/lib/src/common/` に新設し、`SsrfGuard` と `SysExecApprovalScope` が同一のプライベート／予約 IP 判定ロジックを使用すること（`SysExecApprovalScope` 固有の不完全な判定を廃止）。<br>3. `Win32JobObject` を `packages/agent_drivers/lib/src/common/` に新設し、`Win32JobExecDriver` と `StdioMcpTransport` の Win32 Job Object FFI 実装を共有すること（既存の子プロセスツリー強制終了・クリーンアップ挙動を維持）。<br>4. `splitWireCommandArgs`（`packages/agent_acp/lib/src/wire/wire_command_splitter.dart`）が `"..."` 内で `\"` のみをエスケープし、`\\` を潰さず保持する Windows パス互換挙動で `SysExecCommandNormalizer.splitQuotedCommand` と整合すること。 | 自動テスト（`packages/agent_drivers/test/`, `packages/agent_acp/test/`）で (a) `AntiGitHabitGuardHook` の `git.com` / `git..` / `env -C <dir> git status` 遮断、(b) `IpAddressGuard` / `SysExecApprovalScope` / `SsrfGuard` の IP 判定一致、(c) Win32 Job Object 関連既存テスト合格、(d) `splitWireCommandArgs` の `"C:\dir\\"` 等の Windows パス保持と既存テスト合格を検証 / **E1** |
| `REQ-05` | **CLI / Daemon 起動解決を `wire/` へ統一し、未参照の旧 `step1_harness` を整理する**。<br>根拠: 監査レポート Phase 1 #4、`[D-915]`、`acp_cli_runner.dart`・`kanban_cli_runner.dart`・`packages/agent_runtime/bin/step1_harness.dart` の実コード確認。 | 1. `packages/agent_acp/lib/src/wire/` に Pure-Wire 準拠の共通デーモン起動解決（`SharedDaemonLauncher` 等）を配置し、`AcpCliRunner.resolveDaemonLaunch` と `KanbanCliRunner.resolveDaemonLaunch` の両方がこれを利用すること。<br>2. 両 CLI で `[D-915]` の起動解決規則（①明示 `--daemon` は fail-closed、②Dart VM 時は親ディレクトリ遡及探索による `devScript -> buildExe -> siblingExe`、③AOT `.exe` 時は `siblingExe -> buildExe`）が一致して動作すること。<br>3. `KanbanCliRunner` が `--max-context-tokens` および `--mcp-server` をデーモン起動引数へ正しく転送すること（`AcpCliRunner` の既存転送オプションもすべて維持）。<br>4. `E3-4`（`kanban/*` のエンジン非依存）および `E3-5`（3 本の CLI バイナリ純度）が全件 pass すること。<br>5. 未参照の `packages/agent_runtime/bin/step1_harness.dart` が削除され、`packages/agent_runtime/pubspec.yaml` から不要な `args` 依存が削除されていること。全 4 パッケージで `dart analyze` および `dart test` がグリーンであること。 | 自動テスト（`packages/agent_acp/test/` の CLI / Kanban 起動解決テスト、`stage3_architecture_and_purity_test.dart` の `E3-1`〜`E3-5`）およびワークスペース全体の `dart analyze` / `dart test` 実行で検証 / **E1 + E3** |

### 検証範囲の要約
- **合格必須**:
  - 全 REQ（`REQ-01`〜`REQ-05`）に対する `E1` 自動テスト（新規追加・更新テスト＋4 パッケージの回帰テスト `dart test`、`dart analyze`、および `stage3_architecture_and_purity_test.dart` の `E3-1`〜`E3-5`）。
  - 構造的要件（ソートキャッシュ、多重 `redactJson` 整理、`ensureAgentOsGitignoreSync` 初回化、8 箇所統一、`board -> skills` 依存解消、`step1_harness.dart` / `args` 削除）に対する `E3` コード確認。
- **対象外**:
  - 実 LLM API 課金を伴う長時間 E2E、性能ベンチマーク計測、新規 AOT `.exe` リリース配布。
  - ※`stage3_architecture_and_purity_test.dart` 後半の AOT 3 バイナリ実行グループは既存の `build/*.exe` の状態に依存するため、設計・確認手順（§6〜§7）で `E3-1`〜`E3-5` テスト群と AOT ビルド有無の扱いを確認する。

---

## 5. 不明点・設計で吸収する前提

今回の Phase 1 対象項目はいずれも既存仕様（`[D-004]`, `[D-014]`, `[D-301]..[D-324]`, `[D-817]`, `[D-915]`）および合意済み監査レポート Phase 1 に基づく不具合修正・内部共通化であり、**利用者の製品判断待ち（ブロッキング）はなし**とする。以下の技術的詳細は設計フェーズ（`fm-dev-architect`）で確定し、§6（変更方法・設計）および §7（確認手順）へ記述する。

1. **Kanban 経路の `redactJson` 境界設計（`REQ-01`）**
   - `KanbanAcpBridge`（イベント送出元）と `KanbanServer`（HTTP / WebSocket 出力境界）のどちらを正規のマスク境界とするか、および未マスク経路（エラー応答・スナップショット・個別イベント）が 1 つも残らない保証構造を設計で明記する。
2. **`AuditLogger` の失敗時挙動と `SyscallGate.invoke` 防御時の扱い（`REQ-02`）**
   - `_enqueueAppend` でのポイズニング防止パターン（呼び出し元へは元の例外を返しつつ、内部 `_writeChain` は `.catchError((_) {})` 等で回復させる方式）、`SyscallGate.invoke` の `finally` で `logSyscall` が失敗した場合のフォールバック（`stderr` 等への出力は `E3-1` / `E3-3` に抵触しない範囲か、あるいは静穏捕捉／コールバック通知とするか）を設計で確定する。
   - `AuditLogger` がキャッシュする「`ensureAgentOsGitignoreSync` 実行済みフラグ」のライフサイクル（インスタンス単位か `workspaceHostRoot` 単位か）を設計で確定する。
3. **`AsyncMutex` の共有範囲と `E3-2` 互換（`REQ-03`）**
   - `packages/agent_drivers/lib/src/common/async_mutex.dart` へ移設した上で、`jj_driver.dart` からは export / import して既存の公開 API（`package:agent_drivers/agent_drivers.dart` 経由の `AsyncMutex` 参照）と `final AsyncMutex _mutex` 宣言 1 件（`E3-2`）を維持する。`StdioMcpTransport` や `JsonlDirtySwapStore` への適用方法を設計で確定する。
4. **`agent_drivers/lib/src/common/` の公開境界と `agent_runtime` からの利用（`REQ-03`）**
   - `HostPathUtils` 等を `agent_runtime`（例: `board_coordinator.dart`）からも再利用する場合、`packages/agent_drivers/lib/agent_drivers.dart` から必要なシンボルを export するか、`src/common/` 経由の参照とするかを設計で明確化する。
5. **`SharedDaemonLauncher` の配置と既存型互換（`REQ-05`）**
   - `AcpCliRunner` の `DaemonLaunchSpec` と `KanbanCliRunner` の `KanbanDaemonLaunchSpec` を `lib/src/wire/shared_daemon_launcher.dart`（仮）の共通型へ統一する際、既存テストが参照するクラス名・メソッド署名（`resolveDaemonLaunch` の名前付き引数等）との互換（`typedef` やラッパー維持）を設計で明記する。

---

## 6. 変更方法・設計

本節では §1〜§5 の要求（`REQ-01`〜`REQ-05`）を実現する構造・インターフェース・失敗時および状態失効後の振る舞い・互換性維持策を定める。各設計項目は不変の安定 ID（`D-1201`〜`D-1212`）で追跡する。

### 6.1 秘密マスク整合・キャッシュ・出力境界整理（`REQ-01`）

D-1201: `SecretRedactor` / `WireSecretRedactor` の登録秘密ソートキャッシュと `[D-817] §5.3` 暗号署名保護整合
- **対応 REQ**: `REQ-01`
- **変更対象ファイル**:
  - `packages/agent_kernel/lib/src/audit_logger.dart`（`SecretRedactor`）
  - `packages/agent_acp/lib/src/wire/wire_redactor.dart`（`WireRedactor`, `WireSecretRedactor`）
- **構造と IF**:
  1. **登録秘密ソートキャッシュ**:
     - `SecretRedactor` および `WireSecretRedactor` に `List<String>? _sortedSecretsCache;` フィールドを追加する。
     - `registerSecret(String? secret)` で `_registeredSecrets.add(trimmed)` が `true` を返した（新規追加された）場合のみ `_sortedSecretsCache = null;` としてキャッシュを失効させる（重複登録時は不要な失効を行わない）。
     - 内部ゲッタ `List<String> get _sortedSecrets` は `_sortedSecretsCache ??= (_registeredSecrets.toList(growable: false)..sort((a, b) => b.length.compareTo(a.length)))` を返し、`redactString` は毎回 `_sortedSecrets` を反復する。
     - **状態失効と再生成**: `registerSecret` / `registerFromEnvironment` による新規秘密登録がキャッシュの唯一の失効条件であり、次回 `redactString` 呼び出し時に長さ降順ソート済みリストが遅延再生成される。これにより、後から追加登録された長い秘密（既存秘密を部分文字列として含む秘密を含む）も即座に優先マスクされる。
  2. **`WireSecretRedactor.redactJson` への `[D-817] §5.3` 反映**:
     - `WireRedactor` インターフェースの `redactJson` 署名は既存互換のため `dynamic redactJson(dynamic value, {String? keyName});` のまま維持し、`WireSecretRedactor.redactJson` の実装はオプショナル名前付き引数 `bool inEncryptedReasoningObject = false` を追加する（`SecretRedactor.redactJson` と完全同一の署名・挙動）。
     - `WireSecretRedactor` に `static const Set<String> _preservedOpaqueBlobFieldNames = <String>{'signature', 'thoughtSignature', 'thought_signature', 'encrypted_content'};` を追加する。
     - `redactJson` の先頭で `keyName != null && (_preservedOpaqueBlobFieldNames.contains(keyName) || (inEncryptedReasoningObject && keyName == 'data'))` を判定し、該当時は `value` を未加工（バイト単位保持）で返す。
     - `value is Map` の再帰時に `final isEncryptedReasoning = value['type'] == 'reasoning.encrypted';` を評価し、子要素へ `inEncryptedReasoningObject: isEncryptedReasoning` を伝播する。
- **採用理由・見送り代案**:
  - `WireSecretRedactor` は `E3-4`（Pure-Wire 制約）により `agent_kernel` を import できないため、`agent_kernel` からの共有ではなく同一規則の同期実装を採用する（新規 `agent_wire` パッケージ分離は Phase 3 対象外）。
  - 登録時即時ソートではなく遅延キャッシュ（`registerSecret` で無効化）を採用したのは、`registerFromEnvironment` で多数キーを一括登録した際の $O(N^2 \log N)$ 再ソートを避けるため。

D-1202: `KanbanAcpBridge` / `KanbanServer` の単一マスク境界設計と過剰多重 `redactJson` 整理
- **対応 REQ**: `REQ-01`
- **変更対象ファイル**:
  - `packages/agent_acp/lib/src/kanban/kanban_acp_bridge.dart`
  - `packages/agent_acp/lib/src/kanban/kanban_server.dart`
- **出力境界と単一責務ルール**:
  - すべての外部出力経路を以下の 3 つの正規マスク境界に整理し、重複走査を排除しつつ未マスク経路を 0 件に保証する。
    1. **HTTP JSON 応答境界**: `KanbanServer._sendJson(HttpResponse, int, Object?)` を唯一のマスク境界とする（`response.write(jsonEncode(_bridge.redactor.redactJson(body)))` を維持）。これにより、呼び出し元である `_handleHttpRequest` の `FormatException` / `catch (e)` 応答（現行 L223, L229）および `_sendRpcError`（現行 L602, L605）で行っていた事前 `redactString` / `redactJson` は削除し、生データを `_sendJson` へ渡す。
    2. **WebSocket イベント配信境界**: `KanbanAcpBridge._emitEvent(Map<String, dynamic> event)` をイベントストリームの単一マスク境界として維持する（`bridge.events` を直接購読するテストや呼び出し元の安全性を担保するため）。`KanbanServer._broadcastWs(Map<String, dynamic> event)` は `_bridge.events.listen(_broadcastWs)` からのみ呼ばれるため、`_broadcastWs` 内の重複 `redactJson`（現行 L614）を削除し `jsonEncode(event)` のみを行う。
    3. **WebSocket 初期スナップショット／接続時エラー境界**: `_handleHttpRequest` の `/ws` 接続直後（現行 L175 `redactJson(snapshot)`、L181 `redactString(e.toString())`）および `stderr` ログ出力（L96, `kanban_acp_bridge.dart` L110）は `_sendJson` / `_emitEvent` を経由しない独立境界であるためそのまま維持する。
- **失敗時・安全不変条件**:
  - `KanbanServer` 内で `_broadcastWs` を `_bridge.events` 以外の経路から直接呼ぶことを禁止（コメントで契約明記）。HTTP 応答は常に `_sendJson`（または固定リテラルを返す `_sendForbidden` / HTML 静的アセット応答）経由とする。

---

### 6.2 ポイズニング防止と `AuditLogger` / `SyscallGate` / `IoPayloadCapper` 安全化（`REQ-02`）

D-1203: `AuditLogger._enqueueAppend` ポイズニング防止・`.gitignore` 初回キャッシュ化・`SyscallGate.invoke` 監査例外防御
- **対応 REQ**: `REQ-02`
- **変更対象ファイル**:
  - `packages/agent_kernel/lib/src/audit_logger.dart`
  - `packages/agent_kernel/lib/src/syscall_gate.dart`
- **構造と IF**:
  1. **`AuditLogger._enqueueAppend` のポイズニング防止**:
     - `_writeChain` に直接エラー付き Future を代入する現行実装を改め、以下 2 本の Future を分離する：
       ```dart
       Future<void> _enqueueAppend(String filePath, String jsonLine) {
         final result = _writeChain.then((_) async {
           _ensureGitignoreOnce();
           final dir = Directory(sessionLogDirPath);
           if (!dir.existsSync()) {
             await dir.create(recursive: true);
           }
           final file = File(filePath);
           await file.writeAsString(
             '$jsonLine\n',
             mode: FileMode.append,
             encoding: utf8,
             flush: true,
           );
         });
         // Keep internal chain alive after an I/O error while propagating the original
         // error to the caller of logSyscall/logLlmIo.
         _writeChain = result.catchError((Object _, StackTrace __) {});
         return result;
       }
       ```
     - **失敗時の振る舞い**: 失敗した呼び出し元（`await logger.logSyscall(...)`）には元の例外（`FileSystemException` 等）がそのまま通知される一方、内部 `_writeChain` は正常完了へ回復するため、後続の `logSyscall` / `logLlmIo` / `flush` はポイズニングされず順序通り実行される。
     - **テスト容易性**: `AuditLogger` コンストラクタに既存の公開 API と互換なオプショナル引数 `Future<void> Function(String filePath, String line)? writeLineOverride`（既定 `null`＝通常の `File.writeAsString`）またはサブクラス／ディレクトリ権限による故障注入をサポートする。`writeLineOverride` を設ける場合でも本番デフォルト経路は一切変わらず、`E3-1` / `E3-5` に抵触しない（CLI フラグではなく純粋な Dart コンストラクタ DI）。
  2. **`ensureAgentOsGitignoreSync` の初回実行キャッシュ化**:
     - `AuditLogger` インスタンスに `bool _gitignoreEnsured = false;` フィールドを追加する。
     - ヘルパ `void _ensureGitignoreOnce()` は `if (_gitignoreEnsured) return; ensureAgentOsGitignoreSync(workspaceHostRoot); _gitignoreEnsured = true;` とする。
     - コンストラクタ内の `ensureAgentOsGitignoreSync(workspaceHostRoot)` も `_ensureGitignoreOnce()` 経由とする。ただしコンストラクタ実行時に失敗するケースや、初回書き込み前に例外が起きた場合は `_gitignoreEnsured` を `true` に**しない**（成功時のみキャッシュ）。
     - **キャッシュ粒度の採用理由**: `static` なグローバルキャッシュではなくインスタンス単位（`AuditLogger` ごと）とする。テストで同一パスに一時ディレクトリを作成・削除・再作成するケースや複数 `workspaceHostRoot` を扱うケースで状態汚染が起きず、かつ 1 セッション中の数千回のログ追記で同期 I/O を 1 回に削減できるため。
     - **状態失効時の扱い**: セッション実行中に外部から `.agent_os/.gitignore` が削除されても、ログファイル自体は `dir.create(recursive: true)` で継続書き込み可能であり、次回新規 `AuditLogger` 生成時に `.gitignore` が再生成される。
  3. **`SyscallGate.invoke` `finally` での監査ログ例外防御**:
     - `SyscallGate` コンストラクタに既存の公開 API 互換で任意のオブザーバ `void Function(Object error, StackTrace stackTrace)? onAuditError`（既定 `null`）を追加可能とする。
     - `SyscallGate.invoke` の `finally` ブロック内の `await auditLogger.logSyscall(...)`（現行 L867）を `try { await auditLogger.logSyscall(...); } catch (e, st) { onAuditError?.call(e, st); }` で保護する。
     - **失敗時の振る舞い**: `auditLogger.logSyscall` が `FileSystemException` 等を送出しても `finally` から例外が漏れず、`invoke` は本来の `SyscallResult` をそのまま呼び出し元へ返す。`stdout` には一切出力しない（`E3-1` / `E3-3` 準拠）。`onAuditError` 自体が例外を投げても潰れるよう内側で防御する。

D-1204: `AuditLogger._safeSessionId` と `IoPayloadCapper._writeSpillFile` のパストラバーサル防止サニタイズ
- **対応 REQ**: `REQ-02`
- **変更対象ファイル**:
  - `packages/agent_kernel/lib/src/audit_logger.dart`
  - `packages/agent_kernel/lib/src/io_payload_capper.dart`
- **仕様**:
  - `agent_kernel` 内に共通のサニタイズ関数（`audit_logger.dart` または `io_payload_capper.dart` にパッケージ内部関数 `String sanitizeAgentOsPathSegment(String raw, {String fallback = '_'})` を定義し両者で共有）を設ける。
  - サニタイズ規則:
    1. `raw.trim()` に対して `RegExp(r'[^a-zA-Z0-9_.-]')` を `'_'` へ置換する。
    2. 置換結果が空文字、または `'.'`、または `'..'`、または全文字が `'.'` のみ（例: `'...'`）である場合、または先頭・末尾のドットで Windows パス解釈が変わり得るケース（`cleaned == '.' || cleaned == '..' || RegExp(r'^\.+$').hasMatch(cleaned)`）は `fallback`（`AuditLogger` / `IoPayloadCapper` の `sessionId` は `'default'` または `'_'`、`syscallName` は `'syscall'`、`fieldSuffix` は空文字のまま）へ置換する。具体的には既存の `JsonlDirtySwapStore.safeSessionId` と整合させ、`sessionId` が空またはドットのみ（`'.'`, `'..'`, `'...'`）の場合は `'_'`（あるいは `'session'`—既存テストと衝突しない `'_'`）を返す。さらに念のため結果に `'..'` が含まれる場合は `cleaned.replaceAll('..', '_')` とし、末尾のドットも `replaceAll(RegExp(r'\.+$'), '_')` で除去する（Windows ファイルシステムでの末尾ドット正規化対策）。
    3. 適用箇所:
       - `AuditLogger._safeSessionId`（`.agent_os/logs/<safeSessionId>/`）
       - `IoPayloadCapper._writeSpillFile` の `safeSession`（`.agent_os/io_spill/<safeSession>/`）、`safeSyscall`、`safeSuffix`（`fieldSuffix` が空なら従来通り `''`、非空ならサニタイズして `'_$safeSuffix'`）。
  - **保証**: サニタイズ後の `sessionLogDirPath` および `spillDir.path` は常に単一の安全なディレクトリ名となり、`.agent_os/logs/` および `.agent_os/io_spill/` の親ディレクトリへ逸脱しない。

D-1205: `StdioMcpTransport._writeJsonLine` の `AsyncMutex` 置換による Future ポイズニング解消
- **対応 REQ**: `REQ-02`, `REQ-03`
- **変更対象ファイル**:
  - `packages/agent_drivers/lib/src/mcp/stdio_mcp_client.dart`
- **構造と振る舞い**:
  - `StdioMcpTransport` の `Future<void> _stdinWriteChain = Future<void>.value();` を `final AsyncMutex _stdinWriteMutex = AsyncMutex();`（`[D-1207]` の `src/common/async_mutex.dart`）へ置換する。
  - `_writeJsonLine(Map<String, dynamic> payload)` は接続前チェックの後、`_stdinWriteMutex.synchronized(() async { ... })` 内で `isConnected` 再確認・`proc.stdin.write(encoded)`・`await proc.stdin.flush()` を実行する。
  - **失敗時の振る舞い**: `proc.stdin.write` / `flush` または切断チェックで例外が発生した場合、該当呼び出し元へ例外を返しつつ、`AsyncMutex.synchronized` の `finally` によりロックが確実に解放され、後続の書き込み試行が前回の失敗を引きずらない（ポイズニングゼロ）。

---

### 6.3 `packages/agent_drivers/lib/src/common/` 共通基盤抽出（`REQ-03`）

D-1206: `AtomicFileWriter` の新設と全 8 箇所のアトミック書込統一
- **対応 REQ**: `REQ-03`
- **新規ファイル**:
  - `packages/agent_drivers/lib/src/common/atomic_file_writer.dart`
- **差し替え対象 8 ファイル**:
  1. `packages/agent_drivers/lib/src/board/board_card_store.dart`
  2. `packages/agent_drivers/lib/src/skills/shared_skill_promoter.dart`
  3. `packages/agent_drivers/lib/src/session/session_snapshot_store.dart`
  4. `packages/agent_drivers/lib/src/jobs/background_job_store.dart`
  5. `packages/agent_drivers/lib/src/skills/skill_mutation_driver.dart`
  6. `packages/agent_drivers/lib/src/skills/skill_telemetry_updater.dart`
  7. `packages/agent_drivers/lib/src/skills/bootstrap_commit_driver.dart`
  8. `packages/agent_drivers/lib/src/fs/host_fs_driver.dart`（`_atomicWriteBytes` 内部で `AtomicFileWriter.writeBytesAtomic` を呼び、`FileSystemException` を従来通り `SyscallError(code: eio, reason: 'FILE_WRITE_FAILED', ...)` へ変換する）
- **IF と実装仕様**:
  ```dart
  typedef AtomicRenameFn = Future<void> Function(File tmpFile, String targetPath);

  final class AtomicFileWriter {
    const AtomicFileWriter._();

    static int _counter = 0;
    static const List<int> defaultRetryDelaysMs = <int>[15, 40, 80, 150];

    static Future<void> writeStringAtomic(
      String targetPath,
      String content, {
      Encoding encoding = utf8,
      bool createParentDirs = true,
      List<int> retryDelaysMs = defaultRetryDelaysMs,
      AtomicRenameFn? renameOverride,
    });

    static Future<void> writeBytesAtomic(
      String targetPath,
      List<int> bytes, {
      bool createParentDirs = true,
      List<int> retryDelaysMs = defaultRetryDelaysMs,
      AtomicRenameFn? renameOverride,
    });
  }
  ```
- **一時ファイル命名規則（既存ストア互換）**:
  - `$targetPath.tmp.$pid.${DateTime.now().microsecondsSinceEpoch}.${++_counter}` を使用する。
  - `board_card_store.dart` L205 の `baseName.contains('.tmp.')` フィルタおよび `background_job_store.dart` の `.json` フィルタと完全互換であり、かつ単調増加カウンタ `++_counter` により同一マイクロ秒内の並列書き込みでも一時ファイル名が衝突しない。
  - `host_fs_driver.dart` は従来 `.agent_os_tmp_...` を使用していたが、一時ファイルは同一ディレクトリ内で即座に `rename`（失敗時は即削除）されるため `$targetPath.tmp.<pid>.<us>.<seq>` へ統一しても外部仕様に影響しない。
- **失敗時の振る舞い**:
  - `writeStringAtomic` / `writeBytesAtomic` ともに、`tmpFile.rename(targetPath)`（または `renameOverride`）が `FileSystemException` を投げた場合、`retryDelaysMs`（既定 `[15, 40, 80, 150]` ms）に従って最大 4 回リトライする。
  - 書き込みまたは最終リトライ後の `rename` が失敗した場合は、必ず `try { if (tmpFile.existsSync()) tmpFile.deleteSync(); } catch (_) {}` で `.tmp` を削除してから元の `FileSystemException` を `rethrow` する。

D-1207: `AsyncMutex` の `src/common/async_mutex.dart` 移設と `E3-2` 互換維持
- **対応 REQ**: `REQ-03`, `REQ-02`
- **新規・変更対象ファイル**:
  - 新規: `packages/agent_drivers/lib/src/common/async_mutex.dart`
  - 変更: `packages/agent_drivers/lib/src/jj/jj_driver.dart`
  - 変更: `packages/agent_drivers/lib/src/mcp/stdio_mcp_client.dart`（`[D-1205]`）
  - 変更: `packages/agent_drivers/lib/src/memory/jsonl_dirty_swap_store.dart`
  - 変更: `packages/agent_drivers/lib/agent_drivers.dart`（必要に応じて export）
- **構造と互換性**:
  - `jj_driver.dart` 先頭（L11-39）の `AsyncMutex` クラス定義を `src/common/async_mutex.dart` へ移設する（`isLocked` ゲッタ、厳格 FIFO `synchronized<T>(Future<T> Function() action)`、`finally` によるポイズン安全解放を維持）。
  - `jj_driver.dart` は `import '../common/async_mutex.dart';` と `export '../common/async_mutex.dart';` を記述し、かつ `JjDriver` クラス内の `final AsyncMutex _mutex;` 宣言（ちょうど 1 件）をそのまま維持する。これにより `E3-2`（`RegExp(r'final\s+AsyncMutex\s+_mutex\b')` の一致数 == 1）および `package:agent_drivers/agent_drivers.dart` / `fs_jj_drivers.dart` 経由の既存 `AsyncMutex` 公開 API を 100% 維持する。
  - `JsonlDirtySwapStore` の `Future<void> _writeChain` も `final AsyncMutex _writeMutex = AsyncMutex();` へ置換し、`writeBackTurnGroups` は `_writeMutex.synchronized(...)`、`readSwappedPages`（および先行書込待機箇所）は `_writeMutex.synchronized(() async {})` で先行書込完了を待機する（例外時もポイズニングしない）。

D-1208: `HostPathUtils`・`Utf8TextGuard`・`YamlFrontmatterParser` の `src/common/` 新設と重複・横断依存解消
- **対応 REQ**: `REQ-03`
- **新規ファイル**:
  1. `packages/agent_drivers/lib/src/common/host_path_utils.dart`（`HostPathUtils`）
  2. `packages/agent_drivers/lib/src/common/utf8_text_guard.dart`（`Utf8TextGuard`）
  3. `packages/agent_drivers/lib/src/common/yaml_frontmatter_parser.dart`（`YamlFrontmatterParser`）
- **公開境界（`agent_runtime` からの利用）**:
  - `packages/agent_drivers/lib/agent_drivers.dart` に `export 'src/common/host_path_utils.dart';`（および `export 'src/common/async_mutex.dart';`）を追加し、`packages/agent_runtime/lib/src/board_coordinator.dart` が `package:agent_drivers/agent_drivers.dart` 経由で `HostPathUtils.pathsEqual` を利用できるようにする（`src/` 内部パスへの直接 import を避ける）。
- **各共通基盤の IF と差し替え対象**:
  1. **`HostPathUtils`**（`src/common/host_path_utils.dart`）:
     - `static String stripExtendedLengthPrefix(String raw)`: `\\?\UNC\` / `\??\UNC\` → `\\...`、`\\?\` / `\??\` → 4 文字除去（現行 `JjRepositoryIdentity.stripExtendedLengthPrefix` と同一）。
     - `static String normalizePath(String rawPath, {bool makeAbsolute = false})`: `stripExtendedLengthPrefix` → 必要に応じて `p.absolute` → `p.normalize`。
     - `static String resolveRealPath(String rawPath)`: `FileSystemEntity.typeSync` に応じて `Directory(rawPath).resolveSymbolicLinksSync()` または `File(rawPath).resolveSymbolicLinksSync()` を実行し、`stripExtendedLengthPrefix` + `p.normalize` を適用して返す（`FileSystemException` はそのまま伝播）。
     - `static String platformKey(String normalizedPath)`: `Platform.isWindows ? normalizedPath.toLowerCase() : normalizedPath`。
     - `static bool pathsEqual(String a, String b, {bool makeAbsolute = false})`: 両辺に `normalizePath(..., makeAbsolute: makeAbsolute)` を適用して `platformKey` で比較。
     - `static bool isWithinDirectory(String candidate, String parentDir)`: `pathsEqual` 一致または `platformKey` の区切り文字付き前方一致（現行 `ExecutionRootsResolver._isWithinDirectory` と同一）。
     - **差し替え対象**:
       - `execution_roots_resolver.dart`（`_pathsEqual`, `_isWithinDirectory`）
       - `exec_policy_config.dart`（`_pathsEqual`）
       - `jj_repository_identity.dart`（`stripExtendedLengthPrefix` は `HostPathUtils.stripExtendedLengthPrefix` への薄い委譲として公開維持、`_platformKey`）
       - `llm_env_loader.dart`（`_pathsEqual`）
       - `models_config.dart`（`_pathsEqual`）
       - `packages/agent_runtime/lib/src/board_coordinator.dart`（`_pathsEqual` → `HostPathUtils.pathsEqual(a, b, makeAbsolute: true)`）
       - `skill_directory_loader.dart`（L278, L358, L404 の `resolveSymbolicLinksSync()` を `HostPathUtils.resolveRealPath(...)` へ置換し `\\?\` 未除去乖離を解消）
       - `host_fs_driver.dart`（L1578, L1628 の `resolveSymbolicLinksSync()` を `HostPathUtils.resolveRealPath(...)` へ置換し `\\?\` 未除去乖離を解消）
  2. **`Utf8TextGuard`**（`src/common/utf8_text_guard.dart`）:
     - `static bool containsNulByte(List<int> bytes)`: `for (final b in bytes) { if (b == 0) return true; } return false;`
     - `static String? tryDecodeStrictUtf8(List<int> bytes, {bool rejectNulByte = true})`: `rejectNulByte && containsNulByte(bytes)` なら `null`。`utf8.decode(bytes, allowMalformed: false)` を試行し、`FormatException` 時は `null` を返す。
     - `static String decodeStrictUtf8OrThrow(List<int> bytes, {bool rejectNulByte = true})`: NUL バイト含有時は `const FormatException('Binary NUL byte detected in UTF-8 text.')`、不正 UTF-8 は `utf8.decode` の `FormatException` を送出。
     - **差し替え対象（6 箇所）**: `host_fs_driver.dart`, `web_fetch_driver.dart`, `skill_directory_loader.dart`, `shared_skill_promoter.dart`, `board_card_store.dart`, `jj_driver.dart`（および `jj_repository_identity.dart`）。各呼び出し元が返すべき既存のエラー型・エラーコード・メッセージ（例: `BINARY_FILE_NOT_SUPPORTED` / `INVALID_UTF8` 等）は呼び出し元で維持し、バイト検査・デコード判定本体だけを `Utf8TextGuard` へ集約する。
  3. **`YamlFrontmatterParser`**（`src/common/yaml_frontmatter_parser.dart`）:
     - データ型 `YamlFrontmatterSplit`: `{bool hasFrontmatter, String? yamlSource, String bodyMarkdown}`。
     - `static String stripBomAndNormalizeNewlines(String raw)`: 先頭 `\uFEFF` 除去＋`\r\n`/`\r` → `\n`。
     - `static YamlFrontmatterSplit split(String rawContent, {bool trimFenceLines = false})`:
       - 開きフェンス `---`（`trimFenceLines ? line.trim() : line.trimRight()`）で開始しない場合は `hasFrontmatter: false, bodyMarkdown: normalized` を返す。
       - 閉じフェンス（`---` または `...`）が見つからない場合は `FormatException('Unterminated YAML frontmatter block.')` を送出。
       - 見つかった場合は `yamlSource`（1 行目〜閉じフェンス直前）と `bodyMarkdown`（閉じフェンスの次行以降）を返す。
     - `static String stripAllLeadingFrontmatter(String rawMarkdown)`: `SkillFrontmatterCodec.stripLeadingFrontmatter` 相当の反復除去。
     - `static dynamic unwrapYamlValue(dynamic value)`: `YamlMap` → `Map<String, dynamic>`、`YamlList` → `List<dynamic>` の再帰変換。
     - `static Map<String, dynamic> parseYamlMap(String yamlSource)`: `loadYaml` + `unwrapYamlValue` + Map 型チェック（空 YAML や非 Map・`YamlException` 時は `FormatException`）。
     - **差し替え対象（3 箇所）と依存解消**:
       - `skill_frontmatter_codec.dart`: 内部の BOM/改行/フェンス分割/`unwrapYamlValue` を `YamlFrontmatterParser` へ委譲（公開 `SkillFrontmatterCodec.unwrapYamlValue` 等は薄い委譲として維持）。
       - `persona_context_loader.dart`: `_extractFrontmatterMap` / `_parseYamlMap` の共通処理を `YamlFrontmatterParser` へ委譲し、失敗時は従来通り `SyscallResult.failure(EINVAL: INVALID_PERSONA_MANIFEST)` へ変換。
       - `board_card_markdown_codec.dart`: **`import '../skills/skill_frontmatter_codec.dart';` を完全削除**し、`import '../common/yaml_frontmatter_parser.dart';` へ変更する（`board -> skills` 横断依存 0 件）。`decode` のエラー型（`FormatException`）と既存メッセージ契約を維持する。

---

### 6.4 コマンド分割・実行名正規化・IP 判定・Win32 Job Object 統一（`REQ-04`）

D-1209: `ShellTokenizer`・`IpAddressGuard`・`Win32JobObject` の `src/common/` 新設と各ドライバ統合
- **対応 REQ**: `REQ-04`
- **新規ファイル**:
  1. `packages/agent_drivers/lib/src/common/shell_tokenizer.dart`（`ShellTokenizer`）
  2. `packages/agent_drivers/lib/src/common/ip_address_guard.dart`（`IpAddressGuard`）
  3. `packages/agent_drivers/lib/src/common/win32_job_object.dart`（`Win32JobObject`, `Win32Kernel32`）
- **各共通基盤の仕様と差し替え対象**:
  1. **`ShellTokenizer`**（`src/common/shell_tokenizer.dart`）:
     - `static List<String> splitQuotedCommand(String input, {bool allowUnterminatedQuote = false})`:
       - 現行 `SysExecCommandNormalizer.splitQuotedCommand` と同一の Windows パス互換規則（`"..."` 内は `\"` のみエスケープし `\\` は保持、`'...'` 内はそのまま）。
       - `allowUnterminatedQuote == false`（既定、`SysExecCommandNormalizer` 用）では未閉じクォート時に `FormatException` を送出、`true`（`AntiGitHabitGuardHook` の防御スキャン用）では末尾までトークンとして回収する。
     - `static String normalizeExecutableName(String rawCommand)`:
       - 現行 `ExecAllowRule.normalizeCommandName` と同一（小文字化→末尾ドット `.` と `.exe` / `.cmd` / `.bat` / `.ps1` / `.com` を変化しなくなるまで反復除去）。
     - `static String normalizeExecutableBasename(String rawToken)`:
       - `/`・`\` 区切りでベース名を切り出した後に `normalizeExecutableName` を適用。
     - `static int skipEnvWrapper(List<String> tokens, int startIndex)`:
       - `env` コマンド直後のオプション・環境変数代入をスキップし、実コマンド開始インデックスを返す。
       - 値を 1 トークン取るオプションとして `-u`, `--unset`, **`-C`, `--chdir`**, `-S`, `--split-string` を 2 トークン進め、`-C=/tmp` や `--chdir=/tmp` の `=` 結合形式および `-i` / `--ignore-environment` / `KEY=VAL` / その他 `-...` は 1 トークン進める。なお `-S <string>` / `--split-string=<string>` 内の埋め込みコマンド文字列も `AntiGitHabitGuardHook` 側で再帰検査できるよう、必要ならヘルパで抽出する（最低限 `env -C <dir> git status` および `env --chdir <dir> git status` で `<dir>` をコマンド本体と誤認せず `git` を確実に検出する）。
     - **差し替え対象**:
       - `exec_policy_config.dart`（`ExecAllowRule.normalizeCommandName` / `normalizeCommandBasename` を `ShellTokenizer` への委譲に変更）
       - `sys_exec_classifier.dart`（`SysExecCommandNormalizer.splitQuotedCommand` を `ShellTokenizer.splitQuotedCommand` への委譲に変更）
       - `anti_git_habit_guard_hook.dart`（`_tokenizeCommand`・`_normalizeExeBase`・`env` スキップを `ShellTokenizer` へ置換。これにより `git.com`・`git..`・`git.exe.`・`env -C /tmp git status` を確実に `HOOK_BLOCKED` にする）
  2. **`IpAddressGuard`**（`src/common/ip_address_guard.dart`）:
     - `static String normalizeHost(String rawHost)`: trim + lowercase + 末尾ドット反復除去。
     - `static bool isDisallowedHostname(String rawHost)`: 空文字、`localhost`、`*.localhost`、`*.local`、`*.internal` を `true`。
     - `static bool isPublicGlobalAddress(InternetAddress address)`: 現行 `SsrfGuard.isPublicGlobalAddress` の IPv4/IPv6 全範囲バイト検査（RFC 1918, Loopback, Link-Local/Metadata, CGNAT `100.64.0.0/10`, TEST-NET-1/2/3, Benchmarking, Multicast/Reserved, IPv6 ULA/Link-local/Site-local/Multicast/Documentation/IPv4-mapped/IPv4-compatible/6to4/Teredo/NAT64）をそのまま移設。
     - `static bool isDisallowedOriginHost(String rawHost)`: ゾーン付き（`%` 含有）、`isDisallowedHostname(rawHost)`、または `InternetAddress.tryParse(host)` が非 null かつ `!isPublicGlobalAddress(ip)` の場合に `true`。
     - **差し替え対象**:
       - `ssrf_guard.dart`（`SsrfGuard.isPublicGlobalAddress` は `IpAddressGuard.isPublicGlobalAddress` への公開委譲として維持し、内部の `_normalizeHost` / `_isDisallowedHostname` / バイト検査メソッドを `IpAddressGuard` へ移設）
       - `sys_exec_classifier.dart`（`SysExecApprovalScope._isDisallowedOriginHost` を `IpAddressGuard.isDisallowedOriginHost` 呼び出しに置換し、不完全な独自 `_isDisallowedIpv4Bytes` 等を削除）
  3. **`Win32JobObject`**（`src/common/win32_job_object.dart`）:
     - 現行 `win32_job_exec_driver.dart` の `Win32Kernel32` FFI バインディングおよび構造体（`JobObjectBasicLimitInformation`, `IoCounters`, `JobObjectExtendedLimitInformation`）を `src/common/win32_job_object.dart` へ移設し、`Win32JobObject` ライフサイクルラッパを提供する。
     - `Win32JobObject` の主要操作:
       - `static Win32JobObject create({Win32Kernel32? kernel32})`: `CreateJobObjectW` + `SetInformationJobObject`（`JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE` 設定）。失敗時は作成したハンドルを閉じて `Win32JobObjectException(operation, win32ErrorCode, message)` を送出。
       - `Future<bool> assignProcess(Process process)`: `OpenProcess` + `AssignProcessToJobObject` + `CloseHandle(hProc)` を実行。Win32 エラー `87`（`ERROR_INVALID_PARAMETER`）または `5`（`ERROR_ACCESS_DENIED`）発生時は現行仕様通り `await process.exitCode.timeout(const Duration(milliseconds: 50))` で短命プロセス終了競合を確認し、終了済みなら `false`（すでに終了したため割当不要）を返し、依然生存していれば `Win32JobObjectException` を送出する。
       - `void terminate({int exitCode = 137})`: ハンドル有効時のみ `TerminateJobObject`。
       - `void close()`: 冪等に `CloseHandle` しハンドルを `0` にリセット（二重クローズ防止）。
     - **差し替え対象**:
       - `win32_job_exec_driver.dart`（`export '../common/win32_job_object.dart';` により `Win32Kernel32`, `JobObjectBasicLimitInformation`, `IoCounters`, `JobObjectExtendedLimitInformation` をすべて再エクスポートして既存 `win32_job_exec_test.dart` のコンパイル互換を保証し、Job Object 生成・割当・強制終了・クローズを `Win32JobObject` へ委譲、`Win32JobObjectException` は従来通り `SyscallError` へ変換）
       - `stdio_mcp_client.dart`（重複する Job Object FFI 呼び出し・50ms 競合処理・`terminateJobObject`・`closeHandle` を `Win32JobObject` へ置換し、`Win32JobObjectException` を従来通り `McpTransportException` へ変換）

D-1210: `splitWireCommandArgs` の `"..."` 内 `\\` 保持・Windows パス互換整合
- **対応 REQ**: `REQ-04`
- **変更対象ファイル**:
  - `packages/agent_acp/lib/src/wire/wire_command_splitter.dart`
- **変更内容**:
  - `splitWireCommandArgs`（現行 L77-85）の `inDoubleQuote` 分岐で `if (next == '"' || next == '\\')` となっている条件を `if (next == '"')` に変更する（`SysExecCommandNormalizer.splitQuotedCommand` / `ShellTokenizer.splitQuotedCommand` と完全一致）。
  - これにより、`"C:\dir\\"` や `"\\server\share\tool.exe"` のような Windows パス中のバックスラッシュが潰されずそのまま保持されつつ、`"arg with \"quotes\""` のエスケープ二重引用符は従来通り `"` として解釈される。
  - **互換性**: 既存の `kanban_unit_and_security_test.dart` の `splitWireCommandArgs` テストおよび `parseWireMcpServerSpec` テストと完全互換。

---

### 6.5 CLI / Daemon 起動解決統一と旧ハーネス整理（`REQ-05`）

D-1211: `SharedDaemonLauncher`（Pure-Wire）新設と `AcpCliRunner` / `KanbanCliRunner` 起動解決・引数転送統一
- **対応 REQ**: `REQ-05`
- **新規・変更対象ファイル**:
  - 新規: `packages/agent_acp/lib/src/wire/shared_daemon_launcher.dart`（`E3-4` Pure-Wire 準拠: `dart:io` と `package:path/path.dart` のみ import）
  - 変更: `packages/agent_acp/lib/src/cli/acp_cli_runner.dart`
  - 変更: `packages/agent_acp/lib/src/kanban/kanban_cli_runner.dart`
- **IF と既存型互換**:
  - `shared_daemon_launcher.dart` に以下を定義する:
    ```dart
    class SharedDaemonLaunchSpec {
      const SharedDaemonLaunchSpec({
        required this.executable,
        required this.arguments,
      });

      final String executable;
      final List<String> arguments;
    }

    final class SharedDaemonLauncher {
      const SharedDaemonLauncher._();

      static SharedDaemonLaunchSpec? resolve({
        String? explicitDaemonPath,
        String? botHome,
        String? defaultModel,
        String? model,
        String? reasoningEffort,
        String? ollamaUrl,
        int? maxSteps,
        int? maxSyscalls,
        List<String> skillsDirs = const <String>[],
        int? maxContextTokens,
        List<String> mcpServerArgs = const <String>[],
        String? resolvedExecutableOverride,
        String? currentDirectoryOverride,
        Uri? scriptUriOverride,
      });
    }
    ```
  - **起動解決優先順位（`[D-915] §1.2` 準拠・両 CLI 共通）**:
    1. 明示 `--daemon` パスが非空の場合: 絶対パス正規化し、`File(resolved).existsSync()` が `false` なら `null`（fail-closed、フォールバック禁止）。
    2. `isDartVm = p.basenameWithoutExtension(resolvedExe).toLowerCase() == 'dart'` の場合:
       - `currentDir` および `scriptUri` から親ディレクトリへ最大 6 階層遡及して `packages/agent_acp/bin/agent_os_daemon.dart` または `bin/agent_os_daemon.dart`（同階層に `pubspec.yaml` あり）を探索。
       - 優先順: `devScript`（`executable: resolvedExe, arguments: ['run', devScript, ...extraArgs]`）→ `build/agent_os_daemon.exe` → `siblingExe`。
    3. スタンドアロン AOT `.exe` の場合:
       - 優先順: `siblingExe`（`p.dirname(resolvedExe)/agent_os_daemon.exe`）→ `build/agent_os_daemon.exe`。
    4. いずれも見つからない場合は `null` を返し、CLI 側で exit code `64` を返す。
  - **既存型・呼び出し互換**:
    - `acp_cli_runner.dart`: `typedef DaemonLaunchSpec = SharedDaemonLaunchSpec;` を公開維持し、`AcpCliRunner.resolveDaemonLaunch(...)` は既存の全名前付き引数（＋テスト用 `resolvedExecutableOverride`, `currentDirectoryOverride`, `scriptUriOverride` を追加可能）をそのまま `SharedDaemonLauncher.resolve(...)` へ委譲する。
    - `kanban_cli_runner.dart`: `typedef KanbanDaemonLaunchSpec = SharedDaemonLaunchSpec;` を公開維持し、`KanbanCliRunner.resolveDaemonLaunch(...)` に `int? maxContextTokens` と `List<String> mcpServerArgs = const <String>[]` を追加して `SharedDaemonLauncher.resolve(...)` へ委譲する。
    - `KanbanCliRunner.run`（現行 L419-429）で `parsed.multiOption('mcp-server')`（トリム済み非空リスト）と `maxContextTokens` を `resolveDaemonLaunch` へ渡すように修正し、`--max-context-tokens` / `--mcp-server` のデーモン起動引数転送漏れを解消する。
  - **`E3-4` / `E3-5` 制約確認**:
    - `shared_daemon_launcher.dart` は `lib/src/wire/` に置き、`agent_kernel` / `agent_drivers` / `agent_runtime` / `package:agent_acp/agent_acp.dart` を一切 import しない（`E3-4` 準拠）。
    - バックドアフラグや SSRF 緩和フラグは一切追加しない（`E3-5` 準拠）。

D-1212: 未参照 `step1_harness.dart` 削除と `agent_runtime` の不要な `args` 依存削除
- **対応 REQ**: `REQ-05`
- **変更対象ファイル**:
  - 削除: `packages/agent_runtime/bin/step1_harness.dart`
  - 変更: `packages/agent_runtime/pubspec.yaml`（`dependencies:` から `args: ^2.5.0` を削除）
- **影響確認**:
  - `packages/agent_runtime/` 配下で `package:args` を参照するファイルは `bin/step1_harness.dart` のみ（実コード検索で確認済み）。
  - 削除後はワークスペースルートで `mise exec -- dart pub get` を実行し、`pubspec.lock` / `.dart_tool/package_config.json` を整合させた上で全 4 パッケージの `mise exec -- dart analyze` / `mise exec -- dart test` を確認する。

---

## 7. 確認手順・作業単位（WP）

### 7.1 作業単位（WP）分割

編集ファイル集合をパッケージ単位で完全に分離した 2 WP 構成とする。Windows 実環境では `dart` が PATH に存在しないため、すべての Dart CLI 実行は `mise exec -- dart ...` を使用する。

- **実行順序・共有ツリー安全契約**:
  - 共有作業ツリー上での `pubspec.lock` / `.dart_tool/package_config.json` 更新競合および途中コンパイル不整合を排除するため、**`WP-2`（`agent_drivers` + `agent_runtime`、`mise exec -- dart pub get` 含む）→ `WP-1`（`agent_kernel` + `agent_acp`）の順次実行**を標準とする。
  - 各 WP は担当外パッケージを編集せず、`WP-2` 完了・単体確認グリーンを確認した後に `WP-1` を開始する。

| 実行順 | WP | 目的・対応 REQ | 対象設計 ID | 編集範囲（排他） | 完了条件・単体確認コマンド |
| --- | --- | --- | --- | --- | --- |
| 1 | `WP-2` | `agent_drivers/lib/src/common/` 共通基盤 8 種の新設・全ドライバ置換・`StdioMcpTransport` ポイズニング解消・`agent_runtime` パス共有と旧 `step1_harness` 削除<br>対応 REQ: `REQ-02`（drivers 側）, `REQ-03`, `REQ-04`（drivers 側）, `REQ-05`（runtime 側） | `[D-1205]`, `[D-1206]`, `[D-1207]`, `[D-1208]`, `[D-1209]`, `[D-1212]` | `packages/agent_drivers/**`<br>`packages/agent_runtime/**`<br>（※`agent_kernel`, `agent_acp` は編集禁止） | 1. `mise exec -- dart pub get`（`agent_runtime/pubspec.yaml` の `args` 削除反映）<br>2. `mise exec -- dart analyze packages/agent_drivers packages/agent_runtime`<br>3. `mise exec -- dart test packages/agent_drivers`<br>4. `mise exec -- dart test packages/agent_runtime` |
| 2 | `WP-1` | `agent_kernel` と `agent_acp` の秘密マスク整合・ポイズニング防止・パストラバーサル対策・wire 分割修正・CLI/Daemon 起動解決統一<br>対応 REQ: `REQ-01`, `REQ-02`（kernel 側）, `REQ-04`（wire 側）, `REQ-05`（CLI/wire 側） | `[D-1201]`, `[D-1202]`, `[D-1203]`, `[D-1204]`, `[D-1210]`, `[D-1211]` | `packages/agent_kernel/**`<br>`packages/agent_acp/**`<br>（※`agent_drivers`, `agent_runtime` は編集禁止） | 1. `mise exec -- dart analyze packages/agent_kernel packages/agent_acp`<br>2. `mise exec -- dart test packages/agent_kernel`<br>3. `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart -N "Stage 3 E3"`<br>4. `mise exec -- dart test packages/agent_acp/test/kanban_unit_and_security_test.dart packages/agent_acp/test/kanban_workbench_server_test.dart packages/agent_acp/test/acp_cli_and_purity_test.dart packages/agent_acp/test/acp_reasoning_effort_and_cli_test.dart packages/agent_acp/test/acp_stage3_team_and_cli_test.dart packages/agent_acp/test/cli_context_inspect_and_bot_commands_test.dart` |

- **統合確認（`WP-2` → `WP-1` 完了後）**:
  - ルートで `mise exec -- dart pub get` → 全 4 パッケージ `mise exec -- dart analyze` → 全 4 パッケージ `mise exec -- dart test` → `stage3_architecture_and_purity_test.dart` の `Stage 3 E3`（`E3-1`〜`E3-5`）全件 pass を確認する。
  - ※`stage3_architecture_and_purity_test.dart` の後半グループ `Stage 3 E1 AOT 3-Binary Standalone & NDJSON Purity [D-324]` は `build/*.exe` の存在・鮮度に依存するため、本プラン（§3 対象外: 新規 AOT `.exe` リリース配布）では `Stage 3 E3`（`E3-1`〜`E3-5`）を必須ゲートとし、AOT 実行グループは `build/*.exe` が存在する環境での任意参考実行または対象外として扱う。

### 7.2 REQ 別確認手順・新規テストケース一覧

| REQ | 対象設計 ID | 対象テストファイル（追加／更新） | 必須検証ケース（`E1`）および実装確認点（`E3`） |
| --- | --- | --- | --- |
| `REQ-01` | `[D-1201]`, `[D-1202]` | `packages/agent_kernel/test/`（既存 audit_logger テストまたは新規 `secret_redactor_cache_test.dart`）<br>`packages/agent_acp/test/kanban_unit_and_security_test.dart`<br>`packages/agent_acp/test/kanban_workbench_server_test.dart` | **E1**:<br>1. `WireSecretRedactor.redactJson` が `signature`, `thoughtSignature`, `thought_signature`, `encrypted_content` および `{"type": "reasoning.encrypted", "data": "sk-or-v1-..."}` 内の `data` を未変更で保持し、同オブジェクト内の通常フィールド・秘密キー（`authorization`, `api_key` 等）・`type != 'reasoning.encrypted'` の `data` に含まれる登録秘密や Bearer/`sk-` トークンを `<REDACTED>` へマスクすること。<br>2. `SecretRedactor` / `WireSecretRedactor` で初期秘密（例: `secret1234`）登録後に長い秘密（例: `secret1234_longer_token`）を `registerSecret` で追加登録した直後、`redactString` が長い秘密全体を 1 個の `<REDACTED>` へマスクすること（キャッシュ失効確認）。<br>3. `KanbanServer` の HTTP 応答・HTTP エラー応答（`FormatException` / `WireJsonRpcException`）・WebSocket 初期スナップショット・WebSocket イベント配信のすべてで登録秘密が漏洩しないこと。<br>**E3**: `SecretRedactor` / `WireSecretRedactor` に `_sortedSecretsCache` があり `redactString` 内で毎回ソートしていないこと、`KanbanServer._broadcastWs`・`_sendRpcError`・`_handleHttpRequest` の重複 `redactJson` / `redactString` が整理されていること。 |
| `REQ-02` | `[D-1203]`, `[D-1204]`, `[D-1205]` | `packages/agent_kernel/test/`（既存 audit_logger / syscall_gate / io_payload_capper テストまたは新規 `audit_and_capper_resilience_test.dart`）<br>`packages/agent_drivers/test/mcp_driver_test.dart`（または新規 `stdio_mcp_poisoning_test.dart`） | **E1**:<br>1. `AuditLogger` で 1 回目の書き込みが例外失敗した後、呼び出し元は例外を受け取るが 2 回目の `logSyscall` / `logLlmIo` と `flush()` が正常成功してファイルへ追記されること。<br>2. `SyscallGate.invoke` で `auditLogger.logSyscall` が例外を送出しても `invoke` は未捕捉例外を出さず本来の `SyscallResult` を返し、後続の `invoke` も正常動作すること。<br>3. `AuditLogger`（`sessionId` = `".."`, `"."`, `""`, `"..."`, `"a/../b"`）および `IoPayloadCapper`（`sessionId` / `syscallName` / `fieldSuffix` に `".."` 等）が必ず `.agent_os/logs/`・`.agent_os/io_spill/` 配下の安全な単一セグメントへ隔離されること。<br>4. `StdioMcpTransport` で 1 回の書き込み失敗後も内部直列化キューがポイズニングされず、後続の書き込み試行が前回の失敗を引きずらないこと。<br>**E3**: `AuditLogger._gitignoreEnsured` により `ensureAgentOsGitignoreSync` が初回成功時のみ実行されること。 |
| `REQ-03` | `[D-1206]`, `[D-1207]`, `[D-1208]` | 新規: `packages/agent_drivers/test/common_foundation_test.dart`<br>既存回帰: `board_card_store` / `shared_skill_promoter` / `session_snapshot_store` / `background_job_store` / `skill_mutation` / `host_fs` / `jj_driver` / `persona_context_loader` / `board_card_markdown_codec` 関連テスト、`stage3_architecture_and_purity_test.dart`（`E3-2`） | **E1**:<br>1. `AtomicFileWriter`: `renameOverride` で一時的な `FileSystemException` を 2 回注入した後のリトライ成功、および全リトライ失敗時に例外が再送出され `.tmp` ファイルが 0 件（確実削除）であること、並列書込で衝突しないこと。<br>2. `AsyncMutex`: FIFO 順序保証およびコールバック例外送出後もロックが解放され後続タスクが正常実行されること。<br>3. `HostPathUtils`: `\\?\C:\foo`・`\\?\UNC\srv\share`・`\??\C:\foo` の除去、`pathsEqual`（Windows 大文字小文字非区別）・`isWithinDirectory`・`resolveRealPath`（`\\?\` なし）。<br>4. `Utf8TextGuard`: NUL バイト含有拒否、不正 UTF-8 拒否、正常 UTF-8 デコード。<br>5. `YamlFrontmatterParser`: BOM＋CRLF、閉じフェンス欠落時 `FormatException`、`unwrapYamlValue`、複数フロントマター除去。<br>6. `E3-2` を含む `Stage 3 E3` 全件 pass。<br>**E3**: 全 8 箇所が `AtomicFileWriter` を使用し、`board_card_markdown_codec.dart` から `../skills/skill_frontmatter_codec.dart` への import が 0 件、`jj_driver.dart` に `final AsyncMutex _mutex` がちょうど 1 件存在すること。 |
| `REQ-04` | `[D-1209]`, `[D-1210]` | `packages/agent_drivers/test/common_foundation_test.dart`<br>`packages/agent_drivers/test/win32_job_exec_test.dart`<br>`packages/agent_drivers/test/ssrf_and_web_drivers_test.dart`<br>`packages/agent_acp/test/kanban_unit_and_security_test.dart` | **E1**:<br>1. `AntiGitHabitGuardHook` が `git.com status`, `git.. status`, `git.exe. status`, `env -C /tmp git status`, `env --chdir /tmp jj log` を `HOOK_BLOCKED` で遮断すること。<br>2. `IpAddressGuard` および `SysExecApprovalScope` が `100.64.0.1`（CGNAT）、`192.0.2.1`（TEST-NET）、`169.254.169.254`、`fc00::1`、`::ffff:127.0.0.1` 等を `SsrfGuard` と一致して拒否（exact match フォールバック）すること。<br>3. `Win32JobObject` 共有後も `win32_job_exec_test.dart` および `mcp_driver` 関連テストが全件 pass すること。<br>4. `splitWireCommandArgs` が `"C:\dir\\"` を `C:\dir\\` として保持し、`"a \"b\" c"` を `a "b" c` として解釈すること。 |
| `REQ-05` | `[D-1211]`, `[D-1212]` | `packages/agent_acp/test/kanban_workbench_server_test.dart`<br>`packages/agent_acp/test/acp_stage3_team_and_cli_test.dart`<br>`packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（`-N "Stage 3 E3"`） | **E1**:<br>1. `AcpCliRunner.resolveDaemonLaunch` と `KanbanCliRunner.resolveDaemonLaunch` の両方が Dart VM 実行時に親遡及 `devScript -> buildExe -> siblingExe`、AOT `.exe` 実行時に `siblingExe -> buildExe`、明示 `--daemon` 不在時に `null`（fail-closed）を返すこと。<br>2. `KanbanCliRunner.resolveDaemonLaunch` が `--max-context-tokens` および `--mcp-server` をデーモン起動引数へ正しく転送すること。<br>3. `Stage 3 E3`（`E3-1`〜`E3-5`）全件 pass、および全 4 パッケージで `mise exec -- dart analyze` と `mise exec -- dart test` がグリーンであること。<br>**E3**: `packages/agent_runtime/bin/step1_harness.dart` が存在しないこと、`packages/agent_runtime/pubspec.yaml` に `args:` 依存が存在しないこと、`shared_daemon_launcher.dart` が `lib/src/wire/` にありエンジン依存が 0 件であること。 |

### 7.3 回帰確認コマンド（ワークスペース統合時）

```powershell
# 1. 依存解決（agent_runtime の args 削除反映）
mise exec -- dart pub get

# 2. 全 4 パッケージ静的解析
mise exec -- dart analyze packages/agent_kernel packages/agent_drivers packages/agent_runtime packages/agent_acp

# 3. パッケージ別テスト（agent_kernel / agent_drivers / agent_runtime）
mise exec -- dart test packages/agent_kernel
mise exec -- dart test packages/agent_drivers
mise exec -- dart test packages/agent_runtime

# 4. agent_acp テスト（Stage 3 E3 静的純度チェック＋ユニット・統合テスト）
mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart -N "Stage 3 E3"
mise exec -- dart test packages/agent_acp/test/kanban_unit_and_security_test.dart packages/agent_acp/test/kanban_workbench_server_test.dart packages/agent_acp/test/acp_cli_and_purity_test.dart packages/agent_acp/test/acp_reasoning_effort_and_cli_test.dart packages/agent_acp/test/acp_stage3_team_and_cli_test.dart packages/agent_acp/test/cli_context_inspect_and_bot_commands_test.dart
```
（※`packages/agent_acp` 全体の `mise exec -- dart test` を実行する場合、`stage3_architecture_and_purity_test.dart` の `Stage 3 E1 AOT 3-Binary` グループは `build/*.exe` の状態に依存するため、未ビルド環境では同テストファイルを除いた全テスト＋`-N "Stage 3 E3"` の組み合わせで実行する。）

---

## 8. 計画レビュー所見と対応

| ID | レベル | 指摘内容 | 採否・対応 |
| --- | --- | --- | --- |
| `RV-001` | `Must-fix` | §7.1 / §7.3 の `dart` コマンドが Windows 実環境で `mise exec --` 必須である点と、`WP-1` に存在しない `--exclude-tags aot` が含まれていた点 | **採用・反映済み**: §6.5 / §7.1 / §7.2 / §7.3 の全コマンドを `mise exec -- dart ...` へ統一し、`WP-1` の確認コマンドから `--exclude-tags aot` を削除して対象テストファイル列挙＋`-N "Stage 3 E3"` 形式へ整合。 |
| `RV-002` | `Must-fix` | 共有作業ツリーでの `WP-1` / `WP-2` 並列実行は `pubspec.lock` 更新競合および途中コンパイル不整合の恐れがある | **採用・反映済み**: §7.1 に実行順序・共有ツリー安全契約を明記し、`WP-2`（`agent_drivers` + `agent_runtime`、`mise exec -- dart pub get` 含む）→ `WP-1`（`agent_kernel` + `agent_acp`）の順次実行を標準化。 |
| `RV-003` | `Must-fix` | `[D-1209]` の `win32_job_exec_driver.dart` 再エクスポートが `show Win32Kernel32` のみだと構造体（`JobObjectBasicLimitInformation`, `IoCounters`, `JobObjectExtendedLimitInformation`）参照の `win32_job_exec_test.dart` がコンパイル不可になる | **採用・反映済み**: `[D-1209]` を `export '../common/win32_job_object.dart';`（全シンボル再エクスポート）へ修正。 |
| `RV-004` | `Suggest` | 実コード名との軽微な表記揺れ（`KanbanServer`: `_broadcastEvent`→`_broadcastWs` / `_handleRequest`→`_handleHttpRequest`、`JsonlDirtySwapStore`: `appendTurnGroup`/`readAll`→`writeBackTurnGroups`/`readSwappedPages`） | **採用・反映済み**: `[D-1202]`, `[D-1207]`, §7.2 の該当シンボル名を実コードに合わせて統一。 |
| `RV-005` | `Suggest` | `JsonlDirtySwapStore.safeSessionId` でも `".."` が透過し得る | **今回見送り（後続タスク候補）**: 本プラン `REQ-02` の合意対象は `AuditLogger._safeSessionId` と `IoPayloadCapper._writeSpillFile` であり、`JsonlDirtySwapStore.safeSessionId` の仕様変更は要求範囲外のため今回は見送り、後続改善候補として記録する。 |
