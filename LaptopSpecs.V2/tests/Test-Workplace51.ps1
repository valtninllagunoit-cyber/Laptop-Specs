param([Parameter(Mandatory)][string]$ResultPath)
# Alpha 5.1 synthetic replay of the 5.0 Windows 10 workplace run (Intel NUC7i7BNH, 19045, inspection 5a0000000004):
# CPU navigation after compact expansion, blank Activation pixels, generic-driver GPU, Advanced Display readiness and
# OEM key query states. Decision functions, offline fixtures and one in-memory bitmap only: no Task Manager, Settings,
# console or property sheet is opened here. Physical Windows 10 validation remains open.
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
$base=Join-Path $root 'scripts'
. "$base\Legacy\Scripts\Core.ps1"
. "$base\Collectors\Licensing45.ps1"
. "$base\Legacy\Scripts\ProductionCapture.ps1"
. "$base\Legacy\Scripts\ScreenshotCapture.ps1"
. "$base\Collectors\AdvancedDisplay3.ps1"
$checks=New-Object 'Collections.Generic.List[string]'
function Check($value,$label){if(!$value){throw $label};$checks.Add($label)}
function Control($name,$type){[pscustomobject]@{Name=$name;Type=$type}}

# --- CPU: Task Manager navigation after compact expansion (root cause of the 12/18 CPU failure) -------------------
$compact=Get-TaskManagerViewState50 @((Control 'More details' 'Button'))
$rebuilding=Get-TaskManagerViewState50 @((Control 'Fewer details' 'Button'))   # observed on the NUC: tabs 0, Fewer details 1
$expanded=Get-TaskManagerViewState50 @((Control 'Performance' 'TabItem'),(Control 'Fewer details' 'Button'))
Check ((Get-TaskManagerNextStep51 $compact $false) -eq 'Expand') 'Compact view is expanded once'
Check ((Get-TaskManagerNextStep51 $compact $true) -eq 'Wait') 'Compact view after an expansion attempt is never expanded twice'
Check ((Get-TaskManagerNextStep51 $rebuilding $true) -eq 'Wait') 'NUC replay: Unrecognized view with Fewer details after expansion waits and retries instead of failing'
Check ((Get-TaskManagerNextStep51 $rebuilding $false) -eq 'Wait') 'Already-expanded view still rebuilding its tabs waits'
Check ((Get-TaskManagerNextStep51 $expanded $true) -eq 'Select') 'Performance exposed after expansion is selected semantically'
Check ((Get-TaskManagerNextStep51 $expanded $false) -eq 'Select') 'Windows 11 and expanded Windows 10 select immediately'
Check ((Get-TaskManagerNextStep51 (Get-TaskManagerViewState50 @()) $false) -eq 'Fail') 'Nothing recognizable fails without guessing'
$nav=Get-Content -Raw -LiteralPath "$base\Legacy\Scripts\TaskManagerNavigation164.ps1"
$select=($nav -split 'function Select-TaskManagerPerformance50')[1]
Check ($select -match 'Get-TaskManagerFreshRoot51 \$Root \$Handle' -and $select -match "Select-SemanticNavigation13 \`$root '\^Performance\`$' \`$Handle") 'Every Performance retry re-reads the tree from the window handle and retries UIA/MSAA navigation'
Check ($select -match 'ElapsedMilliseconds -lt 6000' -and $select -match 'Start-Sleep -Milliseconds 150') 'Performance navigation is bounded (6 s budget, 150 ms polls), no blind delay'
$expand=($nav -split 'function Expand-TaskManagerCompact50')[1] -split 'function Select-TaskManagerPerformance50' | Select-Object -First 1
Check ($expand -match 'Get-TaskManagerControls50 \(Get-TaskManagerFreshRoot51 \$Root \$Handle\)') 'Expansion polling reads a fresh tree (the 5.0 stale-root poll is gone)'
Check ($nav -notmatch 'Stop-Process|\.Kill\(|SendKeys|mouse_event|SetCursorPos') 'Navigation never kills processes, sends keys or moves the mouse'
$capture=Get-Content -Raw -LiteralPath "$base\Legacy\Scripts\ScreenshotCapture.ps1"
Check ($capture -match '\$root=\[Windows\.Automation\.AutomationElement\]::FromHandle\(\$Handle\)\s+if\(\$Category -eq .GPU.\)') 'Sidebar (CPU/Memory/Disk/GPU) selection re-reads the tree each attempt'

# --- Activation: pixels must show the status UI Automation reported (12/18 image was blank) -----------------------
Check (!(Test-RenderedStatus51 @(0.0,0.0)).Rendered) 'NUC replay: blank status rows are not accepted as Activation evidence'
Check (!(Test-RenderedStatus51 @(0.06,0.001)).Rendered) 'One unpainted status row rejects the capture'
Check ((Test-RenderedStatus51 @(0.06,0.11)).Rendered) 'Painted status rows are accepted'
Check (!(Test-RenderedStatus51 @()).Rendered) 'No status rows means no proof'
Check ($capture -match 'Rendered activation status verification' -and $capture -match 'ElapsedMilliseconds -lt 3000' -and $capture -match 'Start-Sleep -Milliseconds 300') 'Activation recapture is bounded (3 s, 300 ms) and then fails instead of keeping a blank image'
Check ($capture -match 'RenderedStatus=\$rendered') 'Rendered-status proof travels with the image provenance'
Initialize-CaptureRuntime
$bitmap=New-Object Drawing.Bitmap 400,120
try{
    $g=[Drawing.Graphics]::FromImage($bitmap);$g.Clear([Drawing.Color]::White)
    Check ([InspectionCapture]::InkFraction($bitmap,0,0,400,120) -eq 0) 'Ink measurement: a blank page body measures zero'
    $font=New-Object Drawing.Font 'Segoe UI',14
    $g.DrawString('Activation state: Not active',$font,[Drawing.Brushes]::Black,4,40);$g.Dispose();$font.Dispose()
    $ink=[InspectionCapture]::InkFraction($bitmap,0,30,400,50)
    Check ($ink -ge 0.004 -and $ink -lt 0.5) "Ink measurement: rendered status text is detected ($([math]::Round($ink,4)))"
    Check ([InspectionCapture]::InkFraction($bitmap,500,500,10,10) -eq 0) 'Ink measurement: a region outside the bitmap is clipped to nothing'
}finally{$bitmap.Dispose()}

# --- Licensing: activation method and OEM key query states ---------------------------------------------------------
Check ((Get-SettingsLicenseMethod51 @('Activation state','Windows is activated with a digital license linked to your Microsoft account')) -eq 'Digital license') 'Digital license is recognized and reduced (no account wording kept)'
Check ((Get-SettingsLicenseMethod51 @('Windows is activated with a product key')) -eq 'Product key') 'Product key activation is recognized'
Check ((Get-SettingsLicenseMethod51 @('Activation state','Not active')) -eq 'Not shown') 'Not activated shows no activation method'
$production=Get-Content -Raw -LiteralPath "$base\Legacy\Scripts\ProductionCapture.ps1"
Check ($production -match 'LicenseMethod=\$method' -and $production -match 'StatusRegions=\$status') 'Settings proof carries the activation method and status row rectangles'
function Get-CimInstance($ClassName,$Filter,$Property,$OperationTimeoutSec,$ErrorAction){
    if($ClassName -eq 'Win32_OperatingSystem'){return [pscustomobject]@{Caption='Synthetic';BuildNumber='100'}}
    if($ClassName -eq 'SoftwareLicensingProduct'){return @([pscustomobject]@{ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f';LicenseFamily='Core';Name='Windows(R), Core edition';LicenseIsAddon=$false;Description='RETAIL';LicenseStatus=5;GracePeriodRemaining=0;PartialProductKey='fixture-only'})}
    if($mode51 -eq 'Timeout'){throw [TimeoutException]::new()}
    if($mode51 -eq 'Denied'){throw 'denied'}
    if($mode51 -eq 'NoProperty'){return [pscustomobject]@{Version='synthetic'}}
    [pscustomobject]@{OA3xOriginalProductKey=$(if($mode51 -eq 'Present'){'fixture-presence-marker'}else{''})}
}
function Get-ItemProperty($LiteralPath,$Name,$ErrorAction){[pscustomobject]@{EditionID='Core';DisplayVersion='22H2'}}
$dir=New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N')))
try{
    $expected=@{Present=@('Detected','Completed');Absent=@('Not detected','Completed');Denied=@('Unable to determine','Failed');Timeout=@('Unable to determine','Timed out');NoProperty=@('Unable to determine','Property unavailable')}
    foreach($mode51 in 'Present','Absent','Denied','Timeout','NoProperty'){
        $out=Join-Path $dir.FullName "$mode51.json"
        & "$base\Collectors\Invoke-Collector.ps1" -Name Windows -Output $out -Nonce ([guid]::NewGuid().ToString('N')) -DeploymentRoot $base
        $raw=Get-Content -LiteralPath $out -Raw;$data=($raw|ConvertFrom-Json).Observations
        Check ($raw -notmatch 'fixture-presence-marker|fixture-only|PartialProductKey|OA3xOriginalProductKey') "OEM query $mode51 stores presence only, never the key"
        Check ($data.EmbeddedOemKey -eq $expected[$mode51][0] -and $data.EmbeddedOemKeyQuery -eq $expected[$mode51][1]) "OEM query $mode51 records presence '$($expected[$mode51][0])' and outcome '$($expected[$mode51][1])'"
    }
}finally{Remove-Item -LiteralPath $dir.FullName -Recurse -Force}

# --- Alternative evidence: Display adapter properties sheet ---------------------------------------------------------
function Sheet($id,$name,$class='Static'){[pscustomobject]@{AutomationId=$id;Name=$name;ClassName=$class;Type='Text';Value=''}}
$adapterBasic=@((Sheet '201' 'Adapter Type' 'Button'),(Sheet '202' 'Microsoft Basic Display Adapter'),(Sheet '203' 'Adapter Information' 'Button'),
    (Sheet '212' 'Chip Type:'),(Sheet '204' ''),(Sheet '213' 'DAC Type:'),(Sheet '205' ''),(Sheet '214' 'Adapter String:'),(Sheet '210' 'Microsoft Basic Display Adapter'),
    (Sheet '216' 'Total Available Graphics Memory:'),(Sheet '209' '8136 MB'),(Sheet '217' 'Dedicated Video Memory:'),(Sheet '206' '0 MB'))
$facts=Get-AdapterSheetFacts51 $adapterBasic
Check ($facts.Tab -eq 'Adapter' -and $facts.AdapterType -eq 'Microsoft Basic Display Adapter' -and $facts.TotalAvailableGraphicsMemory -eq '8136 MB') 'Adapter page facts are read from labelled controls'
Check (Test-AdapterSheetMatch51 $facts 'Microsoft Basic Display Adapter') 'NUC replay: the generic adapter the plan detected is matched exactly'
Check (!(Test-AdapterSheetMatch51 $facts 'Intel(R) Iris(R) Plus Graphics 650')) 'The expected Iris Plus 650 is never reported as verified from a generic-driver sheet'
$why=Get-AlternativeExplanation51 'GPU' $facts 'CAPABILITY UNAVAILABLE: Task Manager shows no GPU performance page'
Check ($why -match 'physical GPU model remains unverified' -and $why -match 'Task Manager offers no GPU performance page' -and $why -notmatch 'Iris') 'Generic-driver explanation states the limitation and names no unverified model'
$intel=Get-AdapterSheetFacts51 @((Sheet '202' 'Intel(R) UHD Graphics 620'),(Sheet '203' 'Adapter Information' 'Button'),(Sheet '212' 'Chip Type:'),(Sheet '204' 'Intel(R) UHD Graphics Family'),(Sheet '214' 'Adapter String:'),(Sheet '210' 'Intel(R) UHD Graphics 620'))
Check (Test-AdapterSheetMatch51 $intel 'Intel UHD Graphics 620') 'Trademark marks and spacing are normalized for the adapter match'
Check (!(Test-AdapterSheetMatch51 $intel 'NVIDIA GeForce MX250')) 'A hybrid laptop sheet showing the integrated GPU never verifies the discrete GPU'
Check ((Get-AdapterSheetFacts51 @((Sheet '202' 'Intel(R) UHD Graphics 620'),(Sheet '210' 'x'))).Tab -eq 'Unknown') 'Values without their labels are not trusted (changed layout yields Unknown)'
$monitor=Get-AdapterSheetFacts51 @((Sheet '201' 'Monitor Type' 'Button'),(Sheet '100' 'Monitor Type'),(Sheet '202' 'Generic PnP Monitor'),(Sheet '207' 'Properties' 'Button'))
Check ($monitor.Tab -eq 'Monitor' -and $monitor.MonitorType -eq 'Generic PnP Monitor') 'Monitor page (Windows 11 layout, observed on the development PC) is recognized'
$display=Get-AlternativeExplanation51 'Display' $monitor 'Advanced Display readiness failed'
Check ($display -match 'Resolution and whether this is a built-in panel are not shown') 'Display alternative states what it does not verify'
$adapterScript=Get-Content -Raw -LiteralPath "$base\Collectors\AdvancedDisplay3.ps1"
$alt=($adapterScript -split 'Alpha 5.1 alternative evidence')[1]
Check ($alt -notmatch 'DrawString|DrawImage|FillRectangle|Graphics\]::FromImage') 'Alternative images are never annotated or altered'
Check ($alt -match 'CloseOwnedDialog\(\$handle,\$process\.Id\)' -and $alt -match 'ProcessCreation\(\$process\.Id\) -eq \$created\)\{Stop-Process -Id \$process\.Id') 'Only the sheet process this worker started is closed (WM_CLOSE, then creation-time-checked stop)'
Check ($alt -notmatch 'SetCursorPos|mouse_event|SendKeys|Apply|IDOK') 'The sheet is never clicked, typed into or applied'
$native=Get-Content -Raw -LiteralPath "$base\Legacy\Scripts\ScreenshotNative.cs"
Check ($native -match 'SelectPropertySheetPage\(IntPtr sheet,int pid,int index\)\s*\{\s*if\(!OwnedBy\(sheet,pid\)' -and $native -match 'CloseOwnedDialog\(IntPtr h,int pid\) \{return OwnedBy\(h,pid\)') 'Native sheet helpers refuse windows of other processes'
$worker=Get-Content -Raw -LiteralPath "$base\Collectors\Invoke-EvidenceWorker.ps1"
Check ($worker -match "throw 'CAPABILITY UNAVAILABLE: Task Manager shows no GPU performance page") 'Generic-driver GPU is reported as a capability, not a navigation failure'
Check ($worker -match "\`$request\.Mode -eq 'Automatic'" -and $worker -match "\`$failure\.StartsWith\('CAPABILITY UNAVAILABLE:'\)" -and $worker -match "DisplaySelection -eq 'Single'") 'Alternatives run only automatically, for GPU only when Task Manager cannot offer the page, for Display only with one active display'
Check ($worker -match "Alternative evidence \(Display adapter properties\) failed: ") 'A failed alternative keeps both reasons so Retry Missing can try again'
Check ($worker -notmatch 'pnputil|devcon|Update-Driver|Install-Driver|InstallHinfSection') 'No driver is installed, updated or modified'

[pscustomobject]@{Passed=$checks.Count;Checks=$checks.ToArray();PowerShell=$PSVersionTable.PSVersion.ToString();Synthetic=$true;Replay='Alpha 5.0 Intel NUC7i7BNH Windows 10 run 5a0000000004 (decision logic and fixtures only)'}|ConvertTo-Json|Set-Content -LiteralPath $ResultPath -Encoding UTF8
