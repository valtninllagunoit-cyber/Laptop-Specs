param([Parameter(Mandatory=$true)][string]$Executable,[Parameter(Mandatory=$true)][string]$SessionRoot,[Parameter(Mandatory=$true)][string]$ResultDirectory,[switch]$StartInspection,[string]$CaptureCategory,[switch]$GpuValidation)
$ErrorActionPreference='Stop'
if(Test-Path -LiteralPath $SessionRoot){throw 'A new isolated session directory is required'}
$null=New-Item -ItemType Directory -Path $ResultDirectory -Force
$pipeName='LaptopSpecsTest-'+[guid]::NewGuid().ToString('N')
$token=[Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(32)).ToLowerInvariant()
function Request([string]$Command,[string]$Id=$null){
    $client=[IO.Pipes.NamedPipeClientStream]::new('.',$pipeName,[IO.Pipes.PipeDirection]::InOut,[IO.Pipes.PipeOptions]::Asynchronous)
    try{
        $client.Connect(10000)
        $bytes=[Text.Encoding]::UTF8.GetBytes((@{Token=$token;Command=$Command;Id=$Id}|ConvertTo-Json -Compress))
        $client.Write([BitConverter]::GetBytes($bytes.Length));$client.Write($bytes);$client.Flush()
        $deadline=[Threading.CancellationTokenSource]::new(20000)
        try{
            $header=[byte[]]::new(4);$null=$client.ReadExactlyAsync($header,$deadline.Token).AsTask().GetAwaiter().GetResult()
            $length=[BitConverter]::ToInt32($header);if($length -le 0 -or $length -gt 2MB){throw 'Invalid local automation response'}
            $reply=[byte[]]::new($length);$null=$client.ReadExactlyAsync($reply,$deadline.Token).AsTask().GetAwaiter().GetResult()
        }finally{$deadline.Dispose()}
        $result=[Text.Encoding]::UTF8.GetString($reply)|ConvertFrom-Json
        if(!$result.Ok){throw ('Automation rejected: '+$result.Error)}
        return $result.Result
    }finally{$client.Dispose()}
}
$start=[Diagnostics.ProcessStartInfo]::new((Resolve-Path -LiteralPath $Executable).Path)
$start.UseShellExecute=$false;$start.WorkingDirectory=Split-Path $start.FileName -Parent
foreach($arg in @('--test-session','--authorize-private-staging','--session-root',[IO.Path]::GetFullPath($SessionRoot),'--automation-pipe',$pipeName,'--automation-token',$token,'--automation-controller',[string]$PID)){$start.ArgumentList.Add($arg)}
$app=[Diagnostics.Process]::Start($start)
try{
    $state=Request status
    if(@($state).Count -ne 1){throw 'Status transport returned extra objects'}
    $state|ConvertTo-Json -Depth 8|Set-Content (Join-Path $ResultDirectory 'Initial-State.json')
    if($StartInspection){
        if($CaptureCategory){Request collect-specifications|Out-Null}else{Request start|Out-Null}
        $clock=[Diagnostics.Stopwatch]::StartNew()
        do{
            Start-Sleep -Seconds 2;$state=Request status
            [pscustomobject]@{At=(Get-Date).ToUniversalTime().ToString('o');Busy=$state.Busy;Status=$state.Status;Progress=$state.ProgressSummary}|ConvertTo-Json -Compress|Add-Content (Join-Path $ResultDirectory 'Interaction.jsonl')
            if($clock.Elapsed.TotalMinutes -gt 12){Request cancel|Out-Null;throw 'Controlled workflow exceeded 12 minutes; cancellation requested, staging preserved'}
        }while($state.Busy)
        if($GpuValidation){
            $gpuTargets=@(Request targets|Where-Object Category -eq 'GPU')
            if(!$gpuTargets.Count){throw 'No physical GPU target established'}
            foreach($target in $gpuTargets){
                $attempts=@(Request failures|Where-Object TargetId -eq $target.Id)
                while($attempts.Count -lt 5){Request retry-target $target.Id|Out-Null;do{Start-Sleep -Seconds 1;$state=Request status}while($state.Busy);$attempts=@(Request failures|Where-Object TargetId -eq $target.Id)}
            }
            $remote=@(Request targets|Where-Object Category -eq 'Remote Management')
            foreach($target in $remote){Request retry-target $target.Id|Out-Null;do{Start-Sleep -Seconds 1;$state=Request status}while($state.Busy)}
        }
        if($CaptureCategory){
            $categoryTargets=@(Request targets|Where-Object Category -eq $CaptureCategory)
            if(!$categoryTargets.Count){throw 'No matching physical capture target'}
            foreach($target in $categoryTargets){Request retry-target $target.Id|Out-Null;do{Start-Sleep -Seconds 2;$state=Request status}while($state.Busy)}
        }
        foreach($name in @('targets','evidence','failures','stages','verify-staging','summary')){Request $name|ConvertTo-Json -Depth 20|Set-Content (Join-Path $ResultDirectory ($name+'.json'))}
        # Select each real target and check that its preview never belongs to a different target.
        $targets=@(Request targets);$evidence=@(Request evidence)
        $previewTargets=@($targets);if($GpuValidation){foreach($round in 1..5){$previewTargets+=@($targets|Where-Object Category -eq 'GPU')}}
        $previews=@(foreach($target in $previewTargets){$selection=Request select-target $target.Id;if($selection.Evidence){$image=@($evidence|Where-Object Id -eq $selection.Evidence);if($image.Count -ne 1 -or $image[0].DeviceId -ne $target.Id){throw 'Cross-target preview association'}};if($GpuValidation){$preview=Request preview;if($selection.Evidence -and (!$preview.HasPixels -or !$preview.SourceMatchesSelection -or !$preview.ThumbnailMatchesSelection -or $preview.DeviceId -ne $target.Id)){throw 'Actual thumbnail/enlarged image mismatch'};if(!$selection.Evidence -and $preview.HasPixels){throw 'Missing target shows stale enlarged image'};[pscustomobject]@{Target=$target.Id;Preview=$preview}}})
        if($GpuValidation){$previews|ConvertTo-Json -Depth 6|Set-Content (Join-Path $ResultDirectory 'Preview-Validation.json')}
        $state=Request status
        if($state.FinalApproved -or $state.PrivacyApproved){throw 'Automation must not approve final retention or saving'}
    }
    else{foreach($poll in 1..20){$state=Request status;if(@($state).Count -ne 1){throw 'Status transport returned extra objects'}}}
    $state|ConvertTo-Json -Depth 8|Set-Content (Join-Path $ResultDirectory 'Final-State.json')
    [pscustomobject]@{Status='PASS';ProcessId=$app.Id;AutomaticInspection=[bool]$StartInspection;Saved=$false;RealPrimarySessionUntouched=$true;AuthorizedLocalStaging=[bool]$StartInspection}|ConvertTo-Json|Set-Content (Join-Path $ResultDirectory 'Receipt.json')
    # Only this separately created, idle test dashboard. Its closing handler preserves private staging.
    if(!$state.Busy){$null=$app.CloseMainWindow();$null=$app.WaitForExit(10000)}
}finally{$app.Dispose()}
