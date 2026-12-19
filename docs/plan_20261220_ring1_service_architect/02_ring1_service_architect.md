# Ring1 Service の標準化と Ring0 の汎用 IPC

[前回の Kanban 分離レビュー](01_kanban_service_review.md) に続く設計検討メモ。今後の開発計画を立てる際の出発点とする。以下の API 名、データ形式、移行順序は提案であり、実装済みの仕様とは区別する。

## 1. 目標

**Ring1 を System Service の層と定義する。Ring0 は Service を発見し、権限を検査して呼び出す共通の仕組みを提供する。個々のコマンドの意味と処理は Ring1 が管理する。**

今回の設計で達成したいことは次のとおり。

- ホストが用途に合わせてゼロ件から複数件の Service を選択できる。
- 共通の呼び出し規約で表現できる Service やコマンドの追加・削除に伴い、Ring0 のコードや syscall 一覧を変更する必要がない。
- LLM が現在利用できる Service、利用場面、コマンド、引数を必要な詳しさで調べられる。よく使う操作は直接呼び出せる。
- 汎用 IPC を経由しても、コマンドごとの権限、承認、資源制限、監査を維持する。

独立性の判断基準は、例えば Kanban に新しい参照コマンドを追加したとき、Kanban 内の定義・処理・テストの変更だけで発見、実行、表示、監査まで機能すること。新しい Service の導入時には、パッケージの追加やホストの起動構成の変更は許容する。

## 2. 現状と課題

前回の分離で Kanban の状態管理と業務処理は `agent_kanban` に移った。`sys_board_get` も Kanban 側から動的に登録されており、追加時に Ring0 本体やコア syscall 一覧を変更する必要はなかった。

残る課題は、**Service のコマンドを一つ増やすたびに、カーネルが扱う個別の syscall として定義・登録し、周辺の情報を同期する必要があること**。今回の検討では機能の分離に続いて、呼び出し規約を分離する。

| 確認した箇所 | 現在の仕組みと設計への影響 |
|---|---|
| [SystemService](../../packages/agent_runtime/lib/src/services/system_service.dart) / [AcpServer](../../packages/agent_acp/lib/src/acp_server.dart) | 起動時のマウント、セッションへの機能追加、RPC 登録、逆順の終了処理がある。`config.services` の明示指定でゼロ件・複数件を構成できる。 |
| [KernelBootstrap](../../packages/agent_runtime/lib/src/kernel_bootstrap.dart) | Service が生成した個別の `SyscallDefinition` をセッションの Gate に登録する。 |
| [KanbanSystemService](../../packages/agent_kanban/lib/src/kanban_system_service.dart) / [Board の定義](../../packages/agent_kanban/lib/src/syscalls/board_syscall_descriptors.dart) | Board と Stack の計7操作を公開。`buildCatalogEntries()` と `_withKanbanScope()` で権限を重複管理し、後者は名前によって参照と更新を判別する。Tool Schema、ACP 表示、プロンプトにも個別名が現れる。 |
| [CapabilityTable](../../packages/agent_kernel/lib/src/capability.dart) | `svc:kanban` などの Service 専用 scope と、通常のワークスペース権限を分離済み。この仕組みを利用する。 |
| [SyscallPolicyPipeline](../../packages/agent_kernel/lib/src/syscall_policy_pipeline.dart) | syscall 名から取得した定義を使い、ハンドラ実行前に権限を検査する。汎用化後はこの検査に先立ってコマンドの定義を確定する必要がある。 |
| [LeadingPassStreamGate](../../packages/agent_runtime/lib/src/runner/leading_pass_stream_gate.dart) | グループチャットで先頭の `[PASS]` を抑制するかどうかを Tool 名でも判定する。汎用名だけでは参照と更新の違いが失われる。 |

## 3. 責務と依存関係

| 層 | 責務 |
|---|---|
| Ring0 Kernel | プロセス管理、共通の呼び出し規約、Capability、実行ポリシー、承認、資源制限、監査 |
| Ring1 System Service | 特定分野の機能、コマンド仕様、業務上の検証、状態管理、永続化 |
| Ring2 Agent Process | 利用できる機能の探索、判断、計画、実行依頼 |
| Ring3 Restricted Process | 明示的に許された範囲で動作する Worker |

```text
Ring2 Agent / Ring3 Worker（許可された範囲）
    │
    ├─ 汎用 Tool ──────────┐
    └─ 個別 Tool → 変換 ───┤
                          ▼
Ring0 SyscallGate ── 呼び出し元に応じた Service Registry の参照
    │                 コマンドの解決・権限検査・承認・監査
    ▼
Service IPC Dispatcher
    ├─ Ring1 Kanban
    ├─ Ring1 SharedBoard（移行候補）
    └─ Ring1 その他の Service
```

論理的な Ring と Dart パッケージの境界は分けて考える。既存の依存方向を維持するため、次の分担を推奨する。

- `agent_kernel` は Gate が必要とする汎用の宛先解決インターフェースと実行条件を扱う。Kanban や LLM、ACP の型を参照しない。
- `agent_runtime` は既存の `SystemService` 契約を拡張し、登録情報の管理、セッションごとの公開範囲の決定、Tool への変換を担う。Gate には解決に必要な機能だけを渡す。
- `agent_acp` は起動時に Service を選び、ACP の表示や外部 RPC と接続する。既存の Workbench・CLI 向け RPC と Agent 向け IPC は別の入口として扱う。
- `agent_kanban` などの Service パッケージは Manifest と実装を提供する。コアから個別 Service への逆依存を作らない。

初期段階の IPC は同一プロセス内の要求・応答とする。要求と応答は JSON 互換の値に限定し、実行コンテキストやハンドラは通信データに含めない。これにより将来 Isolate や外部プロセスへ移す余地を残す。

この段階ではホストが信頼した Service を組み込む。Gate が監視できる範囲は管理された呼び出し経路であり、同一プロセス内の Dart コードによる任意の I/O や障害を隔離する保証はない。

## 4. Service Manifest と Registry

### 4.1 宣言を一か所に集める

各 Service は、自分が何を提供し、どのような場面で利用できるかを宣言する。コマンド単位の定義から、発見用の情報、Tool Schema、実行時の検査、ACP 表示、監査用の識別情報を導く。

| 単位 | 主な定義項目 |
|---|---|
| Service | 一意な `id`、バージョン、概要 `description`、利用場面 `whenToUse`、コマンド群 |
| コマンドの公開情報 | Service 内で一意な名前、説明、入力スキーマ、使用例、結果の説明、副作用 |
| コマンドの実行条件 | 必要な権限、Ring・セッション・実行フェーズの制約、引数の検証と正規化、承認条件、出力制限 |
| 実行・表示の関連付け | ハンドラ、ACP 表示、結果要約、グループチャットでの扱い、必要に応じて旧 Tool 名 |

例えば `kanban` の定義は以下のようになる。表は全7操作のうちの抜粋。

| コマンド | 利用場面 | 必要な権限 | グループチャットで先頭の PASS 抑制を解除 |
|---|---|---|---|
| `board_list` | カードを一覧する | `read` | しない |
| `board_get` | 本文、受入条件、議論履歴を確認する | `read` | しない |
| `board_update` | カードの内容を更新する | `writeCow` | する |
| `task_stack` | 積層タスクのワークスペースを操作する | `writeCow` | グループチャットには公開しない |

scope は登録済みの Service ID から `svc:kanban` のように決定する。Manifest が宣言するのは操作に**必要な権限**であり、呼び出し元への権限付与はホストのポリシーで決める。LLM には公開情報だけを返し、ハンドラやホスト内部の参照は渡さない。

### 4.2 複数 Service の登録と共存

1. ホストが起動時に有効な Service を選ぶ。既存の明示的な `config.services` を優先し、未指定時は `enableKanban` と `extraServices` による構成を維持する。
2. Registry は `(serviceId, command)` の組で宛先を識別する。別 Service にある同名コマンドは共存できる。Service ID、同一 Service 内のコマンド名、公開 Tool の別名などの衝突は登録時に拒否する。
3. セッションの作成・復元時に、現在のマウント構成と権限から公開範囲を組み立てる。オフラインのコンテキスト検査でも同じ公開条件を使う。保存済みのツール一覧を実行許可の根拠にしない。
4. 終了時は既存の逆順で解放する。初期の増減単位は起動構成とし、実行中の着脱は別途検討する。

現状、`resolveSessionPolicy()` は最初に該当した Service が優先され、`TaskBoundRpcDelegate` は1件だけ登録できる。複数 Service が同じセッションや専有機能を要求した場合、登録順で暗黙に選ばず競合を明示する。複数の所有者を必要とする段階で Service ID による振り分けを検討する。

監視専用の Observer のように、Agent 向けコマンドを持たない Service も許容する。ホストにマウントされた Service と、Agent が呼び出せる Service の集合は一致しなくてよい。

## 5. 固定する3種類の syscall

| syscall 案 | 応答・動作 |
|---|---|
| `sys_service_list()` | 呼び出し元が利用できる Service の ID、概要、利用場面を返す。該当がなければ空の一覧を返す。 |
| `sys_service_describe(service, command?)` | Service 指定でコマンド一覧と説明、コマンド指定で入力スキーマ、使用例、副作用などの詳細を返す。 |
| `sys_service_call(service, command, args)` | 指定したコマンドを Gate の監視下で実行し、既存の成功・失敗の形式で返す。 |

一覧と詳細の取得にも呼び出し元の公開条件、出力制限、監査を適用する。情報取得だけで Service の業務処理を起動しない。発見済みの操作も実行時に改めて認可する。

### 5.1 一覧の応答例

```json
{
  "services": [
    {
      "id": "kanban",
      "description": "タスクと進捗を管理するカンバンボード",
      "whenToUse": "作業の登録、担当者への依頼、進捗確認を行うとき"
    },
    {
      "id": "shared_board",
      "description": "エージェント間で情報を共有する掲示板",
      "whenToUse": "他のエージェントと知識や決定事項を共有するとき"
    }
  ]
}
```

### 5.2 説明の応答例

`sys_service_describe("kanban")` では、次のように操作の候補を短く返す。以下は抜粋。

```json
{
  "service": "kanban",
  "commands": [
    {"name": "board_list", "description": "カードの一覧を取得する", "effect": "read"},
    {"name": "board_get", "description": "カードの詳細と議論履歴を取得する", "effect": "read"},
    {"name": "board_update", "description": "カードの内容を更新する", "effect": "write"}
  ]
}
```

`sys_service_describe("kanban", "board_get")` では、選んだコマンドの引数まで確認できる。

```json
{
  "service": "kanban",
  "name": "board_get",
  "description": "カードの詳細と議論履歴を取得する",
  "effect": "read",
  "inputSchema": {
    "type": "object",
    "properties": {
      "cardId": {"type": "string", "minLength": 1},
      "discussionLimit": {"type": "integer", "minimum": 1, "maximum": 100}
    },
    "required": ["cardId"]
  },
  "example": {"cardId": "card_001"}
}
```

### 5.3 実行要求の例

`sys_service_call` に渡す引数は次の形とする。呼び出し元の PID、Ring、権限、セッションはホストが実行コンテキストから取得する。

```json
{
  "service": "kanban",
  "command": "board_get",
  "args": {"cardId": "card_001"}
}
```

コマンドと引数が既知であれば、一覧や詳細取得を経ずに直接実行できる。

## 6. Ring0 の監視を維持する

**権限検査の前に、実行対象のコマンドとその実行条件を確定する。** `sys_service_call` に一律の `CapRight.ipc` を要求し、ハンドラ内で初めて宛先を選ぶ構成では、既存の Gate がコマンドごとの必要権限を検査できない。

[SyscallGate](../../packages/agent_kernel/lib/src/syscall_gate.dart) と既存のポリシー処理を活用し、次の順で扱う。

1. **宛先の解決** — 要求の外形を検査し、登録済みの `(serviceId, command)` から実行定義を取得する。未登録・利用対象外の場合はハンドラを実行しない。
2. **引数と権限の検査** — コマンドの引数を検証・正規化する。Quota、呼び出し元の CSpace にある正確な scope と right、Ring、セッション種別、実行フェーズ、事前条件を検査する。
3. **Hook とポリシー** — Hook が変更できる範囲をコマンド引数に限定する。宛先は固定し、引数変更後は同じ定義で再検証する。
4. **承認と実行制御** — 必要な承認を取り、拒否・取消時は副作用を発生させない。承認待ちの後は停止・取消と実行条件の有効性を確認してから Service を呼び出す。
5. **実行と応答** — Ring1 がカードの存在や状態遷移などの業務条件を検証し、処理する。Gate は既存の事後 Hook、I/O 制限、秘匿化を適用する。
6. **監査** — 成功、拒否、引数不正、取消、例外を含む各経路で記録する。個別 Tool と汎用 Tool は同じ実行経路に合流し、1回の実行依頼で Gate を二重に通さない。

### 6.1 承認と監査の識別単位

通常実行と [sys_request_approval の事前検査](../../packages/agent_kernel/lib/src/approval_ticket_syscalls.dart) で同じ宛先解決を使う。[一回限りの承認券](../../packages/agent_kernel/lib/src/approval_gate.dart) は既存の PID・syscall 名・正規化済み引数の対応を維持し、正規化後も Service 名とコマンド名を保持する。`allow_always` を利用する場合も署名に宛先を含め、異なる Service や操作に許可が流用されることを防ぐ。

監査では既存の項目に加えて、個別の操作を追跡できるようにする。以下は記録したい情報の例。機密情報やカード本文の全文は含めない。

```json
{
  "pid": 3,
  "syscallName": "sys_service_call",
  "service": "kanban",
  "command": "board_update",
  "requiredScope": "svc:kanban",
  "requiredRight": "writeCow",
  "decision": "allowed",
  "elapsedMs": 12
}
```

### 6.2 権限と失敗時の振る舞い

| 条件 | 期待する振る舞い |
|---|---|
| `svc:kanban` に `read` のみ付与 | `board_get` は許可し、`board_update` は公開対象から外す。直接指定されても拒否する。 |
| `svc:shared_board` の `read` または通常のファイル参照権限のみ付与 | Kanban の参照権限には使えない。 |
| 未マウント、未知のコマンド、該当セッションで非公開 | ハンドラに到達させない。非公開の操作をエラーの候補に含めない。 |
| 必須引数の欠落、型や範囲の誤り | 引数エラーを返す。呼び出し元が参照できる仕様に限って修正方法を示す。 |
| 復元やワークスペース切り替えで利用条件が変化 | 古い公開情報を失効させて再構成する。旧名や以前の発見結果から呼び出されても現在の条件で判定する。 |

## 7. LLM に対する公開方法

LLM に見せる Tool の数と、Ring0 の syscall 数を独立に扱う。毎回の探索は推論ステップを消費し、全コマンドの常時展開は入力トークンを消費するため、以下を併用する。

| 方式 | 利用場面 |
|---|---|
| 一覧・詳細取得 | 未知の Service を探す。必要なコマンドだけ引数を確認する。 |
| 汎用呼び出し | 宛先が既知の操作や利用頻度の低い操作を実行する。 |
| 型付きの個別 Tool | 頻繁に使う操作を Manifest から生成し、LLM が具体的な引数で直接呼び出せるようにする。 |

```text
kanban_board_get(cardId: "card_001")    生成した個別 Tool
sys_board_get(cardId: "card_001")       移行中の互換名
                │
                ▼
sys_service_call(service: "kanban", command: "board_get",
                 args: {cardId: "card_001"})
                │
                ▼
          SyscallGate → Kanban
```

個別 Tool や旧名は呼び出し形式を変換するための別名とする。別の実行権限や独立したカーネル syscall を与えない。プロンプトの例示、ACP のタイトル・結果、監査でも元の操作を識別できるようにする。

特にグループチャットでは、`board_get` は先頭の `[PASS]` の抑制を維持し、`board_update` は解除する。ストリーム受信時と最終的な Tool Call 確定時の双方で、[ProcessRunner](../../packages/agent_runtime/lib/src/process_runner.dart) と表示処理がコマンドの同じ属性を参照する。宛先が未確定の段階で汎用 Tool を一律に更新扱いしない。

常時公開する個別 Tool は、例えば管理担当に Kanban の主要操作、開発担当にカード参照と共有ボード、調査担当に探索用 Tool を中心にする構成が考えられる。公開の最適化と実行権限の付与は独立に判断する。モデル別の使いやすさやプロンプトキャッシュへの影響は未検証。

## 8. 開発計画への引き継ぎ

### 8.1 推奨する移行順序

| 段階 | 作業 | 次へ進むための確認 |
|---|---|---|
| 1. 契約の整理 | 現在の Kanban 7操作について権限、引数、公開条件、承認、表示、出力制限を整理し、Manifest と Registry を定義する。 | 同じ定義から発見用情報と実行条件を取得でき、登録衝突を検出できる。 |
| 2. 共通 IPC | 3種類の syscall、Gate での宛先解決、承認・監査を実装する。小さなテスト用 Service で確認する。 | Service がゼロ件でも動作する。別 Service に同名コマンドがあっても権限や承認が混ざらない。 |
| 3. Kanban の移行 | 7操作を新方式に接続し、個別 Tool と旧名を同じ要求に変換する。表示、プロンプト、セッション復元も移行する。 | 既存経路と結果・副作用・制限が一致する。旧名の互換処理を残したまま二重の実行定義を撤去できる。 |
| 4. SharedBoard の分離 | 現在 [コアのカタログ](../../packages/agent_runtime/lib/src/syscalls/syscall_catalog.dart) にある `sys_shared_board_list/read/write` と関連する配線を Service 側へ移す。 | 両方なし、Kanban のみ、SharedBoard のみ、両方ありの4構成で、Ring0 の実装と Service 用 syscall 一覧が同一になる。 |
| 5. LLM での評価 | 探索中心、個別 Tool 中心、併用の各方式を同じ課題で比較する。 | 操作の成功率、引数誤り、呼び出し回数、入力トークン、キャッシュ利用状況をもとに既定の公開方式を決める。 |

SharedBoard は既存のコア定義を取り除く移行作業を伴う。移行後に新しいコマンドを追加し、Ring0 と共通ランタイムへの個別分岐の追加が不要であることを確かめる。

### 8.2 回帰確認の候補

- [既存の未マウント・モック Service テスト](../../packages/agent_acp/test/no_kanban_mount_and_mock_service_test.dart) を起点に、空構成、同時登録、重複拒否、逆順終了、`--no-kanban` の挙動を確認する。
- [scope 分離テスト](../../packages/agent_kernel/test/resource_scope_capability_isolation_test.dart) と [Gate・承認テスト](../../packages/agent_kernel/test/syscall_gate_and_approval_test.dart) を拡張し、直接指定による権限逸脱、承認の流用、Hook による宛先変更を拒否できることを確認する。
- 汎用呼び出し、生成 Tool、互換名から同じ操作を実行し、権限判定、承認内容、監査の宛先が一致することを確認する。実行回数と Quota 消費が二重にならないことも確認する。
- Ring3、相談専用セッション、グループチャット、Bot Mode、実行フェーズの既存制約を照合する。未マウント時や権限変更後の復元で古い Tool が復活しないことを確認する。
- Board の参照と更新で `[PASS]` の扱いが維持されること、長いカード本文に出力制限と秘匿化が適用されること、既存の CLI・Workbench 向け RPC が維持されることを確認する。

### 8.3 計画時に決める事項

- 旧 `sys_board_*`、`sys_dispatch_card`、`sys_task_stack` などをいつまで受け付けるか。保存済み会話、ペルソナ設定、スキル内の旧名をどう扱うか。
- Service のバージョンと互換性、未登録・非公開・引数不正のエラー表現、説明が長い場合の分割方法をどう定めるか。
- 複数 Service がセッションポリシーや専有機能を要求したときの競合規則、ホストが各 Service に公開する機能の範囲をどう定めるか。
- ペルソナ別の個別 Tool 選択をどこに設定し、セッション中の公開範囲の変化をどう反映するか。

### 8.4 後続の検討に分けるもの

今回の中心は応答を伴う **Service Call** とする。事実を購読者に知らせる **Event**、停止・再開などの実行状態を制御する **Signal**、非同期・永続的な作業を依頼する **Job** は用途と寿命が異なるため、それぞれ別に設計する。

実行中の Service 着脱、Isolate・外部プロセスによる隔離、Service 間イベント配信、Scheduler・Growth の分離、Observer の実装は後続候補とする。まず Kanban と SharedBoard の2例で、個別機能を増やしても共通の通信規約と Ring0 の監視が維持できることを確かめる。
