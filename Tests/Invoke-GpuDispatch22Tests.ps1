param([Parameter(Mandatory=$true)][string]$ResultPath)
$ErrorActionPreference='Stop'
if($PSVersionTable.PSVersion.Major -eq 5){$env:PSModulePath="$env:WINDIR\System32\WindowsPowerShell\v1.0\Modules;${env:ProgramFiles}\WindowsPowerShell\Modules"}
$m=Import-Module (Join-Path (Split-Path $PSScriptRoot -Parent) 'Portable\LAPTOP SPEC\Scripts\InspectionRuntime.psm1') -Global -DisableNameChecking -PassThru
# Stop at the actual confirmation boundary: do not display dialogs or capture.
& $m {function script:Confirm-GpuMapping15($Record,$DeviceId,$Owner){throw ('CONFIRMATION REACHED: '+$DeviceId)}}
$r=[pscustomobject]@{DeviceEvidence=@([pscustomobject]@{Category='GPU';DeviceId='intel';Name='Intel(R) UHD Graphics 620'},[pscustomobject]@{Category='GPU';DeviceId='nvidia';Name='NVIDIA GeForce MX250'})}
$checks=0
foreach($id in @('intel','nvidia')){$message='';try{Invoke-DashboardCategoryCapture15 $r GPU $null {throw 'Must not enqueue before confirmation'} $true $id}catch{$message=$_.Exception.Message};if($message -ne ('CONFIRMATION REACHED: '+$id)){throw ('Selected GPU did not reach confirmation: '+$message)};$checks++}
$message='';try{Invoke-DashboardCategoryCapture15 $r GPU $null {} $true 'nonexistent'}catch{$message=$_.Exception.Message};if($message -ne 'No evidence targets selected for GPU'){throw 'Invalid target not rejected'};$checks++
[pscustomobject]@{Status='PASS';Runtime=$PSVersionTable.PSVersion.ToString();Passed=$checks;DialogsShown=$false;LiveInspectionModified=$false}|ConvertTo-Json|Set-Content $ResultPath