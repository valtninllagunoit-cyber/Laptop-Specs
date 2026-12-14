# Unit fixtures only; none of these images are represented as live Windows evidence.
function Invoke-LocalClosureReproduction {function PrivateFixtureHelper {'local'};$c={PrivateFixtureHelper}.GetNewClosure();try {& $c;return $false} catch {return ($_.Exception -is [Management.Automation.CommandNotFoundException])}}
Assert (Invoke-LocalClosureReproduction) 'Original caller-local UI callback command-resolution failure reproduced'
Import-Module (Join-Path $app 'Scripts\InspectionRuntime.psm1') -Global -DisableNameChecking
$callback={Get-ReviewValue 'exported runtime'}.GetNewClosure()
Assert ((& $callback) -eq 'exported runtime') 'Runtime module exports remain callable across the real GetNewClosure boundary'
$fixtureMedia=Get-PortableInspectionMedia 'C:\Fixture App' {param($root) [pscustomobject]@{DiskNumber=7;UniqueId='fixture-media';BusType='SATA';Ancestry='USBSTOR\fixture';AncestryComplete=$true;DriveType='Fixed'}}
Assert ($fixtureMedia.IsInspectionMedia -and $fixtureMedia.DiskNumber -eq 7) 'Inspection media identified by source disk and ancestry even when its bus reports SATA'
$storage=@{Disks=@([pscustomobject]@{Number=7;UniqueId='fixture-media';FriendlyName='Fixture';BusType='SATA';Size=100e9});WmiDisks=@([pscustomobject]@{Index=7;PNPDeviceID='PCI\fixture';MediaType='Fixed'});PnpConnections=@([pscustomobject]@{DiskNumber=7;Status='Complete';Ancestors='PCI\fixture'});InspectionMedia=$fixtureMedia}
Assert ((@(Get-StorageInventory $storage)[0]).Classification -eq 'External') 'Explicit inspection media cannot be advertised as internal laptop storage'
$localMedia=Get-PortableInspectionMedia 'C:\Local App' {param($root) [pscustomobject]@{DiskNumber=0;UniqueId='local';BusType='SATA';Ancestry='PCI\fixture';AncestryComplete=$true;DriveType='Fixed'}}
Assert (!$localMedia.IsInspectionMedia) 'Hosting a development application does not exclude the laptop system disk'
$unitRoot=Join-Path $project ('Samples\Architecture-unit-'+[guid]::NewGuid().ToString('N').Substring(0,8));$unitReports=Initialize-Reports $unitRoot
$volumeState=@{Id='fixture-volume-A'};$resolver={param($root) $volumeState.Id}.GetNewClosure()
Register-PortableOutputAnchor $unitReports 'fixture-volume-A' $resolver
$null=Resolve-ReportPath $unitReports 'safe.txt';$volumeState.Id='fixture-volume-B'
Assert-Throws {Resolve-ReportPath $unitReports 'must-not-write.txt'} 'Reused drive-letter/volume identity mismatch blocks writes before file creation'
$volumeState.Id='fixture-volume-A'
$r=New-TestInspection12 ('arch-'+[guid]::NewGuid().ToString('N').Substring(0,6));$r.SchemaVersion=5
$r.EffectiveSpecifications.Manufacturer='UNIT';$r.EffectiveSpecifications.Model='Fixture';$r.EffectiveSpecifications.Serial='UNIT';$r.EffectiveSpecifications.Processor='Unit CPU';$r.EffectiveSpecifications.RAM='16GB RAM'
$r.EffectiveSpecifications.Model='F';$r.EffectiveSpecifications.Processor='CPU';$r.EffectiveSpecifications.RAM='8GB';$r.EffectiveSpecifications.InternalDisks=@()
$stage='INCOMPLETE-'+$r.InspectionId;$null=New-Item -ItemType Directory -Path (Resolve-ReportPath $unitReports $stage)
$bitmap=New-Object Drawing.Bitmap 128,128;$bitmap.SetPixel(5,5,[Drawing.Color]::Blue);$memory=New-Object IO.MemoryStream
try {$bitmap.Save($memory,[Drawing.Imaging.ImageFormat]::Png);$png=[Convert]::ToBase64String($memory.ToArray())} finally {$bitmap.Dispose();$memory.Dispose()}
$provenance=[pscustomobject]@{CaptureMethod='UNIT fixture';CapturedAt='2026-01-01T00:00:00Z';RegionReviewRequired=$false;PageVerified=$true;RegionFallbackConsent=$false;RegionContentReviewed=$false}
Add-PendingVisualEvidence $r CPU $png $provenance
Assert (@(Get-PendingVisualEvidence $r.InspectionId CPU).Count -eq 1 -and !(Get-ChildItem $unitReports -Recurse -Filter '*.png')) 'Private original remains in memory with no pre-consent PNG file'
Assert (($r | ConvertTo-Json -Depth 40) -notlike ('*'+$png+'*')) 'Checkpoint record contains no private pending PNG payload'
Assert-Throws {Approve-InspectionEvidence $r $true} 'Final approval cannot bypass unresolved private-evidence consent'
Assert-Throws {Resolve-PendingVisualEvidence $r $unitReports $stage $true} 'Private original cannot be retained before dashboard presentation'
$pending=@(Get-PendingVisualEvidence $r.InspectionId CPU)[0];$pending | Add-Member Presented $true
Resolve-PendingVisualEvidence $r $unitReports $stage $true
$capture=($r.Screenshots.Entries | Where-Object {$_.Category -eq 'CPU'}).Captures[0]
Assert ((Get-FinalizedPngFacts (Resolve-ReportPath $unitReports ($stage+'/'+$capture.File))).SHA256 -eq $capture.SHA256) 'Consented original is finalized, decoded, hashed and registered'
Assert ($capture.CapturedAt -eq '2026-01-01T00:00:00Z' -and $capture.RetainedAt) 'Original capture timestamp remains separate from retention timestamp'
Update-DualEvidence $r
Assert (($r.EvidenceCategories | Where-Object {$_.Category -eq 'CPU'}).UtilityCount -eq 1) 'Utility evidence has an independent category status'
$projection=[pscustomobject]@{Source='Verified command output window';Mode='Automatic';CaptureValidated=$true;SHA256=('A'*64);WindowProvenance=[pscustomobject]@{CaptureMethod='PrintWindow: real collector projection';PageVerified=$true;CollectionGroup='Memory';TextFile='Raw Data/Command-Memory-12345678.txt';TextSHA256=('B'*64);Page=1;PageCount=1;Command='UNIT snapshot'}}
($r.Screenshots.Entries | Where-Object {$_.Category -eq 'Memory'}).Captures=@($projection)
Update-DualEvidence $r;$row=$r.EvidenceCategories | Where-Object {$_.Category -eq 'Memory'}
Assert ($row.UtilityStatus -eq 'MISSING' -and $row.SupplementalCount -eq 1) 'A collector projection never masks a missing Task Manager screenshot'
($r.Screenshots.Entries | Where-Object {$_.Category -eq 'Memory'}).Captures=@()
$capture.WindowProvenance.PageVerified=$false;$capture.WindowProvenance.TechnicianPageReviewed=$false
Assert-Throws {Approve-InspectionEvidence $r $true} 'Decoded window pixels without page verification or technician confirmation cannot be approved'
$capture.WindowProvenance.PageVerified=$true;$capture.WindowProvenance.TechnicianPageReviewed=$true
Approve-InspectionEvidence $r $true
$out=Write-Inspection $unitRoot $r (Resolve-ReportPath $unitReports $stage)
Assert-ReportIntegrity13 $out
Assert ((Get-Content (Join-Path $out 'Inspection Summary.html') -Raw) -match 'Independent evidence status') 'Transactional report contains the independent evidence matrix and passes its integrity inventory'
$snapshot=[pscustomobject]@{SelectedNames=@();Text='Unit CPU Cores 4 Logical processors 8'}
Assert (Test-Phase12Readiness CPU $snapshot @{CPUName='Unit CPU'}) 'CPU page can be verified from exact model and unique content when selection state is not exposed'
$snapshot.Text='Unit CPU Memory Speed Slots used'
Assert (!(Test-Phase12Readiness CPU $snapshot @{CPUName='Unit CPU'})) 'CPU model/sidebar text on the wrong page does not satisfy CPU content verification'
Assert (Test-Phase12Readiness Memory $snapshot @{}) 'Memory page requires its unique content when selection state is unavailable'
$snapshot.Text='Fixture SSD Read speed Write speed'
Assert (!(Test-Phase12Readiness Storage $snapshot @{DiskModel='Fixture SSD';WindowsDiskNumber=0;DiskModelUnique=$false})) 'Identical disk models cannot use ambiguous content-only mapping'
Assert ((@(Get-TaskManagerGpuIndices @('GPU 1','GPU 0 Intel','GPU 1 NVIDIA','GPU 99','CPU')) -join ',') -eq '0,1') 'GPU navigation indices are discovered and deduplicated without using CIM adapter order'
$volumeState.Id=$null
Assert-Throws {Resolve-ReportPath $unitReports 'removed.txt'} 'Unavailable output identity never silently redirects report writes'
$volumeState.Id='fixture-volume-A'
$declined=New-TestInspection12 ('declined-'+[guid]::NewGuid().ToString('N').Substring(0,6));$declined.SchemaVersion=5
Add-PendingVisualEvidence $declined WindowsVersion $png $provenance
Resolve-PendingVisualEvidence $declined $unitReports $stage $false
Assert (@(Get-PendingVisualEvidence $declined.InspectionId).Count -eq 0 -and ($declined.Screenshots.Entries | Where-Object {$_.Category -eq 'WindowsVersion'}).Captures.Count -eq 0) 'Declining private original retention creates no accepted image or phantom capture'
$packageRoot=Join-Path $unitRoot 'Package Fixture';$null=New-Item -ItemType Directory -Path $packageRoot
$payload=Join-Path $packageRoot 'runtime.txt';[IO.File]::WriteAllText($payload,'unit runtime')
$package=[pscustomobject]@{Version='unit';Algorithm='SHA-256';Files=@([pscustomobject]@{File='runtime.txt';Length=(Get-Item $payload).Length;SHA256=(Get-ReportHash $payload).Hash})}
$package | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $packageRoot 'Package Manifest.json') -Encoding UTF8
Assert ((Assert-PortablePackageIntegrity $packageRoot) -eq 'unit') 'Local package manifest validates exact runtime file hashes'
[IO.File]::WriteAllText($payload,'changed unit runtime')
Assert-Throws {Assert-PortablePackageIntegrity $packageRoot} 'Altered packaged runtime blocks launch before collection'
$package.Files[0].File='../escape.txt';$package | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $packageRoot 'Package Manifest.json') -Encoding UTF8
Assert-Throws {Assert-PortablePackageIntegrity $packageRoot} 'Package manifest path traversal is rejected'
$blockedRoot=Join-Path $unitRoot 'Blocked output';$null=New-Item -ItemType Directory -Path $blockedRoot;$blocked=Join-Path $blockedRoot 'LAPTOP REPORTS';[IO.File]::WriteAllText($blocked,'unit existing file')
Assert-Throws {Initialize-Reports $blockedRoot} 'Unavailable/conflicting output location fails rather than redirecting evidence'
Assert ([IO.File]::ReadAllText($blocked) -eq 'unit existing file') 'Output preflight failure preserves existing content'
$nativeVolume=Get-PortableVolumeIdentity ([IO.Path]::GetPathRoot($unitRoot))
Assert ($nativeVolume -match 'Volume\{') 'Native volume identity API resolves the authorized local fixture volume without a hardware scan'
$contextFixture=[pscustomobject]@{Raw=@{RemoteManagement=@{Indicators=(Get-RegistrationIndicators 'WorkplaceJoined : YES');Privilege=@{Level='Administrator'}}};ReviewFields=@()}
Add-RegistrationReviewFields $contextFixture
Assert (($contextFixture.ReviewFields | Where-Object {$_.Key -eq 'RegistrationNormalUserState'}).Value -match 'NOT QUERIED') 'Elevated WorkplaceJoined is never presented as an independently queried normal-user result'
