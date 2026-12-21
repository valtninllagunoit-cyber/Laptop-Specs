param(
    [ValidateSet('Identity','Cpu','Memory','Storage','Windows','Graphics','Management','Battery','Hardware')][string]$Name,
    [Parameter(Mandatory=$true)][string]$Output,
    [Parameter(Mandatory=$true)][ValidatePattern('^[a-f0-9]{32}$')][string]$Nonce,
    [Parameter(Mandatory=$true)][string]$DeploymentRoot
)
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
[Console]::OutputEncoding=New-Object Text.UTF8Encoding $false
$started=[datetime]::UtcNow
$watch=[Diagnostics.Stopwatch]::StartNew()
$scripts=Join-Path $PSScriptRoot '..\Legacy\Scripts'
. (Join-Path $scripts 'Core.ps1')
. (Join-Path $scripts 'Collect.ps1')
. (Join-Path $scripts 'Battery.ps1')
$result=$null
try {
    $definitions=Get-CollectionDefinitions
    if(!$definitions.Contains($Name)){throw 'Unsupported collector'}
    . (Join-Path $PSScriptRoot 'Providers41.ps1')
    . (Join-Path $PSScriptRoot 'Licensing45.ps1')
    # D3: script start to libraries loaded (dot-sourcing and script scanning).
    $librariesSeconds=$watch.Elapsed.TotalSeconds
    # Alpha 5.3: tells the supervisor this host has read its scripts from the media (stdout is not the result transport).
    [Console]::Out.WriteLine('LAPTOPSPECS-LIBRARIES-LOADED');[Console]::Out.Flush()
    $script:issues=New-Object 'Collections.Generic.List[string]'
    $providers=New-Object 'Collections.Generic.List[object]'
    function Read-Observation($Label,[scriptblock]$Query) {
        Write-ProviderEvent41 $Label Started
        $offset=$watch.Elapsed.TotalSeconds
        $state='Complete'
        try {
            $value=& $Query
            if($null -eq $value){$state='Empty'}
        } catch {$state=Get-LicenseFailure45 $_.Exception;$value=$null}
        Write-ProviderEvent41 $Label $state
        if($state -ne 'Complete'){$script:issues.Add("$Label $state")}
        $providers.Add([pscustomobject]@{Provider=$Label;Status=$state;OffsetSeconds=$offset;DurationSeconds=$watch.Elapsed.TotalSeconds-$offset})
        if($state -eq 'Complete' -and $Label -in 'System identity','Windows version'){
            $field=if($Label -eq 'System identity'){'System'}else{'OS'}
            Save-Partial41 @{$field=$value} $providers.ToArray()
        }
        return $value
    }
    if($Name -eq 'Storage'){$result=Invoke-Storage41}
    else{
        if($Name -eq 'Battery'){
            $rows=@(Read-Observation 'System batteries' {Get-CimInstance Win32_Battery -OperationTimeoutSec 6 | Select-Object PNPDeviceID,Name,DesignCapacity,FullChargeCapacity,EstimatedChargeRemaining,BatteryStatus} | Where-Object {$_})
            $presence=Get-BatteryPresence41 $rows ($providers[0].Status -in 'Complete','Empty')
            if($presence -in 'Absent','ExternalOnly'){$script:issues.Clear()}
            # Empty Win32_Battery is not proof that an ACPI pack is missing.
            if($presence -ne 'Present'){
                $acpi=@(Read-Observation 'ACPI system battery' {Get-CimInstance Win32_PnPEntity -Filter "PNPClass='Battery'" -OperationTimeoutSec 5 |
                    Where-Object {$_.Present -eq $true -and $_.PNPDeviceID -match '^ACPI\\(PNP0C0A|BAT)' } | Select-Object PNPDeviceID,Name})
                if((Get-BatteryPresence41 $acpi $true) -eq 'Present'){$presence='InterfaceOnly'}
                else {
                    $static=@(Read-Observation 'ACPI battery static data' {Get-CimInstance -Namespace root\wmi -ClassName BatteryStaticData -OperationTimeoutSec 5 |
                        Where-Object {$_.Active -eq $true -and $_.InstanceName -match '^ACPI\\(PNP0C0A|BAT)'} |
                        Select-Object DesignedCapacity} | Where-Object {$_})
                    if($static.Count){$presence='Present'}
                }
                # Optional probes have their own provenance. Do not turn an empty desktop into a failure.
                if($presence -in 'Present','Absent','ExternalOnly','InterfaceOnly'){$script:issues.Clear()}
            }
            if($presence -in 'QueryFailed','Unknown'){$script:issues.Add('Internal battery presence unverified')}
            $data=@{Presence=$presence;BatteryStatus=$presence;Current=@($rows|Select-Object Name,DesignCapacity,FullChargeCapacity,EstimatedChargeRemaining,BatteryStatus)}
        }else{
            $data=& $definitions[$Name] @{PrivacyPolicyExplicit=$true;AllowNativeReports=$false}
            if($Name -eq 'Windows'){
                $data.Activation=@(Read-Observation 'Windows activation' {Read-InstalledLicense45 $data.ReleaseInfo.EditionID} | Where-Object {$_})
                if($data.Activation.Selection -contains 'Ambiguous'){$script:issues.Add('Multiple matching Windows licenses')}
                $data.EmbeddedOemKey=Read-Observation 'Embedded OEM presence' {Read-OemPresence45}
                # Alpha 5.1: record how the firmware key query ended, so a failed or timed-out query is never read as
                # confirmed absence. Presence only; the key value is never stored, logged or returned.
                $oemProvider=@($providers|Where-Object {$_.Provider -eq 'Embedded OEM presence'})[-1]
                $data.EmbeddedOemKeyQuery=switch($oemProvider.Status){'Complete'{'Completed'} 'Empty'{'Property unavailable'} 'Timeout'{'Timed out'} default{'Failed'}}
                if(!$data.EmbeddedOemKey){$data.EmbeddedOemKey='Unable to determine'}
            }
        }
        $result=[pscustomobject]@{Data=$data;ProviderDiagnostics=$providers.ToArray();Status=$(if($script:issues.Count){'Partial'}else{'Complete'});Error=($script:issues.ToArray() -join ', ');Privilege=Get-InspectionPrivilege}
    }
    if($Name -eq 'Graphics' -and $result.Data){
        try {
            Add-Type -AssemblyName System.Windows.Forms
            $screens=@([Windows.Forms.Screen]::AllScreens)
            $numbers=@($screens | ForEach-Object {if($_.DeviceName -match '^\\\\\.\\DISPLAY([1-9]\d*)$'){[int]$Matches[1]}} | Sort-Object -Unique)
            if($numbers.Count -eq $screens.Count){
                $result.Data['ActiveDisplayNumbers']=$numbers
            } else {throw 'Display identifiers unavailable'}
        } catch {
            $result.Data['DisplayEnumerationWarning']='All-display coverage unverified'
        }
    }
    $envelope=[ordered]@{SchemaVersion=1;Nonce=$Nonce;Collector=$Name;Status=$result.Status;StartedUtc=$started.ToString('o');CompletedUtc=[datetime]::UtcNow.ToString('o');DurationSeconds=$watch.Elapsed.TotalSeconds;TimedOut=($result.Error -match 'Timeout|deadline');Observations=$result.Data;Warnings=@($result.Error | Where-Object {$_});Errors=@();Provenance=@{Engine='Existing v1.6.4 collectors';PowerShell=$PSVersionTable.PSVersion.ToString();Privilege=$result.Privilege;Providers=$result.ProviderDiagnostics;LibrariesSeconds=$librariesSeconds}}
} catch {
    $envelope=[ordered]@{SchemaVersion=1;Nonce=$Nonce;Collector=$Name;Status='Unavailable';StartedUtc=$started.ToString('o');CompletedUtc=[datetime]::UtcNow.ToString('o');DurationSeconds=$watch.Elapsed.TotalSeconds;TimedOut=$false;Observations=$null;Warnings=@();Errors=@('Collector failed before a complete result');Provenance=@{Engine='v1.6.4 adapter';PowerShell=$PSVersionTable.PSVersion.ToString()}}
}
$json=$envelope | ConvertTo-Json -Depth 35
$temp=$Output+'.pending'
[IO.File]::WriteAllText($temp,$json,(New-Object Text.UTF8Encoding $false))
[IO.File]::Move($temp,$Output)
