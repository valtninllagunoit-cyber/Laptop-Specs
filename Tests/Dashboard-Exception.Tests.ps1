# Visible message-loop regression. No inspection or capture is invoked.
param([string]$ResultPath)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
$project=Split-Path $PSScriptRoot -Parent
. (Join-Path $project 'Portable\LAPTOP SPEC\Scripts\Core.ps1')
. (Join-Path $project 'Portable\LAPTOP SPEC\App\InspectionDashboard.ps1')
$tokens=$null;$errors=$null;$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'Dashboard-Layout.Tests.ps1'),[ref]$tokens,[ref]$errors)
$definition=$ast.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'New-LayoutRecord'},$true)
. ([scriptblock]::Create($definition.Extent.Text))
Add-Type -TypeDefinition @"
using System;
using System.Reflection;
using System.Windows.Forms;
public static class DashboardWheelProbe {
 public static bool Raise(Control grid,int delta) {
  var e=new HandledMouseEventArgs(MouseButtons.None,0,20,20,delta);
  typeof(Control).GetMethod("OnMouseWheel",BindingFlags.Instance|BindingFlags.NonPublic).Invoke(grid,new object[]{e});
  return e.Handled;
 }
}
"@ -ReferencedAssemblies @([Windows.Forms.Control].Assembly.Location,[System.ComponentModel.Component].Assembly.Location)
$results=New-Object 'System.Collections.Generic.List[object]'
function Check($Condition,$Name) {if (!$Condition) {throw ('FAIL: '+$Name)};$results.Add([pscustomobject]@{Result='PASS';Check=$Name});Write-Host ('PASS: '+$Name)}
# Reproduce the original forbidden setter inside the framework's real Fill pass.
$legacy=New-Object Windows.Forms.Form;$legacy.Text='Regression: old fill conflict (disposable)';$legacy.ClientSize=New-Object Drawing.Size 650,250
$probe=New-Object Windows.Forms.DataGridView;$probe.Dock='Fill';$probe.AllowUserToAddRows=$false;$probe.AutoSizeColumnsMode='Fill'
$null=$probe.Columns.Add('A','A');$null=$probe.Columns.Add('B','B');$null=$probe.Rows.Add('mock','mock');$legacy.Controls.Add($probe)
$state=@{Exceptions=New-Object 'System.Collections.Generic.List[string]';Armed=$false}
$probe.Add_ColumnWidthChanged(({if ($state.Armed) {try {$probe.ScrollBars='Horizontal'} catch {$state.Exceptions.Add($_.Exception.Message)}}}).GetNewClosure())
$legacy.Show();$state.Armed=$true
foreach ($w in @(700,800,900,600)) {$probe.Columns[0].FillWeight+=5;$legacy.ClientSize=New-Object Drawing.Size $w,250}
Check (@($state.Exceptions | Where-Object {$_ -match 'auto-filled column'}).Count -gt 0) 'Original ScrollBars/Fill conflict reproduced in visible grid and caught by test'
$legacy.Dispose()
$v=New-InspectionDashboardView (New-LayoutRecord) 1366 768
$v.Form.Text='VISIBLE REGRESSION - synthetic dashboard (auto closes)';$v.Header.Text='Synthetic visible regression: resizing, fill weights, row edits, scrolling. No inspection.'
$v.Form.MaximumSize=New-Object Drawing.Size 5000,4000
$v.Save.Enabled=$false;$v.Retry.Enabled=$false;$v.Consent.Enabled=$false
foreach ($c in $v.Cards.Values) {$c.Manual.Enabled=$false;$c.Retry.Enabled=$false;$c.Enlarge.Enabled=$false}
$trace=@{Inline=0;Events=0}
foreach ($c in $v.Cards.Values) {$c.Grid.Add_ColumnWidthChanged(({param($sender,$e) $before=$v.LayoutPasses;Request-DashboardLayout $v;$trace.Events++;if ($v.LayoutPasses -ne $before) {$trace.Inline++}}).GetNewClosure())}
$run=@{Step=0;Pending=$false;Failure=$null;BeforePasses=0}
$sizes=@(@(1366,768),@(1920,1080),@(2560,1440),@(900,650),@(1366,768))
$testTimer=New-Object Windows.Forms.Timer;$testTimer.Interval=350
$testTimer.Add_Tick({
    try {
        if ($run.Step -lt $sizes.Count) {
            $size=$sizes[$run.Step]
            if (!$run.Pending) {
                $v.Form.ClientSize=New-Object Drawing.Size $size[0],$size[1]
                for ($i=0;$i -lt 12;$i++) {$v.Cards.Memory.Grid.Columns['Value'].FillWeight=30+($i%5)}
                $v.Cards.CPU.Grid.Rows[0].Cells[1].Value='Long CPU name: Intel(R) Core(TM) i7-8565U CPU @ 1.80GHz - synthetic regression'
                $run.Pending=$true;return
            }
            if ($v.LayoutDirty -or $v.LayoutBusy) {return}
            Check ($v.Form.Visible -and !$v.LayoutFailed -and $v.LayoutErrors.Count -eq 0) ('Visible resize without UI exception: '+($size -join 'x'))
            Check ($v.Form.ClientSize.Width -eq $size[0] -and $v.Form.ClientSize.Height -eq $size[1]) ('Actual client size: '+($size -join 'x'))
            Check ($v.Scroll.Bottom -le $v.Footer.Top+2 -and $v.Footer.Bottom -le $v.Form.ClientSize.Height+2) 'Footer remains separate and inside client area'
            Check (@($v.Cards.Values | Where-Object {$_.Grid.ScrollBars -ne 'Both' -or $_.Grid.AutoSizeColumnsMode -ne 'Fill'}).Count -eq 0) 'Scrollbar policy stays invariant while Fill weights and width change'
            if ($size[0] -ge 1366) {Check (!$v.Cards.Memory.NeedsInternalScroll -and $v.Cards.Memory.ContentHeight -ge $v.Cards.Memory.TotalTableHeight) 'Eight wrapped memory rows fit at requested size';Check ($v.Cards.Memory.Grid.Height -ge $v.Cards.Memory.TotalTableHeight-2) 'Actual grid viewport includes headers and all eight rows without margin clipping'}
            if ($ResultPath -and $run.Step -lt 3) {
                $render=New-Object Drawing.Bitmap $v.Form.Width,$v.Form.Height
                try {$v.Form.DrawToBitmap($render,(New-Object Drawing.Rectangle 0,0,$render.Width,$render.Height));$render.Save(($ResultPath+'.'+($size -join 'x')+'.render.png'),[Drawing.Imaging.ImageFormat]::Png)} finally {$render.Dispose()}
            }
            $run.Pending=$false;$run.Step++;return
        }
        Check ($trace.Events -gt 0 -and $trace.Inline -eq 0) 'ColumnWidthChanged queues layout without running it inside Fill sizing'
        Check ($v.LayoutPasses -gt 1) 'Deferred UI timer actually performed layout passes'
        # Deliver a real WinForms wheel event to an ordinary fitting grid.
        $v.Scroll.AutoScrollPosition=New-Object Drawing.Point 0,0
        $handled=[DashboardWheelProbe]::Raise($v.Cards.Activation.Grid,-120)
        Check ($handled -and $v.Scroll.AutoScrollPosition.Y -lt 0) 'WinForms mouse-wheel event scrolls the main dashboard'
        Check ($v.Cards.CPU.Grid.Rows[0].Height -gt 28) 'Long processor value wraps'
        $testTimer.Stop();$v.Form.Close()
    } catch {$run.Failure=$_ | Out-String;$testTimer.Stop();$v.Form.Close()}
})
$v.Form.Add_Shown({$testTimer.Start()})
try {[Windows.Forms.Application]::Run($v.Form)} finally {$testTimer.Dispose();$v.Form.Dispose()}
$failedView=New-InspectionDashboardView (New-LayoutRecord) 800 600
try {
    $realBody=$failedView.Body;$failedView.Body=$null
    Invoke-SafeDashboardLayout $failedView
    Check ($failedView.LayoutFailed -and !$failedView.Save.Enabled -and $failedView.LayoutErrors.Count -eq 1 -and $failedView.LastLayoutError -match 'Dashboard-') 'Injected layout error produces diagnostic and disables approval instead of escaping'
    $failedView.Body=$realBody
} finally {$failedView.Form.Dispose()}
$output=[pscustomobject]@{Runtime=$PSVersionTable.PSVersion.ToString();Visible=$true;Passed=$results.Count;Failure=$run.Failure;OriginalConflictCount=$state.Exceptions.Count;InlineLayoutRuns=$trace.Inline;LayoutPasses=$v.LayoutPasses;Checks=@($results.ToArray())}
if ($ResultPath) {$output | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $ResultPath -Encoding UTF8}
if ($run.Failure) {throw $run.Failure}
Write-Host ($results.Count.ToString()+' visible regression checks passed; 0 failed')

