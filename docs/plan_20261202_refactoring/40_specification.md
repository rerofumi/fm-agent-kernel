# 40_specification — 全体アーキテクチャ・横断契約・段階移行仕様

- 対象プラン: `docs/plan_20261202_refactoring`
- 基準ソース版: Git HEAD `d7f0417c54f74dde9152847a9992e303132519c9`（Phase 1 完了コミット `a7366d1` 反映済み）
- 対象要求正本: [30_requirement.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/30_requirement.md)（`REQ-01`〜`REQ-10`、確定合意 `B-01`〜`B-04`）
- 詳細仕様分割先:
  - Phase 2（`REQ-01`〜`REQ-05`）: [42_spec_phase2_core_and_splits.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/42_spec_phase2_core_and_splits.md)
  - Phase 3（`REQ-06`〜`REQ-08`）: [42_spec_phase3_packages_and_ledger.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/42_spec_phase3_packages_and_ledger.md)
  - Phase 4（`REQ-09`〜`REQ-10`）: [42_spec_phase4_cli_ui_and_tests.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/42_spec_phase4_cli_ui_and_tests.md)

---

## 1. 全体アーキテクチャと最終 7 パッケージ構成

現行の 4 パッケージ構成から、通信基盤（`agent_wire`）・上位ドメイン層（`agent_domain`、`B-01`）・Pure-Wire Web ワークベンチ（`agent_workbench`、`B-02`）を分離し、厳密な有向非巡回グラフ（DAG）を持つ **7 パッケージ Pub Workspace** とする（`[D-1316]`〜`[D-1320]`, `[D-1328]`）。

### 1.1 パッケージ依存 DAG

```text
                       +------------------------+
                       |      agent_wire        |  (Pure Dart + path; Engine 依存ゼロ)
                       +------------------------+
                         ^       ^       ^    ^
        +----------------+       |       |    +-----------------------+
        |                        |       |                            |
+---------------+                |       |                  +--------------------+
| agent_kernel  | (Ring 0 TCB)   |       |                  |  agent_workbench   |
+---------------+                |       |                  | (Pure-Wire Web UI) |
   ^       ^                     |       |                  +--------------------+
   |       +------------+        |       |
   v                    |        |       |
(逆依存禁止)     +---------------+       |
                 | agent_domain  |       |
                 +---------------+       |
                   ^       ^             |
                   |       |             |
              +------------------+       |
              |  agent_drivers   |-------+
              +------------------+
                   ^       ^
                   |       |
              +------------------+
              |  agent_runtime   |
              +------------------+
                        ^
                        |
              +------------------+
              |    agent_acp     | (agent_os_daemon / acp_cli_client)
              +------------------+
```

**不変の層境界ルール**:
1. `agent_wire` はいかなる `agent_*` パッケージにも依存しない（`[D-1316]`, `[D-1317]`）。
2. `agent_kernel`（Ring 0 TCB）は `agent_wire` 以外の `agent_*` パッケージに一切依存しない。`packages/agent_kernel/lib/` 内での `dart:io` import は `vfs_namespace.dart` の読取専用パス・シンボリックリンク／NTFS ジャンクション実体解決（セキュリティ境界 `[D-008]`）のみを唯一の許容例外とし、`vfs_namespace.dart` 以外の全ファイル（`audit_logger.dart`, `io_payload_capper.dart` 等）で `dart:io` import 0 件、かつ `agent_kernel/lib/` 全体でホストファイル書込・`Process`・`HttpClient`・`HttpServer`・`Socket`・`stdout`・`dart:ffi`・`agent_domain` import を 0 件とする（`[D-1320]`, `[D-1321]`）。
3. `agent_domain` は `agent_kernel` と `agent_wire` のみに依存し、I/O・ドライバ・ランタイムを持たない（`[D-1320]`）。
4. `agent_workbench` は `agent_wire`, `args`, `path` のみに依存し、`agent_kernel` / `agent_domain` / `agent_drivers` / `agent_runtime` / `agent_acp` への依存を `dependencies` / `dev_dependencies` ともにゼロとする（`B-02`, `[D-1318]`, `[D-1319]`）。また `agent_acp` も `agent_workbench` に一切依存しない。

### 1.2 ルートおよび全 7 パッケージの `pubspec.yaml` 依存定義

ルート `pubspec.yaml` の `workspace:` には 7 パッケージすべてを列挙し、`version: 0.1.0`、`publish_to: none`、`environment: sdk: ^3.10.0`、`resolution: workspace` を統一適用する（新規外部パッケージの追加はゼロとし、現行 `packages/*/pubspec.yaml` の実在依存・バージョン制約を維持する、`[D-1328]`）。

| パッケージ | `dependencies`（厳密上限） | `dev_dependencies` | 主な公開エントリ / 実行バイナリ |
| --- | --- | --- | --- |
| `packages/agent_wire` | `path: ^1.9.0` | `lints: ">=5.0.0 <7.0.0"`, `test: ^1.25.0` | `lib/agent_wire.dart` |
| `packages/agent_kernel` | `agent_wire: ^0.1.0`, `collection: ^1.19.0`, `crypto: ^3.0.6`, `meta: ^1.15.0`, `path: ^1.9.0` | `lints: ">=5.0.0 <7.0.0"`, `test: ^1.25.0` | `lib/agent_kernel.dart` |
| `packages/agent_domain` | `agent_kernel: ^0.1.0`, `agent_wire: ^0.1.0`, `crypto: ^3.0.6`, `meta: ^1.15.0`, `path: ^1.9.0` | `lints: ">=5.0.0 <7.0.0"`, `test: ^1.25.0` | `lib/agent_domain.dart` |
| `packages/agent_drivers` | `agent_domain: ^0.1.0`, `agent_kernel: ^0.1.0`, `agent_wire: ^0.1.0`, `crypto: ^3.0.6`, `ffi: ^2.1.3`, `glob: ^2.1.2`, `html: ^0.15.7`, `http: ^1.2.2`, `path: ^1.9.0`, `yaml: ^3.1.2` | `lints: ">=5.0.0 <7.0.0"`, `test: ^1.25.0` | `lib/agent_drivers.dart`, `fs_jj_drivers.dart`, `llm_drivers.dart`, `mcp_drivers.dart`, `skill_drivers.dart` |
| `packages/agent_runtime` | `agent_domain: ^0.1.0`, `agent_drivers: ^0.1.0`, `agent_kernel: ^0.1.0`, `agent_wire: ^0.1.0`, `meta: ^1.15.0`, `path: ^1.9.0` | `lints: ">=5.0.0 <7.0.0"`, `test: ^1.25.0` | `lib/agent_runtime.dart` |
| `packages/agent_acp` | `agent_domain: ^0.1.0`, `agent_drivers: ^0.1.0`, `agent_kernel: ^0.1.0`, `agent_runtime: ^0.1.0`, `agent_wire: ^0.1.0`, `args: ^2.5.0`, `path: ^1.9.0` | `lints: ">=5.0.0 <7.0.0"`, `test: ^1.25.0` | `lib/agent_acp.dart`, `bin/agent_os_daemon.dart`, `bin/acp_cli_client.dart` |
| `packages/agent_workbench` | `agent_wire: ^0.1.0`, `args: ^2.5.0`, `path: ^1.9.0` | `lints: ">=5.0.0 <7.0.0"`, `test: ^1.25.0` | `lib/agent_workbench.dart`, `bin/acp_kanban_app.dart` |

### 1.3 公開バレル `export` と後方互換方針

1. **`agent_kernel` バレルの純粋維持**: `agent_kernel` は `agent_domain` に逆依存しないため、`lib/agent_kernel.dart` から `agent_domain` の 8 要素は **re-export しない**（`[D-1320]`）。ただし `SecretRedactor` と `McpServerSpec` / `McpEnvVar` は下位の `agent_wire` にあるため、`lib/agent_kernel.dart` から `export 'package:agent_wire/agent_wire.dart' show SecretRedactor, McpServerSpec, McpEnvVar;` として公開を維持できる（`[D-1317]`）。
2. **上位バレルの透過公開**: `packages/agent_drivers/lib/agent_drivers.dart`, `packages/agent_runtime/lib/agent_runtime.dart`, `packages/agent_acp/lib/agent_acp.dart` は `export 'package:agent_domain/agent_domain.dart';` を含むことで、上位パッケージ利用側の過剰な import 追加を抑える。`agent_kernel` のみを直接 import していた箇所は `package:agent_domain/agent_domain.dart` を明示 import する。
3. **Phase 2 サブディレクトリ分割時のバレル維持**: `jj/*`, `fs/*`, `memory/*`, `board/*`, `worker/*`, `server/*`, `cli/*` への分割後も、各パッケージの既存公開クラス・関数は親バレル（または既存のファサードファイル）から引き続き export し、45 種システムコール名・ACP JSON-RPC メソッド名・CLI フラグ・永続スキーマを 100% 維持する。

---

## 2. 安定設計 ID マップ（`[D-1301]`〜`[D-1328]`）

機械照合における定義一意性を保証するため、行頭 `D-13xx: <項目名>` の定義は担当する各 `42_spec_*.md` 内の **1 箇所のみ** に置き、本表および他節ではすべて `[D-13xx]` の参照形式で記述する（Phase 1 で使用済みの `D-1201`〜`D-1212` とは重複しない）。

| 設計ID | 対象REQ | Phase | 定義先文書 | 設計項目概要 |
| --- | --- | --- | --- | --- |
| `[D-1301]` | `REQ-01` | Phase 2 | `42_spec_phase2_core_and_splits.md` | `LlmRuntimeFactory` と `model_resolver.dart` 分離による 7 プロバイダ・ルータ構築一本化 |
| `[D-1302]` | `REQ-01` | Phase 2 | `42_spec_phase2_core_and_splits.md` | `SessionContextCompiler` による Segment 0・CSpace・スキーマ合成と再読込失効規則 |
| `[D-1303]` | `REQ-01` | Phase 2 | `42_spec_phase2_core_and_splits.md` | `KernelBootstrapConfig` の関心別値オブジェクト構造化と完全 `copyWith` |
| `[D-1304]` | `REQ-02` | Phase 2 | `42_spec_phase2_core_and_splits.md` | `LlmHttpTransport`・共通 SSE デコーダ・`ProviderEndpointRegistry`・互換認証統合 |
| `[D-1305]` | `REQ-02` | Phase 2 | `42_spec_phase2_core_and_splits.md` | `OllamaMetadataClient`（`[D-204]` + `[D-1005]` 両立キャッシュ）と `PROVIDER_UNREACHABLE` 統一 |
| `[D-1306]` | `REQ-02` | Phase 2 | `42_spec_phase2_core_and_splits.md` | `LlmChatSyscallExecutor` による `sys_llm_chat` 実行パイプラインのクラス分離 |
| `[D-1307]` | `REQ-03` | Phase 2 | `42_spec_phase2_core_and_splits.md` | `JjDriver` 6 分割・単一 `_mutex` 維持・本番 9 ファイルの生 `jj` プロセス呼び出し排除 |
| `[D-1308]` | `REQ-03` | Phase 2 | `42_spec_phase2_core_and_splits.md` | `HostFsDriver` 5 分割と `CasFileEditor` の `SkillMutationDriver` 再利用 |
| `[D-1309]` | `REQ-03` | Phase 2 | `42_spec_phase2_core_and_splits.md` | `ContextPager` の `memory/*` 4 分割と循環 import 解消 |
| `[D-1310]` | `REQ-03` | Phase 2 | `42_spec_phase2_core_and_splits.md` | `VfsNamespace` パス/ACL 統合と `SyscallGate` 承認・Hook 再検証ヘルパ分離 |
| `[D-1311]` | `REQ-04` | Phase 2 | `42_spec_phase2_core_and_splits.md` | `AcpServer` からのランタイム制御移設（`PersonaInspectionService` 等）と `server/*` 4 分割 |
| `[D-1312]` | `REQ-04` | Phase 2 | `42_spec_phase2_core_and_splits.md` | `BoardCoordinator` の `board/*` 分割（Phase 3 単一台帳接続構造） |
| `[D-1313]` | `REQ-04` | Phase 2 | `42_spec_phase2_core_and_splits.md` | `IsolateWorkerHost` 分割・`MemoryTurnRecorder` 共通化・単一 `TrajectoryAccumulator` 統合 |
| `[D-1314]` | `REQ-05` | Phase 2 | `42_spec_phase2_core_and_splits.md` | `SyscallArgsReader`・`JsonMapReader`・`parseEnumByWire`・`AcpRpcParams` 型安全デコード基盤 |
| `[D-1315]` | `REQ-05` | Phase 2 | `42_spec_phase2_core_and_splits.md` | レガシー分岐・同期 API・単一実装サブ IF 3 種の完全削除とテスト移行（`B-03`） |
| `[D-1316]` | `REQ-06` | Phase 3 | `42_spec_phase3_packages_and_ledger.md` | `packages/agent_wire` 創設と単一 NDJSON JSON-RPC 2.0 チャネル/ピアへの 3 実装統合 |
| `[D-1317]` | `REQ-06` | Phase 3 | `42_spec_phase3_packages_and_ledger.md` | `SecretRedactor`・`CommandSplitter`・`McpServerSpec`・`ReasoningEffort` 定数・`SharedDaemonLauncher` 共有化 |
| `[D-1318]` | `REQ-07` | Phase 3 | `42_spec_phase3_packages_and_ledger.md` | `packages/agent_workbench` 分離と `bin/acp_kanban_app.dart` 完全移設（`B-02`） |
| `[D-1319]` | `REQ-07` | Phase 3 | `42_spec_phase3_packages_and_ledger.md` | `agent_acp` 非依存化に伴う `E3-4` 純粋性検査の静的走査・実行時テスト二段構成 |
| `[D-1320]` | `REQ-08` | Phase 3 | `42_spec_phase3_packages_and_ledger.md` | `packages/agent_domain` 創設と上位ドメイン 8 要素の Ring 0 からの分離（`B-01`） |
| `[D-1321]` | `REQ-08` | Phase 3 | `42_spec_phase3_packages_and_ledger.md` | `AuditLogSink`・`PayloadSpillBackend` 抽象化による Ring 0 ホストファイル I/O 排除 |
| `[D-1322]` | `REQ-08` | Phase 3 | `42_spec_phase3_packages_and_ledger.md` | `BoardCard` 完全イミュータブル化（全 `final`・不変コレクション・`copyWith`） |
| `[D-1323]` | `REQ-08` | Phase 3 | `42_spec_phase3_packages_and_ledger.md` | 単一 `WorkspaceTaskLedger`（SSOT）による `BoardCoordinator` と `StackedTaskManager` ファサード統合 |
| `[D-1324]` | `REQ-09` | Phase 4 | `42_spec_phase4_cli_ui_and_tests.md` | `AcpCliRunner` 4 ファイル分割と `E3-5` 出力純度スキャン対象拡張 |
| `[D-1325]` | `REQ-09` | Phase 4 | `42_spec_phase4_cli_ui_and_tests.md` | Kanban Web UI 実アセット（`.html`/`.css`/`.js`）分割と決定論的 `embed_web_assets.dart` |
| `[D-1326]` | `REQ-09` | Phase 4 | `42_spec_phase4_cli_ui_and_tests.md` | Kanban Web UI の WebSocket イベント種別限定リフレッシュと状態キャッシュ失効規則 |
| `[D-1327]` | `REQ-10` | Phase 4 | `42_spec_phase4_cli_ui_and_tests.md` | 共通テストハーネス（`test/support/`）整備と Windows リトライ付き `safeDeleteDir` 統一 |
| `[D-1328]` | `REQ-10` | Phase 4 | `42_spec_phase4_cli_ui_and_tests.md` | 最終 7 パッケージ構成・`mise.toml`・`README.md`・純度テスト・AOT 3 バイナリ検証統合（`B-04`） |

---

## 3. 横断的な優先順位規則（勝敗規則の唯一の正本）

全フェーズ・全パッケージを通じて、設定・明示指定・ポリシー・Hook が競合する場合の勝敗規則を以下に一元定義する。個別モジュールが独自の優先順を持つことを禁じる。

1. **モデル解決（`ModelResolver` 6 段階 + `ModelPolicy` ハードゲート、`[D-1301]`）**:
   - 優先順（高→低）: `1. turnOverride`（`session/prompt` 指定・`boundTask`/`BoardCard.assignedModel`・Supervisor `fallbackModel`） > `2. sessionSelected`（`session/set_config_option` / `/model`、スナップショット永続対象） > `3. cliExplicit`（起動時 `--model`、当該プロセス限り・再起動非永続） > `4. personaPreferred`（`profile.yaml` の `preferredModel` / 内省時 `retrospectiveModel`） > `5. startupFallback`（`--default-model`） > `6. stage1Default`（`local-ollama/gemma4:12b`）。
   - **絶対制約**: いずれの段階で選ばれたモデルであっても `ModelPolicy.validateModel`（`.agent_os/models.json` の `enable: false` または `autoFetch: false` 時の許可外モデル）に違反する場合は他候補へ暗黙フォールバックせず `EINVAL` で即時拒否する。
2. **推論強度解決（`ReasoningEffortResolver` 6 段階 + 送信直前シフト、`[D-1301]`, `[D-1305]`）**:
   - 優先順（高→低）: `1. turnOverride`（`_meta["fm_agent_os/reasoningEffortOverride"]`・`sys_spawn.reasoningEffort`・`BoardCard.assignedReasoningEffort`） > `2. sessionSelected`（`thought_level` / `/effort`） > `3. cliExplicit`（`--reasoning-effort`、再起動非永続） > `4. personaPreferred`（`preferredReasoningEffort` / `retrospectiveReasoningEffort`） > `5. daemonDefault` > `6. none`（未指定 `default`）。
   - 明示 `'default'` トークン指定はその層で「未指定（`null`）」を強制確定し下位層へのフォールスルーを止める。未指定（`null`）時は全 7 プロバイダで reasoning/thinking 関連 JSON キーを一切出力せず、Ollama `/api/show` 通信も行わない。モデル切替時は抽象選択値を失効させず保持し、送信直前に対象モデルの対応段階へ最近傍シフト（同距離は低段階側丸め）する。
3. **環境変数・設定ファイル探索優先順（`[D-1301]`, `[D-1304]`）**:
   - `LlmEnvLoader`: `1. Platform.environment` > `2. <sessionCwd>/.agent_os/.env` > `3. <agentHomeDir>/.agent_os/.env`（Mode B/C 時） > `4. <Directory.current>/.agent_os/.env`。
   - `ModelsConfigLoader`: `1. <sessionCwd>/.agent_os/models.json` > `2. <agentHomeDir>/.agent_os/models.json` > `3. <Directory.current>/.agent_os/models.json`。`openai-compat` の `baseUrl` は `explicitOpenAiCompatBaseUrl` > `models.json` `providers["openai-compat"].baseUrl` > `OPENAI_COMPAT_BASE_URL` の順で `ModelPolicy.resolveOpenAiCompatBaseUrl()` が解決する。
   - `ExecPolicyConfigLoader`: `1. <sessionCwd>/.agent_os/exec_policy.json` > `2. <Directory.current>/.agent_os/exec_policy.json` > `3. ビルトイン既定`。ただしシェル・生 `git`/`jj`・ネットワークコマンド・`/workspace` 外参照の共通ハードガードは設定およびユーザー承認でも上書きできない。
4. **5 階層スキル探索（First-Win）と CSpace フィルタ（`[D-1302]`）**:
   - Mode B/C: `1. ペルソナ固有 skills/` > `2. <botHome>/shared/skills/` > `3. 対象リポジトリ (.agents/skills, .agent_os/skills)` > `4. CLI --skills-dir`（指定順） > `5. AGENT_OS_SKILLS_DIR`。
   - Mode A: `1. CLI --skills-dir` > `2. AGENT_OS_SKILLS_DIR` > `3. <cwd>/.agent_os/skills`。
   - 同名スキルは上位階層が勝ち（First-Win）、下位は `skippedDuplicates` に記録される。さらに呼び出し元 PCB の `CSpace` が `requiredCapabilities` を満たさないスキルは Segment 0 カタログ・`sys_skill_list`・`sys_skill_read` のすべてから一貫して不可視化される。
5. **MCP サーバー定義マージと実行優先度**:
   - `session/new` の `mcpServers` と CLI `--mcp-server` が同名の場合はセッション側指定が上書きし、全 `env` 値は起動前に `SecretRedactor` へ即時登録する（`[D-1317]`）。
   - `ProviderExecutionQueue`: `interactive`（0: 直接対話・`sys_ask_persona`） > `normal`（1: カンバンカード実行・`boundTask`） > `background`（2: バックグラウンド内省ジョブ）。
6. **SyscallGate における Hook と Kernel Policy の優先順（`[D-1310]`）**:
   - Capability / CSpace（Stage 1）および引数検証（Stage 2）は Hook より先に評価される。Pre-Hook（Stage 3）が引数を書き換えた場合、**必ず Stage 2 引数検証と Stage 3.5 Ring Policy を書き換え後の引数で再評価**してから Stage 4 ユーザー承認へ進む（Hook によるポリシー・ハードガード迂回を禁止）。

---

## 4. 副作用の許容境界とロック階層（唯一の正本）

### 4.1 検証・承認・永続化・`jj` 操作・イベント送出の順序境界

1. **全パラメータ事前検証（Zero-Side-Effect Rejection）**:
   - RPC ハンドラ（`stack_update`, `board_create`, `board_transition` 等）、`BoardStateMachine.evaluateTransition`（職務分掌 `SEGREGATION_OF_DUTIES_VIOLATION`・未解消競合 `CARD_HAS_CONFLICTS`・空差し戻しコメント等）、`SyscallGate` Stage 1〜4 で拒否された場合、**メモリ状態変更・ディスク書込・`jj` 操作・イベント通知のすべてをゼロ**とする（`[D-1310]`, `[D-1314]`, `[D-1323]`）。
2. **`SyscallGate` パイプライン境界（`[D-1310]`, `[D-1321]`）**:
   - `Stage 1 (Cap/Quota事前確認)` → `Stage 2 (validateArgs)` → `Stage 3 (Pre-Hook + 変形時 Stage 2 再検証)` → `Stage 3.5 (Ring Policy)` → `Stage 4 (Approval Ticket 照合または ApprovalGate 要求)` → `Stage 5 (Driver 実行＝ここで初めて外部副作用を許可)` → `Stage 6 (Post-Hook / 結果変形)` → `Stage 7 (IoPayloadCapper 切り詰め + PayloadSpillBackend 退避)` → `Stage 8 (AuditLogSink 追記・Quota 確定)`。
   - `AuditLogSink` や `PayloadSpillBackend` が I/O 例外を起こしてもポイズン安全に隔離し、本体システムコールの成否を破壊しない（Phase 1 `[D-1203]`〜`[D-1205]` 契約維持）。
3. **台帳更新・`jj` 操作・イベント送出の確定順序（`[D-1323]`）**:
   - ワークスペース作成を伴うカード/タスク生成では、`jj workspace add` 成功後に永続ストア（Mode B/C `card.md` 等）の保存が失敗した場合、`removeTaskWorkspace(..., abandonChange: true)` で補償ロールバックしてから失敗を返す。
   - インメモリ台帳（`WorkspaceTaskLedger`）の参照差し替えおよび `BoardEvent` / `TeamEvent` / `GrowthEvent` 通知送出は、**必ず永続ストア書込（対象モード時）が成功した後**に行う。`onTransitionCommitted` や `BoardEventBus` 自動ディスパッチは `_cardMutex` 解放後に起動する。

### 4.2 ロック階層とデッドロック防止規則（`[D-1307]`, `[D-1323]`）

全システムは以下の厳密な単方向ロック階層を守り、逆順取得および非再入 `AsyncMutex` の自己再取得を禁止する。

```text
[LLM ターン実行 (ロック保持禁止)]
   │ (開始前・終了後の短時間メタデータ確定時のみ取得)
   v
Level 1: WorkspaceTaskLedger._cardMutex (旧 BoardCoordinator._cardMutex)
   │
   v
Level 2: JjDriver._mutex (JjRepositoryLockRegistry が .jj/repo 実体単位で共有する単一 AsyncMutex)
   │
   v
Level 3: JjCliRunner (ロック非所有・純粋 Process.run 実行層)
```

- **重大な再入禁止・逆転禁止契約**: `AsyncMutex` は FIFO 非再入ロックである。したがって `jjDriver.runSerialized(...)` や `repoMutex.synchronized(...)` のコールバック内部から、再び `JjDriver._mutex` を取得する高レベルメソッドを呼んではならない。ロック保持中の内部処理および 8 個の既存直列化ブロック内呼び出しは、必ずロックを持たない `JjCliRunner`（または `JjDriver` の内部 unlocked ヘルパ）を経由する（`[D-1307]` で全 9 ファイルの対応を明記）。また `HostFsDriver` / `Win32JobExecDriver` の作業コピースナップショット＆積層カスケード同期コールバックも、Level 2 内から Level 1 を逆引きせず、必ず `WorkspaceTaskLedger.syncWorkingCopyAndCascadeForPcb`（`Level 1 _cardMutex` → `Level 2 JjDriver._mutex`）の順方向で実行する（`[D-1323]`）。
- **LLM 推論中のロック解放**: `BoardExecutionRunner` 等が `ActorSessionManager.runPrompt` を呼ぶ間は Level 1 / Level 2 のいずれのロックも保持してはならない。

---

## 5. Phase 2 → Phase 3 → Phase 4 の段階的移行整合性

各 Phase の変更が次 Phase で書き直し（手戻り）にならないよう、以下の境界で段階接続する。

1. **`model_resolver.dart` 分離とドメイン型の配置境界（Phase 2 → Phase 3）**:
   - Phase 2（`[D-1301]`）では、`packages/agent_runtime/lib/src/process_runner.dart` 先頭（L10〜L471）に同居している `ModelResolver` / `ReasoningEffortResolver`（および `ModelPolicyValidator`, `ModelResolutionLayer`, `ModelResolutionDetail`, `ReasoningEffortResolutionLayer`, `ReasoningEffortResolutionDetail`）を `packages/agent_runtime/lib/src/model_resolver.dart` へ独立分離し、`package:agent_runtime/agent_runtime.dart` からの export 互換を維持する。一方、`agent_kernel` 内の純粋マニフェスト型 `persona_manifest.dart` を含むドメイン 8 要素は Phase 3（`[D-1320]`）でそのまま `packages/agent_domain/lib/src/` へ移設する。
2. **`BoardCoordinator` 分割と単一 DAG 台帳統合（Phase 2 → Phase 3）**:
   - Phase 2（`[D-1312]`）で `board_coordinator.dart` を `lib/src/board/` 配下へ分割する際、カード集合と親子 DAG トポロジ操作を `board_ledger_ops.dart` に集約しておく。Phase 3（`[D-1322]`, `[D-1323]`）では `BoardCard` を完全 `final` 化したうえで、この `board_ledger_ops.dart` を単一 SSOT `WorkspaceTaskLedger` に昇格させ、`StackedTaskManager` を同台帳への薄いファサードに置換する。
3. **`acp_server.dart` / `wire/*` / `kanban/*` 分割とパッケージ分離（Phase 2 → Phase 3 → Phase 4）**:
   - Phase 2（`[D-1311]`）で `acp_server.dart` の肥大ハンドラを `packages/agent_acp/lib/src/server/*` に分割し、Phase 3（`[D-1316]`〜`[D-1319]`）で `wire/*` を `packages/agent_wire`、`kanban/*` と `bin/acp_kanban_app.dart` を `packages/agent_workbench` へ移設する。Phase 4（`[D-1324]`〜`[D-1326]`）は移設完了後の `packages/agent_acp/lib/src/cli/*` と `packages/agent_workbench/{web,tool,lib/src}/*` に対してのみ分割・バンドル化を行うため、パッケージ跨ぎの衝突が発生しない。

---

## 6. 主要な採用理由と見送った代案

1. **単一 DAG 台帳の共通核にイミュータブル `BoardCard` を採用する理由（`[D-1322]`, `[D-1323]`）**:
   - *見送った代案*: ミュータブルな `StackedTaskNode` を正本とし、`BoardCard` メタデータを別マップで脇持ちする案。
   - *採用理由*: `BoardCard` は Mode A（`assigneePersonaId: null`、メモリまたは `.agent_os/kanban/cards/*.json`）と Mode B/C（`card.md` 永続化・職務分掌・`CardBudget`）の双方を包含する上位スーパーセットであり、`toStackedTaskNode()` による O(1) 射影を既に備えている。`BoardCard` を完全イミュータブル化して単一台帳のレコードとすることで、`syncFromTaskNode` 双方向同期と参照共有バグを同時に根絶できる。
2. **`OllamaMetadataClient` で正キャッシュ共有と負キャッシュ分離を採る理由（`[D-1305]`）**:
   - *見送った代案*: `/api/show` の結果・失敗を一律 30 秒負キャッシュする単純 TTL キャッシュ案。
   - *採用理由*: 一律負キャッシュにすると `[D-204]` の「コンテキスト窓解決は `/api/show` 一時失敗を永続・負キャッシュせず次回直ちに再試行する」既存契約を破りテストが退行する。正キャッシュ（10 分 TTL）のみ共有し、30 秒負キャッシュは思考能力判定（`[D-1005]`）側のみが参照する設計により、両契約を無矛盾に満たしつつ同一ターン内の `/api/show` 重複通信をゼロにできる。
3. **Kanban UI バンドラを標準 `dart:io` スクリプトとする理由（`[D-1325]`）**:
   - *見送った代案*: Node.js / esbuild 等の外部ビルドツール導入案。
   - *採用理由*: `mise` + Dart SDK + `jj` のみで完結する開発・AOT ビルド前提と `E3-4` 外部依存ゼロ原則を守るため、外部パッケージ不使用の決定論的 Dart スクリプト（LF 正規化＋`--check` 同期検証）が最適である。

---

## 7. 分割詳細設計書へのマップ

- **Phase 2: 初期化・ドライバ共通化・God クラス分割・レガシー負債撤去（`REQ-01`〜`REQ-05`, `[D-1301]`〜`[D-1315]`）**
  → [42_spec_phase2_core_and_splits.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/42_spec_phase2_core_and_splits.md)
- **Phase 3: パッケージ物理分離・Ring 0 純粋化・単一ワークスペース DAG 台帳統合（`REQ-06`〜`REQ-08`, `[D-1316]`〜`[D-1323]`）**
  → [42_spec_phase3_packages_and_ledger.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/42_spec_phase3_packages_and_ledger.md)
- **Phase 4: CLI / Web UI モジュール化・共通テストハーネス・全体ビルド統合（`REQ-09`〜`REQ-10`, `[D-1324]`〜`[D-1328]`）**
  → [42_spec_phase4_cli_ui_and_tests.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/42_spec_phase4_cli_ui_and_tests.md)
