param([Parameter(Mandatory=$true)][string]$ResultPath)
$ErrorActionPreference='Stop'
if($PSVersionTable.PSVersion.Major -eq 5){$env:PSModulePath="$env:WINDIR\System32\WindowsPowerShell\v1.0\Modules;${env:ProgramFiles}\WindowsPowerShell\Modules"}
Import-Module (Join-Path (Split-Path $PSScriptRoot -Parent) 'Portable\LAPTOP SPEC\Scripts\InspectionRuntime.psm1') -Global -DisableNameChecking
$r=[pscustomobject]@{InspectionId='priority-fixture';DeviceEvidence=@();Screenshots=@{Entries=@('RemoteManagement','Security','Memory','CPU'|ForEach-Object{[pscustomobject]@{Category=$_;Captures=@();Reason='Fixture missing'}})}}
$tasks=@(Get-MissingEvidenceTasks15 $r)
if($tasks.Category -contains 'Security'){throw 'Optional security became missing requirement'}
$plan=@(Get-RetryPlan15 $r)
if($plan[0].Category -ne 'CPU' -or $plan[1].Category -ne 'Memory' -or $plan[-1].Category -ne 'RemoteManagement'){throw 'Recovery priority incorrect'}
if((Get-EvidenceRecoverySummary19 $r) -notmatch 'HARDWARE EVIDENCE FIRST: CPU; Memory'){throw 'Dashboard priority summary missing'}
if((Get-EvidencePriority19 GPU) -ge (Get-EvidencePriority19 RemoteManagement)){throw 'GPU not prioritized'}
[pscustomobject]@{Status='PASS';Passed=4;Runtime=$PSVersionTable.PSVersion.ToString();LiveCapture=$false}|ConvertTo-Json|Set-Content $ResultPath