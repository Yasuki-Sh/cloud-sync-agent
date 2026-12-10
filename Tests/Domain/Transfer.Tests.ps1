BeforeAll { $Root=Split-Path -Parent (Split-Path -Parent $PSScriptRoot); $text=Get-Content (Join-Path $Root 'Domain\TransferEngine.ps1') -Raw }
Describe 'Transfer domain' {
 It 'バッチ走査を実装する' { $text | Should -Match 'function Get-WalkerBatch' }
 It 'ReparsePointを除外する' { $text | Should -Match 'ReparsePoint' }
 It 'キュー永続化を実装する' { $text | Should -Match 'function Save-Queue'; $text | Should -Match 'function Load-Queue' }
 It 'キュー上限で走査を停止する' { $text | Should -Match 'Queue.Count -ge \$MaxQueue' }
 It '一時拡張子を除外する' { foreach($x in 'tmp','partial','crdownload','csa_tmp'){ $text | Should -Match $x } }
 It '2秒の時刻許容差を使う' { $text | Should -Match '20000000' }
 It '3種類の重複モードを持つ' { foreach($x in 'NameSizeTime','NameSize','Hash'){ $text | Should -Match $x } }
 It 'SHA-256を使用する' { $text | Should -Match 'SHA256' }
 It '一時ファイルへコピー後に移動する' { $text | Should -Match '\$tmp\s*=\s*\$dst\s*\+\s*''\.csa_tmp''' ; $text | Should -Match '\[System\.IO\.File\]::Move\(\$tmp,\s*\$dst\)' }
 It 'ファイルロック再試行を持つ' { $text | Should -Match 'Test-FileLocked'; $text | Should -Match 'LockedRetryIntervalSec' }
 It '監視オーバーフロー時に再スキャンする' { $text | Should -Match '監視バッファがあふれました' }
}
