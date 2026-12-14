param([Parameter(Mandatory=$true)][string]$ResultPath)
$ErrorActionPreference='Stop'
if($PSVersionTable.PSVersion.Major -eq 5){$env:PSModulePath="$env:WINDIR\System32\WindowsPowerShell\v1.0\Modules;${env:ProgramFiles}\WindowsPowerShell\Modules"}
$project=Split-Path $PSScriptRoot -Parent
$module=Import-Module (Join-Path $project 'Portable\LAPTOP SPEC\Scripts\InspectionRuntime.psm1') -Global -DisableNameChecking -PassThru
Initialize-CaptureRuntime # Compile APIs; never enumerate, navigate or capture a live window.
$checks=New-Object 'Collections.Generic.List[string]'
function Check($ok,$message){if(!$ok){throw $message};$checks.Add($message)}
function Reject([scriptblock]$work,$message){$threw=$false;try{& $work | Out-Null}catch{$threw=$true};Check $threw $message}
# Keep synthetic output independent of checkout length; preserve the production path safeguard.
$root=Join-Path ([IO.Path]::GetTempPath()) ('LS-SYNTH-CapRec-'+[guid]::NewGuid().ToString('N').Substring(0,8));$reports=Initialize-Reports $root
$record=[pscustomobject]@{SchemaVersion=6;InspectionId='fixture-recovery';DataOrigin='FICTIONAL FIXTURE ONLY';Screenshots=(New-Phase12Manifest -Version15);Raw=@{};EffectiveSpecifications=[pscustomobject]@{InternalDisks=@();WindowsSystemDisk=@();Processor='FIXTURE CPU'};CollectionResults=@();Batteries=@();DeviceEvidence=@([pscustomobject]@{Category='GPU';DeviceId='gpu-unit';Name='FIXTURE GPU';TaskManagerIndex=0;MatchStatus='Technician-confirmed fixture'},[pscustomobject]@{Category='Storage';DeviceId='disk-unit';Name='FIXTURE DISK';DiskNumber=0;CapacityGB=500});RetentionPlanReviewed=$true}
& $module {function script:Request-AssistedCapture15($Owner,$Task){'ManualConfirmed'}}
$queue=New-Object 'Collections.Generic.List[object]'
$enqueue={param($kind,$category,$mode,$device) $queue.Add([pscustomobject]@{Kind=$kind;Category=$category;Mode=$mode;DeviceId=$device})}.GetNewClosure()
foreach($category in @('CPU','Memory','Storage','GPU')){
    $tasks=@(Select-EvidenceWork15 $record $category $null)
    Check ($tasks.Count -eq 1 -and $tasks[0].Category -eq $category) ($category+': one task survives PS5.1 scalar unwrapping')
    Invoke-DashboardCategoryCapture15 $record $category $null $enqueue
    Check ($queue[$queue.Count-1].Category -eq $category -and $queue[$queue.Count-1].Mode -eq 'Automatic') ($category+': retry routes the exact category')
    # GPU assistance now prompts for a real technician attestation before the
    # shared callback. Invoke-AssistedGpu21Tests covers that evidence contract.
    if ($category -ne 'GPU') {
        Invoke-DashboardCategoryCapture15 $record $category $null $enqueue $true
        Check ($queue[$queue.Count-1].Category -eq $category -and $queue[$queue.Count-1].Mode -eq 'ManualConfirmed') ($category+': assisted action routes exact page/device without navigation')
    }
}
Check ($queue.Count -eq 7) 'Automatic dispatch covers four Performance categories and shared assisted dispatch covers three'
# Exercise actual WinForms click dispatch without opening another inspection/window.
$button=New-Object Windows.Forms.Button;$button.Add_Click(({Invoke-DashboardCategoryCapture15 $record Memory $null $enqueue}).GetNewClosure())
try{[Windows.Forms.Control].GetMethod('OnClick',[Reflection.BindingFlags]'Instance,NonPublic').Invoke($button,@([EventArgs]::Empty)) | Out-Null;Check ($queue[$queue.Count-1].Category -eq 'Memory') 'WinForms click callback queues Memory'}finally{$button.Dispose()}
$stage='INCOMPLETE-fixture-recovery';$stagePath=Resolve-ReportPath $reports $stage;$null=New-Item -ItemType Directory -Path (Join-Path $stagePath 'Screenshots') -Force
$bitmap=New-Object Drawing.Bitmap 300,160;$graphics=[Drawing.Graphics]::FromImage($bitmap);$memory=New-Object IO.MemoryStream
try{$graphics.Clear([Drawing.Color]::White);$graphics.DrawString('FIXTURE ONLY - NO LIVE DATA',[Drawing.SystemFonts]::DefaultFont,[Drawing.Brushes]::Black,10,40);$bitmap.Save($memory,[Drawing.Imaging.ImageFormat]::Png);$bytes=$memory.ToArray();$png=[Convert]::ToBase64String($bytes)}finally{$memory.Dispose();$graphics.Dispose();$bitmap.Dispose()}
$projectionPath=Resolve-ReportPath $reports ($stage+'/Screenshots/03_Memory.png');[IO.File]::WriteAllBytes($projectionPath,$bytes)
$projection=[pscustomobject]@{File='Screenshots/03_Memory.png';Source='Verified command output window';Mode='Automatic';SHA256=(Get-ReportHash $projectionPath).Hash;WindowProvenance=@{CaptureMethod='PrintWindow: real collector projection';PageVerified=$true;CollectionGroup='Memory';TextFile='Raw Data/Command-Memory-1234abcd.txt';TextSHA256=('A'*64);Page=1;PageCount=1;Command='FIXTURE'}}
$entry=$record.Screenshots.Entries | Where-Object Category -eq Memory;$entry.Captures=@($projection)
Check ((Get-DashboardEvidencePreview15 $record Memory).Capture.File -eq $projection.File) 'Projection is explicitly a fallback before native capture'
$provenance=[pscustomobject]@{Category='Memory';ProcessId=1;CaptureMethod='FIXTURE WINDOW ONLY';PageVerified=$false;TechnicianPageConfirmedBeforeCapture=$true;CapturedAt='2026-01-01T00:00:00Z'}
Add-PendingVisualEvidence $record Memory $png $provenance Manual
$preview=Get-DashboardEvidencePreview15 $record Memory
Check ([bool]$preview.Pending -and !$preview.Capture) 'New genuine pending image immediately takes preview priority'
Check ($preview.Pending.PNGValidated -and $preview.Pending.SHA256 -eq $projection.SHA256) 'In-memory fixture PNG decoded and independently SHA-256 hashed'
Check (!$record.RetentionPlanReviewed) 'New utility image invalidates an earlier retention plan'
$plan=Get-SavePlan15 $record
Check ($plan.HardwareRetained -eq 2) 'New utility image appears in hardware retention plan alongside preserved projection'
Check ((Get-ReportHash $projectionPath).Hash -eq $projection.SHA256) 'Existing evidence file unchanged after new capture registration in memory'
Reject {Add-PendingVisualEvidence $record Memory ([Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('not a png'))) $provenance Manual} 'Invalid PNG cannot become preview/retention evidence'
$record.RetentionPlanReviewed=$true;$preview.Pending | Add-Member Presented $true -Force
Resolve-Retention15 $record $reports $stage
$native=@(($record.Screenshots.Entries | Where-Object Category -eq Memory).Captures | Where-Object Source -eq 'Verified utility window')
Check ($native.Count -eq 1 -and $native[0].File -ne $projection.File) 'Fixture utility PNG gets a separate file without replacing prior evidence'
$facts=Get-FinalizedPngFacts (Resolve-ReportPath $reports ($stage+'/'+$native[0].File))
Check ($facts.SHA256 -eq $native[0].SHA256 -and $native[0].PrivacyReviewed) 'Retained fixture PNG independently decoded, hashed, registered and reviewed'
Check ((Get-DashboardEvidencePreview15 $record Memory).Capture.Source -eq 'Verified utility window') 'Retained utility evidence remains the category preview'
($record.Screenshots.Entries | Where-Object Category -eq Memory).Captures+=@($projection)
Check ((Get-DashboardEvidencePreview15 $record Memory).Capture.Source -eq 'Verified utility window') 'A later command projection never replaces genuine utility preview'
Add-DashboardRetryEvent15 $record $reports $stage Memory ManualConfirmed $null Queued 'FIXTURE'
$eventFile=Get-ChildItem -LiteralPath (Join-Path $stagePath 'Retry Diagnostics') -File | Select-Object -First 1
$event=Get-Content -Raw -LiteralPath $eventFile.FullName|ConvertFrom-Json
Check ($event.Category -eq 'Memory' -and $event.Mode -eq 'ManualConfirmed') 'Immutable retry diagnostics preserve category and assisted mode'
# Owned-PID handoff is tested with fabricated metadata and this TEST process creation
# token only. No Task Manager calls, actual-window capture, or UAC occur.
& $module {
    $script:RecoveryWindows=@([pscustomobject]@{Handle=1;ProcessId=$PID;Executable=(Join-Path $env:WINDIR 'System32\Taskmgr.exe');Visible=$true;Cloaked=$false;Title='FIXTURE';Class='FIXTURE'})
    function script:Get-UtilityWindows($Category){$script:RecoveryWindows}
}
$context=@{ExpectedProcessId=-1;ExpectedCreated=-1};$adopted=Wait-OwnedUtility Memory $context 0
Check ($adopted.ProcessId -eq $PID -and $context.ExpectedProcessId -eq $PID -and $context.ExpectedCreated -eq [InspectionCapture]::ProcessCreation($PID)) 'Single-instance handoff rebinds both verified PID and creation identity'
& $module {$script:RecoveryWindows+=@($script:RecoveryWindows[0])}
Reject {Wait-OwnedUtility Memory @{ExpectedProcessId=-1;ExpectedCreated=-1} 0} 'Ambiguous Task Manager windows cannot be adopted'
& $module {$script:RecoveryWindows=@($script:RecoveryWindows[0])}
Reject {Wait-OwnedUtility SystemInformation @{ExpectedProcessId=-1;ExpectedCreated=-1} 0} 'Handoff exception does not weaken unrelated utility ownership'
Check ((Get-ReportHash $projectionPath).Hash -eq $projection.SHA256) 'Original fixture projection stays unchanged after all retries and retention'
Clear-PendingVisualEvidence $record.InspectionId
[pscustomobject]@{Status='PASS';Runtime=$PSVersionTable.PSVersion.ToString();Passed=$checks.Count;Failed=0;Checks=$checks.ToArray();FixtureRoot=$root;LiveInspectionStarted=$false;LiveWindowCaptured=$false;CurrentInspectionAccessed=$false;CompletedReportSaved=$false} | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $ResultPath -Encoding UTF8
Write-Output ($checks.Count.ToString()+' focused checks passed; 0 failed')
