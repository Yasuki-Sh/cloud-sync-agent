BeforeAll { $Root=Split-Path -Parent (Split-Path -Parent $PSScriptRoot); $text=Get-Content (Join-Path $Root 'Domain\EngineManager.ps1') -Raw }
Describe 'Runtime domain' {
 It '同期Hashtableを使用する' { $text | Should -Match 'hashtable.*Synchronized' }
 It 'Runspaceで非同期実行する' { $text | Should -Match 'BeginInvoke' }
 It 'EndInvoke後に破棄する' { $text | Should -Match 'EndInvoke'; $text | Should -Match 'Dispose' }
 It '同一ルートの並行実行を防ぐ' { $text | Should -Match '同じコピー元・コピー先' }
 It '停止タイムアウトを持つ' { $text | Should -Match 'timeoutSec' }
}
