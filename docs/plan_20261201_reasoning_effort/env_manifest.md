# env_manifest.md — 環境宣言（`plan_20261201_reasoning_effort`）

関連文書:
- 進捗正本: [90_status.md](./90_status.md)
- 計画レビュー資料: [60_review_packet.md](./60_review_packet.md)

---

### 環境宣言（Environment Manifest）

1. **実行環境（自己申告）**:
   - OS / Shell: `Windows 11 (windows_x64) / PowerShell`
   - 導入確認済みツール: `mise` (`2026.11.14`), Dart SDK (`3.14.1` — `mise exec -- dart` 経由), Jujutsu (`jj 0.47.1`), Git
   - 未導入・未設定の前提条件: **なし（`0` 件）**（新規外部 pub パッケージ依存の追加なし、合格必須ゲートにおける新規外部ライブ API 依存なし）

2. **対象ソース版・成果物**:
   - **対象参照（計画版 `r1` 出発点）**:
     - `main` bookmark: Git commit `829905128290ecfa0130e11988d5291d60b60576` / Jujutsu change `nnsyklypqxuz`（「モデル名取得優先の変更」）
     - 直上空チェンジ `xrsnkvtk`（commit `ffb80574f79876c91791de1ca5fb879b902fde52`、製品ファイル差分 0）
     - 計画作業チェンジ `ynquplrlqpsu`（計画 `ready` 時点で `packages/**`, `pubspec.yaml`, `pubspec.lock`, `analysis_options.yaml`, `mise.toml` の変更 `0` 件）
   - **対象範囲**: リポジトリルート `c:\Users\rero2\develop\fm-agent-kernel` 配下の `packages/agent_kernel/`, `packages/agent_drivers/`, `packages/agent_runtime/`, `packages/agent_acp/`
   - **計画成果物一式（計画版 `r1` `ready` 時点の実バイトサイズ・SHA-256）**:
     - `docs/plan_20261201_reasoning_effort/10_claim.md` (`9857` bytes): `d27cdda578e904b368cd8afdec21fd01f17155b01aa6d55ba4f17e2aef7c3407`
     - `docs/plan_20261201_reasoning_effort/20_app_requirement.md` (`15246` bytes): `f22779f1633dafecdff8dc4ef046b31c4f6f71b4e5f1c2ea08420601f2e8f3bb`
     - `docs/plan_20261201_reasoning_effort/30_requirement.md` (`33462` bytes): `dabeca08cb5ef30d57d007521dc1a1c3554839a69fd765bc33e8ea2c42377055`
     - `docs/plan_20261201_reasoning_effort/40_specification.md` (`26622` bytes): `16f390c7c32262a605cdaa711d2e1fe4bba1ed4e805efcb354071dd36a48932c`
     - `docs/plan_20261201_reasoning_effort/41_work_packages.md` (`38320` bytes): `2a65892a3ee957022884296a548abfe6b9e8e8eeb553c1ca478fe867390644d3`
     - `docs/plan_20261201_reasoning_effort/42_spec_kernel_and_drivers.md` (`30913` bytes): `5b733c21e69174d30aaa69e761b55c55aa8a072d26f39b64856662c0704ad2cf`
     - `docs/plan_20261201_reasoning_effort/42_spec_runtime_and_acp.md` (`39983` bytes): `523a7dc45f06554b6cd9974ae58bec4ba309c51723c6c35e05146937da986e61`
     - `docs/plan_20261201_reasoning_effort/50_review_notes.md` (`38307` bytes): `997b2f9b278cf543a400b7fbc738a33d730d826796aa5c68e94a764f79f1a87c`
     - `docs/plan_20261201_reasoning_effort/60_review_packet.md` (`9195` bytes): `d8f91f6ea0e5fcb37de0d1223ad1d5079efed5b85f73841d039b14cb36e737ef`
     - `docs/cheatsheet/llm_reasoning_effort.md` (`16374` bytes): `9bacaebe631606df8ad33f2eb7e7c1e303fb8f8ad002861ec162378c0f3219a2`
   - **特定・照合方法**: Python 等の専用 ID 生成スクリプトは不使用とし、VCS 基準コミット（`829905128290ecfa0130e11988d5291d60b60576`）＋作業ツリー差分の確認（`jj status`）および PowerShell 標準コマンドレット（`Get-Item`, `Get-FileHash -Algorithm SHA256`）による実ファイルサイズ・SHA-256 ハッシュ比較で独立照合する。

3. **テスト資産・fixture**:
   - **対象範囲**: `packages/{agent_kernel,agent_drivers,agent_runtime,agent_acp}/test/**/*_test.dart`
   - **期待件数・出所 / 確認件数**: 基準 **`89` ファイル**（確認件数 `89` 件一致：`agent_kernel` 19 件、`agent_drivers` 27 件、`agent_runtime` 25 件、`agent_acp` 18 件）。`implement` 工程（`WP-1`〜`WP-4`）で新規 `5` ファイルを追加し合計 `94` ファイルとなる予定：
     - `packages/agent_kernel/test/reasoning_effort_test.dart`（新規・WP-1）
     - `packages/agent_drivers/test/llm_router_reasoning_effort_test.dart`（新規・WP-2）
     - `packages/agent_drivers/test/provider_reasoning_effort_test.dart`（新規・WP-2）
     - `packages/agent_runtime/test/reasoning_effort_runtime_integration_test.dart`（新規・WP-3）
     - `packages/agent_acp/test/acp_reasoning_effort_and_cli_test.dart`（新規・WP-4）
   - **対象参照**: 既存 `89` ファイルは基準 commit `829905128290ecfa0130e11988d5291d60b60576` 固定。
   - **特記事項**:
     - プロバイダテストおよび Ollama `/api/show` TTL 検証はモック HTTP と注入可能 `clock` を用いて外部ネットワークから分離して決定論的に検証する。
     - `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` が `build/*.exe` を直接参照するため、全体回帰テスト（`WP-6`）の実行前に必ず 3 `.exe`（`agent_os_daemon.exe`, `acp_cli_client.exe`, `acp_kanban_app.exe`）を `dart compile exe` で再生成する（`41_work_packages.md` §4.2 明記）。

4. **採取・突合手段と結果**:
   - **使用手段**: 標準 CLI（`jj status`, `jj log`, `mise exec -- dart --version`）および PowerShell 標準コマンドレット（`Get-ChildItem`, `Get-Item`, `Get-FileHash -Algorithm SHA256`）。
   - **機械IDを使わない場合**: 外部スクリプトに依存せず、Git commit ID・Jujutsu change ID・標準 SHA-256 ハッシュおよびファイル実体読解により `implement` / `acceptance` 担当が read-only で独立照合可能としている。
   - **照合結果**:
     - 基準ソース版 `829905128290ecfa0130e11988d5291d60b60576`（製品パッケージ未変更）および計画成果物 `10`〜`60` + `llm_reasoning_effort.md` 全 10 ファイル: **照合済み（一致）**
     - 基準テスト資産 `89` ファイル（`19 + 27 + 25 + 18`）: **照合済み（一致）**
     - 実行環境詳細（OS ビルド番号等）: **自己申告のみ（未照合）**

5. **変更履歴（ready 以降）**:
   - `2026-12-01` / 初回計画版 `r1` `ready` 時点の環境宣言を作成（基準ソース版 `829905128290ecfa0130e11988d5291d60b60576`、計画文書 9 点＋チートシート 1 点の SHA-256、既存テスト 89 件を記録） / 再確認範囲: なし / 影響を受ける試験結果: なし
   - `2026-12-01` / WP-1〜WP-5 実装完了・WP-6 独立総合検証完了（受け入れ対象ソース版: Jujutsu `ynquplrl` / commit `dafb4f7e`、テスト資産: 既存 89 + 新規 5 = **94 ファイル**［`agent_kernel` 20 / `agent_drivers` 29 / `agent_runtime` 26 / `agent_acp` 19］、AOT 成果物 3 `.exe`: `build/agent_os_daemon.exe` `sha256:5987002877b4a072afc61850d7c53c6e61fb1a82ee080a0d810216dbce4132d5`、`build/acp_cli_client.exe` `sha256:0ca35d9d4910b96fed13e18e7970c0248c56badbe215e58edd642c6c3ef27763`、`build/acp_kanban_app.exe` `sha256:d9d6c61817dcfaca35a3ce7c84ddf5dc8abb5698f7fcccc919fea0c013b65129`、証跡レポート: `docs/plan_20261201_reasoning_effort/evidence_wp6_test_report.md`） / 再確認範囲: `REQ-01`〜`REQ-07` 全件 / 影響を受ける試験結果: WP-6 にて全 600 テストケース pass・3 `.exe` SDK 除外 PATH 起動確認済み
