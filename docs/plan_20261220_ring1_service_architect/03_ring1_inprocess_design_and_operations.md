# 1-exe 前提の Ring1 Service 設計・運用方針（fm-agent-kernel 向け提案）

[01_kanban_service_review.md](01_kanban_service_review.md) および [02_ring1_service_architect.md](02_ring1_service_architect.md) の議論と現行コードベースを踏まえ、**「Ring1 Service を別 exe に分離せず、内部的に厳格に区切った上で 1 つの `agent_os_daemon.exe` としてビルド・運用する」** 前提での設計・運用方針をまとめる。

> [!NOTE]
> 本文書の API 名・パッケージ配置・CLI オプション・移行段階は設計提案であり、現行実装済みの仕様と区別する。

---

## 1. 結論：1-exe 内部区切りは「妥協」ではなく fm-agent-kernel の最適解

`fm-agent-kernel`（束石）の脅威モデルと利用形態に照らすと、**Ring1 を同一プロセス内の独立パッケージとして区切り、1 つの Dart AOT バイナリ（`agent_os_daemon.exe`）にまとめる Framekernel 型マイクロカーネル**は、現時点でもっとも合理的な着地点である。

### 1.1 なぜ 1-exe（インプロセス Ring1）が適しているのか

1. **脅威モデルは「誤操作・暴走する LLM（Ring2/3）」であり、ホストが静的に組み込んだ Ring1 コードではない**
   - 外部コマンド隔離は Win32 Job Object、リポジトリ隔離は Jujutsu (`jj`) ワークスペース、権限検問は Ring0 `SyscallGate` が担っている。
   - Ring1 はホストがコンパイル時に信頼して同梱するシステムサービス層であり、OS プロセス分離のコスト（デーモン起動管理、ポート／パイプ管理、ゾンビプロセス回収、プロセス間ロック調整）を払わずに論理境界の恩恵を受けられる。
2. **Windows 単体配布と共有リソースの整合性を保てる**
   - `JjRepositoryLockRegistry`（単一 `_mutex` による `jj` 直列化）や `ProviderExecutionQueue`（LLM 並列度制御）を同一メモリ空間で共有できる。
   - `README.md` の前提どおり、利用者は `build/agent_os_daemon.exe` 1 本を Zed や CLI / Workbench に登録するだけで済む。
3. **「内部の規律」さえ守れば、将来の Isolate／別 exe 化への道は閉じない**
   - パッケージ DAG による依存禁止、JSON 互換ペイロード制約、単一ゲート調停を守っていれば、将来特定のサービスだけを別 Isolate／別プロセスへ逃がしたくなった場合も通信トランスポートの差し替えで対応できる。

### 1.2 `01`・`02` に対する賛成点と、今回さらに踏み込む点

`02` で整理された **「Service Manifest 単一ソース」「3 固定 syscall（`list` / `describe` / `call`）」「Ring0 Gate の 8 ステージ維持」「個別 Tool と汎用 IPC の分離」** は、本プロジェクトの設計思想に非常に良く合致しており全面的に賛成する。

その上で、`fm-agent-kernel` 特有の制約（**Segment 0 の KV Prefix キャッシュ保護**、**ローカル 12B〜27B LLM のツールコール精度**、**現行 `SystemServiceHost` / `AcpBootstrapWiring` の実装上の負債**、**複数サービス共存時の運用**）を踏まえ、本書では以下 5 点を具体化する。

| 観点 | 本書での設計・運用判断 |
|---|---|
| 通信面の整理 | Agent IPC・外部 RPC・サービス間イベント・ライフサイクルの **4 プレーン** を明示分離する |
| Ring0 の最小抽象 | `agent_kernel` には `ServiceCommandResolver` だけを足し、Target Lock と署名名前空間強制を Ring0 で保証する |
| LLM への公開 | `/skills` と同じ思想で **3 段階 Exposure Tier（`direct` / `discoverable` / `hidden`）** を採り、Segment 0 不変を守る |
| 1-exe 内部境界 | **1 Service = 1 Package** で Ring1 相互 import を物理禁止し、`SystemServiceHost` を狭小ファサードへ分割する |
| 運用・ガバナンス | `--profile` + `--enable/disable-service` による 1-exe 起動制御、`mise run check` の自動境界検査、段階的移行ルールを定める |

---

## 2. 設計方針 1：4 プレーン通信モデル

複数サービスを 1-exe 内で共存させると、入口と役割が混ざりやすい。`fm-agent-kernel` 内の通信経路を以下の **4 プレーン** に明示分類し、混線を禁止する。

```text
                [Plane 2: External RPC]
  CLI / Workbench / Zed ──(_fm_agent_os/*)──▶ AcpRpcRouter ──▶ Ring1 Service
                                                                    ▲  │
                [Plane 1: Agent IPC]                                │  │ [Plane 3: In-Process Event]
  Ring2/3 Agent ──(sys_service_*)──▶ Ring0 SyscallGate ─────────────┘  ▼
                                                                SystemEventBus
                                                                    │  │
                [Plane 4: Lifecycle / Signal]                       ▼  ▼
  AcpServer / ProcessSignalDispatcher ──(mount/switch/dispose)──▶ Ring1 Services
```

| プレーン | 呼び出し元 → 宛先 | 通過点 | 信頼境界・ルール |
|---|---|---|---|
| **Plane 1: Agent IPC** | Ring2/3 LLM → Ring1 | Ring0 `SyscallGate` | **非信頼入力**。`svc:<id>` 権限・Quota・Hook・承認・出力上限・秘匿化・監査を 100% 強制。入出力は JSON 互換のみ。 |
| **Plane 2: External RPC** | CLI / Workbench / Zed → Daemon | `AcpRpcRouter` | ローカル操作者向け管理経路。LLM の Quota を消費しない。新規サービスは `_fm_agent_os/<serviceId>/*` 名前空間を使用（既存 `board_*` / `stack_*` は互換維持）。 |
| **Plane 3: Service Event** | Ring0/Runtime/Ring1 → 購読者 | `SystemEventBus` | **一方向の事実通知（Pub/Sub）**。サービス間の直接参照・直接メソッド呼び出しを禁止し、トピック購読で疎結合化する。ペイロードは JSON 互換。 |
| **Plane 4: Lifecycle / Signal** | Host → Ring1 / Process | `AcpServer` / `ProcessSignalDispatcher` | 起動マウント、セッション生成、ワークスペース切替前検査、ペルソナ削除ガード、終了時逆順 `dispose`。 |

### なぜ Plane 3（軽量インプロセス `SystemEventBus`）をこの段階から見据えるのか

`02` では Event は後続検討としているが、現行の [KanbanSystemService](../../packages/agent_kanban/lib/src/kanban_system_service.dart) は `_host.jobScheduler` を直接受け取って `BoardLearningHooks` に渡している。このまま 2 つ目・3 つ目の Ring1 サービス（`shared_board`、`observer`、将来の `growth`）を増やすと、**`SystemServiceHost` が全サービスの具体実装を繋ぐハブ（実質的な密結合）** になってしまう。

1-exe 内部であれば重厚なメッセージブローカーは不要で、以下の最小仕様の `SystemEventBus`（100 行程度の純 Dart クラス）で十分に疎結合化できる。

- **トピック所有権**: サービスは原則 `<serviceId>.*`（例: `kanban.card.completed`）のみ発行可能。`kernel.*`（例: `kernel.turn.completed`、`kernel.syscall.audited`）は Ring0 / Runtime のみ発行。
- **データ契約**: `SystemEvent { topic, sourceServiceId, timestamp, payload: Map<String, dynamic> }`（JSON 互換のみ。オブジェクト参照やクロージャを含めない）。
- **エラー隔離**: 購読者ごとの呼び出しを独立に `try/catch` し、1 つの購読者（例: `observer`）の例外で発行元（例: `kanban`）の処理を絶対に失敗させない。
- **順序と寿命**: 同一トピック内の配信順序を維持し、`dispose()` 時に購読を確実解除する。

---

## 3. 設計方針 2：Ring0 ゲートと 3 固定 syscall の具体設計

### 3.1 `agent_kernel` に入れる抽象は最小限に留める

`agent_kernel` は Ring0 TCB であり、LLM スキーマ・ACP 表示・個別サービスの概念を一切持ってはならない（既存の依存制約を維持）。

そのため、`agent_kernel` に追加するのは以下の **純粋インターフェース 1 組** と **固定 3 syscall 名** に限定する。

```dart
/// agent_kernel に置く最小インターフェース（Service の具体型を一切知らない）
abstract interface class ServiceCommandResolver {
  /// (serviceId, command) に対応する実行定義を返す。
  /// 未マウント・未知コマンド・呼び出し元セッションで非公開なら null。
  ResolvedServiceCommand? resolveCommand({
    required String serviceId,
    required String command,
    required ProcessControlBlock callerPcb,
  });

  /// sys_service_list 用：呼び出し元が実行可能なコマンドを 1 件以上持つ Service 概要のみ返す。
  List<ServiceSummaryRecord> listVisibleServices({
    required ProcessControlBlock callerPcb,
  });

  /// sys_service_describe 用：可視コマンド一覧または単一コマンド仕様を返す。
  ServiceDescriptionRecord? describeService({
    required String serviceId,
    String? command,
    required ProcessControlBlock callerPcb,
  });
}
```

`ResolvedServiceCommand` は既存の [SyscallDefinition](../../packages/agent_kernel/lib/src/syscall_contracts.dart) と同等の実行条件（`requiredRight`、`kind`、`applyIoCap`、`cappedTextFields`、`validateArgs`、`normalizeArgs`、`checkPreconditions`、`evaluatePolicy`、`approvalPreviewBuilder`、`approvalSignatureBuilder`、`resultSummaryBuilder`、`handler`）を持つ。

これにより、**`SyscallGate` と `SyscallPolicyPipeline` の Stage 1〜8 を丸ごと流用でき、Ring0 に重複パイプラインを作らずに済む**。

### 3.2 セキュリティ境界で絶対に譲らない 5 つの不変条件

`02` §6 の方針を現行 [SyscallPolicyPipeline](../../packages/agent_kernel/lib/src/syscall_policy_pipeline.dart) / [ApprovalGate](../../packages/agent_kernel/lib/src/approval_gate.dart) / [AuditLogger](../../packages/agent_kernel/lib/src/audit_logger.dart) へ落とし込む際、次の 5 点を Ring0 の不変条件として固定する。

1. **`requiredScope` の Ring0 自動強制**
   - `ResolvedServiceCommand` に対して、Ring0 側が機械的に `requiredScope = 'svc:$serviceId'` を適用する。
   - Service 側の定義ミスで `requiredScope: null`（`/workspace` アンビエント権限）や他サービスの `svc:other` を参照してしまう事故を構造的に不可能にする。
2. **Stage 1 宛先確定と Stage 3 Hook の Target Lock**
   - `sys_service_call` は Stage 1 冒頭でエンベロープ `{service, command, args}` を検証し、`(lockedService, lockedCommand)` と `ResolvedServiceCommand` を確定する。
   - Stage 3 の `HookModifyArgs` が返したマップで `service` または `command` が変化していた場合、Ring0 が即座に `EPERM: HOOK_TARGET_MUTATION_FORBIDDEN` で拒否する（Confused Deputy 防止）。Hook が書き換え可能なのは内側の `args` のみとし、書き換え後は同じ `ResolvedServiceCommand` の `validateArgs` / `normalizeArgs` / `checkPreconditions` を再実行する。
3. **`allow_always` 署名の Ring0 名前空間プレフィックス強制**
   - Service のコマンドが `approvalSignatureBuilder` を返した場合、Ring0 は常に `'svc:$serviceId:$command:$rawSignature'` へ正規化する（未指定時は `'svc:$serviceId:$command'`）。
   - 別サービスの同名コマンドや曖昧な署名による `allow_always` 流用を構造的に防ぐ。
4. **`sys_request_approval` の共通解決**
   - [ApprovalTicketSyscallHandler](../../packages/agent_kernel/lib/src/approval_ticket_syscalls.dart) が `targetSyscall` を事前検査する際、同じ宛先解決および旧名／生成 Tool 名の正規化を通す。これにより、事前承認チケット（`ApprovalGrant`）と本実行の `(pid, 'sys_service_call', canonicalArgsJson)` が必ず一致する。
5. **監査ログ（`syscalls.jsonl`）のサービス帰属フィールド**
   - `SyscallAuditRecord` に任意の構造化フィールド `serviceId` と `serviceCommand` を追加する。
   - `argsSummary` の文字列パースに頼らず、`syscalls.jsonl` や将来の `Observer` が Ring1 サービス単位の呼び出し回数・拒否率・レイテンシを正確に集計できる。

### 3.3 グループチャット `[PASS]` 抑制ゲート（`LeadingPassStreamGate`）の対応

現行の [LeadingPassStreamGate](../../packages/agent_runtime/lib/src/runner/leading_pass_stream_gate.dart) は `_passGateOpeningTools`（ツール名の `Set<String>`）だけで更新操作を判定している。

これをツール名＋引数の述語に変更する。

```dart
typedef PassGateOpeningPredicate = bool Function(
  String toolName,
  Map<String, dynamic> args,
);
```

- フラット個別ツール（例: `kanban_board_update` / 旧名 `sys_board_update`）が来た場合はツール名から即座に Manifest の `opensPassGateOnMutation` を引ける。
- 汎用 `sys_service_call` が来た場合も、`LlmToolCallEvent.toolCall.arguments` の `(service, command)` から Manifest の `opensPassGateOnMutation` を引ける。
- これにより、`board_get` のような参照呼び出しでは `[PASS]` 抑制を維持し、`board_update` のような更新呼び出しでのみゲートを開く現行仕様を完全に維持できる。

---

## 4. 設計方針 3：LLM 公開戦略 — KV キャッシュ保護とローカル LLM 実用性の両立

`fm-agent-kernel` はクラウド最上位モデルだけでなく、**`local-ollama/gemma4:12b`・`ministral-3:14b`・`qwen3.8:27b` といったローカル／中規模モデル**を日常運用対象にしている（[AcpServer.defaultModelCatalog](../../packages/agent_acp/lib/src/acp_server.dart)）。また、**Segment 0 の Prefix KV キャッシュ維持**を最重要最適化として設計している（[docs/architect.md](../architect.md) §3）。

ここに汎用 IPC だけを安直に持ち込むと、2 つの問題が起きる。

- **問題 A（ローカル LLM のネスト JSON 劣化）**: すべての操作を `sys_service_call(service, command, args: {...})` に寄せると、スキーマの弱いネスト `args` でローカル 12B〜27B モデルの引数誤り率が跳ね上がり、さらに `list -> describe -> call` で 2 ステップ余計に消費する。
- **問題 B（ツール爆発と KV キャッシュ破壊）**: 逆に全 Ring1 サービスの全コマンドを常時フラット展開すると Segment 0 トークンが肥大化する。かといってセッション途中で `describe` に応じて Segment 0 のツールスキーマを動的に書き換えると、Prefix KV キャッシュが毎回全滅する。

### 4.1 解決策：Manifest ベースの 3 段階 Exposure Tier（Segment 0 静的確定）

`fm-agent-kernel` の `/skills`（Segment 0 に短い索引のみ置き、必要時に `sys_skill_read` で Segment 2 に展開する Progressive Disclosure）と同じ設計思想を Ring1 ツールにも適用する。

| Tier | Segment 0 への露出 | 呼び出し方 | 想定コマンド |
|---|---|---|---|
| **`direct`**（昇格フラットツール） | 型付きフラットツールとして Segment 0 に展開 | `kanban_board_get(cardId: ...)`（内部で `sys_service_call` へ変換） | 高頻度・失敗コストが高い操作（`board_list`, `board_get`, `board_transition`, `board_update`, `dispatch_card`, `shared_board_read`, `shared_board_write` 等） |
| **`discoverable`**（オンデマンド） | Segment 0 のシステム指示に **1 行のサービス索引のみ** 記載 | `sys_service_describe` → `sys_service_call` | 低頻度・管理系・実験系（`board_reorder`、将来の `scheduler.*`、`replay.*` 等） |
| **`hidden`**（LLM 非公開） | Segment 0 に一切出さない | 外部 RPC / EventBus / 内部利用のみ | `observer`、Workbench 専用 RPC、管理コマンド |

**鉄則（KV キャッシュ保護）**:
- `direct` ツール一覧および 1 行サービス索引は、**Segment 0 スナップショット生成時（セッション開始・`/reload`・アイドル世代更新時）にのみ決定・固定**し、辞書順ソートする。
- `sys_service_list` / `sys_service_describe` の応答は常に **通常のツール結果（Segment 2 → Segment 1 履歴）** として返し、**実行中ターンの Segment 0 ツール定義を絶対に書き換えない**。

### 4.2 ツール変換（脱糖）の位置と命名規約

```text
LLM Tool Call:
  1) kanban_board_get(cardId: "c1")           [direct 昇格ツール]
  2) sys_board_get(cardId: "c1")              [移行期の legacyAlias]
  3) sys_service_call(service: "kanban",      [汎用呼び出し]
       command: "board_get", args: {cardId: "c1"})
          │
          ▼  ToolCallNormalizer（ProcessRunner で SyscallGate.invoke の直前に 1 回だけ変換）
  SyscallRequest(
    name: 'sys_service_call',
    args: {'service': 'kanban', 'command': 'board_get', 'args': {'cardId': 'c1'}},
  )
          │
          ▼
  Ring0 SyscallGate（Stage 1〜8 を 1 回だけ通過・Quota 二重消費なし）
          │
          ▼
  Ring1 KanbanSystemService
```

- **命名規約**:
  - Ring0 コアシステムコールのみ `sys_` 接頭辞を使う（`sys_read_lines`, `sys_service_list`, `sys_service_describe`, `sys_service_call` 等）。
  - Ring1 サービスの `direct` 昇格ツールは **`<serviceId>_<command>`**（例: `kanban_board_get`, `shared_board_read`）とし、コア syscall と見た目で明確に区別する。
  - 既存の `sys_board_*` / `sys_dispatch_card` / `sys_task_stack` / `sys_shared_board_*` は Manifest の `legacyAliases` に宣言する。
- **重複公開の禁止**:
  - 同一コマンドについて、Segment 0 のツール一覧に「新名と旧名の両方」を同時に並べてはならない（LLM がどちらを呼ぶか迷いトークンも浪費するため）。Segment 0 には常に 1 つの正規名だけを出し、`ToolCallNormalizer` 側で旧名呼び出し（保存済み会話履歴や既存スキル由来）も透過的に受理する。
- **ACP 表示の一貫性**:
  - [AcpEventMapper](../../packages/agent_acp/lib/src/acp_event_mapper.dart) は `sys_service_call` だけでなく `(serviceId, command)` 単位で表示記述子を引く。これにより、LLM が汎用呼び出し・昇格ツール・旧名のどれを使っても、CLI / Web Workbench 上のカードタイトルや結果表示が一致する。

---

## 5. 設計方針 4：1-exe 内部境界・ホスト契約・パッケージ構成

現行コード（[system_service.dart](../../packages/agent_runtime/lib/src/services/system_service.dart)・[acp_server.dart](../../packages/agent_acp/lib/src/acp_server.dart)・[acp_bootstrap_wiring.dart](../../packages/agent_acp/lib/src/server/acp_bootstrap_wiring.dart)）を確認すると、最初の Ring1 サービスとして Kanban を切り出した名残がいくつか残っている。複数サービス時代に向けて、1-exe の内部構造を以下のとおり整理する。

### 5.1 単一ソースの `ServiceManifest` と `ServiceCommandSpec`

現行の `KanbanSystemService` では、権限・スキーマ・カタログ・ACP 表示・ハンドラが複数箇所に分散し、`_withKanbanScope()` のような名前文字列分岐が生じている。これを 1 つの宣言へ集約する。

```dart
class ServiceManifest {
  final String serviceId;            // ^[a-z][a-z0-9_]{1,31}$ （scope は 'svc:$serviceId' に自動固定）
  final String version;              // 例: '1.0.0'
  final String description;          // 1〜2 文の概要（sys_service_list 応答・Segment 0 索引）
  final String whenToUse;            // LLM が利用場面を判断する短い説明
  final List<ServiceCommandSpec> commands;
  final List<String> ownedSessionKeyPrefixes;   // 例: ['card:', 'task:']（排他所有宣言）
  final List<String> ownedWorkspacePrefixes;    // 例: ['ws-card-', 'ws-task-']（排他所有宣言）
  final List<String> botHomeReadOnlySubpaths;   // 例: ['/workspace/board']
  final List<String> botHomeWritableExceptions; // 例: ['/workspace/board/cards/*/artifacts']
}
```

各 `ServiceCommandSpec` は以下を **必須宣言** とする（暗黙デフォルトや名前文字列判定を禁止）：

- `name`（サービス内一意）、`description`、`inputSchema`、`example`
- `effect`（`read` / `write` / `admin`）
- `requiredRight`（`CapRight.read` / `CapRight.writeCow` / `CapRight.admin` 等）
- `exposureTier`（`direct` / `discoverable` / `hidden`）と `exposurePolicy`（Ring3 可否、相談セッション可否、グループチャット可否、Bot Mode 必須有無、カスタム述語）
- `opensPassGateOnMutation`（`bool` — `effect == read` のとき `true` は登録時エラー）
- `applyIoCap` / `cappedTextFields`
- `legacyAliases`（移行期間中のみ）
- `validateArgs` / `normalizeArgs` / `checkPreconditions` / `evaluatePolicy` / `approvalPreviewBuilder` / `approvalSignatureBuilder` / `resultSummaryBuilder` / `displayDescriptor` / `handler`

### 5.2 `SystemServiceHost` の肥大化防止（狭小ファサード分割）

現行の `SystemServiceHost` は `actorManager`, `jobScheduler`, `repoLockRegistry`, `providerQueue`, `modelCatalogService`, `personaInspectionService`, `processSignalDispatcher` などを 1 つの巨大なインターフェースに直置きしており、`Observer` や `SharedBoard` のような軽量サービスにも不要な特権が丸見えになる。

1-exe 前提で過度な抽象化を避けつつ、Host 契約を役割別の狭小インターフェースに分割する。

| Host Facade | 提供する機能 | 主な利用者 |
|---|---|---|
| **`ServiceHostCore`**（全サービス必須） | `clock`, `isDisposed`, `activeWorkspaceCwd`, `activeAgentHomeDir`, `sendNotification`, `eventBus`（`SystemEventBus`） | 全 Ring1 サービス |
| **`ServiceHostWorkspace`**（任意） | `repoLockRegistry`, `jjExecutable`, `resolveOptionalAgentHomeDir`, `resolveActiveWorkspaceCwd` | `kanban`, `shared_board`, `verification` |
| **`ServiceHostRuntime`**（任意） | `actorManager`, `providerQueue`, `modelCatalogService`, `personaInspectionService`, `processSignalDispatcher`, `bootstrapFactory`, `customizeAuxiliaryBootstrapConfig`, `requireActiveSession` | `kanban`, `conference`, `growth` |
| **`ServiceHostExtensions`**（任意） | `registerPersonaUsageGuard`, `registerTaskBoundRpcDelegate`（将来は prefix ルーティングへ拡張） | `kanban` 等 |

- サービスは `onMount(ServiceHostContext ctx)` で必要なファサードだけを参照する（テストでは `ServiceHostCore` だけの最小モックで済む）。
- `BackgroundJobScheduler` を Host から直接公開するのをやめ、段階的に `SystemEventBus`（例: `kanban.card.completed` → `growth` 購読）または汎用 `JobSubmissionPort` へ置き換える。

### 5.3 現行コードの複数サービス競合ポイントの解消

現行実装で確認された 3 つの競合リスクを、2 つ目のサービス導入前に潰しておく。

1. **二重適用ガードの明示化（`AcpBootstrapWiring`）**
   - 現行は `hasAllCatalogEntries && hasAllCapabilityScopes` というヒューリスティックで二重適用を防いでいるが、コマンドを持たないサービス（`Observer`）や Capability のみのサービスで破綻する。
   - `KernelBootstrapConfig` に `Set<String> appliedServiceIds` を持たせ、サービス ID 単位で冪等に適用判定する。
2. **「先勝ち暗黙シャドーイング」の排除（Fail-Fast 競合検出）**
   - `resolveSessionPolicy()`：全サービスを評価し、同一 `SessionKey` に対して 2 つ以上が非 `null` を返した場合は競合エラーとする（または `ownedSessionKeyPrefixes` によるマウント時重複拒否で静的に防ぐ）。
   - `customWorkingCopySyncForPcb`：`ownedWorkspacePrefixes`（例: `ws-card-`）でルーティングし、重複プレフィックスはマウント時に `StateError` で拒否する。
   - `serviceId`、`(serviceId, command)`、公開ツール名、`legacyAliases`、RPC メソッド名の衝突はすべて **デーモン起動時に Fail-Fast** とする。
3. **決定論的マージ順序**
   - 複数サービスが寄与する VFS サブパス・プロンプトヒント・Segment 0 インデックスは `serviceId` 昇順で結合し、マウント順の揺らぎによる KV キャッシュミスを防ぐ。

### 5.4 1-exe の Dart パッケージ構成と依存グラフ

1-exe で内部境界を「人間と AI の注意力」だけに頼ると必ず崩れる。**Dart Pub Workspaces のパッケージ境界そのものをコンパイル時の防波堤として使う**。

```mermaid
graph TD
    subgraph Core["Core 5 パッケージ（Ring1 への依存 0・厳格維持）"]
        wire["agent_wire"]
        kernel["agent_kernel<br/>(Ring0 TCB + ServiceCommandResolver IF)"]
        domain["agent_domain"]
        drivers["agent_drivers"]
        runtime["agent_runtime<br/>(SystemService 契約 + ServiceRegistry + EventBus)"]
    end

    subgraph Ring1["Ring1 Service 群（横の相互依存 0）"]
        kanban["agent_kanban"]
        sboard["agent_shared_board（移行候補）"]
        observer["agent_observer（新規候補）"]
    end

    subgraph Root["単一 Composition Root（1-exe 組み立て点）"]
        acp["agent_acp<br/>(agent_os_daemon.exe / acp_cli_client.exe)"]
    end

    workbench["agent_workbench<br/>(Pure-Wire / agent_wire のみ依存)"]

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

#### パッケージ粒度の現実的基準（パッケージ爆発を防ぐ）

- **独立パッケージ（`packages/agent_<service>`）にする条件**:
  - 独自の永続ストア・ドメインモデル・状態機械・外部 RPC 群を持つ中〜大規模サービス（`agent_kanban`、`agent_shared_board`、将来の `agent_growth` 等）。
  - **Ring1 サービス同士の `pubspec.yaml` 依存は一切禁止**する（連携は必ず `SystemEventBus` 経由）。
- **軽量・実験的サービスの扱い**:
  - 初期プロトタイプや 1〜2 ファイルの小規模サービス（例: `Observer` の初期実装）でパッケージ管理コストが割に合わない場合は、`packages/agent_services_builtin` のような単一パッケージ内の独立サブディレクトリ（`lib/src/<serviceId>/`）で始めてもよい。ただし内部 import 禁止テストを必ず当て、成長した時点で独立パッケージへ昇格させる。
- **1-exe ビルド（`mise.toml`）**:
  - `agent_os_daemon.exe` は `agent_acp` を唯一の Composition Root として全公式 Ring1 サービスをリンクする。利用者は 1 本の exe のまま起動オプションで有効化するサービスを切り替えられる。
  - 将来「超軽量専用 exe」が欲しくなった場合も、コアと Ring1 が分離済みのため、別エントリポイントから必要なサービスだけを渡して `dart compile exe` するだけで作れる。

---

## 6. 運用方針（設計判断・開発規律・起動管理・診断・移行）

1-exe アーキテクチャを長期的に腐らせないための運用ルールを定める。

### 6.1 機能配置の判定基準（どこに実装すべきか）

新機能や改修の計画時（`fm-dev-plan` 等）に、以下の順で配置先を判定する。

| 判定質問 | Yes なら配置先 | 例 |
|---|---|---|
| プロセス境界・VFS・Capability・Quota・承認・監査といった **安全防波堤の機構** か？ | **Ring0 (`agent_kernel`)** | `SyscallGate`, `CapabilityTable`, `ServiceCommandResolver` |
| OS・VCS・LLM・HTTP・MCP 等の **外界 I/O プリミティブ** か？ | **Driver (`agent_drivers`)** | `JjDriver`, `OllamaDriver`, `Win32JobExecDriver` |
| 全エージェント実行に不可欠な **基本ランタイム制御** か？ | **Core Runtime (`agent_runtime`)** | `ProcessRunner`, `SessionContextCompiler`, `ActorSessionManager` |
| 特定分野の状態管理・業務ワークフロー・着脱可能な補助／観測機能か？ | **Ring1 Service (`packages/agent_*`)** | `kanban`, `shared_board`, `observer`, 将来の `growth` / `scheduler` |
| 既存ツールの組み合わせ手順・レビュー観点・プロンプト上の振る舞いか？ | **Skill (`.agent_os/skills/`)** | `ao-dev-plan`, `ao-dev-reviewer` |

**運用規約（1 行ルール）**:
> **Ring1 のコマンド追加で `agent_kernel`・`agent_runtime`・`agent_acp` を編集しなければならなくなったら、それは共通機構の欠陥であり、個別分岐を足す前に契約を直す。**

### 6.2 `mise run check` に組み込む自動ガードレール

「口約束のアーキテクチャ規約」は AI エージェント開発では数週間で破られる。現行の `E3-6`（コア 5 パッケージの `agent_kanban` 非依存検査）を拡張し、以下を `mise run check` の自動テストとして常時強制する。

1. **依存 DAG 検査（静的テスト）**:
   - コア 5 パッケージ（`agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`）は、いかなる Ring1 サービスパッケージにも依存しない。
   - 任意の Ring1 サービスパッケージは、他の Ring1 サービスパッケージに依存しない。
   - `agent_workbench` は引き続き `agent_wire` のみ依存（Pure-Wire 維持）。
2. **Manifest 契約検査（全マウント対象サービスに対する共通テストスイート）**:
   - `serviceId` 形式チェック（`^[a-z][a-z0-9_]{1,31}$`）。
   - `effect == read` なコマンドに `opensPassGateOnMutation: true` や `CapRight.writeCow` が誤設定されていないか検査。
   - すべてのコマンドに非空の `description`・妥当な `inputSchema`・`example` があること。
   - コマンドの引数および成功応答が `jsonDecode(jsonEncode(x))` でラウンドトリップすること（**将来の別プロセス／Isolate 化可能性を機械的に保証**）。
3. **ゼロ件・組み合わせ構成の回帰テスト**:
   - サービス 0 件（`services: const []`）、単体構成、複数同時マウント構成のすべてで Ring0 コア syscall 数が完全に同一であることを検証する。

### 6.3 1-exe の起動プロファイルと CLI 運用

サービスが増えるたびに `--no-kanban` のような否定フラグを増やすと CLI が破綻する。1-exe の起動オプションを次の 2 層で標準化する。

```powershell
# 1. 既定（full プロファイル相当：組み込み標準サービスをすべて有効化）
build\agent_os_daemon.exe --bot-home <home> --default-model local-ollama/gemma4:12b

# 2. 用途別プロファイルで一括選択
build\agent_os_daemon.exe --profile coding   # 軽量コーディング（kanban/shared_board なし）
build\agent_os_daemon.exe --profile core     # Ring1 サービス 0 件（Ring0 コアのみ）
build\agent_os_daemon.exe --profile full     # 標準フル構成（既定）

# 3. プロファイルに対する個別増減（複数指定可）
build\agent_os_daemon.exe --profile coding --enable-service observer
build\agent_os_daemon.exe --profile full --disable-service kanban

# 4. 既存互換（--no-kanban は --disable-service kanban のエイリアスとして維持）
build\agent_os_daemon.exe --no-kanban
```

- **解決規則**: `AcpServerConfig.services`（プログラム明示指定）＞ `--profile` ＋ `--enable-service` / `--disable-service`（後勝ち・未知 ID は起動時 `exitCode = 64` で即エラー）。
- **クライアント側の振る舞い**: 未マウントサービスの RPC が呼ばれた場合は現行どおり Fail-Closed（専用エラーコード）を返し、Web Workbench / CLI は `_fm_agent_os/status` の `mountedServices` を見て該当タブやコマンドの表示／案内を切り替える。

### 6.4 永続データと VFS 保護の運用ルール

1-exe 内で複数サービスがディスクを共有する際の衝突を防ぐため、永続パスに標準規約を設ける。

- **既存サービス（後方互換優先）**:
  - `kanban`: 現行の `.agent_os/kanban/cards/` および `<bot_home>/board/` をそのまま維持。
  - `shared_board`: 現行の `<bot_home>/shared_boards/` をそのまま維持。
- **新規 Ring1 サービス**:
  - リポジトリ単位データ: `<target_repo>/.agent_os/services/<serviceId>/`
  - Bot ホーム共有データ: `<bot_home>/services/<serviceId>/`（VCS 追跡対象にする場合）または `<bot_home>/.agent_os/services/<serviceId>/`（VCS 非追跡の一時・統計データ、`observer` 等）。
  - Bot ホーム配下に VCS 追跡ファイルを置くサービスは、必ず `ServiceManifest.botHomeReadOnlySubpaths` を宣言し、エージェントが `sys_write_file` でサービス内部ファイルを直接破壊するのを VFS レベルで防ぐ。

### 6.5 診断・可観測性（`context inspect`・`_fm_agent_os/status`・障害隔離）

1-exe に複数サービスが載ると「今何が有効で、どれだけ Segment 0 トークンを食っているか」が見えにくくなる。以下を標準診断に組み込む。

1. **`acp_cli_client context inspect` 拡張**:
   - マウント済み Ring1 サービス一覧（`serviceId`, `version`）。
   - 各サービスの公開コマンド内訳（`direct` 件数 / `discoverable` 件数 / `hidden` 件数）と付与された `svc:*` 権限。
   - **Ring1 サービス由来の Segment 0 ツールスキーマ推定トークン数**（トークン膨張の早期検知）。
2. **`_fm_agent_os/status` 拡張**:
   - `mountedServices: [{ id, version, directTools, discoverableCommands }]` を共通フォーマットで返す。
   - 個別サービスの自由な状態は `serviceStatus.<serviceId>` 配下に隔離し、トップレベルキーの衝突を防ぐ。
3. **1-exe 内の障害隔離ポリシー**:
   - **起動時**: 重複登録・設定矛盾は **Fail-Fast**（中途半端な状態でデーモンを起動しない）。
   - **実行時（Agent 呼び出し）**: Ring1 ハンドラ内の未捕捉例外は `SyscallGate` Stage 5 で捕捉・秘匿化・監査記録し、`EIO` として LLM へ返却（デーモン本体を落とさない）。
   - **実行時（EventBus）**: 購読者例外は隔離し `stderr` へ記録（発行元サービスを巻き込まない）。
   - **終了時**: 現行どおりマウント逆順で `dispose()` し、個別サービスの解放エラーでも後続サービスと監査ログフラッシュを必ず完了させる。

### 6.6 旧名（`sys_board_*` 等）・スキル・保存済みセッションの移行運用

既存の `sys_board_*`・`sys_dispatch_card`・`sys_task_stack`・`sys_shared_board_*` や `.agent_os/skills/ao-dev-kanban/SKILL.md` を壊さずに移行するため、3 段階の互換ポリシーを採る。

- **Phase A（内部統合・外形互換）**:
  - Manifest に `legacyAliases` を定義し、旧名呼び出しをすべて `sys_service_call` へ透過変換する。
  - Segment 0 公開名は既存プロンプト・スキルとの互換を優先して段階的に切り替え、同一コマンドの二重公開は行わない。
- **Phase B（正規名移行・監査可視化）**:
  - `misc/skills/`・内蔵プロンプト・ドキュメントを新正規名（`kanban_*` / `sys_service_call`）へ更新する。
  - 旧名経由で呼ばれた場合、`syscalls.jsonl` に `invokedViaAlias: "sys_board_get"` のような記録を残し、残存利用箇所を観測できるようにする。
- **Phase C（整理）**:
  - 既存スキルおよび保存済みセッションスナップショットの移行が完了したマイルストーンで `legacyAliases` の撤去を判断する（急いで消す必要はない）。

### 6.7 ローカル LLM・KV キャッシュの計測運用

`direct` と `discoverable` の境界は机上で決めきらず、既存の `llm_io.jsonl` と `syscalls.jsonl` を使って定量評価する。

- **評価指標**:
  - Segment 0 の `promptTokens` 増減と `cacheHitRate`（KV キャッシュ維持の確認）。
  - `syscalls.jsonl` における `INVALID_ARGS` 率と、タスク完了までの平均 ReAct ステップ数。
- **運用ガイドライン**:
  - 既定プロファイルで全 Ring1 サービス合計の `direct` 昇格ツールが増えすぎないよう、**新規コマンドの既定 Tier は原則 `discoverable`** とし、「実運用で高頻度に呼ばれ、かつローカル 12B〜27B モデルで `sys_service_call` の失敗が目立つ操作」だけを明示的に `direct` へ昇格させる。

---

## 7. 推奨ロードマップ（1-exe で着実に進める 5 ステップ）

`02` §8.1 の順序をベースに、現行コードの負債解消と検証ポイントを組み込んだ現実的な実行順を提案する。各ステップは独立して `mise run check` と `mise run build` を通せる粒度に保つ。

| Step | 実施内容 | このステップで証明すること |
|---|---|---|
| **Step 1: サービス契約と Host 整理** | `ServiceManifest` / `ServiceCommandSpec` / `ServiceRegistry` を定義。Host を狭小ファサードへ整理し、`AcpBootstrapWiring` の `appliedServiceIds` 化・排他所有権の Fail-Fast 競合検出・`serviceId` 昇順ソートを導入。 | 単一宣言から登録・衝突検出・決定論的セッション合成ができる。 |
| **Step 2: Ring0 汎用 IPC（3 固定 syscall）** | `agent_kernel` に `ServiceCommandResolver` を追加し、`sys_service_list` / `sys_service_describe` / `sys_service_call` を実装。Target Lock、`svc:<id>` 自動強制、`allow_always` 署名名前空間、監査フィールド、`LeadingPassStreamGate` 述語化を実装。テスト用モックサービスで検証。 | Service 0 件でも動作し、同名コマンドを持つ複数サービス間で権限・承認・監査が一切混線しない。 |
| **Step 3: `agent_kanban` の新契約移行** | Kanban 7 操作を Manifest + Exposure Tier（`direct` / `discoverable` + `legacyAliases`）へ移行し、`_withKanbanScope()` や重複カタログ配線を撤去。`ToolCallNormalizer` と `AcpEventMapper` を接続。 | 既存全テスト・CLI・Workbench の挙動を変えずに、二重定義と名前分岐を完全撤去できる。 |
| **Step 4: `shared_board` の Ring1 化 ＋ `SystemEventBus` ＋ CLI プロファイル** | `shared_board` を `packages/agent_shared_board` として Ring1 分離。最小 `SystemEventBus` と `--profile` / `--enable-service` / `--disable-service`、`context inspect` 拡張、DAG 自動検査（Ring1 相互依存禁止）を導入。 | 「Kanban なし / SharedBoard なし / 片方 / 両方」の 4 構成で Ring0 変更ゼロ・コア syscall 数不変を実証する。 |
| **Step 5: `observer` 実装と LLM 露出チューニング** | LLM ツールを 1 つも公開しない（`hidden` のみ）Ring1 サービス `observer` を `SystemEventBus` 購読で実装。`llm_io.jsonl` / `syscalls.jsonl` を用いてローカル Ollama・クラウドモデル双方で `direct` / `discoverable` の最適バランスを検証する。 | 「Kanban と全く性質が異なるサービス」が既存コード無改造で共存でき、設計の汎用性が確認できる。 |

### 今回あえて対象外（Out of Scope）とすること

1-exe 内部区切りの完成度を優先し、以下は Step 5 完了後の別フェーズへ明確に先送りする。

- **Ring1 サービスの別 exe 化・外部プロセス／Isolate 常駐化**（ただし JSON 互換契約とパッケージ DAG により将来の移行余地は常に保持する）。
- **実行中の動的ホットマウント／アンマウント**（初期は起動時構成固定。セッション中の権限変化や KV キャッシュ無効化が複雑化するため）。
- **汎用 `scheduler` と `growth` の完全分離**（Step 4 の `SystemEventBus` 導入後、イベント駆動の接続パターンが固まってから着手する方が安全）。
- **外部サードパーティ製バイナリプラグインの読み込み**（信頼境界が別物になるため）。

---

## 8. まとめ

1-exe 構成の `fm-agent-kernel` において目指すべき姿は、**「外からは扱いやすい単一バイナリでありながら、内側はパッケージ DAG・4 プレーン通信・Manifest 単一ソース・Ring0 単一ゲートで厳格に区切られたモジュラーマイクロカーネル」** である。

- **Ring0 は小さく不変に保つ**（`ServiceCommandResolver` ＋ 3 固定 syscall のみ）。
- **Ring1 は独立パッケージで横に繋がない**（連携は `SystemEventBus` のみ、`mise run check` で強制）。
- **LLM への見せ方は実用主義で最適化する**（`direct` / `discoverable` / `hidden` ＋ Segment 0 不変でローカル LLM と KV キャッシュの両方を守る）。
- **運用はプロファイルと可視化で回す**（1-exe のまま `--profile` で性格を切り替え、`context inspect` と自動ガードレールで品質を保つ）。
