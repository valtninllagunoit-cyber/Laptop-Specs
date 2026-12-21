param([Parameter(Mandatory=$true)][string]$ResultPath)
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'scripts\Legacy\Scripts\RegistrationPresentation.ps1')
$checks=New-Object Collections.Generic.List[string]
function Check($value,$name){if(!$value){throw $name};$checks.Add($name)}
function Section($name,$body){"+-------------------------------------+`n| $name |`n+-------------------------------------+`n$body`n"}
$text=(Section 'Device State' "AzureAdJoined : NO`nDomainJoined : YES")+(Section 'User State' "WorkplaceJoined : YES`nWorkAccountCount : 2")+(Section 'SSO State' 'AzureAdPrt : NO')+(Section 'Work Account 1' 'TenantName : SYNTHETIC-PRIVATE')+(Section 'Ngc Prerequisite Check' 'PreReqResult : SYNTHETIC')
$pages=@(Split-RegistrationEvidencePages $text 116 42)
Check ($pages[0].Role -eq 'PrimaryRegistration') 'Primary registration is first'
Check ($pages[0].Text -match 'Device State' -and $pages[0].Text -match 'User State' -and $pages[0].Text -match 'SSO State') 'Three actual state sections fit together when practical'
Check ($pages[0].Text.StartsWith('+')) 'Primary begins with original Device State header'
Check ($pages[1].Role -eq 'AdditionalRegistration') 'Additional registration precedes diagnostics'
Check ($pages[-1].Role -eq 'SupplementalDiagnostics') 'Diagnostics explicitly supplemental'
Check (($pages.Text -join "`n") -match 'SYNTHETIC-PRIVATE') 'Additional actual output not discarded'
$small=@(Split-RegistrationEvidencePages $text 45 5)
Check (@($small|Where-Object {@($_.Text -split "`n").Count -gt 5}).Count -eq 0) 'Small viewport bounded pagination'
Check (@($small|Where-Object {$_.Role -eq 'PrimaryRegistration'}).Count -eq 1) 'Only one primary; continuations clearly additional'
$original=@(($text -replace "`r",'') -split "`n"|Where-Object {$_ -match '\S'})
$recovered=@(($small.Text -join "`n") -split "`n")
Check (($original -join "`n") -eq ($recovered -join "`n")) 'All nonblank actual source lines preserved in order'
$unparsed=@(Split-RegistrationEvidencePages 'SYNTHETIC UNRECOGNIZED OUTPUT' 100 30)
Check ($unparsed[0].Role -ne 'PrimaryRegistration') 'Unknown format never claims primary state sections'
$empty=@(Split-RegistrationEvidencePages '' 100 30)
Check ($empty.Count -eq 0) 'Empty output creates no pretend evidence'
$rejected=$false;try{Split-RegistrationEvidencePages $text 20 30}catch{$rejected=$true}
Check $rejected 'Unreadable viewport rejected'
[pscustomobject]@{Host=$PSVersionTable.PSVersion.ToString();Passed=$checks.Count;Failed=0;Skipped=0;Checks=@($checks);Scope='Synthetic text pagination only; no screenshot, native command, approval or hardware capture'}|ConvertTo-Json -Depth 5|Set-Content -LiteralPath $ResultPath -Encoding UTF8
