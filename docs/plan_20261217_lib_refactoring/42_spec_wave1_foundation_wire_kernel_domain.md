# Wave 1 詳細設計仕様書 — 基盤パッケージ（`agent_wire` / `agent_kernel` / `agent_domain`）の語彙共通化と責務分割

- **プラン**: `docs/plan_20261217_lib_refactoring/`
- **対象要求 ID**: `REQ-01`, `REQ-02`, `REQ-03`
- **割当設計項目 ID**: `[D-1901]` 〜 `[D-1906]`
- **基準ソース版**: Git `HEAD` `503ba4c1cba242646ae194ce47cbd29fc98279f6`
- **関連文書**:
  - 要求正本: `docs/plan_20261217_lib_refactoring/30_requirement.md`
  - Wave 2 連携仕様（`BoardCardMarkdownCodec` 同期）: `docs/plan_20261217_lib_refactoring/42_spec_wave2_drivers_catalogs_and_splits.md`（`[D-1912]`）
  - Wave 5 連携仕様（`agent_acp` / `agent_workbench` 側の適用）: `docs/plan_20261217_lib_refactoring/42_spec_wave5_acp_cli_and_workbench.md`

---

## 1. Wave 1 設計方針とパッケージ境界不変条件

Wave 1 はモノレポ最下層の 3 パッケージ（`agent_wire`, `agent_kernel`, `agent_domain`）を対象とし、後続 Wave 2〜5 のドライバ・ランタイム・ACP サーバ／CLI／Workbench リファクタリングが参照する共通語彙と純粋ドメイン基盤を整備する。

すべての設計項目 `[D-1901]` 〜 `[D-1906]` は、`packages/agent_acp/test/stage3_architecture_and_purity_test.dart` が強制する以下のアーキテクチャ純粋性制約を **1 件の例外追加もなしに** 満たす。

1. **公開バレル維持**: `packages/agent_wire/lib/agent_wire.dart`、`packages/agent_kernel/lib/agent_kernel.dart`、`packages/agent_domain/lib/agent_domain.dart` から現在公開されている全クラス・列挙型・関数・定数のシグネチャおよび再エクスポート鎖を維持する。
2. **`E3-1` 純粋性境界**:
   - `packages/agent_kernel/lib/` 配下で `import 'dart:io'` が許容されるのは **`lib/src/vfs_namespace.dart` 1 ファイルのみ**（新設する `lib/src/vfs/*.dart` 等に `dart:io` を持ち込むことは禁止）。また、コメント・文字列リテラルを含め `stdout` / `HttpClient` / `HttpServer` / `Socket` 等の禁止識別子を混入させない。
   - `packages/agent_domain/lib/` 配下は全ファイルで `import 'dart:io'`・ネットワーク API・`stdout` 参照を **0 件** とする。
3. **`E3-3` / `E3-4` Wire 純粋性境界**:
   - `packages/agent_wire/lib/src/reasoning_effort_wire.dart` は `package:` import **0 件**・`stdout` 参照 **0 件** を維持する。
   - `packages/agent_wire` 全体で `agent_kernel` / `agent_domain` / `agent_drivers` / `agent_runtime` / `agent_acp` / `agent_workbench` への逆依存を追加しない（`pubspec.yaml` の依存関係を変更しない）。

---

## 2. `packages/agent_wire` プロトコル語彙・`configOptions` 解析・JSON パラメータリーダ設計（`REQ-01`）

### [D-1901] ACP プロトコル語彙定数（`AcpMethods` / `AcpNotifications` / `AcpMetaKeys`）と `WireConfigOptionsSnapshot` の集約

- **対応要求 ID**: `REQ-01`

#### ① 現状課題と対象ファイル
1. **プロトコル文字列リテラルの散在**:
   - `initialize`, `session/new`, `session/prompt`, `session/set_mode`, `session/set_config_option`, `session/request_permission` の標準 ACP メソッド、50 個の `_fm_agent_os/*` 拡張 RPC メソッド、10 個の通知メソッド（`session/cancel`, `session/update`, `_fm_agent_os/*_event` 等）、および 22 個の `_meta['fm_agent_os/...']` 拡張キーが、`packages/agent_acp/lib/src/{acp_server.dart, acp_event_mapper.dart, acp_approval_handler.dart, server/*.dart, cli/*.dart}` と `packages/agent_workbench/lib/src/kanban_acp_bridge.dart` に生文字列として重複定義されている。
2. **`configOptions` 配列解析ロジックの 3 重実装**:
   - ACP `session/new` / `_fm_agent_os/session_resume` / `session/set_config_option` 応答および `config_option_update` 通知に含まれる `configOptions` 配列から `id == 'model'` と `id == 'reasoning_effort'` の現在値・選択肢リストを抽出する処理が、以下の 3 箇所に重複している。
     - `packages/agent_acp/lib/src/cli/cli_mode_and_session_state.dart`（`CliModeAndSessionState.updateConfigOptions`）
     - `packages/agent_acp/lib/src/cli/cli_bot_persona_workspace_commands.dart`（ペルソナ／ワークスペース切替後の `session/new` 応答ハンドラ）
     - `packages/agent_workbench/lib/src/kanban_acp_bridge.dart`（`KanbanAcpBridge._applyConfigOptions`）
3. **対象ファイル**:
   - 新規: `packages/agent_wire/lib/src/acp_protocol_constants.dart`
   - 新規: `packages/agent_wire/lib/src/wire_config_options.dart`
   - 更新: `packages/agent_wire/lib/agent_wire.dart`

#### ② 変更後のファイル構成・クラス／主要メソッド IF・データフロー

1. **`packages/agent_wire/lib/src/acp_protocol_constants.dart`（純 Dart・外部 `package:` import なし）**:
   実コード（`acp_server.dart`, `acp_event_mapper.dart`, `acp_approval_handler.dart`, `cli/*.dart`, `kanban_acp_bridge.dart`）に存在する全プロトコル識別子を網羅する 3 つの `abstract final class` と `configOptions` 項目 ID 定数を定義する。

   ```dart
   /// ACP standard and `_fm_agent_os/*` JSON-RPC request method names ([D-1901]).
   abstract final class AcpMethods {
     // Standard ACP request methods (client -> daemon, except requestPermission: daemon -> client)
     static const String initialize = 'initialize';
     static const String sessionNew = 'session/new';
     static const String sessionSetConfigOption = 'session/set_config_option';
     static const String sessionSetMode = 'session/set_mode';
     static const String sessionPrompt = 'session/prompt';
     static const String sessionRequestPermission = 'session/request_permission';

     // Session / Runtime `_fm_agent_os/*` methods
     static const String sessionResume = '_fm_agent_os/session_resume';
     static const String status = '_fm_agent_os/status';
     static const String runtimeSettingsGet = '_fm_agent_os/runtime_settings_get';
     static const String runtimeSettingsSet = '_fm_agent_os/runtime_settings_set';
     static const String signal = '_fm_agent_os/signal';
     static const String processes = '_fm_agent_os/processes';

     // VCS / Stack `_fm_agent_os/*` methods
     static const String txRollback = '_fm_agent_os/tx_rollback';
     static const String txSquash = '_fm_agent_os/tx_squash';
     static const String jjDiff = '_fm_agent_os/jj_diff';
     static const String stackList = '_fm_agent_os/stack_list';
     static const String stackCreate = '_fm_agent_os/stack_create';
     static const String stackUpdate = '_fm_agent_os/stack_update';
     static const String stackEdit = '_fm_agent_os/stack_edit';
     static const String stackSync = '_fm_agent_os/stack_sync';

     // Context / Growth / Persona `_fm_agent_os/*` methods
     static const String contextInspect = '_fm_agent_os/context_inspect';
     static const String contextReload = '_fm_agent_os/context_reload';
     static const String reflect = '_fm_agent_os/reflect';
     static const String skillsList = '_fm_agent_os/skills_list';
     static const String growthTimeline = '_fm_agent_os/growth_timeline';
     static const String growthRevert = '_fm_agent_os/growth_revert';
     static const String skillPromoteShared = '_fm_agent_os/skill_promote_shared';
     static const String personaList = '_fm_agent_os/persona_list';
     static const String personaInspect = '_fm_agent_os/persona_inspect';
     static const String personaCreate = '_fm_agent_os/persona_create';
     static const String personaUpdate = '_fm_agent_os/persona_update';
     static const String personaDelete = '_fm_agent_os/persona_delete';
     static const String growthStatus = '_fm_agent_os/growth_status';

     // Kanban Board `_fm_agent_os/*` methods
     static const String boardList = '_fm_agent_os/board_list';
     static const String boardCreate = '_fm_agent_os/board_create';
     static const String boardUpdate = '_fm_agent_os/board_update';
     static const String boardReorder = '_fm_agent_os/board_reorder';
     static const String boardDecomposePreview = '_fm_agent_os/board_decompose_preview';
     static const String boardBatchCreate = '_fm_agent_os/board_batch_create';
     static const String boardTransition = '_fm_agent_os/board_transition';
     static const String boardAnswerInput = '_fm_agent_os/board_answer_input';
     static const String boardRunReview = '_fm_agent_os/board_run_review';
     static const String boardRetryIntegrate = '_fm_agent_os/board_retry_integrate';
     static const String boardArchive = '_fm_agent_os/board_archive';
     static const String boardDelete = '_fm_agent_os/board_delete';
     static const String boardBatchDelete = '_fm_agent_os/board_batch_delete';
     static const String boardPlanSquash = '_fm_agent_os/board_plan_squash';

     // Workspace `_fm_agent_os/*` methods
     static const String workspaceBrowse = '_fm_agent_os/workspace_browse';
     static const String workspaceSwitch = '_fm_agent_os/workspace_switch';

     // Shared Board `_fm_agent_os/*` methods
     static const String sharedBoardList = '_fm_agent_os/shared_board_list';
     static const String sharedBoardGet = '_fm_agent_os/shared_board_get';
     static const String sharedBoardSave = '_fm_agent_os/shared_board_save';
     static const String sharedBoardSetActive = '_fm_agent_os/shared_board_set_active';
     static const String sharedBoardDelete = '_fm_agent_os/shared_board_delete';

     // Chat `_fm_agent_os/*` methods
     static const String chatHistory = '_fm_agent_os/chat_history';
     static const String groupChatSend = '_fm_agent_os/group_chat_send';
     static const String groupChatCancel = '_fm_agent_os/group_chat_cancel';
   }

   /// ACP standard and `_fm_agent_os/*` JSON-RPC notification names ([D-1901]).
   abstract final class AcpNotifications {
     static const String sessionCancel = 'session/cancel';
     static const String sessionUpdate = 'session/update';
     static const String permissionCancelled = '_fm_agent_os/permission_cancelled';
     static const String boardEvent = '_fm_agent_os/board_event';
     static const String teamEvent = '_fm_agent_os/team_event';
     static const String growthEvent = '_fm_agent_os/growth_event';
     static const String workspaceEvent = '_fm_agent_os/workspace_event';
     static const String sharedBoardEvent = '_fm_agent_os/shared_board_event';
     static const String personaEvent = '_fm_agent_os/persona_event';
     static const String chatEvent = '_fm_agent_os/chat_event';
   }

   /// Keys inside ACP `_meta` extension dictionaries (`fm_agent_os/*`) ([D-1901]).
   abstract final class AcpMetaKeys {
     static const String actor = 'fm_agent_os/actor';
     static const String agentHomeDir = 'fm_agent_os/agentHomeDir';
     static const String approval = 'fm_agent_os/approval';
     static const String contextId = 'fm_agent_os/contextId';
     static const String executionMode = 'fm_agent_os/executionMode';
     static const String executionRoots = 'fm_agent_os/executionRoots';
     static const String jj = 'fm_agent_os/jj';
     static const String llmTelemetry = 'fm_agent_os/llmTelemetry';
     static const String maxContextTokens = 'fm_agent_os/maxContextTokens';
     static const String modelOverride = 'fm_agent_os/modelOverride';
     static const String pendingInput = 'fm_agent_os/pendingInput';
     static const String personaId = 'fm_agent_os/personaId';
     static const String priority = 'fm_agent_os/priority';
     static const String reasoningEffortOverride = 'fm_agent_os/reasoningEffortOverride';
     static const String restored = 'fm_agent_os/restored';
     static const String resume = 'fm_agent_os/resume';
     static const String runPhase = 'fm_agent_os/runPhase';
     static const String sessionKey = 'fm_agent_os/sessionKey';
     static const String targetPersonaId = 'fm_agent_os/targetPersonaId';
     static const String taskId = 'fm_agent_os/taskId';
     static const String teamEvent = 'fm_agent_os/teamEvent';
     static const String tool = 'fm_agent_os/tool';
     static const String turnSummary = 'fm_agent_os/turnSummary';
   }

   /// Standard `configOptions` item identifiers ([D-1901]).
   abstract final class AcpConfigOptionIds {
     static const String model = 'model';
     static const String reasoningEffort = 'reasoning_effort';
   }
   ```

2. **`packages/agent_wire/lib/src/wire_config_options.dart`**:
   ACP `configOptions` ペイロードから `model` / `reasoning_effort` の状態と選択肢リストを型安全かつ例外非送出（寛容解析）で抽出するイミュータブル値オブジェクトを提供する。

   ```dart
   /// Normalized option item inside an ACP `configOptions` entry ([D-1901]).
   final class WireConfigOptionChoice {
     const WireConfigOptionChoice({
       required this.value,
       required this.name,
       this.description,
     });

     final String value;
     final String name;
     final String? description;

     Map<String, dynamic> toJson() => <String, dynamic>{
           'value': value,
           'name': name,
           if (description != null) 'description': description,
         };
   }

   /// Parsed snapshot of an ACP `configOptions` list ([D-1901]).
   final class WireConfigOptionsSnapshot {
     const WireConfigOptionsSnapshot({
       required this.isValidList,
       required this.hasModelEntry,
       required this.modelCurrentValue,
       required this.modelOptionMaps,
       required this.hasReasoningEffortEntry,
       required this.reasoningEffortCurrentValue,
       required this.reasoningEffortOptionMaps,
     });

     static const WireConfigOptionsSnapshot empty = WireConfigOptionsSnapshot(
       isValidList: false,
       hasModelEntry: false,
       modelCurrentValue: null,
       modelOptionMaps: <Map<String, dynamic>>[],
       hasReasoningEffortEntry: false,
       reasoningEffortCurrentValue: null,
       reasoningEffortOptionMaps: <Map<String, dynamic>>[],
     );

     /// Tolerance parser for `session/new`, `session_resume`, `set_config_option`,
     /// and `config_option_update` payloads. Never throws on malformed elements.
     factory WireConfigOptionsSnapshot.parse(Object? raw);

     final bool isValidList;
     final bool hasModelEntry;
     final String? modelCurrentValue;
     final List<Map<String, dynamic>> modelOptionMaps;
     final bool hasReasoningEffortEntry;
     final String? reasoningEffortCurrentValue;
     final List<Map<String, dynamic>> reasoningEffortOptionMaps;

     /// Non-empty trimmed/raw model identifier if present, else `null`.
     String? get nonEmptyModelValue =>
         (modelCurrentValue != null && modelCurrentValue!.isNotEmpty)
             ? modelCurrentValue
             : null;
   }
   ```
   - **呼び出し側互換の設計ポイント**:
     - CLI `CliModeAndSessionState.updateConfigOptions` は `hasModelEntry == true` のとき `currentModel = snapshot.modelCurrentValue`（`null` 代入可）と `modelOptions = snapshot.modelOptionMaps` を反映する。
     - Workbench `KanbanAcpBridge._applyConfigOptions` は `snapshot.nonEmptyModelValue != null` のときのみ `_currentModel` を上書きし、`hasReasoningEffortEntry == true` のとき `snapshot.reasoningEffortCurrentValue` が非空文字列なら更新・それ以外なら `null` にクリアする。`has*Entry` と生の `*CurrentValue` / `nonEmptyModelValue` を両方公開することで、両者の既存状態遷移を 1 ビットの差異もなく統合できる。

#### ③ エラー時・キャンセル時・状態失効時の振る舞い
- `WireConfigOptionsSnapshot.parse(Object? raw)` はデーモン／クライアント間の通知ストリーム上で動作するため、**例外を一切送出しない（Fail-Safe 寛容解析）**：
  - `raw` が `List` でない場合は `WireConfigOptionsSnapshot.empty`（`isValidList: false`）を返し、呼び出し側の既存キャッシュ状態を破壊しない。
  - `raw` 内の非 `Map` 要素、`options` フィールド内の非 `Map` 要素、`currentValue` が `String` でない要素は無視・`null` として安全にスキップし、`Map<String, dynamic>.from(...)` で防御コピーした不変リストを保持する。
  - 同一 `id` が複数回現れた場合は現行の逐次ループと同一の Last-Win 意味論を維持する。

#### ④ 公開バレル／`src/` パス／純粋性テスト互換
- `packages/agent_wire/lib/agent_wire.dart` に以下を追加する：
  - `export 'src/acp_protocol_constants.dart';`
  - `export 'src/wire_config_options.dart';`
- `packages/agent_wire/lib/src/reasoning_effort_wire.dart` は無変更とし、`E3-3`（`package:` import 0 件）および `E3-4`（`stdout` 0 件）を完全維持する。

#### ⑤ `30_requirement.md` の受入条件を確かめる具体的な確認手順（`E1` / `E3`）
- **`E1`（単体テスト・パッケージ解析）**:
  - `packages/agent_wire/test/` に `acp_protocol_constants_test.dart` および `wire_config_options_test.dart` を追加し、正常配列・非配列入力・不正要素混入・空文字列 `currentValue`・`reasoning_effort` クリア時の振る舞いを検証する。
  - `mise run analyze` および `dart test packages/agent_wire` が exit code `0` で通過することを確認する。
- **`E3`（アーキテクチャ純粋性・重複削減照合）**:
  - `dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart` を実行し、`E3-3` / `E3-4` が通過することを確認する。
  - Wave 5 統合後に `acp_server.dart`, `cli/*.dart`, `kanban_acp_bridge.dart` の `configOptions` 解析ループが `WireConfigOptionsSnapshot.parse` への委譲に一本化されていることを `rg "WireConfigOptionsSnapshot"` で照合する。

---

### [D-1902] `WireJsonParamsReader` — 例外ファクトリ注入可能な型付き JSON パラメータリーダ

- **対応要求 ID**: `REQ-01`

#### ① 現状課題と対象ファイル
1. **RPC / HTTP パラメータ抽出ボイラープレートの重複**:
   - `packages/agent_acp/lib/src/server/acp_rpc_params.dart`（`AcpRpcParams`: 283 行）は `Map<String, dynamic>` から `requireString`, `optionalString`, `requireInt`, `optionalInt`, `requireBool`, `optionalBool`, `optionalList`, `requireList`, `requireStringList`, `optionalMap`, `requireEnum`, `optionalEnum` 等を読み取り、型不一致・欠落時に `JsonRpcException(JsonRpcErrorCodes.invalidParams, ...)`（`-32602`）を送出する。
   - 一方、`packages/agent_workbench/lib/src/kanban_server.dart`（REST API ハンドラ群）は同一構造の JSON リクエストボディから手動キャスト・トリム・非空検証・整数範囲検証を行い、不正時に `FormatException(...)`（上位で HTTP `400 Bad Request` に変換）を送出するコードが各エンドポイントに反復している。
   - なお `JsonRpcException` と `JsonRpcErrorCodes.invalidParams`（`-32602`）は既に `packages/agent_wire/lib/src/json_rpc_peer.dart` に定義済みである。
2. **対象ファイル**:
   - 新規: `packages/agent_wire/lib/src/wire_json_params_reader.dart`
   - 更新: `packages/agent_wire/lib/agent_wire.dart`

#### ② 変更後のファイル構成・クラス／主要メソッド IF・データフロー

`packages/agent_wire/lib/src/wire_json_params_reader.dart` に、例外生成関数 `InvalidParamExceptionFactory` とフィールドラベル整形関数 `fieldFormatter` を注入でき、現行 `AcpRpcParams`（`packages/agent_acp/lib/src/server/acp_rpc_params.dart` および `packages/agent_acp/test/acp_rpc_params_test.dart`）と **100% 上位互換** の `WireJsonParamsReader` を新設する。

```dart
import 'json_rpc_peer.dart';

/// Builds the domain-specific exception thrown when a wire parameter fails validation ([D-1902]).
typedef InvalidParamExceptionFactory = Exception Function(
  String message, {
  Object? data,
});

/// Typed JSON parameter reader shared by JSON-RPC (`AcpRpcParams`) and HTTP REST (`KanbanServer`) ([D-1902]).
class WireJsonParamsReader {
  const WireJsonParamsReader(
    this.raw, {
    required InvalidParamExceptionFactory exceptionFactory,
    this.fieldFormatter,
    this.errorPrefix = 'Invalid params: ',
  }) : _exceptionFactory = exceptionFactory;

  /// Preset throwing `JsonRpcException(JsonRpcErrorCodes.invalidParams, message, data: data)` (`-32602`).
  factory WireJsonParamsReader.jsonRpc(
    Map<String, dynamic> raw, {
    String Function(String key)? fieldFormatter,
  }) =>
      WireJsonParamsReader(
        raw,
        fieldFormatter: fieldFormatter,
        exceptionFactory: (message, {data}) => JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          message,
          data: data,
        ),
      );

  /// Preset throwing `FormatException(message)` for HTTP 400 handlers.
  factory WireJsonParamsReader.formatException(
    Map<String, dynamic> raw, {
    String Function(String key)? fieldFormatter,
    String errorPrefix = 'Invalid params: ',
  }) =>
      WireJsonParamsReader(
        raw,
        fieldFormatter: fieldFormatter,
        errorPrefix: errorPrefix,
        exceptionFactory: (message, {data}) => FormatException(message),
      );

  final Map<String, dynamic> raw;
  final InvalidParamExceptionFactory _exceptionFactory;

  /// Optional formatter applied to field names in default error messages
  /// (e.g. `(k) => '_meta["$k"]'` or `(k) => 'budget.$k'`).
  final String Function(String key)? fieldFormatter;
  final String errorPrefix;

  String labelOf(String key) =>
      fieldFormatter != null ? fieldFormatter!(key) : key;

  Never fail(String message, {Object? data}) =>
      throw _exceptionFactory(message, data: data);

  bool containsKey(String key) => raw.containsKey(key);
  dynamic operator [](String key) => raw[key];

  /// Trims by default (`trim = true`) and rejects missing, non-string, and (when `!allowEmpty`) empty/blank strings.
  String requireString(
    String key, {
    bool trim = true,
    bool allowEmpty = false,
    String? message,
    Object? data,
  });

  /// Returns `null` when absent or `null`; throws on non-string; enforces `rejectEmpty` / `emptyAsNull` after optional `trim`.
  String? optionalString(
    String key, {
    bool trim = false,
    bool emptyAsNull = false,
    bool rejectEmpty = false,
    String? message,
    Object? data,
  });

  /// Trims whitespace and converts empty/blank strings to `null` WITHOUT throwing (`optionalString(key, trim: true, emptyAsNull: true)`).
  /// Throws ONLY when a non-null value is not a `String`.
  String? optionalNonEmptyString(
    String key, {
    String? message,
    Object? data,
  });

  int requireInt(
    String key, {
    int? min,
    int? max,
    String? message,
    Object? data,
  });

  int? optionalInt(
    String key, {
    int? min,
    int? max,
    int? defaultValue,
    String? message,
    Object? data,
  });

  double? optionalDouble(
    String key, {
    double? min,
    double? max,
    String? message,
    Object? data,
  });

  bool requireBool(
    String key, {
    String? message,
    Object? data,
  });

  /// Non-nullable optional boolean matching `AcpRpcParams.optionalBool` (`defaultValue = false` when absent or `null`).
  bool optionalBool(
    String key, {
    bool defaultValue = false,
    String? message,
    Object? data,
  });

  /// Nullable optional boolean for patch/HTTP handlers where omitted vs `false` must be distinguished.
  bool? optionalNullableBool(
    String key, {
    String? message,
    Object? data,
  });

  List<dynamic>? optionalList(
    String key, {
    String? message,
    Object? data,
  });

  List<dynamic> requireList(
    String key, {
    String? message,
    Object? data,
  });

  List<String>? optionalStringList(
    String key, {
    bool trimItems = false,
    bool allowEmptyItems = true,
    String? message,
    Object? data,
  });

  List<String> requireStringList(
    String key, {
    bool allowEmpty = false,
    bool trimItems = false,
    bool allowEmptyItems = true,
    String? message,
    Object? data,
  });

  /// Reads a required non-empty card identifier from [primaryKey] (`'cardId'`) or [fallbackKey] (`'taskId'`).
  String requireCardId({
    String primaryKey = 'cardId',
    String fallbackKey = 'taskId',
    String? message,
    Object? data,
  });

  /// Reads an optional JSON object map; throws when non-null value is not a `Map` (`rejectNonMap = true` by default).
  Map<String, dynamic>? optionalMap(
    String key, {
    bool rejectNonMap = true,
    String? message,
    Object? data,
  });

  Map<String, dynamic> requireMap(
    String key, {
    String? message,
    Object? data,
  });

  /// Wraps a nested JSON object map in a child `WireJsonParamsReader`.
  WireJsonParamsReader? optionalObject(
    String key, {
    String Function(String childKey)? fieldFormatter,
    bool rejectNonMap = true,
    String? message,
    Object? data,
  });

  /// Matches wire tokens against [values] via [wireOf] in pure Dart (case-insensitive by default).
  T requireEnum<T>(
    String key,
    Iterable<T> values,
    String Function(T value) wireOf, {
    bool caseSensitive = false,
    String? message,
    Object? data,
  });

  T? optionalEnum<T>(
    String key,
    Iterable<T> values,
    String Function(T value) wireOf, {
    T? defaultValue,
    bool caseSensitive = false,
    bool emptyAsNull = false,
    String? message,
    Object? data,
  });
}
```

- **既存 `AcpRpcParams` および `acp_rpc_params_test.dart` との 100% 契約一致設計**:
  - 既定エラー文言は現行 `AcpRpcParams` のクォートなし `$label` フォーマットと 1 文字単位で一致させる：
    - `requireString`: `allowEmpty ? 'Invalid params: $label must be a string.' : 'Invalid params: $label must be a non-empty string.'`
    - `optionalString`: `rejectEmpty ? 'Invalid params: $label must be a non-empty string.' : 'Invalid params: $label must be a string.'`
    - `optionalNonEmptyString`: 空白・空文字列では例外を送出せず `null` へ正規化し、非 `String` 型（数値・真偽値等）のときのみ `'Invalid params: $label must be a string.'` を送出する（空文字列を拒否したい箇所は `optionalString(key, trim: true, rejectEmpty: true)` を使う現行契約を維持）。
    - `requireInt` / `optionalInt`: 非 `int` 時 `'Invalid params: $label must be an integer.'`、`min == 1` 違反時 `'Invalid params: $label must be a positive integer.'`、一般 `min` 違反時 `'Invalid params: $label must be >= $min.'`、`max` 違反時 `'Invalid params: $label must be <= $max.'`。
    - `optionalStringList` / `requireStringList`: 要素型違反 `'Invalid params: $label[$i] must be a string.'`、`!allowEmptyItems` 空要素 `'Invalid params: $label[$i] must not be empty.'`、必須欠落 `'Invalid params: $label must be a list of strings.'`、`!allowEmpty` 空配列 `'Invalid params: $label must not be empty.'`。
    - `optionalMap`: 既定 `rejectNonMap = true` で非 `Map` 値に対し `'Invalid params: $label must be an object.'` を送出する。
    - `requireEnum` / `optionalEnum`: 未定義トークンに対し `'Invalid params: unsupported $label "$rawStr". Expected one of [$allowed].'` を送出する。
  - Wave 5 の `AcpRpcParams` は `WireJsonParamsReader.jsonRpc(raw, fieldFormatter: fieldFormatter)` にプリミティブ／リスト／マップ／Enum／`requireCardId` をそのまま委譲（`AcpRpcParams.optionalObject` は `optionalMap` の結果を `AcpRpcParams(map, fieldFormatter: childFormatter)` にラップして戻り値型 `AcpRpcParams?` を維持）し、`agent_drivers` / `agent_domain` 型に依存する `optionalReasoningEffort`, `optionalModelId`, `optionalCardBudget` のみを `AcpRpcParams` 固有メソッドとして保持する。
  - Wave 5 の `KanbanServer` は `WireJsonParamsReader.formatException(body)`（および nullable 真偽値用の `optionalNullableBool` やカスタム `message`）を用いて HTTP 400 の JSON エラー応答互換を維持する。

#### ③ エラー時・キャンセル時・状態失効時の振る舞い
- **厳格な型検証と境界値保護**:
  - `requireInt` / `optionalInt` は現行 `AcpRpcParams` と同じく `rawVal is int` のみを整数として受理し（`double` や数値文字列の暗黙変換を行わない）、`min` / `max` 境界外では即座に `_exceptionFactory(message, data: data)` が生成する例外を送出する。
  - `optionalDouble` は `(rawVal as num).toDouble()` に加え `!value.isFinite`（`NaN` / `Infinity`）を確実に拒否する。
  - `optionalMap` は `rawVal is Map` のとき `rawVal.map<String, dynamic>((k, v) => MapEntry(k.toString(), v))` でキー型を正規化し、既定 `rejectNonMap: true` により非 `Map` 値を即座に拒否する（寛容読取が必要な呼び出し側のみ明示的に `rejectNonMap: false` を指定して `null` を受け取れる）。

#### ④ 公開バレル／`src/` パス／純粋性テスト互換
- `packages/agent_wire/lib/agent_wire.dart` に `export 'src/wire_json_params_reader.dart';` を追加する。
- `wire_json_params_reader.dart` は同一パッケージ内の `json_rpc_peer.dart` のみを import し、外部 `package:` import は **0 件**・`dart:io` import は **0 件** とする。

#### ⑤ `30_requirement.md` の受入条件を確かめる具体的な確認手順（`E1` / `E3`）
- **`E1`**:
  - `packages/agent_wire/test/wire_json_params_reader_test.dart` を新設し、`WireJsonParamsReader.jsonRpc` が `JsonRpcException`（`code == -32602`）を、`WireJsonParamsReader.formatException` が `FormatException` を同一入力に対して正確に送出すること、および全 `require*` / `optional*` メソッドの境界条件（空文字列・空白のみ・`NaN`・非文字列要素混入配列・Enum パース失敗）をテストする。
  - `mise run analyze` および `dart test packages/agent_wire` が通過することを確認する。
- **`E3`**:
  - `dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart` で `agent_wire` 純粋性テスト（`E3-3`, `E3-4`）が通過することを確認する。

---

## 3. `packages/agent_kernel` クォータ・メモリ型・VFS／SyscallGate 分割設計（`REQ-02`）

### [D-1903] `quota.dart` 3 次元クォータ記述子（`QuotaDimension`）への演算集約

- **対応要求 ID**: `REQ-02`

#### ① 現状課題と対象ファイル
1. **3 次元分の並列ボイラープレート**:
   - `packages/agent_kernel/lib/src/quota.dart`（696 行）は `totalTokens`, `uncachedPromptTokens`, `costMicroUsd` の 3 次元を管理しているが、以下の処理が 3 次元分の手書き分岐として反復している。
     - `ResourceQuota` コンストラクタの非負アサーションと `copyWith`
     - `QuotaConsumption.recordUsage` の非負クランプ加算
     - `QuotaLedger.committed*` / `available*` 算出
     - `QuotaLedger.checkBeforeSyscall` の超過判定と `SyscallError(code: SyscallErrorCode.edquot, ...)` 構築
     - `QuotaLedger.donateToChild` の引数検証（`INVALID_QUOTA_ARG`）、親上限がある場合の候補値決定・残量不足エラー（`INSUFFICIENT_PARENT_TOKEN_QUOTA` / `UNCACHED_TOKEN_QUOTA_EXCEEDED` / `INSUFFICIENT_PARENT_COST_QUOTA`）、親上限が `null`（無制限）の場合のパススルー、および `donated*Out` 予約加算
     - `QuotaLedger.settleChildExit` の予約解放（0 下限クランプ）、実消費加算、返却量（`donated > 0 ? donated - consumed : 0`）計算
2. **対象ファイル**:
   - 更新: `packages/agent_kernel/lib/src/quota.dart`（単一ファイル内リファクタリング、または内部 private 記述子クラス導入）

#### ② 変更後のファイル構成・クラス／主要メソッド IF・データフロー

公開クラス `ResourceQuota`, `QuotaConsumption`, `QuotaDonation`, `QuotaSettlement`, `QuotaLedger` のコンストラクタ・フィールド・ゲッタ・メソッドシグネチャは **1 文字も変更せず**、`quota.dart` 内部に不変記述子 `_QuotaDimensionSpec` と共通評価ヘルパを導入する。

```dart
/// Internal descriptor capturing per-dimension quota rules while preserving
/// exact error reasons, messages, and details keys ([D-1903]).
final class _QuotaDimensionSpec {
  const _QuotaDimensionSpec({
    required this.argName,
    required this.allowZeroDonationRequest,
    required this.readMax,
    required this.readUsed,
    required this.writeUsed,
    required this.readDonatedOut,
    required this.writeDonatedOut,
    required this.exceededReason,
    required this.usedKey,
    required this.donatedOutKey,
    required this.committedKey,
    required this.maxKey,
    required this.unitSuffix,
    required this.exceededLabel,
    required this.insufficientParentReason,
    required this.insufficientParentLabel,
  });

  final String argName;
  final bool allowZeroDonationRequest;
  final int? Function(ResourceQuota q) readMax;
  final int Function(QuotaConsumption u) readUsed;
  final void Function(QuotaConsumption u, int next) writeUsed;
  final int Function(QuotaLedger l) readDonatedOut;
  final void Function(QuotaLedger l, int next) writeDonatedOut;

  final String exceededReason;
  final String usedKey;
  final String donatedOutKey;
  final String committedKey;
  final String maxKey;
  final String unitSuffix;
  final String exceededLabel;
  final String insufficientParentReason;
  final String insufficientParentLabel;

  int committed(QuotaLedger ledger) =>
      readUsed(ledger.usage) + readDonatedOut(ledger);

  int? available(QuotaLedger ledger) {
    final maxVal = readMax(ledger.quota);
    if (maxVal == null) return null;
    final rem = maxVal - committed(ledger);
    return rem < 0 ? 0 : rem;
  }

  SyscallError? validateRequestedDonation(int? requested);
  SyscallError? checkExceeded(QuotaLedger ledger);
  int settleChildDimension(
    QuotaLedger ledger, {
    required int donated,
    required int consumed,
  });
}
```

- **次元間の微妙な既存仕様差の厳密保持（回帰防止マトリクス）**:
  3 次元には現行テストが依存する以下の非対称仕様が存在するため、`_QuotaDimensionSpec` の設定値と候補値リゾルバで **100% 同一の挙動** を維持する：

  | 観点 | `totalTokens` | `uncachedPromptTokens` | `costMicroUsd` |
  |---|---|---|---|
  | `checkBeforeSyscall` 超過 `reason` | `'TOKEN_QUOTA_EXCEEDED'` | `'UNCACHED_TOKEN_QUOTA_EXCEEDED'` | `'COST_QUOTA_EXCEEDED'` |
  | `checkBeforeSyscall` `details` キー | `totalTokensUsed`, `donatedTokensOut`, `committedTokens`, `maxTotalTokens` | `uncachedPromptTokensUsed`, `donatedUncachedPromptTokensOut`, `committedUncachedPromptTokens`, `maxUncachedPromptTokens` | `costMicroUsdUsed`, `donatedCostMicroUsdOut`, `committedCostMicroUsd`, `maxCostMicroUsd` |
  | `donateToChild` 引数不正条件 (`INVALID_QUOTA_ARG`) | `requestedTokens <= 0`（0 不可） | `requestedUncachedPromptTokens <= 0`（0 不可） | `requestedCostMicroUsd < 0`（**0 は許容**） |
  | 親上限あり＆要求省略時の既定寄付量 | `min(parentAvail, defaultChildTokenDonation=16384)` | `requestedTokens != null && requestedTokens < parentAvail ? requestedTokens : parentAvail` | `parentAvail` |
  | 親残量不足時の `reason` (`EDQUOT`) | `'INSUFFICIENT_PARENT_TOKEN_QUOTA'` | `'UNCACHED_TOKEN_QUOTA_EXCEEDED'` | `'INSUFFICIENT_PARENT_COST_QUOTA'` |
  | `settleChildExit` の返却量 | `donated > 0 ? donated - consumed : 0` | `donated > 0 ? donated - consumed : 0` | `donated > 0 ? donated - consumed : 0` |

#### ③ エラー時・キャンセル時・状態失効時の振る舞い
- **原子的な寄付予約（All-or-Nothing）**:
  - `QuotaLedger.donateToChild` は 3 次元すべての引数検証および親残量チェックが通過した **後にのみ** `_donatedTokensOut`, `_donatedUncachedPromptTokensOut`, `_donatedCostMicroUsdOut` を一括更新する。途中の次元（例: `costMicroUsd`）で `EDQUOT` や `EINVAL` が返る場合、先行次元（`totalTokens` 等）の `donatedOut` は一切変化しない（予約リークゼロ）。
- **子プロセス異常終了・超過消費時の精算安全性**:
  - `settleChildExit` で `donated < 0` や `consumed < 0` が渡された場合は `0` にクランプし、子が事後計上により寄付枠を超えて消費した場合（`consumed > donated`）も、親の `_donated*Out` は `0` 未満にならないようクランプしつつ超過分を親の `usage` に漏れなく計上する（反クォータ回避保証の維持）。

#### ④ 公開バレル／`src/` パス／純粋性テスト互換
- `packages/agent_kernel/lib/agent_kernel.dart` の `export 'src/quota.dart';` は無変更。
- `quota.dart` は純 Dart（`dart:math` と `syscall_types.dart` のみ import）を維持し、`E3-1` に完全準拠する。

#### ⑤ `30_requirement.md` の受入条件を確かめる具体的な確認手順（`E1` / `E3`）
- **`E1`**:
  - 既存の `packages/agent_kernel/test/` 内のクォータ・サブエージェント予算寄付・終了精算テスト一式に加え、3 次元それぞれの `checkBeforeSyscall` 超過・`donateToChild` 境界（`requestedCostMicroUsd: 0` 許容 vs `requestedTokens: 0` 拒否、親無制限×子明示指定、途中次元失敗時の `donatedOut` 不変）・`settleChildExit` 超過消費精算のテストを実行し、`dart test packages/agent_kernel` が全件通過することを確認する。
- **`E3`**:
  - `dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart` の `E3-1` が通過することを確認する。

---

### [D-1904] `memory/page_types.dart`（20 型）の 3 モジュール分割と `ContextPageDirectoryFormatter` 分離

- **対応要求 ID**: `REQ-02`

#### ① 現状課題と対象ファイル
1. **メモリ基盤型の単一ファイル肥大化**:
   - `packages/agent_kernel/lib/src/memory/page_types.dart`（1,180 行）に、① Canonical 会話ターン IR（7 型）、② 3 セグメント階層コンテキストメモリ構造（6 型）、③ ページテーブル・Clean/Dirty メタデータ（7 型）の計 **20 個の公開型** が同居しており、関心事ごとの変更影響追跡が困難になっている。
   - また、`packages/agent_kernel/lib/src/memory/context_pager.dart`（729 行）内に、ページング実行アルゴリズム（`refreshAndPrepareFrame`, `_evictCleanPagesLru`, `_swapDirtyPagesWithTimeout`）と、`[PageOut ...]` スタブ／`[Context Page Directory]`／`[Context Page Directory Update]` 文字列レンダリング・差分通知追跡ロジックが混在している。
2. **対象ファイル**:
   - 新規: `packages/agent_kernel/lib/src/memory/canonical_turns.dart`
   - 新規: `packages/agent_kernel/lib/src/memory/memory_segments.dart`
   - 新規: `packages/agent_kernel/lib/src/memory/page_table.dart`
   - 新規: `packages/agent_kernel/lib/src/memory/context_page_directory_formatter.dart`
   - 更新（再エクスポートバレル化）: `packages/agent_kernel/lib/src/memory/page_types.dart`
   - 更新: `packages/agent_kernel/lib/src/memory/context_pager.dart`
   - 互換維持確認: `packages/agent_kernel/lib/src/context_memory.dart`, `packages/agent_kernel/lib/agent_kernel.dart`

#### ② 変更後のファイル構成・クラス／主要メソッド IF・データフロー

1. **`page_types.dart` 内全 20 型の 3 モジュール厳密配分**:
   循環依存を発生させない単方向依存グラフ（`canonical_turns.dart` ← `page_table.dart` ← `memory_segments.dart`）で分割する。

   | 分割先ファイル | 収録する公開型（計 20 型） | 内部 import 依存 |
   |---|---|---|
   | `lib/src/memory/canonical_turns.dart`（7 型） | `CanonicalToolCall`, `CanonicalTurn` (`sealed`), `CanonicalUserTurn`, `CanonicalAssistantTurn`, `CanonicalToolResultTurn`, `CanonicalSummaryTurn`, `TurnGroupRange` | `../json_map_reader.dart`, `../media/image_attachment_ref.dart` |
   | `lib/src/memory/page_table.dart`（7 型） | `PageKind`, `CleanSourceKind`, `PageFreshnessStatus`, `DirtySwapMeta`, `CleanPageSourceMeta`, `ContextPage`, `PageTable` | `../json_map_reader.dart` |
   | `lib/src/memory/memory_segments.dart`（6 型） | `SyscallToolSchema`, `PinnedSystemInstruction`, `SystemPinnedSegment`, `AppendOnlyHistorySegment`, `EphemeralTailSegment`, `ContextMemorySegments` | `../media/image_attachment_ref.dart`, `../syscall_types.dart`, `canonical_turns.dart`, `page_table.dart` |
   | `lib/src/memory/page_types.dart`（純バレル） | `export 'canonical_turns.dart';`<br>`export 'memory_segments.dart';`<br>`export 'page_table.dart';` | — |

2. **`lib/src/memory/context_page_directory_formatter.dart` の分離**:
   `ContextPager` からスタブ文字列および Page Directory 差分レンダリング責務を純粋ステートレスフォーマッタ `ContextPageDirectoryFormatter` として抽出する。

   ```dart
   /// Pure text formatter and delta tracker for `[PageOut ...]`,
   /// `[Context Page Directory]`, and `[Context Page Directory Update]` ([D-1904]).
   final class ContextPageDirectoryFormatter {
     const ContextPageDirectoryFormatter._();

     /// Builds the minimal stub placed in Segment 1 when [page] is evicted.
     static String buildPageStub(ContextPage page, {String? summaryLine});

     /// Renders the full Segment 2 `[Context Page Directory]` summary.
     static String renderPageDirectorySummary(PageTable pageTable);

     /// Clears notified entries whose pages returned to resident + fresh state.
     static void pruneRecoveredNotifiedPageStates(ContextMemorySegments memory);

     /// Builds `[Context Page Directory Update]` containing only newly non-resident or non-fresh pages.
     static String buildPendingPageDirectoryDelta(ContextMemorySegments memory);

     /// Commits current non-resident / non-fresh page states into `memory.notifiedPageDirectoryStates`.
     static void commitNotifiedPageDirectoryStates(ContextMemorySegments memory);
   }
   ```
   - `ContextPager` 側の既存公開メソッド（`buildPageStub`, `renderPageDirectorySummary`, `pruneRecoveredNotifiedPageStates`, `buildPendingPageDirectoryDelta`, `commitNotifiedPageDirectoryStates`）はシグネチャを維持したまま `ContextPageDirectoryFormatter` の同名静的メソッドへ 1 行委譲する。

#### ③ エラー時・キャンセル時・状態失効時の振る舞い
- **Case A ロールバックとの整合性**:
  - `ContextPageDirectoryFormatter.buildPendingPageDirectoryDelta` は `memory.notifiedPageDirectoryStates` を **読み取るだけで変更しない**（副作用なし）設計を厳守する。実際に通知済み状態を確定させる `commitNotifiedPageDirectoryStates` は、LLM 呼び出し成功時（または Case A の `LlmChatSyscallExecutor` 確定パス）でのみ呼ばれるため、LLM 429/5xx 失敗・キャンセル時のロールバックで Page Directory 差分通知が欠落しない。
- **不正 JSON デシリアライズ時の Fail-Closed**:
  - `CanonicalTurn.fromJson`, `ContextPage.fromJson`, `CleanPageSourceMeta.fromJson`, `DirtySwapMeta.fromJson` の既存の `FormatException` 送出条件・文言を一切変更しない。

#### ④ 公開バレル／`src/` パス／純粋性テスト互換
- 再エクスポート鎖:
  - `memory/{canonical_turns,memory_segments,page_table}.dart` → `memory/page_types.dart` → `src/context_memory.dart` → `lib/agent_kernel.dart`
  - `memory/context_page_directory_formatter.dart` も `src/context_memory.dart`（経由で `lib/agent_kernel.dart`）から export する。
- 新設 4 ファイルはすべて `dart:io` 非依存の純 Dart であり、`E3-1` を完全に満たす。

#### ⑤ `30_requirement.md` の受入条件を確かめる具体的な確認手順（`E1` / `E3`）
- **`E1`**:
  - `packages/agent_kernel/test/` 内のコンテキストメモリ・ページャ・スナップショット JSON ラウンドトリップテストおよび新設 `context_page_directory_formatter_test.dart` を実行し、`mise run analyze` と `dart test packages/agent_kernel` が全件通過することを確認する。
- **`E3`**:
  - `dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart` の `E3-1` が通過することを確認する。

---

### [D-1905] `VfsNamespace`（単一 `dart:io` 境界厳守）と `SyscallGate` パイプラインの責務分割

- **対応要求 ID**: `REQ-02`

#### ① 現状課題と対象ファイル
1. **`vfs_namespace.dart`（1,430 行）の責務混在と `E3-1` 単一 `dart:io` 制約**:
   - `packages/agent_kernel/lib/src/vfs_namespace.dart` に、① 仮想パス文字列正規化・保護セグメント（`.jj`, `.git`, `.agent_os`, `.env`）検査、② サブパス ACL（`allowedSubpaths` / `readOnlySubpaths` / `deniedSubpathPatterns`）評価と親子派生チェック、③ ホスト実ファイルシステム上の `Directory` / `File` / `Link` / `resolveSymbolicLinksSync` を用いた実パス・シンボリックリンク境界検証が混在している。
   - **最重要制約**: `stage3_architecture_and_purity_test.dart` の `E3-1`（201〜225 行）は、`packages/agent_kernel/lib/` 配下で `import 'dart:io'` を持つファイルを **`lib/src/vfs_namespace.dart` 1 ファイルのみに厳格制限** している。現在 `_matchesSubpathPattern` 等は `Platform.isWindows`（`dart:io` 由来）を参照しているため、そのまま別ファイルへ移動すると `E3-1` 違反となる。
2. **`syscall_gate.dart`（1,078 行）のパイプライン肥大化**:
   - `packages/agent_kernel/lib/src/syscall_gate.dart` に、12 個の契約型／typedef 定義、Stage 0.5 と Stage 4.5 に重複している協調一時停止（`ProcessState.stopped`）待機ブロック、Stage 1〜4 の検証・Hook 書き換え後 Stage 2 再検証・承認待機ライフサイクル、および Stage 5〜8 のハンドラ実行・出力キャッピング・監査ログ出力が 1 つの巨大な `invoke()` メソッド周辺に集中している。
3. **対象ファイル**:
   - 新規（**`dart:io` 非依存・純 Dart**）: `packages/agent_kernel/lib/src/vfs/vfs_path_normalizer.dart`
   - 新規（**`dart:io` 非依存・純 Dart**）: `packages/agent_kernel/lib/src/vfs/vfs_subpath_acl.dart`
   - 更新（唯一の `dart:io` 境界維持）: `packages/agent_kernel/lib/src/vfs_namespace.dart`
   - 新規（**`dart:io` 非依存・純 Dart**）: `packages/agent_kernel/lib/src/syscall_contracts.dart`
   - 新規（**`dart:io` 非依存・純 Dart**）: `packages/agent_kernel/lib/src/syscall_policy_pipeline.dart`
   - 更新: `packages/agent_kernel/lib/src/syscall_gate.dart`

#### ② 変更後のファイル構成・クラス／主要メソッド IF・データフロー

1. **`VfsNamespace` の 3 ファイル構成（`E3-1` 単一 `dart:io` 境界設計）**:
   - **`lib/src/vfs/vfs_path_normalizer.dart`（`import 'dart:io'` 禁止・純 Dart）**:
     - `VfsPathResolution`（公開解決結果クラス）
     - `VirtualPathFailureKind` (`enum { emptyPath, traversalEscape, outOfScope, skillsRootNotMounted }`)、`NormalizedVirtualPath`
     - `VfsPathNormalizer`:
       - 保護ディレクトリ／ファイル定数（`protectedSegments = {'.jj', '.git', '.agent_os'}`, `protectedEnvFile = '.env'`, `protectedEnvPrefix = '.env.'`）
       - `static NormalizedVirtualPath normalizeVirtualPath(String rawPath, {required bool allowRoot, required bool skillsMounted})`
       - `static String? findProtectedSegment(Iterable<String> segments)`
       - `static bool patternReferencesProtectedPath(String rawPattern)`
       - `static String stripWindowsExtendedLengthPrefix(String resolvedPath)`（純粋文字列処理 `\\?\UNC\` / `\\?\` 除去）
   - **`lib/src/vfs/vfs_subpath_acl.dart`（`import 'dart:io'` 禁止・純 Dart）**:
     - OS 依存の大文字小文字区別フラグはすべて **`required bool caseInsensitive`** パラメータとして受け取り、`Platform.isWindows` を直接参照しない。
     - `VfsSubpathAcl`:
       - `final List<String>? allowedSubpaths;`
       - `final List<String> readOnlySubpaths;`
       - `final List<String> deniedSubpathPatterns;`
       - `final bool caseInsensitive;`
       - `static List<String> normalizeSubpathList(List<String> rawList, {required String fieldName})`
       - `static List<String> normalizeDeniedPatternList(List<String> rawList, {required String fieldName})`
       - `SyscallError? checkSubpathAllowed(String virtualPath, {required bool requireWrite})`
       - `bool isSubpathReadOnly(String virtualPath)`
       - `String? matchDeniedPattern(String relativeWorkspacePath)`
       - `SyscallResult<VfsSubpathAcl> deriveNarrowedChildAcl({List<String>? childAllowedSubpaths, List<String>? childReadOnlySubpaths, List<String>? childDeniedSubpathPatterns})`（親 ACL の部分集合検証・和集合マージ）
   - **`lib/src/vfs_namespace.dart`（唯一の `import 'dart:io'` 保有ファイル）**:
     - `export 'vfs/vfs_path_normalizer.dart' show VfsPathResolution;` を再エクスポートする。
     - `VfsNamespace` の全公開コンストラクタ・フィールド・メソッド（`virtualRoot`, `skillsVirtualRoot`, `workspaceHostRoot`, `skillsMount`, `allowedSubpaths`, `readOnlySubpaths`, `deniedSubpathPatterns`, `isSkillsMounted`, `isVirtualPathAllowed`, `isVirtualPathWritable`, `isPatternDenied`, `deriveChild`, `resolveVirtualPath`, `resolveSkillVirtualPath`, `toVirtualPath`）を 100% 維持する。
     - コンストラクタで `VfsSubpathAcl(..., caseInsensitive: Platform.isWindows)` を生成し、純粋文字列・ACL 判定は `VfsPathNormalizer` / `VfsSubpathAcl` へ委譲する一方、`Directory`, `File`, `Link`, `FileSystemEntity`, `resolveSymbolicLinksSync`, `Platform.pathSeparator` を使う `_canonicalizeRoot`, `_verifyRealPathBoundary`, `_isInsideRoot` は **`lib/src/vfs_namespace.dart` 内に厳格に留める**。
     - **注意**: `E3-1` の禁止パターン正規表現に抵触しないよう、`vfs/*.dart`, `syscall_contracts.dart`, `syscall_policy_pipeline.dart` 内のコメント・文字列にも禁止語（標準出力識別子や生ファイル生成メソッド断片等）を一切記載しない。

2. **`SyscallGate` の 3 ファイル構成**:
   - **`lib/src/syscall_contracts.dart`（純 Dart）**:
     - `JjAuditInfo`, `JjAuditInfoProvider`, `SyscallContext`, `SyscallRequest`, `SyscallExecutionContext`
     - `SyscallArgValidator`, `SyscallArgsNormalizer`, `SyscallPreconditionChecker`, `SyscallPolicyEvaluator`, `SyscallHandler`, `SyscallResultSummaryBuilder`, `SyscallDefinition`
   - **`lib/src/syscall_policy_pipeline.dart`（純 Dart）**:
     - `SyscallPolicyPipeline`:
       - **協調一時停止待機の共通化**: Stage 0.5（検証前）と Stage 4.5（承認通過後・ハンドラ実行直前）に重複していた `pcb.isStopRequested && pcb.state != ProcessState.terminated` の状態退避・`waitUntilResumedOrTerminated`・キャンセル競合解除・状態復帰ロジックを単一メソッド `Future<SyscallError?> awaitCooperativeSuspendBarrier({required ProcessControlBlock pcb, CancellationToken? cancelToken})` に統一する。
       - **Stage 1〜4 検証・Hook 再検証**: `Future<SyscallPolicyEvaluation> evaluateStages1To4(...)` に Stage 1（未知 syscall → `ENOSYS`、引数検証、引数正規化）、Stage 2（CSpace 権限・クォータ・事前条件）、Stage 3/3.5（`beforeSyscall` Hook 実行、引数書き換え検知時の **Stage 1 & Stage 2 強制再検証**、`txHook` 実行）、Stage 4（`RingPolicy` 判定 + セッション／プロセス `allow_always` キャッシュ照会）を集約する。
       - **承認待機ライフサイクル**: `Future<SyscallApprovalOutcome> awaitUserApproval(...)` に `ApprovalPreview` 構築、`pcb.transitionTo(ProcessState.waitingApproval)`、`ApprovalHandler.requestApproval` 呼び出し、承認キャッシュ登録、および `finally` での `ProcessState` 安全復帰（停止要求中なら `stopped`、終了済みならそのまま、それ以外は直前状態へ復帰）を集約する。
   - **`lib/src/syscall_gate.dart`（純 Dart）**:
     - `export 'syscall_contracts.dart';` を再エクスポートする。
     - `SyscallGate` クラス本体（`registerSyscall`, `hasSyscall`, `registeredSyscallNames`, `addHook`, `addTxHook`, `seqCounter`, `restoreSeqCounter`, `invoke`）を保持し、`SyscallPolicyPipeline` を呼び出した後、Stage 5（ハンドラ実行・未捕捉例外の `EIO: HANDLER_EXCEPTION` 変換）→ Stage 6（`afterSyscall` Hook）→ Stage 7（`IoPayloadCapper` 適用）→ Stage 8（`SecretRedactor` マスクと `finally` での確実な `AuditLogger.logSyscall` 出力）を担う。

#### ③ エラー時・キャンセル時・状態失効時の振る舞い
- **Hook による引数改変時の特権昇格・スコープ逸脱防止（Stage 3 → Stage 1/2 強制再検証）**:
  - `beforeSyscall` Hook が `HookDecision.modifyArgs` を返した場合、`SyscallPolicyPipeline` は書き換え後の引数に対して必ず `validateArgs` → `normalizeArgs` → CSpace `hasRight` → `quota.checkBeforeSyscall` → `checkPreconditions` を再実行し、1 つでも失敗すれば Stage 5 ハンドラへ到達する前に即座に失敗 `SyscallResult` を返す。
- **一時停止・承認待機中のキャンセル／プロセス強制終了安全性**:
  - `awaitCooperativeSuspendBarrier` および `awaitUserApproval` の待機中に `cancelToken` が発火するか `pcb.state == ProcessState.terminated` に遷移した場合、購読リスナを `finally` で確実に解除し、プロセスが既に `terminated` の場合は不正な状態遷移例外を起こさず `ECANCELLED`（`CANCELLED` / `PROCESS_TERMINATED`）を返す。
- **全経路での監査ログ欠落ゼロ保証**:
  - `SyscallGate.invoke` の最外殻 `try / finally` は維持され、Stage 0（終了済み PCB）から Stage 5 例外・キャンセル・拒否に至る全終了経路で必ず 1 件の `SyscallAuditRecord`（`SecretRedactor` 適用済み）が記録される。

#### ④ 公開バレル／`src/` パス／純粋性テスト互換
- `lib/src/vfs_namespace.dart` が `VfsPathResolution` を再エクスポートし、`lib/src/syscall_gate.dart` が `syscall_contracts.dart` の全 12 型を再エクスポートするため、`lib/agent_kernel.dart` および全下流パッケージの import は無変更で動作する。
- `packages/agent_kernel/lib/` 配下の `import 'dart:io'` 保有ファイル数は引き続き `lib/src/vfs_namespace.dart` の **1 ファイルのみ** であり、`E3-1` を厳格に満たす。

#### ⑤ `30_requirement.md` の受入条件を確かめる具体的な確認手順（`E1` / `E3`）
- **`E1`**:
  - `packages/agent_kernel/test/` に `vfs_path_normalizer_test.dart`, `vfs_subpath_acl_test.dart`, `syscall_policy_pipeline_test.dart` を追加し、シンボリックリンク脱出拒否・保護セグメント拒否・Windows 大文字小文字非依存 ACL マッチ・Hook 引数書き換え再検証・Stage 0.5/4.5 協調一時停止とキャンセル復帰を検証する。
  - `mise run analyze` および `dart test packages/agent_kernel` が全件通過することを確認する。
- **`E3`**:
  - `dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart` を実行し、`E3-1`（`vfs_namespace.dart` 以外の `dart:io` import 0 件、禁止 I/O 識別子 0 件）が通過することを確認する。

---

## 4. `packages/agent_domain` カンバンカードモデル・状態機械の責務分割設計（`REQ-03`）

### [D-1906] `board_card.dart`（2,296 行・11 型）の `src/board/` 6 モジュール分割と `BoardStateMachine` ルールパイプライン化

- **対応要求 ID**: `REQ-03`

#### ① 現状課題と対象ファイル
1. **2,296 行の巨大単一ファイルへの責務集中**:
   - `packages/agent_domain/lib/src/board_card.dart`（2,296 行）に、列挙型 4 個（`BoardIntegrationStatus`, `BoardCardState`, `BoardActorType`, `BoardColumnKind`）、`Plan: <planDir> | Kind: <kind>` ヘッダパーサ（`AoDevCardHeader`, `parseAoDevHeader`）、予算値オブジェクト（`CardBudget`）、入力待ちプロンプト＆議論タイムラインモデル（`PendingInputPrompt`, `BoardDiscussionEntry`）、全 46 永続フィールド（フロントマター 43 項目＋Markdown 本文 3 項目）を持つ不変エンティティ `BoardCard`（`_boardCardUnset` sentinel と 20 個の `bool clear* = false` フラグを含む `copyWith`・手書き JSON デシリアライザを含む）、およびカンバン状態機械（`BoardTransitionOutcome`, `BoardStateMachine`）の計 **11 個の公開シンボル** が単一ファイルに詰め込まれている。
2. **対象ファイル**:
   - 新規: `packages/agent_domain/lib/src/board/board_enums.dart`
   - 新規: `packages/agent_domain/lib/src/board/ao_dev_card_header.dart`
   - 新規: `packages/agent_domain/lib/src/board/card_budget.dart`
   - 新規: `packages/agent_domain/lib/src/board/board_discussion_and_prompt.dart`
   - 新規: `packages/agent_domain/lib/src/board/board_card_model.dart`
   - 新規: `packages/agent_domain/lib/src/board/board_state_machine.dart`
   - 更新（純再エクスポートバレル化）: `packages/agent_domain/lib/src/board_card.dart`
   - 連携: `packages/agent_drivers/lib/src/board/board_card_markdown_codec.dart` とのフィールド同期機構は Wave 2 仕様書 `42_spec_wave2_drivers_catalogs_and_splits.md` の **`[D-1912]`** と接続する。

#### ② 変更後のファイル構成・クラス／主要メソッド IF・データフロー

1. **`src/board/` 6 ファイル構成（すべて `dart:io` 非依存・純 Dart）**:

   | ファイルパス | 収録する公開型・関数（計 11 個） | 実コード準拠の保持契約と共通ヘルパ活用 |
   |---|---|---|
   | `lib/src/board/board_enums.dart` | `BoardIntegrationStatus`, `BoardCardState`, `BoardActorType`, `BoardColumnKind` | `package:agent_kernel/agent_kernel.dart` の `tryParseEnumByWire` を活用しつつ、`BoardCardState` 全 10 状態（`backlog`, `ready`, `inProgress`, `review`, `done`, `needsInput`, `blocked`, `conflict`, `paused`, `failed`）および旧 Stage 3 エイリアス（`'todo'` → `BoardCardState.backlog`, `'running'` → `BoardCardState.inProgress`）、`fromStackedTaskState` / `toStackedTaskState` / `toLegacyTaskState`、`BoardIntegrationStatus.isSatisfiedForDependency` を 100% 維持する。 |
   | `lib/src/board/ao_dev_card_header.dart` | `AoDevCardHeader`, `parseAoDevHeader` | `acceptanceCriteria` または `description` 先頭非空行からの `Plan: <planDir> | Kind: <plan\|wp\|acceptance\|replan>` 解析（`AoDevCardHeader.parse`）と相対 POSIX 正規化（`AoDevCardHeader.normalizePlanDir`）を独立モジュール化する。 |
   | `lib/src/board/card_budget.dart` | `CardBudget` | `max*` / `consumed*` / `remaining*`、`validate`（`INVALID_CARD_BUDGET`）、`checkExceeded`（`EDQUOT`）、`isExceeded`、`addUsage`、`copyWith`、および `JsonMapReader` を用いた `fromJson` / `toJson` を保持する。 |
   | `lib/src/board/board_discussion_and_prompt.dart` | `PendingInputPrompt`, `BoardDiscussionEntry` | 全定数（`PendingInputPrompt.reason*` 9 定数、`BoardDiscussionEntry.eventKind*` 15 定数）、`isStepLimitPause`、および既存の `FormatException` 文言（`'PendingInputPrompt.question must be a non-empty string.'`, `'BoardDiscussionEntry requires string ...'` 等）を維持した型安全な `fromJson` / `toJson` を保持する。 |
   | `lib/src/board/board_card_model.dart` | `BoardCard`（および `[D-1912]` が参照する永続キーメタデータ定数） | 全 46 永続フィールド（不変 `cardId`, `createdAtUtc` の 2 項目＋更新可能 44 項目）・全メソッド（`validateCardId` / `validate` / `resolveColumn` / `comparePriority` / `withRecordedImplementer` / `hasImplementer` / `withAppendedDiscussion` / `toStackedTaskNode`）・`copyWith`・`fromJson`・`toJson` を保持。内部で `_resolveNullableField<T>` ヘルパを導入して 20 個の nullable フィールド解決三項演算子を圧縮し、`JsonMapReader` ベースの検証ヘルパで `fromJson` の重複キャストを整理する。 |
   | `lib/src/board/board_state_machine.dart` | `BoardTransitionOutcome`, `BoardStateMachine` | 公開静的メソッド 2 本（`parseStateOrError`, `evaluateTransition`）を維持し、`evaluateTransition` を順序付き遷移ガードルールパイプラインへ構造化する。 |

2. **`BoardCard.copyWith` 内部圧縮と `[D-1912]` 連携メタデータ**:
   - `BoardCard.copyWith`（現行 `board_card.dart` L1185–1250：更新可能 44 フィールドパラメータ＋20 個の `bool clear* = false` フラグ、`_boardCardUnset` sentinel 既定値）の公開名前付き引数シグネチャを 100% 維持しつつ、内部の 20 箇所の nullable フィールド解決ボイラープレートを以下の型付きヘルパに統一する：
     ```dart
     const Object _boardCardUnset = Object();

     T? _resolveNullableField<T>(
       Object? candidate,
       T? current, {
       required bool clear,
     }) {
       if (clear) return null;
       if (identical(candidate, _boardCardUnset)) return current;
       return candidate as T?;
     }
     ```
   - また、Wave 2 `[D-1912]` で `BoardCardMarkdownCodec` が `BoardCard.toJson()` と永続フィールド集合を自動同期できるよう、`BoardCard` 側に派生専用キー定数 `BoardCard.derivedJsonKeys = {'taskId', 'column', 'legacyState'}` および Markdown 本文セクションキー定数 `BoardCard.markdownBodyJsonKeys = {'description', 'acceptanceCriteria', 'discussionLog'}` を公開定数として定義する。

3. **`BoardStateMachine`（公開静的メソッド `parseStateOrError` / `evaluateTransition`）のガードルールパイプライン化**:
   既存の公開静的メソッド 2 本（`parseStateOrError`, `evaluateTransition`）および全 `SyscallError` の `code` / `reason` / `message` / `details` を完全維持したまま、`evaluateTransition` の内部判定を以下の 6 段階直列パイプラインに整理する：
   1. `_guardCardPresenceAndSelfTransition`: `card == null`（`ENOENT: CARD_NOT_FOUND`）および自己遷移 `fromState == toState`（`ECONFLICT: INVALID_BOARD_TRANSITION`）を検査。
   2. `_evaluateDoneTransitionRule`（`toState == BoardCardState.done`）:
      - 遷移元検査：人間は `_humanAllowedDoneSourceStates`（`{review, inProgress, paused, needsInput}`）、Bot / System は `{review}`、または承認後統合エスカレーションからの復帰 `card.isPostApprovalIntegrationEscalation && (actorType == human || actorType == system)` のみを許可し、それ以外は `ECONFLICT: INVALID_BOARD_TRANSITION` を返す。
      - 未解決コンフリクト検査：`card.hasConflicts || card.conflictedFiles.isNotEmpty` の場合は `ECONFLICT: CARD_HAS_CONFLICTS` を返す。
      - 職務分掌（SoD）検査：Bot アクターは独立レビュアであれば `review -> done` を承認可能とし、`card.hasImplementer(botPersonaId)`（当該カードの実装に参加したペルソナによる自己承認）の場合のみ `EPERM: SEGREGATION_OF_DUTIES_VIOLATION`（`recoverable: false`）で拒否する。
      - 更新カード生成：`hasConflicts: false`, `conflictedFiles: const []`, `clearPendingInput: true`, 条件付き `clearDiagnosticReason`（`isAutoReviewDiagnosticReason || isIntegrationDiagnosticReason || isPostApprovalIntegrationEscalation`）および `discussionLog`（`eventKind: 'transition'`）を適用した `BoardTransitionOutcome` を返す。
   3. `_evaluateReviewReworkRule`（`fromState == BoardCardState.review && toState == BoardCardState.inProgress`）:
      - 空コメント拒否：`trimmedComment.isEmpty` の場合は `EINVAL: EMPTY_REWORK_COMMENT` を返す。
      - 差し戻し上限エスカレーション：`nextReworkCount = card.reworkCount + 1` が `nextReworkCount >= card.maxReworks` に達した場合、`BoardCardState.needsInput`（`PendingInputPrompt.reasonMaxReworksExceeded` = `'MAX_REWORKS_EXCEEDED'`, `wasRework: true`, `wasEscalatedToNeedsInput: true`）へ自動昇格させる。未満の場合は `BoardCardState.inProgress`（`wasRework: true`, `clearPendingInput: true`, 自動レビュー `diagnosticReason` クリア）へ遷移させる。
   4. `_guardNonDoneEdgeLegality`: `fromState == BoardCardState.done && actorType == BoardActorType.system && _systemAllowedPostDoneTargets.contains(toState)`（`{conflict, needsInput, blocked}`）または `_allowedNonDoneTransitions[fromState]` 含有を検査し、不許可エッジは `ECONFLICT: INVALID_BOARD_TRANSITION` を返す。
   5. `_evaluateReplanBlockerRule`（`isReplanBlocker && toState == BoardCardState.blocked`）:
      - `nextReplanCount = card.replanCount + 1` が `nextReplanCount >= card.maxReplans` に達した場合、`BoardCardState.needsInput`（`PendingInputPrompt.reasonMaxReplansExceeded` = `'MAX_REPLANS_EXCEEDED'`, `wasEscalatedToNeedsInput: true`）へ自動昇格させる。未満の場合は `replanCount: nextReplanCount`, `clearPendingInput: true` で `BoardCardState.blocked` へ遷移させる。
   6. `_buildGeneralTransitionResult`: `toState == BoardCardState.needsInput` 時は `effectivePendingInput` 設定（`QUOTA_EXCEEDED` 時は `eventKind: 'budget_exceeded'`、それ以外は `'needs_input'`）、非 `needsInput` 時は `clearPendingInput: true` として `discussionLog` を追記する。

#### ③ エラー時・キャンセル時・状態失効時の振る舞い
- **不正カード入力に対する Fail-Closed 検証**:
  - `BoardCard.fromJson` および `validate()` は引き続き `cardId` / `parentTaskId` パターン（`StackedTaskRegistry.validTaskIdPattern` = `^[a-zA-Z0-9_-]{1,48}$` → `INVALID_CARD_ID`）、自己親参照（`STACK_CYCLE_DETECTED`）、空 `title`（`INVALID_CARD_TITLE`）、未知の `state`（`INVALID_CARD_STATE`）、未知の `assignedReasoningEffort`（`INVALID_REASONING_EFFORT`）、不正または自己参照の `dependsOnCardIds`（`INVALID_DEPENDENCY_CARD_ID` / `DEPENDENCY_CYCLE_DETECTED`）、負の上限カウンタ（`INVALID_CARD_LIMITS`）、不正予算（`INVALID_CARD_BUDGET`）に対して既存と同一の `FormatException` を送出する（なお `integrationStatus` は非文字列型を `FormatException` で拒否し、未知文字列は `BoardIntegrationStatus.notIntegrated` へフォールバックする現行契約を維持する）。
- **職務分掌（SoD）と差し戻し／再計画上限ガードの厳格維持**:
  - 実装参加 Bot ペルソナ（`card.hasImplementer(botPersonaId)`）による `review -> done` 自己承認は常に `EPERM: SEGREGATION_OF_DUTIES_VIOLATION`（`recoverable: false`）で拒否され、`reworkCount + 1 >= maxReworks` または `replanCount + 1 >= maxReplans` 到達時は無限ループを防いで決定論的に `BoardCardState.needsInput`（`MAX_REWORKS_EXCEEDED` / `MAX_REPLANS_EXCEEDED`）へ自動昇格する。

#### ④ 公開バレル／`src/` パス／純粋性テスト互換
- `packages/agent_domain/lib/src/board_card.dart` は上記 `src/board/*.dart` 6 ファイルをすべて `export` する純粋バレルとして残置する。
- `packages/agent_domain/lib/agent_domain.dart` の `export 'src/board_card.dart';` はそのまま維持されるため、既存の全パッケージおよびテストからの import は 1 行も壊れない。
- `packages/agent_domain/lib/` 配下の新設 6 ファイルすべてで `import 'dart:io'`・ネットワーク API・標準出力参照は **0 件** であり、`E3-1` に完全準拠する。

#### ⑤ `30_requirement.md` の受入条件を確かめる具体的な確認手順（`E1` / `E3`）
- **`E1`**:
  - `packages/agent_domain/test/` の既存カード・状態機械テストに加え、全 46 永続フィールド指定の `BoardCard.toJson` / `fromJson` ラウンドトリップ、全 20 個の `clear*` フラグ＆`null` sentinel クリア動作、`BoardStateMachine` の実装者 Bot 自己承認 SoD 拒否・独立レビュア Bot 承認許可・差し戻し上限 `needs_input`（`MAX_REWORKS_EXCEEDED`）昇格・再計画上限 `needs_input`（`MAX_REPLANS_EXCEEDED`）昇格・承認後統合エスカレーションからの `done` 復帰の単体テストを実行する。
  - `mise run analyze` および `dart test packages/agent_domain` が exit code `0` で通過することを確認する。
- **`E3`**:
  - `dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart` を実行し、`E3-1`（`agent_domain` 純粋性テスト）が通過することを確認する。

---

## 5. Wave 1 要求トレーサビリティ一覧（`REQ-01` 〜 `REQ-03`）

| 要求 ID | 設計項目 ID | 対象パッケージ | 新規・更新対象ファイル | 検証区分 |
|---|---|---|---|---|
| `REQ-01` | `[D-1901]` | `agent_wire` | `lib/src/acp_protocol_constants.dart`（新規）、`lib/src/wire_config_options.dart`（新規）、`lib/agent_wire.dart`（更新） | `E1`, `E3` (`E3-3`, `E3-4`) |
| `REQ-01` | `[D-1902]` | `agent_wire` | `lib/src/wire_json_params_reader.dart`（新規）、`lib/agent_wire.dart`（更新） | `E1`, `E3` (`E3-3`, `E3-4`) |
| `REQ-02` | `[D-1903]` | `agent_kernel` | `lib/src/quota.dart`（更新） | `E1`, `E3` (`E3-1`) |
| `REQ-02` | `[D-1904]` | `agent_kernel` | `lib/src/memory/{canonical_turns,memory_segments,page_table,context_page_directory_formatter}.dart`（新規）、`lib/src/memory/{page_types,context_pager}.dart`（更新）、`lib/src/context_memory.dart`（更新） | `E1`, `E3` (`E3-1`) |
| `REQ-02` | `[D-1905]` | `agent_kernel` | `lib/src/vfs/{vfs_path_normalizer,vfs_subpath_acl}.dart`（新規・純 Dart）、`lib/src/vfs_namespace.dart`（更新・単一 `dart:io` 境界維持）、`lib/src/{syscall_contracts,syscall_policy_pipeline}.dart`（新規）、`lib/src/syscall_gate.dart`（更新） | `E1`, `E3` (`E3-1`) |
| `REQ-03` | `[D-1906]` | `agent_domain` | `lib/src/board/{board_enums,ao_dev_card_header,card_budget,board_discussion_and_prompt,board_card_model,board_state_machine}.dart`（新規・純 Dart）、`lib/src/board_card.dart`（更新・再エクスポートバレル化） | `E1`, `E3` (`E3-1`) |
