#  ショートカット・自動起動（すべて Cloudsync_Agent.vbs 経由で画面を出さずに起動）
# ============================================================
function New-LauncherShortcut([string]$path, [string]$extraArgs) {
    $ws = New-Object -ComObject WScript.Shell
    $lnk = $ws.CreateShortcut($path)
    $lnk.TargetPath = Join-Path $env:SystemRoot 'System32\wscript.exe'
    $lnk.Arguments = ('"{0}" "{1}" {2}' -f $Launcher, $InstanceName, $extraArgs).Trim()
    $lnk.WorkingDirectory = $ScriptDir
    $lnk.Description = $AppName
    if (Test-Path -LiteralPath $IconFile) { $lnk.IconLocation = "$IconFile,0" }
    $lnk.Save()
}
function Remove-LegacyTask {
    # v9 で登録したタスクスケジューラ（conhost 経由の起動）は使わないため削除
    if ($InstanceName -ne 'Default') { return $false }
    try {
        $svc = New-Object -ComObject Schedule.Service; $svc.Connect()
        [void]$svc.GetFolder('\').GetTask($AppName)
        $svc.GetFolder('\').DeleteTask($AppName, 0)
        return $true
    } catch { return $false }
}
function Test-AutoStart { Test-Path -LiteralPath $StartupLnk }
function Register-AutoStart {
    try {
        New-LauncherShortcut $StartupLnk '/tray'
        return 'ログオン時に自動起動するよう登録しました。タスクトレイに常駐し、「自動で開始する」がオンのタスクを開始します。'
    } catch { return "自動起動の登録に失敗しました: $($_.Exception.Message)" }
}
function Unregister-AutoStart { Remove-Item -LiteralPath $StartupLnk -Force -ErrorAction SilentlyContinue }
function Initialize-Shortcuts {
    $migrated = Remove-LegacyTask
    if ($migrated) { try { New-LauncherShortcut $StartupLnk '/tray' } catch { } }
    if ($InstanceName -ne 'Default') { return }
    $ui = Load-Ui
    if ($ui -and $ui.ShortcutsVersion -eq $AppVersion) { return }
    try {
        New-LauncherShortcut (Join-Path ([Environment]::GetFolderPath('Desktop')) "$AppName.lnk") ''
        New-LauncherShortcut (Join-Path ([Environment]::GetFolderPath('Programs')) "$AppName.lnk") ''
    } catch { }
    Set-UiValue 'ShortcutsVersion' $AppVersion
}

# ============================================================
