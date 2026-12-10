BeforeAll {
    $Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)

    # NativeTypes.ps1 はコンソール窓を隠す処理も含むため、型定義（Add-Type）だけを実行する
    $nativeAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $Root 'Domain\NativeTypes.ps1'), [ref]$null, [ref]$null)
    . ([scriptblock]::Create($nativeAst.EndBlock.Statements[0].Extent.Text))

    . (Join-Path $Root 'Domain\CommonFunctions.ps1')
    . (Join-Path $Root 'Domain\TransferEngine.ps1')

    function New-TestFile([string]$path, [string]$text) {
        $dir = Split-Path -Parent $path
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        Set-Content -LiteralPath $path -Value $text -Encoding UTF8
        # 書き込み直後は送信を待つ仕様のため、更新日時を過去にする
        (Get-Item -LiteralPath $path).LastWriteTime = (Get-Date).AddMinutes(-5)
    }

    # エンジンを Runspace で起動し、条件を満たすか時間切れになったら停止して結果を返す
    function Invoke-Engine($task, [string[]]$excludeDirs, [string]$taskDir, [scriptblock]$until, [int]$timeoutSec = 20) {
        $ctx = [hashtable]::Synchronized(@{ Stop = $false; State = ''; Queue = 0; Copied = 0; Passed = 0; Dup = 0; Errors = 0; LastCopied = ''; Ready = ''; Updated = (Get-Date) })
        $rs = [runspacefactory]::CreateRunspace(); $rs.Open()
        $rs.SessionStateProxy.SetVariable('TaskJson', (ConvertTo-Json -InputObject $task -Depth 8))
        $rs.SessionStateProxy.SetVariable('Ctx', $ctx)
        $rs.SessionStateProxy.SetVariable('TaskDir', $taskDir)
        $rs.SessionStateProxy.SetVariable('ExcludeDirs', $excludeDirs)
        $rs.SessionStateProxy.SetVariable('AppVersion', '99.9-test')
        $ps = [powershell]::Create(); $ps.Runspace = $rs
        [void]$ps.AddScript($EngineScriptText)
        $h = $ps.BeginInvoke()
        $deadline = (Get-Date).AddSeconds($timeoutSec)
        while ((Get-Date) -lt $deadline -and -not $h.IsCompleted) {
            if (& $until $ctx) { break }
            Start-Sleep -Milliseconds 200
        }
        Start-Sleep -Milliseconds 800     # 判定済みの後続処理を待つ
        $ctx.Stop = $true
        $null = $h.AsyncWaitHandle.WaitOne(15000)
        $errors = @($ps.Streams.Error | ForEach-Object { [string]$_ })
        try { [void]$ps.EndInvoke($h) } catch { $errors += $_.Exception.Message }
        $ps.Dispose(); $rs.Close(); $rs.Dispose()
        return @{ Ctx = $ctx; Errors = $errors }
    }

    function New-Task([string]$src, [string]$dst, [string]$logDir, [hashtable]$extra = @{}) {
        $t = New-TaskBase $src $dst $logDir
        foreach ($k in $extra.Keys) { $t[$k] = $extra[$k] }
        $t
    }
    function New-TaskBase([string]$src, [string]$dst, [string]$logDir) {
        @{
            Id = 't1'; Name = 'テスト'; AutoStart = $false
            Routes = @(@{ Id = 'r1'; Name = 'ジョブ1'; SourceRoot = $src; SourceAuthEnabled = $false; SourceUser = ''; SourcePassword = ''
                          DestRoot = $dst; DestAuthEnabled = $false; DestUser = ''; DestPassword = '' })
            RealtimeEnabled = $false; ScanIntervalMinutes = 10; ScheduleEnabled = $false; ScheduleStart = '08:00'; ScheduleEnd = '20:00'
            LogEnabled = $true; LogDir = $logDir; LogMaxSizeMB = 10; MaxFileSizeMB = 5; MaxQueue = 100; MinSendIntervalSec = 0
            RetryIntervalSec = 60; LockedRetryIntervalSec = 30; DupSkipEnabled = $false; DupMatchMode = 'NameSizeTime'; DupIndexRefreshMinutes = 60
        }
    }
}

Describe 'Test-PathUnder' {
    It '同じパスと配下を対象と判定する' {
        Test-PathUnder 'C:\a\b' @('C:\a\b') | Should -BeTrue
        Test-PathUnder 'C:\A\B\c.txt' @('c:\a\b\') | Should -BeTrue
    }
    It '名前の前方一致だけのフォルダーは対象外' {
        Test-PathUnder 'C:\a\bc\x.txt' @('C:\a\b') | Should -BeFalse
    }
    It '空の入力は対象外' {
        Test-PathUnder '' @('C:\a') | Should -BeFalse
        Test-PathUnder 'C:\a' @('', $null) | Should -BeFalse
    }
}

Describe '転送エンジン（実ファイル）' {
    BeforeEach {
        $base = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $src = Join-Path $base 'src'; $dst = Join-Path $base 'dst'
        $appData = Join-Path $src 'App\Data'                 # アプリがコピー元の中に置かれている状況を再現
        $logDir = Join-Path $appData 'Default\Logs'
        $taskDir = Join-Path $appData 'Default\Tasks\t1'
        foreach ($d in @($src, $dst, $logDir, $taskDir)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    }

    It 'ファイルをコピーし、アプリ自身のログ・キュー・設定は転送しない' {
        New-TestFile (Join-Path $src 'a.txt') 'A'
        New-TestFile (Join-Path $src 'sub\b.txt') 'B'
        New-TestFile (Join-Path $appData 'Default\config.json') '{}'
        New-TestFile (Join-Path $logDir 'old.log') 'log'

        $r = Invoke-Engine (New-Task $src $dst $logDir) @($appData, $logDir) $taskDir { param($c) $c.Copied -ge 2 }

        $r.Errors | Should -BeNullOrEmpty
        $r.Ctx.Copied | Should -Be 2
        $r.Ctx.State | Should -Be '停止'
        (Get-Content -LiteralPath (Join-Path $dst 'a.txt') -Raw).Trim() | Should -Be 'A'
        (Get-Content -LiteralPath (Join-Path $dst 'sub\b.txt') -Raw).Trim() | Should -Be 'B'
        Test-Path -LiteralPath (Join-Path $dst 'App') | Should -BeFalse
        @(Get-ChildItem -LiteralPath $dst -Recurse -Filter '*.csa_tmp').Count | Should -Be 0
        # ログのバージョンは画面側から渡された値を使う（固定値にしない）
        $log = Get-Content -LiteralPath (Get-ChildItem -LiteralPath $logDir -Filter 'Cloudsync_Agent_*.log')[0].FullName -Raw -Encoding UTF8
        $log | Should -Match '===== タスク開始: テスト \(ジョブ 1 件\) v99\.9-test ====='
    }

    It '前回キューに残ったアプリ自身のファイルは復元しない' {
        New-TestFile (Join-Path $src 'a.txt') 'A'
        New-TestFile (Join-Path $logDir 'Cloudsync_Agent_テスト.log') 'log'
        $queue = @(
            [pscustomobject]@{ RouteId = 'r1'; Rel = 'App\Data\Default\Logs\Cloudsync_Agent_テスト.log'; Attempts = 0 },
            [pscustomobject]@{ RouteId = 'r1'; Rel = 'a.txt'; Attempts = 0 })
        ConvertTo-Json -InputObject $queue | Set-Content -LiteralPath (Join-Path $taskDir 'queue.json') -Encoding UTF8

        $r = Invoke-Engine (New-Task $src $dst $logDir) @($appData, $logDir) $taskDir { param($c) $c.Copied -ge 1 }

        $r.Ctx.Copied | Should -Be 1
        Test-Path -LiteralPath (Join-Path $dst 'App') | Should -BeFalse
    }

    It 'サイズ上限を超えるファイルは PASS として数える' {
        $big = Join-Path $src 'big.bin'
        [System.IO.File]::WriteAllBytes($big, (New-Object byte[] (6MB)))
        (Get-Item -LiteralPath $big).LastWriteTime = (Get-Date).AddMinutes(-5)
        New-TestFile (Join-Path $src 'a.txt') 'A'

        $r = Invoke-Engine (New-Task $src $dst $logDir) @($appData) $taskDir { param($c) $c.Copied -ge 1 -and $c.Passed -ge 1 }

        $r.Ctx.Passed | Should -Be 1
        $r.Ctx.Copied | Should -Be 1
        Test-Path -LiteralPath (Join-Path $dst 'big.bin') | Should -BeFalse
    }

    It '読み取り権限のないファイルがあってもタスクを止めずに他のファイルを送る' {
        $denied = Join-Path $src 'denied.txt'
        New-TestFile $denied 'X'
        New-TestFile (Join-Path $src 'z.txt') 'Z'
        $me = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
        & icacls.exe $denied /deny "${me}:(R)" | Out-Null
        try {
            $r = Invoke-Engine (New-Task $src $dst $logDir) @($appData) $taskDir { param($c) $c.Copied -ge 1 -and $c.Errors -ge 1 }
        } finally {
            & icacls.exe $denied /remove:d $me | Out-Null
        }
        $r.Ctx.State | Should -Be '停止'          # 異常終了していない
        $r.Ctx.Copied | Should -Be 1
        $r.Ctx.Errors | Should -BeGreaterOrEqual 1
        Test-Path -LiteralPath (Join-Path $dst 'z.txt') | Should -BeTrue
    }

    Context 'コピー先フォルダー内の最大件数' {
        BeforeEach {
            function Get-LogText { Get-Content -LiteralPath (Get-ChildItem -LiteralPath $logDir -Filter '*.log')[0].FullName -Raw -Encoding UTF8 }
        }

        It '上限に達したフォルダーへは送らず PASS としてログに残す' {
            1..3 | ForEach-Object { New-TestFile (Join-Path $dst "e$_.txt") 'E' }
            New-TestFile (Join-Path $src 'a.txt') 'A'

            $r = Invoke-Engine (New-Task $src $dst $logDir @{ DestFolderMaxEntries = 3 }) @($appData) $taskDir { param($c) $c.Passed -ge 1 }

            $r.Ctx.Passed | Should -Be 1
            $r.Ctx.Copied | Should -Be 0
            Test-Path -LiteralPath (Join-Path $dst 'a.txt') | Should -BeFalse
            Get-LogText | Should -Match '\[PASS\] .*上限\(3 件\).*a\.txt'
        }

        It '送信で増えた件数も数え、上限を超える分だけ PASS にする' {
            1..5 | ForEach-Object { New-TestFile (Join-Path $src "f$_.txt") 'F' }

            $r = Invoke-Engine (New-Task $src $dst $logDir @{ DestFolderMaxEntries = 3 }) @($appData) $taskDir { param($c) ($c.Copied + $c.Passed) -ge 5 }

            $r.Ctx.Copied | Should -Be 3
            $r.Ctx.Passed | Should -Be 2
            @(Get-ChildItem -LiteralPath $dst).Count | Should -Be 3
        }

        It 'サブフォルダーは別に数え、新しいフォルダーの作成も 1 件として数える' {
            New-Item -ItemType Directory -Path (Join-Path $dst 'sub') | Out-Null
            1..2 | ForEach-Object { New-TestFile (Join-Path $dst "e$_.txt") 'E' }      # ルート: sub + 2 = 3 件（上限）
            New-TestFile (Join-Path $src 'sub\x.txt') 'X'                               # sub は 0 件 → 送れる
            New-TestFile (Join-Path $src 'new\y.txt') 'Y'                               # new をルートに作る必要 → PASS

            $r = Invoke-Engine (New-Task $src $dst $logDir @{ DestFolderMaxEntries = 3 }) @($appData) $taskDir { param($c) $c.Copied -ge 1 -and $c.Passed -ge 1 }

            $r.Ctx.Copied | Should -Be 1
            $r.Ctx.Passed | Should -Be 1
            Test-Path -LiteralPath (Join-Path $dst 'sub\x.txt') | Should -BeTrue
            Test-Path -LiteralPath (Join-Path $dst 'new') | Should -BeFalse
        }

        It '上限ちょうどのフォルダーでも既存ファイルの上書きは送る（上書き有効時。一時ファイルで上限を超えない）' {
            New-TestFile (Join-Path $dst 'a.txt') 'OLD'
            1..2 | ForEach-Object { New-TestFile (Join-Path $dst "e$_.txt") 'E' }
            New-TestFile (Join-Path $src 'a.txt') 'NEW-CONTENT'
            (Get-Item -LiteralPath (Join-Path $src 'a.txt')).LastWriteTime = (Get-Date).AddMinutes(-1)

            $r = Invoke-Engine (New-Task $src $dst $logDir @{ DestFolderMaxEntries = 3; OverwriteNewerEnabled = $true }) @($appData) $taskDir { param($c) $c.Copied -ge 1 }

            $r.Ctx.Copied | Should -Be 1
            $r.Ctx.Passed | Should -Be 0
            (Get-Content -LiteralPath (Join-Path $dst 'a.txt') -Raw).Trim() | Should -Be 'NEW-CONTENT'
            @(Get-ChildItem -LiteralPath $dst).Count | Should -Be 3
        }

        It '0 は無制限' {
            1..3 | ForEach-Object { New-TestFile (Join-Path $dst "e$_.txt") 'E' }
            New-TestFile (Join-Path $src 'a.txt') 'A'

            $r = Invoke-Engine (New-Task $src $dst $logDir @{ DestFolderMaxEntries = 0 }) @($appData) $taskDir { param($c) $c.Copied -ge 1 }

            $r.Ctx.Copied | Should -Be 1
            $r.Ctx.Passed | Should -Be 0
        }

        It '設定が無い旧設定では 3000 件を上限にする' {
            $t = New-Task $src $dst $logDir
            $t.Remove('DestFolderMaxEntries')
            New-TestFile (Join-Path $src 'a.txt') 'A'

            $r = Invoke-Engine $t @($appData) $taskDir { param($c) $c.Copied -ge 1 }

            $r.Ctx.Copied | Should -Be 1
            Get-LogText | Should -Match 'コピー先フォルダー内の最大件数=3000件'
        }
    }

    It 'コピー先に同じファイルがあれば送信しない' {
        New-TestFile (Join-Path $src 'a.txt') 'A'
        Copy-Item -LiteralPath (Join-Path $src 'a.txt') -Destination (Join-Path $dst 'a.txt')
        (Get-Item -LiteralPath (Join-Path $dst 'a.txt')).LastWriteTime = (Get-Item -LiteralPath (Join-Path $src 'a.txt')).LastWriteTime
        New-TestFile (Join-Path $src 'b.txt') 'B'

        $r = Invoke-Engine (New-Task $src $dst $logDir) @($appData) $taskDir { param($c) $c.Copied -ge 1 }

        $r.Ctx.Copied | Should -Be 1
    }
}
