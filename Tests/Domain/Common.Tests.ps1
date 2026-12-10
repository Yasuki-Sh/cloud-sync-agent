BeforeAll { $Root=Split-Path -Parent (Split-Path -Parent $PSScriptRoot); $text=Get-Content (Join-Path $Root 'Domain\CommonFunctions.ps1') -Raw }
Describe 'Common domain' {
 It 'DPAPI保護を使用する' { $text | Should -Match 'ConvertFrom-SecureString' }
 It 'SecureStringを復号する' { $text | Should -Match 'SecureStringToBSTR' }
 It 'UNC共有ルートを抽出する' { $text | Should -Match 'function Get-ShareRoot' }
 It '認証エラーコードを分類する' { foreach($c in 86,1326,1330,1909){ $text | Should -Match ('(?m)^\s*' + $c + '\s*\{') }; $text | Should -Match 'AuthError = \$true' }
 It '1219競合を案内する' { $text | Should -Match '1219' }
}
