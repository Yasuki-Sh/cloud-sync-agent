# 転送エンジンを実ファイルで動かすテスト用の共通処理（BeforeAll でドットソースする）
#（Pester 内では $PSCommandPath が呼び出し元になるため、このファイル自身のパスを使う）
$HarnessRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path))
if (-not (Test-Path -LiteralPath (Join-Path $HarnessRoot 'Domain\TransferEngine.ps1'))) { throw "アプリのフォルダーが見つかりません: $HarnessRoot" }

# NativeTypes.ps1 はコンソール窓を隠す処理も含むため、型定義（Add-Type）だけを実行する
$nativeAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $HarnessRoot 'Domain\NativeTypes.ps1'), [ref]$null, [ref]$null)
. ([scriptblock]::Create($nativeAst.EndBlock.Statements[0].Extent.Text))
. (Join-Path $HarnessRoot 'Domain\CommonFunctions.ps1')
. (Join-Path $HarnessRoot 'Domain\TransferEngine.ps1')

# テスト用フォルダー一式（src / dst / log / task）を作る
function New-EngineEnv {
    $base = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
    $e = @{ Base = $base; Src = (Join-Path $base 'src'); Dst = (Join-Path $base 'dst'); Log = (Join-Path $base 'log'); TaskDir = (Join-Path $base 'task') }
    foreach ($d in @($e.Src, $e.Dst, $e.Log, $e.TaskDir)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    $e
}
# ファイルを書き、更新日時を設定する（既定は 5 分前。書き込み直後は送信を待つ仕様のため）
function Set-TestFile([string]$path, [string]$text, [datetime]$time = (Get-Date).AddMinutes(-5)) {
    $dir = Split-Path -Parent $path
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [System.IO.File]::WriteAllText($path, $text)
    [System.IO.File]::SetLastWriteTime($path, $time)
}
function Get-TestFile([string]$path) { [System.IO.File]::ReadAllText($path) }

function New-EngineTask($env, [hashtable]$extra = @{}) {
    $t = @{
        Id = 't1'; Name = 'テスト'; AutoStart = $false
        Routes = @(@{ Id = 'r1'; Name = 'ジョブ1'; SourceRoot = $env.Src; SourceAuthEnabled = $false; SourceUser = ''; SourcePassword = ''
                      DestRoot = $env.Dst; DestAuthEnabled = $false; DestUser = ''; DestPassword = '' })
        RealtimeEnabled = $false; ScanIntervalMinutes = 10; ScheduleEnabled = $false; ScheduleStart = '08:00'; ScheduleEnd = '20:00'
        LogEnabled = $true; LogDir = $env.Log; LogMaxSizeMB = 10; MaxFileSizeMB = 5; MaxQueue = 100; MinSendIntervalSec = 0
        RetryIntervalSec = 60; LockedRetryIntervalSec = 30; DupSkipEnabled = $false; DupMatchMode = 'NameSizeTime'; DupIndexRefreshMinutes = 60
        DestFolderMaxEntries = 3000; OverwriteNewerEnabled = $false
    }
    foreach ($k in $extra.Keys) { $t[$k] = $extra[$k] }
    $t
}

# エンジンを Runspace で起動する。$during は起動後に実行する処理（監視テスト等）、
# $until が真になるか時間切れで停止し、状態（Ctx）とエラーを返す。
# $answer を指定すると、再送の確認（Ctx.Prompt）に画面の代わりに答える（'Split' / 'Resend' / 'Skip'、
# または確認の回数ごとの配列）。出された確認は Prompts に入る
function Invoke-TestEngine($env, $task, [scriptblock]$until, [int]$timeoutSec = 15, [scriptblock]$during = $null, [int]$settleMs = 800, [string[]]$answer = @()) {
    $ctx = [hashtable]::Synchronized(@{ Stop = $false; State = ''; Queue = 0; Copied = 0; Passed = 0; Dup = 0; Errors = 0; LastCopied = ''; Ready = ''; Updated = (Get-Date) })
    $rs = [runspacefactory]::CreateRunspace(); $rs.Open()
    $rs.SessionStateProxy.SetVariable('TaskJson', (ConvertTo-Json -InputObject $task -Depth 8))
    $rs.SessionStateProxy.SetVariable('Ctx', $ctx)
    $rs.SessionStateProxy.SetVariable('TaskDir', $env.TaskDir)
    $rs.SessionStateProxy.SetVariable('ExcludeDirs', [string[]]@())
    $rs.SessionStateProxy.SetVariable('AppVersion', 'test')
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript($EngineScriptText)
    $h = $ps.BeginInvoke()
    if ($during) { & $during $ctx }
    $deadline = (Get-Date).AddSeconds($timeoutSec)
    $prompts = New-Object System.Collections.ArrayList
    $answerPrompt = {
        $p = $ctx.Prompt
        if ($p -and -not (@($prompts | Where-Object { $_.Id -eq $p.Id }).Count)) {
            [void]$prompts.Add($p)
            if ($answer.Count -gt 0) { $ctx.PromptAnswer = @{ Id = $p.Id; Choice = $answer[[Math]::Min($prompts.Count, $answer.Count) - 1] } }
        }
    }
    while ((Get-Date) -lt $deadline -and -not $h.IsCompleted) {
        . $answerPrompt
        if (& $until $ctx) { break }
        Start-Sleep -Milliseconds 200
    }
    $settleEnd = (Get-Date).AddMilliseconds($settleMs)
    while ((Get-Date) -lt $settleEnd) { . $answerPrompt; Start-Sleep -Milliseconds 100 }
    $ctx.Stop = $true
    $null = $h.AsyncWaitHandle.WaitOne(15000)
    $errors = @($ps.Streams.Error | ForEach-Object { [string]$_ })
    try { [void]$ps.EndInvoke($h) } catch { $errors += $_.Exception.Message }
    $ps.Dispose(); $rs.Close(); $rs.Dispose()
    return @{ Ctx = $ctx; Errors = $errors; Log = (Get-EngineLog $env); Prompts = @($prompts) }
}
function Get-EngineLog($env) {
    $f = Get-ChildItem -LiteralPath $env.Log -Filter 'Cloudsync_Agent_*.log' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($f) { return [System.IO.File]::ReadAllText($f.FullName) }
    return ''
}
