function Get-VisualEvidenceKind($Capture,$Category) {
    if (Test-SpecialEvidence15 $Capture $Category) {if ($Category -eq 'Battery') {return 'NativeBattery'} else {return 'WindowsConsole'}}
    if ($Capture.Source -eq 'Verified utility window') {return 'WindowsUtility'}
    if (Test-CommandCaptureProvenance $Capture) {return 'CollectorProjection'}
    return 'Unknown'
}
function Update-DualEvidence($Record) {
    $groups=@{SystemInformation='Identity';CPU='Cpu';Memory='Memory';Storage='Storage';GPU='Graphics';WindowsVersion='Windows';Activation='Windows';Display='Graphics';DeviceManager='Hardware';RemoteManagement='RemoteManagement'}
    $categories=@(foreach ($entry in $Record.Screenshots.Entries) {
        $native=@();$supplemental=@()
        foreach ($capture in @($entry.Captures)) {
            if (!$capture) {continue}
            $kind=Get-VisualEvidenceKind $capture $entry.Category
            $capture | Add-Member EvidenceKind $kind -Force
            if ($kind -in @('WindowsUtility','NativeBattery','WindowsConsole')) {$native+=@($capture)} else {$supplemental+=@($capture)}
        }
        $collection=$Record.CollectionResults | Where-Object {$_.Name -eq $groups[$entry.Category]} | Select-Object -Last 1
        $pending=@(Get-PendingVisualEvidence $Record.InspectionId $entry.Category)
        [pscustomobject]@{Category=$entry.Category;StructuredStatus=$(if ($collection) {$collection.Status} else {'Not collected in this context'});UtilityStatus=$(if ($native.Count) {'PNG validated; '+$(if (@($native | Where-Object {!$_.Approved}).Count) {'review pending'} else {'technician approved'})} elseif ($pending.Count) {'Captured in memory; retention consent pending'} else {'MISSING'});UtilityCount=$native.Count;SupplementalStatus=$(if ($supplemental.Count) {'Actual collector projection; not a Windows utility screenshot'} else {'None'});SupplementalCount=$supplemental.Count;PendingPrivateImages=$pending.Count;FailureReason=$entry.Reason;Verification='Specifications require their own technician verification; image integrity is a separate check'}
    })
    $Record | Add-Member EvidenceCategories $categories -Force
    $Record | Add-Member EvidenceSummary ([pscustomobject]@{UtilityCategoriesCaptured=@($categories | Where-Object {$_.UtilityCount -gt 0}).Count;UtilityCategoriesMissing=@($categories | Where-Object {$_.UtilityCount -eq 0}).Count;SupplementalImages=(@($categories | Measure-Object SupplementalCount -Sum).Sum);PendingPrivateImages=(@($categories | Measure-Object PendingPrivateImages -Sum).Sum)}) -Force
}
function Get-PendingVisualEvidence([string]$InspectionId,[string]$Category) {
    if (!$script:PendingVisualEvidence -or !$script:PendingVisualEvidence.ContainsKey($InspectionId)) {return}
    $script:PendingVisualEvidence[$InspectionId] | Where-Object {!$Category -or $_.Category -eq $Category}
}
function Add-PendingVisualEvidence($Record,$Category,[string]$Png,$Provenance,$Mode='Automatic') {
    if($Record.ReviewPolicyVersion -ge 18){Set-UnresolvedAcknowledgment18 $Record $false}
    if ($Record.SchemaVersion -ge 6) {$Record | Add-Member RetentionPlanReviewed $false -Force}
    if (!$script:PendingVisualEvidence) {$script:PendingVisualEvidence=@{}}
    if (!$script:PendingVisualEvidence.ContainsKey($Record.InspectionId)) {$script:PendingVisualEvidence[$Record.InspectionId]=@()}
    $bytes=[Convert]::FromBase64String($Png)
    $memory=New-Object IO.MemoryStream (,$bytes);$image=$null;$bitmap=$null
    try {$image=[Drawing.Image]::FromStream($memory,$true,$true);if ($image.RawFormat.Guid -ne [Drawing.Imaging.ImageFormat]::Png.Guid -or $image.Width -lt 100 -or $image.Height -lt 100 -or ([long]$image.Width*$image.Height) -gt 40000000) {throw 'Pending evidence PNG format or dimensions invalid'};$bitmap=New-Object Drawing.Bitmap $image;$null=$bitmap.GetPixel($bitmap.Width-1,$bitmap.Height-1);$width=$bitmap.Width;$height=$bitmap.Height} finally {if ($bitmap) {$bitmap.Dispose()};if ($image) {$image.Dispose()};$memory.Dispose()}
    $sha=[Security.Cryptography.SHA256]::Create();try{$bufferHash=[BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-','')}finally{$sha.Dispose()}
    $size=(@($script:PendingVisualEvidence[$Record.InspectionId] | Measure-Object Bytes -Sum).Sum)+$bytes.Length
    if ($size -gt 128MB) {throw 'Private evidence memory limit reached; complete review before further captures'}
    $script:PendingVisualEvidence[$Record.InspectionId]+= @([pscustomobject]@{Id=[guid]::NewGuid().ToString('N');Category=$Category;Png=$Png;Bytes=$bytes.Length;SHA256=$bufferHash;PNGValidated=$true;Width=$width;Height=$height;Provenance=$Provenance;Mode=$Mode})
    Set-EvidenceOutcome $Record.Screenshots $Category 'REQUIRES TECHNICIAN REVIEW' 'Actual utility image captured in memory; no file retained until private-evidence consent at final review'
}
function Resolve-PendingVisualEvidence($Record,$Reports,$StageRelative,[bool]$Consent) {
    if ($Record.SchemaVersion -ge 6) {Resolve-Retention15 $Record $Reports $StageRelative;Update-DualEvidence $Record;return}
    foreach ($pending in @(Get-PendingVisualEvidence $Record.InspectionId)) {
        if ($Consent) {
            $image=Convert-PendingEvidenceImage $pending.Png
            try {
                if (!$pending.Presented) {throw ('Private original has not been presented in the dashboard: '+$pending.Category)}
                Confirm-ProductionImageReview $pending.Provenance
                $pending.Provenance | Add-Member PrivateRetentionConsent 'Explicit final-review consent' -Force
                $target=Get-Phase12Targets | Where-Object {$_.Category -eq $pending.Category}
                $capture=Register-ProductionScreenshot $Record $Reports $StageRelative $target $image $pending.Mode (New-EvidenceContext $Record) $pending.Provenance
                $capture | Add-Member DashboardPresented ([bool]$pending.Presented) -Force
            } finally {$image.Dispose()}
        } else {Set-EvidenceOutcome $Record.Screenshots $pending.Category 'REQUIRES TECHNICIAN REVIEW' 'Technician declined private original retention; no utility PNG retained'}
        # Remove only each successfully handled item. A save failure retains remaining in-memory evidence.
        $script:PendingVisualEvidence[$Record.InspectionId]=@($script:PendingVisualEvidence[$Record.InspectionId] | Where-Object {$_.Id -ne $pending.Id})
    }
    Update-DualEvidence $Record
}
function Clear-PendingVisualEvidence([string]$InspectionId) {
    if ($script:ConsoleOriginalText15) {$script:ConsoleOriginalText15.Remove($InspectionId)}
    if ($script:PendingVisualEvidence) {$script:PendingVisualEvidence.Remove($InspectionId)}
}
function Set-DashboardEvidencePresentation($Record,$View) {
    if (!$View.Form.Visible) {return}
    foreach ($entry in $Record.Screenshots.Entries) {
        $card=$View.Cards[$entry.Category]
        if (!$card -or !$card.Picture.Image -or ($View.CategoryPicker -and $View.CategoryPicker.SelectedIndex -gt 0 -and [string]$View.CategoryPicker.SelectedItem -ne $entry.Category)) {continue}
        foreach ($capture in $entry.Captures) {$capture | Add-Member DashboardPresented $true -Force}
        foreach ($pending in @(Get-PendingVisualEvidence $Record.InspectionId $entry.Category)) {$pending | Add-Member Presented $true -Force}
    }
}
function Show-PendingEvidenceGallery($Pending,$Owner) {
    $gallery=New-Object Windows.Forms.Form;$gallery.Text='PRIVATE ORIGINALS - memory only until final retention consent';$gallery.Size=New-Object Drawing.Size 1000,750
    $combo=New-Object Windows.Forms.ComboBox;$combo.Dock='Top';$combo.DropDownStyle='DropDownList'
    $picture=New-Object Windows.Forms.PictureBox;$picture.Dock='Fill';$picture.SizeMode='Zoom'
    $gallery.Controls.Add($picture);$gallery.Controls.Add($combo)
    foreach ($item in $Pending) {$null=$combo.Items.Add($item.Category+' - '+$item.Id)}
    $combo.Add_SelectedIndexChanged(({if ($picture.Image) {$picture.Image.Dispose()};$picture.Image=Convert-PendingEvidenceImage $Pending[$combo.SelectedIndex].Png}).GetNewClosure())
    $combo.SelectedIndex=0
    try {$null=$gallery.ShowDialog($Owner)} finally {if ($picture.Image) {$picture.Image.Dispose()};$gallery.Dispose()}
}
function Register-NativeBatteryEvidence($Record,$Reports,$StageRelative) {
    $artifacts=@()
    foreach ($relative in @($Record.BatteryEvidence.Html,$Record.BatteryEvidence.Xml)) {
        if (!$relative) {continue};$path=Resolve-ReportPath $Reports ($StageRelative+'/'+$relative)
        if (Test-Path -LiteralPath $path -PathType Leaf) {$artifacts+=@([pscustomobject]@{Kind='NativeBatteryReport';File=$relative;SHA256=(Get-ReportHash $path).Hash;ValidatedAt=(Get-Date).ToUniversalTime().ToString('o')})}
    }
    $existing=@($Record.NativeReportArtifacts | Where-Object {$_.File -notin @($artifacts.File)})
    $Record | Add-Member NativeReportArtifacts @($existing+$artifacts) -Force
}
function Get-TaskManagerGpuIndices($Names) {
    $indices=@(@(foreach ($name in @($Names)) {if ($name -match '^GPU\s+(\d{1,2})(?:\s|$)' -and [int]$Matches[1] -lt 32) {[int]$Matches[1]}}) | Sort-Object -Unique)
    if ($indices.Count -gt 16) {throw 'Ambiguous GPU navigation discovery'}
    return $indices
}
