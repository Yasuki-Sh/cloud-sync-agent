# Architecture

## Domain

- `Native`: Win32、FileSystemWatcher、軽量インデックス型
- `Common`: DPAPI、UNC共有接続
- `Transfer`: スキャン、キュー、重複判定、コピー、ログ
- `Config`: タスク、ジョブ、JSON、旧版移行
- `Runtime`: Runspaceとタスク実行状態
- `Startup`: ショートカットと自動起動

## UI

- `Common`: WinForms初期化と部品生成
- `Main`: メイン画面、状態表示、保存処理、ウィンドウ配置
- `Jobs`: ジョブ編集ダイアログ
- `Tasks`: タスク管理画面
- `Support`: FAQと診断
- `Tray`: NotifyIcon、終了、タイマー

## 分割方式

PowerShell 5.1のイベントハンドラーとRunspace文字列化処理を壊さないため、各ファイルは同一スクリプトスコープへ順番にドットソースします。公開モジュール化より互換性を優先した構成です。
