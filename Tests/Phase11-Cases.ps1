# No UI is opened, captured or manipulated by this suite. Fixture PNGs are labelled.
. (Join-Path $app 'Scripts\ScreenshotCapture.ps1')
$memoryJob=Invoke-CollectionTask 'Actual memory collector with mocked native API' {
    Add-Type -TypeDefinition 'public static class InstalledMemory { public static bool GetPhysicallyInstalledSystemMemory(out System.UInt64 kb) {kb=16777216;return true;} }'
    function Get-CimInstance($ClassName) {
        switch ($ClassName) {
            'Win32_OperatingSystem' {[pscustomobject]@{TotalVisibleMemorySize=16661888}}
            'Win32_PhysicalMemory' {@([pscustomobject]@{Capacity=8589934592;SMBIOSMemoryType=26;ConfiguredClockSpeed=2400},[pscustomobject]@{Capacity=8589934592;SMBIOSMemoryType=26;ConfiguredClockSpeed=2400})}
            'Win32_PhysicalMemoryArray' {[pscustomobject]@{MemoryDevices=2}}
            default {throw 'Unexpected provider; real hardware queries are forbidden in this test'}
        }
    }
    & (Get-CollectionDefinitions)['Memory']
} @() 15
Assert ($memoryJob.Status -eq 'Complete' -and $memoryJob.Data.InstalledBytes -eq 16GB -and $memoryJob.Data.Modules.Count -eq 2) 'Actual Memory collection definition and UInt64 native-call boundary execute successfully'
$memoryRaw=@{Identity=@{System=@{TotalPhysicalMemory=17061695488}};Memory=$memoryJob.Data}
$memorySpec=Convert-Hardware $memoryRaw ''
Assert ($memorySpec.RAM -eq '16GB RAM' -and $memorySpec.RAMDiscrepancy -notlike 'Requires*') '16 GiB installed versus 15.89 GiB usable is not an installed discrepancy'
Assert ($memorySpec.SystemReportedRAMBytes -eq 17061695488 -and $memorySpec.UsableRAMBytes -lt 16GB -and $memorySpec.ModuleReportedRAMBytes -eq 16GB) 'All four memory observations remain distinct'
$memoryRaw.Memory.InstalledBytes=32GB
Assert ((Convert-Hardware $memoryRaw '').RAMDiscrepancy -like 'Requires*') 'Comparable installed/module mismatch remains a warning'
$memoryRaw.Memory.InstalledBytes=$null
Assert ((Convert-Hardware $memoryRaw '').RAMAvailability -like 'Requires*') 'Missing installed source is an availability warning, not inferred capacity'
Assert ((Get-ScreenshotTargets).Count -eq 8) 'Eight required screenshot categories'
Assert ((Get-ScreenshotFileName 'SystemInformation') -eq '01_System_Information.png' -and (Get-ScreenshotFileName 'Display') -eq '08_Display_Settings.png') 'Required screenshot filename mapping'
Assert ((Get-ScreenshotFileName 'Storage' 2) -eq '04_Storage_2.png') 'Multiple internal disk screenshot filenames'
Assert-Throws {Get-ScreenshotFileName '..\escape'} 'Screenshot category traversal rejected'
Assert-Throws {Get-ScreenshotFileName 'CPU' 0} 'Invalid screenshot sequence rejected'
$manifest=New-ScreenshotManifest
Assert (@($manifest.Entries | Where-Object {$_.Status -eq 'Not Available' -and $_.Captures.Count -eq 0}).Count -eq 8) 'Missing screenshots are explicit; no placeholders created'
Add-ScreenshotResult $manifest 'CPU' 'Failed' 'Mock capture failure'
Assert (($manifest.Entries | Where-Object {$_.Category -eq 'CPU'}).Reason -eq 'Mock capture failure') 'Capture failures retained in manifest'
Add-ScreenshotResult $manifest 'CPU' 'Discarded' 'Technician discarded unapproved preview'
Assert (($manifest.Entries | Where-Object {$_.Category -eq 'CPU'}).Captures.Count -eq 0) 'Discarded preview creates no saved capture entry'
Assert (!(Test-AutomaticScreenshotContent 'CPU' 'Performance CPU')) 'Task Manager automatic navigation deliberately falls back to manual'
Assert (Test-AutomaticScreenshotContent 'SystemInformation' 'System Summary System Manufacturer System Model Processor BIOS Installed Physical Memory') 'Automatic system-information capture requires expected content'
Assert (!(Test-AutomaticScreenshotContent 'SystemInformation' 'Unrelated window System Summary')) 'Unrelated or incomplete system page rejected'
Assert (Test-AutomaticScreenshotContent 'DeviceManager' 'Device Manager Disk drives Display adapters') 'Automatic Device Manager content validation'
Assert (!(Test-AutomaticScreenshotContent 'Activation' 'Activation')) 'Settings page requires manual fallback'
# Compile only; these calls do not open windows or capture desktop pixels.
Initialize-CaptureRuntime
Assert ($null -ne ('InspectionCapture' -as [type])) 'Native capture backend compiles without interacting with desktop'
$png=New-Object Drawing.Bitmap 640,200
$graphics=[Drawing.Graphics]::FromImage($png)
$font=New-Object Drawing.Font 'Arial',14
try {$graphics.Clear([Drawing.Color]::White);$graphics.DrawString('TEST FIXTURE - NOT A WINDOWS SCREENSHOT',$font,[Drawing.Brushes]::Black,10,70)} finally {$font.Dispose();$graphics.Dispose()}
try {
    $screenshotStage='INCOMPLETE-shots';$null=New-Item -ItemType Directory -Force -Path (Join-Path $reports $screenshotStage)
    Assert-Throws {Save-ApprovedScreenshot $reports $screenshotStage 'CPU' $png 'Manual' $false} 'Unapproved preview cannot be saved'
    Assert-Throws {Save-ApprovedScreenshot $reports '..\escape' 'CPU' $png 'Manual' $true} 'Screenshot output cannot escape inspection directory'
    Assert-Throws {Save-ApprovedScreenshot $reports $screenshotStage 'CPU' $png 'Automatic' $true 1 'Primary desktop' $null $true} 'Automatic capture cannot use entire desktop'
    Assert-Throws {Save-ApprovedScreenshot $reports $screenshotStage 'CPU' $png 'Manual' $true 1 'Primary desktop' $null $false} 'Desktop capture requires explicit consent'
    Assert-Throws {Save-ApprovedScreenshot $reports $screenshotStage 'Storage' $png 'Manual' $true} 'Storage image requires internal disk confirmation'
    $shot=Save-ApprovedScreenshot $reports $screenshotStage 'CPU' $png 'Manual' $true 1 'Synthetic test fixture - not captured hardware'
    Add-ScreenshotResult $manifest 'CPU' 'Saved' 'Fixture approved for automated tests only' $shot
    Assert ($shot.File -eq 'Screenshots/02_CPU.png' -and $shot.Mode -eq 'Manual' -and $shot.Approved) 'Manual save records provenance approval dimensions and hash'
    Assert-Throws {Save-ApprovedScreenshot $reports $screenshotStage 'CPU' $png 'Manual' $true} 'Existing screenshot is never overwritten'
    $retake=Save-ApprovedScreenshot $reports $screenshotStage 'CPU' $png 'Manual' $true 2 'Synthetic test fixture - not captured hardware'
    Assert ($retake.File -eq 'Screenshots/02_CPU_2.png') 'Retake saves separately without altering previous approved image'
    Add-ScreenshotResult $manifest 'CPU' 'Failed' 'Later retake failed'
    Assert (($manifest.Entries | Where-Object {$_.Category -eq 'CPU'}).Status -eq 'Saved') 'Failed retake does not conceal earlier saved screenshot'
    Save-ScreenshotManifest $reports $screenshotStage $manifest
    Save-ScreenshotManifest $reports $screenshotStage $manifest -Final
    $manifestFile=Join-Path $reports ($screenshotStage+'\Screenshots\Manifest.json')
    $decoded=Get-Content -Raw -LiteralPath $manifestFile | ConvertFrom-Json
    Assert ($decoded.Entries.Count -eq 8 -and ($decoded.Entries | Where-Object {$_.Category -eq 'CPU'}).Captures[0].Mode -eq 'Manual') 'Screenshot manifest round-trips provenance and missing reasons'
    Assert-ScreenshotManifest $reports $screenshotStage $manifest
    Assert $true 'Screenshot manifest verifies approved file hashes and containment'
    $badManifest=$manifest | ConvertTo-Json -Depth 15 | ConvertFrom-Json
    $badManifest.Entries[0].Reason=''
    Assert-Throws {Assert-ScreenshotManifest $reports $screenshotStage $badManifest} 'Missing screenshot must retain an unavailable reason'
    $badManifest=$manifest | ConvertTo-Json -Depth 15 | ConvertFrom-Json
    ($badManifest.Entries | Where-Object {$_.Category -eq 'CPU'}).Captures[0].SHA256='wrong'
    Assert-Throws {Assert-ScreenshotManifest $reports $screenshotStage $badManifest} 'Changed screenshot content blocks report finalization'
    $badManifest=$manifest | ConvertTo-Json -Depth 15 | ConvertFrom-Json
    ($badManifest.Entries | Where-Object {$_.Category -eq 'CPU'}).Captures[0].File='../outside.png'
    Assert-Throws {Assert-ScreenshotManifest $reports $screenshotStage $badManifest} 'Malicious screenshot manifest path rejected'
    Assert-Throws {Save-ScreenshotManifest $reports $screenshotStage $manifest -Final} 'Final screenshot manifest cannot overwrite previous inspection data'
    $recordShots=$record | ConvertTo-Json -Depth 40 | ConvertFrom-Json
    $recordShots.InspectionId='shots'
    $recordShots | Add-Member -NotePropertyName Screenshots -NotePropertyValue $manifest
    $outShots=Write-Inspection $sampleRoot $recordShots (Join-Path $reports $screenshotStage)
    $savedShots=Get-Content -Raw -LiteralPath (Join-Path $outShots 'Raw Data\Inspection.json') | ConvertFrom-Json
    Assert ($savedShots.Screenshots.Entries.Count -eq 8 -and (Test-Path -LiteralPath (Join-Path $outShots 'Screenshots\02_CPU.png'))) 'Final inspection JSON and directory integrate screenshot records'
    Assert ((Get-Content -Raw -LiteralPath (Join-Path $outShots 'Laptop Specifications.txt')) -match 'SCREENSHOTS.*approved genuine') 'Readable report includes screenshot status'
} finally {$png.Dispose()}
$captureSource=Get-Content -Raw -LiteralPath (Join-Path $app 'Scripts\ScreenshotCapture.ps1')
$uiSource=Get-Content -Raw -LiteralPath (Join-Path $app 'App\ScreenshotReview.ps1')
Assert ($captureSource -notmatch 'SendKeys|mouse_event|SetCursorPos|Invoke-WebRequest|Invoke-RestMethod' -and $uiSource -notmatch 'SendKeys|mouse_event|SetCursorPos|Invoke-WebRequest|Invoke-RestMethod') 'No coordinate clicking OCR or upload code in screenshot workflow'
Assert ($uiSource -match 'ENTIRE PRIMARY DESKTOP' -and $uiSource -match 'Approve screenshot' -and $uiSource -match 'Discard preview') 'Manual UI contains explicit desktop warning preview approval and discard controls'
Assert ($uiSource -match 'e.Url.AbsoluteUri -ne \$allowed') 'Battery viewer restricts navigation to local battery report'
