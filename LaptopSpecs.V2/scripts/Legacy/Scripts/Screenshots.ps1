# Screenshot manifest and image persistence. No desktop interaction on import.
function Get-ScreenshotTargets {
    @(
        [pscustomobject]@{Category='SystemInformation';FileName='01_System_Information.png';Label='System Information';Automatic=$true;Process='msinfo32';Instructions='Select System Summary. Make manufacturer, model, CPU, BIOS and installed RAM readable.'}
        [pscustomobject]@{Category='CPU';FileName='02_CPU.png';Label='CPU';Automatic=$false;Process='Taskmgr';Instructions='Task Manager > Performance > CPU. Navigate manually.'}
        [pscustomobject]@{Category='Memory';FileName='03_Memory.png';Label='Memory';Automatic=$false;Process='Taskmgr';Instructions='Task Manager > Performance > Memory. Slot information requires manufacturer verification.'}
        [pscustomobject]@{Category='Storage';FileName='04_Storage.png';Label='Storage';Automatic=$false;Process='Taskmgr';Instructions='Task Manager > Performance > Disk. Match disk number/model to InternalDisks; never select an external/unknown disk. Repeat per internal disk.'}
        [pscustomobject]@{Category='Battery';FileName='05_Battery_Health.png';Label='Battery Health';Automatic=$false;Process='';Instructions='Native battery viewer: scroll to installed batteries, design/full-charge capacity and cycles. No runtime guarantee.'}
        [pscustomobject]@{Category='Activation';FileName='06_Windows_Activation.png';Label='Windows Activation';Automatic=$false;Process='SystemSettings';Instructions='Review Activation page, avoiding account details. Do not change activation.'}
        [pscustomobject]@{Category='DeviceManager';FileName='07_Device_Manager.png';Label='Device Manager';Automatic=$true;Process='mmc';Instructions='Review device list and warning icons. Do not install or update drivers.'}
        [pscustomobject]@{Category='Display';FileName='08_Display_Settings.png';Label='Display Settings';Automatic=$false;Process='SystemSettings';Instructions='Review display resolution. Do not change settings or assume this is the internal panel.'}
    )
}
function Get-ScreenshotFileName($Category,[int]$Sequence=1) {
    $target=Get-ScreenshotTargets | Where-Object {$_.Category -ceq $Category}
    if (!$target -or $Sequence -lt 1 -or $Sequence -gt 99) {throw 'Invalid screenshot category or sequence'}
    if ($Sequence -eq 1) {return $target.FileName}
    return ([IO.Path]::GetFileNameWithoutExtension($target.FileName)+'_'+$Sequence+'.png')
}
function New-ScreenshotManifest {
    [pscustomobject]@{SchemaVersion=1;Entries=@(Get-ScreenshotTargets | ForEach-Object {
        [pscustomobject]@{Category=$_.Category;Status='Not Available';Reason='Not captured; technician review required';Captures=@();ReviewState='NOT STARTED';Events=@()}
    });Privacy='Window capture preferred. Desktop capture requires explicit selection. Every saved image requires preview approval.'}
}
function Add-ScreenshotResult($Manifest,$Category,$Status,$Reason,$Capture=$null) {
    $entry=$Manifest.Entries | Where-Object {$_.Category -ceq $Category}
    if (!$entry -or $Status -notin @('Saved','Not Available','Failed','Discarded')) {throw 'Invalid screenshot result'}
    $entry.Status=$Status; $entry.Reason=$Reason
    $state=switch ($Status) {'Saved' {'APPROVED'} 'Failed' {'CAPTURE FAILED'} 'Discarded' {'DISCARDED'} default {'REQUIRES MANUAL CAPTURE'}}
    Set-ScreenshotReviewState $Manifest $Category $state $Reason
    if ($null -ne $Capture) {$entry.Captures+= $Capture}
    # A failed additional attempt must not conceal an already approved image.
    if ($entry.Captures.Count -gt 0) {$entry.Status='Saved';if ($Status -ne 'Saved') {$entry.Reason='Approved images retained. Last attempt: '+$Reason}}
}
function Set-ScreenshotReviewState($Manifest,$Category,$State,$Reason) {
    if ($State -notin @('NOT STARTED','UTILITY OPENED','CAPTURE FAILED','PREVIEW READY','APPROVED','DISCARDED','REQUIRES MANUAL CAPTURE')) {throw 'Invalid screenshot review state'}
    $entry=$Manifest.Entries | Where-Object {$_.Category -ceq $Category}
    if (!$entry) {throw 'Unknown screenshot category'}
    if (!$entry.PSObject.Properties['ReviewState']) {$entry | Add-Member -NotePropertyName ReviewState -NotePropertyValue 'NOT STARTED'}
    if (!$entry.PSObject.Properties['Events']) {$entry | Add-Member -NotePropertyName Events -NotePropertyValue @()}
    $entry.ReviewState=$State
    $entry.Events+= [pscustomobject]@{State=$State;Reason=$Reason;Time=(Get-Date).ToString('o')}
}
function Invoke-CaptureWithRestoration([scriptblock]$Capture,[scriptblock]$Restore) {
    try {& $Capture} finally {& $Restore}
}
function Save-ApprovedScreenshot($Reports,$StageRelative,$Category,$Bitmap,$Mode,[bool]$Approved,[int]$Sequence=1,$Source='Selected utility window',$DiskNumber=$null,[bool]$DesktopConsent=$false) {
    if (!$Approved) {throw 'Screenshot must be previewed and approved before saving'}
    if ($Mode -notin @('Automatic','Manual')) {throw 'Invalid capture provenance'}
    if ($Source -eq 'Primary desktop' -and (!$DesktopConsent -or $Mode -ne 'Manual')) {throw 'Desktop capture requires explicit manual consent'}
    if ($Category -eq 'Storage' -and $null -eq $DiskNumber) {throw 'Storage screenshot requires a confirmed internal disk number'}
    $name=Get-ScreenshotFileName $Category $Sequence
    $relative=$StageRelative+'\Screenshots\'+$name
    $path=Resolve-ReportPath $Reports $relative
    if (Test-Path -LiteralPath $path) {throw 'Screenshot already exists; previous images are never overwritten'}
    if ($null -eq $Bitmap -or $Bitmap.Width -lt 100 -or $Bitmap.Height -lt 100) {throw 'Screenshot is missing or too small'}
    $stream=New-Object IO.MemoryStream
    try {$Bitmap.Save($stream,[Drawing.Imaging.ImageFormat]::Png);$bytes=$stream.ToArray()} finally {$stream.Dispose()}
    Assert-ReportSpace $Reports $bytes.Length
    $null=New-Item -ItemType Directory -Force -Path (Split-Path $path -Parent)
    $temp=Resolve-ReportPath $Reports ($relative+'.pending-'+[guid]::NewGuid().ToString('N').Substring(0,8))
    $file=[IO.File]::Open($temp,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try {$file.Write($bytes,0,$bytes.Length);$file.Flush($true)} finally {$file.Dispose()}
    $null=Resolve-ReportPath $Reports $relative
    [IO.File]::Move($temp,$path)
    [pscustomobject]@{File=('Screenshots/'+$name);Mode=$Mode;Source=$Source;Approved=$true;CapturedAt=(Get-Date).ToString('o');Width=$Bitmap.Width;Height=$Bitmap.Height;DiskNumber=$DiskNumber;DesktopConsent=$DesktopConsent;SHA256=(Get-ReportHash -LiteralPath $path -Algorithm SHA256).Hash}
}
function Save-ScreenshotManifest($Reports,$StageRelative,$Manifest,[switch]$Final) {
    $file=if ($Final) {'Manifest.json'} else {'Manifest-'+[guid]::NewGuid().ToString('N').Substring(0,8)+'.json'}
    $null=Write-ReportText $Reports ($StageRelative+'\Screenshots\'+$file) ($Manifest | ConvertTo-Json -Depth 15)
}
function Assert-ScreenshotManifest($Reports,$StageRelative,$Manifest) {
    $phase12=($Manifest.SchemaVersion -eq 2)
    $targets=if ($phase12) {@(Get-Phase12Targets -IncludeBattery:([bool]@($Manifest.Entries | Where-Object {$_.Category -eq 'Battery'}).Count))} else {@(Get-ScreenshotTargets)}
    if ($phase12 -and !$Manifest.FinalReviewApproved) {throw 'Final inspection screenshot review not approved'}
    if (@($Manifest.Entries).Count -ne $targets.Count) {throw 'Screenshot manifest must include every category'}
    foreach ($target in $targets) {
        if (@($Manifest.Entries | Where-Object {$_.Category -ceq $target.Category}).Count -ne 1) {throw 'Screenshot manifest categories are missing or duplicated'}
    }
    foreach ($entry in @($Manifest.Entries)) {
        $validStatuses=if ($phase12) {@('Saved','CAPTURE FAILED','NOT SUPPORTED','REQUIRES TECHNICIAN REVIEW')} else {@('Saved','Not Available','Failed','Discarded')}
        if (!$entry.Reason -or $entry.Status -notin $validStatuses -or ($entry.Status -eq 'Saved' -and !$entry.Captures.Count)) {throw 'Screenshot status or unavailable reason invalid'}
        foreach ($capture in @($entry.Captures)) {
            if (!$capture.Approved -or $capture.File -notmatch '^Screenshots/[0-9]{2}_[a-zA-Z_]+(?:_[0-9]+)?\.png$') {throw 'Invalid screenshot manifest record'}
            $path=Resolve-ReportPath $Reports ($StageRelative+'\'+$capture.File)
            if ($capture.Mode -notin @('Automatic','Manual')) {throw 'Screenshot provenance missing'}
            if ($phase12) {
                $target=$targets | Where-Object {$_.Category -eq $entry.Category}
                $stem=[regex]::Escape([IO.Path]::GetFileNameWithoutExtension($target.FileName))
                if (!$capture.CaptureValidated -or ($capture.Source -ne 'Verified utility window' -and !(Test-CommandCaptureProvenance $capture) -and !(Test-SpecialEvidence15 $capture $entry.Category)) -or $capture.DesktopConsent -or $capture.File -notmatch ('^Screenshots/'+$stem+'(?:_[0-9]+)?\.png$')) {throw 'Phase 1.2 screenshot identity, category or provenance invalid'}
                if ($capture.Source -eq 'Verified native report window') {
                    $native=Resolve-ReportPath $Reports ($StageRelative+'/'+$capture.WindowProvenance.NativeReportFile)
                    if ((Get-ReportHash $native).Hash -ne $capture.WindowProvenance.NativeReportSHA256) {throw 'Native report screenshot source changed'}
                }
                if (Test-CommandCaptureProvenance $capture) {
                    $textPath=Resolve-ReportPath $Reports ($StageRelative+'/'+$capture.WindowProvenance.TextFile)
                    if ((Get-ReportHash $textPath).Hash -ne $capture.WindowProvenance.TextSHA256) {throw 'Command output text hash mismatch'}
                }
            }
            if ($capture.CaptureMethod -like '*CopyFromScreen*' -and (!$capture.RegionFallbackConsent -or !$capture.RegionContentReviewed)) {throw 'Region fallback lacks explicit consent and pre-retention review'}
            if ($capture.PNGValidated) {$facts=Get-FinalizedPngFacts $path;if ($facts.SHA256 -ne $capture.SHA256) {throw 'Final PNG validation/hash mismatch'}}
            if (!(Test-Path -LiteralPath $path) -or (Get-ReportHash -LiteralPath $path -Algorithm SHA256).Hash -ne $capture.SHA256) {throw 'Approved screenshot missing or changed'}
        }
    }
    if ($phase12) {
        $directory=Resolve-ReportPath $Reports ($StageRelative+'\Screenshots')
        $tracked=@($Manifest.Entries | ForEach-Object {$_.Captures} | ForEach-Object {[IO.Path]::GetFileName($_.File)})+@($Manifest.ExcludedCaptures | Where-Object {$_.File} | ForEach-Object {[IO.Path]::GetFileName($_.File)})
        if (Test-Path -LiteralPath $directory) {foreach ($file in Get-ChildItem -LiteralPath $directory -File -Filter '*.png') {if ($file.Name -notin $tracked) {throw 'Untracked PNG blocks final save; inspection remains incomplete'}}}
    }
}
