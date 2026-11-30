# 環境宣言（Environment Manifest）— `plan_20261129_bot_kanban_workbench`

1. **実行環境（自己申告）**:
   - OS / シェル: `Windows 11 (10.0.26300.0, windows_x64)` / `PowerShell (pwsh)`
   - ツールチェイン実測値: `Dart SDK 3.14.1 (stable)` / `Jujutsu (jj) 0.47.1-d16ee1fc88a72c54142241b079a34bbf3b033bc0`（`0.46.0` 互換稼働確認済み）
   - ワークスペースルート: `e:\programming\AI_generative\fm-agent-kernel`
   - 構成パッケージ（4 パッケージ）: `packages/agent_kernel`, `packages/agent_drivers`, `packages/agent_runtime`, `packages/agent_acp`
   - 単体 AOT ビルド対象（3 `.exe`）: `build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`（および `dart run packages/agent_acp/bin/acp_kanban_app.dart` 両対応）
2. **対象ソース版・成果物（最終受け入れ対象版 ＆ 計画 `r1` 基準）**:
   - **最終受け入れ対象版（`ACC-01` 全 8 REQ `pass` 対象）**:
     - 対象参照: Git / Jujutsu colocated `HEAD` commit `fc5c80e4ff8ef30200560c0beb1e997eaecb5e90`（`90e64b45...` ＋ Phase 1〜3 完了＆計画 `r1` コミット済み）＋ `WP-1`〜`WP-6` ＋ `WP-7-fix` 実装完了作業ツリー（製品・テストコードの最終変更一式は `git status --short` および `55_verification_evidence.md` §6 で特定可能）
     - 最終受け入れ確定 AOT 3 `.exe` 実測値（`55_verification_evidence.md:"WP7-RETEST-STEP1-SHA256"` ＆ `ACC-01` 独立照合・`REL-01` 最終照合すべて一致）：
       - `build/agent_os_daemon.exe`: SHA-256 `05F9B32DD602DF1CB0B5CEBD2865A491FC38F45DFDAB2845C9CBD0EDA21BBD65` / `11,743,744` bytes / 更新日時 `2026/11/30 1:39:46` (JST)
       - `build/acp_cli_client.exe`: SHA-256 `8AA64042BC233DA4CF0626261CF72B5453B8AD34A96E96139E2EFA220CBD90D0` / `7,617,024` bytes / 更新日時 `2026/11/30 1:39:49` (JST)
       - `build/acp_kanban_app.exe`: SHA-256 `708973F66991B101FB13FCFD222220F2C6F71F942F963898B9206C0B96793CE9` / `7,414,784` bytes / 更新日時 `2026/11/30 1:39:51` (JST)
     - 永続検証証跡（`WP-7` / `WP-7-retest`）:
       - `55_verification_evidence.md`: SHA-256 `CCD3B494BABCB5C28E4EB9B66DDD0D70F3D900850A54C94D99BF45687C28D524`
   - **計画 `r1` 確定時の基準情報（履歴保持）**:
     - 計画時基準参照: Git / Jujutsu colocated `HEAD` commit `90e64b458d1318ff2e45654059387f6f2d6e9e1f` ＋ 先行プラン [`plan_20261129_profiles_and_skills`](../plan_20261129_profiles_and_skills/env_manifest.md)（Phase 1〜3）受入完了済み作業ツリー
     - 計画開始時点の基準 AOT 3 `.exe` SHA-256（Phase 1〜3 受入完了版）：
       - `build/agent_os_daemon.exe`: `93DFD1A7C2880D74A43200826FEC26C6494364BAD6E35BDAFD96A1FEEC8E17D4`
       - `build/acp_cli_client.exe`: `F21CE77D6F3FC24259CA4D1602D75BDFF926765DDEC2A189F0E0EA42689144A3`
       - `build/acp_kanban_app.exe`: `BFA08C57992178C12EBBAF58A813D2DCF6873C2E7829B8C2DDBFC24AA404CB41`
     - 対象範囲（計画 `r1` 正本文書 12 点 — `r1` 確定時点 SHA-256 保持）：
       - `../plan_20261129_profiles_and_skills/00_nextplan.md`: SHA-256 `8836DB9AF16F89E9292A2A011FC4541B9EB0DCD05FD1510695F804C14228BD80`
       - `../cheatsheet/bot_kanban_workbench_boundaries.md`: SHA-256 `712DB2E3310D89DB277D88ECE8BC25CC71BFFB604C5B2ADEAC53711F002A8D20`（※`r1` 確定時および `ACC-01` 完了時ハッシュ。`REL-01` にて §6 再利用知見を追記後のハッシュは §5 を参照）
       - `10_claim.md`: SHA-256 `AF0D5FBD802EC29A3871C101D52ADF5F938CB1795EEDBCE09ECAABBA80D0C32E`
       - `20_app_requirement.md`: SHA-256 `9F764558185F4D2DA0041E3CD564D38F1DE6FD36896039622B29A4A1FECCE306`
       - `30_requirement.md`: SHA-256 `E9F6C15A9669EE1F9033065D1BA5B0D8BFBE6D75EDB945C79CBEB22AC91BC644`
       - `40_specification.md`: SHA-256 `B181FF4CFD4F028C8A883D035094425E0AA387710E6C8004037646B84B4AC9A6`
       - `41_work_packages.md`: SHA-256 `61DEE0AAB1629D0C2BA52B2136589895E0010C1661C10291F99A9879754C0359`
       - `42_spec_board_sod_and_budget.md`: SHA-256 `0E3EAB381CF015CF079F0B9C09D7D04D7FCC7651C26C641019FF44CEC907DD6D`
       - `42_spec_persona_syscalls_and_acp.md`: SHA-256 `9F49195C5F0CB7C0AA876C2BEFF125E04B50CFAE760722BFE4CF5FB87EA6E947`
       - `42_spec_pure_wire_workbench_app.md`: SHA-256 `5AA65C7A982C46FB75D50904498D2F1D17231FEBD4BB5651A116B8A2C108854A`
       - `60_review_packet.md`: SHA-256 `A4922A16A3B1DB21BCB36FABDCC6F6414D45E32886BC5BB9F8D518A048A7A6C0`
       - `50_review_notes.md`: SHA-256 `626CF818CF27D98F90EE764C8B319A9B3EC84AFC0FBB62C112B4D0D87DE5A06B`
   - 特定・照合方法: `git rev-parse HEAD` / `git status --short` による基準ソース版および差分ファイル集合の確認、ならびに PowerShell `Get-FileHash -Algorithm SHA256` / `Get-ChildItem` による計画文書群・検証証跡・AOT `.exe` 成果物の内容ハッシュ・サイズ・更新日時照合。
3. **テスト資産・fixture**:
   - 対象範囲: `packages/**/test/*_test.dart`（および `packages/agent_drivers/test/fixtures/mock_stdio_mcp_server.dart`）
   - 期待件数・出所 / 最終確認件数:
     - 計画時基準: `76` ファイル / `470` テストケース
     - 実装完了・最終受け入れ確認件数（`WP-7-retest` ＆ `ACC-01` 独立照合）: **89 ファイル / 543 テストケース**（`0 fail / 0 skip`、`WP-1`〜`WP-6` で新規 13 ファイル・71 件追加、`WP-7-fix` で回帰テスト 2 件追加）
       - `packages/agent_kernel/test`: `19` ファイル / `140` テスト
       - `packages/agent_drivers/test`: `27` ファイル / `194` テスト
       - `packages/agent_runtime/test`: `25` ファイル / `124` テスト
       - `packages/agent_acp/test`: `18` ファイル / `85` テスト
   - 対象参照: Git commit `fc5c80e4ff8ef30200560c0beb1e997eaecb5e90` ＋ `WP-1`〜`WP-6` ＋ `WP-7-fix` 実装完了作業ツリー（`55_verification_evidence.md:"WP7-RETEST-STEP2-543"`）
   - 特記事項:
     - 本番 3 バイナリには故障注入・SSRF 緩和等のテスト専用バックドアフラグを一切含めない（`E3-5` 強制・`stage3_architecture_and_purity_test.dart` 8/8 pass）。
     - `E1` 自動テストおよび `WP-7` / `WP-7-retest` の `E2` 実サーバー検証は、ループバック模擬 HTTP サーバー（`--ollama-url` 等）・実 `jj 0.47.1` 一時リポジトリ・単一コマンド自己完結 HTTP/WS クライアント（`--port 0 --no-open-browser`）で決定論的に実行可能であり、外部ネットワークや有料 API キーに依存しない。秘密値は `SecretRedactor` / `WireSecretRedactor` により保護される。
4. **採取・突合手段と結果**:
   - 使用手段: PowerShell 標準コマンド（`git rev-parse HEAD`, `git status --short`, `Get-ChildItem`, `Get-FileHash -Algorithm SHA256`, `Test-Path .planworks`）による直接採取（外部 Python スクリプト不使用：標準コマンドのみで 100% バイト一致照合が可能なため）。
   - 照合結果（計画 `r1` 確定時）:
     - 基準 commit `90e64b458d1318ff2e45654059387f6f2d6e9e1f` および Phase 1〜3 受入完了版 AOT 3 `.exe` SHA-256: `照合済み（一致）`
     - テスト資産件数 `76` ファイル: `照合済み（一致）`
     - 計画文書 12 点の SHA-256（`PT-09` 差分再レビュー完了確定版）: `照合済み（一致）`
   - 照合結果（最終受け入れ `ACC-01` ＆ 完了処理 `REL-01`）:
     - 基準 commit `fc5c80e4ff8ef30200560c0beb1e997eaecb5e90` ＆ 作業ツリー（`WP-1`〜`WP-6` ＋ `WP-7-fix`）: `照合済み（一致）`
     - 最終 AOT 3 `.exe` SHA-256・サイズ・更新日時（`WP7-RETEST-STEP1-SHA256` と現在 `build/*.exe` の比較）: `照合済み（一致）`
     - テスト資産件数 `89` ファイル / `543` テスト（`WP7-RETEST-STEP2-543`、`ACC-01` 独立 19 ファイル 116 テスト再実行含む）: `照合済み（一致）`
     - 計画 `r1` 正本文書 12 点の SHA-256: `ACC-01` 完了時点で 12/12 `照合済み（一致）`（`REL-01` 完了時点でもプラン内文書 11 点は 11/11 不変一致、`../cheatsheet/bot_kanban_workbench_boundaries.md` は `REL-01` での §6 再利用知見追記により意図的更新）
     - 永続証跡 `55_verification_evidence.md` SHA-256 ＆ `.planworks/` 不在（`Test-Path .planworks == False`）: `照合済み（一致）`
     - `ACC-01` 独立受け入れ判定（`conversation://3ba968eb-45ed-4718-8240-40ae5b131c28`）: **`REQ-01`〜`REQ-08` 全 8 件 `pass`**（`Critical: 0`, `Must-fix: 0`, `Suggest: 1 [ACC-SG-01]` → 本更新で解消）
5. **変更履歴（`ready` 以降）**:

   | 日時 (JST) | 変更項目 | 理由 | 再確認範囲 | 影響を受ける試験結果 |
   | :--- | :--- | :--- | :--- | :--- |
   | `2026-11-30` | `HEAD` 基準を `fc5c80e4ff8ef30200560c0beb1e997eaecb5e90` へ固定 | Phase 1〜3 完了ツリーおよび計画 `r1` 文書一式をコミット済み基準版として実装開始 | `git rev-parse HEAD`, 3 `.exe` SHA-256, 計画 12 文書 SHA-256 | 計画時ベースライン（76 ファイル 470 件）維持 |
   | `2026-11-30` | `WP-1`〜`WP-6` 実装（4 パッケージ拡張・新規 13 テストファイル追加・3 `.exe` 再ビルド） | 採用計画 `r1`（`REQ-01`〜`REQ-08` / `D-901`〜`D-920`）の実装・統合 | `dart analyze`, `stage3` 8/8, 全 4 pkg 89 ファイル 541 件, 3 `.exe` 再ビルド | 初回 `WP-7` で全 541 件 pass・`E2-1` 一致、実機 `E2-2`/`E2-3` で `Must-fix` 2 件（`WP7-MF-01`, `WP7-MF-02`）検出 |
   | `2026-11-30` | `WP-7-fix` 局所修正（`jj_driver.dart`, `kernel_bootstrap.dart`, `actor_session_manager.dart`, `board_coordinator.dart` 修正＋回帰テスト 2 件追加・3 `.exe` 再ビルド） | `WP7-MF-01`（複数カード更新・再起動後 Resume の `jj` stale working copy 回復）および `WP7-MF-02`（`card:*` 隔離ワークスペースの `jjWorkspaceName`/`jjContext` バインド）解消 | `WP-7-retest`：3 `.exe` 独立再ビルド＆SHA-256 確定、`dart analyze` 0 件、`stage3` 8/8、再現 2 件、全 4 pkg 89 ファイル 543 件、形態 A/B 実機 `E2-1`〜`E2-3` 厳格再観測 | **`WP7-RETEST-FINAL`**: 全 543 件 pass・形態 A/B 実機 `E2-1`〜`E2-3` 全項目厳格一致・残存 `Must-fix: 0`（`agent_kernel` ＆ UI 構造 `E3` 照合は未変更かつ自動テスト通過により有効保持） |
   | `2026-11-30` | `ACC-01` 独立受け入れ判定（コード・文書変更なし、完全 read-only） | `REQ-01`〜`REQ-08` の独立最終受け入れ判定 | 対象版・3 `.exe`・計画 12 文書・89 テストファイル・ID 一意性の独立照合、独立 19 ファイル 116 テスト再実行、`55_verification_evidence.md` §6 精査 | **`REQ-01`〜`REQ-08` 全 8 件 `pass`**（`Critical: 0 / Must-fix: 0 / Suggest: 1 [ACC-SG-01]`） |
   | `2026-11-30` | `REL-01` 完了処理・現行文書反映（`env_manifest.md` 更新、`README.md` 反映、`docs/cheatsheet/{bot_kanban_workbench_boundaries,acp_protocol,index}.md` 知見追記） | `ACC-SG-01` 解消および Phase 4 確定内容・再利用知見の現行文書化（製品・テストコード・`build/*.exe`・`90_status.md`・`docs/plan_index.md` は未変更） | `git status --short`, 3 `.exe` SHA-256 不変照合, プラン正本文書 11 点 SHA-256 不変照合, `.planworks/` 不在確認 | 文書のみの変更であり製品コード・テスト・バイナリに影響なし（`ACC-01` 全 8 REQ `pass` 有効保持）。追記後ハッシュ：`README.md` `819B1EF1102065478D94D0A964E729E2DD9AAE384EF19EB4733279E5CFFBD40B`、`bot_kanban_workbench_boundaries.md` `344779780F50C84ACD8F0AA91FF724E4DB7CC74343CD2ADD6D6688F583168E50`、`acp_protocol.md` `823A5852BF0BAD3C8CBEF44E10F8E2A3F5E379939451AE1D91B5BB8098D46739`、`index.md` `EEA602B8D756A0DB3365F5755C94DF1CC0DE42C986522DCA90C5A540CD35C458` |
