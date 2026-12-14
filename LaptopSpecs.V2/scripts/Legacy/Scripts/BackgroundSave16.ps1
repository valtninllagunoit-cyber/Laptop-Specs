function Get-UntrackedInspectionPng16($Manifest,$Reports,$StageRelative) {
    $directory=Resolve-ReportPath $Reports ($StageRelative+'/Screenshots')
    if (!(Test-Path -LiteralPath $directory -PathType Container)) {return}
    $tracked=@($Manifest.Entries.Captures | ForEach-Object {[IO.Path]::GetFileName($_.File)})
    $tracked+=@($Manifest.ExcludedCaptures | Where-Object File | ForEach-Object {[IO.Path]::GetFileName($_.File)})
    foreach ($file in Get-ChildItem -LiteralPath $directory -File -Filter '*.png' -Force) {
        if ($file.Name -in $tracked) {continue}
        $relative='Screenshots/'+$file.Name
        $path=Resolve-ReportPath $Reports ($StageRelative+'/'+$relative)
        [pscustomobject]@{File=$relative;SHA256=(Get-ReportHash $path -Algorithm SHA256).Hash}
    }
}

function Get-ReviewedUntrackedPngPaths16($Record,$Reports,$StageRelative) {
    $current=@(Get-UntrackedInspectionPng16 $Record.Screenshots $Reports $StageRelative)
    $reviewed=@($Record.UntrackedPngExclusions | Where-Object {$_})
    if ($current.Count -ne $reviewed.Count) {throw 'Untracked PNGs changed or were not reviewed. Apply the save plan again. Originals remain in staging.'}
    foreach ($file in $current) {
        if (@($reviewed | Where-Object {$_.File -ceq $file.File -and $_.SHA256 -eq $file.SHA256}).Count -ne 1) {
            throw 'An untracked PNG changed after review. Apply the save plan again. Originals remain in staging.'
        }
        $file.File.Replace('/','\')
    }
}

function Get-DashboardSaveBlocker16($Record,[bool]$Approved,[bool]$PendingWork) {
    if ($PendingWork) {return 'Wait for the active collection or retry to finish.'}
    if ($Record.SchemaVersion -ge 6 -and !$Record.RetentionPlanReviewed) {
        return 'Open Review save plan / redact, review the retention decisions, then click Apply save plan.'
    }
    if ($Record.SchemaVersion -ge 6) {
        foreach ($item in @(Get-RetentionItems15 $Record | Where-Object Retain)) {
            $presented = if ($item.Png) {$item.Presented} else {$item.DashboardPresented}
            if (!$presented) {
                $device = if ($item.Provenance) {$item.Provenance.DeviceName} else {$item.WindowProvenance.DeviceName}
                return "Preview the retained $($item.Category) image $device in Review save plan / redact, or exclude it and apply the plan again."
            }
        }
    }
    if ($Record.ReviewPolicyVersion -ge 18) {
        try {Assert-UnresolvedAcknowledgment18 $Record}
        catch {return $_.Exception.Message}
    }
    if (!$Approved) {return 'Check the final inspection approval after reviewing the evidence and warnings.'}
}

function Copy-ReportFile164($Source,$Destination,[Threading.CancellationToken]$CancellationToken) {
    $input=[IO.File]::Open($Source,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
    $output=$null
    try {
        $output=[IO.File]::Open($Destination,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
        $buffer=New-Object byte[] 1MB
        while(($count=$input.Read($buffer,0,$buffer.Length)) -gt 0) {
            $CancellationToken.ThrowIfCancellationRequested()
            $output.Write($buffer,0,$count)
        }
        $CancellationToken.ThrowIfCancellationRequested()
        $output.Flush($true)
    } finally {if($output){$output.Dispose()};$input.Dispose()}
}

function Invoke-DashboardSave16($Request,$Progress,[Threading.CancellationToken]$CancellationToken) {
    $ErrorActionPreference = 'Stop'
    $saveWatch = [Diagnostics.Stopwatch]::StartNew()
    $saveStarted = [datetime]::UtcNow.ToString('o')
    $phases = New-Object 'System.Collections.Generic.List[object]'
    $publish = {
        param($Message)
        $Progress.Enqueue($Message)
        $phases.Add([pscustomobject]@{Phase=$Message;OffsetSeconds=[math]::Round($saveWatch.Elapsed.TotalSeconds,3)})
    }.GetNewClosure()
    $CancellationToken.ThrowIfCancellationRequested()
    & $publish 'Taking a snapshot of the approved inspection'
    $record = $Request.Record | ConvertTo-Json -Depth 40 | ConvertFrom-Json
    $pending = @(foreach ($item in $Request.Pending) {
        # Clone mutable metadata. PNG strings are immutable and can be shared.
        $copy = $item.PSObject.Copy()
        $copy.Provenance = $item.Provenance | ConvertTo-Json -Depth 25 | ConvertFrom-Json
        $copy
    })
    $script:PendingVisualEvidence = @{$record.InspectionId = $pending}
    $script:ConsoleOriginalText15 = @{}
    if ($Request.ConsoleOriginal) {
        $script:ConsoleOriginalText15[$record.InspectionId] = $Request.ConsoleOriginal
    }
    if ($record.OutputVolumeIdentity) {
        Register-PortableOutputAnchor $Request.Reports $record.OutputVolumeIdentity
    }
    $expectedReports = [IO.Path]::GetFullPath((Join-Path $Request.Root 'LAPTOP REPORTS'))
    if ($expectedReports -ine [IO.Path]::GetFullPath($Request.Reports)) {throw 'Report destination changed'}
    $blocker = Get-DashboardSaveBlocker16 $record $Request.Approved $false
    if ($blocker) {throw $blocker}
    $source = Resolve-ReportPath $Request.Reports $Request.StageRelative
    if ($Request.StageRelative -notmatch '^INCOMPLETE-[a-zA-Z0-9-]+$' -or !(Test-Path -LiteralPath $source -PathType Container)) {
        throw 'Original incomplete inspection folder is unavailable'
    }
    $lockPath = Resolve-ReportPath $Request.Reports ($Request.StageRelative+'\.background-save.lock')
    $lock = [IO.FileStream]::new($lockPath,[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::Write,[IO.FileShare]::None,4096,[IO.FileOptions]::DeleteOnClose)
    $verified = $false
    try {
        & $publish 'Checking destination space and copying the staging snapshot'
        $exclude=@()
        if ($record.SchemaVersion -ge 6) {
            $exclude=@(Get-ReviewedUntrackedPngPaths16 $record $Request.Reports $Request.StageRelative)
        }
        $files = @(Get-ContainedReportFiles13 $source | Where-Object {
            $relative=$_.FullName.Substring($source.Length+1)
            $relative -notin $exclude -and $relative -notmatch '^PREPARED-[^\\]+\\|^\.save\.lock$|^\.background-save\.lock$|\.pending-[a-zA-Z0-9]+$'
        })
        $bytes = ($files | Measure-Object Length -Sum).Sum
        $imageBytes = ($pending | Where-Object {$record.SchemaVersion -lt 6 -or $_.Retain} | Measure-Object Bytes -Sum).Sum
        Assert-ReportSpace $Request.Reports (2 * ([long]$bytes + [long]$imageBytes))
        $workRelative = 'INCOMPLETE-SAVE-'+[guid]::NewGuid().ToString('N').Substring(0,12)
        $work = Resolve-ReportPath $Request.Reports $workRelative
        $null = New-Item -ItemType Directory -Path $work
        $copied=0
        foreach ($file in $files) {
            $CancellationToken.ThrowIfCancellationRequested()
            $relative = $file.FullName.Substring($source.Length+1)
            $destination = Resolve-ReportPath $Request.Reports ($workRelative+'\'+$relative)
            $null = New-Item -ItemType Directory -Force -Path (Split-Path $destination)
            Copy-ReportFile164 $file.FullName $destination $CancellationToken
            $copied++
            & $publish ('Copied staging file '+$copied+' of '+$files.Count)
        }
        $CancellationToken.ThrowIfCancellationRequested()
        & $publish 'Applying the approved screenshot and private-text retention decisions'
        if ($record.SchemaVersion -ge 5) {
            Resolve-PendingVisualEvidence $record $Request.Reports $workRelative $Request.PrivateConsent
        }
        if ($record.SchemaVersion -ge 6) {
            Save-ConsoleOriginal15 $record $Request.Reports $workRelative $Request.PrivateConsent
        }
        if ($Request.PendingRegistration.Text) {
            if ($Request.PrivateConsent) {
                $relative = 'Raw Data/Registration-Original-'+[guid]::NewGuid().ToString('N').Substring(0,8)+'.txt'
                $null = Write-ReportText $Request.Reports ($workRelative+'/'+$relative) $Request.PendingRegistration.Text
                $hash = (Get-ReportHash (Resolve-ReportPath $Request.Reports ($workRelative+'/'+$relative))).Hash
                $record | Add-Member RegistrationRawEvidence ([pscustomobject]@{
                    File=$relative;SHA256=$hash;Consent='Technician explicitly approved private retention'
                    Time=[datetime]::UtcNow.ToString('o');Privilege=$Request.PendingRegistration.Privilege
                }) -Force
                if ($record.Raw.RemoteManagement) {
                    $record.Raw.RemoteManagement | Add-Member RawOutput 'Retained with explicit consent; see RegistrationRawEvidence' -Force
                }
            } else {
                $record | Add-Member RegistrationRawEvidence ([pscustomobject]@{Consent='Technician declined raw output retention';File=$null}) -Force
                if ($record.Raw.RemoteManagement) {
                    $record.Raw.RemoteManagement | Add-Member RawOutput 'Not retained: technician declined' -Force
                }
            }
        }
        $CancellationToken.ThrowIfCancellationRequested()
        Approve-InspectionEvidence $record $Request.Approved
        Save-Checkpoint $Request.Reports $workRelative $record
        if ($record.SchemaVersion -ge 4) {
            $saved = Write-FinalInspection13 $Request.Root $record $work $CancellationToken $publish
            $verified = $true
            & $publish 'Final report integrity verified'
        } else {
            $CancellationToken.ThrowIfCancellationRequested()
            $saved = Write-Inspection $Request.Root $record $work
        }
        # The writer returns only after verifying the final folder. Keep the original stage.
        $cleanupWarning = $null
        try {
            $ownedWork = Resolve-ReportPath $Request.Reports $workRelative
            if ($ownedWork -ine $work -or $workRelative -notmatch '^INCOMPLETE-SAVE-[a-f0-9]{12}$') {throw 'Unexpected save workspace'}
            $null = @(Get-ContainedReportFiles13 $ownedWork)
            [IO.Directory]::Delete($ownedWork,$true)
        } catch {$cleanupWarning = 'The temporary save workspace could not be removed.'}
        [pscustomobject]@{Path=$saved;Record=$record;CleanupWarning=$cleanupWarning}
    } finally {
        try {
            $receipt = [pscustomobject]@{
                InspectionId=$record.InspectionId;StartedUtc=$saveStarted;EndedUtc=[datetime]::UtcNow.ToString('o')
                DurationSeconds=[math]::Round($saveWatch.Elapsed.TotalSeconds,3)
                Status=if($verified){'Verified'}elseif($CancellationToken.IsCancellationRequested){'Cancellation requested; verification not reached'}else{'Verification not reached'}
                IntegrityVerified=$verified;Phases=$phases.ToArray()
            }
            $null = Write-ReportText $Request.Reports ($Request.StageRelative+'/Save-Telemetry-'+[guid]::NewGuid().ToString('N')+'.json') ($receipt | ConvertTo-Json -Depth 5)
        } catch {Write-Verbose 'Save telemetry could not be written to the original volume.'}
        $lock.Dispose()
    }
}

function Start-DashboardSave16($Request) {
    $worker = [PowerShell]::Create()
    $progress = New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]'
    $cancel = New-Object Threading.CancellationTokenSource
    try {
        $modulePath = Join-Path $PSScriptRoot 'InspectionRuntime.psm1'
        $null = $worker.AddScript({
            param($ModulePath,$Request,$Progress,$CancellationToken)
            $ErrorActionPreference = 'Stop'
            Import-Module $ModulePath -DisableNameChecking
            Add-Type -AssemblyName System.Drawing
            Invoke-DashboardSave16 $Request $Progress $CancellationToken
        }).AddArgument($modulePath).AddArgument($Request).AddArgument($progress).AddArgument($cancel.Token)
        [pscustomobject]@{Worker=$worker;Async=$worker.BeginInvoke();Progress=$progress;Cancel=$cancel}
    } catch {
        $worker.Dispose()
        $cancel.Dispose()
        throw
    }
}

function Request-DashboardSaveClose16($SaveWork,$CloseEvent,[scriptblock]$ConfirmCancellation) {
    $CloseEvent.Cancel = $true
    if (!$SaveWork.Cancel.IsCancellationRequested -and (& $ConfirmCancellation)) {
        $SaveWork.Cancel.Cancel()
    }
}
