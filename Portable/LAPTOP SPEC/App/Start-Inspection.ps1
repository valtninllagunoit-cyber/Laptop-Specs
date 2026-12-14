param([switch]$CollectOnly,[switch]$ListIncomplete,[switch]$SkipScreenshots,[switch]$LimitedMode)
$ErrorActionPreference='Stop'
$applicationClock=[Diagnostics.Stopwatch]::StartNew()
$root=Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $root 'Scripts\InspectionRuntime.psm1') -Global -DisableNameChecking
Initialize-InspectionUi164
$uiDpiContext=[InspectionDesktop164]::InitializeDpi()
$applicationPrivilege=Get-InspectionPrivilege
if (!$ListIncomplete -and !$LimitedMode -and $applicationPrivilege.Level -ne 'Administrator') {throw 'Use START_LAPTOP_TEST.bat for Administrator startup, or explicitly choose -LimitedMode. No inspection was started.'}
$id=[guid]::NewGuid().ToString('N').Substring(0,12);$stageRelative='INCOMPLETE-'+$id
$reports=$null;$stage=$null;$raw=[ordered]@{};$results=@()
$pendingRegistration=$null
$record=[pscustomobject]@{SchemaVersion=6;GpuEvidencePolicyVersion=17;ReviewPolicyVersion=18;InspectionId=$id;InspectionDate=(Get-Date).ToString('o');DataOrigin='Live Windows hardware queries';ApplicationPrivilege=(Get-InspectionPrivilege);Approval='Not approved';State='Incomplete';OriginalSpecifications=$null;InitialRaw=$null;EffectiveSpecifications=$null;ReviewFields=@();Corrections=@();Batteries=@();BatteryEvidence=@{Html='Battery Report.html';Xml='Raw Data/Battery Report.xml'};Raw=$raw;CollectionResults=@();CollectionHistory=@();Screenshots=New-Phase12Manifest -Version15;AutopilotCloudRegistration='NOT VERIFIED';FunctionalTests='Not Tested';FailureReason=$null}
$record | Add-Member LimitedMode ([bool]$LimitedMode)
try {
    if ($ListIncomplete) {
        $reports=Join-Path $root 'LAPTOP REPORTS';Assert-NoRedirection $reports
        Get-ChildItem -LiteralPath $reports -Directory -Filter 'INCOMPLETE-*' | Select-Object Name,LastWriteTime,FullName | Format-Table -AutoSize
        exit 0
    }
    try {$media=Get-PortableInspectionMedia $root}
    catch {
        $media=[pscustomobject]@{ApplicationRoot=$root;LaunchVolume=[IO.Path]::GetPathRoot($root);DiskNumber=$null;UniqueId=$null;IsInspectionMedia=$false;Status='Source connection requires verification';ConnectionEvidence=$_.Exception.Message}
        $results+=[pscustomobject]@{Name='Inspection media identification';Status='Partial';Error='Source media could not be mapped; storage advertising may be withheld. '+$_.Exception.Message}
    }
    $record | Add-Member InspectionMedia $media
    $reports=Join-Path $root 'LAPTOP REPORTS';$outputVolume=Get-PortableVolumeIdentity ([IO.Path]::GetPathRoot($reports));Register-PortableOutputAnchor $reports $outputVolume
    $record | Add-Member OutputVolumeIdentity $outputVolume
    $reports=Initialize-Reports $root;$stage=Resolve-ReportPath $reports $stageRelative
    Add-Type -AssemblyName System.Windows.Forms,System.Drawing
    $startupSeconds=$applicationClock.Elapsed.TotalSeconds
    $consentClock=[Diagnostics.Stopwatch]::StartNew()
    $nativeConsent=([Windows.Forms.MessageBox]::Show('Allow private internal staging of structured device identifiers (including serial numbers) and native Windows battery HTML/XML reports? These files are needed for recovery and can remain in an incomplete inspection. No stops before collection. Private original screenshots and full registration text require separate final-review retention consent. Nothing is uploaded.','Private inspection staging consent','YesNo','Question') -eq 'Yes')
    $consentClock.Stop()
    if (!$nativeConsent) {throw 'Private inspection staging was not authorized; no hardware inspection was started'}
    $record | Add-Member NativeReportConsent ([pscustomobject]@{Allowed=$nativeConsent;Time=(Get-Date).ToUniversalTime().ToString('o');Scope='Private structured identifiers and native battery reports may be staged internally for recovery; no export consent'})
    $null=New-Item -ItemType Directory -Path $stage -ErrorAction Stop
    $null=Write-ReportText $reports ($stageRelative+'\INSPECTION_STATE.txt') 'INCOMPLETE until one final technician approval and successful final folder move. Original observations, corrections and retry history are preserved. Review Raw Data/Checkpoint-*.json; no automatic resume.'
    Save-Checkpoint $reports $stageRelative $record
    $record | Add-Member InspectionEnvironment (Get-InspectionEnvironment)
    $record.InspectionEnvironment | Add-Member UiDpiContext $uiDpiContext
    $collectionClock=[Diagnostics.Stopwatch]::StartNew()
    foreach ($entry in (Get-CollectionDefinitions).GetEnumerator()) {
        Write-Host ("Collecting {0} ..." -f $entry.Key)
        $result=Invoke-CollectionTask $entry.Key $entry.Value @(@{Reports=$reports;StageRelative=$stageRelative;InspectionMedia=$media;OutputVolumeId=$outputVolume;PrivacyPolicyExplicit=$true;AllowNativeReports=$nativeConsent})
        $results+=$result | Select-Object Name,Status,Error,StartedAt,CompletedAt,Privilege,ProviderDiagnostics;$raw[$entry.Key]=$result.Data;$record.CollectionResults=$results
        Save-Checkpoint $reports $stageRelative $record;Write-Host "$($result.Status): $($result.Error)"
    }
    try {
        $pendingRegistration=Invoke-RegistrationEvidence
        $raw.RemoteManagement=[pscustomobject]@{Indicators=$pendingRegistration.Indicators;Privilege=$pendingRegistration.Privilege;CollectedAt=$pendingRegistration.CollectedAt;RawOutput='Not retained; separate final consent required';ContextWarning='WorkplaceJoined is specific to the current query token; elevated results do not verify normal-user accounts'}
        $results+=[pscustomobject]@{Name='RemoteManagement';Status='Complete';StartedAt=$pendingRegistration.CollectedAt;CompletedAt=$pendingRegistration.PresentedAt;Error='Local/current-token indicators only; actual MDM enrollment and cloud Autopilot NOT VERIFIED'}
    } catch {$results+=[pscustomobject]@{Name='RemoteManagement';Status='Unavailable';Error=$_.Exception.Message;CompletedAt=(Get-Date).ToUniversalTime().ToString('o')}}
    $collectionClock.Stop()
    $record | Add-Member OperationTimings ([pscustomobject]@{StartupSeconds=[math]::Round($startupSeconds,3);InitialPrivacyInteractionSeconds=[math]::Round($consentClock.Elapsed.TotalSeconds,3);StructuredCollectionSeconds=[math]::Round($collectionClock.Elapsed.TotalSeconds,3);TimingScope='Startup begins at Start-Inspection entry; UAC and batch launcher excluded'})
    $spec=Convert-Hardware $raw ''
    if ($spec.RAMDiscrepancy -like 'Requires*') {$results+=[pscustomobject]@{Name='RAM cross-check';Status='Partial';Error=$spec.RAMDiscrepancy}}
    if ($spec.UnknownDisks.Count) {$results+=[pscustomobject]@{Name='Storage classification';Status='Partial';Error='Unknown-classification disks excluded from advertised storage; Requires Verification'}}
    $record.CollectionResults=$results;$record.InitialRaw=$raw | ConvertTo-Json -Depth 35 | ConvertFrom-Json
    $record.OriginalSpecifications=$spec | ConvertTo-Json -Depth 25 | ConvertFrom-Json;$record.EffectiveSpecifications=$spec
    $record.Batteries=@($raw.Battery.Batteries | Where-Object {$null -ne $_});$record.ReviewFields=@(New-InspectionFields $record)
    Register-NativeBatteryEvidence $record $reports $stageRelative
    Add-RegistrationReviewFields $record
    Initialize-DeviceEvidence15 $record; Initialize-FriendlyFields15 $record
    Save-Checkpoint $reports $stageRelative $record
    $spec | Format-List Manufacturer,Model,Processor,RAM,Storage,RAMDiscrepancy
    if ($CollectOnly) {throw 'CollectOnly: observations retained as INCOMPLETE without desktop capture or final approval'}
    $evidenceClock=[Diagnostics.Stopwatch]::StartNew()
    if ($SkipScreenshots) {foreach ($entry in $record.Screenshots.Entries) {Set-EvidenceOutcome $record.Screenshots $entry.Category 'NOT SUPPORTED' 'Screenshots explicitly skipped by operator'}}
    else {Invoke-AutomaticEvidence $record $reports $stageRelative}
    $record.OperationTimings | Add-Member AutomaticEvidenceSeconds ([math]::Round($evidenceClock.Elapsed.TotalSeconds,3)) -Force
    $record.OperationTimings | Add-Member DashboardReadyAfterSeconds ([math]::Round($applicationClock.Elapsed.TotalSeconds,3)) -Force
    Update-InspectionProvenance $record $reports $stageRelative
    Save-ScreenshotManifest $reports $stageRelative $record.Screenshots;Save-Checkpoint $reports $stageRelative $record
    Add-Type -AssemblyName System.Windows.Forms,System.Drawing
    $path=Show-InspectionDashboard $root $record $reports $stageRelative $pendingRegistration
    if (!$path) {throw 'Final approval not given; inspection and unreviewed evidence remain INCOMPLETE'}
    Write-Host "Inspection saved: $path"
} catch {
    try {$null=Write-DashboardError 'Inspection runtime failure' $_} catch {Write-Warning 'Diagnostic file could not be written; preserve this console error.'}
    $record.State='Incomplete';$record.FailureReason=$_.Exception.Message
    Write-Host "Inspection not completed: $($record.FailureReason)" -ForegroundColor Red
    Write-Host "Incomplete location (if created): $stage"
    if ($reports -and $stage -and (Test-Path -LiteralPath $stage)) {
        try {Save-Checkpoint $reports $stageRelative $record} catch {Write-Warning 'Final checkpoint could not be saved. Earlier checkpoints may remain; check media/free space.'}
    }
    if (!$CollectOnly -and !$ListIncomplete) {try {[Windows.Forms.MessageBox]::Show(('Inspection was not saved. Existing evidence remains incomplete at: '+$stage+"`r`n"+$record.FailureReason),'Inspection stopped','OK','Error') | Out-Null} catch {}}
    exit 1
} finally {
    $unretained=@(Get-PendingVisualEvidence $record.InspectionId)
    Clear-PendingVisualEvidence $record.InspectionId
    if ($unretained.Count) {
        $record | Add-Member UnretainedPrivateEvidence ('Application closed before retention; '+$unretained.Count+' in-memory originals discarded without PNG files') -Force
        foreach ($category in @($unretained.Category | Select-Object -Unique)) {Set-EvidenceOutcome $record.Screenshots $category 'REQUIRES TECHNICIAN REVIEW' 'Private original was not retained before exit; recapture is required. Structured observations remain preserved.'}
        Update-DualEvidence $record
        if ($reports -and $stage -and (Test-Path -LiteralPath $stage)) {try {Save-Checkpoint $reports $stageRelative $record} catch {Write-Warning 'Final unretained-evidence status could not be written to unavailable output media.'}}
    }
}
