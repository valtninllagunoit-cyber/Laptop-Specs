param([Parameter(Mandatory=$true)][ValidatePattern('^LaptopSpecsHybrid-[a-f0-9]{32}$')][string]$PipeName,
      [Parameter(Mandatory=$true)][ValidatePattern('^[a-f0-9]{32}$')][string]$Nonce,
      [ValidateRange(10,180)][int]$StandbySeconds=10)
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
$scripts=Join-Path $PSScriptRoot '..\Legacy\Scripts'
. (Join-Path $scripts 'Core.ps1')
. (Join-Path $scripts 'ScreenshotCapture.ps1')
. (Join-Path $scripts 'Battery.ps1')
. (Join-Path $PSScriptRoot 'AdvancedDisplay3.ps1')
$pipe=New-Object IO.Pipes.NamedPipeClientStream '.', $PipeName, ([IO.Pipes.PipeDirection]::InOut)
$pipe.Connect(10000)
# Alpha 4.8: preparation that needs no request (hash-verified helper, capture assemblies) runs before the request is
# read, so a standby worker is ready when its turn comes. It opens no window and touches no desktop. A failure is
# reported in the response exactly as before.
$prepWatch=[Diagnostics.Stopwatch]::StartNew();$preparation=$null
try{
    $captureHash='__FRAMEWORK_CAPTURE_SHA256__'
    if($PSVersionTable.PSVersion.Major -eq 5 -and $captureHash -cmatch '^[0-9A-F]{64}$'){
        $binary=[IO.File]::ReadAllBytes((Join-Path $scripts 'LaptopSpecs.Capture.dll'))
        $sha=[Security.Cryptography.SHA256]::Create()
        try{$actual=[BitConverter]::ToString($sha.ComputeHash($binary)).Replace('-','')}finally{$sha.Dispose()}
        if($actual -cne $captureHash){throw 'Framework capture helper hash mismatch. Verify the original release media before retrying.'}
        $assembly=[Reflection.Assembly]::Load($binary)
        foreach($class in 'InspectionCapture','InspectionAccessibility','InspectionConsoleSession','InspectionVolumeIdentity'){
            if(($class -as [type]).Assembly -ne $assembly){throw "Framework helper type binding failed for $class"}
        }
    }
    Initialize-CaptureRuntime
}catch{$preparation=$_.Exception.Message}
$preparationSeconds=$prepWatch.Elapsed.TotalSeconds
$request=Read-EvidencePipeFrame15 $pipe ($StandbySeconds*1000)
if($request.Nonce -cne $Nonce -or $request.SchemaVersion -ne 1){throw 'Invalid evidence request contract'}
$watch=[Diagnostics.Stopwatch]::StartNew();$job=$null
$pages=@();$artifacts=@();$failure=$null;$native=$null
$tracePath=$null
function Test-NewWindow41 {
    try{
        return [bool]($launch -and $window -and !$windows.Count -and !$launch.HasExited -and
            $launch.StartTime.ToUniversalTime() -ge $launchTime -and $launch.Id -eq $window.ProcessId -and
            $launch.MainWindowHandle.ToInt64() -eq $window.Handle -and (Test-UtilityWindowIdentity $category $window $launch.Id))
    }catch{return $false}
}
function Write-WorkerStage([string]$Stage,[string]$State='Started'){
    if(!$tracePath){return}
    Assert-PortableOutputAnchor $folder
    $event=[ordered]@{TimeUtc=[datetime]::UtcNow.ToString('o');Category=$request.Target.Category;TargetId=$request.Target.Id;Mode=$request.Mode;Stage=$Stage;State=$State;ElapsedSeconds=[math]::Round($watch.Elapsed.TotalSeconds,3)}
    [IO.File]::AppendAllText($tracePath,($event|ConvertTo-Json -Compress)+[Environment]::NewLine,(New-Object Text.UTF8Encoding $false))
}
try {
    $allowed=@('CPU','Memory','Storage','GPU','System Information','Windows Activation','Display','Battery','Remote Management')
    if($request.Target.Category -notin $allowed){throw 'Unsupported hybrid capture category'}
    if($request.Mode -notin @('Automatic','Manual')){throw 'Unsupported capture mode'}
    if($request.Mode -eq 'Manual' -and !$request.TechnicianConfirmed){throw 'Explicit technician page confirmation required'}
    if($preparation){throw $preparation}
    $category=switch($request.Target.Category){'System Information'{'SystemInformation'} 'Windows Activation'{'Activation'} 'Remote Management'{'RemoteManagement'} default{$request.Target.Category}}
    $folder=[IO.Path]::GetFullPath($request.Workspace)
    if(!(Test-Path -LiteralPath $folder -PathType Container)){throw 'Private working directory is unavailable'}
    if($request.OutputVolumeIdentity -notmatch '^\\\\\?\\Volume\{[0-9a-fA-F-]{36}\}\\$'){throw 'Expected output volume identity is missing or malformed; no utility launched'}
    Register-PortableOutputAnchor $folder $request.OutputVolumeIdentity
    Assert-PortableOutputAnchor $folder
    if([Environment]::CurrentDirectory.TrimEnd('\') -ine $folder.TrimEnd('\')){throw 'Capture worker must execute in its isolated request workspace, outside the self-contained runtime directory'}
    if(!$request.PreflightOnly){$tracePath=Join-Path $folder 'capture-trace.jsonl'}
    Write-WorkerStage 'Worker runtime initialization' 'Completed'
    $record=[pscustomobject]@{InspectionId=$request.InspectionId;ApplicationPrivilege=$(if((New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){'Administrator'}else{'Standard user'})}
    if($request.PreflightOnly){
        # Same initialization and identity guard; no utility, files, pixels or command collection.
    } elseif($category -eq 'RemoteManagement'){
        Write-WorkerStage $(if($request.Mode -eq 'Manual'){'Dedicated console / technician command and confirmation'}else{'Dedicated console discovery and command execution'})
        $result=Invoke-ConsoleRegistrationCapture15 $record $folder 'capture' ([bool]($request.Mode -eq 'Manual'))
        $pages=@($result.PendingBatch)
        # Alpha 5.0: the original-text store exists only after the console connected. Indexing it when the console never
        # started threw "Cannot index into a null array" and replaced the real failure reason (Intel NUC, Windows 10).
        $raw=if($script:ConsoleOriginalText15){$script:ConsoleOriginalText15[$record.InspectionId]}else{$null}
        if($raw){$artifacts+=@([pscustomobject]@{Name='dsregcmd-status.txt';Category='Remote Management';Bytes=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($raw|ConvertTo-Json -Depth 5)));Description='Sensitive original command output and token context; separate retention review required'})}
        if($result.Status -ne 'REVIEW REQUIRED'){throw $result.Reason}
        Write-WorkerStage 'Console ownership, command context, genuine page capture' 'Completed'
    } elseif($category -eq 'Battery'){
        Write-WorkerStage 'Native battery report generation'
        $null=New-Item -ItemType Directory -Path (Join-Path $folder 'capture\Raw Data')
        $native=Invoke-NativeBatteryReport @{Reports=$folder;StageRelative='capture'}
        Write-WorkerStage ('Native battery report generation HTML '+$native.HtmlExitCode+' XML '+$native.XmlExitCode+' packs '+@($native.Batteries).Count) $native.Status
        $html=Join-Path $folder 'capture\Battery Report.html';$xml=Join-Path $folder 'capture\Raw Data\Battery Report.xml'
        foreach($path in @($html,$xml)){if((Test-Path -LiteralPath $path) -and (Get-Item -LiteralPath $path).Length -gt 0){$artifacts+=@([pscustomobject]@{Name=[IO.Path]::GetFileName($path);Category='Battery';Bytes=[Convert]::ToBase64String([IO.File]::ReadAllBytes($path));Description='Sensitive native powercfg report; separate retention review required'})}}
        if($native.HtmlExitCode -eq -2){throw 'Battery HTML provider timed out. Retry Missing.'}
        if(!$native.HtmlAvailable){throw ('Native battery HTML generation failed (exit '+$native.HtmlExitCode+'). Check powercfg access and Retry Missing.')}
        # A report with no packs is useful evidence. Verify its actual Installed
        # batteries section even if XML has no measurements or failed separately.
        $record|Add-Member BatteryEvidence @{Html='Battery Report.html'}
        $record|Add-Member NativeReportArtifacts @([pscustomobject]@{File='Battery Report.html';SHA256=(Get-ReportHash -LiteralPath $html -Algorithm SHA256).Hash})
        Write-WorkerStage 'Native viewer discovery, source hash, HTML verification and pixels'
        try{$result=Invoke-NativeBatteryCapture15 $record $folder 'capture'}
        catch{throw ('Battery report generated but screenshot capture failed. '+$_.Exception.Message)}
        if((Get-ReportHash -LiteralPath $html -Algorithm SHA256).Hash -ne $record.NativeReportArtifacts[0].SHA256){throw 'Native battery report changed during capture'}
        $native|Add-Member -NotePropertyName VerifiedSection -NotePropertyValue $result.Section
        Write-WorkerStage ('Verified native battery section '+$result.Section) 'Completed'
        $pages=@($result.PendingBatch)
        if(!$pages.Count){throw 'No genuine native battery report screenshot returned'}
    } elseif($category -eq 'Display') {
        Write-WorkerStage 'Advanced Display launch and discovery'
        $windows=@(Get-UtilityWindows Display)
        $launchTime=[datetime]::UtcNow
        Open-SettingsPage42 'ms-settings:display-advanced'
        Write-WorkerStage 'Advanced Display link dispatched' 'Completed'
        function Read-AdvancedDisplayProof([IntPtr]$Handle){
            $root=[Windows.Automation.AutomationElement]::FromHandle($Handle)
            $sample=Get-ReadinessNodes44 $root
            $names=@(foreach($node in $sample.Nodes){
                if($sample.Cached){$info=$node.Cached}else{$info=$node.Current}
                if(!$info.IsOffscreen){$info.Name}
            })
            Get-AdvancedDisplayFields3 $names
        }
        function Invoke-AdvancedDisplayNavigation([IntPtr]$Handle) {
            $root=[Windows.Automation.AutomationElement]::FromHandle($Handle)
            # Invoke only a unique semantic navigation target in this verified Settings window.
            $links=@($root.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)|Where-Object {$_.Current.Name -match '^Advanced display(?: settings)?$' -and $_.Current.IsEnabled})
            $invokable=@(foreach($link in $links){$pattern=$null;if($link.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern,[ref]$pattern)){[pscustomobject]@{Element=$link;Pattern=$pattern}}})
            if($invokable.Count -eq 1){
                $scroll=$null
                if($invokable[0].Element.Current.IsOffscreen){
                    if(!$invokable[0].Element.TryGetCurrentPattern([Windows.Automation.ScrollItemPattern]::Pattern,[ref]$scroll)){return}
                    $scroll.ScrollIntoView()
                }
                $invokable[0].Pattern.Invoke();return
            }
            # Already-open Advanced display may have collapsed display information.
            $expandable=@(foreach($node in $root.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)){
                if(!$node.Current.IsOffscreen -and $node.Current.Name -match '^(Display information|Internal Display|Display \d)'){
                    $pattern=$null;if($node.TryGetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern,[ref]$pattern) -and $pattern.Current.ExpandCollapseState -eq [Windows.Automation.ExpandCollapseState]::Collapsed){$pattern}
                }
            })
            if($expandable.Count -eq 1){$expandable[0].Expand()}
        }
        $before=$null
        Write-WorkerStage 'Advanced Display navigation and signal identity verification'
        $last='No verified Settings window';$window=$null
        $readyClock=[Diagnostics.Stopwatch]::StartNew()
        $nextNavigation=600
        while($readyClock.Elapsed.TotalSeconds -lt 15){
            $candidates=@(Get-UtilityWindows Display)
            $ready=@(foreach($candidate in $candidates){try{$proof=Read-AdvancedDisplayProof ([IntPtr]$candidate.Handle);if($proof){[pscustomobject]@{Window=$candidate;Proof=$proof}}}catch{$last=$_.Exception.Message}})
            if($ready.Count -gt 1){throw 'Multiple verified Advanced Display pages; close the duplicate Settings page and retry'}
            if($ready.Count -eq 1){$window=$ready[0].Window;$before=$ready[0].Proof;break}
            if($candidates.Count -eq 1 -and $readyClock.ElapsedMilliseconds -ge $nextNavigation){
                $nextNavigation=$readyClock.ElapsedMilliseconds+1400
                try{$candidate=Restore-VerifiedUtility Display $candidates[0];[InspectionCapture]::Maximize([IntPtr]$candidate.Handle);Invoke-AdvancedDisplayNavigation ([IntPtr]$candidate.Handle)}catch{$last=$_.Exception.Message}
            }
            Start-Sleep -Milliseconds 220
        }
        if(!$window){
            $facts='no Settings window'
            if($candidates.Count -eq 1){try{$facts=Get-DisplayPageFacts50 ([Windows.Automation.AutomationElement]::FromHandle([IntPtr]$candidates[0].Handle))}catch{$facts='page facts unavailable ('+$_.Exception.GetType().Name+')'}}
            throw ('Advanced Display readiness failed: '+$last+'; eligible Settings windows='+$candidates.Count+'; '+$facts)
        }
        $window=Restore-VerifiedUtility Display $window
        [InspectionCapture]::Maximize([IntPtr]$window.Handle)
        # Single: Settings numbers are never inferred from GDI names; verify the only shown display
        # against the native adapter and desktop mode. Label: map the native Settings label to the
        # chooser's own number. LegacyNumber/absent: Alpha 4.2 behavior without native identities.
        $displayContext=$request.Target.Context
        $selection=[string]$displayContext.DisplaySelection
        $screen=[int]$displayContext.DisplayNumber
        if($selection -eq 'Label'){
            Write-WorkerStage 'Advanced Display chooser options'
            $screen=Select-ScreenNumberByLabel46 @(Get-AdvancedScreenOptions46 ([IntPtr]$window.Handle)) ([string]$displayContext.ExpectedLabel)
        }
        Write-WorkerStage 'Advanced Display identity and stability'
        $before=$null;$selectionAttempted=$false;$sample='';$last='Settings display identity unavailable'
        for($step=0;$step -lt 24;$step++){
            Start-Sleep -Milliseconds 200
            try{$sample=Read-AdvancedDisplayProof ([IntPtr]$window.Handle)}catch{$before=$null;$last=$_.Exception.Message;continue}
            $current=@(Get-ProofDisplayNumbers46 $sample)
            $needsSelection=switch($selection){
                'Single' {$false}
                'Label' {!($current.Count -eq 1 -and $current[0] -eq $screen)}
                default {$screen -gt 0 -and !(Test-SelectedScreen4 $sample $screen)}
            }
            if($needsSelection){
                $before=$null;$last=('Settings Display '+$screen+' is not the selected display')
                if(!$selectionAttempted -and $step -ge 2){
                    Select-AdvancedScreen4 ([IntPtr]$window.Handle) $screen
                    $selectionAttempted=$true
                }
                continue
            }
            if($selection -in 'Single','Label'){
                $problem=Test-DisplayExpectation46 $sample $displayContext
                if($problem){$before=$null;$last=$problem;continue}
                $screen=@(Get-ProofDisplayNumbers46 $sample)[0]
            }
            if($sample -ceq $before){break}
            $before=$sample
        }
        if($step -ge 24){throw ('Requested display did not become stable: '+$last+'. Settings shows: '+(Get-DisplayProofSummary46 $sample)+'. Check the selected screen and retry.')}
        $created=[InspectionCapture]::ProcessCreation($window.ProcessId)
        $settingsCreated=if($window.SettingsProcessId){[InspectionCapture]::ProcessCreation($window.SettingsProcessId)}else{0}
        Write-WorkerStage 'Settings window identification' 'Verified'
        if([string]::IsNullOrWhiteSpace($before)){throw 'Advanced Display identity/signal fields are unavailable'}
        Write-WorkerStage 'Advanced Display navigation and signal identity verification' 'Verified'
        Write-WorkerStage 'Screenshot pixels'
        $image=[InspectionCapture]::Window([IntPtr]$window.Handle)
        try{
            $fresh=Get-CaptureWindowDescription ([IntPtr]$window.Handle)
            if(!(Test-UtilityWindowIdentity Display $fresh) -or $fresh.ProcessId -ne $window.ProcessId -or $fresh.SettingsProcessId -ne $window.SettingsProcessId -or [InspectionCapture]::ProcessCreation($fresh.ProcessId) -ne $created -or ($settingsCreated -and [InspectionCapture]::ProcessCreation($fresh.SettingsProcessId) -ne $settingsCreated) -or (Read-AdvancedDisplayProof ([IntPtr]$window.Handle)) -cne $before){throw 'Advanced Display window, hosted Settings process or active display changed around capture'}
            $memory=New-Object IO.MemoryStream
            try{$image.Save($memory,[Drawing.Imaging.ImageFormat]::Png);$pages=@([pscustomobject]@{Png=[Convert]::ToBase64String($memory.ToArray());Provenance=@{Category='Display';PageVerified=$true;ProcessId=$window.ProcessId;ProcessCreated=$created;Handle=$window.Handle;CaptureMethod='PrintWindow: genuine Advanced Display settings';DisplayProof=$before;DisplayNumber=$screen;DisplaySelection=$(if($selection){$selection}else{'Unspecified'})}})}finally{$memory.Dispose()}
        }finally{$image.Dispose()}
        foreach($page in $pages){$page.Provenance | Add-Member -NotePropertyName Owned41 -NotePropertyValue (Test-NewWindow41) -Force}
        Write-WorkerStage 'Post-capture Settings/display identity and PNG encoding' 'Completed'
    } else {
        $context=@{SchemaVersion=6;GpuEvidencePolicyVersion=17;AllowTargetRegionFallback=$false;MaximizeWindow=$true;TechnicianPageConfirmed=[bool]$request.TechnicianConfirmed}
        foreach($p in $request.Target.Context.PSObject.Properties){$context[$p.Name]=$p.Value}
        if($category -eq 'GPU'){
            Write-WorkerStage 'GPU index/model mapping'
            if($request.Mode -eq 'Manual'){
                if($null -eq $request.AssistedIndex -or $request.AssistedIndex -lt 0){throw 'Technician must attest to a GPU Performance index'}
                $context.GPUIndex=[int]$request.AssistedIndex
            }else{
                $mapping=Find-PerformanceMapping16
                # Save the actual mapping observations for diagnosis. Never turn
                # missing/offscreen/ambiguous accessibility into an assumed index.
                [pscustomobject]@{Stage='GPU index/model mapping';Window=$mapping.Window;Entries=@($mapping.Entries);CapturedAt=[datetime]::UtcNow.ToString('o');VerificationUnchanged=$true} |
                    ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $folder 'gpu-mapping-observation.json') -Encoding UTF8
                # Alpha 5.0: with only the generic Microsoft Basic Display Adapter driver, Task Manager may expose no GPU page.
                # Say exactly that; it is a property of the installed driver, not a navigation fault.
                if([bool]$context.GenericDisplayDriver -and !@($mapping.Entries|Where-Object {$_.Kind -eq 'GPU'}).Count){
                    # Alpha 5.1: a capability statement, not a navigation fault. The alternative below still runs.
                    throw 'CAPABILITY UNAVAILABLE: Task Manager shows no GPU performance page while Windows uses the generic Microsoft Basic Display Adapter driver (no vendor graphics driver installed). The graphics hardware ID is listed in the report.'
                }
                Match-GpuEntries15 @($context.GpuDevices) @($mapping.Entries) $mapping.Window
                $device=@($context.GpuDevices|Where-Object {$_.DeviceId -ceq $request.Target.Id})
                if($device.Count -ne 1 -or $null -eq $device[0].TaskManagerIndex){throw 'GPU has no unique verified sidebar model/index association; use technician-assisted capture for this device'}
                $context.GPUIndex=$device[0].TaskManagerIndex;$context.GpuSidebarBinding=$device[0].GpuSidebarBinding
            }
        }
        $target=Get-Phase12Targets|Where-Object {$_.Category -eq $category}
        Write-WorkerStage 'Utility discovery'
        $windows=@(Get-UtilityWindows $category)
        $launchTime=[datetime]::UtcNow
        if($category -eq 'Activation'){
            Open-SettingsPage42 'ms-settings:activation'
            Write-WorkerStage 'Activation link dispatched' 'Completed'
            $windows=@(Get-UtilityWindows Activation)
        }
        elseif(!$windows.Count){$launch=Open-ScreenshotUtility $target $folder 'capture'}
        $window=if($windows.Count -eq 1){$windows[0]}elseif($windows.Count -gt 1){throw 'Multiple verified utility windows; no arbitrary target selected'}else{Wait-VerifiedUtility $category 10}
        $context.ExpectedProcessId=$window.ProcessId;$context.ExpectedCreated=[InspectionCapture]::ProcessCreation($window.ProcessId)
        Write-WorkerStage 'Window identification' 'Verified'
        # The entire V2 process already has a C# deadline and isolated working directory.
        $context.Supervised41=$true
        $context.Owned41=Test-NewWindow41
        try{$page=Start-WindowScreenshotJob ([IntPtr]$window.Handle) $category $request.Mode $target.Process 12 ([IntPtr]::Zero) $context}
        catch{
            # Alpha 5.2: one bounded relaunch, only of the Task Manager this worker started, only for the Windows 10 case
            # where the expanded view stays unexposed in the process that expanded it (NUC 5a0000000003). The first
            # failure is kept in the image provenance and in the reason if the relaunch also fails.
            $first=$_.Exception.Message
            if($request.Mode -ne 'Automatic' -or !(Test-TaskManagerRelaunchCase52 $first $category) -or !(Test-NewWindow41)){throw}
            Write-WorkerStage 'Task Manager relaunch after compact expansion'
            if(!(Close-OwnedTaskManager52 $window.ProcessId $context.ExpectedCreated)){throw ($first+' Relaunch skipped: the Task Manager this inspection opened did not close within 3 s.')}
            if(@(Get-UtilityWindows $category).Count){throw ($first+' Relaunch skipped: another Task Manager window is open.')}
            $launchTime=[datetime]::UtcNow;$windows=@()
            $launch=Open-ScreenshotUtility $target $folder 'capture'
            $window=Wait-VerifiedUtility $category 10
            $context.ExpectedProcessId=$window.ProcessId;$context.ExpectedCreated=[InspectionCapture]::ProcessCreation($window.ProcessId)
            $context.Owned41=Test-NewWindow41
            Write-WorkerStage 'Window identification after relaunch' 'Verified'
            try{$page=Start-WindowScreenshotJob ([IntPtr]$window.Handle) $category $request.Mode $target.Process 12 ([IntPtr]::Zero) $context}
            catch{throw ($_.Exception.Message+' (after one Task Manager relaunch; first attempt: '+$first+')')}
            $page.Provenance | Add-Member -NotePropertyName TaskManagerRelaunched -NotePropertyValue $true -Force
            $page.Provenance | Add-Member -NotePropertyName FirstAttemptFailure -NotePropertyValue $first -Force
            Write-WorkerStage 'Task Manager relaunch after compact expansion' 'Completed'
        }
        # Alpha 5.2: System Information also identifies the processor. Record the row only when it is visible in the
        # verified window and names the collected CPU, so the report can cite this image for processor identity.
        if($category -eq 'SystemInformation' -and $page.Provenance){
            $processor=$null
            try{$processor=Get-ProcessorRow52 @((Get-AutomaticReadiness ([IntPtr]$window.Handle)).AccessibleNames) ([string]$request.Target.Context.CPUName)}catch{}
            $page.Provenance | Add-Member -NotePropertyName ProcessorShown -NotePropertyValue $processor -Force
        }
        if(!$page.Png -or !$page.Provenance){throw 'Capture returned no genuine window pixels/provenance'}
        $pages=@($page)
        Write-WorkerStage 'Window/page/device boundary verification' 'Completed'
    }
    Write-WorkerStage 'In-memory PNG transfer to C# decoder and SHA-256 verifier'
} catch {$failure=$_.Exception.Message;try{Write-WorkerStage 'Capture attempt' 'Failed'}catch{}}
finally {
    if($failure -and (Test-NewWindow41)){try{$null=$launch.CloseMainWindow()}catch{}}
}
# Alpha 5.1: automatic alternative evidence. Only after the primary page failed, only in automatic mode, only for GPU
# when Task Manager cannot offer its page (vendor-driver failures keep the existing primary re-enumeration; the sheet
# must name the planned adapter) and for Display when exactly one display is active. One screenshot; the
# primary reason is kept beside it. A failed alternative keeps both reasons so Retry Missing can try again.
$alternativeTarget=$request.Target
if($failure -and !$request.PreflightOnly -and $request.Mode -eq 'Automatic' -and !$pages.Count -and $failure -notmatch 'output volume|Private working directory|Capture worker must execute|hash mismatch' -and
   (($alternativeTarget.Category -eq 'GPU' -and $failure.StartsWith('CAPABILITY UNAVAILABLE:')) -or ($alternativeTarget.Category -eq 'Display' -and [string]$alternativeTarget.Context.DisplaySelection -eq 'Single'))){
    try{
        Write-WorkerStage 'Alternative evidence: Display adapter properties'
        $alternative=Invoke-AdapterPropertiesCapture51 $alternativeTarget.Category $alternativeTarget.Id $alternativeTarget.Label $failure
        $pages=@($alternative);$failure=$null
        Write-WorkerStage 'Alternative evidence: Display adapter properties' 'Completed'
    }catch{
        $failure=$failure.TrimEnd()+' Alternative evidence (Display adapter properties) failed: '+$_.Exception.Message
        try{Write-WorkerStage 'Alternative evidence: Display adapter properties' 'Failed'}catch{}
    }
}
# Alpha 5.2: Windows Activation Status. When the Settings page cannot be captured, the read-only slmgr /xpr message box
# (drawn by Windows Script Host) is the alternative. The structured licensing query is separate and unaffected.
if($failure -and !$request.PreflightOnly -and $request.Mode -eq 'Automatic' -and !$pages.Count -and $alternativeTarget.Category -eq 'Windows Activation' -and
   $failure -notmatch 'output volume|Private working directory|Capture worker must execute|hash mismatch'){
    try{
        Write-WorkerStage 'Alternative evidence: Windows licensing dialog'
        $alternative=Invoke-LicensingDialogCapture52 $alternativeTarget.Id $failure
        $pages=@($alternative);$failure=$null
        Write-WorkerStage 'Alternative evidence: Windows licensing dialog' 'Completed'
    }catch{
        $failure=$failure.TrimEnd()+' Alternative evidence (Windows licensing dialog) failed: '+$_.Exception.Message
        try{Write-WorkerStage 'Alternative evidence: Windows licensing dialog' 'Failed'}catch{}
    }
}
$reply=@{SchemaVersion=1;Nonce=$Nonce;TargetId=$request.Target.Id;Category=$request.Target.Category;Error=$failure;Seconds=$watch.Elapsed.TotalSeconds;Pages=@($pages);Artifacts=@($artifacts);NativeObservations=$native;PreparationSeconds=$preparationSeconds;PreflightVerified=([bool]$request.PreflightOnly -and !$failure)}
$payload=[Text.Encoding]::UTF8.GetBytes(($reply|ConvertTo-Json -Depth 32 -Compress))
if($payload.Length -gt 96MB){throw 'Capture response exceeds bounded IPC limit'}
try{$prefix=[BitConverter]::GetBytes([int]$payload.Length);$pipe.Write($prefix,0,4);$pipe.Write($payload,0,$payload.Length);$pipe.Flush()}finally{$pipe.Dispose()}
