# 問題点

acp_kanban_app　を使っていて気になったところ

## 自動承認スイッチが欲しい

- GUI 上で自動承認を設定、解除したい

## 選択モデルがわかりにくい、意図せぬモデルが使用される

- モデル指定に不具合があるようだ
  - 特にカンバンタスクでモデル未指定の場合、未指定時のモデル ollama-local/gemma4:12b になってしまう

### モデル指定期待値、優先順

- 1 on 1 chat
  - GUI 上モデル設定　> profile: preffered model > profile: fallback model > --model option > --default-model option > gemma4:12b
- Group Chat
  - profile: preffered model > profile: fallback model > --model option > --default-model option > gemma4:12b
- カンバンタスク: 実行者
　　- タスクアサイン者設定 (profile: preffered model > profile: fallback model > --model option > --default-model option > gemma4:12b)
- カンバンタスク: レビュー者
　　- レビューアサイン者設定　(profile: preffered model > profile: fallback model > --model option > --default-model option > gemma4:12b)

## エージェントループ上限が　64　は少ない

- 特にカンバンタスクとしては少ない
- UI　の設定値として指定したい
- チャットとカンバンタスクで分けて設定できるとより良い

## tool やサブプロセス実行中の作業アイコン

- グループチャットで発言してからツールコールに入ると「発言中」が表示されるが、無言でツールコールに入るとbotに作業中マークがつかない、
- 今誰のターンかがわからず不便

## カンバンタスクでループ上限に達すると　Blocked　扱いになる

- ループ回数を増やしてその状態にならないのが理想
- もしそういう状況になってもそれはそれで納得できるが「続けて」ボタンなどで確認後ワンアクションで再開させたい

## カンバンタスクで review 後タスクが移動しない

- タスクレビュー後、タスクカードが移動せず review にとどまっている
- レビュー結果が書かれた感じもない
- タスクが止まっているように見える
- 不具合として調査
