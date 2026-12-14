param([Parameter(Mandatory=$true)][string]$Output)
$ErrorActionPreference='Stop'
$scripts=Join-Path (Split-Path $PSScriptRoot -Parent) 'scripts\Legacy\Scripts'
. (Join-Path $scripts 'Core.ps1')
. (Join-Path $scripts 'ScreenshotCapture.ps1')
Initialize-CaptureRuntime
$hardware=@(Get-CimInstance Win32_VideoController -OperationTimeoutSec 5 | Select-Object Name,PNPDeviceID,DriverVersion,Status)
$windows=@(Get-UtilityWindows GPU)
if(!$windows.Count){Start-Process -FilePath "$env:WINDIR\System32\Taskmgr.exe";$windows=@(Wait-VerifiedUtility GPU 10)}
if($windows.Count -ne 1){throw 'No unique verified native Task Manager window for observation'}
$window=Restore-VerifiedUtility GPU $windows[0]
$mapping=$null;$mappingError=$null
try{$mapping=Find-PerformanceMapping16}catch{$mappingError=$_.Exception.Message}
$root=[Windows.Automation.AutomationElement]::FromHandle([IntPtr]$window.Handle)
$nodes=$root.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)
$performance=@($nodes | Where-Object {$_.Current.Name -match '^Performance(?:\s|$)' -and !$_.Current.IsOffscreen})
if($performance.Count -eq 1){
    $pattern=$null
    if($performance[0].TryGetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern,[ref]$pattern)){$pattern.Select()}
    elseif($performance[0].TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern,[ref]$pattern)){$pattern.Invoke()}
    Start-Sleep -Milliseconds 700
}
$nodes=$root.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)
$result=@(foreach($node in $nodes){
    if($node.Current.Name -notmatch '^(GPU|Disk)\s+\d+(?:\s|\(|$)'){continue}
    $chain=@();$parent=$node
    for($depth=0;$parent -and $depth -lt 5;$depth++){
        $c=$parent.Current;$r=$c.BoundingRectangle
        # Names restricted to a bounded GPU item. Other sidebar labels/content are not exported.
        $name=if($depth -eq 0 -or $c.Name -match '^GPU\s+\d+'){$c.Name}else{'[ancestor]'}
        $itemNames=@()
        if($r.Width -lt $root.Current.BoundingRectangle.Width*0.48 -and $r.Height -le 150){$itemNames=@($parent.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)|Select-Object -First 15|ForEach-Object{$_.Current.Name})}
        $chain+=@([pscustomobject]@{Depth=$depth;Name=$name;Type=$c.ControlType.ProgrammaticName;AutomationId=$c.AutomationId;Offscreen=$c.IsOffscreen;Bounds=@($r.X,$r.Y,$r.Width,$r.Height);ItemNames=$itemNames;Patterns=@($parent.GetSupportedPatterns() | ForEach-Object {$_.ProgrammaticName})})
        $parent=[Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($parent)
    }
    [pscustomobject]@{Index=$node.Current.Name;Chain=$chain}
})
[pscustomobject]@{ObservedAt=(Get-Date).ToUniversalTime().ToString('o');ProcessId=$window.ProcessId;Window=$window;Hardware=$hardware;ExistingMapping=$mapping.Entries;MappingError=$mappingError;WorkerIntegrity=[InspectionCapture]::Integrity($PID);Elements=$nodes.Count;Navigation=@($nodes|Select-Object -First 2048|ForEach-Object{[pscustomobject]@{Name=$(if($_.Current.Name -match '^(Performance|Processes|Task Manager|Navigation)(?:\s|$)'){$_.Current.Name}else{'[omitted]'});Id=$_.Current.AutomationId;Type=$_.Current.ControlType.ProgrammaticName;Offscreen=$_.Current.IsOffscreen}});Entries=$result;GenuineAccessibilityObservation=$true;ScreenshotCaptured=$false}|ConvertTo-Json -Depth 10|Set-Content -LiteralPath $Output -Encoding UTF8
