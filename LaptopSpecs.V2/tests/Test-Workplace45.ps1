param([Parameter(Mandatory=$true)][string]$ResultPath)
$ErrorActionPreference='Stop'
$base=Join-Path $PSScriptRoot '..\scripts'
. (Join-Path $base 'Collectors\Licensing45.ps1')
. (Join-Path $base 'Legacy\Scripts\ProductionCapture.ps1')
. (Join-Path $base 'Legacy\Scripts\ScreenshotCapture.ps1')
$checks=New-Object 'Collections.Generic.List[string]'
function Confirm-Result($condition,$label){if(!$condition){throw $label};$checks.Add($label)}
function New-LicenseFixture($sku='Professional'){
    [pscustomobject]@{ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f';LicenseFamily=$sku;Name="Windows(R), $sku edition";LicenseIsAddon=$false;Description='OEM_DM';LicenseStatus=0;GracePeriodRemaining=0;PartialProductKey=$null}
}
$row=New-LicenseFixture
$office=New-LicenseFixture
$office.ApplicationID='unrelated'
$addon=New-LicenseFixture
$addon.LicenseIsAddon=$true
$homeSku=New-LicenseFixture Core
$homeSku.PartialProductKey='fixture'
$homeSku.LicenseStatus=1
$projected=Select-InstalledLicense45 @($office,$addon,$homeSku,$row) Professional
Confirm-Result ($null -ne $projected -and $projected.LicenseStatus -eq 0) 'Keyless installed edition survives unrelated products'
Confirm-Result ($projected.Channel -eq 'OEM') 'OEM channel'
Confirm-Result (!(Select-InstalledLicense45 @($office,$addon,$homeSku) Professional)) 'No matching product'
Confirm-Result ((Select-InstalledLicense45 @($row,$row) Professional).Selection -eq 'Ambiguous') 'Ambiguity remains unresolved'
$other=New-LicenseFixture
$other.PartialProductKey='fixture-only'
$other.Description='VOLUME_KMSCLIENT'
Confirm-Result ((Select-InstalledLicense45 @($row,$other) Professional).Channel -eq 'KMS') 'Installed KMS projection'
foreach($label in 'Not active','Activation state: Not activated','Windows is not activated',"Windows isn't activated"){
    Confirm-Result ((Get-ActivationState45 @($label)) -eq 'Not active') "Inactive label $label"
    Confirm-Result (Test-Phase12Readiness Activation @{Text="Activation $label"} @{}) "Inactive readiness $label"
}
Confirm-Result ((Get-ActivationState45 @('Active','Not active')) -eq 'Conflicting') 'Contradictory UI labels'
Confirm-Result ((Get-ActivationState45 @('Activation state, Active')) -eq 'Active') 'Active UI label'
Confirm-Result (Test-ActivationPrivateText45 'Change product key') 'Sensitive control exclusion'
Confirm-Result ((Get-LicenseFailure45 ([TimeoutException]::new())) -eq 'Timeout') 'Timeout classification'
Confirm-Result ((Get-LicenseFailure45 ([Exception]::new('denied'))) -eq 'Failed') 'Failure classification'
$mode45='Present'
function Get-CimInstance($ClassName,$Filter,$Property,$OperationTimeoutSec,$ErrorAction){
    if($ClassName -eq 'Win32_OperatingSystem'){return [pscustomobject]@{Caption='Synthetic';BuildNumber='100'}}
    if($mode45 -eq 'Timeout'){throw [TimeoutException]::new()}
    if($mode45 -eq 'Denied'){throw 'denied'}
    if($ClassName -eq 'SoftwareLicensingProduct'){
        if($OperationTimeoutSec -ne 7 -or $Filter -notmatch 'ApplicationID'){throw 'bad product query'}
        return @($row,$other,$homeSku,$addon)
    }
    if($ClassName -ne 'SoftwareLicensingService' -or $OperationTimeoutSec -ne 5 -or $Property -ne 'OA3xOriginalProductKey'){throw 'bad service query'}
    [pscustomobject]@{OA3xOriginalProductKey=$(if($mode45 -eq 'Present'){'fixture-presence-marker'})}
}
function Get-ItemProperty($LiteralPath,$Name,$ErrorAction){[pscustomobject]@{EditionID='Professional';DisplayVersion='Synthetic'}}
$dir=New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N')))
foreach($mode45 in 'Present','Absent','Denied','Timeout'){
    $out=Join-Path $dir.FullName "$mode45.json"
    & (Join-Path $base 'Collectors\Invoke-Collector.ps1') -Name Windows -Output $out -Nonce ([guid]::NewGuid().ToString('N')) -DeploymentRoot $base
    $raw=Get-Content -LiteralPath $out -Raw
    $data=$raw|ConvertFrom-Json
    Confirm-Result ($raw -notmatch 'fixture-presence-marker|fixture-only|PartialProductKey|OA3xOriginalProductKey') "No licensing secrets $mode45"
    $expected=switch($mode45){Present{'Detected'} Absent{'Not detected'} default{'Unable to determine'}}
    Confirm-Result ($data.Observations.EmbeddedOemKey -eq $expected) "Service projection $mode45"
    if($mode45 -in 'Present','Absent'){Confirm-Result ($data.Observations.Activation[0].Channel -eq 'KMS') "Real adapter projection $mode45"}
    else{Confirm-Result ($data.Status -eq 'Partial' -and $data.TimedOut -eq ($mode45 -eq 'Timeout')) "Partial Windows $mode45"}
}
$mode45='Timeout'
$out=Join-Path $dir.FullName 'failed-probes.json'
& (Join-Path $base 'Collectors\Invoke-Collector.ps1') -Name Battery -Output $out -Nonce ([guid]::NewGuid().ToString('N')) -DeploymentRoot $base
$failedProbes=Get-Content -LiteralPath $out -Raw|ConvertFrom-Json
Confirm-Result ($failedProbes.Observations.Presence -eq 'QueryFailed' -and $failedProbes.TimedOut) 'Timeout classification cannot imply absent battery'
[pscustomobject]@{Passed=$checks.Count;Checks=$checks.ToArray();PowerShell=$PSVersionTable.PSVersion.ToString();Synthetic=$true}|ConvertTo-Json|Set-Content -LiteralPath $ResultPath -Encoding UTF8
