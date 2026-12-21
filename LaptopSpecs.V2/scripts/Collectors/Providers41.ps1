# Called inside the existing isolated, supervised PowerShell process.
function Get-BatteryPresence41($Rows,[bool]$Succeeded) {
    if(!$Succeeded){return 'QueryFailed'}
    $devices=@($Rows|Where-Object {$_})
    if(!$devices.Count){return 'Absent'}
    $internal=@($devices|Where-Object {$_.PNPDeviceID -match '^ACPI\\(PNP0C0A|ACPI0003BAT|BAT)' -and $_.Name -notmatch '(?i)\bUPS\b|uninterruptible'})
    if($internal.Count){return 'Present'}
    if(!@($devices|Where-Object {$_.Name -notmatch '(?i)\bUPS\b|uninterruptible' -and $_.PNPDeviceID -notmatch '^(USB|HID)\\'}).Count){return 'ExternalOnly'}
    return 'Unknown'
}

function Get-LicenseFacts41($Products) {
    foreach($product in $Products){
        if($product.ApplicationID -ne '55c92734-d682-4d71-983e-d6ec3f16059f' -or !$product.PartialProductKey -or $product.LicenseIsAddon -or $product.Name -notmatch '^Windows(\(R\))?[, ]'){continue}
        $channel=switch -Regex ([string]$product.Description){
            'VOLUME_KMSCLIENT|KMS_CLIENT' {'KMS';break}
            'VOLUME_MAK' {'MAK';break}
            '\bOEM[:_ ]' {'OEM';break}
            '\bRETAIL\b' {'Retail';break}
            default {'Unknown'}
        }
        $minutes=if($product.LicenseStatus -eq 1 -and $channel -eq 'KMS' -and $product.GracePeriodRemaining -gt 0){[long]$product.GracePeriodRemaining}else{$null}
        [pscustomobject]@{Name=$product.Name;LicenseStatus=$product.LicenseStatus;Channel=$channel;RemainingMinutes=$minutes;Expiration=$(if($minutes){"$minutes minutes at query"}else{'Not verified'})}
    }
}

function Write-ProviderEvent41($Provider,$State){
    if(!$Output -or !$watch){return}
    try{
        $line=([ordered]@{TimeUtc=[datetime]::UtcNow.ToString('o');ElapsedSeconds=$watch.Elapsed.TotalSeconds;Provider=$Provider;State=$State}|ConvertTo-Json -Compress)
        [IO.File]::AppendAllText("$Output.providers.jsonl",$line+[Environment]::NewLine,(New-Object Text.UTF8Encoding $false))
    }catch{Write-Warning 'Provider timeline write failed'}
}

function Save-Partial41($Data,$Providers) {
    $checkpoint="$Output.partial"
    $partial=@{SchemaVersion=1;Nonce=$Nonce;Collector=$Name;Status='Partial';StartedUtc=$started.ToString('o');CompletedUtc=[datetime]::UtcNow.ToString('o');DurationSeconds=$watch.Elapsed.TotalSeconds;TimedOut=$false;Observations=$Data;Warnings=@('Interrupted provider group. Verify remaining devices.');Errors=@();Provenance=@{Providers=@($Providers)}}
    [IO.File]::WriteAllText("$checkpoint.pending",($partial|ConvertTo-Json -Depth 20 -Compress),(New-Object Text.UTF8Encoding $false))
    # An interrupted update must leave the previous completed checkpoint readable on FAT32.
    [IO.File]::Move("$checkpoint.pending","$checkpoint.$($watch.ElapsedTicks)")
}

function Invoke-Storage41($Queries=$null,[int]$Seconds=16) {
    $drive=[IO.Path]::GetPathRoot($DeploymentRoot)
    $media=[pscustomobject]@{Status='Source connection requires verification';LaunchVolume=$drive;DiskNumber=$null;IsInspectionMedia=$false}
    $data=@{WindowsDrive=$env:SystemDrive;InspectionMedia=$media;Inventory=@()}
    if(!$Queries){
    $Queries=Get-StorageQueries
    $queries['Media']={Get-PortableInspectionMedia $deployment}
    $queries['SourcePartition']={
        $logical=Get-CimInstance Win32_LogicalDisk -Filter ("DeviceID='"+[IO.Path]::GetPathRoot($deployment).TrimEnd('\')+"'") -OperationTimeoutSec 5
        Get-CimAssociatedInstance -InputObject $logical -Association Win32_LogicalDiskToPartition -OperationTimeoutSec 5 | Select-Object DiskIndex
    }
    $queries['MsftDisks']={
        Get-CimInstance -Namespace root/Microsoft/Windows/Storage -ClassName MSFT_Disk -OperationTimeoutSec 7 |
            Select-Object Number,FriendlyName,UniqueId,SerialNumber,Size,Location,@{n='BusType';e={@{3='ATA';7='USB';8='RAID';11='SATA';12='SD';13='MMC';14='Virtual';15='File Backed Virtual';17='NVMe'}[[int]$_.BusType]}}
    }
    # Alpha 5.4: HP 15 notebook, Windows 10 19045 (5a0000000001), HDD at 100% active time. Get-Disk, Get-PhysicalDisk and
    # Get-Partition (Storage module, imported per runspace) timed out at 15-16 s in two attempts while direct CIM queries of
    # the same classes finished in 2-5 s. These read-only CIM equivalents are used only when the cmdlet providers returned
    # nothing (merge below); they supply drive type (HDD/SSD) and the Windows partition without the module import.
    $queries['MsftPhysicalDisks']={
        Get-CimInstance -Namespace root/Microsoft/Windows/Storage -ClassName MSFT_PhysicalDisk -OperationTimeoutSec 7 |
            Select-Object @{n='DeviceId';e={[string]$_.DeviceId}},UniqueId,SerialNumber,FriendlyName,Size,
                @{n='MediaType';e={@{3='HDD';4='SSD';5='SCM'}[[int]$_.MediaType]}},
                @{n='BusType';e={@{3='ATA';7='USB';8='RAID';11='SATA';12='SD';13='MMC';14='Virtual';15='File Backed Virtual';17='NVMe'}[[int]$_.BusType]}},
                @{n='HealthStatus';e={@{0='Healthy';1='Warning';2='Unhealthy'}[[int]$_.HealthStatus]}}
    }
    $queries['MsftPartitions']={
        Get-CimInstance -Namespace root/Microsoft/Windows/Storage -ClassName MSFT_Partition -OperationTimeoutSec 7 |
            Select-Object DiskNumber,PartitionNumber,@{n='DriveLetter';e={if([int][char]$_.DriveLetter){[string]$_.DriveLetter}else{$null}}},Size,IsBoot,IsSystem,@{n='Source';e={'MSFT_Partition (CIM)'}}
    }
    }
    $workers=@()
    $previousCount=0;$saved=$false
    $clock=[Diagnostics.Stopwatch]::StartNew()
    $diagnostics=New-Object 'Collections.Generic.List[object]'
    $bootstrap={
        param($scripts,$deployment,$body,$observations)
        $ErrorActionPreference='Stop'
        $script:issues=New-Object 'Collections.Generic.List[string]'
        . (Join-Path $scripts 'Collect.ps1')
        . (Join-Path $scripts 'PortableContext.ps1')
        & ([scriptblock]::Create($body)) | ForEach-Object {if($null -ne $_){$observations.Enqueue($_)}}
        if($script:issues.Count){Write-Warning 'Partial provider response'}
    }
    try {
        foreach($pair in $Queries.GetEnumerator()){
            $data[$pair.Key]=@()
            $ps=[PowerShell]::Create()
            $observations=New-Object 'Collections.Concurrent.ConcurrentQueue[object]'
            $null=$ps.AddScript($bootstrap.ToString()).AddArgument($scripts).AddArgument($DeploymentRoot).AddArgument($pair.Value.ToString()).AddArgument($observations)
            $worker=@{Provider=$pair.Key;Rows=$observations;PowerShell=$ps;Offset=$clock.Elapsed.TotalSeconds;Done=$false}
            $workers+=$worker
            Write-ProviderEvent41 $pair.Key Started
            try{$worker.Task=$ps.BeginInvoke()}catch{$worker.Task=$null}
        }
        do {
            foreach($worker in $workers){
                if($worker.Done){continue}
                $ps=$worker.PowerShell
                $key=$worker.Provider
                $data[$key]=@($worker.Rows.ToArray())
                if(!$worker.Task){$state='Failed'}
                elseif($worker.Task.IsCompleted){
                    try {
                        $null=$ps.EndInvoke($worker.Task)
                        $data[$key]=@($worker.Rows.ToArray())
                        $state=if($ps.HadErrors -or $ps.Streams.Warning.Count){'Partial'}elseif($data[$key].Count){'Complete'}else{'Empty'}
                    } catch {$state=if($data[$key].Count){'Partial'}else{'Failed'}}
                } elseif($clock.Elapsed.TotalSeconds -ge $Seconds){
                    $state='Timeout'
                    try{$null=$ps.BeginStop($null,$null)}catch{}
                } else {continue}
                $worker.Done=$true
                Write-ProviderEvent41 $key $state
                $diagnostics.Add([pscustomobject]@{Provider=$key;Status=$state;OffsetSeconds=$worker.Offset;DurationSeconds=$clock.Elapsed.TotalSeconds-$worker.Offset;ObservationCount=$data[$key].Count})
            }
            if($diagnostics.Count -ne $previousCount -or (!$saved -and $data.WmiDisks.Count)){
                $previousCount=$diagnostics.Count
                $copy=$data.Clone()
                if(!@($copy.PhysicalDisks|Where-Object {$_}).Count -and @($copy.MsftPhysicalDisks|Where-Object {$_}).Count){$copy.PhysicalDisks=@($copy.MsftPhysicalDisks|Where-Object {$_})}
                if(!@($copy.Partitions|Where-Object {$_}).Count -and @($copy.MsftPartitions|Where-Object {$_}).Count){$copy.Partitions=@($copy.MsftPartitions|Where-Object {$_})}
                $merged=Complete-StorageObservations164 $copy
                $observed=@($merged.Disks|ForEach-Object {$_.Number})
                $merged.Disks=@($merged.Disks|Where-Object {$_})+@($merged.MsftDisks|Where-Object {$_ -and $_.Number -notin $observed})
                if(@($merged.Media).Count -eq 1 -and $merged.Media){$merged.InspectionMedia=$merged.Media[0]}
                if($merged.SourcePartition.Count -gt 1 -or $merged.Media.Count -gt 1){$merged.InspectionMedia=$media}
                elseif($merged.SourcePartition -and $merged.SourcePartition.Count -eq 1 -and $null -ne $merged.SourcePartition[0].DiskIndex -and $drive.TrimEnd('\') -ne $env:SystemDrive){
                    $source=$merged.SourcePartition[0].DiskIndex
                    if(!$merged.Media){
                        $merged.InspectionMedia=[pscustomobject]@{DiskNumber=$source;LaunchVolume=$drive;Status='Source connection requires verification';IsInspectionMedia=([IO.DriveInfo]::new($drive).DriveType -eq 'Removable')}
                    }elseif($source -ne $merged.InspectionMedia.DiskNumber){$merged.InspectionMedia=$media}
                }
                $merged.Inventory=@(Get-StorageInventory $merged)
                # Keep partial rows, but never promote a contradictory launch disk from an interrupted query.
                if($merged.InspectionMedia.Status -eq 'Source connection requires verification' -and $null -eq $merged.InspectionMedia.DiskNumber -and $drive.TrimEnd('\') -ne $env:SystemDrive){
                    $merged.Inventory=@($merged.Inventory|ForEach-Object {if($_.Classification -eq 'Internal'){$_.Classification='Requires Verification';$_.DeviceKind='Unknown'};$_})
                }
                if($merged.Inventory.Count -and ($merged.InspectionMedia.DiskNumber -ne $null -or $previousCount -eq $workers.Count) -and (!$saved -or $previousCount -eq $workers.Count)){
                    Save-Partial41 $merged $diagnostics.ToArray()
                    $saved=$true
                }
            }
            if($diagnostics.Count -lt $workers.Count){
                # Wait only for unfinished queries. Keep the partial-row checkpoint cadence.
                $pending=[Threading.WaitHandle[]]@(foreach($worker in $workers){
                    if(!$worker.Done -and $worker.Task){$worker.Task.AsyncWaitHandle}
                })
                if($pending.Length -gt 0){
                    $remaining=[math]::Max(0,[math]::Min(80,[int](1000*($Seconds-$clock.Elapsed.TotalSeconds))))
                    $null=[Threading.WaitHandle]::WaitAny($pending,$remaining)
                }
            }
        }while($diagnostics.Count -lt $workers.Count)
        $issues=@($diagnostics|Where-Object Status -in 'Timeout','Failed','Partial'|ForEach-Object {"$($_.Provider) $($_.Status)"})
        if(!@($merged.Inventory|Where-Object Classification -eq Internal).Count){$issues+='Internal storage discovery incomplete'}
        [pscustomobject]@{Data=$merged;ProviderDiagnostics=$diagnostics.ToArray();Status=$(if(!$merged.Inventory.Count){'Unavailable'}elseif($issues.Count){'Partial'}else{'Complete'});Error=($issues -join ', ');Privilege=Get-InspectionPrivilege}
    }finally{
        foreach($worker in $workers){if(!$worker.Task -or $worker.Task.IsCompleted){$worker.PowerShell.Dispose()}}
    }
}
