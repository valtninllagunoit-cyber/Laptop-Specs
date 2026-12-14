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
