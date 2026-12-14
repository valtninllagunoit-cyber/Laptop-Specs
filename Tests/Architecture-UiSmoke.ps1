# Real existing evidence copied read-only into a new disposable test root. No collection, capture, approval or final save.
param([Parameter(Mandatory=$true)][string]$ResultPath,[switch]$Version15)
$ErrorActionPreference='Stop';$project=Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $project 'Portable\LAPTOP SPEC\Scripts\InspectionRuntime.psm1') -Global -DisableNameChecking
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
$source=Join-Path $project 'Portable\LAPTOP SPEC\LAPTOP REPORTS\INCOMPLETE-03443990d681'
$testRoot=Join-Path $project ('Samples\Architecture-UI-'+[guid]::NewGuid().ToString('N').Substring(0,8));$reports=Initialize-Reports $testRoot
$stage=Split-Path $source -Leaf;Copy-Item -LiteralPath $source -Destination (Join-Path $reports $stage) -Recurse
$checkpoint=Get-ChildItem -LiteralPath (Join-Path $source 'Raw Data') -Filter 'Checkpoint-*.json' | Sort-Object LastWriteTime -Descending | Select-Object -First 1
$record=Get-Content -LiteralPath $checkpoint.FullName -Raw | ConvertFrom-Json
$record.SchemaVersion=5
if ($Version15) {$record.SchemaVersion=6;$record.Screenshots.Entries+=@((New-Phase12Manifest -Version15).Entries | Where-Object {$_.Category -eq 'Battery'});Initialize-DeviceEvidence15 $record;Initialize-FriendlyFields15 $record}
$displayCapture=($record.Screenshots.Entries | Where-Object {$_.Category -eq 'Display'}).Captures[0]
$displayPng=[Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $source $displayCapture.File)))
Add-PendingVisualEvidence $record Display $displayPng $displayCapture.WindowProvenance Automatic
$before=$record.Corrections.Count;$state=@{Ticks=0;Form=$null;Checks=@();Failures=@()}
$timer=New-Object Windows.Forms.Timer;$timer.Interval=400
$timer.Add_Tick(({
    try {
        $state.Ticks++
        if (!$state.Form) {$state.Form=@([Windows.Forms.Application]::OpenForms | Where-Object {$_.Text -like 'Portable Laptop Inspection*'})[0]}
        if (!$state.Form) {throw 'Real dashboard was not shown'}
        $state.Form.Text='AUTOMATED UI REGRESSION - PRIVATE EXISTING EVIDENCE'
        $sizes=@(@(1366,768),@(1920,1080),@(2560,1440))
        if ($state.Ticks -le 3) {$size=$sizes[$state.Ticks-1];$state.Form.ClientSize=New-Object Drawing.Size $size[0],$size[1];$state.Checks+=@('Message-loop resize '+($size -join 'x'))}
        if ($state.Ticks -ge 5) {$timer.Stop();$state.Form.Close()}
    } catch {$state.Failures+=@($_.Exception.Message);$timer.Stop();if ($state.Form) {$state.Form.Close()}}
}).GetNewClosure())
try {
    $timer.Start();$saved=Show-InspectionDashboard $testRoot $record $reports $stage
    if ($saved) {throw 'UI regression must not save a completed inspection'}
    if ($record.Corrections.Count -ne $before) {throw 'UI-only refresh changed correction history'}
    if ($state.Failures.Count) {throw ($state.Failures -join '; ')}
    if ($state.Checks.Count -ne 3) {throw 'Not all geometry tests ran'}
    $pending=@(Get-PendingVisualEvidence $record.InspectionId Display)
    if (!$pending[0].Presented) {throw 'Pending real image was not bound to the visible dashboard'}
    [pscustomobject]@{Status='PASS';Runtime=$PSVersionTable.PSVersion.ToString();Data='Copy of actual earlier inspection; no synthetic dashboard preview';Checks=$state.Checks;CorrectionHistoryUnchanged=$true;FullInspectionRun=$false;ScreenshotCaptureRun=$false;CompletedReportSaved=$false;TestRoot=$testRoot} | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $ResultPath -Encoding UTF8
} finally {$timer.Stop();$timer.Dispose();Clear-PendingVisualEvidence $record.InspectionId}
