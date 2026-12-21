function Get-PerformanceNavigationItem164($Element,$Root,[bool]$AllowOffscreenGpu=$false) {
    # A label alone never proves sidebar membership. Require a small, actionable
    # same-process item containing a single Performance index, outside the detail
    # pane. Use provider patterns, never coordinate clicks or descendant models
    # gathered from the entire window.
    # Task Manager exposes virtualized/offscreen GPU buttons with InvokePattern.
    # Their bounded same-process index/model association is navigation evidence,
    # not capture readiness: the active detail pane must still pass exact model,
    # metrics and stable window/device proof before and after screenshot capture.
    $candidate=$Element
    $bounds=$Root.Current.BoundingRectangle
    for($depth=0;$candidate -and $depth -lt 8;$depth++) {
        $current=$candidate.Current
        if($current.ProcessId -ne $Root.Current.ProcessId) {return}
        if($current.ControlType -in @([Windows.Automation.ControlType]::List,[Windows.Automation.ControlType]::Tree,[Windows.Automation.ControlType]::Tab)) {return}
        $selection=$null;$invoke=$null
        $actionable=($candidate.TryGetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern,[ref]$selection) -or $candidate.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern,[ref]$invoke))
        if($actionable -and (!$current.IsOffscreen -or $AllowOffscreenGpu)) {
            $rectangle=$current.BoundingRectangle
            if($rectangle.Width -le 0 -or $rectangle.Height -le 0 -or $rectangle.Width -gt $bounds.Width*0.48 -or $rectangle.Left -gt $bounds.Left+$bounds.Width*0.40) {return}
            $names=@($current.Name)+@($candidate.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition) | Where-Object {(!$_.Current.IsOffscreen -or $AllowOffscreenGpu) -and $_.Current.ProcessId -eq $current.ProcessId} | ForEach-Object {$_.Current.Name})
            $indices=@($names | Where-Object {$_ -match '^(GPU|Disk)\s+\d+(?:\s|\(|$)'} | ForEach-Object {if($_ -match '^(GPU|Disk)\s+(\d+)'){ $Matches[1]+' '+[int]$Matches[2] }} | Select-Object -Unique)
            if($indices.Count -ne 1) {return}
            if($current.IsOffscreen -and $indices[0] -notmatch '^GPU '){return}
            return [pscustomobject]@{Element=$candidate;Names=@($names | Where-Object {$_} | Select-Object -Unique);IndexLabel=$indices[0];ControlType=$current.ControlType.ProgrammaticName;Pattern=$(if($selection){'SelectionItem'}else{'Invoke'})}
        }
        $candidate=[Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($candidate)
    }
}

function Select-PerformanceGpu164($Root,[int]$Index) {
    $pattern=Get-GpuNavigationPattern17 $Index
    $candidates=@{}
    foreach($node in $Root.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)) {
        if($node.Current.Name -notmatch $pattern){continue}
        $item=Get-PerformanceNavigationItem164 $node $Root $true
        if($item -and $item.IndexLabel -eq ('GPU '+$Index)) {$candidates[($item.Element.GetRuntimeId() -join '-') ]=$item}
    }
    if($candidates.Count -ne 1){throw 'GPU navigation has no unique actionable sidebar item; use Technician-Assisted GPU Capture'}
    $item=@($candidates.Values)[0]
    $action=$null
    if($item.Element.TryGetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern,[ref]$action)) {$action.Select()}
    elseif($item.Element.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern,[ref]$action)) {$action.Invoke()}
    else {throw 'GPU sidebar navigation pattern changed before selection'}
}

# Alpha 5.0: Windows 10 Task Manager opens in its compact "Fewer details" view until a user expands it once
# (the default on a freshly installed or rarely used Windows 10). That view has no tabs, so the Performance
# navigation item does not exist. Windows 11 Task Manager has no compact view. These helpers expand only a
# verified Task Manager window, only through its own unique "More details" control, and report the observed
# view (control counts only; process names and window titles are never recorded).

# Pure: classifies the view from accessible control facts. Used live and by offline fixtures.
function Get-TaskManagerViewState50([object[]]$Controls) {
    $controls=@($Controls|Where-Object {$_})
    $performance=@($controls|Where-Object {$_.Name -eq 'Performance' -and $_.Type -in @('TabItem','ListItem','RadioButton','Button','Custom')}).Count
    $more=@($controls|Where-Object {$_.Name -eq 'More details' -and $_.Type -in @('Button','Hyperlink','Custom')}).Count
    $fewer=@($controls|Where-Object {$_.Name -eq 'Fewer details' -and $_.Type -in @('Button','Hyperlink','Custom')}).Count
    $tabs=@($controls|Where-Object {$_.Type -eq 'TabItem'}).Count
    $view=if($performance -ge 1){'Expanded'}elseif($more -eq 1){'Compact'}else{'Unrecognized'}
    [pscustomobject]@{View=$view;PerformanceItems=$performance;MoreDetails=$more;FewerDetails=$fewer;TabItems=$tabs}
}
function Get-TaskManagerControls50($Root) {
    @(foreach($node in $Root.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)) {
        $c=$node.Current
        if($c.IsOffscreen){continue}
        $type=$c.ControlType.ProgrammaticName -replace '^ControlType\.',''
        if(($type -in @('TabItem','ListItem','RadioButton','Button','Hyperlink','Custom') -and $c.Name -in @('Performance','More details','Fewer details')) -or $type -eq 'TabItem'){
            [pscustomobject]@{Name=$c.Name;Type=$type;Element=$node}
        }
    })
}
function Get-TaskManagerViewSummary50($State) {
    'Task Manager view '+$State.View+' (Performance items '+$State.PerformanceItems+', tabs '+$State.TabItems+', More details '+$State.MoreDetails+', Fewer details '+$State.FewerDetails+'; Windows build '+[Environment]::OSVersion.Version.Build+')'
}
# Alpha 5.1: DirectUI rebuilds the Task Manager tree when the compact view expands. An element tree captured
# before expansion never shows the new tabs, so every probe after a state change starts from the window handle.
function Get-TaskManagerFreshRoot51($Root,[IntPtr]$Handle) {
    if($Handle -ne [IntPtr]::Zero){return [Windows.Automation.AutomationElement]::FromHandle($Handle)}
    $Root
}
# Pure: decides the next bounded step from the observed view. Used live and by offline fixtures.
#   Select  - the Performance item is exposed; select it semantically.
#   Expand  - a unique More details control exists and expansion was not yet attempted.
#   Wait    - expansion happened (or Fewer details is shown) and the tree is still rebuilding.
#   Fail    - nothing safe to do.
function Get-TaskManagerNextStep51($State,[bool]$ExpansionAttempted) {
    if($State.View -eq 'Expanded'){return 'Select'}
    if($State.View -eq 'Compact' -and !$ExpansionAttempted){return 'Expand'}
    if($ExpansionAttempted -or $State.FewerDetails -ge 1){return 'Wait'}
    'Fail'
}
# Expands a compact view once. Returns the state after a bounded wait (3 s) for the Performance item to appear.
function Expand-TaskManagerCompact50($Root,[IntPtr]$Handle=[IntPtr]::Zero) {
    $controls=@(Get-TaskManagerControls50 $Root)
    $state=Get-TaskManagerViewState50 $controls
    if($state.View -ne 'Compact'){return $state}
    $button=@($controls|Where-Object {$_.Name -eq 'More details' -and $_.Type -in @('Button','Hyperlink','Custom')})[0].Element
    $invoke=$null
    if(!$button.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern,[ref]$invoke)){throw ('NOT SUPPORTED: compact Task Manager exposes no safe More details action. '+(Get-TaskManagerViewSummary50 $state))}
    $invoke.Invoke()
    $script:TaskManagerExpansionAttempted51=$true
    $clock=[Diagnostics.Stopwatch]::StartNew()
    do {
        Start-Sleep -Milliseconds 150
        $state=Get-TaskManagerViewState50 @(Get-TaskManagerControls50 (Get-TaskManagerFreshRoot51 $Root $Handle))
        if($state.View -eq 'Expanded'){$script:TaskManagerExpanded50=$true;return $state}
    } while($clock.ElapsedMilliseconds -lt 3000)
    $state
}
# Selects the Performance page on Windows 10 (compact or expanded) and Windows 11 Task Manager.
# Every retry re-reads the tree from the window handle and retries the same semantic UIA/MSAA navigation;
# no coordinates, no blind delay: each wait is a 150 ms poll inside one 6 s budget.
function Select-TaskManagerPerformance50($Root,[IntPtr]$Handle) {
    try {Select-SemanticNavigation13 $Root '^Performance$' $Handle;return}
    catch {$first=$_.Exception.Message}
    $script:TaskManagerExpansionAttempted51=$false
    $clock=[Diagnostics.Stopwatch]::StartNew();$last=$first;$state=$null;$steps=New-Object Collections.Generic.List[string]
    do {
        $root=Get-TaskManagerFreshRoot51 $Root $Handle
        $state=Get-TaskManagerViewState50 @(Get-TaskManagerControls50 $root)
        $step=Get-TaskManagerNextStep51 $state ([bool]$script:TaskManagerExpansionAttempted51)
        if(!$steps.Count -or $steps[$steps.Count-1] -ne $step){$steps.Add($step)}
        switch($step){
            'Select' {try {Select-SemanticNavigation13 $root '^Performance$' $Handle;$script:TaskManagerNavigationSteps51=@($steps);return} catch {$last=$_.Exception.Message}}
            'Expand' {
                $state=Expand-TaskManagerCompact50 $root $Handle
                # Alpha 5.2: Intel NUC 19045 (5a0000000003): after More details the same Task Manager process kept
                # "Fewer details" with no tabs for the whole budget, while a newly launched Task Manager (opened expanded
                # by its saved preference) navigated in 1.2 s. Waiting longer here is wasted; stop after the bounded
                # expansion wait so the worker can relaunch its own Task Manager once.
                if($state.View -ne 'Expanded'){$steps.Add('Relaunch');$script:TaskManagerNavigationSteps51=@($steps)
                    throw ($first+'. Compact view was expanded. Steps '+(@($steps) -join '>')+'. '+(Get-TaskManagerViewSummary50 $state))}
                continue
            }
            'Fail'   {throw ($first+'. '+(Get-TaskManagerViewSummary50 $state))}
        }
        Start-Sleep -Milliseconds 150
    } while($clock.ElapsedMilliseconds -lt 6000)
    $script:TaskManagerNavigationSteps51=@($steps)
    throw ($last+'. '+$(if($script:TaskManagerExpansionAttempted51){'Compact view was expanded. '}else{''})+'Steps '+(@($steps) -join '>')+'. '+(Get-TaskManagerViewSummary50 $state))
}
# Alpha 5.2 (pure): true when the failure is the expanded-but-unexposed Task Manager seen on Windows 10, which a fresh
# Task Manager process (opened expanded by its own saved preference) resolves. Nothing else triggers a relaunch.
function Test-TaskManagerRelaunchCase52([string]$Failure,[string]$Category) {
    return ($Category -in @('CPU','Memory','Storage','GPU') -and $Failure -match 'Compact view was expanded\. Steps [A-Za-z>]*Relaunch')
}
# Alpha 5.2: closes the Task Manager this worker launched, verified by process id and creation time. Returns $true when
# it exited within the bound (Task Manager stores its expanded preference as it closes).
function Close-OwnedTaskManager52([int]$ProcessId,[long]$Created,[int]$Milliseconds=3000) {
    $process=$null
    try{$process=Get-Process -Id $ProcessId -ErrorAction Stop}catch{return $true}
    try{
        if([InspectionCapture]::ProcessCreation($ProcessId) -ne $Created -or $process.ProcessName -ne 'Taskmgr'){return $false}
        $null=$process.CloseMainWindow()
        return $process.WaitForExit($Milliseconds)
    }finally{$process.Dispose()}
}
