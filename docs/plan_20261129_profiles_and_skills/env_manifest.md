# 環境宣言（Environment Manifest）— `plan_20261129_profiles_and_skills`

1. **実行環境（自己申告）**:
   - OS / シェル: `Windows 11 (10.0.26300.0, windows_x64)` / `PowerShell (pwsh)`
   - ツールチェイン実測値: `Dart SDK 3.14.1 (stable)` / `Jujutsu (jj) 0.47.1-d16ee1fc88a72c54142241b079a34bbf3b033bc0`（`0.46.0` 互換稼働確認済み）
   - ワークスペースルート: `e:\programming\AI_generative\fm-agent-kernel`
   - 構成パッケージ（4 パッケージ）: `packages/agent_kernel`, `packages/agent_drivers`, `packages/agent_runtime`, `packages/agent_acp`
   - 単体 AOT ビルド対象（3 `.exe`）: `build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`
2. **対象ソース版・成果物（計画 `r1` 基準）**:
   - 対象参照: Git / Jujutsu colocated `HEAD` commit `95a387a8a0c90cd4c60e7f6a3947dd9b6680eb5b`（製品コード `packages/*` の未コミット変更 `0` 件）
   - 対象範囲（計画 `r1` 正本文書一式 — `docs/plan_20261129_profiles_and_skills/` および関連 `docs/cheatsheet/`）:
     - `fm_agent_kernel_next_action.md`: SHA-256 `DB0D5FC2E57001522D4EF7E739D9543194A355BB1844BAF08BD998CE7316EF84`
     - `fm_agent_kernel_next_action_review.md`: SHA-256 `05C4189141C40EEEF8CF2751149F3BFF059E791FE1471E6C57CC470789A98A31`
     - `00_nextplan.md`: SHA-256 `8836DB9AF16F89E9292A2A011FC4541B9EB0DCD05FD1510695F804C14228BD80`
     - `10_claim.md`: SHA-256 `4CA4D4B623535251291C6CB41C1488F6E6BBE3CB45ADE933AF70208D57DEFDD7`
     - `20_app_requirement.md`: SHA-256 `80488B8FACC9929FBE2338EE6B7AC255ECB86088146A346853C4A292FFB7D422`
     - `30_requirement.md`: SHA-256 `6E2DA21D4D9AC367DCB885778A494516057F41D61BA50619DF70C9A3781CC6BE`
     - `40_specification.md`: SHA-256 `56F2B2F2A875127C338692725DCF8044AB79C1CF331B982D96A12A905B897F25`
     - `41_work_packages.md`: SHA-256 `C7A1A61891CD42FADE5DD80DAC294A3B81C76ADBA3D924A16A01A3657D3217D8`
     - `42_spec_context_and_skills.md`: SHA-256 `E35074061602F21BE47B5C3748B745EA1F28ED1366BD19574456CB2543C9A2A7`
     - `42_spec_retrospective_and_bootstrap.md`: SHA-256 `D02EA3D7D60593299DD4297419D633203220396EFD62AF432D9EA697AEAD71CD`
     - `42_spec_actor_queue_and_resume.md`: SHA-256 `7088DD0D0617752E00EA25887B7BC9A225E942EEC0B1D2CF30C3E5FFF956DE76`
     - `60_review_packet.md`: SHA-256 `671E4EF2DA655B473B4B821B3C3CCFB8D3D63425B4608C88B72E234B42ADBFEB`
     - `../cheatsheet/personas_skills_and_session_resume.md`: SHA-256 `DA80C0399F79DE889279AE80D9FBE982DCEB2CAC678083CA1427DC490030ADD2`
     - `50_review_notes.md`: SHA-256 `9FCD18E1842606B0894C772089F0298E2E3CFDDCB950E9FBE1F5FAC30AB10866`
   - 特定・照合方法: `git rev-parse HEAD` / `git status --short` による基準ソース版および製品コード未変更の確認、ならびに PowerShell `Get-FileHash -Algorithm SHA256` による計画文書群・AOT `.exe` 成果物の内容ハッシュ照合。
3. **テスト資産・fixture**:
   - 対象範囲: `packages/**/test/*_test.dart`（および `packages/agent_drivers/test/fixtures/mock_stdio_mcp_server.dart`）
   - 計画時確認件数: **57 ファイル**（`WP-1`〜`WP-6` で計 19 本の新規テストファイルを追加し、実装完了時は 76 ファイル予定）
   - 対象参照: Git commit `95a387a8a0c90cd4c60e7f6a3947dd9b6680eb5b`（未コミット変更 `0` 件）
   - 特記事項:
     - 本番 3 バイナリには故障注入・SSRF 緩和等のテスト専用バックドアフラグを一切含めない（`E3-5` 強制）。
     - `E1` 自動テストおよび `WP-7` の `E2` 実バイナリ検証は、ループバック模擬 HTTP サーバー（`--ollama-url` / `--openai-compat-url`）および実 `jj` 一時リポジトリで決定論的に実行可能であり、外部ネットワークや有料 API キーに依存しない。秘密値は `SecretRedactor` により出力・ログ・スナップショットから保護される（ただし `rawReasoningDetails` の暗号署名フィールドは非破壊保持）。
4. **採取・突合手段と結果**:
   - 使用手段: PowerShell 標準コマンド（`git rev-parse HEAD`, `git status --short`, `Get-ChildItem`, `Get-FileHash -Algorithm SHA256`）による直接採取（外部 Python スクリプト不使用：標準コマンドのみで 100% バイト一致照合が可能なため）。
   - 照合結果:
     - 基準 commit `95a387a8a0c90cd4c60e7f6a3947dd9b6680eb5b` と `packages/` 未変更: `照合済み（一致）`
     - テスト資産件数 `57` 件: `照合済み（一致）`
     - 上記計画文書 13 点の SHA-256（`PT-07`/`PT-08` 改訂反映版）: `照合済み（一致）`（`PT-09` 独立再照合でも 13/13 一致確認済み）
     - `50_review_notes.md`（`PT-09` 完了確定版）の SHA-256: `照合済み（一致）`
5. **変更履歴（ready 以降）**:
   - `2026-11-29` / 計画 `r1` 文書一式のコミット（`95a387a8` → `90e64b458d1318ff2e45654059387f6f2d6e9e1f`；`packages/*` 差分 0 件） / 計画確定後のコミット反映 / 再確認範囲: なし（製品コード未変更）
   - `2026-11-29` / `WP-1`〜`WP-6` 実装完了および `WP-7` 独立総合検証対象版の確定 / Phase 1〜3（`REQ-01`〜`REQ-13`）実装および AOT 3 `.exe` 再ビルド・全テスト資産拡張（57 ファイル・383 件 → **76 ファイル・470 件**） / 再確認範囲: `WP-7` にて全 4 パッケージ `dart analyze` & `dart test`、`E3-1`〜`E3-5`、および実バイナリ `E2-1`〜`E2-5` を全件実行済み（証跡: `docs/plan_20261129_profiles_and_skills/55_verification_evidence.md`）
     - **受入対象ソース版**: Git `HEAD` commit `90e64b458d1318ff2e45654059387f6f2d6e9e1f` ＋ `WP-1`〜`WP-6` 未コミット差分（`packages/{agent_kernel,agent_drivers,agent_runtime,agent_acp}/` 配下のみ）
     - **受入対象 AOT 3 `.exe`（`WP-7` Step 1 採取 SHA-256）**:
       - `build/agent_os_daemon.exe`: `93DFD1A7C2880D74A43200826FEC26C6494364BAD6E35BDAFD96A1FEEC8E17D4`（11,189,760 bytes）
       - `build/acp_cli_client.exe`: `F21CE77D6F3FC24259CA4D1602D75BDFF926765DDEC2A189F0E0EA42689144A3`（7,616,000 bytes）
       - `build/acp_kanban_app.exe`: `BFA08C57992178C12EBBAF58A813D2DCF6873C2E7829B8C2DDBFC24AA404CB41`（7,176,192 bytes）
     - **テスト資産件数**: `packages/**/test/*_test.dart` **76 ファイル**（基準 57 + 新規 19）、実行件数 **470 件**（0 fail / 0 skip）
