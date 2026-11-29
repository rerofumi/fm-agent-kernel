# ペルソナ・スキル拡張の実現性レビュー

2026-11-29 時点のコードと既存テストを、[次期アーキテクチャ設計書](./fm_agent_kernel_next_action.md) の第7節にある4段階のロードマップと照合した。

**4段階とも現行基盤の拡張で実現できる。** 第1.3節の現行構成には、ACPの複数セッション、権限付きスキル参照、並列の `jj workspace`、ローカルWebカンバンを反映したい。実装順に影響するのは、ペルソナと作業先の対応、および親ターンの終了やデーモンの再起動をまたぐジョブの扱いである。

## Phase 1　コンテキスト合成とスキル参照

- **探索と権限。** 現行のスキル探索順は `--skills-dir`、`AGENT_OS_SKILLS_DIR`、`<cwd>/.agent_os/skills` で、同名なら先に見つかった定義を採用する。`sys_skill_list`、`sys_skill_read`、`sys_read_lines` による `/skills/<name>/...` の参照が使える。`AGENTS.md` と `.agents/skills/` の自動探索は追加実装になる。既存の優先順を保ちながら、ペルソナ・共有・対象プロジェクトの探索順を定め、常駐カタログにも既存の権限フィルタを適用する。利用記録は既存の本文取得経路に接続できる。[スキル探索](../../packages/agent_drivers/lib/src/skills/skill_directory_loader.dart#L60)・[スキルの可視性](../../packages/agent_kernel/lib/src/skill_registry.dart)・[ファイル参照時の権限検査](../../packages/agent_drivers/lib/src/fs/host_fs_driver.dart#L132)
- **モデル選択。** ターン開始時に `ModelResolver.resolveForTurn` が実効モデルを決める。`LlmHook` の戻り値にはモデル変更がないため、ペルソナの推奨モデルは既存のモデル解決へ渡し、CLI・ACPの明示指定との優先順を決める。[ターン開始時のモデル解決](../../packages/agent_runtime/lib/src/process_runner.dart#L368)・[LLM Hookの契約](../../packages/agent_kernel/lib/src/syscall_hook.dart#L156)

**最初の実装単位には `context inspect` が適している。** 実行時と同じローダーを使い、通常CLI、代表Bot、サブBotの各モードで、規約とスキルの採用元、実効モデルをLLMなしで確認できる。受入条件には次の2点を含めたい。

1. **作業先と人格を区別できること。** 現行ACPは `cwd` 直下に `.jj` を要求する。カード実行時にはプロセスの作業先を切り替えるが、スキルマウントは元セッションから引き継ぐ。Botホームから作ったカード用workspaceには、代表Botの `AGENTS.md` が別パスで現れる。絶対パスの重複排除だけではサブBotがこれをプロジェクト規約として読むため、Botホーム由来か外部プロジェクト由来かを区別する。外部作業先にも当面 `jj` を要求するかは計画に明記する。[ACPの起動条件](../../packages/agent_acp/lib/src/acp_server.dart#L333)・[カードへの作業先切替](../../packages/agent_acp/lib/src/acp_server.dart#L694)
2. **同じRunでは同じ版を使い、次のRunで更新を反映すること。** 現行のシステム指示とツール定義はセッション中固定で、スキル本文は呼び出し時にファイルから読む。Run中に元ファイルを変更するケースで、カタログと本文の版が一致することを検証する。第3.4節のキャッシュヒット率はプロバイダ別の観測値とし、Run内の版の一貫性を合否判定に使う。[固定セグメント](../../packages/agent_kernel/lib/src/context_memory.dart#L49)・[スキル本文の読み取り](../../packages/agent_drivers/lib/src/skills/skill_directory_loader.dart#L696)

## Phase 2　シングルBotと事後内省

親の `LeadAgent` はターン終了時に実行中の子を回収する。応答直前に通常の子ワーカーを起動しても、応答後の内省を引き継げない。**内省依頼を保存し、親ターンから独立して起動する最小限のジョブ管理をPhase 3から前倒しする。** 現行の `/skills` は読み取り専用なので、内省には自身のスキルと記憶だけを更新できる専用操作を用意する。検証・履歴確定を経た更新を、次のRunのスナップショットに反映する。[ターン終了時の子の回収](../../packages/agent_runtime/lib/src/kernel_bootstrap.dart#L649)・[スキルマウントの書き込み境界](../../packages/agent_kernel/lib/src/vfs_namespace.dart#L491)

## Phase 3　並列ワークスペースと常駐実行

`AcpServer` は複数セッションを保持し、同一セッションでは同時のプロンプト実行を制限する。`JjDriver` にはワークスペース作成、統合、競合検出がある。ただし、操作を直列化するロックはドライバ単位で、子ワークスペースの名前とパスはPIDから作る。同じBotホームを複数セッションで共有するには、リポジトリ単位の操作調停と、セッションをまたいで一意なジョブ名が必要になる。[セッション管理](../../packages/agent_acp/lib/src/acp_server.dart#L170)・[同一セッションの実行制限](../../packages/agent_acp/lib/src/acp_server.dart#L568)・[jjのロック](../../packages/agent_drivers/lib/src/jj/jj_driver.dart#L73)・[ワークスペース命名](../../packages/agent_drivers/lib/src/jj/jj_workspace_ops.dart#L134)

第6.3節の自動統合には競合時の扱いを加えたい。同一ペルソナに属する2件の内省は、別のカードから起動しても同じ `MEMORY.md` やスキルを更新し得る。既存の競合検出を使い、同時更新を直列化するか、競合を明示して統合を保留する必要がある。[並列更新・競合統合のテスト](../../packages/agent_drivers/test/jj_workspace_merge_stacked_test.dart)

## Phase 4　カンバン、再開、実行予算

- **ボードと再開。** ローカルWebカンバンはREST、WebSocket、カード操作、FIFO実行キューを備える。現在のブリッジは1つのACPセッションを使い、タスク台帳はメモリ上にあり、終了時にタスク用ワークスペースを回収する。既存UIに、カード状態の永続化、担当者とレビュー者の遷移権限、`needs_input` の回答と再開先との対応を追加する。再起動後の復元は独立した受入条件になる。[Webサーバー](../../packages/agent_acp/lib/src/kanban/kanban_server.dart)・[ブリッジの実行キュー](../../packages/agent_acp/lib/src/kanban/kanban_acp_bridge.dart#L169)・[タスク台帳](../../packages/agent_kernel/lib/src/stacked_task.dart#L89)・[終了時の回収](../../packages/agent_runtime/lib/src/stacked_task_manager.dart#L434)
- **予算。** 既存の `QuotaLedger` は親から子へ予算を予約し、終了時に子の実消費を親へ精算する。第5.4節の親子別予算を導入する際は、カード全体の上限と、親自身が調整に使える予算をそれぞれ定義する。[予算の予約と精算](../../packages/agent_kernel/lib/src/quota.dart#L259)

## 検証範囲

レビュー時に、この4段階に関係する既存テスト9ファイル・62件を実行し、全件成功した。

| 実行対象 | 結果 |
| --- | --- |
| VFS、スキルレジストリとHook、コンテキストメモリ、スキルドライバ、カンバンのAPI・権限・キュー（5ファイル） | 38件成功 |
| 実際の `jj` ワークスペースの並列更新・競合統合、子プロセスの権限と予算、親のターン制御、実デーモンと模擬LLMを使うカンバンE2E（4ファイル） | 24件成功 |

この結果で動作を確認したのは再利用する既存経路である。ペルソナ間の分離、内省ジョブの永続化、再起動後の再開は、各Phaseの実装後に検証する。[カンバンE2E](../../packages/agent_acp/test/kanban_daemon_e2e_test.dart)・[予算のテスト](../../packages/agent_runtime/test/capability_tty_and_quota_test.dart)・[ターン制御のテスト](../../packages/agent_runtime/test/lead_agent_loop_test.dart)
