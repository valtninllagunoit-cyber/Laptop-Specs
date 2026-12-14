$ErrorActionPreference='Stop'
Write-Host "Runtime: $($PSVersionTable.PSVersion)"
$project=Split-Path $PSScriptRoot -Parent
$app=Join-Path $project 'Portable\LAPTOP SPEC'
Import-Module (Join-Path $app 'Scripts\InspectionRuntime.psm1') -Global -DisableNameChecking
. (Join-Path $app 'Scripts\Core.ps1')
. (Join-Path $app 'Scripts\Collect.ps1')
. (Join-Path $app 'Scripts\Battery.ps1')
$script:passed=0
function Assert($Condition,$Name) { if (!$Condition) { throw "FAILED: $Name" }; $script:passed++; Write-Host "PASS: $Name" }
$raw=@{Identity=@{System=@{Manufacturer='Fictional Dell';Model='Sample 7430';TotalPhysicalMemory=16GB};Bios=@{SerialNumber='SAMPLE:123456'}};Cpu=@{Processors=@(@{Name='Intel Core i5-1235U'})};Memory=@{Modules=@(@{Capacity=8GB;SMBIOSMemoryType=26},@{Capacity=8GB;SMBIOSMemoryType=26})};Storage=@{Disks=@(@{Number=0;Size=256e9;BusType='NVMe'},@{Number=1;Size=512e9;BusType='SATA'},@{Number=2;Size=64e9;BusType='USB'},@{Number=3;Size=128e9;BusType='NVMe'})}}
$raw.Storage.WindowsDrive='C:'
$raw.Memory.InstalledBytes=16GB
$raw.Storage.Partitions=@(@{DiskNumber=0;DriveLetter='C'})
$raw.Storage.WmiDisks=@(@{Index=0;PNPDeviceID='SCSI\Disk0';MediaType='Fixed hard disk media'},@{Index=1;PNPDeviceID='SCSI\Disk1';MediaType='Fixed hard disk media'},@{Index=3;PNPDeviceID='SCSI\Enclosure';MediaType='Fixed hard disk media'})
$raw.Storage.PnpConnections=@(@{DiskNumber=0;Ancestors='PCI\Controller';Status='Complete'},@{DiskNumber=1;Ancestors='PCI\Controller';Status='Complete'},@{DiskNumber=3;Ancestors='USB\Bridge';Status='Complete'})
$spec=Convert-Hardware $raw '3'
Assert ($spec.Manufacturer -eq 'Fictional Dell' -and $spec.Model -eq 'Sample 7430') 'Manufacturer/model parsing'
Assert ((Get-CpuLabel $spec.Processor) -eq 'i5-1235U') 'CPU identification'
Assert ($spec.RAM -eq '16GB RAM' -and $spec.MemoryModules.Count -eq 2) 'RAM total and multiple modules'
Assert ((Get-RamType 26) -eq 'DDR4' -and (Get-RamType 999) -eq 'Not Available' -and (Get-RamType 35) -eq 'LPDDR5') 'RAM types and unknown type'
Assert ($spec.InternalDisks.Count -eq 2 -and $spec.InternalDisks[0].CapacityGB -eq 256 -and $spec.ExternalDisks.Count -eq 2) 'Regression: multiple disks, decimal capacity, USB and enclosure exclusion'
Assert ((Get-BatteryHealth 60000 51000) -eq 85) 'Battery health'
Assert ($null -eq (Get-BatteryHealth $null 10) -and $null -eq (Get-BatteryHealth 0 10) -and $null -eq (Get-BatteryHealth 'bad' 10) -and $null -eq (Get-BatteryHealth 10 -1)) 'Missing and invalid battery capacity'
$name=Get-FolderName $spec 'testid'
Assert ($name -match 'SN 123456$' -and $name -notmatch '[<>:"/\\|?*]') 'Serial sanitization and folder naming'
$empty=Convert-Hardware @{} ''
Assert ($empty.Manufacturer -eq 'Not Available' -and $empty.RAM -eq 'RAM Unknown' -and (Get-FolderName $empty 'unique') -match 'ID unique') 'Missing hardware and unique ID fallback'
Assert ($empty.RAMUpgradeability -eq 'REQUIRES MANUFACTURER VERIFICATION') 'No invented soldered RAM claim'
$fail=Invoke-CollectionTask 'Failure' { throw 'Mock failure' } @() 5
Assert ($fail.Status -eq 'Unavailable' -and $fail.Error -match 'Mock failure') "Collection failure isolation (observed: $($fail.Error))"
$timeout=Invoke-CollectionTask 'Timeout' { Start-Sleep 10 } @() 1
Assert ($timeout.Status -eq 'Unavailable' -and $timeout.Error -match 'Timeout after') 'Collection timeout'
$sampleRoot=Join-Path $project ('Samples\Mock-run-'+[guid]::NewGuid().ToString('N').Substring(0,8))
$reports=Initialize-Reports $sampleRoot
$stage=Join-Path $reports 'INCOMPLETE-sample1'
New-Item -ItemType Directory -Force -Path $stage | Out-Null
$record=[pscustomobject]@{InspectionId='sample';InspectionDate='2026-01-01T00:00:00Z';DataOrigin='FICTIONAL MOCK DATA - NOT REAL HARDWARE';OriginalSpecifications=$spec;EffectiveSpecifications=$spec;Corrections=@();Batteries=@(@{HealthPercent=85});Raw=$raw;CollectionResults=@(@{Name='Mock GPU';Status='Partial';Error='Mock driver unavailable'})}
$out=Write-Inspection $sampleRoot $record $stage
Assert (Test-Path -LiteralPath (Join-Path $out 'Raw Data\Inspection.json')) 'Report directory and JSON creation'
$loaded=Get-Content -Raw -LiteralPath (Join-Path $out 'Raw Data\Inspection.json') | ConvertFrom-Json
Assert ($loaded.DataOrigin -like 'FICTIONAL*' -and $loaded.EffectiveSpecifications.RAM -eq '16GB RAM') 'JSON round trip and fictional labeling'
$stage2=Join-Path $reports 'INCOMPLETE-sample2'
New-Item -ItemType Directory -Path $stage2 | Out-Null
$out2=Write-Inspection $sampleRoot $record $stage2
Assert ($out2 -ne $out) 'Duplicate folder prevention'
$launcher=Get-Content -Raw -LiteralPath (Join-Path $app 'START_LAPTOP_TEST.bat')
Assert ($launcher.Contains('%~dp0') -and $launcher -notmatch '(?i)D:\\') 'Relative portable launcher'
$source=Get-Content -Raw -LiteralPath (Join-Path $app 'Scripts\Collect.ps1')
Assert ($source -notmatch 'Select-Object[^\r\n]*(PartialProductKey|OA3xOriginalProductKey)' -and $source -notmatch 'Invoke-WebRequest|Invoke-RestMethod') 'Privacy safeguards: no exported product keys or web calls'
$parseErrors=@()
Get-ChildItem -LiteralPath $app -Recurse -Filter *.ps1 | ForEach-Object { $tokens=$null;$errors=$null;$null=[Management.Automation.Language.Parser]::ParseFile($_.FullName,[ref]$tokens,[ref]$errors);$parseErrors+=@($errors) }
Assert ($parseErrors.Count -eq 0) 'PowerShell source syntax'
. (Join-Path $PSScriptRoot 'Hotfix-Cases.ps1')
. (Join-Path $PSScriptRoot 'Phase11-Cases.ps1')
. (Join-Path $PSScriptRoot 'ScreenshotHotfix-Cases.ps1')
. (Join-Path $PSScriptRoot 'Phase12-Cases.ps1')
. (Join-Path $PSScriptRoot 'Phase13-Cases.ps1')
. (Join-Path $PSScriptRoot 'ProductionCapture-Cases.ps1')
. (Join-Path $PSScriptRoot 'CommandEvidence-Cases.ps1')
. (Join-Path $PSScriptRoot 'UnifiedStartup-Cases.ps1')
. (Join-Path $PSScriptRoot 'Architecture-Cases.ps1')
. (Join-Path $PSScriptRoot 'Version15-Cases.ps1')
Write-Host "$script:passed tests passed; 0 failed"

