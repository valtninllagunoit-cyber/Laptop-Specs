# Production screenshot orchestration. No collection or UI action occurs at import.
function Wait-OwnedUtility($Category,$Context,[int]$Seconds=10) {
    $deadline=(Get-Date).AddSeconds($Seconds)
    do {
        $all=@(Get-UtilityWindows $Category)
        $matches=@($all | Where-Object {$_.ProcessId -eq $Context.ExpectedProcessId})
        if ($matches.Count -eq 1 -and [InspectionCapture]::ProcessCreation($matches[0].ProcessId) -eq $Context.ExpectedCreated) {return $matches[0]}
        if ($matches.Count -gt 1) {throw 'Launched process has ambiguous utility windows; no arbitrary selection'}
        if ($Category -in @('CPU','Memory','Storage','GPU') -and $all.Count -eq 1 -and $all[0].ProcessId -ne $Context.ExpectedProcessId) {
            # Task Manager is single-instance: its launcher may hand off and exit.
            # Adopt only one identity-verified Taskmgr window, never an arbitrary HWND.
            $candidate=$all[0]
            if (Test-UtilityWindowIdentity $Category $candidate) {
                $Context.TaskManagerHandoffFrom=$Context.ExpectedProcessId
                $Context.ExpectedProcessId=$candidate.ProcessId;$Context.ExpectedCreated=[InspectionCapture]::ProcessCreation($candidate.ProcessId)
                return $candidate
            }
        }
        Start-Sleep -Milliseconds 150
    } while ((Get-Date) -lt $deadline)
    throw 'Owned utility window not ready within bounded discovery time'
}
function Get-SettingsEvidenceRectangle([IntPtr]$Handle,$Category) {
    $root=[Windows.Automation.AutomationElement]::FromHandle($Handle)
    $nodes=$root.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)
    $headers=@($nodes | Where-Object {!$_.Current.IsOffscreen -and $_.Current.ControlType -eq [Windows.Automation.ControlType]::Text -and $_.Current.Name -ceq $Category -and $_.Current.BoundingRectangle.Height -ge 20})
    if ($headers.Count -ne 1) {throw 'Privacy crop: unique Settings content heading not verified'}
    $pattern=if ($Category -eq 'Activation') {'^(Activation state(?:\s.*)?|Active|Not active|Windows (10|11).+|Windows is (?:not )?activated)$'} else {'^(Display resolution(?:\s.*)?|\d{3,5}\s*[x×]\s*\d{3,5}(?:.*)?)$'}
    $details=@($nodes | Where-Object {!$_.Current.IsOffscreen -and $_.Current.Name -match $pattern -and $_.Current.ControlType -in @([Windows.Automation.ControlType]::Text,[Windows.Automation.ControlType]::Button,[Windows.Automation.ControlType]::ComboBox)})
    if ($details.Count -lt 2) {throw 'Privacy crop: expected Settings status/resolution details unavailable'}
    $rects=@($headers+$details | ForEach-Object {$_.Current.BoundingRectangle} | Where-Object {$_.Width -gt 0 -and $_.Height -gt 0})
    $left=($rects | ForEach-Object {$_.Left} | Measure-Object -Minimum).Minimum
    $top=($rects | ForEach-Object {$_.Top} | Measure-Object -Minimum).Minimum
    $right=($rects | ForEach-Object {$_.Right} | Measure-Object -Maximum).Maximum
    $bottom=($rects | ForEach-Object {$_.Bottom} | Measure-Object -Maximum).Maximum
    # Include the non-sensitive breadcrumb on the same header row, if exposed.
    $headerRect=$headers[0].Current.BoundingRectangle
    $breadcrumbs=@($nodes | Where-Object {$_.Current.Name -ceq 'System' -and $_.Current.ControlType -eq [Windows.Automation.ControlType]::Text -and !$_.Current.IsOffscreen -and [math]::Abs($_.Current.BoundingRectangle.Top-$headerRect.Top) -lt 8 -and $_.Current.BoundingRectangle.Right -le $headerRect.Left -and $headerRect.Left-$_.Current.BoundingRectangle.Right -lt 160})
    if ($breadcrumbs.Count -eq 1) {$left=[math]::Min($left,$breadcrumbs[0].Current.BoundingRectangle.Left)}
    $frame=[InspectionCapture]::VisibleFrame($Handle)
    $left=[math]::Max($frame.Left,[math]::Floor($left)-8);$top=[math]::Max($frame.Top,[math]::Floor($top)-8)
    $right=[math]::Min($frame.Right,[math]::Ceiling($right)+8);$bottom=[math]::Min($frame.Bottom,[math]::Ceiling($bottom)+8)
    foreach ($node in $nodes) {
        if ($node.Current.IsOffscreen -or $node.Current.Name -notmatch '[\w.+-]+@[\w.-]+\.[a-zA-Z]{2,}|^Microsoft account$|^Local account$|^Accounts$') {continue}
        $personal=$node.Current.BoundingRectangle
        if ($personal.Left -lt $right -and $personal.Right -gt $left -and $personal.Top -lt $bottom -and $personal.Bottom -gt $top) {throw 'Privacy crop intersects account information; image not retained'}
    }
    if ($left -lt $frame.Left -or $top -lt $frame.Top -or $right -gt $frame.Right -or $bottom -gt $frame.Bottom -or $right-$left -lt 100 -or $bottom-$top -lt 100) {throw 'Privacy crop outside verified Settings content bounds'}
    [pscustomobject]@{Left=[int]$left;Top=[int]$top;Right=[int]$right;Bottom=[int]$bottom;Basis='Verified Settings heading and whitelisted status/resolution controls; account sidebar excluded'}
}
function Crop-UtilityImage($Image,[IntPtr]$Handle,$Rectangle,$Method) {
    $base=if ($Method -like '*CopyFromScreen*') {[InspectionCapture]::VisibleFrame($Handle)} else {[InspectionCapture]::PhysicalBounds($Handle)}
    $x=$Rectangle.Left-$base.Left;$y=$Rectangle.Top-$base.Top;$w=$Rectangle.Right-$Rectangle.Left;$h=$Rectangle.Bottom-$Rectangle.Top
    if ($x -lt 0 -or $y -lt 0 -or $w -lt 100 -or $h -lt 100 -or $x+$w -gt $Image.Width -or $y+$h -gt $Image.Height) {throw 'Privacy crop does not fit actual captured bitmap'}
    $crop=$Image.Clone((New-Object Drawing.Rectangle $x,$y,$w,$h),[Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $Image.Dispose();return $crop
}
function Show-TargetRegionRetentionReview($Image,$Category,[bool]$IsRegion=$true,[string]$ExpectedDescription) {
    Add-Type -AssemblyName System.Windows.Forms,System.Drawing
    $form=New-Object Windows.Forms.Form;$form.Text='Verify target-region evidence before retention: '+$Category;$form.Size=New-Object Drawing.Size 1100,800
    $picture=New-Object Windows.Forms.PictureBox;$picture.Dock='Fill';$picture.SizeMode='Zoom';$picture.Image=$Image;$form.Controls.Add($picture)
    $bar=New-Object Windows.Forms.FlowLayoutPanel;$bar.Dock='Bottom';$bar.Height=160;$bar.AutoScroll=$true
    $label=New-Object Windows.Forms.Label;$label.AutoSize=$true;$label.Text=if ($IsRegion) {'Explicit visible-window region fallback. No PNG retained. Verify page and privacy before saving.'} else {'Manual page confirmation. No PNG retained. Verify the requested page and privacy before saving.'}
    if ($ExpectedDescription) {$label.Text+=' Expected: '+$ExpectedDescription};$label.MaximumSize=New-Object Drawing.Size 1000,0
    $check=New-Object Windows.Forms.CheckBox;$check.AutoSize=$true;$check.Text='I confirm the requested page and no unrelated or unnecessary personal content is visible.'
    $retain=New-Object Windows.Forms.Button;$retain.Text='Retain evidence';$retain.Enabled=$false;$retain.DialogResult='OK'
    $discard=New-Object Windows.Forms.Button;$discard.Text='Discard';$discard.DialogResult='Cancel'
    $check.Add_CheckedChanged(({$retain.Enabled=$check.Checked}).GetNewClosure())
    $bar.Controls.Add($label);$bar.Controls.Add($check);$bar.Controls.Add($retain);$bar.Controls.Add($discard);$form.Controls.Add($bar)
    try {return ($form.ShowDialog() -eq 'OK' -and $check.Checked)} finally {$picture.Image=$null;$form.Dispose()}
}
function Register-ProductionScreenshot($Record,$Reports,$StageRelative,$Target,$Image,$Mode,$Context,$Provenance) {
    if($Record.GpuEvidencePolicyVersion -ge 17 -and $Target.Category -eq 'GPU' -and $Provenance.Source -notin @('Verified command output window','Actual command output in reviewed read-only output view')){Assert-GpuIdentityEvidence17 $Record $Provenance}
    $capture=Save-UnreviewedScreenshot $Reports $StageRelative $Target $Image $Mode $Context
    $capture | Add-Member RetainedAt $capture.CapturedAt -Force
    if ($Provenance.CapturedAt) {$capture.CapturedAt=$Provenance.CapturedAt}
    $capture | Add-Member WindowProvenance $Provenance -Force
    $capture | Add-Member CaptureMethod $Provenance.CaptureMethod -Force
    if ($Provenance.Source -in @('Actual command output in reviewed read-only output view','Verified command output window','Verified native report window','Verified PowerShell console')) {$capture.Source=$Provenance.Source}
    $capture | Add-Member RegionFallbackConsent ([bool]$Provenance.RegionFallbackConsent) -Force
    $capture | Add-Member RegionContentReviewed ([bool]$Provenance.RegionContentReviewed) -Force
    if ($Provenance.TechnicianPageReviewed) {$capture.PageVerification='Technician confirmed requested page before retention at '+$Provenance.ReviewedAt}
    if ($Provenance.Source -eq 'Verified command output window') {$capture.PageVerification='Actual collector output rendered in an owned window; final technician review still required'}
    $draft=$Record.Screenshots | ConvertTo-Json -Depth 25 | ConvertFrom-Json
    Set-EvidenceOutcome $draft $Target.Category 'CAPTURED - UNREVIEWED' ('Actual PNG decoded and SHA-256 validated; '+$capture.CaptureMethod+'; final technician review pending') $capture
    Save-ScreenshotManifest $Reports $StageRelative $draft
    $Record.Screenshots=$draft
    Update-InspectionProvenance $Record $Reports $StageRelative
    return $capture
}
function Write-CaptureStatus16($Category,$Status) {
    Write-Information "$Category | $Status" -Tags 'LaptopSpecsCaptureStatus'
    Write-Progress -Activity 'Laptop Specs evidence capture' -Status "$Category | $Status"
}
function Wait-ProductionCaptureWorker16($Job,$Attempt,$Clock,[int]$Deadline) {
    $seen=0
    $phases=New-Object 'System.Collections.Generic.List[object]'
    try {
        do {
            $messages=@($Job.ChildJobs[0].Information | Where-Object {$_.Tags -contains 'LaptopSpecsCaptureStage'})
            while ($seen -lt $messages.Count) {
                $stage=[string]$messages[$seen++].MessageData
                $time=$messages[$seen-1].TimeGenerated.ToUniversalTime()
                $offset=if($Attempt.StartedAt){[math]::Max(0,($time-[datetime]::Parse($Attempt.StartedAt).ToUniversalTime()).TotalSeconds)}else{$Clock.Elapsed.TotalSeconds}
                $phases.Add([pscustomobject]@{Stage=$stage;OffsetSeconds=[math]::Round($offset,3)})
                Write-CaptureStatus16 $Attempt.Category $stage
            }
            if ($Job.State -in @('Completed','Failed','Stopped')) {return}
            if ($Clock.Elapsed.TotalSeconds -ge $Deadline) {
                if ($phases.Count) {$Attempt.Stage=$phases[$phases.Count-1].Stage}
                throw 'Capture worker exceeded bounded deadline'
            }
            $null=Wait-Job $Job -Timeout 1
        } while ($true)
    } finally {
        for($i=0;$i -lt $phases.Count;$i++) {
            $end=if($i+1 -lt $phases.Count){$phases[$i+1].OffsetSeconds}else{$Clock.Elapsed.TotalSeconds}
            $phases[$i] | Add-Member DurationSeconds ([math]::Round([math]::Max(0,$end-$phases[$i].OffsetSeconds),3)) -Force
        }
        $Attempt | Add-Member WorkerPhases $phases.ToArray() -Force
    }
}
function Invoke-ProductionScreenshot {
    param($Target,$Record,[string]$Reports,[string]$StageRelative,[int]$TimeoutSeconds=30,[ValidateSet('Automatic','Manual')][string]$Mode='Automatic',[switch]$AllowTargetRegionFallback,[switch]$CloseOwnedUtility,[switch]$DeferHumanReview,[switch]$TechnicianPageConfirmed)
    $watch=[Diagnostics.Stopwatch]::StartNew();$job=$null;$image=$null;$launched=$null;$owned=$false;$pending=$null
    $attempt=[pscustomobject]@{Id=[guid]::NewGuid().ToString('N');Category=$Target.Category;StartedAt=(Get-Date).ToUniversalTime().ToString('o');Stage='Initialize';Status='FAIL';Reason=$null;DurationSeconds=0;Window=$null;Capture=$null}
    try {
        $attempt.Stage='Pre-capture confirmation'
        if ($Mode -eq 'Manual' -and !$TechnicianPageConfirmed) {throw 'Manual capture requires explicit technician confirmation of the requested page before collecting pixels'}
        $attempt.Stage='Runtime initialization'
        Initialize-CaptureRuntime
        $attempt.Stage='Source context / internal disk validation'
        $context=New-EvidenceContext $Record;$context.AllowTargetRegionFallback=[bool]$AllowTargetRegionFallback;$context.MaximizeWindow=($Target.Category -in @('SystemInformation','Activation','Display','DeviceManager') -or ($Mode -eq 'Automatic' -and $Target.Category -in @('CPU','Memory','Storage','GPU')));$context.TechnicianPageConfirmed=[bool]$TechnicianPageConfirmed
        if ($Target.Category -eq 'Storage' -and $null -eq $context.WindowsDiskNumber) {throw 'An internal Windows installation disk must be verified before storage capture'}
        $attempt.Stage='Launch'
        Write-CaptureStatus16 $Target.Category 'Opening or identifying utility'
        $candidateIssues=New-Object 'Collections.Generic.List[string]'
        $existing=@(Get-UtilityWindows $Target.Category ([IntPtr]::Zero) $candidateIssues)
        $attempt | Add-Member CandidateRejections $candidateIssues.ToArray() -Force
        $attempt | Add-Member InitialCandidateCount $existing.Count -Force
        if($Target.Category -in @('CPU','Memory','Storage','GPU') -and @($candidateIssues | Where-Object {$_ -match 'blocked by a modal'}).Count){throw 'Task Manager has a blocking modal dialog. Dismiss it manually, then retry the specific category.'}
        $window=$null
        if ($Target.Category -in @('CPU','Memory','Storage','GPU') -and $existing.Count -gt 1) {throw 'Ambiguous Task Manager windows; choose a single visible utility window before capture'}
        if ($Target.Category -in @('CPU','Memory','Storage','GPU') -and $existing.Count -eq 1) {$window=$existing[0]}
        else {
            $launched=Open-ScreenshotUtility $Target $Reports $StageRelative
            if($launched){$attempt | Add-Member LaunchProcessId $launched.Id -Force}
            if ($launched -and !$launched.HasExited) {
                $context.ExpectedProcessId=$launched.Id;$context.ExpectedCreated=[InspectionCapture]::ProcessCreation($launched.Id);$owned=($launched.Id -notin @($existing.ProcessId))
                if ($Target.Category -eq 'DeviceManager') {$context.LaunchProcessId=$launched.Id;$context.LaunchCreated=$context.ExpectedCreated;$script:DeviceManagerLaunch13=@{ProcessId=$launched.Id;Created=$context.ExpectedCreated}}
            }
        }
        $attempt | Add-Member UtilityOwned $owned -Force
        $attempt.Stage='Discovery'
        Write-CaptureStatus16 $Target.Category 'Waiting for the verified window'
        if (!$window) {
            $remaining=[int][math]::Floor($TimeoutSeconds-$watch.Elapsed.TotalSeconds)
            if ($remaining -lt 1) {throw 'Capture deadline exhausted before window discovery'}
            $discoverySeconds=[math]::Min(10,$remaining)
            if ($context.ExpectedProcessId) {$window=Wait-OwnedUtility $Target.Category $context $discoverySeconds}
            else {$window=Wait-VerifiedUtility $Target.Category $discoverySeconds}
        }
        $attempt.Window=$window
        if($context.TaskManagerHandoffFrom){$attempt | Add-Member SingleInstanceHandoffFrom $context.TaskManagerHandoffFrom -Force}
        $attempt | Add-Member ExpectedProcessCreated ([InspectionCapture]::ProcessCreation($window.ProcessId)) -Force
        $context.ExpectedProcessId=$window.ProcessId;$context.ExpectedCreated=[InspectionCapture]::ProcessCreation($window.ProcessId)
        $attempt.Stage='Navigation / page verification / capture'
        $remaining=[int][math]::Floor($TimeoutSeconds-$watch.Elapsed.TotalSeconds)
        if ($remaining -lt 1) {throw 'Capture deadline exhausted before navigation/capture'}
        $job=Start-WindowScreenshotJob ([IntPtr]$window.Handle) $Target.Category $Mode $Target.Process ([math]::Min(12,$remaining)) ([IntPtr]::Zero) $context
        Wait-ProductionCaptureWorker16 $job $attempt $watch $TimeoutSeconds
        Write-CaptureStatus16 $Target.Category 'Verifying screenshot'
        $image=Receive-WindowScreenshot $job
        $provenance=$script:LastCaptureProvenance13
        if (!$provenance -or $provenance.ProcessId -ne $window.ProcessId -or $provenance.ProcessCreated -ne $context.ExpectedCreated) {throw 'Capture provenance does not match selected process creation identity'}
        $privatePending=($Record.SchemaVersion -ge 5)
        $needsReview=($privatePending -or $provenance.RegionReviewRequired -or ($Mode -eq 'Manual' -and $Target.Category -in @('CPU','Memory','Storage','GPU')))
        $provenance | Add-Member ExpectedTargetDescription (Get-EvidenceExpectation $Target.Category $context) -Force
        if ($needsReview) {
            if ($provenance.RegionReviewRequired -and !$AllowTargetRegionFallback) {throw 'Region fallback was not explicitly enabled'}
            $attempt.Stage='Pre-retention page/privacy review'
            if ($DeferHumanReview -or $privatePending) {
                $memory=New-Object IO.MemoryStream
                try {$image.Save($memory,[Drawing.Imaging.ImageFormat]::Png);$pending=[pscustomobject]@{Png=[Convert]::ToBase64String($memory.ToArray());Provenance=$provenance;Category=$Target.Category;Mode=$Mode}} finally {$memory.Dispose()}
                $attempt.Status='REVIEW REQUIRED'
            } else {
                if (!(Show-TargetRegionRetentionReview $image $Target.Category ([bool]$provenance.RegionReviewRequired) $provenance.ExpectedTargetDescription)) {throw 'Image discarded before retention; technician did not approve requested page/privacy'}
                Confirm-ProductionImageReview $provenance
            }
        }
        if (!$pending) {
            $attempt.Stage='PNG finalization / decode / SHA-256 / manifest registration'
            $attempt.Capture=Register-ProductionScreenshot $Record $Reports $StageRelative $Target $image $Mode $context $provenance
            $attempt.Stage='Registered';$attempt.Status='PASS'
        }
    } catch {
        $attempt.Reason=$_.Exception.Message
        if ($attempt.Reason -match 'Capture stage ([^:]+):') {$attempt.Stage=$Matches[1]}
        $status=if ($attempt.Reason -match 'NOT SUPPORTED') {'NOT SUPPORTED'} else {'CAPTURE FAILED'}
        Set-EvidenceOutcome $Record.Screenshots $Target.Category $status ($attempt.Stage+': '+$attempt.Reason)
    } finally {
        if ($attempt.Status -eq 'FAIL') {Write-CaptureStatus16 $Target.Category ('Capture failed during '+$attempt.Stage)}
        else {Write-CaptureStatus16 $Target.Category 'Capture succeeded'}
        if ($image) {$image.Dispose()}
        if ($job) {Stop-Job $job -ErrorAction SilentlyContinue;Remove-Job $job -Force -ErrorAction SilentlyContinue}
        if ($CloseOwnedUtility -and $owned -and $launched) {
            try {if ([InspectionCapture]::ProcessCreation($launched.Id) -eq $context.ExpectedCreated) {$process=Get-Process -Id $launched.Id -ErrorAction Stop;$closed=$process.CloseMainWindow();if ($closed) {$closed=$process.WaitForExit(1500)};$attempt | Add-Member OwnedUtilityClosed $closed -Force}} catch {}
        }
        $watch.Stop();$attempt.DurationSeconds=[math]::Round($watch.Elapsed.TotalSeconds,2)
        if ($attempt.Status -eq 'FAIL') {
            $code=if ($attempt.Reason -match 'deadline|timed out') {'CAPTURE_TIMEOUT'}
                  elseif ($attempt.Reason -match 'identity mismatch|window changed') {'WINDOW_IDENTITY_MISMATCH'}
                  elseif ($attempt.Category -eq 'GPU' -and $attempt.Reason -match 'same-process unique sidebar binding=False') {'DEVICE_PAGE_PROOF_UNRESOLVED'}
                  elseif ($attempt.Stage -eq 'Page verification' -or $attempt.Reason -match 'Readiness failed') {'CAPTURE_VERIFICATION_FAILED'}
                  else {'CAPTURE_FAILED'}
            $attempt | Add-Member FailureCategory $code -Force
        }
        if (!$Record.PSObject.Properties['CaptureAttempts']) {$Record | Add-Member CaptureAttempts @()}
        $Record.CaptureAttempts+=@($attempt)
        try {$null=Write-ReportText $Reports ($StageRelative+'\Capture Diagnostics\'+$attempt.Id+'.json') ($attempt | ConvertTo-Json -Depth 20)} catch {$attempt.Reason=([string]$attempt.Reason+'; attempt log failed: '+$_.Exception.Message)}
    }
    if ($pending) {return [pscustomobject]@{Status='REVIEW REQUIRED';Attempt=$attempt;Pending=$pending}}
    return $attempt
}
function Update-InspectionProvenance($Record,$Reports=$null,$StageRelative=$null) {
    if (!$Record.DataOrigin -or $Record.DataOrigin -match '(?i)synthetic|fictional|mock') {return}
    $groups=@{SystemInformation='Identity';CPU='Cpu';Memory='Memory';Storage='Storage';GPU='Graphics';WindowsVersion='Windows';Activation='Windows';DeviceManager='Hardware';Display='Graphics';Battery='Battery';Security='Hardware';RemoteManagement='RemoteManagement'}
    $methods=@{
        Manufacturer='Win32_ComputerSystem.Manufacturer';Model='Win32_ComputerSystem.Model';Serial='Win32_BIOS.SerialNumber';ProductNumber='Win32_ComputerSystem.SystemSKUNumber';BIOSVersion='Win32_BIOS.SMBIOSBIOSVersion';BIOSDate='Win32_BIOS.ReleaseDate'
        Processor='Win32_Processor.Name';CPUManufacturer='Win32_Processor.Manufacturer';CPUCores='Win32_Processor.NumberOfCores';CPULogical='Win32_Processor.NumberOfLogicalProcessors'
        RAM='GetPhysicallyInstalledSystemMemory';RAMType='Win32_PhysicalMemory.SMBIOSMemoryType';RAMSpeed='Win32_PhysicalMemory.ConfiguredClockSpeed';RAMModules='Win32_PhysicalMemory.Capacity';RAMModuleCount='Win32_PhysicalMemory enumeration';RAMSlots='Win32_PhysicalMemoryArray';RAMUsable='Win32_OperatingSystem.TotalVisibleMemorySize';RAMUpgradeability='Manufacturer / technician verification required'
        Storage='Get-Disk + Get-PhysicalDisk + disk PnP ancestry';InternalDisks='Get-Disk + Win32_DiskDrive + PnP ancestry';WindowsDisk='Get-Partition Windows drive mapping';ExternalDisks='Disk bus / PnP ancestry classification';UnknownDisks='Disk classification evidence incomplete'
        GPUModels='Win32_VideoController.Name';VirtualGPU='Win32_VideoController names (virtual indicator)';GPUClassification='Independent GPU classification required'
        WindowsEdition='Win32_OperatingSystem.Caption';WindowsVersion='Windows CurrentVersion registry';WindowsBuild='Win32_OperatingSystem.BuildNumber';WindowsActivation='SoftwareLicensingProduct.LicenseStatus';ActivationVerification='Independent technician activation verification required'
        ProblemDevices='Win32_PnPEntity.ConfigManagerErrorCode';DisplayResolution='Win32_VideoController current resolution';InternalDisplay='Internal panel identification requires verification';MonitorEvidence='WmiMonitorID / WmiMonitorConnectionParams'
        BatteryManufacturer='powercfg battery XML Manufacturer';BatteryDesign='powercfg battery XML DesignCapacity';BatteryFullCharge='powercfg battery XML FullChargeCapacity';BatteryHealth='Validated full-charge / design capacity calculation';BatteryCycles='powercfg battery XML CycleCount';BatteryVerification='Independent battery/cycle verification required'
        TPM='CIM Win32_Tpm (root/cimv2/security/microsofttpm)';SecureBoot='Confirm-SecureBootUEFI';LocalManagement='Local CIM and enrollment registry presence only';ManualSetupObservations='Technician observation required';Autopilot='Cloud registration not queried'
    }
    foreach ($field in @($Record.ReviewFields)) {
        $group=$groups[$field.Category];if ($field.Key -eq 'LocalManagement') {$group='Management'}
        $result=@($Record.CollectionResults | Where-Object {$_.Name -eq $group}) | Select-Object -Last 1
        $observed=($Record.Raw.$group -ne $null)
        $method=if ($observed -and $methods.ContainsKey($field.Key)) {$methods[$field.Key]} elseif ($observed) {'Windows inventory: '+$group} else {'Not collected in this run'}
        if ($observed -and $field.ReportedValue -match '^(Not Available|Not Tested|NOT VERIFIED|RAM Unknown)$') {$method='Value unavailable in '+$group+' collection'}
        if ($field.Key -eq 'GPUClassification' -and $Record.Raw.Graphics.Topology.Status -eq 'Reported') {$method='DXCore IsHardware / IsIntegrated with PCI hardware-ID matching'}
        $timestamp=if ($result.CompletedAt -and $method -notmatch 'required|not queried') {$result.CompletedAt} else {'Not recorded'}
        if ($field.Category -eq 'RemoteManagement' -and $result) {$method='cmd.exe /d /c dsregcmd.exe /status; current process token';$timestamp=$result.CompletedAt}
        if ($field.Key -eq 'GPUClassification' -and $Record.Raw.Graphics.Topology.CollectedAt) {$timestamp=$Record.Raw.Graphics.Topology.CollectedAt}
        $entry=$Record.Screenshots.Entries | Where-Object {$_.Category -eq $field.Category}
        $references=@(foreach ($capture in @($entry.Captures)) {
            if ($null -eq $capture -or !$capture.CaptureValidated -or !$capture.SHA256) {continue}
            if ($Reports -and $StageRelative) {
                $path=Resolve-ReportPath $Reports ($StageRelative+'\'+$capture.File)
                if (!(Test-Path -LiteralPath $path) -or (Get-ReportHash $path).Hash -ne $capture.SHA256) {continue}
            }
            [pscustomobject]@{File=$capture.File;SHA256=$capture.SHA256;CapturedAt=$capture.CapturedAt;PageVerification=$capture.PageVerification;Status='Captured; final technician review required'}
        })
        if ($field.Category -eq 'Battery' -and $Reports -and $StageRelative -and $Record.BatteryEvidence) {
            foreach ($relative in @($Record.BatteryEvidence.Html,$Record.BatteryEvidence.Xml)) {
                if (!$relative) {continue};$path=Resolve-ReportPath $Reports ($StageRelative+'\'+$relative)
                if (Test-Path -LiteralPath $path -PathType Leaf) {$references+=@([pscustomobject]@{File=$relative;SHA256=(Get-ReportHash $path).Hash;CapturedAt=$timestamp;PageVerification='Native battery evidence';Status='Collected native artifact'})}
            }
        }
        $field | Add-Member CollectionMethod $method -Force
        $field | Add-Member ExpectedCollectionMethod $(if ($methods.ContainsKey($field.Key)) {$methods[$field.Key]} else {'Windows inventory group '+$group}) -Force
        $field | Add-Member CollectionStatus $(if ($result) {$result.Status} else {'Not attempted in this context'}) -Force
        $field | Add-Member CollectionWarning $result.Error -Force
        $field | Add-Member SourceUtility $group -Force
        $field | Add-Member CollectedAt $timestamp -Force
        $field | Add-Member EvidenceReferences $references -Force
        $field | Add-Member VerificationState $field.Status -Force
        $evidence=if ($references.Count) {(@($references | ForEach-Object {[IO.Path]::GetFileName($_.File)}) -join ', ')} elseif ($entry) {'No image: '+$entry.Status} else {'No retained image'}
        $note=$method+"`r`nUTC: "+$timestamp+"`r`nEvidence: "+$evidence
        if ($entry -and !$references.Count) {$note+="`r`nReason: "+$entry.Reason}
        if ($result.Error) {$note+="`r`nCollection warning: "+$result.Error}
        $field | Add-Member AutomaticProvenanceNote $note -Force
        $short= switch ($group) {'Identity' {'CIM identity'} 'Cpu' {'CIM CPU'} 'Memory' {if ($field.Key -eq 'RAM') {'Memory API'} else {'CIM memory'}} 'Storage' {'Disk APIs'} 'Graphics' {'CIM graphics'} 'Windows' {if ($field.Key -eq 'WindowsActivation') {'Licensing API'} elseif ($field.Key -eq 'WindowsVersion') {'Registry'} else {'CIM OS'}} 'Battery' {'Native battery'} 'Management' {'Local APIs'} default {'Windows API'}}
        if ($field.Key -eq 'GPUClassification' -and $method -like 'DXCore*') {$short='DXCore GPU'}
        if (!$observed) {$short='Not collected'} elseif ($method -like 'Value unavailable*') {$short='Unavailable'} elseif ($method -match 'required|not queried') {$short='Manual check'}
        $shortTime='not timed'
        if ($timestamp -ne 'Not recorded') {try {$shortTime=([datetimeoffset]$timestamp).ToUniversalTime().ToString('HH:mmZ')} catch {$shortTime='time unknown'}}
        $shortEvidence=if (!$references.Count) {'No PNG'} elseif ($references.Count -eq 1) {[IO.Path]::GetFileName($references[0].File)} else {$references.Count.ToString()+' files'}
        if ($field.Source -notlike 'Technician-entered*') {$field.Source=$method+'; timestamp '+$timestamp;$field.VerificationNote=$short+"`r`n"+$shortEvidence+' | '+$shortTime}

    }
}

function Confirm-ProductionImageReview($Provenance) {
    $Provenance | Add-Member TechnicianPageReviewed $true -Force
    $Provenance | Add-Member ReviewedAt ((Get-Date).ToUniversalTime().ToString('o')) -Force
    if ($Provenance.RegionReviewRequired) {
        $Provenance | Add-Member RegionFallbackConsent $true -Force
        $Provenance | Add-Member RegionContentReviewed $true -Force
    }
}
function Convert-PendingEvidenceImage($Base64) {
    if (!$Base64 -or $Base64.Length -gt 100MB) {throw 'Pending evidence exceeds image limit or is empty'}
    $stream=New-Object IO.MemoryStream (,[Convert]::FromBase64String($Base64))
    $image=$null
    try {$image=[Drawing.Image]::FromStream($stream,$true,$true);if ($image.Width -lt 100 -or $image.Height -lt 100 -or ([long]$image.Width*$image.Height) -gt 40000000) {throw 'Pending evidence dimensions invalid'};return New-Object Drawing.Bitmap $image}
    finally {if ($image) {$image.Dispose()};$stream.Dispose()}
}

function Ensure-DisplayEvidenceVisible([IntPtr]$Handle) {
    for ($attempt=0;$attempt -lt 5;$attempt++) {
        $root=[Windows.Automation.AutomationElement]::FromHandle($Handle)
        $nodes=$root.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)
        $labels=@($nodes | Where-Object {$_.Current.Name -eq 'Display resolution' -and $_.Current.ControlType -eq [Windows.Automation.ControlType]::Text})
        if ($labels.Count -eq 1 -and !$labels[0].Current.IsOffscreen) {return}
        if ($labels.Count -ne 1) {throw 'NOT SUPPORTED: unique Display resolution label unavailable'}
        $scrollItem=$null
        if ($labels[0].TryGetCurrentPattern([Windows.Automation.ScrollItemPattern]::Pattern,[ref]$scrollItem)) {$scrollItem.ScrollIntoView()}
        else {
            $parent=$labels[0];$scrolled=$false
            for ($level=0;$level -lt 12 -and $parent;$level++) {
                $scroll=$null
                if ($parent.TryGetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern,[ref]$scroll) -and $scroll.Current.VerticallyScrollable) {$scroll.Scroll([Windows.Automation.ScrollAmount]::NoAmount,[Windows.Automation.ScrollAmount]::LargeIncrement);$scrolled=$true;break}
                $parent=[Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($parent)
            }
            if (!$scrolled) {throw 'NOT SUPPORTED: Display resolution is offscreen with no accessible content scroll provider'}
        }
        Start-Sleep -Milliseconds 150
    }
    throw 'Display resolution did not become visible after bounded semantic scrolling'
}

function Get-EvidenceExpectation($Category,$Context) {
    switch ($Category) {
        'CPU' {return 'Performance > CPU; '+[string]$Context.CPUName}
        'Memory' {return ('Performance > Memory; '+$Context.MemorySummary)}
        'Storage' {return ('Performance > Disk '+$Context.WindowsDiskNumber+'; '+$Context.DiskModel+'; Windows installation disk')}
        'GPU' {return ('Performance > physical GPU; expected model among: '+(@($Context.GPUNames) -join '; ')+'; exclude virtual/remote adapters')}
        'WindowsVersion' {return ('About Windows; build '+$Context.WindowsBuild)}
        'SystemInformation' {return 'System Information > System Summary'}
        'DeviceManager' {return 'Device Manager device tree, not another MMC console'}
        default {return $Category+' page; no account sidebar or unrelated content'}
    }
}
