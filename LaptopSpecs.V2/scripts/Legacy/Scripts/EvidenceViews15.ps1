function Get-DeviceManagerSections15 {
    @('Display adapters','Disk drives','Processors','Batteries','Cameras','Keyboards','Mice and other pointing devices','Network adapters','Sound, video and game controllers','Universal Serial Bus controllers','Other devices')
}
function Select-DeviceManagerSection15([IntPtr]$Handle,[string]$Section) {
    if ($Section -notin @(Get-DeviceManagerSections15)) {throw 'Unsupported diagnostic section'}
    $root=[Windows.Automation.AutomationElement]::FromHandle($Handle)
    $items=@($root.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition) | Where-Object {!$_.Current.IsOffscreen -and $_.Current.Name -ceq $Section -and $_.Current.ControlType -eq [Windows.Automation.ControlType]::TreeItem})
    if ($items.Count -ne 1) {throw 'Selected Device Manager section is missing or inaccessible'}
    $expand=$null;if ($items[0].TryGetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern,[ref]$expand)) {$expand.Expand()}
    Select-SemanticNavigation13 $root ('^'+[regex]::Escape($Section)+'$') $Handle
}
function Get-NativeElementOffset15($Element) {
    $x=0;$y=0;$node=$Element
    while ($node) {$x+=$node.OffsetRectangle.Left;$y+=$node.OffsetRectangle.Top;$node=$node.OffsetParent}
    [pscustomobject]@{X=$x;Y=$y;Width=$Element.OffsetRectangle.Width;Height=$Element.OffsetRectangle.Height}
}
function Get-BatteryTiles15([int]$Width,[int]$Height,[int]$ViewportWidth,[int]$ViewportHeight,[int]$Top=0) {
    if ($Width -le 0 -or $Height -le 0 -or $ViewportWidth -lt 100 -or $ViewportHeight -lt 100) {throw 'Invalid native report viewport'}
    $xs=@(0);$ys=@(0);$x=0;$y=0
    while($x+$ViewportWidth -lt $Width){$x=[math]::Min($x+[math]::Max(1,$ViewportWidth-60),$Width-$ViewportWidth);$xs+=@($x);if($xs.Count -gt 64){throw 'Battery table too wide for capture budget'}}
    while($y+$ViewportHeight -lt $Height){$y=[math]::Min($y+[math]::Max(1,$ViewportHeight-60),$Height-$ViewportHeight);$ys+=@($y);if($ys.Count -gt 64){throw 'Battery table too tall for capture budget'}}
    if($xs.Count*$ys.Count -gt 64){throw 'Battery table exceeds viewport capture budget'}
    foreach($y in $ys){foreach($x in $xs){[pscustomobject]@{X=$x;Y=$Top+$y}}}
}
# The table's right edge and the document width must both fit the visible viewport (CSS pixels).
function Test-BatteryViewportFit15([int]$TableRight,[int]$DocumentWidth,[int]$ViewportWidth) {
    $ViewportWidth -gt 0 -and $TableRight -le $ViewportWidth -and $DocumentWidth -le $ViewportWidth
}
function Invoke-BatterySta15($Record,$Reports,$StageRelative,$Mode) {
    if ([Threading.Thread]::CurrentThread.ApartmentState -eq 'STA') {if($Mode -eq 'Automatic'){return Invoke-NativeBatteryCapture15 $Record $Reports $StageRelative};return Invoke-AssistedBattery15 $Record $Reports $StageRelative}
    $runspace=[RunspaceFactory]::CreateRunspace();$runspace.ApartmentState='STA';$runspace.ThreadOptions='ReuseThread';$runspace.Open();$ps=[PowerShell]::Create();$ps.Runspace=$runspace
    try {
        $null=$ps.AddScript('param($scripts,$record,$reports,$stage,$mode);. (Join-Path $scripts "Core.ps1");. (Join-Path $scripts "ScreenshotCapture.ps1");if($mode -eq "Automatic"){Invoke-NativeBatteryCapture15 $record $reports $stage}else{Invoke-AssistedBattery15 $record $reports $stage}').AddArgument($PSScriptRoot).AddArgument($Record).AddArgument($Reports).AddArgument($StageRelative).AddArgument($Mode)
        $result=$ps.Invoke();if($ps.HadErrors){throw ($ps.Streams.Error | Out-String)};return $result
    }finally{$ps.Dispose();$runspace.Dispose()}
}
function Find-InstalledBatterySection43($Heading) {
    # Only inspect siblings of Installed batteries. A later usage/history table
    # cannot establish that a pack is installed now.
    for($node=$Heading.NextSibling;$node;$node=$node.NextSibling){
        if($node.TagName -in 'H1','H2'){break}
        $text=([string]$node.InnerText -replace '\s+',' ').Trim()
        if($text -match '^No batteries are currently installed\.?$'){
            return [pscustomobject]@{Element=$node;Kind='NoInstalledBatteries'}
        }
        if($node.TagName -eq 'TABLE' -and $text -match '\bBATTERY\s+[0-9]+\b|DESIGN CAPACITY|FULL CHARGE CAPACITY' -and
            $text -match 'MANUFACTURER|CHEMISTRY|CYCLE COUNT|SERIAL NUMBER|DESIGN CAPACITY.*FULL CHARGE CAPACITY'){
            return [pscustomobject]@{Element=$node;Kind='InstalledBatteryTable'}
        }
    }
    throw 'Installed batteries section has no recognizable battery table or explicit no-battery message'
}
function Invoke-NativeBatteryCapture15($Record,$Reports,$StageRelative) {
    Initialize-CaptureRuntime
    $relative=$Record.BatteryEvidence.Html;$path=Resolve-ReportPath $Reports ($StageRelative+'/'+$relative)
    $expected=$Record.NativeReportArtifacts | Where-Object {$_.File -eq $relative} | Select-Object -Last 1
    if (!$expected -or (Get-ReportHash $path).Hash -ne $expected.SHA256) {throw 'Native battery report missing or changed; no substitute screenshot generated'}
    $form=New-Object Windows.Forms.Form;Set-InspectionTypography164 $form;$form.Text='Native Windows Battery Report - Installed batteries';$area=[Windows.Forms.Screen]::PrimaryScreen.WorkingArea;$form.Size=New-Object Drawing.Size ([math]::Min(1500,$area.Width)),([math]::Min(900,$area.Height));$form.StartPosition='CenterScreen'
    $browser=New-Object Windows.Forms.WebBrowser;$browser.Dock='Fill';$browser.ScriptErrorsSuppressed=$true;$browser.AllowWebBrowserDrop=$false;$browser.IsWebBrowserContextMenuEnabled=$false;$form.Controls.Add($browser)
    $uri=New-Object Uri $path;$allowed=$uri.AbsoluteUri
    $browser.Add_Navigating(({param($sender,$event) if ($event.Url.AbsoluteUri -ne $allowed -and $event.Url.AbsoluteUri -ne 'about:blank') {$event.Cancel=$true}}).GetNewClosure())
    $pages=@()
    try {
        $form.Show();$browser.Navigate($uri);$watch=[Diagnostics.Stopwatch]::StartNew()
        while ($browser.ReadyState -ne 'Complete' -or !$browser.Document -or !$browser.Document.Body) {if ($watch.Elapsed.TotalSeconds -gt 20) {throw 'Native battery HTML browser readiness timed out'};[Windows.Forms.Application]::DoEvents();Start-Sleep -Milliseconds 60}
        $heading=@($browser.Document.GetElementsByTagName('h2') | Where-Object {$_.InnerText -match '^Installed batteries\s*$'}) | Select-Object -First 1
        if (!$heading) {throw 'Actual native Installed batteries section not found'}
        $section=Find-InstalledBatterySection43 $heading
        $table=$section.Element
        if($browser.Url.AbsoluteUri -ne $allowed -or !$table.OffsetRectangle.Height){throw 'Native battery section is not visible in the expected report'}
        $top=Get-NativeElementOffset15 $heading;$rect=Get-NativeElementOffset15 $table
        $height=($rect.Y+$rect.Height)-$top.Y;$width=$rect.X+$rect.Width
        # Size the genuine native viewer before capture. Keep extra space for DPI and browser scrollbars.
        $scale=[math]::Max(1.0,$form.DeviceDpi/96.0)
        $wantedHeight=[int](($height+58)*$scale)
        $emptySection=$section.Kind -eq 'NoInstalledBatteries'
        if($emptySection){
            # The notice lives in a full-width DIV. Its layout box can include
            # scrollbar space even though all text fits on the first page.
            $wantedHeight=[int][math]::Ceiling(($height+24)*$scale)
        }
        $wantedHeight=[math]::Max($(if($emptySection){150}else{320}),$wantedHeight)
        # Alpha 4.8 (A3): the viewer opened up to 1500 px wide even when the native table is narrower, which left a
        # wide blank band beside the genuine content. Narrow the window to the measured table width plus margin and a
        # scrollbar. It only ever narrows, never below 640 px, and the section is measured again afterwards, so no
        # report content is cut or altered.
        # Alpha 4.9: on the 4.8 workplace runs the narrowed window was 31 CSS px too small for the reflowed table, which
        # added a horizontal scrollbar and a second, horizontally scrolled image (08-Battery). The narrowing is now kept
        # only when the re-measured table and the document both fit the viewport; otherwise the original width returns.
        if(!$emptySection){
            $originalWidth=$form.Width
            $wantedWidth=[int][math]::Ceiling(($width+32)*$scale)+[Windows.Forms.SystemInformation]::VerticalScrollBarWidth
            $wantedWidth=[math]::Max(640,$wantedWidth)
            if($wantedWidth -lt $browser.ClientSize.Width){
                $form.Width-=$browser.ClientSize.Width-$wantedWidth
                $form.Refresh();[Windows.Forms.Application]::DoEvents()
                $top=Get-NativeElementOffset15 $heading;$rect=Get-NativeElementOffset15 $table
                $fits=Test-BatteryViewportFit15 ($rect.X+$rect.Width) ([int]$browser.Document.Body.ScrollRectangle.Width) ([int]$browser.Document.Window.Size.Width-[Windows.Forms.SystemInformation]::VerticalScrollBarWidth)
                if(!$fits){
                    $form.Width=$originalWidth
                    $form.Refresh();[Windows.Forms.Application]::DoEvents()
                    $top=Get-NativeElementOffset15 $heading;$rect=Get-NativeElementOffset15 $table
                }
                $height=($rect.Y+$rect.Height)-$top.Y;$width=$rect.X+$rect.Width
                $wantedHeight=[math]::Max(320,[int](($height+58)*$scale))
            }
        }
        if($wantedHeight -lt $browser.ClientSize.Height){
            $form.Height-=$browser.ClientSize.Height-$wantedHeight
            $form.Refresh();[Windows.Forms.Application]::DoEvents()
            $top=Get-NativeElementOffset15 $heading;$rect=Get-NativeElementOffset15 $table
            $height=($rect.Y+$rect.Height)-$top.Y;$width=$rect.X+$rect.Width
        }
        # DOM offsets and ScrollTo use CSS pixels, unlike physical WinForms sizes.
        $viewport=$browser.Document.Window.Size
        if($emptySection){$width=[math]::Min($width,$viewport.Width)}
        $coordinates=@(Get-BatteryTiles15 $width $height $viewport.Width $viewport.Height $top.Y)
        if ($coordinates.Count -gt 64) {throw 'Battery report section exceeds automatic viewport budget; native original preserved for assisted capture'}
        foreach ($point in $coordinates) {
            $browser.Document.Window.ScrollTo($point.X,$point.Y);$form.Refresh();[Windows.Forms.Application]::DoEvents();Start-Sleep -Milliseconds 100
            $image=[InspectionCapture]::Window($form.Handle);$memory=New-Object IO.MemoryStream
            try {$image.Save($memory,[Drawing.Imaging.ImageFormat]::Png);$png=[Convert]::ToBase64String($memory.ToArray())} finally {$image.Dispose();$memory.Dispose()}
            $p=[pscustomobject]@{ProcessId=$PID;ProcessCreated=[InspectionCapture]::ProcessCreation($PID);Handle=$form.Handle.ToInt64();Source='Verified native report window';CaptureMethod='PrintWindow: actual native battery HTML';PageVerified=$true;NativeContentVerified=$true;NativeReportFile=$relative;NativeReportSHA256=$expected.SHA256;RegionReviewRequired=$false;RegionFallbackConsent=$false;RegionContentReviewed=$false;CapturedAt=(Get-Date).ToUniversalTime().ToString('o');Category='Battery';Page=($pages.Count+1);PageCount=$coordinates.Count;Viewport=$point;CoveredDeviceIds=@($Record.BatteryEvidenceDevices.DeviceId);PrivacyHints=@('Native battery table may contain serial identifiers');Privilege=$Record.ApplicationPrivilege}
            $p|Add-Member -NotePropertyName BatterySection -NotePropertyValue $section.Kind
            $pages+=@([pscustomobject]@{Png=$png;Provenance=$p;Category='Battery';Mode='Automatic'})
        }
        if($browser.Url.AbsoluteUri -ne $allowed -or (Find-InstalledBatterySection43 $heading).Kind -ne $section.Kind){throw 'Native battery page changed during capture'}
        [pscustomobject]@{Status='REVIEW REQUIRED';PendingBatch=$pages;Reason=$null;Section=$section.Kind}
    } finally {$form.Close();$form.Dispose()}
}
function Get-RetentionCaption15($Plan) {
    'SAVE PREVIEW: hardware '+$Plan.HardwareRetained+' | sensitive '+$Plan.SensitiveRetained+' | excluded '+$Plan.Excluded+' | failed/missing required '+$Plan.MissingRequired+' | native files '+$Plan.NativeFiles+' | Destination: '+$Plan.Destination
}
function Invoke-AssistedBattery15($Record,$Reports,$StageRelative) {
    Initialize-CaptureRuntime
    $relative=$Record.BatteryEvidence.Html;$path=Resolve-ReportPath $Reports ($StageRelative+'/'+$relative)
    $expected=$Record.NativeReportArtifacts | Where-Object {$_.File -eq $relative} | Select-Object -Last 1
    if(!$expected -or (Get-ReportHash $path).Hash -ne $expected.SHA256){throw 'Actual native battery report missing or changed'}
    $form=New-Object Windows.Forms.Form;Set-InspectionTypography164 $form;$form.Text='Assisted native battery evidence - scroll to Installed batteries';$form.Size=New-Object Drawing.Size 1100,800
    $browser=New-Object Windows.Forms.WebBrowser;$browser.Dock='Fill';$browser.ScriptErrorsSuppressed=$true;$browser.AllowWebBrowserDrop=$false;$browser.IsWebBrowserContextMenuEnabled=$false
    $bar=New-Object Windows.Forms.FlowLayoutPanel;$bar.Dock='Bottom';$bar.Height=100
    $capture=New-Object Windows.Forms.Button;$capture.Text='Capture current report page';$capture.AutoSize=$true
    $check=New-Object Windows.Forms.CheckBox;$check.Text='Captured pages cover manufacturer, design and full-charge capacity for ALL installed batteries.';$check.AutoSize=$true
    $done=New-Object Windows.Forms.Button;$done.Text='Finish for final dashboard review';$done.AutoSize=$true
    $state=@{Pages=@();Complete=$false};$bar.Controls.AddRange(@($capture,$check,$done));$form.Controls.Add($browser);$form.Controls.Add($bar)
    $uri=New-Object Uri $path;$allowed=$uri.AbsoluteUri
    $browser.Add_Navigating(({param($sender,$e) if($e.Url.AbsoluteUri -ne $allowed -and $e.Url.AbsoluteUri -ne 'about:blank'){$e.Cancel=$true}}).GetNewClosure())
    $capture.Add_Click(({
        $bar.Visible=$false;$form.Refresh();[Windows.Forms.Application]::DoEvents();$image=$null;$stream=New-Object IO.MemoryStream
        try{$image=[InspectionCapture]::Window($form.Handle);$image.Save($stream,[Drawing.Imaging.ImageFormat]::Png);$state.Pages+=@([Convert]::ToBase64String($stream.ToArray()));$check.Checked=$false;$form.Text='Native battery report - '+$state.Pages.Count+' pages captured in memory'}catch{[Windows.Forms.MessageBox]::Show($_.Exception.Message,'Battery capture failed') | Out-Null}finally{if($image){$image.Dispose()};$stream.Dispose();$bar.Visible=$true}
    }).GetNewClosure())
    $done.Add_Click(({if($state.Pages.Count -and $check.Checked){$state.Complete=$true;$form.Close()}}).GetNewClosure())
    try{
        $browser.Navigate($uri);$null=$form.ShowDialog()
        if(!$state.Complete){throw 'Assisted native report capture cancelled or coverage unconfirmed'}
        $pages=@(for($i=0;$i -lt $state.Pages.Count;$i++){$p=[pscustomobject]@{Source='Verified native report window';Category='Battery';CaptureMethod='PrintWindow: actual native battery HTML, technician positioned';NativeContentVerified=$true;PageVerified=$true;TechnicianPageConfirmedBeforeCapture=$true;NativeReportFile=$relative;NativeReportSHA256=$expected.SHA256;Page=$i+1;PageCount=$state.Pages.Count;CoveredDeviceIds=@($Record.BatteryEvidenceDevices.DeviceId);CapturedAt=(Get-Date).ToUniversalTime().ToString('o');PrivacyHints=@('Native report battery identifiers')};[pscustomobject]@{Category='Battery';Png=$state.Pages[$i];Provenance=$p;Mode='Manual'}})
        [pscustomobject]@{Status='REVIEW REQUIRED';PendingBatch=$pages}
    }finally{$form.Dispose()}
}
function New-RetentionSelectionGrid16 {
    Initialize-InspectionUi164
    $grid=New-Object Windows.Forms.DataGridView;$grid.Dock='Fill';$grid.AllowUserToAddRows=$false;$grid.RowHeadersVisible=$false;$grid.AutoSizeColumnsMode='Fill';$grid.DefaultCellStyle.WrapMode='True';$grid.AutoSizeRowsMode='AllCells'
    Set-InspectionTypography164 $grid
    $grid.ColumnHeadersHeightSizeMode='AutoSize'
    $grid.ColumnHeadersDefaultCellStyle.WrapMode='True'
    $grid.ColumnHeadersDefaultCellStyle.Padding=New-Object Windows.Forms.Padding 4,8,4,8
    $grid.DefaultCellStyle.Padding=New-Object Windows.Forms.Padding 4,6,4,6
    $grid.RowTemplate.MinimumHeight=48
    $save=New-Object Windows.Forms.DataGridViewCheckBoxColumn;$save.Name='Keep';$save.HeaderText='Keep image';$save.AutoSizeMode='None';$save.Width=96;$save.ReadOnly=$true;$null=$grid.Columns.Add($save)
    $save.CellTemplate=New-Object InspectionRetentionCell164
    $save.ToolTipText='Click anywhere in this cell or press Space to toggle retention once'
    $toggle={
        param($rowIndex)
        if($rowIndex -ge 0){
            $cell=$grid.Rows[$rowIndex].Cells['Keep']
            $cell.Value=![bool]$cell.Value
        }
    }.GetNewClosure()
    $grid.Add_CellClick(({param($sender,$event)
        if($event.ColumnIndex -eq $save.Index){& $toggle $event.RowIndex}
    }).GetNewClosure())
    $grid.Add_KeyDown(({param($sender,$event)
        if($event.KeyCode -eq 'Space' -and $grid.CurrentCell -and $grid.CurrentCell.ColumnIndex -eq $save.Index){
            $event.SuppressKeyPress=$true
            $event.Handled=$true
            & $toggle $grid.CurrentCell.RowIndex
        }
    }).GetNewClosure())
    $null=$grid.Columns.Add('Category','Category / device');$grid.Columns[1].ReadOnly=$true
    $privacy=New-Object Windows.Forms.DataGridViewComboBoxColumn;$privacy.Name='Privacy';$privacy.HeaderText='Privacy classification';$null=$privacy.Items.Add('Hardware');$null=$privacy.Items.Add('Sensitive');$null=$grid.Columns.Add($privacy)
    $null=$grid.Columns.Add('Reason','Exclusion reason / privacy notes');$null=$grid.Columns.Add('Source','Evidence source');$grid.Columns[4].ReadOnly=$true
    foreach ($column in $grid.Columns) {$column.MinimumWidth=80}
    $grid.Columns['Category'].FillWeight=150
    $grid.Columns['Privacy'].FillWeight=85
    $metrics=({Set-RetentionMetrics164 $grid}).GetNewClosure()
    $grid.Add_HandleCreated($metrics)
    $grid.Add_DpiChangedAfterParent($metrics)
    return $grid
}
function Show-RetentionPlan15($Record,$Owner,$Reports,$StageRelative) {
    $items=@(Get-RetentionItems15 $Record)
    $dialog=New-Object Windows.Forms.Form;Set-InspectionTypography164 $dialog;$dialog.Text='Final evidence retention plan - nothing is silently discarded';$dialog.Size=New-Object Drawing.Size 1180,750
    $dialog.AutoScaleDimensions=New-Object Drawing.SizeF 96,96
    $dialog.AutoScaleMode='Dpi';Set-InspectionTypography164 $dialog
    $area=[Windows.Forms.Screen]::FromControl($Owner).WorkingArea
    $dialog.Size=New-Object Drawing.Size ([math]::Min(1180,$area.Width)),([math]::Min(750,$area.Height))
    $grid=New-RetentionSelectionGrid16
    foreach ($item in $items) {$p=if($item.Provenance){$item.Provenance}else{$item.WindowProvenance};$index=$grid.Rows.Add([bool]$item.Retain,($item.Category+$(if($item.Category -eq 'GPU'){' '+$p.GPUIndex+' -'}else{''})+' '+$p.DeviceName),$item.PrivacyClass,$item.ExclusionReason,(Get-RetentionSourceLabel164 $p));$grid.Rows[$index].Tag=$item}
    $bar=New-Object Windows.Forms.FlowLayoutPanel;$bar.Dock='Bottom';$bar.AutoSize=$true;$bar.AutoSizeMode='GrowAndShrink';$bar.Padding=New-Object Windows.Forms.Padding 8
    $summary=New-Object Windows.Forms.Label;$summary.AutoSize=$true;$summary.MaximumSize=New-Object Drawing.Size 1100,0
    $review=New-Object Windows.Forms.CheckBox;$review.AutoSize=$true;$review.MinimumSize=New-Object Drawing.Size 0,32;$review.Text='I reviewed the screenshots for private content and understand which images will be saved or excluded.'
    $preview=New-Object Windows.Forms.Button;$preview.Text='Preview selected';$preview.AutoSize=$true
    $redact=New-Object Windows.Forms.Button;$redact.Text='Create reviewed redacted copy';$redact.AutoSize=$true
    $apply=New-Object Windows.Forms.Button;$apply.Text='Apply save plan';$apply.AutoSize=$true
    $cancel=New-Object Windows.Forms.Button;$cancel.Text='Cancel';$cancel.AutoSize=$true;$cancel.DialogResult='Cancel'
    $bar.Controls.AddRange(@($summary,$review,$preview,$redact,$apply,$cancel));$dialog.Controls.Add($grid);$dialog.Controls.Add($bar)
    $bar.SetFlowBreak($summary,$true)
    $bar.SetFlowBreak($review,$true)
    $fitFooter={
        $width=[math]::Max(180,$dialog.ClientSize.Width-30)
        $summary.MaximumSize=New-Object Drawing.Size $width,0
        $review.MaximumSize=New-Object Drawing.Size $width,0
    }.GetNewClosure()
    $dialog.Add_SizeChanged($fitFooter)
    & $fitFooter
    $refresh={
        $hardware=0;$sensitive=0;$excluded=0
        foreach($row in $grid.Rows){if($row.Cells[0].Value){if($row.Cells[2].Value -eq 'Hardware'){$hardware++}else{$sensitive++}}else{$excluded++}}
        $summary.Text='Will save: '+$hardware+' hardware images, '+$sensitive+' sensitive originals. Will exclude: '+$excluded+'. Missing required work: '+@(Get-MissingEvidenceTasks15 $Record).Count+'. Native files: '+@($Record.NativeReportArtifacts | Where-Object {$_}).Count+'. Unchecked images are EXCLUDED; review their reasons. Destination: '+$Record.ReportDestination
    }.GetNewClosure()
    $grid.Add_CurrentCellDirtyStateChanged(({if($grid.IsCurrentCellDirty){$null=$grid.CommitEdit([Windows.Forms.DataGridViewDataErrorContexts]::Commit)}}).GetNewClosure())
    $grid.Add_CellValueChanged(({& $refresh}).GetNewClosure())
    $preview.Add_Click(({
        if(!$grid.CurrentRow){return};$item=$grid.CurrentRow.Tag
        Show-RetentionImage15 $item $dialog $Reports $StageRelative
    }).GetNewClosure())
    $redact.Add_Click(({
        if(!$grid.CurrentRow){return};$item=$grid.CurrentRow.Tag
        if(!$item.Png){[Windows.Forms.MessageBox]::Show('Redaction is available for in-memory originals before retention. Existing staging images remain unchanged.','Redaction') | Out-Null;return}
        $copy=Show-RedactionEditor15 $item $dialog
        if($copy){Add-PendingVisualEvidence $Record $item.Category $copy.Png $copy.Provenance $item.Mode;$derived=@(Get-PendingVisualEvidence $Record.InspectionId $item.Category)[-1];$derived | Add-Member Presented $true -Force;Initialize-RetentionItem15 $derived $derived.Category $derived.Provenance;$derived.PrivacyClass='Hardware';$derived.Retain=$true;$derived.PrivacyReviewed=$true;$index=$grid.Rows.Add($true,($derived.Category+' redacted derivative'),'Hardware','Reviewed redacted derivative',$derived.Provenance.CaptureMethod);$grid.Rows[$index].Tag=$derived;& $refresh}
    }).GetNewClosure())
    $apply.Add_Click(({
        $null=$grid.EndEdit()
        if(!$review.Checked){[Windows.Forms.MessageBox]::Show('Review the complete retention plan and check its privacy acknowledgment.','Plan not applied') | Out-Null;return}
        try {$untracked=@(Get-UntrackedInspectionPng16 $Record.Screenshots $Reports $StageRelative)}
        catch {[Windows.Forms.MessageBox]::Show($_.Exception.Message,'Cannot verify staging files') | Out-Null;return}
        if($untracked.Count){
            $message='Leave these untracked PNGs in the original staging folder and exclude them from the final report?'+[Environment]::NewLine+[Environment]::NewLine+($untracked.File -join [Environment]::NewLine)
            if([Windows.Forms.MessageBox]::Show($dialog,$message,'Confirm untracked PNG exclusion','YesNo','Question') -ne 'Yes'){return}
        }
        $Record | Add-Member UntrackedPngExclusions $untracked -Force
        foreach($row in $grid.Rows){$item=$row.Tag;$item.Retain=[bool]$row.Cells[0].Value;$item.PrivacyClass=[string]$row.Cells[2].Value;$item.PrivacyReviewed=$true;$item.ExclusionReason=[string]$row.Cells[3].Value;if(!$item.Retain -and !$item.ExclusionReason){$item.ExclusionReason='Explicitly excluded in technician retention plan'}}
        $Record | Add-Member RetentionPlanReviewed $true -Force;$Record | Add-Member FinalSavePreview (Get-SavePlan15 $Record) -Force;$dialog.DialogResult='OK';$dialog.Close()
    }).GetNewClosure())
    try {& $refresh;return ($dialog.ShowDialog($Owner) -eq 'OK')} finally {$dialog.Dispose()}
}
function Show-RetentionImage15($Item,$Owner,$Reports,$StageRelative) {
    $image=if($Item.Png){Convert-PendingEvidenceImage $Item.Png}else{$source=[Drawing.Image]::FromFile((Resolve-ReportPath $Reports ($StageRelative+'/'+$Item.File)));try{New-Object Drawing.Bitmap $source}finally{$source.Dispose()}}
    $window=New-Object Windows.Forms.Form;Set-InspectionTypography164 $window;$window.Text='Evidence privacy preview - '+$Item.Category;$window.Size=New-Object Drawing.Size 1000,750
    $picture=New-Object Windows.Forms.PictureBox;$picture.Dock='Fill';$picture.SizeMode='Zoom';$picture.Image=$image;$window.Controls.Add($picture)
    try {
        $null=$window.ShowDialog($Owner)
        if ($Item.Png) {$Item | Add-Member Presented $true -Force}
        else {$Item | Add-Member DashboardPresented $true -Force}
    } finally {$picture.Image=$null;$image.Dispose();$window.Dispose()}
}
function New-RedactedPng15($Image,$Rectangles) {
    $copy=New-Object Drawing.Bitmap $Image;$graphics=[Drawing.Graphics]::FromImage($copy);$memory=New-Object IO.MemoryStream
    try {foreach($r in $Rectangles){if($r.X -lt 0 -or $r.Y -lt 0 -or $r.Width -le 0 -or $r.Height -le 0 -or $r.X+$r.Width -gt $copy.Width -or $r.Y+$r.Height -gt $copy.Height){throw 'Redaction rectangle outside source image'};$graphics.FillRectangle([Drawing.Brushes]::Black,[int]$r.X,[int]$r.Y,[int]$r.Width,[int]$r.Height)};$copy.Save($memory,[Drawing.Imaging.ImageFormat]::Png);[Convert]::ToBase64String($memory.ToArray())}finally{$memory.Dispose();$graphics.Dispose();$copy.Dispose()}
}
function Show-RedactionEditor15($Item,$Owner) {
    $image=Convert-PendingEvidenceImage $Item.Png;$form=New-Object Windows.Forms.Form;Set-InspectionTypography164 $form;$form.Text='Redact a COPY - drag rectangles, preview, then confirm';$form.Size=New-Object Drawing.Size 1100,800
    $scroll=New-Object Windows.Forms.Panel;$scroll.Dock='Fill';$scroll.AutoScroll=$true
    $picture=New-Object Windows.Forms.PictureBox;$picture.SizeMode='AutoSize';$picture.Image=$image;$scroll.Controls.Add($picture);$form.Controls.Add($scroll)
    $bar=New-Object Windows.Forms.FlowLayoutPanel;$bar.Dock='Bottom';$bar.Height=75
    $preview=New-Object Windows.Forms.Button;$preview.Text='Preview masked copy';$preview.AutoSize=$true
    $check=New-Object Windows.Forms.CheckBox;$check.Text='I reviewed the masked copy; private identifiers are covered.';$check.AutoSize=$true
    $use=New-Object Windows.Forms.Button;$use.Text='Use redacted copy';$use.AutoSize=$true
    $bar.Controls.AddRange(@($preview,$check,$use));$form.Controls.Add($bar)
    $state=@{Start=$null;Rectangles=@();Png=$null;Confirmed=$false}
    $picture.Add_MouseDown(({param($sender,$e)$state.Start=$e.Location}).GetNewClosure())
    $picture.Add_MouseUp(({param($sender,$e)if($state.Start){$x=[math]::Min($state.Start.X,$e.X);$y=[math]::Min($state.Start.Y,$e.Y);$w=[math]::Abs($state.Start.X-$e.X);$h=[math]::Abs($state.Start.Y-$e.Y);if($w -gt 0 -and $h -gt 0){$state.Rectangles+=@([pscustomobject]@{X=$x;Y=$y;Width=$w;Height=$h});$state.Png=$null;$check.Checked=$false};$state.Start=$null}}).GetNewClosure())
    $preview.Add_Click(({
        if(!$state.Rectangles.Count){return};$state.Png=New-RedactedPng15 $image $state.Rectangles
        $temp=[pscustomobject]@{Png=$state.Png;Category=$Item.Category};Show-RetentionImage15 $temp $form $null $null
    }).GetNewClosure())
    $use.Add_Click(({if($state.Png -and $check.Checked){$state.Confirmed=$true;$form.Close()}}).GetNewClosure())
    try {
        $null=$form.ShowDialog($Owner)
        if($state.Confirmed){$p=$Item.Provenance | ConvertTo-Json -Depth 15 | ConvertFrom-Json;$p | Add-Member Redacted $true -Force;$p | Add-Member OriginalCaptureId $Item.Id -Force;$p | Add-Member RedactionRectangles $state.Rectangles -Force;$p | Add-Member RedactionReviewed $true -Force;$p | Add-Member PrivacyHints @() -Force;[pscustomobject]@{Png=$state.Png;Provenance=$p}}
    }finally{$picture.Image=$null;$image.Dispose();$form.Dispose()}
}
function Show-DeviceManagerSelection15($Record,$Owner) {
    $form=New-Object Windows.Forms.Form;Set-InspectionTypography164 $form;$form.Text='Optional Device Manager diagnostics';$form.Size=New-Object Drawing.Size 600,480
    $list=New-Object Windows.Forms.CheckedListBox;$list.Dock='Fill';foreach($section in Get-DeviceManagerSections15){$null=$list.Items.Add($section,($Record.DeviceManagerSections -contains $section))}
    $apply=New-Object Windows.Forms.Button;$apply.Text='Use selected diagnostics';$apply.Dock='Bottom';$apply.DialogResult='OK';$form.Controls.Add($list);$form.Controls.Add($apply)
    try{if($form.ShowDialog($Owner) -eq 'OK'){$Record | Add-Member DeviceManagerSections @($list.CheckedItems | ForEach-Object {[string]$_}) -Force}}finally{$form.Dispose()}
}
function Get-SanitizedDiagnosticJson16($Record,[string]$ReleaseLabel) {
    $categories=@('CPU','Memory','Storage','GPU','Battery','WindowsVersion','SystemInformation','Activation','Display','DeviceManager','RemoteManagement','Security')
    $collectors=@('Identity','Cpu','Memory','Storage','Graphics','Windows','Hardware','Battery','Management','RemoteManagement')
    $providers=@('Disks','WmiDisks','PnpConnections','PhysicalDisks','Partitions','Volumes')
    $captureStages=@('Runtime initialization','Discovery','Navigation','Page verification','PrintWindow','PNG encoding')
    $collections=@(foreach($collection in $Record.CollectionResults){
        if($collection.Name -notin $collectors -or $collection.Status -notin @('Complete','Partial','Unavailable')){continue}
        $start=[datetimeoffset]::MinValue
        $end=[datetimeoffset]::MinValue
        $elapsed=$null
        if([datetimeoffset]::TryParse([string]$collection.StartedAt,[ref]$start) -and
            [datetimeoffset]::TryParse([string]$collection.CompletedAt,[ref]$end) -and $end -ge $start){
            $elapsed=[math]::Round(($end-$start).TotalSeconds,3)
        }
        $timings=@(foreach($provider in $collection.ProviderDiagnostics){
            $seconds=0.0
            if($provider.Provider -in $providers -and $provider.Status -in @('Complete','Partial','Unavailable','Failed','Timeout') -and
                [double]::TryParse([string]$provider.DurationSeconds,[ref]$seconds) -and $seconds -ge 0 -and $seconds -lt 86400){
                [pscustomobject]@{Provider=$provider.Provider;Status=$provider.Status;DurationSeconds=$seconds}
            }
        })
        [pscustomobject]@{Name=$collection.Name;Status=$collection.Status;DurationSeconds=$elapsed;Providers=$timings}
    })
    $retries=@(foreach($retry in $Record.RetryEvents){
        $seconds=0.0
        if($retry.Category -in ($categories+$collectors) -and $retry.State -in @('Captured; final retention review pending','Capture failed','Worker failed') -and
            [double]::TryParse([string]$retry.DurationSeconds,[ref]$seconds) -and $seconds -ge 0 -and $seconds -lt 86400){
            [pscustomobject]@{Category=$retry.Category;Outcome=$retry.State;DurationSeconds=$seconds}
        }
    })
    $attempts=@(foreach($attempt in $Record.CaptureAttempts){
        if($attempt.Category -notin $categories){continue}
        $started=[datetimeoffset]::MinValue
        $hasStart=[datetimeoffset]::TryParse([string]$attempt.StartedAt,[ref]$started)
        $duration=0.0
        $hasDuration=[double]::TryParse([string]$attempt.DurationSeconds,[ref]$duration) -and $duration -ge 0 -and $duration -lt 86400
        [pscustomobject]@{
            Operation='Screenshot capture'
            Category=[string]$attempt.Category
            StartedUtc=$(if($hasStart){$started.UtcDateTime.ToString('o')})
            EndedUtc=$(if($hasStart -and $hasDuration){$started.UtcDateTime.AddSeconds($duration).ToString('o')})
            DurationSeconds=$(if($hasDuration){$duration})
            Outcome=$(switch -Regex ($attempt.Status){'^PASS$|^Saved$'{'Captured'} '^REVIEW REQUIRED$'{'Capture pending review'} '^FAIL'{'Failed'} '^TIMEOUT'{'Timed out'} default{'Unclassified'}})
            FailureCategory=$(if($attempt.FailureCategory -in @('CAPTURE_TIMEOUT','WINDOW_IDENTITY_MISMATCH','DEVICE_PAGE_PROOF_UNRESOLVED','CAPTURE_VERIFICATION_FAILED','REMOTE_MANAGEMENT_IPC_FAILURE','REMOTE_CONSOLE_VERIFICATION_FAILED','REMOTE_COMMAND_OR_STARTUP_FAILED')){$attempt.FailureCategory})
            PageVerified=($attempt.Capture.WindowProvenance.PageVerified -eq $true)
            LastWorkerStage=$(if($attempt.Stage -in $captureStages){$attempt.Stage})
        }
    })
    [pscustomobject]@{
        Format='Laptop Specs sanitized diagnostics'
        Release=$(if($ReleaseLabel -match '^v\d+(\.\d+){1,2}(-rc)? \(build [0-9a-f]{8}\)$'){$ReleaseLabel}else{'Development source'})
        InspectionId=$(if($Record.InspectionId -match '^[0-9a-f]{12}$'){$Record.InspectionId})
        QueuedRetries=@($Record.RetryEvents | Where-Object State -eq 'Queued').Count
        Collections=$collections
        RetryTimings=$retries
        CaptureAttempts=$attempts
    } | ConvertTo-Json -Depth 6
}
function Show-AdvancedDiagnostics15($Record,$Owner) {
    $form=New-Object Windows.Forms.Form;Set-InspectionTypography164 $form;$form.Text='Private advanced diagnostics - raw observations retained';$form.Size=New-Object Drawing.Size 1100,750
    $text=New-Object Windows.Forms.TextBox;$text.Dock='Fill';$text.Multiline=$true;$text.ReadOnly=$true;$text.ScrollBars='Both';$text.WordWrap=$false;$text.Text=($Record | Select-Object Raw,OriginalSpecifications,EffectiveSpecifications,DeviceEvidence,DeviceCoverage,TaskManagerEntries,Corrections | ConvertTo-Json -Depth 30);$form.Controls.Add($text)
    $export=New-Object Windows.Forms.Button;$export.Text='Preview sanitized diagnostics';$export.Dock='Bottom'
    $form.Controls.Add($export)
    $export.Add_Click(({
        $preview=New-Object Windows.Forms.Form;Set-InspectionTypography164 $preview;$preview.Text='Sanitized diagnostic export';$preview.Size=New-Object Drawing.Size 850,600
        $body=New-Object Windows.Forms.TextBox;$body.Dock='Fill';$body.Multiline=$true;$body.ReadOnly=$true;$body.ScrollBars='Both'
        $body.Text=Get-SanitizedDiagnosticJson16 $Record (Get-DashboardReleaseLabel16)
        $copy=New-Object Windows.Forms.Button;$copy.Dock='Bottom';$copy.Text='Copy reviewed diagnostic JSON';$copy.Height=36
        $copy.Add_Click(({try{[Windows.Forms.Clipboard]::SetText($body.Text)}catch{[Windows.Forms.MessageBox]::Show('Clipboard unavailable. Select and copy the reviewed JSON manually.','Diagnostics') | Out-Null}}).GetNewClosure())
        $preview.Controls.AddRange(@($body,$copy))
        try{$null=$preview.ShowDialog($form)}finally{$preview.Dispose()}
    }).GetNewClosure())
    try{$null=$form.ShowDialog($Owner)}finally{$form.Dispose()}
}
function Show-RetryPlan15($Tasks,$Owner) {
    $form=New-Object Windows.Forms.Form;Set-InspectionTypography164 $form;$form.Text='Retry only this failed or missing work';$form.Size=New-Object Drawing.Size 900,500
    $list=New-Object Windows.Forms.ListBox;$list.Dock='Fill';foreach($task in $Tasks){$null=$list.Items.Add($task.Label+' | '+$task.Reason)}
    $go=New-Object Windows.Forms.Button;$go.Text='Retry listed work';$go.Dock='Bottom';$go.DialogResult='OK';$form.Controls.Add($list);$form.Controls.Add($go)
    try{return ($form.ShowDialog($Owner) -eq 'OK')}finally{$form.Dispose()}
}
