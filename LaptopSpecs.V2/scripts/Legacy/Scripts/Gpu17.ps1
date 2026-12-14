# GPU-only proof and presentation helpers; import has no live effects.
function Get-GpuNavigationPattern17($Index) {
    if($null -eq $Index -or [int]$Index -lt 0){throw 'GPU Performance index is unverified; refresh device mapping'}
    '^GPU\s+'+[regex]::Escape([string][int]$Index)+'(?:\s|$)'
}
function New-GpuSidebarBinding17($Device,$Devices,$Entries,$Window) {
    if(!$Window -or !$Device.DeviceId){return $null}
    $same=@($Devices|Where-Object {$_.Category -eq 'GPU' -and (Normalize-DeviceName15 $_.Name) -eq (Normalize-DeviceName15 $Device.Name)})
    $matches=@($Entries|Where-Object {$_.Kind -eq 'GPU' -and $_.NavigationVerified -and @($_.Names|Where-Object {Test-DeviceModelText15 $_ $Device.Name}).Count})
    $indices=@($matches.Index|Sort-Object -Unique)
    if($same.Count -ne 1 -or $indices.Count -ne 1){return $null}
    [pscustomobject]@{DeviceId=$Device.DeviceId;Name=$Device.Name;Index=[int]$indices[0];ProcessId=$Window.ProcessId;ProcessCreated=$Window.ProcessCreated;Handle=$Window.Handle;UniquePhysicalModel=$true;UniqueSidebarIndex=$true;Source='Verified Performance sidebar'}
}
function Test-GpuSidebarBinding17($Binding,$Snapshot,$Context) {
    if(!$Binding -or !$Snapshot.WindowIdentity){return $false}
    $w=$Snapshot.WindowIdentity
    return ($Binding.Source -eq 'Verified Performance sidebar' -and $Binding.UniquePhysicalModel -and $Binding.UniqueSidebarIndex -and $Binding.DeviceId -eq $Context.DeviceId -and $Binding.Index -eq $Context.GPUIndex -and (Normalize-DeviceName15 $Binding.Name) -eq (Normalize-DeviceName15 @($Context.GPUNames)[0]) -and $w.ProcessId -gt 0 -and $Binding.ProcessId -eq $w.ProcessId -and $Binding.ProcessCreated -eq $w.ProcessCreated -and $Binding.Handle -eq $w.Handle)
}
function Update-GpuBindingFromVisiblePage17($Handle,$Context) {
    # Read only: never changes the page during technician-assisted capture.
    if(!$Context.DeviceId -or !$Context.GpuDevices){return}
    $device=$Context.GpuDevices|Where-Object {$_.DeviceId -eq $Context.DeviceId}|Select-Object -First 1
    $window=Get-CaptureWindowDescription $Handle
    $binding=New-GpuSidebarBinding17 $device $Context.GpuDevices @(Get-PerformanceEntries15 $Handle) $window
    $Context.GpuSidebarBinding=$binding
}
function Get-GpuEvidenceChoices17($Record) {
    foreach($device in @($Record.DeviceEvidence|Where-Object Category -eq GPU|Sort-Object TaskManagerIndex,Name)){
        $items=@(Get-DeviceEvidenceItems15 $Record $device.DeviceId)
        $pending=@($items|Where-Object {$_.Png -and $_.Provenance.CaptureMethod -notlike '*collector projection*'})
        $saved=@($items|Where-Object {$_.File -and $_.Source -eq 'Verified utility window'})
        $p=$null;$capture=$null;if($pending.Count){$p=$pending[-1]}elseif($saved.Count){$capture=$saved[-1]}
        $meta=if($p){$p.Provenance}elseif($capture){$capture.WindowProvenance}else{$null};$assisted=if($meta.TechnicianAssistedGpu){' - Technician-assisted GPU identity confirmation'}else{''}
        $index=if($null -ne $device.TaskManagerIndex){[string]$device.TaskManagerIndex}else{'?'}
        [pscustomobject]@{Key=$device.DeviceId;Label=('GPU '+$index+' - '+$device.Name+' - '+$(if($p -or $capture){'genuine image'}else{'MISSING'})+$assisted);Pending=$p;Capture=$capture;Device=$device;Kind=$(if($p){'Genuine GPU awaiting review'}elseif($capture){'Genuine retained GPU'}else{'No genuine GPU image'})}
    }
}
function Assert-GpuIdentityEvidence17($Record,$Provenance) {
    if($Provenance.TechnicianAssistedGpu){
        if($Provenance.PageVerified -or !$Provenance.TechnicianPageConfirmedBeforeCapture -or !$Provenance.TechnicianGpuIndexConfirmed -or !$Provenance.TechnicianAttestedAt){throw 'Assisted GPU evidence requires explicit dated index confirmation and cannot be labeled automatically verified'}
    }
    $device=@($Record.DeviceEvidence|Where-Object {$_.Category -eq 'GPU' -and $_.DeviceId -eq $Provenance.DeviceId})
    if($device.Count -ne 1 -or $null -eq $Provenance.GPUIndex -or $device[0].TaskManagerIndex -ne $Provenance.GPUIndex){throw 'GPU screenshot has no unique physical-device/index association'}
    $proof=$Provenance.PerformancePageProof
    if(!$proof.StableAcrossCapture -or !$proof.Before.Ready -or !$proof.After.Ready -or !$proof.Before.ExactModel -or !$proof.After.ExactModel){throw 'GPU identity was not verified before and after capture; no PNG accepted'}
    foreach($sample in @($proof.Before,$proof.After)){if($sample.DeviceId -ne $Provenance.DeviceId -or $sample.Index -ne $Provenance.GPUIndex -or (Normalize-DeviceName15 $sample.ExpectedModel) -ne (Normalize-DeviceName15 $device[0].Name)){throw 'GPU proof belongs to another physical adapter; reject image association'}}
}
function Get-SelectedGpuChoice17($Card) {
    $choices=@($Card.GpuChoice.Tag);$index=$Card.GpuChoice.SelectedIndex
    if($index -ge 0 -and $index -lt $choices.Count){return $choices[$index]}
}
function Show-GpuChoiceImage17($Card,$Choice,$Reports,$StageRelative) {
    if($Card.Picture.Image){$Card.Picture.Image.Dispose();$Card.Picture.Image=$null}
    if($Choice.Pending){$Card.Picture.Image=Convert-PendingEvidenceImage $Choice.Pending.Png}
    elseif($Choice.Capture){$source=[Drawing.Image]::FromFile((Resolve-ReportPath $Reports ($StageRelative+'/'+$Choice.Capture.File)));try{$Card.Picture.Image=New-Object Drawing.Bitmap $source}finally{$source.Dispose()}}
    $hasImage=($null -ne $Card.Picture.Image);$Card.Picture.Visible=$hasImage;$Card.NativePreview.Visible=!$hasImage
    if(!$hasImage){$Card.NativePreview.Text='No verified Task Manager screenshot for '+$Choice.Device.Name+'. Retry this GPU only. '+$Choice.Device.FailureReason}
    $Card.HasEvidence=$hasImage
}
