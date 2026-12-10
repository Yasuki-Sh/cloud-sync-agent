$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$config = New-PesterConfiguration
$config.Run.Path = $PSScriptRoot
$config.Run.PassThru = $true
$config.Output.Verbosity = 'Detailed'
$config.TestResult.Enabled = $true
$config.TestResult.OutputPath = Join-Path $PSScriptRoot 'TestResults.xml'
$result = Invoke-Pester -Configuration $config
if ($result.FailedCount -gt 0) { exit 1 }
