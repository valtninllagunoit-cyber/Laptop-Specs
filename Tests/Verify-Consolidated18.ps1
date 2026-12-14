$ErrorActionPreference='Stop'
if($PSVersionTable.PSVersion.Major -eq 5){$env:PSModulePath="$env:WINDIR\System32\WindowsPowerShell\v1.0\Modules;${env:ProgramFiles}\WindowsPowerShell\Modules"}
$root=Join-Path (Get-Location) 'Build\Release-0338e479\LAPTOP SPEC'
Import-Module (Join-Path $root 'Scripts\InspectionRuntime.psm1') -Global -DisableNameChecking
Assert-PortablePackageIntegrity $root
$audit=Get-Content Tests\Current-Consolidated-Audit.txt
foreach($tag in @('PS51','PS7')){$r=Get-Content (Join-Path $audit ($tag+'-Consolidated18.json')) -Raw|ConvertFrom-Json;Assert-ReportIntegrity13 $r.FictionalReport}
'Consolidated package and both combined fixture reports verified: '+$PSVersionTable.PSVersion