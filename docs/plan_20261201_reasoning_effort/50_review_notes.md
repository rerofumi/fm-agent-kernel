# 50_review_notes.md — 計画レビュー所見（`plan_20261201_reasoning_effort`）

関連文書:
- 進捗正本: [90_status.md](./90_status.md)
- 要望・背景: [10_claim.md](./10_claim.md)
- 利用場面・代表操作・範囲: [20_app_requirement.md](./20_app_requirement.md)
- 要求・受け入れ条件（正本）: [30_requirement.md](./30_requirement.md)
- 全体仕様・横断優先順位契約: [40_specification.md](./40_specification.md)
- 分割詳細仕様: [42_spec_kernel_and_drivers.md](./42_spec_kernel_and_drivers.md), [42_spec_runtime_and_acp.md](./42_spec_runtime_and_acp.md)
- 作業パッケージ: [41_work_packages.md](./41_work_packages.md)
- 技術一次資料: [llm_reasoning_effort.md](../cheatsheet/llm_reasoning_effort.md)

---

## 1. レビュー対象・ゴール・判定サマリ

- **レビュー実施日**: 初回 `2026-12-01`（`PT-05`） / 差分再レビュー `2026-12-01`（`PT-07`）
- **対象計画版 / 基準ソース版**: 初回計画 `r1`（`PT-06a`・`PT-06b` 改訂反映後） / `main` bookmark（Git commit `829905128290ecfa0130e11988d5291d60b60576` / Jujutsu change `nnsyklypqxuz`、直上空チェンジ `xrsnkvtk` `ffb80574`、作業チェンジ `ynquplrl`）
- **レビュー対象文書**: `10_claim.md`, `20_app_requirement.md`, `30_requirement.md`, `40_specification.md`, `42_spec_kernel_and_drivers.md`, `42_spec_runtime_and_acp.md`, `41_work_packages.md`, `90_status.md`（および `docs/cheatsheet/llm_reasoning_effort.md` 参照）
- **今回の確認ゴール（一文）**: `PT-06a`・`PT-06b` で改訂された計画一式（`REQ-01`〜`REQ-07`, `D-1001`〜`D-1012`, `WP-1`〜`WP-6`）において初回所見 `RV-001`〜`RV-009` が矛盾・副作用・漏れなく解消され、最終管理文書整備を経て `ready` を確定し `implement` 工程へ引き渡せる状態かを根拠付きで判定する。
- **指摘対応方針**: 初回レビューで検出した `Must-fix` 5 件（`RV-001`〜`RV-005`）に加え、利用者指示（「そのままレビュー結果を修正してください」）に基づき任意改善 `Suggest` 4 件（`RV-006`〜`RV-009`：いずれも既存要求の範囲変更・SLO 新設を伴わない品質・整合改善）も併せて計画文書へ反映し、独立差分再レビュー（`PT-07`）を実施した。

### 指摘件数サマリ（初回 PT-05 → 差分再レビュー PT-07 後）

| レベル | 初回件数 (`PT-05`) | 再レビュー後残件 (`PT-07`) | 概要・解消状況 |
| :--- | :---: | :---: | :--- |
| `Critical` | 0 | **0** | 該当なし（新規 0 件） |
| `Must-fix` | 5 | **0**（技術仕様・WP 残件 0 / `RV-001` 残余は `ready` 最終整備条件） | `RV-002`〜`RV-005` は `40`・`42_*`・`41` で完全解消を確認。`RV-001` のうち `90_status.md` 状態語彙・基準 commit 記述と `50_review_notes.md` は解消済み、残りの `60_review_packet.md`, `env_manifest.md`, `docs/plan_index.md` は plan leader の `ready` 完了手続きとして開始条件化（§5 参照）。 |
| `Suggest` | 4 | **0**（全 4 件仕様・WP 反映済み） | 利用者指示に基づき `RV-006`〜`RV-009` 全 4 件が `40`・`42_*`・`41` へ副作用なく反映されたことを確認（新規 `Suggest` 0 件）。 |

---

## 2. 観点別確認結果

| 観点 | 確認結果 | 根拠・独立照合メモ |
| :--- | :--- | :--- |
| **目的・利用者合意（`B-01`〜`B-04`）と `30`/`40`/`42`/`41` の対応** | **整合** | 未指定時ペイロード完全不変（`B-01`）、モデル／プロバイダ切替時の抽象値保持＋送信時最近傍シフト（`B-02`）、Gemini 2.5 系非対象（`B-03`）、最小段階 `off` と Ollama `think: false` 送信および boolean-only モデルのサイレント思考オフ回避（`B-04`）が全仕様へ反映されている。合意にない性能 SLO・カバレッジ数値目標の新設もない。 |
| **ID 一意性と REQ ↔ 設計 ID ↔ WP 対応** | **整合** | `REQ-01`〜`REQ-07`、`D-1001`〜`D-1012`、`WP-1`〜`WP-6` はすべて一意であり、`30`・`40` §2・`41` §2・`90` の対応表に漏れはない（`90_status.md` の状態列語彙のみ `RV-001` で修正要）。 |
| **現行実コード・純粋性境界（`E3-1`〜`E3-5`）との独立照合** | **一部不整合（`RV-002`, `RV-003`, `RV-005`）** | `stage3_architecture_and_purity_test.dart`・`actor_session_manager.dart`・`acp_server.dart`・`kernel_bootstrap.dart`・`board_coordinator.dart`・`kanban_acp_bridge.dart`・`kanban_ui_script.dart`・全 7 ドライバを実コード突合。`42_spec_runtime_and_acp.md` §6 の `agent_kernel` import 指示が `E3-4` に抵触（`RV-002`）、`_cloneConfigWithHooks` / `_customizeBootstrapConfig` 漏れで `--reasoning-effort` が消失（`RV-003`）、`_onSetConfigOption` 無条件保存と `_onStackUpdate` 逐次代入が Mode A 純度・副作用 0 境界に抵触（`RV-005`）。 |
| **代表シナリオ（`S-01`〜`S-06`）・独立反例・状態失効境界** | **一部不整合（`RV-004`, `RV-006`, `RV-007`）** | 独立反例として、(a) `needs_input` でサスペンドされたカードの回答再開（`session.isSuspended == true` 分岐の `actorManager.resumeSession`）および (b) Mode A でのカード `[Start Card]`/`[Run]` 実行で `assignedReasoningEffort` が欠落する経路（`RV-004`）を検出。また UI で `"default"` 選択直後に下位継承値へ巻き戻る問題（`RV-006`）と OpenRouter 経由 `openai/o3` 等への `"none"` 送出 400（`RV-007`）を確認。 |
| **WP 分割・並列編集境界・AOT ビルド順序** | **整合（表記同期 `RV-002`, `RV-008`）** | `WP-1 → WP-2 → WP-3 → (WP-4 // WP-5) → WP-6` の DAG、`WP-4` と `WP-5` のファイル重複 0、および `WP-6` で `agent_acp` 全テスト前に 3 `.exe` を `dart compile exe` で生成する必須順序（`stage3_architecture_and_purity_test.dart` 制約）は実コードと完全整合。 |
| **確認可能性・検証計画** | **整合** | `REQ-01`〜`REQ-07` に `E1` / `E2` / `E3` の具体的確認手順があり、クラウド実機ライブ疎通の対象外扱いも `30_requirement.md` §2 と一致している。 |

---

## 3. 指摘一覧（`RV-001` 〜 `RV-009`）

### `RV-001` [`Must-fix`] Full 区分必須成果物の未作成と `90_status.md` 状態語彙の不整合

```text
所見ID: RV-001
分類 / 対象版 / 対象箇所: Must-fix / r1 / 90_status.md, docs/plan_index.md, 50_review_notes.md, 60_review_packet.md, env_manifest.md
Evidence class / Evidence: E4 /
  - docs/plan_20261201_reasoning_effort/90_status.md:"| REQ-01 | 共通 `ReasoningEffort` 契約"
  - docs/plan_index.md:"# プラン索引（Plan Index）"
未実施・未解決:
  1. Full 区分の `ready` 必須文書である `50_review_notes.md`, `60_review_packet.md`, `env_manifest.md` が未作成であり、`docs/plan_index.md` にも本プラン行が未追加。
  2. `90_status.md` の「REQ の実装・受け入れ」表において `状態: 計画中`, `Implementer state: not_started`, `Acceptance: pending` と独自語彙が使われており、FM 共通プロンプトの固定語彙（`状態`: `今回実装`, `Implementer state`: `todo`, `Acceptance`: `unverified`）に違反している。
  3. 基準ソース版の記載で、実際には `nnsyklyp`（commit `829905128290ecfa0130e11988d5291d60b60576`）→ 空チェンジ `xrsnkvtk`（`ffb80574`）→ 作業チェンジ `ynquplrl` の親子関係となっている。
次の作業への影響:
  このままでは FM プロセスの `ready` ゲート条件を満たせず、`implement` 工程での状態遷移・同一性照合に齟齬が生じる。
対応候補 / 解消を確認する方法:
  - 仕様改訂・差分再レビュー完了後に plan leader が `60_review_packet.md`, `env_manifest.md` を作成し、`docs/plan_index.md` と `90_status.md`（固定語彙 `今回実装` / `todo` / `unverified` および正確な基準 commit 記述）を更新する。
```

---

### `RV-002` [`Must-fix`] `[D-1012]` `KanbanCliRunner` の `agent_kernel` import 指示が `E3-4` に違反

```text
所見ID: RV-002
分類 / 対象版 / 対象箇所: Must-fix / r1 / 42_spec_runtime_and_acp.md §6 (D-1012), 41_work_packages.md WP-5・§5.3
Evidence class / Evidence: E3 /
  - docs/plan_20261201_reasoning_effort/42_spec_runtime_and_acp.md:"`agent_kernel` 純粋パーサのみ利用し `E3-4` 維持"
  - packages/agent_acp/test/stage3_architecture_and_purity_test.dart:"if (uri.startsWith('package:agent_kernel') ||"
未実施・未解決:
  `stage3_architecture_and_purity_test.dart` の `E3-4` 検査は `bin/acp_kanban_app.dart` および `lib/src/kanban/*` の推移 import グラフに `package:agent_kernel` が含まれることを明示禁止している。`41_work_packages.md` WP-5 で検出済みの通り、`42_spec_runtime_and_acp.md` §6 の記述が `E3-4` と矛盾している。
次の作業への影響:
  `42_spec_runtime_and_acp.md` §6 の文言どおり実装すると `REQ-06` / `REQ-07` の `E3-4` 純粋性テストが確実に失敗する。
対応候補 / 解消を確認する方法:
  - `42_spec_runtime_and_acp.md` §6 (`[D-1012]`) を `packages/agent_acp/lib/src/wire/wire_reasoning_effort.dart`（Dart 標準ライブラリのみ・`E3-3` 検査対象のため `stdout` 参照 0・`[D-1002]` と同一トークン集合を検証）の利用へ改訂し、`41_work_packages.md` WP-5・§5.3 の未決注記を解消済みに更新する。
```

---

### `RV-003` [`Must-fix`] `KernelBootstrapConfig` 手動再構築経路の記載漏れによる `--reasoning-effort`（`cliExplicit`）消失

```text
所見ID: RV-003
分類 / 対象版 / 対象箇所: Must-fix / r1 / 42_spec_runtime_and_acp.md §1.2 (D-1007)・§4.1 (D-1010)
Evidence class / Evidence: E3 /
  - docs/plan_20261201_reasoning_effort/42_spec_runtime_and_acp.md:"`KernelBootstrapConfig` に `final String? startupReasoningEffort` と `copyWith` 対応を追加。"
  - packages/agent_runtime/lib/src/actor_session_manager.dart:"static KernelBootstrapConfig _cloneConfigWithHooks("
  - packages/agent_acp/lib/src/acp_server.dart:"KernelBootstrapConfig _customizeBootstrapConfig({"
  - packages/agent_runtime/lib/src/kernel_bootstrap.dart:"consultConfigCustomizer: (baseConsult) => KernelBootstrapConfig("
未実施・未解決:
  1. `ActorSessionManager` は新規生成（`openOrRestoreSession`）と復元（`_materializeFromSnapshot`）の双方で末尾に `_cloneConfigWithHooks` を呼び、全フィールドを手動列挙で再構築している。また `AcpServer._customizeBootstrapConfig` も手動コンストラクタ呼び出しである。`copyWith` のみ更新してこの 2 箇所を漏らすと、`agent_os_daemon --reasoning-effort` で渡した `startupReasoningEffort` が全セッションで `null` に消失し、`REQ-03` / `REQ-05` を満たせない。
  2. `KernelBootstrap.create` 内の `consultConfigCustomizer`（`sys_ask_persona` 用）は `startupModel` をコピーしているが、`40_specification.md` §3.1(C) では `sys_ask_persona` は `startupReasoningEffort` を引き継がず相談先ペルソナ定義を適用する契約であるため、意図的に非転送とすることを明記する必要がある。
次の作業への影響:
  `WP-3` / `WP-4` 実装時に CLI `--reasoning-effort` が ACP セッションへ効かない重大バグを招く。
対応候補 / 解消を確認する方法:
  - `42_spec_runtime_and_acp.md` §1.2 に `ActorSessionManager._cloneConfigWithHooks`（`startupReasoningEffort: c.startupReasoningEffort`）および `KernelBootstrap.create` 内 `consultConfigCustomizer`（`startupReasoningEffort` 非転送）を明記し、§4.1 に `AcpServer._customizeBootstrapConfig`（`startupReasoningEffort: config.startupReasoningEffort ?? base.startupReasoningEffort`）を明記する。
```

---

### `RV-004` [`Must-fix`] Kanban カード `needs_input` 再開（`isSuspended` 分岐）および Mode A カード実行での `assignedReasoningEffort` 伝搬漏れ

```text
所見ID: RV-004
分類 / 対象版 / 対象箇所: Must-fix / r1 / 42_spec_runtime_and_acp.md §1.2・§3 (D-1009)・§4.2 (D-1010)・§6 (D-1012), 41_work_packages.md WP-3・WP-4・WP-5
Evidence class / Evidence: E3 /
  - docs/plan_20261201_reasoning_effort/42_spec_runtime_and_acp.md:"実行経路（`_executeCardImplementation` `L2076`、`_executeResumeAfterAnswer` `L2195`、`_executeCardReview` `L2496`）"
  - packages/agent_runtime/lib/src/board_coordinator.dart:"if (session.isSuspended) {"
  - packages/agent_runtime/lib/src/actor_session_manager.dart:"Future<SyscallResult<ActorTurnExecutionResult>> resumeSession({"
  - packages/agent_acp/lib/src/acp_server.dart:"hasBoundTask: boundTask != null,"
  - packages/agent_acp/lib/src/kanban/kanban_ui_script.dart:"api('/api/cards/run', 'POST', {"
未実施・未解決:
  1. 【反例 A: Bot Mode `needs_input` カードの再開】`sys_request_input` で一時停止したカード（`session.isSuspended == true`）に回答した際、`BoardCoordinator._executeResumeAfterAnswer` は `L2195`（`else` 分岐）ではなく `L2159` の `actorManager.resumeSession(...)` を通る。`ActorSessionManager.resumeSession` に `reasoningEffortOverride` / `hasReasoningEffortOverride` が無いため、再開ターンでカードの `assignedReasoningEffort` が欠落し `REQ-04` 受入条件 4 に違反する。
  2. 【反例 B: Mode A カードの `[Start Card]` / `[Run]` 実行】`kanban_ui_script.dart` の `/api/cards/run` 呼び出し（L630, L645）に `reasoningEffort: card.assignedReasoningEffort || undefined` が無く、かつ `AcpServer._onSessionPrompt` でも `boundTask != null` 時に `boundTask.assignedReasoningEffort` をフォールバック参照しないため、Mode A で作成したカードの推論強度が実行時に無視される。
次の作業への影響:
  `WP-3`〜`WP-5` でカード再開・Mode A 実行時の推論強度指定が機能しない不具合となる。
対応候補 / 解消を確認する方法:
  - `ActorSessionManager.resumeSession`（および `_fm_agent_os/session_resume` 任意引数）に `modelOverride`, `reasoningEffortOverride`, `hasReasoningEffortOverride = false` を追加して内部 `runPrompt` へ転送し、`BoardCoordinator._executeResumeAfterAnswer` の `isSuspended` 分岐からも `card.assignedModel` / `card.assignedReasoningEffort` を渡す。
  - `kanban_ui_script.dart` の `[Start Card]` / `[Resume Card]` / `[Run]` ボタンの `/api/cards/run` ペイロードへ `reasoningEffort: card.assignedReasoningEffort || undefined` を追加し、併せて `AcpServer._onSessionPrompt` でも `boundTask != null` かつ `_meta` 明示 override 未指定時に `boundTask.assignedReasoningEffort` を単ターン override として補完する（同様に `boundTask.assignedModel` 未指定時補完とも整合）。
```

---

### `RV-005` [`Must-fix`] `_onSetConfigOption` 無条件スナップショット保存による Mode A 作業コピー汚染リスク ＆ `_onStackUpdate` の副作用前検証順序

```text
所見ID: RV-005
分類 / 対象版 / 対象箇所: Must-fix / r1 / 40_specification.md §3.2, 42_spec_runtime_and_acp.md §4.1・§4.2 (D-1010)
Evidence class / Evidence: E3 /
  - docs/plan_20261201_reasoning_effort/40_specification.md:"`session/set_config_option` は値検証通過後にメモリ状態更新＋スナップショット永続化を行い"
  - packages/agent_runtime/lib/src/actor_session_manager.dart:"if (session.bootstrap.executionRoots.isBotMode ||"
  - packages/agent_acp/lib/src/acp_server.dart:"Future<Map<String, dynamic>> _onStackUpdate("
未実施・未解決:
  1. Mode A（非 Bot モード）では `stateRootDir` が対象 `jj` 作業コピー直下となるため、`ActorSessionManager.runPrompt` は `isBotMode || session.isSuspended` の場合のみ `saveSessionSnapshot` を呼んでいる。`_onSetConfigOption`（`Future<Map<String, dynamic>>` へ非同期化）で無条件に `saveSessionSnapshot` を呼ぶと、Mode A の CLI `/effort` や `acp_server_test` 実行時に対象 `jj` 作業コピー内へ `.agent_os/sessions/` が書き出されて作業ツリーを汚す。
  2. `AcpServer._onStackUpdate` は既存の `model`・`state`・`title` を検証しながら逐次 `node` へ in-place 代入しているため、後段で `reasoningEffort` が `-32602` エラーになると前半の代入が残り、`40_specification.md` §3.2（「失敗時は副作用 0」）に違反する。
次の作業への影響:
  既存 Mode A テストの回帰破壊および不正入力時の部分状態汚染を引き起こす。
対応候補 / 解消を確認する方法:
  - `40_specification.md` §3.2 および `42_spec_runtime_and_acp.md` §4.1 の `_onSetConfigOption` スナップショット永続化条件を `session.bootstrap.executionRoots.isBotMode || session.managed.isSuspended`（`runPrompt` と同一条件；`configId == 'model'` 更新時も同条件で統一）へ明確化する。
  - `42_spec_runtime_and_acp.md` §4.2 の `_onStackUpdate` に、全パラメータ（`model`, `state`, `reasoningEffort` 等）の検証完了後にのみ `node` への代入と `syncFromTaskNode` を行う副作用 0 順序を明記する。
```

---

### `RV-006` [`Suggest`] ACP `configOptions.currentValue` と `"default"` 選択時の UI 表示巻き戻り防止

```text
所見ID: RV-006
分類 / 対象版 / 対象箇所: Suggest（利用者指示により反映） / r1 / 42_spec_runtime_and_acp.md §1.1・§4.1・§5・§6 (D-1007, D-1010, D-1011, D-1012)
Evidence class / Evidence: E3 /
  - docs/plan_20261201_reasoning_effort/42_spec_runtime_and_acp.md:"\"currentValue\": \"<effectiveEffortWireValue: 'default' | 'off' | ... | 'max'>\""
未実施・未解決:
  `configOptions`（`id: 'reasoning_effort'`）の `currentValue` に下位解決後の `effectiveEffortWireValue` を返すと、CLI 引数やペルソナ `profile.yaml` に `high` があるセッションでユーザーが `"Default (Provider / Persona)"` を選んだ直後に応答 `currentValue` が `"high"` となり、Kanban UI や CLI の選択状態が `"High"` に巻き戻って「セッション未選択（下位継承）」と「セッション `high` 固定」が区別できなくなる。
次の作業への影響:
  仕様上の動作破綻ではないが、UI / CLI 操作体験に混乱を生む。
対応候補 / 解消を確認する方法:
  - `configOptions`（`id: 'reasoning_effort'`）の `currentValue` はセッション選択状態 `sessionSelectedReasoningEffort?.wireValue ?? 'default'` とし、`options` 先頭 `"default"` の `name` に下位継承の実効値がある場合は動的ラベル（例: CLI 指定中なら `"Default (CLI: high)"`、ペルソナ指定中なら `"Default (Persona: high)"`、それ以外は `"Default (Provider)"`）を付与する。併せて `/status` や `/effort` 一覧ではセッション選択値と実効解決値（＋採用レイヤ）の双方を表示できるようにする。
```

---

### `RV-007` [`Suggest`] `OpenRouterDriver` における既知サブファミリの `off -> "none"` 400 回避シフト

```text
所見ID: RV-007
分類 / 対象版 / 対象箇所: Suggest（利用者指示により反映） / r1 / 42_spec_kernel_and_drivers.md §5.2・§7 (D-1005)
Evidence class / Evidence: E3 /
  - docs/plan_20261201_reasoning_effort/42_spec_kernel_and_drivers.md:"全 7 段階対応として `body['reasoning'] = {'effort': request.reasoningEffort!.openAiWireValue}`（`off`→`\"none\"`、`shifted: false`）のみを出力する。"
  - docs/cheatsheet/llm_reasoning_effort.md:"`GET /api/v1/models` で `reasoning.mandatory: true` のモデルは `none` 拒否"
未実施・未解決:
  OpenRouter 経由で `openai/o3`, `openai/gpt-5.4-pro`, `google/gemini-3-pro-preview` 等の `off`（`"none"`）非対応モデルを使った際、全モデル一律 7 段階扱いだと `"none"` や非対応段階を送出して HTTP 400 となる。
次の作業への影響:
  ゼロ HTTP の範囲で既知プレフィックスのシフトを入れておけば `B-02` / `B-04` の利便性が向上する。
対応候補 / 解消を確認する方法:
  - `OpenRouterDriver`（`ReasoningEffortMapper` の `openrouter` 分岐）において、`modelName`（小文字）が `openai/` で始まる場合はサフィックスに §5.1 OpenAI モデル表を適用（ただし非 reasoning 判定モデルでも OpenRouter では明示指定時に省略またはそのまま扱えるよう、非 reasoning 時は `omitUnsupported` とし 400 を回避）、`google/gemini-` で始まる場合はサフィックスに §5.3 Gemini 3+ サブファミリ表（Gemini 3+ のみ・2.5 系は汎用 7 段階維持または省略せず OpenRouter 汎用 `reasoning.effort` フォールバック）を適用し、それ以外の全 OpenRouter モデルは全 7 段階対応（`off`→`"none"`）とする。
```

---

### `RV-008` [`Suggest`] 既存メソッド名 `getState()`・実在テストファイル名の表記同期

```text
所見ID: RV-008
分類 / 対象版 / 対象箇所: Suggest（利用者指示により反映） / r1 / 42_spec_kernel_and_drivers.md §7, 42_spec_runtime_and_acp.md §6, 41_work_packages.md WP-2
Evidence class / Evidence: E3 /
  - docs/plan_20261201_reasoning_effort/42_spec_kernel_and_drivers.md:"`packages/agent_drivers/test/persona_context_loader_test.dart`"
  - docs/plan_20261201_reasoning_effort/42_spec_runtime_and_acp.md:"`buildSnapshot()` の `session` オブジェクト"
  - packages/agent_acp/lib/src/kanban/kanban_acp_bridge.dart:"Future<Map<String, dynamic>> getState() async {"
未実施・未解決:
  `42_spec_kernel_and_drivers.md` §7 の `persona_context_loader_test.dart` は実コードでは `execution_roots_and_config_fallback_test.dart` であり、`42_spec_runtime_and_acp.md` §6 の `buildSnapshot()` は実コードでは `getState()` である。
次の作業への影響:
  軽微だが実装者の探索コストを減らすため実名に揃える。
対応候補 / 解消を確認する方法:
  - 両仕様書の該当表記を実在名（`execution_roots_and_config_fallback_test.dart`、`getState()`）へ更新し、`41_work_packages.md` WP-2・§5.3 の注記を解消する。
```

---

### `RV-009` [`Suggest`] Bot Mode マルチアクターチャット向けの `KanbanAcpBridge.setReasoningEffort` 任意 `personaId`/`contextId` 対応

```text
所見ID: RV-009
分類 / 対象版 / 対象箇所: Suggest（利用者指示により反映） / r1 / 42_spec_runtime_and_acp.md §6 (D-1012)
Evidence class / Evidence: E3 /
  - docs/plan_20261201_reasoning_effort/42_spec_runtime_and_acp.md:"`setReasoningEffort({String? taskId, required String reasoningEffort})`"
  - packages/agent_acp/lib/src/kanban/kanban_acp_bridge.dart:"Future<String> ensureActorSession({"
未実施・未解決:
  Bot Mode で別ペルソナ（`@architect` 等）のチャットセッションに対してセッション推論強度を切り替えたい場合、`setReasoningEffort` が `_requireSessionId()` 固定だと `default::chat:main` しか更新できない。
次の作業への影響:
  後方互換の任意引数を追加しておくことでマルチアクター運用との一貫性が向上する。
対応候補 / 解消を確認する方法:
  - `KanbanAcpBridge.setReasoningEffort({String? taskId, String? personaId, String? contextId, required String reasoningEffort})` および `POST /api/reasoning_effort` で任意の `personaId` / `contextId` を受理し、`isBotMode && personaId != null` の場合は `ensureActorSession(personaId: personaId, contextId: contextId ?? 'chat:main')` で解決したセッションへ `session/set_config_option` を送る（省略時はプライマリ `_requireSessionId()` を更新し `_applyConfigOptions` を同期）。
```

---

## 4. 進行可能範囲と開始条件（`ready` 判定に向けた整理）

- **初回レビュー時点（`PT-05`）の評価**:
  - `Critical`: **0 件** / `Must-fix`: **5 件**（`RV-001`〜`RV-005`） / `Suggest`: **4 件**（`RV-006`〜`RV-009`、利用者指示により全件反映対象）
- **差分再レビュー後（`PT-07`）の現在評価**:
  - 残存 `Critical`: **0 件**
  - 残存 `Must-fix`（設計・WP 技術阻害事項）: **0 件**（`RV-002`〜`RV-005` 完全解消、`RV-006`〜`RV-009` 全件反映済み、`RV-001` の `90_status.md` 状態語彙・基準 commit 記述は解消済み。詳細は §5 参照）
  - 新規指摘: **0 件**（`Critical: 0`, `Must-fix: 0`, `Suggest: 0`）
- **進行可能範囲と開始条件**:
  1. 要求・設計・作業計画一式（`10_claim.md`, `20_app_requirement.md`, `30_requirement.md`, `40_specification.md`, `42_spec_kernel_and_drivers.md`, `42_spec_runtime_and_acp.md`, `41_work_packages.md`）に実装進行を妨げる不足・矛盾は残っておらず、専門役への再差し戻しは不要である。
  2. Full 区分の `ready` 完了手続き（`RV-001` 残余、`document-roles.md` 準拠）として、plan leader が **`60_review_packet.md`**・**`env_manifest.md`** を作成し、**`docs/plan_index.md`**（本プラン行追加）および **`90_status.md`**（`PT-07` 結果反映・`ready` 状態確定）を更新することを開始条件とする。
  3. 上記最終整備完了および利用者からの `implement` 開始指示後、追加の事前調査 WP なしで **`WP-1 → WP-2 → WP-3 → (WP-4 // WP-5) → WP-6` → `acceptance` へ進行可能（`ready` 要件充足）** と判定する。
- **未確認事項（進行を阻害しない事項）**:
  - 計画段階のため実装後のテスト実行・Windows 3 `.exe` AOT ビルドは未実施（`WP-1`〜`WP-6` にて実環境で直接確認予定）。
  - クラウド 5 プロバイダへの有償実機ライブ API 疎通は `30_requirement.md` §2 の合意により必須ゲート対象外（`docs/cheatsheet/llm_reasoning_effort.md` §5 参照、モック HTTP `E1`＋一次資料突合 `E3` で検証）。

---

## 5. 差分再レビュー結果（PT-07 — `2026-12-01`）

### 5.1 再確認対象と前回結果の保持範囲

- **今回差分確認した変更箇所（`PT-06a`・`PT-06b` および `90_status.md` 更新分）**:
  1. [40_specification.md](./40_specification.md) §2（`D-1005`, `D-1009`〜`D-1012`）・§3.2・§5：OpenRouter 既知サブファミリシフト、サスペンド再開伝搬、`_onSetConfigOption` 条件付きスナップショット保存、`_onStackUpdate` 全パラメータ一括事前検証、`configOptions.currentValue` セッション選択値保持と動的ラベル、`wire_reasoning_effort.dart`、マルチアクター `setReasoningEffort`。
  2. [42_spec_kernel_and_drivers.md](./42_spec_kernel_and_drivers.md) §5.2（`D-1005`）・§7：`OpenRouterDriver` 既知サブファミリ（`openai/*`, `google/gemini-3+*`）最近傍シフトと `execution_roots_and_config_fallback_test.dart` 表記同期。
  3. [42_spec_runtime_and_acp.md](./42_spec_runtime_and_acp.md) §1.1–1.2（`D-1007`）・§3（`D-1009`）・§4.1–4.2（`D-1010`）・§5（`D-1011`）・§6（`D-1012`）・§7：`sessionSelectedWireValue`/`defaultOptionLabel`、`_cloneConfigWithHooks`・`_customizeBootstrapConfig` 引き継ぎと `consultConfigCustomizer` 非転送、`ActorSessionManager.resumeSession`・`BoardCoordinator._executeResumeAfterAnswer`（`isSuspended` 分岐）override 伝搬、`_onSetConfigOption` 条件付き保存、`_onSessionPrompt` の `boundTask.assignedReasoningEffort` 補完、`_onStackUpdate` 副作用 0 順序、`_fm_agent_os/session_resume`、`wire_reasoning_effort.dart`、`getState()`、`setReasoningEffort` 任意 `personaId`/`contextId`、Mode A カード実行ボタン伝搬。
  4. [41_work_packages.md](./41_work_packages.md) `WP-1`〜`WP-5`・§4.1・§5.1–§5.3：`fm-dev-develop` 役名統一、`RV-002`〜`RV-009` 対応成果物・確認条件の同期、`WP-4` // `WP-5` 非重複境界維持、§5.3 未決事項 0 件化。
  5. [90_status.md](./90_status.md) 基本情報・現在の進行・REQ の実装・受け入れ表：固定語彙（`今回実装` / `todo` / `unverified`）および基準ソース版（commit `829905128290ecfa0130e11988d5291d60b60576`）記述の修正確認。
- **前回レビュー結果を保持する範囲（無変更）**:
  - `10_claim.md`, `20_app_requirement.md`, `30_requirement.md`, `docs/cheatsheet/llm_reasoning_effort.md`、および `42_spec_kernel_and_drivers.md` の `D-1001`〜`D-1004` / `D-1006` 本体（§1〜§4, §5.1, §5.3〜§5.5, §6）。
  - **保持理由と旧証跡**: 上記範囲は `PT-05` 以降無変更であり、`PT-06a`/`PT-06b` の改訂は `D-1002` 許可トークン集合や `D-1003` 8 契約型シグネチャを変えずに上位層・ドライバ分岐の欠落補完と純粋性整合を行ったものであるため、本書 §2 の初回確認結果（`docs/plan_20261201_reasoning_effort/50_review_notes.md:"## 2. 観点別確認結果"`）をそのまま保持する。

### 5.2 前回所見（`RV-001` 〜 `RV-009`）の解消・条件付き状態確認

| 所見ID | レベル | 再レビュー状態 | 独立照合結果・Evidence（実在パス＋文字列アンカー） |
| :--- | :---: | :---: | :--- |
| **`RV-001`** | `Must-fix` | **条件付き解消（語彙・基準版は解消済み／残余は leader 最終整備条件）** | - `docs/plan_20261201_reasoning_effort/90_status.md:"| REQ-01 | 共通 `ReasoningEffort` 契約（最小段階 `off`・最近傍シフト）と `agent_kernel` データモデル・監査/Hook 拡張 | D-1001, D-1002, D-1003 | 今回実装 |"` にて、`REQ-01`〜`REQ-07` 全 7 行が共通プロンプト固定語彙（`今回実装` / `todo` / `unverified`）へ修正されたことを確認。<br>- `docs/plan_20261201_reasoning_effort/90_status.md:"| 基準ソース版 | `main` bookmark / commit `829905128290ecfa0130e11988d5291d60b60576`"` にて親子チェンジ関係が正確に記録されたことを確認。<br>- 残りの `60_review_packet.md`, `env_manifest.md`, `docs/plan_index.md`（および `90_status.md` の `ready` 更新）は本 `PT-07` 完了後に plan leader が実施する `ready` 完了手続きとして §4 の開始条件に明記済み。 |
| **`RV-002`** | `Must-fix` | **解消済み** | - `docs/plan_20261201_reasoning_effort/42_spec_runtime_and_acp.md:"純粋 Wire バリデータ `packages/agent_acp/lib/src/wire/wire_reasoning_effort.dart`（新規、`E3-3` / `E3-4` 準拠）"` および `docs/plan_20261201_reasoning_effort/40_specification.md:"純粋 Wire バリデータ `wire_reasoning_effort.dart`（標準ライブラリのみ・`stdout` 0・`E3-3`/`E3-4` 準拠）"` にて、`package:agent_kernel` 非 import・`stdout` 参照 0 の純粋関数採用へ統一。<br>- 実コード `packages/agent_acp/test/stage3_architecture_and_purity_test.dart:"E3-3 [D-324]: daemon/engine path has 0 direct stdout refs"`（`lib/src/wire/*` が `stdout` 検査対象）および同 `"if (uri.startsWith('package:agent_kernel') ||"`（`E3-4` 推移 import 検査）の双方に完全適合することを確認。`docs/plan_20261201_reasoning_effort/41_work_packages.md:"### 5.3 実装前の未決事項（解消状況：未決 0 件）"` とも一致。 |
| **`RV-003`** | `Must-fix` | **解消済み** | - `docs/plan_20261201_reasoning_effort/42_spec_runtime_and_acp.md:"`ActorSessionManager._cloneConfigWithHooks`（`actor_session_manager.dart` `L1268`–`L1348`）の手動コンストラクタ列挙にも **`startupReasoningEffort: c.startupReasoningEffort`** を必ず引き継ぐ"` および同 `"`AcpServer._customizeBootstrapConfig`（`acp_server.dart` `L888`）の手動 `KernelBootstrapConfig(...)` 生成で **`startupReasoningEffort: config.startupReasoningEffort ?? base.startupReasoningEffort`**"` を確認。<br>- 実コード `AcpServer._defaultCustomizeBootstrapConfig`（`acp_server.dart` L404）は `_customizeBootstrapConfig` へ委譲し、`BoardCoordinator._attachCardRuntimeToConfig`（`board_coordinator.dart` L2683）は `base.copyWith(...)` を使用しているため、全セッション生成・スナップショット復元経路で欠落 0（かつ `_materializeFromSnapshot` は過去 CLI 値を復活させず現行デーモン起動引数のみ適用）。<br>- さらに `docs/plan_20261201_reasoning_effort/42_spec_runtime_and_acp.md:"`consultConfigCustomizer`（`kernel_bootstrap.dart` `L1492`、`sys_ask_persona` 用）では"` にて `startupReasoningEffort` の意図的非転送が明記され、`40_specification.md` §3.1(C) および `WP-3`/`WP-4` と完全整合。 |
| **`RV-004`** | `Must-fix` | **解消済み** | - 【反例 A 解消】`docs/plan_20261201_reasoning_effort/42_spec_runtime_and_acp.md:"`resumeSession({..., String? modelOverride, String? reasoningEffortOverride, bool hasReasoningEffortOverride = false})`"`、同 `"_executeResumeAfterAnswer` の **`session.isSuspended == true` 分岐（`L2159` の `actorManager.resumeSession`）**"`、および `_fm_agent_os/session_resume` 拡張により、`sys_request_input` サスペンド再開ターンでも `card.assignedModel` / `card.assignedReasoningEffort` が欠落なく `runPrompt`（`actor_session_manager.dart` L839）へ届くことを確認。<br>- 【反例 B 解消】`docs/plan_20261201_reasoning_effort/42_spec_runtime_and_acp.md:"Mode A カード実行ボタン伝搬"`（`kanban_ui_script.dart` L630/L645 の `/api/cards/run` ペイロード追加）および同 `"`!hasMetaReasoningEffortOverride && boundTask.assignedReasoningEffort != null`"`（`AcpServer._onSessionPrompt` でのフォールバック補完、かつ明示 `_meta: "default"` 時は打消し優先）の二重保証を `WP-3`〜`WP-5` 含め確認。 |
| **`RV-005`** | `Must-fix` | **解消済み** | - `docs/plan_20261201_reasoning_effort/40_specification.md:"`session.bootstrap.executionRoots.isBotMode || session.managed.isSuspended`"` および `docs/plan_20261201_reasoning_effort/42_spec_runtime_and_acp.md:"条件付きスナップショット永続化規則（`configId == 'model'` / `'reasoning_effort'` 共通）"` により、`ActorSessionManager.runPrompt`（`actor_session_manager.dart` L604）と完全同一条件でのみ保存され Mode A 作業コピーを汚染しないこと、また `AcpServer._handleRequest`（`acp_server.dart` L474 `Future<Object?>`）が非同期 `_onSetConfigOption` をそのまま受理できることを確認。<br>- `docs/plan_20261201_reasoning_effort/42_spec_runtime_and_acp.md:"全入力パラメータ検証をすべて通過した後にのみ"` により `_onStackUpdate`（`acp_server.dart` L1871）の `-32602` 失敗時副作用 0 が保証されたことを確認。 |
| **`RV-006`** | `Suggest` | **解消済み（反映完了）** | - `docs/plan_20261201_reasoning_effort/42_spec_runtime_and_acp.md:"String get sessionSelectedWireValue => sessionSelectedReasoningEffort?.wireValue ?? 'default'"` および同 `"String get defaultOptionLabel"` により、`configOptions`（`id: 'reasoning_effort'`, `category: 'thought_level'`）のルート未知キー 0（`REQ-05` 受入条件 1）を維持したまま、`"default"` 選択時の UI/CLI 表示巻き戻り防止と下位継承値の可視化（`_fm_agent_os/status`・CLI `/effort`・`/status` 含む）が成立することを確認。 |
| **`RV-007`** | `Suggest` | **解消済み（反映完了）** | - `docs/plan_20261201_reasoning_effort/42_spec_kernel_and_drivers.md:"`slug = modelName.trim().toLowerCase()` に応じたゼロ HTTP の既知サブファミリシフトを適用して HTTP 400"` にて、`openai/*`（OpenAI 表＋非 reasoning 省略）と `google/gemini-3+*`（Gemini 3+ 表シフト、`thinkingBudget` 非生成で `B-03` 維持）およびその他汎用 7 段階が `OpenRouterDriver` と静的 `ReasoningEffortMapper` 双方で一貫定義され、`WP-2` 確認条件にも反映済みであることを確認。 |
| **`RV-008`** | `Suggest` | **解消済み（反映完了）** | - `docs/plan_20261201_reasoning_effort/42_spec_kernel_and_drivers.md:"`packages/agent_drivers/test/execution_roots_and_config_fallback_test.dart`"`、`docs/plan_20261201_reasoning_effort/42_spec_runtime_and_acp.md:"`getState()` の `session` オブジェクトに `'currentReasoningEffort'` と `'availableReasoningEfforts'` を露出"`、および `41_work_packages.md` `WP-2`/`WP-5`/§5.3 が実在ファイル・メソッド名と一致していることを確認。 |
| **`RV-009`** | `Suggest` | **解消済み（反映完了）** | - `docs/plan_20261201_reasoning_effort/42_spec_runtime_and_acp.md:"`setReasoningEffort({String? taskId, String? personaId, String? contextId, required String reasoningEffort})`"` にて、Bot Mode 時の `ensureActorSession`（`kanban_acp_bridge.dart` L340）解決、プライマリ `_sessionId` 一致時のみの `_applyConfigOptions` 同期（サブペルソナ更新によるトップバー誤上書き防止）、および `POST /api/reasoning_effort`（CSRF 保護維持）への反映を `WP-5` 含め確認。 |

- **新規指摘**: **0 件**（`Critical: 0`, `Must-fix: 0`, `Suggest: 0`）

### 5.3 差分再レビューの最終判定

- **残存阻害事項（設計・WP 上の `Critical` / `Must-fix`）**: **0 件**
- **判定**: 計画文書一式（`10_claim.md`, `20_app_requirement.md`, `30_requirement.md`, `40_specification.md`, `42_spec_kernel_and_drivers.md`, `42_spec_runtime_and_acp.md`, `41_work_packages.md`）は、利用者合意（`B-01`〜`B-04`）・要求正本 `REQ-01`〜`REQ-07`・アーキテクチャ純粋性（`E3-1`〜`E3-5`）・現行実コードと矛盾なく整合している。plan leader による残りの管理・案内文書（`60_review_packet.md`, `env_manifest.md`, `docs/plan_index.md`, `90_status.md`）整備完了を条件として、**`ready` 確定および `implement` 工程（`WP-1 → WP-2 → WP-3 → (WP-4 // WP-5) → WP-6`）への引き渡し可能** と判定する。

---

## 6. 独立受け入れ完了記録と任意改善（`Suggest`）見送り記録（`2026-12-01`）

- **受け入れ対象版 / 採用計画版**: Jujutsu `ynquplrl` / commit `dafb4f7e`（採用計画版 `r1`）
- **独立受け入れ結果**: `REQ-01`〜`REQ-07` **全 7 件 `pass`**（`Critical: 0`, `Must-fix: 0`, `Suggest: 1`）。証跡レポート: [evidence_wp6_test_report.md](./evidence_wp6_test_report.md)（`dart analyze` 5/5 0 件、全 4 パッケージ 94 テストファイル・600 テストケース全件 pass、Windows 3 `.exe` AOT ビルド＆SDK 除外クリーン PATH 起動・`stdout` 純度確認済み）。
- **対象外・残リスク**: クラウド 5 プロバイダへの有償実機ライブ API 疎通は [30_requirement.md](./30_requirement.md) §2 の合意により必須ゲート対象外（一次資料＋モック HTTP テストで代替検証済み。残リスクは [llm_reasoning_effort.md](../cheatsheet/llm_reasoning_effort.md) §5 参照）。

### 独立受け入れ時 `Suggest` 見送り記録（通常モード）

| 所見ID | レベル | 対象箇所 | 内容 | 扱い（通常モード） |
| :--- | :---: | :--- | :--- | :--- |
| **`AC-S-001`** | `Suggest` | `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（L760-767、本プラン未変更の既存テスト） | `Timer.periodic` を用いたストリーム読み取り箇所について、チャンク分割時の耐性向上のため改行終端バッファリングへ改善する任意提案。 | **見送り（記録のみ）** — 通常モード（`Critical` / `Must-fix` のみ修正対象）かつ本プランの変更範囲外の既存テストであり、受け入れ判定に影響しないため修正ループへ戻さず記録して完了とする。 |
