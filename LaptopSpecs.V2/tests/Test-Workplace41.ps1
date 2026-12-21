param([Parameter(Mandatory)][string]$ResultPath)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
$scripts=Join-Path $root 'scripts\Legacy\Scripts'
. (Join-Path $scripts 'Core.ps1')
. (Join-Path $scripts 'Collect.ps1')
. (Join-Path $root 'scripts\Collectors\Providers41.ps1')
$checks=New-Object 'Collections.Generic.List[string]'
function Check($Value,$Label){if(!$Value){throw $Label};$checks.Add($Label)}
Check ((Get-BatteryPresence41 @() $true) -eq 'Absent') 'No batteries'
Check ((Get-BatteryPresence41 @() $false) -eq 'QueryFailed') 'Failed query'
Check ((Get-BatteryPresence41 @(@{Name='UPS';PNPDeviceID='USB\123'}) $true) -eq 'ExternalOnly') 'UPS excluded'
Check ((Get-BatteryPresence41 @(@{PNPDeviceID='ACPI\PNP0C0A\Fixture'}) $true) -eq 'Present') 'ACPI battery'
Check ((Get-BatteryPresence41 @(@{Name='unknown'}) $true) -eq 'Unknown') 'Unresolved device'
$base=@{Name='Windows(R), Core edition';PartialProductKey='FAKE1';LicenseStatus=1;ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f';GracePeriodRemaining=55}
foreach($key in 'KMS','MAK','OEM','Retail'){
    $item=$base.Clone();$item.Description=@{KMS='VOLUME_KMSCLIENT';MAK='VOLUME_MAK';OEM='OEM:DM';Retail='RETAIL'}[$key]+' channel'
    $out=Get-LicenseFacts41 @($item)
    Check ($out.Channel -eq $key -and !$out.PartialProductKey) "Redacted channel $key"
    Check (($key -eq 'KMS') -eq ($out.RemainingMinutes -eq 55)) "Expiry $key"
}
$base.Name='Office';Check (!(Get-LicenseFacts41 @($base))) 'Ignore Office'
$Name='Storage';$DeploymentRoot=$root;$Nonce=[guid]::NewGuid().ToString('N');$started=[datetime]::UtcNow
$Output=[IO.Path]::GetFullPath($ResultPath)+'.'+$Nonce
$watch=[Diagnostics.Stopwatch]::StartNew()
$queries=[ordered]@{
    Media={[pscustomobject]@{IsInspectionMedia=$true;DiskNumber=2;Status='External inspection media identified'}}
    Disks={throw 'synthetic Get-Disk failure'}
    WmiDisks={
        foreach($i in 7,9,12,2,5,6,11){
            $bus=@{7='NVMe';9='SATA';12='RAID';2='USB';5='USB';6='Virtual';11='ATA'}[$i]
            [pscustomobject]@{Index=$i;InterfaceType=$bus;SerialNumber="fixture$i";Model="Fixture $i";Size=500000000000;MediaType='Fixed hard disk media';PNPDeviceID='SCSI\DISK';Ancestors='PCI\Fixture';AncestryStatus='Complete'}
        }
        Start-Sleep -Seconds 12
    }
    MsftDisks={[pscustomobject]@{Number=7;FriendlyName='Fixture 7';BusType='NVMe'}}
    PhysicalDisks={foreach($i in 7,11){[pscustomobject]@{DeviceId=55;SerialNumber="fixture$i";MediaType=$(if($i -eq 7){'SSD'}else{'HDD'})}}}
    WmiPartitions={[pscustomobject]@{DiskNumber=12;DriveLetter=$env:SystemDrive}}
    Volumes={}
}
$result=Invoke-Storage41 $queries 4
$inventory=$result.Data.Inventory
Check ($result.Status -eq 'Partial') 'Partial status on failed peer'
Check (@($result.ProviderDiagnostics|Where-Object Status -eq Timeout).Count -eq 1) 'Timeout recorded'
Check (@($result.ProviderDiagnostics|Where-Object Status -eq Failed).Count -eq 1) 'Independent provider failed'
Check (@($inventory|Where-Object Classification -eq Internal).Count -eq 4) 'Four internal drives streamed before timeout'
Check (($inventory|Where-Object Number -eq 7).StorageType -eq 'SSD') 'NVMe fallback'
Check (($inventory|Where-Object Number -eq 11).StorageType -eq 'HDD') 'Mechanical drive'
Check (($inventory|Where-Object Number -eq 2).DeviceKind -eq 'Inspection USB') 'Inspection USB'
Check (($inventory|Where-Object Number -eq 5).DeviceKind -eq 'External USB') 'Second USB'
Check (($inventory|Where-Object Number -eq 6).Classification -eq 'Virtual') 'Virtual disk'
Check (($inventory|Where-Object Number -eq 12).WindowsSystemDisk) 'RAID OS association'
Check (@(Get-ChildItem -Path "$Output.partial.*").Count -gt 0) 'Durable partial checkpoint'
# Scope all provider input to synthetic commands. Never enumerate the host.
function Get-CimInstance([string]$ClassName,$OperationTimeoutSec,$Filter){
    switch($ClassName){
        'Win32_ComputerSystem' {[pscustomobject]@{Manufacturer='Demo';Model='Demo desktop';PCSystemType=1}}
        'Win32_SystemEnclosure' {[pscustomobject]@{ChassisTypes=@(35)}}
        'Win32_Battery' {return}
        default {throw 'unavailable fixture'}
    }
}
foreach($kind in 'Identity','Battery'){
    $file="$ResultPath.$Nonce.$kind"
    & (Join-Path $root 'scripts\Collectors\Invoke-Collector.ps1') -Name $kind -Output $file -Nonce $Nonce -DeploymentRoot $root
    $reply=Get-Content -Raw -LiteralPath $file|ConvertFrom-Json
    Check ($reply.Nonce -eq $Nonce -and $reply.Collector -eq $kind) "Isolated $kind contract"
    if($kind -eq 'Battery'){Check ($reply.Observations.Presence -eq 'Absent') 'Confirmed absent via collector adapter'}
    else{Check ($reply.Observations.System.PCSystemType -eq 1 -and $reply.Observations.Enclosure.ChassisTypes[0] -eq 35 -and $reply.Status -eq 'Partial') 'System partial preserved'}
}
. (Join-Path $scripts 'ScreenshotCapture.ps1')
function Write-WorkerStage($stage){$null=$stage}
function Get-CaptureWindowDescription($hwnd){throw 'Synthetic window rejected'}
$rejected=$false
try{Start-WindowScreenshotJob ([IntPtr]12345) CPU Manual test 1 ([IntPtr]::Zero) @{Supervised41=$true}}catch{$rejected=$_.Exception.Message -like '*Synthetic window rejected*';if(!$rejected){throw}}
Check $rejected 'Isolated inline window check fails closed'
[pscustomobject]@{Passed=$checks.Count;Checks=$checks.ToArray();HostVersion=$PSVersionTable.PSVersion.ToString();Synthetic=$true}|ConvertTo-Json|Set-Content -LiteralPath $ResultPath -Encoding UTF8
