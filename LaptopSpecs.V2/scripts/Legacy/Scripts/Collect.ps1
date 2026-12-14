# Isolated bounded jobs, with per-field issues and retained partial observations.
function Get-InspectionEnvironment {
    $windows = $null
    try {
        $windows = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
    } catch {
        # Hardware collection can continue when the registry observation is unavailable.
    }
    [pscustomobject]@{
        PowerShellVersion = $PSVersionTable.PSVersion.ToString()
        PowerShellEdition = $PSVersionTable.PSEdition
        WindowsRelease = $windows.DisplayVersion
        WindowsBuild = $windows.CurrentBuildNumber
        WindowsBuildRevision = $windows.UBR
        WindowsEditionId = $windows.EditionID
        WindowsSource = if ($windows) {'Windows CurrentVersion registry'} else {'Unavailable'}
        ProcessBitness = [IntPtr]::Size*8
        OperatingSystemVersion = [Environment]::OSVersion.Version.ToString()
        ObservedAt = [datetime]::UtcNow.ToString('o')
    }
}

function Start-CollectionTaskJob([scriptblock]$Work,$Arguments) {
        Start-Job -ArgumentList @($Work.ToString(),$Arguments,$PSScriptRoot) -ScriptBlock {
            param($Text,$TaskArguments,$Scripts)
            $ErrorActionPreference='Stop'
            . (Join-Path $Scripts 'Core.ps1'); . (Join-Path $Scripts 'Battery.ps1')
            . (Join-Path $Scripts 'Collect.ps1')
            if ($TaskArguments.Count -and $TaskArguments[0].OutputVolumeId) {Register-PortableOutputAnchor $TaskArguments[0].Reports $TaskArguments[0].OutputVolumeId}
            $script:issues=New-Object 'System.Collections.Generic.List[string]'
            function Read-Observation($Label,[scriptblock]$Query) {
                try {
                    $value=& $Query
                    if ($null -eq $value -or @($value).Count -eq 0) {$script:issues.Add("${Label}: Not Available or Not Detected")}
                    return $value
                } catch {$script:issues.Add("${Label}: Not Available - $($_.Exception.Message)"); return $null}
            }
            $data=& ([scriptblock]::Create($Text)) @TaskArguments
            $status='Complete'
            if ($script:issues.Count) {$status='Partial'}
            if ($data.Status -in @('Partial','Unavailable')) {$status=$data.Status}
            [pscustomobject]@{Data=$data;Status=$status;Privilege=(Get-InspectionPrivilege);Issues=@($script:issues.ToArray())+@($data.Issues | Where-Object {$_})}
        }
}
function Invoke-CollectionTask($Name,[scriptblock]$Work,$Arguments=@(),[int]$TimeoutSeconds=25) {
    if ($Name -eq 'Storage') {return Invoke-StorageCollection $Arguments[0] $TimeoutSeconds}
    $job=$null;$collectionStarted=(Get-Date).ToUniversalTime().ToString('o')
    try {
        $job=Start-CollectionTaskJob $Work $Arguments
        if (!(Wait-Job $job -Timeout $TimeoutSeconds)) {throw "Timeout after $TimeoutSeconds seconds; partial observations from this job unavailable"}
        if ($job.State -ne 'Completed') {
            $reason=$job.ChildJobs[0].JobStateInfo.Reason.Message
            if (!$reason) {$reason=(@($job.ChildJobs[0].Error) -join '; ')}
            throw "Collection job failed: $reason"
        }
        $result=Receive-Job $job -ErrorAction Stop
        [pscustomobject]@{Name=$Name;StartedAt=$collectionStarted;CompletedAt=(Get-Date).ToUniversalTime().ToString('o');Privilege=$result.Privilege;Status=$result.Status;Data=$result.Data;Error=($result.Issues -join '; ')}
    } catch {
        [pscustomobject]@{Name=$Name;StartedAt=$collectionStarted;CompletedAt=(Get-Date).ToUniversalTime().ToString('o');Status='Unavailable';Data=$null;Error=$_.Exception.Message}
    } finally {
        if ($job) {Stop-Job $job -ErrorAction SilentlyContinue; Remove-Job $job -Force -ErrorAction SilentlyContinue}
    }
}
. (Join-Path $PSScriptRoot 'Storage164.ps1')
function Get-StorageAncestry164([string]$DeviceId) {
    if (!('DiskConnection164' -as [type])) {Add-Type -Path (Join-Path $PSScriptRoot 'DiskConnection164.cs')}
    [DiskConnection164]::Ancestors($DeviceId)
}
function Get-StorageDiskIdentity {
    Get-CimInstance Win32_DiskDrive -OperationTimeoutSec 8 | ForEach-Object {
        $disk=$_ | Select-Object Index,Model,PNPDeviceID,InterfaceType,MediaType,Size,SerialNumber
        $ancestry=$null;$status='Partial'
        try {$ancestry=(Get-StorageAncestry164 $disk.PNPDeviceID) -join ' > ';$status='Complete'}
        catch {$script:issues.Add('Disk ancestry unavailable; connection classification requires verification')}
        $disk | Add-Member Ancestors $ancestry
        $disk | Add-Member AncestryStatus $status
        $disk
    }
}
function Get-StorageQueries {
    [ordered]@{
        WmiDisks={Get-StorageDiskIdentity}
        WmiPartitions={
            $logical=Get-CimInstance Win32_LogicalDisk -Filter ("DeviceID='"+$env:SystemDrive+"'") -OperationTimeoutSec 6
            foreach($partition in @(Get-CimAssociatedInstance -InputObject $logical -Association Win32_LogicalDiskToPartition -OperationTimeoutSec 6)) {
                [pscustomobject]@{DiskNumber=$partition.DiskIndex;PartitionNumber=$partition.Index;DriveLetter=$env:SystemDrive.TrimEnd(':');IsBoot=$true;Source='Win32 OS volume association'}
            }
        }
        Disks={Get-Disk | Select-Object Number,FriendlyName,Manufacturer,SerialNumber,UniqueId,Location,Size,BusType,IsBoot,IsSystem,HealthStatus,OperationalStatus}
        PhysicalDisks={Get-PhysicalDisk | Select-Object DeviceId,UniqueId,SerialNumber,FriendlyName,MediaType,BusType,Size,HealthStatus,OperationalStatus}
        Partitions={Get-Partition | Select-Object DiskNumber,PartitionNumber,DriveLetter,Size,Type,IsBoot,IsSystem}
        Volumes={Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -OperationTimeoutSec 6 | Select-Object DeviceID,Size,FreeSpace}
    }
}
function Invoke-StorageCollection($Context,[int]$TimeoutSeconds=25,$Queries=(Get-StorageQueries)) {
    Invoke-StorageProviders164 $Context $TimeoutSeconds $Queries
}
function Get-InstalledMemoryBytes {
    if (!('InstalledMemory' -as [type])) {
        Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public static class InstalledMemory { [DllImport("kernel32.dll", SetLastError=true)] public static extern bool GetPhysicallyInstalledSystemMemory(out UInt64 kb); }'
    }
    [UInt64]$kb=0
    if (![InstalledMemory]::GetPhysicallyInstalledSystemMemory([ref]$kb)) {throw 'Firmware installed-memory API unavailable'}
    return [double]$kb*1024
}
function Get-MemoryCollection {
    @{InstalledBytes=Read-Observation 'Physically installed RAM' {Get-InstalledMemoryBytes}
      UsableBytes=Read-Observation 'Usable RAM' {[double](Get-CimInstance Win32_OperatingSystem).TotalVisibleMemorySize*1024}
      Modules=@(Read-Observation 'Memory modules' {Get-CimInstance Win32_PhysicalMemory | Select-Object Capacity,SMBIOSMemoryType,Speed,ConfiguredClockSpeed,Manufacturer,PartNumber,DeviceLocator,FormFactor})
      Arrays=@(Read-Observation 'Memory slots' {Get-CimInstance Win32_PhysicalMemoryArray | Select-Object MemoryDevices,MaxCapacityEx})}
}
function Invoke-SecurityProbe3([scriptblock]$Query) {
    try {
        $value=& $Query
        if($null -eq $value){return [pscustomobject]@{State='Unknown';Value=$null;Reason='Provider returned no observation'}}
        [pscustomobject]@{State='Reported';Value=$value;Reason='Windows provider query; not a physical functional test'}
    } catch {
        $state=if($_.Exception -is [UnauthorizedAccessException] -or $_.Exception.Message -match 'access.*denied|privilege|0x80070005'){'AccessDenied'}elseif($_.Exception -is [PlatformNotSupportedException] -or $_.Exception.Message -match 'not supported on this platform|Cmdlet not supported|Invalid namespace|Invalid class'){'Unsupported'}else{'QueryFailed'}
        [pscustomobject]@{State=$state;Value=$null;Reason='Security provider query did not return a valid value; do not infer disabled or absent'}
    }
}
function Get-CollectionDefinitions {
    [ordered]@{
        Identity={
            @{System=Read-Observation 'System identity' {Get-CimInstance Win32_ComputerSystem | Select-Object Manufacturer,Model,SystemSKUNumber,SystemType,TotalPhysicalMemory}
              Product=Read-Observation 'Product' {Get-CimInstance Win32_ComputerSystemProduct | Select-Object Name,Version,SKUNumber}
              Bios=Read-Observation 'BIOS' {Get-CimInstance Win32_BIOS | Select-Object Manufacturer,SMBIOSBIOSVersion,ReleaseDate,SerialNumber}
              Enclosure=Read-Observation 'Asset tag' {Get-CimInstance Win32_SystemEnclosure | Select-Object SMBIOSAssetTag}}
        }
        Cpu={@{Processors=@(Read-Observation 'CPU' {Get-CimInstance Win32_Processor | Select-Object Name,Manufacturer,Family,MaxClockSpeed,NumberOfCores,NumberOfLogicalProcessors})}}
        Memory={Get-MemoryCollection}
        Storage={param($Context)
            $data=@{WindowsDrive=$env:SystemDrive;InspectionMedia=$Context.InspectionMedia}
            foreach ($query in (Get-StorageQueries).GetEnumerator()) {
                $data[$query.Key]=@(Read-Observation $query.Key $query.Value)
            }
            Complete-StorageObservations164 $data
        }
        Graphics={
            $topology=Read-Observation 'DXCore GPU classification' {Get-GraphicsTopology}
            if ($topology.Status -eq 'Unavailable') {$script:issues.Add('DXCore GPU classification unavailable: '+$topology.Error)}
            @{Topology=$topology
              Adapters=@(Read-Observation 'GPU' {Get-CimInstance Win32_VideoController | Select-Object Name,PNPDeviceID,AdapterCompatibility,DriverVersion,DriverDate,CurrentHorizontalResolution,CurrentVerticalResolution,CurrentRefreshRate})
              PnpAdapters=@(Read-Observation 'Present display device cross-check' {Get-CimInstance Win32_PnPEntity -Filter "PNPClass='Display'" | Where-Object {$_.Present -ne $false} | Select-Object Name,PNPDeviceID,Present,Status,ConfigManagerErrorCode})
              Monitors=@(Read-Observation 'Monitor EDID' {Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorID | Select-Object Active,ManufacturerName,ProductCodeID,UserFriendlyName})
              Connections=@(Read-Observation 'Display connections' {Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorConnectionParams | Select-Object InstanceName,VideoOutputTechnology})}
        }
        Windows={
            @{OS=Read-Observation 'Windows version' {Get-CimInstance Win32_OperatingSystem | Select-Object Caption,Version,BuildNumber,InstallDate,OSArchitecture}
              ReleaseInfo=Read-Observation 'Windows release information' {Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name DisplayVersion,CurrentBuildNumber,UBR | Select-Object DisplayVersion,CurrentBuildNumber,UBR}
              Activation=@(Read-Observation 'Windows activation' {Get-CimInstance SoftwareLicensingProduct -Filter "ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f'" | Where-Object {$_.PartialProductKey} | Select-Object Name,LicenseStatus})
              PendingRestart=Read-Observation 'Restart indicators' {@{CBS=Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending';WindowsUpdate=Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired';FileRename=[bool](Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager').PendingFileRenameOperations}}
              UpdateVerification='Requires Verification; no online scan performed'}
        }
        Hardware={
            @{Network=@(Read-Observation 'Networking' {Get-CimInstance Win32_NetworkAdapter -Filter 'PhysicalAdapter=True' | Select-Object Name,Manufacturer,AdapterType})
              Devices=@(Read-Observation 'Additional hardware/problem devices' {Get-CimInstance Win32_PnPEntity | Where-Object {$_.PNPClass -in @('Camera','Image','AudioEndpoint','MEDIA','Bluetooth','HIDClass','SecurityDevices') -or $_.ConfigManagerErrorCode -ne 0} | Select-Object Name,PNPClass,ConfigManagerErrorCode})
              TPM=Invoke-SecurityProbe3 {Get-CimInstance -Namespace root\cimv2\security\microsofttpm -ClassName Win32_Tpm -ErrorAction Stop | Select-Object SpecVersion,IsEnabled_InitialValue}
              SecureBoot=Invoke-SecurityProbe3 {Confirm-SecureBootUEFI -ErrorAction Stop}}
        }
        Battery={param($Context)
            if ($Context.PrivacyPolicyExplicit -and !$Context.AllowNativeReports) {
                $rows=@(Read-Observation 'Battery structured observations' {Get-CimInstance Win32_Battery | Select-Object Name,DesignCapacity,FullChargeCapacity,EstimatedChargeRemaining,BatteryStatus})
                $batteries=@(foreach ($row in $rows) {[pscustomobject]@{Name=$row.Name;Manufacturer='Not Available';DesignCapacityMWh=$row.DesignCapacity;FullChargeCapacityMWh=$row.FullChargeCapacity;CycleCount='Not Available';HealthPercent=(Get-BatteryHealth $row.DesignCapacity $row.FullChargeCapacity);HealthStatus='Calculated only when capacity values are valid; not a functional test'}})
                return @{Status='Partial';Issues=@('Native HTML/XML generation not authorized; structured observations retained without native report files');Batteries=$batteries;Current=$rows;BatteryStatus=$(if ($rows.Count) {'Detected'} else {'Not Available or Not Detected'})}
            }
            $report=Invoke-NativeBatteryReport $Context
            @{Status=$report.Status;Issues=$report.Issues;BatteryStatus=$report.BatteryStatus;HtmlExitCode=$report.HtmlExitCode;XmlExitCode=$report.XmlExitCode;Batteries=$report.Batteries;Current=@(Read-Observation 'Current battery state' {Get-CimInstance Win32_Battery | Select-Object Name,EstimatedChargeRemaining,BatteryStatus})}
        }
        Management={
            $join=Read-Observation 'Local domain membership' {Get-CimInstance Win32_ComputerSystem | Select-Object PartOfDomain,Domain}
            $registration=Read-Observation 'Local registration indicators' {
                # Presence metadata only: no cloud-backed status checks or user/tenant IDs.
                $paths=@{EntraLocalJoinKeys='HKLM:\SYSTEM\CurrentControlSet\Control\CloudDomainJoin\JoinInfo';WorkplaceCurrentUserKeys='HKCU:\Software\Microsoft\Windows NT\CurrentVersion\WorkplaceJoin\JoinInfo';EnrollmentKeys='HKLM:\SOFTWARE\Microsoft\Enrollments'}
                $selected=@{}
                foreach ($key in $paths.Keys) {$selected[$key]=if (Test-Path -LiteralPath $paths[$key]) {@(Get-ChildItem -LiteralPath $paths[$key] -ErrorAction Stop).Count} else {0}}
                $selected['Interpretation']='Registry presence only; counts do not establish active enrollment or absence of management. Requires Verification.'
                $selected
            }
            @{Domain=$join;Registration=$registration;Interpretation='Local indicators only; no MDM-free certification';AutopilotCloud='NOT VERIFIED';SetupObservations='Not Tested - completed manually before inspection'}
        }
    }
}
