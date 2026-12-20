# Ring 1 ツール露出方式（`direct` vs `discoverable`）比較計測・実測リファレンス

- **確認日**: `2026-12-20`
- **対象版**: リポジトリ基準 `cfbaba5` ＋ Step 3（`WP-1`〜`WP-3A` 完了ツリー・10 パッケージ構成）
- **対象技術・環境**: Windows 11 / Dart SDK `3.14.1` (`windows_x64`) / Local Ollama (`http://127.0.0.1:11434`, `llamacpp` runner) / `gemma4:12b` (`Q4_K_M`, `11.9B`, VRAM 常駐 `context_length: 131072`)
- **関連設計・要求**: `REQ-05` / `[D-2410]`（[42_spec_observer_and_benchmarks.md](../plan_20261220_ring1_eventbus_and_observer/42_spec_observer_and_benchmarks.md)）
- **証跡区分**: **`E1`**（決定論的単体テスト）・**`E2`**（ローカル Ollama `gemma4:12b` 実測）・**`E3`**（コード・CLI 出力照合）

---

## 1. 調査の問いと前提（現行の露出 Tier 構成）

Ring 1 サービス（`kanban` / `shared_board` / `observer`）のコマンドを LLM エージェントへ露出する際、Segment 0 のツール定義トークン削減（`discoverable`）と、ReAct ステップ数・累計トークン・レイテンシ（`direct`）のトレードオフを実測し、現行の既定 Tier 設計が妥当か・調整が必要かを確認する。

### 現行実装の既定 Tier 構成（`context inspect --profile full --cwd . --json` 実出力で確認）

| サービス | `direct` 件数 | `discoverable` 件数 | `hidden` 件数 | Segment 0 推定トークン（Mode A） | 備考 |
| :--- | :---: | :---: | :---: | :---: | :--- |
| `kanban` | 6 | 1 (`board_reorder`) | 0 | `781`（Schema `694` + Index `87`） | `directTools`: `kanban_board_get`, `kanban_board_list`, `kanban_board_transition`, `kanban_board_update`, `kanban_dispatch_card`, `kanban_task_stack` |
| `shared_board` | 3 | 0 | 0 | `0`（Mode A では `--bot-home` 未指定でスコープ非付与） | `directTools`: `shared_board_list`, `shared_board_read`, `shared_board_write` |
| `observer` | 0 | 0 | 0 | `0` | LLM 非公開（RPC `_fm_agent_os/observer/{summary,reset}` と `serviceStatus.observer` のみ） |

> **Mode A オフライン診断全体値**（`dart run packages/agent_acp/bin/acp_cli_client.dart context inspect --profile full --cwd . --json`、`effectiveModel: local-ollama/gemma4:12b`）:
> - `estimatedInstructionTokens`: `3037`
> - `estimatedToolSchemaTokens`: `6755`
> - `estimatedSegment0TotalTokens`: `9792`

---

## 2. 計測手順（再利用可能な標準ワークフロー）

### 2.1 Segment 0 推定トークンの取得（オフライン・ゼロ HTTP）

```powershell
# ビルド前（ソース実行）
dart run packages/agent_acp/bin/acp_cli_client.dart context inspect --profile full --cwd . --json

# ビルド後（AOT バイナリ実行）
.\build\acp_cli_client.exe context inspect --profile full --cwd . --json
```

確認対象フィールド:
- `cacheEligibility.estimatedInstructionTokens`
- `cacheEligibility.estimatedToolSchemaTokens`
- `cacheEligibility.estimatedSegment0TotalTokens`
- `mountedServices[].commandCounts` / `estimatedToolSchemaTokens` / `estimatedServiceIndexTokens` / `estimatedSegment0Tokens`

### 2.2 `ExposureBenchmarkAnalyzer` による `llm_io.jsonl` / `syscalls.jsonl` 集計

`packages/agent_observer/lib/src/exposure_benchmark_analyzer.dart` は、決定論的な純 Dart クラスとして以下の指標と差分を算出する。

```dart
const analyzer = ExposureBenchmarkAnalyzer();

final direct = analyzer.analyzeJsonLines(
  llmIoLines: directLlmIoLines,        // llm_io.jsonl の行リスト
  syscallLines: directSyscallLines,    // syscalls.jsonl の行リスト
  mode: 'direct',                      // 'direct' | 'discoverable' のみ許可
  segment0EstimatedTokens: directSeg0,
  taskSucceeded: directSucceeded,
);
final discoverable = analyzer.analyzeJsonLines(
  llmIoLines: discLlmIoLines,
  syscallLines: discSyscallLines,
  mode: 'discoverable',
  segment0EstimatedTokens: discSeg0,
  taskSucceeded: discSucceeded,
);
final comparison = analyzer.compare(direct: direct, discoverable: discoverable);
```

- **主要評価指標**: `taskSucceeded`, `reactSteps`, `segment0EstimatedTokens`, `promptTokens`, `completionTokens`, `cachedTokens`, `avgCacheHitRate`（サンプル 0 件時は `null`）, `syscallTotal`, `invalidArgsCount`, `invalidArgsRate`（分母 0 時は `0.0`）, `serviceDescribeCalls`, `serviceCallCalls`, `legacyAliasCalls`。
- **差分指標**（`discoverable - direct`）: `stepDelta`, `segment0TokenDelta`, `cacheHitRateDelta`, `invalidArgsRateDelta`。
- 不正行・空行は例外を投げずにスキップされる。`mode` が `'direct'` / `'discoverable'` 以外の場合は `ArgumentError` を投げる。

### 2.3 代表タスク設計と実 LLM 実行条件

- **Task A（Kanban 3 ステップ操作）**: カード一覧取得 → `CARD-102` 詳細取得 → `CARD-102` を `in_progress` へ遷移。
- **Task B（Shared Board 参照・追記）**: 共有ボード一覧取得 → `sprint-notes` 読込 → `"- CARD-102 moved to in_progress"` を追記。
- **比較モード**:
  - `direct`: 各サービスの `direct` ツールスキーマをそのまま `tools` 配列へ渡す。
  - `discoverable`: `sys_service_describe` と `sys_service_call` の 2 メタツールのみを `tools` 配列へ渡し、system prompt にサービス・コマンド索引を記載する。
- **共通パラメータ**: `temperature: 0.0`, `stream: false`, `maxSteps: 8`。

### 2.4 決定論的代替検証（`E1`）

実 LLM が利用できない環境では、以下で集計・差分・境界値ロジックの正しさを確認する（今回 `2026-12-20` 実行済み・3/3 pass）：

```powershell
dart test packages/agent_observer/test/exposure_benchmark_analyzer_test.dart
```

---

## 3. 環境確認結果と実測データ（`E2`）

### 3.1 環境プローブ結果（`2026-12-20`）

| 対象 | 確認方法 | 結果 |
| :--- | :--- | :--- |
| ローカル Ollama | `GET http://127.0.0.1:11434/api/tags` / `/api/ps` | **稼働中 (`HTTP 200`)**。`gemma4:12b` (`Q4_K_M`, `11.9B`, `llamacpp`) が VRAM 常駐（`size_vram: 9,455,093,677`） |
| クラウド LLM 認証環境変数名（**値は未参照・未記録**） | `Env:` の名前一覧のみ照合 | `OLLAMA_CLOUD_API_KEY`, `OPENROUTER_API_KEY`, `OPENROUTER_MANAGEMENT_KEY`（参考: `OLLAMA_CONTEXT_LENGTH`）が存在 |

### 3.2 実測結果表（`local-ollama/gemma4:12b`, `/v1/chat/completions`, `2026-12-20`）

一時スクリプト（`.planworks/ring1_exposure_benchmark.dart`、計測後に削除）で実 Ollama `gemma4:12b` に対する ReAct ループを実行し、`ExposureBenchmarkAnalyzer` で集計した実測値：

#### Task A: Kanban（3 論理操作: `board_list` → `board_get` → `board_transition`）

| 指標 | `direct`（6 ツール） | `discoverable`（2 メタツール） | 差分 (`discoverable - direct`) |
| :--- | :---: | :---: | :---: |
| `taskSucceeded` | `true` | `true` | 同等 |
| `reactSteps` | `4` | `7` | **`+3`** |
| `segment0EstimatedTokens` | `588` | `306` | **`-282`** (`-48.0%`) |
| `promptTokens`（累計） | `2,713` | `5,280` | `+2,567` (`+94.6%`) |
| `completionTokens`（累計） | `296` | `685` | `+389` (`+131.4%`) |
| `cachedTokens`（累計） | `1,853` | `4,162` | `+2,309` |
| `avgCacheHitRate` | `61.8%` (`0.6178`) | `68.3%` (`0.6833`) | `+6.6 pp` (`+0.0655`) |
| `syscallTotal` (`describe` / `call`) | `3` (`0` / `0`) | `6` (`3` / `3`) | `+3` (`+3` / `+3`) |
| `invalidArgsCount` / `invalidArgsRate` | `0` / `0.0%` | `0` / `0.0%` | `0.0 pp` |
| 実測所要時間 (`elapsedMs`) | `2,908 ms` | `6,054 ms` | `+3,146 ms`（約 `2.08×`） |

#### Task B: Shared Board（3 論理操作: `list` → `read` → `write(append)`）

| 指標 | `direct`（3 ツール） | `discoverable`（2 メタツール） | 差分 (`discoverable - direct`) |
| :--- | :---: | :---: | :---: |
| `taskSucceeded` | `true` | `true` | 同等 |
| `reactSteps` | `4` | `7` | **`+3`** |
| `segment0EstimatedTokens` | `293` | `282` | **`-11`** (`-3.8%`) |
| `promptTokens`（累計） | `1,657` | `5,793` | `+4,136` (`+249.6%`) |
| `completionTokens`（累計） | `322` | `915` | `+593` (`+184.2%`) |
| `cachedTokens`（累計） | `1,060` | `4,731` | `+3,671` |
| `avgCacheHitRate` | `55.5%` (`0.5546`) | `70.1%` (`0.7015`) | `+14.7 pp` (`+0.1468`) |
| `syscallTotal` (`describe` / `call`) | `3` (`0` / `0`) | `6` (`3` / `3`) | `+3` (`+3` / `+3`) |
| `invalidArgsCount` / `invalidArgsRate` | `0` / `0.0%` | `0` / `0.0%` | `0.0 pp` |
| 実測所要時間 (`elapsedMs`) | `2,763 ms` | `7,951 ms` | `+5,188 ms`（約 `2.88×`） |

> **観測メモ**: Ollama の `/v1/chat/completions`（`llamacpp` runner）は `usage.prompt_tokens_details.cached_tokens` を返却し、`ExposureBenchmarkAnalyzer` がそのまま `avgCacheHitRate` を算出できた。`discoverable` で `avgCacheHitRate` が高いのは、長い会話ターンが `+3` ステップ伸びて共通プレフィックスの再利用回数が増えるためであり、**総消費トークン（`promptTokens` / `completionTokens`）は `discoverable` の方が大幅に大きい**点に注意する。

---

## 4. 判断・経験則（Tier 調整基準）

### 今回の結論: **既定 Tier 設定は変更しない（現行維持が実測上妥当）**

1. **高頻度ワークフローは `direct` 維持**: `kanban` の主要 6 コマンドと `shared_board` の 3 コマンドは、いずれも `discoverable` 化すると論理操作 1 回ごとに `sys_service_describe` が +1 ステップ追加され、所要時間が **2.08×〜2.88×**、累計 `promptTokens` が **+95%〜+250%** 増加する。特に `shared_board` は Segment 0 節約効果が **`-11` トークン** に留まるため、`discoverable` 化する合理性がない。
2. **低頻度・管理系は `discoverable` 維持**: `kanban.board_reorder` のように通常タスクで滅多に使わないコマンドは、`discoverable` にして Segment 0 を節約する現行方針を維持する。
3. **テレメトリ専用サービスは LLM 非公開維持**: `observer` はコマンド 0 件（Segment 0 増分 `0`）のままとする。

### 今後の Tier 見直しトリガー

| 観測条件 | 推奨アクション |
| :--- | :--- |
| あるサービスの `direct` ツール数が概ね 8〜10 件を超え、`context inspect` の Segment 0 圧迫が顕著になる | 使用頻度の低いコマンドを `discoverable` へ降格候補として再計測 |
| `discoverable` 運用中の `observer` 集計で、特定コマンドの `serviceDescribeCalls` 頻度が高く `reactSteps` が増大している | 当該コマンドの `direct` 昇格候補として `direct` vs `discoverable` を再計測 |
| 対象モデル・プロバイダ（例: 27B/30B ローカルモデルやクラウド LLM）を変更した場合 | `sys_service_describe` 省略率や `INVALID_ARGS` 率が変わる可能性があるため再実測 |

---

## 5. 未確認事項・制約・再確認条件

- **未確認**:
  - `gemma4:12b` 以外のモデル（例: `qwen3.8:27b`、クラウド LLM）での挙動差（特に `sys_service_describe` を省略して直接 `sys_service_call` するか、その際に `INVALID_ARGS` が増えるか）。
  - 本番 `agent_os_daemon.exe` の全ツールスキーマ（コア 45 syscall を含めた約 9,800 トークン規模の Segment 0）上での実測（本計測は対象 Ring 1 ツール群を切り出した代表タスク検証。本番 `agent_os_daemon.exe` 再ビルド後の E2 観測は `WP-4A` 範囲）。
- **制約**:
  - 各タスク 1 回（`temperature: 0.0`）の実測であり、統計的信頼区間や多数回試行は未実施（新規数値目標は設定しない）。
  - 本計測はローカル Ollama `127.0.0.1:11434` のモックサービスハンドラ経由で実施しており、ディスク I/O や `jj` トランザクション時間は含まない。
- **再確認が必要になる条件**:
  - Ollama / `llamacpp` runner の更新、主要利用モデルの変更、Ring 1 コマンドの追加・引数スキーマ大規模変更、`ExposureBenchmarkAnalyzer` の集計ロジック変更時。
