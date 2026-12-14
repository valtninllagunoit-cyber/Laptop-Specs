function Get-EvidencePrivacy15($Category,$Provenance) {
    $sensitive=($Category -in @('SystemInformation','WindowsVersion','Activation','RemoteManagement') -or @($Provenance.PrivacyHints | Where-Object {$_}).Count -gt 0 -or $Provenance.ContainsSensitiveContent)
    [pscustomobject]@{Class=$(if ($sensitive) {'Sensitive'} else {'Hardware'});Reason=$(if ($sensitive) {'Review for account, user or device identifiers'} else {'Hardware window; final privacy review required'})}
}
function Test-SpecialEvidence15($Capture,$Category) {
    $p=$Capture.WindowProvenance
    if (!$p -or $p.Category -ne $Category -or !$p.PageVerified) {return $false}
    if ($Capture.Source -eq 'Verified native report window') {return ($Category -eq 'Battery' -and $p.NativeContentVerified -and $p.NativeReportSHA256 -match '^[a-fA-F0-9]{64}$' -and $p.NativeReportFile -and $p.Page -ge 1 -and $p.Page -le $p.PageCount)}
    if ($Capture.Source -eq 'Verified PowerShell console') {return ($Category -eq 'RemoteManagement' -and $p.ConsoleVerified -and $p.Command -ceq 'dsregcmd /status' -and $p.ProcessId -gt 0 -and $p.ProcessCreated -and $p.Privilege -and $p.Page -ge 1 -and $p.Page -le $p.PageCount)}
    return $false
}
function Export-ReviewedImages15($Record,$SavedPath,$Reports,$Files,[bool]$Approved) {
    if (!$Approved) {throw 'Explicit review required before image export'}
    Assert-ReportIntegrity13 $SavedPath
    $captures=@($Record.Screenshots.Entries | ForEach-Object {$_.Captures})
    $selected=@(foreach($file in $Files){
        $capture=@($captures | Where-Object {$_.File -ceq $file})
        if($capture.Count -ne 1 -or !$capture[0].PrivacyReviewed -or $capture[0].PrivacyClass -ne 'Hardware' -or ($capture[0].WindowProvenance.Redacted -and !$capture[0].WindowProvenance.RedactionReviewed)){throw 'Sensitive, unreviewed or unknown image cannot be exported'}
        if(($capture[0].Category -eq 'RemoteManagement' -or $capture[0].WindowProvenance.Category -eq 'RemoteManagement') -and (!$capture[0].WindowProvenance.Redacted -or !$capture[0].WindowProvenance.RedactionReviewed)){throw 'Registration originals are private; only reviewed redacted copies may be exported'}
        $path=Resolve-ReportPath $SavedPath $file;$facts=Get-FinalizedPngFacts $path;if($facts.SHA256 -ne $capture[0].SHA256){throw 'Export source PNG changed'};$capture[0]
    })
    if(!$selected.Count){throw 'Select at least one eligible image'}
    $relative='Exports/Images-'+[guid]::NewGuid().ToString('N');$destination=Resolve-ReportPath $Reports $relative;$null=New-Item -ItemType Directory -Path $destination
    $manifest=@(foreach($capture in $selected){$name=[IO.Path]::GetFileName($capture.File);$target=Resolve-ReportPath $Reports ($relative+'/'+$name);[IO.File]::Copy((Resolve-ReportPath $SavedPath $capture.File),$target,$false);$facts=Get-FinalizedPngFacts $target;if($facts.SHA256 -ne $capture.SHA256){throw 'Export PNG hash mismatch'};[pscustomobject]@{File=$name;SHA256=$facts.SHA256;Redacted=[bool]$capture.WindowProvenance.Redacted;Source=$capture.Source;ExportedAt=(Get-Date).ToUniversalTime().ToString('o');PrivacyReviewed=$true}})
    $null=Write-ReportText $Reports ($relative+'/Manifest.json') ($manifest | ConvertTo-Json -Depth 5)
    $destination
}
function Get-DeviceCoverage15($Record) {
    foreach ($device in @($Record.DeviceEvidence | Where-Object {$_})) {
        $images=@(Get-DeviceEvidenceItems15 $Record $device.DeviceId)
        [pscustomobject]@{Category=$device.Category;DeviceId=$device.DeviceId;Name=$device.Name;TaskManagerIndex=$device.TaskManagerIndex;Match=$device.MatchStatus;Captured=$images.Count;Retained=@($images | Where-Object {$_.Retain}).Count;Status=$(if ($images.Count) {'Image captured; see page/privacy review'} else {'MISSING'});Reason=$(if(!$images.Count){$device.FailureReason}else{''})}
    }
}
function Select-EvidenceWork15($Record,$Category,$Owner,[bool]$MissingOnly=$false) {
    $tasks=if ($MissingOnly) {@(Get-MissingEvidenceTasks15 $Record | Where-Object {$_.Category -eq $Category})} elseif ($Category -in @('GPU','Storage')) {@($Record.DeviceEvidence | Where-Object {$_.Category -eq $Category} | ForEach-Object {[pscustomobject]@{Kind='Screenshot';Category=$Category;DeviceId=$_.DeviceId;Label=$Category+': '+$_.Name+' / '+$_.DeviceId+$(if($Category -eq 'Storage'){' / disk '+$_.DiskNumber+' / '+$_.CapacityGB+'GB'}else{''})}})} elseif ($Category -eq 'DeviceManager') {@($Record.DeviceManagerSections | ForEach-Object {[pscustomobject]@{Kind='Screenshot';Category=$Category;DeviceId=$_;Label='Device Manager: '+$_}})} else {@([pscustomobject]@{Kind='Screenshot';Category=$Category;DeviceId=$null;Label=$Category})}
    # Assignment unwraps one emitted object in Windows PowerShell 5.1. A scalar
    # PSCustomObject has no Count there: normalize before deciding there is no work.
    $tasks=@($tasks | Where-Object {$_})
    if (!$tasks.Count) {return}
    if ($tasks.Count -eq 1) {return $tasks}
    $dialog=New-Object Windows.Forms.Form;Set-InspectionTypography164 $dialog;$dialog.Text='Choose specific evidence targets';$dialog.Size=New-Object Drawing.Size 700,400
    $list=New-Object Windows.Forms.CheckedListBox;$list.Dock='Fill';foreach($task in $tasks){$null=$list.Items.Add($task.Label,$MissingOnly)}
    $ok=New-Object Windows.Forms.Button;$ok.Text='Use selected';$ok.Dock='Bottom';$ok.DialogResult='OK';$dialog.Controls.Add($list);$dialog.Controls.Add($ok)
    try {if($dialog.ShowDialog($Owner) -eq 'OK'){foreach($i in $list.CheckedIndices){$tasks[$i]}}}finally{$dialog.Dispose()}
}
function Get-DashboardEvidencePreview15($Record,$Category) {
    $entry=$Record.Screenshots.Entries | Where-Object {$_.Category -eq $Category}
    $pending=@(Get-PendingVisualEvidence $Record.InspectionId $Category)
    $genuinePending=@($pending | Where-Object {$_.Provenance.Source -notin @('Verified command output window','Actual command output in reviewed read-only output view') -and $_.Provenance.CaptureMethod -notlike '*collector projection*'})
    $genuineSaved=@($entry.Captures | Where-Object {(Get-VisualEvidenceKind $_ $Category) -in @('WindowsUtility','NativeBattery','WindowsConsole')})
    if($genuinePending.Count){return [pscustomobject]@{Pending=$genuinePending[-1];Capture=$null;Kind='Genuine utility awaiting retention'}}
    if($genuineSaved.Count){return [pscustomobject]@{Pending=$null;Capture=$genuineSaved[-1];Kind='Genuine retained utility'}}
    if($pending.Count){return [pscustomobject]@{Pending=$pending[-1];Capture=$null;Kind='Supplemental output only'}}
    if(@($entry.Captures).Count){return [pscustomobject]@{Pending=$null;Capture=$entry.Captures[-1];Kind='Supplemental output only'}}
    return [pscustomobject]@{Pending=$null;Capture=$null;Kind='No screenshot'}
}
function Request-AssistedCapture15($Owner,$Task) {
    $choice=[Windows.Forms.MessageBox]::Show($Owner,('Confirm the intended page/device is displayed: '+$Task.Label+'. Yes: capture its verified window and permit guarded visible-region fallback if needed. No: PrintWindow only. Cancel: do not capture. All images still require final privacy review.'),'Technician-assisted capture','YesNoCancel')
    if($choice -eq 'Yes'){return 'ReviewedRegion'}
    if($choice -eq 'No'){return 'ManualConfirmed'}
}
function Invoke-DashboardCategoryCapture15($Record,$Category,$Owner,[scriptblock]$Enqueue,[bool]$Manual=$false,$SelectedDeviceId=$null) {
    $tasks=if($Manual -and $Category -eq 'GPU' -and $SelectedDeviceId){@($Record.DeviceEvidence|Where-Object {$_.Category -eq 'GPU' -and $_.DeviceId -eq $SelectedDeviceId}|ForEach-Object {[pscustomobject]@{Category='GPU';DeviceId=$_.DeviceId;Label=$_.Name}})}else{@(Select-EvidenceWork15 $Record $Category $Owner)}
    # Assignment unwraps a single object in Windows PowerShell 5.1, including
    # the direct GPU-selection branch. Normalize before every Count/index use.
    $tasks=@($tasks|Where-Object {$_})
    if(!$tasks.Count){throw 'No evidence targets selected for '+$Category}
    if($Manual -and $tasks.Count -gt 1){throw 'Choose one device per assisted capture, so its currently displayed page can be confirmed accurately'}
    foreach($task in $tasks){
        $mode='Automatic'
        if($Manual){if($Category -eq 'GPU'){
            Confirm-GpuMapping15 $Record $task.DeviceId $Owner
            $device=$Record.DeviceEvidence|Where-Object DeviceId -eq $task.DeviceId
            $task.Label='Performance > GPU '+$device.TaskManagerIndex+' - '+$device.Name
            $answer=[Windows.Forms.MessageBox]::Show($Owner,('Open Windows Task Manager manually and select '+$task.Label+'. Confirm BOTH the GPU index and model are visible on its active detail page. This attests the index only; independent model, metrics, window identity and privacy checks still apply. Capture this selected GPU now?'),'Technician-Assisted GPU Capture','YesNo','Question')
            if($answer -ne 'Yes'){return}
        };$mode=Request-AssistedCapture15 $Owner $task}
        if($mode){& $Enqueue 'Screenshot' $task.Category $mode $task.DeviceId}
    }
}
function Add-DashboardRetryEvent15($Record,$Reports,$StageRelative,$Category,$Mode,$DeviceId,$State,$Detail,$Timing) {
    $event=[pscustomobject]@{Id=[guid]::NewGuid().ToString('N');Time=(Get-Date).ToUniversalTime().ToString('o');Category=$Category;Mode=$Mode;DeviceId=$DeviceId;State=$State;Detail=$Detail}
    if ($Timing -and $Timing.StartedUtc) {
        $event | Add-Member StartedUtc $Timing.StartedUtc.ToString('o')
        $event | Add-Member DurationSeconds ([math]::Round($Timing.Stopwatch.Elapsed.TotalSeconds,3))
        $event | Add-Member DeadlineSeconds $Timing.DeadlineSeconds
    }
    if(!$Record.PSObject.Properties['RetryEvents']){$Record | Add-Member RetryEvents @()}
    $Record.RetryEvents+=@($event)
    $null=Write-ReportText $Reports ($StageRelative+'/Retry Diagnostics/'+$event.Id+'.json') ($event | ConvertTo-Json -Depth 5)
}
function Confirm-GpuMapping15($Record,$DeviceId,$Owner) {
    $device=$Record.DeviceEvidence | Where-Object {$_.DeviceId -eq $DeviceId}
    if (!$device -or $device.Category -ne 'GPU' -or $null -ne $device.TaskManagerIndex) {return}
    $dialog=New-Object Windows.Forms.Form;Set-InspectionTypography164 $dialog;$dialog.Text='Confirm GPU identity in Task Manager';$dialog.Size=New-Object Drawing.Size 650,220
    $label=New-Object Windows.Forms.Label;$label.Dock='Top';$label.Height=90;$label.Text='Select Performance > GPU n showing '+$device.Name+'. Enter the GPU index visible on THAT page. Final screenshot/privacy review is still required. Identical model adapters require technician identity verification.'
    $number=New-Object Windows.Forms.NumericUpDown;$number.Maximum=999;$number.Dock='Top'
    $ok=New-Object Windows.Forms.Button;$ok.Text='Confirm page and index';$ok.Dock='Bottom';$ok.DialogResult='OK';$dialog.Controls.AddRange(@($number,$label,$ok))
    try {if($dialog.ShowDialog($Owner) -ne 'OK'){throw 'GPU mapping cancelled'};if(@($Record.DeviceEvidence | Where-Object {$_.Category -eq 'GPU' -and $_.DeviceId -ne $DeviceId -and $null -ne $_.TaskManagerIndex -and $_.TaskManagerIndex -eq [int]$number.Value}).Count){throw 'That Task Manager index is already associated with another physical GPU; resolve identity before capture'};$device.TaskManagerIndex=[int]$number.Value;$device.MatchStatus='Technician-confirmed index; image review required'}finally{$dialog.Dispose()}
}
function Initialize-RetentionItem15($Item,$Category,$Provenance) {
    $privacy=Get-EvidencePrivacy15 $Category $Provenance
    if (!$Item.PSObject.Properties['PrivacyClass']) {$Item | Add-Member PrivacyClass $privacy.Class}
    if (!$Item.PSObject.Properties['Retain']) {$Item | Add-Member Retain ($Item.PrivacyClass -eq 'Hardware')}
    if (!$Item.PSObject.Properties['ExclusionReason']) {$Item | Add-Member ExclusionReason $(if ($Item.Retain) {''} else {$privacy.Reason})}
    if (!$Item.PSObject.Properties['PrivacyReviewed']) {$Item | Add-Member PrivacyReviewed $false}
}
function Get-RetentionItems15($Record) {
    foreach ($entry in $Record.Screenshots.Entries) {foreach ($capture in $entry.Captures) {
        Initialize-RetentionItem15 $capture $entry.Category $capture.WindowProvenance
        if (!$capture.PSObject.Properties['Category']) {$capture | Add-Member Category $entry.Category}
        if (!$capture.PSObject.Properties['Id']) {$capture | Add-Member Id $capture.File}
        $capture
    }}
    foreach ($pending in @(Get-PendingVisualEvidence $Record.InspectionId)) {Initialize-RetentionItem15 $pending $pending.Category $pending.Provenance;$pending}
}
function Get-SavePlan15($Record) {
    $items=@(Get-RetentionItems15 $Record)
    $missing=@(Get-MissingEvidenceTasks15 $Record)
    $required=@($missing | Where-Object {$_.Category -ne 'DeviceManager'})
    [pscustomobject]@{HardwareRetained=@($items | Where-Object {$_.Retain -and $_.PrivacyClass -eq 'Hardware'}).Count;SensitiveRetained=@($items | Where-Object {$_.Retain -and $_.PrivacyClass -eq 'Sensitive'}).Count;Excluded=@($items | Where-Object {!$_.Retain}).Count;MissingRequired=$required.Count;MissingCategories=@($required.Category | Sort-Object -Unique).Count;OptionalDiagnosticsMissing=@($missing | Where-Object {$_.Category -eq 'DeviceManager'}).Count;NativeFiles=@($Record.NativeReportArtifacts | Where-Object {$_}).Count;Destination=$(if($Record.ReportDestination){$Record.ReportDestination}else{'LAPTOP REPORTS beside this application'});Exclusions=@($items | Where-Object {!$_.Retain} | ForEach-Object {$_.Category+' / '+$_.Id+': '+$_.ExclusionReason});RequiredWork=$missing}
}
function Get-DeviceId15([string]$Kind,[string]$Identity) {
    $sha=[Security.Cryptography.SHA256]::Create();try {$hash=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Identity))).Replace('-','').Substring(0,16)}finally{$sha.Dispose()}
    $Kind+'-'+$hash
}
function Get-PhysicalGpuDevices15($Record) {
    $adapters=@($Record.Raw.Graphics.Adapters | Where-Object {$_})
    $adapters+=@($Record.Raw.Graphics.PnpAdapters | Where-Object {$_ -and $_.Present -ne $false -and $_.PNPDeviceID -notin @($Record.Raw.Graphics.Adapters.PNPDeviceID)})
    foreach ($adapter in $adapters) {
        if (!$adapter -or $adapter.Name -match '(?i)virtual|remote|indirect|mirror|basic render|vmware|hyper-v|parallels|qxl|virtio') {continue}
        $role=$Record.EffectiveSpecifications.GraphicsRoles | Where-Object {$_.Name -eq $adapter.Name} | Select-Object -First 1
        if ($role.Role -match '^Software / virtual') {continue}
        $physical=($adapter.PNPDeviceID -match '^(?i)PCI\\|^ACPI\\' -or $role.Role -match '^Integrated|^Dedicated')
        if (!$physical) {continue} # Unclassified adapters remain in raw diagnostics; never invent physical type.
        [pscustomobject]@{Category='GPU';DeviceId=(Get-DeviceId15 GPU $(if($adapter.PNPDeviceID){$adapter.PNPDeviceID}else{$adapter.Name}));Name=$adapter.Name;HardwareIdentity=$adapter.PNPDeviceID;Role=$role.Role;Required=$true;TaskManagerIndex=$null;MatchStatus='Unmatched';FailureReason='No uniquely matched Task Manager entry; disabled/driverless adapters may not expose a Performance page'}
    }
}
function Initialize-DeviceEvidence15($Record) {
    $batteryDevices=@($Record.Batteries | ForEach-Object {[pscustomobject]@{DeviceId=(Get-DeviceId15 Battery ($_.InstanceName+'|'+$_.Name+'|'+$_.SerialNumber));Name=$_.Name}})
    $Record | Add-Member BatteryEvidenceDevices $batteryDevices -Force
    $previous=@($Record.DeviceEvidence)
    $devices=@(Get-PhysicalGpuDevices15 $Record | Sort-Object DeviceId -Unique)
    foreach ($disk in @($Record.EffectiveSpecifications.InternalDisks)) {
        if ($disk.Classification -ne 'Internal') {continue}
        $unique=@($Record.EffectiveSpecifications.InternalDisks | Where-Object {$_.UniqueId -eq $disk.UniqueId})
        $serial=@($Record.EffectiveSpecifications.InternalDisks | Where-Object {$_.SerialNumber -eq $disk.SerialNumber})
        $identity=if ($disk.UniqueId -and $unique.Count -eq 1) {'UID|'+$disk.UniqueId} elseif ($disk.SerialNumber -and $serial.Count -eq 1) {$disk.SerialNumber+'|'+$disk.Model} else {[string]$disk.Number+'|'+$disk.Model+'|'+$disk.CapacityBytes}
        $devices+=@([pscustomobject]@{Category='Storage';DeviceId=(Get-DeviceId15 Disk $identity);Name=$disk.Model;DiskNumber=$disk.Number;CapacityBytes=$disk.CapacityBytes;CapacityGB=$disk.CapacityGB;WindowsSystemDisk=$disk.WindowsSystemDisk;Required=$true;TaskManagerIndex=[int]$disk.Number;MatchStatus='Disk index requires page/model verification';FailureReason='No verified Task Manager image yet'})
    }
    foreach ($device in $devices) {
        $old=$previous | Where-Object {$_.DeviceId -eq $device.DeviceId} | Select-Object -First 1
        if ($old -and $device.Category -eq 'GPU') {$device.TaskManagerIndex=$old.TaskManagerIndex;$device.MatchStatus=$old.MatchStatus;$device.FailureReason=$old.FailureReason;$device|Add-Member GpuSidebarBinding $old.GpuSidebarBinding -Force}
    }
    $Record | Add-Member DeviceEvidence $devices -Force
}
function Normalize-DeviceName15([string]$Name) {($Name -replace '(?i)\(R\)|\(TM\)|\u00ae|\u2122|\s','').ToUpperInvariant()}
function Test-DeviceModelText15([string]$Text,[string]$Name) {
    if(!$Name){return $false}
    $clean={param($value) ($value -replace '(?i)\(R\)|\(TM\)|\u00ae|\u2122','' -replace '\s+',' ').Trim()}
    $content=(& $clean $Text) -replace '^(?i)(GPU|Disk)\s+\d+\s*[:\-]?\s*','';$model=& $clean $Name
    return $content.Trim().Equals($model,[StringComparison]::OrdinalIgnoreCase)
}
function Match-GpuEntries15($Devices,$Entries,$Window=$null) {
    foreach ($device in @($Devices | Where-Object {$_.Category -eq 'GPU'})) {
        $model=Normalize-DeviceName15 $device.Name
        $same=@($Devices | Where-Object {$_.Category -eq 'GPU' -and (Normalize-DeviceName15 $_.Name) -eq $model})
        $matches=@($Entries | Where-Object {$_.Kind -eq 'GPU' -and @(@($_.Names)+@($_.Text) | Where-Object {Test-DeviceModelText15 $_ $device.Name}).Count -gt 0})
        $indices=@($matches.Index | Sort-Object -Unique)
        if ($same.Count -eq 1 -and $indices.Count -eq 1) {$device.TaskManagerIndex=[int]$indices[0];$device.MatchStatus='Unique exposed model/index match';$device.FailureReason=$null}
        else {$device.TaskManagerIndex=$null;$device.MatchStatus='Requires verification';$device.FailureReason='Missing or ambiguous Task Manager model/index association'}
        $device|Add-Member GpuSidebarBinding (New-GpuSidebarBinding17 $device $Devices $Entries $Window) -Force
    }
}
function Get-PerformanceEntries15([IntPtr]$Handle) {
    $root=[Windows.Automation.AutomationElement]::FromHandle($Handle)
    $nodes=$root.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)
    foreach ($node in $nodes) {
        if ($node.Current.Name -notmatch '^(GPU|Disk)\s+(\d+)(?:\s|\(|$)') {continue}
        $kind=$Matches[1];$index=0;if (![int]::TryParse($Matches[2],[ref]$index)) {continue}
        if($node.Current.IsOffscreen -and $kind -ne 'GPU'){continue}
        $verifiedItem=Get-PerformanceNavigationItem164 $node $root ($kind -eq 'GPU')
        if($verifiedItem) {
            [pscustomobject]@{Kind=$kind;Index=$index;Text=($verifiedItem.Names -join ' ');Names=$verifiedItem.Names;NavigationVerified=$true;ControlType=$verifiedItem.ControlType;NavigationPattern=$verifiedItem.Pattern}
            continue
        }
        # Offscreen entries never use the permissive legacy navigation fallback.
        if($node.Current.IsOffscreen){continue}
        $navigation=$false;$parent=$node
        try{for($depth=0;$parent -and $depth -lt 16;$depth++){$parent=[Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($parent);if($parent -and $parent.Current.ControlType -in @([Windows.Automation.ControlType]::List,[Windows.Automation.ControlType]::Tree,[Windows.Automation.ControlType]::Tab)){$navigation=$true;break}}}catch{}
        # Index and model can be siblings in a bounded navigation item.
        # Never collect the entire sidebar or detail panel as binding evidence.
        $container=$node;$ancestor=$node
        try{for($depth=0;$ancestor -and $depth -lt 16;$depth++){
            if($ancestor.Current.ControlType -in @([Windows.Automation.ControlType]::ListItem,[Windows.Automation.ControlType]::TreeItem,[Windows.Automation.ControlType]::TabItem)){$container=$ancestor;break}
            $ancestor=[Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($ancestor)
            if($ancestor -and $ancestor.Current.ControlType -in @([Windows.Automation.ControlType]::List,[Windows.Automation.ControlType]::Tree,[Windows.Automation.ControlType]::Tab)){break}
        }}catch{$container=$node}
        $names=@($container.Current.Name)
        foreach ($child in $container.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)) {if (!$child.Current.IsOffscreen) {$names+=@($child.Current.Name)}}
        $names=@($names|Where-Object {$_}|Select-Object -Unique)
        [pscustomobject]@{Kind=$kind;Index=$index;Text=($names -join ' ');Names=$names;NavigationVerified=$navigation}
    }
}
function Update-PerformanceMapping15($Record) {
    if (!@($Record.DeviceEvidence | Where-Object Category -eq 'GPU').Count) {return}
    $job=Start-Job -ArgumentList $PSScriptRoot -ScriptBlock {
        param($Scripts)
        $ErrorActionPreference='Stop'
        . (Join-Path $Scripts 'Core.ps1')
        . (Join-Path $Scripts 'ScreenshotCapture.ps1')
        Find-PerformanceMapping16
    }
    try {
        if (!(Wait-Job $job -Timeout 18)) {throw 'Task Manager GPU mapping worker exceeded its 18-second deadline'}
        $mapping=Receive-Job $job -ErrorAction Stop
        if (!$mapping.Window) {throw 'Task Manager GPU mapping returned no verified window'}
        $Record | Add-Member TaskManagerEntries @($mapping.Entries | Where-Object {$_}) -Force
        Match-GpuEntries15 $Record.DeviceEvidence $Record.TaskManagerEntries $mapping.Window
    } finally {
        Remove-Job $job -Force -ErrorAction SilentlyContinue
    }
}
function Find-PerformanceMapping16 {
    Initialize-CaptureRuntime
    $windows=@(Get-UtilityWindows GPU)
    if (!$windows.Count) {$target=Get-Phase12Targets | Where-Object {$_.Category -eq 'GPU'};$null=Open-ScreenshotUtility $target $null $null;$window=Wait-VerifiedUtility GPU 10} elseif ($windows.Count -eq 1) {$window=$windows[0]} else {throw 'Ambiguous Task Manager windows'}
    if ([InspectionCapture]::Integrity($window.ProcessId) -gt [InspectionCapture]::Integrity($PID)) {throw 'Higher-integrity Task Manager navigation is unavailable; technician-assisted mapping required'}
    $window=Restore-VerifiedUtility GPU $window
    Select-SemanticNavigation13 ([Windows.Automation.AutomationElement]::FromHandle([IntPtr]$window.Handle)) '^Performance$' ([IntPtr]$window.Handle)
    $entries=@(Get-PerformanceEntries15 ([IntPtr]$window.Handle))
    [pscustomobject]@{Window=$window;Entries=$entries}
}
function Get-DeviceEvidenceItems15($Record,$DeviceId) {
    foreach ($item in @(Get-RetentionItems15 $Record)) {
        $p=if ($item.Provenance) {$item.Provenance} else {$item.WindowProvenance}
        if (($p.DeviceId -eq $DeviceId -or $p.CoveredDeviceIds -contains $DeviceId) -and $item.Source -ne 'Verified command output window' -and $p.Source -ne 'Verified command output window' -and $p.CaptureMethod -ne 'PrintWindow: real collector projection') {$item}
    }
}
function Get-EvidencePriority19($Category) {
    switch($Category){CPU{0} Memory{1} Storage{2} GPU{3} RemoteManagement{90} Security{100} default{20}}
}
function Get-EvidenceRecoverySummary19($Record) {
    $tasks=@(Get-MissingEvidenceTasks15 $Record)
    $hardware=@($tasks|Where-Object {$_.Category -in @('CPU','Memory','Storage','GPU')}|Sort-Object @{Expression={Get-EvidencePriority19 $_.Category}},DeviceId)
    'HARDWARE EVIDENCE FIRST: '+$(if($hardware.Count){($hardware.Label -join '; ')}else{'No missing CPU/Memory/Storage/GPU evidence'})+' | Management evidence is supplemental; Security screenshots are optional.'
}
function Get-MissingEvidenceTasks15($Record) {
    foreach ($device in @($Record.DeviceEvidence | Where-Object {$_})) {
        if (!@(Get-DeviceEvidenceItems15 $Record $device.DeviceId).Count) {[pscustomobject]@{Kind='Screenshot';Category=$device.Category;DeviceId=$device.DeviceId;Label=$device.Category+': '+$device.Name;Reason=$device.FailureReason}}
    }
    foreach ($entry in $Record.Screenshots.Entries) {
        if ($entry.Category -in @('GPU','Storage','Security')) {continue}
        if ($entry.Category -eq 'DeviceManager') {
            foreach ($section in @($Record.DeviceManagerSections | Where-Object {$_})) {
                $items=@(Get-RetentionItems15 $Record | Where-Object {$_.Category -eq 'DeviceManager' -and ($_.Provenance.DeviceManagerSection -eq $section -or $_.WindowProvenance.DeviceManagerSection -eq $section)})
                if (!$items.Count) {[pscustomobject]@{Kind='Screenshot';Category='DeviceManager';DeviceId=$section;Label='Device Manager: '+$section;Reason='Selected diagnostic section has no verified image'}}
            };continue
        }
        $all=@(Get-RetentionItems15 $Record | Where-Object {$_.Category -eq $entry.Category})
        if ($entry.Category -eq 'Battery' -and $all.Count) {
            $provenances=@($all | ForEach-Object {if ($_.Provenance) {$_.Provenance} else {$_.WindowProvenance}} | Where-Object {$_.NativeContentVerified})
            $expectedPages=($provenances | Measure-Object PageCount -Maximum).Maximum
            if ($expectedPages -gt 0 -and @($provenances.Page | Sort-Object -Unique).Count -eq $expectedPages) {continue}
            [pscustomobject]@{Kind='Screenshot';Category='Battery';DeviceId=$null;Label='Battery: incomplete native section pages';Reason='All native table tiles are required'};continue
        }
        $captured=@($entry.Captures | Where-Object {(Get-VisualEvidenceKind $_ $entry.Category) -notin @('CollectorProjection','Unknown')})
        if (!$captured.Count -and !@(Get-PendingVisualEvidence $Record.InspectionId $entry.Category).Count) {[pscustomobject]@{Kind='Screenshot';Category=$entry.Category;DeviceId=$null;Label=$entry.Category;Reason=$entry.Reason}}
    }
}
function Get-RetryPlan15($Record) {
    foreach ($collection in $Record.CollectionResults | Where-Object {$_.Status -in @('Partial','Unavailable','Failed','Error')}) {
        if ((Get-CollectionDefinitions).Contains($collection.Name)) {[pscustomobject]@{Kind='Hardware';Category=$collection.Name;DeviceId=$null;Label='Collection: '+$collection.Name;Reason=$collection.Error}}
    }
    Get-MissingEvidenceTasks15 $Record | Sort-Object @{Expression={Get-EvidencePriority19 $_.Category}},DeviceId
}
function Invoke-DeviceCapture15($Record,$Category,$DeviceId,$Reports,$StageRelative,$Mode='Automatic') {
    if ($Category -eq 'WindowsVersion' -and $Mode -eq 'Automatic' -and !(Get-InspectionWindowsBuild $Record)) {
        throw 'No consistent local Windows build observation is available for automatic verification. Use technician-assisted capture.'
    }
    $target=Get-Phase12Targets -IncludeBattery | Where-Object {$_.Category -eq $Category}
    if ($Category -in @('GPU','Storage')) {
        $device=$Record.DeviceEvidence | Where-Object {$_.DeviceId -eq $DeviceId -and $_.Category -eq $Category} | Select-Object -First 1
        if (!$device) {throw 'Unknown physical evidence target'}
        if ($Category -eq 'GPU' -and $Mode -eq 'Automatic' -and @($Record.DeviceEvidence | Where-Object {$_.Category -eq 'GPU' -and (Normalize-DeviceName15 $_.Name) -eq (Normalize-DeviceName15 $device.Name)}).Count -gt 1 -and $device.MatchStatus -notlike 'Technician-confirmed*') {$device.TaskManagerIndex=$null;throw 'Identical GPU models cannot be associated automatically; technician identity/index confirmation required'}
        if ($Category -eq 'GPU' -and $null -eq $device.TaskManagerIndex) {
            if ($Mode -ne 'Automatic') {throw ('GPU mapping requires technician verification: '+$device.Name)}
            Update-PerformanceMapping15 $Record
            if ($null -eq $device.TaskManagerIndex) {
                $last='No accessible GPU entries'
                $indices=@($Record.TaskManagerEntries | Where-Object {$_.Kind -eq 'GPU'} | Select-Object -ExpandProperty Index -Unique)
                if ($indices.Count -eq 1) {
                    try {$device.TaskManagerIndex=$indices[0];$probe=Invoke-DeviceCapture15 $Record $Category $DeviceId $Reports $StageRelative $Mode;if($probe.Pending){$device.MatchStatus='Requested content model/index verified';return $probe};$last=$probe.Reason} catch {$last=$_.Exception.Message}
                    $device.TaskManagerIndex=$null
                } elseif ($indices.Count -gt 1) {$last='Multiple unbound GPU entries; use technician-assisted mapping'}
                throw ('GPU match remains unverified: '+$device.Name+'; '+$last)
            }
        }
        $Record | Add-Member RequestedDevice $device -Force
    } elseif ($Category -eq 'DeviceManager') {$Record | Add-Member RequestedDeviceManagerSection $DeviceId -Force}
    try {
        if ($Category -eq 'Battery') {return Invoke-BatterySta15 $Record $Reports $StageRelative $Mode}
        if ($Category -eq 'RemoteManagement') {return Invoke-ConsoleRegistrationCapture15 $Record $Reports $StageRelative ($Mode -ne 'Automatic')}
        # The physical test repeatedly hit 30 seconds after discovery. Allow cold
        # worker startup headroom while keeping page verification separately bounded.
        Invoke-ProductionScreenshot $target $Record $Reports $StageRelative 45 $(if ($Mode -eq 'Automatic') {'Automatic'} else {'Manual'}) -DeferHumanReview -TechnicianPageConfirmed:($Mode -ne 'Automatic') -AllowTargetRegionFallback:($Mode -eq 'ReviewedRegion')
    } finally {$Record | Add-Member RequestedDevice $null -Force;$Record | Add-Member RequestedDeviceManagerSection $null -Force}
}
function Set-DeviceContext15($Record,$Context) {
    $Context.SchemaVersion=$Record.SchemaVersion
    if ($Record.RequestedDevice) {
        $d=$Record.RequestedDevice;$Context.DeviceId=$d.DeviceId;$Context.DeviceName=$d.Name
        $Context.OtherDeviceNames=@($Record.DeviceEvidence | Where-Object {$_.Category -eq $d.Category -and $_.DeviceId -ne $d.DeviceId} | ForEach-Object {$_.Name})
        if($d.Category -eq 'GPU'){$Context.GpuDevices=@($Record.DeviceEvidence|Where-Object Category -eq GPU);$Context.GpuSidebarBinding=$d.GpuSidebarBinding;$Context.GpuEvidencePolicyVersion=$Record.GpuEvidencePolicyVersion;$Context.GpuPhysicalModelCount=@($Record.DeviceEvidence|Where-Object {$_.Category -eq 'GPU' -and (Normalize-DeviceName15 $_.Name) -eq (Normalize-DeviceName15 $d.Name)}).Count}
        if ($d.Category -eq 'GPU') {$Context.GPUIndex=$d.TaskManagerIndex;$Context.GPUNames=@($d.Name)}
        if ($d.Category -eq 'Storage') {$Context.WindowsDiskNumber=$d.DiskNumber;$Context.DiskModel=$d.Name;$Context.DiskCapacityBytes=$d.CapacityBytes;$Context.DiskModelUnique=(@($Record.DeviceEvidence | Where-Object {$_.Category -eq 'Storage' -and $_.Name -eq $d.Name}).Count -eq 1)}
    }
    $Context.DeviceManagerSection=$Record.RequestedDeviceManagerSection
}
function Invoke-AutomaticEvidence15($Record,$Reports,$StageRelative) {
    Initialize-DeviceEvidence15 $Record
    try {Update-PerformanceMapping15 $Record} catch {$Record | Add-Member TaskManagerDiscoveryError $_.Exception.Message -Force}
    foreach ($target in @(Get-Phase12Targets -IncludeBattery | Sort-Object @{Expression={Get-EvidencePriority19 $_.Category}})) {
        $category=$target.Category
        if ($category -eq 'DeviceManager' -and !@($Record.DeviceManagerSections | Where-Object {$_}).Count) {Set-EvidenceOutcome $Record.Screenshots $category 'NOT SUPPORTED' 'Optional diagnostics not selected';continue}
        $ids=if ($category -in @('GPU','Storage')) {@($Record.DeviceEvidence | Where-Object {$_.Category -eq $category} | ForEach-Object {$_.DeviceId})} elseif ($category -eq 'DeviceManager') {@($Record.DeviceManagerSections)} else {@('')}
        if ($category -eq 'Storage' -and !@($ids).Count) {
            Set-EvidenceOutcome $Record.Screenshots Storage 'CAPTURE FAILED' 'No verified internal disk identity is available for an automatic screenshot.'
        }
        foreach ($id in $ids) {
            try {
                $device=$Record.DeviceEvidence | Where-Object {$_.DeviceId -eq $id} | Select-Object -First 1
                if($category -eq 'GPU' -and @($Record.DeviceEvidence | Where-Object {$_.Category -eq 'GPU' -and (Normalize-DeviceName15 $_.Name) -eq (Normalize-DeviceName15 $device.Name)}).Count -gt 1 -and $device.MatchStatus -notlike 'Technician-confirmed*') {$device.TaskManagerIndex=$null;throw 'Identical GPU models require technician-confirmed identity/index mapping; no automatic substitution'}
                $candidates=@($device.TaskManagerIndex)
                $mappedBefore=($device.MatchStatus -like 'Unique exposed*' -or $device.MatchStatus -like 'Technician-confirmed*');$candidateSucceeded=$false
                if ($category -eq 'GPU' -and $null -eq $device.TaskManagerIndex) {$candidates=@($Record.TaskManagerEntries | Where-Object {$_.Kind -eq 'GPU'} | Select-Object -ExpandProperty Index -Unique)}
                if ($category -eq 'GPU' -and $null -eq $device.TaskManagerIndex -and $candidates.Count -ne 1) {
                    $reason=if($Record.TaskManagerDiscoveryError){$Record.TaskManagerDiscoveryError}else{'GPU has no uniquely bound Task Manager entry'}
                    throw ($reason+'; technician-assisted mapping required')
                }
                if ($category -notin @('GPU','Storage')) {$candidates=@(0)}
                foreach ($candidate in $candidates) {
                    if ($category -eq 'GPU') {$device.TaskManagerIndex=$candidate}
                    $result=Invoke-DeviceCapture15 $Record $category $id $Reports $StageRelative
                    if ($result.PendingBatch) {foreach ($pending in $result.PendingBatch) {Add-PendingVisualEvidence $Record $category $pending.Png $pending.Provenance $pending.Mode};break}
                    if ($result.Pending) {
                        $candidateSucceeded=$true
                        Add-PendingVisualEvidence $Record $category $result.Pending.Png $result.Pending.Provenance $result.Pending.Mode
                        if ($device) {$device.MatchStatus='Page/model verified; image awaiting final retention';$device.FailureReason=$null}
                        break
                    }
                    if ($result.Status -eq 'PASS') {break}
                    if ($category -eq 'RemoteManagement' -and $result.Reason){Set-EvidenceOutcome $Record.Screenshots $category 'CAPTURE FAILED' $result.Reason}
                    if ($device) {$device.FailureReason=$result.Reason}
                }
                if($category -eq 'GPU' -and !$candidateSucceeded -and !$mappedBefore){$device.TaskManagerIndex=$null}
            } catch {
                if ($device) {$device.FailureReason=$_.Exception.Message}
                Set-EvidenceOutcome $Record.Screenshots $category 'CAPTURE FAILED' $_.Exception.Message
            }
        }
        $entry=$Record.Screenshots.Entries | Where-Object {$_.Category -eq $category}
        if (!$entry.Captures.Count -and !@(Get-PendingVisualEvidence $Record.InspectionId $category).Count -and $category -in @('CPU','Memory','Storage','GPU','WindowsVersion','Activation')) {
            $failure=$entry.Reason
            try {$null=Save-AutomaticCommandProjection $Record $category $Reports $StageRelative;($Record.Screenshots.Entries | Where-Object {$_.Category -eq $category}).Reason='Supplemental collector projection only; genuine utility evidence missing: '+$failure} catch {Set-EvidenceOutcome $Record.Screenshots $category 'CAPTURE FAILED' ($failure+'; supplemental output unavailable: '+$_.Exception.Message)}
        }
        Save-ScreenshotManifest $Reports $StageRelative $Record.Screenshots;Save-Checkpoint $Reports $StageRelative $Record
    }
}
function Resolve-Retention15($Record,$Reports,$StageRelative) {
    if (!$Record.RetentionPlanReviewed) {throw 'Review the complete save plan, including exclusions, before saving'}
    $exclusions=@($Record.Screenshots.ExcludedCaptures | Where-Object {$_})
    foreach ($entry in $Record.Screenshots.Entries) {
        $kept=@()
        foreach ($capture in $entry.Captures) {
            if ($capture.Retain) {$capture | Add-Member PrivacyReviewed $true -Force;$kept+=@($capture)}
            else {$exclusions+=@([pscustomobject]@{Category=$entry.Category;File=$capture.File;SHA256=$capture.SHA256;Reason=$capture.ExclusionReason;Disposition='Excluded from final report; staging original preserved'})}
        }
        $entry.Captures=$kept
    }
    $Record.Screenshots | Add-Member ExcludedCaptures $exclusions -Force
    foreach ($pending in @(Get-PendingVisualEvidence $Record.InspectionId)) {
        if ($pending.Retain) {
            if (!$pending.Presented) {throw 'Captured image has not appeared in the review dashboard'}
            $image=Convert-PendingEvidenceImage $pending.Png
            try {
                Confirm-ProductionImageReview $pending.Provenance
                $pending.Provenance | Add-Member PrivateRetentionConsent ('Final plan: '+$pending.PrivacyClass) -Force
                $pending.Provenance | Add-Member PrivacyClass $pending.PrivacyClass -Force
                $context=New-EvidenceContext $Record
                if ($pending.Provenance.WindowsDiskNumber -ne $null) {$context.WindowsDiskNumber=$pending.Provenance.WindowsDiskNumber}
                $target=Get-Phase12Targets -IncludeBattery | Where-Object {$_.Category -eq $pending.Category}
                $capture=Register-ProductionScreenshot $Record $Reports $StageRelative $target $image $pending.Mode $context $pending.Provenance
                # Register clones the manifest: update the registered object, not its detached return value.
                $registered=$Record.Screenshots.Entries | ForEach-Object {$_.Captures} | Where-Object {$_.File -eq $capture.File}
                $registered | Add-Member DashboardPresented $true -Force;$registered | Add-Member PrivacyReviewed $true -Force;$registered | Add-Member PrivacyClass $pending.PrivacyClass -Force;$registered | Add-Member Retain $true -Force
            } finally {$image.Dispose()}
        } else {$exclusions+=@([pscustomobject]@{Category=$pending.Category;Id=$pending.Id;File=$null;Reason=$pending.ExclusionReason;Disposition='Explicitly excluded in final save plan; no PNG file retained'})}
        $script:PendingVisualEvidence[$Record.InspectionId]=@($script:PendingVisualEvidence[$Record.InspectionId] | Where-Object {$_.Id -ne $pending.Id})
    }
    $Record.Screenshots | Add-Member ExcludedCaptures $exclusions -Force
    $Record | Add-Member DeviceCoverage @(Get-DeviceCoverage15 $Record) -Force
    $Record | Add-Member DeviceComparison ([pscustomobject]@{PhysicalGPUs=@($Record.DeviceEvidence | Where-Object {$_.Category -eq 'GPU'}).Count;TaskManagerGPUs=@($Record.TaskManagerEntries | Where-Object {$_.Kind -eq 'GPU'} | Select-Object -ExpandProperty Index -Unique).Count;InternalDisks=@($Record.DeviceEvidence | Where-Object {$_.Category -eq 'Storage'}).Count;TaskManagerDisks=@($Record.TaskManagerEntries | Where-Object {$_.Kind -eq 'Disk'} | Select-Object -ExpandProperty Index -Unique).Count;MissingDevices=@(Get-DeviceCoverage15 $Record | Where-Object {$_.Captured -eq 0}).Count;Note='Task Manager entries depend on accessibility. Counts do not prove hardware identity; see per-device page verification.'}) -Force
    foreach ($entry in $Record.Screenshots.Entries) {if (!$entry.Captures.Count -and @($exclusions | Where-Object {$_.Category -eq $entry.Category}).Count) {$entry.Status='REQUIRES TECHNICIAN REVIEW';$entry.Reason='Excluded in reviewed save plan: '+(@($exclusions | Where-Object {$_.Category -eq $entry.Category} | ForEach-Object {$_.Reason}) -join '; ')}}
}
function Initialize-FriendlyFields15($Record) {
    foreach ($field in $Record.ReviewFields) {
        if ($field.Source -like 'Technician-entered*') {continue}
        $value=[string]$field.Value
        switch ($field.Key) {
            Processor {$value=($Record.EffectiveSpecifications.Processor -replace '\(R\)|\(TM\)','' -replace '\s*@.*$','' -replace '\s+',' ').Trim()}
            RAM {
                $gib=[math]::Round([double]$Record.EffectiveSpecifications.InstalledRAMBytes/1GB,2);$types=@($Record.EffectiveSpecifications.MemoryTypes | Select-Object -Unique);$speeds=@($Record.EffectiveSpecifications.MemorySpeedMHz | Where-Object {$_ -gt 0} | Select-Object -Unique)
                $modules=@($Record.EffectiveSpecifications.MemoryModules | ForEach-Object {[math]::Round($_.Capacity/1GB,2)})
                if ($gib -gt 0) {$value=[string]$gib+'GB '+($types -join '/')+$(if ($speeds.Count) {'-'+($speeds -join '/')} else {''})+' ('+($modules -join ' + ')+'GB)'}
            }
            RAMSpeed {$value=(@($Record.EffectiveSpecifications.MemorySpeedMHz | Select-Object -Unique) -join ' / ')+' MHz reported'}
            Storage {$value=(@($Record.EffectiveSpecifications.InternalDisks | ForEach-Object {$_.Model+' '+$_.CapacityGB+'GB '+$_.StorageType}) -join '; ');if (!$value) {$value='Requires Verification'}}
            GPUClassification {$value=(@($Record.EffectiveSpecifications.GraphicsRoles | ForEach-Object {$_.Name+': '+($_.Role -replace ' \(DXCore reported\)','')}) -join '; ')}
            DisplayResolution {$value=(@($Record.Raw.Graphics.Adapters | Where-Object {$_.CurrentHorizontalResolution -gt 0} | ForEach-Object {$_.CurrentHorizontalResolution.ToString()+' x '+$_.CurrentVerticalResolution+' @ '+$_.CurrentRefreshRate+'Hz'}) | Select-Object -Unique) -join '; ';if (!$value) {$value='Requires Verification'}}
        }
        $field.ReportedValue=$value;$field.Value=$value
        if ($field.Key -in @('RAMSlots','MonitorEvidence','DisplayInformation','LocalManagement','GPUDriverInfo','InternalDisks','WindowsDisk','ExternalDisks','UnknownDisks')) {$field | Add-Member Advanced $true -Force}
    }
}
