# 20. 利用場面・アプリケーション要求（20_app_requirement.md）

- **プラン**: `docs/plan_20261220_ring1_shared_board/`
- **関連文書**: [10_claim.md](./10_claim.md) / [30_requirement.md](./30_requirement.md)
- **基準ソース版**: Git `HEAD` `a8cc6e4`

---

## 1. 利用場面と代表シナリオ

### 利用場面 ①：Ring 2 エージェントによる共有 Markdown ボードの操作（Bot Mode / Group Chat）

- **誰が**: Bot Mode（`--bot-home` 有効）の Ring 2 エージェント（通常セッション・グループチャットセッション）。
- **代表操作**:
  1. `shared_board_list()` でアクティブボード ID と一覧を取得する。
  2. `shared_board_read(boardId?: "notes")` で本文・メタデータを参照する。
  3. `shared_board_write(mode: "append", boardId?: "notes", content: "...")`（`overwrite` / `append` / `prepend` / `replace_text` / `clear` の 5 モード）で原子的に更新する。
  4. 過去の会話履歴・既存スキル・互換呼び出しから旧名 `sys_shared_board_list` / `sys_shared_board_read` / `sys_shared_board_write` や汎用 `sys_service_call(service: "shared_board", command: ..., args: ...)` を呼ぶ。
- **成功時の結果**:
  - 正規名 `shared_board_*` の 3 ツールのみが Segment 0 に公開され（旧名との重複公開なし）、`ToolCallNormalizer` を経て `SyscallGate` を 1 回だけ通過する。
  - `<bot_home>/shared_boards/<boardId>.md` および `_active.json` が従来と同一フォーマット（YAML Frontmatter + LF 正規化 + `SecretRedactor` + アトミック書込）で更新され、`_boardMutex` 解放後に `_fm_agent_os/shared_board_event` が配信される。
  - 旧 `sys_shared_board_*` 経由の呼び出しは `legacyAliases` で透過受理され、`syscalls.jsonl` に `serviceId: "shared_board"`, `serviceCommand`, `invokedViaAlias` が記録される。
  - Ring 3 子ワーカー、読み取り専用相談セッション、Mode A（`--bot-home` なし）、非 Task Phase からは従来どおり Fail-Closed で拒否される。
  - VFS Read-Only 保護により、エージェントが `sys_write_file` 等で `/workspace/shared_boards/*` を直接破壊することはできない。

### 利用場面 ②：1-exe の起動プロファイルと個別サービス着脱（CLI / デーモン運用）

- **誰が**: `agent_os_daemon.exe` / `acp_cli_client.exe` / `acp_kanban_app.exe` の利用者。
- **代表操作**:
  - 既定起動（`--profile full` 相当）：`kanban` と `shared_board` の両方を有効化。
  - `agent_os_daemon.exe --profile coding`：軽量コーディング構成（`kanban` / `shared_board` とも無効）。
  - `agent_os_daemon.exe --profile core`：Ring 1 サービス 0 件構成（コア 45 syscall のみ）。
  - `agent_os_daemon.exe --profile coding --enable-service shared_board`：プロファイルに対する個別有効化。
  - `agent_os_daemon.exe --profile full --disable-service kanban`（または互換 `--no-kanban`）：個別無効化。
  - 未知のプロファイル名または未知のサービス ID を指定して起動。
- **成功時の結果**:
  - 4 構成マトリクス（① 両方なし `core` / ② `kanban` のみ / ③ `shared_board` のみ / ④ 両方あり `full`）すべてで単一の `agent_os_daemon.exe` が正常起動し、**コア固定 syscall 一覧が 45 種で完全一致** する。
  - 無効化されたサービスの `direct` ツール・Segment 0 索引・プロンプトヒントは一切露出せず、該当 RPC（`shared_board_*` 5 種や `board_*` / `stack_*`）は Fail-Closed（`-32601`）で拒否される。
  - 未知のプロファイル／サービス ID 指定時は起動時に `exitCode = 64` で即エラー終了する。

### 利用場面 ③：CLI `/board`・Pure-Wire Web ワークベンチ互換と診断（`context inspect` / `status`）

- **誰が**: CLI 利用者、Web ワークベンチ（`acp_kanban_app.exe`）利用者、開発者。
- **代表操作**:
  - CLI `/board list|read|append|active|delete` の実行。
  - Web ワークベンチの共有ボード UI 操作（`shared_board_list`, `shared_board_get`, `shared_board_save`, `shared_board_set_active`, `shared_board_delete`, `shared_board_event`）。
  - `acp_cli_client context inspect [--json]` および `_fm_agent_os/status` の実行。
- **成功時の結果**:
  - `shared_board` マウント時、CLI `/board`（D-2 timeout 非再試行・D-3 本文非露出境界含む）および Web ワークベンチ共有ボード UI が従来と 100% 同一に動作する。
  - `context inspect` および `_fm_agent_os/status` の `mountedServices` に `kanban` と `shared_board` が `serviceId` 昇順で並び、各サービスの Tier 別コマンド数・権限に加え、**サービス別の Segment 0 推定トークン消費量** が表示される。

### 利用場面 ④：開発者による Ring 1 サービス開発・切り出し手順の確立

- **誰が**: 今後 Step 3 以降で新規 Ring 1 サービス（`observer`, `growth` 等）を開発する開発者・AI エージェント。
- **代表操作**:
  - `packages/agent_kanban` と `packages/agent_shared_board` の 2 本番サービス実装を参照し、`ServiceHostCore` / `ServiceHostWorkspace` / `ServiceHostRuntime` / `ServiceHostExtensions` のうち必要なファサードだけを利用するサービスを実装する。
  - `mise run check` を実行して `E3-6`（コア 5 パッケージ非依存＋Ring 1 相互 import ゼロ）と Manifest 契約検査を確認する。
- **成功時の結果**:
  - 軽量サービス（`shared_board`）は最小のホストファサードのみに依存し、不要な `actorManager` / `jobScheduler` / `providerQueue` 等へアクセスしない。
  - `docs/service_architect.md` に「新規 Ring 1 サービス切り出し／追加の標準手順（プレイブック）」が確立・定着している。

---

## 2. 現行動作と変更後の対比

### 2.1 `SharedBoard` 公開コマンドの移行表

| コマンド名 | Exposure Tier | 正規 `direct` ツール名 | `legacyAliases` | `effect` / `requiredRight` | `opensPassGateOnMutation` |
| :--- | :---: | :--- | :--- | :--- | :---: |
| `list` | `direct` | `shared_board_list` | `['sys_shared_board_list']` | `read` / `CapRight.read` | `false` |
| `read` | `direct` | `shared_board_read` | `['sys_shared_board_read']` | `read` / `CapRight.read` | `false` |
| `write` | `direct` | `shared_board_write` | `['sys_shared_board_write']` | `write` / `CapRight.writeCow` | `true` |

> **注記**: 現行 `shared_board_syscalls.dart` では `sys_shared_board_write` は `CapRight.writeCow` かつ変更操作である。Step 2 の `ServiceManifest` では `opensPassGateOnMutation: true` とし、`effect: ServiceCommandEffect.write` を明示宣言する。`applyIoCap` は現行どおり `false`（共有ボード本文は読み書きとも全文扱う仕様を維持）。

### 2.2 主要仕様の変化点

| 観点 | 現行（Step 1 完了時点 `a8cc6e4`） | 変更後（Step 2 完了時点） |
| :--- | :--- | :--- |
| パッケージ数 | 8 パッケージ（`SharedBoard` はコア 4 パッケージに分散） | **9 パッケージ**（`packages/agent_shared_board` 新設・コアから完全分離） |
| コア固定 syscall 数 | `SyscallCatalog.coreEntries`: **48**（`kAcpSyscallCatalog`: **47**） | `SyscallCatalog.coreEntries`: **45**（`kAcpSyscallCatalog`: **44**） |
| Ring 0 (`packages/agent_kernel/`) | 汎用 Service Call IPC 済み | **差分 0 行（一切変更なし）** |
| ホスト契約 (`SystemServiceHost`) | 全 22 メンバーが 1 インターフェースに直置き | 役割別の狭小ファサード（`ServiceHostCore` / `ServiceHostWorkspace` / `ServiceHostRuntime` / `ServiceHostExtensions`）へ分割 |
| CLI 起動制御 | `--no-kanban` のみ | `--profile <full\|coding\|core>`、`--enable-service <id>`、`--disable-service <id>`、`--no-kanban` 互換 |
| `context inspect` 診断 | サービス一覧・Tier 別件数・権限のみ | **サービス別の Segment 0 推定トークン消費量** を追加 |
| `E3-6` 境界検査 | コア 5 パッケージ → `agent_kanban` 非依存のみ | コア 5 パッケージ → **全 Ring 1 非依存 ＋ Ring 1 相互 import ゼロ** |
| グループチャットプロンプト | `agent_prompts.dart` に `` `sys_shared_board_*` `` 直書き | `shared_board` サービスの `extraGroupChatActionHints` へ移設（非マウント時は非露出） |

---

## 3. 対象環境・範囲・省くもの

- **対象環境**: Windows 11 (64-bit) / Dart SDK `3.14.1` / `jj 0.47.1` / 3 AOT `.exe`（`build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`）。
- **今回の範囲（In Scope）**:
  - `packages/agent_shared_board` 新設、コア 4 パッケージからの `SharedBoard` 完全撤去、9 パッケージ化。
  - `SystemServiceHost` の狭小ファサード分割。
  - `--profile` / `--enable-service` / `--disable-service` 導入と 4 構成マトリクス自動テスト。
  - `context inspect` のサービス別 Segment 0 推定トークン消費量表示。
  - `E3-6` 拡張、As-Built 文書同期（新規 Ring 1 サービス切り出し手順の定着を含む）。
- **省くもの（Out of Scope / 後続移管）**:
  - Ring 0 `packages/agent_kernel/` の変更（差分 0 行を検証）。
  - 共有ボード自体の新機能追加（外部 Wiki バックエンド、OS ファイル間ロック、認証付き `actorId` 等）。
  - `SystemEventBus`（Plane 3）導入・`ServiceHostCore.eventBus` 追加（→ Step 3）。
  - `Observer` / `Growth` サービス実装と `BackgroundJobScheduler` 汎用化（→ Step 3 / Step 4）。
  - 別 `.exe` 分割・動的ホットマウント／アンマウント。
