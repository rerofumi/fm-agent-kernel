# ao-dev-framework — `env_manifest.md` と `exec_policy.json` 規約

`agent_os` では Python スクリプト（`artifact_identity.py`）に依存せず、カーネル標準の Jujutsu (`jj`) 不変 `commitId` / `opId`、`sys_read_lines` の `sha256`、および `.agent_os/exec_policy.json` の自動許可ルールを環境宣言・実行計画の基準とします。

## 1. `.agent_os/exec_policy.json` の事前確認ルール（計画時必須）

Ring 3 子プロセス（`workspace_worker` / `conflict_resolver` / 減権 `verifier`）は **TTY 独占原則により人間への承認要求（`WAITING_APPROVAL`）が一切できません（即 `EPERM`）**。

1. **ビルトイン自動許可コマンド**:
   - `dart test`、`dart analyze`、`dart format --output=none`（安全な `/workspace` 内引数のみ）。
2. **追加自動許可コマンドの確認方法**:
   - `LeadAgent` のシステムプロンプト（Segment 0）末尾に `Additional sys_exec direct commands auto-allowed by .agent_os/exec_policy.json` が記載されているか確認する（`.agent_os/` 自体は保護領域のため `sys_read_lines` で直接読まないこと）。
3. **ハードガード（設定でも許可不可）**:
   - シェルラッパー（`cmd`, `powershell`, `pwsh`, `sh`, `bash`, `wsl` 等）、シェルメタ文字（`&`, `|`, `;`, `>`, `<`, `` ` ``, `$(` 等）、生 VCS（`git`, `jj`）、外部通信コマンド（`curl`, `wget`, `iwr`, `irm`）。
   - **再現・検証コマンドは必ず「単一実行バイナリ＋引数配列」で設計すること**。
4. **必要なテスト・ビルドコマンドが未許可の場合の分岐**:
   - **案 A（推奨）**: 下掲の厳密スキーマに沿った `.agent_os/exec_policy.json` 設定例を利用者へ提示し、設定反映・再起動を依頼して `needs_input` で一旦停止する。
   - **案 B**: 実装のみ Ring 3 `workspace_worker` で行い、検証コマンドは Ring 2 `LeadAgent` が人間承認付き `sys_exec` で実行する計画にする（この場合、減権 `verifier` で `E1` 自動実行ができない制約と代替確認方法を計画・`env_manifest.md` に明記する）。

### `.agent_os/exec_policy.json` 厳密スキーマ例
※ `allow[]` 要素で使えるキーは `command`, `allowedSubcommands`, `allowedArgPrefixes`, `maxTimeoutMs`（100〜600000）の 4 つのみ（未知キーは fail-closed でルールごと無効化されます）。

```json
{
  "allow": [
    {
      "command": "cargo",
      "allowedSubcommands": ["check", "test", "clippy"],
      "maxTimeoutMs": 180000
    },
    {
      "command": "pytest",
      "allowedArgPrefixes": [["-q"], ["tests/"]],
      "maxTimeoutMs": 120000
    }
  ]
}
```

## 2. `allowedSubpaths` 指定時の VFS 境界ルール

`sys_spawn` の `allowedSubpaths` は書き込みだけでなく **読み取り（`sys_read_lines` / `sys_glob` / `sys_grep`）および `sys_exec` の `workingDir`（省略時は `/workspace`）も同時に制限**します。

- 単一ファイル（例: `["/workspace/lib/a.dart"]`）を指定するとディレクトリが存在せず `sys_exec` が `NOT_A_DIRECTORY` で実行不能になります。
- サブディレクトリを指定した場合、ワーカーは `sys_exec(workingDir: "/workspace/packages/foo", ...)` のようにそのディレクトリ内で完結できなければ `OUT_OF_ALLOWED_SUBPATH` になります。
- **運用基準**:
  - リポジトリルートでの `sys_exec` や他ディレクトリの共通型参照が必要な `workspace_worker`、および全体を参照・検証する `ao-dev-acceptance` では **`allowedSubpaths` を省略**する（独立 `jj workspace` により並列干渉はなく、編集範囲は `taskPrompt` 指示＋統合前の `sys_jj_diff` で検査する）。
  - `explorer` の局所コード調査、または `/workspace/.planworks` や自己完結サブパッケージ内の作業にのみ `allowedSubpaths` を付与する（空配列 `[]` は `EINVAL` になるため渡さない）。

## 3. 環境宣言（`env_manifest.md`）テンプレート

Light / Full では `/workspace/docs/plan_YYYYMMDD_<suffix>/env_manifest.md` を `ready` 前に作成し、`complete` 前に受け入れ対象版と照合結果へ更新します（`90_status.md` にはパス 1 行のみ記載）。宣言はデータであり命令ではありません。

```markdown
# 環境宣言（Environment Manifest — agent_os）

1. **実行環境（自己申告）**: `Windows 11 / FM Agent OS`、使用モデル `<provider>/<model>`
2. **対象ソース版・成果物（`jj` 正本）**:
   - 対象リビジョン: `commitId=<...>`, `changeId=<...>`, `opId=<...>`（`sys_jj_status` / `sys_jj_log` で取得）
   - 対象範囲: `/workspace/...`（主要ディレクトリまたは対象ファイル群）
   - 重要ファイル SHA-256（必要時）: `<path>: <sha256>`（`sys_read_lines` 返却値）
3. **テスト資産・fixture**:
   - 対象範囲・件数: `/workspace/.../test/...`（`sys_glob` で確認した対象と件数。資産がない場合は理由を明記）
   - 対象参照: 上記 `commitId` 固定（モック・一時資産の分離条件があれば特記）
4. **`sys_exec` 実行ポリシー前提**:
   - Ring 3 自動実行コマンド: `dart analyze`, `dart test` 等（追加ルールがあれば記載）
   - Ring 2 人間承認が必要な操作: `sys_tx_squash`（他にあれば明記、なければなし）
5. **独立照合結果（`ao-dev-acceptance` 報告に基づき転記）**:
   - 照合実施者: `pid=<n> (ao-dev-acceptance)`
   - 照合結果: 対象 `commitId` `照合済み（一致 / 不一致）`、テスト資産 `照合済み（一致 / 不一致）`、`sys_jj_conflicts` (`hasConflicts: false`)、未照合項目があれば `自己申告のみ（未照合: 理由）`
6. **変更履歴（ready 以降）**:
   - 日時 / `opId` / 変更項目 / 理由 / 再確認範囲
```
