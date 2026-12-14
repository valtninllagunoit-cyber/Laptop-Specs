# Runs in Run-Tests scope. Mock transformations and project-local filesystem only.
function Assert-Throws([scriptblock]$Action,$Name) { $threw=$false;try {& $Action | Out-Null} catch {$threw=$true};Assert $threw $Name }
$fromInternal=Convert-Hardware $raw '0'
Assert ($fromInternal.InternalDisks.Count -eq 2) 'Internal Windows application disk is retained'
$fromUSB=Convert-Hardware $raw '2'
Assert ($fromUSB.ExternalDisks.Number -contains 2 -and $fromUSB.InternalDisks.Count -eq 2) 'USB application disk excluded by metadata, not its application role'
Assert ($spec.WindowsSystemDisk.Count -eq 1 -and $spec.WindowsSystemDisk[0].Number -eq 0) 'Windows volume mapped to physical disk'
$storage=@{Disks=@(@{Number=0;Size=64e9;BusType='MMC';FriendlyName='Fictional eMMC'});WindowsDrive='C:';Partitions=@(@{DiskNumber=0;DriveLetter='C'});PnpConnections=@(@{DiskNumber=0;Ancestors='ACPI\MMC';Status='Complete'})}
$emmc=@(Get-StorageInventory $storage)
Assert ($emmc[0].Classification -eq 'Internal' -and $emmc[0].StorageType -eq 'eMMC') 'Internal eMMC supported'
$unknown=@(Get-StorageInventory @{Disks=@(@{Number=4;BusType='NVMe';Size=512e9})})
Assert ($unknown[0].Classification -eq 'Requires Verification' -and $unknown[0].StorageType -eq 'Requires Verification') 'Bare NVMe metadata does not prove internal SSD'
$sataUnknown=@(Get-StorageInventory @{Disks=@(@{Number=4;BusType='SATA';Size=512e9})})
Assert ($sataUnknown[0].Classification -eq 'Requires Verification') 'Bare SATA metadata is ambiguous'
Assert ($spec.ExternalDisks.Number -contains 3) 'External NVMe enclosure detected from PnP ancestry'
$sataUSB=@(Get-StorageInventory @{Disks=@(@{Number=4;BusType='SATA';Size=512e9});WmiDisks=@(@{Index=4;PNPDeviceID='USBSTOR\Mock'})})
Assert ($sataUSB[0].Classification -eq 'External') 'External SATA enclosure detected from USB PnP identity'
$withMedia=@{Disks=@(@{Number=0;BusType='SATA';Size=1e12;SerialNumber='unique';FriendlyName='Mock HDD'});PhysicalDisks=@(@{DeviceId=99;SerialNumber='unique';MediaType='HDD';HealthStatus='Healthy'});Partitions=@(@{DiskNumber=0;DriveLetter='C'});WindowsDrive='C:';PnpConnections=@(@{DiskNumber=0;Ancestors='PCI\SATA';Status='Complete'})}
$hdd=@(Get-StorageInventory $withMedia)
Assert ($hdd[0].StorageType -eq 'HDD' -and $hdd[0].CapacityGB -eq 1000 -and $hdd[0].CapacityGiB -lt 1000) 'HDD matched by serial, decimal and binary capacity preserved'
$withMedia.PhysicalDisks[0].MediaType='SSD'
Assert ((@(Get-StorageInventory $withMedia))[0].StorageType -eq 'SSD') 'SATA SSD identified through physical-disk media metadata'
$withMedia.PhysicalDisks+=@{SerialNumber='unique';MediaType='HDD'}
Assert ((@(Get-StorageInventory $withMedia))[0].StorageType -eq 'Requires Verification') 'Ambiguous physical-disk matches do not invent media type'
foreach ($bad in @('NaN','Infinity','-Infinity',0,-1,'invalid',4294967295)) {
    Assert ($null -eq (Get-BatteryHealth $bad 50000) -and $null -eq (Get-BatteryHealth 60000 $bad)) "Reject invalid battery capacities: $bad"
}
Assert ((Get-BatteryHealth 100 110) -eq 110) 'Above-design battery values retained without grading'
$html='<html><head><title>Battery report</title></head><body>Battery</body></html>'
$xml='<BatteryReport xmlns="urn:mock"><Batteries><Battery><Id>A</Id><Manufacturer>Mock</Manufacturer><DesignCapacity>60000</DesignCapacity><FullChargeCapacity>51000</FullChargeCapacity><CycleCount>42</CycleCount></Battery><Battery><Id>B</Id><DesignCapacity>40000</DesignCapacity><FullChargeCapacity>20000</FullChargeCapacity></Battery></Batteries></BatteryReport>'
$battery=Read-BatteryArtifacts $html $xml 0 0
Assert ($battery.Status -eq 'Complete' -and $battery.Batteries.Count -eq 2 -and $battery.Batteries[0].HealthPercent -eq 85 -and $battery.Batteries[1].HealthPercent -eq 50) 'Namespaced native battery XML and multiple batteries'
Assert ($battery.Batteries[1].CycleCount -eq 'Not Available') 'Missing cycle count explicit'
$noBattery=Read-BatteryArtifacts $html '<BatteryReport><Batteries /></BatteryReport>' 0 0
Assert ($noBattery.BatteryStatus -like 'Not Detected*' -and $noBattery.Batteries.Count -eq 0) 'No installed batteries produces no fictional entries'
Assert ((Read-BatteryArtifacts $html $xml 5 0).Status -eq 'Partial') 'HTML native command failure is visible despite usable XML'
Assert ((Read-BatteryArtifacts $html $xml 0 5).Status -eq 'Unavailable') 'XML command failure cannot supply health'
Assert ((Read-BatteryArtifacts '' '' 0 0).Status -eq 'Unavailable') 'Missing native files rejected despite zero exit codes'
Assert ((Read-BatteryArtifacts $html '<invalid>' 0 0).Status -eq 'Unavailable') 'Malformed native XML rejected'
Assert ((Read-BatteryArtifacts $html '<Other />' 0 0).Status -eq 'Unavailable') 'Unexpected battery XML schema rejected'
Assert ((Read-BatteryArtifacts $html '<!DOCTYPE x [<!ENTITY x SYSTEM "file:///forbidden">]><BatteryReport><Batteries /></BatteryReport>' 0 0).Status -eq 'Unavailable') 'Battery XML DTD blocked without reading external entities'
$missing=Read-BatteryArtifacts $html '<BatteryReport><Batteries><Battery><Id>A</Id></Battery></Batteries></BatteryReport>' 0 0
Assert ($missing.Status -eq 'Partial' -and $null -eq $missing.Batteries[0].HealthPercent) 'Missing capacity stays unavailable with visible issue'
$partialRaw=@{Identity=@{System=@{TotalPhysicalMemory=16GB}};Memory=@{Modules=@(@{Capacity=8GB;SMBIOSMemoryType=999});InstalledBytes=16GB;UsableBytes=15GB}}
$ramResult=Convert-Hardware $partialRaw ''
Assert ($ramResult.RAM -eq '16GB RAM' -and $ramResult.ModuleReportedRAMBytes -eq 8GB -and $ramResult.RAMDiscrepancy -like 'Requires*') 'Partial module enumeration preserves installed capacity and discrepancy'
Assert ($ramResult.UsableRAMBytes -eq 15GB -and $ramResult.SystemReportedRAMBytes -eq 16GB) 'Installed, usable and system-reported memory distinguished'
$partialRaw.Memory.Remove('InstalledBytes');$ramResult=Convert-Hardware $partialRaw ''
Assert ($ramResult.RAM -eq 'RAM Requires Verification' -and $null -eq $ramResult.InstalledRAMBytes) 'Partial modules without installed API do not silently undercount'
Assert ((Get-RamType 999) -eq 'Not Available' -and $ramResult.RAMUpgradeability -like '*VERIFICATION*') 'Unknown technology never inferred from speed or form factor'
$partial=Invoke-CollectionTask 'Mock partial' { @{Good=Read-Observation 'Good' { 'observed' };Bad=Read-Observation 'Denied' {throw 'Access denied mock'}} } @() 10
Assert ($partial.Status -eq 'Partial' -and $partial.Data.Good -eq 'observed' -and $partial.Error -like '*Access denied mock*') 'Partial query keeps good data and records unavailable reason'
$good=Invoke-CollectionTask 'Mock success' { @{Value=Read-Observation 'Value' {'observed'}} } @() 10
Assert ($good.Status -eq 'Complete' -and $good.Data.Value -eq 'observed') 'Successful job and wrapper serialization'
foreach ($code in 0..6) {Assert ((Get-ActivationSummary @(@{LicenseStatus=$code})) -notin @('Unknown','Not Available')) "Readable activation status $code"}
Assert ((Get-ActivationSummary @()) -eq 'Not Available') 'Missing activation does not claim licensed'
Assert ((Get-ActivationSummary @(@{LicenseStatus=1},@{LicenseStatus=5})) -like 'Requires Verification*') 'Mixed activation statuses require verification'
Assert ((Get-ActivationSummary @(@{LicenseStatus=99})) -eq 'Unknown') 'Unknown activation status preserved conservatively'
$text=Get-Content -Raw -LiteralPath (Join-Path $out 'Laptop Specifications.txt')
Assert ($text -match 'COLLECTION STATUS' -and $text -match 'Mock driver unavailable' -and $text -match 'Partial') 'Readable report includes collection reasons'
foreach ($path in @('..\escape','C:\escape','safe\..\escape','safe:stream','\rooted')) {Assert-Throws {Resolve-ReportPath $reports $path} "Reject unsafe output path $path"}
Assert-Throws {Write-Inspection $sampleRoot $record $sampleRoot} 'Staging outside configured reports rejected'
$localTarget=Join-Path $reports 'LocalTarget';$null=New-Item -ItemType Directory -Path $localTarget
$link=Join-Path $reports 'JunctionTest';$null=New-Item -ItemType Junction -Path $link -Target $localTarget -ErrorAction Stop
Assert-Throws {Resolve-ReportPath $reports 'JunctionTest\should-not-exist.txt'} 'Existing junction rejected'
Assert (!(Test-Path -LiteralPath (Join-Path $localTarget 'should-not-exist.txt'))) 'No write follows junction'
$savedSpaceCheck=(Get-Item Function:Assert-ReportSpace).ScriptBlock
try {
    function Assert-ReportSpace {throw 'Mock insufficient storage'}
    Assert-Throws {Write-ReportText $reports 'space-test.txt' 'mock'} 'Insufficient storage prevents write'
    Assert (!(Test-Path -LiteralPath (Join-Path $reports 'space-test.txt'))) 'Insufficient storage leaves no completed artifact'
} finally {Set-Item Function:Assert-ReportSpace $savedSpaceCheck}
$null=Write-ReportText $reports 'immutable.txt' 'original'
Assert-Throws {Write-ReportText $reports 'immutable.txt' 'replacement'} 'Existing artifact never overwritten'
Assert ((Get-Content -Raw -LiteralPath (Join-Path $reports 'immutable.txt')) -eq 'original') 'Original contents survive failed replacement'
Assert (@(Get-ChildItem -LiteralPath $reports -Filter 'immutable.txt.pending-*').Count -gt 0) 'Interrupted finalization retains pending diagnostic file'
$checkpoint='INCOMPLETE-recovery';$null=New-Item -ItemType Directory -Path (Join-Path $reports $checkpoint)
Save-Checkpoint $reports $checkpoint @{State='Incomplete';Raw=@{CPU='mock observation'}}
Assert (@(Get-ChildItem -LiteralPath (Join-Path $reports ($checkpoint+'\Raw Data')) -Filter 'Checkpoint-*.json').Count -eq 1) 'Raw observations checkpointed before approval'
$failRecord=$record | ConvertTo-Json -Depth 40 | ConvertFrom-Json
$failRecord.InspectionId='invalid/identifier'
Assert-Throws {Write-Inspection $sampleRoot $failRecord (Join-Path $reports $checkpoint)} 'Failed finalization remains incomplete'
Assert (Test-Path -LiteralPath (Join-Path $reports ($checkpoint+'\Raw Data'))) 'Failure preserves prior checkpoints'
$long=[pscustomobject]@{Manufacturer=('Brand'*20);Model=('Model'*30);Processor='Intel Core i5-1235U';RAM='16GB RAM';Storage='512GB SSD';Serial='123456'}
$short=Get-FolderName $long 'id' 90
Assert ($short.Length -le 90 -and $short -match '16GB RAM' -and $short -match '512GB SSD' -and $short -match 'SN 123456$' -and $short -match 'i5-1235U') 'Long names retain CPU RAM storage serial fields'
Assert ($out2.Length -le 210 -and $out2.EndsWith('sample')) 'Collision suffix included in final path budget'
Assert-Throws {Get-FolderName $long 'id' 20} 'Insufficient naming budget rejected clearly'
$thirdStage=Join-Path $reports 'INCOMPLETE-sample3';$null=New-Item -ItemType Directory -Path $thirdStage
Assert-Throws {Write-Inspection $sampleRoot $record $thirdStage} 'Third collision refuses overwrite rather than replace either report'
Assert ((Get-Content -Raw -LiteralPath (Join-Path $out 'Raw Data\Inspection.json') | ConvertFrom-Json).InspectionId -eq 'sample') 'Completed inspection remains intact after collision'
$storage.PnpConnections=@()
$winAmbiguous=@(Get-StorageInventory $storage)
Assert ($winAmbiguous[0].WindowsSystemDisk -and $winAmbiguous[0].Classification -eq 'Requires Verification') 'Windows disk identification does not erase missing connection evidence'
$savedCommand=(Get-Item Function:Invoke-BatteryCommand).ScriptBlock
try {
    $fixtureStage='INCOMPLETE-native-fixture';$null=New-Item -ItemType Directory -Path (Join-Path $reports ($fixtureStage+'\Raw Data')) -Force
    $fixtureContext=@{Reports=$reports;StageRelative=$fixtureStage}
    $fixtureXmlContent=$xml; $fixtureHtmlContent=$html
    function Invoke-BatteryCommand($Output,$AsXml) {
        $relative=$Output.Substring($reports.Length+1)
        $content=if ($AsXml) {$fixtureXmlContent} else {$fixtureHtmlContent}
        $null=Write-ReportText $reports $relative $content
        return 0
    }
    $nativeFixture=Invoke-NativeBatteryReport $fixtureContext
    Assert ($nativeFixture.Status -eq 'Complete' -and $nativeFixture.Batteries.Count -eq 2) 'Battery command orchestration validates local fixture artifacts (no powercfg invoked)'
    Assert-Throws {Invoke-NativeBatteryReport $fixtureContext} 'Native battery collection refuses existing outputs'
    $fixtureContext.StageRelative='INCOMPLETE-native-missing';$null=New-Item -ItemType Directory -Path (Join-Path $reports ($fixtureContext.StageRelative+'\Raw Data')) -Force
    function Invoke-BatteryCommand {return 0}
    Assert ((Invoke-NativeBatteryReport $fixtureContext).Status -eq 'Unavailable') 'Native zero-exit commands with no files cannot succeed'
    function Invoke-BatteryCommand {return 17}
    Assert ((Invoke-NativeBatteryReport $fixtureContext).Issues -join ';' -match 'exit 17') 'Native command exit failures appear in diagnostics'
} finally {Set-Item Function:Invoke-BatteryCommand $savedCommand}
# Simulate a non-writable destination by denying sharing on an existing output file.
$locked=Join-Path $reports 'locked.txt'; [IO.File]::WriteAllText($locked,'locked original')
$handle=[IO.File]::Open($locked,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
try {Assert-Throws {Write-ReportText $reports 'locked.txt' 'new'} 'Locked destination fails without reporting success'} finally {$handle.Dispose()}
Assert ((Get-Content -Raw -LiteralPath $locked) -eq 'locked original') 'Locked-output failure preserves original data'
$emptyResult=Invoke-CollectionTask 'Missing field' {@{Value=Read-Observation 'Missing field' {$null}}} @() 10
Assert ($emptyResult.Status -eq 'Partial' -and $emptyResult.Error -like '*Not Available or Not Detected*') 'Empty field results have an explicit missing-information reason'
$sourceStart=Get-Content -Raw -LiteralPath (Join-Path $app 'App\Start-Inspection.ps1')
Assert ($sourceStart -match 'Save-Checkpoint' -and $sourceStart.IndexOf('Save-Checkpoint') -lt $sourceStart.IndexOf('Show-InspectionDashboard')) 'Application saves observations before requesting unified approval'
Assert ($sourceStart -match 'ListIncomplete' -and $sourceStart -match 'INCOMPLETE-') 'Incomplete inspections have a review entry point'
$unicodeText="Technician: $([char]0x00e9)$([char]0x4e2d)"
$unicodePath=Write-ReportText $reports 'unicode.txt' $unicodeText
Assert ((Get-Content -Raw -LiteralPath $unicodePath) -eq $unicodeText) 'UTF-8 BOM preserves technician Unicode on PowerShell 5.1'
Assert-Throws {Write-Inspection $sampleRoot $record (Join-Path $reports 'x\..\INCOMPLETE-recovery')} 'Staging traversal rejected even when normalization would remain contained'
Assert-Throws {Resolve-ReportPath $link 'escaped.txt'} 'Junction used as configured reports anchor is rejected'
Assert ($null -eq (Get-BatteryHealth '1e-320' 100)) 'Arithmetic overflow cannot produce infinite battery health'
# Exercise actual Storage collection definition with mocked native providers, not real hardware.
function Read-Observation($Label,[scriptblock]$Query) {& $Query}
function Get-Disk { [pscustomobject]@{Number=0;FriendlyName='Fixture NVMe';Size=256e9;BusType='NVMe';SerialNumber='fixture'} }
function Get-PhysicalDisk {[pscustomobject]@{DeviceId=9;SerialNumber='fixture';MediaType='SSD';BusType='NVMe'}}
function Get-Partition {[pscustomobject]@{DiskNumber=0;DriveLetter='C';IsBoot=$true}}
function Get-CimInstance($ClassName,$Filter) {
    if ($ClassName -eq 'Win32_DiskDrive') {[pscustomobject]@{Index=0;PNPDeviceID='SCSI\Fixture';MediaType='Fixed hard disk media'}}
    elseif ($ClassName -eq 'Win32_LogicalDisk') {[pscustomobject]@{DeviceID='C:';Size=256e9;FreeSpace=128e9}}
    else {throw 'Unexpected mocked hardware provider'}
}
function Get-StorageAncestry164($DeviceId) { @($DeviceId,'PCI\Fixture','HTREE\ROOT\0') }
function Get-CimAssociatedInstance { [pscustomobject]@{DiskIndex=0;Index=0} }
$script:issues=New-Object 'System.Collections.Generic.List[string]'
$actualStorageDefinition=& (Get-CollectionDefinitions)['Storage']
Assert ($actualStorageDefinition.PnpConnections[0].Status -eq 'Complete' -and $actualStorageDefinition.PnpConnections[0].Ancestors -match 'PCI') 'Actual storage command definition retains bounded native PnP ancestry observations'
Assert ($actualStorageDefinition.Volumes[0].FreeSpace -eq 128e9 -and $actualStorageDefinition.PhysicalDisks[0].MediaType -eq 'SSD') 'Actual storage command definition retains volume and physical-media observations'
Assert ((@(Get-StorageInventory $actualStorageDefinition))[0].StorageType -eq 'SSD') 'Collected storage fixture interprets matched media type correctly'
