#  タスク管理画面（複数タスクを個別に開始・停止。件数はタスクごと）
# ============================================================
$mgr = New-Object System.Windows.Forms.Form
$mgr.Text = '{0} タスク管理 [{1}]' -f $AppName, $InstanceName
$mgr.Font = $UiFont; $mgr.Icon = $Icons.Run; $mgr.AutoScaleMode = 'None'
$mgr.StartPosition = 'CenterScreen'
$mgr.Size = New-Object System.Drawing.Size(($Em * 68), ($Em * 26))
$mgr.MinimumSize = New-Object System.Drawing.Size(($Em * 40), ($Em * 16))
$lvTasks = New-ListView
$lvTasks.Dock = 'Fill'
foreach ($col in @(@('タスク名', 10), @('自動開始', 4), @('ジョブ', 3), @('状態', 8), @('接続', 3), @('キュー', 4), @('送信', 4), @('PASS', 4), @('重複', 4), @('エラー', 4), @('最終送信', 16))) {
    [void]$lvTasks.Columns.Add($col[0], $Em * $col[1])
}
$mgrNote = New-Label 'タスクごとに独立して動作し、件数もタスクごとに表示します（同じタスク内のジョブは合計されます）。'
$mgrNote.Dock = 'Top'; $mgrNote.Padding = New-Object System.Windows.Forms.Padding(6, 6, 6, 4); $mgrNote.ForeColor = $Gray
$mgrBar = New-Object System.Windows.Forms.FlowLayoutPanel
$mgrBar.Dock = 'Bottom'; $mgrBar.AutoSize = $true; $mgrBar.AutoSizeMode = 'GrowAndShrink'; $mgrBar.WrapContents = $true
$mgrBar.Padding = New-Object System.Windows.Forms.Padding(4)
$btnMStart = New-Button '開始'; $btnMStop = New-Button '停止'
$btnMStartAll = New-Button 'すべて開始'; $btnMStopAll = New-Button 'すべて停止'
$btnMAdd = New-Button 'タスク追加'; $btnMEdit = New-Button '設定を編集'; $btnMLogs = New-Button 'ログを開く'
$btnMInstance = New-Button '別インスタンスを起動'; $btnMClose = New-Button '閉じる'
$mgrBar.Controls.AddRange(@($btnMStart, $btnMStop, $btnMStartAll, $btnMStopAll, $btnMAdd, $btnMEdit, $btnMLogs, $btnMInstance, $btnMClose))
$mgr.Controls.Add($lvTasks)
$mgr.Controls.Add($mgrNote)
$mgr.Controls.Add($mgrBar)
$mgr.CancelButton = $btnMClose

$script:TaskListIds = ''
function Get-MgrSelectedTask {
    if ($lvTasks.SelectedItems.Count -eq 0) {
        [System.Windows.Forms.MessageBox]::Show($mgr, 'タスクを一覧から選択してください。', 'タスク管理', 'OK', 'Information') | Out-Null
        return $null
    }
    return Find-Task ([string]$lvTasks.SelectedItems[0].Tag)
}
function Refresh-TaskList {
    $ids = (@($script:Config.Tasks | ForEach-Object { $_.Id }) -join ',')
    if ($ids -ne $script:TaskListIds) {
        $sel = $(if ($lvTasks.SelectedItems.Count -gt 0) { [string]$lvTasks.SelectedItems[0].Tag } else { '' })
        $lvTasks.BeginUpdate()
        $lvTasks.Items.Clear()
        foreach ($t in $script:Config.Tasks) {
            $it = New-Object System.Windows.Forms.ListViewItem([string]$t.Name)
            for ($c = 1; $c -lt $lvTasks.Columns.Count; $c++) { [void]$it.SubItems.Add('') }
            $it.Tag = [string]$t.Id
            [void]$lvTasks.Items.Add($it)
            if ($sel -and $t.Id -eq $sel) { $it.Selected = $true }
        }
        $lvTasks.EndUpdate()
        $script:TaskListIds = $ids
    }
    for ($i = 0; $i -lt $script:Config.Tasks.Count -and $i -lt $lvTasks.Items.Count; $i++) {
        $t = $script:Config.Tasks[$i]
        $st = Get-TaskStatus $t.Id
        $running = Test-TaskRunning $t.Id
        $state = $(if ($running) { [string]$st.State } elseif ($st -and ($ErrorStates -contains $st.State)) { [string]$st.State } else { '停止' })
        $vals = @(
            [string]$t.Name,
            $(if ($t.AutoStart) { '○' } else { '' }),
            [string]@($t.Routes).Count,
            $state,
            $(if ($running) { [string]$st.Ready } else { '-' }),
            $(if ($st) { [string]$st.Queue } else { '-' }),
            $(if ($st) { [string]$st.Copied } else { '-' }),
            $(if ($st) { [string]$st.Passed } else { '-' }),
            $(if ($st) { [string]$st.Dup } else { '-' }),
            $(if ($st) { [string]$st.Errors } else { '-' }),
            $(if ($st) { [string]$st.LastCopied } else { '' })
        )
        $it = $lvTasks.Items[$i]
        for ($c = 0; $c -lt $vals.Count; $c++) {
            if ($it.SubItems[$c].Text -ne $vals[$c]) { $it.SubItems[$c].Text = $vals[$c] }
        }
    }
}
function Show-Manager {
    Refresh-TaskList
    if (-not $mgr.Visible) { $mgr.Show() }
    if ($mgr.WindowState -eq 'Minimized') { $mgr.WindowState = 'Normal' }
    $mgr.Activate(); $mgr.BringToFront()
}
function Open-TaskLogs($task) {
    $dir = [string]$task.LogDir
    if ($dir -and (Test-Path -LiteralPath $dir)) { Start-Process explorer.exe $dir }
    else { [System.Windows.Forms.MessageBox]::Show('ログフォルダーがまだありません。', 'ログ', 'OK', 'Information') | Out-Null }
}
$btnMStart.Add_Click({
    $t = Get-MgrSelectedTask; if (-not $t) { return }
    $err = Start-TaskEngine $t
    if ($err) { [System.Windows.Forms.MessageBox]::Show($mgr, $err, '開始', 'OK', 'Warning') | Out-Null }
    Refresh-TaskList; Update-MainStatus; Update-Tray
})
$btnMStop.Add_Click({
    $t = Get-MgrSelectedTask; if (-not $t) { return }
    $mgr.Cursor = 'WaitCursor'; Stop-TaskEngine $t.Id; $mgr.Cursor = 'Default'
    Refresh-TaskList; Update-MainStatus; Update-Tray
})
$btnMStartAll.Add_Click({
    $msgs = @(Start-AllTasks)
    if ($msgs.Count -gt 0) { [System.Windows.Forms.MessageBox]::Show($mgr, ("開始できなかったタスクがあります。`n{0}" -f ($msgs -join "`n")), 'すべて開始', 'OK', 'Warning') | Out-Null }
    Refresh-TaskList; Update-MainStatus; Update-Tray
})
$btnMStopAll.Add_Click({
    $mgr.Cursor = 'WaitCursor'; Stop-AllTasks; $mgr.Cursor = 'Default'
    Refresh-TaskList; Update-MainStatus; Update-Tray
})
$btnMAdd.Add_Click({ Show-MainForm; $btnTaskNew.PerformClick() })
$btnMEdit.Add_Click({
    $t = Get-MgrSelectedTask; if (-not $t) { return }
    if (Select-TaskInMain $t.Id) { Show-MainForm }
})
$btnMLogs.Add_Click({ $t = Get-MgrSelectedTask; if ($t) { Open-TaskLogs $t } })
$btnMInstance.Add_Click({
    $name = [Microsoft.VisualBasic.Interaction]::InputBox("起動するインスタンス名を入力してください。`nインスタンスごとに設定・ログ・状態が分かれます。", '別インスタンスの起動', 'Instance2')
    $name = (([string]$name) -replace '[\\/:*?"<>|]', '_').Trim()
    if (-not $name) { return }
    if ($name -eq $InstanceName) { [System.Windows.Forms.MessageBox]::Show($mgr, 'このインスタンスは既に起動しています。', '別インスタンスの起動', 'OK', 'Information') | Out-Null; return }
    if (-not (Test-Path -LiteralPath $Launcher)) { [System.Windows.Forms.MessageBox]::Show($mgr, "Cloudsync_Agent.vbs が見つかりません: $($Launcher)", '別インスタンスの起動', 'OK', 'Warning') | Out-Null; return }
    Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\wscript.exe') -ArgumentList @(('"{0}"' -f $Launcher), ('"{0}"' -f $name))
})
$btnMClose.Add_Click({ $mgr.Hide() })
$lvTasks.Add_DoubleClick({ $btnMEdit.PerformClick() })
$mgr.Add_FormClosing({
    param($s, $e)
    if (-not $script:ReallyExit -and $e.CloseReason -eq 'UserClosing') { $e.Cancel = $true; $mgr.Hide() }
})
$btnManager.Add_Click({ Show-Manager })

# ============================================================
