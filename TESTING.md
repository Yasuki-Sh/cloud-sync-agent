# Testing

## 前提

- Windows PowerShell 5.1
- Pester 5.6以上
- UIテストは対話型Windowsセッションで実行

## 実行

```powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File .\Tests\Invoke-Tests.ps1
```

## 方針

Domainテストは実共有へ接続せず `TestDrive:` を使用します。UIテストはフォームを表示せず、AST、構成、WinForms型生成を確認します。SMB資格情報、実NAS、ログオン時自動起動は手動受入試験の対象です。

## 構成

- `Tests\TestHelpers\EngineHarness.ps1`: 転送エンジンを Runspace で実ファイルに対して動かす共通処理
- `Tests\Domain\*.Behavior.Tests.ps1` / `TransferEngine.*.Tests.ps1`: `TestDrive:` 上の実ファイルで動作を確認（上書き、件数上限、除外、監視、稼働時間、キュー、使用中、ログ分割、設定の読込・保存、開始前の確認）
- `Tests\Integration\SingleInstance.Tests.ps1`: アプリを実際に 2 つ起動して二重起動を確認する。警告ダイアログを UI Automation で確認するため、対話型セッションで実行する（数秒間、トレイアイコンと画面が表示される）
- 正規表現でソースを確認するテスト（Common / Config / Runtime / Transfer / UI）は構成の確認用で、動作の確認は上記の挙動テストで行う

## 手動で確認する項目

- UNC 共有への認証付き接続、認証エラー時の停止（アカウントロック防止）
- 接続が切れた後の再接続（30 秒ごとの再確認）
- ログオン時の自動起動、デスクトップ／スタートメニューのショートカット
- タスクバー・トレイのアイコン表示
