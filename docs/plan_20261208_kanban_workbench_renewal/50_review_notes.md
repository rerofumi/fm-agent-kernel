# 50. Review Notes: ACP カンバンワークベンチ全面リニューアル（`PT-04` 初回独立計画レビュー ＆ `PT-06` 独立差分再レビュー）

## 1. レビューメタ情報・判定サマリ

- **対象プラン**: `docs/plan_20261208_kanban_workbench_renewal/`（区分: `Full`、指摘対応モード: `通常`）
- **対象作業 ID**: `PT-04`（初回独立計画レビュー）→ `PT-06`（`PT-05a` / `PT-05b` 改訂差分の独立再レビュー）
- **レビュー担当**: `fm-dev-reviewer`（独立検証専門役）
- **基準ソース版**: Git HEAD `f9729a4fbbd6dd7965da2b2c1c380797009baaf3`
- **次に進みたい工程**: `PT-07`（計画 `ready` 確定）→ `fm-dev-implement` による `WP-1`〜`WP-7` 実装・検証工程への移行
- **確認対象資料**:
  - 利用者要望・事前合意ベース: `acp_kanban_app_renewal_requirements.md`
  - 要求定義: `10_claim.md`, `20_app_requirement.md`, `30_requirement.md`（`REQ-01`〜`REQ-10`, `U-01`〜`U-05`, `A-01`〜`A-06`）
  - 設計仕様: `40_specification.md`, `42_spec_domain_drivers_and_runtime.md`（`D-1401`〜`D-1410`）, `42_spec_acp_and_workbench_server.md`（`D-1411`〜`D-1417`）, `42_spec_web_ui_and_markdown.md`（`D-1418`〜`D-1424`）
  - 作業分解計画: `41_work_packages.md`（`WP-1`〜`WP-7`）
  - 進捗正本（参照）: `90_status.md`
- **照合した実コード・機械テスト（`Evidence class: E1` 静的検査・実コード契約照合）**:
  - `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（`E3-1`〜`E3-5`）
  - `packages/agent_acp/test/acp_server_test.dart`（`"const allowedUpdateKeys"`）
  - `packages/agent_domain/lib/src/{board_card,persona_manifest,execution_roots,session_key}.dart`
  - `packages/agent_drivers/lib/src/board/{board_card_store,board_card_markdown_codec}.dart`, `lib/src/context/persona_context_loader.dart`, `lib/src/fs/{host_fs_driver,fs_syscalls}.dart`, `lib/src/jj/{jj_driver,jj_syscalls}.dart`, `lib/src/exec/{win32_job_exec_driver,sys_exec_classifier}.dart`
  - `packages/agent_kernel/lib/src/syscall_gate.dart`
  - `packages/agent_runtime/lib/src/{actor_session_manager,kernel_bootstrap,background_job_scheduler,persona_inspection_service,context_inspection_service,process_syscalls,process_runner,task_bound_turn_runner,sub_agent_worker}.dart`, `lib/src/bootstrap/{session_context_compiler,bootstrap_config}.dart`, `lib/src/board/{workspace_task_ledger,board_coordinator,board_event_bus_runner,persona_board_syscalls}.dart`
  - `packages/agent_acp/lib/src/{acp_server,acp_event_mapper}.dart`, `lib/src/server/{acp_rpc_params,board_rpc_handlers,context_growth_rpc_handlers,session_rpc_handlers}.dart`
  - `packages/agent_workbench/lib/src/{kanban_acp_bridge,kanban_server,kanban_csrf}.dart`, `tool/embed_web_assets.dart`, `web/js/{01_state_and_api,03_pane_kanban_board}.js`, `test/{kanban_workbench_ui_test,kanban_unit_and_security_test}.dart`

### 最新判定サマリ（`PT-06` 独立差分再レビュー完了時点）

| 指摘レベル | 初回 (`PT-04`) | 残存 (`PT-06`) | 所見 ID と状態 | 進行への影響 |
| --- | ---: | ---: | --- | --- |
| `Critical` | 0 件 | **0 件** | なし | セキュリティ境界崩壊・データ破壊・重大な安全性欠陥なし |
| `Must-fix` | 5 件 | **0 件** | `RV-001`〜`RV-005`（**全 5 件 `PT-05a` / `PT-05b` にて解消確認済み**） | **進行阻害事項 `0` 件（計画 `ready` 確定・`WP-1` から直ちに実装開始可能）** |
| `Suggest` | 2 件 | **0 件（阻害なし）** | `RV-007`（`PT-05a`/`PT-05b` で解消済み）、`RV-006`（通常モード規約に従い記録保持・見送り） | `ready` 進行阻害なし |

- **最新総合結論（`PT-06`）**: **承認（計画 `ready` 進行可 — `implement` 工程へ移行し `WP-1` から直ちに開始可能）**
  - `PT-05a`（`40_specification.md`, `42_spec_domain_drivers_and_runtime.md`, `42_spec_acp_and_workbench_server.md`）および `PT-05b`（`41_work_packages.md`）の改訂差分を実コード契約と再照合した結果、初回レビューの `Must-fix` 全 5 件（`RV-001`〜`RV-005`）および `Suggest` `RV-007` が新たな矛盾・ロック競合・設計 ID 重複・ファイル所有権重複を生むことなく完全に解消されていることを確認した（詳細は §6 参照）。

<details>
<summary>参考：初回レビュー（`PT-04`）時点の判定サマリ記録（履歴保持）</summary>

| 指摘レベル | 件数 | 所見 ID | 進行への影響 |
| --- | ---: | --- | --- |
| `Critical` | **0 件** | なし | セキュリティ境界崩壊・データ破壊・重大な安全性欠陥はなし |
| `Must-fix` | **5 件** | `RV-001`, `RV-002`, `RV-003`, `RV-004`, `RV-005` | **実装工程（`implement`）移行前に設計書・WP 分解の部分改訂が必要** |
| `Suggest` | **2 件** | `RV-006`, `RV-007` | 任意改善提案（`ready` 進行阻害事項としない） |

- **初回総合結論（`PT-04`）**: **条件付き差し戻し（計画文書の部分改訂後に `ready` 移行可能）**
  - 利用者要望（「やりたいこと」11 項目＋「UI要求」9 項目）、事前確定合意 `U-01`〜`U-05`、技術境界 `A-01`〜`A-06`、ID 一意性（`REQ-01`〜`REQ-10` / `D-1401`〜`D-1424` / `WP-1`〜`WP-7`）、および Stage 3 純粋性・セキュリティ境界（`E3-1`〜`E3-5`）への適合は極めて高い水準で整理されている。利用者判断待ちの未決事項（区分 B）も `0` 件である。
  - 一方、実コードのクラス構造・必須権限・イベント配線・`WP` 排他ファイル境界と突き合わせた結果、**そのまま実装に入るとコンパイル不能・`EPERM` 権限拒否・動的切替後の旧リポジトリ誤参照・Mode A 履歴消失・`[PASS]` チャンク漏洩を引き起こす具体的な不一致が 5 件（`RV-001`〜`RV-005`）** 確認された。
  - `fm-dev-architect`（`42_spec_domain_drivers_and_runtime.md`, `42_spec_acp_and_workbench_server.md`）および `fm-dev-taskplanner`（`41_work_packages.md`）にて該当箇所を差分改訂し、差分再レビューで解消を確認した上で `PT-05`（`ready` 確定）へ進むべきである。（なお `WP-1` の範囲自体は `RV-004` のストリーム ID 規則確認を除き独立しているが、通常モード規約に従い計画全体の `Must-fix` 解消後に `ready` とする。）

</details>

---

## 2. 網羅性・ID 一意性・セキュリティ境界・検証可能性の確認記録

### 2.1 利用者要望・事前合意（`U-01`〜`U-05`）のトレーサビリティ照合

| 確認項目 | 要求・設計・WP への反映状況 | 判定 |
| --- | --- | --- |
| 初回要望「やりたいこと」11 項目＋「UI要求」9 項目 | `10_claim.md` §1〜§2 → `20_app_requirement.md` §3〜§6 → `30_requirement.md` `REQ-01`〜`REQ-10` へ縮小・脱落なく全項目転記済み。将来拡張と今回実装の混同なし（全 `REQ-01`〜`REQ-10` が `今回実装`）。 | 適合 |
| `U-01` グループチャット進行規則 | `@mention` 連鎖優先＋未指名停止時の参加メンバー順ラウンドロビン発言意思チェック＋全員 `PASS` 自然収束＋`maxBotTurns`（既定 `6`, 上限 `12`）安全上限が `REQ-04`・`[D-1407]`・`[D-1415]`・`[D-1420]` に一貫定義（※`[PASS]` ストリーム抑制の実装境界のみ `RV-005` で要明確化）。 | 条件付適合（`RV-005`） |
| `U-02` タスク分解提案プレビュー一括起票 | Bot 構造化分解案提示 → チャット上プレビューカード編集・取捨選択 → 確認後の一括 `Backlog` 起票（`dependsOnCardIds` 循環検査付き）が `REQ-04` #3・`[D-1413]`・`[D-1420]` に一貫定義（※グループチャット中の Bot 直接 `sys_dispatch_card` 権限のみ `RV-001` で要修正）。 | 条件付適合（`RV-001`） |
| `U-03` 横 1 列 6 カラム＆独立 `Blocked` カラム集約 | `Backlog` / `Ready` / `In Progress` / `Review` / `Blocked` / `Done` の横 1 列 6 カラム構成、`waitingHuman` / `conflict` / `failed` の独立 `Blocked` カラム集約とサブステータスバッジ表示が `REQ-05`・`[D-1401]`・`[D-1421]` に一貫定義。 | 適合（`RV-006` 補足） |
| `U-04` Bot 共有テキストボード | `<botHome>/.agent/shared/<slug>.md` への複数 Markdown 保存・過去文書一覧呼び出し・履歴比較対象外（最新上書きのみ）・カード/チャットへのワンクリック参照挿入が `REQ-07`・`[D-1404]`・`[D-1414]`・`[D-1422]` に一貫定義。 | 適合 |
| `U-05` 統一 3 ペイン＆Mode A 縮退表示・Bot 接続導線 | `260px \| 1fr \| 440px`（折り畳み時 `44px`）統一 3 ペイン、Mode A 時の空状態案内＋シングルチャット維持＋`Bot フォルダを接続...` 動的昇格導線が `REQ-01`・`[D-1411]`・`[D-1418]`・`[D-1419]` に一貫定義（※ランタイム動的昇格の内部実装は `RV-002`、Mode A 履歴保存は `RV-004` で要修正）。 | 条件付適合（`RV-002`, `RV-004`） |

### 2.2 ID 一意性・相互参照・検証可能性照合

- **要求 ID**: `REQ-01`〜`REQ-10`（全 10 件、`30_requirement.md` で重複・欠番なし、`90_status.md` 要求一覧と完全一致）。
- **設計項目 ID**: `D-1401`〜`D-1424`（全 24 件、`42_spec_domain_drivers_and_runtime.md` に `D-1401`〜`D-1410`、`42_spec_acp_and_workbench_server.md` に `D-1411`〜`D-1417`、`42_spec_web_ui_and_markdown.md` に `D-1418`〜`D-1424` が各 1 回ずつ一意に定義、`40_specification.md` §7・`41_work_packages.md`・`90_status.md` と完全一致）。
- **Work Package ID**: `WP-1`〜`WP-7`（全 7 件、`41_work_packages.md` と `90_status.md` で完全一致）。
- **受入検証網羅性（`WP-7`）**: `30_requirement.md` の全 `REQ-01`〜`REQ-10` について `Evidence class`（`E1` / `E2` / `E3`）が `41_work_packages.md` §5（`WP-7`）の自動テストスイートおよび実機ブラウザ・永続化スモーク手順に対応付けられている。

### 2.3 セキュリティ・アーキテクチャ純粋性境界（`E3-1`〜`E3-5`）の照合

- **`E3-1`〜`E3-3`（パッケージ依存純粋性）**: `agent_workbench` は `agent_domain` / `agent_kernel` / `agent_drivers` / `agent_runtime` / `agent_acp` に一切依存せず、`dart:io` + JSON-RPC ブリッジに閉じた設計を維持（`packages/agent_acp/test/stage3_architecture_and_purity_test.dart:"Forbidden dependency"` に適合）。
- **`E3-4`（ゼロ外部 CDN・単一生成アセット・リンク安全化）**: `packages/agent_acp/test/stage3_architecture_and_purity_test.dart:"RegExp(r'https?://', caseSensitive: false)"` は `kanban_ui_assets.dart` 全文に `http://` / `https://` が 1 文字でも含まれると失敗する。これに対し `[D-1418]`（`tool/embed_web_assets.dart` による単一 `kanban_ui_assets.dart` 生成＋ビルド時 `https?://` / `.innerHTML` 混入即失敗ガード）および `[D-1423]`（スキーム判定を `'http' + '://'` 分割リテラルまたは `URL.protocol === 'http:'` で実装する明示規約）により、`E3-4` 違反を確実に防止している。
- **CSRF / Origin 境界**: 新設 `GET` / `POST` エンドポイントすべてを既存の `/api/` プレフィックス配下に配置しており、`packages/agent_workbench/lib/src/kanban_server.dart:"if (path.startsWith('/api/'))"` の `KanbanCsrfGuard.validateApiRequest`（`GET` を含む全 `/api/*` で `X-Kanban-Token` + Host/Origin 検証必須）がそのまま適用される。
- **VFS ACL・職務分掌境界**:
  - `.agent/shared/` は Read/Write 許可、`.agent/board/` および `personas/` は引き続き `VfsAclRule.denyAll` で直接ファイル改ざんを遮断（`[D-1404]`）。
  - カード編集・移動（`[D-1402]`）において `implementedByPersonaIds` は追記専用で削除・上書き不可、かつ `review -> done` の独立レビュアー検証（`BoardCoordinator` 職務分掌）はバイパス不可のまま維持されている。

---

## 3. 代表シナリオ・反例・状態失効後の追跡結果

計画レビューにあたり、以下の代表シナリオおよび独立に導出した反例を実コードの制御フロー上で追跡した。

| # | シナリオ / 反例 | 実コード上の追跡結果 | 判定 / 関連所見 |
| --- | --- | --- | --- |
| S1 | **反例**: グループチャット中にユーザーが「今の議論をタスクカードにして起票して」と依頼し、Bot が `sys_dispatch_card`（または `sys_board_transition`）を呼び出す（`REQ-04` #3, `REQ-06` #2） | `[D-1407]` で `CSpace` から `CapRight.vcsTx` を外しているため、`filterToolSchemasForPcb` でツールスキーマ自体が除外され、万一呼んでも `SyscallGate` が `EPERM` で拒否する。さらに新設ボード・共有テキスト syscall が `process_syscalls.dart` に未登録だと相談セッションや Ring 3 子ワーカーへ変更系ツールが漏洩する。 | **NG (`RV-001`)** |
| S2 | **反例**: `--bot-home` なし（Mode A）で起動後、UI から `Bot フォルダを接続...` で `botHome` を動的接続する（`U-05`, `REQ-01` #3）、または `cwd` を `<repoA>` から `<repoB>` へ切り替えた直後にチャットで `sys_jj_status` を呼ぶ（`REQ-02` #1, #2） | `KernelBootstrap` の `final ExecutionRoots executionRoots` と `final JjDriver jjDriver`（および `Win32JobExecDriver.classifier`, `AcpEventMapper._namespace`, `VfsCleanPage`）が旧生成時の値に固定されているため、インプレース `rebindWorkspace` では Bot 用 syscall が `BOT_MODE_REQUIRED` のまま失敗し、`sys_jj_status` も旧 `<repoA>` を参照し続ける。 | **NG (`RV-002`)** |
| S3 | **反例**: `In Progress` 実行中のカードに対して UI/Bot から `board_update` を呼ぶ、または実行中カードが `recordRunFailure` / `markCardConflict` で `Blocked` に落ちた際のチャット自動通知を確認する（`REQ-05` #5, `REQ-06` #3） | `BoardEventBusRunner` に `isCardActive` メソッドが存在せず、`board_event_bus_runner.dart` が `WP-2` の編集対象外のため `WP-2` がコンパイルできない。また `BoardEventBusRunner` は `BoardCoordinator` を経由せず `ledger.markCardConflict` / `ledger.recordRunFailure` を直接呼ぶため、`BoardCoordinator` フックだけでは異常停止通知が欠落する。 | **NG (`RV-003`)** |
| S4 | **状態失効・反例**: Mode A でシングルチャットを行った後にブラウザをリロード／デーモンを再起動する（`REQ-01` #3, `REQ-03` #2）、またはシングルチャット中に `@reviewer` を含む文章を送信する（`40` §3.3） | Mode A の `contextId` は `'session:<id>'` のため、`contextId.startsWith('chat:')` 条件だと `ChatTimelineStore` に保存されずリロードで履歴が消える。また既存 `SessionRpcHandlers.onSessionPrompt` / `KanbanAcpBridge.sendChatPrompt` の先頭 `@mention` 分岐が残るとシングルチャットでも別 Bot へ勝手にルーティングされる。 | **NG (`RV-004`)** |
| S5 | **反例**: グループチャットのラウンドロビン発言意思チェックで 3 体の Bot が順番に `[PASS]` を返す（`U-01`, `REQ-04` #1c） | `AcpServer.customizeBootstrapConfig` が `onLlmStreamEvent` を `AcpEventMapper.onLlmStreamEvent` に直結しているため、`WP-3`（`agent_runtime`）単体では LLM チャンク送信を止められず、`WP-4` 側にも `[PASS]` 保留ゲートタスクがないため `[PASS]` バブルが UI に流出する。 | **NG (`RV-005`)** |
| S6 | **ロック反例**: グループチャット中またはカード実行中に `sys_board_update` / `sys_board_reorder` と `BoardEventBusRunner` の状態遷移が同時競合する | `WorkspaceTaskLedger._cardMutex`（非再入 `AsyncMutex`）のクリティカルセクション内で同 `ledger` の公開メソッドを再帰呼び出ししない内部ヘルパー構成（既存の `_readCardUnlocked` / `_writeCardUnlocked` パターン）を守ればデッドロックしない。`RV-003` の通知フックも `_cardMutex` 解放後に `ChatTimelineStore` へ非同期追記することでロック順序逆転を防げる。 | 適合（`RV-003` 反映時） |
| S7 | **状態失効**: グループチャット連鎖中・カード実行中にユーザーが停止ボタン（キャンセル）を押下、または `cwd` 動的切替を実行する | グループチャットは `GroupChatOrchestrator.cancelActiveChain` が自身の `CancelToken` と現在実行中 `ManagedActorSession` のみをキャンセルし、`card:<cardId>:*` セッションには波及しない。`cwd` 切替時は `hasActiveCardRuns` 検査で事前拒否（警告返却）されるため実行中カードの jj workspace を破壊しない。 | 適合 |
| S8 | **状態失効**: デーモン強制終了・再起動後のチャット履歴・ボード・共有テキスト・プロファイル設定の復元（`REQ-01`〜`REQ-08`） | カード（`.agent/board/cards/*.md`）、共有テキスト（`.agent/shared/*.md`）、プロファイル（`personas/<id>/*`）、チャットタイムライン（`<stateRoot>/chat_timelines/<streamKey>.jsonl`）がいずれもアトミック書き込み（`.tmp` + rename または mutex 直列追記）でディスク永続化され、`RV-004` 修正により Mode A を含め再起動後に完全復元される。 | 適合（`RV-004` 反映時） |

---

## 4. レビュー所見一覧（`RV-001`〜`RV-007`）

### `RV-001` [`Must-fix`] グループチャット `[D-1407]` の `CSpace` 権限と `sys_dispatch_card` / `sys_board_transition` 必須権限（`CapRight.vcsTx`）の実コード不一致、および `process_syscalls.dart` の WP 所有権漏れ

- **指摘レベル**: `Must-fix`
- **分類 / 対象版 / 対象箇所**:
  - 分類: 実コード契約不整合・WP 排他ファイル所有権漏れ
  - 対象版: Git HEAD `f9729a4fbbd6dd7965da2b2c1c380797009baaf3`
  - 対象文書・ID:
    - `docs/plan_20261208_kanban_workbench_renewal/42_spec_domain_drivers_and_runtime.md`（`D-1403`, `D-1404`, `D-1407`）
    - `docs/plan_20261208_kanban_workbench_renewal/41_work_packages.md`（`WP-2`, `WP-3` 変更対象ファイル一覧）
    - 関連要求: `REQ-04`（受入条件 #2, #3）, `REQ-06`（受入条件 #2）, `REQ-07`（受入条件 #3）
- **Evidence class / Evidence**: `E1`（実コード契約照合）
  1. `docs/plan_20261208_kanban_workbench_renewal/42_spec_domain_drivers_and_runtime.md:"グループチャットセッションの PCB / CSpace を {CapRight.read, CapRight.vcsRead, CapRight.llmInfer, CapRight.memManage}（ワークスペース書込 CapRight.write / CapRight.exec / CapRight.vcsTx 除外）に制限"`（L316-317）および `docs/plan_20261208_kanban_workbench_renewal/41_work_packages.md:"isGroupChatSession フラグを追加し、ワークスペース直接書込ツールを除外（読取・相談・ボード起票・共有テキスト操作のみ許可）"`（L273）では、`CapRight.vcsTx` を除外した上でグループチャットから `sys_dispatch_card`（および `[D-1403]` のチャットからの実行開始 `sys_board_transition`）を呼び出せる前提になっている。
  2. しかし実コード `packages/agent_runtime/lib/src/board/persona_board_syscalls.dart:"name: 'sys_dispatch_card'"` 直下の `"requiredRight: CapRight.vcsTx"`（L884-887）、同 `"name: 'sys_board_transition'"` 直下の `"requiredRight: CapRight.vcsTx"`（L1208-1210）、および `packages/agent_runtime/lib/src/process_syscalls.dart:"'sys_dispatch_card': CapRight.vcsTx"`（L48-49）では、これらボード操作ツールの必須権限は `CapRight.vcsTx` である。`CSpace` から `CapRight.vcsTx` を外すと、`filterToolSchemasForPcb` でツールスキーマから除外され、呼び出し時も `packages/agent_kernel/lib/src/syscall_gate.dart:"hasRight( pcb.cspace, definition.requiredRight )"` 相当の権限検査で `EPERM` 拒否される。
  3. さらに、ツール権限マップ `defaultSyscallRequiredRights` と PCB 別スキーマフィルタ `filterToolSchemasForPcb` を定義している `packages/agent_runtime/lib/src/process_syscalls.dart:"List<LlmToolSchema> filterToolSchemasForPcb"`（L20-160）が、`41_work_packages.md` の `WP-2`・`WP-3` いずれの変更対象ファイルにも含まれていない。`process_syscalls.dart` を更新しないと以下の不具合が連鎖する：
     - 新設ツール `sys_board_list` / `sys_board_update` / `sys_board_reorder`（`[D-1403]`）および `sys_shared_board_list` / `sys_shared_board_read` / `sys_shared_board_write`（`[D-1404]`）が `isConsultSession` 除外リスト（`process_syscalls.dart:"if (isConsultSession)"` L92-104）および `ProtectionRing.ring3` 除外リスト（`process_syscalls.dart:"if (pcb.ring == ProtectionRing.ring3)"` L117-153）に登録されず、Read-Only であるべき `sys_consult_persona` 相談セッションや Ring 3 サブワーカーに変更系ツール（`sys_board_update`, `sys_board_reorder`, `sys_shared_board_write`）が漏洩する（`[D-1403]`・`[D-1404]` 違反）。
     - グループチャットセッション（`isGroupChatSession: true`）で `sys_request_input` / `sys_report_blocked`（`requiredRight: CapRight.llmInfer`）や `sys_jj_new_tx` / `sys_jj_squash` / `sys_jj_rollback`（`CapRight.vcsTx` を残す場合）を `filterToolSchemasForPcb`（およびゲート）で明示除外しないと、議論中に Bot が `ProcessState.suspended` で停止したり jj トランザクションを開始したりできてしまう。
- **未実施・未解決**: 計画文書上の権限設計・WP ファイル割当の未整合（実コード未変更）。
- **次の作業への影響**: `WP-2` / `WP-3` の実装時にグループチャットからのカード起票・実行開始（`REQ-04` #3, `REQ-06` #2）が動作しないか、`process_syscalls.dart` の編集権限不足で進行停止する。
- **対応候補**:
  1. `[D-1407]` において、`isGroupChatSession: true` 時の権限制御を明確化する：
     - 方式 A（推奨）: `CSpace` にはボード操作に必要な `CapRight.vcsTx`（および共有テキスト書込 `sys_shared_board_write` の `requiredRight` — `CapRight.vcsTx` または専用扱いを `[D-1404]` で明記）を保持させた上で、`KernelBootstrap` の登録 syscall 絞り込みおよび `process_syscalls.dart` の `filterToolSchemasForPcb(..., isGroupChatSession: ...)` にて、ワークスペース変更系（`sys_write_file`, `sys_patch_file`, `sys_exec`, `sys_jj_new_tx`, `sys_jj_squash`, `sys_jj_rollback`, `sys_spawn_worker`）およびプロセス中断系（`sys_request_input`, `sys_report_blocked`, `sys_board_submit_review`, `sys_board_approve`, `sys_board_reject`）を明示的に除外・拒否する。（※もし `sys_shared_board_write` の `requiredRight` を `CapRight.write` にする場合は、`CapRight.write` ではなく `CapRight.vcsTx` にするか syscall 登録側でワークスペース書込 syscall 自体を未登録にすること。`CSpace` から `CapRight.write` を外すと `CapRight.write` 必須の `sys_shared_board_write` も `EPERM` になる点に注意。）
  2. `[D-1403]`・`[D-1404]` に新設 6 ツールの `requiredRight` と、`isConsultSession`（変更系 `sys_board_update` / `sys_board_reorder` / `sys_shared_board_write` を禁止、読取系は許可または全ボード変更禁止）および `ProtectionRing.ring3` でのフィルタ規則を明記する。
  3. `41_work_packages.md` で `packages/agent_runtime/lib/src/process_syscalls.dart` の所有権を `WP-2`（または `WP-3`、競合防止のため一方に集約するか `WP-2` で新設 6 ツール登録 → `WP-3` で `isGroupChatSession` 追加の直列依存を明記；現在 `WP-3` は `WP-1` のみ依存で `WP-2` と並列設定なので、`WP-3` の依存に `WP-2` を追加するか、`isGroupChatSession` 用のフィルタ関数引数を `WP-2` で先行定義しておく）へ割り当てる。
- **解消を確認する方法**: `42_spec_domain_drivers_and_runtime.md`（`D-1403`, `D-1404`, `D-1407`）の全ツール `requiredRight` と `CSpace` が矛盾なく一致し、`41_work_packages.md` で `process_syscalls.dart` の所有 WP と依存関係が排他的に定義されていることを確認する。

---

### `RV-002` [`Must-fix`] 動的 `cwd` / `botHome` 切替（`[D-1409]`, `[D-1411]`）におけるインプレース `KernelBootstrap.rebindWorkspace` と実コード `final` ドライバ束縛の不整合

- **指摘レベル**: `Must-fix`
- **分類 / 対象版 / 対象箇所**:
  - 分類: 実コードアーキテクチャ不整合
  - 対象版: Git HEAD `f9729a4fbbd6dd7965da2b2c1c380797009baaf3`
  - 対象文書・ID:
    - `docs/plan_20261208_kanban_workbench_renewal/42_spec_domain_drivers_and_runtime.md`（`D-1409`）
    - `docs/plan_20261208_kanban_workbench_renewal/42_spec_acp_and_workbench_server.md`（`D-1411`）
    - `docs/plan_20261208_kanban_workbench_renewal/41_work_packages.md`（`WP-3`, `WP-4`）
    - 関連要求: `REQ-01`（受入条件 #3, `U-05`）, `REQ-02`（受入条件 #1, #2, #3）
- **Evidence class / Evidence**: `E1`（実コード契約照合）
  1. `docs/plan_20261208_kanban_workbench_renewal/42_spec_domain_drivers_and_runtime.md:"D-1409: ActorSessionManager / KernelBootstrap の動的ワークスペース & Bot ルート再バインド"`（L379-396）および `41_work_packages.md` `WP-3`（L275）は、既存 `KernelBootstrap` に対してインプレースで `rebindWorkspace`（`VfsNamespace` と Slot 4 再コンパイル）を行う設計としている。
  2. しかし実コードの `packages/agent_runtime/lib/src/kernel_bootstrap.dart` および関連ドライバを確認すると、以下のフィールド・クロージャがすべて生成時の旧 `cwd` / 旧 `executionRoots` に `final` 束縛されている：
     - `packages/agent_runtime/lib/src/kernel_bootstrap.dart:"final ExecutionRoots executionRoots;"`（L126）が不変であり、`"if (roots.isBotMode)"` で分岐する `BootstrapCommitDriver`（L720）や `buildPersonaBoardSyscallDefinitions(executionRoots: roots, ...)`（L786, `persona_board_syscalls.dart:"if (!executionRoots.isBotMode)"` L112）が起動時 `roots` を閉じ込めている。そのため Mode A（`--bot-home` 未指定）起動後に UI から `botHome` を動的接続（`U-05`, `REQ-01` #3, `REQ-02` #3）しても、既存セッションは Mode A のままで Bot 系・ボード系・成長系機能が有効化されない。
     - `packages/agent_runtime/lib/src/kernel_bootstrap.dart:"final JjDriver jjDriver;"`（L136）および `packages/agent_drivers/lib/src/jj/jj_driver.dart:"final VfsNamespace namespace;"` / `"final String defaultWorkingDirectory;"` / `"final AsyncMutex? sharedJjMutex;"`（L33-52）が旧 `cwd` に `final` 固定されている。チャットセッションでは `pcb.jjWorkspaceRoot == null` のため、`cwd` を `<repoA>` から `<repoB>` に切り替えた後も `sys_jj_status` / `sys_jj_log` / `sys_jj_diff`（`jj_syscalls.dart:"driver.getStatus(workingDirectory: pcb.jjWorkspaceRoot)"` L114）や `SessionRpcHandlers.onStatus` / `onProcesses`（`session_rpc_handlers.dart:"session.bootstrap.jjDriver.getAuditInfo"` L623）が旧 `<repoA>` を参照し続ける。
     - 他にも `Win32JobExecDriver.classifier`（旧 `workspaceMountPath`）、`WorkspacePageFreshnessChecker`（旧 `HostFsDriver`）、`McpServerManager`（旧 `workspaceRoot`）、`AcpEventMapper._namespace`（`packages/agent_acp/lib/src/acp_event_mapper.dart:"final VfsNamespace _namespace;"` L117：ツール実行時の相対パス変換に使用）、`ActorSessionManager._activeByCanonicalKey`（旧 `stateRootDir` スコープキー）、および `pcb.memory` 内の旧 `<repoA>` 由来 `VfsCleanPage` キャッシュが旧パスを握り続ける。
- **未実施・未解決**: 計画文書上の動的再バインド方式の実コード不整合。
- **次の作業への影響**: `REQ-02`（再起動なしの `cwd` / `botHome` 動的切替）および `REQ-01` #3（Mode A から Mode B への動的昇格）が実機および統合テストで破綻する。
- **対応候補**:
  - インプレースで `KernelBootstrap` 内部の多数の `final` ドライバを書き換えるのではなく、`ActorSessionManager.rebindWorkspace`（および `AcpServer` 側の `workspace_set` ハンドラ `[D-1411]`）を **「会話コンテキスト引き継ぎ付きのクリーン再ブートストラップ方式」** に改めるのが最も安全かつ既存設計と整合する：
    1. 稼働中カード（`BoardEventBusRunner` にアクティブ実行がある状態）または稼働中チャットターンがある場合は `[D-1409]` 通り事前チェック（拒否またはチャットキャンセル完了待ち）を行う。
    2. アクティブなチャット系セッション（Mode A セッションおよび `chat:*` セッション）から、引き継ぐべき会話状態（`CanonicalTurn` 履歴リスト、現在選択中の `ModelIdentifier` / `ReasoningEffort`、セッション ID またはマップ再登録情報）を取り出し、旧リポジトリ固有の `VfsCleanPage`（退避・再水和時に別リポジトリの同名ファイルを誤読する原因になるためテキストスナップショット確定またはパージ）および未コミット `JjTxContext` をクリアして旧 `ManagedActorSession` を `dispose()` する。
    3. 新しい `cwd` / `botHome`（新 `ExecutionRoots`、新 `BoardCoordinator`、新 `JjRepositoryLockRegistry` エントリ）で `KernelBootstrap` を新規生成し、引き継いだ会話履歴とモデル設定を復元した上で `AcpSessionEntry` / `AcpEventMapper` を新しい `bootstrap.namespace`・`processRunner.events` に張り替える（稼働中でない旧セッションエントリは破棄し、次回アクセス時に新ルートで遅延オープンする）。
- **解消を確認する方法**: `42_spec_domain_drivers_and_runtime.md`（`D-1409`）と `42_spec_acp_and_workbench_server.md`（`D-1411`）で、`ExecutionRoots`・`JjDriver`・`AcpEventMapper`・`ActorSessionManager` キー・`VfsCleanPage` を含む再バインド手順が実コードの `final` 構造と矛盾なく定義されていることを確認する。

---

### `RV-003` [`Must-fix`] `WP-2` における `eventBus.isCardActive` 未存在・`board_event_bus_runner.dart` の WP 所有権漏れ、および `recordRunFailure` / `markCardConflict` のチャット通知（`[D-1406]`）結線漏れ

- **指摘レベル**: `Must-fix`
- **分類 / 対象版 / 対象箇所**:
  - 分類: 実コードシグネチャ不一致・コンパイル不能な WP ファイル所有権漏れ・通知漏れ
  - 対象版: Git HEAD `f9729a4fbbd6dd7965da2b2c1c380797009baaf3`
  - 対象文書・ID:
    - `docs/plan_20261208_kanban_workbench_renewal/42_spec_domain_drivers_and_runtime.md`（`D-1402`, `D-1406`）
    - `docs/plan_20261208_kanban_workbench_renewal/41_work_packages.md`（`WP-2`, `WP-3`）
    - 関連要求: `REQ-05`（受入条件 #5）, `REQ-06`（受入条件 #3）
- **Evidence class / Evidence**: `E1`（実コード契約照合）
  1. `docs/plan_20261208_kanban_workbench_renewal/42_spec_domain_drivers_and_runtime.md:"実行中（card.state == BoardCardState.inProgress かつ eventBus.isCardActive(cardId)）のカードに対する assigneePersonaId / reviewerPersonaId / dependsOnCardIds の変更は EBUSY で拒否"`（L77-79）と規定されているが、実コード `packages/agent_runtime/lib/src/board/board_event_bus_runner.dart:"final Set<String> _activeCardIds = <String>{};"`（L66）にはプライベートの `_activeCardIds`（および `int get activeRunCount` L72）しかなく、公開メソッド `isCardActive(String cardId)`（および `[D-1409]` が必要とする特定ワークスペース上のアクティブ実行有無判定）が存在しない。また `WorkspaceTaskLedger` 自体は `BoardEventBusRunner` 参照を保持していない。
  2. それにもかかわらず、`41_work_packages.md` の `WP-2`（L211-225）および `WP-3`（L259-269）の変更対象ファイル一覧に `packages/agent_runtime/lib/src/board/board_event_bus_runner.dart` が含まれておらず、`WP-2` が変更禁止ファイルに阻まれて仕様通りにコンパイルできない。
  3. さらに、`42_spec_domain_drivers_and_runtime.md:"D-1406"`（L264-267）は「`BoardCoordinator` の状態遷移フック（`transitionCard` / `markCardConflict` / `recordRunFailure` / `submitForReview` / `approveCard` / `rejectCard` 等でカードが `review` / `done` / `waitingHuman` / `conflict` / `failed` に到達した時点）を捕捉し、対象の `ChatTimelineStore` に `kind: 'task_notification'` エントリを自動追記する」としているが、実コード `packages/agent_runtime/lib/src/board/board_event_bus_runner.dart`（`"await ledger.markCardConflict"` L302, L388, L521 / `"await ledger.recordRunFailure"` L480, L605）は `BoardCoordinator` を経由せず直接 `WorkspaceTaskLedger` のメソッドを呼んでいる。また `WorkspaceTaskLedger.recordRunFailure`（`workspace_task_ledger.dart:"type: BoardEventType.cardRunFinished"` L2794）が発火する `cardRunFinished` イベントは `fromState` / `toState` を持たず、正常完了時（`board_event_bus_runner.dart` L616）にも発火するため、`BoardCoordinator` 側だけでフックすると `conflict` / `failed` 停止通知が欠落する（`REQ-06` #3 不成立）。
- **未実施・未解決**: 計画文書上のフック箇所・WP 変更対象ファイルの漏れ。
- **次の作業への影響**: `WP-2` でコンパイルエラーまたはアクティブ判定不能となり、`WP-3` / `WP-7` でカードの異常停止・競合時のチャット自動報告（`REQ-06` #3）が欠落する。
- **対応候補**:
  1. `41_work_packages.md` の `WP-2` の変更対象ファイルに `packages/agent_runtime/lib/src/board/board_event_bus_runner.dart` を追加し、`bool isCardActive(String cardId)`（および `bool get hasActiveRuns`）を公開した上で、`BoardCoordinator.updateCard` 側（または `WorkspaceTaskLedger` に注入した `bool Function(String cardId)? isCardActiveProbe` コールバック）で `EBUSY` 検査を行う設計に統一する。
  2. `[D-1406]` の状態遷移通知フックは、`BoardCoordinator` 個別メソッドではなく **`WorkspaceTaskLedger` でカード状態が実際に `prevState != nextState` へ確定保存された単一箇所（`_cardMutex` 解放直後に発火する `onCardStateChanged(BoardCard previous, BoardCard updated, {String? summary})` コールバック、または `recordRunFailure` / `markCardConflict` でも正確な `fromState` / `toState` 付きイベントを送出する改善）** に一元化する。これにより `review` / `done` / `waitingHuman` / `conflict` / `failed` への全到達経路を漏れ・二重発火・デッドロックなく捕捉できる。
- **解消を確認する方法**: `42_spec_domain_drivers_and_runtime.md`（`D-1402`, `D-1406`）の呼び出し経路が `BoardEventBusRunner` → `WorkspaceTaskLedger` の実コード経路と一致し、`41_work_packages.md` `WP-2` に `board_event_bus_runner.dart` が含まれていることを確認する。

---

### `RV-004` [`Must-fix`] Mode A セッション `contextId`（`'session:<id>'`）における `ChatTimelineStore` 自動記録漏れと、シングルチャット先頭 `@mention` 時の勝手ルーティング不整合

- **指摘レベル**: `Must-fix`
- **分類 / 対象版 / 対象箇所**:
  - 分類: 合意済み仕様・実コードとの不一致（回帰・状態失効時の履歴消失）
  - 対象版: Git HEAD `f9729a4fbbd6dd7965da2b2c1c380797009baaf3`
  - 対象文書・ID:
    - `docs/plan_20261208_kanban_workbench_renewal/40_specification.md`（§3.3 チャットルーティング）
    - `docs/plan_20261208_kanban_workbench_renewal/42_spec_domain_drivers_and_runtime.md`（`D-1406`）
    - `docs/plan_20261208_kanban_workbench_renewal/42_spec_acp_and_workbench_server.md`（`D-1415`, `D-1417`）
    - 関連要求: `REQ-01`（受入条件 #3, `U-05`）, `REQ-03`（受入条件 #2）
- **Evidence class / Evidence**: `E1`（実コード契約照合）
  1. **Mode A チャット履歴の記録漏れ**:
     - `docs/plan_20261208_kanban_workbench_renewal/42_spec_acp_and_workbench_server.md:"既存の SessionRpcHandlers.onSessionPrompt でも対象セッションの contextId が 'chat:*' の場合はユーザー発言と Bot 完了応答を ChatTimelineStore へ自動記録する"`（L163-165）としている。
     - しかし実コード `packages/agent_runtime/lib/src/actor_session_manager.dart:"resolvedContextId = (trimmedContext == null || trimmedContext.isEmpty) ? 'session:$allocatedId' : trimmedContext;"`（L384-386）および `packages/agent_workbench/lib/src/kanban_acp_bridge.dart:"'session/new'"`（L303, Mode A 接続時は `contextId` 未指定）では、Mode A セッションの `sessionKey.contextId` は `'session:<sessionId>'`（`personaId: 'mode_a'`）となる。
     - そのため `contextId.startsWith('chat:')` のみを記録条件にすると、Mode A（`--bot-home` 未指定、`U-05`）で会話したシングルチャットが `ChatTimelineStore` に一切記録されず、`chat_history` RPC（`streamId: 'direct:mode_a'` 等）が空を返し、ブラウザリロードや再起動で会話履歴が消失する。
  2. **シングルチャット先頭 `@mention` 時の勝手ルーティング**:
     - `docs/plan_20261208_kanban_workbench_renewal/40_specification.md` §3.3（L111）は「シングルチャットでは選択中の 1 体のみが応答し、本文中に他プロファイルへの `@mention` があっても別プロファイルのストリームへ勝手に切り替えない」と明確に規定している。
     - しかし実コード `packages/agent_acp/lib/src/server/session_rpc_handlers.dart:"final leadingMention = !hasExplicitTarget ? _parseLeadingPersonaMention(combinedPromptText) : null;"`（L479-555）および `packages/agent_workbench/lib/src/kanban_acp_bridge.dart:"if (normalizedTarget == null)"`（L454-468）には、`targetPersonaId` 未指定時にプロンプト先頭の `@<personaId>` を解析して別の `personaId` セッション（しかも `contextId: 'chat:<targetPersonaId>'` という旧プレフィックス）へルーティングを乗っ取る既存コードが存在する。
- **未実施・未解決**: Mode A `contextId` と既存先頭 `@mention` 分岐の扱い未定義。
- **次の作業への影響**: Mode A でのシングルチャット永続化（`U-05`, `REQ-01` #3）が機能せず、また Mode B シングルチャットで先頭に `@other` と書いた際に別ストリームへ誤爆し、`chat:direct:<personaId>` と旧 `chat:<personaId>` の二重セッション分裂が発生する。
- **対応候補**:
  1. `[D-1406]`・`[D-1415]`・`[D-1417]` において、シングルチャットの `streamId` と `contextId` の対応を正規化する：
     - Mode B シングルチャットは `contextId: 'chat:direct:<personaId>'` <-> `streamId: 'direct:<personaId>'`。
     - Mode A シングルチャットは `sessionKey.personaId == 'mode_a'`（または `contextId: 'chat:direct:mode_a'` でオープン／`'session:*'` かつ `!roots.isBotMode` を `streamId: 'direct:mode_a'` にマップ）として `ChatTimelineStore`（`<cwd>/.agent/state/chat_timelines/direct__mode_a.jsonl`）へ自動記録・復元する。
  2. `[D-1415]`・`[D-1417]` において、シングルチャット送信時（`POST /api/chat` with `streamId: 'direct:<personaId>'` → `KanbanAcpBridge` → `SessionRpcHandlers.onSessionPrompt`）は常時 `targetPersonaId: '<personaId>'` と `contextId: 'chat:direct:<personaId>'` を明示指定する（または `contextId.startsWith('chat:direct:')` の場合は `SessionRpcHandlers.onSessionPrompt` の `_parseLeadingPersonaMention` 乗っ取り分岐および旧 `'chat:<personaId>'` フォールバックを抑止する）ことを明記する（ただし既存の ACP 単体テスト `packages/agent_acp/test/acp_server_test.dart` が旧 `session/prompt` 先頭 `@mention` を検証している場合は、`contextId` が `'chat:direct:*'` 以外のレガシーセッションでは既存互換を維持し、`chat:direct:*` セッションでは乗っ取り無効とすれば既存テスト回帰もゼロにできる）。
- **解消を確認する方法**: `42_spec_domain_drivers_and_runtime.md`（`D-1406`）および `42_spec_acp_and_workbench_server.md`（`D-1415`, `D-1417`）に Mode A の `streamId`/`contextId` マッピングと `chat:direct:*` での先頭 `@mention` 非乗っ取り規則が明記されていることを確認する。

---

### `RV-005` [`Must-fix`] `GroupChatOrchestrator`（`[D-1407]`）のラウンドロビン `[PASS]` ストリーム非表示要件（`REQ-04` #1c）と、`AcpServer` 自動配線 `onLlmStreamEvent` / `WP-3`・`WP-4` 境界の不整合

- **指摘レベル**: `Must-fix`
- **分類 / 対象版 / 対象箇所**:
  - 分類: 実コードイベント配線不整合・WP 境界の曖昧さ
  - 対象版: Git HEAD `f9729a4fbbd6dd7965da2b2c1c380797009baaf3`
  - 対象文書・ID:
    - `docs/plan_20261208_kanban_workbench_renewal/42_spec_domain_drivers_and_runtime.md`（`D-1407`）
    - `docs/plan_20261208_kanban_workbench_renewal/42_spec_acp_and_workbench_server.md`（`D-1415`）
    - `docs/plan_20261208_kanban_workbench_renewal/41_work_packages.md`（`WP-3`, `WP-4`）
    - 関連要求: `REQ-04`（受入条件 #1c, `U-01`）
- **Evidence class / Evidence**: `E1`（実コード契約照合）
  1. `REQ-04` 受入条件 #1c（`30_requirement.md` L103）は「`PASS` 応答自体はチャットタイムラインを汚さないよう非表示またはシステム内部消化とする」と定めており、`[D-1407]`（`42_spec_domain_drivers_and_runtime.md` L304-307）では「ストリーミング中はチャンク先頭が `[PASS` の可能性が消えるまで（最大 16 文字）`AcpEventMapper`（またはオーケストレータのストリームゲート）でチャンク配信を保留し、`[PASS]` 確定時は UI へ空バブルを送出せず内部消化する」と両論併記している。
  2. 一方、`41_work_packages.md` では `WP-3`（`packages/agent_runtime` のみ編集可）の実装内容（L277）に「ストリーミング先頭 16 文字保留による `[PASS]` 非表示消化」を割り当て、`WP-4`（`packages/agent_acp` 担当、L322）の `AcpEventMapper` タスクには新設ツール名の `_kindForTool` / `_titleForTool` 追加しか記載していない。
  3. しかし実コード `packages/agent_acp/lib/src/acp_server.dart:"onLlmStreamEvent: (sid, turnIndex, event)"`（L598-601）および `"bootstrap.processRunner.events.listen(mapper.onAgentLoopEvent)"`（L396, L642）を確認すると、LLM のストリーミングテキスト／思考チャンクは `processRunner.events` ではなく `KernelBootstrapConfig.onLlmStreamEvent` コールバックから `AcpEventMapper.onLlmStreamEvent` へ直接流れ、即座に `_peer.sendNotification('session/update', ...)` として送信される。
  4. したがって、`GroupChatOrchestrator`（`WP-3`）が `openOrRestoreSession` で開いた `ManagedActorSession` の `processRunner.submitPrompt(...)` を呼ぶだけでは、`KernelBootstrap`（`WP-3`）または `AcpEventMapper`（`WP-4`）のいずれかに明示的な保留ゲートを設けない限り、ラウンドロビン意思確認ターンの `"[PASS]"` チャンク（および `agent_thought_chunk` / `turn_started`）がそのまま WebSocket 経由でブラウザのチャットストリームへ流出する。
- **未実施・未解決**: `[PASS]` 保留ゲートの実装層（`agent_runtime` か `agent_acp` か）が未確定で、`WP-3` / `WP-4` のタスクと噛み合っていない。
- **次の作業への影響**: `WP-3` 担当者が `agent_acp` を編集できずにゲート未配線のままになるか、`[PASS]` 応答のたびにチャット画面に `"[PASS]"` バブルが表示され `REQ-04` #1c 不合格となる。
- **対応候補**（いずれか 1 方式に確定して設計書と `WP-3` / `WP-4` に明記すること）：
  - **方式 A（`WP-3` 完結・推奨）**: `KernelBootstrap` / `LeadAgent`（`packages/agent_runtime` 内、`WP-3` の編集範囲内）にターン単位またはセッション単位のオプション（例: `suppressLeadingPassStream: true` / `onLlmStreamEvent` ラッパー）を持たせ、ラウンドロビン発言意思確認ターンの実行中は `LeadAgent` が `onLlmStreamEvent` を呼ぶ手前でテキスト先頭最大 16 文字（およびそれ以前の `thoughtDelta`）をバッファリングする。先頭が `[PASS]` と確定した場合はバッファを破棄して `onLlmStreamEvent` を一度も呼ばずにターンを終え、`[PASS]` 以外と確定した時点で保留していたチャンクを一括フラッシュして以降は通常ストリーミングする。
  - **方式 B（`WP-4` 連携）**: `AcpEventMapper`（`packages/agent_acp/lib/src/acp_event_mapper.dart`, `WP-4`）にラウンドロビン意思確認用の先頭 `[PASS]` 保留モードを実装し、`ChatAndWorkspaceRpcHandlers`（`WP-4`）がラウンドロビン意思確認コールバック実行時に `entry.mapper` の保留モードを ON/OFF する。
- **解消を確認する方法**: `42_spec_domain_drivers_and_runtime.md`（`D-1407`）・`42_spec_acp_and_workbench_server.md`（`D-1415`）・`41_work_packages.md`（`WP-3` / `WP-4`）で `[PASS]` 保留ゲートの担当クラスと所有 WP が一意に確定していることを確認する。

---

### `RV-006` [`Suggest`] 旧 Stage 3 互換 `'todo'` 状態に対する 6 カラム分類優先規則の明記

- **指摘レベル**: `Suggest`
- **分類 / 対象版 / 対象箇所**:
  - 分類: 表記明確化（任意改善）
  - 対象版: Git HEAD `f9729a4fbbd6dd7965da2b2c1c380797009baaf3`
  - 対象文書・ID: `docs/plan_20261208_kanban_workbench_renewal/42_spec_web_ui_and_markdown.md`（`D-1421`）
- **Evidence class / Evidence**: `E1`（実コード照合）
  - 実コード `packages/agent_domain/lib/src/board_card.dart:"case 'todo':"`（L38-39）では `BoardCardState.tryParse('todo')` は `BoardCardState.backlog` に正規化される（`backlog.column == BoardColumn.backlog`）。一方、既存の JS 側 `packages/agent_workbench/web/js/03_pane_kanban_board.js:"if (raw === 'ready' || raw === 'todo') return 'ready';"`（L103）および `42_spec_web_ui_and_markdown.md`（L107）では旧 `stack_list` タスク互換として `rawState === 'todo'` を `ready` に分類している。
- **未実施・未解決**: なし（Mode B/C の `BoardCard` はサーバ側で `state: 'backlog'` + `column: 'backlog'` としてシリアライズされるため、サーバが付与した `card.column` を優先参照すれば不整合は起きない）。
- **次の作業への影響**: 進行阻害なし。
- **対応候補**: `03_pane_kanban_board.js` の `canonicalLaneForCard(card)` 実装時に「`card.column` が有効な 6 カラム値であればそれを最優先し、`card.column` が未設定のレガシー `stack_list` ペイロードのときのみ `rawState` フォールバックを使う」と一言添えておくと実装時の迷いがない。
- **解消を確認する方法**: 任意（`WP-6` 実装時のコード確認で十分）。

---

### `RV-007` [`Suggest`] ラウンドロビン発言意思確認で Read-Only ツール使用後に `[PASS]` したターンの `BackgroundJobScheduler` 内省バッファ蓄積抑止

- **指摘レベル**: `Suggest`
- **分類 / 対象版 / 対象箇所**:
  - 分類: ランタイム効率・ノイズ抑止（任意改善）
  - 対象版: Git HEAD `f9729a4fbbd6dd7965da2b2c1c380797009baaf3`
  - 対象文書・ID: `docs/plan_20261208_kanban_workbench_renewal/42_spec_domain_drivers_and_runtime.md`（`D-1407`）
- **Evidence class / Evidence**: `E1`（実コード照合）
  - 実コード `packages/agent_runtime/lib/src/kernel_bootstrap.dart:"isChitchatTurn: result.toolCallsExecuted == 0"`（L988-994）および `packages/agent_runtime/lib/src/background_job_scheduler.dart:"void notifyTurnCompleted"`（L115-156）では、ツール呼び出しゼロの雑談（およびツール無しの即 `[PASS]`）は自動的に `isChitchatTurn: true` となり内省（Retrospective）バッファに溜まらない。ただし、ラウンドロビン意思確認中に Bot が `sys_read_lines` 等を 2 回以上呼んで確認した末に `[PASS]` を返した場合、`toolCallsExecuted >= 2` となって内省バッファがカウントアップされ得る。
- **未実施・未解決**: なし（機能破綻やデータ破損は起きない）。
- **次の作業への影響**: 進行阻害なし。
- **対応候補**: `[D-1407]` で `[PASS]` 応答をエフェメラル履歴からロールバックする際、または `isChitchatTurn` 判定時に `finalText.trimLeft().startsWith('[PASS]')` であれば内省バッファ加算もスキップできるとなおクリーンである。
- **解消を確認する方法**: 任意。

---

## 5. 差し戻し後の改訂担当・対象ファイル整理

`PT-04` の `Must-fix` 5 件（`RV-001`〜`RV-005`）は以下の 3 文書のみの局所改訂で完全に解消でき、要求定義（`10_claim.md`, `20_app_requirement.md`, `30_requirement.md`）の変更や利用者への追加質問は一切不要である。

1. **`fm-dev-architect` 担当**:
   - `docs/plan_20261208_kanban_workbench_renewal/42_spec_domain_drivers_and_runtime.md`
     - `D-1402`: `BoardEventBusRunner.isCardActive` の公開と `BoardCoordinator.updateCard` 側のアクティブ検査経路を明記（`RV-003`）。
     - `D-1403` / `D-1404` / `D-1407`: 新設 6 ツールの `requiredRight`、`filterToolSchemasForPcb`（`isConsultSession` / `ProtectionRing.ring3` / `isGroupChatSession`）のフィルタ規則、およびグループチャットで `sys_dispatch_card` / `sys_board_transition` / `sys_shared_board_write` が `EPERM` にならない `CSpace`・syscall 絞り込み設計を明記（`RV-001`）。
     - `D-1406`: `WorkspaceTaskLedger` 状態確定点での一元通知フックと Mode A `streamId`（`'direct:mode_a'`）対応を明記（`RV-003`, `RV-004`）。
     - `D-1407`: ラウンドロビン `[PASS]` 先頭保留ゲートの実装層を確定（`RV-005`）。
     - `D-1409`: `ExecutionRoots` / `JjDriver` / `AcpEventMapper` / `VfsCleanPage` を含む会話履歴引き継ぎ付きクリーン再ブートストラップ方式へ精緻化（`RV-002`）。
   - `docs/plan_20261208_kanban_workbench_renewal/42_spec_acp_and_workbench_server.md`
     - `D-1411`: `workspace_set` 時の `AcpSessionEntry` / `AcpEventMapper` 再バインド手順を `D-1409` と整合（`RV-002`）。
     - `D-1415` / `D-1417`: Mode A セッション（`'session:<id>'` / `personaId == 'mode_a'`）の `ChatTimelineStore` 自動記録と、`chat:direct:<personaId>` 送信時の `targetPersonaId` 明示・先頭 `@mention` 乗っ取り抑止を明記（`RV-004`）、および `[PASS]` 保留ゲートの `WP-3`/`WP-4` 境界整合（`RV-005`）。
2. **`fm-dev-taskplanner` 担当**:
   - `docs/plan_20261208_kanban_workbench_renewal/41_work_packages.md`
     - `WP-2` の変更対象ファイルに `packages/agent_runtime/lib/src/board/board_event_bus_runner.dart` を追加（`RV-003`）。
     - `packages/agent_runtime/lib/src/process_syscalls.dart` を `WP-2` / `WP-3` で競合なく所有権割当（および必要に応じ `WP-3` の依存または先行シグネチャを明記）（`RV-001`）。
     - `WP-3` / `WP-4` の実装内容に `RV-002`・`RV-004`・`RV-005` の改訂事項を反映。

---

## 6. 独立差分再レビュー記録（`PT-06`：`PT-05a` / `PT-05b` 改訂反映確認）

### 6.1 確認対象差分と再確認範囲

- **基準ソース版**: Git HEAD `f9729a4fbbd6dd7965da2b2c1c380797009baaf3`（`packages/**` 未変更）
- **今回再確認した改訂文書（4 ファイル）**:
  1. `docs/plan_20261208_kanban_workbench_renewal/42_spec_domain_drivers_and_runtime.md`（`D-1402`, `D-1403`, `D-1404`, `D-1406`, `D-1407`, `D-1409`）
  2. `docs/plan_20261208_kanban_workbench_renewal/42_spec_acp_and_workbench_server.md`（`D-1411`, `D-1415`, `D-1416`）
  3. `docs/plan_20261208_kanban_workbench_renewal/40_specification.md`（§2 `D-1409` 要約および §4.3 状態失効表のクリーン再ブートストラップ記述同期）
  4. `docs/plan_20261208_kanban_workbench_renewal/41_work_packages.md`（§2.1 逆引き表、§3.3 1 ファイル = 1 オーナー WP マトリクス、`WP-1`〜`WP-5` 排他編集範囲・実装内容同期）
- **非変更の保持確認対象**:
  - `acp_kanban_app_renewal_requirements.md`, `10_claim.md`, `20_app_requirement.md`, `30_requirement.md`, `42_spec_web_ui_and_markdown.md`, および `packages/**` は `PT-04` 時点から未変更であり、今回の下位ランタイム／ACP／WP 境界改訂によって上位要求（`REQ-01`〜`REQ-10`, `U-01`〜`U-05`, `A-01`〜`A-06`）や Web UI 層仕様（`D-1418`〜`D-1424`）の前提・整合性が損なわれていないことを確認した。したがって、非変更部分に対する `PT-04` の適合判定をそのまま保持することは妥当である。

### 6.2 各所見（`RV-001`〜`RV-007`）の解消確認結果

| 所見 ID | レベル | 状態 | 解消根拠（改訂文書アンカー ＆ 実コード契約との整合確認 `Evidence class: E1`） |
| :---: | :---: | :---: | --- |
| `RV-001` | `Must-fix` | **解消済み** | 1. `42_spec_domain_drivers_and_runtime.md:"D-1403:"`・`"D-1404:"` にて新設 6 ツールの `requiredRight` を参照系 `CapRight.llmInfer`（`sys_board_list`, `sys_shared_board_list`, `sys_shared_board_read`）・変更系 `CapRight.vcsTx`（`sys_board_update`, `sys_board_reorder`, `sys_shared_board_write`）に統一し、`defaultSyscallRequiredRights` 登録、`isConsultSession == true` および `ProtectionRing.ring3` でのスキーマ除外＋ハンドラ冒頭 `EPERM` 拒否を明記。<br>2. 同 `"グループ議論セッション（contextId == 'chat:group'）の専用ツール権限境界"`（`D-1407`）にて、Lead `CSpace` に `CapRight.vcsTx` を保持（`writeCow`/`exec`/`procSpawn`/`skillGrow` 除外）させてボード・共有テキスト変更の `EPERM` を解消しつつ、`VfsAclPolicy`（`/workspace` 完全 Read-Only）、`shouldEnableStructuredStop: false`、および `buildAllToolSchemas`・`filterToolSchemasForPcb(..., isGroupChatSession: true)`・`KernelBootstrap.create` の `SyscallGate` 登録の 3 重で `groupChatDeniedSyscalls`（生 `sys_tx_*`/`sys_jj_merge`/`sys_write_file`/`sys_exec`/`sys_request_input`/`sys_report_blocked` 等）を遮断。<br>3. `41_work_packages.md` §3.3 および `WP-3` にて `packages/agent_runtime/lib/src/process_syscalls.dart` を `WP-3` 単独オーナー（`WP-1 -> WP-2 -> WP-3` 直列）として割り当て、`WP-2`（syscall 定義のみ、コンパイラ未結線のため単独で `dart analyze`/`dart test` 通過可能）との所有権競合・コンパイル不能を完全解消。 |
| `RV-002` | `Must-fix` | **解消済み** | 1. `42_spec_domain_drivers_and_runtime.md:"会話履歴引き継ぎ付きクリーン再ブートストラップ ActorSessionManager.rebindChatSessionsWorkspace"`（`D-1409`）および `40_specification.md` §4.3 にて、インプレース書換を廃止し、旧リポジトリ `/workspace/...` 由来の `VfsCleanPage` キャッシュを全パージした上でポータブル会話状態（`CanonicalTurn` 履歴・カウンタ・新ポリシー適合モデル／推論強度）のみを抽出し、旧 `KernelBootstrap.dispose()` 後に新 `ExecutionRoots`・新 `BoardCoordinator`・新 `JjDriver` で `KernelBootstrap` をクリーン再生成する手順を確定（稼働中 `card:*` セッションは各自の `card.workspaceRoot` 上で非破壊継続、`detachBotHome` 時は `BOT_JOBS_ACTIVE` 検査）。<br>2. `42_spec_acp_and_workbench_server.md:"D-1411:"` および `41_work_packages.md` `WP-4` にて、`AcpServer._sessions` の旧 `eventSubscription` 解除と新 `bootstrap.namespace`・`jjContext`・`redactor`・`AcpActorDescriptor` にバインドした新規 `AcpEventMapper` / `AcpSessionEntry` への差し替えが実コード `packages/agent_acp/lib/src/acp_server.dart:"ensureAcpSession"` の構造と矛盾なく定義された。 |
| `RV-003` | `Must-fix` | **解消済み** | 1. `42_spec_domain_drivers_and_runtime.md:"D-1402:"` および `41_work_packages.md` §3.3・`WP-2` にて、`packages/agent_runtime/lib/src/board/board_event_bus_runner.dart` を `WP-2` 単独オーナーに追加し、実コード `board_event_bus_runner.dart:"final Set<String> _activeCardIds"` / `"int _activeCardRunCount = 0;"` に対応する公開 API `bool isCardActive(String cardId)`・`bool get hasActiveRuns` と `WorkspaceTaskLedger.isCardActiveProbe` 配線を明記。<br>2. 同 `"WorkspaceTaskLedger 状態確定点での一元チャット通知フック"`（`D-1406`）にて、`transitionCard` に加え `BoardEventBusRunner` が直接呼ぶ `settleCardBudgetRun` / `markCardConflict` / `recordRunFailure` の全経路で、`store.save` 成功・Level 1 `_cardMutex` 解放直後に `previous.state != updated.state` を単一コールバック `onCardStateChanged` で捕捉して `ChatNotificationBridge` へ渡す設計に一元化され、通知漏れとロック逆転リスクが双方とも解消された。 |
| `RV-004` | `Must-fix` | **解消済み** | 1. `42_spec_domain_drivers_and_runtime.md:"ChatTimelineStore.resolveStreamContextId"`（`D-1406`）および `41_work_packages.md` `WP-1` / `WP-4` にて、`hasTaskId`/`card:*`/`retro:*`/`consult:*`/`task:*` を `null` 除外した上で、Mode A（`isBotMode == false`）の `'session:<sessionId>'` / `'chat:main'` / `'chat:direct:mode_a'` をすべて正規ストリーム `'chat:direct:mode_a'`（`<cwd>/.agent_os/chat_timelines/`）に一元マップして自動記録・`chat_history` 取得する仕様を確定。<br>2. `42_spec_acp_and_workbench_server.md:"プロファイル固定シングルチャット（chat:direct:*）での先頭 @mention 乗っ取り抑止と後方互換"`（`D-1415`）および `"D-1416:"`（`KanbanAcpBridge.sendChatPrompt`）にて、`chat:direct:*` または明示 `targetPersonaId` 指定時は先頭 `@<personaId>` 乗っ取りを抑止しつつ、未指定レガシー `'chat:main'` / `'session:*'` 時のみ既存フォールバックを維持して既存 `acp_server_test.dart` との後方互換も 100% 保証した。 |
| `RV-005` | `Must-fix` | **解消済み** | 1. `42_spec_domain_drivers_and_runtime.md:"実装層の一意確定（agent_runtime 完結・AcpEventMapper 変更不要）"`（`D-1407`）、`42_spec_acp_and_workbench_server.md:"D-1415:"`、および `41_work_packages.md` §3.3・`WP-3`・`WP-4` にて、実装層を `agent_runtime` 単一層（`WP-3` 単独所有の `process_runner.dart` + `kernel_bootstrap.dart` + `actor_session_manager.dart`）に一意確定。<br>2. 実コード `packages/agent_runtime/lib/src/kernel_bootstrap.dart:"onProcessStreamEvent: (sid, turnIndex, event, {Pid pid = 1})"`（L775-780）および `packages/agent_runtime/lib/src/process_runner.dart:"void forwardLlmStreamEvent"`（L299）の正確な中継点と一致する形で、`suppressLeadingPassStream == true` 時の `_leadingPassStreamBuffer` 保留・非 `PASS` 確定時順序フラッシュ・`isPassToken` 確定時チャンク送出 `0` 件破棄＆`pcb.memory` 巻き戻しが矛盾なく定義された。 |
| `RV-006` | `Suggest` | **記録保持（見送り）** | 通常モード規約（`90_status.md` 指摘対応モード: `通常`）に従い、`50_review_notes.md` に記録保持して見送り（Mode B/C の `BoardCard.toJson` は `column` を明示出力するため機能上の問題なし）。 |
| `RV-007` | `Suggest` | **解消済み** | `42_spec_domain_drivers_and_runtime.md:"BackgroundJobScheduler.notifyTurnCompleted の内省バッファ加算もスキップする"`（`D-1407`）および `41_work_packages.md` `WP-3` に取り込まれ、Read-Only ツール使用後の `[PASS]` ターンでも不要な内省バッファが蓄積しないよう解消された。 |

### 6.3 改訂による二次副作用・ID 一意性・排他ファイル所有権の再確認

1. **設計 ID（`D-1401`〜`D-1424`）の一意性再検査**:
   - `docs/plan_20261208_kanban_workbench_renewal/*.md` 全文書に対する機械検索（`^D-14\d\d:`）により、`42_spec_domain_drivers_and_runtime.md` に `D-1401`〜`D-1410`（10 件）、`42_spec_acp_and_workbench_server.md` に `D-1411`〜`D-1417`（7 件）、`42_spec_web_ui_and_markdown.md` に `D-1418`〜`D-1424`（7 件）の **計 24 件が重複 0・欠番 0** で一意に定義されていることを確認した。
2. **WP 排他ファイル所有権と並列・直列コンパイル境界**:
   - `41_work_packages.md` §3.3 および `WP-1`〜`WP-6` において、`board_event_bus_runner.dart` は `WP-2` 単独、`process_syscalls.dart` と `process_runner.dart` は `WP-3` 単独に割り当てられ、全本番ファイルについて **1 ファイル = 1 オーナー WP** が厳密に維持されている。
   - `WP-1 -> WP-2 -> WP-3` の直列境界において、`WP-2` 完了時点では新設クラス・syscall ビルダーはまだ `SessionContextCompiler` / `KernelBootstrap` / `agent_runtime.dart` に結線されないため、`WP-2` 単体で `dart analyze` および `packages/agent_runtime/test` が問題なくコンパイル・通過し、続く `WP-3` でバレル export とコンパイラ・権限フィルタ配線が一括完結する。
   - `WP-4`（`packages/agent_acp/**`）と `WP-5`（`packages/agent_workbench/lib/**`［`kanban_ui_assets.dart` 除く］）の並列可能境界も 100% ファイル非重複のまま維持されている。
3. **ロック階層と状態失効整合**:
   - `WorkspaceTaskLedger.onCardStateChanged` が必ず Level 1 `_cardMutex` 解放後に `ChatTimelineStore`（別 Level 1 `_timelineMutex`）へ追記する順序となっており、`40_specification.md` §4.2 の Level 1 同士ネスト禁止規約と完全に一致している。

### 6.4 最終進行判定（`PT-06`）

- **残存 `Critical`**: **0 件**
- **残存 `Must-fix`**: **0 件**
- **判定**: **計画 `ready` 移行可**。`PT-07`（`60_review_packet.md`・`env_manifest.md` 作成および `ready` 確定）へ進み、引き続く `fm-dev-implement` 工程では **`WP-1` から直ちに実装を開始可能** である。

---

## 7. 実装検証（`WP-7`）・独立受入判定（`H-16`）の残存 `Suggest` 記録クローズ

通常モード（`90_status.md` 指摘対応モード: `通常`）に従い、`WP-7` 独立統合検証（`55_wp7_verification_report.md` §5）および独立受入判定（`H-16`、`REQ-01`〜`REQ-10` 全 10 件 `pass`、`Critical: 0` / `Must-fix: 0`）で挙げられた `Suggest` 2 件を以下のとおり記録してクローズする（いずれも修正ループ不要）。

| ID | レベル | 状態 | 対象・内容・扱い |
| :---: | :---: | :---: | :--- |
| `SG-01` | `Suggest` | **記録保持（見送り）** | `packages/agent_runtime/test/workspace_worker_and_conflict_resolver_test.dart`（本プラン変更範囲外の既存テスト）。単独実行時は全 4 件安定合格（`+4: All tests passed!`）するが、`mise run test` の高並列負荷＋既定 30s タイムアウト下で CPU 競合により 30s 超過するケースがある（`--timeout=2x` 付与時は全 7 パッケージ 752 件単一実行で `752 pass / 0 fail / 0 skip`）。将来的な安定運用として同ファイルへ `@Timeout.factor(2)` を検討する余地あり。 |
| `SG-02` | `Suggest` | **確認済み（同期完了）** | `docs/plan_20261208_kanban_workbench_renewal/env_manifest.md` への最終受け入れ対象版（`WP-1`〜`WP-6` 凍結作業ツリー・`WP-7` 再ビルド AOT 3 `.exe` の SHA-256・`55_wp7_verification_report.md` 参照）の同期。`env_manifest.md` §2・§5 にて同期反映済みであることを確認した。 |
