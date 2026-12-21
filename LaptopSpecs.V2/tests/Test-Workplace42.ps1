param([Parameter(Mandatory)][string]$ResultPath)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
. "$root\scripts\Legacy\Scripts\Core.ps1"
. "$root\scripts\Legacy\Scripts\Battery.ps1"
. "$root\scripts\Collectors\AdvancedDisplay3.ps1"
$checks=New-Object 'Collections.Generic.List[string]'
function Check($value,$label){if(!$value){throw $label};$checks.Add($label)}
function Get-CimInstance([string]$ClassName,$OperationTimeoutSec,$Filter,$Namespace){
    switch($ClassName){
        'Win32_Battery' {
            if($scenario -eq 'failed'){throw 'Fixture offline'}
            if($scenario -eq 'ups'){[pscustomobject]@{PNPDeviceID='HID\UPS';Name='UPS'}}
        }
        'Win32_PnPEntity' {
            if($scenario -in 'acpi','failed','stale'){[pscustomobject]@{Present=($scenario -ne 'stale');PNPDeviceID='ACPI\PNP0C0A\0';Name='Pack'}}
        }
        'BatteryStaticData' {
            if($scenario -eq 'static'){[pscustomobject]@{Active=$true;InstanceName='ACPI\PNP0C0A\0_0';DesignedCapacity=50000}}
        }
        default {throw 'Unexpected provider'}
    }
}
foreach($scenario in 'empty','failed','acpi','stale','static','ups'){
    $nonce=[guid]::NewGuid().ToString('N')
    $file="$ResultPath.$nonce"
    & "$root\scripts\Collectors\Invoke-Collector.ps1" -Name Battery -Nonce $nonce -Output $file -DeploymentRoot $root
    $reply=Get-Content -LiteralPath $file -Raw|ConvertFrom-Json
    $expected=switch($scenario){'ups'{'ExternalOnly'} 'stale'{'Absent'} 'empty'{'Absent'} 'acpi'{'InterfaceOnly'} 'failed'{'InterfaceOnly'} default{'Present'}}
    Check ($reply.Observations.Presence -eq $expected -and $reply.Status -eq 'Complete') "CIM fallback $scenario"
    Check ($reply.Provenance.Providers.Count -ge 2) "Fallback trace $scenario"
}
$html='<html>Battery report</html>'
$xml='<BatteryReport xmlns="urn:fixture"><Batteries><Battery><DesignCapacity>50000</DesignCapacity><FullChargeCapacity>40100</FullChargeCapacity><CycleCount>127</CycleCount></Battery></Batteries></BatteryReport>'
$report=Read-BatteryArtifacts $html $xml 0 0
Check ($report.Status -eq 'Complete' -and $report.Batteries[0].HealthPercent -eq 80.2 -and $report.Batteries[0].CycleCount -eq 127) 'Capacity ratio and cycles'
$bad=Read-BatteryArtifacts $html ($xml.Replace('127','-').Replace('50000','4294967295')) 0 0
Check ($bad.Status -eq 'Partial' -and $null -eq $bad.Batteries[0].HealthPercent -and $bad.Batteries[0].CycleCount -eq 'Not Available') 'Unknown values never create a health percentage'
Check ((Read-BatteryArtifacts '' $xml 1 0).Batteries[0].HealthPercent -eq 80.2) 'Preserve XML if HTML failed'
function Start-Process([string]$FilePath,[switch]$PassThru){
    if($PassThru){throw 'CannotStarttheProcess'}
    $script:dispatched=$FilePath
}
foreach($link in 'ms-settings:display-advanced','ms-settings:activation'){
    $script:dispatched=''
    Open-SettingsPage42 $link
    Check ($script:dispatched -eq $link) "Shell activation without process handle $link"
}
$proof=Get-AdvancedDisplayFields3 @('Advanced display settings','Desktop resolution','Active signal resolution','1920 x 1080','Refresh rate (Hz)','60,01 Hz','Display 3: Connected to Demo')
Check ((Test-SelectedScreen4 $proof 3) -and $proof.Contains('60,01 Hz')) 'Advanced display combined proof'
Check (!(Test-SelectedScreen4 $proof 1)) 'Reject wrong display'
$failed=$false
try{Get-AdvancedDisplayFields3 @('Display','Advanced display','1920 x 1080','60 Hz','Display 1: Connected to Demo')}catch{$failed=$true}
Check $failed 'General display with navigation link is insufficient'
[pscustomobject]@{Passed=$checks.Count;Checks=$checks.ToArray();PowerShell=$PSVersionTable.PSVersion.ToString();Synthetic=$true}|ConvertTo-Json|Set-Content -LiteralPath $ResultPath -Encoding UTF8
