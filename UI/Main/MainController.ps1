#  メイン画面の表示・入力処理
# ============================================================
$script:Config      = $null
$script:CurrentTask = $null
$script:WorkRoutes  = New-Object System.Collections.ArrayList
$script:ComboIndex  = -1
$script:Loading     = $false
$script:Dirty       = $false

function Update-Enabled {
    $numScan.Enabled = -not $chkRealtime.Checked
    $tmStart.Enabled = $chkSchedule.Checked; $tmEnd.Enabled = $chkSchedule.Checked
    $txtLog.Enabled = $chkLog.Checked; $btnLog.Enabled = $chkLog.Checked; $numLogSize.Enabled = $chkLog.Checked
    $cmbDup.Enabled = $chkDup.Checked; $numDupRefresh.Enabled = ($chkDup.Checked -or $chkOverwrite.Checked)
}
foreach ($c in @($chkRealtime, $chkSchedule, $chkLog, $chkDup, $chkOverwrite)) { $c.Add_CheckedChanged({ Update-Enabled }) }

# 変更検知（未保存のまま別タスクへ切り替える時に確認するため）
$markDirty = { if (-not $script:Loading) { $script:Dirty = $true } }
foreach ($c in @($txtTaskName, $txtLog)) { $c.Add_TextChanged($markDirty) }
foreach ($c in @($chkTaskAuto, $chkRealtime, $chkSchedule, $chkLog, $chkDup, $chkOverwrite)) { $c.Add_CheckedChanged($markDirty) }
foreach ($c in @($numScan, $numLogSize, $numMaxSize, $numDirMax, $numQueue, $numInterval, $numRetry, $numLocked, $numDupRefresh, $tmStart, $tmEnd)) { $c.Add_ValueChanged($markDirty) }
$cmbDup.Add_SelectedIndexChanged($markDirty)

function Set-NumValue($n, $v) {
    $d = [decimal]$v
    if ($d -lt $n.Minimum) { $d = $n.Minimum }
    if ($d -gt $n.Maximum) { $d = $n.Maximum }
    $n.Value = $d
}
function Parse-Time($s) {
    # 失敗時は TryParseExact が DateTime.MinValue を書き込み、DateTimePicker が例外になるため既定値に戻す
    $t = [datetime]::MinValue
    if ([datetime]::TryParseExact([string]$s, 'HH:mm', [Globalization.CultureInfo]::InvariantCulture, 'None', [ref]$t)) {
        return [datetime]::Today.Add($t.TimeOfDay)
    }
    return [datetime]::Today.AddHours(8)
}
function Set-DupMode([string]$mode) {
    $i = [array]::IndexOf($DupModes, $mode)
    if ($i -lt 0) { $i = 0 }
    $cmbDup.SelectedIndex = $i
}
function Get-DupMode {
    $i = $cmbDup.SelectedIndex
    if ($i -lt 0) { $i = 0 }
    return $DupModes[$i]
}
function Refresh-RouteList([string]$selectId) {
    $lvRoutes.BeginUpdate()
    $lvRoutes.Items.Clear()
    foreach ($r in $script:WorkRoutes) {
        $it = New-Object System.Windows.Forms.ListViewItem([string]$r['Name'])
        [void]$it.SubItems.Add([string]$r['SourceRoot'])
        [void]$it.SubItems.Add([string]$r['DestRoot'])
        $auth = @()
        if ($r['SourceAuthEnabled']) { $auth += '元' }
        if ($r['DestAuthEnabled'])   { $auth += '先' }
        [void]$it.SubItems.Add($(if ($auth.Count -gt 0) { $auth -join '・' } else { 'なし' }))
        $it.Tag = [string]$r['Id']
        [void]$lvRoutes.Items.Add($it)
        if ($selectId -and $r['Id'] -eq $selectId) { $it.Selected = $true; $it.EnsureVisible() }
    }
    $lvRoutes.EndUpdate()
}
function Get-SelectedRoute {
    if ($lvRoutes.SelectedItems.Count -eq 0) { return $null }
    $id = [string]$lvRoutes.SelectedItems[0].Tag
    foreach ($r in $script:WorkRoutes) { if ($r['Id'] -eq $id) { return $r } }
    return $null
}
$lvRoutes.Add_SizeChanged({
    $w = $lvRoutes.ClientSize.Width
    if ($w -lt 100) { return }
    $a = [int]($w * 0.18); $b = [int]($w * 0.35)
    $lvRoutes.Columns[0].Width = $a
    $lvRoutes.Columns[1].Width = $b
    $lvRoutes.Columns[2].Width = $b
    $lvRoutes.Columns[3].Width = [Math]::Max(40, $w - $a - $b - $b - 2)
})

# 選択中タスクの内容を画面に表示（ジョブ一覧は作業用コピーに展開し、保存時に反映）
function Show-Task($task) {
    $script:Loading = $true
    try {
        $script:CurrentTask = $task
        $txtTaskName.Text   = [string]$task.Name
        $chkTaskAuto.Checked = [bool]$task.AutoStart
        $script:WorkRoutes  = Copy-RouteList $task.Routes
        Refresh-RouteList ''
        $chkRealtime.Checked = [bool]$task.RealtimeEnabled
        Set-NumValue $numScan $task.ScanIntervalMinutes
        $chkSchedule.Checked = [bool]$task.ScheduleEnabled
        $tmStart.Value = Parse-Time $task.ScheduleStart
        $tmEnd.Value   = Parse-Time $task.ScheduleEnd
        $chkLog.Checked = [bool]$task.LogEnabled
        $txtLog.Text = [string]$task.LogDir
        Set-NumValue $numLogSize  $task.LogMaxSizeMB
        Set-NumValue $numMaxSize  $task.MaxFileSizeMB
        Set-NumValue $numDirMax   $task.DestFolderMaxEntries
        $chkOverwrite.Checked = [bool]$task.OverwriteNewerEnabled
        Set-NumValue $numQueue    $task.MaxQueue
        Set-NumValue $numInterval $task.MinSendIntervalSec
        Set-NumValue $numRetry    $task.RetryIntervalSec
        Set-NumValue $numLocked   $task.LockedRetryIntervalSec
        $chkDup.Checked = [bool]$task.DupSkipEnabled
        Set-DupMode ([string]$task.DupMatchMode)
        Set-NumValue $numDupRefresh $task.DupIndexRefreshMinutes
        Update-Enabled
    } finally { $script:Loading = $false }
    $script:Dirty = $false
    Update-MainStatus
}
function Refresh-TaskCombo([string]$selectId) {
    $script:Loading = $true
    try {
        $cmbTask.BeginUpdate()
        $cmbTask.Items.Clear()
        $idx = 0
        for ($i = 0; $i -lt $script:Config.Tasks.Count; $i++) {
            $t = $script:Config.Tasks[$i]
            [void]$cmbTask.Items.Add([string]$t.Name)
            if ($selectId -and $t.Id -eq $selectId) { $idx = $i }
        }
        $cmbTask.EndUpdate()
        $cmbTask.SelectedIndex = $idx
        $script:ComboIndex = $idx
    } finally { $script:Loading = $false }
}
function Confirm-DiscardChanges {
    if (-not $script:Dirty) { return $true }
    $r = [System.Windows.Forms.MessageBox]::Show($form, "タスク「$($script:CurrentTask.Name)」に保存していない変更があります。`n変更を破棄しますか？", '確認', 'YesNo', 'Question')
    return ($r -eq 'Yes')
}
function Select-TaskInMain([string]$id) {
    for ($i = 0; $i -lt $script:Config.Tasks.Count; $i++) {
        if ($script:Config.Tasks[$i].Id -ne $id) { continue }
        if ($i -eq $script:ComboIndex) { return $true }
        if (-not (Confirm-DiscardChanges)) { return $false }
        $script:Loading = $true; $cmbTask.SelectedIndex = $i; $script:Loading = $false
        $script:ComboIndex = $i
        Show-Task $script:Config.Tasks[$i]
        return $true
    }
    return $false
}
$cmbTask.Add_SelectedIndexChanged({
    if ($script:Loading) { return }
    $i = $cmbTask.SelectedIndex
    if ($i -lt 0 -or $i -eq $script:ComboIndex) { return }
    if (-not (Confirm-DiscardChanges)) {
        $script:Loading = $true; $cmbTask.SelectedIndex = $script:ComboIndex; $script:Loading = $false
        return
    }
    $script:ComboIndex = $i
    Show-Task $script:Config.Tasks[$i]
})

# ---------- 状態表示（変化があった時だけ更新） ----------
$tip = New-Object System.Windows.Forms.ToolTip
function Set-IfChanged($ctrl, $text) { if ($ctrl.Text -ne $text) { $ctrl.Text = $text } }
function Update-MainStatus {
    if (-not $script:CurrentTask) { return }
    $id = $script:CurrentTask.Id
    $running = Test-TaskRunning $id
    $st = Get-TaskStatus $id
    if ($btnStart.Enabled -ne (-not $running)) { $btnStart.Enabled = -not $running }
    if ($btnStop.Enabled -ne $running) { $btnStop.Enabled = $running }
    if ($running) {
        $lblState.ForeColor = [System.Drawing.Color]::ForestGreen
        Set-IfChanged $lblState   ('状態: 実行中（{0}）' -f $st.State)
        Set-IfChanged $lblDetail1 ('接続中ジョブ {0} / キュー {1} 件 / 送信 {2} / PASS {3} / 重複 {4} / エラー {5}（タスク合計）' -f $st.Ready, $st.Queue, $st.Copied, $st.Passed, $st.Dup, $st.Errors)
        Set-IfChanged $lblDetail2 ('最終送信: {0}' -f $st.LastCopied)
        $tip.SetToolTip($lblDetail2, [string]$st.LastCopied)
    } else {
        $lblState.ForeColor = [System.Drawing.Color]::Firebrick
        if ($st -and ($ErrorStates -contains $st.State)) {
            Set-IfChanged $lblState   ('状態: 停止中（{0}）' -f $st.State)
            Set-IfChanged $lblDetail1 '詳細はログを確認してください。'
        } else {
            Set-IfChanged $lblState '状態: 停止中'
            Set-IfChanged $lblDetail1 $(if ($st) { '前回: 送信 {0} / PASS {1} / 重複 {2} / エラー {3}' -f $st.Copied, $st.Passed, $st.Dup, $st.Errors } else { '' })
        }
        Set-IfChanged $lblDetail2 ''
    }
}

# ---------- ジョブ一覧の操作 ----------
$btnRouteAdd.Add_Click({
    $r = New-RouteConfig
    $r['Name'] = 'ジョブ{0}' -f ($script:WorkRoutes.Count + 1)
    if (Show-JobDialog $r 'ジョブの追加') {
        [void]$script:WorkRoutes.Add($r)
        $script:Dirty = $true
        Refresh-RouteList $r['Id']
    }
})
$btnRouteDup.Add_Click({
    $r = Get-SelectedRoute
    if (-not $r) { [System.Windows.Forms.MessageBox]::Show($form, '複製するジョブを一覧から選択してください。', 'ジョブ', 'OK', 'Information') | Out-Null; return }
    $copy = [ordered]@{}
    foreach ($k in @($r.Keys)) { $copy[$k] = $r[$k] }
    $copy['Id']   = [guid]::NewGuid().ToString('N')
    $copy['Name'] = ([string]$r['Name']) + ' - コピー'
    # 複製した内容をそのまま編集画面で開く（キャンセルした場合は追加しない）
    if (Show-JobDialog $copy 'ジョブの複製') {
        [void]$script:WorkRoutes.Add($copy)
        $script:Dirty = $true
        Refresh-RouteList $copy['Id']
    }
})
$btnRouteEdit.Add_Click({
    $r = Get-SelectedRoute
    if (-not $r) { [System.Windows.Forms.MessageBox]::Show($form, '編集するジョブを一覧から選択してください。', 'ジョブ', 'OK', 'Information') | Out-Null; return }
    $copy = [ordered]@{}
    foreach ($k in @($r.Keys)) { $copy[$k] = $r[$k] }
    if (Show-JobDialog $copy 'ジョブの編集') {
        foreach ($k in @($copy.Keys)) { $r[$k] = $copy[$k] }
        $script:Dirty = $true
        Refresh-RouteList $r['Id']
    }
})
$btnRouteDel.Add_Click({
    $r = Get-SelectedRoute
    if (-not $r) { [System.Windows.Forms.MessageBox]::Show($form, '削除するジョブを一覧から選択してください。', 'ジョブ', 'OK', 'Information') | Out-Null; return }
    $ans = [System.Windows.Forms.MessageBox]::Show($form, "ジョブ「$($r['Name'])」を削除しますか？`n（「保存」を押すと確定します）", 'ジョブの削除', 'YesNo', 'Question')
    if ($ans -ne 'Yes') { return }
    $script:WorkRoutes.Remove($r)
    $script:Dirty = $true
    Refresh-RouteList ''
})
$lvRoutes.Add_DoubleClick({ $btnRouteEdit.PerformClick() })

function Test-AllRoutes {
    $infos = @(); $errs = @()
    foreach ($r in $script:WorkRoutes) {
        foreach ($side in @(@{ Pre = 'Source'; Name = 'コピー元' }, @{ Pre = 'Dest'; Name = 'コピー先' })) {
            $label = '[{0}] {1}' -f $r['Name'], $side.Name
            $pass = ''
            if ($r["$($side.Pre)AuthEnabled"]) {
                try { $pass = Unprotect-Password ([string]$r["$($side.Pre)Password"]) }
                catch { $errs += ('{0}: パスワードを復号できません。ジョブを編集して再入力してください。' -f $label); continue }
            }
            $res = Test-PathAccess $label ([string]$r["$($side.Pre)Root"]) ([bool]$r["$($side.Pre)AuthEnabled"]) ([string]$r["$($side.Pre)User"]) $pass
            if ($res.Ok) { $infos += $res.Msg } else { $errs += $res.Msg }
        }
    }
    return @{ Infos = $infos; Errors = $errs }
}
$btnTest.Add_Click({
    if ($script:WorkRoutes.Count -eq 0) { [System.Windows.Forms.MessageBox]::Show($form, 'ジョブが登録されていません。', '接続テスト', 'OK', 'Information') | Out-Null; return }
    $form.Cursor = 'WaitCursor'; $res = Test-AllRoutes; $form.Cursor = 'Default'
    $icon = $(if ($res.Errors.Count -gt 0) { 'Warning' } else { 'Information' })
    [System.Windows.Forms.MessageBox]::Show($form, ((@($res.Infos) + @($res.Errors)) -join "`n"), '接続テスト', 'OK', $icon) | Out-Null
})

# ---------- v11.8: タスク複製・設定の出力／読込 ----------
function Get-UniqueTaskName([string]$base) {
    if (-not $base) { $base = 'タスク' }
    $names = @{}
    foreach ($t in $script:Config.Tasks) { $names[[string]$t.Name] = $true }
    if (-not $names.ContainsKey($base)) { return $base }
    for ($i = 2; $i -lt 10000; $i++) {
        $n = '{0} ({1})' -f $base, $i
        if (-not $names.ContainsKey($n)) { return $n }
    }
    return ('{0} {1}' -f $base, (Get-Date -Format 'yyyyMMddHHmmss'))
}
# タスク設定を丸ごとコピーし、新しいIDを振る（キュー・状態は引き継がない）
function ConvertTo-NewTaskCopy($srcTask, [string]$name, [switch]$ClearPasswords) {
    $t = ConvertTo-HashtableDeep ((ConvertTo-Json -InputObject $srcTask -Depth 8) | ConvertFrom-Json)
    $def = New-TaskConfig ''
    foreach ($k in @($def.Keys)) { if (-not $t.Contains($k)) { $t[$k] = $def[$k] } }
    $t['Id'] = $def['Id']
    $t['Name'] = $name
    $t['AutoStart'] = $false
    $routes = New-Object System.Collections.ArrayList
    foreach ($r in @($t['Routes'])) {
        if (-not ($r -is [System.Collections.IDictionary])) { continue }
        $rd = New-RouteConfig
        foreach ($k in @($rd.Keys)) { if (-not $r.Contains($k)) { $r[$k] = $rd[$k] } }
        $r['Id'] = [guid]::NewGuid().ToString('N')
        if ($ClearPasswords) { $r['SourcePassword'] = ''; $r['DestPassword'] = '' }
        [void]$routes.Add($r)
    }
    $t['Routes'] = $routes
    return $t
}
$btnTaskDup.Add_Click({
    if (-not (Confirm-DiscardChanges)) { return }
    $srcTask = $script:CurrentTask
    $t = ConvertTo-NewTaskCopy $srcTask (Get-UniqueTaskName (([string]$srcTask.Name) + ' - コピー'))
    [void]$script:Config.Tasks.Add($t)
    Save-AppConfig
    Refresh-TaskCombo $t.Id
    Show-Task $t
    [System.Windows.Forms.MessageBox]::Show($form, ("タスク「{0}」を作成しました。`nコピー元・コピー先を変更してから開始してください。`n（同じコピー元・コピー先のタスクは同時に実行できません）" -f $t.Name), 'タスクの複製', 'OK', 'Information') | Out-Null
})
$btnExport.Add_Click({
    if ($script:Dirty) { [System.Windows.Forms.MessageBox]::Show($form, '保存していない変更があります。「保存」を押してから出力してください。', '設定の出力', 'OK', 'Information') | Out-Null; return }
    $t = $script:CurrentTask
    $dlg = New-Object System.Windows.Forms.SaveFileDialog
    $dlg.Filter = 'Cloudsync_Agent 設定 (*.json)|*.json'
    $dlg.FileName = ('{0}.json' -f (([string]$t.Name) -replace '[\\/:*?"<>|]', '_'))
    if ($dlg.ShowDialog($form) -ne 'OK') { return }
    $o = ConvertTo-NewTaskCopy $t ([string]$t.Name) -ClearPasswords
    $o['Id'] = ''
    foreach ($r in $o['Routes']) { $r['Id'] = '' }
    $doc = [ordered]@{ Format = 'Cloudsync_Agent_Task'; Version = $AppVersion; Exported = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); Tasks = @($o) }
    try { ConvertTo-Json -InputObject $doc -Depth 10 | Set-Content -LiteralPath $dlg.FileName -Encoding UTF8 }
    catch { [System.Windows.Forms.MessageBox]::Show($form, ("出力に失敗しました。`n{0}" -f $_.Exception.Message), '設定の出力', 'OK', 'Error') | Out-Null; return }
    [System.Windows.Forms.MessageBox]::Show($form, ("設定を出力しました。`n{0}`n`n認証パスワードは安全のため含めていません（ユーザー名は含みます）。" -f $dlg.FileName), '設定の出力', 'OK', 'Information') | Out-Null
})
$btnImport.Add_Click({
    if (-not (Confirm-DiscardChanges)) { return }
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = 'Cloudsync_Agent 設定 (*.json)|*.json'
    if ($dlg.ShowDialog($form) -ne 'OK') { return }
    try {
        $doc = Get-Content -LiteralPath $dlg.FileName -Raw -Encoding UTF8 | ConvertFrom-Json
        if ([string]$doc.Format -ne 'Cloudsync_Agent_Task') { throw 'Cloudsync_Agent の設定ファイルではありません。' }
        $items = @(@($doc.Tasks) | Where-Object { $_ })
        if ($items.Count -eq 0) { throw 'タスクが含まれていません。' }
    } catch {
        [System.Windows.Forms.MessageBox]::Show($form, ("読み込みに失敗しました。`n{0}" -f $_.Exception.Message), '設定の読込', 'OK', 'Error') | Out-Null
        return
    }
    $added  = New-Object System.Collections.ArrayList
    $needPw = New-Object System.Collections.ArrayList
    foreach ($item in $items) {
        $t = ConvertTo-NewTaskCopy $item (Get-UniqueTaskName ([string]$item.Name)) -ClearPasswords
        # ログ出力先がこのPCに無い場合は、このインスタンスの既定フォルダーにする
        $ld = [string]$t['LogDir']
        $root = ''
        try { if ($ld) { $root = [System.IO.Path]::GetPathRoot($ld) } } catch { $root = '' }
        if (-not $root -or -not (Test-Path -LiteralPath $root)) { $t['LogDir'] = Join-Path $InstanceDir 'Logs' }
        foreach ($r in $t['Routes']) {
            if ($r['SourceAuthEnabled'] -or $r['DestAuthEnabled']) { [void]$needPw.Add(('{0} / {1}' -f $t['Name'], $r['Name'])) }
        }
        [void]$script:Config.Tasks.Add($t)
        [void]$added.Add($t)
    }
    Save-AppConfig
    $last = $added[$added.Count - 1]
    Refresh-TaskCombo $last['Id']
    Show-Task $last
    $msg = '{0} 件のタスクを読み込みました（自動開始はオフ）。' -f $added.Count
    if ($needPw.Count -gt 0) { $msg += "`n`n次のジョブは認証パスワードの入力が必要です。ジョブを編集して入力し、保存してください。`n" + ($needPw -join "`n") }
    [System.Windows.Forms.MessageBox]::Show($form, $msg, '設定の読込', 'OK', 'Information') | Out-Null
})

# ---------- タスクの追加・削除 ----------
$btnTaskNew.Add_Click({
    if (-not (Confirm-DiscardChanges)) { return }
    $name = [Microsoft.VisualBasic.Interaction]::InputBox('新しいタスク名を入力してください。', 'タスクの追加', ('タスク{0}' -f ($script:Config.Tasks.Count + 1)))
    $name = ([string]$name).Trim()
    if (-not $name) { return }
    foreach ($t in $script:Config.Tasks) {
        if ($t.Name -eq $name) { [System.Windows.Forms.MessageBox]::Show($form, '同じ名前のタスクがあります。', 'タスクの追加', 'OK', 'Warning') | Out-Null; return }
    }
    $t = New-TaskConfig $name
    [void]$script:Config.Tasks.Add($t)
    Save-AppConfig
    Refresh-TaskCombo $t.Id
    Show-Task $t
})
$btnTaskDel.Add_Click({
    $t = $script:CurrentTask
    if ($script:Config.Tasks.Count -le 1) { [System.Windows.Forms.MessageBox]::Show($form, '最後のタスクは削除できません。', 'タスクの削除', 'OK', 'Information') | Out-Null; return }
    if (Test-TaskRunning $t.Id) { [System.Windows.Forms.MessageBox]::Show($form, '実行中のタスクは削除できません。停止してから削除してください。', 'タスクの削除', 'OK', 'Warning') | Out-Null; return }
    $ans = [System.Windows.Forms.MessageBox]::Show($form, "タスク「$($t.Name)」を削除しますか？`n登録されているジョブもすべて削除されます。", 'タスクの削除', 'YesNo', 'Warning')
    if ($ans -ne 'Yes') { return }
    $script:Config.Tasks.Remove($t)
    $script:LastStates.Remove($t.Id)
    try { Remove-Item -LiteralPath (Join-Path $TasksDir $t.Id) -Recurse -Force -ErrorAction SilentlyContinue } catch { }
    Save-AppConfig
    $script:Dirty = $false
    Refresh-TaskCombo $script:Config.Tasks[0].Id
    Show-Task $script:Config.Tasks[0]
})

# ---------- 保存 ----------
function Save-CurrentTask {
    $t = $script:CurrentTask
    $errors = @()
    $name = $txtTaskName.Text.Trim()
    if (-not $name) { $errors += 'タスク名を入力してください。' }
    foreach ($o in $script:Config.Tasks) { if ($o.Id -ne $t.Id -and $o.Name -eq $name) { $errors += '同じ名前のタスクがあります。'; break } }
    if ($script:WorkRoutes.Count -eq 0) { $errors += 'ジョブを1件以上追加してください。' }
    $pairs = @{}
    foreach ($r in $script:WorkRoutes) {
        $k = ('{0}|{1}' -f $r['SourceRoot'], $r['DestRoot']).ToLower()
        if ($pairs.ContainsKey($k)) { $errors += ('ジョブ「{0}」は他のジョブと同じコピー元・コピー先です。' -f $r['Name']) }
        $pairs[$k] = $true
    }
    $log = $txtLog.Text.Trim()
    if ($chkLog.Checked -and -not $log) { $errors += 'ログの出力先を指定してください。' }
    if ($chkSchedule.Checked -and $tmStart.Value.ToString('HH:mm') -eq $tmEnd.Value.ToString('HH:mm')) { $errors += '稼働時間の開始と終了が同じです。' }
    if ($errors.Count -gt 0) { [System.Windows.Forms.MessageBox]::Show($form, ($errors -join "`n"), '入力エラー', 'OK', 'Warning') | Out-Null; return }

    $form.Cursor = 'WaitCursor'; $res = Test-AllRoutes; $form.Cursor = 'Default'
    if ($res.Errors.Count -gt 0) {
        $ans = [System.Windows.Forms.MessageBox]::Show($form, ("次のジョブに接続できません。`n{0}`n`nこのまま保存しますか？（接続できるようになると自動で処理を始めます）" -f ($res.Errors -join "`n")), '接続確認', 'YesNo', 'Warning')
        if ($ans -ne 'Yes') { return }
    }
    if ($chkLog.Checked -and -not (Test-Path -LiteralPath $log)) {
        try { New-Item -ItemType Directory -Path $log -Force | Out-Null }
        catch { [System.Windows.Forms.MessageBox]::Show($form, ("ログフォルダーを作成できません: {0}`n{1}" -f $log, $_.Exception.Message), 'エラー', 'OK', 'Error') | Out-Null; return }
    }

    $t['Name']                   = $name
    $t['AutoStart']              = $chkTaskAuto.Checked
    $t['Routes']                 = Copy-RouteList $script:WorkRoutes
    $t['RealtimeEnabled']        = $chkRealtime.Checked
    $t['ScanIntervalMinutes']    = [int]$numScan.Value
    $t['ScheduleEnabled']        = $chkSchedule.Checked
    $t['ScheduleStart']          = $tmStart.Value.ToString('HH:mm')
    $t['ScheduleEnd']            = $tmEnd.Value.ToString('HH:mm')
    $t['LogEnabled']             = $chkLog.Checked
    $t['LogDir']                 = $log
    $t['LogMaxSizeMB']           = [int]$numLogSize.Value
    $t['MaxFileSizeMB']          = [int]$numMaxSize.Value
    $t['DestFolderMaxEntries']   = [int]$numDirMax.Value
    $t['OverwriteNewerEnabled']  = $chkOverwrite.Checked
    $t['MaxQueue']               = [int]$numQueue.Value
    $t['MinSendIntervalSec']     = [int]$numInterval.Value
    $t['RetryIntervalSec']       = [int]$numRetry.Value
    $t['LockedRetryIntervalSec'] = [int]$numLocked.Value
    $t['DupSkipEnabled']         = $chkDup.Checked
    $t['DupMatchMode']           = Get-DupMode
    $t['DupIndexRefreshMinutes'] = [int]$numDupRefresh.Value
    try { Save-AppConfig }
    catch { [System.Windows.Forms.MessageBox]::Show($form, ("保存に失敗しました。`n{0}" -f $_.Exception.Message), 'エラー', 'OK', 'Error') | Out-Null; return }
    $script:Dirty = $false
    Refresh-TaskCombo $t.Id

    $msg = '設定を保存しました。'
    if ($chkRestart.Checked) {
        $form.Cursor = 'WaitCursor'
        Stop-TaskEngine $t.Id
        $err = Start-TaskEngine $t
        $form.Cursor = 'Default'
        if ($err) { $msg += "`n※タスクの開始に失敗しました: $($err)" } else { $msg += "`nタスクを開始しました。" }
    }
    [System.Windows.Forms.MessageBox]::Show($form, $msg, '保存完了', 'OK', 'Information') | Out-Null
    Update-MainStatus
    Update-Tray
}
$btnSave.Add_Click({ Save-CurrentTask })
$btnDefault.Add_Click({
    $d = New-TaskConfig ''
    $script:Loading = $true
    try {
        $chkRealtime.Checked = $d.RealtimeEnabled; Set-NumValue $numScan $d.ScanIntervalMinutes
        $chkSchedule.Checked = $d.ScheduleEnabled; $tmStart.Value = Parse-Time $d.ScheduleStart; $tmEnd.Value = Parse-Time $d.ScheduleEnd
        $chkLog.Checked = $d.LogEnabled; $txtLog.Text = $d.LogDir; Set-NumValue $numLogSize $d.LogMaxSizeMB
        Set-NumValue $numMaxSize $d.MaxFileSizeMB; Set-NumValue $numDirMax $d.DestFolderMaxEntries; $chkOverwrite.Checked = $d.OverwriteNewerEnabled; Set-NumValue $numQueue $d.MaxQueue; Set-NumValue $numInterval $d.MinSendIntervalSec
        Set-NumValue $numRetry $d.RetryIntervalSec; Set-NumValue $numLocked $d.LockedRetryIntervalSec
        $chkDup.Checked = $d.DupSkipEnabled; Set-DupMode $d.DupMatchMode; Set-NumValue $numDupRefresh $d.DupIndexRefreshMinutes
        Update-Enabled
    } finally { $script:Loading = $false }
    $script:Dirty = $true
})

# ============================================================
