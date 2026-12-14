param([string]$OutputDirectory)
$ErrorActionPreference='Stop';$root=Join-Path (Split-Path $PSScriptRoot -Parent) 'Portable\LAPTOP SPEC\Scripts';. (Join-Path $root 'Core.ps1');. (Join-Path $root 'ScreenshotCapture.ps1');Initialize-CaptureRuntime
$w=Select-UtilityWindow Display @(Get-UtilityWindows Display)
$rootNode=[Windows.Automation.AutomationElement]::FromHandle([IntPtr]$w.Handle)
$nodes=$rootNode.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)
@($nodes | Where-Object {$_.Current.Name -match '(?i)display|resolution|scale|orientation|brightness'} | ForEach-Object {[pscustomobject]@{Name=$_.Current.Name;Type=$_.Current.ControlType.ProgrammaticName;Offscreen=$_.Current.IsOffscreen;Bounds=$_.Current.BoundingRectangle.ToString()}}) | ConvertTo-Json -Depth 3 | Set-Content (Join-Path $OutputDirectory 'DisplayReadinessNodes.json') -Encoding UTF8
