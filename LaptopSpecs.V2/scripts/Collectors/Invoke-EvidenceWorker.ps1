param([Parameter(Mandatory=$true)][ValidatePattern('^LaptopSpecsHybrid-[a-f0-9]{32}$')][string]$PipeName,
      [Parameter(Mandatory=$true)][ValidatePattern('^[a-f0-9]{32}$')][string]$Nonce)
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
$scripts=Join-Path $PSScriptRoot '..\Legacy\Scripts'
. (Join-Path $scripts 'Core.ps1')
. (Join-Path $scripts 'ScreenshotCapture.ps1')
. (Join-Path $scripts 'Battery.ps1')
. (Join-Path $PSScriptRoot 'AdvancedDisplay3.ps1')
$pipe=New-Object IO.Pipes.NamedPipeClientStream '.', $PipeName, ([IO.Pipes.PipeDirection]::InOut)
$pipe.Connect(10000)
$request=Read-EvidencePipeFrame15 $pipe 10000
if($request.Nonce -cne $Nonce -or $request.SchemaVersion -ne 1){throw 'Invalid evidence request contract'}
$watch=[Diagnostics.Stopwatch]::StartNew();$job=$null
$pages=@();$artifacts=@();$failure=$null;$native=$null
$tracePath=$null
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
    Initialize-CaptureRuntime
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
        $raw=$script:ConsoleOriginalText15[$record.InspectionId]
        if($raw){$artifacts+=@([pscustomobject]@{Name='dsregcmd-status.txt';Category='Remote Management';Bytes=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($raw|ConvertTo-Json -Depth 5)));Description='Sensitive original command output and token context; separate retention review required'})}
        if($result.Status -ne 'REVIEW REQUIRED'){throw $result.Reason}
        Write-WorkerStage 'Console ownership, command context, genuine page capture' 'Completed'
    } elseif($category -eq 'Battery'){
        Write-WorkerStage 'Native battery report generation'
        $null=New-Item -ItemType Directory -Path (Join-Path $folder 'capture\Raw Data')
        $native=Invoke-NativeBatteryReport @{Reports=$folder;StageRelative='capture'}
        Write-WorkerStage 'Native battery report generation' 'Completed'
        $html=Join-Path $folder 'capture\Battery Report.html';$xml=Join-Path $folder 'capture\Raw Data\Battery Report.xml'
        foreach($path in @($html,$xml)){if(Test-Path -LiteralPath $path){$artifacts+=@([pscustomobject]@{Name=[IO.Path]::GetFileName($path);Category='Battery';Bytes=[Convert]::ToBase64String([IO.File]::ReadAllBytes($path));Description='Sensitive native powercfg report; separate retention review required'})}}
        if($native.HtmlExitCode -ne 0 -or !(Test-Path -LiteralPath $html)){throw 'Native battery HTML generation failed; supporting artifacts remain in Working'}
        $record|Add-Member BatteryEvidence @{Html='Battery Report.html'}
        $record|Add-Member NativeReportArtifacts @([pscustomobject]@{File='Battery Report.html';SHA256=(Get-ReportHash -LiteralPath $html -Algorithm SHA256).Hash})
        Write-WorkerStage 'Native viewer discovery, source hash, HTML verification and pixels'
        $result=Invoke-NativeBatteryCapture15 $record $folder 'capture'
        Write-WorkerStage 'Native viewer discovery, source hash, HTML verification and pixels' 'Completed'
        $pages=@($result.PendingBatch)
        if(!$pages.Count){throw 'No genuine native battery report screenshot returned'}
    } elseif($category -eq 'Display') {
        Write-WorkerStage 'Advanced Display launch and discovery'
        $null=Start-Process 'ms-settings:display-advanced'
        function Read-AdvancedDisplayProof([IntPtr]$Handle){
            $root=[Windows.Automation.AutomationElement]::FromHandle($Handle)
            $names=@($root.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)|Where-Object {!$_.Current.IsOffscreen}|ForEach-Object {$_.Current.Name})
            Get-AdvancedDisplayFields3 $names
        }
        function Invoke-AdvancedDisplayNavigation([IntPtr]$Handle) {
            $root=[Windows.Automation.AutomationElement]::FromHandle($Handle)
            # Invoke only a unique semantic navigation target in this verified Settings window.
            $links=@($root.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)|Where-Object {!$_.Current.IsOffscreen -and $_.Current.Name -match '^Advanced display(?: settings)?$' -and $_.Current.IsEnabled})
            $invokable=@(foreach($link in $links){$pattern=$null;if($link.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern,[ref]$pattern)){[pscustomobject]@{Element=$link;Pattern=$pattern}}})
            if($invokable.Count -eq 1){$invokable[0].Pattern.Invoke();return}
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
        for($i=0;$i -lt 16;$i++){
            $candidates=@(Get-UtilityWindows Display)
            $ready=@(foreach($candidate in $candidates){try{$proof=Read-AdvancedDisplayProof ([IntPtr]$candidate.Handle);if($proof){[pscustomobject]@{Window=$candidate;Proof=$proof}}}catch{$last=$_.Exception.Message}})
            if($ready.Count -gt 1){throw 'Multiple verified Advanced Display pages; close the duplicate Settings page and retry'}
            if($ready.Count -eq 1){$window=$ready[0].Window;$before=$ready[0].Proof;break}
            if($candidates.Count -eq 1){try{$null=Restore-VerifiedUtility Display $candidates[0];Invoke-AdvancedDisplayNavigation ([IntPtr]$candidates[0].Handle)}catch{$last=$_.Exception.Message}}
            Start-Sleep -Milliseconds 300
        }
        if(!$window){throw ('Advanced Display readiness failed: '+$last+'; eligible Settings windows='+$candidates.Count)}
        $window=Restore-VerifiedUtility Display $window
        [InspectionCapture]::Maximize([IntPtr]$window.Handle)
        Start-Sleep -Milliseconds 200
        $before=Read-AdvancedDisplayProof ([IntPtr]$window.Handle)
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
            try{$image.Save($memory,[Drawing.Imaging.ImageFormat]::Png);$pages=@([pscustomobject]@{Png=[Convert]::ToBase64String($memory.ToArray());Provenance=@{Category='Display';PageVerified=$true;ProcessId=$window.ProcessId;ProcessCreated=$created;Handle=$window.Handle;CaptureMethod='PrintWindow: genuine Advanced Display settings';DisplayProof=$before}})}finally{$memory.Dispose()}
        }finally{$image.Dispose()}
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
                Match-GpuEntries15 @($context.GpuDevices) @($mapping.Entries) $mapping.Window
                $device=@($context.GpuDevices|Where-Object {$_.DeviceId -ceq $request.Target.Id})
                if($device.Count -ne 1 -or $null -eq $device[0].TaskManagerIndex){throw 'GPU has no unique verified sidebar model/index association; use technician-assisted capture for this device'}
                $context.GPUIndex=$device[0].TaskManagerIndex;$context.GpuSidebarBinding=$device[0].GpuSidebarBinding
            }
        }
        $target=Get-Phase12Targets|Where-Object {$_.Category -eq $category}
        Write-WorkerStage 'Utility discovery'
        $windows=@(Get-UtilityWindows $category)
        if($category -eq 'Activation' -or !$windows.Count){$launch=Open-ScreenshotUtility $target $folder 'capture'}
        $window=if($windows.Count -eq 1){$windows[0]}elseif($windows.Count -gt 1){throw 'Multiple verified utility windows; no arbitrary target selected'}else{Wait-VerifiedUtility $category 10}
        $context.ExpectedProcessId=$window.ProcessId;$context.ExpectedCreated=[InspectionCapture]::ProcessCreation($window.ProcessId)
        Write-WorkerStage 'Window identification' 'Verified'
        $job=Start-WindowScreenshotJob ([IntPtr]$window.Handle) $category $request.Mode $target.Process 12 ([IntPtr]::Zero) $context
        $jobWatch=[Diagnostics.Stopwatch]::StartNew();$seen=0
        while($job.State -notin @('Completed','Failed','Stopped')){
            $messages=@($job.ChildJobs[0].Information|Where-Object {$_.Tags -contains 'LaptopSpecsCaptureStage'})
            while($seen -lt $messages.Count){Write-WorkerStage ([string]$messages[$seen++].MessageData)}
            if($jobWatch.Elapsed.TotalSeconds -ge 30){throw 'Utility capture worker deadline exceeded'}
            $null=Wait-Job $job -Timeout 1
        }
        $messages=@($job.ChildJobs[0].Information|Where-Object {$_.Tags -contains 'LaptopSpecsCaptureStage'})
        while($seen -lt $messages.Count){Write-WorkerStage ([string]$messages[$seen++].MessageData)}
        if($job.State -ne 'Completed'){throw ('Capture worker failed: '+$job.ChildJobs[0].JobStateInfo.Reason.Message)}
        $page=Receive-Job $job -ErrorAction Stop
        if(!$page.Png -or !$page.Provenance){throw 'Capture returned no genuine window pixels/provenance'}
        $pages=@($page)
        Write-WorkerStage 'Window/page/device boundary verification' 'Completed'
    }
    Write-WorkerStage 'In-memory PNG transfer to C# decoder and SHA-256 verifier'
} catch {$failure=$_.Exception.Message;try{Write-WorkerStage 'Capture attempt' 'Failed'}catch{}}
finally {if($job){Stop-Job $job -ErrorAction SilentlyContinue;Remove-Job $job -Force -ErrorAction SilentlyContinue}}
$reply=@{SchemaVersion=1;Nonce=$Nonce;TargetId=$request.Target.Id;Category=$request.Target.Category;Error=$failure;Seconds=$watch.Elapsed.TotalSeconds;Pages=@($pages);Artifacts=@($artifacts);NativeObservations=$native;PreflightVerified=([bool]$request.PreflightOnly -and !$failure)}
$payload=[Text.Encoding]::UTF8.GetBytes(($reply|ConvertTo-Json -Depth 32 -Compress))
if($payload.Length -gt 96MB){throw 'Capture response exceeds bounded IPC limit'}
try{$prefix=[BitConverter]::GetBytes([int]$payload.Length);$pipe.Write($prefix,0,4);$pipe.Write($payload,0,$payload.Length);$pipe.Flush()}finally{$pipe.Dispose()}
