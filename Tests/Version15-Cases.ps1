# Isolated fixtures only. PNG round trips validate persistence, never actual utility capture.
$v15=New-TestInspection12 ('v15-'+[guid]::NewGuid().ToString('N').Substring(0,6));$v15.SchemaVersion=6;$v15.Screenshots=New-Phase12Manifest -Version15
$v15.EffectiveSpecifications.Manufacturer='UNIT';$v15.EffectiveSpecifications.Model='F';$v15.EffectiveSpecifications.Serial='UNIT';$v15.EffectiveSpecifications.Processor='CPU';$v15.EffectiveSpecifications.RAM='8GB';$v15.EffectiveSpecifications.InternalDisks=@()
$v15Stage='INCOMPLETE-'+$v15.InspectionId;$null=New-Item -ItemType Directory -Path (Resolve-ReportPath $unitReports $v15Stage)
$b15=New-Object Drawing.Bitmap 160,120;$b15.SetPixel(12,12,[Drawing.Color]::Red);$stream15=New-Object IO.MemoryStream
try{$b15.Save($stream15,[Drawing.Imaging.ImageFormat]::Png);$png15=[Convert]::ToBase64String($stream15.ToArray())}finally{$stream15.Dispose()}
$p15=[pscustomobject]@{CaptureMethod='UNIT fixture only';PageVerified=$true;CapturedAt='2026-01-01T00:00:00Z';RegionReviewRequired=$false}
Add-PendingVisualEvidence $v15 CPU $png15 $p15
Add-PendingVisualEvidence $v15 WindowsVersion $png15 ($p15 | Select-Object *)
$items15=@(Get-RetentionItems15 $v15)
Assert (($items15 | Where-Object {$_.Category -eq 'CPU'}).Retain) 'v1.5 hardware defaults to retention independent of private-original checkbox'
Assert (!($items15 | Where-Object {$_.Category -eq 'WindowsVersion'}).Retain) 'v1.5 registered-user screenshot defaults to explicit sensitive exclusion'
Assert (($items15 | Where-Object {$_.Category -eq 'WindowsVersion'}).ExclusionReason) 'v1.5 sensitive exclusion has a visible reason'
$plan15=Get-SavePlan15 $v15
Assert ($plan15.HardwareRetained -eq 1 -and $plan15.Excluded -eq 1 -and $plan15.SensitiveRetained -eq 0) 'v1.5 final save preview separates hardware, sensitive, excluded counts'
Assert (@(Get-MissingEvidenceTasks15 $v15 | Where-Object {$_.Category -eq 'DeviceManager'}).Count -eq 0) 'v1.5 unselected optional Device Manager creates no retry work'
Assert-Throws {Resolve-Retention15 $v15 $unitReports $v15Stage} 'v1.5 save blocked until full retention plan reviewed'
$v15 | Add-Member RetentionPlanReviewed $true -Force
Assert-Throws {Resolve-Retention15 $v15 $unitReports $v15Stage} 'v1.5 hardware image must be presented before retention'
foreach($item in $items15){$item | Add-Member Presented $true -Force}
Resolve-PendingVisualEvidence $v15 $unitReports $v15Stage $false
$saved15=($v15.Screenshots.Entries | Where-Object {$_.Category -eq 'CPU'}).Captures[0]
Assert ($saved15.PrivacyReviewed -and $saved15.Retain -and $saved15.DashboardPresented) 'v1.5 final reviewed hardware survives an unchecked full-private-text checkbox'
Assert (($v15.Screenshots.Entries | Where-Object {$_.Category -eq 'WindowsVersion'}).Captures.Count -eq 0 -and $v15.Screenshots.ExcludedCaptures.Count -eq 1) 'v1.5 sensitive original excluded separately with preserved exclusion metadata'
$savedFacts15=Get-FinalizedPngFacts (Resolve-ReportPath $unitReports ($v15Stage+'/'+$saved15.File))
Assert ($savedFacts15.SHA256 -eq $saved15.SHA256) 'v1.5 retained fixture PNG independently decoded and hashed'
Approve-InspectionEvidence $v15 $true
Assert-ScreenshotManifest $unitReports $v15Stage $v15.Screenshots
Assert ($v15.Screenshots.FinalReviewApproved) 'v1.5 eleven-category manifest validates after one final approval'
$out15=Write-Inspection $unitRoot $v15 (Resolve-ReportPath $unitReports $v15Stage)
Assert-ReportIntegrity13 $out15
Assert (Test-Path -LiteralPath (Join-Path $out15 $saved15.File)) 'v1.5 transactional completed report contains retained hardware PNG'
Assert (!(Test-Path -LiteralPath (Join-Path $out15 'Screenshots/06_Windows_Version.png'))) 'v1.5 excluded private PNG absent from completed report'
$same15=Write-Inspection $unitRoot $v15 (Resolve-ReportPath $unitReports $v15Stage)
Assert ($out15 -eq $same15) 'v1.5 repeated save returns verified existing report without duplicate'
Assert-Throws {Export-ReviewedImages15 $v15 $out15 $unitReports @($saved15.File) $false} 'v1.5 image export requires separate explicit approval'
$export15=Export-ReviewedImages15 $v15 $out15 $unitReports @($saved15.File) $true
Assert ((Get-FinalizedPngFacts (Join-Path $export15 ([IO.Path]::GetFileName($saved15.File)))).SHA256 -eq $saved15.SHA256) 'v1.5 reviewed hardware export copies unchanged verified PNG'
$originalPixel15=$b15.GetPixel(12,12).ToArgb();$redacted15=New-RedactedPng15 $b15 @([pscustomobject]@{X=10;Y=10;Width=10;Height=10});$masked15=Convert-PendingEvidenceImage $redacted15
try{Assert ($masked15.GetPixel(12,12).ToArgb() -eq [Drawing.Color]::Black.ToArgb() -and $b15.GetPixel(12,12).ToArgb() -eq $originalPixel15) 'v1.5 redaction masks only derivative and preserves original pixels'}finally{$masked15.Dispose();$b15.Dispose()}
$inventory15=New-TestInspection12 'inventory15';$inventory15.SchemaVersion=6
$inventory15.Raw.Graphics=@{Adapters=@(@{Name='Intel Unit GPU';PNPDeviceID='PCI\VEN_A'},@{Name='NVIDIA Unit GPU';PNPDeviceID='PCI\VEN_B'},@{Name='AMD Unit GPU';PNPDeviceID='PCI\VEN_C'},@{Name='Virtual display';PNPDeviceID='ROOT\UNIT'})}
$inventory15.EffectiveSpecifications.InternalDisks=@(@{Number=0;Model='SSD A';CapacityBytes=500e9;Classification='Internal'},@{Number=1;Model='SSD B';CapacityBytes=1e12;Classification='Internal'},@{Number=2;Model='Inspection media';CapacityBytes=64e9;Classification='External'})
Initialize-DeviceEvidence15 $inventory15
Assert (@($inventory15.DeviceEvidence | Where-Object {$_.Category -eq 'GPU'}).Count -eq 3 -and $inventory15.Raw.Graphics.Adapters.Count -eq 4) 'v1.5 physical GPU count excludes virtual adapter while preserving raw diagnostics'
Assert (@($inventory15.DeviceEvidence | Where-Object {$_.Category -eq 'Storage'}).Count -eq 2) 'v1.5 every internal disk targeted; external inspection media excluded'
Match-GpuEntries15 $inventory15.DeviceEvidence @(@{Kind='GPU';Index=2;Text='GPU 2 Intel Unit GPU'},@{Kind='GPU';Index=0;Text='GPU 0 NVIDIA Unit GPU'},@{Kind='GPU';Index=5;Text='GPU 5 AMD Unit GPU'})
Assert (($inventory15.DeviceEvidence | Where-Object {$_.Name -eq 'Intel Unit GPU'}).TaskManagerIndex -eq 2) 'v1.5 GPU matching uses model/index rather than API enumeration order'
$gpu15=$inventory15.DeviceEvidence | Where-Object {$_.Name -eq 'Intel Unit GPU'}
$inventory15 | Add-Member RequestedDevice $gpu15 -Force;$context15=New-EvidenceContext $inventory15
Assert ($context15.GPUIndex -eq 2 -and $context15.DeviceId -eq $gpu15.DeviceId -and $context15.GPUNames.Count -eq 1) 'v1.5 exact GPU target propagated to worker context'
Assert (!(Test-Phase12Readiness GPU ([pscustomobject]@{Text='Intel Unit GPU';SelectedNames=@('GPU 2');ContentText='NVIDIA Unit GPU'}) $context15)) 'v1.5 sidebar GPU name cannot prove intended content page'
Assert (Test-Phase12Readiness GPU ([pscustomobject]@{SelectedNames=@('GPU 2');ContentText='Intel Unit GPU'}) $context15) 'v1.5 selected GPU index and intended content model required together'
$pendingGpu15=$p15 | Select-Object *;$pendingGpu15 | Add-Member DeviceId $gpu15.DeviceId
Add-PendingVisualEvidence $inventory15 GPU $png15 $pendingGpu15
Assert (@(Get-MissingEvidenceTasks15 $inventory15 | Where-Object {$_.Category -eq 'GPU'}).Count -eq 2) 'v1.5 missing GPU retry preserves successful device and targets only remaining two'
$inventory15 | Add-Member RequestedDevice ($inventory15.DeviceEvidence | Where-Object {$_.Name -eq 'SSD B'}) -Force;$diskContext15=New-EvidenceContext $inventory15
Assert ($diskContext15.WindowsDiskNumber -eq 1 -and $diskContext15.DiskModel -eq 'SSD B') 'v1.5 additional internal disk receives its own number/model context'
Assert (!(Test-Phase12Readiness Storage ([pscustomobject]@{SelectedNames=@('Disk 1');ContentText='SSD A'}) $diskContext15)) 'v1.5 wrong disk model cannot satisfy another disk target'
$duplicate15=@([pscustomobject]@{Category='GPU';Name='Same model';TaskManagerIndex=$null;MatchStatus='';FailureReason=''},[pscustomobject]@{Category='GPU';Name='Same model';TaskManagerIndex=$null;MatchStatus='';FailureReason=''})
Match-GpuEntries15 $duplicate15 @(@{Kind='GPU';Index=0;Text='GPU 0 Same model'},@{Kind='GPU';Index=1;Text='GPU 1 Same model'})
Assert (@($duplicate15 | Where-Object {$null -ne $_.TaskManagerIndex}).Count -eq 0) 'v1.5 identical GPU models remain ambiguous rather than guessed'
$inventory15 | Add-Member DeviceManagerSections @('Disk drives','Batteries') -Force
Assert (@(Get-MissingEvidenceTasks15 $inventory15 | Where-Object {$_.Category -eq 'DeviceManager'}).Count -eq 2) 'v1.5 optional diagnostics target only selected Device Manager sections'
Assert ((Get-DeviceManagerSections15).Count -eq 11) 'v1.5 Device Manager diagnostic allowlist covers eleven sections'
$native15=[pscustomobject]@{Source='Verified native report window';WindowProvenance=@{Category='Battery';PageVerified=$true;NativeContentVerified=$true;NativeReportSHA256=('A'*64);NativeReportFile='Battery Report.html';Page=1;PageCount=2}}
Assert ((Get-VisualEvidenceKind $native15 Battery) -eq 'NativeBattery') 'v1.5 actual native HTML evidence classified independently from collector projection'
$console15=[pscustomobject]@{Source='Verified PowerShell console';WindowProvenance=@{Category='RemoteManagement';PageVerified=$true;ConsoleVerified=$true;Command='dsregcmd /status';ProcessId=123;ProcessCreated=1234;Privilege=@{Level='Administrator'};Page=1;PageCount=2}}
Assert ((Get-VisualEvidenceKind $console15 RemoteManagement) -eq 'WindowsConsole') 'v1.5 genuine console provenance distinguished from generated output'
$console15.WindowProvenance.ConsoleVerified=$false
Assert ((Get-VisualEvidenceKind $console15 RemoteManagement) -eq 'Unknown') 'v1.5 unverified console cannot be relabeled genuine'
Initialize-FriendlyFields15 $inventory15
$ebay15=New-EbaySummary13 $inventory15
Assert ($ebay15 -notmatch 'PCI\\|ACPI\\|Firmware slot data|GPU driver' -and $inventory15.Raw.Graphics.Adapters[0].PNPDeviceID) 'v1.5 concise public whitelist excludes raw identifiers without losing private diagnostics'
Clear-PendingVisualEvidence $inventory15.InspectionId
$tiles15=@(Get-BatteryTiles15 800 400 1000 600 100)
Assert ($tiles15.Count -eq 1 -and $tiles15[0].Y -eq 100) 'v1.5 fitting native battery section needs only one viewport'
$tiles15=@(Get-BatteryTiles15 2100 1300 1000 600 150)
Assert (($tiles15 | Measure-Object X -Maximum).Maximum+1000 -ge 2100 -and ($tiles15 | Measure-Object Y -Maximum).Maximum+600 -ge 1450) 'v1.5 multi-battery table tiling covers all horizontal and vertical content'
Assert-Throws {Get-BatteryTiles15 100000 100000 100 100} 'v1.5 oversized native section fails within explicit viewport budget'
$pipe15=New-EvidencePipe15 ('LaptopEvidence-'+[guid]::NewGuid().ToString('N'))
try{Assert ($pipe15 -is [IO.Pipes.NamedPipeServerStream]) 'v1.5 private current-user pipe constructor compatible with runtime'}finally{$pipe15.Dispose()}
$frame15=New-Object IO.MemoryStream
try{Write-EvidencePipeFrame15 $frame15 @{Nonce='unit';Text='fixture only';Page=1};$frame15.Position=0;$decoded15=Read-EvidencePipeFrame15 $frame15;Assert ($decoded15.Text -eq 'fixture only' -and $decoded15.Page -eq 1) 'v1.5 bounded UTF-8 command-evidence IPC frame round trip'}finally{$frame15.Dispose()}
$truncated15=New-Object IO.MemoryStream (,[byte[]](1,2))
try{Assert-Throws {Read-EvidencePipeFrame15 $truncated15} 'v1.5 truncated private IPC fails rather than accepting incomplete output'}finally{$truncated15.Dispose()}
$batteryRecord15=New-TestInspection12 'battery-coverage15';$batteryRecord15.SchemaVersion=6;$batteryRecord15.Screenshots=New-Phase12Manifest -Version15
$batteryPage15=[pscustomobject]@{Source='Verified native report window';Category='Battery';NativeContentVerified=$true;Page=1;PageCount=2}
Add-PendingVisualEvidence $batteryRecord15 Battery $png15 $batteryPage15
Assert (@(Get-MissingEvidenceTasks15 $batteryRecord15 | Where-Object {$_.Category -eq 'Battery'}).Count -eq 1) 'v1.5 one of two native battery pages remains incomplete'
$batteryPage15b=$batteryPage15 | Select-Object *;$batteryPage15b.Page=2;Add-PendingVisualEvidence $batteryRecord15 Battery $png15 $batteryPage15b
Assert (@(Get-MissingEvidenceTasks15 $batteryRecord15 | Where-Object {$_.Category -eq 'Battery'}).Count -eq 0) 'v1.5 all expected native battery pages satisfy captured coverage'
Clear-PendingVisualEvidence $batteryRecord15.InspectionId
$saved15.PrivacyClass='Sensitive'
Assert-Throws {Export-ReviewedImages15 $v15 $out15 $unitReports @($saved15.File) $true} 'v1.5 sensitive original cannot enter image export despite an export checkbox'
$saved15.PrivacyClass='Hardware'
Assert-ReportIntegrity13 $out15
Assert ($true) 'v1.5 optional image exports preserve completed report integrity'
$pnp15=New-TestInspection12 'pnp-gpu15';$pnp15.SchemaVersion=6
$pnp15.Raw.Graphics=@{Adapters=@();PnpAdapters=@(@{Name='Driverless physical GPU';PNPDeviceID='PCI\UNIT_DRIVERLESS';Present=$true;ConfigManagerErrorCode=28},@{Name='VMware SVGA';PNPDeviceID='PCI\UNIT_VIRTUAL';Present=$true},@{Name='Old disconnected GPU';PNPDeviceID='PCI\UNIT_OLD';Present=$false})}
$pnp15.EffectiveSpecifications.InternalDisks=@();Initialize-DeviceEvidence15 $pnp15
Assert ($pnp15.DeviceEvidence.Count -eq 1 -and $pnp15.DeviceEvidence[0].Name -eq 'Driverless physical GPU') 'v1.5 present driverless PCI GPU remains a missing-evidence target while virtual and disconnected devices are excluded'
$pnp15.DeviceEvidence=@([pscustomobject]@{Category='GPU';DeviceId='gpu-a';Name='Same GPU';TaskManagerIndex=0;MatchStatus='Unmatched'},[pscustomobject]@{Category='GPU';DeviceId='gpu-b';Name='Same GPU';TaskManagerIndex=0;MatchStatus='Unmatched'})
Assert-Throws {Invoke-DeviceCapture15 $pnp15 GPU 'gpu-a' $unitReports $v15Stage Automatic} 'v1.5 identical models cannot pass automatic capture using another adapter sidebar/index'
Assert ($null -eq $pnp15.DeviceEvidence[0].TaskManagerIndex) 'v1.5 ambiguous automatic association is cleared before assisted mapping'
Assert (!(Test-DeviceModelText15 'NVIDIA GeForce GTX 1050 Ti' 'NVIDIA GeForce GTX 1050')) 'v1.5 model-prefix similarity cannot substitute another GPU variant'
Assert (Test-DeviceModelText15 'Intel UHD Graphics 620' 'Intel(R) UHD Graphics 620') 'v1.5 actual model matching tolerates trademark decoration while requiring the whole model'
