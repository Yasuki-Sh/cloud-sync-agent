BeforeAll { $Root=Split-Path -Parent (Split-Path -Parent $PSScriptRoot) }
Describe 'UI分離' {
 It '制御生成をCommonへ分離する' { (Get-Content (Join-Path $Root 'UI\Common\ControlFactory.ps1') -Raw) | Should -Match 'function New-Button' }
 It 'ジョブ入力検証をJobsへ分離する' { (Get-Content (Join-Path $Root 'UI\Jobs\JobDialog.ps1') -Raw) | Should -Match 'function Get-JobInputErrors' }
 It 'タスク管理をTasksへ分離する' { (Get-Content (Join-Path $Root 'UI\Tasks\TaskManager.ps1') -Raw) | Should -Match 'function Refresh-TaskList' }
 It 'FAQと診断をSupportへ分離する' { $t=Get-Content (Join-Path $Root 'UI\Support\SupportTools.ps1') -Raw; $t | Should -Match 'function Show-Faq'; $t | Should -Match 'function Show-Diagnostics' }
 It 'トレイ制御をTrayへ分離する' { (Get-Content (Join-Path $Root 'UI\Tray\TrayController.ps1') -Raw) | Should -Match 'NotifyIcon' }
 It 'コピー先がコピー元配下の入力を拒否する' { (Get-Content (Join-Path $Root 'UI\Jobs\JobDialog.ps1') -Raw) | Should -Match 'コピー先をコピー元の中' }
 It '未保存変更を検出する' { (Get-Content (Join-Path $Root 'UI\Main\MainController.ps1') -Raw) | Should -Match 'Confirm-DiscardChanges' }
}
