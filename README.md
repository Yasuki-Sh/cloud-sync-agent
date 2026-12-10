# Cloudsync_Agent v13.0


用語
    タスク : 1つの同期単位。タスク内のジョブの件数（送信・PASS・重複・エラー）は合計されます。
    ジョブ : コピー元とコピー先の組み合わせ。タスクの中に「追加」ボタンで増やせます。
    タスク管理 : 複数タスクを個別に開始・停止し、件数をタスクごとに確認する管理画面です。

## 起動

`Cloudsync_Agent.vbs` をダブルクリックします。Windows PowerShell 5.1、STA、RemoteSignedを前提とします。

## 重要

- `Cloudsync_Agent.ps1` はエントリーポイントです。
- 分割ファイルはすべてドットソースされるため、元版の `$script:` 状態とイベントハンドラーの動作を維持します。
- `Data`（`Cloudsync_Agent.ps1` と同じフォルダー）配下の設定形式、DPAPI暗号化値、キュー形式は変更していません。
- ICOは `Data\Cloudsync_Agent.ico` に配置してください。無い場合は従来どおり生成を試みます。
