### 環境宣言（Environment Manifest）

1. **実行環境（自己申告）**:
   - OS / シェル: `Windows 11 (windows_x64) / PowerShell`
   - Dart SDK: `3.14.1 (stable) (Tue Nov 17 00:01:24 2026 -0800) on "windows_x64"`
   - リポジトリ起点: `e:\programming\AI_generative\fm-agent-kernel`
2. **対象ソース版・成果物**:
   - 対象参照: Git `HEAD` `a8cc6e4`（Step 1 `plan_20261220_ring1_service_ipc` 完了時点。計画作成時点で `packages/**`・`pubspec.yaml`・`mise.toml`・`build/**` に未コミット差分なし）
   - 対象範囲:
     - 既存 8 パッケージ: `packages/agent_{wire,kernel,domain,drivers,runtime,kanban,acp,workbench}/`、ルート `pubspec.yaml`、`mise.toml`
     - 新設予定（第 9 パッケージ）: `packages/agent_shared_board/`
     - 変更禁止不変範囲: `packages/agent_kernel/`（`git diff a8cc6e4 -- packages/agent_kernel/` が空であること）
     - 計画文書一式（本計画版 `r1`）: `docs/plan_20261220_ring1_shared_board/{10_claim,20_app_requirement,30_requirement,40_specification,41_work_packages,42_spec_shared_board_and_host_facades,42_spec_cli_inspect_purity_and_docs,50_review_notes,60_review_packet,90_status,env_manifest}.md`
   - 特定・照合方法: `git rev-parse --short HEAD`（`a8cc6e4`）および `git status --short` による作業ツリー差分確認、ならびに保存済み計画文書実体の直接読解照合。
3. **テスト資産・fixture**:
   - 対象範囲:
     - 既存テスト資産（`a8cc6e4` 固定）: `packages/agent_{wire,kernel,domain,drivers,runtime,kanban,acp,workbench}/test/**`（特に `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`, `acp_rpc_router_and_syscall_catalog_test.dart`, `acp_renewal_rpc_test.dart`, `cli_kanban_and_shared_board_test.dart`, `packages/agent_kanban/test/kanban_system_service_lifecycle_test.dart`）
     - 新設予定テスト資産: `packages/agent_shared_board/test/{shared_board_system_service,shared_board_store_and_document}_test.dart`、`packages/agent_acp/test/{service_profile_resolver,four_config_matrix,context_inspect_tokens}_test.dart`
   - 期待件数・出所 / 確認件数: 計画時点（`ready`）では既存テスト資産の参照固定のみ。実装後の `WP-4A` および独立受け入れ時に全 9 パッケージのテスト件数・3 `.exe` のサイズ＆SHA-256 を追記する。
   - 対象参照: Git commit `a8cc6e4` のリポジトリ内テストファイル群。
   - 特記事項: 外部商用 LLM API への実通信テスト・複数 daemon プロセス間同時書込・非 Windows OS 検証は `30_requirement.md` §4.2 により検証対象外。
4. **採取・突合手段と結果**:
   - 使用手段: VCS・標準ツール（`git rev-parse --short HEAD`, `git status --short`, `dart --version`）およびファイル実体の直接読解。
   - 機械IDを使わない理由と代替照合方法: 計画段階（`ready`）のソース版は未コミット変更なしの単一 Git commit `a8cc6e4` で一意に特定可能であり、計画文書も `docs/plan_20261220_ring1_shared_board/` に永続保存されているため、任意 ID 生成スクリプトは不使用とし、実装・受け入れ担当が Git commit・作業ツリー差分・ファイル実体で独立照合する。
   - 照合結果:
     - ソース版 `a8cc6e4` および `packages/**` 未変更: **照合済み（一致）**（`git status --short` は `?? docs/plan_20261220_ring1_shared_board/` のみ）
     - Dart SDK 版 `3.14.1`: **照合済み（一致）**
     - `jj` バージョン: **自己申告のみ（未照合）**（サンドボックス内で `jj` 設定ディレクトリへのアクセス権限エラーが発生したため。`WP-4A` / 受け入れ時の実環境実行で確認）
5. **変更履歴（`ready` 以降）**:
   - `2026-12-20` / 初版作成（計画 `r1` `ready` 確定） / 初回計画策定完了 / 実装（`WP-1`〜`WP-4B`）後に実装版 commit・3 `.exe` SHA-256・テスト件数へ更新予定 / 影響を受ける試験結果: なし（実装未着手）
