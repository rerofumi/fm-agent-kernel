# 20. 利用場面・代表操作・適用範囲（20_app_requirement.md）

- **プラン**: `docs/plan_20261220_ring1_service_ipc/`
- **関連文書**: [10_claim.md](./10_claim.md) / [30_requirement.md](./30_requirement.md) / [90_status.md](./90_status.md)

---

## 1. 利用場面と代表入力・期待結果（現行動作と変更後の対比）

### 利用場面 ①：Ring 2 エージェントによる `kanban` サービス操作（`direct` 正規ツール・`discoverable` 探索・`legacyAliases` 透過互換）
- **利用者・主体**: Bot Mode（Mode B/C）のマルチペルソナセッション（直接対話・グループチャット・`card:*` 自律実装／レビューセッション）、Stage 3 Mode A セッション、および `ao-dev-kanban` / `ao-dev-implement` スキルに従って動作する LLM（ローカル Ollama 12B〜27B およびクラウドモデル）。
- **前提状態**: `agent_os_daemon.exe` が既定構成（`KanbanSystemService` マウント）で起動しており、対象セッションの CSpace に `'svc:kanban'` スコープ Capability が付与されている。
- **代表操作と現行／変更後の結果**:
  1. **高頻度 6 操作のフラット呼び出し（`direct` Tier）**:
     - **現行**: Segment 0 に `sys_dispatch_card`, `sys_board_transition`, `sys_board_list`, `sys_board_get`, `sys_board_update`, `sys_task_stack` が個別カーネル syscall として公開され、直接 `SyscallGate` の個別定義を呼び出す。
     - **変更後**: Segment 0 には正規名 **`kanban_dispatch_card`, `kanban_board_transition`, `kanban_board_list`, `kanban_board_get`, `kanban_board_update`, `kanban_task_stack`** のみが型付きフラットツールとして辞書順公開される（コア `sys_*` と明確に分離され、新旧名の二重公開は行われない）。LLM が `kanban_board_get(cardId: "card_01")` を呼ぶと、`ProcessRunner` 直前の `ToolCallNormalizer` が 1 回だけ `sys_service_call(service: "kanban", command: "board_get", args: {"cardId": "card_01"})` に変換し、Ring 0 `SyscallGate`（Stage 1〜8）を単一通過して実行する（Gate 二重通過・Quota 二重消費なし）。
  2. **低頻度操作のオンデマンド発見・実行（`discoverable` Tier と KV キャッシュ維持）**:
     - **現行**: `sys_board_reorder` も常時 Segment 0 にフル JSON Schema を展開していた。
     - **変更後**: `board_reorder` は `exposureTier: discoverable` となり、Segment 0 には個別 Tool Schema を展開せず 1 行のサービス索引のみを記載する。エージェントが順列変更を必要とした際は、`sys_service_describe(service: "kanban")` または `sys_service_describe(service: "kanban", command: "board_reorder")` で入力スキーマと使用例を **Segment 2（ツール実行結果）** として取得し、`sys_service_call(service: "kanban", command: "board_reorder", args: {...})` で実行する。セッション実行中に Segment 0 のツール定義は一切書き換わらず、Prefix KV キャッシュが 100% 維持される。
  3. **保存済み会話・移行期呼び出しの透過互換（`legacyAliases`）**:
     - 保存済みセッション履歴や旧プロンプト由来で `sys_board_get`, `sys_board_list`, `sys_board_update`, `sys_board_transition`, `sys_board_reorder`, `sys_dispatch_card`, `sys_task_stack` が呼び出された場合も、`ToolCallNormalizer`（および `sys_request_approval` 事前検査）が対応する `sys_service_call(service: "kanban", command: ...)` へ透過変換して同一の権限検査・実行結果を返し、`syscalls.jsonl` に `serviceId: "kanban"`, `serviceCommand: "<cmd>"`, `invokedViaAlias: "<旧名>"` を記録する。
  4. **グループチャット `[PASS]` ストリーム抑制と ACP 表示の一貫性**:
     - グループチャット（`chat:group`）のラウンドロビン発言確認ターンにおいて、`kanban_board_get` / `sys_board_get` / `sys_service_call(service: "kanban", command: "board_get", ...)` のいずれで参照しても先頭 `[PASS]` のストリーム抑制が維持され、`board_update` / `dispatch_card` / `board_transition` / `board_reorder` 等の更新操作を呼んだ時点でのみ即座に抑制ゲートが開放される。
     - CLI・Web Workbench・Zed 上の ACP `tool_call` タイトル・種別・結果表示は、3 経路（`direct` / `legacyAliases` / `sys_service_call`）のどれから呼ばれても `(serviceId, command)` 単位で同一に表示される。

### 利用場面 ②：Ring 0 `SyscallGate` によるセキュリティ境界強制（越権・Hook 宛先改ざん・承認流用の阻止）
- **利用者・主体**: 非信頼 Ring 2 / Ring 3 LLM プロセス、`SyscallHook`、承認ハンドラ、監査ログ（`syscalls.jsonl`）分析者。
- **代表操作と成功時の結果**:
  1. **スコープ自動強制と減権セッション隔離**:
     - `'svc:kanban'` に `CapRight.read` のみを持つプロセスは `sys_service_list` / `sys_service_describe` で `read` コマンド（`board_list`, `board_get`）のみが見え、`writeCow` を要する `board_update` を `sys_service_call` で直接指定しても Stage 2 で `EPERM: CAPABILITY_DENIED` によりハンドラ到達前に拒否される。
     - `/workspace` の全権限や別サービス `'svc:shared_board'` / `'svc:other'` の権限だけを持つプロセス（Ring 3 子ワーカーや `sys_ask_persona` 相談セッションを含む）からは `'svc:kanban'` の操作は一切実行できない。
  2. **Stage 3 Hook Target Lock**:
     - `beforeSyscall` Hook が `HookModifyArgs` で内側の `args`（例: `discussionLimit`）を正規化することは再検証付きで許可されるが、`service` または `command` を別宛先へ書き換えようとした場合は Ring 0 が即座に `EPERM: HOOK_TARGET_MUTATION_FORBIDDEN` で拒否し、Confused Deputy 攻撃を構造的に遮断する。
  3. **承認名前空間と `sys_request_approval` 一貫性**:
     - あるサービスのコマンドに対する `allow_always` 承認は `'svc:$serviceId:$command:...'` 署名に束縛され、別サービスの同名コマンドや別コマンドへ流用されない。`sys_request_approval` で事前承認を取得した場合も、同じ宛先解決・正規化を通過したワンタイム `ApprovalGrant` が本実行で確実に消費される。

### 利用場面 ③：サービス着脱（`--no-kanban` / 0 件構成）・外部クライアント互換・オンライン／オフライン診断
- **利用者・主体**: `acp_kanban_app.exe`（Web ワークベンチ）、`acp_cli_client.exe`（REPL / バッチ / `context inspect`）、および `--no-kanban` で純粋コーディングエージェントとして運用する外部 ACP クライアント。
- **代表操作と成功時の結果**:
  1. **コア固定 48 syscall の不変性**:
     - 既定起動（`kanban` マウント）、`--no-kanban` 起動（サービス 0 件）、複数サービスマウント構成のすべてにおいて、Ring 0 / コア `SyscallCatalog.coreEntries` の登録システムコール一覧は **48 種（既存コア 45 種 ＋ `sys_service_list`, `sys_service_describe`, `sys_service_call`）で完全固定** となる。
  2. **`--no-kanban`（サービス 0 件）時のクリーン動作と Fail-Closed**:
     - Segment 0 に `kanban_*` ツールやサービス索引は一切露出せず、`sys_service_list()` は空一覧 `{services: []}` を返す。
     - `kanban_*`・旧 `sys_board_*`・`sys_service_call(service: "kanban", ...)` の呼び出しはすべてハンドラ未到達で Fail-Closed 拒否・監査記録される。Plane 2 の `_fm_agent_os/board_*`（15 種）・`stack_*`（5 種）RPC は `-32601`（`Method not found`）、`taskId` 付きコア RPC は `-32602`（`EINVAL: TASK_SERVICE_NOT_MOUNTED`）で従来どおり拒否される。
  3. **Web Workbench / CLI 完全互換と診断拡張**:
     - 既定起動時、Web Workbench（`board_*` 15 種・`stack_*` 5 種・`board_event`）および CLI `/kanban`（14 サブコマンド）・`/stack`（4 サブコマンド）はワイヤ変更なしで 100% そのまま動作する。
     - `acp_cli_client context inspect`（テキスト出力および `--json`）と `_fm_agent_os/status` では、既存出力互換を保ったまま、マウント済み Ring 1 サービス一覧（`id`, `version`）および Tier 別コマンド件数（`direct` / `discoverable` / `hidden`）を確認できる。

### 利用場面 ④：新規コマンド追加の単一ファイル完結と複数サービス共存の検証
- **利用者・主体**: Ring 1 サービス開発者および自動契約テスト（`mise run check`）。
- **代表操作と成功時の結果**:
  1. **コマンド追加の局所性**: `agent_kanban` の `ServiceManifest` にコマンドを 1 件追加した際、`agent_kernel`・`agent_runtime`・`agent_acp` を **1 行も編集せずに** `sys_service_list` / `sys_service_describe` / `direct` スキーマ生成 / `sys_service_call` 実行 / Capability 検査 / 承認 / ACP 表示 / `syscalls.jsonl` 監査まで一貫動作する。
  2. **複数サービスの非干渉共存と衝突 Fail-Fast**:
     - `kanban` と **同名コマンド（例: `board_get`）を持つ第 2 サービス**、および **LLM 向けコマンド 0 件の `hidden` 専用第 3 サービス** を同時マウントしても、権限・承認署名・表示・監査・セッションライフサイクルが一切混線せず、`appliedServiceIds` により二重適用も起きない。
     - 逆に `serviceId` 重複、公開ツール名／`legacyAliases` 衝突、RPC 重複、排他プレフィックス（`ownedSessionKeyPrefixes` / `ownedWorkspacePrefixes`）重複がある不正構成は、デーモン起動時に即座に Fail-Fast 例外で拒否される。

---

## 2. 実コード調査に基づく個別仕様境界の確定

### 2.1 `kanban` 全 7 操作の Exposure Tier と正規名・互換名の確定根拠
[10_claim.md](./10_claim.md) §2 の全リポジトリ横断調査に基づき、`ServiceManifest(serviceId: 'kanban')` の全 7 コマンドの構成を以下のとおり確定する。

| コマンド名 (`command`) | `effect` | `requiredRight` (`svc:kanban`) | `exposureTier` | Segment 0 正規ツール名 | `legacyAliases` | `opensPassGateOnMutation` | 配置根拠（実コード・スキル・テスト照合） |
| :--- | :---: | :---: | :---: | :--- | :--- | :---: | :--- |
| `dispatch_card` | `write` | `CapRight.writeCow` | `direct` | `kanban_dispatch_card` | `['sys_dispatch_card']` | `true` | `ao-dev-kanban` 一括／二次起票およびグループチャットからの主要起票手段。引数構造が広くフラットスキーマ必須。 |
| `board_transition` | `write` | `CapRight.writeCow` | `direct` | `kanban_board_transition` | `['sys_board_transition']` | `true` | `KanbanPrompts` 自動レビュー必須呼び出しおよび `ao-dev-kanban` 差し戻し・停止の中核操作。 |
| `board_list` | `read` | `CapRight.read` | `direct` | `kanban_board_list` | `['sys_board_list']` | `false` | チャット・`replan`・二次ループでの盤面確認に高頻度利用。 |
| `board_get` | `read` | `CapRight.read` | `direct` | `kanban_board_get` | `['sys_board_get']` | `false` | カード本文・受入条件・議論ログ確認の高頻度参照操作（`applyIoCap: true` 維持）。 |
| `board_update` | `write` | `CapRight.writeCow` | `direct` | `kanban_board_update` | `['sys_board_update']` | `true` | `ao-dev-kanban` の `dependsOnCardIds` 張り替えやカード属性更新で利用。 |
| `task_stack` | `write` | `CapRight.writeCow` | `direct` | `kanban_task_stack` | `['sys_task_stack']` | `false` | Mode A Stage 3 / `ao-dev-implement` / `ao-dev-plan` で利用する積層タスク操作（`chat:group` 非公開維持）。 |
| **`board_reorder`** | `write` | `CapRight.writeCow` | **`discoverable`** | （展開なし：`sys_service_describe` → `sys_service_call`） | `['sys_board_reorder']` | `true` | 内蔵プロンプト・全スキル・Web Workbench LLM ターンでの参照が **0 件**（UI 並び替えは Plane 2 `_fm_agent_os/board_reorder` RPC を使用）。Segment 0 トークン節約と本番サービスにおける `discoverable` 経路の実証を兼ね、`legacyAliases` で旧名互換も 100% 保持できるため。 |

### 2.2 組み込みスキル（`misc/skills/` および `.agent_os/skills/`）の同期範囲
- Git 正本である `misc/skills/ao-dev-kanban/`（`SKILL.md`, `references/templates_plan.md`）に加え、`sys_task_stack` を参照している `misc/skills/{README.md, ao-dev-plan/SKILL.md, ao-dev-implement/SKILL.md}` のツール名表記を正規名（`kanban_dispatch_card`, `kanban_board_list`, `kanban_board_get`, `kanban_board_update`, `kanban_board_transition`, `kanban_task_stack`）へ更新する。
- ワークスペースローカルの `.agent_os/skills/`（Git 非追跡ミラー）が存在する環境では、既存の 1 行差分も含めて `misc/skills/` と完全一致するよう同期する。
- `ao_dev_kanban_skill_audit_test.dart` が検証する `required_capabilities: [read, vcsRead]`、外部 URL ゼロ、環境依存禁止語ゼロ、相対リンク整合を 100% 維持する。

---

## 3. 対象環境・技術前提

- **OS**: Windows 11 (64-bit) / PowerShell（`sys_exec` で Win32 Job Object FFI `kernel32.dll` を使用）
- **言語・ツールチェイン**: Dart SDK `^3.10.0`（`mise.toml` 管理）、Pub Workspaces（既存 8 パッケージ構成）
- **VCS 基盤**: Jujutsu (`jj`)
- **単体ビルド成果物**: `build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`（`dart` / `mise` を除外したクリーン `PATH` で単体動作すること）

---

## 4. 今回のスコープ（In-Scope）と省くもの（Out-of-Scope）

### 4.1 今回のスコープ（In-Scope：Step 1）
1. **Ring 0 汎用 Service Call ゲート（`agent_kernel` ＋ コア `SyscallCatalog`）**:
   - `ServiceCommandResolver` / `ResolvedServiceCommand` 最小契約、固定 3 syscall（`sys_service_list`, `sys_service_describe`, `sys_service_call`、コア固定 45 → 48 種）、および 5 つのセキュリティ不変条件の実装。
2. **Service Manifest・Registry・LLM ツール正規化基盤（`agent_runtime` / `agent_acp`）**:
   - `ServiceManifest` / `ServiceCommandSpec`、`ServiceRegistry`（0〜N 件、起動時 Fail-Fast 衝突検査、`serviceId` 昇順の決定論的合成）、3 段階 Exposure Tier（`direct` / `discoverable` / `hidden`）、`ToolCallNormalizer`（単一 Gate 通過・Segment 0 不変）、`LeadingPassStreamGate` の `(toolName, args)` 述語化、`AcpEventMapper` の `(serviceId, command)` 表示解決、`appliedServiceIds` 冪等ガードとセッションポリシー／排他プレフィックス競合検出。
3. **`agent_kanban` 全 7 操作の新契約完全移行（案 A）**:
   - `ServiceManifest(serviceId: 'kanban')` への一本化（`_withKanbanScope()` 等の重複・名前分岐撤去）、正規名 `kanban_*`（6 `direct` ＋ `board_reorder` `discoverable`）と `legacyAliases`（旧 `sys_*` 7 種）の設定、`KanbanPrompts`・`misc/skills/`（および `.agent_os/skills/`）更新、`context inspect` / `_fm_agent_os/status` 診断拡張、`--no-kanban`・CLI・Web Workbench 100% 互換維持。
4. **汎用性実証テスト・純粋性／Manifest 契約ガード・AOT・As-Built 文書**:
   - テスト専用軽量モックサービス 2 種（同名コマンド保持サービス＋コマンド 0 件 `hidden` サービス）による共存・隔離テスト、`stage3_architecture_and_purity_test.dart` の Manifest 契約・JSON ラウンドトリップ検査、3 `.exe` AOT ビルド＆クリーン `PATH` 検証、`docs/{architect,service_architect,ref_kernel,ref_cli,ref_app}.md` の As-Built 更新。

### 4.2 今回省くもの（Out-of-Scope：Step 2〜4 以降へ移管合意済み）
1. **`SharedBoard`（`sys_shared_board_*`）のコアからの分離・新規 `packages/agent_shared_board` パッケージ化**（→ Step 2 へ移管。Step 1 完了時点ではコア 48 syscall の一部として現行どおり維持する）。
2. **`SystemEventBus`（Plane 3）の導入および `BoardLearningHooks` → `BackgroundJobScheduler` の疎結合化**（→ Step 3 / Step 4 へ移管）。
3. **`SystemServiceHost` インターフェースの全面ファサード分割**（→ Step 2 で 2 本番サービスが揃った時点で実施。Step 1 では `appliedServiceIds` 冪等化と競合 Fail-Fast 検出などの実害解消に留める）。
4. **CLI の `--profile` / `--enable-service` / `--disable-service` フラグ追加**（→ Step 2 へ移管。Step 1 では既存の `--no-kanban` と `AcpServerConfig.services` / `extraServices` を維持する）。
5. **`Observer`・`Growth` 等の新規本番 Ring 1 サービス実装、別 `.exe` 分割／外部プロセス化、実行中デーモンの動的ホットマウント／アンマウント**。
6. **合意にない新規性能数値目標（レイテンシ・メモリ上限・トークン削減率の固定閾値等）の新設**、および外部商用 LLM API への実課金通信テスト。
