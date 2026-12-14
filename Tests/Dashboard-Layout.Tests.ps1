# No hardware queries, utilities, report writes, or displayed windows.
$ErrorActionPreference='Stop'
$project=Split-Path $PSScriptRoot -Parent
. (Join-Path $project 'Portable\LAPTOP SPEC\Scripts\Core.ps1')
. (Join-Path $project 'Portable\LAPTOP SPEC\App\InspectionDashboard.ps1')
$script:passed=0
function Assert($Condition,$Message) {if (!$Condition) {throw "FAIL: $Message"};$script:passed++;Write-Host "PASS: $Message"}
Write-Host ('Runtime: '+$PSVersionTable.PSVersion)
function New-LayoutRecord {
    $manifest=New-Phase12Manifest
    ($manifest.Entries | Where-Object {$_.Category -eq 'CPU'}).Captures=@([pscustomobject]@{File='NO IMAGE LOADED BY LAYOUT TEST'})
    $fields=@()
    foreach ($category in @('SystemInformation','CPU','Memory','Storage','GPU','WindowsVersion','Activation','DeviceManager','Display','Battery','Security')) {
        $count=if ($category -eq 'Memory') {8} elseif ($category -eq 'Security') {12} elseif ($category -eq 'Activation') {2} else {6}
        for ($i=0;$i -lt $count;$i++) {
            $value=switch ($category) {'CPU' {'Intel(R) Core(TM) i7-8565U CPU @ 1.80GHz - long processor name'} 'Storage' {'Samsung SSD 860 EVO 500GB; 500107862016 bytes; 465.76 GiB; SATA; Windows disk 0'} 'GPU' {'NVIDIA GeForce MX250; Intel(R) UHD Graphics 620; classification requires verification'} default {'Reported value '+$i}}
            $fields+=[pscustomobject]@{Category=$category;Key=$category+$i;Label='Specification '+$i;Value=$value;ReportedValue=$value;Status='REQUIRES VERIFICATION';VerificationNote='Technician source note; original evidence preserved';Source='FICTIONAL LAYOUT FIXTURE'}
        }
    }
    [pscustomobject]@{SchemaVersion=4;Screenshots=$manifest;ReviewFields=$fields}
}
foreach ($resolution in @(@(1366,768),@(1920,1080),@(2560,1440),@(800,600))) {
    $v=New-InspectionDashboardView (New-LayoutRecord) $resolution[0] $resolution[1]
    try {
        $v.Form.PerformLayout();$v.Layout.PerformLayout();& $v.Resize
        Assert (!$v.Form.Visible) "No live UI displayed at $($resolution -join 'x')"
        Assert ($v.Footer.Bottom -le $v.Form.ClientSize.Height+2 -and $v.Save.Parent -eq $v.Footer -and $v.Scroll.Bottom -le $v.Footer.Top+2) 'Footer remains outside expanding scroll content'
        Assert ($v.Scroll.AutoScroll -and $v.Body.Height -gt $v.Scroll.Height) 'Dashboard provides primary vertical scrolling'
        foreach ($category in @('CPU','Memory','Storage','GPU','Activation','Security')) {
            $c=$v.Cards[$category]
            Assert ($c.Table.ColumnStyles[0].Width -eq 40 -and $c.Table.ColumnStyles[1].Width -eq 60) "$category keeps evidence/specification proportions"
            Assert ($c.Table.GetRow($c.Enlarge.Parent) -eq 2 -and $c.Retry.Parent -eq $c.Enlarge.Parent -and $c.Manual.Parent -eq $c.Enlarge.Parent) "$category retains three evidence controls"
            if ($category -eq 'Security' -or ($resolution[0] -eq 800 -and $c.TotalTableHeight -gt $c.ContentHeight)) {
                Assert ($c.NeedsInternalScroll -and $c.ContentHeight -lt $c.TotalTableHeight) 'Oversized category uses bounded internal scrolling'
            } else {
                Assert (!$c.NeedsInternalScroll -and $c.TotalTableHeight -le $c.ContentHeight) "$category rows fit without nested vertical scrolling"
            }
        }
        Assert ($v.Cards.Activation.Group.Height -lt $v.Cards.Memory.Group.Height) 'Few-row category avoids excessive blank space'
        Assert ($v.Cards.CPU.ContentHeight -ge 220 -and $v.Cards.CPU.Picture.SizeMode -eq 'Zoom') 'Evidence category provides taller aspect-preserving preview'
        Assert ($resolution[0] -eq 800 -or ($v.Cards.Memory.Grid.Rows.Count -eq 8 -and $v.Cards.Memory.Grid.Rows.GetRowsHeight([Windows.Forms.DataGridViewElementStates]::Visible)+$v.Cards.Memory.Grid.ColumnHeadersHeight -le $v.Cards.Memory.ContentHeight)) 'Eight memory rows fit at requested resolutions; narrow fallback may scroll'
        Assert ($v.Cards.CPU.Grid.Rows[0].Cells[1].ToolTipText.Contains('Intel(R) Core(TM) i7-8565U') -and $v.Cards.CPU.Grid.Rows[0].Cells[1].ToolTipText.Contains('Original:')) 'Full-value tooltip retains original observation provenance'
        Assert ($v.Cards.Storage.Grid.DefaultCellStyle.WrapMode -eq 'True' -and $v.Cards.GPU.Grid.Columns['Value'].FillWeight -gt $v.Cards.GPU.Grid.Columns['Field'].FillWeight) 'Long specification text wraps with extra value-column space'
        Assert ($v.Cards.GPU.Grid.Columns['State'].Width -ge 145 -and $v.Cards.GPU.Grid.Columns['Note'].Width -ge 80) 'State and note columns retain minimum readable widths'
        $sameGrid=$v.Cards.Memory.Grid;$sameRow=$sameGrid.Rows[0]
        $v.Scroll.AutoScrollPosition=New-Object Drawing.Point 0,300
        Assert ([object]::ReferenceEquals($sameGrid,$v.Cards.Memory.Grid) -and [object]::ReferenceEquals($sameRow,$v.Cards.Memory.Grid.Rows[0])) 'Ordinary scroll retains existing grids and rows'
        $watch=[Diagnostics.Stopwatch]::StartNew()
        $v.Cards.Memory.Grid.Rows[0].Cells[1].Value=('Long editable specification value. '*8)
        & $v.Resize;$watch.Stop()
        Assert ($v.Cards.Memory.Grid.Rows[0].Height -gt 28 -and $watch.Elapsed.TotalSeconds -lt 5) 'Wrapped edit remeasures rows without rebuilding the dashboard'
    } finally {$v.Form.Dispose()}
}
foreach ($scale in @(1.25,1.5,2.0)) {
    $v=New-InspectionDashboardView (New-LayoutRecord) 1366 768
    try {$v.Form.Scale((New-Object Drawing.SizeF $scale,$scale));$v.Form.PerformLayout();& $v.Resize
        Assert ($v.Footer.Bottom -le $v.Form.ClientSize.Height+2 -and $v.Scroll.Bottom -le $v.Footer.Top+2) "Footer remains separate at $($scale*100)% scale"
    } finally {$v.Form.Dispose()}
}
foreach ($resolution in @(@(1366,768),@(1920,1080))) {
    foreach ($scale in @(1,1.25,1.5,2,3)) {
        $record=New-LayoutRecord
        $record.SchemaVersion=6
        $record | Add-Member ReviewPolicyVersion 18
        $v=New-InspectionDashboardView $record $resolution[0] $resolution[1]
        try {
            $v.Form.Scale((New-Object Drawing.SizeF $scale,$scale))
            $v.Form.PerformLayout()
            $controls=@($v.SpecsReviewed,$v.Retention,$v.ImagesReviewed,$v.PrivateConsent,$v.UnresolvedAck,$v.Consent,$v.Save)
            $order=@($controls | ForEach-Object {$v.Footer.Controls.GetChildIndex($_)})
            Assert (($order -join ',') -eq (($order | Sort-Object) -join ',')) 'Modern approvals follow review order'
            Assert (!$v.PrivateConsent.Checked -and !$v.Consent.Checked) 'Private text and final approval start unchecked'
            Assert ($v.Footer.Bottom -le $v.Form.ClientSize.Height+2 -and $v.Scroll.Bottom -le $v.Footer.Top+2) 'Modern approval footer stays separate'
        } finally {$v.Form.Dispose()}
    }
}
Write-Host "$script:passed layout checks passed; 0 failed"
