# Export runtime commands for WinForms GetNewClosure callbacks in this process.
. (Join-Path $PSScriptRoot 'Core.ps1')
. (Join-Path $PSScriptRoot 'Collect.ps1')
. (Join-Path $PSScriptRoot 'Battery.ps1')
. (Join-Path $PSScriptRoot 'ScreenshotCapture.ps1')
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'App\InspectionDashboard.ps1')
Export-ModuleMember -Function *
