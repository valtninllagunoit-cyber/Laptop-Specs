# Pure selectors and page-proof helpers. Import performs no desktop operations.
function Get-TaskManagerMainWindows16($Windows,$Diagnostics=$null) {
    $seen=@{}
    foreach($w in @($Windows)){
        $reason=$null
        if(!$w -or !($w.Executable -ieq (Join-Path $env:WINDIR 'System32\Taskmgr.exe'))){$reason='Executable is not native Taskmgr'}
        elseif(!$w.Visible -or $w.Cloaked){$reason='Hidden or cloaked'}
        elseif($w.Class -ne 'TaskManagerWindow'){$reason='Auxiliary class '+$w.Class}
        elseif($w.OwnerHandle -gt 0 -or $w.ToolWindow){$reason='Owned dialog/tool window'}
        elseif($w.RootHandle -and $w.RootHandle -ne $w.Handle){$reason='Not a top-level root'}
        elseif($w.PSObject.Properties['Enabled'] -and !$w.Enabled){$reason='Main window blocked by a modal dialog; dismiss it manually'}
        elseif(!$w.Minimized -and ($w.Width -lt 300 -or $w.Height -lt 200)){$reason='Main window too small'}
        if($reason){if($null -ne $Diagnostics){$Diagnostics.Add('HWND '+$w.Handle+' PID '+$w.ProcessId+': '+$reason)};continue}
        if(!$seen.ContainsKey([string]$w.Handle)){$seen[[string]$w.Handle]=$true;$w}
    }
}
function Get-TaskManagerContentFacts16($Nodes) {
    # Navigation list/tree/menu/tab descendants never supply detail-page proof.
    $content=@($Nodes | Where-Object {$_.Visible -and $_.Type -in @('Text','Group','Pane','Custom') -and !$_.InNavigation})
    [pscustomobject]@{Names=@($content.Name);Headings=@($content | Where-Object {$_.Name -match '^(CPU|Memory|GPU\s*\d+|Disk\s*\d+)(?:\s|\(|$)'} | ForEach-Object {$_.Name});Metrics=@($content | Where-Object {$_.Name -match '^(Cores|Logical processors|Speed|Slots used|In use|Available|Committed|Active time|Read speed|Write speed|Average response time|Dedicated GPU memory|Shared GPU memory|GPU memory|3D|Copy|Video Decode|Video Encode)(?:\b|\s|$)'} | ForEach-Object {$_.Name})}
}
function Get-TaskManagerPageProof16($Category,$Snapshot,$Context) {
    $facts=$Snapshot.TaskManagerContent
    if(!$facts){return [pscustomobject]@{Ready=$false;Reason='Detail-pane semantic facts unavailable; use assisted capture'} }
    $index=$null;$model=$null
    switch($Category){
        CPU {$heading='^CPU(?:\s|$)';$model=$Context.CPUName;$metric='^Cores|^Logical processors'}
        Memory {$heading='^Memory(?:\s|$)';$metric='^Speed|^Slots used|^In use|^Available|^Committed'}
        Storage {$index=$Context.WindowsDiskNumber;$heading='^Disk\s*'+[regex]::Escape([string]$index)+'(?:\s|\(|$)';$model=$Context.DiskModel;$metric='^Active time|^Read speed|^Write speed|^Average response time'}
        GPU {$index=$Context.GPUIndex;$heading='^GPU\s*'+[regex]::Escape([string]$index)+'(?:\s|\(|$)';$model=@($Context.GPUNames)[0];$metric='^Dedicated GPU memory|^Shared GPU memory|^GPU memory|^3D$|^Copy$|^Video Decode|^Video Encode'}
        default {return [pscustomobject]@{Ready=$false;Reason='Unsupported Performance category'}}
    }
    $selected=@($Snapshot.SelectedNames | Where-Object {$_ -match $heading}).Count -gt 0
    $detailHeading=@($facts.Headings | Where-Object {$_ -match $heading}).Count -gt 0
    $metrics=@($facts.Metrics | Where-Object {$_ -match $metric}).Count -gt 0
    $modelMatch=if($model){@($facts.Names | Where-Object {Test-DeviceModelText15 $_ $model}).Count -gt 0}else{$Category -eq 'Memory'}
    $contradiction=$false
    foreach($other in @($Context.OtherDeviceNames | Where-Object {$_ -and (Normalize-DeviceName15 $_) -ne (Normalize-DeviceName15 $model)})){
        if(@($facts.Names | Where-Object {Test-DeviceModelText15 $_ $other}).Count){$contradiction=$true}
    }
    $binding=($Category -eq 'GPU' -and (Test-GpuSidebarBinding17 $Context.GpuSidebarBinding $Snapshot $Context))
    $attested=($Category -eq 'GPU' -and $Context.TechnicianGpuIndexConfirmed -and $Context.GpuPhysicalModelCount -eq 1 -and $Context.ExpectedProcessId -gt 0 -and $Context.ExpectedCreated -gt 0 -and $Snapshot.WindowIdentity.Handle -gt 0 -and $Snapshot.WindowIdentity -and $Snapshot.WindowIdentity.ProcessId -eq $Context.ExpectedProcessId -and $Snapshot.WindowIdentity.ProcessCreated -eq $Context.ExpectedCreated)
    $ready=(($selected -or $detailHeading -or $binding -or $attested) -and $metrics -and $modelMatch -and !$contradiction)
    if($Category -in @('GPU','Storage') -and $null -eq $index){$ready=$false}
    [pscustomobject]@{Ready=$ready;Category=$Category;Index=$index;DeviceId=$Context.DeviceId;ExpectedModel=$model;WindowIdentity=$Snapshot.WindowIdentity;Selected=$selected;DetailHeading=$detailHeading;DetailMetrics=$metrics;ExactModel=$modelMatch;ConflictingModel=$contradiction;SidebarBinding=$binding;TechnicianIndexAttestation=$attested;Reason=('Performance page proof: selected={0}; detailHeading={1}; detailMetrics={2}; exactModel={3}; conflictingModel={4}; same-process unique sidebar binding={5}; technician index attestation={6}. {7}' -f $selected,$detailHeading,$metrics,$modelMatch,$contradiction,$binding,$attested,$(if($ready){'Verified detail page'}else{'No capture: select the intended Performance page, refresh GPU mapping and retry this device'}))}
}
function Assert-TaskManagerCaptureBoundary16($Category,$Before,$After,$Context) {
    if($Category -eq 'GPU'){
        $a=$Before.WindowIdentity;$b=$After.WindowIdentity
        if(!$a -or !$b -or !$a.ProcessId -or !$a.ProcessCreated -or !$a.Handle -or $a.ProcessId -ne $b.ProcessId -or $a.ProcessCreated -ne $b.ProcessCreated -or $a.Handle -ne $b.Handle){throw 'GPU window identity changed or is unavailable across capture; discard pixels'}
    }
    $first=Get-TaskManagerPageProof16 $Category $Before $Context;$last=Get-TaskManagerPageProof16 $Category $After $Context
    if(!$first.Ready -or !$last.Ready){throw ('Performance page changed or became unverifiable around capture; discard pixels and retry this device. '+$last.Reason)}
    [pscustomobject]@{Before=$first;After=$last;StableAcrossCapture=$true}
}
function Test-TaskManagerContradiction16($Category,$Snapshot,$Context) {
    $proof=Get-TaskManagerPageProof16 $Category $Snapshot $Context
    if($proof.ConflictingModel){return $true}
    if($Category -eq 'GPU' -and $proof.Ready){return $false}
    $headings=@($Snapshot.TaskManagerContent.Headings | Where-Object {$_})
    if(!$headings.Count){return $false}
    $pattern=switch($Category){CPU{'^CPU(?:\s|$)'} Memory{'^Memory(?:\s|$)'} Storage{'^Disk\s*'+[regex]::Escape([string]$Context.WindowsDiskNumber)+'(?:\s|\(|$)'} GPU{'^GPU\s*'+[regex]::Escape([string]$Context.GPUIndex)+'(?:\s|\(|$)'}}
    return (@($headings | Where-Object {$_ -match $pattern}).Count -eq 0)
}
function Test-ConsoleHost16($Frame,$Facts,$ChildId,$Creation) {
    if($Frame.ProcessId -ne $ChildId -or $Facts.ChildCreation -ne $Creation){return 'Child process identity changed'}
    if(!@($Frame.ConsoleProcesses).Count -or @($Frame.ConsoleProcesses | Where-Object {$_ -ne $ChildId}).Count){return 'Shared console rejected; unrelated sessions must not be captured'}
    $nativeHost=($Facts.Executable -ieq (Join-Path $env:WINDIR 'System32\conhost.exe'))
    $ownedClient=($Facts.OwnedClientWindow -and $Facts.Executable -ieq (Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'))
    if(!$Facts.Visible -or $Facts.Class -ne 'ConsoleWindowClass' -or (!$nativeHost -and !$ownedClient)){return 'Terminal/pseudoconsole hosting: no verified visible standalone conhost; keep structured indicators and labeled supplemental output, or use an authorized classic-console test'}
    return $null
}
