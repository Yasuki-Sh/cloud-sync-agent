#  起動
# ============================================================
Load-AppConfig
Refresh-TaskCombo $script:Config.Tasks[0].Id
Show-Task $script:Config.Tasks[0]

$AppCtx = New-Object System.Windows.Forms.ApplicationContext
# 時間のかかる処理はメッセージループ開始後に実行
$initTimer = New-Object System.Windows.Forms.Timer
$initTimer.Interval = 100
$initTimer.Add_Tick({
    $initTimer.Stop()
    Initialize-Shortcuts
    $chkAuto.Checked = Test-AutoStart
    $script:AutoInit = $false
    $msgs = @(Start-AllTasks -AutoOnly)
    foreach ($m in $msgs) { Write-AppError "自動開始できませんでした: $($m)" }
    Update-MainStatus
    Update-Tray
    $timer.Start(); $showTimer.Start()
})
$initTimer.Start()
if (-not $Tray) { Show-MainForm }
[System.Windows.Forms.Application]::Run($AppCtx)
$GuiMutex.ReleaseMutex()
exit 0
