#  タスクの実行制御（画面と同じプロセス内のバックグラウンドで実行）
#    別のPowerShellやコマンドプロンプトを起動しないため、タスクバーに残りません。
# ============================================================
$script:Engines    = @{}
$script:LastStates = @{}

function Test-TaskRunning([string]$id) {
    $e = $script:Engines[$id]
    return ($null -ne $e -and -not $e.Handle.IsCompleted)
}
function Get-TaskStatus([string]$id) {
    $e = $script:Engines[$id]
    if ($e) { return $e.Ctx }
    if ($script:LastStates.ContainsKey($id)) { return $script:LastStates[$id] }
    return $null
}
function Complete-TaskEngine([string]$id) {
    $e = $script:Engines[$id]
    if (-not $e -or -not $e.Handle.IsCompleted) { return }
    try { [void]$e.PS.EndInvoke($e.Handle) } catch { }
    foreach ($err in @($e.PS.Streams.Error)) { Write-AppError ("[{0}] {1}" -f $e.Name, $err) }
    $copy = @{}
    foreach ($k in @($e.Ctx.Keys)) { $copy[$k] = $e.Ctx[$k] }
    $script:LastStates[$id] = $copy
    try { $e.PS.Dispose() } catch { }
    try { $e.Runspace.Close(); $e.Runspace.Dispose() } catch { }
    $script:Engines.Remove($id)
}
function Start-TaskEngine($task) {
    if (Test-TaskRunning $task.Id) { return '既に実行中です。' }
    Complete-TaskEngine $task.Id
    if (@($task.Routes).Count -eq 0) { return 'ジョブが登録されていません。「追加」でジョブを登録して保存してください。' }
    # v11.8: パスワード未入力（設定読込直後など）のまま認証付きで接続しない
    foreach ($r in @($task.Routes)) {
        if (($r.SourceAuthEnabled -and -not $r.SourcePassword) -or ($r.DestAuthEnabled -and -not $r.DestPassword)) {
            return ('ジョブ「{0}」の認証パスワードが未入力です。ジョブを編集してパスワードを入力し、保存してください。' -f $r.Name)
        }
    }
    # v11.8: 同じコピー元・コピー先のジョブを持つタスクの同時実行を防止（二重転送の防止）
    $myPairs = @{}
    foreach ($r in @($task.Routes)) { $myPairs[(('{0}|{1}' -f ([string]$r.SourceRoot).TrimEnd('\'), ([string]$r.DestRoot).TrimEnd('\')).ToLower())] = $true }
    foreach ($o in $script:Config.Tasks) {
        if ($o.Id -eq $task.Id -or -not (Test-TaskRunning $o.Id)) { continue }
        foreach ($r in @($o.Routes)) {
            $k = ('{0}|{1}' -f ([string]$r.SourceRoot).TrimEnd('\'), ([string]$r.DestRoot).TrimEnd('\')).ToLower()
            if ($myPairs.ContainsKey($k)) { return ('実行中のタスク「{0}」に同じコピー元・コピー先のジョブがあるため開始できません。' -f $o.Name) }
        }
    }
    $ctx = [hashtable]::Synchronized(@{
        Stop = $false; State = '起動中'; Queue = 0; Copied = 0; Passed = 0; Dup = 0; Errors = 0
        LastCopied = ''; Ready = ''; Updated = (Get-Date)
    })
    try {
        $rs = [runspacefactory]::CreateRunspace()
        $rs.Open()
        $rs.SessionStateProxy.SetVariable('TaskJson', (ConvertTo-Json -InputObject $task -Depth 8))
        $rs.SessionStateProxy.SetVariable('Ctx', $ctx)
        $rs.SessionStateProxy.SetVariable('TaskDir', (Get-TaskDir $task.Id))
        $rs.SessionStateProxy.SetVariable('AppVersion', $AppVersion)
        # アプリ自身のデータ（設定・キュー・ログ）はコピー元の中にあっても転送しない
        #   （他タスクのログが同じコピー元の中にある場合も含める）
        $exclude = @($DataRoot)
        foreach ($o in @($script:Config.Tasks) + @($task)) {
            if ($o -and $o.LogEnabled -and $o.LogDir) { $exclude += [string]$o.LogDir }
        }
        $rs.SessionStateProxy.SetVariable('ExcludeDirs', [string[]]$exclude)
        $ps = [powershell]::Create()
        $ps.Runspace = $rs
        [void]$ps.AddScript($EngineScriptText)
        $handle = $ps.BeginInvoke()
    } catch {
        Write-AppError "タスク開始失敗 [$($task.Name)]: $($_.Exception.Message)"
        return "タスクを開始できませんでした: $($_.Exception.Message)"
    }
    $script:Engines[$task.Id] = @{ PS = $ps; Runspace = $rs; Handle = $handle; Ctx = $ctx; Name = $task.Name }
    $script:LastStates.Remove($task.Id)
    return $null
}
function Wait-TaskEngines([string[]]$ids, [int]$timeoutSec) {
    foreach ($id in $ids) { $e = $script:Engines[$id]; if ($e) { $e.Ctx.Stop = $true } }
    $deadline = (Get-Date).AddSeconds($timeoutSec)
    while ((Get-Date) -lt $deadline) {
        $pending = 0
        foreach ($id in $ids) { $e = $script:Engines[$id]; if ($e -and -not $e.Handle.IsCompleted) { $pending++ } }
        if ($pending -eq 0) { break }
        Start-Sleep -Milliseconds 100
        [System.Windows.Forms.Application]::DoEvents()
    }
    foreach ($id in $ids) {
        $e = $script:Engines[$id]
        if ($e -and -not $e.Handle.IsCompleted) { try { $e.PS.Stop() } catch { } }
        Complete-TaskEngine $id
    }
}
function Stop-TaskEngine([string]$id) { if ($script:Engines.ContainsKey($id)) { Wait-TaskEngines @($id) 20 } }
function Stop-AllTasks { $ids = @($script:Engines.Keys); if ($ids.Count -gt 0) { Wait-TaskEngines $ids 20 } }
function Start-AllTasks([switch]$AutoOnly) {
    $msgs = @()
    foreach ($t in $script:Config.Tasks) {
        if ($AutoOnly -and -not $t.AutoStart) { continue }
        if (Test-TaskRunning $t.Id) { continue }
        $err = Start-TaskEngine $t
        if ($err) { $msgs += ('{0}: {1}' -f $t.Name, $err) }
    }
    return $msgs
}

# ============================================================
