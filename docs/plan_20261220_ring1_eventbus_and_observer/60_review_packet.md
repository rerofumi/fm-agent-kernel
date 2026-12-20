# 60. レビューパケット（60_review_packet.md）— Step 3: `SystemEventBus`（Plane 3）導入 ＋ `Observer` サービス実装 ＆ LLM 露出計測

- **プラン**: `docs/plan_20261220_ring1_eventbus_and_observer/`（区分: `Full`, 計画版 `r1`）
- **基準ソース版**: Git `HEAD` `cfbaba5`（9 パッケージ・コア固定 45 syscall）
- **対象ロードマップ**: [04_ring1_development_steps.md](../plan_20261220_ring1_service_architect/04_ring1_development_steps.md) §4（Step 3）

---

## 1. 何が変わるか（利用者・開発者への影響要約）

本プランは、Ring 1 Service アーキテクチャの **Step 3** として、サービス間およびコア〜サービス間を疎結合に繋ぐ **Plane 3 インプロセス `SystemEventBus`** を導入し、最初の実購読者である **監視専用 Ring 1 サービス `Observer`（`packages/agent_observer`・`exposureTier: hidden`・LLM ツール 0 件）** を追加します。

| 対象者 | 変わる操作・得られる結果 |
| :--- | :--- |
| **デーモン運用者 / CLI 利用者** | `_fm_agent_os/observer/summary`（および `reset`）RPC、`_fm_agent_os/status`（`serviceStatus.observer` 名前空間）、`acp_cli_client` の `/observer` スラッシュコマンドから、セッション／ペルソナ／サービス別のトークン消費・KV キャッシュヒット率・ページング統計・`INVALID_ARGS` 率・同一ツール反復呼び出し兆候・`kanban.*` / `shared_board.*` イベント件数をリアルタイム参照できます。`--disable-service observer` で既存サービスへ一切影響なく着脱できます（非マウント時は `-32601` Fail-Closed）。 |
| **Ring 2 / Ring 3 エージェント** | `Observer` は **LLM 公開コマンド 0 件（`hidden`）** であり、Segment 0 のツール定義・システム指示・推定トークン消費量への増分は **0** です（KV Prefix キャッシュ完全保護）。 |
| **FM Agent OS 開発者** | **Ring 0（`packages/agent_kernel/`）差分 0 行・コア固定 45 syscall 不変** のまま、`AuditLogSink` ラッパー（`EventBusAuditLogSink`）と `onTurnCompleted` 経由で `kernel.*` イベントを、また `kanban.*` / `shared_board.*` 主要イベントを `SystemEventBus` へ配信する基盤が整います（Step 4 の `Growth` 分離の直接の前提）。さらに `ExposureBenchmarkAnalyzer` と `docs/cheatsheet/ring1_tool_exposure_benchmarks.md` により `direct` vs `discoverable` の定量比較基盤が定着します。 |

---

## 2. 今回の範囲・対象外・主要制約

- **今回実装（`REQ-01`〜`REQ-08`）**:
  1. `packages/agent_runtime`: `SystemEventBus` / `ScopedEventBus` / `ServiceHostCore.eventBus`（JSON 互換・トピック所有権構造強制・FIFO 順序・購読者例外隔離 `stderr`・`dispose()` 解除）。
  2. コアイベント配信（`EventBusAuditLogSink` による `kernel.syscall.audited` / `kernel.llm.io`、`onTurnCompleted` による `kernel.turn.completed`）と **Ring 0 差分 0 行** 実証。
  3. 既存 Ring 1（`kanban.*` 17 種 / `shared_board.*` 5 種）の persistence-before-emit 配信（ACP 通知互換・`agent_observer` 参照 0 件）。
  4. 新規 `packages/agent_observer`（10 パッケージ化、`mountWith(core:)` 最小権限、`commands` 0 件、`ObserverAggregator` 有界メモリ集計、RPC・`serviceStatus.observer` ディープマージ・CLI `/observer`・`ServiceProfile.full` 登録＆着脱）。
  5. `ExposureBenchmarkAnalyzer` 決定論的テスト（`E1`）＋ `docs/cheatsheet/ring1_tool_exposure_benchmarks.md`（環境に応じ実 LLM `E2` または `EX`、根拠なき既定 Tier 変更なし）。
  6. `stage3_architecture_and_purity_test.dart`（`E3-1` 10 pkg / `E3-3` / `E3-4` / `E3-6` 3 Ring 1 相互非依存 / `E3-7`）、`mise run build`（3 `.exe`）＋ `mise run check` ＋ SDK 除外クリーン `PATH` 観測、As-Built 4 文書同期。
- **対象外 / 後続移管**:
  - `Growth` の Ring 1 分離・`BackgroundJobScheduler` 汎用化（**Step 4**）。
  - Web Workbench の大規模ダッシュボード UI（別プラン）、`ToolAssist`（Step 5+）、別 `.exe` 分割・稼働中ホットマウント。

---

## 3. 利用者の新たな判断事項

**新たな判断事項はなし**（要求整理・設計を通じて、目的・範囲・期待結果・維持条件を変える矛盾や未決 B は検出されていません）。

参考として、計画内で採用した主要な設計判断を以下へ要約します（詳細と不採用案は [40_specification.md](./40_specification.md) §6 を参照）：
1. **サービス別トピック所有権の構造強制**: `AcpServer` が `_ScopedSystemServiceHost` 経由でサービスごとの `ScopedEventBus(sourceServiceId: service.serviceId)` を注入し、`publish(topic, payload)` から `sourceServiceId` 引数を排除（なりすまし防止＋`SystemService.onMount` シグネチャ互換）。
2. **Ring 0 差分 0 行の実現**: `AuditLogger` に注入される既存 `AuditLogSink` を `agent_runtime` 側の `EventBusAuditLogSink` でラップし、永続化完了＋`SecretRedactor` 適用後のレコードのみ配信。
3. **`Observer` の独立パッケージ化**: `packages/agent_observer`（10 パッケージ構成）とし、`E3-6` による 3 Ring 1 サービス相互 import ゼロを機械強制。
4. **`_fm_agent_os/status` 名前空間分離**: `serviceStatus.observer` へ格納し、`SessionProcessRpcHandlers.onStatus` でディープマージ。

---

## 4. 未確認事項と影響（環境依存の境界）

- **実 LLM（ローカル Ollama 12B〜27B / クラウド API）の稼働・認証状態（`REQ-05` / `WP-3C`）**:
  - 実行環境に利用可能・認証済みの LLM がある場合は代表タスクを実測して `E2` として `docs/cheatsheet/ring1_tool_exposure_benchmarks.md` へ記録します。
  - 環境不在・未認証の場合は、決定論的 `ExposureBenchmarkAnalyzer` テスト（`E1`）を代替確認とし、未実測理由・残リスク・実測再開条件を **`EX`** として明記します。**未実測のまま既存の `kanban_*` / `shared_board_*` の既定 Tier 設定を推測で変更しません。**

---

## 5. 正本へのリンクと計画構成

| 文書 | 役割 |
| :--- | :--- |
| [10_claim.md](./10_claim.md) | 要望・背景・現行コード `cfbaba5` 事実確認 |
| [20_app_requirement.md](./20_app_requirement.md) | 利用場面 3 シナリオ・現行対比・範囲／対象外 |
| [30_requirement.md](./30_requirement.md) | `REQ-01`〜`REQ-08` 要求・受入条件・検証範囲正本 |
| [40_specification.md](./40_specification.md) | 全体構造・`D-2401`〜`D-2412` マップ・優先順位／失効規約 |
| [42_spec_eventbus_and_publishers.md](./42_spec_eventbus_and_publishers.md) | 詳細仕様 1（`D-2401`〜`D-2406`: `SystemEventBus`・コア・`kanban`/`shared_board`） |
| [42_spec_observer_and_benchmarks.md](./42_spec_observer_and_benchmarks.md) | 詳細仕様 2（`D-2407`〜`D-2412`: `Observer`・比較計測・`E3`・ビルド・As-Built） |
| [41_work_packages.md](./41_work_packages.md) | 4-Wave / 9 WP 分解・排他所有権マトリクス・既存モック追従表 |
| [50_review_notes.md](./50_review_notes.md) | 独立計画レビュー（`PT-05`）および差分再レビュー（`PT-07`）所見・残存阻害 0 件 |
| [env_manifest.md](./env_manifest.md) | 基準ソース版 `cfbaba5`・テスト資産・照合手段の環境宣言 |
| [90_status.md](./90_status.md) | 唯一の進捗正本 |
