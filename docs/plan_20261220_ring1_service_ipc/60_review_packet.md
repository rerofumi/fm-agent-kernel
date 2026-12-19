# 60. レビュー資料・判断事項・正本案内（60_review_packet.md）

- **プラン**: `docs/plan_20261220_ring1_service_ipc/`（区分: `Full`、計画初版 `r1`）
- **基準ソース版**: Git `HEAD` `53b2e3aea3049b26c69a3b444b6eb6a095aa86aa`（`packages/**` 未コミット変更 0 件）
- **進捗正本**: [90_status.md](./90_status.md)

---

## 1. 全体像：誰のどんな操作・結果が変わるか

本計画は、[04_ring1_development_steps.md](../plan_20261220_ring1_service_architect/04_ring1_development_steps.md) §2 に定めた **Step 1（Ring 1 Service 汎用 IPC 基盤の構築 ＋ `agent_kanban` 全 7 操作の単一 Manifest・正規名移行［案 A］）** の詳細施工計画です。

1. **FM Agent OS 基盤・サービス開発者にとっての変化**:
   - Ring 1 サービスがコマンドを増やすたびにカーネル側に個別 `SyscallDefinition` を登録し、カタログ・権限再スコープ（`_withKanbanScope`）・ACP 表示・プロンプトを多重編集していた構造を廃止します。
   - Ring 0 / コアのシステムコール数を **48 種（既存 45 種 ＋ `sys_service_list`, `sys_service_describe`, `sys_service_call`）に永久固定** し、以後のコマンド追加・変更は **当該サービスパッケージ内の `ServiceManifest` 1 箇所のみ** で完結します。
2. **LLM エージェント（ローカル Ollama 12B〜27B ＆ クラウドモデル）にとっての変化**:
   - 高頻度な カンバン 6 操作は正規のフラット型付きツール **`kanban_*`**（`kanban_board_list`, `kanban_board_get`, `kanban_board_update`, `kanban_board_transition`, `kanban_dispatch_card`, `kanban_task_stack`）として Segment 0 に公開され、`ProcessRunner` 直前の `ToolCallNormalizer` が 1 回だけ `sys_service_call` へ変換して `SyscallGate` を単一通過します（二重 Gate・二重 Quota 消費なし、会話履歴の `toolName` ペアリング完全維持）。
   - 低頻度の **`board_reorder`** は `exposureTier: discoverable` として Segment 0 の個別スキーマ展開から外し、必要時のみ `sys_service_describe(service: "kanban", command: "board_reorder")` → `sys_service_call` で **Segment 2 に仕様取得** します（セッション途中の Segment 0 書き換えゼロ＝Prefix KV キャッシュ 100% 維持）。
   - 旧名（`sys_board_*`, `sys_dispatch_card`, `sys_task_stack`）はすべて `legacyAliases` として透過受理され（Segment 0 への二重露出は禁止）、保存済みセッション復元や旧名呼び出しも壊れません。
3. **CLI・Web Workbench・外部 ACP クライアント利用者にとっての変化**:
   - 単一 `agent_os_daemon.exe` を含む **現行 3 `.exe` 配布形態**、`--no-kanban`、CLI `/kanban`・`/stack`、Web Workbench（`board_*` 15 種・`stack_*` 5 種・`board_event`）はワイヤ変更なしで 100% 互換維持されます。
   - `acp_cli_client context inspect [--json]` と `_fm_agent_os/status` に `mountedServices`（ID、バージョン、Tier 別コマンド数、付与 `'svc:*'` 権限）が追加され、マウント状態が一目で診断できるようになります。

---

## 2. 現在の範囲（In-Scope）・対象外（Out-of-Scope）・主要な制約

### 2.1 今回の範囲（Step 1 In-Scope：`REQ-01`〜`REQ-10`）
- **Ring 0 汎用 Service Call と 5 不変条件（`REQ-01`）**: `ServiceCommandResolver` 純粋契約、固定 3 syscall（コア 48 種固定）、① `'svc:$serviceId'` 自動強制、② Stage 1 宛先ロック＋Stage 3 Hook Target Lock（`HOOK_TARGET_MUTATION_FORBIDDEN`）、③ `allow_always` 署名名前空間隔離、④ `sys_request_approval` 共通正規化、⑤ `syscalls.jsonl` 構造化帰属（`serviceId`, `serviceCommand`, `invokedViaAlias`）。
- **Manifest・Registry・ランタイム整合（`REQ-02`〜`REQ-04`）**: 単一ソース `ServiceManifest`、`ServiceRegistry`（起動時 Fail-Fast 衝突検査・`serviceId` 昇順合成・逆順 `dispose`）、3 Tier 投影、`ToolCallNormalizer`、`LeadingPassStreamGate` `(toolName, args)` 述語化、`AcpEventMapper` 3 経路統一表示、`appliedServiceIds` 明示的冪等ガード、セッションポリシー競合検出、復元／`/reload`／`workspace_switch` 失効再構成。
- **`agent_kanban` 完全移行とプロンプト・スキル同期（`REQ-05`, `REQ-06`）**: 全 7 操作の単一 Manifest 化（6 `direct` `kanban_*` ＋ `board_reorder` `discoverable` ＋ 7 `legacyAliases`）、`_withKanbanScope` 撤去、`BoardLearningHooks` 封筒対応、`KanbanPrompts` および `{misc,.agent_os}/skills/` 全 6 ファイルの正規名更新。
- **複数サービス共存実証・純粋性／JSON 往復検査・AOT・現行文書同期（`REQ-07`〜`REQ-10`）**: 軽量テストモック 2 種（同名コマンド保持 `MockNotesService` ＋ 0 可視コマンド `MockSilentTelemetryService`）との 3 サービス共存テスト、`mountedServices` 診断、`E3-6` 拡張＋Manifest JSON ラウンドトリップ検査、先行 `mise run build`（3 `.exe`）→ `mise run check` → クリーン `PATH` 実測、現行 5 文書（`docs/{architect,service_architect,ref_kernel,ref_cli,ref_app}.md`）As-Built 同期。

### 2.2 今回の対象外（Step 2〜4 後続移管・対象外）
- `SharedBoard`（`sys_shared_board_*`）の別パッケージ分離（→ **Step 2**）
- インプロセス `SystemEventBus`（Plane 3）導入と学習フック疎結合化（→ **Step 3 / Step 4**）
- `SystemServiceHost` の全面狭小ファサード分割および CLI `--profile` / `--enable-service` / `--disable-service` 追加（→ **Step 2**）
- `Observer` / `Growth` 本番実装、別 `.exe` 分割、稼働中ホットマウント、新規性能数値目標、外部商用 LLM 実課金通信テスト

### 2.3 主要な適用制約
- 既存 8 パッケージ単方向 DAG・Pure-Wire `agent_workbench`（`E3-4`）・コア 5 パッケージのカンバン非依存（`E3-6`）・デーモン `stdout` 100% NDJSON 純粋性（`E3-3`）・`JjDriver` 単一ミューテックス直列化（`E3-2`）・全 WP 境界での全 8 パッケージ `dart analyze` エラー／警告 0 件を厳守します。

---

## 3. 利用者の判断事項と未確認事項

### 3.1 新たな利用者判断の要否
- **実装開始前に追加で必要な利用者判断は `0 件` です**（1-exe 維持、Step 1 スコープ境界、案 A による `agent_kanban` 正規名移行完結は事前合意済み）。
- なお、事前確認で選択肢として挙げていた **`board_reorder` の Exposure Tier 配置** については、全リポジトリ実コード・プロンプト・スキル照合の結果（プロンプト・全スキル・Web Workbench LLM ターンでの参照が **0 件** であり、UI 順列変更は Plane 2 `_fm_agent_os/board_reorder` RPC を使用している事実）に基づき、以下の推奨案を採用して計画へ織り込んでいます（異論がなければこのまま実装へ進めます）：
  - **採用案（推奨）**: 高頻度 6 操作を `direct`（`kanban_*`）、低頻度 `board_reorder` を **`discoverable`**（`sys_service_describe` → `sys_service_call` で利用、かつ `legacyAliases: ['sys_board_reorder']` で旧名直接呼び出しも 100% 互換受理）とする。
  - **理由と影響**: 既存ワークフローへの悪影響がゼロのまま Segment 0 スキーマトークンを節約でき、かつ本番サービス上で `direct` と `discoverable` の両経路を Step 1 から実戦検証できるため。
  - **代案**: 全 7 操作すべてを `direct`（`kanban_board_reorder` も常時 Segment 0 展開）にする案（ただし本番サービスで `discoverable` を使うコマンドが 0 件になるため非推奨）。

### 3.2 未確認事項と影響
- **未解消の技術的不確実性（分類 A）および判断待ち（分類 B）は `0 件`** です（先行調査 WP なし、`WP-1` から直ちに実装着手可能）。

---

## 4. 計画正本ドキュメント一覧への案内

| 文書 | 役割・確認ポイント |
| :--- | :--- |
| [10_claim.md](./10_claim.md) | 背景課題、1-exe × 案 A の合意方針、現行コード（`53b2e3ae`）全数調査の事実 |
| [20_app_requirement.md](./20_app_requirement.md) | 4 つの代表利用場面（現行 vs 変更後）、Kanban 全 7 操作の Tier・正規名・`legacyAliases` 確定表、スキル同期範囲 |
| [30_requirement.md](./30_requirement.md) | **受入条件の正本**：`REQ-01`〜`REQ-10`、維持条件、後続移管一覧、検証範囲（正常・異常・失効時） |
| [40_specification.md](./40_specification.md) | **全体設計・設計 ID 正本**：アーキテクチャ図、`D-2201`〜`D-2221` カタログ、優先順位・5 不変条件・失効時挙動、変更ファイルマップ |
| [42_spec_ring0_service_ipc_and_gate.md](./42_spec_ring0_service_ipc_and_gate.md) | Ring 0 `ServiceCommandResolver`、固定 3 syscall、Stage 1〜8 評価・Hook Target Lock・承認署名・構造化監査詳細 |
| [42_spec_manifest_registry_and_runtime.md](./42_spec_manifest_registry_and_runtime.md) | `ServiceManifest`、`ServiceRegistry` Fail-Fast 検査、3 Tier 投影、`ToolCallNormalizer` と `VirtualContextMemory` 整合、`LeadingPassStreamGate`、`appliedServiceIds`・復元／切替契約 |
| [42_spec_kanban_migration_acp_and_verification.md](./42_spec_kanban_migration_acp_and_verification.md) | `KanbanSystemService` 単一 Manifest、`BoardLearningHooks` 封筒対応、`AcpEventMapper` 3 経路表示、`mountedServices` 診断、スキル更新箇所、モック 2 種・`E3-6`・AOT・現行 5 文書同期 |
| [41_work_packages.md](./41_work_packages.md) | **実施手順正本**：4-Wave / 7 WP（`WP-1`〜`WP-4B`）、過渡コンパイル安全境界、排他ファイル所有権（`WP-3A` ∥ `WP-3B`）、REQ / `D-22xx` 完全トレース表 |
| [50_review_notes.md](./50_review_notes.md) | 独立計画レビュー（`PT-04`）の所見・採否・解消記録 |
| [env_manifest.md](./env_manifest.md) | 基準コミット、対象ファイル数（`lib` 337 / `test` 195）、計画文書および AOT 3 `.exe` のサイズ・SHA-256 |
| [90_status.md](./90_status.md) | 唯一の進捗管理正本 |

---

## 5. 今回固有の重点確認ポイント（実装・受け入れ時）

1. **`CardImplementationTrackerHook` の `sys_service_call` 封筒対応（`WP-3A` / `[D-2214]`）**: `kanban_task_stack` が正規化後に `sys_service_call(service: 'kanban', command: 'task_stack')` として Hook を通過しても、実装者記録（職務分掌ガードの根拠）が欠落しないこと。
2. **`VirtualContextMemory` の `tool_call` / `tool_result` ペアリング（`WP-2` / `[D-2210]`）**: Gate 入力のみを `sys_service_call` に変換し、会話履歴には LLM が呼んだ元のツール名を保持して全プロバイダ投影が破綻しないこと。
3. **AOT 先行再ビルド順序（`WP-4A` / `[D-2220]`）**: 古い `build/*.exe` の誤検査を防ぐため、必ず **`mise run build` を先に実行してから** `stage3_architecture_and_purity_test.dart` と `mise run check` を回すこと。
