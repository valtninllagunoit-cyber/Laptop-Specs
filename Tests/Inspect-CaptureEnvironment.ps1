param([string]$OutputDirectory)
$ErrorActionPreference='Stop'
$project=Split-Path $PSScriptRoot -Parent
. (Join-Path $project 'Portable\LAPTOP SPEC\Scripts\ScreenshotCapture.ps1')
Initialize-CaptureRuntime
$command=Get-Command Get-FileHash -ErrorAction SilentlyContinue
$hashProbe=[pscustomobject]@{Runtime=$PSVersionTable.PSVersion.ToString();Available=[bool]$command;Module=$command.ModuleName;PSModulePath=$env:PSModulePath;WindowsUtilityManifest=(Test-Path "$PSHOME\Modules\Microsoft.PowerShell.Utility\Microsoft.PowerShell.Utility.psd1")}
$hashProbe | ConvertTo-Json | Set-Content (Join-Path $OutputDirectory 'HashEnvironment.json') -Encoding UTF8
$observations=@(foreach ($category in @('WindowsVersion','SystemInformation','CPU','DeviceManager','Activation','Display')) {
    foreach ($w in @(Get-UtilityWindows $category)) {
        $snapshot=$null;$errorMessage=$null
        try {$snapshot=Get-AutomaticReadiness ([IntPtr]$w.Handle)} catch {$errorMessage=$_.Exception.Message}
        [pscustomobject]@{Category=$category;Window=$w;ReadinessError=$errorMessage;VisibleElements=$snapshot.VisibleElements;SelectedNames=$snapshot.SelectedNames;ContainsPerformance=($snapshot.Text -match 'Performance');ContainsCPU=($snapshot.Text -match '\bCPU\b');TextLength=$snapshot.Text.Length;SummarySelected=$snapshot.SummarySelected;HasDataControl=$snapshot.HasDataControl;TreeItems=$snapshot.TreeItems}
    }
})
$observations | ConvertTo-Json -Depth 7 | Set-Content (Join-Path $OutputDirectory 'WindowObservations.json') -Encoding UTF8
# Prove whether native Windows PowerShell's own Utility module exports this command.
try {Import-Module "$PSHOME\Modules\Microsoft.PowerShell.Utility\Microsoft.PowerShell.Utility.psd1" -Force -ErrorAction Stop;$available=Get-Command Get-FileHash -ErrorAction Stop;$result='Available after explicit Windows PowerShell Utility import: '+$available.Source} catch {$result=$_.Exception.ToString()}
$result | Set-Content (Join-Path $OutputDirectory 'ExplicitModuleProbe.txt') -Encoding UTF8
