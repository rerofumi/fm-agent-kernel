# 42. 分割仕様書 — プロファイル・境界検査・AOT ビルド・As-Built 文書同期（`REQ-05`〜`REQ-08`）

- **親仕様書**: [40_specification.md](./40_specification.md)
- **対象要求**: `REQ-05`, `REQ-06`, `REQ-07`, `REQ-08`
- **設計項目 ID**: `D-2512`〜`D-2515`
- **基準ソース版**: Git `HEAD` `63c66d6`

---

## 1. 3 段階プロファイルと構成マトリクス（`REQ-05`）

D-2512: `ServiceProfile` 3 段階定義（利用者合意 `B-1` 案 2）と CLI / `context inspect` / 構成マトリクス
- **配置**:
  - `packages/agent_acp/lib/src/server/service_profile_resolver.dart`
  - `packages/agent_acp/bin/agent_os_daemon.dart`（`ServiceProfileResolver` 共通利用済みのためフラグ追加不要、`--help` に `growth` が自動反映）
  - `packages/agent_acp/lib/src/cli/context_inspect_subcommand.dart`
- **`ServiceProfile` 確定値（利用者合意 `B-1` 案 2 厳守）**:
  ```dart
  enum ServiceProfile {
    full('full', <String>{'kanban', 'shared_board', 'observer', 'growth'}),
    coding('coding', <String>{'kanban', 'shared_board', 'observer'}),
    core('core', <String>{});
    ...
  }

  const Set<String> kKnownBuiltinServiceIds = <String>{
    'kanban',
    'shared_board',
    'observer',
    'growth',
  };
  ```
- **解決規則・優先順位（既存契約を全 4 サービスへ一貫適用）**:
  - `--enable-service <id>` / `--disable-service <id>` / `--no-kanban` は左から右への**厳密後勝ち**。
  - `ResolvedServiceProfile.enabledServiceIds` は昇順ソート（例：`full` → `['growth', 'kanban', 'observer', 'shared_board']`、`coding` → `['kanban', 'observer', 'shared_board']`、`core` → `[]`）。
  - 未知 `--profile`・未知サービス ID・空値・値欠落は `FormatException` → `agent_os_daemon` / `acp_cli_client context inspect` ともに **`exitCode = 64`**。
  - `AcpServerConfig` 優先順位：`services != null` ＞ `enabledServiceIds != null`（＋ `enableKanban: false` による `'kanban'` 除外）＞ 既定（4 ビルトイン＋`extraServices`）。
  - `--help` テキストの更新：`ServiceProfileResolver.addProfileFlags` の `help` 文字列が `kKnownBuiltinServiceIds` を展開しているため、`--enable-service` / `--disable-service` に `'growth'` が自動表示される。`--profile` の help にも `full (all 4) | coding (kanban+shared_board+observer, no growth) | core (none)` を明記する。
- **`packages/agent_acp/lib/src/cli/context_inspect_subcommand.dart` 更新**:
  - `services` リスト構築部に `if (resolvedServices.enabledServiceIds.contains('growth')) GrowthSystemService(),` を追加する（`package:agent_growth/agent_growth.dart` を `show GrowthSystemService` で import）。
  - `GrowthSystemService` は `commands: const []`（`hidden`）のため、`--profile full` における `mountedServices` の `'growth'` エントリは `estimatedToolSchemaTokens == 0`, `estimatedServiceIndexTokens == 0`, `estimatedSegment0Tokens == 0` となり、`--profile full` と `--profile coding` で **Segment 0 合計推定トークンが完全一致（増分 `0`）** になる。
- **既存テスト追従＆構成マトリクス拡張**:
  - `packages/agent_acp/test/service_profile_resolver_test.dart`:
    - 既定・`--profile full` 期待値 → `['growth', 'kanban', 'observer', 'shared_board']`
    - `--profile coding` 期待値 → **`['kanban', 'observer', 'shared_board']`**（`B-1` 案 2 追従）
    - `--profile core` 期待値 → `[]`
    - `--profile full --disable-service growth` → `['kanban', 'observer', 'shared_board']`
    - `--profile core --enable-service growth` → `['growth']`
    - `--enable-service growth --disable-service growth` 後勝ち検証を追加。
  - `packages/agent_acp/test/four_config_matrix_test.dart`:
    - 既存 4 構成に `coding` および `core + growth` を含む構成マトリクスへ拡張：
      1. `core` (`--profile core`): `mounted = []`, 成長 5 RPC `-32601`, `skills_list` 成功, 裏側 LLM 0 回
      2. `coding` (`--profile coding`): `mounted = ['kanban', 'observer', 'shared_board']`, カンバン／共有ボード／Observer RPC 成功, 成長 5 RPC `-32601`, 裏側 LLM 0 回
      3. `full` (`--profile full`): `mounted = ['growth', 'kanban', 'observer', 'shared_board']`, 60 RPC 全登録・成長 5 RPC 成功・Segment 0 ツール集合は `coding` と完全同一
      4. `full --disable-service growth`: `coding` と同一（成長 5 RPC `-32601`・裏側 LLM 0 回）
      5. `core --enable-service growth`: `mounted = ['growth']`, 成長 5 RPC 成功, カンバン／共有ボード／Observer RPC `-32601`, Direct Tools 0 件
      6. `core --enable-service kanban` および `--no-kanban` 互換ケース（`['growth', 'observer', 'shared_board']`）も継続検証。
  - `packages/agent_acp/test/context_inspect_tokens_test.dart`:
    - `full` の `mountedServices` 件数を `4`（`['growth', 'kanban', 'observer', 'shared_board']`）へ更新し、`'growth'` の `estimatedToolSchemaTokens == 0`, `estimatedServiceIndexTokens == 0`, `estimatedSegment0Tokens == 0` および `full` vs `coding` の Segment 0 トークン完全一致を検証する。
  - `packages/agent_acp/test/observer_integration_test.dart`:
    - L364 の `--profile full --disable-service observer` の期待値 `resolved.enabledServiceIds` を `['growth', 'kanban', 'shared_board']` へ追従する。
  - `packages/agent_acp/test/no_kanban_mount_and_mock_service_test.dart`:
    - L470 の `enableKanban: false` 既定マウント期待値 `expectedServiceIds`（マウント順）を `['shared_board', 'observer', 'growth']` へ追従する。

---

## 2. Ring 0 不変・45 syscall 固定・`E3-1`〜`E3-7` 11 パッケージ拡張（`REQ-06`）

D-2513: Ring 0 無変更・45 syscall 不変・`stage3_architecture_and_purity_test.dart` 拡張仕様
- **不変条件**:
  - `git diff 63c66d6 -- packages/agent_kernel/` が完全に空であること（**0 行**）。
  - `SyscallCatalog.coreEntries.length == 45` かつ `kAcpSyscallCatalog.length == 44` が、0 サービス／単体／全 4 サービスマウントのいずれでも不変であること。
- **`packages/agent_acp/test/stage3_architecture_and_purity_test.dart` の具体的な更新箇所**:
  1. **`E3-1`（11 パッケージ化＆`wire`/`kernel`/`domain` 純粋性）**:
     - ルート `pubspec.yaml` の必須パッケージ配列に `'packages/agent_growth'` を追加（計 11 パッケージ）。
     - `agent_wire` / `agent_kernel` / `agent_domain` の禁止依存リストに `'agent_growth:'` を追加し、`commonForbiddenPatterns` に `RegExp(r"import\s+'package:agent_growth/")` を追加。
  2. **`E3-3`（`stdout` NDJSON 純粋性）**:
     - `engineDirs` 配列に `Directory(p.join(repoRoot, 'packages', 'agent_growth', 'lib'))`（および漏れていた `agent_shared_board/lib` があれば併せて確認）を追加し、`packages/agent_growth/lib/` 内の直接 `stdout` 書込が 0 件であることを強制する。
  3. **`E3-4`（`agent_workbench` Pure-Wire 隔離）**:
     - `workbenchPubspec` の禁止依存リストおよび推移的 import 検査（`uri.startsWith('package:agent_growth')`）に `agent_growth` を追加する。
  4. **`E3-6`（コア 5＋Workbench の全 4 Ring 1 非依存＆成長シンボルゼロ＆4 Ring 1 相互 import 0 件）**:
     - `ring1Packages`: `['agent_kanban', 'agent_shared_board', 'agent_observer', 'agent_growth']`（4 パッケージ）。
     - **Check 1**: `ring1PubspecRe` を `RegExp(r'\b(agent_kanban|agent_shared_board|agent_observer|agent_growth)\s*:')` に拡張し、コア 5＋`agent_workbench` の `pubspec.yaml` を検査。
     - **Check 2**: レガシーディレクトリ不在検査に `'growth'` を追加（`agent_domain`, `agent_drivers`, `agent_runtime` の `lib/src/{board,shared_board,growth}` がすべて不在であること）。
     - **Check 3**: コア 5 パッケージのコメント除去済みソースに対して以下を追加禁止する：
       - `import`: `package:(agent_kanban|agent_shared_board|agent_observer|agent_growth)\b`
       - `growth-domain/runtime`:
         ```dart
         RegExp(
           r'\b(GrowthSystemService|GrowthCoordinator|GrowthRpcHandlers|GrowthStatusInspector|GrowthEvent|GrowthTimelineEntry|GrowthTimelineSnapshot|GrowthRevertDriver|GrowthRevertResult|SharedSkillPromoter|SkillTelemetryUpdater|SkillMaturityEvaluator|SkillMutationDriver|SkillMutationValidator|SkillMemoryOps|RetrospectiveRunner|RetrospectiveJobExecutor|RetrospectiveRunResult|RetroVcsIntegrator|RetroJobRecoveryService|RetroWorkspaceNaming|TrajectoryDistiller|DistilledTrajectory|TrajectoryDistillInput|DistilledActivatedSkill|BackgroundJobScheduler|BackgroundJobKind|GrowthPrompts)\b',
         )
         ```
       - `growth-old-methods`: `RegExp(r'\b(retroWorkspaceName|retroWorkspaceRoot|retrospectiveInstruction)\b')`
       - `growth-wire`（全コア 5 禁止）: `ws-retro-`, `svc:growth`, `cap_svc_growth`
       - `growth-rpc-wire`（`agent_wire` 以外のコア 4 パッケージ禁止：`agent_wire` の正当な `AcpMethods.*` / `AcpNotifications.growthEvent` 定数定義のみ許可）:
         ```dart
         RegExp(r'''['"](_fm_agent_os/(reflect|growth_status|growth_timeline|growth_revert|skill_promote_shared|growth_event))['"]''')
         ```
       - **安全確認（自己衝突ゼロ）**: `agent_kernel`（差分 0 行）内の `CapRight.skillGrow`、`agent_domain` の `SessionRunPhase.retrospective`、`agent_drivers`/`agent_runtime` の `pendingGrowthNotices`・`applyLiveLearnedSkill`・`DerivedSessionKind.retrospective`・`TurnSyscallActivity`・`TrajectoryAccumulator`・`TrajectoryCollectorHook`・`TrajectoryFrictionEvent` は正当なコア基盤であり、上記正規表現に一切誤爆しない。
     - **Check 4**: 4 Ring 1 パッケージ（`agent_kanban`, `agent_shared_board`, `agent_observer`, `agent_growth`）間の `pubspec.yaml` 依存および `lib/` 配下 `package:` import が **全 12 組（4×3）で 0 件**であることを自動検証する。
  5. **`E3-7`（Manifest 契約＆JSON ラウンドトリップ検査）**:
     - `GrowthSystemService` を `verifyManifestContract(growthService.manifest)` へ追加。
     - `growthService.manifest` に対して以下を明示アサートする：
       - `serviceId == 'growth'`
       - `commands` が空（`direct == 0`, `discoverable == 0`, `hidden == 0`）
       - `ownedWorkspacePrefixes` が `{'ws-retro-'}` を含む
       - `rpcMethods` が 5 RPC を含み JSON ラウンドトリップ可能
       - `rpcNotifications` が `{'_fm_agent_os/growth_event'}` を含み JSON ラウンドトリップ可能
       - `ServiceRegistry` に 4 サービス＋テストサービスを同時マウントして衝突 0 件、`sys_service_list` に `'growth'` が露出しないこと（LLM 非公開）。

---

## 3. ワークスペース設定・Windows 3 AOT ビルド・クリーン `PATH` 観測（`REQ-07`）

D-2514: `pubspec.yaml`・`mise.toml` 11 パッケージ対応と AOT 3 `.exe` 検証
- **ルート `pubspec.yaml`**:
  - `workspace:` リストへ `- packages/agent_growth` を追加（計 11 パッケージ）。
- **`mise.toml`**:
  - `pub:get` / `analyze` / `test` の `description` を `11-package` / `all 11 workspace packages` へ更新。
  - `build:daemon` の `sources` 配列へ `"packages/agent_growth/**/*.dart"` を追加。
  - `build:cli` の `sources` 配列へ `"packages/agent_growth/**/*.dart"` を追加（`context inspect` が `GrowthSystemService` を参照するため必須）。
  - `build:kanban` の `sources` は変更不要（`agent_workbench` は Pure-Wire で `agent_growth` 非依存）。
  - `test` タスクの `run` コマンドへ `packages/agent_growth/test` を追加（全 11 パッケージのテストを一括実行）。
- **SDK 除外クリーン `PATH` 観測（`stage3_architecture_and_purity_test.dart` の E1 グループ拡張＋実観測）**:
  - `build/agent_os_daemon.exe --help` および `build/acp_cli_client.exe context inspect --help` が `growth` と `coding` を含むヘルプを返し終了コード `0`。
  - `build/agent_os_daemon.exe --disable-service growth`（および `--profile coding`）で NDJSON 純粋性を維持したまま、`_fm_agent_os/growth_status` / `_fm_agent_os/reflect` 等が `-32601`、`_fm_agent_os/skills_list` が正常応答。
  - `build/acp_cli_client.exe context inspect --bot-home <tmp> --model local-ollama/test-model --profile full --json` が HTTP ゼロで実行完了し、`mountedServices` の `growth` が `estimatedSegment0Tokens == 0` であること。
  - `build/acp_kanban_app.exe` が `KANBAN_READY` で起動往復完了すること。

---

## 4. As-Built 現行文書同期（`REQ-08`）

D-2515: As-Built 現行文書同期仕様
Step 4 実装・受入の確定内容（As-Built）に合わせて、以下の現行文書を矛盾なく同期更新する（検討中の未採用案やプラン履歴は書かず確定仕様のみ記載）：

| 文書パス | 必須更新内容 |
| :--- | :--- |
| `docs/service_architect.md` | 冒頭 Living Document ステータスを Step 1〜4 完了（As-Built、11 パッケージ構成・コア 45 syscall 不変・AcpServer 60 RPC）へ更新。§2 Mermaid 図とルールへ `agent_growth` 追加（4 Ring 1 相互 import 0 件）。§3 Plane 3/4 に `kernel.session.*` / `kanban.learning_confirmed` と汎用 `BackgroundJobEngine` / `ScopedBackgroundJobPort` 記載。§4.2 `ServiceHostRuntime` を `backgroundJobs` へ更新。§7.1 プロファイル既定値を `core = {}`, `coding = {kanban, shared_board, observer}`, `full = {kanban, shared_board, observer, growth}` へ更新。§8 カタログと §9 ロードマップの `growth` を Step 4 実装済みに更新（Step 5+ は候補として区別）。 |
| `docs/architect.md` | パッケージ構成表（10→11 パッケージ、`packages/agent_growth` 追加）、汎用バックグラウンドジョブ実行ポート、`SystemEventBus` による `kanban` ⇄ `growth` 疎結合、コア 45 syscall 不変・Ring 0 差分 0 行を反映。 |
| `docs/ref_kernel.md` | コア 45 syscall 固定、AcpServer フル構成 60 RPC（成長 5 RPC は Ring 1 `growth` 登録・`_fm_agent_os/skills_list` はコア常設）、`_fm_agent_os/status` の `backgroundJobs` / `mountedServices` / `serviceStatus.growth`、永続ジョブ `schemaVersion: 2`（`v1` 後方互換）を反映。 |
| `docs/ref_cli.md` | `--profile <full\|coding\|core>` の確定サービス集合（`coding = {kanban, shared_board, observer}`, `full = {kanban, shared_board, observer, growth}`, `core = {}`）、`--enable-service growth` / `--disable-service growth`、`context inspect` の 4 サービス表示（`growth` ~0 tok）、非マウント時 `/growth`・`/reflect` の `-32601` 挙動を反映。 |
| `docs/ref_app.md` | Web Workbench（Pure-Wire・`agent_wire` のみ依存）の成長 API ルート互換と、`growth` 非マウント時の `/api/state` 安全動作（`getGrowthTimeline` `-32601` フォールバック）を反映。 |

---

## 5. 失敗時および状態失効後の振る舞い（`REQ-05`〜`REQ-08`）

| 異常・失効ケース | 仕様上の振る舞い |
| :--- | :--- |
| 未知の `--profile` または未知の `--enable-service` / `--disable-service` ID | `ServiceProfileResolver.resolveFromArgs` が `FormatException` を送出し、`agent_os_daemon` / `acp_cli_client context inspect` ともに **`exitCode = 64`** で即座に終了（デーモン起動・セッション生成なし）。 |
| 同一コマンドラインに `--enable-service growth --disable-service growth` 等を混在指定 | 左から右への決定論的後勝ちルールに従い最終指定が勝つ（曖昧エラーにしない）。 |
| 誤ってコア 5 パッケージへ `agent_growth` import や成長シンボルを混入、または Ring 1 間で相互 import | `stage3_architecture_and_purity_test.dart` の `E3-1` / `E3-6` が違反ファイル・パターンを列挙して即座に fail する。 |
| `packages/agent_kernel/` への意図しない編集 | `git diff 63c66d6 -- packages/agent_kernel/` で即時検出し、受け入れ不可とする。 |
| `mise.toml` の `sources` に `agent_growth` を入れ忘れた場合 | キャッシュにより古い `.exe` が残るリスクがあるため、`build:daemon` / `build:cli` の双方に `packages/agent_growth/**/*.dart` を必須記載する。 |

---

## 6. `REQ-05`〜`REQ-08` の具体的な確認手順

| 対象 REQ | 確認コマンド / 箇所 | 観測すべき期待結果 | 証跡区分 |
| :--- | :--- | :--- | :---: |
| `REQ-05` | `dart test packages/agent_acp/test/service_profile_resolver_test.dart packages/agent_acp/test/four_config_matrix_test.dart packages/agent_acp/test/context_inspect_tokens_test.dart packages/agent_acp/test/observer_integration_test.dart packages/agent_acp/test/no_kanban_mount_and_mock_service_test.dart` | `core` (`[]`), `coding` (`['kanban', 'observer', 'shared_board']`), `full` (`['growth', 'kanban', 'observer', 'shared_board']`), `--disable-service growth`, `--profile core --enable-service growth`, 未知 ID `exitCode = 64`, `AcpServerConfig.services` 優先順位、`--disable-service observer` / `enableKanban: false` 追従、および `growth` の Segment 0 増分 `0` が全件 pass。 | `E1` |
| `REQ-05` | ビルド済み `agent_os_daemon.exe` / `acp_cli_client.exe` 起動観測 | `--profile core/coding/full` および `--disable-service growth` で `mountedServices` と成長 RPC の許可／`-32601` 拒否が一致すること。 | `E2` |
| `REQ-06` | `git diff 63c66d6 -- packages/agent_kernel/` および `dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart` | `git diff` 出力が空（0 行）、`SyscallCatalog.coreEntries.length == 45`（`kAcpSyscallCatalog.length == 44`）、`E3-1`（11 pkg）・`E3-3`・`E3-4`・`E3-6`（コア 5＋Workbench の 4 Ring 1 非依存＋成長禁止パターン 0 件＋4 Ring 1 相互 import 0 件）・`E3-7`（`GrowthSystemService` Manifest 契約）が全件 pass。 | `E1`, `E3` |
| `REQ-07` | `mise run build` および `mise run check` | 3 `.exe`（`build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`）生成成功、`web:check` 合格、全 11 パッケージ `dart analyze` エラー・警告 0 件、全 11 パッケージ `dart test` 全件合格。 | `E1` |
| `REQ-07` | SDK 除外クリーン `PATH`（`dart`/`mise` 除外）での 3 `.exe` 実観測 | 3 `.exe` の `--help`（`growth` 表記含む）、`agent_os_daemon.exe` の `stdout` 100% NDJSON 純粋性、`--disable-service growth` 時の成長 RPC `-32601`、`acp_cli_client.exe context inspect` ゼロ HTTP（`growth` Segment 0 増分 0）、`acp_kanban_app.exe` の `KANBAN_READY` 起動往復がすべて合格。 | `E1`, `E2` |
| `REQ-08` | `docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md` の内容突合 | 11 パッケージ構成・コア固定 45 syscall・AcpServer 60 RPC・`packages/agent_growth`・汎用 Job Port・`SystemEventBus` 疎結合・確定プロファイル（`core`/`coding`/`full`）・Step 1〜4 完了状態が実装コード・CLI 出力・テスト結果と矛盾なく一致すること。 | `E3` |
