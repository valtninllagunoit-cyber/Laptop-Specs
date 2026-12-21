function New-EvidencePipe15([string]$Name) {
    if($PSVersionTable.PSVersion.Major -ge 6){Add-Type -AssemblyName System.IO.Pipes.AccessControl}
    $security=New-Object IO.Pipes.PipeSecurity
    $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User
    $security.SetAccessRuleProtection($true,$false)
    $security.AddAccessRule((New-Object IO.Pipes.PipeAccessRule $sid,([IO.Pipes.PipeAccessRights]::FullControl),([Security.AccessControl.AccessControlType]::Allow)))
    if($PSVersionTable.PSVersion.Major -ge 6){return [IO.Pipes.NamedPipeServerStreamAcl]::Create($Name,[IO.Pipes.PipeDirection]::InOut,1,[IO.Pipes.PipeTransmissionMode]::Byte,[IO.Pipes.PipeOptions]::Asynchronous,65536,65536,$security)}
    New-Object IO.Pipes.NamedPipeServerStream $Name,([IO.Pipes.PipeDirection]::InOut),1,([IO.Pipes.PipeTransmissionMode]::Byte),([IO.Pipes.PipeOptions]::Asynchronous),65536,65536,$security
}
function Write-EvidencePipeFrame15($Pipe,$Value) {
    $bytes=[Text.Encoding]::UTF8.GetBytes(($Value | ConvertTo-Json -Depth 8 -Compress))
    if($bytes.Length -gt 4MB){throw 'Evidence IPC frame exceeds limit'}
    $length=[BitConverter]::GetBytes([int]$bytes.Length);$Pipe.Write($length,0,4);$Pipe.Write($bytes,0,$bytes.Length);$Pipe.Flush()
}
function Read-EvidencePipeBytes15($Pipe,[int]$Length,[int]$Timeout=60000) {
    $bytes=New-Object byte[] $Length;$offset=0;$watch=[Diagnostics.Stopwatch]::StartNew()
    while($offset -lt $Length){$task=$Pipe.ReadAsync($bytes,$offset,$Length-$offset);$remaining=[math]::Max(1,$Timeout-[int]$watch.ElapsedMilliseconds);if(!$task.Wait($remaining)){throw 'Evidence IPC read timed out'};$read=$task.Result;if($read -le 0){throw 'Evidence IPC closed before frame completion'};$offset+=$read}
    return ,$bytes
}
function Read-EvidencePipeFrame15($Pipe,[int]$Timeout=60000) {
    $watch=[Diagnostics.Stopwatch]::StartNew()
    $prefix=Read-EvidencePipeBytes15 $Pipe 4 $Timeout;$length=[BitConverter]::ToInt32($prefix,0)
    if($length -le 0 -or $length -gt 4MB){throw 'Evidence IPC frame length invalid'}
    $remaining=$Timeout-[int]$watch.ElapsedMilliseconds
    if($remaining -le 0){throw 'Evidence IPC read timed out'}
    $bytes=Read-EvidencePipeBytes15 $Pipe $length $remaining
    [Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json
}
function Assert-RegistrationConsoleFrame16($Frame,[string]$Nonce,[int]$ProcessId) {
    if(!$Frame -or $Frame.Nonce -cne $Nonce -or $Frame.ProcessId -ne $ProcessId){throw 'Console frame identity mismatch'}
    if($Frame.State -eq 'ERROR'){
        $reason=switch ($Frame.Code) {
            'COMMAND_DECLINED' {'Technician cancelled the command prompt'}
            'CONFIRMATION_DECLINED' {'Technician declined or closed the console confirmation'}
            'OUTPUT_LIMIT' {'Console output exceeds the bounded evidence review limit'}
            default {'Dedicated console failed before it could deliver the expected frame'}
        }
        throw $reason
    }
}
function Test-RegistrationTerminalPage($VisibleText,$ExpectedText) {
    if([string]::IsNullOrWhiteSpace($ExpectedText)){return $false}
    return (([string]$VisibleText -replace '\s','').Contains(($ExpectedText -replace '\s','')))
}
function Select-RegistrationViewport164($Panes,$ExpectedText) {
    # Providers may expose the same visible viewport more than once. Collapse
    # only identical bounds AND visible text. Distinct split panes still fail.
    $regions=@{}
    foreach($pane in @($Panes)) {
        if(!$pane.Visible -or $pane.Width -le 0 -or $pane.Height -le 0) {continue}
        $key='{0},{1},{2},{3}' -f $pane.Left,$pane.Top,$pane.Width,$pane.Height
        if($regions.ContainsKey($key) -and $regions[$key].Text -cne $pane.Text) {return}
        $regions[$key]=$pane
    }
    if($regions.Count -ne 1) {return}
    $region=@($regions.Values)[0]
    if(Test-RegistrationTerminalPage $region.Text $ExpectedText) {return $region}
}
function Find-RegistrationTerminalPage($ExpectedText) {
    Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
    foreach($window in @([InspectionCapture]::Windows() | Select-Object -First 128)){
        try{
            if(![InspectionCapture]::IsWindowVisible($window) -or [InspectionCapture]::Class($window) -ne 'CASCADIA_HOSTING_WINDOW_CLASS'){continue}
            [uint32]$owner=0
            $null=[InspectionCapture]::GetWindowThreadProcessId($window,[ref]$owner)
            $imagePath=Get-ProcessImagePath $owner
            $packageRoot=[regex]::Escape((Join-Path $env:ProgramFiles 'WindowsApps'))
            if($imagePath -notmatch ('^'+$packageRoot+'\\Microsoft\.WindowsTerminal(?:Preview)?_[^\\]+_8wekyb3d8bbwe\\WindowsTerminal\.exe$')){continue}
            $root=[Windows.Automation.AutomationElement]::FromHandle($window)
            $condition=New-Object Windows.Automation.PropertyCondition ([Windows.Automation.AutomationElement]::IsTextPatternAvailableProperty),$true
            $panes=$root.FindAll([Windows.Automation.TreeScope]::Descendants,$condition)
            # Preserve split-session rejection while tolerating duplicate UIA
            # providers for the very same visible text viewport.
            $visible=@($panes | Where-Object {!$_.Current.IsOffscreen -and $_.Current.ProcessId -eq $owner})
            $viewports=@(foreach($pane in $visible){
                $pattern=$pane.GetCurrentPattern([Windows.Automation.TextPattern]::Pattern)
                $rectangle=$pane.Current.BoundingRectangle
                [pscustomobject]@{Visible=$true;Left=$rectangle.Left;Top=$rectangle.Top;Width=$rectangle.Width;Height=$rectangle.Height;Text=(($pattern.GetVisibleRanges() | ForEach-Object {$_.GetText(32768)}) -join "`n")}
            })
            if(Select-RegistrationViewport164 $viewports $ExpectedText){
                [pscustomobject]@{Handle=$window;Owner=$owner;Creation=[InspectionCapture]::ProcessCreation($owner)}
            }
        }catch{continue}
    }
}
function Select-UniqueRegistrationTerminal($Candidates) {
    $matches=@($Candidates | Where-Object {$_ -and $_.Handle -and $_.Owner -and $_.Creation})
    if($matches.Count -eq 1){return $matches[0]}
}
function Test-RegistrationCommandResult($Result) {
    return ($null -ne $Result.ExitCode -and $Result.ExitCode -eq 0 -and ![string]::IsNullOrWhiteSpace($Result.Text))
}
function Test-ConsoleBodyPixels16($Image) {
    # Window chrome is not evidence of rendered command output. A blank client
    # area with a painted title bar used to pass the generic window check.
    if($Image.Width -lt 100 -or $Image.Height -lt 120){return $false}
    $background=$Image.GetPixel(20,$Image.Height-40);$ink=0;$rows=0
    for($y=48;$y -lt [math]::Min($Image.Height-40,500);$y+=2){
        $rowInk=0
        for($x=20;$x -lt [math]::Min($Image.Width-40,1000);$x+=2){
            $pixel=$Image.GetPixel($x,$y)
            if(([math]::Abs([int]$pixel.R-$background.R)+[math]::Abs([int]$pixel.G-$background.G)+[math]::Abs([int]$pixel.B-$background.B)) -gt 100){$ink++;$rowInk++}
            if($rowInk -ge 12){break}
        }
        if($rowInk -ge 4){$rows++}
        if($ink -ge 40 -and $rows -ge 3){return $true}
    }
    return $false
}
function Test-ClassicConsoleVisiblePage16([IntPtr]$Handle,[string]$ExpectedText) {
    $root=[Windows.Automation.AutomationElement]::FromHandle($Handle)
    $condition=New-Object Windows.Automation.PropertyCondition ([Windows.Automation.AutomationElement]::IsTextPatternAvailableProperty),$true
    $nodes=@($root.FindAll([Windows.Automation.TreeScope]::Descendants,$condition))
    if(!$nodes.Count){$pattern=$null;if($root.TryGetCurrentPattern([Windows.Automation.TextPattern]::Pattern,[ref]$pattern)){$nodes=@($root)}}
    $panes=@(foreach($node in $nodes){
        if($node.Current.IsOffscreen){continue}
        $pattern=$node.GetCurrentPattern([Windows.Automation.TextPattern]::Pattern);$r=$node.Current.BoundingRectangle
        [pscustomobject]@{Visible=$true;Left=$r.Left;Top=$r.Top;Width=$r.Width;Height=$r.Height;Text=(($pattern.GetVisibleRanges()|ForEach-Object{$_.GetText(32768)}) -join "`n")}
    })
    return [bool](Select-RegistrationViewport164 $panes $ExpectedText)
}
function Get-RegistrationConsoleIdentity16([IntPtr]$Handle,$Frame,$ChildId,$Creation,$ExpectedHostId,$ExpectedHostCreation) {
    [uint32]$owner=0
    $null=[InspectionCapture]::GetWindowThreadProcessId($Handle,[ref]$owner)
    $image=''
    if($owner){try{$image=Get-ProcessImagePath $owner}catch{}}
    $hostStable=($ExpectedHostId -gt 0 -and [InspectionCapture]::ProcessCreation($ExpectedHostId) -eq $ExpectedHostCreation -and (Get-ProcessImagePath $ExpectedHostId) -ieq (Join-Path $env:WINDIR 'System32\conhost.exe'))
    # Console HWNDs can report the allocating client, not the rendering host.
    # Accept that compatibility behavior ONLY for this authenticated, sole
    # PowerShell child of this still-live dedicated conhost, never an arbitrary shell.
    $ownedClient=($hostStable -and $owner -eq $ChildId -and $image -ieq (Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'))
    $facts=[pscustomobject]@{ChildCreation=[InspectionCapture]::ProcessCreation($ChildId);Visible=[InspectionCapture]::IsWindowVisible($Handle);Class=[InspectionCapture]::Class($Handle);Executable=$image;OwnedClientWindow=$ownedClient}
    $errorText=Test-ConsoleHost16 $Frame $facts $ChildId $Creation
    if(!$errorText -and (!$hostStable -or (!$ownedClient -and $owner -ne $ExpectedHostId))){$errorText='Visible console is not associated with the owned dedicated host/client; capture rejected'}
    [pscustomobject]@{Owner=$owner;Creation=if($owner -and !$errorText){[InspectionCapture]::ProcessCreation($owner)};Error=$errorText;Visible=$facts.Visible;Class=$facts.Class;Executable=$image;ConsoleProcesses=@($Frame.ConsoleProcesses);ChildIdentityStable=($facts.ChildCreation -eq $Creation);DedicatedHostStable=$hostStable;OwnedClientWindow=$ownedClient}
}
# Pure: console host argument prefix by Windows build. Windows 11 (22000+) suppresses the default-terminal
# handoff so the page stays in the owned classic console; earlier builds have no handoff and no such switch.
function Get-ConsoleHostPrefix50([int]$Build) {
    if($Build -ge 22000){'-ForceNoHandoff -- '}else{''}
}
function Invoke-ConsoleRegistrationCapture15($Record,$Reports,$StageRelative,[bool]$Assisted=$false) {
    Initialize-CaptureRuntime
    $name='LaptopEvidence-'+[guid]::NewGuid().ToString('N');$nonce=[guid]::NewGuid().ToString('N');$pipe=$null;$child=$null;$consoleHost=$null;$pending=@();$pageHashes=@{}
    $clock=[Diagnostics.Stopwatch]::StartNew()
    $diagnostic=[pscustomobject]@{Id=[guid]::NewGuid().ToString('N');Category='RemoteManagement';StartedAt=(Get-Date).ToUniversalTime().ToString('o');Stage='Private console startup';Status='STARTED';Reason=$null;Context='Actual process token only; normal-user workplace state is not independently queried';Pages=0;DurationSeconds=0;ConnectedAfterSeconds=$null;CommandFrameAfterSeconds=$null}
    try {
        $pipe=New-EvidencePipe15 $name;$connection=$pipe.BeginWaitForConnection($null,$null)
        $hostScript=Join-Path $PSScriptRoot 'RegistrationConsoleHost15.ps1'
        $arguments='-NoLogo -NoProfile -ExecutionPolicy Bypass -File "'+$hostScript+'" -PipeName '+$name+' -Nonce '+$nonce
        if($Assisted){$arguments+=' -Assisted'}
        if(!('InspectionConsoleSession' -as [type])){Add-Type -Path (Join-Path $PSScriptRoot 'ConsoleSessionNative.cs')}
        # Explicit classic console host avoids an ambiguous shared Windows Terminal pane.
        # No Windows default-terminal setting is changed.
        $powershell="$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe"
        # Alpha 5.0: "-ForceNoHandoff --" exists only in the Windows 11 console host (default-terminal handoff).
        # Windows 10 conhost treats it as the program to run, so PowerShell never started on the Intel NUC
        # (19045; three 20 s pipe timeouts). Windows 10 has no handoff, so a plain command line is equivalent.
        $diagnostic | Add-Member ConsoleHostArguments (Get-ConsoleHostPrefix50 ([Environment]::OSVersion.Version.Build)) -Force
        $consoleHost=Start-Process -FilePath "$env:WINDIR\System32\conhost.exe" -ArgumentList ((Get-ConsoleHostPrefix50 ([Environment]::OSVersion.Version.Build))+'"'+$powershell+'" '+$arguments) -WorkingDirectory ([Environment]::CurrentDirectory) -WindowStyle Normal -PassThru
        $consoleHostCreated=[InspectionCapture]::ProcessCreation($consoleHost.Id)
        # Fail fast with the console host's exit code instead of waiting out the deadline when it never started PowerShell.
        $connected=$false;$waited=[Diagnostics.Stopwatch]::StartNew()
        while(!$connected -and $waited.ElapsedMilliseconds -lt 20000){
            $connected=$connection.AsyncWaitHandle.WaitOne(250)
            if(!$connected -and $consoleHost.HasExited){throw ('Dedicated console host exited (code '+$consoleHost.ExitCode+') before PowerShell connected; Windows build '+[Environment]::OSVersion.Version.Build)}
        }
        if(!$connected){throw ('Dedicated PowerShell console did not connect within deadline; Windows build '+[Environment]::OSVersion.Version.Build)};$pipe.EndWaitForConnection($connection)
        $peer=[InspectionConsoleSession]::Peer($pipe.SafePipeHandle.DangerousGetHandle())
        $peerProcess=Get-CimInstance Win32_Process -Filter ('ProcessId='+$peer) -OperationTimeoutSec 3 -ErrorAction Stop
        if(!$peerProcess -or $peerProcess.ParentProcessId -ne $consoleHost.Id -or (Get-ProcessImagePath $peer) -ine $powershell -or [InspectionCapture]::ProcessCreation($consoleHost.Id) -ne $consoleHostCreated){throw 'Dedicated console pipe peer is not the owned PowerShell child'}
        $child=Get-Process -Id $peer -ErrorAction Stop
        $created=[InspectionCapture]::ProcessCreation($child.Id)
        $diagnostic.ConnectedAfterSeconds=[math]::Round($clock.Elapsed.TotalSeconds,3)
        $traceConsole=$null -ne (Get-Command Write-WorkerStage -CommandType Function -ErrorAction SilentlyContinue)
        if($traceConsole){Write-WorkerStage 'Console peer verified to command response'}
        $diagnostic.Stage=if($Assisted){'Waiting for technician command entry and execution'}else{'Waiting for dsregcmd execution'}
        $initial=Read-EvidencePipeFrame15 $pipe
        Assert-RegistrationConsoleFrame16 $initial $nonce $child.Id
        $diagnostic.CommandFrameAfterSeconds=[math]::Round($clock.Elapsed.TotalSeconds,3)
        if($initial.State -ne 'COMMAND' -or [InspectionCapture]::ProcessCreation($child.Id) -ne $created){throw 'Actual dsregcmd console provenance failed'}
        if(!$script:ConsoleOriginalText15){$script:ConsoleOriginalText15=@{}}
        $script:ConsoleOriginalText15[$Record.InspectionId]=[pscustomobject]@{Text=$initial.Text;ExitCode=$initial.ExitCode;Privilege=$initial.Privilege;CollectedAt=$initial.CollectedAt}
        $diagnostic | Add-Member ExitCode $initial.ExitCode
        if(!(Test-RegistrationCommandResult $initial)){throw 'dsregcmd did not return successful command output'}
        Write-EvidencePipeFrame15 $pipe @{Action='NEXT';Nonce=$nonce}
        $expectedPage=1
        $pageCount=0
        while($true){
            if($traceConsole -and ($expectedPage -eq 1 -or $expectedPage -le $pageCount)){Write-WorkerStage ("Console verification and capture page "+$expectedPage)}
            $diagnostic.Stage=if($Assisted -and $expectedPage -eq 1){'Waiting for console page and technician confirmation'}else{'Waiting for console page'}
            $frame=Read-EvidencePipeFrame15 $pipe
            Assert-RegistrationConsoleFrame16 $frame $nonce $child.Id
            if($frame.State -eq 'DONE'){
                if(!$pageCount -or $expectedPage -ne ($pageCount+1)){throw 'Console ended before all verified pages arrived'}
                break
            }
            if($frame.Page -ne $expectedPage -or ($pageCount -and $frame.PageCount -ne $pageCount)){throw 'Console page sequence mismatch'}
            $handle=[IntPtr][long]$frame.Handle
            $diagnostic.Stage='Console hosting / ownership verification'
            $console=Get-RegistrationConsoleIdentity16 $handle $frame $child.Id $created $consoleHost.Id $consoleHostCreated
            # Diagnostic facts contain no command text or account information.
            $diagnostic | Add-Member ConsoleIdentity $console -Force
            $hostError=$console.Error
            if($frame.State -ne 'READY' -or [string]::IsNullOrWhiteSpace($frame.PageText)){throw 'Command page frame is invalid'}
            if($Assisted -and !$frame.TechnicianConfirmed){throw 'Technician confirmation missing'}
            $terminal=$null
            if($hostError){
                if($hostError -notlike 'Terminal/pseudoconsole*'){throw $hostError}
                for($attempt=0;$attempt -lt 12 -and !$terminal;$attempt++){
                    $terminal=Select-UniqueRegistrationTerminal @(Find-RegistrationTerminalPage $frame.PageText)
                    if(!$terminal){Start-Sleep -Milliseconds 250}
                }
                if(!$terminal){throw 'No unique Windows Terminal pane exposes the current command page. Use Technician-Assisted Remote Management Capture and maximize the dedicated console.'}
                $handle=[IntPtr]$terminal.Handle
            }
            if($frame.PageCount -lt 1 -or $frame.PageCount -gt 64 -or $frame.Page -lt 1 -or $frame.Page -gt $frame.PageCount){throw 'Console page count exceeds supported bounded review'}
            $pageCount=$frame.PageCount
            $diagnostic.Stage='Capturing verified console page'
            $image=$null
            try {
                $method='PrintWindow: verified PowerShell console'
                if($terminal){
                    $null=[InspectionCapture]::Foreground($handle)
                    $image=[InspectionCapture]::Region($handle,$true)
                    $after=Select-UniqueRegistrationTerminal @(Find-RegistrationTerminalPage $frame.PageText)
                    if(!$after -or $after.Handle -ne $handle -or $after.Owner -ne $terminal.Owner -or $after.Creation -ne $terminal.Creation){throw 'Windows Terminal pane changed during capture'}
                    $method='Verified target-region CopyFromScreen: Windows Terminal command pane'
                }else{
                    for($paintAttempt=0;$paintAttempt -lt 10 -and !$image;$paintAttempt++){
                        if(!(Test-ClassicConsoleVisiblePage16 $handle $frame.PageText)){Start-Sleep -Milliseconds 100;continue}
                        Start-Sleep -Milliseconds 150
                        $candidate=$null
                        try{$candidate=[InspectionCapture]::Window($handle);if((Test-ConsoleBodyPixels16 $candidate) -and (Test-ClassicConsoleVisiblePage16 $handle $frame.PageText)){$image=$candidate;$candidate=$null}}finally{if($candidate){$candidate.Dispose()}}
                    }
                    if(!$image){throw 'Actual console page did not produce stable visible command pixels within the paint deadline; no blank screenshot accepted'}
                    $afterConsole=Get-RegistrationConsoleIdentity16 $handle $frame $child.Id $created $consoleHost.Id $consoleHostCreated
                    if($afterConsole.Error -or $afterConsole.Owner -ne $console.Owner -or $afterConsole.Creation -ne $console.Creation){throw 'Dedicated console identity changed during capture'}
                }
                if([InspectionCapture]::ProcessCreation($child.Id) -ne $created){throw 'Command process changed during capture'}
                $memory=New-Object IO.MemoryStream;try{$image.Save($memory,[Drawing.Imaging.ImageFormat]::Png);$png=[Convert]::ToBase64String($memory.ToArray())}finally{$memory.Dispose()}
                $sha=[Security.Cryptography.SHA256]::Create();try{$pageHash=[BitConverter]::ToString($sha.ComputeHash([Convert]::FromBase64String($png))).Replace('-','')}finally{$sha.Dispose()}
                if($pageHashes.ContainsKey($pageHash)){throw 'Console returned duplicate pixels for distinct page identities; no stale screenshot accepted'}
                $pageHashes[$pageHash]=$true
                $p=[pscustomobject]@{Source='Verified PowerShell console';CaptureMethod=$method;Command='dsregcmd /status';RegistrationScope='Device-local registration and current-token user workplace indicators are distinct; no Autopilot cloud or actual MDM enrollment proof';Category='RemoteManagement';PageVerified=$true;ConsoleVerified=$true;ProcessId=$child.Id;ProcessCreated=$created;Handle=$handle.ToInt64();Privilege=$initial.Privilege;CapturedAt=(Get-Date).ToUniversalTime().ToString('o');Page=$frame.Page;PageCount=$frame.PageCount;RegionReviewRequired=($method -like '*CopyFromScreen*');RegionFallbackConsent=($method -like '*CopyFromScreen*');RegionContentReviewed=$false;PrivacyHints=@('Original dsregcmd output can contain account and device identifiers')}
                $p | Add-Member ExitCode $initial.ExitCode
                if($frame.PageRole -notin @('PrimaryRegistration','AdditionalRegistration','SupplementalDiagnostics')){throw 'Console presentation role is invalid'}
                $p | Add-Member PageRole $frame.PageRole
                $p | Add-Member Sections @($frame.Sections)
                $p | Add-Member TechnicianConfirmed ([bool]$Assisted)
                $p | Add-Member EvidenceLabel $(if($Assisted){'Technician-assisted Remote Management console'}else{'Automatically verified Remote Management console'})
                if($terminal){$p | Add-Member TerminalOwnerProcessId $terminal.Owner;$p | Add-Member TerminalOwnerCreation $terminal.Creation}
                $pending+=@([pscustomobject]@{Category='RemoteManagement';Png=$png;Provenance=$p;Mode=$(if($Assisted){'Manual'}else{'Automatic'})})
                $diagnostic.Pages=$pending.Count
            }finally{if($image){$image.Dispose()}}
            Write-EvidencePipeFrame15 $pipe @{Action='NEXT';Nonce=$nonce}
            $expectedPage++
        }
        $diagnostic.Status='REVIEW REQUIRED';$diagnostic.Stage='Genuine console pages await privacy review'
        [pscustomobject]@{Status='REVIEW REQUIRED';PendingBatch=$pending}
    }catch{
        $diagnostic.Status='FAIL'
        $diagnostic.Reason=$_.Exception.Message
        $category = if ($diagnostic.Reason -match 'IPC') {'REMOTE_MANAGEMENT_IPC_FAILURE'}
                    elseif ($diagnostic.Stage -eq 'Console hosting / ownership verification') {'REMOTE_CONSOLE_VERIFICATION_FAILED'}
                    else {'REMOTE_COMMAND_OR_STARTUP_FAILED'}
        $diagnostic | Add-Member FailureCategory $category -Force
        [pscustomobject]@{Status='FAIL';Reason=($diagnostic.Stage+': '+$diagnostic.Reason);PendingBatch=@()}
    }
    finally{
        if($pipe){$pipe.Dispose()}
        $diagnostic.DurationSeconds=[math]::Round($clock.Elapsed.TotalSeconds,3)
        try{$null=Write-ReportText $Reports ($StageRelative+'/Capture Diagnostics/Console-'+$diagnostic.Id+'.json') ($diagnostic | ConvertTo-Json -Depth 6)}catch{Write-Warning ('Console diagnostic write failed: '+$_.Exception.Message)}
        if($child -and !$child.HasExited){try{if([InspectionCapture]::ProcessCreation($child.Id) -eq $created){$null=$child.CloseMainWindow();if(!$child.WaitForExit(1000)){$child.Kill()}}}catch{}}
        if($consoleHost -and !$consoleHost.HasExited){try{if([InspectionCapture]::ProcessCreation($consoleHost.Id) -eq $consoleHostCreated){$null=$consoleHost.CloseMainWindow()}}catch{}}
    }
}
function Save-ConsoleOriginal15($Record,$Reports,$StageRelative,[bool]$Consent) {
    if(!$script:ConsoleOriginalText15 -or !$script:ConsoleOriginalText15.ContainsKey($Record.InspectionId)){return}
    if($Consent){$e=$script:ConsoleOriginalText15[$Record.InspectionId];$relative='Raw Data/PowerShell-dsregcmd-'+[guid]::NewGuid().ToString('N').Substring(0,8)+'.txt';$null=Write-ReportText $Reports ($StageRelative+'/'+$relative) $e.Text;$Record | Add-Member ConsoleRawEvidence ([pscustomobject]@{File=$relative;SHA256=(Get-ReportHash (Resolve-ReportPath $Reports ($StageRelative+'/'+$relative))).Hash;Privilege=$e.Privilege;ExitCode=$e.ExitCode;Consent='Explicit full raw output retention consent';CollectedAt=$e.CollectedAt}) -Force}
    $script:ConsoleOriginalText15.Remove($Record.InspectionId)
}
