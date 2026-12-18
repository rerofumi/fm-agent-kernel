# 環境宣言（Environment Manifest）— `plan_20261218_kanban_bugfix_and_chat_session`

1. **実行環境（自己申告）**:
   - OS / シェル: `Windows 11 64-bit / PowerShell (pwsh)`
   - ツールチェイン: `mise` + `Dart SDK 3.14.1`（`mise.toml` 定義準拠、8 パッケージ Pub Workspaces）
   - VCS: `Git` / `Jujutsu (jj 0.47.1+)` colocated リポジトリ

2. **対象ソース版・成果物**:
   - 製品コード基準版（計画開始時点の製品ツリー）:
     - `commitId=46e5463d1796a1fda9cc03f24f7d11e8707fec0b`（`changeId=zkkoomlsvuvt`、空チェンジ。親 `qouuolvstokt` / `014ad56b3e189e6cc7e544cce337716380c3dc45` と同一製品ツリー）
   - 計画・実装作業チェンジ:
     - `changeId=tknkorwpmqwz`（`@`）。計画時点は docs のみ変更（`packages/**` 変更 0）。実装後は下記のパッケージ・テスト・Web アセット・ドキュメントを同一チェンジに含む。
     - 実装完了確認時点（`env_manifest.md` 最終更新直前）: `commitId=5888a8b527cdb4fc41a703305abf6a2f5930a4bc`、`opId=47d7928560054bcd9996f7849211afedcada2cb2ceaf651d219a29b13168398bc1a07d75d88e1e705d6491737852b81a656b233c5a2a16dcbb75eb44888b2ba2`。jj の作業チェンジ `commitId`/`opId` はドキュメント編集ごとに変わるため（受け入れ時点実測 `commitId=98d3790dbcca910174ed602c4d19f3734e0a4c94`）、製品同一性は製品基準版 `46e5463d…`、変更ファイル一覧、計画文書 SHA-256、AOT バイナリ SHA-256 で照合する。
   - 計画成果物 SHA-256（実装反映後の最終計画文書）:
     - `00_source_board.md` (`9,292` bytes): `698B0988B1EFCDB6B99C690986E46061E27B969D4C001A12FBF6DEB6346D77CB`
     - `10_claim.md` (`10,126` bytes): `A77D10BE4164136BE534C802C4E1EB93EEC5566CA3E7D69608BB7BD8DBA0FF3A`
     - `20_app_requirement.md` (`9,147` bytes): `75DA41C9161CBD66C22689EF1636381E5113A6D8B29FFD8442D238B2AC2FE5DF`
     - `30_requirement.md` (`28,918` bytes): `94ABF895815B47A61ECC7B8EA7BA724F46F12EEBEFD09A3AFF934ACCDCC973B9`
     - `40_specification.md` (`14,984` bytes): `7AACE89DE4FE783F2B772E63A6733FDF54299B852D24B66A80ECA400B8CDB9DD`
     - `41_work_packages.md` (`14,100` bytes): `F34D839711F8AB5A4507D9C7B392D2C1ABD46E5205C716F8FDE570195392E3F0`
     - `42_spec_kanban_dispatch_and_ui.md` (`19,640` bytes): `C5A84CA05BB03E0D85A120E0CF3757153AB0BCE62965C0D961FA4740AE0E1D13`
     - `42_spec_board_get_syscall.md` (`12,493` bytes): `C345E22464CC719AC1BF4CE35A7343442982AEDEADBCF2DF45F9F4089ADF0BE2`
     - `42_spec_chat_new_session.md` (`23,154` bytes): `4F75FF554A2E032E6F06A7E9BCD87F0CB26612823D141FFD667FCC357BBDFB27`
     - `50_review_notes.md` (`19,944` bytes): `F2A784EEA3C3F02096D71D19FFA797EC7756DF89A857DFB1CDE3204E22EBEF77`
     - `60_review_packet.md` (`8,776` bytes): `CB18ADCE5D4A985CD5D3E433BB4B80CD83D40FA2EBFCEDD3E0664EE47850DE0E`
     - `90_status.md` は進捗管理正本のため固定 SHA-256 一覧から除外。
   - 実装成果物（AOT 3 バイナリ、`mise run build` 再生成 2026-12-18）:
     - `build/agent_os_daemon.exe`: `13,457,408` bytes / `SHA256 = 0997E4B7FA3ADB394CEAB35DC127BB0EE4E2DCC6771FF7B8912554EE9E1C34DD`
     - `build/acp_cli_client.exe`: `8,210,944` bytes / `SHA256 = 94252CB1167C9AF7D54A3E4383CFEB1DA6D38824358B35501B16078B0370A018`
     - `build/acp_kanban_app.exe`: `8,108,032` bytes / `SHA256 = 75EB11DA9222DDBBCB598039A2BA713F91DD8DE0347BD5CA9FB0FC11AD1E83ED`
   - 対象範囲（変更済み）:
     - `packages/agent_wire` (`acp_protocol_constants.dart`)
     - `packages/agent_drivers` (`lib/src/session/session_snapshot_store.dart`)
     - `packages/agent_runtime` (`lib/src/actor_session_manager.dart`, `test/actor_session_chat_reset_test.dart`, `test/agent_prompts_test.dart`)
     - `packages/agent_kanban` (`lib/src/{kanban_system_service.dart,ledger/board_coordinator.dart,ledger/card_crud_service.dart,rpc/board_rpc_handlers.dart,rpc/board_workflow_rpc_handlers.dart,runner/board_event_bus_runner.dart,syscalls/board_syscall_descriptors.dart,syscalls/persona_board_syscalls.dart,wire/kanban_rpc_constants.dart}`, tests: 新規 `board_dispatch_and_ready_recovery_test.dart` / `sys_board_get_test.dart`、更新 `kanban_rpc_constants_test.dart` / `kanban_system_service_lifecycle_test.dart`)
     - `packages/agent_acp` (`lib/src/server/chat_rpc_handlers.dart`, 契約テスト 3 本)
     - `packages/agent_workbench` (`lib/src/{kanban_acp_bridge.dart,kanban_ui_assets.dart,kanban_wire_constants.dart,bridge/bridge_actor_session_pool.dart,bridge/bridge_board_rpc_client.dart,bridge/bridge_chat_workspace_rpc_client.dart,server/kanban_api_router.dart,server/kanban_board_routes.dart,server/kanban_chat_workspace_routes.dart}`, `web/{index.html,js/01_state_and_api.js,js/04_pane_center_chat.js,js/05_pane_right_kanban.js,js/08_ws_and_init.js}`, テスト新規 2 本＋更新 5 本)
     - `docs/{plan_20261218_kanban_bugfix_and_chat_session/**,plan_index.md,architect.md,feature.md,ref_app.md,cheatsheet/index.md,cheatsheet/kanban_dispatch_and_chat_session_ops.md}`、`misc/skills/ao-dev-kanban/SKILL.md`
   - 特定・照合方法:
     - `sys_jj_status` / `sys_jj_log` / `sys_jj_diff` による changedFiles、`sys_read_lines` の `sha256` による計画文書 SHA-256 突合、上記 AOT `.exe` のサイズ／SHA-256（PowerShell .NET SHA256 で算出）。

3. **テスト資産・fixture**:
   - 対象範囲: `/workspace/packages/*/test/**/*_test.dart`（`sys_glob` 実測 **195 ファイル**、実装完了時点。計画基準時点 190 ファイル＋新規 5 ファイル）および `/workspace/packages/*/lib/**/*.dart`（**337 ファイル**、自動生成 `kanban_ui_assets.dart` を含む）。
   - 対象参照: 製品コード基準版 `46e5463d1796a1fda9cc03f24f7d11e8707fec0b` 上の既存テスト一式＋本計画の追加・更新テスト。
   - 特記事項:
     - 既存テストは隔離一時ディレクトリ上の colocated `.jj` リポジトリおよび決定論的モック LLM／インメモリトランスポートを用い、外部クラウド API 通信なしで再現可能。
     - `E3-1`〜`E3-6`（`packages/agent_acp/test/stage3_architecture_and_purity_test.dart`）が workbench Pure-Wire、コア 5 パッケージのカンバン非依存、URL 禁止、AOT 3 バイナリ独立起動を検査し、本体ワークスペースで 9/9 pass。
     - Web UI は `packages/agent_workbench/web/` の 10 ファイル固定。`lib/src/kanban_ui_assets.dart` は `tool/embed_web_assets.dart` により再生成済み（573,686 bytes, LF）。

4. **採取・突合手段と結果**:
   - 使用手段: `sys_jj_status`, `sys_jj_log`, `sys_jj_diff`, `sys_read_lines`（`sha256`）, `sys_glob`, `sys_grep`, `dart analyze`, `dart test`, `dart run .../embed_web_assets.dart`, `mise run build`（承認済み）、PowerShell（共有ボード読取・AOT SHA-256、承認済み）。
   - 機械IDを使わない場合: 製品基準コミット `46e5463d…`、計画/実動作業チェンジ `tknkorwpmqwz`、計画文書 SHA-256、テストファイル件数 `195`、AOT 3 `.exe` サイズ／SHA-256。
   - 照合結果（実装・受け入れ工程 2026-12-18）:
     - `dart analyze`: `No issues found!`（全 8 パッケージ、Ring 2／Ring 3 独立実行とも exit 0）。
     - **本体ワークスペース E1**: 全 8 パッケージ `dart test -j 4 ...` が **1,193 pass / 0 fail**（`All tests passed!`、7 分 55 秒）。`stage3_architecture_and_purity_test.dart` は **9/9 pass**（AOT 3 `.exe` 再ビルド後）。
     - **独立受け入れ E1（`acceptance-verifier-6`, `pid=21`, `task_0017`）**: `dart analyze` exit 0。隔離ワークスペースに `build/*.exe` が含まれないため全 8 パッケージテストは `+1190 -3`（失敗 3 件はすべて AOT `.exe` 不在起因の `multiprocess_stdout_purity_test.dart` 1 件・`stage3` AOT 2 件。製品コード起因の失敗なし）、`stage3` 単独は `+7 -2`（E3-1〜E3-6 と Child Isolate 7 件 pass、AOT 2 件のみ環境要因）。E3 実装アンカーは要求どおりを確認。判定: `REQ-05` / `REQ-07` は `pass`、`REQ-01`/`02`/`03`/`04`/`06` は `human-pending`（E1/E3 は合格、E2 実ブラウザ観測が未実施で EX 承認待ち）、`REQ-08` は `unverified`（隔離 WS での AOT 再現不可）。
     - `mise run build`: 成功。AOT 3 `.exe` 再ビルド済み（上記サイズ／SHA-256）。
     - 計画文書 SHA-256（30・50 は独立受け入れで照合済み、その他は Lead 照合）。
     - 独立計画レビュー: `ao-dev-reviewer`（`pid=6`, `task_0005`）`PT-04`、差分再確認 `pid=7`, `task_0006` で `ready`。実装工程の Ring 3 worker（`pid=8`〜`13`）は `MAX_STEPS_EXCEEDED` のため Lead が直接実装（`50_review_notes.md` §6）。受け入れ試行 `pid=14`（`MAX_STEPS_EXCEEDED`）、`pid=15/16/19`（`dart test` の承認未設定で EPERM）、`pid=17`（承認待ち heartbeat timeout）、`pid=20`（`allowUserApproval: true` + `sys_request_approval` で `dart test` 実行可を確認）、`pid=21` で独立受け入れ判定を取得。
   - `.planworks/` 一時領域: 不存在（残留 0 件）。

5. **`sys_exec` 実行ポリシー（実測補正）**:
   - Ring 2: `dart analyze` / `dart test` / `dart format --output=none` は直接実行可。`dart run .../embed_web_assets.dart` と `mise run build` は承認付き `sys_exec` で実行済み。
   - Ring 3 `workspace_worker`（実測）: `dart analyze` は直接実行可（exit 0）。`dart test` は `allowUserApproval: true` を付与し `sys_request_approval(syscall: "sys_exec", ...)` で事前承認を得た場合のみ実行可（`pid=20` で確認）。承認なし・`allowUserApproval: false` では `EPERM: TTY_MONOPOLY_DENIED`（`pid=15/16/19`）。`dart format --output=none` は直接実行可（JS 対象時は parse error exit 65 で想定内）。`dart run` / `mise run build` は Ring 3 実行不可。
   - その他: `sys_tx_squash` は利用者承認後に実行する（本ターンでは未実行・`@` 保持）。

6. **変更履歴（ready 以降）**:
   - `2026-12-18` / `plan (r1 ready)` / 初回計画版 `r1` 確定。製品基準版 `46e5463d…`、計画文書 11 ファイル SHA-256、テスト資産 190 ファイル、独立レビュー `PT-04` 所見反映、`packages/**` 変更 0 件、`.planworks/` 残留 0 件を記録。
   - `2026-12-18` / `implement` / Wave 1〜4 を Lead 直接実装（worker は MAX_STEPS_EXCEEDED）。`dart analyze` 0 issues、新規・更新テスト合格、`mise run build` 成功（AOT 3 `.exe` SHA-256 更新）、`stage3_architecture_and_purity_test.dart` 9/9 pass。計画文書 30/40/42/50 の最終 SHA-256 を更新。受入工程へ引き渡し。
   - `2026-12-18` / `accept` / 本体ワークスペース全 8 パッケージ `dart test -j 4` **1,193 pass / 0 fail**、`stage3` **9/9 pass**。独立受け入れ `pid=21` は隔離 WS の AOT `.exe` 不在により `REQ-05`/`REQ-07` pass、`REQ-01/02/03/04/06` human-pending（E2/EX 承認待ち）、`REQ-08` unverified。Ring 3 `dart test` 実行条件を §5 に実測補正。
