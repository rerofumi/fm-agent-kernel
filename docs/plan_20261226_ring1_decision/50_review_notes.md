# 50. 計画レビュー記録（`50_review_notes.md`）— Ring 1 `agent_decision` ＆ マルチプロバイダ Decisions ドライバ導入計画

- **プラン**: `docs/plan_20261226_ring1_decision/`（区分: `Full`, `worklog: disabled`, 指摘対応モード: `通常`）
- **レビュー作業 ID / 担当**: `PT-05`（初回レビュー）→ `PT-05b`（差分再レビュー） / Lv.3 `fm-dev-reviewer`（会話 ID: `0a53f694-59d3-42ed-9274-afd12118050b`）
- **レビュー対象計画版 / 基準ソース版**: 初回計画版 `r1`（`PT-06a`・`PT-06b` 差分修正反映済み） / `git HEAD 41491cc`（`41491ccb16167c4d6752b54142f1d7b09581ca21`）
- **現在の計画レビュー最終判定**: **`ready`**（`PT-05b` にて `Must-fix` 2 件 `RV-001`・`RV-002` 全件解消確認、残存 `Critical` / `Must-fix` **0 件**、`Suggest` 3 件 `RV-003`〜`RV-005` は通常モードにより記録保持・見送り；詳細は下記 §6）
- **次に進みたい作業**: Lv.2 `implement` leader（`fm-dev-implement`）による Wave 1（`WP-1A`）からの製品実装着手

---

## 1. 初回計画レビュー（`r1` / `PT-05`）総括・判定

- **今回の確認ゴール**: 初回計画版 `r1`（`10_claim.md`, `20_app_requirement.md`, `30_requirement.md`, `40_specification.md`, `42_spec_*.md` 3 本, `41_work_packages.md`, `60_review_packet.md`, `env_manifest.md`, および技術調査 `docs/cheatsheet/llm_decisions_api.md`）が、利用者合意（基本制約および `B-1`〜`B-5`）と現行コードベース `git HEAD 41491cc` の実体に照らして、破綻・漏れ・矛盾なく実装工程（Wave 1 `WP-1A`〜Wave 5 `WP-5B`）へ進める状態かを検証する。
- **総合判定**: **`needs_fix`**（局所的な `Must-fix` **2 件**: `RV-001`, `RV-002`；`Critical` **0 件**；任意改善 `Suggest` **3 件**: `RV-003`〜`RV-005`）
- **判定要旨**:
  1. 利用者合意事項（新規 `LlmProviderId` 不追加・既存 6 プロバイダ＋`openai-compat` 2 方言吸収・`nous-portal` 0 HTTP Fail-Fast・テキスト＋静止画限定＆音声除外・参照渡しコンテキスト無汚染＆自由文 `0` 文字・`.agent_os/models.json` `"decision"` 指定・未設定時 `0 tok`／悪影響ゼロ・Ring 0 変更 0 行・`B-1`〜`B-5` 全選択）は `30_requirement.md`（`REQ-01`〜`REQ-09` 全 9 件 `今回実装`）から `40`/`42_*`・`41` まで一貫して反映されている。
  2. ID 一意性（`REQ-01`〜`REQ-09`, `D-3001`〜`D-3016`［既存全プラン・全パッケージとの重複 `0` 件を機械検索で確認］, `WP-1A`〜`WP-5B`）、`ServiceHostRuntime` 全 7 実装／モッククラス捕捉、既存契約テスト追従網羅性、並列 Wave（Wave 3 の 3 並列・Wave 4 後半の 2 並列）の排他ファイル所有権、および `env_manifest.md` の実測基準値はすべて実環境・現行コードと一致している。
  3. ただし現行コードとの `E3` 実体照合および反例検証により、① **Mode C（`--bot-home` ＋ 外部リポジトリ `--cwd`）における `OwnSessionIoSpillReader` のホストパス解決基底ディレクトリの不一致**（`stateRootDir` ではなく `workspaceHostRoot` を参照しているため Mode C で自セッション `io_spill` が常に `ENOENT` になる：`RV-001`）、および ② **利用者向けレビュー資料 `60_review_packet.md` における質問型名・上限数・`rank` 対象・未設定時 `commandCounts` 表記の正本 `30`/`42` との不一致**（`RV-002`）の 2 点が確認されたため、実装着手前に当該 2 ファイルの局所修正と差分再確認を要する。

---

## 2. 環境宣言（`env_manifest.md`）および現行コードベース独立照合結果（Read-Only）

### 2.1 `env_manifest.md` の独立再採取・照合結果

| 照合項目 | `env_manifest.md` 宣言値 | レビュアー独立再採取結果（Read-Only） | 判定 |
| :--- | :--- | :--- | :---: |
| Git `HEAD` コミット | `41491ccb16167c4d6752b54142f1d7b09581ca21` (`41491cc`) | `git rev-parse HEAD` → `41491ccb16167c4d6752b54142f1d7b09581ca21` | **照合済み（一致）** |
| 作業ツリー未変更範囲 | `packages/**`, `build/**`, `pubspec.*`, `mise.toml` 変更 0 件 | `git status --short` および `git diff 41491cc -- packages/ build/ pubspec.yaml pubspec.lock mise.toml` 出力空（未コミットは `docs/cheatsheet/{index,link,llm_decisions_api}.md`, `docs/plan_index.md`, `docs/plan_20261226_ring1_decision/**` のみ） | **照合済み（一致）** |
| 基準テストファイル件数 | `234` 件（`packages/*/test/**/*_test.dart`） | `(Get-ChildItem -Path packages -Recurse -Filter "*_test.dart").Count` → `234` | **照合済み（一致）** |
| `build/agent_os_daemon.exe` SHA-256 | `8CAB3DD2E59C4B050935320F11FDDE386597655A5B4D33539C02B121A193BB7E` | `Get-FileHash -Algorithm SHA256` → `8CAB3DD2E59C4B050935320F11FDDE386597655A5B4D33539C02B121A193BB7E`（根拠: `docs/plan_20261226_ring1_decision/env_manifest.md:"8CAB3DD2E59C4B050935320F11FDDE386597655A5B4D33539C02B121A193BB7E"`） | **照合済み（一致）** |
| `build/acp_cli_client.exe` SHA-256 | `AAB315FB35F44B510148D075B0B9B23D691987A8E0BC70A59C88BD9A05430C03` | `Get-FileHash -Algorithm SHA256` → `AAB315FB35F44B510148D075B0B9B23D691987A8E0BC70A59C88BD9A05430C03` | **照合済み（一致）** |
| `build/acp_kanban_app.exe` SHA-256 | `548C6B6C0042CE92D1F6DF23542A36B78DBECE9E9DB9D7E60EB002AD9BC680BE` | `Get-FileHash -Algorithm SHA256` → `548C6B6C0042CE92D1F6DF23542A36B78DBECE9E9DB9D7E60EB002AD9BC680BE` | **照合済み（一致）** |
| Dart SDK / `mise` バージョン | Dart `3.14.1` / `mise 2026.12.15` | `dart --version` → `3.14.1 (stable)`、`mise --version` → `2026.12.15 windows-x64` | **照合済み（一致）** |

### 2.2 現行ソース・テストコードとの `E3` 実体照合結果

1. **`packages/agent_drivers` 系**:
   - `ModelsConfig.parseJsonString`（`packages/agent_drivers/lib/src/llm/models_config.dart:"final rawProviders = decoded['providers'];"`）の `rawProviders == null` 早期 return、`ModelFamilyCatalog.lookupStaticVisionCapability`（`packages/agent_drivers/lib/src/llm/model_family_catalog.dart:"static bool? lookupStaticVisionCapability("`）の `gemini` 分岐および `gpt-6-luna` 通過、`LlmProviderStrategy`（`packages/agent_drivers/lib/src/llm/llm_provider_strategy.dart:"final class _OpenAiCompatStrategy extends LlmProviderStrategy"`）のカタログ除外境界、`ProviderEndpointRegistry._normalizeLoopbackHost`（`packages/agent_drivers/lib/src/llm/provider_endpoint_registry.dart:"static Uri _normalizeLoopbackHost("`）より前に `IpAddressGuard.isAlwaysBlockedMetadataOrReservedAddress`（`packages/agent_drivers/lib/src/common/ip_address_guard.dart:"static bool isAlwaysBlockedMetadataOrReservedAddress("`）を通す SSRF 検査順序、`ProviderExecutionQueue.acquire`（`packages/agent_drivers/lib/src/llm/provider_execution_queue.dart:"Future<ProviderQueueLease> acquire({"`）、ならびに `PureDartImageSanitizer` / `FileMediaBlobStore` / `FsGlobMatcher` / `FsSearchOps.checkSkillsReadAccess` / `Utf8TextGuard` / `JjDriver.diff` の公開バレル export と実シグネチャが `[D-3001]`〜`[D-3005]`・`[D-3008]` と完全整合することを確認した。
2. **`ServiceHostRuntime` / `SystemServiceHost` 実装・モック全数照合**:
   - `git grep` で全パッケージを走査し、`implements` / `extends` するクラスが本番 2 件（`AcpServer`, `_ScopedSystemServiceHost`：`packages/agent_acp/lib/src/acp_server.dart:"class AcpServer implements AcpServerHost, SystemServiceHost"`）＋テストモック 5 件（`_FullStubSystemServiceHost`, `_FakeConferenceHost`, `_FakeRuntimeHost`, `_CapturingSystemServiceHost`, `_MockSystemServiceHost`）の **計 7 クラスのみ**であり、`41_work_packages.md` の `WP-2A` に 1 件の漏れもなく同時割当されていることを確認した（`agent_mcp_hub` / `agent_shared_board` のモックは意図的に `ServiceHostRuntime` 非実装のため影響ゼロ）。
3. **減衰委譲・Hook V2 非破壊・`QuotaLedger`・アンカー保護**:
   - `SyscallCatalog` の `sys_service_list` / `sys_service_describe` / `sys_service_call`（`packages/agent_runtime/lib/src/syscalls/syscall_catalog.dart:"name: kSysServiceCallName,"`）が既に `minStage: 1, allowedInRing3: true, allowedInWebResearcher: false, allowedInConsultSession: true, allowedInGroupChat: true` を持ち、Ring 0 `CapabilityTable.deriveForChild`（`packages/agent_kernel/lib/src/capability.dart:"final parentUnion = isServiceScope(resourceScope)"`）および `hasScopedRightForContext` により Ring 0 変更 0 行で Ring 3 / `consult:*` / `conference:*` 減衰委譲が成立し、`deriveChildSession`（`packages/agent_runtime/lib/src/bootstrap/bootstrap_config.dart:"KernelBootstrapConfig deriveChildSession({"`）の Hook V2 隔離契約も維持されることを確認した。
4. **`Conference` / `Growth` フック位置と既存契約テスト網羅性**:
   - `GroupChatOrchestrator._executeBrainstormParticipantTurn`（`packages/agent_conference/lib/src/group_chat_orchestrator.dart:"Future<_ParticipantTurnOutcome> _executeBrainstormParticipantTurn({"`）の `!isMention` 分岐および `lastCommittedImageIndexByPersona` 非更新契約、`GrowthCoordinator`（`packages/agent_growth/lib/src/growth_coordinator.dart:"Future<BackgroundJobRecord?> _flushPendingBuffer("`）における `_runTelemetryUpdate` 完了後トリアージと必須 3 系統（`triggerReflectNow`/`triggerReflectForPersona`, `onRollbackTriggered`/`suspectTentativeSkills`, `outcomeKind == 'card_rework'`）の分離を確認した。
   - `packages/*/test/` 横断検索により、プロファイル件数（6 → 7 / 4 → 5）・フル RPC ルート数（64 → 65：`packages/agent_acp/test/acp_rpc_router_and_syscall_catalog_test.dart:"AcpServer registers all 64 client->daemon RPC routes"` 他 2 本）・Ring 1 順序対（30 → 42：`packages/agent_acp/test/stage3_architecture_and_purity_test.dart:"Must check all 30 ordered pairs across 6 Ring 1 packages"`）・Pure-Wire `KanbanCliRunner._allowedServiceIds`（`packages/agent_workbench/lib/src/kanban_cli_runner.dart:"static const Set<String> _allowedServiceIds = <String>{"`）を検証する全既存テストが `WP-4A` / `WP-4B` / `WP-4C` の編集対象台帳に漏れなく含まれていることを確認した。

---

## 3. 進行を妨げる指摘事項（`Must-fix`：2 件）

### `RV-001`（`Must-fix`）：Mode C における `OwnSessionIoSpillReader` のホストパス解決基底ディレクトリ不一致

```text
所見ID: RV-001
分類 / 対象版 / 対象箇所:
  Must-fix / 初回計画版 r1 /
  docs/plan_20261226_ring1_decision/42_spec_decision_service_and_security.md §3.1(2) [D-3008] および §7(1)
Evidence class / Evidence:
  - E4（合意要件）:
    - docs/plan_20261226_ring1_decision/30_requirement.md:"自セッション `io_spill` 退避出力参照"（REQ-04 AC1b）
    - docs/plan_20261226_ring1_decision/42_spec_decision_service_and_security.md:"Mode A・B・C"（[D-3010] §5.1）
  - E3（現行実装と設計書の照合）:
    - packages/agent_runtime/lib/src/bootstrap/bootstrap_driver_wiring.dart:"final stateRootDir ="
    - packages/agent_domain/lib/src/execution_roots.dart:"String get stateRootDir => agentHomeDir ?? targetWorkspaceDir;"
    - packages/agent_drivers/lib/src/audit/file_payload_spill_backend.dart:"final class FilePayloadSpillBackend implements PayloadSpillBackend"
    - packages/agent_runtime/lib/src/kernel_bootstrap.dart:"String get workspaceHostRoot => _namespace.workspaceHostRoot!;"
    - docs/plan_20261226_ring1_decision/42_spec_decision_service_and_security.md:"sessionContext.bootstrap.workspaceHostRoot"
未実施・未解決（観測した不足・矛盾）:
  現行実装の BootstrapDriverWiring.wire では、IoPayloadCapper および FilePayloadSpillBackend の保存先ルートは
  workspaceHostRoot ではなく stateRootDir（Bot Mode［Mode B・Mode C］では agentHomeDir、Mode A では targetWorkspaceDir）
  に統一配線されている（既存仕様 [D-803] §2.2）。
  そのため Mode C（--bot-home <botHome> --cwd <externalRepo>、または Bot Mode での外部リポジトリ ws-card-* 実行）において
  IoPayloadCapper が退避ファイルを生成すると、実ファイルは <botHome>/.agent_os/io_spill/<safeSessionId>/<file>.txt に保存される一方、
  ツール出力には仮想パス '/workspace/.agent_os/io_spill/<safeSessionId>/<file>.txt' が返される。
  しかし [D-3008] §3.1(2) はホストパス解決基底を sessionContext.bootstrap.workspaceHostRoot（＝<externalRepo>）と規定しているため、
  Mode C セッションでは正当な自セッション io_spill ファイルに対する evaluate / rank が 100% 常に ENOENT（ファイル未検出）で失敗する。
次の作業への影響:
  Wave 3 の WP-3A（OwnSessionIoSpillReader 実装）において、設計書どおり実装すると Mode C での REQ-04 AC1b が不成立となる。
対応候補 / 解消を確認する方法:
  1. 42_spec_decision_service_and_security.md §3.1(2) のホストパス解決基底 <root> を sessionContext.bootstrap.workspaceHostRoot から
     sessionContext.bootstrap.ioCapper の実スピル先ルート（spillBackend が FilePayloadSpillBackend ならその workspaceHostRoot、
     それ以外は sessionContext.bootstrap.ioCapper.workspaceHostRoot ?? sessionContext.bootstrap.executionRoots.stateRootDir；
     併せて単体テスト用 InMemoryPayloadSpillBackend 注入時の扱い）へ修正する。
  2. 同 §7(1) または §7(2) のテスト項目に、Mode C（agentHomeDir != targetWorkspaceDir）での自セッション io_spill 読取成功・他セッション拒否ケースを明記する。
  3. 修正後の 42_spec_decision_service_and_security.md §3.1(2)・§7 を差分照合して解消を確認する。
解消状態（PT-05b 差分再確認）:
  解消済み（PT-06a にて修正、PT-05b にて確認。根拠アンカーは §6.2 参照）。
```

### `RV-002`（`Must-fix`）：利用者向けレビュー資料 `60_review_packet.md` と要求・設計正本（`30`/`42`）の仕様値・識別子不一致

```text
所見ID: RV-002
分類 / 対象版 / 対象箇所:
  Must-fix / 初回計画版 r1 /
  docs/plan_20261226_ring1_decision/60_review_packet.md §1(1)・§1(2)
Evidence class / Evidence:
  - E4（正本要求・設計および文書役割契約）:
    - docs/plan_20261226_ring1_decision/30_requirement.md:"| **REQ-01** |"（AC2: 3 質問プリミティブ）
    - docs/plan_20261226_ring1_decision/30_requirement.md:"| **REQ-06** |"（AC2: context inspect 報告値）
    - docs/plan_20261226_ring1_decision/42_spec_decision_service_and_security.md:"D-3007:"（§2.2 evaluate / §2.3 rank）
    - docs/plan_20261226_ring1_decision/42_spec_decision_service_and_security.md:"D-3011:"（§6.1 buildMountedServicesReport）
  - E3（現行実装・対象文書の照合）:
    - packages/agent_runtime/lib/src/services/service_registry.dart:"List<Map<String, dynamic>> buildMountedServicesReport({"
    - docs/plan_20261226_ring1_decision/60_review_packet.md:"最大 32 問の Rubric 採点"
    - docs/plan_20261226_ring1_decision/60_review_packet.md:"direct: 0, discoverable: 0"
未実施・未解決（観測した不足・矛盾）:
  単体で現在の確定結論を利用者へ示すべき 60_review_packet.md §1(1)(2) に、正本 30_requirement.md および 42_spec_decision_service_and_security.md と食い違う記述が 3 点ある：
  1. evaluate の仕様が「最大 32 問の Rubric 採点：boolean / scale / classification」と記載されているが、正本（REQ-01 AC2, [D-3003], [D-3007] §2.2）は
     質問型「predicate / choice / score」、総質問数上限「画像なし 1..128 問・画像あり 1..64 問」である。
  2. rank の対象に「jj diff」が含められているが、正本（[D-3007] §2.2〜§2.3）では jj_diff は単一対象を多問採点する evaluate の target.kind であり、
     rank の candidates.kind は vfs_glob / vfs_files / io_spill_chunks / images の 4 種である。
  3. 未設定時の診断報告を「direct: 0, discoverable: 0・Segment 0 トークン増分 0 tok」と記載しているが、正本（REQ-06 AC2, [D-3011] §6.1）および
     現行 ServiceRegistry.buildMountedServicesReport の契約では、マニフェスト静的内訳 commandCounts は {direct: 0, discoverable: 2, hidden: 0} のまま保持し、
     grantedScopes: [] かつ estimatedToolSchemaTokens: 0 / estimatedServiceIndexTokens: 0 / estimatedSegment0Tokens: 0 として 0 tok を報告する。
次の作業への影響:
  利用者への計画提示内容が実装正本と食い違うほか、WP-2A / WP-4A / WP-5A / acceptance で未設定時の commandCounts.discoverable 期待値（2 vs 0）に解釈割れを生む恐れがある。
対応候補 / 解消を確認する方法:
  60_review_packet.md §1(1)(2) の質問型名（predicate / choice / score）・上限問数（画像なし最大 128 問／画像あり最大 64 問）・
  evaluate / rank 対象種別区分・未設定時 context inspect 表記（estimatedToolSchemaTokens: 0, estimatedServiceIndexTokens: 0, Segment 0 増分 0 tok）を
  30_requirement.md および 42_spec_decision_service_and_security.md と一致させ、差分照合で確認する。
解消状態（PT-05b 差分再確認）:
  解消済み（PT-06b にて修正、PT-05b にて確認。根拠アンカーは §6.2 参照）。
```

---

## 4. 任意改善事項（`Suggest`：3 件 — 通常モードでは見送り可・進行阻害なし）

### `RV-003`（`Suggest`）：`40_specification.md` §5.1 見出しファイル数および `41_work_packages.md` 散文 WP 数の表記統一

```text
所見ID: RV-003
分類 / 対象版 / 対象箇所:
  Suggest / 初回計画版 r1 /
  docs/plan_20261226_ring1_decision/40_specification.md §5.1、docs/plan_20261226_ring1_decision/41_work_packages.md §1.2・§6
Evidence class / Evidence:
  - E3: docs/plan_20261226_ring1_decision/40_specification.md:"### 5.1 新規作成ファイル（17 ファイル）"
  - E3: docs/plan_20261226_ring1_decision/41_work_packages.md:"5 Wave / 6 Gate / 10 WP"
未実施・未解決:
  40_specification.md §5.1 の見出し数値（「17 ファイル」・agent_drivers「6 ファイル」；実箇条書きは計 20 ファイル・agent_drivers 7 ファイルで 41_work_packages.md §3.2 NOTE にて全 20 件捕捉済み）、
  および 41_work_packages.md §1.2・§6 の散文表記「10 WP」（実定義は WP-1A〜WP-5B の計 11 WP、90_status.md・60_review_packet.md も 11 WP）に件数表記の軽微なズレがある。
次の作業への影響:
  実ファイル台帳（N-01〜N-20 の 20 件＋E-01〜E-50 の 50 件）および WP 詳細定義（全 11 WP）に漏れや重複は一切ないため実装阻害はない。
対応候補 / 解消を確認する方法:
  機会があれば「20 ファイル（agent_drivers 7 ファイル）」および「11 WP」へ表記を揃える（見送り可）。
```

### `RV-004`（`Suggest`）：`[D-3010]` `applyReadOnlyIsolatedSessionContributions` 空結果時および `[D-3011]` `direct` 専用サービスの既存非回帰ガード明示

```text
所見ID: RV-004
分類 / 対象版 / 対象箇所:
  Suggest / 初回計画版 r1 /
  docs/plan_20261226_ring1_decision/42_spec_decision_service_and_security.md §5.2(3) [D-3010]・§6.1 [D-3011]
Evidence class / Evidence:
  - E3: packages/agent_runtime/test/group_chat_and_rebind_test.dart:"expect(childConfig.serviceRegistry, isNull);"
  - E3: packages/agent_runtime/test/service_registry_validation_test.dart:"expect(directOnly['estimatedServiceIndexTokens'], equals(0));"
  - E3: docs/plan_20261226_ring1_decision/42_spec_decision_service_and_security.md:"D-3011:"
未実施・未解決:
  1. [D-3010] §5.2(3): applyReadOnlyIsolatedSessionContributions で抽出された readOnlyCaps が空（既存 6 サービスのみ、または decision 未設定時）の場合に
     base を無変更（serviceRegistry: null, extraServiceCapabilities: []）のまま返すようにすると、既存の隔離テスト契約と 100% 互換になる。
  2. [D-3011] §6.1: buildMountedServicesReport の「discoverable（または公開非 hidden）」という括弧書きについて、shared_board 等の direct 専用サービスが
     cspace == null 時は index=0、cspace != null 時は index>0 に揺れるのを防ぐため、現行どおり exposureTier == ServiceExposureTier.discoverable かつ
     schema/CSpace 可視条件を満たすコマンドが存在するときのみ estimatedServiceIndexTokens > 0 とする実装に統一するのが安全である。
次の作業への影響:
  WP-2A 内の実装細部で吸収可能な範囲であり、現行要件に反しない（Gate G2 の既存テスト実行でも即座に検証される）。
対応候補 / 解消を確認する方法:
  WP-2A 実装時の留意点として参照するか、RV-001 修正時に 1 文補足する（見送り可）。
```

### `RV-005`（`Suggest`）：`40_specification.md` §4 の `.agent_os/models.json` 再評価タイミング記述と `KernelBootstrap.reloadContext()` の整合

```text
所見ID: RV-005
分類 / 対象版 / 対象箇所:
  Suggest / 初回計画版 r1 /
  docs/plan_20261226_ring1_decision/40_specification.md §4（状態・キャッシュ失効条件と失効後動作 1）
Evidence class / Evidence:
  - E3: packages/agent_runtime/lib/src/kernel_bootstrap.dart:"SyscallResult<CompiledContextSnapshot> reloadContext()"
  - E3: docs/plan_20261226_ring1_decision/40_specification.md:"KernelBootstrap.reloadContext"
未実施・未解決:
  40_specification.md §4(1) に「.agent_os/models.json 更新後は新規セッションまたは /reload（KernelBootstrap.reloadContext 世代境界）で再評価する」とあるが、
  現行 KernelBootstrap.reloadContext() は作成時固定の _extraServiceCapabilities を再利用しており _serviceRegistry.contributeToSession を再実行しない
  （既存のチャット用 ModelPolicy も新規セッション作成時に評価される設計であり、30_requirement.md にも /reload での models.json 再読込要件はない）。
次の作業への影響:
  30_requirement.md の全 REQ（REQ-01〜REQ-09）達成には影響しない。
対応候補 / 解消を確認する方法:
  40_specification.md §4(1) を「新規セッション作成時（既存 ModelPolicy と同一ライフサイクル）に再評価する」へ揃えるか、
  または WP-2A の kernel_bootstrap.dart 編集時に reloadContext() の世代境界でも contributeToSession を再評価する（見送り可）。
```

---

## 5. 進行可能範囲・未確認事項と前提・必要な再確認

### 5.1 進行可能範囲と開始条件

- **現時点で技術的に確定済みの範囲**:
  - `REQ-01`〜`REQ-09` の全要求定義・受け入れ条件・検証範囲（`30_requirement.md`）
  - `[D-3001]`〜`[D-3007]`、`[D-3009]`〜`[D-3016]` の設計仕様、および `WP-1A`〜`WP-5B`（全 11 WP）の Wave/Gate 閉鎖構造・排他ファイル所有権計画（`41_work_packages.md`）
  - `env_manifest.md` の基準ソース版・テスト件数・3 AOT `.exe` ハッシュ
- **`implement` 工程（Wave 1 `WP-1A`）開始のための条件**:
  - `RV-001`（`42_spec_decision_service_and_security.md` §3.1(2)・§7）および `RV-002`（`60_review_packet.md` §1(1)(2)）の 2 箇所を修正し、当該 2 ファイルの差分再確認で `ready` を確定させること。

### 5.2 未確認事項と前提（進行阻害なし）

- **外部クラウド／実機 LAN エンドポイントへのライブ HTTP 疎通**:
  - 根拠: `docs/cheatsheet/llm_decisions_api.md:"## 4. 未確認事項と再確認条件"` および `docs/plan_20261226_ring1_decision/10_claim.md:"### 解決済み判断 B-5"`。
  - 扱い: サンドボックス隔離制約および利用者合意 `B-5`（案 1）により、外部商用 API 実通信・実機重み推論は今回の検証対象外（`EX` なし）として確定済み。公式一次仕様に基づく両対応デコーダ＋ローカル `HttpServer` モック（`E1`）＋未設定 0 HTTP／障害時ソフトフォールバック＆完全 Fail-Open 契約でリスク緩和されており、次の作業を妨げない。

### 5.3 必要な差分再確認範囲（`RV-001`・`RV-002` 修正後）

- 再レビュー時は全資料の再読を不要とし、以下の **2 ファイルの差分箇所のみ** を確認すれば `ready` 判定へ移行できる：
  1. `docs/plan_20261226_ring1_decision/42_spec_decision_service_and_security.md`（§3.1(2) `OwnSessionIoSpillReader` の `stateRootDir` / `ioCapper` スピル基底解決と §7 の Mode C 確認項目）
  2. `docs/plan_20261226_ring1_decision/60_review_packet.md`（§1(1)(2) の `evaluate` 質問型・上限問数、`rank` 対象種別、未設定時 `context inspect` `0 tok` 記述の正本整合）

---

## 6. 差分再レビュー（`r1` 修正反映 / `PT-05b`）総括・最終判定

- **実施作業 ID / 担当**: `PT-05b` / Lv.3 `fm-dev-reviewer`（会話 ID: `0a53f694-59d3-42ed-9274-afd12118050b`）
- **対象計画版 / 基準ソース版**: 初回計画版 `r1`（`PT-06a`・`PT-06b` 差分修正反映済み） / `git HEAD 41491cc`（`packages/**`・`build/**`・`pubspec.*`・`mise.toml` 無変更を `git diff 41491cc -- packages/ build/ pubspec.yaml pubspec.lock mise.toml` で再確認済み）
- **総合判定**: **`ready`**（残存 `Critical` **0 件**・残存 `Must-fix` **0 件**・新規指摘 **0 件**）

### 6.1 今回実施した差分確認範囲と保持した旧証跡

- **今回再確認した差分対象（2 ファイル）**:
  1. `docs/plan_20261226_ring1_decision/42_spec_decision_service_and_security.md`（`PT-06a` による §3.1(2) `[D-3008]` および §7(1)(2) の改訂差分）
  2. `docs/plan_20261226_ring1_decision/60_review_packet.md`（`PT-06b` による §1(1)(2) の改訂差分）
- **旧証跡を保持した無変更範囲**:
  - `10_claim.md`, `20_app_requirement.md`, `30_requirement.md`, `40_specification.md`, `42_spec_drivers_and_models_config.md`, `42_spec_os_internal_ports_profiles_and_purity.md`, `41_work_packages.md`, `env_manifest.md`, `docs/cheatsheet/llm_decisions_api.md` は `PT-05` 時点から無変更かつ上記 2 件の局所修正と競合・副作用がないため、`PT-05`（§1〜§2）の照合結果を有効な証跡として保持した。

### 6.2 前回指摘（`RV-001`〜`RV-005`）の解消・扱い確認結果

| 所見 ID | レベル | 状態（`PT-05b`） | 確認根拠（Evidence class / Evidence） |
| :---: | :---: | :---: | :--- |
| `RV-001` | `Must-fix` | **解消済み** | `E3` / `E4`:<br/>1) `docs/plan_20261226_ring1_decision/42_spec_decision_service_and_security.md:"spillBackend is InMemoryPayloadSpillBackend"` および `docs/plan_20261226_ring1_decision/42_spec_decision_service_and_security.md:"spillBackend is NoopPayloadSpillBackend"` にて、単体テスト注入時（`InMemoryPayloadSpillBackend`）およびスピル無効構成（`NoopPayloadSpillBackend`）の Fail-Closed 分岐が明記された。<br/>2) `docs/plan_20261226_ring1_decision/42_spec_decision_service_and_security.md:"(spillBackend is FilePayloadSpillBackend ? spillBackend.workspaceHostRoot : null) ?? ioCapper.workspaceHostRoot ?? sessionContext.bootstrap.executionRoots.stateRootDir"` にて、`BootstrapDriverWiring.wire`（`[D-803]`）の実配線と 100% 一致する解決優先順（Mode C で外部リポジトリを指す `sessionContext.bootstrap.workspaceHostRoot` を使用しない規定＋全 4 階層非 symlink・種別・`p.isWithin`・サイズ上限・`Utf8TextGuard` 検査）へ修正された。<br/>3) `docs/plan_20261226_ring1_decision/42_spec_decision_service_and_security.md:"Mode C（`agentHomeDir != targetWorkspaceDir`、すなわち `--bot-home <botHome>` ＋ 外部リポジトリ `targetWorkspaceDir`）"` にて、§7(1)(2) の確認手順に Mode C 自セッション `io_spill` 読取成功・外部リポジトリ側非参照・他セッション拒否ケースが追加された。`41_work_packages.md` `WP-3A` の対象ファイル範囲とも競合ゼロである。 |
| `RV-002` | `Must-fix` | **解消済み** | `E3` / `E4`:<br/>1) `docs/plan_20261226_ring1_decision/60_review_packet.md:"画像なし最大 `128` 問・画像あり最大 `64` 問の Rubric 採点：質問型 `predicate` / `choice` / `score`"` にて、`evaluate` の対象種別（`jj_diff` 含む 7 種）・質問上限・質問型、および `rank` の候補種別（`vfs_glob` / `vfs_files` / `io_spill_chunks` / `images` の 4 種・評価軸 `predicate` / `score`）が正本 `30_requirement.md`（`REQ-01` AC2, `REQ-04` AC1）・`42_spec_decision_service_and_security.md`（`[D-3007]`）と完全一致した。<br/>2) `docs/plan_20261226_ring1_decision/60_review_packet.md:"マニフェスト静的内訳 `commandCounts`（`{direct: 0, discoverable: 2, hidden: 0}`）を保ったまま"` にて、未設定時の `grantedScopes: []`・`estimatedToolSchemaTokens: 0`・`estimatedServiceIndexTokens: 0`・`estimatedSegment0Tokens: 0`（Segment 0 増分 `0 tok`）報告契約が `REQ-06` AC2・`[D-3011]` および現行 `ServiceRegistry.buildMountedServicesReport` と完全一致した。 |
| `RV-003` | `Suggest` | **見送り（記録保持）** | 指摘対応モード `通常`（`docs/plan_20261226_ring1_decision/90_status.md:"計画モード / 指摘対応モード: `通常`"`）に従い見送り。実ファイル台帳（全 70 件）および WP 定義（全 11 WP）に漏れ・重複はなく進行阻害なし。 |
| `RV-004` | `Suggest` | **見送り（記録保持）** | 指摘対応モード `通常` に従い見送り（`WP-2A` 実装時の参考ガードレールとして §4 に保持）。進行阻害なし。 |
| `RV-005` | `Suggest` | **見送り（記録保持）** | 指摘対応モード `通常` に従い見送り（`30_requirement.md` の全受入条件に影響なし）。 |

### 6.3 実装工程（`fm-dev-implement`）への開始根拠対応表

| 次に始める作業 | 確定済みの開始根拠 |
| :--- | :--- |
| **Wave 1（`WP-1A` → `WP-1B` → Gate G1）** | `[D-3001]`〜`[D-3005]`（`42_spec_drivers_and_models_config.md`）、`AcpMethods.decisionStatus`（`[D-3015]`）、`docs/cheatsheet/llm_decisions_api.md` §2〜§3、排他対象 15 ファイル確定・全 13 pkg `dart analyze` 閉鎖条件確定。即時開始可能。 |
| **Wave 2（`WP-2A` → Gate G2）** | Gate G1 通過後、`[D-3006]`（14 pkg 枠・`dart pub get` 単独独占）、`[D-3010]`〜`[D-3012]`（汎用減衰委譲・`buildMountedServicesReport` 同期・`ServiceHostRuntime` 全 7 実装／モック同時追従）確定。全 14 pkg `dart analyze` = 0 閉鎖保証済み。 |
| **Wave 3（`WP-3A` ∥ `WP-3B` ∥ `WP-3C` → Gate G3）** | Gate G2 通過後、`[D-3006]`〜`[D-3009]`（`RV-001` 解消済みの Mode A/B/C `OwnSessionIoSpillReader` 含む）、`[D-3013]`（`Conference` 発言ゲート）、`[D-3014]`（`Growth` トリアージ＆3 系統強制バイパス）の 3 パッケージ完全排他所有権（交差 `∅`・相互 import `0` 件）確定。 |
| **Wave 4（`WP-4A` → Gate G4a → `WP-4B` ∥ `WP-4C` → Gate G4）** | Gate G3 通過後、`[D-3015]`（`full` 7 / `coding` 5 / `core` 0・フル 65 RPC・既存契約テスト 9 本＋Pure-Wire `KanbanCliRunner`）、`[D-3016]`（14 pkg・42 順序対 `stage3_architecture_and_purity_test.dart`）確定。 |
| **Wave 5（`WP-5A` → Gate G5 → `WP-5B` → Gate G6 → 独立 `acceptance`）** | Gate G4 通過後、`30_requirement.md` §4.1 および `env_manifest.md` に基づく `mise run build`・`mise run check`・クリーン `PATH` 3 `.exe` 実観測（`E1`/`E2`/`E3`、`EX` = 0）・Ring 0 diff 0 行・As-Built 現行 5 文書同期手順が確定。 |
