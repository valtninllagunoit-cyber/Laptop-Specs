param([Parameter(Mandatory=$true)][string]$ResultPath)
$ErrorActionPreference='Stop'
if($PSVersionTable.PSVersion.Major -eq 5){$env:PSModulePath="$env:WINDIR\System32\WindowsPowerShell\v1.0\Modules;${env:ProgramFiles}\WindowsPowerShell\Modules"}
$project=Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $project 'Portable\LAPTOP SPEC\Scripts\InspectionRuntime.psm1') -Global -DisableNameChecking
Add-Type -AssemblyName System.Drawing,System.Windows.Forms
$checks=New-Object 'Collections.Generic.List[string]'
function Check($ok,$label){if(!$ok){throw $label};$checks.Add($label)}
function Reject([scriptblock]$action,$pattern,$label){$message='';try{& $action|Out-Null}catch{$message=$_.Exception.Message};Check ($message -match $pattern) $label}
$root=Join-Path $project ('Samples\R18-'+[guid]::NewGuid().ToString('N').Substring(0,6));$reports=Initialize-Reports $root;$stage='INCOMPLETE-review18';$path=Resolve-ReportPath $reports $stage;$null=New-Item -ItemType Directory -Path $path
$fields=@(
    [pscustomobject]@{Category='Security';Key='TPM';Label='TPM status';ReportedValue='Not Available';Value='Not Available';Status='UNKNOWN';Source='Windows query';VerificationNote='TPM query unavailable';EvidenceReferences=@('Raw Data/Inspection.json')},
    [pscustomobject]@{Category='Display';Key='InternalDisplay';Label='Internal panel identification';ReportedValue='Requires Verification';Value='Requires Verification';Status='REQUIRES VERIFICATION';Source='EDID query';VerificationNote='EDID does not prove internal panel'},
    [pscustomobject]@{Category='Memory';Key='RAM';Label='Installed RAM';ReportedValue='16GB';Value='16GB';Status='VERIFIED';Source='Technician-entered fixture';VerificationNote='FICTIONAL independent label check'},
    [pscustomobject]@{Category='CPU';Key='Processor';Label='CPU';ReportedValue='CPU';Value='CPU';Status='REPORTED';Source='Windows query';VerificationNote=''}
)
$spec=[pscustomobject]@{Manufacturer='U';Model='F';Serial='X';Processor='CPU';RAM='16GB';InternalDisks=@();WindowsSystemDisk=@()}
$r=[pscustomobject]@{SchemaVersion=6;ReviewPolicyVersion=18;InspectionId='review18';InspectionDate='2026-01-01';DataOrigin='FICTIONAL REVIEW FIXTURE - NOT LIVE';State='Incomplete';Approval='Not approved';Raw=@{Memory=@{InstalledBytes=16GB}};OriginalSpecifications=@{RAM='16GB'};EffectiveSpecifications=$spec;ReviewFields=$fields;CollectionResults=@(@{Name='Memory';Status='Partial';Error='Firmware slot query unavailable'});Corrections=@();Batteries=@();DeviceEvidence=@();Screenshots=(New-Phase12Manifest -Version15)}
$original=($r.ReviewFields|Select-Object Key,Value,ReportedValue,Status,VerificationNote,EvidenceReferences|ConvertTo-Json -Depth 8)
$summary=Get-UnresolvedReview18 $r
Check ($summary.UnresolvedFields -eq 2 -and $summary.CollectionWarnings -eq 1) 'Consolidated summary contains every uncertain field and collection warning'
Check (($summary.Items|Where-Object Key -eq TPM).Reason -eq 'TPM query unavailable') 'Unresolved reason is preserved rather than replaced by a verified claim'
Check (($summary.Items|Where-Object Key -eq TPM).EvidenceReferences -contains 'Raw Data/Inspection.json') 'Original field evidence reference survives consolidation'
Reject {Approve-InspectionEvidence $r $true} 'acknowledge|summary' 'Final approval requires unresolved acknowledgment, not dropdown edits'
Set-UnresolvedAcknowledgment18 $r $false
Reject {Assert-UnresolvedAcknowledgment18 $r} 'acknowledge|summary' 'Unchecked acknowledgment cannot authorize unresolved completion'
Set-UnresolvedAcknowledgment18 $r $true
Assert-UnresolvedAcknowledgment18 $r
Check ($r.UnresolvedAcknowledgment.Accepted) 'One acknowledgment accepts all listed unresolved items'
Check (($r.ReviewFields|Select-Object Key,Value,ReportedValue,Status,VerificationNote,EvidenceReferences|ConvertTo-Json -Depth 8) -ceq $original) 'Acknowledgment leaves collector values, states, notes and evidence references unchanged'
Check (@($r.ReviewFields|Where-Object Status -eq VERIFIED).Count -eq 1) 'Acknowledgment creates no new VERIFIED fields'
Reject {Approve-InspectionEvidence $r $true} 'retention|privacy' 'Unresolved acknowledgment does not bypass mandatory screenshot privacy/retention plan'
$v=New-InspectionDashboardView $r 1100 800
try{
    Check (@($v.Cards.Values|Where-Object {!$_.Grid.ReadOnly}).Count -eq 0) 'Specification grids start read-only; no dropdown interaction is required'
    Check ($v.UnresolvedAck -and $v.UnresolvedSummary) 'Dashboard exposes one consolidated summary and acknowledgment'
    Commit-ReviewGridEdits18 $r $v
    Check ($r.Corrections.Count -eq 0) 'Committing unchanged grids does not invent technician corrections'
    Check ($v.Save.Parent -eq $v.Footer -and $v.Footer.AutoScroll) 'Approval actions remain in accessible fixed footer'
}finally{$v.Form.Dispose()}
Reject {Set-InspectionCorrection $r TPM 'Detected' VERIFIED ''} 'source|note' 'Actual verification still requires an individual source note'
Set-InspectionCorrection $r TPM 'Unknown after label review' UNKNOWN 'FICTIONAL correction note'
Check ($r.Corrections.Count -eq 1 -and $r.ReviewFields[0].ReportedValue -eq 'Not Available') 'Actual correction preserves original collector value and correction history'
Reject {Assert-UnresolvedAcknowledgment18 $r} 'acknowledge|summary' 'An actual field correction invalidates the earlier acknowledgment'
Set-UnresolvedAcknowledgment18 $r $true
$oldError=$r.CollectionResults[0].Error;$r.CollectionResults[0].Error='New warning'
Reject {Assert-UnresolvedAcknowledgment18 $r} 'acknowledge|summary' 'Changed collection warning requires renewed acknowledgment'
$r.CollectionResults[0].Error=$oldError
$bmp=New-Object Drawing.Bitmap 300,150;$graphics=[Drawing.Graphics]::FromImage($bmp);$memory=New-Object IO.MemoryStream
try{$graphics.Clear([Drawing.Color]::White);$graphics.DrawString('FICTIONAL FIXTURE - NO LIVE EVIDENCE',[Drawing.SystemFonts]::DefaultFont,[Drawing.Brushes]::Black,5,30);$bmp.Save($memory,[Drawing.Imaging.ImageFormat]::Png);$png=[Convert]::ToBase64String($memory.ToArray())}finally{$memory.Dispose();$graphics.Dispose();$bmp.Dispose()}
$p=[pscustomobject]@{Category='CPU';CaptureMethod='FICTIONAL FIXTURE ONLY';PageVerified=$true;CapturedAt='2026-01-01T00:00:00Z'}
Add-PendingVisualEvidence $r CPU $png $p Automatic
Check (!$r.UnresolvedAcknowledgment.Accepted) 'New evidence invalidates earlier unresolved acknowledgment'
Set-UnresolvedAcknowledgment18 $r $true;$r|Add-Member RetentionPlanReviewed $true -Force
Reject {Approve-InspectionEvidence $r $true} 'pending|await|retention' 'Acknowledgment cannot approve unresolved in-memory screenshot privacy'
Reject {Resolve-Retention15 $r $reports $stage} 'presented|appeared' 'Screenshot must be presented before retention despite unresolved acceptance'
foreach($item in @(Get-PendingVisualEvidence $r.InspectionId)){$item|Add-Member Presented $true -Force}
Resolve-Retention15 $r $reports $stage
$capture=($r.Screenshots.Entries|Where-Object Category -eq CPU).Captures[0]
$capture.PrivacyReviewed=$false
Reject {Approve-InspectionEvidence $r $true} 'privacy|retention' 'Unreviewed screenshot is blocked even with a valid unresolved acknowledgment'
$capture.PrivacyReviewed=$true
Set-UnresolvedAcknowledgment18 $r $true
Approve-InspectionEvidence $r $true
Check ($r.Screenshots.FinalReviewApproved -and $r.ReviewFields[0].Status -eq 'UNKNOWN' -and $r.ReviewFields[1].Status -eq 'REQUIRES VERIFICATION') 'One final approval succeeds while both unresolved statuses remain legitimate'
Check ($r.State -ne 'Completed') 'Approval alone is not mislabeled as committed completion'
$failed=$r|ConvertTo-Json -Depth 40|ConvertFrom-Json;$failed.InspectionId='fail18';$failed.EffectiveSpecifications.Model=('X'*220);$failedStage='INCOMPLETE-fail18';$null=New-Item -ItemType Directory -Path (Resolve-ReportPath $reports ($failedStage+'/Screenshots')) -Force
Copy-Item -LiteralPath (Join-Path $path $capture.File) -Destination (Join-Path (Resolve-ReportPath $reports $failedStage) $capture.File)
Reject {Write-Inspection $root $failed (Resolve-ReportPath $reports $failedStage)} 'long|path|preserve' 'A failed save is not converted into completed-with-unresolved status'
Check ($failed.State -ne 'Completed' -and (Test-Path -LiteralPath (Resolve-ReportPath $reports $failedStage))) 'Failed transaction preserves incomplete staging and avoids a success label'
$saved=Write-Inspection $root $r $path
Assert-ReportIntegrity13 $saved
$loaded=Get-Content -Raw -LiteralPath (Join-Path $saved 'Raw Data\Inspection.json')|ConvertFrom-Json
Check ($loaded.State -eq 'Completed' -and $loaded.CompletionDisposition -eq 'CompletedWithUnresolvedVerificationItems') 'Committed report distinguishes unresolved completion from failure/incomplete'
Check ($loaded.CompletionLabel -eq 'Inspection completed with unresolved verification items') 'Final completion label explicitly discloses unresolved verification'
Check ($loaded.FinalReviewSummary.UnresolvedFields -eq 2 -and $loaded.UnresolvedAcknowledgment.Accepted) 'Final JSON preserves all unresolved fields and technician acknowledgment'
Check (@($loaded.ReviewFields|Where-Object Status -eq VERIFIED).Count -eq 1) 'Finalization never falsely upgrades UNKNOWN or REQUIRES VERIFICATION'
Check ($loaded.Raw.Memory.InstalledBytes -eq 16GB -and $loaded.OriginalSpecifications.RAM -eq '16GB' -and $loaded.Corrections.Count -eq 1) 'Raw observations, original specifications and correction history survive finalization'
$html=Get-Content -Raw -LiteralPath (Join-Path $saved 'Inspection Summary.html');$text=Get-Content -Raw -LiteralPath (Join-Path $saved 'Laptop Specifications.txt')
foreach($reason in @('FICTIONAL correction note','EDID does not prove internal panel','Firmware slot query unavailable')){Check ($html.Contains($reason) -and $text.Contains($reason)) ('Both readable reports list unresolved reason: '+$reason)}
$facts=Get-FinalizedPngFacts (Join-Path $saved $capture.File)
Check ($facts.SHA256 -eq $capture.SHA256) 'Completed unresolved report retains the approved, independently decoded/hash-checked PNG'
$copy=Join-Path $root 'tampered-fixture';Copy-Item -LiteralPath $saved -Destination $copy -Recurse
[IO.File]::AppendAllText((Join-Path $copy 'Laptop Specifications.txt'),'FICTIONAL TAMPER')
Reject {Assert-ReportIntegrity13 $copy} 'integrity|mismatch' 'Acknowledged uncertainty cannot bypass SHA-256 file integrity failure'
$simple=[pscustomobject]@{InspectionId='clean-fixture';ReviewFields=@([pscustomobject]@{Key='Model';Value='Fixture';Status='REPORTED';Source='Windows query'});CollectionResults=@();Screenshots=@{Entries=@()}}
Set-CompletionDisposition18 $simple
Check ($simple.CompletionDisposition -eq 'Completed') 'No unresolved issues yields the ordinary completed disposition'
$quote=[pscustomobject]@{ReviewFields=@([pscustomobject]@{Key='Unicode';Value=("Owner's <firmware> & "+[char]0x03A9);Status='UNKNOWN';Source='Windows query'});CollectionResults=@()}
$signature=Get-ReviewFactsFingerprint18 $quote
Check ($signature -match '^[A-F0-9]{64}$') 'Acknowledgment fingerprint supports quotes, markup and Unicode deterministically'
Clear-PendingVisualEvidence $r.InspectionId
[pscustomobject]@{Status='PASS';Runtime=$PSVersionTable.PSVersion.ToString();Passed=$checks.Count;Failed=0;Checks=$checks.ToArray();FictionalReport=$saved;CrossRuntimeFingerprint=$signature;CurrentInspectionModified=$false;LiveInspectionStarted=$false} | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $ResultPath -Encoding UTF8
Write-Output ($checks.Count.ToString()+' streamlined-review tests passed; 0 failed')
