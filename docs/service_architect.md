# Ring 1 System Service アーキテクチャ設計 (`service_architect.md`)

本書は、エージェント基盤システム **『束石 (Tsuka-Ishi)』**（FM Agent OS / `fm-agent-kernel`）における **Ring 1 System Service 層** の設計原則・パッケージ境界・通信規約・LLM 公開戦略・運用ルールを定義するベースドキュメントです。

システム全体の構成については [アーキテクチャ設計 (`docs/architect.md`)](./architect.md) を参照してください。

> [!IMPORTANT]
> **本書のステータス（Living Document）**:
> **Step 1（Ring 0 汎用 IPC 基盤 ＋ `agent_kanban` 完全移行）は実装済み（As-Built）** です（コア 48 syscall 固定・`ServiceManifest` / `ServiceRegistry` / `ToolCallNormalizer`・3 段階 Exposure Tier・6 `direct` `kanban_*` ＋ 1 `discoverable` `board_reorder` ＋ 7 `legacyAliases`・`mountedServices` 診断）。
> **Step 2〜4**（`SharedBoard` パッケージ分離、`SystemEventBus`、`SystemServiceHost` 全面ファサード分割、CLI `--profile` / `--enable-service` / `--disable-service`、`Observer` / `Growth`）は**未実装の後続予定（Target Architecture）**として明確に区別しています。全体の確定仕様は [docs/architect.md](./architect.md) および [docs/ref_kernel.md](./ref_kernel.md) も併せて参照してください。

---

## 1. 基本思想と 1-exe Framekernel 原則

### 1.1 Ring 0 と Ring 1 の責務分離

L4 マイクロカーネルの最小性原則と Framekernel（単一アドレス空間内での言語・型・パッケージ境界による特権分離）の考え方に基づき、FM Agent OS では「機構」と「機能」を次のとおり分離します。

> **Ring 0 は機構（Mechanism）を提供し、Ring 1 は機能・業務方針（Policy & Service）を提供する。Ring 1 のサービスやコマンドの増減によって、Ring 0 の実装およびコアシステムコール体系が変化してはならない。**

| レイヤー | 責務 | 該当コンポーネント例 |
| :--- | :--- | :--- |
| **Ring 0 (Kernel / TCB)** | プロセス管理、単一システムコール検問（`SyscallGate`）、`svc:*` スコープ分離 Capability、Quota 会計、承認ゲート、VFS 境界、出力上限・秘密マスク、構造化監査 | `packages/agent_kernel` |
| **Drivers & Core Runtime** | OS / VCS (`jj`) / LLM / Web / MCP ドライバ、基本 ReAct ループ、3 セグメントコンテキスト合成・ページング、Ring 1 ホスト契約 | `packages/agent_drivers`, `packages/agent_runtime` |
| **Ring 1 (System Services)** | 特定ドメインの状態管理・業務ルール・ワークフロー制御・協調基盤・観測・自律成長（着脱可能なシステムサービス群） | `packages/agent_kanban`, 将来の `agent_shared_board` / `observer` / `agent_growth` 等 |
| **Ring 2 / Ring 3 (Agents)** | 与えられた権限と公開ツールの範囲内で行う計画・探索・編集・サービス呼び出し（非信頼 LLM プロセス） | `LeadAgent` (Ring 2), `WorkspaceWorker` / `Explorer` / `WebResearcher` (Ring 3) |

### 1.2 単一実行ファイル（1-exe）内部区切り方針

FM Agent OS の Ring 1 サービスは、別 `.exe`（外部 OS プロセス）へ分割するのではなく、**内部的に厳格に区切った上で単一の `build/agent_os_daemon.exe`（および CLI / Workbench の計 3 `.exe`）へ AOT コンパイルする構成** を採ります。

- **脅威モデルとの整合**: 防波堤が守る対象は「勘違い・暴走する Ring 2/3 の LLM」および「外部コマンド（Win32 Job Object 隔離）」です。ホストがコンパイル時に信頼して組み込む Ring 1 コードを同一プロセスに置くことで、Windows 上での単一バイナリ配布性、ゾンビデーモン防止、および `JjRepositoryLockRegistry` / `ProviderExecutionQueue` の安全なインプロセス共有を維持します。
- **将来の分離余地の保持**: 同一プロセス内であっても、**① パッケージ DAG による直接参照の禁止** と **② JSON 互換データのみによる境界通信（クロージャや内部参照の受け渡し禁止）** を徹底することで、将来特定サービスを Dart `Isolate` や外部プロセスへ移す余地を構造的に保持します。

### 1.3 機能の配置判断基準

新しい機能を追加する際は、以下の順序で配置先を決定します。

| 判定基準 | 配置先 | 具体例 |
| :--- | :--- | :--- |
| プロセス安全境界・権限・承認・クオータ・監査の **強制機構** か？ | **Ring 0 (`agent_kernel`)** | `SyscallGate`, `CapabilityTable`, `ServiceCommandResolver` |
| OS・ファイル・`jj`・LLM・HTTP・MCP の **低レベル I/O プリミティブ** か？ | **Driver (`agent_drivers`)** | `HostFsDriver`, `JjDriver`, 7 LLM ドライバ |
| あらゆるエージェントの実行に必須の **基本ランタイム制御** か？ | **Core Runtime (`agent_runtime`)** | `ProcessRunner`, `SessionContextCompiler`, `ActorSessionManager` |
| 特定分野の状態管理・業務進行ルール・着脱可能な補助／観測／学習機能か？ | **Ring 1 Service (`packages/agent_*`)** | `kanban`, `shared_board`, `observer`, `growth` |
| 既存ツールの組み合わせ手順・開発規約・プロンプト上の行動指針か？ | **Skill (`.agent_os/skills/`)** | `ao-dev-kanban`, `ao-dev-plan`, `ao-dev-reviewer` |

---

## 2. パッケージ依存構造と境界ガードレール

1-exe 構成において内部境界が浸食されるのを防ぐため、Dart Pub Workspaces のパッケージ依存グラフ（DAG）をコンパイル時の防波堤として使用します。

```mermaid
graph TD
    subgraph Core["Core 5 パッケージ（Ring 1 依存ゼロ）"]
        wire["agent_wire<br/>(共通 Wire・通信基盤)"]
        kernel["agent_kernel<br/>(Ring 0 TCB・ServiceCommandResolver IF)"]
        domain["agent_domain<br/>(純粋コアドメイン)"]
        drivers["agent_drivers<br/>(OS / VCS / LLM / Web / MCP ドライバ)"]
        runtime["agent_runtime<br/>(基本ランタイム・SystemService 契約・Registry・EventBus)"]
    end

    subgraph Ring1["Ring 1 System Services（横の相互 import ゼロ）"]
        kanban["agent_kanban<br/>(カンバン・積層タスク)"]
        sboard["agent_shared_board<br/>(共有ボード・Step 2 分離予定)"]
        observer["observer / growth 等<br/>(Step 3〜4 追加・分離予定)"]
    end

    subgraph Root["Composition Root（1-exe 組み立て点）"]
        acp["agent_acp<br/>(agent_os_daemon.exe / acp_cli_client.exe)"]
    end

    workbench["agent_workbench<br/>(Pure-Wire Web ワークベンチ)"]

    kernel --> wire
    domain --> kernel
    drivers --> domain
    drivers --> kernel
    drivers --> wire
    runtime --> drivers
    runtime --> domain
    runtime --> kernel

    kanban --> runtime
    sboard --> runtime
    observer --> runtime

    acp --> runtime
    acp --> kanban
    acp --> sboard
    acp --> observer
    workbench --> wire
```

### 構造上の必須ルール（`mise run check` 自動検査対象）

1. **コアから Ring 1 への逆依存禁止**: コア 5 パッケージ（`agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`）は、いかなる Ring 1 サービスパッケージも import してはなりません（`E3-6`）。
2. **Ring 1 サービス間の相互依存禁止**: ある Ring 1 サービスが別の Ring 1 サービスを直接 import することを禁止します。サービス間の連携は後述する Plane 3（`SystemEventBus`）を介して疎結合に行います。
3. **Pure-Wire クライアント境界の維持**: `agent_workbench` は `agent_wire` のみに依存し、Ring 1 サービスパッケージへ直接依存しません（`E3-4`）。
4. **単一 Composition Root**: どの Ring 1 サービスをバイナリに組み込み、起動時にマウントするかは `agent_acp`（`AcpServer`）のみが決定します。

---

## 3. 4 プレーン通信アーキテクチャ

1-exe 内でエージェント・外部 UI・複数サービスが安全に協調できるよう、通信経路を以下の **4 つのプレーン** に分離します。

```text
  [Plane 2: External Client RPC]
  CLI / Workbench / Zed ──(_fm_agent_os/*)──▶ AcpRpcRouter ──────▶ Ring 1 Service
                                                                       ▲   │
  [Plane 1: Agent Service Call]                                        │   │ [Plane 3: In-Process Event]
  Ring 2/3 Agent ──(sys_service_*)──────────▶ Ring 0 SyscallGate ──────┘   ▼
                                                                    SystemEventBus
                                                                       │   │
  [Plane 4: Host Lifecycle & Jobs]                                     ▼   ▼
  AcpServer / Runtime ──(onMount/session/switch/dispose)─────────▶ Ring 1 Services
```

| プレーン | 経路 | 用途・設計規約 |
| :--- | :--- | :--- |
| **Plane 1: Agent IPC (`Service Call`)** | Ring 2/3 → `SyscallGate` → Ring 1 | **LLM からの要求・応答**。非信頼入力として扱い、必ず Ring 0 `SyscallGate` で宛先解決・`svc:<id>` 権限・Quota・Hook・承認・出力上限・秘密マスク・監査を通過させる。ペイロードは JSON 互換値のみ。 |
| **Plane 2: External RPC** | CLI / Workbench / Zed → `AcpRpcRouter` → Ring 1 | **人間・外部クライアント向けの管理／UI 操作**。LLM のターン Quota を消費しない。新規サービスは `_fm_agent_os/<serviceId>/*` 名前空間を使用する（既存の `board_*` / `stack_*` 等はワイヤ互換を維持）。 |
| **Plane 3: Service Event (`SystemEventBus`)** | Ring 0 / Runtime / Ring 1 → 購読サービス | **発生した事実の一方向通知（Pub/Sub）**（Step 3 導入予定）。`<serviceId>.*`（例: `kanban.card.completed`）および `kernel.*`（例: `kernel.turn.completed`）トピックで配信し、購読者ごとの例外を隔離する。 |
| **Plane 4: Lifecycle & Signal / Job** | Host → Ring 1 | 起動時 `onMount`、セッションへの権限・VFS ACL 寄与、`workspace_switch` 事前検査、ペルソナ削除ガード、終了時の逆順 `dispose()`、および永続バックグラウンドジョブ実行（Step 4 汎用化予定）。 |

---

## 4. Service Manifest と Host 契約

### 4.1 単一ソース宣言（`ServiceManifest` / `ServiceCommandSpec`）

コマンドを 1 つ追加するためにカタログ・権限判定・スキーマ・ACP 表示・プロンプトを別々に編集する二重管理を排し、各 Ring 1 サービスは自身の仕様を **単一の `ServiceManifest`** として宣言します（**Step 1 実装済み**）。

| 階層 | 主な宣言項目 |
| :--- | :--- |
| **`ServiceManifest`**（サービス単位） | `serviceId`（`^[a-z][a-z0-9_]{1,31}$`）、`version`、`description`（概要）、`whenToUse`（利用場面）、`commands`、排他所有プレフィックス（`ownedSessionKeyPrefixes`, `ownedWorkspacePrefixes`）、Bot ホーム VFS 保護パス（`botHomeReadOnlySubpaths`, `botHomeWritableExceptions`） |
| **`ServiceCommandSpec`**（コマンド単位） | `name`（サービス内一意）、`description`、`inputSchema`、`example`、`effect`（`read` / `write` / `admin`）、`requiredRight`（`CapRight`）、`exposureTier`（`direct` / `discoverable` / `hidden`）、公開条件（Ring 3 / 相談 / グループチャット / Bot Mode 制約）、`opensPassGateOnMutation`、`applyIoCap` / `cappedTextFields`、`legacyAliases`、検証・承認プレビュー・ACP 表示記述子、`handler` |

- **Capability スコープの自動導出**: サービスの権限スコープは `serviceId` から機械的に **`svc:<serviceId>`**（例: `svc:kanban`, `svc:shared_board`）と決定されます。`'svc:*'` スコープは通常の `/workspace` アンビエント権限から完全に分離されており、明示的に付与されたセッションでのみ有効です。
- **起動時 Fail-Fast 衝突検査**: `serviceId`、同一サービス内の `command`、公開ツール名、`legacyAliases`、RPC メソッド名、排他所有プレフィックスの重複はすべてデーモン起動時に検出し、暗黙の先勝ち上書き（シャドーイング）を許さず即座にエラーとします。
- **決定論的合成**: 複数サービスがセッションに寄与する VFS サブパス・プロンプトヒント・ツール定義は `serviceId` 昇順（ツールスキーマは最終辞書順）で合成し、マウント順に依存しない Prefix KV キャッシュ安定性を保証します。

### 4.2 役割別 Host ファサード（`SystemServiceHost` の最小権限化）

すべての Ring 1 サービスにランタイム内部の全オブジェクトを渡すのではなく、サービスの性質に応じて必要なホスト機能だけを参照できる狭小ファサード構成へ段階的に整理します（**Step 2 以降で分割予定**。Step 1 では `KernelBootstrapConfig.appliedServiceIds` 冪等ガード、`resolveSessionPolicy` 競合 Fail-Closed、`ownedWorkspacePrefixes` によるステップ上限解決を実装済み）。

- **`ServiceHostCore`**: 時計（`clock`）、破棄状態、アクティブスコープ参照、ACP 通知送信、`SystemEventBus`（全サービス共通）
- **`ServiceHostWorkspace`**: `JjRepositoryLockRegistry`、`jj` 実行パス、ワークスペース／Bot ホームパス解決（VCS・ファイル連携サービス向け）
- **`ServiceHostRuntime`**: `ActorSessionManager`、`ProviderExecutionQueue`、`ModelCatalogService`、補助セッション生成、シグナル配信（自律実行・オーケストレーション系サービス向け）
- **`ServiceHostExtensions`**: `PersonaUsageGuard`、`TaskBoundRpcDelegate` 等のホスト拡張フック登録

---

## 5. Ring 0 汎用 Service Call とセキュリティ不変条件

### 5.1 固定する 3 種類のコアシステムコール

Ring 1 サービス向けの汎用システムコールは以下の **3 種類のみ** を Ring 0 / コア側に固定します。これにより、Ring 1 サービスやコマンドが今後どれだけ増えてもコアのシステムコール体系（現在 48 種）は変化しません（**Step 1 実装済み**）。

| システムコール | 役割 |
| :--- | :--- |
| **`sys_service_list()`** | 呼び出し元プロセス（PCB / CSpace / セッション種別）から利用可能なサービス一覧（`id`, `description`, `whenToUse`）を返す。 |
| **`sys_service_describe(service, command?)`** | `command` 省略時は対象サービスの利用可能コマンド一覧と概要・`effect` を返し、`command` 指定時は `inputSchema`・`example`・副作用を含む詳細仕様を返す。業務ハンドラは起動しない。 |
| **`sys_service_call(service, command, args)`** | 指定された `(service, command)` を解決し、Ring 0 `SyscallGate` の Stage 1〜8 監視下で実行して結果を返す。 |

### 5.2 Ring 0 `SyscallGate` が強制する 5 つの不変条件

`agent_kernel` には個別サービスを知らない最小解決インターフェース（`ServiceCommandResolver`）のみを置き、汎用 IPC 経由であっても既存の個別 syscall と同等の防波堤強度を維持します。

1. **権限検査前の宛先確定と `'svc:<serviceId>'` 強制**:
   - Stage 1 で `(service, command)` から実行定義を確定し、未マウント・非公開コマンドはハンドラに一切到達させません（エラーメッセージにも非公開コマンド候補を漏らしません）。
   - 要求スコープは Ring 0 が `'svc:$serviceId'` を強制適用し、各コマンド固有の `requiredRight`（`read` / `writeCow` 等）を Stage 2 で厳密に照合します。
2. **Stage 3 Hook の Target Lock（宛先改ざん禁止）**:
   - `beforeSyscall` Hook（`HookModifyArgs`）が変更できるのはコマンド内側の `args` のみに限定します。`service` や `command` の書き換えは `EPERM: HOOK_TARGET_MUTATION_FORBIDDEN` で拒否し、引数変更後は同一コマンド定義で Stage 1/2 再検証を行います。
3. **承認署名のサービス名前空間隔離**:
   - `ApprovalGate` の `allow_always` 署名は Ring 0 が自動的に `'svc:$serviceId:$command:<sig>'` へ名前空間付けし、別サービスや別コマンドへの承認流用を防止します。
4. **`sys_request_approval` との完全一貫性**:
   - 明示的事前承認（ワンタイム `ApprovalGrant` チケット）でも同じ宛先解決・正規化を通し、本実行と同一の `(pid, 'sys_service_call', canonicalArgsJson)` で照合します。
5. **構造化監査ログ（`syscalls.jsonl`）へのサービス帰属記録**:
   - `SyscallAuditRecord` に `serviceId`・`serviceCommand`（および別名経由時の `invokedViaAlias`）を記録し、どのサービスのどの操作が許可／拒否されたかを文字列パースなしで追跡可能にします。

---

## 6. LLM に対するツール公開戦略と KV キャッシュ保護

FM Agent OS はクラウド大規模モデルだけでなく、`local-ollama/gemma4:12b` や `qwen3.8:27b` などのローカル／中規模 LLM も主要ターゲットとしています。また、Segment 0（不変 Prefix）の単調維持による **KV Prefix キャッシュヒット率最大化** を重視しています。

そのため、「Ring 0 のシステムコール数を絞ること」と「LLM に見せる Tool Schema を最適化すること」を分離し、`/skills` と同様の **3 段階 Exposure Tier** を併用します。

### 6.1 3 段階の Exposure Tier

| Tier | Segment 0 への公開形態 | 呼び出し経路 | 主な対象 |
| :--- | :--- | :--- | :--- |
| **`direct`**（昇格フラットツール） | Manifest から `<serviceId>_<command>`（例: `kanban_board_get`）の型付きフラット Tool Schema を生成して Segment 0 に常設 | LLM はフラット引数で直接呼出 → `ProcessRunner` 直前の `ToolCallNormalizer` が `sys_service_call` へ自動変換 | 利用頻度が高く、ネスト JSON での引数ミスを避けたい主要操作 |
| **`discoverable`**（探索・汎用呼出） | 個別 Tool Schema は展開せず、Segment 0 のシステム指示に **1 行のサービス索引** のみ記載 | 必要時に `sys_service_describe` で仕様を確認し、`sys_service_call` で実行 | 低頻度操作・管理操作・将来追加される多数の拡張コマンド |
| **`hidden`**（LLM 非公開） | Segment 0 に一切公開しない | 外部 RPC（Plane 2）や `SystemEventBus` 購読（Plane 3）のみで動作 | `observer` 等の監視サービス、UI 専用操作 |

### 6.2 変換フローと KV キャッシュ・グループチャット規約

```text
  kanban_board_get(cardId: "card_01")        [direct 昇格ツール]
  sys_board_get(cardId: "card_01")           [legacyAliases 互換名]
  sys_service_call(service: "kanban",        [汎用呼び出し]
    command: "board_get", args: {...})
                  │
                  ▼  ToolCallNormalizer（Gate 進入前に 1 回だけ正規化）
  SyscallRequest("sys_service_call", {service: "kanban", command: "board_get", args: ...})
                  │
                  ▼
        Ring 0 SyscallGate（Stage 1〜8 単一通過・Quota 二重消費なし）
                  │
                  ▼
        Ring 1 Kanban Service
```

- **Segment 0 不変の鉄則**: `sys_service_list` / `sys_service_describe` の結果は常に **Segment 2（ツール実行結果）** として返却し、セッション実行中に Segment 0 のツール定義配列を動的に書き換えることはしません。これにより Prefix KV キャッシュの破壊を完全に防ぎます。
- **新旧名の二重公開禁止**: `legacyAliases`（旧 `sys_board_*` 等）は過去の会話スナップショットや移行期スキルの互換受理専用とし、Segment 0 には正規名のみを公開します。
- **グループチャット `[PASS]` 抑制との連携**: `LeadingPassStreamGate` は `(toolName, args)` から対象コマンドの `opensPassGateOnMutation` 属性を参照します。これにより、`sys_service_call` 経由であっても参照系（`board_get` 等）では先頭 `[PASS]` のストリーム抑制を維持し、更新系（`board_update` 等）でのみ即座に抑制を解除します。
- **ACP 表示の統一**: `AcpEventMapper` は `(serviceId, command)` 単位で表示記述子を解決するため、3 経路のどれで呼ばれても CLI・Web ワークベンチ・Zed 上で同一のツールタイトル・整形結果が表示されます。

---

## 7. 運用・永続化・診断・障害隔離

### 7.1 1-exe の起動プロファイルとサービス選択

単一の `agent_os_daemon.exe` に標準 Ring 1 サービス群を同梱し、起動時のオプションで構成を選択します。

- **現行（Step 1 実装済み）**: 既定で `agent_kanban` をマウントし、`--no-kanban` 指定時は非マウント（コア 48 syscall のみ公開、`mountedServices: []`、未マウント RPC は Fail-Closed）。テスト・埋め込み用途では `AcpServerConfig(services: [...])` で 0〜N 件を明示指定可能。
- **Step 2 以降の標準 CLI（予定）**: サービス増加に伴う否定フラグ乱立を防ぐため、`--profile <full|coding|core>` によるプリセット選択と、`--enable-service <id>` / `--disable-service <id>` による個別増減を導入します（`--no-kanban` は `--disable-service kanban` の互換エイリアスとして維持）。

### 7.2 永続データ配置と VFS 保護規約

複数サービスがファイルシステム上で衝突したり、LLM が `sys_write_file` でサービス管理ファイルを直接改ざんしたりするのを防ぐため、以下の配置ルールを適用します。

- **既存互換パス（維持）**:
  - `kanban`: `<target_repo>/.agent_os/kanban/cards/`（モード A）、`<bot_home>/board/`（モード B/C：`card.md` は VFS Read-Only、`artifacts/` のみ書込例外許可）
  - `shared_board`: `<bot_home>/shared_boards/<boardId>.md`（VFS Read-Only 保護）
- **新規サービスの標準パス**:
  - リポジトリ単位状態: `<target_repo>/.agent_os/services/<serviceId>/`（VCS 非追跡）
  - Bot ホーム VCS 追跡データ: `<bot_home>/services/<serviceId>/`（必ず `ServiceManifest.botHomeReadOnlySubpaths` に登録して直接ファイル書込から保護する）
  - Bot ホーム一時・統計データ: `<bot_home>/.agent_os/services/<serviceId>/`（VCS 非追跡）

### 7.3 可観測性と 1-exe 内の障害隔離

- **オフライン・オンライン診断（Step 1 実装済み）**:
  - `acp_cli_client context inspect` および `_fm_agent_os/status` にて、マウント済みサービス一覧（`id`, `version`, Tier 別コマンド数 `direct` / `discoverable` / `hidden`, `grantedScopes`, `grantedRights`, `directTools`, `discoverableCommands`）を `mountedServices` として確認できます（`--no-kanban` 時は空一覧）。
- **障害隔離の 4 原則**:
  1. **起動時**: ID・コマンド名・RPC・排他プレフィックスの衝突や不正なサービス指定は **Fail-Fast** で起動拒否する。
  2. **コマンド実行時**: サービスハンドラ内の未捕捉例外は `SyscallGate` Stage 5 が捕捉・秘密マスク・監査記録して `EIO` エラー結果へ変換し、デーモンプロセス自体はクラッシュさせない。
  3. **イベント配信時**: `SystemEventBus` 購読者の例外は購読者単位で隔離して `stderr` へ記録し、イベント発行元の処理を阻害しない。
  4. **シャットダウン時**: マウントと逆順で `dispose()` を非同期実行し、一部サービスの解放失敗時も残りのサービス解放と監査ログのフラッシュを完遂する。

---

## 8. Ring 1 サービスカタログ（現行および移行・拡張候補）

| サービス ID | パッケージ | 主な責務 | 主な公開形態 | 状態 |
| :--- | :--- | :--- | :--- | :--- |
| **`kanban`** | `packages/agent_kanban` | 6 カラムカンバン、職務分掌レビュー、`BoardMainlineIntegrator` 本流自動統合、Plan Squash、`StackedTaskManager` | 6 `direct` (`kanban_*`) + 1 `discoverable` (`board_reorder`) + 7 `legacyAliases` + RPC (`board_*`, `stack_*`) | **Step 1 移行完了（実装済み）** |
| **`shared_board`** | `packages/agent_shared_board`（予定） | マルチペルソナ共有 Markdown ボードの直列化読み書き・更新通知 | `direct` (`shared_board_*`) + RPC (`shared_board_*`) | コア内蔵（**Step 2 で Ring 1 分離**） |
| **`observer`** | 新規 Ring 1（予定） | セッション・ペルソナ・サービス別のトークン／KV キャッシュ／エラー率／反復兆候のリアルタイム集計 | `hidden`（LLM ツール 0 件）+ EventBus 購読 + 診断 RPC | **Step 3 で新規実装** |
| **`growth`** | `packages/agent_growth`（予定） | 軌跡蒸留、隔離 `ws-retro-*` 事後内省、スキル自動生成・統合、`growth_revert` | EventBus 購読 + 汎用 Job Port + RPC (`growth_*`, `reflect`) | コア内蔵（**Step 4 で Ring 1 分離**） |
| **`tool_assist`** | 拡張候補 | ローカル／中規模 LLM のパッチ不一致・JSON 引数エラーに対する修正ヒント提示 | Gate Hook / Event 連携 | Step 5+ 候補 |
| **`conference`** | 拡張候補 | グループチャットの進行プロトコル（Round Robin / Moderator / Design Review 等）の交換可能化 | オーケストレーション + RPC | Step 5+ 候補 |
| **`verification`** | 拡張候補 | 隔離 `jj workspace` での独立ビルド・テスト・別モデル自動検証 | `discoverable` / Event 連携 | Step 5+ 候補 |

---

## 9. 段階的施工ロードマップ（各 `fm-dev-plan` 1 回単位）

本アーキテクチャは以下のステップに分割し、各ステップごとに `fm-dev-plan` による詳細設計・実装・AOT 検証・本書および `docs/architect.md` の As-Built 更新を行います。各ステップの詳細な In Scope / Out of Scope は [04_ring1_development_steps.md](./plan_20261220_ring1_service_architect/04_ring1_development_steps.md) を参照してください。

1. **Step 1（✅ 実装済み：Ring 1 汎用 IPC 基盤 ＋ `agent_kanban` 完全移行）**:
   - Ring 0 の固定 3 syscall（`sys_service_list` / `sys_service_describe` / `sys_service_call`、コア 48 種固定・`kAcpSyscallCatalog` 47 記述子）＋5 不変条件、`ServiceManifest` / `ServiceRegistry` / `ToolCallNormalizer`、`agent_kanban` 7 操作の Manifest 一本化と正規名 `kanban_*` 切替（`board_reorder` は `discoverable`、旧 `sys_*` 7 種は `legacyAliases` 互換）、モック複数サービスによる共存証明、`mountedServices` 診断、`E3-6` 拡張と JSON ラウンドトリップ検査。
2. **Step 2（予定・未実装：`SharedBoard` の Ring 1 分離 ＋ CLI プロファイル運用）**:
   - `packages/agent_shared_board` 分離（Ring 0 無変更の実証・コア固定 45 syscall 確定）、`SystemServiceHost` 狭小ファサード整理、`--profile` / `--enable-service` / `--disable-service` 導入、Ring 1 相互 import 禁止検査の自動化。
3. **Step 3（予定・未実装：`SystemEventBus` 導入 ＋ `Observer` 実装 ＆ LLM 露出計測）**:
   - Plane 3 インプロセスイベントバス実装、LLM ツール 0 件の `observer` サービス追加、ローカル／クラウド LLM 実測に基づく `direct` / `discoverable` 既定バランスの確定。
4. **Step 4（予定・未実装：`Growth` の Ring 1 分離 ＋ バックグラウンド Job 汎用化）**:
   - 自律成長・内省機能の `packages/agent_growth` 分離（Kanban との直接結合を EventBus 購読へ置換）と永続バックグラウンドジョブ実行ポートの汎用化。
5. **Step 5 以降（予定・候補：任意の機能拡張サービス）**:
   - `tool_assist`、`conference`、`verification` 等を必要に応じて 1 テーマ 1 プランで追加。

---

## 関連ドキュメント

- [システム全体アーキテクチャ (`docs/architect.md`)](./architect.md)
- [`agent_os_daemon` 詳細リファレンス (`docs/ref_kernel.md`)](./ref_kernel.md)
- [初期検討・設計ノート (`docs/plan_20261220_ring1_service_architect/`)](./plan_20261220_ring1_service_architect/04_ring1_development_steps.md)
  - [01: Kanban 分離レビューと Ring 1 拡張構想](./plan_20261220_ring1_service_architect/01_kanban_service_review.md)
  - [02: Ring 1 Service の標準化と Ring 0 の汎用 IPC](./plan_20261220_ring1_service_architect/02_ring1_service_architect.md)
  - [03: 1-exe 前提の Ring 1 Service 設計・運用方針](./plan_20261220_ring1_service_architect/03_ring1_inprocess_design_and_operations.md)
  - [04: Ring 1 Service 制作ステップ計画](./plan_20261220_ring1_service_architect/04_ring1_development_steps.md)
