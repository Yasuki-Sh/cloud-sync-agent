
# ============================================================
#  基本設定
# ============================================================
$AppName    = 'Cloudsync_Agent'
$AppVersion = '12.0'
$SelfPath   = $MyInvocation.MyCommand.Path
$ScriptDir  = Split-Path -Parent $SelfPath
$Launcher   = Join-Path $ScriptDir 'Cloudsync_Agent.vbs'

$InstanceName = ($InstanceName -replace '[\\/:*?"<>|]', '_').Trim()
if (-not $InstanceName) { $InstanceName = 'Default' }

$DataRoot     = Join-Path $ScriptDir 'Data'
$InstanceDir  = Join-Path $DataRoot $InstanceName
$TasksDir     = Join-Path $InstanceDir 'Tasks'
$ConfigPath   = Join-Path $InstanceDir 'config.json'
$UiFile       = Join-Path $InstanceDir 'ui.json'
$ErrorLog     = Join-Path $InstanceDir 'app_error.log'
$IconFile     = Join-Path $DataRoot "$AppName.ico"
$LegacyConfig = Join-Path $ScriptDir 'config.json'      # v9 の設定ファイル（移行用）
$ErrorStates  = @('認証エラーで停止', '異常終了', 'ジョブ未登録')
$DupModes     = @('NameSizeTime', 'NameSize', 'Hash')
$DupModeNames = @('ファイル名＋サイズ＋更新日時（推奨）', 'ファイル名＋サイズ', 'SHA-256（厳密・低速）')

foreach ($d in @($DataRoot, $InstanceDir, $TasksDir)) {
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
}

function Write-AppError([string]$message) {
    try {
        $line = '{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $message
        Add-Content -LiteralPath $ErrorLog -Value $line -Encoding UTF8
    } catch { }
}

# 起動時の致命的エラーは記録してメッセージを表示（画面が出ないまま終わるのを防ぐ）
trap {
    Write-AppError ("致命的エラー: {0}`r`n{1}" -f $_.Exception.Message, $_.ScriptStackTrace)
    try {
        Add-Type -AssemblyName System.Windows.Forms
        [System.Windows.Forms.MessageBox]::Show(
            ("{0} を起動できませんでした。`n`n{1}`n`n詳細: {2}" -f $AppName, $_.Exception.Message, $ErrorLog),
            $AppName, 'OK', 'Error') | Out-Null
    } catch { }
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}

# ============================================================
