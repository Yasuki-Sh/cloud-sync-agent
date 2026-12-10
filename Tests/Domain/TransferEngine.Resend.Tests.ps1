BeforeAll {
    . (Join-Path (Split-Path -Parent $PSScriptRoot) 'TestHelpers\EngineHarness.ps1')
    # 2 つ目のジョブを持つタスク
    function New-TwoJobTask($e, [hashtable]$extra = @{}) {
        $t = New-EngineTask $e $extra
        $src2 = Join-Path $e.Base 'src2'; $dst2 = Join-Path $e.Base 'dst2'
        New-Item -ItemType Directory -Path $src2, $dst2 -Force | Out-Null
        $t.Routes = @($t.Routes[0], @{ Id = 'r2'; Name = 'ジョブ2'; SourceRoot = $src2; SourceAuthEnabled = $false; SourceUser = ''; SourcePassword = ''
                                        DestRoot = $dst2; DestAuthEnabled = $false; DestUser = ''; DestPassword = '' })
        $t
    }
    # コピー先を 1 段深くする（分割フォルダーはコピー先と同じ階層に作るため、その階層に空きを作る）
    function Set-DeepDst($e, $t) {
        $e.Dst = Join-Path $e.Base 'out\dst'; New-Item -ItemType Directory -Path $e.Dst -Force | Out-Null
        $t.Routes[0].DestRoot = $e.Dst; $t
    }
}

Describe 'コピー先フォルダー内の最大件数：ジョブの停止' {
    BeforeEach { $e = New-EngineEnv }

    It '上限に達したらジョブを停止し、送らずに再送の確認を出す' {
        1..3 | ForEach-Object { Set-TestFile "$($e.Dst)\e$_.txt" 'E' }
        Set-TestFile "$($e.Src)\a.txt" 'A'
        $r = Invoke-TestEngine $e (New-EngineTask $e @{ DestFolderMaxEntries = 3 }) { param($c) $c.Prompt } -timeoutSec 10
        $r.Ctx.Copied | Should -Be 0
        $r.Ctx.State | Should -Be '停止'
        Test-Path -LiteralPath "$($e.Dst)\a.txt" | Should -BeFalse
        $r.Log | Should -Match '\[ERROR\] \[ジョブ1\] コピー先フォルダーの件数が上限\(3 件\)に達したため、このジョブを停止します.*a\.txt'
        $r.Prompts.Count | Should -Be 1
        $r.Prompts[0].Halted | Should -BeTrue
        $r.Prompts[0].Unsent | Should -Be 1
        $r.Prompts[0].Folder | Should -Be $e.Dst
        $r.Prompts[0].Items | Should -Contain 'a.txt（未送信）'
    }

    It '送信で増えた件数も数え、上限まで送ってから停止する' {
        1..5 | ForEach-Object { Set-TestFile "$($e.Src)\f$_.txt" "F$_" }
        $r = Invoke-TestEngine $e (New-EngineTask $e @{ DestFolderMaxEntries = 3 }) { param($c) $c.Prompt } -timeoutSec 10
        $r.Ctx.Copied | Should -Be 3
        @(Get-ChildItem -LiteralPath $e.Dst).Count | Should -Be 3
        $r.Prompts[0].Unsent | Should -Be 2
    }

    It '「再送しない」を選ぶと、ジョブが 1 つだけのタスクは「フォルダー件数上限で停止」で終わる' {
        1..3 | ForEach-Object { Set-TestFile "$($e.Dst)\e$_.txt" 'E' }
        Set-TestFile "$($e.Src)\a.txt" 'A'
        $r = Invoke-TestEngine $e (New-EngineTask $e @{ DestFolderMaxEntries = 3 }) { param($c) $c.State -eq 'フォルダー件数上限で停止' } -timeoutSec 10 -answer 'Skip'
        $r.Ctx.State | Should -Be 'フォルダー件数上限で停止'
        $r.Log | Should -Match '「再送しない」が選ばれました'
        $r.Log | Should -Match '未送信の 1 件をキューから外し'
        Test-Path -LiteralPath "$($e.Dst)\a.txt" | Should -BeFalse
    }

    It '停止したジョブ以外は処理を続ける' {
        1..3 | ForEach-Object { Set-TestFile "$($e.Dst)\e$_.txt" 'E' }
        Set-TestFile "$($e.Src)\a.txt" 'A'
        $t = New-TwoJobTask $e @{ DestFolderMaxEntries = 3 }
        1..2 | ForEach-Object { Set-TestFile "$($e.Base)\src2\b$_.txt" 'B' }
        $r = Invoke-TestEngine $e $t { param($c) $c.Copied -ge 2 -and $c.Prompt } -timeoutSec 10
        $r.Ctx.Copied | Should -Be 2
        Test-Path -LiteralPath "$($e.Base)\dst2\b1.txt" | Should -BeTrue
        Test-Path -LiteralPath "$($e.Base)\dst2\b2.txt" | Should -BeTrue
        $r.Ctx.Halted | Should -Be 1
        $r.Prompts[0].RouteName | Should -Be 'ジョブ1'
    }

    It '確認待ちの間の状態は「一部ジョブ停止（再送の確認待ち）」になる' {
        1..3 | ForEach-Object { Set-TestFile "$($e.Dst)\e$_.txt" 'E' }
        Set-TestFile "$($e.Src)\a.txt" 'A'
        $r = Invoke-TestEngine $e (New-TwoJobTask $e @{ DestFolderMaxEntries = 3 }) { param($c) $c.State -like '*確認待ち*' } -timeoutSec 10 -settleMs 0
        $r.Log | Should -Match 'ほかのジョブ（1 件）は処理を続けます'
        $r.Prompts.Count | Should -Be 1
    }

    It '「フォルダーを分割して再送」で、残りを「フォルダー名_002」へ送る' {
        1..5 | ForEach-Object { Set-TestFile "$($e.Src)\f$_.txt" "F$_" }
        $t = Set-DeepDst $e (New-EngineTask $e @{ DestFolderMaxEntries = 3 })
        $r = Invoke-TestEngine $e $t { param($c) $c.Copied -ge 5 } -timeoutSec 15 -answer 'Split'
        $r.Ctx.Copied | Should -Be 5
        @(Get-ChildItem -LiteralPath $e.Dst).Count | Should -Be 3
        @(Get-ChildItem -LiteralPath "$($e.Dst)_002").Count | Should -Be 2
        $r.Log | Should -Match '分割フォルダーへ送信: .*dst_002\\f\d\.txt'
    }

    It '分割フォルダーも上限なら「_003」へ送る' {
        1..7 | ForEach-Object { Set-TestFile "$($e.Src)\f$_.txt" "F$_" }
        $t = Set-DeepDst $e (New-EngineTask $e @{ DestFolderMaxEntries = 3 })
        $r = Invoke-TestEngine $e $t { param($c) $c.Copied -ge 7 } -timeoutSec 15 -answer 'Split'
        $r.Ctx.Copied | Should -Be 7
        @(Get-ChildItem -LiteralPath "$($e.Dst)_002").Count | Should -Be 3
        @(Get-ChildItem -LiteralPath "$($e.Dst)_003").Count | Should -Be 1
    }

    It 'サブフォルダーが上限の場合は、そのサブフォルダーを分割する（構成は保つ）' {
        1..3 | ForEach-Object { Set-TestFile "$($e.Dst)\sub\e$_.txt" 'E' }
        Set-TestFile "$($e.Src)\sub\deep\x.txt" 'X'
        $r = Invoke-TestEngine $e (New-EngineTask $e @{ DestFolderMaxEntries = 3 }) { param($c) $c.Copied -ge 1 } -timeoutSec 15 -answer 'Split'
        Get-TestFile "$($e.Dst)\sub_002\deep\x.txt" | Should -Be 'X'
        Test-Path -LiteralPath "$($e.Dst)\sub\deep" | Should -BeFalse
    }

    It '次回の起動で分割済みのファイルは再送しない（重複を作らない）' {
        1..4 | ForEach-Object { Set-TestFile "$($e.Src)\f$_.txt" "F$_" }
        $t = Set-DeepDst $e (New-EngineTask $e @{ DestFolderMaxEntries = 3 })
        $r1 = Invoke-TestEngine $e $t { param($c) $c.Copied -ge 4 } -timeoutSec 15 -answer 'Split'
        $r1.Ctx.Copied | Should -Be 4
        $r2 = Invoke-TestEngine $e $t { param($c) $c.Prompt } -timeoutSec 10 -answer 'Split'
        $r2.Ctx.Copied | Should -Be 0
        @(Get-ChildItem -LiteralPath "$($e.Dst)_002").Count | Should -Be 1
        Test-Path -LiteralPath "$($e.Dst)_003" | Should -BeFalse
    }

    It '分割フォルダーを作る階層も上限なら作らず、再び停止して確認を出す' {
        1..4 | ForEach-Object { Set-TestFile "$($e.Src)\f$_.txt" "F$_" }
        # コピー先と同じ階層（Base）は src / dst / log / task の 4 件で上限（3 件）を超えている
        $r = Invoke-TestEngine $e (New-EngineTask $e @{ DestFolderMaxEntries = 3 }) { param($c) $c.State -eq 'フォルダー件数上限で停止' } -timeoutSec 15 -answer 'Split', 'Skip'
        $r.Ctx.Copied | Should -Be 3
        $r.Prompts.Count | Should -Be 2
        Test-Path -LiteralPath "$($e.Dst)_002" | Should -BeFalse
    }

    It '「再送」は元の場所へ送る（空きができていれば送れる）' {
        1..3 | ForEach-Object { Set-TestFile "$($e.Dst)\e$_.txt" 'E' }
        Set-TestFile "$($e.Src)\a.txt" 'A'
        $during = {
            param($c)
            $deadline = (Get-Date).AddSeconds(10)
            while ((Get-Date) -lt $deadline -and -not $c.Prompt) { Start-Sleep -Milliseconds 100 }
            Remove-Item -LiteralPath "$($e.Dst)\e1.txt"      # コピー先で件数を減らした
        }
        $r = Invoke-TestEngine $e (New-EngineTask $e @{ DestFolderMaxEntries = 3 }) { param($c) $c.Copied -ge 1 } -timeoutSec 15 -during $during -answer 'Resend'
        $r.Ctx.Copied | Should -Be 1
        Get-TestFile "$($e.Dst)\a.txt" | Should -Be 'A'
    }

    It '「再送」でもまだ上限なら、再び停止して確認を出す' {
        1..3 | ForEach-Object { Set-TestFile "$($e.Dst)\e$_.txt" 'E' }
        Set-TestFile "$($e.Src)\a.txt" 'A'
        $r = Invoke-TestEngine $e (New-EngineTask $e @{ DestFolderMaxEntries = 3 }) { param($c) $c.State -eq 'フォルダー件数上限で停止' } -timeoutSec 15 -answer 'Resend', 'Skip'
        $r.Prompts.Count | Should -Be 2
        $r.Ctx.Copied | Should -Be 0
        $r.Ctx.State | Should -Be 'フォルダー件数上限で停止'
    }

    It '上限ちょうどのフォルダーでも既存ファイルの上書きは送り、停止しない（一時ファイルで上限を超えない）' {
        Set-TestFile "$($e.Dst)\a.txt" 'OLD' ((Get-Date).AddHours(-1))
        1..2 | ForEach-Object { Set-TestFile "$($e.Dst)\e$_.txt" 'E' }
        Set-TestFile "$($e.Src)\a.txt" 'NEW-CONTENT'
        $r = Invoke-TestEngine $e (New-EngineTask $e @{ DestFolderMaxEntries = 3; OverwriteNewerEnabled = $true }) { param($c) $c.Copied -ge 1 }
        $r.Ctx.Copied | Should -Be 1
        $r.Prompts.Count | Should -Be 0
        Get-TestFile "$($e.Dst)\a.txt" | Should -Be 'NEW-CONTENT'
        @(Get-ChildItem -LiteralPath $e.Dst).Count | Should -Be 3
    }

    It '0 は無制限' {
        1..3 | ForEach-Object { Set-TestFile "$($e.Dst)\e$_.txt" 'E' }
        Set-TestFile "$($e.Src)\a.txt" 'A'
        $r = Invoke-TestEngine $e (New-EngineTask $e @{ DestFolderMaxEntries = 0 }) { param($c) $c.Copied -ge 1 }
        $r.Ctx.Copied | Should -Be 1
        $r.Prompts.Count | Should -Be 0
    }

    It '設定が無い旧設定では 3000 件を上限にする' {
        $t = New-EngineTask $e; $t.Remove('DestFolderMaxEntries')
        Set-TestFile "$($e.Src)\a.txt" 'A'
        $r = Invoke-TestEngine $e $t { param($c) $c.Copied -ge 1 }
        $r.Ctx.Copied | Should -Be 1
        $r.Log | Should -Match 'コピー先フォルダー内の最大件数=3000件'
    }
}

Describe 'PASS にしたファイルの再送の確認' {
    BeforeEach {
        $e = New-EngineEnv
        # コピー先に古い版がある（上書きしない設定のため PASS になる）
        Set-TestFile "$($e.Dst)\a.txt" 'OLD' ((Get-Date).AddHours(-1))
        Set-TestFile "$($e.Src)\a.txt" 'NEW-CONTENT'
        Set-TestFile "$($e.Src)\b.txt" 'B'
    }

    It 'ジョブの送信が終わったら、PASS のファイルを一覧にして確認を出す' {
        $r = Invoke-TestEngine $e (New-EngineTask $e) { param($c) $c.Prompt } -timeoutSec 10
        $r.Ctx.Copied | Should -Be 1                                    # b.txt は送ってから確認する
        $r.Prompts.Count | Should -Be 1
        $r.Prompts[0].Halted | Should -BeFalse
        $r.Prompts[0].PassCount | Should -Be 1
        $r.Prompts[0].Items | Should -Contain 'a.txt（PASS: 既存ファイルを上書きしない設定のため送信しません）'
        $r.Log | Should -Match 'ジョブが完了したため、再送するかを確認します（PASS 1 件、未送信 0 件）'
    }

    It '「再送」は既存ファイルを上書きする' {
        $r = Invoke-TestEngine $e (New-EngineTask $e) { param($c) $c.Copied -ge 2 } -answer 'Resend'
        Get-TestFile "$($e.Dst)\a.txt" | Should -Be 'NEW-CONTENT'
        $r.Log | Should -Match '\[COPY\] \[ジョブ1\] a\.txt .*上書き\)'
    }

    It '「フォルダーを分割して再送」は既存ファイルを残し、分割フォルダーへ送る' {
        $r = Invoke-TestEngine $e (New-EngineTask $e) { param($c) $c.Copied -ge 2 } -answer 'Split'
        Get-TestFile "$($e.Dst)\a.txt" | Should -Be 'OLD'
        Get-TestFile "$($e.Dst)_002\a.txt" | Should -Be 'NEW-CONTENT'
    }

    It '「再送しない」は送らず、同じファイルで再び確認を出さない' {
        $r = Invoke-TestEngine $e (New-EngineTask $e) { param($c) $false } -timeoutSec 5 -answer 'Skip'
        $r.Prompts.Count | Should -Be 1
        Get-TestFile "$($e.Dst)\a.txt" | Should -Be 'OLD'
        Test-Path -LiteralPath "$($e.Dst)_002" | Should -BeFalse
    }

    It 'サイズ超過で PASS にしたファイルも、「再送」で送る' {
        Remove-Item -LiteralPath "$($e.Src)\a.txt"
        [System.IO.File]::WriteAllBytes("$($e.Src)\big.bin", (New-Object byte[] (2MB)))
        [System.IO.File]::SetLastWriteTime("$($e.Src)\big.bin", (Get-Date).AddMinutes(-5))
        $r = Invoke-TestEngine $e (New-EngineTask $e @{ MaxFileSizeMB = 1 }) { param($c) $c.Copied -ge 2 } -answer 'Resend'
        $r.Prompts[0].Items | Should -Contain 'big.bin（PASS: サイズ超過）'
        (Get-Item -LiteralPath "$($e.Dst)\big.bin").Length | Should -Be 2MB
    }

    It 'PASS が無ければ確認を出さない' {
        Remove-Item -LiteralPath "$($e.Src)\a.txt"
        $r = Invoke-TestEngine $e (New-EngineTask $e) { param($c) $c.Copied -ge 1 }
        $r.Prompts.Count | Should -Be 0
    }
}
