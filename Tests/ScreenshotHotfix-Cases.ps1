# No desktop interaction: window metadata, capture jobs and restoration are mocked.
. (Join-Path $app 'App\ScreenshotReview.ps1')
$systemWindow=[pscustomobject]@{Handle=111;ProcessId=100;Executable=(Join-Path $env:SystemRoot 'System32\msinfo32.exe');Title='System Information';Visible=$true;CommandLine='msinfo32.exe';DedicatedBatteryViewer=$false}
$deviceWindow=[pscustomobject]@{Handle=222;ProcessId=200;Executable=(Join-Path $env:SystemRoot 'System32\mmc.exe');Title='Device Manager';Visible=$true;CommandLine=('mmc.exe "'+$env:SystemRoot+'\System32\devmgmt.msc"');DedicatedBatteryViewer=$false}
Assert (Test-UtilityWindowIdentity 'SystemInformation' $systemWindow) 'Discovery validates system utility executable and title'
Assert (Test-UtilityWindowIdentity 'DeviceManager' $deviceWindow) 'Discovery validates Device Manager MMC snap-in identity'
Assert (!(Test-UtilityWindowIdentity 'SystemInformation' $systemWindow 999)) 'Wrong utility process ID rejected'
$wrong=$systemWindow | Select-Object *;$wrong.Executable='C:\untrusted\msinfo32.exe'
Assert (!(Test-UtilityWindowIdentity 'SystemInformation' $wrong)) 'Executable basename alone cannot identify a trusted utility'
$wrong=$deviceWindow | Select-Object *;$wrong.CommandLine='mmc.exe other.msc'
Assert (!(Test-UtilityWindowIdentity 'DeviceManager' $wrong)) 'Unrelated MMC snap-in cannot be captured as Device Manager'
$wrong=$systemWindow | Select-Object *;$wrong.Visible=$false
Assert (!(Test-UtilityWindowIdentity 'SystemInformation' $wrong)) 'Invisible utility window rejected'
Assert ((Select-UtilityWindow 'SystemInformation' @($deviceWindow,$systemWindow)).Handle -eq 111) 'Discovery selects only the intended utility category'
Assert-Throws {Select-UtilityWindow 'SystemInformation' @()} 'Missing utility windows produce a clear failure'
Assert-Throws {Select-UtilityWindow 'SystemInformation' @($systemWindow,$systemWindow)} 'Ambiguous utility windows require manual selection'
$wrong=[pscustomobject]@{Handle=333;ProcessId=300;Visible=$true;Executable='C:\other.exe';Title='Unrelated foreground';CommandLine=''}
Assert (!(Test-UtilityWindowIdentity 'CPU' $wrong)) 'Incorrect foreground/unrelated process cannot be used for manual capture'
$snapshot=[pscustomobject]@{SummarySelected=$true;HasDataControl=$true;HasDeviceTree=$false;TreeItems=0}
Assert (Test-AutomaticScreenshotContent 'SystemInformation' '' $snapshot) 'Readiness supports selected System Summary plus visible data control without every offscreen label'
$snapshot.SummarySelected=$false
Assert (!(Test-AutomaticScreenshotContent 'SystemInformation' '' $snapshot)) 'Unselected System Summary is not sufficient readiness evidence'
$snapshot.HasDeviceTree=$true;$snapshot.TreeItems=3
Assert (Test-AutomaticScreenshotContent 'DeviceManager' '' $snapshot) 'Device Manager readiness supports populated native tree evidence'
$snapshot.TreeItems=0
Assert (!(Test-AutomaticScreenshotContent 'DeviceManager' '' $snapshot)) 'Empty Device Manager tree remains not ready'
$restoration=@{Restored=$false;Calls=0}
Assert-Throws {Invoke-CaptureWithRestoration {throw 'Mock manual capture API failure'} {$restoration.Restored=$true;$restoration.Calls++}} 'Manual capture API failure remains visible'
Assert ($restoration.Restored -and $restoration.Calls -eq 1) 'Manual failure always invokes restoration once'
$restoration.Restored=$false
$result=Invoke-CaptureWithRestoration {'preview fixture'} {$restoration.Restored=$true}
Assert ($result -eq 'preview fixture' -and $restoration.Restored) 'Successful preview result also restores the review interface'
$fakeFailed=[pscustomobject]@{State='Failed';ChildJobs=@([pscustomobject]@{JobStateInfo=[pscustomobject]@{Reason=[pscustomobject]@{Message='Mock screenshot timeout'}}})}
Assert-Throws {Receive-WindowScreenshot $fakeFailed} 'Failed asynchronous capture job cannot become a successful preview'
$reviewManifest=New-ScreenshotManifest
Set-ScreenshotReviewState $reviewManifest 'CPU' 'UTILITY OPENED' 'Task Manager opened'
Assert (($reviewManifest.Entries | Where-Object {$_.Category -eq 'CPU'}).Status -eq 'Not Available') 'Opening a utility does not mark screenshot success'
Set-ScreenshotReviewState $reviewManifest 'CPU' 'PREVIEW READY' 'Mock image preview'
Assert (($reviewManifest.Entries | Where-Object {$_.Category -eq 'CPU'}).Captures.Count -eq 0) 'Preview readiness does not save or approve a screenshot'
Add-ScreenshotResult $reviewManifest 'CPU' 'Discarded' 'Mock discard for retake'
Assert (($reviewManifest.Entries | Where-Object {$_.Category -eq 'CPU'}).ReviewState -eq 'DISCARDED') 'Discard has its own visible review state'
Set-ScreenshotReviewState $reviewManifest 'CPU' 'PREVIEW READY' 'Mock retake preview'
Assert (($reviewManifest.Entries | Where-Object {$_.Category -eq 'CPU'}).Events.Count -eq 4) 'Retake preserves review-state history'
Add-ScreenshotResult $reviewManifest 'CPU' 'Failed' 'Mock bounded readiness failure'
Assert (($reviewManifest.Entries | Where-Object {$_.Category -eq 'CPU'}).ReviewState -eq 'CAPTURE FAILED') 'Failed automatic capture has explicit state and explanation'
Assert-Throws {Set-ScreenshotReviewState $reviewManifest 'CPU' 'SUCCESS' 'unsupported'} 'Unknown UI status rejected'
# Instantiate and lay out invisible forms only. Never Show, Run, capture, or read desktop windows.
foreach ($dimensions in @(@(640,480),@(800,600),@(1024,768),@(1366,768))) {
    $v=New-ScreenshotReviewView $dimensions[0] $dimensions[1]
    try {
        $v.Form.PerformLayout();$v.Outer.PerformLayout();& $v.ResizeHandler
        Assert ($v.Finish.Parent.Bounds.Bottom -le $v.Form.ClientSize.Height+2 -and $v.Finish.Bounds.Right -le $v.Finish.Parent.ClientSize.Width+2) "Finish control remains inside footer at $($dimensions -join 'x')"
        Assert ($v.Scroll.AutoScroll -and $v.OpenRow.WrapContents -and $v.ApprovalRow.WrapContents -and $v.Form.AutoScaleMode -eq 'Dpi') "Scrollable responsive layout at $($dimensions -join 'x')"
        Assert (!$v.Form.Visible) 'Layout checks do not show the test form'
    } finally {$v.Form.Dispose()}
}
foreach ($scale in @(1.25,1.5,2)) {
    $v=New-ScreenshotReviewView 1024 768
    try {
        $v.Form.Scale((New-Object Drawing.SizeF $scale,$scale));$v.Form.PerformLayout();& $v.ResizeHandler
        Assert ($v.Finish.Bounds.Right -le $v.Finish.Parent.ClientSize.Width+2 -and $v.Finish.Bounds.Bottom -le $v.Finish.Parent.ClientSize.Height+2) "Footer bounds remain accessible after $($scale*100)% scaling"
    } finally {$v.Form.Dispose()}
}
$newUI=Get-Content -Raw -LiteralPath (Join-Path $app 'App\ScreenshotReview.ps1')
Assert ($newUI -match '\[Windows.Forms.Application\]::Run\(\$form\)' -and $newUI -notmatch '\$form\.Hide\(|\$form\.ShowDialog\(') 'Review lifecycle no longer hides/disposes a modal ShowDialog form'
Assert ($newUI -match 'Start-WindowScreenshotJob' -and $newUI -match 'Add_Tick' -and $newUI -notmatch 'Wait-Job') 'GUI polls bounded jobs instead of blocking the UI thread'
Assert ($newUI -match 'AddSeconds\(25\)' -and $newUI -match 'Invoke-CaptureWithRestoration') 'GUI watchdog and exception-safe restoration are wired into capture completion'
