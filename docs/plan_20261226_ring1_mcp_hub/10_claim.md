# 10. 当初の要望・背景・課題（10_claim.md）

- **プラン**: `docs/plan_20261226_ring1_mcp_hub/`
- **プロセス区分**: `Full`（13 パッケージ目の新規ワークスペースパッケージ `packages/agent_mcp_hub` 新設、コア `sys_mcp_list_tools` / `sys_mcp_call` 完全撤去によるコア 43 syscall 化、`stdio` ＋ `Streamable HTTP` 両トランスポート対応、オンデマンド起動・アイドル自動回収・Progressive Disclosure 検索／詳細／実行コマンド・ペルソナ別 ACL・出力検疫・Plane 2 管理 RPC および CLI／プロファイル連携を伴うため）
- **参照ロードマップ・先行構想・既存資料**:
  - [01_post_step4_review_and_conference_assessment.md](../plan_20261226_ring1_nextgen_services/01_post_step4_review_and_conference_assessment.md) §2, §4
  - [02_nextgen_ring1_service_catalog.md](../plan_20261226_ring1_nextgen_services/02_nextgen_ring1_service_catalog.md) §1, §2.7
  - [03_prioritization_and_roadmap_options.md](../plan_20261226_ring1_nextgen_services/03_prioritization_and_roadmap_options.md) §1〜§4（Step 2-2・§4 Q2）
  - [docs/service_architect.md](../service_architect.md)
  - [docs/cheatsheet/mcp_and_supervisor_signals.md](../cheatsheet/mcp_and_supervisor_signals.md)
- **基準ソース版**: Git `HEAD` `092e7fd`（`092e7fdf8b787507c2e143afd939a0ad35d5ac4d` — Step 2-1 `agent_conference` 完了時点・12 パッケージ構成・コア固定 45 syscall［`kAcpSyscallCatalog` 44］・AcpServer フル構成 60 RPC ルート・Ring 0 差分 0 行実証済み）

---

## 1. 背景と当初の要望

### 1.1 利用者の依頼内容

Generation 2 ロードマップ（[03_prioritization_and_roadmap_options.md](../plan_20261226_ring1_nextgen_services/03_prioritization_and_roadmap_options.md) §3）において、Step 2-1（`agent_conference`）が完了した次のフェーズである **Step 2-2: `agent_mcp_hub`（オンデマンド MCP ブローカ・ツール検疫 Ring 1 サービス）** の計画を策定する。

本プランでは以下を達成することを目的とする：

1. **コア MCP syscall の完全撤去（43 syscall 化）と `packages/agent_mcp_hub`（`serviceId: 'mcp_hub'`）への一本化**:
   - コア層（`agent_drivers` / `agent_runtime` / `agent_acp`）から `sys_mcp_list_tools` / `sys_mcp_call` を完全撤去してコア固定 **43 syscall**（`kAcpSyscallCatalog`: **42** 記述子）へスリム化し、外部 MCP 連携を 13 パッケージ目の Ring 1 サービス **`packages/agent_mcp_hub`** へ完全一本化する。
   - **Ring 0（`packages/agent_kernel/`）差分 0 行**、他 5 Ring 1 サービスとの相互 import ゼロ（`E3-6`）、Pure-Wire Web Workbench 境界（`E3-4`）、デーモン `stdout` 100% NDJSON 純粋性（`E3-3`）を厳守する。
2. **Progressive Disclosure（段階的開示）とオンデマンド・ライフサイクル管理（`stdio` ＋ `Streamable HTTP`）**:
   - 多数の外部 MCP サーバー（数十〜百超のツール）を接続しても Segment 0 と Segment 2 を圧迫せず、`discoverable` コマンド群（`search_tools` / `describe_tool` / `call_tool` 等）により必要最小限のツール仕様だけを取り出して実行できるようにする。
   - `stdio`（Win32 Job Object 隔離・`runInShell: false`・環境変数サニタイズ）に加え **`Streamable HTTP`**（JSON / SSE 応答、`MCP-Protocol-Version` / `Mcp-Session-Id`、`HTTP DELETE` 終了、SSRF 防御、`agentCapabilities.mcpCapabilities: { "http": true, "sse": false }` 宣伝）を同時サポートし、ブローカ単位の遅延起動（Lazy Spawn）・複数セッション安全共有・Clock DI アイドル自動回収を提供する。
3. **宣言的設定ファイル（VFS 保護）・ペルソナ別サーバー ACL・出力検疫・管理 RPC / CLI**:
   - リポジトリ（`.agent_os/services/mcp_hub/servers.json`）および Bot Home（`services/mcp_hub/servers.json`、VFS Read-Only 保護）での宣言的サーバー設定＋既存 `--mcp-server` / ACP `session/new` `mcpServers` 統合、ペルソナ別サーバー ACL、非信頼外部出力・ツール説明文の検疫、Plane 2 管理 RPC（`_fm_agent_os/mcp_hub/*`）および CLI `/mcp` コマンド、ならびに `coding` / `full` 両プロファイル既定組み込みを提供する。

---

## 2. 対象者・利用場面

| 対象者 | 主な利用場面 |
| :--- | :--- |
| **Bot Mode / Mode A 利用者（CLI / ACP IDE / デーモン運用者）** | 複数のローカル `stdio` およびリモート `Streamable HTTP` 外部 MCP サーバーを宣言設定または CLI / `session/new` で登録し、必要なターンだけオンデマンド起動・自動回収させつつ、ペルソナ別のアクセス範囲と実行承認を安全に統治する。 |
| **Ring 2 `LeadAgent`（特にローカル／中規模 LLM 利用時）** | 多数ツールを持つ MCP サーバー群が登録されていても、Segment 0 のツールスキーマ肥大や `sys_mcp_list_tools` 全件ダンプによる Segment 2 パンクを起こさず、`search_tools` → `describe_tool` → `call_tool` の段階的開示で必要最小限のツール仕様だけを読み込んで実行する。 |
| **FM Agent OS 開発者・運用者** | `packages/agent_mcp_hub` を 13 パッケージ目の着脱可能 Ring 1 サービスとして組み込み、コアを **43 syscall** へ純化しつつ `--profile`（`full` / `coding` / `core`）・`--enable-service mcp_hub` / `--disable-service mcp_hub` で制御可能にし、他 5 Ring 1 サービスおよびコア 5 パッケージとの疎結合性を `E3-1`〜`E3-7` で自動保証する。 |

---

## 3. 現行コードベース（`HEAD 092e7fd`）の E3 調査で判明した事実（調査 A 完了）

### 3.1 構想メモ `02` §2.7 と現行コード実態とのギャップ（重要事実）

構想メモ [02 §2.7](../plan_20261226_ring1_nextgen_services/02_nextgen_ring1_service_catalog.md) には「現行のコア MCP 連携は、起動時に指定した MCP サーバーの全ツール定義を Segment 0 に静的展開する（Segment 0 が 15,000 トークン以上肥大化する）」と記述されているが、**基準版 `092e7fd` の実コードを確認した結果、これは現行実装の実態とは異なっていた**：

- **事実（E3）**: `packages/agent_drivers/lib/src/mcp/stdio_mcp_client.dart`（`buildMcpToolSchemas`, `buildMcpSyscallDefinitions`）および `packages/agent_runtime/lib/src/syscalls/syscall_catalog.dart`（`sys_mcp_list_tools`, `sys_mcp_call`）は、既に **`[D-319]` により Segment 0 に固定 2 スキーマ（`sys_mcp_list_tools` と `sys_mcp_call`）のみを登録する方式** になっており、外部 MCP サーバーの個別ツール定義を Segment 0 に静的展開してはいない。
- Segment 2 には毎ターン `McpServerManager.renderDynamicContextSummary()` が生成する 1 行サマリのみが渡される（`packages/agent_acp/lib/src/server/session_prompt_rpc_handlers.dart`）。

### 3.2 実コードに基づく「本当に解決すべき 6 つの課題」

1. **セッション単位の Eager 起動・重複プロセス生成・アイドル回収不在**:
   - `packages/agent_acp/lib/src/server/session_lifecycle_rpc_handlers.dart`（`onSessionNew`）では、`mergedMcpServers` が非空のときセッション作成のたびに `bootstrap.connectMcpServers(mergedMcpServers)` が全サーバーの `stdio` 子プロセスを Eager 起動し、初期 `tools/list` まで同期完了させている。セッションごとに個別 `McpServerManager` が生成されるため重複プロセスが発生し、1 台失敗で `session/new` 全体が失敗し、アイドル回収もない。
2. **`sys_mcp_list_tools` の全件ダンプによる Segment 2 肥大化と探索性不足**:
   - 現行 `sys_mcp_list_tools` はクエリ検索や単一ツール詳細取得を持たず、接続中サーバーの全ツールの完全な `inputSchema` を一括返却するため、多数ツール接続時に Segment 2 を圧迫し `IoPayloadCapper` 途中切り捨てを起こす。
3. **ペルソナ別・サーバー別のアクセス制御（ACL）不在**:
   - `packages/agent_kernel/lib/src/capability.dart` の `CapabilityTable.stage3LeadAgent` が全 Ring 2 `LeadAgent` に一律 `CapRight.mcpCall`（スコープ `mcp:session`）を付与しており、ペルソナ単位・サーバー単位の許可／拒否や承認ポリシー切替ができない。
4. **永続設定ファイル・VFS 保護・管理 RPC／CLI の不在**:
   - 設定経路は `--mcp-server` と `session/new` `mcpServers` のみであり、リポジトリ／Bot Home の宣言的設定ファイル（VFS Read-Only 保護）や Plane 2 管理 RPC・CLI `/mcp` コマンドが存在しない。
5. **外部 MCP 出力・ツール説明文に対する検疫層の未整備**:
   - `SecretRedactor` と `IoPayloadCapper`（`content` のみ）はあるが、外部 MCP 応答・ツール説明文を非信頼データとして明示的に境界タグ付け・サニタイズする検疫層が未整備。
6. **トランスポート実装は `stdio` のみ**:
   - `packages/agent_drivers/lib/src/mcp/mcp_transport.dart` に `McpTransport` 抽象はあるが実装は `StdioMcpTransport` のみ。`SessionLifecycleRpcHandlers.parseSessionMcpServers` と `McpServerManager.registerAndConnectAll` が非 `stdio` を拒否し、`onInitialize` も `mcpCapabilities` を返していない。

### 3.3 Ring 0（`packages/agent_kernel/`）差分 0 行と「コア 43 syscall 化 ＋ `Streamable HTTP` 対応」の両立確認（E3）

- **43 syscall 化との両立**: `packages/agent_kernel/lib/` 内を検索した結果、`sys_mcp_list_tools` / `sys_mcp_call` への参照は **0 件** である。`agent_kernel/lib/src/mcp_contract.dart`（`McpToolDescriptor`, `McpCallOutcome` および `agent_wire` からの `McpEnvVar`, `McpServerSpec` 再エクスポート）と `agent_kernel/lib/src/capability.dart`（`CapRight.mcpCall` 等）を Ring 0 に残置したまま、コア層（`agent_drivers` / `agent_runtime` / `agent_acp`）から `sys_mcp_list_tools` / `sys_mcp_call` の定義・カタログ・登録・プロンプトを完全撤去し、Ring 1 `mcp_hub`（`'svc:mcp_hub'` スコープ）へ完全一本化することで、**Ring 0 差分 0 行のままコア 43 syscall 化（`kAcpSyscallCatalog` 42 記述子化）が完全に成立する**。
- **`Streamable HTTP` 対応との両立**: `McpServerSpec` の定義正本は Ring 0 外の `packages/agent_wire/lib/src/mcp_server_spec.dart` にあるため、`url` / `headers` 等の HTTP 向け拡張も `agent_wire` 側で行え、`packages/agent_kernel/` は 1 行も変更せずに済む。
- **承認・監査・検疫との両立**: `packages/agent_runtime/lib/src/services/service_manifest.dart` の `ServiceCommandSpec` は `evaluatePolicy` / `approvalPreviewBuilder` / `approvalSignatureBuilder` / `applyIoCap` / `cappedTextFields` を既に備えており、Ring 0 `SyscallGate` が `'svc:mcp_hub'` スコープ強制・`'svc:mcp_hub:call_tool:<server>:<tool>'` 承認署名隔離・構造化監査ログ帰属をそのまま提供する。

### 3.4 既存 cheatsheet の適用可否と追加技術検証

- `stdio` トランスポート・MCP `2025-11-25` ハンドシェイク・ACP v1 `mcpServers` 仕様・セキュリティ要件については既存 [docs/cheatsheet/mcp_and_supervisor_signals.md](../cheatsheet/mcp_and_supervisor_signals.md) がそのまま適用可能である。
- **`B-3` = 案 2（`Streamable HTTP` 同時対応）確定に伴い**、既存 cheatsheet §3「未確認事項 1」のローカル `HttpServer` 実測検証（JSON / SSE 応答、`MCP-Protocol-Version` / `Mcp-Session-Id`、`HTTP DELETE`、SSRF 防御境界）は並行タスク `PT-01c`（`fm-dev-cheatsheet`）にて補完される。

---

## 4. 解決済み判断事項記録（`B-1`〜`B-6` 全件利用者合意済み・未決 `B` = 0 件）

初回要求整理（`PT-01`）で抽出した判断カード `B-1`〜`B-6` について、利用者から以下のとおり確定回答を受領し、[20_app_requirement.md](./20_app_requirement.md) および [30_requirement.md](./30_requirement.md) の全 REQ（`REQ-01`〜`REQ-09`）へ確定反映済みである。

### 解決済み判断 `B-1`: 既存コア `sys_mcp_list_tools` / `sys_mcp_call` との共存・移行方針（**採用：案 2**）

- **採用内容**: コアから `sys_mcp_list_tools` / `sys_mcp_call` を完全撤去して **コア 43 syscall 化**（`kAcpSyscallCatalog`: `44 -> 42`）し、MCP 実行を Ring 1 `agent_mcp_hub`（`'svc:mcp_hub'`）へ完全一本化する。
- **Ring 0 差分 0 行との両立**: `packages/agent_kernel/` 内の `mcp_contract.dart` および `CapRight.mcpCall` 定義自体は Ring 0 に残置するため、`git diff 092e7fd -- packages/agent_kernel/` は 0 行を維持する（§3.3 参照）。`--profile core`（`mcp_hub` 非マウント）では MCP 機能自体が非提供となる。

### 解決済み判断 `B-2`: MCP サーバー設定ソースと永続化・VFS 保護スコープ（**採用：案 1**）

- **採用内容**: 宣言的設定ファイル（リポジトリ `<target_repo>/.agent_os/services/mcp_hub/servers.json` および Bot Home `<bot_home>/services/mcp_hub/servers.json`［`botHomeReadOnlySubpaths: ['services/mcp_hub']` による VFS Read-Only 保護］）＋ 既存 CLI `--mcp-server` ＋ ACP `session/new` `mcpServers` を統合取り込みする。

### 解決済み判断 `B-3`: 対象トランスポート（**採用：案 2**）

- **採用内容**: **`stdio` ＋ `Streamable HTTP` トランスポート同時対応**。既存の `StdioMcpTransport` に加えて `StreamableHttpMcpTransport`（JSON / SSE 応答、`MCP-Protocol-Version` / `Mcp-Session-Id` ヘッダ、`HTTP DELETE` 終了、`headers[].value` の `SecretRedactor` 保護、SSRF 防御）を新設し、ACP `initialize` で `agentCapabilities.mcpCapabilities: { "http": true, "sse": false }` を宣伝し、`session/new` `mcpServers` および設定ファイルで `type: "http"` を受理する。

### 解決済み判断 `B-4`: 起動プロファイル（`core` / `coding` / `full`）への既定組み込み方針（**採用：案 2**）

- **採用内容**: **`full` と `coding` の双方に既定組み込み**。
  - `ServiceProfile.core` = `{}`（0 サービス）
  - `ServiceProfile.coding` = `{'kanban', 'shared_board', 'observer', 'mcp_hub'}`（4 サービス）
  - `ServiceProfile.full` = `{'kanban', 'shared_board', 'observer', 'growth', 'conference', 'mcp_hub'}`（6 サービス）
  - 全 3 バイナリ＋`context inspect` で `--enable-service mcp_hub` / `--disable-service mcp_hub`（左から右の後勝ち・未知 ID `exitCode = 64`）に対応する。

### 解決済み判断 `B-5`: 管理インターフェース範囲（**採用：案 1**）

- **採用内容**: Plane 2 管理 RPC（`_fm_agent_os/mcp_hub/*`）＋ `_fm_agent_os/status`（`serviceStatus.mcp_hub`）＋ `SystemEventBus`（`mcp_hub.*`）＋ CLI `/mcp` コマンド ＋ Pure-Wire Workbench ランチャー（`KanbanCliRunner._allowedServiceIds` への `'mcp_hub'` 追加）を今回実装し、Web Workbench への MCP 専用管理 UI パネル新設は後続移管とする。

### 解決済み判断 `B-6`: 確認の重さ・対象外・Evidence class（**採用：案 1**）

- **採用内容**: ローカルモック（`stdio` モックサーバーおよびローカル `HttpServer` モック Streamable HTTP サーバーの双方）による全機能・障害・検疫・ACL・SSRF 防御自動検証 ＋ 13 パッケージ `mise run check` ＋ Ring 0 差分 0 行・`E3-1`〜`E3-7` ＋ 3 `.exe` 再ビルド＆SDK 除外クリーン `PATH` 実観測（`E1` / `E2` / `E3` のみで完結、`EX` 不要）。外部サードパーティ実 MCP サーバー接続・実 LLM 主観評価・非 Windows OS 検証は対象外とする。

### 残存未決事項
- 未決の調査事項（`A`）および利用者判断事項（`B`）はともに **0 件（すべて解決済み）**。並行 `PT-01c`（Streamable HTTP cheatsheet 実測）と合流のうえ設計工程（`fm-dev-architect`）へ進める状態である。
