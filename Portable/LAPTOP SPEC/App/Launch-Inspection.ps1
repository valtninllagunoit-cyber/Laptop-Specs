# One UAC request for the complete application. ValidateOnly never collects hardware.
param([switch]$Limited,[switch]$Elevated,[switch]$ValidateOnly,[string]$ValidationDirectory)
$ErrorActionPreference='Stop'
$scripts=Join-Path (Split-Path $PSScriptRoot -Parent) 'Scripts'
. (Join-Path $scripts 'Safety.ps1')
. (Join-Path $scripts 'CommandEvidence.ps1')
$packageVersion=Assert-PortablePackageIntegrity (Split-Path $PSScriptRoot -Parent)
$privilege=Get-InspectionPrivilege
if ($Elevated -and $privilege.Level -ne 'Administrator') {Write-Error 'Elevated launch did not receive an Administrator token. Inspection was not started.';exit 1}
if (!$Limited -and $privilege.Level -ne 'Administrator') {
    $arguments='-NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File "'+$PSCommandPath+'" -Elevated'
    if ($ValidateOnly) {$arguments+=' -ValidateOnly'}
    if ($ValidationDirectory) {$arguments+=' -ValidationDirectory "'+$ValidationDirectory+'"'}
    try {
        $child=Start-Process -FilePath (Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe') -Verb RunAs -ArgumentList $arguments -WorkingDirectory $PSScriptRoot -PassThru -Wait
        exit $child.ExitCode
    } catch {
        Write-Warning ('Administrator launch failed or was declined: '+$_.Exception.Message)
        if ($ValidateOnly) {exit 1223}
        Add-Type -AssemblyName System.Windows.Forms
        $answer=[Windows.Forms.MessageBox]::Show('Administrator launch was declined or failed. Start limited mode? Hardware queries may be unavailable and elevated Task Manager navigation may fail. No security settings will be changed.','Inspection not elevated','YesNo','Warning')
        if ($answer -ne 'Yes') {exit 1223}
        $Limited=$true
    }
}
if ($ValidateOnly) {
    if (!$ValidationDirectory) {throw 'ValidateOnly requires a new test directory under project Samples'}
    $appRoot=Split-Path $PSScriptRoot -Parent
    if (Test-Path -LiteralPath (Join-Path $appRoot 'Package Manifest.json')) {$allowedRoot=Join-Path $appRoot 'Logs'}
    else {$project=Split-Path (Split-Path $appRoot -Parent) -Parent;$allowedRoot=Join-Path $project 'Samples'}
    $allowed=[IO.Path]::GetFullPath($allowedRoot).TrimEnd('\')+'\'
    $target=[IO.Path]::GetFullPath($ValidationDirectory)
    if (!$target.StartsWith($allowed,[StringComparison]::OrdinalIgnoreCase)) {throw 'Launcher validation output must be inside development Samples or the packaged application Logs folder'}
    Assert-NoRedirection $target
    if (Test-Path -LiteralPath $target) {throw 'Use a new launcher validation directory; existing evidence is never replaced'}
    $null=New-Item -ItemType Directory -Path $target
    $job=$null
    try {
        $job=Start-Job -ArgumentList $scripts -ScriptBlock {param($Scripts) . (Join-Path $Scripts 'CommandEvidence.ps1');Get-InspectionPrivilege}
        if (!(Wait-Job $job -Timeout 20)) {throw 'Launcher validation child process timed out'}
        $workerPrivilege=Receive-Job $job -ErrorAction Stop
        if ($privilege.Level -eq 'Administrator' -and $workerPrivilege.Level -ne 'Administrator') {throw 'Collection worker did not inherit Administrator token'}
    } finally {if ($job) {Stop-Job $job -ErrorAction SilentlyContinue;Remove-Job $job -Force -ErrorAction SilentlyContinue}}
    [pscustomobject]@{Privilege=$privilege;WorkerPrivilege=$workerPrivilege;PowerShell=$PSVersionTable.PSVersion.ToString();ProcessId=$PID;Limited=[bool]$Limited;HardwareCollectionStarted=$false;Time=(Get-Date).ToUniversalTime().ToString('o')} | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $target 'Launcher Validation.json') -Encoding UTF8
    exit 0
}
& (Join-Path $PSScriptRoot 'Start-Inspection.ps1') -LimitedMode:$Limited
