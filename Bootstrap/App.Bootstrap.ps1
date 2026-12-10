
# ============================================================
#  基本設定
# ============================================================
$AppName    = 'Cloudsync_Agent'
$AppVersion = '13.0'
# このファイルは Bootstrap\ からドットソースされるため、$MyInvocation では
# Bootstrap フォルダーになってしまう。ルート（Cloudsync_Agent.ps1 の場所）を使う。
$ScriptDir  = $script:AppRoot
if (-not $ScriptDir) { $ScriptDir = Split-Path -Parent $PSScriptRoot }
$SelfPath   = Join-Path $ScriptDir 'Cloudsync_Agent.ps1'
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
$ErrorStates  = @('認証エラーで停止', '異常終了', 'ジョブ未登録', 'フォルダー件数上限で停止')
$DupModes     = @('NameSizeTime', 'NameSize', 'Hash')
$DupModeNames = @('ファイル名＋サイズ＋更新日時（推奨）', 'ファイル名＋サイズ', 'SHA-256（厳密・低速）')

# 12.0-modular.1 は誤って Bootstrap\Data に保存していたため、未移行なら引き継ぐ
$LegacyDataRoot = Join-Path $ScriptDir 'Bootstrap\Data'
$legacyInstance = Join-Path $LegacyDataRoot $InstanceName
if ((Test-Path -LiteralPath (Join-Path $legacyInstance 'config.json')) -and
    -not (Test-Path -LiteralPath $ConfigPath)) {
    if (-not (Test-Path -LiteralPath $DataRoot)) { New-Item -ItemType Directory -Path $DataRoot -Force | Out-Null }
    Copy-Item -LiteralPath $legacyInstance -Destination $DataRoot -Recurse -Force
    $legacyIcon = Join-Path $LegacyDataRoot "$AppName.ico"
    if ((Test-Path -LiteralPath $legacyIcon) -and -not (Test-Path -LiteralPath $IconFile)) {
        Copy-Item -LiteralPath $legacyIcon -Destination $IconFile -Force
    }
}

foreach ($d in @($DataRoot, $InstanceDir, $TasksDir)) {
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
}

function Write-AppError([string]$message) {
    try {
        $line = '{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $message
        Add-Content -LiteralPath $ErrorLog -Value $line -Encoding UTF8
    } catch { }
}

# 起動時の致命的エラー処理（trap）は、全モジュールに効くよう Cloudsync_Agent.ps1 に置く

# ============================================================
