# 10_claim.md — 要望・背景・当初の課題と不確実性（マルチペルソナ仮 Bot ＆ カンバン統合ワークベンチ）

- **プラン**: `docs/plan_20261129_bot_kanban_workbench/`
- **プロセス区分**: `Full`（先行プラン [`plan_20261129_profiles_and_skills`](../plan_20261129_profiles_and_skills/90_status.md) の区分・運用設定を継承。カンバンカード永続化 `board/cards/<cardId>/card.md`・`StackedTaskManager` 再起動復元、職務分掌ガード `SEGREGATION_OF_DUTIES_VIOLATION`、二階層実行予算 `CardBudget` / `uncachedPromptTokens`、ペルソナ間連携システムコール `sys_ask_persona` / `sys_dispatch_card` / `sys_board_transition`・内部 `BoardEventBus`、ACP `_fm_agent_os/*` ワークベンチ拡張、および `acp_kanban_app` を更新した Pure-Wire 仮 Bot ＆ カンバン統合 HTTP/WebSocket アプリケーションを含むアーキテクチャ拡張）
- **作成日**: `2026-11-29`
- **基準ソース版**: Git / Jujutsu colocated `HEAD` commit `90e64b458d1318ff2e45654059387f6f2d6e9e1f` ＋ Phase 1〜3 実装・独立受入完了済み作業ツリー（[`docs/plan_20261129_profiles_and_skills/90_status.md`](../plan_20261129_profiles_and_skills/90_status.md) および [`env_manifest.md`](../plan_20261129_profiles_and_skills/env_manifest.md) 参照）
- **主根拠**:
  - マスター計画（直接基準）: [`docs/plan_20261129_profiles_and_skills/00_nextplan.md`](../plan_20261129_profiles_and_skills/00_nextplan.md)（特に §1, §2, §6.1〜§6.4, §7 Phase 4）
  - 実現性レビュー: [`docs/plan_20261129_profiles_and_skills/fm_agent_kernel_next_action_review.md`](../plan_20261129_profiles_and_skills/fm_agent_kernel_next_action_review.md)（Phase 4 節）
  - 先行プラン移管元要求: [`docs/plan_20261129_profiles_and_skills/30_requirement.md`](../plan_20261129_profiles_and_skills/30_requirement.md)（§3 `REQ-14`〜`REQ-17`、§7.3）
- **関連文書**:
  - 利用場面・スコープ定義: [20_app_requirement.md](./20_app_requirement.md)
  - 要求一覧・受け入れ条件（正本）: [30_requirement.md](./30_requirement.md)
  - 進捗正本: [90_status.md](./90_status.md)

---

## 1. 背景と当初の要望

先行プラン（[`plan_20261129_profiles_and_skills`](../plan_20261129_profiles_and_skills/90_status.md)）において、マスター計画（[`00_nextplan.md`](../plan_20261129_profiles_and_skills/00_nextplan.md)）の **Phase 1〜Phase 3**（`REQ-01`〜`REQ-13`）がすべて実装・独立受入完了（`pass`）した。これにより `fm-agent-kernel` には、6 スロットコンテキスト合成（`ContextAssembler`）・`.jj/repo` 同一性判定・`VfsNamespace` 多層 ACL・5 階層スキル探索・親ターンから独立した永続バックグラウンドジョブと事後内省（`RetrospectiveRunner` / `CapRight.skillGrow`）・Bootstrap（誕生）モード・リポジトリ共有 `JjRepositoryLockRegistry`・`SessionKey(personaId, contextId)` アクター管理・プロバイダ別優先度付き `ProviderExecutionQueue`・デーモン再起動をまたぐ永続 Suspend / Resume が備わった。

しかしながら、これらの新規基盤は **マルチプロファイル（代表 Bot ＋ 専門サブ Bot 群）および常駐 Bot モードで対話・タスク委譲・レビュー・中断再開・成長確認を一連で動かしてこそ実地での確認と活用が可能になる** 領域である。そこで利用者の以下の要望に基づき、先行プランで後続移管していた **Phase 4** の計画・仕様を策定する。

> **利用者の要望（原文要旨）**:
> `@[docs/plan_20261129_profiles_and_skills/00_nextplan.md]` の Phase 1-3 が実装完了したところです。新規実装部分はマルチプロファイル、bot モードでないと確認が難しい部分なので続けて Phase4 のプラン、実装を進めましょう。Phase4 のプランドキュメントを fm-dev-plan を使って作成してください。カンバン仮アプリを更新する形で、仮botアプリを作成します。同じ形でdartで起動してHTTPサーバーになる形で良いです

この要望と [`00_nextplan.md`](../plan_20261129_profiles_and_skills/00_nextplan.md) §6・§7 Phase 4 に基づく本プランの柱は次の 3 点である。

1. **カンバン永続化・職務分掌・二階層実行予算・ペルソナ間連携の完成（先行 `REQ-14`〜`REQ-17` の全面実装）**:
   - カンバンカードのディスク永続化（モード B/C: `<agentHomeDir>/board/cards/<cardId>/card.md`、モード A: `<targetWorkspaceDir>/.agent_os/kanban/cards/<cardId>.json`）と終了時ワークスペース保持・再起動整合復元。
   - 実装関与ペルソナの自動記録（`implementedByPersonaIds`）による自己承認ブロック（`EPERM: SEGREGATION_OF_DUTIES_VIOLATION`）と、差し戻し上限到達時の `needs_input` 自動エスカレーション。
   - カード内親子 `QuotaLedger` の保存則を維持しつつ、代表 Bot の調整予算とカード固有予算（`CardBudget` / `uncachedPromptTokens`）・同期相談ミニバケットを分離する二階層実行予算。
   - ペルソナ間連携システムコール（`sys_ask_persona`, `sys_dispatch_card`, `sys_board_transition`）と内部 `BoardEventBus` 自動ディスパッチ、およびカード完了／差し戻しと事後内省・スキル成熟度（`tentative -> verified`）昇格の結線。
2. **既存のカンバン仮アプリ（`acp_kanban_app`）を更新した仮 Bot ＆ カンバン統合ローカル HTTP/WebSocket サーバー**:
   - 別個の新規フレームワークや外部フロントエンドビルドツールを持ち込まず、現行の [`packages/agent_acp/bin/acp_kanban_app.dart`](../../packages/agent_acp/bin/acp_kanban_app.dart)（および `lib/src/kanban/*`）をそのまま更新する。
   - 現行と同じ形で `dart run packages/agent_acp/bin/acp_kanban_app.dart --bot-home <botRepo>`（開発・即時確認用）および単体 AOT `build/acp_kanban_app.exe --bot-home <botRepo>` の双方で起動でき、`127.0.0.1` ループバック HTTP + WebSocket サーバーとして **① Bot Chat & Team Room / ② Kanban Task Board / ③ Persona & Growth Timeline** の 3 ペイン統合 Web UI を配信する。
3. **既存資産・純粋性・後方互換の厳格維持と非機能規律**:
   - Phase 1〜3 を含む全 4 パッケージ自動テスト（基準 76 ファイル・470 件）、自動純粋性検査 `E3-1`〜`E3-5`（特に `E3-4` のエンジン import ゼロ・外部 CDN ゼロ・`127.0.0.1` 限定・CSRF 保護）、`--bot-home` 未指定時のモード A 既存カンバン／CLI／ACP 後方互換、7 LLM プロバイダのプロンプトキャッシュ最適化、および 3 本の単体 AOT `.exe` ビルド完結を維持する。
   - 利用者が要求していない勝手な性能数値目標（応答レイテンシ ms 上限やキャッシュヒット率 % の合否閾値等）は新設しない。

---

## 2. 対象者（ステークホルダー）

1. **マルチペルソナ Bot ＆ カンバン利用者・検証者（モード B / C）**:
   - `dart run packages/agent_acp/bin/acp_kanban_app.dart --bot-home <botRepo>` 1 コマンドで仮 Bot アプリ（ローカル HTTP サーバー）を立ち上げ、ブラウザ上で未初期化 Bot の誕生（Bootstrap）対話、代表 Bot とのチャット、`@persona` メンション相談、代表 Bot からのカード起票と専門サブ Bot 自動実行を確認・活用したい。
   - サブ Bot からの確認質問（`needs_input`）に Web UI 上で回答して作業を再開（Resume）させたり、独立レビュアーや人間の承認を経て `done` に進めたり、Persona & Growth Timeline ペインで各ペルソナの `SOUL / AGENTS / MEMORY / Skills` と `[growth:*]` 成長履歴の閲覧・悪癖の巻き戻し・共有スキルへの昇格を行いたい。
   - サーバーや `agent_os_daemon` を一度停止・再起動しても、進行中だったカンバンカード・作業ワークスペース・保留質問が失われずにそのまま再開できることを求める。
2. **単体リポジトリ開発・従来カンバン利用者（モード A）**:
   - `--bot-home` を指定せずに `--cwd <targetRepo>` で `acp_kanban_app`（および `acp_cli_client` / `agent_os_daemon`）を起動した際、従来の Stacked Changes カンバン操作・REST API・承認応答が一切壊れずに使え、かつ `.agent_os/kanban/cards/` による再起動復元の恩恵も受けたい。
3. **カーネル・ランタイム・ACP 保守開発者**:
   - 職務分掌（実装者と承認者の分離）や二階層予算上限をプロンプトお願いベースではなくカーネル／ランタイムで機械強制し、かつ上位 Web アプリ層（`lib/src/kanban/*`）がエンジンパッケージを一切直接 import しない Pure-Wire 構造（`E3-4`）とデーモン `stdout` NDJSON 純度（`E3-3`）を 100% 保ちたい。

---

## 3. 当初の課題・仮説と現行コードベースとのギャップ整理

Phase 1〜3 完了時点の実装実態（[`acp_kanban_app.dart`](../../packages/agent_acp/bin/acp_kanban_app.dart), [`kanban_server.dart`](../../packages/agent_acp/lib/src/kanban/kanban_server.dart), [`kanban_acp_bridge.dart`](../../packages/agent_acp/lib/src/kanban/kanban_acp_bridge.dart), [`stacked_task.dart`](../../packages/agent_kernel/lib/src/stacked_task.dart), [`stacked_task_manager.dart`](../../packages/agent_runtime/lib/src/stacked_task_manager.dart), [`quota.dart`](../../packages/agent_kernel/lib/src/quota.dart), [`acp_server.dart`](../../packages/agent_acp/lib/src/acp_server.dart)）と、Phase 4 の目標との間にある構造的ギャップは以下の 6 点である。

| # | 領域 | 現行コードベース（Phase 3 完了時点）の実態 | 本プラン（Phase 4）で解決する要諦 |
| :---: | :--- | :--- | :--- |
| 1 | **カンバン台帳の揮発性と終了時ワークスペース削除** | `StackedTaskRegistry` はオンメモリ保持のみであり、`StackedTaskManager.dispose()` はセッション終了時に全タスクの `jj workspace` を `removeTaskWorkspace` で削除する。そのためアプリやデーモンを再起動するとボード状態と作業中ワークスペースが消滅する | モード B/C では `<agentHomeDir>/board/cards/<cardId>/card.md`、モード A では `<targetWorkspaceDir>/.agent_os/kanban/cards/<cardId>.json` へ永続化し、未完了カードのワークスペースを終了時も保持する。再起動時は `jj workspace list` と非破壊突合し、中断 `in_progress` カードを `paused` として安全復元する |
| 2 | **職務分掌と差し戻しループ制御の不在** | 現行の `StackedTaskState` 遷移には「誰が実装し誰が `done` を承認したか」の検証がなく、実装した Bot 自身が完了扱いにできる。またレビュー差し戻し回数上限がなく無限往復し得る | カードワークスペースへの変更・ワーカー統合を行った Bot の `personaId` をカーネルが `implementedByPersonaIds` に自動記録（改ざん不可）し、実装関与 Bot による `review -> done` を `EPERM: SEGREGATION_OF_DUTIES_VIOLATION` で拒否する。差し戻し上限（既定 3 回）到達時は自動で `needs_input` へエスカレーションする |
| 3 | **親子合算クオータによる代表 Bot 予算枯渇** | 現行 `QuotaLedger` は単一ツリー内の親から子への予約・実消費精算のみを扱う。代表 Bot のターン予算からカード実行分まで差し引くと、複数カードを統括しただけで代表 Bot が `TOKEN_QUOTA_EXCEEDED` に陥る。またキャッシュ除外の実質新規入力トークン上限がない | カード内の Ring 3 子ワーカー委譲には既存の `QuotaLedger` 保存則をそのまま活かしつつ、代表 Bot の調整予算とカード固有 `CardBudget`・`sys_ask_persona` 相談ミニバケットを分離する二階層会計を導入し、`uncachedPromptTokens` 上限監視を追加する |
| 4 | **ペルソナ間連携プリミティブと自律パイプラインの不在** | Phase 3 で `ActorSessionManager` と `ProviderExecutionQueue` は整ったが、代表 Bot が他ペルソナへ Read-Only 相談したりカードを非同期起票して自動実行・自動レビューへ流すシステムコールとイベントバスが未実装である | `sys_ask_persona`（同期・Read-Only・再帰禁止）、`sys_dispatch_card`（非同期カード起票）、`sys_board_transition`、および内部 `BoardEventBus` を実装し、さらに `done` 確定・差し戻しイベントを既存の事後内省・スキル成熟度昇格器へ結線する |
| 5 | **単一セッション・直列 FIFO 固定の `KanbanAcpBridge`** | 現行 `KanbanCliRunner` には `--bot-home` オプションがなく、`KanbanAcpBridge` は 1 つの匿名 `_sessionId` のみを開いて全リクエストをクライアント側 FIFO キューで 1 本ずつ直列送信している | `KanbanCliRunner` を `--bot-home` / `--default-model` 対応に拡張し、ブリッジを `(personaId, contextId)` マルチセッション対応へ進化させる。ACP 側も `_fm_agent_os/{persona_*,board_*,growth_revert,skill_promote_shared}` とストリーム通知属性（`personaId`, `contextId`, `runPhase`）を提供する |
| 6 | **カンバン単機能 UI と厳格な `E3-4` Pure-Wire 制約** | 現行 `kanban_ui_assets.dart` は 5 レーンカンバン表示のみで、Bot チャット・Bootstrap 対話・`needs_input` 回答フォーム・ペルソナ／スキル閲覧・Growth Timeline 巻き戻し／共有昇格 UI を持たない。一方で `E3-4` により `https?://` 文字列混入やエンジン import は厳禁である | `E3-4`（エンジン import ゼロ・`https?://` リテラルゼロ・`127.0.0.1` 限定・CSRF トークン検証）を 100% 遵守した自己完結 HTML/CSS/Vanilla JS として 3 ペイン統合ワークベンチ UI を構築し、`dart run` と単体 AOT `.exe` の双方で同一の HTTP サーバー体験を実現する |

---

## 4. 計画フェーズでの技術確認事項（区分 A）と利用者判断事項（区分 B）

### 4.1 調査・観測で確定する技術確認事項（区分 A）
以下の技術的事実は推測で埋めず、`PT-02`（`fm-dev-cheatsheet`）および `PT-03`（`fm-dev-tester`）で確認した結果を設計文書（`40_specification.md` / `42_spec_*.md`）へ反映する。

1. **`A-01`（`StackedTaskManager` 永続化・カード用 `jj workspace` 命名・外部リポジトリ混在時の再起動突合境界）**: 現行 `StackedTaskManager` と `JjWorkspaceOps` の実装を確認し、Bot ホーム内作業カードと外部 `targetWorkspaceDir` 作業カードが混在する場合のワークスペース確保・保持・再起動時 `jj workspace list` 非破壊突合の正確な境界を確認する。
2. **`A-02`（二階層 `QuotaLedger`・`uncachedPromptTokens` 計測と `ProcessRunner` / `SessionSnapshotStore` 連携境界）**: `LlmUsage`（`promptTokens`, `cachedTokens`）から `QuotaConsumption` / `CardBudget` への累積経路と、カード内 Ring 3 子ワーカー精算・サスペンド永続化との整合条件を確認する。
3. **`A-03`（`E3-4` Pure-Wire 検査条件・`KanbanCliRunner` の `dart run` 起動解決順・Phase 2 既存資産との接続確認）**: `stage3_architecture_and_purity_test.dart` の `E3-4` 検査正規表現（特に `kanban_ui_assets.dart` の `https?://` ゼロ制約）、`dart run packages/agent_acp/bin/acp_kanban_app.dart` 実行時の子デーモン起動解決順、および Phase 2 で実装済みの `board/proposals/shared_skill_<personaId>_<skillName>.json`・`_fm_agent_os/growth_timeline`・`VfsNamespace` ACL（`card.md` 直接書込による職務分掌迂回防止）との接続境界を確認する。
4. **`A-04`（受入条件に対する独立検証手順・観測アンカーの実行可能性点検）**: [30_requirement.md](./30_requirement.md) の `REQ-01`〜`REQ-08` に対する `E1` / `E2` / `E3` 確認方法の実行可能性点検（`PT-03`）。

### 4.2 利用者判断が必要な未決事項（区分 B）の有無
- 利用者の明示要望（「カンバン仮アプリを更新する形で、仮botアプリを作成します。同じ形でdartで起動してHTTPサーバーになる形で良いです」）、[`00_nextplan.md`](../plan_20261129_profiles_and_skills/00_nextplan.md) §6・§7 Phase 4 の具体仕様、および [90_status.md](./90_status.md) の合意事項により、製品の目的・範囲・振る舞い・検証上限を左右する未解決の矛盾や曖昧さ（区分 B）は **`0` 件** である。
