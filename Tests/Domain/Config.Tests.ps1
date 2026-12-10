BeforeAll {
 $Root=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
 $text=Get-Content (Join-Path $Root 'Domain\ConfigRepository.ps1') -Raw
 $uiText=Get-Content (Join-Path $Root 'UI\Main\MainController.ps1') -Raw
}
Describe 'Config domain' {
 It 'タスク既定値を定義する' { $text | Should -Match 'function New-TaskConfig' }
 It 'ジョブ既定値を定義する' { $text | Should -Match 'function New-RouteConfig' }
 It '一時ファイル経由で設定を保存する' { $text | Should -Match '\$ConfigPath\.tmp' }
 It 'バックアップを作成する' { $text | Should -Match '\$ConfigPath\.bak' }
 It '旧v9設定移行を保持する' { $text | Should -Match 'v9から移行' }
 It 'パスワードを設定出力から除外する' { $uiText | Should -Match 'ConvertTo-NewTaskCopy.*-ClearPasswords'; $uiText | Should -Match "SourcePassword.*=.*''"; $uiText | Should -Match "DestPassword.*=.*''" }
}
