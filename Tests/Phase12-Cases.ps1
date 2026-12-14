# Mock-only Phase 1.2 integration; no utilities, native restores or live captures.
. (Join-Path $app 'App\InspectionDashboard.ps1')
function New-TestInspection12($Id) {
    $mockRaw=$raw | ConvertTo-Json -Depth 30 | ConvertFrom-Json
    $ordered=@{};foreach ($p in $mockRaw.PSObject.Properties) {$ordered[$p.Name]=$p.Value}
    $spec12=Convert-Hardware $ordered ''
    $r=[pscustomobject]@{SchemaVersion=3;InspectionId=$Id;InspectionDate='2026-01-01T00:00:00Z';DataOrigin='FICTIONAL MOCK DATA - NOT REAL HARDWARE';Approval='Not approved';State='Incomplete';Raw=$ordered;InitialRaw=$mockRaw;OriginalSpecifications=($spec12 | ConvertTo-Json -Depth 25 | ConvertFrom-Json);EffectiveSpecifications=$spec12;Batteries=@();BatteryEvidence=@{Html='Battery Report.html';Xml='Raw Data/Battery Report.xml'};Corrections=@();ReviewFields=@();CollectionResults=@(@{Name='Identity';Status='Complete';Error=''},@{Name='Hardware';Status='Partial';Error='Mock TPM denied'});CollectionHistory=@();Screenshots=New-Phase12Manifest}
    $r.ReviewFields=@(New-InspectionFields $r);return $r
}
$r12=New-TestInspection12 'phase12'
Assert (@(Get-Phase12Targets).Count -eq 10) 'Ten screenshot categories including optional command registration'
Assert ((Get-Phase12Targets | Where-Object {$_.Category -eq 'GPU'}).FileName -eq '05_GPU.png') 'Phase 1.2 GPU screenshot filename'
Assert ((Get-Phase12Targets | Where-Object {$_.Category -eq 'WindowsVersion'}).FileName -eq '06_Windows_Version.png') 'Windows version category mapped separately from activation'
Assert (@($r12.Screenshots.Entries | Where-Object {$_.Captures.Count -eq 0 -and $_.Status -eq 'REQUIRES TECHNICIAN REVIEW'}).Count -eq 10) 'New evidence starts unreviewed without fake screenshots'
Assert (@($r12.ReviewFields).Count -ge 40 -and @($r12.ReviewFields | Where-Object {$_.Status -eq 'VERIFIED'}).Count -eq 0) 'All automatic field values start reported or uncertain, never automatically verified'
Assert (@($r12.ReviewFields | Where-Object {$_.Category -notin @('SystemInformation','CPU','Memory','Storage','GPU','WindowsVersion','Activation','DeviceManager','Display','Battery','Security')}).Count -eq 0 -and @($r12.ReviewFields | Where-Object {$_.Key -eq 'ProblemDevices'}).Count -eq 1) 'Every review field belongs to a real section, including the single Device Manager field'
Assert (($r12.ReviewFields | Where-Object {$_.Key -eq 'RAM'}).Value -eq '16GB RAM') 'Unified review retains automatically collected RAM'
$unknownFields=@(New-InspectionFields ([pscustomobject]@{Raw=@{};EffectiveSpecifications=[pscustomobject]@{};Batteries=@()}))
Assert (($unknownFields | Where-Object {$_.Key -eq 'RAMModuleCount'}).Status -eq 'UNKNOWN') 'Missing memory query does not invent zero modules'
Set-InspectionCorrection $r12 'Model' 'Technician corrected model' 'REPORTED' 'Label checked'
Assert ($r12.OriginalSpecifications.Model -eq 'Sample 7430' -and $r12.EffectiveSpecifications.Model -eq 'Technician corrected model') 'Corrections preserve original and effective specifications separately'
Assert ($r12.Corrections.Count -eq 1 -and $r12.Corrections[0].Source -eq 'Technician-entered') 'Unified correction provenance recorded'
Assert-Throws {Set-InspectionCorrection $r12 'RAM' '16GB RAM' 'VERIFIED' ''} 'VERIFIED field requires explicit verification source note'
Set-InspectionCorrection $r12 'RAM' '16GB RAM' 'VERIFIED' 'Mock independent firmware check'
Assert (($r12.ReviewFields | Where-Object {$_.Key -eq 'RAM'}).Status -eq 'VERIFIED') 'Technician can explicitly verify a field with a source note'
Set-InspectionCorrection $r12 'InternalDisks' 'Technician storage note' 'REQUIRES VERIFICATION' 'Mock independent review'
Assert ($r12.EffectiveSpecifications.InternalDisks[0].Number -eq 0 -and $r12.EffectiveSpecifications.TechnicianOverrides.InternalDisks -eq 'Technician storage note') 'Structured disk mappings survive technician display-value overrides'
$count=$r12.Corrections.Count
Set-InspectionCorrection $r12 'RAM' '16GB RAM' 'VERIFIED' 'Mock independent firmware check'
Assert ($r12.Corrections.Count -eq $count) 'Unchanged field commits do not duplicate correction history'
Assert-Throws {Set-InspectionCorrection $r12 'not-a-field' 'x' 'REPORTED' ''} 'Invalid correction field rejected'
$path=Get-ProcessImagePath 123 {param($id) Join-Path $env:SystemRoot 'System32\Taskmgr.exe'}
Assert ($path -ieq (Join-Path $env:SystemRoot 'System32\Taskmgr.exe')) 'Limited-query API boundary supports trusted Task Manager path even when legacy Path is unavailable'
Assert-Throws {Get-ProcessImagePath 123 {$null}} 'Unavailable limited-rights path does not weaken identity checks'
Assert-Throws {Get-ProcessImagePath 123 {throw 'Mock access denied'}} 'Path query permission failures remain explicit'
$window12=[pscustomobject]@{Handle=44;ProcessId=33;Visible=$true;Minimized=$true;Width=159;Height=27;Executable=(Join-Path $env:SystemRoot 'System32\msinfo32.exe');Title='System Information';CommandLine=''}
Assert (!(Test-UsableUtilityWindow $window12)) 'Minimized yet visible System Information is not usable evidence'
$restoreResult=& {
    $probe=@{Restored=$false}
    function Request-UtilityRestore($Handle) {$probe.Restored=$true}
    function Get-CaptureWindowDescription($Handle) {$w=$window12 | Select-Object *;$w.Minimized=$false;$w.Width=1000;$w.Height=700;return $w}
    $w=Restore-VerifiedUtility 'SystemInformation' $window12
    [pscustomobject]@{Restored=$probe.Restored;Usable=(Test-UsableUtilityWindow $w)}
}
Assert ($restoreResult.Restored -and $restoreResult.Usable) 'Actual restoration flow restores only verified target and checks dimensions via mocked native boundary'
$bad=$window12 | Select-Object *;$bad.Executable='C:\untrusted.exe'
Assert-Throws {Restore-VerifiedUtility 'SystemInformation' $bad} 'Unverified utility is rejected before restore request'
$snapshot12=[pscustomobject]@{Text='Intel Mock CPU';SelectedNames=@('CPU')}
Assert (Test-Phase12Readiness 'CPU' $snapshot12 @{CPUName='Intel Mock CPU'}) 'Automatic CPU evidence requires selected CPU and exact expected model'
Assert (!(Test-Phase12Readiness 'CPU' $snapshot12 @{CPUName='Other CPU'})) 'Wrong CPU model cannot pass capture readiness'
$snapshot12.Text='Disk 0 Mock SSD';$snapshot12.SelectedNames=@('Disk 1')
Assert (!(Test-Phase12Readiness 'Storage' $snapshot12 @{WindowsDiskNumber=0;DiskModel='Mock SSD'})) 'Wrong Task Manager disk cannot become Windows-storage evidence'
$nativeSource=Get-Content -Raw -LiteralPath (Join-Path $app 'Scripts\ScreenshotNative.cs')
Assert ($nativeSource -match 'OpenProcess\(0x1000' -and $nativeSource -match 'QueryFullProcessImageName' -and $nativeSource -match 'CloseHandle\(h\)') 'Production native image lookup uses limited rights and closes process handle'
$descriptionSource=(Get-Command Get-CaptureWindowDescription).Definition
Assert ($descriptionSource -match 'Get-ProcessImagePath' -and $descriptionSource -notmatch '\$process.Path') 'Window discovery no longer depends on Get-Process.Path'
$managementDefinition=(Get-CollectionDefinitions)['Management'].ToString()
Assert ($managementDefinition -notmatch 'dsregcmd|Invoke-WebRequest|Invoke-RestMethod' -and $managementDefinition -match 'Registry presence only') 'Automatic management observations stay local and do not claim cloud verification'
# Labelled fixture only: never represents a real laptop screenshot.
$fixture12=New-Object Drawing.Bitmap 640,180;$g12=[Drawing.Graphics]::FromImage($fixture12);$font12=New-Object Drawing.Font 'Arial',12
try {$g12.Clear([Drawing.Color]::White);$g12.DrawString('TEST FIXTURE - NOT A WINDOWS SCREENSHOT',$font12,[Drawing.Brushes]::Black,8,60)} finally {$font12.Dispose();$g12.Dispose()}
$stage12='INCOMPLETE-phase12';$null=New-Item -ItemType Directory -Path (Join-Path $reports $stage12)
try {
    $target12=Get-Phase12Targets | Where-Object {$_.Category -eq 'CPU'}
    $capture12=Save-UnreviewedScreenshot $reports $stage12 $target12 $fixture12 'Automatic' (New-EvidenceContext $r12)
    Set-EvidenceOutcome $r12.Screenshots 'CPU' 'CAPTURED - UNREVIEWED' 'Mock validated capture awaiting global review' $capture12
    Assert (!$capture12.Approved -and $capture12.CaptureValidated -and (Test-Path -LiteralPath (Join-Path $reports ($stage12+'\'+$capture12.File)))) 'Genuine-capture boundary can persist an explicitly unreviewed PNG in incomplete staging'
    Assert-Throws {Assert-ScreenshotManifest $reports $stage12 $r12.Screenshots} 'Unreviewed screenshot manifest cannot finalize a report'
    Assert-Throws {Approve-InspectionEvidence $r12 $false} 'One final technician approval is mandatory'
    $summary12=Get-InspectionSummary $r12
    Assert ($summary12.PNGCount -eq 1 -and $summary12.MissingScreenshots -eq 9 -and $summary12.CollectionWarnings -eq 1) 'Unified summary counts real retained evidence and warnings'
    Set-EvidenceOutcome $r12.Screenshots 'Memory' 'NOT SUPPORTED' 'Mock inaccessible Task Manager navigation'
    Assert (($r12.Screenshots.Entries | Where-Object {$_.Category -eq 'Memory'}).Captures.Count -eq 0) 'Unsupported screenshot has reason and no fake PNG'
    $manualStorageTarget=Get-Phase12Targets | Where-Object {$_.Category -eq 'Storage'}
    $manualStorage=Save-UnreviewedScreenshot $reports $stage12 $manualStorageTarget $fixture12 'Manual' (New-EvidenceContext $r12)
    Set-EvidenceOutcome $r12.Screenshots 'Storage' 'CAPTURED - UNREVIEWED' 'Mock manual page requires final review' $manualStorage
    Assert ($null -eq $manualStorage.DiskNumber -and $manualStorage.PageVerification -like 'REQUIRES*') 'Manual storage image does not invent a disk number from the Windows disk mapping'
    $failure12=& {
        function Initialize-CaptureRuntime {}
        function Invoke-Phase12Screenshot($Target,$Record,$Reports,$StageRelative,$TimeoutSeconds) {Set-EvidenceOutcome $Record.Screenshots $Target.Category 'CAPTURE FAILED' 'Mock failure; remaining categories continue'}
        $test=New-TestInspection12 'budget'
        Invoke-AutomaticEvidence $test $reports $stage12 0
        @($test.Screenshots.Entries | Where-Object {$_.Reason -match 'budget exhausted'}).Count
    }
    Assert ($failure12 -eq 9) 'Global screenshot budget leaves review reasons instead of blocking hardware results'
    $continued12=& {
        function Initialize-CaptureRuntime {}
        function Invoke-Phase12Screenshot($Target,$Record,$Reports,$StageRelative,$TimeoutSeconds) {
            if ($Target.Category -eq 'CPU') {Set-EvidenceOutcome $Record.Screenshots $Target.Category 'CAPTURE FAILED' 'Mock category failure'}
            else {Set-EvidenceOutcome $Record.Screenshots $Target.Category 'NOT SUPPORTED' 'Mock unavailable provider'}
        }
        $test=New-TestInspection12 'continued'
        Invoke-AutomaticEvidence $test $reports $stage12 20 | Out-Null
        @($test.Screenshots.Entries | Where-Object {$_.Status -in @('CAPTURE FAILED','NOT SUPPORTED')}).Count
    }
    Assert ($continued12 -eq 9) 'Automatic pipeline continues to all nine categories when CPU capture fails'
    $mockInvoke=& {
        function Get-UtilityWindows {return $systemWindow}
        function Start-WindowScreenshotJob {return [pscustomobject]@{State='Completed'}}
        function Wait-Job {return $true}
        function Receive-WindowScreenshot {throw 'Mock capture API failure'}
        function Stop-Job {}
        function Remove-Job {}
        $test=New-TestInspection12 'capturefailure'
        Invoke-Phase12Screenshot $target12 $test $reports $stage12 1
        ($test.Screenshots.Entries | Where-Object {$_.Category -eq 'CPU'}).Status
    }
    Assert ($mockInvoke -eq 'CAPTURE FAILED') 'Automatic image failure stays local to its category'
    $oldModel=$r12.OriginalSpecifications.Model
    Merge-InspectionRetry $r12 'Identity' ([pscustomobject]@{Name='Identity';Status='Complete';Error='';Data=@{System=@{Manufacturer='Fixture brand';Model='New reported model';TotalPhysicalMemory=16GB};Bios=@{SerialNumber='TEST123456'}}})
    Assert ($r12.EffectiveSpecifications.Model -eq 'Technician corrected model' -and $r12.OriginalSpecifications.Model -eq $oldModel) 'Hardware retries do not erase corrections or initial original specifications'
    Assert ($r12.CollectionHistory.Count -eq 1 -and ($r12.ReviewFields | Where-Object {$_.Key -eq 'Model'}).LatestReportedValue -eq 'New reported model') 'Retry observations preserved separately from original and technician value'
    Approve-InspectionEvidence $r12 $true
    Assert ($r12.Screenshots.FinalReviewApproved -and $capture12.Approved -and $r12.Approval -match 'approved once') 'One final approval covers retained validated evidence without per-image approvals'
    Assert-ScreenshotManifest $reports $stage12 $r12.Screenshots
    $orphan12=$r12.Screenshots | ConvertTo-Json -Depth 15 | ConvertFrom-Json
    ($orphan12.Entries | Where-Object {$_.Category -eq 'CPU'}).Captures=@();($orphan12.Entries | Where-Object {$_.Category -eq 'CPU'}).Status='NOT SUPPORTED'
    Assert-Throws {Assert-ScreenshotManifest $reports $stage12 $orphan12} 'An untracked PNG cannot silently enter the final report folder'
    $bad12=$r12.Screenshots | ConvertTo-Json -Depth 15 | ConvertFrom-Json
    ($bad12.Entries | Where-Object {$_.Category -eq 'CPU'}).Captures[0].CaptureValidated=$false
    Assert-Throws {Assert-ScreenshotManifest $reports $stage12 $bad12} 'Final review cannot bypass capture-identity validation'
    $out12=Write-Inspection $sampleRoot $r12 (Join-Path $reports $stage12)
    $saved12=Get-Content -Raw -LiteralPath (Join-Path $out12 'Raw Data\Inspection.json') | ConvertFrom-Json
    Assert ($saved12.SchemaVersion -eq 3 -and $saved12.ReviewFields.Count -ge 40 -and $saved12.Screenshots.FinalReviewApproved) 'Final report integrates schema-3 review fields and globally reviewed manifest'
    Assert ((Get-Content -Raw -LiteralPath (Join-Path $out12 'Laptop Specifications.txt')) -match 'TECHNICIAN REVIEW VALUES' -and (Test-Path -LiteralPath (Join-Path $out12 'Screenshots\02_CPU.png'))) 'Readable report and screenshot files remain self-contained'
} finally {$fixture12.Dispose()}
$ui12Source=Get-Content -Raw -LiteralPath (Join-Path $app 'App\InspectionDashboard.ps1')
$start12Source=Get-Content -Raw -LiteralPath (Join-Path $app 'App\Start-Inspection.ps1')
Assert ($start12Source -notmatch 'Read-Host|Show-ScreenshotReview' -and $start12Source.IndexOf('Invoke-AutomaticEvidence') -lt $start12Source.IndexOf('Show-InspectionDashboard')) 'Standard workflow collects evidence before unified review with no console/per-image approval prompts'
Assert ($ui12Source -match 'SAVE LAPTOP REPORT' -and $ui12Source -match 'RETRY FAILED' -and $ui12Source -match 'EDIT SPECIFICATIONS' -and $ui12Source -notmatch 'Approve screenshot') 'Dashboard exposes one final save plus edit/retry controls'
foreach ($dimensions in @(@(800,600),@(1024,768),@(1366,768))) {
    $v12=New-InspectionDashboardView (New-TestInspection12 'layout12') $dimensions[0] $dimensions[1]
    try {
        $v12.Form.PerformLayout();$v12.Layout.PerformLayout();& $v12.Resize
        Assert ($v12.Cards.Count -eq 12 -and $v12.Scroll.AutoScroll -and !$v12.Form.Visible) "Twelve unified evidence/spec sections, invisible layout at $($dimensions -join 'x')"
        Assert ($v12.Footer.Bounds.Bottom -le $v12.Form.ClientSize.Height+2 -and $v12.Save.Parent -eq $v12.Footer) 'Final save stays in separate accessible footer'
        Assert ($v12.Cards.CPU.Grid.Columns['Value'].ReadOnly -eq $false -and $v12.Cards.CPU.Grid.Columns['Field'].ReadOnly) 'Right-side values are editable while field identities remain read-only'
    } finally {$v12.Form.Dispose()}
}
foreach ($scale12 in @(1.25,1.5,2)) {
    $v12=New-InspectionDashboardView (New-TestInspection12 'scaled12') 1024 768
    try {
        $v12.Form.Scale((New-Object Drawing.SizeF $scale12,$scale12));$v12.Form.PerformLayout();& $v12.Resize
        Assert ($v12.Footer.Bounds.Bottom -le $v12.Form.ClientSize.Height+2 -and $v12.Save.Bounds.Right -le $v12.Footer.ClientSize.Width+2 -and !$v12.Form.Visible) "Unified review footer remains accessible at $($scale12*100)% scaling without showing the form"
    } finally {$v12.Form.Dispose()}
}
