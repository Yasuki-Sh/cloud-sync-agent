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
