# Phase 1.3: synthetic records, temporary report roots, invisible controls only.
Initialize-Accessibility13
Assert ([bool]('InspectionAccessibility' -as [type])) 'MSAA fallback compiles without inspecting desktop'
Assert ((Format-ReadableValue ([pscustomobject]@{Model='Mock disk';CapacityGB=500})) -eq 'Model: Mock disk; CapacityGB: 500') 'Structured values display as readable labels rather than JSON'
$r13=New-TestInspection12 'phase13';$r13.SchemaVersion=4
$r13.EffectiveSpecifications.Manufacturer='HP';$r13.EffectiveSpecifications.Model='HP Pavilion Laptop 15-cs2xxx'
$r13.EffectiveSpecifications.InternalDisks=@([pscustomobject]@{Number=0;Model='Mock SSD';CapacityGB=500.11;CapacityBytes=500107862016;CapacityGiB=465.76;StorageType='SSD';Interface='SATA';SerialNumber='MOCKDISKSERIAL';WindowsSystemDisk=$true})
$r13.ReviewFields=@(New-InspectionFields $r13)
Assert (@($r13.ReviewFields | Where-Object {$_.Key -in @('BatteryManufacturer','BatteryDesign','BatteryFullCharge','VirtualGPU')}).Count -eq 4) 'Battery capacities/manufacturer and virtual graphics have separate fields'
Assert (@($r13.ReviewFields | Where-Object {$_.Value -match '^\{.*\}$'}).Count -eq 0) 'Phase 1.3 review grid contains no raw JSON objects'
$name13=Get-FolderName13 $r13.EffectiveSpecifications 'phase13' 140
Assert ($name13 -match '^HP Pavilion Laptop 15-cs2xxx ' -and $name13 -notmatch 'HP HP') 'New folder names preserve exact model and deduplicate manufacturer'
Assert-Throws {Get-FolderName13 $r13.EffectiveSpecifications 'phase13' 10} 'Insufficient path budget fails rather than truncating model identifier'
Assert-Throws {Get-FolderName13 $r13.EffectiveSpecifications '../escape' 140} 'New naming rejects traversal identifiers'
$window13=[pscustomobject]@{Handle=1;ProcessId=2;Executable=(Join-Path $env:SystemRoot 'System32\msinfo32.exe');Visible=$true;Title='System Information';Minimized=$false;Width=800;Height=600}
$min13=$window13 | Select-Object *;$min13.Handle=3;$min13.Minimized=$true;$min13.Height=27
Assert ((Select-UtilityWindow 'SystemInformation' @($min13,$window13)).Handle -eq 1) 'One usable verified System Information window preferred over minimized duplicate'
Assert-Throws {Select-UtilityWindow 'SystemInformation' @($window13,$window13)} 'Two usable System Information windows remain safely ambiguous'
$frame13=[pscustomobject]@{Handle=1;ProcessId=2;Executable=(Join-Path $env:SystemRoot 'System32\ApplicationFrameHost.exe');Class='ApplicationFrameWindow';Visible=$true;SettingsProcessId=0}
Assert (!(Test-UtilityWindowIdentity 'Display' $frame13)) 'Generic Settings frame without verified child is rejected'
$frame13.SettingsProcessId=25
Assert (Test-UtilityWindowIdentity 'Display' $frame13) 'Verified Settings child binding supports Windows 10 frame ownership'
$mmc13=[pscustomobject]@{Handle=1;ProcessId=2;Executable=(Join-Path $env:SystemRoot 'System32\mmc.exe');Title='Device Manager';Visible=$true;CommandLine='';VerifiedDeviceManagerLaunch=$false}
Assert (!(Test-UtilityWindowIdentity 'DeviceManager' $mmc13)) 'Unproven MMC without command line is rejected'
$mmc13.VerifiedDeviceManagerLaunch=$true
Assert (Test-UtilityWindowIdentity 'DeviceManager' $mmc13) 'Own launched Device Manager creation identity provides restricted-command-line fallback'
$ctx13=[pscustomobject]@{CPUName='Mock CPU';WindowsDiskNumber=0;DiskModel='Mock SSD';GPUNames=@('Mock GPU')}
Assert (!(Test-Phase12Readiness 'CPU' ([pscustomobject]@{SelectedNames=@('Memory');Text='Mock CPU'}) $ctx13)) 'Task Manager wrong category is never accepted'
Assert (!(Test-Phase12Readiness 'Storage' ([pscustomobject]@{SelectedNames=@('Disk 1');Text='Mock SSD'}) $ctx13)) 'Task Manager wrong physical disk is never accepted'
# Fake accessible nodes exercise navigation choice without a desktop window.
$script:navigationSelected13=$false
$pattern13=[pscustomobject]@{};$pattern13 | Add-Member ScriptMethod Select {$script:navigationSelected13=$true}
$buttonNode13=[pscustomobject]@{Current=[pscustomobject]@{Name='Performance';IsOffscreen=$false;ControlType=[Windows.Automation.ControlType]::TabItem};Pattern=$pattern13}
$buttonNode13 | Add-Member ScriptMethod TryGetCurrentPattern {param($id,[ref]$result) $result.Value=$this.Pattern;return $true}
$heading13=[pscustomobject]@{Current=[pscustomobject]@{Name='Performance';IsOffscreen=$false;ControlType=[Windows.Automation.ControlType]::Text}}
$rootNode13=[pscustomobject]@{Nodes=@($heading13,$buttonNode13)};$rootNode13 | Add-Member ScriptMethod FindAll {param($scope,$condition) return $this.Nodes}
Select-AccessibleUtilityItem $rootNode13 '^Performance$'
Assert ($script:navigationSelected13) 'Task Manager navigation ignores duplicate text heading and selects actionable semantic tab'
$rootNode13.Nodes=@($buttonNode13,$buttonNode13)
Assert-Throws {Select-AccessibleUtilityItem $rootNode13 '^Performance$'} 'Ambiguous actionable navigation nodes are rejected'
$rootNode13.Nodes=@($heading13)
Assert-Throws {Select-AccessibleUtilityItem $rootNode13 '^Performance$'} 'A heading alone cannot trigger navigation or capture'
$root13=Join-Path $project ('Samples\P13-'+[guid]::NewGuid().ToString('N').Substring(0,6));$reports13=Initialize-Reports $root13
$stage13='INCOMPLETE-phase13';$stagePath13=Resolve-ReportPath $reports13 $stage13;$null=New-Item -ItemType Directory -Path $stagePath13
$null=Write-ReportText $reports13 ($stage13+'\Battery Report.html') '<html>FICTIONAL MOCK BATTERY REPORT</html>'
$null=Write-ReportText $reports13 ($stage13+'\Raw Data\Battery Report.xml') '<BatteryReport>MOCK</BatteryReport>'
$nativeHash13=(Get-FileHash (Join-Path $stagePath13 'Battery Report.html')).Hash
foreach ($entry in $r13.Screenshots.Entries) {Set-EvidenceOutcome $r13.Screenshots $entry.Category 'NOT SUPPORTED' 'Mock-only test; no desktop capture attempted'}
$bitmap13=New-Object Drawing.Bitmap 320,180;$graphics13=[Drawing.Graphics]::FromImage($bitmap13);$font13=New-Object Drawing.Font 'Arial',12
try {
    $graphics13.Clear([Drawing.Color]::White);$graphics13.DrawString('MOCK FIXTURE - NOT WINDOWS EVIDENCE',$font13,[Drawing.Brushes]::Black,5,30)
    $png13=Save-UnreviewedScreenshot $reports13 $stage13 (Get-Phase12Targets | Where-Object {$_.Category -eq 'CPU'}) $bitmap13 'Automatic' (New-EvidenceContext $r13)
    Set-EvidenceOutcome $r13.Screenshots 'CPU' 'CAPTURED - UNREVIEWED' 'Synthetic test fixture only' $png13
} finally {$font13.Dispose();$graphics13.Dispose();$bitmap13.Dispose()}
Approve-InspectionEvidence $r13 $true
$null=Write-ReportText $reports13 ($stage13+'\PREPARED-interrupted\partial.txt') 'Interrupted mock attempt retained'
$out13=Write-Inspection $root13 $r13 $stagePath13
Assert ((Test-Path -LiteralPath $out13) -and (Test-Path -LiteralPath $stagePath13)) 'Transactional save commits completed folder and retains source incomplete evidence'
Assert ((Get-FileHash (Join-Path $stagePath13 'Battery Report.html')).Hash -eq $nativeHash13) 'Native source evidence remains byte-identical'
Assert (!(Test-Path (Join-Path $out13 'PREPARED-interrupted')) -and (Test-Path (Join-Path $stagePath13 'PREPARED-interrupted\partial.txt'))) 'Interrupted prepared attempt retained in source and excluded from final report'
Assert-ReportIntegrity13 $out13
Assert ($true) 'All finalized artifacts pass complete SHA-256 inventory verification'
Assert ((Get-Content -Raw (Join-Path $out13 'INSPECTION_STATE.txt')) -match '^COMPLETED' -and (Get-Content -Raw (Join-Path $out13 'INSPECTION_STATE.txt')) -notmatch 'INCOMPLETE') 'Final state marker agrees with completed JSON rather than source checkpoint state'
$saved13=Get-Content -Raw (Join-Path $out13 'Raw Data\Inspection.json') | ConvertFrom-Json
Assert ((Get-FileHash (Join-Path $out13 $png13.File)).Hash -eq $png13.SHA256 -and ($saved13.Screenshots.Entries | Where-Object {$_.Category -eq 'CPU'}).ReviewState -eq 'APPROVED') 'Phase 1.3 preserves approved PNG bytes, hash, category and final review state'
Assert ($saved13.State -eq 'Completed' -and $saved13.CompletedAt -and $saved13.ReviewedAt) 'Final JSON completion status and timestamps are consistent'
Assert (@($saved13.Screenshots.Entries | Where-Object {$_.ReviewState -eq 'REVIEWED - MISSING'}).Count -eq 9) 'Missing screenshots retain reasons and reviewed-missing state'
$html13=Get-Content -Raw (Join-Path $out13 'Inspection Summary.html')
Assert ($html13 -match 'Technician corrections' -and $html13 -match 'NOT SUPPORTED' -and $html13 -notmatch '<script|https?://') 'Offline HTML includes warnings/corrections and no external resources'
Assert ((Write-Inspection $root13 $r13 $stagePath13) -eq $out13) 'Repeat save returns verified same report without duplicate writes'
$manifest13=Get-Content -Raw (Join-Path $out13 'Integrity Manifest.json') | ConvertFrom-Json
Assert (@($manifest13.Artifacts | Where-Object {$_.File -eq 'Integrity Manifest.json'}).Count -eq 0 -and @($manifest13.Artifacts).Count -ge 8) 'Integrity manifest covers artifacts without self-reference'
$summary13=New-EbaySummary13 $r13
Assert ($summary13 -notmatch 'SAMPLE:123456|Serial number|Verification source|Battery Report.html') 'Public summary excludes serial/private evidence and notes by whitelist'
Assert-Throws {Export-EbaySummary13 $reports13 $r13 $summary13 $false} 'Public export requires explicit technician approval'
$export13=Export-EbaySummary13 $reports13 $r13 $summary13 $true
Assert ((Test-Path -LiteralPath $export13) -and $export13.StartsWith((Join-Path $reports13 'Exports'))) 'Reviewed public summary is separate from immutable inspection'
Assert-ReportIntegrity13 $out13
Assert ($true) 'Optional public export does not change finalized report hashes'
$cpu13=$r13.ReviewFields | Where-Object {$_.Key -eq 'Processor'};$previous13=$cpu13.Value;$cpu13.Value='person@example.test'
Assert-Throws {New-EbaySummary13 $r13} 'Email in an allowed field blocks public export'
$cpu13.Value='C:\Users\SYNTHETIC\private'
Assert-Throws {New-EbaySummary13 $r13} 'Private path in an allowed field blocks public export'
$cpu13.Value=$previous13
$owner13=New-Object Windows.Forms.Form
$panel13=New-SaveConfirmation13 $r13 $out13 $reports13 $owner13
$owner13.Controls.Add($panel13)
try {Assert (@($panel13.Controls | Where-Object {$_.Text -eq 'Close Application'}).Count -eq 1 -and @($panel13.Controls | Where-Object {$_.Text -eq 'Open Report Folder'}).Count -eq 1 -and !$panel13.Visible) 'Invisible success view offers explicit folder/open and close actions without auto closing'} finally {$owner13.Dispose()}
# Detect modified and untracked artifacts; these are disposable mock artifacts only.
[IO.File]::AppendAllText((Join-Path $out13 'Laptop Specifications.txt'),'tampered mock')
Assert-Throws {Assert-ReportIntegrity13 $out13} 'Integrity verification rejects changed artifact'
Assert-Throws {Write-Inspection $root13 $r13 $stagePath13} 'Duplicate-save recovery refuses corrupted existing report'
$lockRecord13=New-TestInspection12 'locked13';$lockRecord13.SchemaVersion=4;Approve-InspectionEvidence $lockRecord13 $true
$lockedStage13=Resolve-ReportPath $reports13 'INCOMPLETE-locked13';$null=New-Item -ItemType Directory $lockedStage13
$null=Write-ReportText $reports13 'INCOMPLETE-locked13\.save.lock' 'prior interrupted save'
Assert-Throws {Write-Inspection $root13 $lockRecord13 $lockedStage13} 'Interrupted-save lock prevents concurrent or accidental duplicate save'
Assert ((Test-Path (Join-Path $lockedStage13 '.save.lock')) -and @(Get-ChildItem $lockedStage13 -Filter 'SaveFailure-*').Count -eq 1) 'Failed save preserves existing lock and useful failure diagnostic'
