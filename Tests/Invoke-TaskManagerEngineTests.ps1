param([Parameter(Mandatory=$true)][string]$ResultPath)
$ErrorActionPreference='Stop'
if($PSVersionTable.PSVersion.Major -eq 5){$env:PSModulePath="$env:WINDIR\System32\WindowsPowerShell\v1.0\Modules;${env:ProgramFiles}\WindowsPowerShell\Modules"}
$project=Split-Path $PSScriptRoot -Parent
$module=Import-Module (Join-Path $project 'Portable\LAPTOP SPEC\Scripts\InspectionRuntime.psm1') -Global -DisableNameChecking -PassThru
Initialize-CaptureRuntime
$checks=New-Object 'Collections.Generic.List[string]'
function Check($ok,$label){if(!$ok){throw $label};$checks.Add($label)}
function Reject([scriptblock]$work,$pattern,$label){$message='';try{& $work|Out-Null}catch{$message=$_.Exception.Message};Check ($message -match $pattern) $label}
function W($handle,$owner=0,$class='TaskManagerWindow',$pidValue=42){[pscustomobject]@{Handle=$handle;ProcessId=$pidValue;ProcessCreated=7;Executable=(Join-Path $env:WINDIR 'System32\Taskmgr.exe');Class=$class;Visible=$true;Cloaked=$false;Minimized=$false;OwnerHandle=$owner;RootHandle=$handle;ToolWindow=$false;Enabled=$true;Width=1000;Height=700}}
$main=W 1;$dialog=W 2 1 '#32770';$tool=W 3 0 'Xaml_WindowedPopupClass';$d=New-Object 'Collections.Generic.List[string]'
$chosen=@(Get-TaskManagerMainWindows16 @($main,$dialog,$tool) $d)
Check ($chosen.Count -eq 1 -and $chosen[0].Handle -eq 1 -and $d.Count -eq 2) 'Three same-process HWNDs reduce to one verified main window, not an arbitrary HWND'
Check (@(Get-TaskManagerMainWindows16 @($main,(W 4 0 TaskManagerWindow 99))).Count -eq 2) 'Two independent main windows remain ambiguous rather than preferring foreground'
Check (@(Get-TaskManagerMainWindows16 @($main,$main)).Count -eq 1) 'Duplicate enumeration of one HWND does not create false ambiguity'
$min=$main|Select-Object *;$min.Minimized=$true;$min.Width=159;$min.Height=27
Check (@(Get-TaskManagerMainWindows16 @($min)).Count -eq 1) 'Minimized main window remains an identity candidate for later controlled restoration'
$blocked=$main|Select-Object *;$blocked.Enabled=$false
Check (@(Get-TaskManagerMainWindows16 @($blocked)).Count -eq 0) 'Modal-disabled main window cannot be captured'
$wrong=$main|Select-Object *;$wrong.Executable='C:\Fixture\Taskmgr.exe'
Check (@(Get-TaskManagerMainWindows16 @($wrong)).Count -eq 0) 'Same-name untrusted executable is not Task Manager'
$owned=$main|Select-Object *;$owned.OwnerHandle=99
Check (@(Get-TaskManagerMainWindows16 @($owned)).Count -eq 0) 'Owned same-class helper is excluded'
$hidden=$main|Select-Object *;$hidden.Cloaked=$true
Check (@(Get-TaskManagerMainWindows16 @($hidden)).Count -eq 0) 'Cloaked main window cannot become capture target'
function N($name,$nav=$false){[pscustomobject]@{Name=$name;Type='Text';Visible=$true;InNavigation=$nav;Left=5}}
function S($nodes,$selected=@()){[pscustomobject]@{SelectedNames=$selected;TaskManagerContent=(Get-TaskManagerContentFacts16 $nodes)}}
$names=@('Intel(R) UHD Graphics 620','NVIDIA GeForce MX250','AMD FIXTURE GPU')
foreach($index in @(0,1,7)){
    $model=$names[$(if($index -eq 7){2}else{$index})]
    $ctx=@{SchemaVersion=6;GPUIndex=$index;GPUNames=@($model);OtherDeviceNames=@($names | Where-Object {$_ -ne $model})}
    $nodes=@((N ('GPU '+$index)),(N $model),(N 'Shared GPU memory'))+@($names | ForEach-Object {N $_ $true})
    $snapshot=S $nodes
    Check ((Get-TaskManagerPageProof16 GPU $snapshot $ctx).Ready) ('GPU '+$index+': heading + exact model + detail metrics prove page without UIA selection')
    Check (Test-Phase12Readiness GPU $snapshot $ctx) ('GPU '+$index+': production readiness uses structural facts rather than a pixel percentage')
    $wrongSnapshot=S @((N 'GPU 9'),(N $model),(N 'Shared GPU memory'))
    Check (!(Get-TaskManagerPageProof16 GPU $wrongSnapshot $ctx).Ready) ('GPU '+$index+': different detail-page index rejected')
    Check (Test-TaskManagerContradiction16 GPU $wrongSnapshot $ctx) ('GPU '+$index+': assisted capture refuses a known wrong page')
}
$gpuContext=@{GPUIndex=1;GPUNames=@($names[1]);OtherDeviceNames=@($names[0])}
$sidebarOnly=S @((N 'GPU 1'),(N $names[1] $true),(N 'Shared GPU memory'))
Check (!(Get-TaskManagerPageProof16 GPU $sidebarOnly $gpuContext).Ready) 'Sidebar model text cannot prove an intended GPU'
$conflict=S @((N 'GPU 1'),(N $names[1]),(N $names[0]),(N 'Shared GPU memory'))
Check (!(Get-TaskManagerPageProof16 GPU $conflict $gpuContext).Ready) 'Ambiguous content containing two physical models fails closed'
$missingMetrics=S @((N 'GPU 1'),(N $names[1]))
Check (!(Get-TaskManagerPageProof16 GPU $missingMetrics $gpuContext).Ready) 'Model and heading without Performance details do not certify a GPU page'
foreach($disk in @(0,2,5)){
    $ctx=@{SchemaVersion=6;WindowsDiskNumber=$disk;DiskModel='FIXTURE SSD '+$disk;OtherDeviceNames=@('ANOTHER SSD')}
    $snapshot=S @((N ('Disk '+$disk+' (C:)')),(N $ctx.DiskModel),(N 'Read speed'),(N 'Write speed'))
    Check ((Get-TaskManagerPageProof16 Storage $snapshot $ctx).Ready) ('Disk '+$disk+': independent number/model association verified')
    $ctx.DiskModel='ANOTHER SSD'
    Check (!(Get-TaskManagerPageProof16 Storage $snapshot $ctx).Ready) ('Disk '+$disk+': another disk model cannot substitute')
}
$mem=S @((N 'Memory'),(N 'Speed'),(N 'In use'))
Check ((Get-TaskManagerPageProof16 Memory $mem @{}).Ready) 'Memory heading plus actual detail metrics proves Memory page'
$memWrong=S @((N 'Memory' $true),(N 'CPU'),(N 'Speed'),(N 'Cores'))
Check (!(Get-TaskManagerPageProof16 Memory $memWrong @{}).Ready) 'Memory nav label on CPU page is insufficient'
Check (Test-TaskManagerContradiction16 Memory $memWrong @{}) 'Assisted Memory capture rejects clearly exposed CPU page'
$cpu=S @((N 'CPU'),(N 'Intel(R) FIXTURE CPU'),(N 'Cores'),(N 'Logical processors'))
Check ((Get-TaskManagerPageProof16 CPU $cpu @{CPUName='Intel FIXTURE CPU'}).Ready) 'CPU requires detail metrics and exact cleaned processor model'
Check (!(Get-TaskManagerPageProof16 CPU $cpu @{CPUName='ANOTHER CPU'}).Ready) 'Wrong CPU model fails verification'
$custom=N 'NVIDIA GeForce MX250';$custom.Type='Custom'
$customSnapshot=S @((N 'GPU 1'),$custom,(N 'Dedicated GPU memory'))
Check ((Get-TaskManagerPageProof16 GPU $customSnapshot @{GPUIndex=1;GPUNames=@('NVIDIA GeForce MX250')}).Ready) 'Static model labels exposed as Custom remain usable outside navigation'
$boundaryContext=@{GPUIndex=1;GPUNames=@('NVIDIA GeForce MX250')}
$customSnapshot | Add-Member WindowIdentity ([pscustomobject]@{Handle=1;ProcessId=42;ProcessCreated=7}) -Force
Check ((Assert-TaskManagerCaptureBoundary16 GPU $customSnapshot $customSnapshot $boundaryContext).StableAcrossCapture) 'Matching before/after detail-page proof permits capture registration'
Reject {Assert-TaskManagerCaptureBoundary16 GPU $customSnapshot (S @((N 'GPU 0'),(N 'Intel UHD Graphics 620'),(N 'Shared GPU memory'))) $boundaryContext} 'changed|unverifiable' 'Page switch around capture discards pixels rather than tagging the wrong device'
$frame=@{ProcessId=42;ConsoleProcesses=@(42)};$facts=@{ChildCreation=7;Visible=$true;Class='ConsoleWindowClass';Executable=(Join-Path $env:WINDIR 'System32\conhost.exe')}
Check (!(Test-ConsoleHost16 $frame $facts 42 7)) 'Owned standalone console has eligible provenance (fixture only)'
$facts.Class='CASCADIA_HOSTING_WINDOW_CLASS'
Check ((Test-ConsoleHost16 $frame $facts 42 7) -match 'Terminal/pseudoconsole') 'Terminal-hosted output is honestly rejected, never labeled genuine console'
$facts.Class='ConsoleWindowClass';$frame.ConsoleProcesses=@(42,99)
Check ((Test-ConsoleHost16 $frame $facts 42 7) -match 'Shared') 'Shared console cannot disclose another session'
$frame.ConsoleProcesses=@(42);$facts.ChildCreation=8
Check ((Test-ConsoleHost16 $frame $facts 42 7) -match 'identity') 'Console PID reuse/creation mismatch rejected'
$projection=[pscustomobject]@{Source='Verified command output window';Mode='Automatic';WindowProvenance=@{CaptureMethod='PrintWindow: real collector projection';PageVerified=$true;CollectionGroup='RemoteManagement';TextFile='Raw Data/Command-RemoteManagement-1234abcd.txt';TextSHA256=('A'*64);Page=1;PageCount=1;Command='FIXTURE'}}
Check ((Get-VisualEvidenceKind $projection RemoteManagement) -eq 'CollectorProjection') 'Registration command projection never counts as genuine PowerShell console evidence'
$dual=[pscustomobject]@{InspectionId='engine-fixture';Screenshots=@{Entries=@(@{Category='RemoteManagement';Captures=@($projection);Reason='FIXTURE'})};CollectionResults=@()}
Update-DualEvidence $dual
Check ($dual.EvidenceCategories[0].UtilityCount -eq 0 -and $dual.EvidenceCategories[0].SupplementalCount -eq 1) 'Generated registration fallback leaves native console status missing'
$context=[pscustomobject]@{Raw=@{RemoteManagement=@{Indicators=(Get-RegistrationIndicators 'WorkplaceJoined : YES');Privilege=@{Level='Administrator'}}};ReviewFields=@()}
Add-RegistrationReviewFields $context
Check (($context.ReviewFields | Where-Object Key -eq RegistrationNormalUserState).Value -match 'NOT QUERIED') 'Administrator workplace indicators never certify normal-user account state'
# Final-report integration is entirely fictional and separate from the open inspection.
$fixtureRoot=Join-Path $project ('Samples\E16-'+[guid]::NewGuid().ToString('N').Substring(0,6));$reports=Initialize-Reports $fixtureRoot;$stage='INCOMPLETE-fixture16'
$null=New-Item -ItemType Directory -Path (Resolve-ReportPath $reports $stage)
$disk=[pscustomobject]@{Category='Storage';DeviceId='disk-fixture';Name='FIXTURE SSD';DiskNumber=0;TaskManagerIndex=0;CapacityGB=500;StorageType='SSD'}
$gpus=@([pscustomobject]@{Category='GPU';DeviceId='gpu-intel-fixture';Name='FIXTURE INTEL';TaskManagerIndex=0},[pscustomobject]@{Category='GPU';DeviceId='gpu-nvidia-fixture';Name='FIXTURE NVIDIA';TaskManagerIndex=1})
$spec=[pscustomobject]@{Manufacturer='U';Model='F';Serial='X';Processor='CPU';RAM='16GB';InternalDisks=@();WindowsSystemDisk=@()}
$report=[pscustomobject]@{SchemaVersion=6;InspectionId='fixture16';InspectionDate='2026-01-01';DataOrigin='FICTIONAL TEST DATA - NOT LIVE';State='Incomplete';Raw=@{};OriginalSpecifications=@{RAM='8GB'};EffectiveSpecifications=$spec;ReviewFields=@();Batteries=@();CollectionResults=@();Corrections=@(@{Key='RAM';Original='8GB';Value='16GB';Source='FICTIONAL correction fixture'});Screenshots=(New-Phase12Manifest -Version15);DeviceEvidence=@($disk)+$gpus;Approval='Not approved';RequestedDevice=$null}
$bitmap=New-Object Drawing.Bitmap 300,150;$graphics=[Drawing.Graphics]::FromImage($bitmap);$memory=New-Object IO.MemoryStream
try{$graphics.Clear([Drawing.Color]::White);$graphics.DrawString('FIXTURE ONLY - NO LIVE HARDWARE',[Drawing.SystemFonts]::DefaultFont,[Drawing.Brushes]::Black,5,30);$bitmap.Save($memory,[Drawing.Imaging.ImageFormat]::Png);$png=[Convert]::ToBase64String($memory.ToArray())}finally{$memory.Dispose();$graphics.Dispose();$bitmap.Dispose()}
foreach($target in @(@{Category='CPU'},@{Category='Memory'})+@($disk)+$gpus){
    $p=[pscustomobject]@{Category=$target.Category;DeviceId=$target.DeviceId;GPUIndex=$target.TaskManagerIndex;WindowsDiskNumber=$(if($target.Category -eq 'Storage'){0}else{$null});PageVerified=$true;CaptureMethod='FICTIONAL FIXTURE ONLY';CapturedAt='2026-01-01T00:00:00Z'}
    Add-PendingVisualEvidence $report $target.Category $png $p Automatic
}
$plan=Get-SavePlan15 $report;Check ($plan.HardwareRetained -eq 5) 'All five fictional CPU/Memory/disk/two-GPU captures enter the retention plan'
foreach($pending in @(Get-PendingVisualEvidence $report.InspectionId)){$pending|Add-Member Presented $true -Force}
$report|Add-Member RetentionPlanReviewed $true -Force;$report|Add-Member FinalSavePreview $plan -Force
Resolve-Retention15 $report $reports $stage
Approve-InspectionEvidence $report $true
$completed=Write-Inspection $fixtureRoot $report (Resolve-ReportPath $reports $stage)
Assert-ReportIntegrity13 $completed
$loaded=Get-Content -Raw -LiteralPath (Join-Path $completed 'Raw Data\Inspection.json')|ConvertFrom-Json
$images=@($loaded.Screenshots.Entries|ForEach-Object {$_.Captures})
Check ($images.Count -eq 5) 'Every approved fictional screenshot survives transactional final-report saving'
Check (@(($loaded.Screenshots.Entries|Where-Object Category -eq GPU).Captures|ForEach-Object {$_.WindowProvenance.DeviceId}|Sort-Object -Unique).Count -eq 2) 'Intel/NVIDIA fixture screenshots retain independent device associations'
foreach($image in $images){$facts=Get-FinalizedPngFacts (Join-Path $completed $image.File);Check ($facts.SHA256 -eq $image.SHA256) ('Final fixture PNG independently decoded and hashed: '+$image.File)}
Check ($loaded.Corrections.Count -eq 1 -and $loaded.OriginalSpecifications.RAM -eq '8GB') 'Final screenshot integration preserves original specifications and correction history'
Clear-PendingVisualEvidence $report.InspectionId
# Export guard is isolated from file-integrity tests here; no private evidence involved.
& $module {function script:Assert-ReportIntegrity13($Folder){}}
$capture=[pscustomobject]@{Category='RemoteManagement';File='Screenshots/10_Remote_Management.png';PrivacyReviewed=$true;PrivacyClass='Hardware';WindowProvenance=@{Category='RemoteManagement';Redacted=$false;RedactionReviewed=$false}}
$r=[pscustomobject]@{Screenshots=@{Entries=@(@{Captures=@($capture)})}}
Reject {Export-ReviewedImages15 $r 'C:\Fixture' 'C:\Fixture' @($capture.File) $true} 'Registration originals' 'Reclassifying registration as Hardware cannot bypass public-export redaction'
$capture.WindowProvenance.Redacted=$true
Reject {Export-ReviewedImages15 $r 'C:\Fixture' 'C:\Fixture' @($capture.File) $true} 'unreviewed|Registration originals' 'Unreviewed redaction cannot be publicly exported'
Check (!(Test-DeviceModelText15 'NVIDIA GeForce GTX 1050 Ti' 'NVIDIA GeForce GTX 1050')) 'A related GPU model variant never satisfies exact identity'
$source=Join-Path $project 'Portable\LAPTOP SPEC';$errors=@();Get-ChildItem -LiteralPath $source -Recurse -Filter *.ps1 -File | ForEach-Object {$t=$null;$e=$null;[Management.Automation.Language.Parser]::ParseFile($_.FullName,[ref]$t,[ref]$e)|Out-Null;$errors+=@($e)}
Check ($errors.Count -eq 0) 'All candidate PowerShell sources parse under this runtime'
[pscustomobject]@{Status='PASS';Runtime=$PSVersionTable.PSVersion.ToString();Passed=$checks.Count;Failed=0;Checks=$checks.ToArray();FictionalReportFixture=$completed;RealWindowCaptured=$false;LiveInspectionStarted=$false;RunningInspectionModified=$false} | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $ResultPath -Encoding UTF8
Write-Output ($checks.Count.ToString()+' focused engine tests passed; 0 failed')
