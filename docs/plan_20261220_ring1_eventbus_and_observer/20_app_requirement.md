# 20. 利用場面・アプリケーション要求（20_app_requirement.md）

- **プラン**: `docs/plan_20261220_ring1_eventbus_and_observer/`
- **関連文書**: [10_claim.md](./10_claim.md) / [30_requirement.md](./30_requirement.md)
- **基準ソース版**: Git `HEAD` `cfbaba5`

---

## 1. 利用場面と代表シナリオ

### 利用場面 ①：インプロセス `SystemEventBus`（Plane 3）による疎結合イベント配信と隔離

- **誰が**: コアランタイム（`ProcessRunner`・`AuditLogSink` デコレータ）、既存 Ring 1 サービス（`kanban`・`shared_board`）、および購読サービス（`observer` や将来の `growth`）。
- **代表操作**:
  1. エージェントが 1 ターン実行し、syscall 呼び出し（成功・`INVALID_ARGS`・拒否等）および LLM 推論（トークン数・キャッシュヒット率・ページング統計）を発生させる。
  2. `kanban` でカードが作成／更新／遷移／統合され、`shared_board` で共有ボードが作成／更新／クリア／切替／削除される。
  3. 発行権限を持つコンポーネントが JSON 互換ペイロードの `SystemEvent` を `SystemEventBus` に発行する。
  4. 購読者の 1 つが例外をスローする状況、または不正なトピック所有権での発行が試みられる状況。
- **成功時の結果**:
  - `kernel.*`（ターン完了・syscall 監査結果・LLM I/O および KV キャッシュ／ページング統計）はコアのみが発行でき、`<serviceId>.*` は当該サービスのみが発行できる（所有権違反は拒否される）。
  - 同一トピック内の配信順序が維持され、購読者の例外は購読者単位で隔離（`stderr` へ記録）され、発行元の処理や他の購読者へ影響しない。
  - 購読はサービス `dispose()` 時に確実に解除され、以降のイベント配信を受け取らない。
  - すべてのイベントは **Ring 0（`packages/agent_kernel/`）差分 0 行** のまま配信される。

### 利用場面 ②：`Observer` Ring 1 サービスによるリアルタイム監視・診断・着脱

- **誰が**: デーモン運用者、CLI 利用者、開発者。
- **代表操作**:
  1. `agent_os_daemon.exe`（既定 `--profile full`）を起動し、エージェント実行（または模擬イベント発行）を数ターン行う。
  2. `_fm_agent_os/observer/*` RPC、`_fm_agent_os/status`、または `acp_cli_client` の診断サブコマンドで集計結果を参照する。
  3. `agent_os_daemon.exe --disable-service observer`（または `--profile core`）で起動し、同じ操作を行う。
- **成功時の結果**:
  - `observer` は **`exposureTier: hidden`（LLM ツール 0 件）** であり、Segment 0 のツール定義・システム指示・推定トークン消費量に一切寄与しない（`estimatedSegment0Tokens == 0`）。
  - `SystemEventBus` 購読のみで以下をリアルタイム集計して返す：
    - セッション別／ペルソナ別／サービス別のトークン消費（`promptTokens`, `completionTokens`, `totalTokens`, `cachedTokens`）
    - KV キャッシュヒット率およびページング／退避統計
    - `INVALID_ARGS` 率（およびサービス別・全体エラー集計）
    - 同一ツール反復呼び出し兆候
    - 購読で受信した `kanban.*` / `shared_board.*` の主要イベント件数
  - `--disable-service observer` 指定時は、`kanban` / `shared_board` を含む既存サービスが一切影響を受けずに動作し、`_fm_agent_os/observer/*` RPC は `-32601` で Fail-Closed 拒否される。
  - `kanban` と `shared_board` は `observer` の存在を一切知らない（import 0 件）。

### 利用場面 ③：露出方式（`direct` vs `discoverable`）の比較計測と知見定着

- **誰が**: FM Agent OS 開発者。
- **代表操作**:
  1. `Observer` の集計結果およびセッションの `llm_io.jsonl` / `syscalls.jsonl` を用い、`direct` と `discoverable` の比較指標（成功率・ReAct ステップ数・Segment 0 トークン・KV キャッシュヒット率）を抽出する。
  2. ローカル Ollama（12B〜27B）および／またはクラウドモデルが利用可能な環境で実測を実施し、結果を `docs/cheatsheet/` に記録する。
- **成功時の結果**:
  - 計測・集計手順（オフライン JSONL 解析を含む決定論的検証部分）が自動テストで確認され、実機環境が整わない場合でも再現可能な計測手順・記録フォーマットが `docs/cheatsheet/` に定着する。
  - 実測が得られた場合は、その定量根拠に基づいて既定 Tier 設定の微調整要否が判断・記録される（未計測のまま既存 Tier を推測で変更しない）。

---

## 2. 現行動作と変更後の対比

| 観点 | 現行（Step 2 完了時点 `cfbaba5`） | 変更後（Step 3 完了時点） |
| :--- | :--- | :--- |
| パッケージ数 | 9 パッケージ | **10 パッケージ**（`packages/agent_observer` 新設） |
| コア固定 syscall 数 | `SyscallCatalog.coreEntries`: **45**（`kAcpSyscallCatalog`: **44**） | **45**（`kAcpSyscallCatalog`: **44**・不変） |
| Ring 0 (`packages/agent_kernel/`) | 変更なし（Step 2 完了時点） | **差分 0 行（一切変更なし）** |
| Plane 3（`SystemEventBus`） | 未実装 | `agent_runtime` に軽量インプロセス `SystemEventBus` 実装＋`ServiceHostCore.eventBus` 追加 |
| コアイベント配信 | なし（JSONL 永続化とコールバックのみ） | `AuditLogSink` ラッパー＋`onTurnCompleted` 経由で `kernel.*` イベント配信 |
| `kanban` / `shared_board` イベント配信 | ACP 通知（`board_event` / `shared_board_event`）のみ | ACP 通知を維持しつつ `SystemEventBus`（`kanban.*` / `shared_board.*`）へも配信 |
| `Observer` サービス | なし | `packages/agent_observer`（`hidden`・LLM ツール 0 件・RPC + `status` + CLI 診断・着脱可） |
| `ServiceProfile.full` / `kKnownBuiltinServiceIds` | `{'kanban', 'shared_board'}` | `{'kanban', 'shared_board', 'observer'}`（`--disable-service observer` で着脱） |
| `E3-1` / `E3-6` / `E3-7` | 9 パッケージ・2 Ring 1 サービス相互非依存 | **10 パッケージ・3 Ring 1 サービス相互非依存・`ObserverSystemService` Manifest 契約検査** |

---

## 3. 対象環境・範囲・省くもの

- **対象環境**: Windows 11 (64-bit) / Dart SDK `3.14.1` / `jj 0.47.1` / 3 AOT `.exe`（`build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`）。
- **今回の範囲（In Scope）**:
  - `SystemEventBus`（Plane 3）と `ServiceHostCore.eventBus`（最小権限維持）の実装。
  - コア（ターン完了・syscall 監査結果・LLM I/O および KV キャッシュ／ページング統計）と `kanban` / `shared_board` 主要イベントの配信。
  - `packages/agent_observer`（`exposureTier: hidden`・LLM ツール 0 件）の実装、`_fm_agent_os/observer/*` RPC、`_fm_agent_os/status` 反映、CLI 診断、`--disable-service observer` 着脱。
  - `E3-1` / `E3-6` / `E3-7` 拡張、ビルド・全体検証・SDK 除外クリーン `PATH` 観測。
  - 露出方式比較計測の知見・手順の `docs/cheatsheet/` 定着（環境依存の実 LLM 実行は条件付き）。
  - As-Built 文書同期。
- **省くもの（Out of Scope / 後続移管）**:
  - Web Workbench 上の大規模な新規ダッシュボード UI 構築（別プラン）。
  - エージェントのツール呼び出しへの自動介入・書き換え（`ToolAssist`、Step 5+）。
  - `Growth` / `BackgroundJobScheduler` の分離（Step 4）。
  - 別 `.exe` 分割・稼働中ホットマウント／アンマウント（1-exe Framekernel 原則）。
