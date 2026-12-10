BeforeAll {
    . (Join-Path (Split-Path -Parent $PSScriptRoot) 'TestHelpers\EngineHarness.ps1')
}

Describe '転送エンジンの実行時の動作' {
    BeforeEach { $e = New-EngineEnv }

    It 'リアルタイム監視：起動後に作られたファイルを送る' {
        $task = New-EngineTask $e @{ RealtimeEnabled = $true }
        $during = {
            param($c)
            $deadline = (Get-Date).AddSeconds(10)
            while ((Get-Date) -lt $deadline -and $c.State -notlike '稼働中*') { Start-Sleep -Milliseconds 200 }
            Start-Sleep -Milliseconds 500
            [System.IO.File]::WriteAllText("$($e.Src)\live.txt", 'LIVE')
        }
        $r = Invoke-TestEngine $e $task { param($c) $c.Copied -ge 1 } -timeoutSec 25 -during $during
        $r.Ctx.Copied | Should -Be 1
        Get-TestFile "$($e.Dst)\live.txt" | Should -Be 'LIVE'
        $r.Log | Should -Match 'リアルタイム監視を開始'
    }

    It '稼働時間外は送信せず「時間外（待機）」になる' {
        Set-TestFile "$($e.Src)\a.txt" 'A'
        $now = Get-Date
        $task = New-EngineTask $e @{ ScheduleEnabled = $true; ScheduleStart = $now.AddHours(2).ToString('HH:mm'); ScheduleEnd = $now.AddHours(3).ToString('HH:mm') }
        $r = Invoke-TestEngine $e $task { param($c) $c.State -eq '時間外（待機）' } -timeoutSec 10
        $r.Ctx.Copied | Should -Be 0
        Test-Path -LiteralPath "$($e.Dst)\a.txt" | Should -BeFalse
        $r.Log | Should -Match '稼働時間=\d\d:\d\d-\d\d:\d\d'
    }

    It '日をまたぐ稼働時間（開始＞終了）で現在が範囲内なら送信する' {
        Set-TestFile "$($e.Src)\a.txt" 'A'
        $now = Get-Date
        $task = New-EngineTask $e @{ ScheduleEnabled = $true; ScheduleStart = $now.AddHours(-1).ToString('HH:mm'); ScheduleEnd = $now.AddHours(-2).ToString('HH:mm') }
        $r = Invoke-TestEngine $e $task { param($c) $c.Copied -ge 1 }
        $r.Ctx.Copied | Should -Be 1
    }

    It 'キュー上限：キューを上限以下に保ち、空いたら続きから再開してすべて送る' {
        1..8 | ForEach-Object { Set-TestFile "$($e.Src)\f$_.txt" "F$_" }
        $obs = @{ Max = 0 }
        $r = Invoke-TestEngine $e (New-EngineTask $e @{ MaxQueue = 2 }) { param($c) if ($c.Queue -gt $obs.Max) { $obs.Max = $c.Queue }; $c.Copied -ge 8 } -timeoutSec 30
        $r.Ctx.Copied | Should -Be 8
        $obs.Max | Should -BeLessOrEqual 2
        @(Get-ChildItem -LiteralPath $e.Dst).Count | Should -Be 8
    }

    It '使用中のファイルは RETRY を記録して待ち、解放後に送る' {
        Set-TestFile "$($e.Src)\locked.txt" 'L'
        $fs = [System.IO.File]::Open("$($e.Src)\locked.txt", 'Open', 'ReadWrite', 'None')
        try {
            $during = { param($c) Start-Sleep -Seconds 3; $fs.Dispose() }
            $r = Invoke-TestEngine $e (New-EngineTask $e @{ LockedRetryIntervalSec = 1 }) { param($c) $c.Copied -ge 1 } -timeoutSec 20 -during $during
        } finally { $fs.Dispose() }
        $r.Ctx.Copied | Should -Be 1
        $r.Log | Should -Match '\[RETRY\] \[ジョブ1\] 使用中のため 1 秒後に再試行: locked\.txt'
    }

    It 'ログが分割サイズを超えたら日時付きファイルへ分割する' {
        $logFile = "$($e.Log)\Cloudsync_Agent_テスト.log"
        [System.IO.File]::WriteAllBytes($logFile, (New-Object byte[] (1MB + 10)))
        Set-TestFile "$($e.Src)\a.txt" 'A'
        $r = Invoke-TestEngine $e (New-EngineTask $e @{ LogMaxSizeMB = 1 }) { param($c) $c.Copied -ge 1 }
        $archives = @(Get-ChildItem -LiteralPath $e.Log -Filter 'Cloudsync_Agent_テスト_*.log')
        $archives.Count | Should -Be 1
        $archives[0].Name | Should -Match '^Cloudsync_Agent_テスト_\d{8}_\d{6}\.log$'
        (Get-Item -LiteralPath $logFile).Length | Should -BeLessThan 1MB
    }

    It 'コピー元フォルダーが無い場合は待機し、異常終了しない' {
        $task = New-EngineTask $e
        $task.Routes[0].SourceRoot = "$($e.Base)\missing"
        $r = Invoke-TestEngine $e $task { param($c) $c.State -eq 'フォルダー待機中' } -timeoutSec 10
        $r.Ctx.State | Should -Be '停止'
        $r.Log | Should -Match 'コピー元またはコピー先にアクセスできません'
    }
}
