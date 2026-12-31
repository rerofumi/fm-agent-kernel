# AGENTS.md

このリポジトリ（『束石 (Tsuka-Ishi)』 / `fm-agent-kernel` / FM Agent OS）で作業する AI エージェント向けのガイドラインです。

---

## 1. ツールチェーンと `mise` の利用（必須）

このプロジェクトは **`mise`**（`mise.toml`）でツールバージョン（Dart SDK `3.14.1`）、開発用環境変数、およびビルド・テスト・検証タスクを管理しています。

- **ビルド・テスト・解析・`dart` コマンドの実行は、必ずリポジトリルートで `mise` 経由で行ってください。**
  - タスク実行: `mise run <task>`
  - 任意の `dart` コマンド実行: `mise exec -- dart <args...>`
- グローバルの `dart` を直接呼び出さないでください（未導入環境や SDK バージョン差異による不整合を防ぐため）。

特定のパッケージやテストファイルだけを実行したい場合は、`mise exec` を使用します。

---

## 2. 動作環境・前提条件

- **OS**: Windows 11 (64-bit) 前提（`sys_exec` が Win32 Job Object FFI / `kernel32.dll` を使用）。
- **VCS**: Jujutsu (`jj`) ネイティブ。実行対象リポジトリおよび Bot Home には `.jj` リポジトリが必須であり、`jj` コマンドが `PATH` に通っている必要があります。
- **ビルド成果物**: `mise run build` で生成される `build/*.exe`（3 本）は、`dart` や `mise` が `PATH` にない Windows 環境でも単体で動作します（リポジトリ操作のため `jj` のみ必要）。

---

## 3. ビルド・開発時の注意事項

1. **Web UI アセット変更時の再埋め込み**
   - `packages/agent_workbench/web/` 配下を編集した場合は、必ず `mise run web:embed` を実行し、`mise run web:check` が通る状態を維持してください。
   - 生成ファイル `packages/agent_workbench/lib/src/kanban_ui_assets.dart` を直接手編集しないでください。
2. **Windows のファイルロックに注意**
   - `build/agent_os_daemon.exe`、`build/acp_cli_client.exe`、`build/acp_kanban_app.exe` が稼働中のまま `mise run build` を実行すると、実行ファイルのロックにより上書き失敗する場合があります。リビルド前に稼働中プロセスを終了してください。
3. **厳格な静的解析（Strict Analyzer）**
   - `analysis_options.yaml` で `strict-casts` / `strict-inference` / `strict-raw-types` が有効です。変更後は `mise run check`（または関連テスト＋`mise run analyze`）でエラー・警告ゼロを確認してください。
4. **17 パッケージの依存境界（DAG）を厳守**
   - コア 5 パッケージ（`agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`）および `agent_workbench` は、10 個の Ring 1 サービス（`agent_kanban`, `agent_shared_board`, `agent_observer`, `agent_growth`, `agent_conference`, `agent_mcp_hub`, `agent_decision`, `agent_tool_assist`, `agent_auto_approval`, `agent_verification`）に依存してはなりません。
   - Ring 1 パッケージ同士の相互依存も禁止です。
   - `agent_workbench` は `agent_wire` のみに依存する Pure-Wire クライアントです。
   - ワークスペース構成やパッケージを変更した場合は、`pubspec.yaml` だけでなく `mise.toml` の `sources` および `test` タスクも同期してください。
5. **生成物・秘密情報をコミットしない**
   - `build/`、`.dart_tool/`、`.agent_os/`、`.planworks/`、`.env` / `.env.*` は `.gitignore` 対象です。API キーや実行時ログを誤ってコミットしないでください。

---

## 5. 詳細ドキュメント

- プロジェクト概要・導入: `README.md`
- アーキテクチャ・パッケージ境界・システムコール: `docs/architect.md`
- 共通設定（`.env` / `models.json` / `exec_policy.json` / Bot Home）: `docs/reference.md`
- 各ツール詳細: `docs/ref_kernel.md`, `docs/ref_cli.md`, `docs/ref_app.md`
