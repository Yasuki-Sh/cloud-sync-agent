param(
    [string]$InstanceName = 'Default',
    [switch]$Tray
)

$script:AppRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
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
    'UI\Tray\TrayController.ps1',
    'UI\Main\WindowLayout.ps1',
    'Bootstrap\StartApplication.ps1'
)
foreach ($relativePath in $script:ModuleOrder) {
. (Join-Path $script:AppRoot $relativePath)
}
