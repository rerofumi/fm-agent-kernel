# 42_spec_mode_and_session_routing.md — 詳細仕様①：`agent_wire` Bot Home 自動検出・2 モード解決・マルチセッション状態機械・`/use` ＆グループチャット（`D-1601` 〜 `D-1606`）

- **親設計書**: [40_specification.md](./40_specification.md)
- **対象要求 ID**: `REQ-01`, `REQ-02`, `REQ-05`, `REQ-06`, `REQ-08`（おまかせ採用解釈 `OMK-01`, `OMK-02`, `OMK-03`／技術境界 `A-01`, `A-02`, `A-05`）
- **主対象パッケージ**: `packages/agent_wire`, `packages/agent_workbench`, `packages/agent_acp`

---

## 1. `agent_wire` での Bot Home 自動検出・`--mode` 解決共通化

D-1601: `agent_wire` 共通 Bot Home 自動検出・`--mode` 解決ユーティリティ（`WorkspaceModeResolver`）と `SharedDaemonLauncher` 拡張

- **対応 REQ**: `REQ-01`, `REQ-06`, `REQ-08`（`A-01`）
- **変更・新設ファイル**:
  - `packages/agent_wire/lib/src/workspace_mode_resolver.dart`（新設）
  - `packages/agent_wire/lib/src/shared_daemon_launcher.dart`（`int? kanbanMaxSteps` 追加）
  - `packages/agent_wire/lib/agent_wire.dart`（`export 'src/workspace_mode_resolver.dart';` 追加）

### 1.1 純度制約（`E3-1` / `E3-3` / `E3-4`）

- `workspace_mode_resolver.dart` は **`dart:io` と `package:path/path.dart` のみ** を import する。
- エンジンパッケージ（`agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`, `agent_acp`, `agent_workbench`）、外部パッケージ（`http`, `yaml`, `win32` 等）、`HttpClient`/`HttpServer`、`Process`、および **`stdout` 識別子（変数名・文字列・コメント外コードを含む）を一切含めない**。

### 1.2 型・関数シグネチャ定義

```dart
/// CLI `--mode` 指定値 (`auto` | `single` | `bot`)。
enum CliModeOption {
  auto('auto'),
  single('single'),
  bot('bot');

  const CliModeOption(this.wireValue);
  final String wireValue;

  /// 不正値は [FormatException] を送出する（呼び出し側で exit code `64` へ写像）。
  static CliModeOption parse(String? raw);
}

/// 解決後のアクティブ CLI モード (`single` | `bot`)。
enum ResolvedCliMode {
  single('single'),
  bot('bot');

  const ResolvedCliMode(this.wireValue);
  final String wireValue;

  bool get isBotMode => this == ResolvedCliMode.bot;
}

/// 検証済みワークスペース＆モード解決結果。
final class ResolvedWorkspaceMode {
  const ResolvedWorkspaceMode({
    required this.cliMode,
    required this.kernelModeWire,
    required this.botHome,
    required this.cwd,
    required this.personaId,
    required this.autoDetectedBotHome,
  });

  /// `single` または `bot`。
  final ResolvedCliMode cliMode;

  /// `'mode_a'` (`botHome == null`)、`'mode_b'` (`botHome == cwd`)、または `'mode_c'` (`botHome != cwd`)。
  final String kernelModeWire;

  /// 正規化済み絶対パス（Single モード時は `null`）。
  final String? botHome;

  /// 正規化済み絶対パス（常に実在する `.jj` リポジトリルート）。
  final String cwd;

  /// 先頭 `@` を除去・検証済みの初期ペルソナ指定（未指定時は `null`）。
  final String? personaId;

  /// `--bot-home` 未指定かつ自動検出で `botHome != null` になった場合のみ `true`。
  final bool autoDetectedBotHome;

  bool get isBotMode => cliMode.isBotMode;
}

final class WorkspaceModeResolver {
  const WorkspaceModeResolver._();

  /// Windows では大文字小文字非区別、POSIX では厳密比較で正規化絶対パスを比較する。
  static bool pathsEqual(String a, String b);

  /// [directoryPath] が実在するディレクトリであり、直下に `.jj` ディレクトリを持つとき `true`。
  static bool isJjRepositoryDirectory(String directoryPath);

  /// [directoryPath] が [isJjRepositoryDirectory] を満たし、かつ直下に
  /// `SOUL.md` または `profile.yaml` ファイルが存在するときのみ `true`。
  /// 一般開発リポジトリに存在する `AGENTS.md` 単独は意図的に `false` とする。
  static bool isBotHomeDirectory(String directoryPath);

  /// 先頭 `@` を 1 つ除去して trim し、`^[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}$` を検証する。
  /// `null` / 空文字は `null` を返し、`"@"` 単独やパストラバーサル文字を含む場合は [FormatException] を送出する。
  static String? normalizePersonaToken(String? rawPersona);

  /// `KanbanCliRunner.resolveWorkspacePaths` 完全互換ラッパー（`rawMode: 'auto'` で [resolve] に委譲）。
  static ({String? botHome, String cwd}) resolveWorkspacePaths({
    String? rawBotHome,
    String? rawCwd,
    String? currentDirectory,
  });

  /// `--mode`, `--bot-home`, `--cwd`, `--persona`, カレントディレクトリを一括検証・解決する。
  /// いずれかの検証失敗時は副作用ゼロで [FormatException] を送出する。
  static ResolvedWorkspaceMode resolve({
    String? rawMode,
    String? rawBotHome,
    String? rawCwd,
    String? rawPersona,
    String? currentDirectory,
  });
}
```

### 1.3 `--mode` × `--bot-home` × `--cwd` × `--persona` 全組み合わせ真理値表

`fallbackDir = normalize(absolute(currentDirectory ?? Directory.current.path))` とする。

| `--mode` | `--bot-home` | `--persona` | `fallbackDir` / `--cwd` の状態 | 解決結果（または Fail-Closed 例外） |
| :---: | :---: | :---: | :--- | :--- |
| `auto` / `single` / `bot` 以外 | 任意 | 任意 | 任意 | **`FormatException`**（exit `64`: 不正 `--mode`） |
| `single` | 指定あり | 任意 | 任意 | **`FormatException`**（exit `64`: `--mode single` と `--bot-home` の矛盾指定） |
| `single` | 未指定 | 指定あり | 任意 | **`FormatException`**（exit `64`: `--mode single` と `--persona` の矛盾指定） |
| `single` | 未指定 | 未指定 | `cwd`（`--cwd` または `fallbackDir`）が `.jj` あり（**Bot Home マーカー有無を問わない**） | **`cliMode: single` (`mode_a`)**, `botHome: null`, `cwd: normCwd`, `autoDetectedBotHome: false`（自動検出抑止） |
| `auto` または `bot` | 指定あり（`.jj` あり） | 任意（有効 ID または未指定） | `--cwd` 未指定 | **`cliMode: bot` (`mode_b`)**, `botHome: normBotHome`, `cwd: normBotHome` |
| `auto` または `bot` | 指定あり（`.jj` あり） | 任意（有効 ID または未指定） | `--cwd` 指定あり（`.jj` あり） | **`cliMode: bot`**（`pathsEqual` なら `mode_b`、異なれば `mode_c`）, `botHome: normBotHome`, `cwd: normCwd` |
| `auto` または `bot` | 未指定 | 任意（有効 ID または未指定） | `isBotHomeDirectory(fallbackDir) == true` かつ `cwd` が `.jj` あり | **`cliMode: bot`**（`pathsEqual(fallbackDir, cwd)` なら `mode_b`、異なれば `mode_c`）, `botHome: fallbackDir`, `cwd: normCwd`, `autoDetectedBotHome: true` |
| `auto` または `bot` | 未指定 | 任意（有効 ID または未指定） | `fallbackDir` は非 Bot だが `isBotHomeDirectory(cwd) == true` | **`cliMode: bot` (`mode_b`)**, `botHome: normCwd`, `cwd: normCwd`, `autoDetectedBotHome: true` |
| `bot` | 未指定 | 任意 | `fallbackDir` も `cwd` も非 Bot Home | **`FormatException`**（exit `64`: `--mode bot` 指定時に有効な Bot Home が存在しない） |
| `auto` | 未指定 | **指定あり** | `fallbackDir` も `cwd` も非 Bot Home | **`FormatException`**（exit `64`: 非 Bot モードでの `--persona` 指定禁止） |
| `auto` | 未指定 | 未指定 | `fallbackDir` も `cwd` も非 Bot Home、かつ `cwd` が `.jj` あり | **`cliMode: single` (`mode_a`)**, `botHome: null`, `cwd: normCwd` |
| 任意 | 不在または非 `.jj` | 任意 | 任意 | **`FormatException`**（exit `64`: `--bot-home` が有効な `.jj` リポジトリではない） |
| 任意 | 任意 | 任意 | 解決後の `cwd` が不在または非 `.jj` | **`FormatException`**（exit `64`: `--cwd` が有効な `.jj` リポジトリではない） |

### 1.4 `SharedDaemonLauncher.resolve` の `--kanban-max-steps` 共通化

- `SharedDaemonLauncher.resolve` に任意名前付き引数 `int? kanbanMaxSteps` を追加し、`kanbanMaxSteps != null` のとき `extraArgs` に `'--kanban-max-steps', '$kanbanMaxSteps'` を追加する（`maxSteps` の直後）。

---

## 2. `KanbanCliRunner` および `AcpCliRunner`（通常起動＋`context inspect`）への統合

D-1602: `AcpCliRunner`（通常起動・`context inspect`）と `KanbanCliRunner` の共通モード解決・exit `64` Fail-Closed

- **対応 REQ**: `REQ-01`, `REQ-08`
- **変更対象ファイル**:
  - `packages/agent_workbench/lib/src/kanban_cli_runner.dart`
  - `packages/agent_acp/lib/src/cli/acp_cli_runner.dart`

### 2.1 `KanbanCliRunner` の委譲整理

- 既存テスト（`kanban_workbench_server_test.dart`）との 100% 互換を維持するため、`KanbanCliRunner.isBotHomeDirectory` および `KanbanCliRunner.resolveWorkspacePaths` の静的メソッドシグネチャは維持し、内部実装を `WorkspaceModeResolver.isBotHomeDirectory` / `WorkspaceModeResolver.resolveWorkspacePaths` への 1 行委譲に置換する。
- `KanbanCliRunner.resolveDaemonLaunch` は `SharedDaemonLauncher.resolve(..., kanbanMaxSteps: kanbanMaxSteps)` を直接呼び出す形へ簡素化する。

### 2.2 `AcpCliRunner` 通常起動と `context inspect` の解決フロー

1. **`AcpCliRunner.buildArgParser()`**:
   - `--mode` オプション（`defaultsTo: 'auto'`, help: `'CLI mode: auto | single | bot (defaults to auto).'`）を追加する。
2. **通常起動（`AcpCliRunner.run`）**:
   - 子 `agent_os_daemon` を解決・起動する前に `WorkspaceModeResolver.resolve(rawMode: parsed.option('mode'), rawBotHome: parsed.option('bot-home'), rawCwd: parsed.option('cwd'), rawPersona: parsed.option('persona'))` を実行する。
   - `FormatException` 捕捉時は `_err.writeln(e.message)` を出力して即座に **`64`** を返す（デーモン起動 `0` 回）。
   - `resolved.autoDetectedBotHome == true && !quiet` のとき、`_out.writeln('[acp_cli_client] Auto-detected Bot Home: ${resolved.botHome}')` を出力する。
   - `resolveDaemonLaunch` に `botHome: resolved.botHome`（`--mode single` 強制時は `null`）と `kanbanMaxSteps: kanbanMaxSteps` を渡す。
   - **起動時 `--model` の扱い**:
     - Single モード（`!resolved.isBotMode`）かつ `resumeSessionId == null` で `startupModel` 指定がある場合は、既存のモックデーモン互換のため従来通り `session/set_config_option` を呼ぶ。
     - Bot モード（`resolved.isBotMode`）では、`startupModel` はデーモン起動引数 `--model`（`cliExplicitModel`）としてのみ渡し、起動時に `session/set_config_option` を呼ばない（ペルソナ `preferredModel > fallbackModel > --model` の優先順を維持するため）。
3. **オフライン診断（`_runContextInspectSubcommand`）**:
   - サブコマンドの `ArgParser` にも `--mode`（`defaultsTo: 'auto'`）を追加し、`WorkspaceModeResolver.resolve(...)` で `resolved` を得る（`FormatException` 時は `_err.writeln(e.message)` → exit `64`）。
   - `ContextInspectionRequest(cwd: resolved.cwd, agentHomeDir: resolved.botHome, personaId: resolved.personaId, ...)` を組み立てて `ContextInspectionService().inspect(req)` を呼び出す（HTTP 通信 `0` 回保証を維持）。

---

## 3. CLI モジュール分割構成と `CliSessionState` マルチセッション状態機械

D-1603: CLI モジュール分割構成（`E3-5` 準拠）と `CliSessionState` マルチセッション・基準 `default` 保持状態機械

- **対応 REQ**: `REQ-01`, `REQ-02`, `REQ-08`（`OMK-03`, `A-02`, `A-05`）
- **変更・新設ファイル**:
  - `packages/agent_acp/lib/src/cli/cli_mode_and_session_state.dart`（新設）
  - `packages/agent_acp/lib/src/cli/cli_session_renderer.dart`（`export 'cli_mode_and_session_state.dart';` で内部互換維持）

### 3.1 `packages/agent_acp/lib/src/cli/` 分割責務と `E3-5` 遵守規則

| ファイル名 | `E3-5` 必須 | 責務境界 |
| :--- | :---: | :--- |
| `acp_cli_runner.dart` | **必須** | CLI 引数解析、モード解決、子デーモン起動／終了、バッチ・REPL ループ、通常行の `group_chat_send` vs `session/prompt` 送信＆mid-turn 制御 |
| `cli_slash_commands.dart` | **必須** | `/` コマンドトップレベル振り分け、モード別 `/help`、モード外拒否、`/rpc`、修正版 `/diff`・`/reflect`・`/answer`、未知 `/` fail-closed |
| `cli_session_renderer.dart` | **必須** | モード対応バナー、アクター付き `session/update` ＆重複排除、全 9 種デーモン非同期通知描画 |
| `cli_permission_and_stdin.dart` | **必須** | `CliPermissionPolicy`, `CliPermissionHandler`, `StdinLineRouter`（既存維持） |
| `context_inspect_formatter.dart` | 既存 | `context inspect`, `/skills`, `/growth` 整形（既存維持） |
| `cli_mode_and_session_state.dart` | 新設 | `CliTargetKind`, `CliPersonaSessionEntry`, `CliSessionState`, `CliLineAction`, `cliAsStringMap` |
| `cli_bot_persona_workspace_commands.dart` | 新設 | `/use`, `/personas`, `/history`, `/workspace` の引数解析・RPC 呼び出し・状態更新 |
| `cli_kanban_and_board_commands.dart` | 新設 | `/kanban`（9 サブコマンド）および `/board`（4 サブコマンド、D-2/D-3 強制）の引数解析・RPC 呼び出し・整形 |

- **重要制約（`E3-5` 生テキスト検査）**: `stage3_architecture_and_purity_test.dart` の `E3-5` はコメント除去を行わずにファイル全文に対して `allow[-_]?private[-_]?ip`, `disable[-_]?ssrf`, `no[-_]?ssrf`, `inject[-_]?crash`, `fault[-_]?inject`, `crash[-_]?inject` を正規表現検査する。新設・更新する全 CLI ファイルでは **コメント内を含めこれらの語句を絶対に使用しない**。また `packages/agent_acp/lib/agent_acp.dart` の export 一覧は変更しない。

### 3.2 `CliSessionState` とペルソナ別セッションエントリ構造

```dart
/// 現在の通常テキスト送信ターゲット種別。
enum CliTargetKind {
  /// Single Agent モード (`mode_a`): 単一 `session/prompt`。
  single,

  /// Bot モード (`mode_b` / `mode_c`) グループチャット: `_fm_agent_os/group_chat_send`。
  group,

  /// Bot モード (`mode_b` / `mode_c`) 指定ペルソナ 1:1 対話: `chat:direct:<personaId>` への `session/prompt`。
  direct,
}

/// ペルソナ 1:1（または基準 `default`）セッションの保持スナップショット。
class CliPersonaSessionEntry {
  CliPersonaSessionEntry({
    required this.personaId,
    required this.contextId,
    required this.sessionId,
    this.currentModel,
    List<Map<String, dynamic>> modelOptions = const <Map<String, dynamic>>[],
    this.currentReasoningEffort = ReasoningEffort.defaultToken,
    List<Map<String, dynamic>> reasoningEffortOptions =
        const <Map<String, dynamic>>[],
    this.jjChangeId,
    this.jjOpId,
    this.txState,
    this.totalTokensUsed = 0,
  });

  final String personaId;
  final String contextId;
  String sessionId;
  String? currentModel;
  List<Map<String, dynamic>> modelOptions;
  String currentReasoningEffort;
  List<Map<String, dynamic>> reasoningEffortOptions;
  String? jjChangeId;
  String? jjOpId;
  String? txState;
  int totalTokensUsed;
}
```

`CliSessionState` の状態保持規則：
1. **共通可変プロパティ**:
   - `ResolvedCliMode cliMode`（`single` | `bot`）、`String cwd`、`String? agentHomeDir`、`bool quiet`
   - `CliTargetKind targetKind`、`String? activeDirectPersonaId`（`targetKind == CliTargetKind.direct` のとき正規化済み `personaId`、それ以外は `null`）
   - 起動時に渡された `final String? explicitContextId`、`final int? maxContextTokens`、`final List<Map<String, dynamic>> mcpServersWire`
   - 現在アクティブなセッション投影フィールド（`sessionId`, `currentModel`, `modelOptions`, `currentReasoningEffort`, `reasoningEffortOptions`, `jjChangeId`, `jjOpId`, `txState`, `totalTokensUsed`, `lastUsageSummary`）
   - ターン実行中フラグ `bool turnActive = false`、`bool groupTurnActive = false`
2. **Bot モードのキャッシュ構造と `OMK-03` 基準セッション保持**:
   - `CliPersonaSessionEntry? baselineDefaultSession`: 代表ペルソナ `'default'` の基準セッション。
   - `final Map<String, CliPersonaSessionEntry> directSessionsByLowerPersona`: `personaId.toLowerCase()` をキーとする 1:1 セッションキャッシュ。
   - **Bot モード `--persona` 未指定起動時**:
     - `targetKind = CliTargetKind.group`、`activeDirectPersonaId = null` とする。
     - 起動時に `session/new` を `_meta: {'fm_agent_os/agentHomeDir': agentHomeDir, 'fm_agent_os/personaId': 'default', 'fm_agent_os/contextId': explicitContextId ?? 'chat:direct:default', 'fm_agent_os/maxContextTokens': ?maxContextTokens}` で 1 回呼び出し、得られたセッションを `baselineDefaultSession` および `directSessionsByLowerPersona['default']` の双方に登録し、`state.sessionId` 等の投影フィールドへ反映する。
     - これにより、`group` ターゲット中でも `state.sessionId` は有効な `'default'` セッションを指すため、既存の `/context`, `/reload`, `/skills`, `/growth`, `/status` 等のバッチコマンドが 100% 後方互換で動作し、かつ後から `/use default` を実行した際も重複 `session/new` なしで同一セッションが即座に再利用される。
   - **Bot モード `--persona <id>` 指定起動時**:
     - `targetKind = CliTargetKind.direct` とし、`session/new` を `_meta: {'fm_agent_os/agentHomeDir': agentHomeDir, 'fm_agent_os/personaId': personaId, 'fm_agent_os/contextId': explicitContextId ?? 'chat:direct:$personaId', 'fm_agent_os/maxContextTokens': ?maxContextTokens}` で呼び出す。
     - 応答 `_meta['fm_agent_os/executionRoots']['personaId']` から正規化 `canonicalId` を取得し、`activeDirectPersonaId = canonicalId` および `directSessionsByLowerPersona[canonicalId.toLowerCase()]` に登録する（`canonicalId.toLowerCase() == 'default'` なら `baselineDefaultSession` にも登録する）。
3. **投影フィールドとキャッシュの双方向同期**:
   - `/model`, `/effort`, `/status`, `/rollback`, `session/update`（`config_option_update`, `tool_call_update`）, `applyTurnSummary` で `state` の投影フィールドが更新された際、現在バインド中の `CliPersonaSessionEntry`（`targetKind == direct` なら該当エントリ、`targetKind == group` なら `baselineDefaultSession`）にも同じ値を同期保存する。

---

## 4. `/use` による動的ターゲット切替とロールバック不変性

D-1604: `/use` 動的ターゲット切替・遅延 `session/new`（`chat:direct:<id>`）・失敗時ロールバック不変性

- **対応 REQ**: `REQ-02`（`A-02`）
- **実装ファイル**: `packages/agent_acp/lib/src/cli/cli_bot_persona_workspace_commands.dart`

### 4.1 コマンド構文と動作分岐

- 構文: `/use [group | <personaId> | @<personaId>]`（Bot モード専用。Single モードでは `[D-1606]` のモード外拒否）。
- 余分な引数（2 トークン以上）または空 `@` 指定時は `[Use Error] Usage: /use [group | <personaId> | @<personaId>]` を出力し、状態を変更せず `CliLineAction(failed: true)` を返す。

1. **引数なし（`/use`）**:
   - 現在のターゲット（`group (chat:group)` または `@<activeDirectPersonaId> (<contextId>)`）、アクティブ `sessionId`、およびキャッシュ済み 1:1 セッション一覧（`@<personaId> -> <sessionId> [model=<currentModel>]`）を表示して `CliLineAction()` を返す。
2. **`/use group`**:
   - 現在バインド中のエントリを保存した上で、`baselineDefaultSession` が未作成の場合（`--persona reviewer` で起動し一度も `default` を開いていない場合）のみ `_openPersonaDirectSession('default')` で遅延オープンして `baselineDefaultSession` にキャッシュする（万一失敗した場合は切替を中止し `failed: true`）。
   - `state.activateGroupTarget()` を呼び出して `targetKind = CliTargetKind.group`, `activeDirectPersonaId = null` とし、`state` の投影フィールドを `baselineDefaultSession` へ切り替える。
   - `[Target] Switched to group chat (chat:group).` を出力する。
3. **`/use <rawId>` / `/use @<rawId>`**:
   - `candidate = WorkspaceModeResolver.normalizePersonaToken(rawId)` で先頭 `@` を除去・形式検証する（`FormatException` 時は状態不変で `[Use Error]`＋`failed: true`）。
   - **キャッシュヒット時**（`directSessionsByLowerPersona[candidate.toLowerCase()]` が存在）:
     - 現在のエントリ状態を保存し、ヒットした `entry` を `state.activateDirectEntry(entry)` で即座に復元する（RPC 呼び出し `0` 回、同一 `sessionId`・会話文脈・セッション選択モデルを完全維持）。
     - `[Target] Switched to @${entry.personaId} (session=${entry.sessionId}, model=${entry.currentModel ?? '(default)'}).` を出力する。
   - **キャッシュミス時（遅延オープン＆ロールバック保証）**:
     1. まずオフライン・HTTP ゼロの `_fm_agent_os/persona_inspect` を `{'agentHomeDir': state.agentHomeDir, 'personaId': candidate, 'cwd': state.cwd}` で呼び出し、実在確認と大文字小文字正規化済み `canonicalId = (res['personaId'] as String?) ?? candidate` を取得する。
        - `-32601`（`Method not found`：最小モックデーモン環境）の場合のみ `canonicalId = candidate` として次段の `session/new` に進む。
        - それ以外の `JsonRpcException`（不在ペルソナ `-32602 ENOENT: PERSONA_NOT_FOUND` 等）は即座に `[Use Error] (${e.code}) ${e.message}` を出力し、**`state` を 1 フィールドも変更せず** `CliLineAction(failed: true)` を返す。
     2. `directSessionsByLowerPersona[canonicalId.toLowerCase()]` を再確認し、未登録なら `session/new` を以下で呼び出す：
        ```json
        {
          "cwd": "<state.cwd>",
          "mcpServers": "<state.mcpServersWire>",
          "_meta": {
            "fm_agent_os/agentHomeDir": "<state.agentHomeDir>",
            "fm_agent_os/personaId": "<canonicalId>",
            "fm_agent_os/contextId": "chat:direct:<canonicalId>",
            "fm_agent_os/maxContextTokens": "<state.maxContextTokens (if non-null)>"
          }
        }
        ```
        - `session/new` が `JsonRpcException` を送出した場合も、`[Use Error] (${e.code}) ${e.message}` を出力し、**切替前の `targetKind`・`activeDirectPersonaId`・`sessionId` を完全維持したまま** `CliLineAction(failed: true)` を返す。
     3. `session/new` 成功時のみ `CliPersonaSessionEntry` を生成して `directSessionsByLowerPersona[canonicalId.toLowerCase()]`（`canonicalId.toLowerCase() == 'default'` なら `baselineDefaultSession` にも）へ格納し、`state.activateDirectEntry(entry)` で切り替えて `[Target] Switched to @$canonicalId (session=${entry.sessionId}, model=${entry.currentModel ?? '(default)'}).` を出力する。

---

## 5. グループチャット送信・協調キャンセル・アクター識別描画

D-1605: グループチャット実行（`group_chat_send`）・協調停止（`group_chat_cancel`）・アクター識別＆重複排除描画

- **対応 REQ**: `REQ-02`, `REQ-05`
- **変更対象ファイル**:
  - `packages/agent_acp/lib/src/cli/acp_cli_runner.dart`
  - `packages/agent_acp/lib/src/cli/cli_slash_commands.dart`
  - `packages/agent_acp/lib/src/cli/cli_session_renderer.dart`

### 5.1 通常テキスト行の送信ルーティング（`AcpCliRunner._dispatchLine`）

- スラッシュ `/` で始まらない非空テキスト行は、`state.targetKind` に従って分岐する：
  - **`CliTargetKind.single` / `CliTargetKind.direct`**:
    - 現在バインドされている `state.sessionId` に対して `session/prompt` を送信する。
  - **`CliTargetKind.group`**:
    - `renderer.resetTurnDisplay()`、`state.turnActive = true`、`state.groupTurnActive = true` を設定する。
    - `_fm_agent_os/group_chat_send` を以下のパラメータで呼び出す（`ChatRpcHandlers.onGroupChatSend` 実コード準拠）：
      ```json
      {
        "sessionId": "<state.sessionId>",
        "agentHomeDir": "<state.agentHomeDir>",
        "cwd": "<state.cwd>",
        "message": "<trimmed>"
      }
      ```
    - 応答（`{'ok': true, 'groupRunId': ..., 'botTurnsExecuted': int, 'maxBotTurns': int, 'stopReason': String, 'passCount': int, 'speakers': List, 'appendedEntries': List}`）を受信したら：
      - `renderer.finishTurnDisplay()` を呼ぶ。
      - ストリームも `chat_event` も来ない最小モックデーモン対策として、`!renderer.renderedAnyGroupBotOutputInTurn` の場合のみ `appendedEntries` 内の `kind == 'bot_message'` エントリを `[@<personaId>] <text>` としてフォールバック出力する。
      - `!state.quiet` のとき、ラウンド収束サマリ 1 行を出力する：
        `[Group Round] turns=${map['botTurnsExecuted'] ?? 0}/${map['maxBotTurns'] ?? 6} pass=${map['passCount'] ?? 0} stopReason=$stopReason speakers=[${speakers.join(', ')}]`
      - 失敗判定: `stopReason == 'error'` のとき `CliLineAction(failed: true)`、それ以外（`converged_all_pass`, `single_participant_completed`, `max_bot_turns_reached`, `cancelled`）は `CliLineAction(failed: false)` とする。

### 5.2 グループチャット実行中の協調キャンセル（`/cancel` & `Ctrl+C`）

- `state.groupTurnActive == true` の間に以下のいずれかが発生した場合：
  1. `StdinLineRouter` の mid-turn コマンドハンドラで `/cancel` が入力された場合
  2. `ProcessSignal.sigint`（`Ctrl+C`）を受信した場合
  3. 非 mid-turn 経路で `/cancel` が呼ばれた場合（`state.targetKind == CliTargetKind.group` のときは `group_chat_cancel` を優先送信）
- 実行動作：
  - `peer.sendRequest('_fm_agent_os/group_chat_cancel', <String, dynamic>{if (state.sessionId != null) 'sessionId': state.sessionId, if (state.agentHomeDir != null) 'agentHomeDir': state.agentHomeDir})` を非同期送出し（エラーは握り潰す）、`permissionHandler.clearPendingPermissionWait()` で保留中承認待ちも即座に解除し、`[Cancel] Sent group_chat_cancel.`（SIGINT 時は `[Ctrl+C] Sending group_chat_cancel...`）を出力する。
- `finally` ブロックでは必ず `state.groupTurnActive = false`、`state.turnActive = false`、`permissionHandler.clearPendingPermissionWait()`、`stdinRouter?.setMidTurnCommandHandler(null)` を実行する。

### 5.3 `session/update._meta['fm_agent_os/actor']` と `_fm_agent_os/chat_event` の重複排除描画

実コードでは、`GroupChatOrchestrator` が各ペルソナの `chat:group` セッションで `runPrompt` を実行中、`AcpEventMapper` が `session/update`（`_meta['fm_agent_os/actor'] = {'personaId': speaker, 'contextId': 'chat:group', 'runPhase': ...}`）をリアルタイム配信し、さらに発言完了時に `GroupChatOrchestrator` が `_fm_agent_os/chat_event`（`eventKind: 'message_appended'`, `entry.kind: 'bot_message'`, `entry.text: replyText`）を配信し、最後に `ChatRpcHandlers.onGroupChatSend` が `eventKind: 'group_round_finished'` 通知と RPC 戻り値の両方を返す。二重出力を完全に防ぐため、`CliSessionRenderer` で以下の状態管理を行う：

1. **`CliSessionRenderer` の追加フィールド**:
   - `String? _activeStreamActor;`（現在チャンク出力中の `personaId`）
   - `bool _currentSpeakerStreamedText = false;`（現在の発言者が `agent_message_chunk` を 1 文字以上出力したか）
   - `bool renderedAnyGroupBotOutputInTurn = false;`（当該グループターン中に 1 件以上 Bot 発言を描画したか）
2. **`handleSessionUpdate` でのアクタープレフィックス付与条件**:
   - `actor = cliAsStringMap(cliAsStringMap(update['_meta'])['fm_agent_os/actor'])` から `actorPersona = actor['personaId'] as String?`、`actorContext = actor['contextId'] as String?` を読む。
   - **Single モード（`!state.isBotMode`）または Bot 1:1 対話中で当該ペルソナ自身の直接ストリーム（`!state.groupTurnActive && actorContext == 'chat:direct:${state.activeDirectPersonaId}'`）**:
     - 既存テストと完全互換の出力（`[Thought] ...`, 本文そのまま, `[Tool ->] ...`, `[Tool <-] ...`）を維持する。
   - **Bot グループチャット中（`state.groupTurnActive || actorContext == 'chat:group'`）またはバックグラウンドカード／別ペルソナからのストリーム**:
     - 発言者が切り替わった場合は `finishTurnDisplay()` で前行を改行確定する。
     - `agent_thought_chunk`: 初回チャンク時に `[@$actorPersona][Thought] ` を出力する。
     - `agent_message_chunk`: 思考終了後または話者切替後の初回チャンク時に `[@$actorPersona] ` を出力してからテキストをストリーム出力し、`_currentSpeakerStreamedText = true`、`renderedAnyGroupBotOutputInTurn = true` を記録する。
     - `tool_call` / `tool_call_update`: `[Tool -> @$actorPersona] ...` / `[Tool <- @$actorPersona] ...` としてどのペルソナのツール実行かを明示する。
3. **`handleChatEvent` との連携（重複ゼロ保証）**:
   - `eventKind == 'speaking_state'`:
     - `activity == 'speaking'`: `finishTurnDisplay()` し、`_currentSpeakerStreamedText = false`, `_activeStreamActor = null` にリセット。`!state.quiet` なら `[Group] @$personaId speaking (turn $botTurnCount/$maxBotTurns)...` を出力する。
     - `activity == 'checking_intent'`: `_currentSpeakerStreamedText = false`, `_activeStreamActor = null` にリセット（出力なし）。
     - `activity == 'passed'`: `!state.quiet` なら `[Group] @$personaId passed.` を出力する。
   - `eventKind == 'message_appended'`:
     - `entry.kind == 'user_message'`: `state.groupTurnActive` 中は自分の入力のエコーバックになるため出力しない。
     - `entry.kind == 'bot_message'`: `state.groupTurnActive && _currentSpeakerStreamedText` の場合は **既に `agent_message_chunk` で全文ストリーム出力済みのため再出力しない**（`finishTurnDisplay()` のみ行い `_currentSpeakerStreamedText = false` に戻す）。未ストリームの場合のみ `[@$personaId] $text` を出力し `renderedAnyGroupBotOutputInTurn = true` とする。
   - `eventKind == 'group_round_finished'`:
     - `state.groupTurnActive` 中は `onGroupChatSend` の RPC 応答側で 1 回だけ `[Group Round] ...` を出すため通知側ではスキップし、外部トリガ（`!state.groupTurnActive && !state.quiet`）のときのみ描画する。

---

## 6. モード別バナー・REPL プロンプト・`/help`・モード外コマンド拒否

D-1606: モード別起動バナー・REPL プロンプト・`/help` 分離・Single モードでの Bot 専用コマンド拒否

- **対応 REQ**: `REQ-01`, `REQ-08`（`OMK-02`）
- **変更対象ファイル**:
  - `packages/agent_acp/lib/src/cli/cli_session_renderer.dart`
  - `packages/agent_acp/lib/src/cli/cli_slash_commands.dart`
  - `packages/agent_acp/lib/src/cli/acp_cli_runner.dart`

### 6.1 起動バナー仕様（`--quiet` 未指定時のみ出力）

既存のヘッダ行 `=== FM Agent OS — ACP CLI Client ===`（既存テスト `acp_subprocess_permission_unit_test.dart` が待機アンカーとして使用）を維持しつつ、`Mode`（および Bot モード時の `Bot Home`, `Target`）を追加する：

- **Single Agent モード時**:
  ```text
  === FM Agent OS — ACP CLI Client ===
  Agent      : fm-agent-os 0.1.0
  Daemon     : <daemonExe>
  Mode       : single (mode_a)
  Workspace  : <cwd>
  Session ID : <sessionId>
  Model      : <currentModel>
  Effort     : <effortSummary>
  jj Head    : change=<changeId> op=<opId> tx=<txState>
  Policy     : <permissionPolicySpec>
  ====================================
  ```
- **Multi-Persona Bot モード時**:
  ```text
  === FM Agent OS — ACP CLI Client ===
  Agent      : fm-agent-os 0.1.0
  Daemon     : <daemonExe>
  Mode       : bot (mode_b)          # botHome != cwd のときは bot (mode_c)
  Bot Home   : <agentHomeDir>
  Workspace  : <cwd>
  Target     : group (chat:group)    # 1:1 時は @<personaId> (chat:direct:<personaId>)
  Session ID : <sessionId>
  Model      : <currentModel>
  Effort     : <effortSummary>
  jj Head    : change=<changeId> op=<opId> tx=<txState>
  Policy     : <permissionPolicySpec>
  ====================================
  ```

### 6.2 REPL プロンプト表示（`_stdinHasTerminal && !quiet` 時）

`CliSessionState.formatReplPrompt()` で一元生成する（動的 `/use` および `/workspace switch` の直後から次のプロンプト表示に即座に反映される）：
- Single Agent モード（`cliMode == ResolvedCliMode.single`）: `'> '`
- Multi-Persona Bot モード・グループターゲット（`targetKind == CliTargetKind.group`）: `'[bot:group]> '`
- Multi-Persona Bot モード・1:1 ターゲット（`targetKind == CliTargetKind.direct`）: `'[bot:@$activeDirectPersonaId]> '`

### 6.3 モード別 `/help` 出力と既存テスト互換

- **Single Agent モードの `/help`**:
  - Bot 専用コマンド（`/use`, `/personas`, `/kanban`, `/board`）を含めず、Single モードで有効なコマンドのみを整理表示する（既存テスト `acp_reasoning_effort_and_cli_test.dart` が検査する部分文字列 `'/effort [<level|default>]'` をそのまま維持する）：
    ```text
    [Single Agent Mode (mode_a) Commands]
      Session & Model : /model [<provider>/<model>|default] | /models | /effort [<level|default>] | /status | /history [--limit <n>] | /answer <text>
      VCS & Stack     : /diff [--rev <rev>|--task <id>|<revOrTaskId>] | /rollback [opId] | /stack list|create|edit|sync
      Workspace & Ctx : /workspace [status|browse [path]|switch <cwd> ...] | /context [--json] | /reload | /skills
      Process & Debug : /ps | /pause | /resume [msg] | /kill [pid] | /cancel | /permission [<policy>] | /rpc <method> [json|--file <path>] | /help | /quit
    ```
- **Multi-Persona Bot モードの `/help`**:
  - Bot 対話・ペルソナ・カンバン・共有ボード・成長管理コマンドを含む全体系を表示する（同じく `'/effort [<level|default>]'` を含む）：
    ```text
    [Multi-Persona Bot Mode (mode_b / mode_c) Commands]
      Target & Chat   : /use [group|<personaId>|@<personaId>] | /personas [list|inspect <id>] | /history [group|single [<id>]] [--limit <n>] | /answer <text>
      Kanban & Board  : /kanban list|show|create|update|transition|next|answer|continue|review | /board list|read|append|active
      Session & Model : /model [<provider>/<model>|default] | /models | /effort [<level|default>] | /status
      Growth & Ctx    : /context [--json] | /reload | /skills | /growth | /reflect [wait|--no-wait] [--persona <id>]
      Workspace & VCS : /workspace [status|browse [path]|switch <cwd> ...] | /diff [--rev <rev>|--task <id>|<revOrTaskId>] | /rollback [opId] | /stack list|create|edit|sync
      Process & Debug : /ps | /pause | /resume [msg] | /kill [pid] | /cancel | /permission [<policy>] | /rpc <method> [json|--file <path>] | /help | /quit
    ```

### 6.4 Single モードでの Bot 専用コマンド明示拒否

- `state.cliMode == ResolvedCliMode.single` の状態で、入力トークン第 1 語が `/use`, `/personas`, `/kanban`, `/board` のいずれかに一致した場合：
  - LLM（`session/prompt`）およびデーモン RPC を **1 回も呼ばず**、以下を出力して `const CliLineAction(failed: true)` を返す：
    `[Mode Error] Command "<cmd>" is only available in Multi-Persona Bot mode (launch in a Bot Home repository or pass --bot-home <dir>).`

---

## 7. `REQ-01`・`REQ-02` の具体的確認手順（[30_requirement.md](./30_requirement.md) §2 対応）

| 対象 REQ / 受入条件 | 確認手段・テストファイル（予定） | 具体的な検証操作と期待結果 |
| :--- | :--- | :--- |
| **`REQ-01` (1)** Bot Home 自動検出共通化・`acp_kanban_app` 一貫性 | `E1`: `packages/agent_wire/test/workspace_mode_resolver_test.dart`<br>`E1`: `packages/agent_acp/test/cli_mode_and_routing_test.dart` | `.jj` + `SOUL.md` → Bot 検出（`mode_b` / 外部 `--cwd` 時 `mode_c`）、`.jj` + `profile.yaml` → Bot 検出、`.jj` + `AGENTS.md` のみ → Single（`mode_a`、`botHome == null`）、`KanbanCliRunner.resolveWorkspacePaths` との戻り値完全一致、`acp_cli_client context inspect`（`--bot-home` 省略・Bot ディレクトリ起点）での `mode_b` / `mode_c` 自動検出＋HTTP `0` 件を検証する。 |
| **`REQ-01` (2)** `--mode auto\|single\|bot` と exit `64` Fail-Closed | `E1`: `workspace_mode_resolver_test.dart`, `cli_mode_and_routing_test.dart` | ① Bot Home 内で `--mode single`（`--bot-home`/`--persona` なし）→ `mode_a` 強制起動、② `--mode invalid`、③ 非 Bot 環境で `--mode bot`、④ `--mode single --bot-home <dir>` および `--mode single --persona reviewer`、⑤ 非 Bot 環境で `--mode auto --persona reviewer`、⑥ 不在または非 `.jj` の `--cwd` / `--bot-home` が、いずれもデーモン起動前に `stderr` 非空・終了コード `64` で終了することを検証する。 |
| **`REQ-01` (3)** バナー・プロンプト・`/help` 分離・モード外拒否 | `E1`: `cli_mode_and_routing_test.dart`<br>`E2`: 実バイナリ起動観測 | Single モード起動で `Mode : single (mode_a)`・プロンプト `> `・Bot 専用コマンド非表示 `/help` となり、`/board`, `/use`, `/kanban`, `/personas` 実行時に `[Mode Error]` が出力され LLM 呼び出し `0` 回・`--fail-on-error` で exit `1` となること。Bot モード起動で `Mode : bot (mode_b\|mode_c)`・`Bot Home`・`[bot:group]> `／`[bot:@<id>]> ` となることを確認する。 |
| **`REQ-02` (1)(3)** 既定 `group` 送信・アクター表示・`group_chat_cancel` | `E1`: `cli_mode_and_routing_test.dart`<br>`E2`: 実デーモン接続観測 | `--persona` 未指定の Bot モードで通常文を入力すると `_fm_agent_os/group_chat_send` が呼ばれ、複数ペルソナの発言が `[@<personaId>]` 付きで重複なく表示され、`[Group Round] ... stopReason=...` が出力されること。グループ議論実行中の mid-turn `/cancel` で `_fm_agent_os/group_chat_cancel` が送信され `stopReason=cancelled` で協調停止することを検証する。 |
| **`REQ-02` (2)** `--persona` 初期 1:1・`/use` 往復セッションキャッシュ・不在ペルソナ不変性 | `E1`: `cli_mode_and_routing_test.dart` | `/use @reviewer` → 会話 1 ターン → `/use default` → `/use group` → `/use reviewer` と往復した際、`chat:direct:reviewer` の `sessionId` と会話履歴・モデル設定が維持されること。`/use @nonexistent` が `PERSONA_NOT_FOUND` で `failed: true` となり、直前のターゲットと `sessionId` が破壊されないことを検証する。 |
| **`REQ-02` (4)** 既存 `--bot-home` バッチ後方互換 | `E1`: `packages/agent_acp/test/cli_context_inspect_and_bot_commands_test.dart` | 既存の `--bot-home <dir> --batch-commands "/context\n/reload\n/skills\n/growth\n/quit" --fail-on-error` テストが無修正で終了コード `0` pass することを確認する。 |
