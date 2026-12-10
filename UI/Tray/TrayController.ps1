#  タスクトレイ
# ============================================================
$TrayIcon = New-Object System.Windows.Forms.NotifyIcon
$TrayIcon.Icon = $Icons.Stop; $TrayIcon.Text = $AppName; $TrayIcon.Visible = $true
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$menu.Font = $UiFont
$miOpen     = $menu.Items.Add('設定画面を開く')
$miOpen.Font = $BoldFont
$miManager  = $menu.Items.Add('タスク管理を開く')
[void]$menu.Items.Add('-')
$miStartAll = $menu.Items.Add('すべてのタスクを開始')
$miStopAll  = $menu.Items.Add('すべてのタスクを停止')
$miLogs     = $menu.Items.Add('ログを開く（編集中のタスク）')
[void]$menu.Items.Add('-')
$miExit     = $menu.Items.Add('終了（すべてのタスクを停止）')
$TrayIcon.ContextMenuStrip = $menu

$script:ReallyExit = $false
$script:HintShown  = $false
function Set-TrayText([string]$s) { if ($s.Length -gt 63) { $s = $s.Substring(0, 62) + '…' }; if ($TrayIcon.Text -ne $s) { $TrayIcon.Text = $s } }
function Update-Tray {
    $total = $script:Config.Tasks.Count
    $run = 0; $err = $false
    foreach ($t in $script:Config.Tasks) {
        if (Test-TaskRunning $t.Id) { $run++ }
        elseif ($script:LastStates.ContainsKey($t.Id) -and ($ErrorStates -contains $script:LastStates[$t.Id].State)) { $err = $true }
    }
    $icon = $(if ($run -gt 0) { $Icons.Run } elseif ($err) { $Icons.Err } else { $Icons.Stop })
    if ($TrayIcon.Icon -ne $icon) { $TrayIcon.Icon = $icon }
    $title = $(if ($InstanceName -eq 'Default') { $AppName } else { '{0} [{1}]' -f $AppName, $InstanceName })
    Set-TrayText ("{0}`n実行中 {1} / {2} タスク" -f $title, $run, $total)
}
function Show-MainForm {
    if (-not $form.Visible) { $form.Show() }
    if ($form.WindowState -eq 'Minimized') { $form.WindowState = 'Normal' }
    $form.Activate(); $form.BringToFront()
}
function Hide-MainForm {
    Save-WindowSize
    $form.Hide()
    if (-not $script:HintShown) {
        $script:HintShown = $true
        $TrayIcon.ShowBalloonTip(3000, $AppName, 'タスクトレイで動作を続けています。アイコンをダブルクリックすると設定画面を開きます。', 'Info')
    }
}
function Exit-App {
    $running = @($script:Config.Tasks | Where-Object { Test-TaskRunning $_.Id })
    if ($running.Count -gt 0) {
        $ans = [System.Windows.Forms.MessageBox]::Show(("実行中のタスクが {0} 件あります。`nすべて停止して終了しますか？" -f $running.Count), $AppName, 'YesNo', 'Question')
        if ($ans -ne 'Yes') { return }
    }
    $script:ReallyExit = $true
    $timer.Stop(); $showTimer.Stop()
    $form.Cursor = 'WaitCursor'
    Stop-AllTasks
    Save-WindowSize
    $TrayIcon.Visible = $false; $TrayIcon.Dispose()
    $mgr.Close()
    $form.Close()
    $AppCtx.ExitThread()
}
function Open-Logs { if ($script:CurrentTask) { Open-TaskLogs $script:CurrentTask } }
function Invoke-Start {
    if ($script:Dirty) {
        [System.Windows.Forms.MessageBox]::Show($form, '保存していない変更があります。「保存」を押してから開始してください。', '開始', 'OK', 'Information') | Out-Null
        return
    }
    $err = Start-TaskEngine $script:CurrentTask
    if ($err) { [System.Windows.Forms.MessageBox]::Show($form, $err, '開始', 'OK', 'Warning') | Out-Null }
    Update-MainStatus; Update-Tray
}
function Invoke-Stop {
    $form.Cursor = 'WaitCursor'; Stop-TaskEngine $script:CurrentTask.Id; $form.Cursor = 'Default'
    Update-MainStatus; Update-Tray
}
function Invoke-StartAll {
    $msgs = @(Start-AllTasks)
    if ($msgs.Count -gt 0) { [System.Windows.Forms.MessageBox]::Show(("開始できなかったタスクがあります。`n{0}" -f ($msgs -join "`n")), $AppName, 'OK', 'Warning') | Out-Null }
    Update-MainStatus; Update-Tray
}
function Invoke-StopAll { Stop-AllTasks; Update-MainStatus; Update-Tray }

$btnStart.Add_Click({ Invoke-Start })
$btnStop.Add_Click({ Invoke-Stop })
$btnLogs.Add_Click({ Open-Logs })
$btnClose.Add_Click({ Hide-MainForm })
$miOpen.Add_Click({ Show-MainForm })
$miManager.Add_Click({ Show-Manager })
$miStartAll.Add_Click({ Invoke-StartAll })
$miStopAll.Add_Click({ Invoke-StopAll })
$miLogs.Add_Click({ Open-Logs })
$miExit.Add_Click({ Exit-App })
$TrayIcon.Add_MouseDoubleClick({ Show-MainForm })

$script:AutoInit = $true
$chkAuto.Add_CheckedChanged({
    if ($script:AutoInit) { return }
    $form.Cursor = 'WaitCursor'
    if ($chkAuto.Checked) { $msg = Register-AutoStart } else { Unregister-AutoStart; $msg = $null }
    $form.Cursor = 'Default'
    if ($msg) { [System.Windows.Forms.MessageBox]::Show($form, $msg, '自動起動', 'OK', 'Information') | Out-Null }
    $script:AutoInit = $true; $chkAuto.Checked = Test-AutoStart; $script:AutoInit = $false
})

# ×ボタン・最小化 → タスクトレイへ（タスクの処理は継続）
$form.Add_FormClosing({
    param($s, $e)
    if ($script:ReallyExit) { return }
    if ($e.CloseReason -eq 'UserClosing') { $e.Cancel = $true; Hide-MainForm; return }
    # Windows のサインアウト・シャットダウン時は停止要求だけ出して終了
    foreach ($id in @($script:Engines.Keys)) { $script:Engines[$id].Ctx.Stop = $true }
})
$form.Add_Resize({ if ($form.WindowState -eq 'Minimized') { $form.WindowState = 'Normal'; Hide-MainForm } })
$form.Add_ResizeBegin({ $form.SuspendLayout() })
$form.Add_ResizeEnd({ $form.ResumeLayout($true) })

# ---------- 定期更新 ----------
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 1000
$timer.Add_Tick({
    foreach ($id in @($script:Engines.Keys)) {
        $e = $script:Engines[$id]
        if (-not $e -or -not $e.Handle.IsCompleted) { continue }
        $userStop = [bool]$e.Ctx.Stop
        $name = $e.Name
        Complete-TaskEngine $id
        $st = $script:LastStates[$id]
        if (-not $userStop -and $st -and ($ErrorStates -contains $st.State)) {
            $TrayIcon.ShowBalloonTip(5000, $AppName, ('タスク「{0}」が停止しました（{1}）。ログを確認してください。' -f $name, $st.State), 'Warning')
        }
    }
    # 画面が非表示の間は表示の更新を省略（負荷軽減）
    if ($form.Visible) { Update-MainStatus }
    if ($mgr.Visible) { Refresh-TaskList }
    Update-Tray
    # ジョブ完了時の再送の確認（ダイアログ表示中は次の確認を出さない）
    Show-PendingResendPrompts
})
# 二重起動時の「画面を前面へ」要求を受け取る
$showTimer = New-Object System.Windows.Forms.Timer
$showTimer.Interval = 500
$showTimer.Add_Tick({ if ($ShowEvent.WaitOne(0)) { Show-MainForm; Update-MainStatus } })

# ============================================================
