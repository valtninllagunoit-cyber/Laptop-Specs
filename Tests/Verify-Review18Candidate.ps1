$ErrorActionPreference='Stop'
if($PSVersionTable.PSVersion.Major -eq 5){$env:PSModulePath="$env:WINDIR\System32\WindowsPowerShell\v1.0\Modules;${env:ProgramFiles}\WindowsPowerShell\Modules"}
Import-Module '.\Portable\LAPTOP SPEC\Scripts\InspectionRuntime.psm1' -Global -DisableNameChecking
Assert-PortablePackageIntegrity (Join-Path (Get-Location) 'Build\Release-c0ecc7ab\LAPTOP SPEC')
foreach($name in @('PS51-first.json','PS7-first.json')){$result=Get-Content (Join-Path 'Evidence\ReviewStreamline-f6ce2fe9' $name) -Raw|ConvertFrom-Json;Assert-ReportIntegrity13 $result.FictionalReport}
'Package and both saved fictional reports verified in runtime '+$PSVersionTable.PSVersion