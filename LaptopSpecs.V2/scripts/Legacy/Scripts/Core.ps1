# Hardware interpretation and report generation. No live queries in this module.
. (Join-Path $PSScriptRoot 'Safety.ps1')
. (Join-Path $PSScriptRoot 'Screenshots.ps1')
. (Join-Path $PSScriptRoot 'Inspection12.ps1')
. (Join-Path $PSScriptRoot 'Phase13.ps1')
. (Join-Path $PSScriptRoot 'ProductionCapture.ps1')
. (Join-Path $PSScriptRoot 'GraphicsTopology.ps1')
. (Join-Path $PSScriptRoot 'CommandEvidence.ps1')
. (Join-Path $PSScriptRoot 'UnifiedEvidence.ps1')
. (Join-Path $PSScriptRoot 'DualEvidence.ps1')
. (Join-Path $PSScriptRoot 'Workflow15.ps1')
. (Join-Path $PSScriptRoot 'TaskManager16.ps1')
. (Join-Path $PSScriptRoot 'Gpu17.ps1')
. (Join-Path $PSScriptRoot 'Review18.ps1')
. (Join-Path $PSScriptRoot 'BackgroundSave16.ps1')
. (Join-Path $PSScriptRoot 'EvidenceViews15.ps1')
. (Join-Path $PSScriptRoot 'ConsoleEvidence15.ps1')
. (Join-Path $PSScriptRoot 'Usability164.ps1')
. (Join-Path $PSScriptRoot 'TaskManagerNavigation164.ps1')
function Get-RamType($Code) {
    $types=@{20='DDR';24='DDR3';26='DDR4';27='LPDDR';28='LPDDR2';29='LPDDR3';30='LPDDR4';34='DDR5';35='LPDDR5'}
    $number=0
    if ([int]::TryParse([string]$Code,[ref]$number) -and $types.ContainsKey($number)) { return $types[$number] }
    return 'Not Available'
}
function Get-BatteryHealth($Design,$Full) {
    $d=0.0; $f=0.0
    if (![double]::TryParse([string]$Design,[ref]$d) -or ![double]::TryParse([string]$Full,[ref]$f)) { return $null }
    foreach ($value in @($d,$f)) {
        if ([double]::IsNaN($value) -or [double]::IsInfinity($value) -or $value -le 0 -or $value -ge 4294967295) { return $null }
    }
    $health=100*$f/$d
    if ([double]::IsNaN($health) -or [double]::IsInfinity($health)) { return $null }
    if($health -lt 0.1){return $health}
    return [math]::Round($health,1)
}
function Get-Value($Value) {
    if ($null -eq $Value -or [string]::IsNullOrWhiteSpace([string]$Value)) { return 'Not Available' }
    return ([string]$Value).Trim()
}
function Get-CpuLabel($Name) {
    if ($Name -match '(?i)\b(i[3579]-\d{4,5}[A-Z0-9]*)\b') { return $Matches[1] }
    return Get-Value $Name
}
function Get-ActivationSummary($Entries) {
    $map=@{0='Unlicensed';1='Licensed';2='Grace Period (initial)';3='Grace Period (additional)';4='Non-genuine Grace Period';5='Notification';6='Extended Grace Period'}
    $entries=@($Entries | Where-Object { $null -ne $_ })
    if (!$entries.Count) { return 'Not Available' }
    $states=@($entries | ForEach-Object { $n=-1; if ([int]::TryParse([string]$_.LicenseStatus,[ref]$n) -and $map.ContainsKey($n)) { $map[$n] } else { 'Unknown' } } | Select-Object -Unique)
    if ($states.Count -ne 1) { return 'Requires Verification (multiple licensing statuses: '+($states -join ', ')+')' }
    return $states[0]
}
function Get-StorageInventory($Storage) {
    $disks=@($Storage.Disks | Where-Object { $null -ne $_ })
    $observedNumbers=@($disks | ForEach-Object {[string]$_.Number})
    $disks+=@(foreach ($fallback in $Storage.WmiDisks) {
        if ($null -eq $fallback.Index -or [string]$fallback.Index -in $observedNumbers) {continue}
        [pscustomobject]@{Number=$fallback.Index;FriendlyName=$fallback.Model;SerialNumber=$fallback.SerialNumber;Size=$fallback.Size;BusType=$fallback.InterfaceType}
    })
    foreach ($d in $disks) {
        $w=@($Storage.WmiDisks | Where-Object { [string]$_.Index -eq [string]$d.Number }) | Select-Object -First 1
        $conflict=@($disks|Where-Object {[string]$_.Number -eq [string]$d.Number}).Count -gt 1 -or
            ($d.SerialNumber -and $w.SerialNumber -and ([string]$d.SerialNumber).Trim() -ne ([string]$w.SerialNumber).Trim()) -or
            @($Storage.WmiDisks|Where-Object {[string]$_.Index -eq [string]$d.Number}).Count -gt 1
        # Enrich a provider's missing fields without mutating original observations.
        $d=[pscustomobject]@{Number=$d.Number;FriendlyName=$(if($d.FriendlyName){$d.FriendlyName}else{$w.Model});SerialNumber=$(if($d.SerialNumber){$d.SerialNumber}else{$w.SerialNumber});UniqueId=$d.UniqueId;Size=$(if($d.Size -gt 0){$d.Size}else{$w.Size});BusType=$(if($d.BusType){$d.BusType}else{$w.InterfaceType});Location=$d.Location;HealthStatus=$d.HealthStatus;OperationalStatus=$d.OperationalStatus}
        # PhysicalDisk DeviceId is not assumed to equal Get-Disk Number.
        $pd=@($Storage.PhysicalDisks | Where-Object {
            ($d.UniqueId -and $_.UniqueId -and $d.UniqueId -eq $_.UniqueId) -or
            ($d.SerialNumber -and $_.SerialNumber -and ([string]$d.SerialNumber).Trim() -eq ([string]$_.SerialNumber).Trim())
        })
        if ($pd.Count -ne 1) { $pd=@() }
        $p=@($Storage.PnpConnections | Where-Object { $_.DiskNumber -eq $d.Number }) | Select-Object -First 1
        $evidence=@($d.BusType,$d.Location,$w.InterfaceType,$w.PNPDeviceID,$w.MediaType,$p.Ancestors) -join ' '
        $windows=@($Storage.Partitions | Where-Object { $_.DriveLetter -and ([string]$_.DriveLetter).TrimEnd(':') -eq ([string]$Storage.WindowsDrive).TrimEnd(':') -and $_.DiskNumber -eq $d.Number }).Count -gt 0
        $classification='Requires Verification'; $reason='Insufficient internal/external connection evidence'
        $source=$Storage.InspectionMedia
        $inspectionDisk=($source.IsInspectionMedia -and (($null -ne $source.DiskNumber -and [string]$source.DiskNumber -eq [string]$d.Number) -or ($source.UniqueId -and $source.UniqueId -eq $d.UniqueId)))
        $kind='Unknown'
        if ($inspectionDisk) {$classification='External';$kind='Inspection USB';$reason='Explicitly identified application inspection media; excluded from laptop storage'}
        elseif ($d.BusType -in @('Virtual','File Backed Virtual') -or $w.PNPDeviceID -match '(?i)\\(?:VHD|VIRTUAL)') {
            $classification='Virtual';$kind='Virtual';$reason='Virtual bus or virtual disk PnP identity'
        }
        elseif ($source.Status -eq 'Source connection requires verification' -and $null -eq $source.DiskNumber -and $source.LaunchVolume.TrimEnd('\') -ne $env:SystemDrive) {$classification='Requires Verification';$reason='Unmapped application source media; internal storage advertising withheld until source membership can be verified'}
        elseif ($source.Status -eq 'Source connection requires verification' -and $source.LaunchVolume.TrimEnd('\') -ne $env:SystemDrive -and [string]$source.DiskNumber -eq [string]$d.Number) {$classification='Requires Verification';$reason='Application source disk connection is unresolved; excluded from advertised storage until verified'}
        elseif ($evidence -match '(?i)USB|1394|Thunderbolt|External|Removable|eSATA' -or $d.BusType -eq 'SD') {
            $classification='External'
            $kind=if ($d.BusType -eq 'SD' -or $w.MediaType -match '(?i)Removable') {'Removable media'} elseif ($evidence -match '(?i)USB') {'External USB'} else {'External'}
            $reason='External bus, PnP ancestry or removable/enclosure metadata'
        } elseif ($conflict) {$reason='Conflicting disk identity across providers'}
        elseif ($windows -and $p.Status -eq 'Complete' -and $p.Ancestors -match '(?i)PCI\\|ACPI\\') {
            $classification='Internal'; $reason='Windows volume with complete PCI/ACPI ancestry; no external evidence reported'
        } elseif ($d.BusType -in @('NVMe','SATA','ATA','MMC') -and $p.Status -eq 'Complete' -and $p.Ancestors -match '(?i)PCI\\|ACPI\\' -and $w.PNPDeviceID -and $w.MediaType -match '(?i)fixed') {
            $classification='Internal'; $reason='Fixed disk with PCI/ACPI ancestry and no reported external evidence'
        }
        if ($classification -eq 'Internal') {$kind='Internal'}
        $media='Requires Verification'
        if ($pd.Count -eq 1 -and [string]$pd[0].MediaType -in @('SSD','HDD')) { $media=[string]$pd[0].MediaType }
        if ($d.BusType -eq 'MMC' -and $classification -eq 'Internal') { $media='eMMC' }
        [pscustomobject]@{Number=$d.Number;Model=Get-Value $d.FriendlyName;SerialNumber=$d.SerialNumber;UniqueId=$d.UniqueId;CapacityBytes=$d.Size;CapacityGB=if ($d.Size) {[math]::Round($d.Size/1e9,2)} else {$null};CapacityGiB=if ($d.Size) {[math]::Round($d.Size/1GB,2)} else {$null};Interface=Get-Value $d.BusType;StorageType=$media;Classification=$classification;DeviceKind=$kind;Reason=$reason;WindowsSystemDisk=$windows;HealthIndicators=@{DiskHealth=$d.HealthStatus;Operational=$d.OperationalStatus;PhysicalDiskHealth=@($pd | ForEach-Object {$_.HealthStatus})};ConnectionEvidence=$evidence}
    }
}
function Convert-Hardware($Raw, [string]$InspectionDiskNumber) {
    # InspectionDiskNumber is retained for compatibility, never used to exclude disks.
    $cs=@($Raw.Identity.System)[0]; $bios=@($Raw.Identity.Bios)[0]
    $modules=@($Raw.Memory.Modules | Where-Object { $null -ne $_ })
    $moduleBytes=0.0; foreach ($module in $modules) { if ($module.Capacity -gt 0) { $moduleBytes += [double]$module.Capacity } }
    $installed=$Raw.Memory.InstalledBytes; $usable=$Raw.Memory.UsableBytes; $systemBytes=$cs.TotalPhysicalMemory
    # Win32_ComputerSystem.TotalPhysicalMemory is not an installed-capacity source.
    # Hardware-reserved memory must not generate an installed-module discrepancy.
    $discrepancy=($installed -gt 0 -and $moduleBytes -gt 0 -and $installed -ne $moduleBytes)
    $ram='RAM Unknown'; $ramSource='Not Available'
    if ($installed -gt 0) { $ram='{0:0.##}GB RAM' -f ($installed/1GB); $ramSource='GetPhysicallyInstalledSystemMemory (firmware)' }
    elseif ($moduleBytes -gt 0) { $ram='RAM Requires Verification'; $ramSource='Only module capacity available; installed total not independently available' }
    elseif ($discrepancy) { $ram='RAM Requires Verification'; $ramSource='Memory totals disagree' }
    $inventory=@(Get-StorageInventory $Raw.Storage); $disks=@($inventory | Where-Object { $_.Classification -eq 'Internal' })
    $storage=@($disks | ForEach-Object { '{0:0.##}GB {1} {2}' -f $_.CapacityGB,$_.Interface,$_.StorageType }) -join ' + '
    if (!$storage) { $storage='Storage Requires Verification' }
    [pscustomobject]@{
        Manufacturer=Get-Value $cs.Manufacturer; Model=Get-Value $cs.Model; Serial=Get-Value $bios.SerialNumber
        Processor=Get-Value (@($Raw.Cpu.Processors | ForEach-Object {$_.Name}) -join ' + ')
        RAM=$ram; RAMSource=$ramSource; InstalledRAMBytes=$installed; UsableRAMBytes=$usable; SystemReportedRAMBytes=$systemBytes; ModuleReportedRAMBytes=$moduleBytes
        RAMDiscrepancy=if ($discrepancy) {'Requires Verification: memory totals disagree; review all byte counts'} else {'No discrepancy detected; missing sources still require verification'}
        RAMAvailability=if ($installed -gt 0 -and $moduleBytes -gt 0) {'Installed and module capacities available'} else {'Requires Verification: one or more installed-capacity sources missing'}
        RAMUsableExplanation='Usable/system-reported memory can be below installed memory due to hardware reservations; this is not automatically a defect.'
        MemoryModules=$modules; MemoryTypes=@($modules | ForEach-Object {Get-RamType $_.SMBIOSMemoryType} | Select-Object -Unique); MemorySpeedMHz=@($modules | ForEach-Object {$_.ConfiguredClockSpeed})
        MemoryTechnologyVerification='LPDDR x variants and unknown types Require Verification'; RAMUpgradeability='REQUIRES MANUFACTURER VERIFICATION'
        Storage=$storage; InternalDisks=$disks; ExternalDisks=@($inventory | Where-Object {$_.Classification -eq 'External'}); UnknownDisks=@($inventory | Where-Object {$_.Classification -eq 'Requires Verification'}); VirtualDisks=@($inventory | Where-Object {$_.Classification -eq 'Virtual'})
        WindowsSystemDisk=@($inventory | Where-Object {$_.WindowsSystemDisk}); StorageHealth='Windows indicators only; comprehensive storage health NOT AVAILABLE'
        GPU=@($Raw.Graphics.Adapters);GraphicsRoles=@(Get-ReportedGraphicsRoles $Raw.Graphics); DisplayInformation=@{Monitors=$Raw.Graphics.Monitors;Connections=$Raw.Graphics.Connections;PanelSize='Requires Verification';Resolution='Adapter observations only; internal panel Requires Verification'}
        WindowsEdition=Get-Value $Raw.Windows.OS.Caption; WindowsActivation=Get-ActivationSummary $Raw.Windows.Activation
        ProcessorGeneration='Requires Verification'; BaseClock='Not Available (MaxClockSpeed is raw evidence only)'
    }
}
function Get-FolderName($Specs,$Id,[int]$MaxLength=140) {
    if ($Id -notmatch '^[a-zA-Z0-9-]+$') { throw 'Invalid inspection identifier' }
    $serial=$Specs.Serial -replace '[^a-zA-Z0-9]',''
    if ($Specs.Serial -eq 'Not Available' -or !$serial -or $Specs.Serial -match '(?i)to be filled|default|unknown') { $suffix='ID '+$Id }
    else { $suffix='SN '+$serial.Substring([math]::Max(0,$serial.Length-6)) }
    $values=@($Specs.Manufacturer,$Specs.Model,(Get-CpuLabel $Specs.Processor),$Specs.RAM,$Specs.Storage); $caps=@(18,34,24,22,36)
    $parts=@(); for ($i=0;$i -lt $values.Count;$i++) {
        $v=([string]$values[$i] -replace '[<>:"/\\|?*\x00-\x1f]',' ' -replace '\s+',' ').Trim().TrimEnd('.')
        if (!$v) {$v='Unknown'}
        $parts+= $v.Substring(0,[math]::Min($v.Length,$caps[$i]))
    }
    while ((($parts -join ' ')+' - '+$suffix).Length -gt $MaxLength) {
        $index=-1; $max=0
        for ($i=0;$i -lt $parts.Count;$i++) { if ($parts[$i].Length -gt 8 -and $parts[$i].Length -gt $max) {$max=$parts[$i].Length;$index=$i} }
        if ($index -lt 0) { throw 'Application path leaves insufficient room for identifying specifications.' }
        $parts[$index]=$parts[$index].Substring(0,$parts[$index].Length-1)
    }
    return ($parts -join ' ')+' - '+$suffix
}
function Write-Inspection($Root,$Record,$Stage) {
    if ($Record.SchemaVersion -ge 4) {return Write-FinalInspection13 $Root $Record $Stage}
    $reports=Initialize-Reports $Root
    $anchor=[IO.Path]::GetFullPath($reports).TrimEnd('\')+'\'; $fullStage=[IO.Path]::GetFullPath($Stage)
    if ($Stage -match '(^|[\\/])\.\.?([\\/]|$)') {throw 'Directory traversal rejected in staging path'}
    if (!$fullStage.StartsWith($anchor,[StringComparison]::OrdinalIgnoreCase)) {throw 'Staging directory escapes reports directory'}
    $relative=$fullStage.Substring($anchor.Length); $null=Resolve-ReportPath $reports $relative
    if (!(Test-Path -LiteralPath $fullStage -PathType Container)) {throw 'Staging directory missing'}
    $maxDirectoryLength=if ($Record.PSObject.Properties['Screenshots']) {200} else {210}
    $budget=[math]::Min(140,$maxDirectoryLength-$anchor.Length-1-$Record.InspectionId.Length-3)
    $base=Get-FolderName $Record.EffectiveSpecifications $Record.InspectionId $budget
    $targetRelative=$base; $target=Resolve-ReportPath $reports $targetRelative
    if (Test-Path -LiteralPath $target) { $targetRelative=$base+' - '+$Record.InspectionId; $target=Resolve-ReportPath $reports $targetRelative }
    if ($target.Length -gt $maxDirectoryLength) {throw 'Final path including collision suffix is too long'}
    if (Test-Path -LiteralPath $target) {throw 'Inspection already exists; refusing overwrite.'}
    $rawRelative=$relative+'\Raw Data\Inspection.json'
    if ($Record.PSObject.Properties['Screenshots']) {
        Assert-ScreenshotManifest $reports $relative $Record.Screenshots
        $manifestPath=Resolve-ReportPath $reports ($relative+'\Screenshots\Manifest.json')
        if (!(Test-Path -LiteralPath $manifestPath)) {Save-ScreenshotManifest $reports $relative $Record.Screenshots -Final}
        $savedManifest=Get-Content -Raw -LiteralPath $manifestPath | ConvertFrom-Json
        # PS7 converts ISO timestamp strings to DateTime during JSON parsing. Apply
        # the same round-trip to both sides before comparing semantic records.
        $expectedManifest=$Record.Screenshots | ConvertTo-Json -Depth 15 | ConvertFrom-Json
        if (($savedManifest | ConvertTo-Json -Depth 15 -Compress) -ne ($expectedManifest | ConvertTo-Json -Depth 15 -Compress)) {throw 'Screenshot manifest differs from inspection record'}
    }
    $null=Write-ReportText $reports $rawRelative ($Record | ConvertTo-Json -Depth 40)
    $version=if ($Record.SchemaVersion -eq 3) {'1.2'} else {'1.1'}
    $lines=@("PORTABLE LAPTOP INSPECTION - PHASE $version", "Data origin: $($Record.DataOrigin)","Inspection ID: $($Record.InspectionId)","Date: $($Record.InspectionDate)",'')
    foreach ($p in $Record.EffectiveSpecifications.PSObject.Properties) { $lines+=('{0}: {1}' -f $p.Name,($p.Value | ConvertTo-Json -Depth 12 -Compress)) }
    $lines+=@('','BATTERY INFORMATION'); $batteries=@($Record.Batteries | Where-Object {$null -ne $_})
    if (!$batteries.Count) {$lines+='Battery health/cycle count: Not Available. Battery not detected or collection unavailable; see collection status.'}
    foreach ($b in $batteries) {$lines+=($b | ConvertTo-Json -Compress)}
    $lines+=@('','COLLECTION STATUS')
    if ($Record.PSObject.Properties['ReviewFields']) {
        $lines+=@('','TECHNICIAN REVIEW VALUES (original structured observations preserved below)')
        foreach ($field in $Record.ReviewFields) {$lines+=('{0}: {1} [{2}] Source: {3}; {4}' -f $field.Label,$field.Value,$field.Status,$field.Source,$field.VerificationNote)}
    }
    if ($Record.PSObject.Properties['Screenshots']) {
        $lines+=@('SCREENSHOTS (approved genuine captures only)')
        foreach ($s in $Record.Screenshots.Entries) {$lines+=('{0}: {1}; {2}; files: {3}' -f $s.Category,$s.Status,$s.Reason,(@($s.Captures | ForEach-Object {$_.File+' ['+$_.Mode+']'}) -join ', '))}
    }
    foreach ($r in @($Record.CollectionResults)) { if ($null -ne $r) {$lines+=('{0}: {1}; Reason: {2}' -f $r.Name,$r.Status,(Get-Value $r.Error))} }
    $lines+=@('Missing information: null/empty fields are Not Available; ambiguous fields Require Verification.','Hardware functional tests: Not Tested','Autopilot Cloud Registration: NOT VERIFIED','Windows updates: Requires Verification','Detection is not a functional test.','','DETAILED ORIGINAL OBSERVATIONS')
    $lines+=($Record.Raw | ConvertTo-Json -Depth 30)
    $null=Write-ReportText $reports ($relative+'\Laptop Specifications.txt') ($lines -join [Environment]::NewLine)
    $null=New-Item -ItemType Directory -Force -Path (Resolve-ReportPath $reports ($relative+'\Screenshots')) -ErrorAction Stop
    $null=Get-Content -Raw -LiteralPath (Resolve-ReportPath $reports $rawRelative) | ConvertFrom-Json
    if ((Get-Item -LiteralPath (Resolve-ReportPath $reports ($relative+'\Laptop Specifications.txt'))).Length -eq 0) {throw 'Readable report is empty'}
    $null=Write-ReportText $reports ($relative+'\OUTPUTS_VERIFIED.txt') 'Required JSON/text verified. An INCOMPLETE directory name always means incomplete, even if this marker exists.'
    $null=Resolve-ReportPath $reports $relative; $null=Resolve-ReportPath $reports $targetRelative
    [IO.Directory]::Move($fullStage,$target)
    return $target
}
