# File/provenance regression only. These fixtures are never live capture results.
$hashRoot=Join-Path $sampleRoot 'HashChecks';$null=New-Item -ItemType Directory -Force $hashRoot
$hashFile=Join-Path $hashRoot 'abc.txt';[IO.File]::WriteAllText($hashFile,'abc',[Text.Encoding]::ASCII)
Assert ((Get-ReportHash $hashFile).Hash -eq 'BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD') '.NET SHA-256 matches published abc digest without Get-FileHash dependency'
$locked=[IO.File]::Open($hashFile,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::None)
try {Assert-Throws {Get-ReportHash $hashFile -Attempts 2} 'File-lock conflicts stop after bounded hash retries'} finally {$locked.Dispose()}
Assert-Throws {Get-FinalizedPngFacts $hashFile} 'Non-PNG data cannot be registered as image'
$bmp=New-Object Drawing.Bitmap 160,120;$g=[Drawing.Graphics]::FromImage($bmp)
try {$g.Clear([Drawing.Color]::White);$g.DrawString('UNIT FIXTURE',[Drawing.SystemFonts]::DefaultFont,[Drawing.Brushes]::Black,5,5);$png=Join-Path $hashRoot 'UNIT-ONLY.png';$bmp.Save($png,[Drawing.Imaging.ImageFormat]::Png)} finally {$g.Dispose();$bmp.Dispose()}
$facts=Get-FinalizedPngFacts $png
Assert ($facts.Width -eq 160 -and $facts.Height -eq 120 -and $facts.SHA256 -eq (Get-ReportHash $png).Hash) 'Finalized PNG is fully decoded and hashed consistently'
$exclusive=[IO.File]::Open($png,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::None);$exclusive.Dispose()
Assert ($true) 'PNG validation disposes file and image handles'
$testRecord=New-TestInspection12 'provenance';$testRecord.DataOrigin='Windows query observations (unit-only input)'
$testRecord.CollectionResults=@([pscustomobject]@{Name='Memory';Status='Complete';CompletedAt='2026-01-01T01:02:03Z'})
Update-InspectionProvenance $testRecord
$field=$testRecord.ReviewFields | Where-Object {$_.Key -eq 'RAM'}
Assert ($field.CollectionMethod -eq 'GetPhysicallyInstalledSystemMemory' -and $field.CollectedAt -eq '2026-01-01T01:02:03Z') 'Installed RAM provenance names its API and actual collection timestamp'
Assert ($field.Status -ne 'VERIFIED' -and $field.EvidenceReferences.Count -eq 0 -and $field.VerificationNote -match 'No PNG') 'Missing screenshot is not claimed as successful verification'
Set-InspectionCorrection $testRecord 'RAM' '16GB RAM' 'VERIFIED' 'Technician explicit independent confirmation'
Update-InspectionProvenance $testRecord
Assert ($field.VerificationNote -eq 'Technician explicit independent confirmation' -and $field.Status -eq 'VERIFIED' -and $testRecord.Corrections.Count -eq 1) 'Evidence refresh preserves explicit technician verification and correction history'
$testRecord.Screenshots.Entries[0].Captures=@([pscustomobject]@{CaptureValidated=$false;File='Screenshots/nonexistent.png';SHA256='FAKE'})
Update-InspectionProvenance $testRecord
Assert (@(($testRecord.ReviewFields | Where-Object {$_.Key -eq 'Model'}).EvidenceReferences).Count -eq 0) 'Unvalidated and nonexistent screenshots never become source evidence'
$productionSource=Get-Content -Raw (Join-Path $app 'Scripts\ProductionCapture.ps1')
Assert ($productionSource -match 'ExpectedCreated' -and $productionSource -match 'Wait-OwnedUtility' -and $productionSource -match 'CloseOwnedUtility') 'Production pipeline binds owned process creation and preserves unrelated utilities'
$nativeSource=Get-Content -Raw (Join-Path $app 'Scripts\ScreenshotNative.cs')
Assert ($nativeSource -match 'DwmGetWindowAttribute' -and $nativeSource -match 'SetThreadDpiAwarenessContext' -and $nativeSource -match 'Another visible window overlaps target region') 'Native region path enforces physical bounds and occlusion guard'
Assert ($productionSource -match 'DeferHumanReview' -and $productionSource -match 'Show-TargetRegionRetentionReview' -and $productionSource -match 'RegionContentReviewed') 'Region/manual retention has explicit human review instead of automatic approval'
$source=Get-Content -Raw (Join-Path $app 'Scripts\Inspection12.ps1')
Assert ($source.IndexOf('$facts=Get-FinalizedPngFacts $temp') -lt $source.IndexOf('[IO.File]::Move($temp,$path)')) 'PNG decoding and hash complete before final file naming'

Assert-Throws {[InspectionCapture]::Region([IntPtr]::Zero,$false)} 'Region capture refuses to run without explicit enablement'
Assert-Throws {[InspectionCapture]::Region([IntPtr]::Zero,$true)} 'Region capture rejects invalid target instead of defaulting to desktop'
$pending=[pscustomobject]@{RegionReviewRequired=$true}
Confirm-ProductionImageReview $pending
Assert ($pending.TechnicianPageReviewed -and $pending.RegionFallbackConsent -and $pending.RegionContentReviewed -and $pending.ReviewedAt) 'Explicit review records page, region consent and privacy confirmation separately'

$guardRecord=New-TestInspection12 'manualguard';$guardRecord.SchemaVersion=4
$guardResult=Invoke-ProductionScreenshot (Get-Phase12Targets | Where-Object {$_.Category -eq 'CPU'}) $guardRecord $reports 'INCOMPLETE-manualguard' 1 'Manual'
Assert ($guardResult.Status -eq 'FAIL' -and $guardResult.Stage -eq 'Pre-capture confirmation' -and !$guardResult.Capture) 'Manual capture refuses pixels before explicit technician page confirmation'

$externalRecord=New-TestInspection12 'external-storage';$externalRecord.EffectiveSpecifications.WindowsSystemDisk=@([pscustomobject]@{Number=8;Model='External Windows boot disk fixture';Classification='External'})
Assert ($null -eq (New-EvidenceContext $externalRecord).WindowsDiskNumber) 'External or unclassified Windows disks are not eligible as advertised internal storage evidence'

$roleInput=@{Adapters=@([pscustomobject]@{Name='UNIT GPU';PNPDeviceID='PCI\VEN_1234&DEV_5678&SUBSYS_11223344'},[pscustomobject]@{Name='Virtual UNIT display';PNPDeviceID='ROOT\DISPLAY'});Topology=@{CollectedAt='2026-01-01T00:00:00Z';Adapters=@([pscustomobject]@{VendorId=0x1234;DeviceId=0x5678;SubSystemId=0x11223344;IsHardware=$true;IsIntegrated=$false;Error=$null})}}
$roles=@(Get-ReportedGraphicsRoles $roleInput)
Assert ($roles[0].Role -eq 'Dedicated (DXCore reported)' -and $roles[0].Status -eq 'REPORTED') 'GPU type comes from matched DXCore properties, not vendor or memory-size guesses'
Assert ($roles[1].Role -match 'name indicator; Requires Verification') 'Virtual-name indicators are kept separate from proven hardware classifications'
$roleInput.Topology.Adapters=@($roleInput.Topology.Adapters[0],$roleInput.Topology.Adapters[0])
Assert ((Get-ReportedGraphicsRoles $roleInput | Select-Object -First 1).Role -eq 'Requires Verification') 'Ambiguous hardware-ID matches do not assign integrated/dedicated type'
