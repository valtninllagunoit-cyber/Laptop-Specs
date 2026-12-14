param([string]$ResultPath)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
$w=@(Get-Process Taskmgr -ErrorAction Stop|Where-Object {$_.MainWindowHandle -ne 0})
if($w.Count -ne 1){throw 'Need one existing Task Manager main window; no window was changed'}
$p=$w[0];$root=[Windows.Automation.AutomationElement]::FromHandle($p.MainWindowHandle)
$walker=[Windows.Automation.TreeWalker]::ControlViewWalker
function Describe($n){$c=$n.Current;$name=$c.Name;if($name -notmatch '^(GPU(?:\s|$)|Intel.*Graphics|NVIDIA.*|Performance$|Dedicated GPU memory|Shared GPU memory|3D$)'){$name='[omitted]'};[pscustomobject]@{Name=$name;Type=$c.ControlType.ProgrammaticName;AutomationId=$c.AutomationId;Class=$c.ClassName;ProcessId=$c.ProcessId;Offscreen=$c.IsOffscreen;Patterns=@($n.GetSupportedPatterns()|ForEach-Object {$_.ProgrammaticName});Bounds=@($c.BoundingRectangle.X,$c.BoundingRectangle.Y,$c.BoundingRectangle.Width,$c.BoundingRectangle.Height)}}
$queue=New-Object 'Collections.Generic.Queue[object]';$queue.Enqueue($root);$seen=0;$hits=@();$watch=[Diagnostics.Stopwatch]::StartNew()
while($queue.Count -and $seen -lt 2000 -and $watch.Elapsed.TotalSeconds -lt 20){$n=$queue.Dequeue();$seen++;$c=$n.Current;if($c.Name -match '^GPU\s+\d+(?:\s|$)'){$parents=@();$a=$n;for($i=0;$a -and $i -lt 7;$i++){$parents+=@(Describe $a);$a=$walker.GetParent($a)};$children=@();$ch=$walker.GetFirstChild($n);for($i=0;$ch -and $i -lt 16;$i++){$children+=@(Describe $ch);$ch=$walker.GetNextSibling($ch)};$hits+=@([pscustomobject]@{Node=(Describe $n);Ancestors=$parents;Children=$children})};$child=$walker.GetFirstChild($n);$count=0;while($child -and $count -lt 100){$queue.Enqueue($child);$child=$walker.GetNextSibling($child);$count++}}
[pscustomobject]@{ProcessId=$p.Id;Handle=$p.MainWindowHandle.ToInt64();ProcessStart=$p.StartTime.ToUniversalTime().ToString('o');NodesRead=$seen;Truncated=($queue.Count -gt 0);Hits=$hits;ReadOnly=$true}|ConvertTo-Json -Depth 12|Set-Content -LiteralPath $ResultPath -Encoding UTF8
Get-Content -LiteralPath $ResultPath -Raw