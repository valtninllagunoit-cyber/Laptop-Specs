. (Join-Path $PSScriptRoot 'Safety.ps1')
. (Join-Path $PSScriptRoot 'Screenshot13.ps1')
# Native APIs are initialized only for an explicit workflow; import has no desktop effects.
function Initialize-CaptureRuntime {
    Add-Type -AssemblyName System.Drawing,System.Windows.Forms,UIAutomationClient,UIAutomationTypes
    if (!('InspectionCapture' -as [type])) {
        $refs=@([Drawing.Bitmap].Assembly.Location,[Drawing.Color].Assembly.Location) | Select-Object -Unique
        $refs+=@([Drawing.Bitmap].Assembly.GetReferencedAssemblies() | Where-Object {$_.Name -like 'System.Private.Windows.*'} | ForEach-Object {[Reflection.Assembly]::Load($_).Location})
        $refs=@($refs | Select-Object -Unique)
        Add-Type -Path (Join-Path $PSScriptRoot 'ScreenshotNative.cs') -ReferencedAssemblies $refs
    }
}
function Test-UtilityWindowIdentity($Category,$Window,$ExpectedProcessId=0) {
    if (!$Window -or $Window.Cloaked -or !$Window.Visible -or $Window.Handle -eq 0 -or $Window.ProcessId -le 0) {return $false}
    if ($ExpectedProcessId -and $Window.ProcessId -ne $ExpectedProcessId) {return $false}
    $exe= switch ($Category) {
        'SystemInformation' {'System32\msinfo32.exe'}
        'DeviceManager' {'System32\mmc.exe'}
        {$_ -in @('CPU','Memory','Storage','GPU')} {'System32\Taskmgr.exe'}
        'WindowsVersion' {'System32\winver.exe'}
        {$_ -in @('Activation','Display')} {'ImmersiveControlPanel\SystemSettings.exe'}
        'Battery' {return [bool]$Window.DedicatedBatteryViewer}
        default {return $false}
    }
    $hosted=($Category -in @('Activation','Display') -and $Window.Executable -ieq (Join-Path $env:SystemRoot 'System32\ApplicationFrameHost.exe') -and $Window.Class -eq 'ApplicationFrameWindow' -and $Window.SettingsProcessId -gt 0)
    if (!$hosted -and $Window.Executable -ine (Join-Path $env:SystemRoot $exe)) {return $false}
    if ($Category -eq 'SystemInformation' -and $Window.Title -notmatch '^System Information(?:\s|$)') {return $false}
    if ($Category -eq 'WindowsVersion' -and $Window.Title -notmatch '^About Windows(?:\s|$)') {return $false}
    if ($Category -eq 'DeviceManager' -and ($Window.Title -notmatch '^Device Manager(?:\s|$)' -or ($Window.CommandLine -notmatch '(?i)(?:\\|["\s])devmgmt\.msc(?:["\s]|$)' -and !$Window.VerifiedDeviceManagerLaunch))) {return $false}
    return $true
}
function Test-AutomaticScreenshotContent($Category,[string]$Text,$Snapshot=$null) {
    # Legacy full-text evidence remains sufficient, but no longer the only UIA route.
    switch ($Category) {
        'SystemInformation' {
            $full=$true
            foreach ($label in @('System Summary','System Manufacturer','System Model','Processor','BIOS','Installed Physical Memory')) {if ($Text -notmatch [regex]::Escape($label)) {$full=$false}}
            return ($full -or ($Snapshot -and $Snapshot.SummarySelected -and $Snapshot.HasDataControl))
        }
        'DeviceManager' {return (($Text -match 'Device Manager' -and $Text -match 'Disk drives' -and $Text -match 'Display adapters') -or ($Snapshot -and $Snapshot.HasDeviceTree -and $Snapshot.TreeItems -gt 0))}
        default {return $false}
    }
}
function Get-CaptureWindowDescription([IntPtr]$Handle,$BatteryHandle=[IntPtr]::Zero) {
    [UInt32]$windowProcess=0
    $null=[InspectionCapture]::GetWindowThreadProcessId($Handle,[ref]$windowProcess)
    if (!$windowProcess) {return $null}
    $process=Get-Process -Id $windowProcess -ErrorAction Stop
    $line=''
    if ($process.ProcessName -eq 'mmc') {try {$line=(Get-CimInstance Win32_Process -Filter "ProcessId=$windowProcess" -ErrorAction Stop).CommandLine} catch {$line=''}}
    $launchVerified=$false
    if ($process.ProcessName -eq 'mmc' -and $script:DeviceManagerLaunch13 -and $windowProcess -eq $script:DeviceManagerLaunch13.ProcessId) {
        $launchVerified=([InspectionCapture]::ProcessCreation($windowProcess) -eq $script:DeviceManagerLaunch13.Created -and [InspectionCapture]::Class($Handle) -eq 'MMCMainFrame')
    }
    $settingsPid=0
    if ($process.ProcessName -eq 'ApplicationFrameHost') {$settingsPid=Get-HostedSettings13 $Handle}
    $bounds=[InspectionCapture]::Bounds($Handle)
    [pscustomobject]@{Handle=$Handle.ToInt64();ProcessId=$windowProcess;ProcessCreated=[InspectionCapture]::ProcessCreation($windowProcess);Integrity=[InspectionCapture]::Integrity($windowProcess);Executable=Get-ProcessImagePath $windowProcess;Title=[InspectionCapture]::Title($Handle);Class=[InspectionCapture]::Class($Handle);Visible=[InspectionCapture]::IsWindowVisible($Handle);Minimized=[InspectionCapture]::IsIconic($Handle);Cloaked=[InspectionCapture]::Cloaked($Handle);Width=$bounds.Right-$bounds.Left;Height=$bounds.Bottom-$bounds.Top;CommandLine=$line;VerifiedDeviceManagerLaunch=$launchVerified;SettingsProcessId=$settingsPid;OwnerHandle=[InspectionCapture]::Owner($Handle);RootHandle=[InspectionCapture]::Root($Handle);ToolWindow=[InspectionCapture]::Tool($Handle);Enabled=[InspectionCapture]::Enabled($Handle);DedicatedBatteryViewer=($BatteryHandle -ne [IntPtr]::Zero -and $Handle -eq $BatteryHandle -and $windowProcess -eq $PID)}
}
function Get-ProcessImagePath([int]$ProcessId,[scriptblock]$Query=$null) {
    $path=if ($Query) {& $Query $ProcessId} else {[InspectionCapture]::ProcessImage($ProcessId)}
    if ([string]::IsNullOrWhiteSpace($path)) {throw 'Limited-rights executable path query returned no image; target remains unverified'}
    return $path
}
function Request-UtilityRestore([IntPtr]$Handle) {[InspectionCapture]::Restore($Handle)}
function Get-UtilityWindows($Category,$BatteryHandle=[IntPtr]::Zero,$Diagnostics=$null) {
    $verified=@()
    foreach ($handle in [InspectionCapture]::Windows()) {
        try {$window=Get-CaptureWindowDescription $handle $BatteryHandle;if (Test-UtilityWindowIdentity $Category $window) {$verified+=@($window)}} catch {if ($null -ne $Diagnostics) {$Diagnostics.Add('Window metadata query failed: '+$_.Exception.Message)}}
    }
    if($Category -in @('CPU','Memory','Storage','GPU')){Get-TaskManagerMainWindows16 $verified $Diagnostics}else{$verified}
}
function Get-ReadinessNodes44($Root) {
    # A single snapshot per proof boundary. Patterns, selection and navigation remain live.
    $tree=[Windows.Automation.TreeScope]::Descendants
    $all=[Windows.Automation.Condition]::TrueCondition
    try {
        $cache=[Windows.Automation.CacheRequest]::new()
        $cache.TreeScope=[Windows.Automation.TreeScope]::Element
        $cache.AutomationElementMode=[Windows.Automation.AutomationElementMode]::Full
        $cache.Add([Windows.Automation.AutomationElement]::NameProperty)
        $cache.Add([Windows.Automation.AutomationElement]::IsOffscreenProperty)
        $cache.Add([Windows.Automation.AutomationElement]::ClassNameProperty)
        $cache.Add([Windows.Automation.AutomationElement]::ControlTypeProperty)
        $scope=$cache.Activate()
        try {$nodes=$Root.FindAll($tree,$all)} finally {$scope.Dispose()}
        return [pscustomobject]@{Nodes=$nodes;Cached=$true}
    } catch {
        return [pscustomobject]@{Nodes=$Root.FindAll($tree,$all);Cached=$false}
    }
}
function Get-AutomaticReadiness([IntPtr]$Handle) {
    $root=[Windows.Automation.AutomationElement]::FromHandle($Handle)
    $performanceWindow=([InspectionCapture]::Class($Handle) -eq 'TaskManagerWindow')
    $sample=Get-ReadinessNodes44 $root
    $nodes=$sample.Nodes
    $names=New-Object 'System.Collections.Generic.List[string]'
    $summary=$false;$data=$false;$tree=$false;$items=0;$selected=@();$content=@();$bounds=$root.Current.BoundingRectangle;$facts=@();$navRoots=@();$navigationIds=@{}
    foreach ($node in $nodes) {
        if($sample.Cached){$current=$node.Cached}else{$current=$node.Current}
        if ($current.IsOffscreen) {continue}
        if ($names.Count -lt 500) {$names.Add($current.Name)}
        if($performanceWindow){
        $key=$null;try{$key=$node.GetRuntimeId() -join '-'}catch{}
        $facts+=@([pscustomobject]@{Name=$current.Name;Type=($current.ControlType.ProgrammaticName -replace '^ControlType\.','');Visible=$true;RuntimeKey=$key;InNavigation=$true})
        $action=$null
        $isNav=($current.ControlType -in @([Windows.Automation.ControlType]::List,[Windows.Automation.ControlType]::Tree,[Windows.Automation.ControlType]::Menu,[Windows.Automation.ControlType]::Tab))
        if($current.Name -match '^(GPU|Disk)\s+\d+(?:\s|\(|$)') {
            $navigationItem=Get-PerformanceNavigationItem164 $node $root
            if($navigationItem -and $navRoots.Count -lt 32) {$navRoots+=@($navigationItem.Element)}
        }
        if(!$isNav -and $current.Name -match '^(CPU|Memory|Disk\s*\d+|GPU\s*\d+)(?:\s|\(|$)' -and $current.ControlType -ne [Windows.Automation.ControlType]::Text){$isNav=$node.TryGetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern,[ref]$action) -or $node.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern,[ref]$action)}
        if($isNav -and $navRoots.Count -lt 32){$navRoots+=@($node)}
        }
        if ($current.ClassName -eq 'SysListView32' -or $current.ControlType -in @([Windows.Automation.ControlType]::DataGrid,[Windows.Automation.ControlType]::Table,[Windows.Automation.ControlType]::List)) {$data=$true}
        if ($current.ClassName -eq 'SysTreeView32' -or $current.ControlType -eq [Windows.Automation.ControlType]::Tree) {$tree=$true}
        if ($current.ControlType -eq [Windows.Automation.ControlType]::TreeItem) {$items++}
        $selection=$null
        if ($node.TryGetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern,[ref]$selection) -and $selection.Current.IsSelected) {$selected+=$current.Name}
        if ($current.Name -eq 'System Summary') {
            $pattern=$null
            if ($node.TryGetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern,[ref]$pattern) -and $pattern.Current.IsSelected) {$summary=$true}
        }
    }
    foreach($nav in $navRoots){
        try{$navigationIds[($nav.GetRuntimeId() -join '-')]= $true;foreach($child in $nav.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)){$navigationIds[($child.GetRuntimeId() -join '-')]= $true}}catch{}
    }
    foreach($fact in $facts){$fact.InNavigation=(!$fact.RuntimeKey -or $navigationIds.ContainsKey($fact.RuntimeKey))}
    $taskFacts=$null;if($performanceWindow){$taskFacts=Get-TaskManagerContentFacts16 $facts;$content=@($taskFacts.Names)}
    try {
        Initialize-Accessibility13
        foreach ($node in [InspectionAccessibility]::Nodes($Handle)) {
            if ($names.Count -lt 1000) {$names.Add($node.Name)}
            if (($node.State -band 2) -ne 0) {$selected+=$node.Name;if ($node.Name -eq 'System Summary' -and $node.Role -eq 36) {$summary=$true}}
            if ($node.Role -eq 36) {$items++}
        }
    } catch {} # UIA remains available if MSAA is inaccessible; readiness still required.
    [uint32]$snapshotPid=0;$null=[InspectionCapture]::GetWindowThreadProcessId($Handle,[ref]$snapshotPid)
    [pscustomobject]@{Text=($root.Current.Name+' '+($names.ToArray() -join ' '));ContentText=($content -join ' ');ContentNames=$content;TaskManagerContent=$taskFacts;WindowIdentity=[pscustomobject]@{Handle=$Handle.ToInt64();ProcessId=[int]$snapshotPid;ProcessCreated=[InspectionCapture]::ProcessCreation([int]$snapshotPid)};AccessibleNames=$names.ToArray();SummarySelected=$summary;HasDataControl=$data;HasDeviceTree=$tree;TreeItems=$items;VisibleElements=$names.Count;SelectedNames=$selected}
}
function Test-UsableUtilityWindow($Window) {
    return ($Window -and $Window.Visible -and !$Window.Minimized -and $Window.Width -ge 100 -and $Window.Height -ge 100)
}
function Restore-VerifiedUtility($Category,$Window) {
    if (!(Test-UtilityWindowIdentity $Category $Window)) {throw 'Cannot restore an unverified utility'}
    if ($Window.Minimized) {Request-UtilityRestore ([IntPtr]$Window.Handle)}
    $deadline=(Get-Date).AddSeconds(3)
    do {
        $fresh=Get-CaptureWindowDescription ([IntPtr]$Window.Handle)
        if ($fresh.ProcessId -ne $Window.ProcessId -or !(Test-UtilityWindowIdentity $Category $fresh)) {throw 'Utility identity changed during restoration'}
        if (Test-UsableUtilityWindow $fresh) {return $fresh}
        Start-Sleep -Milliseconds 100
    } while ((Get-Date) -lt $deadline)
    throw 'Verified utility remains minimized or too small after bounded restoration'
}
function Wait-VerifiedUtility($Category,[int]$Seconds=10) {
    $deadline=(Get-Date).AddSeconds($Seconds)
    do {
        $windows=@(Get-UtilityWindows $Category)
        if ($windows.Count -eq 1) {return $windows[0]}
        if ($windows.Count -gt 1) {return Select-UtilityWindow $Category $windows}
        Start-Sleep -Milliseconds 200
    } while ((Get-Date) -lt $deadline)
    throw 'Verified utility not found within bounded discovery time'
}
function Select-AccessibleUtilityItem($Root,$Pattern) {
    $nodes=$Root.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)
    $matches=@($nodes | Where-Object {
        $selection=$null;$invoke=$null
        $_.Current.Name -match $Pattern -and $_.Current.ControlType -in @([Windows.Automation.ControlType]::Button,[Windows.Automation.ControlType]::TabItem,[Windows.Automation.ControlType]::ListItem,[Windows.Automation.ControlType]::TreeItem,[Windows.Automation.ControlType]::RadioButton,[Windows.Automation.ControlType]::Custom) -and ($_.TryGetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern,[ref]$selection) -or $_.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern,[ref]$invoke))
    })
    $visible=@($matches | Where-Object {!$_.Current.IsOffscreen});if($visible.Count){$matches=$visible}
    if ($matches.Count -ne 1) {throw 'NOT SUPPORTED: unique accessible navigation item not available'}
    if($matches[0].Current.IsOffscreen){$scroll=$null;if(!$matches[0].TryGetCurrentPattern([Windows.Automation.ScrollItemPattern]::Pattern,[ref]$scroll)){throw 'Navigation item is offscreen and cannot be scrolled safely'};$scroll.ScrollIntoView();if($matches[0].Current.IsOffscreen){throw 'Navigation item remains offscreen'}}
    $selection=$null;$invoke=$null
    if ($matches[0].TryGetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern,[ref]$selection)) {$selection.Select()}
    elseif ($matches[0].TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern,[ref]$invoke)) {$invoke.Invoke()}
    else {throw 'NOT SUPPORTED: utility navigation exposes no safe selection/invoke pattern'}
}
function Select-UtilityEvidencePage([IntPtr]$Handle,$Category,$Context) {
    $root=[Windows.Automation.AutomationElement]::FromHandle($Handle)
    if ($Category -in @('CPU','Memory','Storage','GPU')) {
        $w=Get-CaptureWindowDescription $Handle
        if ([InspectionCapture]::Integrity($w.ProcessId) -gt [InspectionCapture]::Integrity($PID)) {throw 'NOT SUPPORTED: target Task Manager is higher integrity than the collector; automatic navigation cannot be trusted. Technician page selection is required; no elevation attempted.'}
    }
    if ($Category -eq 'SystemInformation') {
        $snapshot=Get-AutomaticReadiness $Handle
        if (!$snapshot.SummarySelected) {Select-SemanticNavigation13 $root '^System Summary$' $Handle}
    } elseif ($Category -eq 'DeviceManager' -and $Context.SchemaVersion -ge 6) {
        Select-DeviceManagerSection15 $Handle $Context.DeviceManagerSection
    } elseif ($Category -eq 'Display') {
        Ensure-DisplayEvidenceVisible $Handle
    } elseif ($Category -in @('CPU','Memory','Storage','GPU')) {
        # Alpha 5.2: Task Manager often opens on its last page (CPU by default). If the requested page is already shown
        # and passes the same page proof used to accept the image, capture it without depending on a selection event.
        $script:TaskManagerPageAlreadyShown52=$false
        # Alpha 5.4: HP 15 (5a0000000001) spent 33 s in CPU navigation with no record of which step took it or whether the
        # compact view was expanded. The sub-step timings and steps are reported as one worker stage after navigation.
        $navClock=[Diagnostics.Stopwatch]::StartNew();$script:TaskManagerNavigationSteps51=$null;$script:TaskManagerNavigation54=$null
        if ($Category -ne 'GPU' -and (Test-TaskManagerPageAlreadyShown52 $Handle $Category $Context)) {$script:TaskManagerPageAlreadyShown52=$true;$script:TaskManagerNavigation54=('requested page already shown; proof {0:N2}s' -f $navClock.Elapsed.TotalSeconds);return}
        $proofSeconds=$navClock.Elapsed.TotalSeconds
        Select-TaskManagerPerformance50 $root $Handle
        $performanceSeconds=$navClock.Elapsed.TotalSeconds-$proofSeconds
        $steps=if($script:TaskManagerNavigationSteps51){@($script:TaskManagerNavigationSteps51) -join '>'}else{'Select'}
        $pattern=switch ($Category) {'CPU' {'^CPU(?:\s|$)'} 'Memory' {'^Memory(?:\s|$)'} 'Storage' {
            if ($null -eq $Context.WindowsDiskNumber) {throw 'NOT SUPPORTED: Windows disk mapping unavailable'}
            '^Disk '+[regex]::Escape([string]$Context.WindowsDiskNumber)+'(?:\s|\(|$)'
        } 'GPU' {Get-GpuNavigationPattern17 $Context.GPUIndex}}
        $deadline=(Get-Date).AddSeconds(3);$last=''
        do {
            try {
                # Alpha 5.1: re-read from the handle each attempt; the Performance sidebar is built after page selection.
                $root=[Windows.Automation.AutomationElement]::FromHandle($Handle)
                if($Category -eq 'GPU'){Select-PerformanceGpu164 $root $Context.GPUIndex}
                else {Select-SemanticNavigation13 $root $pattern $Handle}
                $script:TaskManagerNavigation54=('page proof {0:N2}s; Performance tab {1:N2}s (steps {2}); {3} item {4:N2}s' -f $proofSeconds,$performanceSeconds,$steps,$Category,($navClock.Elapsed.TotalSeconds-$proofSeconds-$performanceSeconds))
                return
            } catch {$last=$_.Exception.Message}
            Start-Sleep -Milliseconds 150
        } while ((Get-Date) -lt $deadline)
        throw $last
    }
}
function Test-Phase12Readiness($Category,$Snapshot,$Context) {
    $text=$Snapshot.Text;$selected=@($Snapshot.SelectedNames) -join ' '
    if($Context.SchemaVersion -ge 6 -and $Category -in @('CPU','Memory','Storage','GPU') -and $Snapshot.TaskManagerContent){return (Get-TaskManagerPageProof16 $Category $Snapshot $Context).Ready}
    if ($Context.SchemaVersion -ge 6 -and $Context.DeviceId -and $Category -in @('GPU','Storage')) {
        $name=if ($Category -eq 'GPU') {$Context.GPUNames[0]} else {$Context.DiskModel}
        $index=if ($Category -eq 'GPU') {$Context.GPUIndex} else {$Context.WindowsDiskNumber}
        $label=if ($Category -eq 'GPU') {'GPU'} else {'Disk'}
        $models=@($Snapshot.ContentNames);if(!$Snapshot.PSObject.Properties['ContentNames']){$models=@($Snapshot.ContentText)}
        return ($name -and $selected -match ('\b'+$label+' '+[regex]::Escape([string]$index)+'(?:\s|\(|$)') -and @($models | Where-Object {Test-DeviceModelText15 $_ $name}).Count -gt 0)
    }
    if ($Category -eq 'DeviceManager' -and $Context.SchemaVersion -ge 6) {return ($Snapshot.HasDeviceTree -and $Context.DeviceManagerSection -and $Snapshot.SelectedNames -contains $Context.DeviceManagerSection)}
    switch ($Category) {
        {$_ -in @('SystemInformation','DeviceManager')} {return Test-AutomaticScreenshotContent $Category $text $Snapshot}
        'CPU' {
            $cpuPage=($selected -match '\bCPU\b' -or ($text -match '\bCores\b' -and $text -match 'Logical processors'))
            return ($cpuPage -and $Context.CPUName -and $text.Contains([string]$Context.CPUName))
        }
        'Memory' {return (($selected -match '\bMemory\b' -or ($text -match 'Slots used' -and $text -match '\bSpeed\b')) -and $text -match 'Slots used|Speed' -and $text -match 'Memory')}
        'Storage' {
            $diskPage=($selected -match ('Disk '+[regex]::Escape([string]$Context.WindowsDiskNumber)+'(?:\s|\(|$)') -or ($Context.DiskModelUnique -and $text -match 'Read speed' -and $text -match 'Write speed'))
            return ($diskPage -and $Context.DiskModel -and $text.Contains([string]$Context.DiskModel))
        }
        'GPU' {foreach ($name in @($Context.GPUNames)) {if ($name -and $selected -match ('GPU '+[string]$(if ($null -ne $Context.GPUIndex) {$Context.GPUIndex} else {0})+'(?:\s|$)') -and $text.Contains([string]$name)) {return $true}};return $false}
        'WindowsVersion' {
            $build = [string]$Context.WindowsBuild
            return ($text -match 'Windows' -and $build -match '^\d+$' -and $text -match ('(?<!\d)'+[regex]::Escape($build)+'(?!\d)'))
        }
        'Activation' {return ($text -match 'Activation' -and $text -match 'Activation (?:state|status)|Windows is activated|Windows isn.t activated|not activated|not active')}
        'Display' {return ($text -match 'Display' -and $text -match 'Display resolution|Advanced display')}
        default {return $false}
    }
}
function Start-WindowScreenshotJob([IntPtr]$Handle,$Category,$Mode,$ExpectedProcess,[int]$ReadinessSeconds=10,$BatteryHandle=[IntPtr]::Zero,$Context=$null) {
    $args41=@($PSScriptRoot,$Handle.ToInt64(),$Category,$Mode,$ExpectedProcess,$ReadinessSeconds,$BatteryHandle.ToInt64(),$Context)
    $capture={
        param($Scripts,$Hwnd,$Category,$Mode,$ExpectedProcess,$ReadinessSeconds,$BatteryHwnd,$Context)
        $ErrorActionPreference='Stop'
        $captureStage='Runtime initialization'
        if($Context.Supervised41){Write-WorkerStage $captureStage}else{Write-Information $captureStage -Tags 'LaptopSpecsCaptureStage'}
        try {
        if(!$Context.Supervised41){. (Join-Path $Scripts 'Core.ps1');. (Join-Path $Scripts 'ScreenshotCapture.ps1');. (Join-Path $Scripts 'ProductionCapture.ps1');Initialize-CaptureRuntime}
        $captureStage='Discovery'
        if($Context.Supervised41){Write-WorkerStage $captureStage}else{Write-Information $captureStage -Tags 'LaptopSpecsCaptureStage'}
        if ($Context -and $Context.LaunchProcessId -and $Category -eq 'DeviceManager') {$script:DeviceManagerLaunch13=@{ProcessId=$Context.LaunchProcessId;Created=$Context.LaunchCreated}}
        if ($Hwnd -eq 0 -and $Context -and $Context.ExpectedProcessId) {$candidate=Wait-OwnedUtility $Category $Context 10;$Hwnd=$candidate.Handle}
        elseif ($Hwnd -eq 0 -and $Context) {$candidate=Wait-VerifiedUtility $Category 10;$Hwnd=$candidate.Handle}
        elseif ($Hwnd -eq 0 -and $Mode -eq 'Automatic') {$Hwnd=(Find-UtilityWindow $null $ExpectedProcess 8).ToInt64()}
        $description=Get-CaptureWindowDescription ([IntPtr]$Hwnd)
        # Battery HWND is selected by the parent; reject arbitrary child-process windows.
        if ($Category -eq 'Battery') {$description.DedicatedBatteryViewer=($Hwnd -eq $BatteryHwnd -and (Get-Process -Id $description.ProcessId).ProcessName -eq $ExpectedProcess)}
        if (!(Test-UtilityWindowIdentity $Category $description)) {throw 'Window identity mismatch; no image captured'}
        if ($Context -and $Context.ExpectedProcessId -and ($description.ProcessId -ne $Context.ExpectedProcessId -or [InspectionCapture]::ProcessCreation($description.ProcessId) -ne $Context.ExpectedCreated)) {throw 'Launched process/window identity mismatch'}
        $captureStage='Restore'
        $description=Restore-VerifiedUtility $Category $description
        if ($Context -and $Context.MaximizeWindow) {
            if(![InspectionCapture]::IsZoomed([IntPtr]$Hwnd)){
                [InspectionCapture]::Maximize([IntPtr]$Hwnd)
                Start-Sleep -Milliseconds 200
            }
            $description=Restore-VerifiedUtility $Category $description
        }
        if($Category -eq 'SystemInformation' -and $Context.Owned41){[InspectionCapture]::FitValueColumn([IntPtr]$Hwnd)}
        $captureStage='Navigation'
        if($Context.Supervised41){Write-WorkerStage $captureStage}else{Write-Information $captureStage -Tags 'LaptopSpecsCaptureStage'}
        if ($Context -and $Mode -eq 'Automatic') {
            Select-UtilityEvidencePage ([IntPtr]$Hwnd) $Category $Context
            if($Context.Supervised41 -and $Category -in @('CPU','Memory','Storage','GPU') -and $script:TaskManagerNavigation54){Write-WorkerStage ('Task Manager navigation: '+$script:TaskManagerNavigation54) 'Completed'}
        }
        $captureStage='Page verification'
        if($Context.Supervised41){Write-WorkerStage $captureStage}else{Write-Information $captureStage -Tags 'LaptopSpecsCaptureStage'}
        if($Category -eq 'GPU' -and $Context.SchemaVersion -ge 6){Update-GpuBindingFromVisiblePage17 ([IntPtr]$Hwnd) $Context}
        if($Category -eq 'GPU'){$Context.TechnicianGpuIndexConfirmed=($Mode -eq 'Manual' -and $Context.TechnicianPageConfirmed -and $Context.GpuEvidencePolicyVersion -ge 17)}
        if($Mode -eq 'Manual' -and $Context.SchemaVersion -ge 6 -and $Category -in @('CPU','Memory','Storage','GPU')){
            $proof=[pscustomobject]@{Ready=$false;Reason='Assisted capture: automatic page proof unavailable; technician page/privacy review required'}
            $manualSnapshot=$null;try{$manualSnapshot=Get-AutomaticReadiness ([IntPtr]$Hwnd)}catch{}
            if($manualSnapshot){$proof=Get-TaskManagerPageProof16 $Category $manualSnapshot $Context}
            if($Category -eq 'GPU' -and !$proof.Ready){throw ('GPU identity cannot be verified for assisted capture; no PNG accepted. '+$proof.Reason)}
            if($manualSnapshot -and (Test-TaskManagerContradiction16 $Category $manualSnapshot $Context)){throw 'Visible Performance page contradicts the requested category/device. Select its exact page before assisted capture.'}
        }
        if ($Mode -eq 'Automatic') {
            $deadline=(Get-Date).AddSeconds($ReadinessSeconds);$attempts=0;$ready=$false;$last='No accessible content';$stable=0
            do {
                $attempts++
                try {
                    $snapshot=Get-AutomaticReadiness ([IntPtr]$Hwnd)
                    $ready=if ($Context) {Test-Phase12Readiness $Category $snapshot $Context} else {Test-AutomaticScreenshotContent $Category $snapshot.Text $snapshot}
                    $last='visibleElements={0}; summarySelected={1}; dataControl={2}; deviceTree={3}; treeItems={4}' -f $snapshot.VisibleElements,$snapshot.SummarySelected,$snapshot.HasDataControl,$snapshot.HasDeviceTree,$snapshot.TreeItems
                    # Alpha 5.4: System Summary values must be readable, not one letter wide (HP 15, 5a0000000001).
                    if($ready -and $Category -eq 'SystemInformation' -and $Context.Owned41){
                        $valueWidth=[InspectionCapture]::ValueColumnWidth([IntPtr]$Hwnd)
                        $last+='; valueColumnWidth='+$valueWidth
                        if($valueWidth -ge 0 -and $valueWidth -lt 100){$ready=$false;$last+=' (values not yet readable)'}
                    }
                    if($Context.SchemaVersion -ge 6 -and $Category -in @('CPU','Memory','Storage','GPU')){$proof=Get-TaskManagerPageProof16 $Category $snapshot $Context;$last=$proof.Reason}
                    if($Context.SchemaVersion -ge 6 -and $Category -in @('CPU','Memory','Storage','GPU')){if($ready){$stable++}else{$stable=0};if($stable -lt 2){$ready=$false};$last+='; consecutive ready samples='+$stable+'/2'}
                } catch {$last=$_.Exception.Message;$ready=$false;$stable=0}
                if (!$ready) {Start-Sleep -Milliseconds 250}
            } while (!$ready -and (Get-Date) -lt $deadline)
            if (!$ready) {throw "Readiness failed after $attempts bounded attempts: $last. Correct utility identified; use manual capture."}
        }
        $captureStage='Window identity revalidation'
        $fresh=Get-CaptureWindowDescription ([IntPtr]$Hwnd)
        if ($fresh.ProcessId -ne $description.ProcessId -or !(Test-UtilityWindowIdentity $Category $fresh) -or ($description.SettingsProcessId -and $fresh.SettingsProcessId -ne $description.SettingsProcessId) -or !$fresh.Visible) {throw 'Selected utility window changed before capture'}
        if($Context.SchemaVersion -ge 6 -and $Category -in @('CPU','Memory','Storage','GPU') -and !@(Get-TaskManagerMainWindows16 @($fresh)).Count){throw 'Task Manager main-window eligibility changed before capture; close modal dialogs and retry'}
        if($Category -eq 'Activation'){$beforeCrop=Get-SettingsEvidenceRectangle ([IntPtr]$Hwnd) $Category}
        $captureStage='PrintWindow'
        if($Context.Supervised41){Write-WorkerStage $captureStage}else{Write-Information $captureStage -Tags 'LaptopSpecsCaptureStage'}
        try {$image=[InspectionCapture]::Window([IntPtr]$Hwnd)} catch {
            if (!$Context -or !$Context.AllowTargetRegionFallback) {throw}
            $captureStage='Verified target-region fallback'
            if (![Environment]::UserInteractive) {throw 'Region fallback requires interactive desktop'}
            $null=[InspectionCapture]::Foreground([IntPtr]$Hwnd);Start-Sleep -Milliseconds 250
            $image=[InspectionCapture]::Region([IntPtr]$Hwnd,$true)
        }
        $method=[InspectionCapture]::LastMethod
        $rendered=$null
        if($Category -eq 'Activation'){
            # Alpha 5.1: UI Automation text is not proof of pixels. Recapture (bounded 3 s, 300 ms polls) until every
            # status row UIA reported shows visible ink; otherwise fail rather than keep a blank Activation image.
            $captureStage='Rendered activation status verification'
            $renderClock=[Diagnostics.Stopwatch]::StartNew();$renderAttempts=1
            $rendered=Measure-RenderedStatus51 $image ([IntPtr]$Hwnd) $beforeCrop $method
            while(!$rendered.Rendered -and $renderClock.ElapsedMilliseconds -lt 3000){
                $image.Dispose();Start-Sleep -Milliseconds 300
                $image=[InspectionCapture]::Window([IntPtr]$Hwnd);$method=[InspectionCapture]::LastMethod;$renderAttempts++
                $rendered=Measure-RenderedStatus51 $image ([IntPtr]$Hwnd) $beforeCrop $method
            }
            $rendered|Add-Member -NotePropertyName Attempts -NotePropertyValue $renderAttempts
            if(!$rendered.Rendered){$image.Dispose();throw ('Activation status is reported by Settings but was not painted in '+$renderAttempts+' captures (minimum ink '+$rendered.MinimumInk+' across '+$rendered.Regions+' status rows). No image kept; Retry Missing.')}
        }
        if($Context.SchemaVersion -ge 6 -and $Category -in @('CPU','Memory','Storage','GPU')){
            $captureStage='Post-capture page revalidation'
            try{
                $afterSnapshot=Get-AutomaticReadiness ([IntPtr]$Hwnd)
                if($Mode -eq 'Automatic'){$proof=Assert-TaskManagerCaptureBoundary16 $Category $snapshot $afterSnapshot $Context}
                elseif($Category -eq 'GPU'){$proof=Assert-TaskManagerCaptureBoundary16 $Category $manualSnapshot $afterSnapshot $Context}
                elseif(Test-TaskManagerContradiction16 $Category $afterSnapshot $Context){throw 'Page changed to a different category/device during assisted capture'}
            }catch{if($Mode -eq 'Automatic' -or $Category -eq 'GPU' -or $_.Exception.Message -match 'Page changed'){$image.Dispose();throw}}
        }
        $privacyCrop=$null
        if ($Category -in @('Activation','Display')) {
            $captureStage='Privacy crop'
            try {
                $privacyCrop=Get-SettingsEvidenceRectangle ([IntPtr]$Hwnd) $Category
                if($Category -eq 'Activation'){
                    $after=Get-CaptureWindowDescription ([IntPtr]$Hwnd)
                    if(!(Test-UtilityWindowIdentity $Category $after) -or $after.ProcessId -ne $fresh.ProcessId -or $after.SettingsProcessId -ne $fresh.SettingsProcessId){throw 'Activation utility changed during capture'}
                    foreach($field in 'Left','Top','Right','Bottom','ActivationState'){
                        if($privacyCrop.$field -ne $beforeCrop.$field){throw 'Activation page changed during capture. Retry after Settings settles.'}
                    }
                }
                $image=Crop-UtilityImage $image ([IntPtr]$Hwnd) $privacyCrop $method} catch {$image.Dispose();throw}
        }
        $captureStage='PNG encoding'
        if($Context.Supervised41){Write-WorkerStage $captureStage}else{Write-Information $captureStage -Tags 'LaptopSpecsCaptureStage'}
        $memory=New-Object IO.MemoryStream
        try {$image.Save($memory,[Drawing.Imaging.ImageFormat]::Png);[pscustomobject]@{Png=[Convert]::ToBase64String($memory.ToArray());Provenance=[pscustomobject]@{Owned41=[bool]$Context.Owned41;Handle=$fresh.Handle;ActivationState=$privacyCrop.ActivationState;ProcessId=$fresh.ProcessId;Executable=$fresh.Executable;Class=$fresh.Class;SettingsProcessId=$fresh.SettingsProcessId;Category=$Category;DeviceId=$Context.DeviceId;DeviceName=$Context.DeviceName;DeviceManagerSection=$Context.DeviceManagerSection;PrivacyHints=@($(if ($snapshot.Text -match '[\w.+-]+@[\w.-]+\.[a-zA-Z]{2,}|[a-zA-Z]:\\Users\\') {'Visible account or user-path signal'}));GPUIndex=$Context.GPUIndex;WindowsDiskNumber=$Context.WindowsDiskNumber;CapturedAt=(Get-Date).ToUniversalTime().ToString('o');PageVerified=($Mode -eq 'Automatic');PerformancePageProof=$proof;TechnicianPageConfirmedBeforeCapture=[bool]$Context.TechnicianPageConfirmed;TechnicianAssistedGpu=($Category -eq 'GPU' -and $Mode -eq 'Manual');TechnicianGpuIndexConfirmed=[bool]$Context.TechnicianGpuIndexConfirmed;TechnicianAttestedAt=$(if($Category -eq 'GPU' -and $Mode -eq 'Manual' -and $Context.TechnicianPageConfirmed){(Get-Date).ToUniversalTime().ToString('o')}else{$null});EvidenceLabel=$(if($Category -eq 'GPU' -and $Mode -eq 'Manual'){'Genuine Task Manager screenshot — Technician-assisted GPU identity confirmation.'}else{'Genuine utility screenshot'});CaptureMethod=$method;PhysicalWindowBounds=[InspectionCapture]::PhysicalBounds([IntPtr]$Hwnd);VisibleFrameBounds=[InspectionCapture]::VisibleFrame([IntPtr]$Hwnd);Privacy='Private inspection evidence; review before sharing or exporting images';RegionReviewRequired=($method -like '*CopyFromScreen*');PrivacyCrop=$privacyCrop;RenderedStatus=$rendered;ProcessCreated=[InspectionCapture]::ProcessCreation($fresh.ProcessId);TargetIntegrity=[InspectionCapture]::Integrity($fresh.ProcessId);CollectorIntegrity=[InspectionCapture]::Integrity($PID);NavigationProviders='UIA semantic controls with bounded MSAA fallback; page content checked';PageAlreadyShown=[bool]$script:TaskManagerPageAlreadyShown52}}} finally {$memory.Dispose();$image.Dispose()}
        } catch {throw ('Capture stage '+$captureStage+': '+$_.Exception.Message)}
    }
    if($Context.Supervised41){return & $capture @args41}
    Start-Job -ArgumentList $args41 -ScriptBlock $capture
}
function Receive-WindowScreenshot($Job) {
    if ($Job.State -ne 'Completed') {throw ('Screenshot failed: '+$Job.ChildJobs[0].JobStateInfo.Reason.Message)}
    $result=Receive-Job $Job -ErrorAction Stop
    $script:LastCaptureProvenance13=$null
    $base64=if ($result -is [string]) {$result} else {$script:LastCaptureProvenance13=$result.Provenance;$result.Png}
    $stream=New-Object IO.MemoryStream (,[Convert]::FromBase64String($base64))
    try {$decoded=[Drawing.Image]::FromStream($stream);try {return New-Object Drawing.Bitmap $decoded} finally {$decoded.Dispose()}} finally {$stream.Dispose()}
}
function Invoke-WindowScreenshot([IntPtr]$Handle,$Category,$Mode,$ExpectedProcess,[int]$TimeoutSeconds=20) {
    $job=$null
    try {$job=Start-WindowScreenshotJob $Handle $Category $Mode $ExpectedProcess;if (!(Wait-Job $job -Timeout $TimeoutSeconds)) {throw 'Screenshot operation timed out'};Receive-WindowScreenshot $job}
    finally {if ($job) {Stop-Job $job -ErrorAction SilentlyContinue;Remove-Job $job -Force -ErrorAction SilentlyContinue}}
}
function Open-ScreenshotUtility($Target,$Reports,$StageRelative) {
    switch ($Target.Category) {
        'SystemInformation' {$process=Start-Process -FilePath "$env:SystemRoot\System32\msinfo32.exe" -PassThru}
        {$_ -in @('CPU','Memory','Storage','GPU')} {$process=Start-Process -FilePath "$env:SystemRoot\System32\Taskmgr.exe" -PassThru}
        'WindowsVersion' {$process=Start-Process -FilePath "$env:SystemRoot\System32\winver.exe" -PassThru}
        'DeviceManager' {$process=Start-Process -FilePath "$env:SystemRoot\System32\mmc.exe" -ArgumentList ('"'+$env:SystemRoot+'\System32\devmgmt.msc"') -PassThru}
        'Activation' {$null=Start-Process 'ms-settings:activation';$process=$null}
        'Display' {$null=Start-Process 'ms-settings:display';$process=$null}
        default {throw 'Open the dedicated local battery viewer'}
    }
    return $process
}
function Select-UtilityWindow($Category,$Windows) {
    $candidates=@($Windows | Where-Object {Test-UtilityWindowIdentity $Category $_})
    if ($candidates.Count -eq 1) {return $candidates[0]}
    if ($Category -eq 'SystemInformation') {$usable=@($candidates | Where-Object {Test-UsableUtilityWindow $_});if ($usable.Count -eq 1) {return $usable[0]}}
    if (!$candidates.Count) {throw 'Correct utility window not found; open it or refresh window list'}
    throw 'Multiple matching utility windows; select the intended one manually'
}
function Find-UtilityWindow($Process,$ExpectedName,[int]$TimeoutSeconds=12) {
    $category=if ($ExpectedName -eq 'msinfo32') {'SystemInformation'} elseif ($ExpectedName -eq 'mmc') {'DeviceManager'} else {'CPU'}
    $deadline=(Get-Date).AddSeconds($TimeoutSeconds)
    do {
        $candidates=@(Get-UtilityWindows $category)
        if ($candidates.Count -eq 1) {return [IntPtr]$candidates[0].Handle}
        if ($Process) {$exact=@($candidates | Where-Object {$_.ProcessId -eq $Process.Id});if ($exact.Count -eq 1) {return [IntPtr]$exact[0].Handle}}
        Start-Sleep -Milliseconds 200
    } while ((Get-Date) -lt $deadline)
    throw 'Utility missing or ambiguous. Select the intended window manually.'
}
# Alpha 5.2: true only when the shown Performance page already passes the acceptance proof for this target.
function Test-TaskManagerPageAlreadyShown52([IntPtr]$Handle,$Category,$Context) {
    try {
        $snapshot=Get-AutomaticReadiness $Handle
        if(!$snapshot.TaskManagerContent){return $false}
        return [bool](Get-TaskManagerPageProof16 $Category $snapshot $Context).Ready
    } catch {return $false}
}
