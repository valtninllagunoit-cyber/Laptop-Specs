param([Parameter(Mandatory=$true)][string]$ResultPath)
$ErrorActionPreference='Stop'
$project=Split-Path $PSScriptRoot -Parent
$old=Join-Path $project 'Build\Release-52b39309\LAPTOP SPEC\Scripts'
. (Join-Path $old 'Core.ps1')
. (Join-Path $old 'Collect.ps1')
$queries=[ordered]@{
    WmiDisks={[pscustomobject]@{Index=7;Model='Synthetic comparison disk';Size=512000000000};Start-Sleep -Seconds 30}
    Disks={throw 'Synthetic provider failure'}
}
$clock=[Diagnostics.Stopwatch]::StartNew()
$before=Invoke-StorageCollection @{} 8 $queries
$beforeTime=$clock.Elapsed.TotalSeconds
Import-Module (Join-Path $project 'Portable\LAPTOP SPEC\Scripts\InspectionRuntime.psm1') -Global -DisableNameChecking -Force
$clock.Restart()
$after=& (Get-Module InspectionRuntime) {param($Queries) Invoke-StorageCollection @{} 8 $Queries} $queries
$afterTime=$clock.Elapsed.TotalSeconds
if(@($before.Data.WmiDisks).Count -ne 0 -or @($after.Data.WmiDisks).Count -ne 1){throw 'Storage comparison did not demonstrate the expected buffering/streaming distinction'}
[pscustomobject]@{Runtime=$PSVersionTable.PSVersion.ToString();Fixture='Same emitted disk, then a stalled provider; peer failure; eight-second global deadline';BaselineBuild='52b39309';BeforeSeconds=[math]::Round($beforeTime,3);BeforeStatus=$before.Status;BeforePreservedDisks=@($before.Data.WmiDisks).Count;AfterSeconds=[math]::Round($afterTime,3);AfterStatus=$after.Status;AfterPreservedDisks=@($after.Data.WmiDisks).Count;PhysicalHardwareTest=$false} | ConvertTo-Json | Set-Content -LiteralPath $ResultPath -Encoding UTF8
Get-Content -LiteralPath $ResultPath
