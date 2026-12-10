param(
    [string]$InstanceName = 'Default',
    [switch]$Tray
)

$script:AppRoot = Split-Path -Parent $MyInvocation.MyCommand.Path

# 起動時の致命的エラーは記録してメッセージを表示（画面が出ないまま終わるのを防ぐ）
# ドットソースしたファイル内の trap はそのファイルにしか効かないため、ここで全体を受ける。
trap {
    $msg = $_.Exception.Message
    if (Get-Command Write-AppError -ErrorAction SilentlyContinue) {
        Write-AppError ("致命的エラー: {0}`r`n{1}" -f $msg, $_.ScriptStackTrace)
    }
    try {
        Add-Type -AssemblyName System.Windows.Forms
        [System.Windows.Forms.MessageBox]::Show(
            ("Cloudsync_Agent を起動できませんでした。`n`n{0}`n`n詳細: {1}" -f $msg, $ErrorLog),
            'Cloudsync_Agent', 'OK', 'Error') | Out-Null
    } catch { }
    [Console]::Error.WriteLine($msg)
    exit 1
}

$script:ModuleOrder = @(
    'Bootstrap\App.Bootstrap.ps1',
    'Domain\NativeTypes.ps1',
    'Domain\CommonFunctions.ps1',
    'Domain\TransferEngine.ps1',
    'UI\Common\UiBootstrap.ps1',
    'Domain\ConfigRepository.ps1',
    'Domain\EngineManager.ps1',
    'Domain\StartupManager.ps1',
    'UI\Common\ControlFactory.ps1',
    'UI\Main\MainForm.ps1',
    'UI\Jobs\JobDialog.ps1',
    'UI\Main\MainController.ps1',
    'UI\Tasks\TaskManager.ps1',
    'UI\Support\SupportTools.ps1',
    'UI\Main\ResendDialog.ps1',
    'UI\Tray\TrayController.ps1',
    'UI\Main\WindowLayout.ps1',
    'Bootstrap\StartApplication.ps1'
)
# ドットソースしたファイル内の exit はそのファイルを抜けるだけなので、
# 終了したいモジュールは $script:ExitRequested に終了コードを設定して return する
$script:ExitRequested = $null
foreach ($relativePath in $script:ModuleOrder) {
    . (Join-Path $script:AppRoot $relativePath)
    if ($null -ne $script:ExitRequested) { exit $script:ExitRequested }
}
