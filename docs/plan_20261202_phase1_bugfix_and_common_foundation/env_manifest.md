### 環境宣言（Environment Manifest）

1. **実行環境（自己申告）**: `Windows 11 (64-bit) / PowerShell / Dart SDK (mise.toml 指定 3.14.1, workspace ^3.10.0)`
2. **対象ソース版・成果物**:
   - 対象参照: Git commit `fa635621f01acb2b7011af5ab4772495c4876cb8` + `WP-2` + `WP-1` 未コミット差分（最終受け入れ対象版：追跡ファイル変更 39 件＋削除 1 件 `packages/agent_runtime/bin/step1_harness.dart`［`docs/plan_index.md` 含め `git diff --stat` 計 41 件］、新規未追跡コード・テスト 12 件）
   - 対象範囲: `c:\Users\rero2\develop\fm-agent-kernel` 配下の `packages/agent_kernel/`, `packages/agent_drivers/`, `packages/agent_runtime/`, `packages/agent_acp/`, および `docs/plan_20261202_phase1_bugfix_and_common_foundation/`
   - 特定・照合方法: `git rev-parse HEAD` および `git status --short` / `git diff --stat` による差分・変更ファイル一覧の独立照合
3. **テスト資産・fixture**:
   - 対象範囲: `packages/agent_kernel/test/**`, `packages/agent_drivers/test/**`, `packages/agent_runtime/test/**`, `packages/agent_acp/test/**`（計画対象テストおよび回帰テスト一式、`stage3_architecture_and_purity_test.dart` の `Stage 3 E3` グループを含む。新規追加テスト 3 ファイル：`packages/agent_kernel/test/audit_and_capper_resilience_test.dart`, `packages/agent_drivers/test/common_foundation_test.dart`, `packages/agent_drivers/test/stdio_mcp_poisoning_test.dart`）
   - 期待件数・出所 / 確認件数: 独立テスト（`fm-dev-tester` `e223f01a`）および独立受け入れ（`fm-dev-acceptance` `f0f50954`）で確認済み — `agent_kernel` 171/171 pass、`agent_drivers` 234/234 pass、`agent_runtime` 139/139 pass、`Stage 3 E3` 5/5 pass、`agent_acp` §7.3 対象 6 ファイル 42/42 pass、4 パッケージ `dart pub get` exit 0 / `dart analyze` 0 issues
   - 対象参照: 基準 HEAD `fa635621f01acb2b7011af5ab4772495c4876cb8` + `WP-2` + `WP-1` 未コミット差分
   - 特記事項: 本プランは `Light` tier であり、実 LLM API 課金 E2E および AOT `.exe` 再ビルド配布（`Stage 3 E1 AOT 3-Binary`）は対象外。故障注入テストは `AuditLogger.writeLineOverride`・`AtomicFileWriter.renameOverride` 等のテスト用 DI で隔離し、本番 CLI へ故障注入フラグは追加しない（`E3-5` 準拠）。
4. **採取・突合手段と結果**:
   - 使用手段: VCS 標準ツール（`git rev-parse`, `git status --short`, `git diff --stat`）および `mise exec -- dart pub get` / `mise exec -- dart analyze` / `mise exec -- dart test`（任意 Python スクリプト `artifact_identity.py` は不使用）
   - 機械IDを使わない場合: Git HEAD ハッシュと未コミット差分・変更ファイル一覧の直接読み取りにより対象版とテスト資産の同一性を照合する
   - 照合結果:
     - **照合済み（一致）**: 最終受け入れ対象版（基準 HEAD `fa635621f01acb2b7011af5ab4772495c4876cb8` + `WP-2` + `WP-1` 未コミット差分）について、実装（`WP-2` `55aa0d0a`・`WP-1` `c4c926c2`）・独立テスト（`fm-dev-tester` `e223f01a-c98b-40c0-9d44-3eb2dec33a28`）・独立受け入れ（`fm-dev-acceptance` `f0f50954-e592-4267-8e07-6ad22daab4a5`）・完了処理（`fm-dev-release`）が同一の成果版およびテスト資産を参照していることを確認。独立テストで全対象テスト（`agent_kernel` 171/171、`agent_drivers` 234/234、`agent_runtime` 139/139、`Stage 3 E3` 5/5、`agent_acp` §7.3 対象 6 ファイル 42/42）および全 4 パッケージ `dart analyze` 0 issues を確認し、独立受け入れで `REQ-01`〜`REQ-05` 全 5 件 `pass`（`Critical: 0`, `Must-fix: 0`, `Suggest: 0`）を確定。
     - **自己申告のみ（未照合／対象外）**: 実行 OS / SDK 構成（自己申告）、および `plan.md` §3・§4 で対象外とした実 LLM API 課金 E2E・AOT `.exe` 再ビルド配布（`Stage 3 E1 AOT 3-Binary`）。
5. **変更履歴（ready以降）**:
   - `2026-12-02` / `WP-2` 実装完了（`fm-dev-develop` `55aa0d0a`） / `packages/agent_drivers/lib/src/common/` 8 ファイル新設・既存ドライバ統合・`StdioMcpTransport` ポイズニング解消・`step1_harness.dart` および `agent_runtime` の `args` 依存削除 / `agent_drivers` 234/234・`agent_runtime` 139/139・`dart analyze` 0 issues / `WP-2` 対象範囲を新規検証
   - `2026-12-02` / `WP-1` 実装完了（`fm-dev-develop` `c4c926c2`） / `agent_kernel`（`SecretRedactor` キャッシュ、`AuditLogger` ポイズニング防止・`.gitignore` 初回化、`SyscallGate` 監査例外防御、パストラバーサル防止）および `agent_acp`（`WireSecretRedactor`、`KanbanServer` 多重走査整理、`splitWireCommandArgs`、`SharedDaemonLauncher`、`KanbanCliRunner` 引数転送修正） / `agent_kernel` 171/171・`Stage 3 E3` 5/5・`agent_acp` 対象 42/42・`dart analyze` 0 issues / `WP-1` 対象範囲を新規検証
   - `2026-12-02` / ワークスペース全体独立テスト完了（`fm-dev-tester` `e223f01a`） / `WP-2` + `WP-1` 統合版に対する `plan.md` §7.3 の独立実行・回帰検証 / `dart pub get` exit 0・4 パッケージ `dart analyze` 0 issues・`agent_kernel` 171/171・`agent_drivers` 234/234・`agent_runtime` 139/139・`Stage 3 E3` 5/5・`agent_acp` §7.3 6 ファイル 42/42 全件 pass / 最終統合版で全件確定
   - `2026-12-02` / 独立受け入れ判定完了（`fm-dev-acceptance` `f0f50954`） / 計画版 `r1`（`REQ-01`〜`REQ-05`）に対する独立再実行・E3 構造照合 / `REQ-01`〜`REQ-05` 全 5 件 `pass`（`Critical: 0`, `Must-fix: 0`, `Suggest: 0`） / ソース・テスト変更なし（判定確定）
   - `2026-12-02` / 完了処理・文書整合確認（`fm-dev-release`） / `env_manifest.md` 最新化、`README.md` 整合確認（変更不要）、`.planworks/` 残留 0 件確認 / コード・テスト変更なしのため既存受け入れ判定を全件保持 / 影響なし
