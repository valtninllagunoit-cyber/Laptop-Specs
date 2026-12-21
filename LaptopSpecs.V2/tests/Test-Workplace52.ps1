param([Parameter(Mandatory)][string]$ResultPath)
# Alpha 5.2 synthetic replay of the 5.1 Windows 10 workplace run (Intel NUC7i7BNH, 19045, inspection 5a0000000003):
# CPU failed after compact expansion (the expanded Task Manager never exposed its tabs) and Windows Activation failed at
# the privacy crop. Decision functions and source contracts only: no Task Manager, Settings, msinfo32 or Windows Script
# Host is opened here. Physical Windows 10 validation remains open.
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
$base=Join-Path $root 'scripts'
. "$base\Legacy\Scripts\Core.ps1"
. "$base\Legacy\Scripts\ProductionCapture.ps1"
. "$base\Legacy\Scripts\ScreenshotCapture.ps1"
. "$base\Collectors\AdvancedDisplay3.ps1"
Initialize-CaptureRuntime   # compiles the capture helper type only; opens no window
$checks=New-Object 'Collections.Generic.List[string]'
function Check($value,$label){if(!$value){throw $label};$checks.Add($label)}

# --- CPU: one bounded relaunch after a failed compact expansion ------------------------------------------------------
$nav=Get-Content -Raw -LiteralPath "$base\Legacy\Scripts\TaskManagerNavigation164.ps1"
$worker=Get-Content -Raw -LiteralPath "$base\Collectors\Invoke-EvidenceWorker.ps1"
$capture=Get-Content -Raw -LiteralPath "$base\Legacy\Scripts\ScreenshotCapture.ps1"
$nuc='Capture stage Navigation: Safe navigation unavailable. UIA: NOT SUPPORTED: unique accessible navigation item not available. Compact view was expanded. Steps Expand>Relaunch. Task Manager view Unrecognized (Performance items 0, tabs 0, More details 0, Fewer details 1; Windows build 19045)'
foreach($c in 'CPU','Memory','Storage','GPU'){Check (Test-TaskManagerRelaunchCase52 $nuc $c) "Failed expansion is relaunched once for $c"}
Check (!(Test-TaskManagerRelaunchCase52 $nuc 'Display')) 'Relaunch is limited to Task Manager targets'
Check (!(Test-TaskManagerRelaunchCase52 'Capture stage Navigation: Safe navigation unavailable. Steps Expand>Wait.' 'CPU')) '5.1 wording (no relaunch step) is not relaunched'
Check (!(Test-TaskManagerRelaunchCase52 'CAPABILITY UNAVAILABLE: Task Manager shows no GPU performance page' 'GPU')) 'Capability failures are not relaunched'
Check (!(Test-TaskManagerRelaunchCase52 'Capture stage Navigation: Compact view was expanded. Steps Expand>Wait>Select.' 'CPU')) 'Only failures that end in Relaunch qualify'
$select=($nav -split 'function Select-TaskManagerPerformance50')[1] -split 'function ' | Select-Object -First 1
Check ($select -match "'Relaunch'" -and $select -match 'Compact view was expanded\. Steps ') 'Expansion that never shows tabs ends with a Relaunch step instead of waiting out the 6 s budget'
Check ($worker -match 'Test-TaskManagerRelaunchCase52' -and $worker -match "Mode -eq 'Automatic'" -and $worker -match 'Test-NewWindow41') 'Relaunch only runs automatically and only for a Task Manager this worker opened'
Check ($worker -match 'Close-OwnedTaskManager52' -and $worker -match 'another Task Manager window is open') 'Relaunch closes only the owned Task Manager and stops when another one is open'
Check ($worker -match 'after one Task Manager relaunch; first attempt: ') 'Second failure keeps the first failure in the reason'
Check ($worker -match 'TaskManagerRelaunched -NotePropertyValue \$true' -and $worker -match 'FirstAttemptFailure') 'A relaunched capture records the first failure in its provenance'
Check (([regex]::Matches($worker,'Open-ScreenshotUtility')).Count -ge 2 -and ([regex]::Matches($worker,'Close-OwnedTaskManager52')).Count -eq 1) 'Exactly one relaunch per attempt'
$close=($nav -split 'function Close-OwnedTaskManager52')[1]
Check ($close -match 'ProcessCreation\(\$ProcessId\) -ne \$Created' -and $close -match "ProcessName -ne 'Taskmgr'" -and $close -match 'CloseMainWindow\(\)' -and $close -notmatch 'Kill\(|Stop-Process') 'Owned close verifies creation time and process name and never kills'
Check (Close-OwnedTaskManager52 2147483646 1) 'An already exited Task Manager counts as closed'
Check (!(Close-OwnedTaskManager52 $PID 1)) 'A process with another creation time is never closed'
Check ($capture -match 'Test-TaskManagerPageAlreadyShown52' -and $capture -match "\`$Category -ne 'GPU'" -and $capture -match 'PageAlreadyShown=') 'A page that already passes its proof is captured without selecting (GPU still selects its index)'
$shown=($capture -split 'function Test-TaskManagerPageAlreadyShown52')[1]
Check ($shown -match 'Get-TaskManagerPageProof16' -and $shown -match 'catch \{return \$false\}') 'Already-shown uses the same page proof and fails closed'

# --- CPU alternative: processor row from the System Information image --------------------------------------------------
$cpu='Intel(R) Core(TM) i7-7567U CPU @ 3.50GHz'
$row=$cpu+', 3504 Mhz, 2 Core(s), 4 Logical Processor(s)'
Check ((Get-ProcessorRow52 @('System Summary','Processor',$row,'BIOS Version/Date') $cpu) -eq $row) 'NUC replay: the Processor row naming the collected CPU is recorded'
Check ((Get-ProcessorRow52 @('Processor',$row,$row) $cpu) -eq $row) 'Identical rows (two sockets) count once'
Check ($null -eq (Get-ProcessorRow52 @($row) $cpu)) 'Without the Processor label nothing is recorded'
Check ($null -eq (Get-ProcessorRow52 @('Processor','Intel(R) Core(TM) i5-7260U CPU @ 2.20GHz, 2208 Mhz') $cpu)) 'Another processor is never recorded'
Check ($null -eq (Get-ProcessorRow52 @('Processor',$row,($cpu+', 1600 Mhz')) $cpu)) 'Two different rows are ambiguous'
Check ($null -eq (Get-ProcessorRow52 @('Processor',$row) '')) 'Unknown CPU name records nothing'
Check ($worker -match 'ProcessorShown' -and $worker -match 'Get-ProcessorRow52' -and $worker -match 'CPUName') 'System Information provenance records the processor row it shows'

# --- Activation: narrowed privacy rule (Windows 10 sentences no longer block the crop) -----------------------------
Check ($null -eq (Get-ActivationPrivateTextKind52 'Windows reported that no product key was found on your device. Error code: 0xC004F213')) 'NUC replay: the Windows 10 "no product key was found" sentence is not private'
Check ((Get-ActivationPrivateTextKind52 'Change product key') -eq 'product key control') 'The 4.5 rule stays: the "Change product key" control is kept out of the crop'
Check ($null -eq (Get-ActivationPrivateTextKind52 'If you''re having problems with activation, select Troubleshoot to try and fix the problem.')) 'Troubleshoot text is not private'
Check ((Get-ActivationPrivateTextKind52 'ABCDE-FGHIJ-KLMNO-PQRST-UVWXY') -eq 'key-shaped text') 'A full product key is private'
Check ((Get-ActivationPrivateTextKind52 '00326-10000-00000-AA123') -eq 'Product ID value') 'A Product ID value is private'
Check ((Get-ActivationPrivateTextKind52 'Product ID') -eq 'key or ID label') 'A Product ID label is private'
Check ((Get-ActivationPrivateTextKind52 'Product key:') -eq 'key or ID label') 'A product key label is private'
Check ((Get-ActivationPrivateTextKind52 'Product key: XXXXX') -eq 'key or ID label with value') 'A labelled key value is private'
Check ((Test-ActivationPrivateText45 'Product ID 00326-10000-00000-AA123') -and !(Test-ActivationPrivateText45 'Windows is activated with a digital license')) 'The 4.5 predicate uses the narrowed rule'
$production=Get-Content -Raw -LiteralPath "$base\Legacy\Scripts\ProductionCapture.ps1"
Check ($production -match 'Private licensing control overlaps evidence \(' -and $production -match ', no bounds') 'The overlap failure names which kind of private text matched'

# --- Activation alternative: slmgr /xpr licensing dialog ----------------------------------------------------------------
$f=Get-LicensingDialogFacts52 "Windows(R), Core edition:`r`n    The machine is permanently activated."
Check ($f.Accepted -and $f.Status -eq 'Permanently activated' -and $f.Activation -eq 'Activated' -and $f.LicenseStatus -eq 1 -and $f.Product -eq 'Windows(R), Core edition') 'Permanent activation (seen live on Windows 11 26300) is read'
$f=Get-LicensingDialogFacts52 "Windows(R), Core edition:`n Windows is in Notification mode"
Check ($f.Accepted -and $f.Status -eq 'Not activated (notification mode)' -and $f.LicenseStatus -eq 5) 'NUC state (LicenseStatus 5) is read as notification mode'
Check ((Get-LicensingDialogFacts52 'Windows(R), Professional edition: Volume activation will expire 6/14/2027 9:21:04 AM').Status -eq 'Activated with expiration') 'Volume expiration is read'
Check ((Get-LicensingDialogFacts52 'Windows(R), Core edition: Initial grace period ends 6/14/2027 9:21:04 AM').Status -eq 'Not activated (grace period)') 'Grace period is read'
Check ((Get-LicensingDialogFacts52 'Windows(R), Core edition: Unlicensed').LicenseStatus -eq 0) 'Unlicensed is read'
Check (!(Get-LicensingDialogFacts52 'Windows(R), Core edition: Partial Product Key: 3V66T').Accepted) 'A partial key is rejected'
Check (!(Get-LicensingDialogFacts52 'Windows(R), Core edition: The machine is permanently activated. ABCDE-FGHIJ-KLMNO-PQRST-UVWXY').Accepted) 'A full key is rejected'
Check (!(Get-LicensingDialogFacts52 'Windows(R), Core edition: The machine is permanently activated. Installation ID: 1').Accepted) 'An installation ID is rejected'
Check (!(Get-LicensingDialogFacts52 'Error: 0xC004F074 The Software Licensing Service reported that the computer could not be activated.').Accepted) 'Error text is not activation evidence'
Check (!(Get-LicensingDialogFacts52 'Windows(R), Core edition: Unlicensed Windows(R), Pro edition: Unlicensed').Accepted) 'Two products are ambiguous'
Check (!(Get-LicensingDialogFacts52 '').Accepted) 'Empty text is rejected'
$e=Get-LicensingDialogExplanation52 ([pscustomobject]@{Message='Windows is in Notification mode';Status='Not activated (notification mode)'}) 'primary'
Check ($e -match 'slmgr /xpr, read-only' -and $e -match 'shows only the activation state, not the licensing channel, any key or the Settings page' -and $e -notmatch 'product key' -and $e -match 'Activation Settings page was not captured: primary') 'Explanation says what the dialog does and does not show'
$ad=Get-Content -Raw -LiteralPath "$base\Collectors\AdvancedDisplay3.ps1"
$xpr=($ad -split 'function Invoke-LicensingDialogCapture52')[1]
Check ($xpr -match "//NoLogo //I" -and $xpr -match '/xpr' -and $xpr -notmatch '/dli|/dlv|/ato|/ipk|/upk|/rearm|/cpky|/skms|//B') 'Only the read-only /xpr query runs, interactively so Windows draws its own dialog'
Check ($xpr -match "\`$arguments='//NoLogo //I `"'\+\`$slmgr\+'`" /xpr'") 'Arguments are one string (an array element built with + was split and space-padded: live bug found on the dev PC)'
Check ($xpr -match "ClassName -eq '#32770'" -and $xpr -match "Name -eq 'Windows Script Host'" -and $xpr -match 'ProcessIdProperty') 'Only the dialog of the wscript process started here is read'
Check ($xpr -match 'CloseOwnedDialog\(\$handle,\$process\.Id\)' -and $xpr -match 'ProcessCreation\(\$process\.Id\) -eq \$created\)\{Stop-Process -Id \$process\.Id') 'Only the owned dialog is closed (WM_CLOSE, then creation-time-checked stop)'
Check ($xpr -match 'Test-RenderedStatus51' -and $xpr -match "EvidenceRole='Alternative'" -and $xpr -match 'Windows licensing dialog \(slmgr /xpr\)') 'Dialog pixels must show the text; it is marked alternative with its source'
Check ($xpr -notmatch 'DrawString|DrawImage|FillRectangle|Graphics\]::FromImage|SendKeys|SetCursorPos|mouse_event') 'The dialog is never redrawn, annotated, typed into or clicked'
Check ($worker -match 'Invoke-LicensingDialogCapture52' -and $worker -match 'Alternative evidence \(Windows licensing dialog\) failed: ') 'Worker runs the licensing dialog after a failed Activation page and keeps both reasons'
foreach($file in Get-ChildItem -LiteralPath $base -Recurse -Filter *.ps1){
    $text=Get-Content -Raw -LiteralPath $file.FullName
    if($text -match '(?i)slmgr[^\r\n]{0,120}/(?:ato|ipk|upk|rearm|cpky|skms|dli|dlv)\b'){throw "Licensing-changing or identifier-revealing slmgr operation in $($file.Name)"}
}
$checks.Add('No script runs slmgr /ato, /ipk, /upk, /rearm, /cpky, /skms, /dli or /dlv')

# --- GPU and Display wording ---------------------------------------------------------------------------------------------
$gpu=Get-AlternativeExplanation51 'GPU' ([pscustomobject]@{AdapterType='Microsoft Basic Display Adapter';ChipType='Intel(R) SKL/KBL Mobile/Desktop';TotalAvailableGraphicsMemory='8136 MB';DedicatedVideoMemory='0 MB';SharedSystemMemory='8136 MB'}) 'p'
Check ($gpu -match '8136 MB total available graphics memory \(dedicated video memory 0 MB, shared system memory 8136 MB\)') 'NUC replay: shared memory is never presented as dedicated'
$mon=Get-AlternativeExplanation51 'Display' ([pscustomobject]@{MonitorType='Generic PnP Monitor';RefreshRate='64 Hertz'}) 'p'
Check ($mon -match 'a generic Windows name that does not identify the monitor model' -and $mon -match 'screen refresh rate setting 64 Hertz' -and $mon -match 'Resolution and whether this is a built-in panel are not shown') 'NUC replay: a generic monitor name is not a model; refresh is the setting, resolution is not claimed'
Check ($mon -notmatch 'colou?r depth|bits per|signal') 'No colour depth or signal claim'

[pscustomobject]@{Passed=$checks.Count;Checks=$checks.ToArray();PowerShell=$PSVersionTable.PSVersion.ToString();Synthetic=$true;Replay='Alpha 5.1 Intel NUC7i7BNH Windows 10 run 5a0000000003 (decision logic and source contracts only)'}|ConvertTo-Json|Set-Content -LiteralPath $ResultPath -Encoding UTF8
