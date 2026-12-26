# 41. 作業パッケージ・Wave/Gate 実行計画（`41_work_packages.md`）

- **プラン**: `docs/plan_20261226_ring1_hook_v2/`（tier: `Full`, `worklog: disabled`）
- **基準ソース版**: `git HEAD 4507572`（`4507572c1ce88d0f57b2f5f38a9931ebfe35f82a`）
- **入力正本**:
  - [30_requirement.md](./30_requirement.md)（`REQ-01`〜`REQ-07`・未決事項 0 件）
  - [40_specification.md](./40_specification.md)（全体構成・§3 優先順位／副作用境界・§4.2 変更対象ファイル完全一覧）
  - [42_spec_kernel_and_drivers.md](./42_spec_kernel_and_drivers.md)（`D-2901`〜`D-2907`）
  - [42_spec_runtime_and_verification.md](./42_spec_runtime_and_verification.md)（`D-2908`〜`D-2913`）
  - [env_manifest.md](./env_manifest.md)（ベースライン環境宣言・3 `.exe` 基準 SHA-256・基準 231 テストファイル）
- **進捗正本（参照専用）**: [90_status.md](./90_status.md)
- **注記**: 本書は作業分解・排他所有権・実行順序・完了確認手順の計画であり、各 WP の完了報告のみで REQ の `pass` とはならない。判断規則（優先順位・競合勝敗・副作用境界）および各テストケースの詳細は [40_specification.md](./40_specification.md)・[42_spec_kernel_and_drivers.md](./42_spec_kernel_and_drivers.md)・[42_spec_runtime_and_verification.md](./42_spec_runtime_and_verification.md) を単一正本として参照する。

---

## 1. Wave / Gate 実行構成と並列実行方針

本計画は共有作業ツリー上で実行する前提で、パッケージ境界とファイル所有権を完全に分離した **5 Wave / 5 Gate**（＋最終独立受け入れ）で構成する。並列数や特定モデルに依存せず、並列可能 Wave（Wave 2）は同時実行・逐次実行のどちらでも成立する。

```mermaid
flowchart LR
  W1["Wave 1: WP-01\nRing 0 (agent_kernel)\n[fm-dev-develop]"] --> G1{"Gate G1\nagent_kernel\nanalyze + test"}
  G1 --> W2A["Wave 2: WP-02\nDrivers (agent_drivers)\n[fm-dev-develop]"]
  G1 --> W2B["Wave 2: WP-03\nRuntime 寄与/継承/EventBus\n[fm-dev-develop]"]
  W2A --> G2{"Gate G2\nagent_drivers &\nagent_runtime 対象緑"}
  W2B --> G2
  G2 --> W3["Wave 3: WP-04\nBootstrap配線 & モック3種E2E\n[fm-dev-develop]"]
  W3 --> G3{"Gate G3\nagent_runtime全件 &\nstage3純粋性緑"}
  G3 --> W4["Wave 4: WP-05\n全13pkg check / 3 exe build /\nクリーンPATH回帰\n[fm-dev-tester]"]
  W4 --> G4{"Gate G4\nE1/E2全合格 &\nSHA-256採取完了"}
  G4 --> W5["Wave 5: WP-06\nAs-Built 現行3文書同期\n[fm-dev-release]"]
  W5 --> G5{"Gate G5\n3文書同期 &\nenv_manifest更新"}
  G5 --> ACC["独立受け入れ\nREQ-01..07 最終判定\n[fm-dev-acceptance]"]
```

### Gate 条件一覧

| Gate | 通過条件（次 Wave 開始の必須前提） | 確認主体 |
| :---: | :--- | :--- |
| **G1** | `WP-01` 完了。`packages/agent_kernel` で `dart analyze` エラー・警告 0 件、`dart test`（新規 `hook_v2_contracts_test.dart` ＋既存全件）全件通過、`dart:io` 未使用（`E3-1`）維持。 | `WP-01` 自己確認 → leader 照合 |
| **G2** | `WP-02`・`WP-03` 双方完了。`packages/agent_drivers` で `dart analyze`＋`dart test`（新規 `llm_hook_v2_resilience_test.dart` 含む）全件通過、`packages/agent_runtime` で `dart analyze`＋変更 2 テスト（`derive_child_session_and_primitives_test.dart`, `event_bus_core_publishers_test.dart`）通過。 | `WP-02`/`WP-03` 自己確認 → leader 照合 |
| **G3** | `WP-04` 完了。`packages/agent_runtime` で `dart analyze` エラー・警告 0 件、`dart test`（新規 `ring1_hook_v2_integration_test.dart` 含む全件）通過、および `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` 通過。 | `WP-04` 自己確認 → leader 照合 |
| **G4** | `WP-05` 完了。`mise run check`（`web:check`＋全 13 pkg `dart analyze`＋全 13 pkg `dart test`）全件緑、`mise run build`（3 `.exe` 再ビルド）成功＆3 `.exe` SHA-256 採取完了、SDK 除外クリーン `PATH` 起動回帰（`E2`）合格、`env_manifest.md` 更新材料返却済み。 | `WP-05` (`fm-dev-tester`) → leader 照合 |
| **G5** | `WP-06` 完了。As-Built 現行 3 文書（`docs/{ref_kernel,service_architect,architect}.md`）の同期完了、`git status -s` に意図しない対象外変更なし、leader による `env_manifest.md` 更新完了。 | `WP-06` (`fm-dev-release`) → leader 照合 |

---

## 2. WP 一覧サマリ表

| WP | Wave | 担当役 | 目的・対応 REQ / 設計 ID | 入力・対象箇所 | 成果・完了条件 | 依存・統合・確認 |
| :--- | :---: | :--- | :--- | :--- | :--- | :--- |
| **WP-01** | Wave 1 | `fm-dev-develop` | Ring 0 Hook V2 基盤（`HookAfterEnrichError`・Stage 1 `EINVAL` 通知・例外隔離・`ServiceAttributed*Hook`・監査スキーマ） / `REQ-01`, `REQ-02`, `REQ-03`, `REQ-04` (`[D-2901]`〜`[D-2905]`) | `40` §3・`42_spec_kernel_and_drivers.md` §1〜§5・§8.1 / `packages/agent_kernel` 実装 4 本・新規テスト 1 本 | Ring 0 実装 4 本＋単体・境界テスト 1 本完了、`agent_kernel` `dart analyze`・`dart test` 全件緑、`E3-1` 純粋性維持 | 依存なし（即開始可）。Gate G1 通過で Wave 2 (`WP-02`, `WP-03`) 解放 |
| **WP-02** | Wave 2 (並列可) | `fm-dev-develop` | Drivers `LlmChatSyscallExecutor` の `LlmHook` 例外隔離・クオータ計上絶対保証・Tail Note 保護・監査帰属 / `REQ-02`, `REQ-03` (`[D-2906]`, `[D-2907]`) | `40` §3・`42_spec_kernel_and_drivers.md` §6〜§7・§8.2 / `packages/agent_drivers` 実装 1 本・新規テスト 1 本 | `llm_chat_syscall_executor.dart` 更新＋`llm_hook_v2_resilience_test.dart` 完了、`agent_drivers` `dart analyze`・`dart test` 全件緑 | Gate G1 通過後開始。`WP-03` と完全排他並列可。Gate G2 へ統合 |
| **WP-03** | Wave 2 (並列可) | `fm-dev-develop` | Core Runtime のサービス 3 種 Hook 寄与・決定論的合成・`deriveChildSession` 継承マトリクス・`EventBusAuditLogSink` 透過配信 / `REQ-03`, `REQ-04`, `REQ-05` (`[D-2908]`, `[D-2909]` config部, `[D-2910]`, `[D-2911]`) | `40` §3・`42_spec_runtime_and_verification.md` §1〜§4 / `packages/agent_runtime` 実装 4 本・既存テスト拡張 2 本 | 寄与口・合成・分離設定・継承マトリクス・EventBus 透過完了、`agent_runtime` `dart analyze`＋対象 2 テスト全件緑 | Gate G1 通過後開始。`WP-02` と完全排他並列可。Gate G2 へ統合 |
| **WP-04** | Wave 3 | `fm-dev-develop` | `KernelBootstrap.create` 合成・`onHookError` `stderr` 配線およびモック Ring 1 サービス 3 種 E2E 統合実証 / `REQ-04`, `REQ-05`, `REQ-06` (`[D-2909]` bootstrap部, `[D-2912]` 統合テスト部) | `40` §3・`42_spec_runtime_and_verification.md` §2.2・§5.1 / `packages/agent_runtime` 実装 1 本・新規統合テスト 1 本 | `kernel_bootstrap.dart` 配線＋`ring1_hook_v2_integration_test.dart` 完了、`agent_runtime` 全テスト＋`stage3_architecture_and_purity_test.dart` 緑 | Gate G2 通過後開始。Gate G3 通過で Wave 4 (`WP-05`) 解放 |
| **WP-05** | Wave 4 | `fm-dev-tester` | 全 13 pkg `mise run check`・`mise run build`（3 `.exe` SHA-256 採取）・SDK 除外クリーン `PATH` 起動回帰・`env_manifest.md` 更新材料採取 / `REQ-06` (`[D-2912]` 全件回帰・AOT 部) | `30` §4・`42_spec_runtime_and_verification.md` §5.2・`env_manifest.md` / 編集ファイルなし（検証・ビルド実行） | 全 13 pkg 検査・純粋性 `E3-1`〜`E3-7`・3 `.exe` 再ビルド＆SHA-256・クリーン `PATH` 実起動観測 (`E2`) 全合格、更新材料返却 | Gate G3 通過後開始。Gate G4 通過で Wave 5 (`WP-06`) 解放 |
| **WP-06** | Wave 5 | `fm-dev-release` | As-Built 現行 3 文書（`docs/{ref_kernel,service_architect,architect}.md`）の Hook V2 契約同期 / `REQ-07` (`[D-2913]`) | `42_spec_runtime_and_verification.md` §6・確定済み実装＆`WP-05` 検証結果 / `docs/` 現行 3 文書 | 現行 3 文書に Hook V2 基盤（実装済み）を矛盾なく同期し、未実装 Phase C 3 サービスと明確に区別 | Gate G4 通過後開始。Gate G5 通過で独立受け入れ (`fm-dev-acceptance`) へ引き渡し |

---

## 3. 排他ファイル所有権（全対象ファイル → 排他担当 WP 割当総照合表）

[40_specification.md](./40_specification.md) §4.2 の変更・新規作成対象 **全 18 ファイル**（実装 10 本・テスト 5 本・As-Built 文書 3 本）の排他所有権を以下に固定する。同一ファイルを複数 WP が同時編集することはなく、重複 0 件・漏れ 0 件を保証する。

| # | 種別 | 対象ファイルパス | 排他担当 WP | Wave | 対応設計 ID |
| :-: | :---: | :--- | :---: | :---: | :--- |
| 1 | 実装（変更） | `packages/agent_kernel/lib/src/syscall_hook.dart` | **WP-01** | Wave 1 | `[D-2901]`, `[D-2904]` |
| 2 | 実装（変更） | `packages/agent_kernel/lib/src/audit_logger.dart` | **WP-01** | Wave 1 | `[D-2905]` |
| 3 | 実装（変更） | `packages/agent_kernel/lib/src/syscall_policy_pipeline.dart` | **WP-01** | Wave 1 | `[D-2902]`, `[D-2903]`, `[D-2905]` |
| 4 | 実装（変更） | `packages/agent_kernel/lib/src/syscall_gate.dart` | **WP-01** | Wave 1 | `[D-2901]`, `[D-2902]`, `[D-2903]`, `[D-2905]` |
| 5 | テスト（新規） | `packages/agent_kernel/test/hook_v2_contracts_test.dart` | **WP-01** | Wave 1 | `[D-2901]`〜`[D-2905]` |
| 6 | 実装（変更） | `packages/agent_drivers/lib/src/llm/llm_chat_syscall_executor.dart` | **WP-02** | Wave 2 | `[D-2906]`, `[D-2907]` |
| 7 | テスト（新規） | `packages/agent_drivers/test/llm_hook_v2_resilience_test.dart` | **WP-02** | Wave 2 | `[D-2906]`, `[D-2907]` |
| 8 | 実装（変更） | `packages/agent_runtime/lib/src/services/system_service.dart` | **WP-03** | Wave 2 | `[D-2908]` |
| 9 | 実装（変更） | `packages/agent_runtime/lib/src/services/service_registry.dart` | **WP-03** | Wave 2 | `[D-2908]` |
| 10 | 実装（変更） | `packages/agent_runtime/lib/src/bootstrap/bootstrap_config.dart` | **WP-03** | Wave 2 | `[D-2909]`, `[D-2910]` |
| 11 | 実装（変更） | `packages/agent_runtime/lib/src/bootstrap/event_bus_audit_log_sink.dart` | **WP-03** | Wave 2 | `[D-2911]` |
| 12 | テスト（変更） | `packages/agent_runtime/test/derive_child_session_and_primitives_test.dart` | **WP-03** | Wave 2 | `[D-2910]` |
| 13 | テスト（変更） | `packages/agent_runtime/test/event_bus_core_publishers_test.dart` | **WP-03** | Wave 2 | `[D-2911]` |
| 14 | 実装（変更） | `packages/agent_runtime/lib/src/kernel_bootstrap.dart` | **WP-04** | Wave 3 | `[D-2909]` |
| 15 | テスト（新規） | `packages/agent_runtime/test/ring1_hook_v2_integration_test.dart` | **WP-04** | Wave 3 | `[D-2908]`〜`[D-2912]` |
| 16 | 文書（変更） | `docs/ref_kernel.md` | **WP-06** | Wave 5 | `[D-2913]` |
| 17 | 文書（変更） | `docs/service_architect.md` | **WP-06** | Wave 5 | `[D-2913]` |
| 18 | 文書（変更） | `docs/architect.md` | **WP-06** | Wave 5 | `[D-2913]` |

- **合計照合**: 実装 10 本（#1〜#4, #6, #8〜#11, #14）＋ テスト 5 本（#5, #7, #12, #13, #15）＋ As-Built 文書 3 本（#16〜#18）＝ **全 18 ファイル 100% 割当済み・競合 0 件**。
- **管理文書（leader 専任）**: `docs/plan_20261226_ring1_hook_v2/90_status.md` および `docs/plan_20261226_ring1_hook_v2/env_manifest.md` は Lv.2 leader のみが更新し、いずれの Lv.3 WP も直接編集しない。
- **ビルド生成物**: `build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe` は Wave 4 (`WP-05`) の `mise run build` でのみ再生成する。

---

## 4. 各 WP 詳細定義

### WP-01: Ring 0 Hook V2 基盤（`packages/agent_kernel`）

```text
WP-ID / 目的 / 対応REQ:
  WP-01 / Ring 0（agent_kernel）に HookAfterEnrichError・Stage 1 EINVAL 早期失敗通知・Stage 3/3.5 Fail-Closed ＆ Stage 6 Fail-Open 例外隔離・ServiceAttributed*Hook ラッパー・HookInterventionRecord 監査スキーマを実装し、単体・境界テストで検証する / REQ-01, REQ-02, REQ-03, REQ-04（[D-2901]〜[D-2905]）
  担当役: fm-dev-develop（Wave 1）

必要な入力・参照版:
  - 基準ソース版: git HEAD 4507572
  - 仕様正本: docs/plan_20261226_ring1_hook_v2/40_specification.md（§3, §4.2）、docs/plan_20261226_ring1_hook_v2/42_spec_kernel_and_drivers.md（§1〜§5, §8.1）
  - 要求正本: docs/plan_20261226_ring1_hook_v2/30_requirement.md（REQ-01〜REQ-04）

変更する範囲と維持する振る舞い:
  - 編集可能ファイル（排他所有 5 本）:
    1. packages/agent_kernel/lib/src/syscall_hook.dart
    2. packages/agent_kernel/lib/src/audit_logger.dart
    3. packages/agent_kernel/lib/src/syscall_policy_pipeline.dart
    4. packages/agent_kernel/lib/src/syscall_gate.dart
    5. packages/agent_kernel/test/hook_v2_contracts_test.dart（新規）
  - 維持する振る舞い:
    - E3-1 純粋性（dart:io および上位パッケージ import 禁止）
    - Stage 3 Target Lock（HOOK_TARGET_MUTATION_FORBIDDEN）・'svc:<id>' スコープ強制・HookModifyArgs 後の Stage 1/2 再検証
    - HookAfterReplace による失敗の成功偽装禁止
    - Stage 6 単一ループ順序（transform:h1 → after:h1 → transform:h2 → after:h2）
    - 介入 0 件時の SyscallAuditRecord / LlmIoAuditRecord JSON 出力から hookInterventions キー省略（100% 後方互換）
    - 既存 SyscallHook / TxHook / LlmHook 実装への破壊的変更ゼロ

作る成果:
  - [D-2901] HookAfterEnrichError 型、SyscallGate の不変フィールド保護・FIFO hint 連結（2,048 文字上限）・details 非破壊追記（16 キー / 1,024 文字上限）・SecretRedactor 強制
  - [D-2902] SyscallPolicyEvaluation.eligibleForStage6OnEarlyFailure / hookContext / hookInterventions と、Stage 1 EINVAL のみ Stage 6 へ通す厳格分岐（Stage 2/3/3.5/4 拒否・未公開コマンド ENOENT は非通知）
  - [D-2903] HookErrorCallback、Stage 3（通常＆sys_service_call）・Stage 3.5 onTxSquash の Fail-Closed 例外隔離（EPERM: HOOK_ERROR）、Stage 6 transformAfterSyscall / afterSyscall の Fail-Open 例外隔離
  - [D-2904] ServiceAttributedSyscallHook / ServiceAttributedTxHook / ServiceAttributedLlmHook と resolveHookServiceId / unwrapAttributed*Hook
  - [D-2905] HookInterventionRecord と SyscallAuditRecord / LlmIoAuditRecord へのオプショナル hookInterventions 追加・fromJson 復元
  - packages/agent_kernel/test/hook_v2_contracts_test.dart（42_spec_kernel_and_drivers.md §8.1 の全 6 観点）

開始条件・依存:
  - 開始条件: なし（implement 工程開始直後に即着手可能）
  - 依存: なし

完了条件・確認方法:
  - 以下の自己確認コマンドがすべて終了コード 0 で通過すること（E1）:
    1. cd packages/agent_kernel; dart analyze --fatal-infos
    2. cd packages/agent_kernel; dart test test/hook_v2_contracts_test.dart
    3. cd packages/agent_kernel; dart test
  - packages/agent_kernel/lib/ 配下に dart:io の import が 0 件であること（E3）
  - 返却報告に編集ファイル一覧・コマンド結果要約・Implementer state を含めること

統合先・後続への引き渡し:
  - Gate G1 通過後、Wave 2（WP-02 および WP-03）へ Ring 0 公開 API（packages/agent_kernel/lib/agent_kernel.dart 経由で既に再エクスポート済み）を引き渡す

未実施・未解決:
  - なし（設計・判断事項すべて確定済み）
```

---

### WP-02: Drivers `LlmChatSyscallExecutor` の `LlmHook` 例外隔離・クオータ保証・Tail Note 保護（`packages/agent_drivers`）

```text
WP-ID / 目的 / 対応REQ:
  WP-02 / LlmChatSyscallExecutor に beforeLlmRequest Fail-Closed・afterLlmResponse Fail-Open 例外隔離、afterLlmResponse 例外時の _recordUsageAndAnchor クオータ計上＆llm_io.jsonl 絶対保証、LlmHookAppendTailNote の SecretRedactor ＆上限保護、hookInterventions 監査記録を実装し、単体・異常系テストで検証する / REQ-02, REQ-03（[D-2906], [D-2907]）
  担当役: fm-dev-develop（Wave 2・WP-03 と並列実行可能）

必要な入力・参照版:
  - 基準ソース版: git HEAD 4507572 ＋ WP-01 完了結果（Gate G1 通過版）
  - 仕様正本: docs/plan_20261226_ring1_hook_v2/40_specification.md（§3, §4.2）、docs/plan_20261226_ring1_hook_v2/42_spec_kernel_and_drivers.md（§6, §7, §8.2）
  - 要求正本: docs/plan_20261226_ring1_hook_v2/30_requirement.md（REQ-02, REQ-03）

変更する範囲と維持する振る舞い:
  - 編集可能ファイル（排他所有 2 本）:
    1. packages/agent_drivers/lib/src/llm/llm_chat_syscall_executor.dart
    2. packages/agent_drivers/test/llm_hook_v2_resilience_test.dart（新規）
  - 維持する振る舞い:
    - Segment 0 / Segment 1 メッセージおよび tools 配列のビット不変性
    - Case A ページデルタ管理・ProviderExecutionQueue・リトライ・Vision preflight・Cache Miss 監視
    - 介入 0 件時の LlmIoAuditRecord JSON から hookInterventions キー省略（既存監査テスト 100% 互換）
    - buildLlmChatSyscallDefinition の既存呼び出し元とのソース互換（onHookError はオプショナル引数）

作る成果:
  - [D-2906] LlmChatSyscallExecutor / buildLlmChatSyscallDefinition への onHookError 追加、beforeLlmRequest Fail-Closed（EPERM: HOOK_ERROR・プロバイダ未呼出）、afterLlmResponse Fail-Open（直前有効応答保持＆後続継続）、finally 先頭多層防御による _recordUsageAndAnchor ＆ llm_io.jsonl 絶対保証、LlmIoAuditRecord.hookInterventions 記録
  - [D-2907] maxTailNoteChars (2048) / maxTotalTailNoteChars (4096)・SecretRedactor 強制・Segment 2 末尾限定追記・append_tail_note 介入記録
  - packages/agent_drivers/test/llm_hook_v2_resilience_test.dart（42_spec_kernel_and_drivers.md §8.2 の全 3 観点）

開始条件・依存:
  - 開始条件: Gate G1 通過（WP-01 完了）
  - 依存: WP-01（HookErrorCallback, resolveHookServiceId, HookInterventionRecord, LlmIoAuditRecord.hookInterventions）

完了条件・確認方法:
  - 以下の自己確認コマンドがすべて終了コード 0 で通過すること（E1）:
    1. cd packages/agent_drivers; dart analyze --fatal-infos
    2. cd packages/agent_drivers; dart test test/llm_hook_v2_resilience_test.dart
    3. cd packages/agent_drivers; dart test
  - 返却報告に編集ファイル一覧・コマンド結果要約・Implementer state を含めること

統合先・後続への引き渡し:
  - Gate G2 通過後、Wave 3（WP-04）の kernel_bootstrap.dart へ buildLlmChatSyscallDefinition(..., onHookError: ...) 契約を引き渡す

未実施・未解決:
  - なし
```

---

### WP-03: Core Runtime サービス 3 種 Hook 寄与・合成・`deriveChildSession` 継承・EventBus 透過配信（`packages/agent_runtime`）

```text
WP-ID / 目的 / 対応REQ:
  WP-03 / ServiceSessionContribution 3 種 Hook 寄与口、ServiceRegistry の serviceId 昇順ラップ＆冪等合成、KernelBootstrapConfig のサービス寄与 Hook 分離＆deriveChildSession 継承マトリクス、EventBusAuditLogSink の hookInterventions 透過配信を実装し、単体・マトリクステストを拡張検証する / REQ-03, REQ-04, REQ-05（[D-2908], [D-2909] config部, [D-2910], [D-2911]）
  担当役: fm-dev-develop（Wave 2・WP-02 と並列実行可能）

必要な入力・参照版:
  - 基準ソース版: git HEAD 4507572 ＋ WP-01 完了結果（Gate G1 通過版）
  - 仕様正本: docs/plan_20261226_ring1_hook_v2/40_specification.md（§3, §4.2）、docs/plan_20261226_ring1_hook_v2/42_spec_runtime_and_verification.md（§1, §2.1, §3, §4）
  - 要求正本: docs/plan_20261226_ring1_hook_v2/30_requirement.md（REQ-03, REQ-04, REQ-05）

変更する範囲と維持する振る舞い:
  - 編集可能ファイル（排他所有 6 本）:
    1. packages/agent_runtime/lib/src/services/system_service.dart
    2. packages/agent_runtime/lib/src/services/service_registry.dart
    3. packages/agent_runtime/lib/src/bootstrap/bootstrap_config.dart
    4. packages/agent_runtime/lib/src/bootstrap/event_bus_audit_log_sink.dart
    5. packages/agent_runtime/test/derive_child_session_and_primitives_test.dart
    6. packages/agent_runtime/test/event_bus_core_publishers_test.dart
  - 維持する振る舞い:
    - 既存 6 本番サービスのソースコード無変更（ServiceSessionContribution 新 3 フィールドはすべて既定 const []）
    - セッション固有 hooks / txHooks / llmHooks は全 4 種 DerivedSessionKind でリセット維持
    - EventBus 配信ペイロードは介入 0 件時に hookInterventions キー省略（既存購読者 100% 互換）
    - kernel_bootstrap.dart は本 WP では編集しない（WP-04 排他所有）

作る成果:
  - [D-2908] ServiceSessionContribution.extraSyscallHooks / extraTxHooks / extraLlmHooks、ServiceRegistry.applyContributionsToConfig での serviceId 昇順走査・unwrapAttributed*Hook ＆ ServiceAttributed*Hook 強制ラップ・appliedServiceIds 冪等適用
  - [D-2909] (config部) RuntimeCollaboratorsConfig / KernelBootstrapConfig への serviceSyscallHooks / serviceTxHooks / serviceLlmHooks 追加（getter・copyWith 透過）
  - [D-2910] deriveChildSession の 4 種 DerivedSessionKind 継承マトリクス（autonomousTaskExecution / rehydratedActor 継承、personaConsult / retrospective 隔離）＋ derive_child_session_and_primitives_test.dart 拡張
  - [D-2911] EventBusAuditLogSink._buildSyscallPayload / _buildLlmIoPayload での hookInterventions 透過配信＋ event_bus_core_publishers_test.dart 拡張

開始条件・依存:
  - 開始条件: Gate G1 通過（WP-01 完了）
  - 依存: WP-01（ServiceAttributed*Hook, unwrapAttributed*Hook, HookInterventionRecord）

完了条件・確認方法:
  - 以下の自己確認コマンドがすべて終了コード 0 で通過すること（E1）:
    1. cd packages/agent_runtime; dart analyze --fatal-infos
    2. cd packages/agent_runtime; dart test test/derive_child_session_and_primitives_test.dart test/event_bus_core_publishers_test.dart
  - 返却報告に編集ファイル一覧・コマンド結果要約・Implementer state を含めること

統合先・後続への引き渡し:
  - Gate G2 通過後、Wave 3（WP-04）の kernel_bootstrap.dart およびモック 3 種 E2E 統合テストへ引き渡す

未実施・未解決:
  - なし
```

---

### WP-04: `KernelBootstrap.create` 配線＆モック Ring 1 サービス 3 種 E2E 統合実証（`packages/agent_runtime`）

```text
WP-ID / 目的 / 対応REQ:
  WP-04 / KernelBootstrap.create にセッション固有＋サービス寄与 Hook の決定論的合成順と onHookError stderr 診断出力を配線し、モック Ring 1 サービス 3 種（mock_governor, mock_tool_assist, mock_verification）同時マウント E2E 統合テストで全契約を実証する / REQ-04, REQ-05, REQ-06（[D-2909] bootstrap部, [D-2912] 統合テスト部）
  担当役: fm-dev-develop（Wave 3）

必要な入力・参照版:
  - 基準ソース版: git HEAD 4507572 ＋ WP-01/WP-02/WP-03 完了結果（Gate G2 通過版）
  - 仕様正本: docs/plan_20261226_ring1_hook_v2/40_specification.md（§3, §4.2）、docs/plan_20261226_ring1_hook_v2/42_spec_runtime_and_verification.md（§2.2, §5.1）
  - 要求正本: docs/plan_20261226_ring1_hook_v2/30_requirement.md（REQ-04, REQ-05, REQ-06）

変更する範囲と維持する振る舞い:
  - 編集可能ファイル（排他所有 2 本）:
    1. packages/agent_runtime/lib/src/kernel_bootstrap.dart
    2. packages/agent_runtime/test/ring1_hook_v2_integration_test.dart（新規）
  - 維持する振る舞い:
    - 本番コード・本番 6 Ring 1 サービス・13 パッケージ構成・コア 43 syscall（kAcpSyscallCatalog 42 記述子）を一切変更しない（モック 3 サービスはテストファイル内限定）
    - onHookError 診断出力は必ず SecretRedactor 適用後に stderr.writeln へ出力し、stdout（NDJSON 純粋性 E3-3）を一切汚染しない

作る成果:
  - [D-2909] (bootstrap部) KernelBootstrap.create における effectiveHooks（コア → セッション固有 → サービス寄与）/ effectiveTxHooks / effectiveLlmHooks 合成、および SyscallGate・buildLlmChatSyscallDefinition 双方への onHookError 配線
  - [D-2912] (統合テスト部) packages/agent_runtime/test/ring1_hook_v2_integration_test.dart にて、3 種モックサービス（mock_verification, mock_tool_assist, mock_governor を逆順マウント）による以下一括実証:
    - Segment 0 増分 0 tok（buildDirectToolSchemas / buildServiceIndexBlock / buildMountedServicesReport）
    - マウント順非依存の serviceId 昇順決定論的実行・appliedServiceIds 冪等適用・所有 serviceId 偽装防止（kanban 偽装が mock_tool_assist へ強制帰属）
    - HookAfterEnrichError（Stage 5 失敗＆Stage 1 EINVAL 発火 vs Stage 2 権限拒否非発火）
    - TxHook.onTxSquash 承認前ブロック＆Fail-Closed（EPERM: HOOK_ERROR）
    - LlmHook Soft Cap Tail Note（秘密マスク＆Segment 0/1 不変）・Hard Cap ブロック・afterLlmResponse Fail-Open 例外隔離＆クオータ計上保証
    - deriveChildSession(autonomousTaskExecution / rehydratedActor) 派生先 KernelBootstrap での実発火と personaConsult / retrospective での隔離
    - syscalls.jsonl / llm_io.jsonl / SystemEventBus への hookInterventions 帰属記録

開始条件・依存:
  - 開始条件: Gate G2 通過（WP-02・WP-03 双方完了）
  - 依存: WP-02（buildLlmChatSyscallDefinition の onHookError 引数）、WP-03（serviceSyscallHooks / serviceTxHooks / serviceLlmHooks, ServiceRegistry, EventBusAuditLogSink）

完了条件・確認方法:
  - 以下の自己確認コマンドがすべて終了コード 0 で通過すること（E1）:
    1. cd packages/agent_runtime; dart analyze --fatal-infos
    2. cd packages/agent_runtime; dart test test/ring1_hook_v2_integration_test.dart
    3. cd packages/agent_runtime; dart test
    4. cd packages/agent_acp; dart test test/stage3_architecture_and_purity_test.dart
  - 返却報告に編集ファイル一覧・コマンド結果要約・Implementer state を含めること

統合先・後続への引き渡し:
  - Gate G3 通過後、Wave 4（WP-05: fm-dev-tester）へ全実装・テスト一式を引き渡す

未実施・未解決:
  - なし
```

---

### WP-05: 全体回帰・3 `.exe` AOT 再ビルド・SDK 除外クリーン `PATH` 起動回帰検証（`fm-dev-tester`）

```text
WP-ID / 目的 / 対応REQ:
  WP-05 / 全 13 パッケージ品質ゲート（mise run check）・アーキテクチャ純粋性（E3-1〜E3-7）・3 .exe AOT 再ビルド（mise run build）＆SHA-256 採取・SDK 除外クリーン PATH 環境での 3 .exe 実起動回帰観測（E2）を実施し、env_manifest.md 更新材料を採取・報告する / REQ-06（[D-2912] 全件回帰・AOT 検証部）
  担当役: fm-dev-tester（Wave 4）

必要な入力・参照版:
  - 基準ソース版: git HEAD 4507572 ＋ WP-01〜WP-04 完了後の作業ツリー（Gate G3 通過版）
  - 仕様正本: docs/plan_20261226_ring1_hook_v2/30_requirement.md（REQ-06, §4）、docs/plan_20261226_ring1_hook_v2/42_spec_runtime_and_verification.md（§5.2）、docs/plan_20261226_ring1_hook_v2/env_manifest.md

変更する範囲と維持する振る舞い:
  - ソースコード・テストコード・計画文書の編集は禁止（read-only 検証＋ビルド実行のみ）
  - 一時スクリプト・中間出力が必要な場合のみプロジェクトトップの .planworks/ 配下を使用し、検証完了後に削除する（docs/ 配下に一時ファイルを作らない）
  - build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe のみ mise run build により再生成される

作る成果:
  - 以下 5 項目の実測結果と env_manifest.md 更新材料（返却報告に記載）:
    1. mise run check（web:check ＋ 全 13 パッケージ dart analyze エラー・警告 0 件 ＋ 全 13 パッケージ dart test 全件通過）の実行結果（E1）
    2. packages/agent_acp/test/stage3_architecture_and_purity_test.dart 通過確認（コア 43 syscall / kAcpSyscallCatalog 42 記述子 / 13 パッケージ / 6 本番サービス / 64 RPC / E3-1〜E3-7 維持）（E1）
    3. mise run build 実行結果（E1）と Get-FileHash -Algorithm SHA256 による再ビルド後 3 .exe の SHA-256（ベースライン 4507572 の値と異なることを確認）
    4. SDK 除外クリーン PATH 環境（Dart SDK・mise を PATH から除外した素の Windows 環境）での 3 .exe 実起動回帰観測結果（E2）:
       - build/agent_os_daemon.exe: initialize / _fm_agent_os/status 等の JSON-RPC 往復と stdout 100% NDJSON 純粋性（非 JSON 汚染 0 行）
       - build/acp_cli_client.exe: context inspect ゼロ HTTP 回帰
       - build/acp_kanban_app.exe: クリーン PATH 起動疎通（ヘルプ/バージョン/起動応答）
    5. 最終テストファイル総数（packages/*/test/**/*_test.dart の実件数：ベースライン 231 → 234 件見込み）および env_manifest.md §2/§3/§4/§5 追記用データ

開始条件・依存:
  - 開始条件: Gate G3 通過（WP-01〜WP-04 完了）
  - 依存: WP-01, WP-02, WP-03, WP-04

完了条件・確認方法:
  - 実行コマンド例:
    1. mise run check
    2. cd packages/agent_acp; dart test test/stage3_architecture_and_purity_test.dart
    3. mise run build
    4. Get-FileHash -Algorithm SHA256 build/agent_os_daemon.exe, build/acp_cli_client.exe, build/acp_kanban_app.exe
    5. (Get-ChildItem -Path packages -Recurse -Filter "*_test.dart").Count
    6. クリーン PATH（$env:PATH = "C:\Windows\System32;C:\Windows" 等）サブシェルでの 3 .exe 実起動観測
  - すべての自動テスト・ビルド・実起動観測が合格し、失敗・skip・観測不能がないこと（失敗時は再現コマンドと症状を返却し、leader が修正ループへ戻す）

統合先・後続への引き渡し:
  - Gate G4 通過後、leader が env_manifest.md 更新材料を取り込み、Wave 5（WP-06: fm-dev-release）を起動する

未実施・未解決:
  - なし（検証手順・E1/E2 範囲は B-6 案 1 で確定済み）
```

---

### WP-06: As-Built 現行 3 文書の Hook V2 契約同期（`fm-dev-release`）

```text
WP-ID / 目的 / 対応REQ:
  WP-06 / 実装・全件検証完了後の確定仕様に合わせて As-Built 現行 3 文書（docs/ref_kernel.md, docs/service_architect.md, docs/architect.md）を Hook V2 契約へ同期する / REQ-07（[D-2913]）
  担当役: fm-dev-release（Wave 5）

必要な入力・参照版:
  - 基準ソース版: Gate G4 通過済みの実装コード＋WP-05 検証結果
  - 仕様正本: docs/plan_20261226_ring1_hook_v2/40_specification.md、docs/plan_20261226_ring1_hook_v2/42_spec_kernel_and_drivers.md、docs/plan_20261226_ring1_hook_v2/42_spec_runtime_and_verification.md（§6）
  - 要求正本: docs/plan_20261226_ring1_hook_v2/30_requirement.md（REQ-07）

変更する範囲と維持する振る舞い:
  - 編集可能ファイル（排他所有 3 本）:
    1. docs/ref_kernel.md
    2. docs/service_architect.md
    3. docs/architect.md
  - 維持する振る舞い:
    - 既存の確定済み記述（コア 43 syscall・6 本番 Ring 1 サービス・13 パッケージ構成等）を破壊しない
    - 未実装の Phase C 本番サービス（agent_tool_assist / agent_verification / agent_governor）を実装済みと誤記せず、「Hook V2 基盤（実装済み）」と「Phase C サービス（未実装・後続ステップ）」を明確に区別する
    - ソースコード・テスト・計画文書（90_status.md 等）は編集しない

作る成果:
  - [D-2913] に基づく現行 3 文書の同期:
    1. docs/ref_kernel.md: HookAfterEnrichError・Stage 1 EINVAL 早期失敗通知境界・フェーズ別ハイブリッド例外隔離規約（事前 Fail-Closed EPERM: HOOK_ERROR / 事後 Fail-Open＆afterLlmResponse クオータ計上保証）・ServiceAttributed*Hook・HookInterventionRecord（0 件時省略）
    2. docs/service_architect.md: ServiceSessionContribution 3 種 Hook 寄与口・ServiceRegistry serviceId 昇順ラップ＆冪等合成・deriveChildSession 継承マトリクス・EventBusAuditLogSink hookInterventions 透過配信
    3. docs/architect.md: Hook V2 基盤の実装済みステータスと 3 層責務境界サマリ

開始条件・依存:
  - 開始条件: Gate G4 通過（WP-05 完了・全実装＆検証確定）
  - 依存: WP-01〜WP-05

完了条件・確認方法:
  - 更新した現行 3 文書と実際の実装コード・テスト結果（WP-05 報告）を突合し、矛盾・未実装サービスの誤記・リンク切れがないこと（E3）
  - git diff --stat docs/ で変更が上記 3 文書のみに収まっていること

統合先・後続への引き渡し:
  - Gate G5 通過後、leader が env_manifest.md と 90_status.md を最新化し、独立受け入れ（fm-dev-acceptance）へ引き渡す

未実施・未解決:
  - なし
```

---

## 5. REQ → 設計 ID → WP → 検証・受け入れ対応マトリクス（`90_status.md` 反映材料）

| REQ | 対象設計 ID | 担当 WP（実装・検証・文書） | Evidence class | 受け入れ判定時の主な確認対象 |
| :--- | :--- | :--- | :---: | :--- |
| `REQ-01` | `D-2901`, `D-2902` | `WP-01`（実装・単体）→ `WP-04`（E2E）→ `WP-05`（全件回帰） | `E1`, `E3` | `hook_v2_contracts_test.dart`・`ring1_hook_v2_integration_test.dart`・`syscall_hook.dart` / `syscall_policy_pipeline.dart` / `syscall_gate.dart` |
| `REQ-02` | `D-2903`, `D-2906`, `D-2907` | `WP-01`（Ring 0）＋ `WP-02`（Drivers）→ `WP-04`（`onHookError` 配線・E2E）→ `WP-05` | `E1`, `E3` | `hook_v2_contracts_test.dart`・`llm_hook_v2_resilience_test.dart`・`llm_chat_syscall_executor.dart`・`syscall_policy_pipeline.dart` / `syscall_gate.dart` |
| `REQ-03` | `D-2904`, `D-2905`, `D-2906`, `D-2907`, `D-2911` | `WP-01`（スキーマ・ラッパー）＋ `WP-02`（LLM 監査）＋ `WP-03`（EventBus）→ `WP-04` → `WP-05` | `E1`, `E3` | `audit_logger.dart`・`event_bus_audit_log_sink.dart`・`event_bus_core_publishers_test.dart`・`hook_v2_contracts_test.dart`・`llm_hook_v2_resilience_test.dart` |
| `REQ-04` | `D-2904`, `D-2908`, `D-2909` | `WP-01`（ラッパー）→ `WP-03`（寄与口・合成）→ `WP-04`（Bootstrap 配線・E2E）→ `WP-05` | `E1`, `E3` | `system_service.dart`・`service_registry.dart`・`bootstrap_config.dart`・`kernel_bootstrap.dart`・`ring1_hook_v2_integration_test.dart` |
| `REQ-05` | `D-2909`, `D-2910` | `WP-03`（`deriveChildSession`・マトリクス）→ `WP-04`（実発火 E2E）→ `WP-05` | `E1`, `E3` | `bootstrap_config.dart`・`derive_child_session_and_primitives_test.dart`・`ring1_hook_v2_integration_test.dart` |
| `REQ-06` | `D-2912` | `WP-04`（モック 3 サービス E2E）→ `WP-05`（`mise run check`・`mise run build`・3 `.exe` SHA-256・クリーン `PATH` `E2`） | `E1`, `E2`, `E3` | `ring1_hook_v2_integration_test.dart`・`stage3_architecture_and_purity_test.dart`・`mise run check`・`mise run build`・クリーン `PATH` 観測ログ |
| `REQ-07` | `D-2913` | `WP-06`（As-Built 現行 3 文書同期） | `E3` | `docs/ref_kernel.md`・`docs/service_architect.md`・`docs/architect.md` と実装・テスト結果の突合 |

---

## 6. 独立受け入れ（`fm-dev-acceptance`）への引き渡し手順

Gate G5（`WP-01`〜`WP-06` 全完了）を通過した時点で、Lv.2 implement leader は以下を揃えて独立した Lv.3 `fm-dev-acceptance` へ最終判定を委譲する：

1. **環境宣言の更新（leader 実施）**:
   - `WP-05` が採取した「実装後ソース版（`git rev-parse HEAD`＋未コミット差分要約）・最終テストファイル件数・再ビルド後 3 `.exe` SHA-256・変更履歴」を [env_manifest.md](./env_manifest.md) へ反映する。
2. **進捗正本の最新化（leader 実施）**:
   - [90_status.md](./90_status.md) の `REQ-01`〜`REQ-07` の `Implementer state` を `implemented`、各 `Evidence` にファイルパス＋検索文字列アンカーを記録し、`state: accepting` へ遷移させる（`Acceptance` 列は leader が書き換えず `unverified` のまま `fm-dev-acceptance` へ渡す）。
3. **独立受け入れの実行範囲（`fm-dev-acceptance` 担当・read-only）**:
   - [env_manifest.md](./env_manifest.md) に記載された対象版・`git diff`・テストファイル件数・3 `.exe` SHA-256 を read-only で独立再採取し、`照合済み（一致 / 不一致）` を判定する。
   - [30_requirement.md](./30_requirement.md) の `REQ-01`〜`REQ-07` 全 7 件の受け入れ条件に対し、`E1`（テスト・ビルド実行結果）・`E2`（SDK 除外クリーン `PATH` 3 `.exe` 実起動観測）・`E3`（実装コードおよび As-Built 3 文書照合）を独立確認し、`pass / fail / unverified / human-pending` を報告する。
4. **完了または差し戻し**:
   - 全 7 件 `pass` で `90_status.md` を `state: done`・`plan_index.md` 更新のうえ `complete` を返却する。
   - いずれかに `fail` / `Must-fix` があれば、影響 WP のみを対象に修正ループ（上限: 各 REQ 累積 3 回）へ戻し、変更後の再確認と `env_manifest.md` 更新を経て再受け入れを行う。
