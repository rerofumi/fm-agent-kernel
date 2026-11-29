# 環境宣言（Environment Manifest）— `plan_20261129_bot_kanban_workbench`

1. **実行環境（自己申告）**:
   - OS / シェル: `Windows 11 (10.0.26300.0, windows_x64)` / `PowerShell (pwsh)`
   - ツールチェイン実測値: `Dart SDK 3.14.1 (stable)` / `Jujutsu (jj) 0.47.1-d16ee1fc88a72c54142241b079a34bbf3b033bc0`（`0.46.0` 互換稼働確認済み）
   - ワークスペースルート: `e:\programming\AI_generative\fm-agent-kernel`
   - 構成パッケージ（4 パッケージ）: `packages/agent_kernel`, `packages/agent_drivers`, `packages/agent_runtime`, `packages/agent_acp`
   - 単体 AOT ビルド対象（3 `.exe`）: `build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`（および `dart run packages/agent_acp/bin/acp_kanban_app.dart` 両対応）
2. **対象ソース版・成果物（計画 `r1` 基準）**:
   - 対象参照: Git / Jujutsu colocated `HEAD` commit `90e64b458d1318ff2e45654059387f6f2d6e9e1f` ＋ 先行プラン [`plan_20261129_profiles_and_skills`](../plan_20261129_profiles_and_skills/env_manifest.md)（Phase 1〜3）受入完了済み作業ツリー（本計画策定中に `packages/*` 製品・テストコードへの変更 `0` 件）
   - 計画開始時点の基準 AOT 3 `.exe` SHA-256（先行 Phase 1〜3 受入完了版と完全一致）：
     - `build/agent_os_daemon.exe`: `93DFD1A7C2880D74A43200826FEC26C6494364BAD6E35BDAFD96A1FEEC8E17D4`
     - `build/acp_cli_client.exe`: `F21CE77D6F3FC24259CA4D1602D75BDFF926765DDEC2A189F0E0EA42689144A3`
     - `build/acp_kanban_app.exe`: `BFA08C57992178C12EBBAF58A813D2DCF6873C2E7829B8C2DDBFC24AA404CB41`
   - 対象範囲（計画 `r1` 正本文書一式 — `docs/plan_20261129_bot_kanban_workbench/` および関連資料）：
     - `../plan_20261129_profiles_and_skills/00_nextplan.md`: SHA-256 `8836DB9AF16F89E9292A2A011FC4541B9EB0DCD05FD1510695F804C14228BD80`
     - `../cheatsheet/bot_kanban_workbench_boundaries.md`: SHA-256 `712DB2E3310D89DB277D88ECE8BC25CC71BFFB604C5B2ADEAC53711F002A8D20`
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
   - 特定・照合方法: `git rev-parse HEAD` / `git status --short` による基準ソース版の確認、および PowerShell `Get-FileHash -Algorithm SHA256` による計画文書群・AOT `.exe` 成果物の内容ハッシュ照合。
3. **テスト資産・fixture**:
   - 対象範囲: `packages/**/test/*_test.dart`（および `packages/agent_drivers/test/fixtures/mock_stdio_mcp_server.dart`）
   - 計画時確認件数: **76 ファイル**（470 テストケース、`WP-1`〜`WP-6` で計 13 本の新規テストファイルを追加し、実装完了時は 89 ファイル予定）
   - 対象参照: Git commit `90e64b458d1318ff2e45654059387f6f2d6e9e1f` ＋ Phase 1〜3 受入完了済み作業ツリー（本計画工程でのテスト変更 `0` 件）
   - 特記事項:
     - 本番 3 バイナリには故障注入・SSRF 緩和等のテスト専用バックドアフラグを一切含めない（`E3-5` 強制）。
     - `E1` 自動テストおよび `WP-7` の `E2` 実サーバー検証は、ループバック模擬 HTTP サーバー（`--ollama-url` 等）・実 `jj 0.47.1` 一時リポジトリ・単一コマンド自己完結 HTTP/WS クライアント（`--port 0 --no-open-browser`）で決定論的に実行可能であり、外部ネットワークや有料 API キーに依存しない。秘密値は `SecretRedactor` / `WireSecretRedactor` により保護される。
4. **採取・突合手段と結果**:
   - 使用手段: PowerShell 標準コマンド（`git rev-parse HEAD`, `git status --short`, `Get-ChildItem`, `Get-FileHash -Algorithm SHA256`）による直接採取（外部 Python スクリプト不使用：標準コマンドのみで 100% バイト一致照合が可能なため）。
   - 照合結果:
     - 基準 commit `90e64b458d1318ff2e45654059387f6f2d6e9e1f` および Phase 1〜3 受入完了版 AOT 3 `.exe` SHA-256: `照合済み（一致）`
     - テスト資産件数 `76` ファイル: `照合済み（一致）`
     - 上記計画文書 11 点の SHA-256（`PT-07`/`PT-08` 改訂反映版）: `照合済み（一致）`（`PT-09` 独立再照合でも 11/11 一致確認済み）
     - `50_review_notes.md`（`PT-09` 差分再レビュー完了確定版）の SHA-256: `照合済み（一致）`
5. **変更履歴（ready 以降）**:
   - （`ready` 確定以降の実装・総合検証・受け入れ時に更新記録する）
