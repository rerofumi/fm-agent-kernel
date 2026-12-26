# 50. 計画レビュー所見・対応記録（50_review_notes.md）

- **対象プラン**: `docs/plan_20261226_ring1_mcp_hub/`（区分: `Full`、計画版: `r1`、指摘対応モード: `通常`）
- **基準ソース版**: Git `HEAD` `092e7fd`（`092e7fdf8b787507c2e143afd939a0ad35d5ac4d`）
- **次に進みたい作業**: `implement` 工程（Wave 1 `WP-1A` 着手）
- **レビュー担当**: `fm-dev-reviewer`（Lv.3・作業 ID `PT-05`）

---

## 1. 初回独立計画レビュー結論（`PT-05` / 計画版 `r1`）

- **進行可否結論**: **`not_ready`（`Must-fix` 2 件の設計・WP 局所修正後に `ready` 可）**
- **指摘件数サマリ**:
  - `Critical`: **0 件**
  - `Must-fix`: **2 件**（`RV-001`, `RV-002`）
  - `Suggest`: **2 件**（`RV-003`, `RV-004` — 任意改善・ゲート外）
- **進められる範囲と条件**:
  - 要求（`10_claim.md` / `20_app_requirement.md` / `30_requirement.md`）・技術実測（`docs/cheatsheet/mcp_and_supervisor_signals.md` §1.5）・環境宣言（`env_manifest.md`）・レビューパケット（`60_review_packet.md`）・4-Wave 9 WP 構成と排他ファイル所有権は合意事項（`B-1`〜`B-6`）および実コード `092e7fd` と高い整合性を持っており、アーキテクチャ方針の再設計は不要。
  - ただし、`092e7fd` の実コードと照合した結果、① CLI `--mcp-server` と `session/new` `mcpServers` の配線経路（`session_lifecycle_rpc_handlers.dart` / `acp_bootstrap_wiring.dart`）に `REQ-01` AC2 の複数セッション共有を破綻させる不整合（`RV-001`）、② `[D-2809]` の `SyscallExposurePolicy` に実コード上存在しないパラメータ名の指定（`RV-002`）の 2 件を検出した。
  - 上記 `Must-fix` 2 件を `40` / `42` / `41` へ局所反映したうえで、直ちに `implement` 工程（`WP-1A`）へ進行可能である。

---

## 2. 独立照合結果サマリ（実コード `092e7fd`・全文書横断）

| 観点 | 確認結果 | 根拠（`Evidence class` / `Evidence`） |
| :--- | :---: | :--- |
| **1. 合意事項（`B-1`〜`B-6`）と `30` の一貫性** | **一致** | `E4` / `docs/plan_20261226_ring1_mcp_hub/10_claim.md:"解決済み判断事項記録"`, `docs/plan_20261226_ring1_mcp_hub/30_requirement.md:"REQ-01"`, `docs/plan_20261226_ring1_mcp_hub/60_review_packet.md:"新たな利用者判断事項はなし"`。コア 43 syscall（`kAcpSyscallCatalog` 42）・Ring 0 差分 0 行・`stdio`＋`Streamable HTTP`・VFS Read-Only 保護・`coding` 4 / `full` 6 / `core` 0・Plane 2 RPC 4 ルート（フル 64 RPC）＋CLI `/mcp`＋Workbench 6 種・ローカルモック完結（`EX` なし）が全文書間で矛盾なく一致。 |
| **2. ID 一意性と網羅性** | **一致** | `E3` / `REQ-01`〜`REQ-09`（9 件）・`D-2801`〜`D-2815`（15 件）・`WP-1A`〜`WP-4B`（9 件）ともに重複 0 件。`git grep -n "D-28[0-9][0-9]" -- docs/` で既存 `docs/` 内の過去プラン（`D-22xx`〜`D-27xx`）との重複 0 件を確認。全 9 REQ が設計項目および WP に 100% カバーされている。 |
| **3. Ring 0 差分 0 行の実現性** | **一致** | `E3` / `packages/agent_kernel/lib/src/mcp_contract.dart:"export 'package:agent_wire/agent_wire.dart' show McpEnvVar, McpServerSpec;"`、`packages/agent_kernel/lib/src/syscall_gate.dart:"buildScopedServiceApprovalSignature"`。`packages/agent_kernel/` 内に `sys_mcp_list_tools` / `sys_mcp_call` 参照は 0 件であり、`SyscallGate` の Stage 3 `checkPreconditions` → Stage 4 承認順序および `'svc:mcp_hub:call_tool:<server>:<tool>'` 署名隔離が Ring 0 無変更で成立することを確認。 |
| **4. 実コード照合（ファイル・IF・テスト追従）** | **不一致 2 件**（`RV-001`, `RV-002`）＋補完 2 件（`RV-003`, `RV-004`） | `E3` / 下記 §3 の各所見を参照。なお、`sys_mcp_list_tools` / `sys_mcp_call` / `McpServerManager` / `connectMcpServers` / `buildMcp*` / `renderDynamicContextSummary` / `kAcpSyscallCatalog` / `coreEntries` / `equals(60)` の主要参照箇所は `092e7fd` と一致。 |
| **5. 失敗時・失効後・セキュリティ境界・並列所有権** | **一致** | `E3`, `E4` / HTTP `404` 1 回自動再確立・SSE 途中切断（`MCP_SSE_PREMATURE_EOF`）・4 MiB 上限・非 `200` `drain`・4 層 SSRF 防御・`env`/`headers` 秘密マスク・ペルソナ ACL 接続前拒否・`activeCalls == 0` アイドル回収・`WP-3B` ∥ `WP-3C` の排他ファイル所有権（交差 `∅`・`dart pub get` 禁止）はすべて妥当。 |

---

## 3. 指摘一覧（`RV-001`〜`RV-004`）

### RV-001（`Must-fix`）

```text
所見ID: RV-001
分類 / 対象版 / 対象箇所:
  Must-fix / 計画版 r1（基準 092e7fd）/
  - docs/plan_20261226_ring1_mcp_hub/40_specification.md §5.2
  - docs/plan_20261226_ring1_mcp_hub/42_spec_wire_drivers_and_core_cleanup.md [D-2805] §1(6)
  - docs/plan_20261226_ring1_mcp_hub/42_spec_rpc_cli_profiles_and_purity.md [D-2813] §1
  - docs/plan_20261226_ring1_mcp_hub/41_work_packages.md §3.3・WP-3A
Evidence class / Evidence:
  E3, E4 /
  - docs/plan_20261226_ring1_mcp_hub/30_requirement.md:"複数セッションから安全に共有利用すること"
  - docs/plan_20261226_ring1_mcp_hub/42_spec_mcp_hub_service_and_security.md:"共有サーバー（Bot Home / リポジトリ / CLI `--mcp-server` 由来）は `(scopeKey, serverName)`"
  - packages/agent_acp/lib/src/server/session_lifecycle_rpc_handlers.dart:"final mergedMcpServers = mergeMcpServers("
  - packages/agent_acp/lib/src/server/acp_bootstrap_wiring.dart:"ServiceSessionCompilationContext("
  - packages/agent_acp/lib/src/server/session_prompt_rpc_handlers.dart:"mergedMcpServers: host.config.mcpServers,"
未実施・未解決:
  1. [D-2805] §1(6) は「kernel_bootstrap.dart で ServiceSessionCompilationContext(sessionMcpServers: config.mcpServers) へ渡す」と記述しているが、実コード 092e7fd で ServiceSessionCompilationContext を組み立てているのは kernel_bootstrap.dart ではなく `packages/agent_acp/lib/src/server/acp_bootstrap_wiring.dart`（およびオフライン用の `context_inspection_service.dart`）である。また `acp_bootstrap_wiring.dart` が 40 §5.2 / 41 §3.3・WP-3A の変更対象ファイル一覧から漏れている。
  2. さらに現行 `session_lifecycle_rpc_handlers.dart` は `mergeMcpServers(cliSpecs: host.config.mcpServers, sessionSpecs: sessionMcpSpecs)` で CLI 分とセッション分を合体した `mergedMcpServers` を `acp_bootstrap_wiring.dart` へ渡しており、`session_prompt_rpc_handlers.dart` でも `mergedMcpServers: host.config.mcpServers` を渡している。一方で [D-2814] は `McpHubSystemService(cliMcpServers: config.mcpServers)` に CLI 分を渡す設計となっている。このまま `mergedMcpServers` を `sessionMcpServers` へ流すと、CLI `--mcp-server` で登録したサーバーが全セッションでセッション限定 `(sessionId, serverName)` として二重登録・セッションごと重複起動され、REQ-01 AC2（複数セッション安全共有・単一接続）および [D-2807] の共有キー設計に直接違反する。
次の作業への影響:
  WP-3A 実装時に `session/new` の CLI/セッション MCP 配線が不整合となり、CLI `--mcp-server` サーバーの複数セッション共有が破綻（重複起動・不要なセッション隔離）する。
対応候補 / 解消を確認する方法:
  - 40 §5.2・[D-2813]・41 §3.3/`WP-3A` の変更対象へ `packages/agent_acp/lib/src/server/acp_bootstrap_wiring.dart` を明記し、`ServiceSessionCompilationContext.sessionMcpServers` の設定箇所を `kernel_bootstrap.dart` から `acp_bootstrap_wiring.dart` へ訂正する。
  - `session_lifecycle_rpc_handlers.dart`（および `acp_bootstrap_wiring.dart` / `session_prompt_rpc_handlers.dart`）で CLI `--mcp-server` と `session/new` `mcpServers` を事前合体（`mergeMcpServers`）せず、`sessionMcpSpecs` のみを `sessionMcpServers` として `ServiceSessionCompilationContext` へ渡す（CLI 分は `McpHubSystemService(cliMcpServers: config.mcpServers)` の共有スコープへ一元化し、`session/new` 側で同名サーバーが渡された場合のみブローカの優先順位解決でセッション限定上書きする）ことを [D-2813] に明記する。
  - 解消確認: 改訂後の 40 / 42 / 41 で `acp_bootstrap_wiring.dart` の記載と `sessionMcpSpecs` のみの受け渡し仕様が一致していることを再照合する。
```

### RV-002（`Must-fix`）

```text
所見ID: RV-002
分類 / 対象版 / 対象箇所:
  Must-fix / 計画版 r1（基準 092e7fd）/
  - docs/plan_20261226_ring1_mcp_hub/42_spec_mcp_hub_service_and_security.md [D-2809] §1
Evidence class / Evidence:
  E3 /
  - docs/plan_20261226_ring1_mcp_hub/30_requirement.md:"Bootstrap Phase・Retrospective Phase からは `mcp_hub` コマンドを公開せず"
  - packages/agent_runtime/lib/src/syscalls/syscall_catalog.dart:"this.allowedInConsultSession = true,"
  - packages/agent_runtime/lib/src/services/service_registry.dart:"ctx.phase == SessionRunPhase.retrospective ||"
未実施・未解決:
  [D-2809] §1 は全 4 コマンドの `SyscallExposurePolicy` に `allowedInConsult: false` および `allowedInRetrospectivePhase: false` を設定すると記載しているが、実コード 092e7fd の `SyscallExposurePolicy`（`packages/agent_runtime/lib/src/syscalls/syscall_catalog.dart`）の正確なパラメータ名は `allowedInConsultSession` であり、`allowedInRetrospectivePhase` パラメータは存在しない。なお、Retrospective / MemoryConsolidate Phase の第 1 防御は既存の `ServiceRegistry.isCommandVisibleInSchemaContext` により一律 `false` で自動遮断される実装になっている。
次の作業への影響:
  WP-2B は `packages/agent_runtime/` の編集が禁止されているため、設計書どおりに `SyscallExposurePolicy` を記述するとコンパイルエラーとなり、実装者の手戻りや権限範囲外の `agent_runtime` 変更誘発を招く。
対応候補 / 解消を確認する方法:
  - [D-2809] §1 の `SyscallExposurePolicy` 指定を実在パラメータ `allowedInRing3: false`, `allowedInGroupChat: false`, `allowedInConsultSession: false`, `allowedInBootstrapPhase: false`, `minStage: 3` へ訂正する。
  - Retrospective / MemoryConsolidate Phase の第 1 防御は既存 `ServiceRegistry.isCommandVisibleInSchemaContext` の一律遮断（＋ `deriveChildSession` の `serviceRegistry` 隔離）、第 2 防御は `checkPreconditions`（`bootstrap.runPhase != SessionRunPhase.task`）で担保する旨を明記する。
  - 解消確認: 改訂後の [D-2809] §1 が実コード `SyscallExposurePolicy` の実在パラメータ名と一致することを再照合する。
```

### RV-003（`Suggest` — 任意改善・ゲート外）

```text
所見ID: RV-003
分類 / 対象版 / 対象箇所:
  Suggest / 計画版 r1（基準 092e7fd）/
  - docs/plan_20261226_ring1_mcp_hub/40_specification.md §5.2
  - docs/plan_20261226_ring1_mcp_hub/42_spec_wire_drivers_and_core_cleanup.md [D-2805] §1
  - docs/plan_20261226_ring1_mcp_hub/41_work_packages.md §3.3・WP-1B
Evidence class / Evidence:
  E3 /
  - packages/agent_runtime/lib/src/bootstrap/session_context_compiler.dart:"required bool hasMcpManager,"
  - packages/agent_runtime/lib/src/context_inspection_service.dart:"hasMcpManager: request.stage >= 3,"
  - packages/agent_runtime/lib/src/syscalls/syscall_catalog.dart:"this.requiresMcpManagerOrStage3 = false,"
未実施・未解決:
  [D-2805] で `SyscallSchemaBuildContext.hasMcpManager` 引数を撤去する際、呼び出し元である `packages/agent_runtime/lib/src/bootstrap/session_context_compiler.dart`（9 箇所）および `packages/agent_runtime/lib/src/context_inspection_service.dart`（1 箇所）、ならびに `SyscallExposurePolicy.requiresMcpManagerOrStage3` の整理が必要になる。`WP-1B` の書き込み許可範囲（`packages/agent_runtime/{lib,test}/**`）に含まれているため進行阻害ではないが、ファイル棚卸し表・`WP-1B` 詳細へ明示列挙しておくと実装時の見落とし防止に役立つ。
次の作業への影響:
  進行阻害なし（`WP-1B` の許可編集範囲内）。
対応候補 / 解消を確認する方法:
  RV-001 / RV-002 の修正ついでに 40 §5.2・[D-2805]・41 §3.3/`WP-1B` へ上記 2 ファイルと `requiresMcpManagerOrStage3` 撤去を追記する（見送り可）。
```

### RV-004（`Suggest` — 任意改善・ゲート外）

```text
所見ID: RV-004
分類 / 対象版 / 対象箇所:
  Suggest / 計画版 r1（基準 092e7fd）/
  - docs/plan_20261226_ring1_mcp_hub/42_spec_mcp_hub_service_and_security.md [D-2806] §1
Evidence class / Evidence:
  E3 /
  - packages/agent_kernel/lib/src/capability.dart:"class CapabilityEntry {"
未実施・未解決:
  [D-2806] §1 で `CapabilityEntry(right: CapRight.read, scope: 'svc:mcp_hub')` 等と概念表記されているが、実コードの `CapabilityEntry` は `CapabilityEntry(handle: const CapHandle('cap_svc_mcp_hub'), resourceScope: 'svc:mcp_hub', rights: const {CapRight.read, CapRight.mcpCall})` の形式である。また `session/new` で既存セッションが `restored: true` で復元された際に `sessionMcpSpecs` をブローカへ再登録する条件も明記しておくと実装ぶれが減る。
次の作業への影響:
  進行阻害なし（既存 Ring 1 サービス実装から自明に解決可能）。
対応候補 / 解消を確認する方法:
  RV-001 / RV-002 の修正ついでに [D-2806] §1 へ実コンストラクタ形式と `restored: true` 時の扱い（`sessionMcpSpecs.isNotEmpty` なら登録）を 1 行補足する（見送り可）。
```

---

## 4. 未確認事項

- **未確認事項**: なし（`PT-01c` の Streamable HTTP ローカル実測および本レビューの `092e7fd` 実コード照合により、実装開始に必要な技術・コード前提はすべて確認済み）。

---

## 5. 差分再レビュー結果（`PT-05b` / 計画版 `r1` 改訂確認）

- **レビュー担当**: `fm-dev-reviewer`（Lv.3・作業 ID `PT-05b`）
- **対象ソース版**: Git `HEAD` `092e7fd`（`092e7fdf8b787507c2e143afd939a0ad35d5ac4d`）
- **次に進みたい作業**: `implement` 工程（Wave 1 `WP-1A` 着手）
- **最終進行可否結論**: **`ready`（`Must-fix` 2 件全解消、`Critical: 0 / Must-fix: 0 / Suggest: 2［見送り］`）**

### 5.1 前回所見の解消・継続・新規サマリ

| 所見ID | レベル | 状態 | 根拠・確認結果（`Evidence class` / `Evidence`） |
| :--- | :---: | :---: | :--- |
| **`RV-001`** | `Must-fix` | **解消** | `E3`, `E4` / `docs/plan_20261226_ring1_mcp_hub/40_specification.md:"acp_bootstrap_wiring"`, `docs/plan_20261226_ring1_mcp_hub/42_spec_wire_drivers_and_core_cleanup.md:"実組立は \`packages/agent_acp/lib/src/server/acp_bootstrap_wiring.dart\` で行う"`, `docs/plan_20261226_ring1_mcp_hub/42_spec_rpc_cli_profiles_and_purity.md:"`mergeMcpServers(...)` で事前合体**しない**"`, `docs/plan_20261226_ring1_mcp_hub/41_work_packages.md:"`sessionMcpSpecs` のみを `ServiceSessionCompilationContext.sessionMcpServers` へ渡し"`。CLI `--mcp-server` の共有スコープ一元化と `session/new` `sessionMcpSpecs` のみの `acp_bootstrap_wiring.dart` 経由渡しが一貫反映され、`REQ-01` AC2 および実コード `092e7fd` と矛盾なく整合。 |
| **`RV-002`** | `Must-fix` | **解消** | `E3` / `docs/plan_20261226_ring1_mcp_hub/42_spec_mcp_hub_service_and_security.md:"実在パラメータ \`allowedInRing3: false\`, \`allowedInGroupChat: false\`, \`allowedInConsultSession: false\`, \`allowedInBootstrapPhase: false\`, \`minStage: 3\`"`。実コード `SyscallExposurePolicy` の正確なパラメータ名へ訂正され、Retrospective / MemoryConsolidate の第 1 防御（`ServiceRegistry.isCommandVisibleInSchemaContext`＋`deriveChildSession`）および第 2 防御（`checkPreconditions`）が正確に記述された。 |
| **`RV-003`** | `Suggest` | **見送り（記録維持）** | 通常モードの任意改善（`WP-1B` の許可編集範囲内のため進行阻害なし）。 |
| **`RV-004`** | `Suggest` | **見送り（記録維持）** | 通常モードの任意改善（実装時に既存 Ring 1 サービス実装から自明に解決可能）。 |
| **新規指摘** | — | **0 件** | 今回の局所修正による新たな不整合・ID 重複・排他所有権の破綻・Ring 0 編集要求はなし。 |

### 5.2 進行可能範囲と開始条件
- **進行可能範囲**: 計画版 `r1`（`RV-001` / `RV-002` 反映済み）で **`implement` 工程 Wave 1 `WP-1A` へ即時着手可能（`ready`）**。
- **開始・維持条件**: `41_work_packages.md` の 4-Wave・9 WP・4 Gate 順序、排他ファイル所有権、および全 WP 共通の不変条件 `git diff 092e7fd -- packages/agent_kernel/` 空（Ring 0 差分 0 行）を遵守すること。
