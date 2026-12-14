# Isolated real CPU navigation/capture test. Never requests elevation itself.
param([Parameter(Mandatory=$true)][string]$RunDirectory)
$ErrorActionPreference='Stop'
$project=Split-Path $PSScriptRoot -Parent
. (Join-Path $project 'Portable\LAPTOP SPEC\Scripts\Core.ps1')
. (Join-Path $project 'Portable\LAPTOP SPEC\Scripts\ScreenshotCapture.ps1')
$id=[guid]::NewGuid().ToString('N').Substring(0,12)
$time=(Get-Date).ToUniversalTime().ToString('o')
$raw=@{Cpu=@{Processors=@(Get-CimInstance Win32_Processor | Select-Object Name,NumberOfCores,NumberOfLogicalProcessors)}}
$record=[pscustomobject]@{SchemaVersion=4;InspectionId=$id;InspectionDate=$time;Raw=$raw;EffectiveSpecifications=(Convert-Hardware $raw '');ReviewFields=@();Corrections=@();CollectionResults=@();Screenshots=New-Phase12Manifest;Batteries=@()}
$reports=Initialize-Reports $RunDirectory;$stage='INCOMPLETE-'+$id
$null=New-Item -ItemType Directory -Path (Resolve-ReportPath $reports $stage)
$result=[ordered]@{Category='CPU';Privilege=(Get-InspectionPrivilege);Status='FAIL';StartedAt=$time;Capture=$null;Reason=$null;OutputDirectory=(Resolve-ReportPath $reports $stage)}
$image=$null;$job=$null
try {
    Initialize-CaptureRuntime
    $windows=@(Get-UtilityWindows CPU)
    if ($windows.Count -ne 1) {throw 'Exactly one existing Task Manager window is required; please open Task Manager before this isolated test'}
    $window=$windows[0];$context=New-EvidenceContext $record
    $context.ExpectedProcessId=$window.ProcessId;$context.ExpectedCreated=[InspectionCapture]::ProcessCreation($window.ProcessId)
    $result.TargetIntegrity=$window.Integrity;$result.CollectorIntegrity=[InspectionCapture]::Integrity($PID)
    $job=Start-WindowScreenshotJob ([IntPtr]$window.Handle) CPU Automatic Taskmgr 12 ([IntPtr]::Zero) $context
    if (!(Wait-Job $job -Timeout 35)) {throw 'CPU navigation/capture exceeded the 35-second test deadline'}
    $image=Receive-WindowScreenshot $job
    $provenance=$script:LastCaptureProvenance13
    if (!$provenance.PageVerified -or $provenance.ProcessId -ne $window.ProcessId -or $provenance.ProcessCreated -ne $context.ExpectedCreated) {throw 'Automatic CPU page/identity verification failed'}
    if (!(Show-TargetRegionRetentionReview $image CPU $false 'Real Task Manager Performance > CPU, processor name, graph and core/thread details; no PNG retained until your approval')) {throw 'Technician did not approve image retention'}
    Confirm-ProductionImageReview $provenance
    $target=Get-Phase12Targets | Where-Object {$_.Category -eq 'CPU'}
    $result.Capture=Register-ProductionScreenshot $record $reports $stage $target $image Automatic $context $provenance
    $path=Resolve-ReportPath $reports ($stage+'/'+$result.Capture.File)
    $facts=Get-FinalizedPngFacts $path
    if ($facts.SHA256 -ne $result.Capture.SHA256) {throw 'Post-registration PNG hash mismatch'}
    $result.Status='PASS'
} catch {$result.Reason=$_.Exception.Message}
finally {
    if ($image) {$image.Dispose()}
    if ($job) {Stop-Job $job -ErrorAction SilentlyContinue;Remove-Job $job -Force -ErrorAction SilentlyContinue}
    $null=Write-ReportText $reports ($stage+'/CPU Probe.json') ($result | ConvertTo-Json -Depth 25)
    $null=Write-ReportText $reports ($stage+'/Inspection.json') ($record | ConvertTo-Json -Depth 35)
    $result | ConvertTo-Json -Depth 25 | Set-Content -LiteralPath (Join-Path $RunDirectory 'Result.json') -Encoding UTF8
}
