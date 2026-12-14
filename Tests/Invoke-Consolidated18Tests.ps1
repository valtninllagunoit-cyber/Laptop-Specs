param([Parameter(Mandatory=$true)][string]$ResultPath,[switch]$BackgroundSave,[string]$FixtureRoot)
$ErrorActionPreference='Stop'
if($PSVersionTable.PSVersion.Major -eq 5){$env:PSModulePath="$env:WINDIR\System32\WindowsPowerShell\v1.0\Modules;${env:ProgramFiles}\WindowsPowerShell\Modules"}
$project=Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $project 'Portable\LAPTOP SPEC\Scripts\InspectionRuntime.psm1') -Global -DisableNameChecking
Add-Type -AssemblyName System.Drawing,System.Windows.Forms
$checks=New-Object 'Collections.Generic.List[string]'
function Check($ok,$name){if(!$ok){throw $name};$checks.Add($name)}
function Reject([scriptblock]$action,$name){$threw=$false;try{& $action|Out-Null}catch{$threw=$true};Check $threw $name}
$devices=@([pscustomobject]@{Category='GPU';DeviceId='gpu-intel';Name='Intel(R) UHD Graphics 620';TaskManagerIndex=$null;MatchStatus='';FailureReason=''},[pscustomobject]@{Category='GPU';DeviceId='gpu-nvidia';Name='NVIDIA GeForce MX250';TaskManagerIndex=$null;MatchStatus='';FailureReason=''})
$window=[pscustomobject]@{ProcessId=42;ProcessCreated=123;Handle=99}
$entries=@([pscustomobject]@{Kind='GPU';Index=0;Names=@('GPU 0','Intel(R) UHD Graphics 620');Text='GPU 0 Intel(R) UHD Graphics 620';NavigationVerified=$true},[pscustomobject]@{Kind='GPU';Index=1;Names=@('GPU 1','NVIDIA GeForce MX250');Text='GPU 1 NVIDIA GeForce MX250';NavigationVerified=$true})
Match-GpuEntries15 $devices $entries $window
Check ($devices[0].TaskManagerIndex -eq 0 -and $devices[1].TaskManagerIndex -eq 1) 'Sidebar matches Intel GPU 0 and NVIDIA GPU 1 independently of controller order'
Check ('GPU 1 NVIDIA GeForce MX250' -match (Get-GpuNavigationPattern17 1)) 'GPU navigation targets the intended sidebar index'
Check (!('GPU 10' -match (Get-GpuNavigationPattern17 1))) 'GPU 1 navigation cannot select GPU 10'
Reject {Get-GpuNavigationPattern17 $null} 'Unmapped GPU never silently defaults to GPU 0'
function Snapshot($model){[pscustomobject]@{SelectedNames=@();WindowIdentity=$window;TaskManagerContent=@{Names=@($model,'Shared GPU memory');Headings=@();Metrics=@('Shared GPU memory')}}}
$proofs=@();$contexts=@()
foreach($device in $devices){
    $ctx=@{DeviceId=$device.DeviceId;GPUIndex=$device.TaskManagerIndex;GPUNames=@($device.Name);GpuSidebarBinding=$device.GpuSidebarBinding;OtherDeviceNames=@($devices|Where-Object DeviceId -ne $device.DeviceId|ForEach-Object {$_.Name})}
    $snapshot=Snapshot $device.Name;$proof=Get-TaskManagerPageProof16 GPU $snapshot $ctx
    Check ($proof.Ready -and $proof.SidebarBinding -and !$proof.Selected -and !$proof.DetailHeading) ($device.Name+': logged failing predicate combination now has independent model-bound index proof')
    $boundary=Assert-TaskManagerCaptureBoundary16 GPU $snapshot $snapshot $ctx;$proofs+=@($boundary);$contexts+=@($ctx)
    Check ($boundary.StableAcrossCapture) ($device.Name+': identity is stable before and after pixels')
    $generic=Snapshot $device.Name;$generic.TaskManagerContent.Headings=@('Memory')
    Check (!(Test-TaskManagerContradiction16 GPU $generic $ctx)) ($device.Name+': validated GPU identity is not rejected by a generic Memory label')
    $changed=$window|Select-Object *;$changed.ProcessCreated=124;$bad=Snapshot $device.Name;$bad.WindowIdentity=$changed
    Check (!(Get-TaskManagerPageProof16 GPU $bad $ctx).Ready) ($device.Name+': stale process creation invalidates mapping')
    $wrong=Snapshot ($devices|Where-Object DeviceId -ne $device.DeviceId|Select-Object -First 1).Name
    Check (!(Get-TaskManagerPageProof16 GPU $wrong $ctx).Ready) ($device.Name+': another GPU detail model cannot substitute')
    Reject {Assert-TaskManagerCaptureBoundary16 GPU $snapshot $wrong $ctx} ($device.Name+': switching GPUs during capture rejects pixels')
    $noMetrics=Snapshot $device.Name;$noMetrics.TaskManagerContent.Metrics=@()
    Check (!(Get-TaskManagerPageProof16 GPU $noMetrics $ctx).Ready) ($device.Name+': model alone cannot prove Performance detail content')
}
$duplicate=@($devices[0],($devices[0]|Select-Object *));$duplicate[1].DeviceId='second-identical'
Check (!(New-GpuSidebarBinding17 $duplicate[0] $duplicate $entries $window)) 'Identical physical GPU names cannot use model-only binding'
$untrusted=@($entries|ForEach-Object {$c=$_|Select-Object *;$c.NavigationVerified=$false;$c})
Check (!(New-GpuSidebarBinding17 $devices[0] $devices $untrusted $window)) 'Detail-panel text cannot masquerade as sidebar mapping'
$ambiguous=@($entries)+@([pscustomobject]@{Kind='GPU';Index=2;Names=@($devices[0].Name);NavigationVerified=$true})
Check (!(New-GpuSidebarBinding17 $devices[0] $devices $ambiguous $window)) 'One model exposed at multiple sidebar indices remains ambiguous'
$wrongIndex=$contexts[0].Clone();$wrongIndex.GPUIndex=1
Check (!(Get-TaskManagerPageProof16 GPU (Snapshot $devices[0].Name) $wrongIndex).Ready) 'Index mismatch cannot pass through model-bound fallback'
$missingBinding=$contexts[0].Clone();$missingBinding.GpuSidebarBinding=$null
Check (!(Get-TaskManagerPageProof16 GPU (Snapshot $devices[0].Name) $missingBinding).Ready) 'Absent selection/heading is still rejected without independent binding'
$manual=$missingBinding.Clone();$manual.TechnicianGpuIndexConfirmed=$true;$manual.GpuPhysicalModelCount=1;$manual.ExpectedProcessId=42;$manual.ExpectedCreated=123
$manualProof=Get-TaskManagerPageProof16 GPU (Snapshot $devices[0].Name) $manual
Check ($manualProof.Ready -and $manualProof.TechnicianIndexAttestation -and !$manualProof.SidebarBinding) 'Assisted mode can use explicit index confirmation plus verified unique physical model and metrics'
$manual.TechnicianGpuIndexConfirmed=$false
Check (!(Get-TaskManagerPageProof16 GPU (Snapshot $devices[0].Name) $manual).Ready) 'Assisted index proof requires explicit technician confirmation'
$manual.TechnicianGpuIndexConfirmed=$true;$manual.ExpectedProcessId=77
Check (!(Get-TaskManagerPageProof16 GPU (Snapshot $devices[0].Name) $manual).Ready) 'Assisted confirmation cannot cross process identity'
$manual.ExpectedProcessId=42;$manual.GpuPhysicalModelCount=2
Check (!(Get-TaskManagerPageProof16 GPU (Snapshot $devices[0].Name) $manual).Ready) 'Assisted model-only proof cannot disambiguate identical physical adapter names'
$manual.GpuPhysicalModelCount=1
Check (!(Get-TaskManagerPageProof16 GPU (Snapshot $devices[1].Name) $manual).Ready) 'Technician index confirmation never overrides a wrong physical model'
$root=if($FixtureRoot){[IO.Path]::GetFullPath($FixtureRoot)}else{Join-Path $project ('Samples\C18-'+[guid]::NewGuid().ToString('N').Substring(0,6))};if(Test-Path -LiteralPath $root){throw 'The synthetic fixture requires a fresh directory'};$reports=Initialize-Reports $root;$stage='INCOMPLETE-gpu-fixture';$path=Resolve-ReportPath $reports $stage;$null=New-Item -ItemType Directory -Path (Join-Path $path 'Screenshots') -Force
$spec=[pscustomobject]@{Manufacturer='U';Model='F';Serial='X';Processor='CPU';RAM='16GB';InternalDisks=@();WindowsSystemDisk=@()}
$r=[pscustomobject]@{SchemaVersion=6;GpuEvidencePolicyVersion=17;ReviewPolicyVersion=18;InspectionId='gpu-fixture';InspectionDate='2026-01-01';DataOrigin='FICTIONAL GPU FIXTURE - NOT LIVE';State='Incomplete';Approval='Not approved';Raw=@{};OriginalSpecifications=@{RAM='16GB'};EffectiveSpecifications=$spec;ReviewFields=@([pscustomobject]@{Key='TPM';Category='Security';Label='TPM';Value='Unknown';ReportedValue='Unknown';Status='UNKNOWN';Source='FICTIONAL collector';VerificationNote='FICTIONAL TPM unavailable';EvidenceReferences=@('Raw Data/Inspection.json')});CollectionResults=@();Corrections=@(@{Key='Fixture';Source='FICTIONAL history'});Batteries=@();Screenshots=(New-Phase12Manifest -Version15);DeviceEvidence=$devices;RequestedDevice=$null}
function FixturePng($color){$bmp=New-Object Drawing.Bitmap 320,180;$g=[Drawing.Graphics]::FromImage($bmp);$m=New-Object IO.MemoryStream;try{$g.Clear([Drawing.Color]::White);$g.DrawString('FICTIONAL FIXTURE - NOT LIVE',[Drawing.SystemFonts]::DefaultFont,[Drawing.Brushes]::Black,10,50);$bmp.SetPixel(8,8,$color);$bmp.Save($m,[Drawing.Imaging.ImageFormat]::Png);[Convert]::ToBase64String($m.ToArray())}finally{$m.Dispose();$g.Dispose();$bmp.Dispose()}}
$pngs=@((FixturePng ([Drawing.Color]::Blue)),(FixturePng ([Drawing.Color]::Red)))
# An existing projection remains a separate, explicitly excluded staging file.
$projectionFile=Join-Path $path 'Screenshots\05_GPU.png';[IO.File]::WriteAllBytes($projectionFile,[Convert]::FromBase64String($pngs[0]));$projectionHash=(Get-ReportHash $projectionFile).Hash
$entry=$r.Screenshots.Entries|Where-Object Category -eq GPU
$entry.Captures=@([pscustomobject]@{File='Screenshots/05_GPU.png';Source='Verified command output window';Mode='Automatic';SHA256=$projectionHash;Retain=$false;ExclusionReason='Fixture supplemental projection excluded';WindowProvenance=@{Category='GPU';CaptureMethod='PrintWindow: real collector projection'}})
Set-UnresolvedAcknowledgment18 $r $true
foreach($i in 0..1){
    $device=$devices[$i];$p=[pscustomobject]@{Category='GPU';DeviceId=$device.DeviceId;DeviceName=$device.Name;GPUIndex=$device.TaskManagerIndex;PageVerified=$true;PerformancePageProof=$proofs[$i];CaptureMethod='FICTIONAL FIXTURE ONLY';CapturedAt='2026-01-01T00:00:00Z'}
    Assert-GpuIdentityEvidence17 $r $p
    Add-PendingVisualEvidence $r GPU $pngs[$i] $p Automatic
    Check (!$r.UnresolvedAcknowledgment.Accepted) 'Each GPU arrival invalidates the prior unresolved acknowledgment'
    Set-UnresolvedAcknowledgment18 $r $true
    if($i -eq 0){$missing=@(Get-MissingEvidenceTasks15 $r|Where-Object Category -eq GPU);Check ($missing.Count -eq 1 -and $missing[0].DeviceId -eq 'gpu-nvidia') 'Only missing NVIDIA GPU is retried after Intel succeeds';$h=@(Get-PendingVisualEvidence $r.InspectionId GPU)[0].SHA256}
    else{Check (@(Get-PendingVisualEvidence $r.InspectionId GPU)[0].SHA256 -eq $h) 'Adding NVIDIA preserves successful Intel image and hash'}
}
Check (@(Get-MissingEvidenceTasks15 $r|Where-Object Category -eq GPU).Count -eq 0) 'Both verified GPU buffers satisfy separate device coverage'
$choices=@(Get-GpuEvidenceChoices17 $r)
Check ($choices.Count -eq 2 -and $choices[0].Label -match 'GPU 0.*Intel' -and $choices[1].Label -match 'GPU 1.*NVIDIA') 'Dashboard lists both GPU screenshots separately with index/model labels'
$v=New-InspectionDashboardView $r 1100 800
try{
    $card=$v.Cards.GPU;$card.GpuChoice.Tag=$choices;foreach($c in $choices){$null=$card.GpuChoice.Items.Add($c.Label)}
    Set-UnresolvedAcknowledgment18 $r $true
foreach($i in 0..1){$card.GpuChoice.SelectedIndex=$i;$c=Get-SelectedGpuChoice17 $card;Show-GpuChoiceImage17 $card $c $reports $stage;Check ($c.Key -eq $devices[$i].DeviceId -and $card.Picture.Image.GetPixel(8,8).ToArgb() -eq @([Drawing.Color]::Blue,[Drawing.Color]::Red)[$i].ToArgb()) ('GPU '+$i+': dashboard selection binds its own decoded image, not the other GPU or projection')}
}finally{foreach($card in $v.Cards.Values){if($card.Picture.Image){$card.Picture.Image.Dispose()}};$v.Form.Dispose()}
$plan=Get-SavePlan15 $r;Check ($plan.HardwareRetained -eq 2 -and $plan.Excluded -eq 1) 'Final retention plan includes both native GPU buffers and explicit projection exclusion'
$expected="Inspection fixture page 1`nPS> dsregcmd /status`nAzureAdJoined : NO`nEnd Inspection fixture page 1"
Check (Test-RegistrationTerminalPage ($expected -replace '`n',' ') $expected) 'Terminal visible pane matches session marker and complete output'
Check (!(Test-RegistrationTerminalPage ($expected -replace 'fixture','other') $expected)) 'Wrong terminal session cannot match'
Check (!(Test-RegistrationTerminalPage ($expected -replace 'AzureAdJoined : NO','') $expected)) 'Clipped terminal page is rejected'
$terminal=[pscustomobject]@{Handle=50;Owner=51;Creation=52}
Check ((Select-UniqueRegistrationTerminal @($terminal)).Handle -eq 50) 'One verified Terminal candidate is selected'
Check (!(Select-UniqueRegistrationTerminal @())) 'Missing Terminal candidate is rejected'
Check (!(Select-UniqueRegistrationTerminal @($terminal,$terminal))) 'Ambiguous Terminal candidates are rejected'
Check (!(Test-RegistrationCommandResult @{ExitCode=1;Text='fixture failure'})) 'Command failure is rejected'
Check (Test-RegistrationCommandResult @{ExitCode=0;Text='fixture output'}) 'Successful nonempty command output is eligible'
$remote=[pscustomobject]@{Source='Verified PowerShell console';Category='RemoteManagement';ConsoleVerified=$true;PageVerified=$true;Command='dsregcmd /status';ProcessId=51;ProcessCreated=52;Page=1;PageCount=1;Privilege=@{Level='Standard';ExecutionContext='Interactive user token'};TechnicianConfirmed=$true;CaptureMethod='FICTIONAL CONSOLE FIXTURE';CapturedAt='2026-01-01T00:00:00Z'}
Reject {Add-PendingVisualEvidence $r RemoteManagement 'bad-png' $remote Manual} 'Invalid Remote Management PNG is rejected'
Add-PendingVisualEvidence $r RemoteManagement $pngs[0] $remote Manual
$remoteItem=@(Get-RetentionItems15 $r|Where-Object Category -eq RemoteManagement)[0]
Check ($remoteItem.PrivacyClass -eq 'Sensitive' -and !$remoteItem.Retain -and !$remoteItem.PrivacyReviewed) 'Original Remote Management screenshot defaults to sensitive and excluded'
$remoteItem.Retain=$true
$plan=Get-SavePlan15 $r
foreach($pending in @(Get-PendingVisualEvidence $r.InspectionId)){$pending|Add-Member Presented $true -Force}
$r|Add-Member RetentionPlanReviewed $true -Force;$r|Add-Member FinalSavePreview $plan -Force
if ($BackgroundSave) {
    Set-UnresolvedAcknowledgment18 $r $true
    $request=[pscustomobject]@{
        Root=$root;Reports=$reports;StageRelative=$stage;Record=$r
        Pending=@(Get-PendingVisualEvidence $r.InspectionId);PrivateConsent=$false;Approved=$true
        PendingRegistration=@{Text='FIXTURE PRIVATE TEXT MUST NOT BE SAVED'};ConsoleOriginal=@{Text='FIXTURE CONSOLE TEXT MUST NOT BE SAVED'}
    }
    Check (!(Get-DashboardSaveBlocker16 $r $true $false)) 'Reviewed fixture passes preflight'
    Check ((Get-DashboardSaveBlocker16 $r $true $true) -like '*active collection or retry*') 'Pending retry identifies the exact save blocker'
    Check ((Get-DashboardSaveBlocker16 $r $false $false) -like '*final inspection approval*') 'Missing final approval identifies its gate'
    $r.RetentionPlanReviewed=$false
    Check ((Get-DashboardSaveBlocker16 $r $true $false) -like '*Apply save plan*') 'Missing privacy plan identifies its action'
    $r.RetentionPlanReviewed=$true
    $request.Pending[0].Presented=$false
    Check ((Get-DashboardSaveBlocker16 $r $true $false) -like '*Preview the retained GPU image*') 'Unpresented retained evidence names the preview action'
    $request.Pending[0].Presented=$true
    Set-UnresolvedAcknowledgment18 $r $false
    Check ((Get-DashboardSaveBlocker16 $r $true $false) -like '*unresolved summary*') 'Unresolved acknowledgment identifies its action'
    Set-UnresolvedAcknowledgment18 $r $true
    $lockPath=Join-Path $path '.background-save.lock'
    $held=[IO.File]::Open($lockPath,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try {
        $duplicate=Start-DashboardSave16 $request
        try {
            Check ($duplicate.Async.AsyncWaitHandle.WaitOne(30000)) 'Duplicate worker returns within test bound'
            Reject {$duplicate.Worker.EndInvoke($duplicate.Async)} 'Exclusive save lock rejects a duplicate request'
        } finally {$duplicate.Worker.Dispose();$duplicate.Cancel.Dispose()}
    } finally {$held.Dispose();[IO.File]::Delete($lockPath)}
    foreach ($fault in @('Unavailable','Permission','Space','Generation','Integrity','SlowCancel')) {
        $faultWorker=[PowerShell]::Create()
        $cancel=New-Object Threading.CancellationTokenSource
        $progress=New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]'
        try {
            $modulePath=Join-Path $project 'Portable\LAPTOP SPEC\Scripts\InspectionRuntime.psm1'
            $null=$faultWorker.AddScript({
                param($ModulePath,$Request,$Fault,$Progress,$Token)
                $ErrorActionPreference='Stop'
                $module=Import-Module $ModulePath -DisableNameChecking -PassThru
                & $module {
                    param($Request,$Fault,$Progress,$Token)
                    switch ($Fault) {
                        'Unavailable' {
                            $Request.Record=$Request.Record | ConvertTo-Json -Depth 40 | ConvertFrom-Json
                            $Request.Record | Add-Member OutputVolumeIdentity 'fixture-volume' -Force
                            function script:Register-PortableOutputAnchor($Reports,$Id) {
                                $anchor=[IO.Path]::GetFullPath($Reports).TrimEnd('\')
                                $script:PortableOutputAnchors=@{}
                                $script:PortableOutputAnchors[$anchor]=@{Root=[IO.Path]::GetPathRoot($anchor);Id=$Id;Resolver={throw 'Fixture drive unavailable'}}
                            }
                        }
                        'Permission' {function script:Assert-ReportSpace {throw [UnauthorizedAccessException]::new('Fixture permission denied')}}
                        'Space' {function script:Assert-ReportSpace {throw [IO.IOException]::new('Fixture insufficient storage')}}
                        'Generation' {function script:ConvertTo-InspectionHtml13 {throw 'Fixture report generation exception'}}
                        'Integrity' {
                            function script:Assert-ReportIntegrity13($Folder) {
                                if ((Split-Path $Folder -Leaf) -notlike 'PREPARED-*') {throw 'Fixture final integrity failure'}
                            }
                        }
                        'SlowCancel' {function script:Assert-ReportSpace {Start-Sleep -Seconds 3}}
                    }
                    Invoke-DashboardSave16 $Request $Progress $Token
                } $Request $Fault $Progress $Token
            }).AddArgument($modulePath).AddArgument($request.PSObject.Copy()).AddArgument($fault).AddArgument($progress).AddArgument($cancel.Token)
            $operation=$faultWorker.BeginInvoke()
            if ($fault -eq 'SlowCancel') {
                $watch=[Diagnostics.Stopwatch]::StartNew()
                while ($progress.Count -lt 2 -and !$operation.IsCompleted -and $watch.Elapsed.TotalSeconds -lt 15) {Start-Sleep -Milliseconds 25}
                Check ($progress.Count -ge 2 -and !$operation.IsCompleted) 'Caller can read progress while slow storage work is still pending'
                $closing=New-Object ComponentModel.CancelEventArgs
                Request-DashboardSaveClose16 @{Cancel=$cancel} $closing {$false}
                Check ($closing.Cancel -and !$cancel.IsCancellationRequested) 'Closing during save can be declined while the worker continues'
                $closing=New-Object ComponentModel.CancelEventArgs
                Request-DashboardSaveClose16 @{Cancel=$cancel} $closing {$true}
                Check ($closing.Cancel -and $cancel.IsCancellationRequested) 'Confirmed close requests cancellation and keeps the dashboard open'
            }
            Check ($operation.AsyncWaitHandle.WaitOne(60000)) "$fault fixture reaches a terminal result"
            $failure=''
            try {$null=$faultWorker.EndInvoke($operation)} catch {$failure=$_.Exception.Message}
            $expected=@{Unavailable='output media is unavailable';Permission='Fixture permission denied';Space='Fixture insufficient storage';Generation='Fixture report generation exception';Integrity='Fixture final integrity failure';SlowCancel='cancel'}[$fault]
            Check ($failure -match $expected) "$fault returns its failure instead of a success path"
            Check (@(Get-ChildItem -LiteralPath $reports -Directory | Where-Object Name -notlike 'INCOMPLETE-*').Count -eq 0) "$fault leaves no published report"
            Check ((Get-ReportHash $projectionFile).Hash -eq $projectionHash -and !(Test-Path -LiteralPath $lockPath)) "$fault preserves the original and releases its save lock"
        } finally {$faultWorker.Dispose();$cancel.Dispose()}
    }
    $manualPath=Join-Path $path 'Screenshots\Technician manual screenshot.png'
    [IO.File]::Copy($projectionFile,$manualPath)
    $manualHash=(Get-ReportHash $manualPath).Hash
    Reject {Get-ReviewedUntrackedPngPaths16 $r $reports $stage} 'Untracked manual screenshot requires explicit review'
    $r | Add-Member UntrackedPngExclusions @(Get-UntrackedInspectionPng16 $r.Screenshots $reports $stage)
    [IO.File]::AppendAllText($manualPath,'changed after review')
    Reject {Get-ReviewedUntrackedPngPaths16 $r $reports $stage} 'Manual screenshot changed after review cannot use stale exclusion'
    [IO.File]::Copy($projectionFile,$manualPath,$true)
    $work=Start-DashboardSave16 $request
    try {
        Check ($work.Async.AsyncWaitHandle.WaitOne(90000)) 'Background save returns within fixture bound'
        $saved=@($work.Worker.EndInvoke($work.Async))[-1]
        Check ($saved.Path -and $work.Progress.Count -ge 4) 'Worker returns a verified path and publishes save phases'
    } finally {$work.Worker.Dispose();$work.Cancel.Dispose()}
    Assert-ReportIntegrity13 $saved.Path
    $saveReceipts=@(Get-ChildItem -LiteralPath $path -File -Filter 'Save-Telemetry-*.json' | ForEach-Object {Get-Content -LiteralPath $_.FullName -Raw|ConvertFrom-Json})
    $verifiedReceipt=@($saveReceipts | Where-Object IntegrityVerified)
    Check ($verifiedReceipt.Count -eq 1 -and $verifiedReceipt[0].DurationSeconds -ge 0 -and $verifiedReceipt[0].Phases[-1].Phase -eq 'Final report integrity verified') 'Save receipt records verification only after successful commit'
    Check (($saveReceipts | ConvertTo-Json -Depth 5) -notmatch 'FIXTURE PRIVATE TEXT|FIXTURE CONSOLE TEXT') 'Save telemetry omits private command text'
    $final=Get-Content -LiteralPath (Join-Path $saved.Path 'Raw Data\Inspection.json') -Raw | ConvertFrom-Json
    Check ($final.UntrackedPngExclusions[0].SHA256 -eq $manualHash -and
        (Get-ReportHash $manualPath).Hash -eq $manualHash -and
        !(Test-Path -LiteralPath (Join-Path $saved.Path 'Screenshots\Technician manual screenshot.png'))) 'Reviewed manual PNG stays in staging and has an exclusion receipt in the verified report'
    Check ($final.State -eq 'Completed' -and $final.CompletionDisposition -eq 'CompletedWithUnresolvedVerificationItems') 'Truthful report with unresolved evidence is finalized'
    Check (@(($final.Screenshots.Entries|Where-Object Category -eq GPU).Captures).Count -eq 2) 'Both physical GPU PNGs retain their individual associations'
    Check (@(($final.Screenshots.Entries|Where-Object Category -eq RemoteManagement).Captures).Count -eq 1 -and !$final.ConsoleRawEvidence -and !$final.RegistrationRawEvidence.File) 'Reviewed Remote Management image and declined raw text are separate decisions'
    Check ($r.State -eq 'Incomplete' -and @(Get-PendingVisualEvidence $r.InspectionId).Count -eq 3 -and (Get-ReportHash $projectionFile).Hash -eq $projectionHash) 'Background worker did not mutate the dashboard record, private buffers or original staging file'
    Clear-PendingVisualEvidence $r.InspectionId
    [pscustomobject]@{Status='PASS';Runtime=$PSVersionTable.PSVersion.ToString();Passed=$checks.Count;Checks=$checks;FictionalReport=$saved.Path} |
        ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $ResultPath -Encoding UTF8
    Write-Output "$($checks.Count) background save integration checks passed"
    return
}
Resolve-Retention15 $r $reports $stage
$captures=@(($r.Screenshots.Entries|Where-Object Category -eq GPU).Captures)
Check ($captures.Count -eq 2 -and @($captures.File|Sort-Object -Unique).Count -eq 2) 'Both GPUs receive distinct PNG filenames after an excluded projection creates a sequence hole'
foreach($capture in $captures){$facts=Get-FinalizedPngFacts (Join-Path $path $capture.File);Check ($facts.SHA256 -eq $capture.SHA256) ('Retained fixture PNG independently decoded and hashed: '+$capture.File)}
$bad=$captures[0].WindowProvenance|ConvertTo-Json -Depth 20|ConvertFrom-Json;$bad.GPUIndex=1
Reject {Assert-GpuIdentityEvidence17 $r $bad} 'Wrong GPU/index association cannot be accepted'
$bad=$captures[0].WindowProvenance|ConvertTo-Json -Depth 20|ConvertFrom-Json;$bad.PerformancePageProof.After.Ready=$false
Reject {Assert-GpuIdentityEvidence17 $r $bad} 'Failed post-capture identity blocks acceptance'
Set-UnresolvedAcknowledgment18 $r $false
Reject {Approve-InspectionEvidence $r $true} 'GPU retention cannot bypass unresolved acknowledgment'
Set-UnresolvedAcknowledgment18 $r $true
$captures[1].PrivacyReviewed=$false
Reject {Approve-InspectionEvidence $r $true} 'Unresolved acknowledgment cannot bypass NVIDIA privacy review'
$captures[1].PrivacyReviewed=$true
Approve-InspectionEvidence $r $true
$saved=Write-Inspection $root $r $path;Assert-ReportIntegrity13 $saved
$loaded=Get-Content -Raw -LiteralPath (Join-Path $saved 'Raw Data\Inspection.json')|ConvertFrom-Json
$native=@(($loaded.Screenshots.Entries|Where-Object Category -eq GPU).Captures)
Check ($native.Count -eq 2 -and @($native.WindowProvenance.DeviceId|Sort-Object -Unique).Count -eq 2) 'Completed fictional report retains Intel and NVIDIA as independent physical adapters'
$html=Get-Content -Raw -LiteralPath (Join-Path $saved 'Inspection Summary.html')
Check ($html -match 'GPU 0 - Intel' -and $html -match 'GPU 1 - NVIDIA') 'Offline report captions identify Intel GPU 0 and NVIDIA GPU 1 separately'
foreach($c in $native){Check ((Get-FinalizedPngFacts (Join-Path $saved $c.File)).SHA256 -eq $c.SHA256) ('Completed report GPU PNG hash matches manifest: '+$c.File)}
Check (!(Test-Path -LiteralPath (Join-Path $saved 'Screenshots\05_GPU.png')) -and (Get-ReportHash $projectionFile).Hash -eq $projectionHash) 'Excluded projection absent from completed report; staging original untouched'
Check ($loaded.Corrections.Count -eq 1 -and $loaded.OriginalSpecifications.RAM -eq '16GB') 'GPU screenshot retries/retention preserve structured observations and correction history'
Check ($loaded.ReviewFields[0].Status -eq 'UNKNOWN' -and $loaded.ReviewFields[0].ReportedValue -eq 'Unknown') 'Combined save preserves original uncertainty without false verification'
Check ($loaded.CompletionDisposition -eq 'CompletedWithUnresolvedVerificationItems') 'Combined GPU report has explicit unresolved completion outcome'
Check ($loaded.FinalReviewSummary.Items.Reason -contains 'FICTIONAL TPM unavailable') 'Completed dual-GPU report lists unresolved field reason'
Check ($loaded.UnresolvedAcknowledgment.Accepted -and $loaded.Screenshots.FinalReviewApproved) 'Acknowledgment and evidence approval both survive transactional save'
Check ($html.Contains('FICTIONAL TPM unavailable')) 'Offline dual-GPU report includes unresolved verification reason'
$console=@(($loaded.Screenshots.Entries|Where-Object Category -eq RemoteManagement).Captures)[0]
Check ($console.Mode -eq 'Manual' -and $console.WindowProvenance.TechnicianConfirmed -and $console.PrivacyReviewed) 'Final report retains assisted classification and privacy consent'
Check ((Get-FinalizedPngFacts (Join-Path $saved $console.File)).SHA256 -eq $console.SHA256) 'Remote Management report PNG decodes and matches its hash'
Clear-PendingVisualEvidence $r.InspectionId
[pscustomobject]@{Status='PASS';Runtime=$PSVersionTable.PSVersion.ToString();Passed=$checks.Count;Failed=0;Checks=$checks.ToArray();FictionalReport=$saved;LiveGpuCaptured=$false;CurrentInspectionModified=$false;AnotherFullInspectionLaunched=$false} | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $ResultPath -Encoding UTF8
Write-Output ($checks.Count.ToString()+' GPU-focused tests passed; 0 failed')
