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
function Get-RegistrationConsoleIdentity16([IntPtr]$Handle,$Frame,$ChildId,$Creation) {
    [uint32]$owner=0
    $null=[InspectionCapture]::GetWindowThreadProcessId($Handle,[ref]$owner)
    $image=''
    if($owner){try{$image=Get-ProcessImagePath $owner}catch{}}
    $facts=[pscustomobject]@{ChildCreation=[InspectionCapture]::ProcessCreation($ChildId);Visible=[InspectionCapture]::IsWindowVisible($Handle);Class=[InspectionCapture]::Class($Handle);Executable=$image}
    $errorText=Test-ConsoleHost16 $Frame $facts $ChildId $Creation
    [pscustomobject]@{Owner=$owner;Creation=if($owner -and !$errorText){[InspectionCapture]::ProcessCreation($owner)};Error=$errorText}
}
function Invoke-ConsoleRegistrationCapture15($Record,$Reports,$StageRelative,[bool]$Assisted=$false) {
    Initialize-CaptureRuntime
    $name='LaptopEvidence-'+[guid]::NewGuid().ToString('N');$nonce=[guid]::NewGuid().ToString('N');$pipe=$null;$child=$null;$pending=@()
    $clock=[Diagnostics.Stopwatch]::StartNew()
    $diagnostic=[pscustomobject]@{Id=[guid]::NewGuid().ToString('N');Category='RemoteManagement';StartedAt=(Get-Date).ToUniversalTime().ToString('o');Stage='Private console startup';Status='STARTED';Reason=$null;Context='Actual process token only; normal-user workplace state is not independently queried';Pages=0;DurationSeconds=0;ConnectedAfterSeconds=$null;CommandFrameAfterSeconds=$null}
    try {
        $pipe=New-EvidencePipe15 $name;$connection=$pipe.BeginWaitForConnection($null,$null)
        $hostScript=Join-Path $PSScriptRoot 'RegistrationConsoleHost15.ps1'
        $arguments='-NoLogo -NoProfile -ExecutionPolicy Bypass -File "'+$hostScript+'" -PipeName '+$name+' -Nonce '+$nonce
        if($Assisted){$arguments+=' -Assisted'}
        $child=Start-Process -FilePath "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList $arguments -WindowStyle Normal -PassThru
        $created=[InspectionCapture]::ProcessCreation($child.Id)
        if(!$connection.AsyncWaitHandle.WaitOne(20000)){throw 'Dedicated PowerShell console did not connect within deadline'};$pipe.EndWaitForConnection($connection)
        $diagnostic.ConnectedAfterSeconds=[math]::Round($clock.Elapsed.TotalSeconds,3)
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
            $console=Get-RegistrationConsoleIdentity16 $handle $frame $child.Id $created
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
                    try{$image=[InspectionCapture]::Window($handle)}catch{$null=[InspectionCapture]::Foreground($handle);$image=[InspectionCapture]::Region($handle,$true);$method='Verified target-region CopyFromScreen: owned PowerShell console'}
                    $afterConsole=Get-RegistrationConsoleIdentity16 $handle $frame $child.Id $created
                    if($afterConsole.Error -or $afterConsole.Owner -ne $console.Owner -or $afterConsole.Creation -ne $console.Creation){throw 'Dedicated console identity changed during capture'}
                }
                if([InspectionCapture]::ProcessCreation($child.Id) -ne $created){throw 'Command process changed during capture'}
                $memory=New-Object IO.MemoryStream;try{$image.Save($memory,[Drawing.Imaging.ImageFormat]::Png);$png=[Convert]::ToBase64String($memory.ToArray())}finally{$memory.Dispose()}
                $p=[pscustomobject]@{Source='Verified PowerShell console';CaptureMethod=$method;Command='dsregcmd /status';RegistrationScope='Device-local registration and current-token user workplace indicators are distinct; no Autopilot cloud or actual MDM enrollment proof';Category='RemoteManagement';PageVerified=$true;ConsoleVerified=$true;ProcessId=$child.Id;ProcessCreated=$created;Handle=$handle.ToInt64();Privilege=$initial.Privilege;CapturedAt=(Get-Date).ToUniversalTime().ToString('o');Page=$frame.Page;PageCount=$frame.PageCount;RegionReviewRequired=($method -like '*CopyFromScreen*');RegionFallbackConsent=($method -like '*CopyFromScreen*');RegionContentReviewed=$false;PrivacyHints=@('Original dsregcmd output can contain account and device identifiers')}
                $p | Add-Member ExitCode $initial.ExitCode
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
    }
}
function Save-ConsoleOriginal15($Record,$Reports,$StageRelative,[bool]$Consent) {
    if(!$script:ConsoleOriginalText15 -or !$script:ConsoleOriginalText15.ContainsKey($Record.InspectionId)){return}
    if($Consent){$e=$script:ConsoleOriginalText15[$Record.InspectionId];$relative='Raw Data/PowerShell-dsregcmd-'+[guid]::NewGuid().ToString('N').Substring(0,8)+'.txt';$null=Write-ReportText $Reports ($StageRelative+'/'+$relative) $e.Text;$Record | Add-Member ConsoleRawEvidence ([pscustomobject]@{File=$relative;SHA256=(Get-ReportHash (Resolve-ReportPath $Reports ($StageRelative+'/'+$relative))).Hash;Privilege=$e.Privilege;ExitCode=$e.ExitCode;Consent='Explicit full raw output retention consent';CollectedAt=$e.CollectedAt}) -Force}
    $script:ConsoleOriginalText15.Remove($Record.InspectionId)
}
