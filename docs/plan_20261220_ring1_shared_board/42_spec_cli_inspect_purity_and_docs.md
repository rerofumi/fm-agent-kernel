# 詳細設計書 2（`42_spec_cli_inspect_purity_and_docs.md`）：CLI プロファイル・トークン診断・`E3-6`・ビルド・文書

- **親仕様書**: [40_specification.md](./40_specification.md)（対象: `[REQ-05]`〜`[REQ-09]`, `[D-2308]`〜`[D-2314]`）
- **基準版**: Git `HEAD` `a8cc6e4`

---

## 1. `ServiceProfile` と共通 CLI 解決ヘルパ（`[D-2308]` / `[REQ-05]`）

### 1.1 `ServiceProfile` 定義とプリセット表

`packages/agent_acp/lib/src/server/service_profile_resolver.dart` を新設し、**`packages/agent_acp/lib/agent_acp.dart` から export する**（`RV-003`）。これにより、`bin/agent_os_daemon.dart` が既存境界規約どおり `package:agent_acp/agent_acp.dart` 経由で参照でき、`lib/src/cli/` 配下の `context_inspect_subcommand.dart` からも `../server/service_profile_resolver.dart`（または `package:agent_acp/agent_acp.dart`）で共通利用できる。

```dart
enum ServiceProfile {
  full('full', <String>{'kanban', 'shared_board'}),
  coding('coding', <String>{}),
  core('core', <String>{});

  const ServiceProfile(this.wireValue, this.defaultServiceIds);

  final String wireValue;
  final Set<String> defaultServiceIds;
}

/// All known built-in Ring 1 service IDs supported by this 1-exe build.
const Set<String> kKnownBuiltinServiceIds = <String>{
  'kanban',
  'shared_board',
};
```

> **Step 4 拡張余地**: `coding` は現時点でサービス 0 件だが、将来のコーディング向け Ring 1 サービス（例: `verification` 等）を追加しやすいよう `core` とは独立した enum 値として定義する。

### 1.2 CLI フラグと解決アルゴリズム

`ArgParser` に以下を追加する（`addProfileFlags(ArgParser parser)` ヘルパで共通化）：

- `--profile <full|coding|core>`（既定: `full`）
- `--enable-service <id>`（複数指定可、`splitCommas: false`）
- `--disable-service <id>`（複数指定可、`splitCommas: false`）
- `--no-kanban`（`--disable-service kanban` の互換エイリアスとして維持）

**後勝ち順序の保証**: `package:args` の `ArgResults` はオプション種別ごとに値配列を分けて保持するため、同一フラグ内の順序は維持されるが、`--enable-service X --disable-service X` と `--disable-service X --enable-service X` のような異フラグ間の後勝ちを厳密に再現するため、共通ヘルパ `ServiceProfileResolver.resolveFromArgs(List<String> rawArgs)` は `rawArgs` を先頭から走査して `--profile` / `--enable-service` / `--disable-service` / `--no-kanban` を順次適用する：

1. `--profile <val>`（`--profile=<val>` 含む）があれば `ServiceProfile` を検証してベース集合を初期化する。未知値なら `FormatException('Unknown --profile "$val". Expected one of: full, coding, core.')` → 呼び出し元で **`exitCode = 64`**。
2. 次に `rawArgs` を左から右に走査し：
   - `--enable-service <id>`: `kKnownBuiltinServiceIds` に含まれなければ `FormatException` → **`exitCode = 64`**。`enabledIds.add(id)`。
   - `--disable-service <id>`: `kKnownBuiltinServiceIds` に含まれなければ `FormatException` → **`exitCode = 64`**。`enabledIds.remove(id)`。
   - `--no-kanban`: `enabledIds.remove('kanban')`。
3. 戻り値は決定論的な `serviceId` 昇順 `List<String>` と `ServiceProfile`。

> **注記**: `--enable-service` / `--disable-service` に値が付いていない場合や未知のサービス ID・空文字が渡された場合は、起動せずに `stderr` へメッセージ出力し `exitCode = 64` で即終了する。

---

## 2. `AcpServerConfig` 解決優先順位と 4 構成マトリクス（`[D-2309]` / `[REQ-05]`）

### 2.1 `AcpServerConfig` フィールドと解決規則

`packages/agent_acp/lib/src/server/acp_rpc_params.dart` の `AcpServerConfig` に以下を追加（既存 `enableKanban = true`, `services`, `extraServices` は互換維持）：

```dart
final Set<String>? enabledServiceIds; // CLI --profile + enable/disable 解決結果
```

`AcpServer` コンストラクタでの解決優先順位（単一の正本）：

1. **`config.services != null`**: プログラム明示指定を最優先とし、`config.services!` をそのままマウント（`enabledServiceIds`, `enableKanban`, `extraServices` は適用しない）。
2. **`config.enabledServiceIds != null`**: 指定 ID 集合に従って組み込みサービスを生成（`'kanban'` → `KanbanSystemService`, `'shared_board'` → `SharedBoardSystemService`）。`!config.enableKanban` の場合は念のため `'kanban'` を除外。続けて `config.extraServices` を結合。
3. **両方 `null`（既存デフォルト／テスト）**: `enableKanban` が `true` なら `KanbanSystemService`、常に `SharedBoardSystemService`、続けて `config.extraServices` をマウント（Step 1 既存テストとの互換維持）。

`agent_os_daemon.dart` と `context_inspect_subcommand.dart` は `ServiceProfileResolver.resolveFromArgs(args)` の結果を `enabledServiceIds` / `services` へ渡す。

### 2.2 4 構成マトリクス（自動テスト必須）

| 構成 | CLI 指定例 | `mountedServices` | コア syscall 数 | 有効な直接ツール | 非マウント側 RPC / 呼出 |
| :--- | :--- | :--- | :---: | :--- | :--- |
| ① 両方なし | `--profile core` | `[]` | **45** | なし | `board_*`, `stack_*`, `shared_board_*` → `-32601` / 呼出拒否 |
| ② `kanban` のみ | `--profile core --enable-service kanban`（または `--disable-service shared_board`） | `['kanban']` | **45** | `kanban_*` (6) | `shared_board_*` → `-32601` / 呼出拒否 |
| ③ `shared_board` のみ | `--profile core --enable-service shared_board`（または `--no-kanban`） | `['shared_board']` | **45** | `shared_board_*` (3) | `board_*`, `stack_*` → `-32601` / 呼出拒否 |
| ④ 両方あり | `--profile full`（既定） | `['kanban', 'shared_board']` | **45** | `kanban_*` (6) + `shared_board_*` (3) | — |

---

## 3. `context inspect` のサービス別 Segment 0 推定トークン消費量（`[D-2310]`, `[D-2311]` / `[REQ-06]`）

### 3.1 算出定義（既存 `TokenEstimator` 再利用）

`packages/agent_runtime/lib/src/services/service_registry.dart` の `buildMountedServicesReport` を拡張する：

```dart
List<Map<String, dynamic>> buildMountedServicesReport({
  CapabilityTable? cspace,
  List<SyscallToolSchema> leadToolSchemas = const <SyscallToolSchema>[],
  TokenEstimator tokenEstimator = const TokenEstimator(),
  List<String> extraGroupChatActionHints = const <String>[],
})
```

各サービスの推定トークン内訳（`TokenEstimator` の既存計算式 `ceil(utf8Bytes / 3.0)` と `toolSchemaOverheadTokens = 4` を厳密再利用）：

1. **`estimatedToolSchemaTokens` (`int`)**:
   - 当該サービスの `directTools` 名集合に含まれる `leadToolSchemas` の各スキーマについて、`tokenEstimator.estimateTextTokens(jsonEncode(tool.toJson())) + TokenEstimator.toolSchemaOverheadTokens` を合計する。
   - `direct` ツールが 0 件、または当該 `leadToolSchemas` に非公開（例: Mode A で `shared_board_*` が未公開）のときは **`0`**。
2. **`estimatedServiceIndexTokens` (`int`)**:
   - 当該サービスの `discoverable` コマンドがある場合（または索引行が生成される場合）、Segment 0 索引の該当サービス 1 行テキストに対する `tokenEstimator.estimateTextTokens(indexLine)`（非該当時は `0`）。
3. **`estimatedSegment0Tokens` (`int`)**:
   - `estimatedToolSchemaTokens + estimatedServiceIndexTokens`（Segment 0 に常設されるサービス固有トークンの合計見積）。

> **互換性**: 既存の `id`, `version`, `description`, `whenToUse`, `commandCounts`, `directTools`, `discoverableCommands`, `grantedScopes`, `grantedRights` フィールドは一切削除・変更せず、上記 3 フィールドを **追加** する。

### 3.2 `ContextInspectionService` / `ContextInspectFormatter` の更新

- `ContextInspectionService.inspect` および `inspectBootstrap` の `buildMountedServicesReport(...)` 呼び出しに、`cspace` に加えて `leadToolSchemas`（`compiled.pinnedSystemInstruction.tools` / `pinned.tools`）と `tokenEstimator` を渡す。
- `ContextInspectFormatter.formatText` の `--- Mounted Services (N) ---` 各行に推定トークン数を表示する：
  ```text
    * kanban v1.0.0 (direct=6, discoverable=1, hidden=0, ~420 tok [tools=405, index=15]) scopes=[svc:kanban] rights=[read, writeCow]
    * shared_board v1.0.0 (direct=3, discoverable=0, hidden=0, ~210 tok [tools=210, index=0]) scopes=[svc:shared_board] rights=[read, writeCow]
  ```
- `acp_cli_client context inspect` のオフラインゼロ HTTP 実行でも、`--profile` / `--enable-service` / `--disable-service` / `--no-kanban` がそのまま反映される。

---

## 4. `E3-1`・`E3-6`・`E3-7` 境界検査の拡張（`[D-2312]` / `[REQ-07]`）

`packages/agent_acp/test/stage3_architecture_and_purity_test.dart` を以下のとおり更新する：

1. **`E3-1`**: ワークスペースパッケージ数検証を `8` → **`9`** パッケージ（`agent_shared_board` 追加）へ更新する。
2. **`E3-6`**（コア 5 + `agent_workbench` → 全 Ring 1 非依存 ＋ Ring 1 相互 import ゼロ）：
   - `const corePackages = ['agent_wire', 'agent_kernel', 'agent_domain', 'agent_drivers', 'agent_runtime'];`
   - `const ring1Packages = ['agent_kanban', 'agent_shared_board'];`
   - **Check 1（`pubspec.yaml`）**: `corePackages` + `'agent_workbench'` が `ring1Packages` のいずれにも依存しないこと。
   - **Check 2（旧ディレクトリ不在）**: `agent_domain`, `agent_drivers`, `agent_runtime` の `lib/src/board` および `lib/src/shared_board` が存在しないこと。
   - **Check 3（コア 5 `lib/` 禁止シンボル）**:
     - `package:agent_kanban\b` および `package:agent_shared_board\b` の import ゼロ。
     - 既存の Kanban 禁止パターンに加え、`SharedBoardDocument`, `SharedBoardStore`, `SharedBoardCoordinator\w*`, `SharedBoardEvent\w*`, `SharedBoardRpcHandlers`, `SharedBoardSystemService`, `sysSharedBoard\w*`, `sharedBoardCoordinator\w*`, `sharedBoardRegistry` を禁止。
     - **ワイヤリテラル境界の矛盾回避**: `agent_wire/lib/src/acp_protocol_constants.dart` には通信定数（`AcpMethods.sharedBoard*` = `'_fm_agent_os/shared_board_*'`, `AcpNotifications.sharedBoardEvent` = `'_fm_agent_os/shared_board_event'`）が正当に残るため、`_fm_agent_os/shared_board_*` のワイヤ文字列禁止検査は **`agent_wire` を除くコア 4 パッケージ（`agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`）** に適用し、`sys_shared_board_*` / `shared_board_{list,read,write}` / `svc:shared_board` / `cap_svc_shared_board` はコア 5 パッケージ全体で禁止する。
   - **Check 4（Ring 1 相互 import ゼロ）**: `ring1Packages` の各パッケージ `A` について、`pubspec.yaml` および `lib/` 配下の全 `.dart` ファイルが他の Ring 1 パッケージ `B (B != A)` への依存および `package:$B` import を **0 件** であること。
3. **`E3-7`**: `verifyManifestContract` と JSON ラウンドトリップ検査の対象リストに `KanbanSystemService` と並んで **`SharedBoardSystemService`** を追加する。

---

## 5. ビルド・テスト・クリーン `PATH` 検証（`[D-2313]` / `[REQ-08]`）

1. `mise run build` を実行し、`build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe` の 3 AOT バイナリをエラーなく再ビルドする。
2. `mise run check` を実行し、`web:check`・全 9 パッケージ `dart analyze`（エラー・警告 0 件）・全 9 パッケージ `dart test` 全件通過を確認する。
3. `dart` / `mise` を除外したクリーン `PATH` 環境で以下を観測する：
   - 3 `.exe` の `--help`（`exitCode == 0`）。
   - `agent_os_daemon.exe` の `stdout` 100% NDJSON 純粋性、`--profile full` / `--profile core` / `--enable-service` / `--disable-service` の `_fm_agent_os/status` `mountedServices` 一致、未知 ID `exitCode = 64`。
   - `acp_cli_client.exe context inspect` のゼロ HTTP 実行（`full` / `core` / `--disable-service shared_board` での推定トークン表示）。
   - `acp_kanban_app.exe` の `KANBAN_READY` 起動往復。

---

## 6. As-Built 5 文書同期と新規 Ring 1 サービス切り出し標準手順（`[D-2314]` / `[REQ-09]`）

実装完了後の確定仕様（As-Built）に合わせて以下 5 文書を同期する（Step 3〜4 は予定として明記）：

1. **`docs/service_architect.md`**:
   - Step 2 実装済み反映（9 パッケージ、コア 45 syscall、`agent_shared_board`、4 狭小ファサード、`ServiceProfile` / CLI フラグ、`context inspect` 推定トークン、`E3-6` 相互 import ゼロ）。
   - **新規節「新規 Ring 1 サービス切り出し／追加の標準手順（プレイブック）」** を `agent_kanban`（重量）と `agent_shared_board`（軽量）の 2 実例に基づいて定着させる：
     1. 要件・コマンド棚卸し（Exposure Tier `direct`/`discoverable`/`hidden`、`effect`/`requiredRight`、`opensPassGateOnMutation`、`legacyAliases`、RPC/通知、VFS 保護サブパス、必要ファサード判定）
     2. `packages/agent_<id>` 新設（`pubspec.yaml`, バレル, domain/store/coordinator/syscalls/rpc/`<Name>SystemService`）とルート `pubspec.yaml`・`mise.toml` 登録
     3. 単一 `ServiceManifest` 宣言と最小ファサード受領（`ServiceHostCore` + 必要な任意ファサードのみ）
     4. コアからの撤去（切り出し時）とプロンプトの `ServiceSessionContribution` 移設・`workspace_switch` 再束縛
     5. `agent_acp` Composition Root 配線（`ServiceProfileResolver` / `kKnownBuiltinServiceIds` / `AcpServer` マウント）
     6. テスト・ガードレール更新（最小モック単体テスト、3 経路実行、`E3-1` / `E3-6` / `E3-7`、4 構成マトリクス）
     7. `mise run build` / `mise run check` / クリーン `PATH` 検証 / As-Built 同期
2. **`docs/architect.md`**: 9 パッケージ DAG、コア 45 syscall、4 狭小ファサード、マルチサービス CLI 構成を反映。
3. **`docs/ref_kernel.md`**: `shared_board_*` 正規ツールと `legacyAliases`、コア 45 syscall（`kAcpSyscallCatalog` 44）、CLI プロファイルフラグ、サービス別推定トークン消費量を反映。
4. **`docs/ref_cli.md` / `docs/ref_app.md`**: `--profile` / `--enable-service` / `--disable-service`、`context inspect` 推定トークン消費量、Web ワークベンチと Ring 1 `shared_board` サービスの関係記述を同期。
