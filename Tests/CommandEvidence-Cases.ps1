$registration=Get-RegistrationIndicators "AzureAdJoined : NO`r`n DomainJoined : YES`r`n MdmUrl : https://example.invalid/`r`nWorkplaceJoined : NO"
Assert ($registration.AzureAdJoined -eq 'NO' -and $registration.DomainJoined -eq 'YES') 'Registration flags parsed without inferring cloud state'
Assert ($registration.EnterpriseJoined -eq 'Not reported') 'Absent registration flags are not invented'
Assert ($registration.MdmUrl -eq 'Present (does not prove enrollment)') 'MDM URL presence is not enrollment certification'
Assert ($registration.Interpretation -match 'Autopilot cloud registration NOT VERIFIED') 'Autopilot remains unverified'
$pages=@(Split-CommandEvidencePages ('a'*201) 40 5)
Assert ($pages.Count -eq 2 -and (($pages -join '').Replace("`r`n",'')).Length -eq 201) 'Long output pagination preserves every character'
Assert ((Get-InspectionPrivilege).Level -in @('Standard user','Administrator')) 'Privilege detection records current token without elevation'
$rejected=$false;try {Get-CommandEvidenceData 'arbitrary command'} catch {$rejected=$true}
Assert $rejected 'Command allowlist rejects arbitrary technician commands'
$target=Get-Phase12Targets | Where-Object {$_.Category -eq 'RemoteManagement'}
Assert ($target.FileName -eq '10_Remote_Management.png') 'Registration evidence has a distinct labeled manifest category'
$forged=[pscustomobject]@{Source='Actual command output in reviewed read-only output view';Mode='Manual';WindowProvenance=[pscustomobject]@{CaptureMethod='PrintWindow: actual read-only command output view';TechnicianPageReviewed=$false}}
Assert (!(Test-CommandCaptureProvenance $forged)) 'Source label alone cannot bypass command privacy and provenance checks'
$unknown=[pscustomobject]@{Raw=@{};CollectionResults=@()}
$rejected=$false;try {Get-CommandEvidenceData CPU $unknown} catch {$rejected=$true}
Assert $rejected 'Absent collected hardware is not replaced by fabricated command evidence'
