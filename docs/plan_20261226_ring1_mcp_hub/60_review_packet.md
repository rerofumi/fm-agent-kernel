# 60. レビューパケット（60_review_packet.md）— Step 2-2: `agent_mcp_hub`

- **プラン**: `docs/plan_20261226_ring1_mcp_hub/`（区分: `Full`、計画版: `r1`）
- **基準ソース版**: Git `HEAD` `092e7fd`（`092e7fdf8b787507c2e143afd939a0ad35d5ac4d`）
- **関連正本**:
  - 要望・合意判断: [10_claim.md](./10_claim.md)
  - 利用場面・範囲: [20_app_requirement.md](./20_app_requirement.md)
  - 要求・受け入れ条件（正本）: [30_requirement.md](./30_requirement.md)
  - 全体仕様・変更ファイル総一覧: [40_specification.md](./40_specification.md)
  - 詳細設計書 3 本: [42_spec_wire_drivers_and_core_cleanup.md](./42_spec_wire_drivers_and_core_cleanup.md) / [42_spec_mcp_hub_service_and_security.md](./42_spec_mcp_hub_service_and_security.md) / [42_spec_rpc_cli_profiles_and_purity.md](./42_spec_rpc_cli_profiles_and_purity.md)
  - 作業パッケージ計画（4-Wave・9 WP）: [41_work_packages.md](./41_work_packages.md)
  - 独立レビュー記録: [50_review_notes.md](./50_review_notes.md)（`PT-05` 初回レビュー `RV-001`/`RV-002` 是正・`PT-05b` 差分再レビュー **`ready`** 承認済み）
  - 環境宣言・進捗正本: [env_manifest.md](./env_manifest.md) / [90_status.md](./90_status.md)

---

## 1. 誰のどんな操作・結果が変わるか（要約）

1. **Bot Mode / CLI / ACP IDE 利用者**:
   - 外部 MCP サーバー（`stdio` および新規対応の **`Streamable HTTP`**）を、リポジトリ設定（`.agent_os/services/mcp_hub/servers.json`）・Bot Home 設定（`services/mcp_hub/servers.json`［VFS Read-Only 保護］）・CLI `--mcp-server`・ACP `session/new` `mcpServers` から統合登録できるようになります。
   - `session/new` 時点での全サーバー Eager 起動・重複子プロセス生成を廃止し、**初回利用時のみオンデマンド起動（Lazy Spawn / Connect）・複数セッション共有・Clock DI アイドル TTL 自動回収**へ移行します。
   - 新規の Plane 2 管理 RPC（`_fm_agent_os/mcp_hub/{status,servers,reload,disconnect}`）・`serviceStatus.mcp_hub`・CLI `/mcp` コマンドにより、サーバー接続状態の確認や手動切断・設定再読込が行えます（資格情報 `env[].value` / `headers[].value` は全経路で完全マスク）。
2. **Ring 2 `LeadAgent`（特にローカル／中規模 LLM 利用時）**:
   - 旧コアの `sys_mcp_list_tools`（全ツール `inputSchema` 一括ダンプ）／`sys_mcp_call` を完全撤去して **コア固定 43 syscall（`kAcpSyscallCatalog` 42 記述子）** へ純化し、MCP 実行を 13 パッケージ目の Ring 1 サービス **`packages/agent_mcp_hub`（`serviceId: 'mcp_hub'`）** へ一本化します。
   - `discoverable` コマンド群（`list_servers` / `search_tools` / `describe_tool` / `call_tool`、`direct: 0`）による **Progressive Disclosure** で Segment 0 を肥大化させず、Segment 2 も軽量要約から必要 1 ツールだけ詳細取得→Ring 0 承認ゲート（`'svc:mcp_hub:call_tool:<server>:<tool>'` 署名隔離）付きで実行できます。
   - ペルソナ別サーバー ACL・セッション種別遮断（Ring 3 / グループ議論 / 相談 / Bootstrap / Retrospective 遮断）・外部出力＆説明文の非信頼データ検疫（`McpOutputQuarantine`）により、Tool Poisoning や越権アクセスを防ぎます。
3. **1-exe プロファイル運用**:
   - 確定 3 段階プロファイルは `core`（0 サービス）／`coding`（4 サービス: `kanban`, `shared_board`, `observer`, **`mcp_hub`**）／`full`（6 サービス: ＋`growth`, `conference`）となり、3 `.exe`（`agent_os_daemon`, `acp_cli_client`, `acp_kanban_app`）すべてで `--enable-service mcp_hub` / `--disable-service mcp_hub` が一貫動作します。

---

## 2. 利用者判断事項

**新たな利用者判断事項はなし。**

先行して抽出された 6 件の製品判断（`B-1`〜`B-6`）はすべて利用者合意済みであり、`10/20/30/40/41/42` へ漏れなく反映されています：
- `B-1`（案 2）：コアから `sys_mcp_list_tools` / `sys_mcp_call` を完全撤去し **43 syscall 化**（`mcp_hub` へ完全一本化・Ring 0 `packages/agent_kernel/` 差分 0 行と両立）
- `B-2`（案 1）：宣言的設定ファイル（リポジトリ＆Bot Home VFS Read-Only 保護）＋既存 `--mcp-server` / `session/new` `mcpServers` 統合
- `B-3`（案 2）：**`stdio` ＋ `Streamable HTTP` 同時対応**（ローカル `HttpServer` 実測を `docs/cheatsheet/mcp_and_supervisor_signals.md` §1.5 へ記録済み）
- `B-4`（案 2）：`full`（6 サービス）と `coding`（4 サービス）の双方に既定組み込み（`core` 0 不変）
- `B-5`（案 1）：Plane 2 管理 RPC 4 ルート（フル構成 64 RPC）＋`serviceStatus.mcp_hub`＋CLI `/mcp`＋Workbench ランチャー `_allowedServiceIds` 6 種対応（Web UI パネル新設は後続移管）
- `B-6`（案 1）：ローカルモック `stdio` ＆ `Streamable HTTP` 自動検証＋13 pkg `mise run check`＋Ring 0 差分 0 行・`E3-1`〜`E3-7`＋3 `.exe` クリーン `PATH` 観測（`E1`/`E2`/`E3` 完結・`EX` 不要）

---

## 3. 範囲・対象外・主要な制約

- **対象（今回実装）**: `REQ-01`〜`REQ-09` 全 9 件（`D-2801`〜`D-2815` 全 15 設計項目、`WP-1A`〜`WP-4B` 全 4 Wave・9 WP・4 Gate）。
- **後続移管 / 対象外**: MCP Resources / Prompts / Sampling、非推奨旧 HTTP+SSE（`sse: true`）、Pure-Wire Web Workbench への MCP 専用 UI パネル新設、外部サードパーティ実 MCP サーバー接続試験、実 LLM 主観評価、非 Windows OS 検証、`Hook V2` 等他ステップ項目。
- **厳守制約**:
  - **Ring 0 (`packages/agent_kernel/`) 差分 0 行**（`mcp_contract.dart`・`CapRight.mcpCall` 残置）
  - **6 Ring 1 サービス相互 import ゼロ（全 30 順序対・`E3-6`）**・最小権限ファサード（`ServiceHostCore` + `ServiceHostWorkspace`）
  - **4 層 SSRF 防御**（メタデータ／リンクローカル絶対禁止・`followRedirects = false`・`findProxy = DIRECT`・DNS ピン留め・ループバック許可＆プライベート LAN 既定拒否）と本番 CLI バックドアゼロ（`E3-5`）
  - **`env[].value` / `headers[].value` の `SecretRedactor` 完全マスク** と `stdout` 100% NDJSON 純粋性（`E3-3`）

---

## 4. 残る不確実性・今回固有の確認点

- **計画時点の未確認事項**: なし（Streamable HTTP MCP のローカル往復実測は `PT-01c` で完了し、`docs/cheatsheet/mcp_and_supervisor_signals.md` §1.5 へ定着済み。先行調査 WP は不要で、`implement` 移行後は直ちに `WP-1A` から開始可能）。
- **今回固有の確認点（実装・受け入れ時）**:
  1. `sys_mcp_list_tools` / `sys_mcp_call` 撤去（45→43 syscall、`kAcpSyscallCatalog` 44→42）および `ServiceProfile.coding` 3→4 / フル RPC 60→64 に伴う既存テスト追従の網羅性。
  2. `StreamableHttpMcpTransport` の WHATWG 空行区切り SSE デコード・非 `200` 応答 `res.drain<void>()`・`404 MCP_SESSION_EXPIRED` 自動再確立・`HTTP DELETE` 終了・4 層 SSRF 拒否。
  3. `git diff 092e7fd -- packages/agent_kernel/` が完全に空（0 行）であること。
