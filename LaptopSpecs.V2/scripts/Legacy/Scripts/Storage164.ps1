function Start-StorageProvider164([scriptblock]$Query) {
    Start-Job -ArgumentList $PSScriptRoot,$Query.ToString() -ScriptBlock {
        param($Scripts,$Text)
        $ErrorActionPreference='Stop'
        . (Join-Path $Scripts 'Core.ps1')
        . (Join-Path $Scripts 'Collect.ps1')
        $script:issues=New-Object 'Collections.Generic.List[string]'
        $clock=[Diagnostics.Stopwatch]::StartNew()
        try {
            [pscustomobject]@{Frame='Ready'}
            & ([scriptblock]::Create($Text)) | ForEach-Object {
                if ($null -ne $_) {[pscustomobject]@{Frame='Observation';Data=$_}}
            }
            [pscustomobject]@{Frame='Complete';DurationSeconds=$clock.Elapsed.TotalSeconds;Issues=$script:issues.ToArray()}
        } catch {
            [pscustomobject]@{Frame='Failed';DurationSeconds=$clock.Elapsed.TotalSeconds;Issues=@('Provider query failed: '+$_.Exception.Message)}
        }
    }
}

function Complete-StorageObservations164($Data) {
    $Data.PnpConnections=@($Data.PnpConnections | Where-Object {$_})+@(foreach($disk in $Data.WmiDisks){
        if($disk.Ancestors){[pscustomobject]@{DiskNumber=$disk.Index;Ancestors=$disk.Ancestors;Status=$disk.AncestryStatus}}
    })
    $Data.Partitions=@($Data.Partitions | Where-Object {$_})+@($Data.WmiPartitions | Where-Object {$_})
    return $Data
}

function Invoke-StorageProviders164($Context,[int]$TimeoutSeconds,$Queries) {
    $started=[datetime]::UtcNow
    $clock=[Diagnostics.Stopwatch]::StartNew()
    $data=@{WindowsDrive=$env:SystemDrive;InspectionMedia=$Context.InspectionMedia}
    $workers=@{}
    $diagnostics=New-Object 'Collections.Generic.List[object]'
    # Query limits begin after module initialization. The unchanged overall
    # deadline also bounds cold startup, so a slow USB cannot wait indefinitely.
    $limits=@{WmiDisks=12;Disks=15;PhysicalDisks=12;Partitions=12;WmiPartitions=12;Volumes=10;PnpConnections=12}
    try {
        foreach ($query in $Queries.GetEnumerator()) {
            $data[$query.Key]=@()
            try {
                $limit=if($limits.ContainsKey($query.Key)){$limits[$query.Key]}else{$TimeoutSeconds}
                $workers[$query.Key]=@{Job=(Start-StorageProvider164 $query.Value);Offset=$clock.Elapsed.TotalSeconds;QueryOffset=$null;Limit=[math]::Min($TimeoutSeconds,$limit);Done=$false;QuerySeconds=$null;Issues=@()}
            } catch {
                $diagnostics.Add([pscustomobject]@{Provider=$query.Key;Status='Failed';DurationSeconds=0;Reason=$_.Exception.Message;ObservationCount=0})
            }
        }
        do {
            foreach ($provider in @($workers.Keys)) {
                $worker=$workers[$provider]
                if ($worker.Done) {continue}
                $job=$worker.Job
                foreach ($frame in @(Receive-Job $job -ErrorAction SilentlyContinue)) {
                    if ($frame.Frame -eq 'Ready') {$worker.QueryOffset=$clock.Elapsed.TotalSeconds}
                    elseif ($frame.Frame -eq 'Observation') {$data[$provider]+=@($frame.Data)}
                    elseif ($frame.Frame -in @('Complete','Failed')) {
                        $worker.QuerySeconds=$frame.DurationSeconds
                        $worker.Issues=@($frame.Issues)
                        $worker.Outcome=$frame.Frame
                    }
                }
                $expired=($clock.Elapsed.TotalSeconds -ge $TimeoutSeconds -or ($null -ne $worker.QueryOffset -and ($clock.Elapsed.TotalSeconds-$worker.QueryOffset) -ge $worker.Limit))
                if ($job.State -notin @('Completed','Failed','Stopped') -and !$expired) {continue}
                # Drain once more after a terminal-state transition to retain its last frame.
                foreach ($frame in @(Receive-Job $job -ErrorAction SilentlyContinue)) {
                    if ($frame.Frame -eq 'Observation') {$data[$provider]+=@($frame.Data)}
                    elseif ($frame.Frame -in @('Complete','Failed')) {$worker.Outcome=$frame.Frame;$worker.QuerySeconds=$frame.DurationSeconds;$worker.Issues=@($frame.Issues)}
                }
                $worker.Done=$true
                $status=if($worker.Outcome -eq 'Complete') {if($worker.Issues.Count){'Partial'}elseif($data[$provider].Count){'Complete'}else{'Unavailable'}}elseif($expired -and $job.State -notin @('Completed','Failed','Stopped')){'Timeout'}else{'Failed'}
                $reason=if($status -eq 'Timeout'){'Provider deadline reached; streamed observations preserved'}elseif($status -eq 'Unavailable'){'Provider returned no observations'}elseif($status -eq 'Failed'){'Provider failed; streamed observations preserved'}else{''}
                if($worker.Issues.Count){$reason+=' '+($worker.Issues -join '; ')}
                $diagnostics.Add([pscustomobject]@{Provider=$provider;Status=$status;DurationSeconds=[math]::Round($clock.Elapsed.TotalSeconds-$worker.Offset,3);QueryDurationSeconds=$worker.QuerySeconds;DeadlineSeconds=$worker.Limit;ObservationCount=$data[$provider].Count;Reason=$reason})
            }
            if (@($workers.Values | Where-Object {!$_.Done}).Count) {Start-Sleep -Milliseconds 100}
        } while (@($workers.Values | Where-Object {!$_.Done}).Count)
    } finally {
        foreach ($worker in $workers.Values) {Remove-Job $worker.Job -Force -ErrorAction SilentlyContinue}
    }
    # WMI identity supplies its own topology, avoiding a duplicate WMI identity
    # query and up to sixteen PnP module invocations for each physical disk.
    $data=Complete-StorageObservations164 $data
    $problems=@($diagnostics | Where-Object Status -ne 'Complete')
    [pscustomobject]@{Name='Storage';StartedAt=$started.ToString('o');CompletedAt=[datetime]::UtcNow.ToString('o');Privilege=Get-InspectionPrivilege;Status=$(if(!$data.Disks.Count -and !$data.WmiDisks.Count){'Unavailable'}elseif($problems.Count){'Partial'}else{'Complete'});Data=$data;ProviderDiagnostics=$diagnostics.ToArray();Error=(@($problems | ForEach-Object {"$($_.Provider): $($_.Status) $($_.Reason)"}) -join '; ')}
}
