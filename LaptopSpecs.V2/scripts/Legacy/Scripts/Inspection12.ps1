# Phase 1.2 orchestration/model additions reuse the existing collectors and report writer.
function Get-Phase12Targets([switch]$IncludeBattery) {
    @(
        @('SystemInformation','01_System_Information.png','System Information','msinfo32'),
        @('CPU','02_CPU.png','Processor','Taskmgr'),
        @('Memory','03_Memory.png','Memory','Taskmgr'),
        @('Storage','04_Storage.png','Storage','Taskmgr'),
        @('GPU','05_GPU.png','Graphics','Taskmgr'),
        @('WindowsVersion','06_Windows_Version.png','Windows Version','winver'),
        @('Activation','07_Windows_Activation.png','Windows Activation','SystemSettings'),
        @('DeviceManager','08_Device_Manager.png','Device Manager','mmc'),
        @('Display','09_Display_Settings.png','Display','SystemSettings'),
        @('RemoteManagement','10_Remote_Management.png','Remote Management / Device Registration','cmd')
    ) | ForEach-Object {[pscustomobject]@{Category=$_[0];FileName=$_[1];Label=$_[2];Process=$_[3];Automatic=$true}}
    if ($IncludeBattery) {[pscustomobject]@{Category='Battery';FileName='11_Battery_Report.png';Label='Installed batteries (native report)';Process='NativeReport';Automatic=$true}}
}
function New-Phase12Manifest([switch]$Version15) {
    [pscustomobject]@{SchemaVersion=2;FinalReviewApproved=$false;Entries=@(Get-Phase12Targets -IncludeBattery:$Version15 | ForEach-Object {
        [pscustomobject]@{Category=$_.Category;Status='REQUIRES TECHNICIAN REVIEW';Reason='Automatic attempt pending';Captures=@();ReviewState='NOT STARTED';Events=@()}
    });Privacy='Verified utility windows by default. Target-region fallback requires explicit enablement and pre-retention privacy/page review. No whole-desktop capture. Final technician approval still required.'}
}
function Set-EvidenceOutcome($Manifest,$Category,$Status,$Reason,$Capture=$null) {
    if ($Status -notin @('CAPTURED - UNREVIEWED','CAPTURE FAILED','NOT SUPPORTED','REQUIRES TECHNICIAN REVIEW')) {throw 'Invalid Phase 1.2 evidence status'}
    $entry=$Manifest.Entries | Where-Object {$_.Category -eq $Category}
    if (!$entry) {throw 'Unknown evidence category'}
    $entry.Status=$Status;$entry.Reason=$Reason
    if ($Capture) {$entry.Captures+= $Capture}
    $entry.Events+=[pscustomobject]@{State=$Status;Reason=$Reason;Time=(Get-Date).ToString('o')}
    if ($entry.Captures.Count) {$entry.Status='CAPTURED - UNREVIEWED'}
}
function Save-UnreviewedScreenshot($Reports,$StageRelative,$Target,$Bitmap,$Mode,$Context) {
    if ($StageRelative -notmatch '^INCOMPLETE-[a-zA-Z0-9-]+$') {throw 'Unreviewed evidence must remain in an incomplete inspection'}
    $known=Get-Phase12Targets -IncludeBattery | Where-Object {$_.Category -eq $Target.Category}
    if (!$known -or $known.FileName -cne $Target.FileName -or $Mode -notin @('Automatic','Manual')) {throw 'Invalid evidence target or provenance'}
    $entry=$Context.Manifest.Entries | Where-Object {$_.Category -eq $Target.Category}
    $sequence=$entry.Captures.Count+1
    if($Context.SchemaVersion -ge 6){
        $stem=[regex]::Escape([IO.Path]::GetFileNameWithoutExtension($Target.FileName));$used=@()
        foreach($file in @($entry.Captures.File)+@($Context.Manifest.ExcludedCaptures.File)){if($file -match ('^Screenshots/'+$stem+'(?:_([0-9]+))?\.png$')){$used+=@($(if($Matches[1]){[int]$Matches[1]}else{1}))}}
        if($used.Count){$sequence=[math]::Max($sequence,([int]($used|Measure-Object -Maximum).Maximum+1))}
    }
    if ($sequence -gt 100000) {throw 'Evidence count exceeds resource limit'}
    $name=if ($sequence -eq 1) {$Target.FileName} else {[IO.Path]::GetFileNameWithoutExtension($Target.FileName)+'_'+$sequence+'.png'}
    if ($name -notmatch '^[0-9]{2}_[A-Za-z_]+(?:_[0-9]+)?\.png$') {throw 'Invalid evidence filename'}
    if (!$Bitmap -or $Bitmap.Width -lt 100 -or $Bitmap.Height -lt 100) {throw 'No usable screenshot returned'}
    if ($Target.Category -eq 'Storage' -and $null -eq $Context.WindowsDiskNumber) {throw 'Storage evidence requires a known Windows disk'}
    $relative=$StageRelative+'\Screenshots\'+$name;$path=Resolve-ReportPath $Reports $relative
    while ($Context.SchemaVersion -ge 6 -and (Test-Path -LiteralPath $path) -and ('Screenshots/'+$name) -in @($Context.Manifest.ExcludedCaptures.File)) {
        $sequence++;if($sequence -gt 100000){throw 'Evidence sequence budget exhausted'}
        $name=[IO.Path]::GetFileNameWithoutExtension($Target.FileName)+'_'+$sequence+'.png';$relative=$StageRelative+'\Screenshots\'+$name;$path=Resolve-ReportPath $Reports $relative
    }
    if (Test-Path -LiteralPath $path) {throw 'Evidence file exists; refusing overwrite'}
    $memory=New-Object IO.MemoryStream
    try {$Bitmap.Save($memory,[Drawing.Imaging.ImageFormat]::Png);$bytes=$memory.ToArray()} finally {$memory.Dispose()}
    Assert-ReportSpace $Reports $bytes.Length
    $null=New-Item -ItemType Directory -Force -Path (Split-Path $path -Parent)
    $temp=Resolve-ReportPath $Reports ($relative+'.pending-'+[guid]::NewGuid().ToString('N').Substring(0,8))
    $stream=[IO.File]::Open($temp,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try {$stream.Write($bytes,0,$bytes.Length);$stream.Flush($true)} finally {$stream.Dispose()}
    $facts=Get-FinalizedPngFacts $temp
    $null=Resolve-ReportPath $Reports $relative;[IO.File]::Move($temp,$path)
    if ((Get-ReportHash -LiteralPath $path).Hash -ne $facts.SHA256) {throw 'PNG changed after finalization; not registered'}
    [pscustomobject]@{File='Screenshots/'+$name;Mode=$Mode;Source='Verified utility window';Approved=$false;CaptureValidated=$true;PageVerification=if ($Mode -eq 'Automatic') {'Accessible page readiness passed; technician review still required'} else {'REQUIRES TECHNICIAN REVIEW: window identity/pixels validated, page not certified'};CapturedAt=(Get-Date).ToString('o');Width=$Bitmap.Width;Height=$Bitmap.Height;DiskNumber=if ($Target.Category -eq 'Storage' -and $Mode -eq 'Automatic') {$Context.WindowsDiskNumber} else {$null};DesktopConsent=$false;SHA256=$facts.SHA256;PNGValidated=$true;PNGBytes=$facts.Length;ValidatedAt=$facts.ValidatedAt}
}
function New-EvidenceContext($Record) {
    $systemDisk=@($Record.EffectiveSpecifications.WindowsSystemDisk | Where-Object {$_.Classification -eq 'Internal'}) | Select-Object -First 1
    $context=@{Manifest=$Record.Screenshots;DiskModelUnique=($systemDisk -and @($Record.EffectiveSpecifications.InternalDisks | Where-Object {$_.Model -eq $systemDisk.Model}).Count -eq 1);MemorySummary=([string]$Record.EffectiveSpecifications.RAM+'; configured MHz '+(@($Record.EffectiveSpecifications.MemorySpeedMHz) -join ', ')+'; usable memory can be lower than installed due to reservations');GPUIndex=$(if ($null -ne $Record.RequestedGPUIndex) {$Record.RequestedGPUIndex} else {0});WindowsDiskNumber=if ($systemDisk) {$systemDisk.Number} else {$null};DiskModel=if ($systemDisk) {$systemDisk.Model} else {$null};CPUName=$Record.EffectiveSpecifications.Processor;WindowsBuild=(Get-InspectionWindowsBuild $Record);GPUNames=@($Record.Raw.Graphics.Adapters | Where-Object {$_.Name -notmatch 'Virtual|Remote|Indirect|Mirror|Basic Render'} | ForEach-Object {$_.Name})}
    if ($Record.SchemaVersion -ge 6) { Set-DeviceContext15 $Record $context }
    return $context
}
function Invoke-Phase12Screenshot($Target,$Record,$Reports,$StageRelative,[int]$TimeoutSeconds=24) {
    if ($Record.SchemaVersion -ge 4) {
        if ($Target.Category -eq 'RemoteManagement') {$null=Save-AutomaticCommandProjection $Record RemoteManagement $Reports $StageRelative;return}
        $result=Invoke-ProductionScreenshot $Target $Record $Reports $StageRelative $TimeoutSeconds -CloseOwnedUtility:($Target.Category -notin @('CPU','Memory','Storage','GPU'))
        if ($result.Status -eq 'REVIEW REQUIRED' -and $result.Pending) {Add-PendingVisualEvidence $Record $Target.Category $result.Pending.Png $result.Pending.Provenance $result.Pending.Mode}
        return
    }
    $job=$null;$image=$null
    try {
        $context=New-EvidenceContext $Record
        $windows=@(Get-UtilityWindows $Target.Category)
        if ($windows.Count -gt 1) {$windows=@(Select-UtilityWindow $Target.Category $windows)}
        if ($Target.Category -in @('Activation','Display') -and $windows.Count) {$null=Open-ScreenshotUtility $Target $Reports $StageRelative}
        if (!$windows.Count) {
            $launched=Open-ScreenshotUtility $Target $Reports $StageRelative
            if ($Target.Category -eq 'DeviceManager' -and $launched) {
                $context['LaunchProcessId']=$launched.Id
                $context['LaunchCreated']=[InspectionCapture]::ProcessCreation($launched.Id)
            }
        }
        $handle=if ($windows.Count -eq 1) {[IntPtr]$windows[0].Handle} else {[IntPtr]::Zero}
        $job=Start-WindowScreenshotJob $handle $Target.Category 'Automatic' $Target.Process 8 ([IntPtr]::Zero) $context
        if (!(Wait-Job $job -Timeout $TimeoutSeconds)) {throw 'Capture timeout; other categories continue'}
        $image=Receive-WindowScreenshot $job
        $capture=Save-UnreviewedScreenshot $Reports $StageRelative $Target $image 'Automatic' $context
        if ($script:LastCaptureProvenance13) {$capture | Add-Member WindowProvenance $script:LastCaptureProvenance13 -Force}
        Set-EvidenceOutcome $Record.Screenshots $Target.Category 'CAPTURED - UNREVIEWED' 'Verified target and PNG capture; pending final technician review' $capture
    } catch {
        $reason=$_.Exception.Message
        $status=if ($reason -match 'NOT SUPPORTED') {'NOT SUPPORTED'} elseif ($reason -match 'REQUIRES TECHNICIAN REVIEW') {'REQUIRES TECHNICIAN REVIEW'} else {'CAPTURE FAILED'}
        Set-EvidenceOutcome $Record.Screenshots $Target.Category $status $reason
    } finally {
        if ($image) {$image.Dispose()}
        if ($job) {Stop-Job $job -ErrorAction SilentlyContinue;Remove-Job $job -Force -ErrorAction SilentlyContinue}
    }
}
function Invoke-AutomaticEvidence($Record,$Reports,$StageRelative,[int]$BudgetSeconds=240) {
    if ($Record.SchemaVersion -ge 6) {Invoke-AutomaticEvidence15 $Record $Reports $StageRelative;return}
    $deadline=(Get-Date).AddSeconds($BudgetSeconds)
    try {Initialize-CaptureRuntime} catch {foreach ($entry in $Record.Screenshots.Entries) {Set-EvidenceOutcome $Record.Screenshots $entry.Category 'NOT SUPPORTED' ('Capture runtime unavailable: '+$_.Exception.Message)};return}
    foreach ($target in Get-Phase12Targets) {
        if ($target.Category -eq 'RemoteManagement') {
            if ($Record.Raw.RemoteManagement.Indicators) {
                try {$null=Save-AutomaticCommandProjection $Record RemoteManagement $Reports $StageRelative}
                catch {Set-EvidenceOutcome $Record.Screenshots RemoteManagement 'CAPTURE FAILED' ('Registration command evidence: '+$_.Exception.Message)}
            } else {Set-EvidenceOutcome $Record.Screenshots RemoteManagement 'REQUIRES TECHNICIAN REVIEW' 'Registration query unavailable or not collected in this context'}
            Save-ScreenshotManifest $Reports $StageRelative $Record.Screenshots
            continue
        }
        $remaining=[int][math]::Floor(($deadline-(Get-Date)).TotalSeconds)
        if ($remaining -lt 2) {Set-EvidenceOutcome $Record.Screenshots $target.Category 'REQUIRES TECHNICIAN REVIEW' 'Automatic screenshot budget exhausted; retry from dashboard';continue}
        Write-Host ('Evidence: '+$target.Label)
        $gpuIndices=@(0)
        if ($target.Category -eq 'GPU' -and $Record.SchemaVersion -ge 5) {
            try {
                $windows=@(Get-UtilityWindows GPU)
                if ($windows.Count -eq 1) {$snapshot=Get-AutomaticReadiness ([IntPtr]$windows[0].Handle);$discovered=@(Get-TaskManagerGpuIndices $snapshot.AccessibleNames);if ($discovered.Count) {$gpuIndices=$discovered}}
            } catch {} # Page capture still performs strict identity/page checks; discovery failure is not success.
        }
        foreach ($gpuIndex in $gpuIndices) {
            if ($target.Category -eq 'GPU') {$Record | Add-Member RequestedGPUIndex $gpuIndex -Force}
            Invoke-Phase12Screenshot $target $Record $Reports $StageRelative ([math]::Min(24,$remaining))
        }
        $entry=$Record.Screenshots.Entries | Where-Object {$_.Category -eq $target.Category}
        if (!$entry.Captures.Count -and !(Get-PendingVisualEvidence $Record.InspectionId $target.Category) -and $Record.SchemaVersion -ge 4 -and $target.Category -in @('CPU','Memory','Storage','GPU','WindowsVersion','Activation')) {
            $failure=$entry.Reason
            try {
                $null=Save-AutomaticCommandProjection $Record $target.Category $Reports $StageRelative
                $entry=$Record.Screenshots.Entries | Where-Object {$_.Category -eq $target.Category}
                $entry.Reason='Command evidence fallback captured; original utility failure: '+$failure
            } catch {Set-EvidenceOutcome $Record.Screenshots $target.Category 'CAPTURE FAILED' ($failure+'; command evidence fallback: '+$_.Exception.Message)}
        }
        Save-ScreenshotManifest $Reports $StageRelative $Record.Screenshots
        Save-Checkpoint $Reports $StageRelative $Record
    }
}
function Get-ReviewValue($Value) {
    if ($null -eq $Value -or (@($Value).Count -eq 0)) {return 'Not Available'}
    if ($Value -is [array]) {return (@($Value | ForEach-Object {Get-ReviewValue $_}) -join '; ')}
    if ($Value -is [Collections.IDictionary] -or $Value -is [pscustomobject]) {return ($Value | ConvertTo-Json -Depth 6 -Compress)}
    return Get-Value $Value
}
function New-InspectionFields($Record) {
    $r=$Record.Raw;$s=$Record.EffectiveSpecifications
    $sku=if ($r.Identity.System.SystemSKUNumber) {$r.Identity.System.SystemSKUNumber} else {$r.Identity.Product.SKUNumber}
    $moduleCount=if ($s.MemoryModules -and @($s.MemoryModules).Count) {@($s.MemoryModules).Count} else {$null}
    $problemDevices=if ($r.Hardware -and $null -ne $r.Hardware.Devices) {
        $problems=@($r.Hardware.Devices | Where-Object {$_.ConfigManagerErrorCode -ne 0})
        if ($problems.Count) {$problems} else {'No problem devices reported in available observations; not a functional test'}
    } else {$null}
    $displayVersion=if ($r.Windows.ReleaseInfo.DisplayVersion) {$r.Windows.ReleaseInfo.DisplayVersion} else {$r.Windows.OS.Version}
    $definitions=@(
        @('SystemInformation','Manufacturer','Manufacturer',$s.Manufacturer),@('SystemInformation','Model','Exact model',$s.Model),@('SystemInformation','Serial','Serial number',$s.Serial)
        @('SystemInformation','ProductNumber','Product / SKU',$sku),@('SystemInformation','BIOSVersion','BIOS version',$r.Identity.Bios.SMBIOSBIOSVersion),@('SystemInformation','BIOSDate','BIOS date',$r.Identity.Bios.ReleaseDate)
        @('CPU','Processor','Exact processor',$s.Processor),@('CPU','CPUManufacturer','Manufacturer',@($r.Cpu.Processors | ForEach-Object {$_.Manufacturer})),@('CPU','CPUCores','Physical cores',@($r.Cpu.Processors | ForEach-Object {$_.NumberOfCores})),@('CPU','CPULogical','Logical processors',@($r.Cpu.Processors | ForEach-Object {$_.NumberOfLogicalProcessors}))
        @('Memory','RAM','Installed RAM',$s.RAM),@('Memory','RAMType','RAM type',$s.MemoryTypes),@('Memory','RAMSpeed','Configured MHz',$s.MemorySpeedMHz),@('Memory','RAMModules','Module capacities (GiB)',@($s.MemoryModules | ForEach-Object {$_.Capacity/1GB})),@('Memory','RAMModuleCount','Module count',$moduleCount),@('Memory','RAMSlots','Firmware slot data',$r.Memory.Arrays),@('Memory','RAMUsable','Usable GiB',$(if ($s.UsableRAMBytes) {[math]::Round($s.UsableRAMBytes/1GB,2)})),@('Memory','RAMUpgradeability','Upgradeability',$s.RAMUpgradeability)
        @('Storage','Storage','Internal storage summary',$s.Storage),@('Storage','InternalDisks','Internal models / capacity / media / interface',$s.InternalDisks),@('Storage','WindowsDisk','Windows installation disk',$s.WindowsSystemDisk),@('Storage','ExternalDisks','External devices (excluded)',$s.ExternalDisks),@('Storage','UnknownDisks','Unclassified devices (excluded)',$s.UnknownDisks)
        @('GPU','GPUModels','GPU model names',@($r.Graphics.Adapters | ForEach-Object {$_.Name})),@('GPU','GPUClassification','Integrated/discrete classification','Requires Verification')
        @('WindowsVersion','WindowsEdition','Windows edition',$s.WindowsEdition),@('WindowsVersion','WindowsVersion','Windows release',$displayVersion),@('WindowsVersion','WindowsBuild','Windows build',$r.Windows.OS.BuildNumber)
        @('Activation','WindowsActivation','Reported licensing state',$s.WindowsActivation),@('Activation','ActivationVerification','Independent activation verification','Requires Verification')
        ,@('DeviceManager','ProblemDevices','Reported problem devices',$problemDevices)
        @('Display','DisplayResolution','Adapter resolution/refresh',@($r.Graphics.Adapters | Select-Object Name,CurrentHorizontalResolution,CurrentVerticalResolution,CurrentRefreshRate)),@('Display','InternalDisplay','Internal panel identification','Requires Verification'),@('Display','MonitorEvidence','Monitor identifiers/connections',$s.DisplayInformation)
        @('Battery','BatteryCapacities','Design / full-charge capacities (mWh)',$Record.Batteries),@('Battery','BatteryHealth','Calculated battery health (%)',@($Record.Batteries | ForEach-Object {$_.HealthPercent})),@('Battery','BatteryCycles','Reported cycle count',@($Record.Batteries | ForEach-Object {$_.CycleCount})),@('Battery','BatteryVerification','Cycle count/design independent verification','Requires Verification')
        @('Security','TPM','TPM reported status',$r.Hardware.TPM),@('Security','SecureBoot','Secure Boot reported status',$r.Hardware.SecureBoot),@('Security','LocalManagement','Local management indicators',$r.Management),@('Security','ManualSetupObservations','Windows setup / BIOS restrictions','Not Tested - technician completed setup checks before inspection'),@('Security','Autopilot','Autopilot cloud registration','NOT VERIFIED')
    )
    if ($Record.SchemaVersion -ge 4) {
        $definitions=@($definitions | Where-Object {$_[1] -notin @('BatteryCapacities','GPUModels','GPUClassification')})
        $definitions+=@(
            @('Battery','BatteryManufacturer','Battery manufacturer',@($Record.Batteries | ForEach-Object {$_.Manufacturer})),
            @('Battery','BatteryDesign','Design capacity (mWh)',@($Record.Batteries | ForEach-Object {$_.DesignCapacityMWh})),
            @('Battery','BatteryFullCharge','Full-charge capacity (mWh)',@($Record.Batteries | ForEach-Object {$_.FullChargeCapacityMWh})),
            @('GPU','GPUModels','Physical graphics adapters (classification requires verification)',@($r.Graphics.Adapters | Where-Object {$_.Name -notmatch '(?i)virtual|remote|indirect|mirror'} | ForEach-Object {$_.Name})),
            @('GPU','GPUClassification','Driver-reported GPU roles (unmatched devices require verification)',@($s.GraphicsRoles | ForEach-Object {$_.Name+': '+$_.Role})),
            @('GPU','VirtualGPU','Virtual/remote display devices (name-based indicator)',@($r.Graphics.Adapters | Where-Object {$_.Name -match '(?i)virtual|remote|indirect|mirror'} | ForEach-Object {$_.Name}))
        )
    }
    if ($Record.SchemaVersion -ge 5) {
        $definitions+=@(@('GPU','GPUDriverInfo','Reported driver versions and dates',@($r.Graphics.Adapters | Select-Object Name,DriverVersion,DriverDate)),@('CPU','CPUReportedMaxMHz','Reported maximum MHz (not measured/base frequency)',@($r.Cpu.Processors | ForEach-Object {$_.MaxClockSpeed})))
    }
    foreach ($d in $definitions) {
        if ($d -isnot [array] -or $d.Count -ne 4) {throw 'Invalid review field definition'}
        $value=if ($Record.SchemaVersion -ge 4) {Format-ReadableValue $d[3]} else {Get-ReviewValue $d[3]}
        $status=if ($value -match 'Not Available|Not Tested|NOT VERIFIED|RAM Unknown') {'UNKNOWN'} elseif ($value -match 'Requires Verification|VERIFICATION' -or $d[2] -match 'licensing|TPM|Secure Boot|cycle count') {'REQUIRES VERIFICATION'} else {'REPORTED'}
        [pscustomobject]@{Category=$d[0];Key=$d[1];Label=$d[2];ReportedValue=$value;Value=$value;Status=$status;Source='Windows query / native report';VerificationNote=''}
    }
}
function Set-InspectionCorrection($Record,$Key,$Value,$Status,$Note) {
    if ($Status -notin @('VERIFIED','REPORTED','UNKNOWN','REQUIRES VERIFICATION')) {throw 'Invalid verification state'}
    if ($Status -eq 'VERIFIED' -and [string]::IsNullOrWhiteSpace($Note)) {throw 'A verification source/note is required for VERIFIED'}
    $field=$Record.ReviewFields | Where-Object {$_.Key -eq $Key}
    if (!$field) {throw 'Unknown specification field'}
    if ($field.Value -eq $Value -and $field.Status -eq $Status -and $field.VerificationNote -eq $Note) {return}
    if($Record.ReviewPolicyVersion -ge 18){Set-UnresolvedAcknowledgment18 $Record $false}
    $Record.Corrections+=[pscustomobject]@{Field=$Key;Original=$field.ReportedValue;Previous=$field.Value;Value=$Value;Status=$Status;VerificationNote=$Note;Source='Technician-entered';Timestamp=(Get-Date).ToString('o')}
    $field.Value=$Value;$field.Status=$Status;$field.VerificationNote=$Note;$field.Source='Technician-entered; original preserved'
    Apply-InspectionOverlay $Record.EffectiveSpecifications $Key $Value
}
function Apply-InspectionOverlay($Specifications,$Key,$Value) {
    if ($Key -in @('Manufacturer','Model','Serial','Processor','RAM','Storage','WindowsEdition','WindowsActivation')) {$Specifications | Add-Member -NotePropertyName $Key -NotePropertyValue $Value -Force}
    else {
        if (!$Specifications.PSObject.Properties['TechnicianOverrides']) {$Specifications | Add-Member -NotePropertyName TechnicianOverrides -NotePropertyValue @{}}
        $Specifications.TechnicianOverrides[$Key]=$Value
    }
}
function Get-InspectionSummary($Record) {
    $captured=@($Record.Screenshots.Entries | Where-Object {$_.Captures.Count -gt 0})
    [pscustomobject]@{SpecificationsCollected=@($Record.ReviewFields | Where-Object {$_.Status -ne 'UNKNOWN' -and $_.Value -notmatch '^(Requires Verification|REQUIRES MANUFACTURER|Not Available|NOT VERIFIED|Not Tested)'}).Count;ScreenshotCategoriesCaptured=$captured.Count;PNGCount=(@($captured | ForEach-Object {$_.Captures.Count} | Measure-Object -Sum).Sum);MissingScreenshots=@($Record.Screenshots.Entries).Count-$captured.Count;CollectionWarnings=@($Record.CollectionResults | Where-Object {$_.Status -ne 'Complete'}).Count;RequiresVerification=@($Record.ReviewFields | Where-Object {$_.Status -in @('UNKNOWN','REQUIRES VERIFICATION')}).Count}
}
function Approve-InspectionEvidence($Record,[bool]$TechnicianApproved) {
    if (!$TechnicianApproved) {throw 'One final technician approval is required'}
    if($Record.ReviewPolicyVersion -ge 18){Assert-UnresolvedAcknowledgment18 $Record}
    if ($Record.SchemaVersion -ge 6 -and !$Record.RetentionPlanReviewed) {throw 'Final evidence retention plan not reviewed'}
    if ($Record.SchemaVersion -ge 6) {
        foreach($entry in $Record.Screenshots.Entries | Where-Object {$_.Category -in @('GPU','Storage')}) {
            $native=@($entry.Captures | Where-Object {$_.Source -eq 'Verified utility window'})
            if($Record.GpuEvidencePolicyVersion -ge 17 -and $entry.Category -eq 'GPU'){foreach($capture in $native){Assert-GpuIdentityEvidence17 $Record $capture.WindowProvenance}}
            foreach($capture in $native){if(!$capture.WindowProvenance.DeviceId -or $capture.WindowProvenance.DeviceId -notin @($Record.DeviceEvidence | Where-Object {$_.Category -eq $entry.Category} | ForEach-Object {$_.DeviceId})){throw 'Task Manager image lacks a known physical device association'}}
            if($entry.Category -eq 'GPU'){foreach($group in $native | Group-Object {$_.WindowProvenance.GPUIndex}){if(@($group.Group | ForEach-Object {$_.WindowProvenance.DeviceId} | Sort-Object -Unique).Count -gt 1){throw 'One Task Manager GPU index cannot prove two different physical adapters'}}}
        }
    }
    if ($Record.SchemaVersion -ge 5) {
        if (@(Get-PendingVisualEvidence $Record.InspectionId).Count) {throw 'Private originals still await an explicit retention decision'}
        foreach ($entry in $Record.Screenshots.Entries) {foreach ($capture in $entry.Captures) {
            if (!$capture.DashboardPresented) {throw ('Evidence has not been presented in the dashboard: '+$entry.Category)}
            if ((Get-VisualEvidenceKind $capture $entry.Category) -eq 'WindowsUtility' -and !$capture.WindowProvenance.PageVerified -and !$capture.WindowProvenance.TechnicianPageReviewed) {throw ('Window pixels do not prove the requested page: '+$entry.Category)}
        }}
    }
    foreach ($entry in $Record.Screenshots.Entries) {foreach ($capture in $entry.Captures) {
        if (!$capture.CaptureValidated -or ($capture.Source -ne 'Verified utility window' -and !(Test-CommandCaptureProvenance $capture) -and !(Test-SpecialEvidence15 $capture $entry.Category)) -or $capture.DesktopConsent) {throw 'Unvalidated/unrelated evidence cannot be approved'}
        if ($Record.SchemaVersion -ge 6 -and (!$capture.PrivacyReviewed -or !$capture.Retain)) {throw 'Evidence lacks a reviewed retention decision'}
    }}
    foreach ($entry in $Record.Screenshots.Entries) {foreach ($capture in $entry.Captures) {$capture.Approved=$true};if ($entry.Captures.Count) {$entry.Status='Saved';$entry.ReviewState='APPROVED';$entry.Reason='Target/capture validated and included in one final technician approval'}}
    if ($Record.SchemaVersion -ge 4) {$Record | Add-Member ReviewedAt ((Get-Date).ToUniversalTime().ToString('o')) -Force}
    $Record.Screenshots.FinalReviewApproved=$true;$Record.Approval='Technician approved once: specifications and retained evidence';$Record.State='Outputs prepared; complete only after final folder move'
    Update-DualEvidence $Record
}
function Merge-InspectionRetry($Record,$Name,$Result) {
    $Record.CollectionHistory+=[pscustomobject]@{Name=$Name;Timestamp=(Get-Date).ToString('o');Previous=$Record.Raw[$Name];Result=$Result}
    $Record.CollectionResults=@($Record.CollectionResults | Where-Object {$_.Name -ne $Name})+@($Result | Select-Object Name,Status,Error,StartedAt,CompletedAt,ProviderDiagnostics)
    if ($null -eq $Result.Data) {return}
    $Record.Raw[$Name]=$Result.Data
    if ($Name -eq 'Battery') {$Record.Batteries=@($Result.Data.Batteries)}
    $Record.EffectiveSpecifications=Convert-Hardware $Record.Raw ''
    $updated=@(New-InspectionFields $Record)
    foreach ($field in $Record.ReviewFields) {
        $latest=$updated | Where-Object {$_.Key -eq $field.Key}
        if (!$latest) {continue}
        $field | Add-Member -NotePropertyName LatestReportedValue -NotePropertyValue $latest.Value -Force
        if ($field.Source -like 'Technician-entered*') {Apply-InspectionOverlay $Record.EffectiveSpecifications $field.Key $field.Value}
        else {$field.Value=$latest.Value;$field.Status=$latest.Status;$field.Source='Windows query / retry; initial observation preserved'}
    }
    if ($Record.SchemaVersion -ge 6) {Initialize-DeviceEvidence15 $Record;Initialize-FriendlyFields15 $Record;$Record | Add-Member RetentionPlanReviewed $false -Force}
}
function Get-InspectionWindowsBuild($Record) {
    $structured = [string]$Record.Raw.Windows.OS.BuildNumber
    $local = [string]$Record.InspectionEnvironment.WindowsBuild
    if ($structured -match '^\d+$' -and $local -match '^\d+$' -and $structured -ne $local) {return}
    if ($structured -match '^\d+$') {return $structured}
    if ($local -match '^\d+$') {return $local}
}

function Get-DashboardRetryBudget($SchemaVersion,$Kind) {
    if ($SchemaVersion -ge 6) {return 150}
    if ($Kind -eq 'Command') {return 60}
    return 35
}

function Start-DashboardRetryStop($Job) {
    $worker = [PowerShell]::Create()
    try {
        $null = $worker.AddScript('param($RetryJob) $RetryJob.StopJob()').AddArgument($Job)
        [pscustomobject]@{Worker=$worker;Async=$worker.BeginInvoke()}
    } catch {
        $worker.Dispose()
        throw
    }
}

function Start-DashboardRetry($Kind,$Name,$Record,$Reports,$StageRelative,$Mode='Automatic',$DeviceId=$null) {
    $scripts=$PSScriptRoot
    $json=$Record | ConvertTo-Json -Depth 40
    Start-Job -ArgumentList @($scripts,$Kind,$Name,$json,$Reports,$StageRelative,$Mode,$DeviceId) -ScriptBlock {
        param($Scripts,$Kind,$Name,$Json,$Reports,$StageRelative,$Mode,$DeviceId)
        $ErrorActionPreference='Stop'
        . (Join-Path $Scripts 'Core.ps1');. (Join-Path $Scripts 'Collect.ps1');. (Join-Path $Scripts 'Inspection12.ps1');. (Join-Path $Scripts 'ScreenshotCapture.ps1')
        $record=$Json | ConvertFrom-Json
        if ($record.SchemaVersion -ge 6 -and $Kind -eq 'Screenshot') {
            $result=Invoke-DeviceCapture15 $record $Name $DeviceId $Reports $StageRelative $Mode
            return [pscustomobject]@{Kind='EvidenceBatch15';Category=$Name;Mode=$Mode;DeviceId=$DeviceId;Attempt=$(if($result.Attempt){$result.Attempt}elseif($result.Id){$result}else{$null});Manifest=$record.Screenshots;PendingBatch=@($result.PendingBatch | Where-Object {$_})+@($result.Pending | Where-Object {$_});Reason=$result.Reason;DeviceEvidence=$record.DeviceEvidence;ConsoleOriginal=$(if($script:ConsoleOriginalText15){$script:ConsoleOriginalText15[$record.InspectionId]}else{$null})}
        }
        if ($Kind -eq 'Command') {return [pscustomobject]@{Kind='Command';Evidence=(Get-CommandEvidenceData -Category $Name -Record $record)}}
        if ($Kind -eq 'Hardware') {
            $context=@{Reports=$Reports;StageRelative=$StageRelative;InspectionMedia=$record.InspectionMedia;OutputVolumeId=$record.OutputVolumeIdentity;PrivacyPolicyExplicit=($record.SchemaVersion -ge 5);AllowNativeReports=[bool]$record.NativeReportConsent.Allowed}
            $artifacts=$null
            if ($Name -eq 'Battery') {
                $attempt='B-'+[guid]::NewGuid().ToString('N').Substring(0,4)
                $context.StageRelative=$StageRelative+'\'+$attempt
                $null=New-Item -ItemType Directory -Force -Path (Resolve-ReportPath $Reports ($context.StageRelative+'\Raw Data'))
                $artifacts=@{Html=$attempt+'/Battery Report.html';Xml=$attempt+'/Raw Data/Battery Report.xml'}
            }
            $definition=(Get-CollectionDefinitions)[$Name]
            if (!$definition) {throw 'Unknown hardware collection group'}
            [pscustomobject]@{Kind=$Kind;Name=$Name;Result=Invoke-CollectionTask $Name $definition @($context);Artifacts=$artifacts}
        } else {
            Initialize-CaptureRuntime
            $target=Get-Phase12Targets -IncludeBattery | Where-Object {$_.Category -eq $Name}
            if (!$target) {throw 'Unknown evidence category'}
            if ($Mode -eq 'Automatic' -and $record.SchemaVersion -ge 5 -and $Name -ne 'RemoteManagement') {
                $result=Invoke-ProductionScreenshot $target $record $Reports $StageRelative 24 Automatic -DeferHumanReview
                if ($result.Pending) {return [pscustomobject]@{Kind='PendingEvidence';Pending=$result.Pending;Attempt=$result.Attempt;Manifest=$record.Screenshots}}
            }
            elseif ($Mode -eq 'Automatic') {Invoke-Phase12Screenshot $target $record $Reports $StageRelative}
            elseif ($record.SchemaVersion -ge 4) {
                $pageConfirmed=($Mode -in @('ManualConfirmed','ReviewedRegion'))
                $result=Invoke-ProductionScreenshot $target $record $Reports $StageRelative 24 'Manual' -AllowTargetRegionFallback:($Mode -eq 'ReviewedRegion') -DeferHumanReview -TechnicianPageConfirmed:$pageConfirmed
                if ($result.Status -eq 'REVIEW REQUIRED') {return [pscustomobject]@{Kind='PendingEvidence';Pending=$result.Pending;Attempt=$result.Attempt;Manifest=$record.Screenshots}}
            }
            else {
                $image=$null;$job=$null
                try {
                    $window=Select-UtilityWindow $Name @(Get-UtilityWindows $Name)
                    $job=Start-WindowScreenshotJob ([IntPtr]$window.Handle) $Name 'Manual' $target.Process 8 ([IntPtr]::Zero) (New-EvidenceContext $record)
                    if (!(Wait-Job $job -Timeout 24)) {throw 'Manual utility capture timed out'}
                    $image=Receive-WindowScreenshot $job
                    $capture=Save-UnreviewedScreenshot $Reports $StageRelative $target $image 'Manual' (New-EvidenceContext $record)
                    Set-EvidenceOutcome $record.Screenshots $Name 'CAPTURED - UNREVIEWED' 'Current verified utility captured; final review required' $capture
                } catch {Set-EvidenceOutcome $record.Screenshots $Name 'CAPTURE FAILED' $_.Exception.Message}
                finally {if ($image) {$image.Dispose()};if ($job) {Stop-Job $job -ErrorAction SilentlyContinue;Remove-Job $job -Force -ErrorAction SilentlyContinue}}
            }
            [pscustomobject]@{Kind=$Kind;Name=$Name;Manifest=$record.Screenshots;Attempt=$(if ($record.CaptureAttempts) {$record.CaptureAttempts[-1]} else {$null})}
        }
    }
}
