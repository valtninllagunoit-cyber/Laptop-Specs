function Write-DashboardError($Operation,$Failure) {
    $folder=Join-Path (Split-Path $PSScriptRoot -Parent) 'Logs'
    Assert-NoRedirection $folder
    $null=[IO.Directory]::CreateDirectory($folder)
    $path=Resolve-ReportPath $folder ('Dashboard-'+[guid]::NewGuid().ToString('N')+'.log')
    $text=(Get-Date).ToString('o')+' | PID '+$PID+' | '+$Operation+"`r`n"+($Failure | Out-String)
    if ($Failure.Exception) {$text+="`r`n"+$Failure.Exception.ToString()+"`r`n"+$Failure.ScriptStackTrace}
    $stream=[IO.File]::Open($path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::Read)
    $writer=New-Object IO.StreamWriter $stream
    try {$writer.Write($text);$writer.Flush()} finally {$writer.Dispose()}
    return $path
}
function Stop-DashboardLayout($View,$Operation,$Failure) {
    $View.LayoutFailed=$true;$View.LayoutTimer.Stop()
    try {$path=Write-DashboardError $Operation $Failure} catch {$path='Logging also failed: '+$_.Exception.Message}
    $message='Dashboard layout failed. Approval and saving are disabled. Close this window; preserve incomplete evidence. '+$path
    $View.LastLayoutError=$message;$View.LayoutErrors.Add($message)
    foreach ($control in @($View.Save,$View.Consent,$View.Retry,$View.Edit)) {$control.Enabled=$false}
    foreach ($card in $View.Cards.Values) {$card.Grid.ReadOnly=$true;$card.Retry.Enabled=$false;$card.Manual.Enabled=$false}
    $View.Header.Text=$message
    if ($View.Form.Visible -and !$View.ErrorShown) {
        $View.ErrorShown=$true
        [Windows.Forms.MessageBox]::Show($View.Form,$message,'Dashboard unavailable','OK','Error') | Out-Null
    }
}
function Invoke-SafeDashboardLayout($View) {
    if ($View.Form.IsDisposed -or $View.LayoutFailed) {return}
    try {Update-InspectionDashboardLayout $View} catch {Stop-DashboardLayout $View 'Deferred layout / resize' $_}
}
function Request-DashboardLayout($View) {
    try {
        if ($View.Form.IsDisposed -or $View.LayoutFailed -or $View.LayoutBusy) {return}
        $View.LayoutDirty=$true
        if ($View.Form.IsHandleCreated) {$View.LayoutTimer.Stop();$View.LayoutTimer.Start()}
    } catch {Stop-DashboardLayout $View 'Queue layout' $_}
}
# Measure existing controls only; no report reads, capture calls or dashboard rebuilds.
function Update-InspectionDashboardLayout($View) {
    if ($View.LayoutBusy -or $View.LayoutFailed) {return}
    $View.LayoutBusy=$true;$View.LayoutPasses++
    try {
        $View.Body.Width=[math]::Max(480,$View.Scroll.ClientSize.Width-24)
        $View.Consent.MaximumSize=New-Object Drawing.Size ([math]::Max(350,$View.Footer.ClientSize.Width-20)),0
        $View.Body.PerformLayout();$View.Body.SuspendLayout()
        foreach ($card in $View.Cards.Values) {
            if ($View.CategoryPicker -and $View.CategoryPicker.SelectedIndex -gt 0 -and $View.Cards[[string]$View.CategoryPicker.SelectedItem] -ne $card) {
                $View.Body.RowStyles[$View.Body.GetRow($card.Group)].Height=0
                continue
            }
            $card.Group.PerformLayout();$card.Table.PerformLayout();$card.Grid.PerformLayout()
            $grid=$card.Grid;$unit=[math]::Max(1.0,$grid.Font.Height/15.0)
            $grid.RowTemplate.MinimumHeight=[int](28*$unit)
            $total=$grid.ColumnHeadersHeight+4;$firstEight=$total
            for ($i=0;$i -lt $grid.Rows.Count;$i++) {
                $height=[math]::Max([int](28*$unit),$grid.Rows[$i].GetPreferredHeight($i,[Windows.Forms.DataGridViewAutoSizeRowMode]::AllCells,$true))
                $grid.Rows[$i].MinimumHeight=[int](28*$unit)
                $grid.Rows[$i].Height=$height
                foreach ($cell in $grid.Rows[$i].Cells) {
                    $cell.ToolTipText=[string]$cell.Value
                    if ($cell.Tag) {$cell.ToolTipText+="`r`n"+[string]$cell.Tag}
                }
                $total+=$height
                if ($i -lt 8) {$firstEight+=$height}
            }
            # All rows fit for ordinary categories; unusually large categories cap at eight
            # wrapped rows / 800 scaled pixels and retain a vertical table scrollbar.
            # The cap includes wrapped source notes at the 11 pt baseline.
            $cap=[math]::Min([int](800*$unit),$firstEight)
            $content=[math]::Min($total,$cap)
            if ($card.HasEvidence) {$content=[math]::Max($content,[int](220*$unit))}
            $content=[math]::Max([int](65*$unit),$content)
            $card.ContentHeight=$content;$card.TotalTableHeight=$total
            # ScrollBars is configured once, before Fill. WinForms shows a bar only
            # when its content requires one; never mutate it inside fill sizing.
            $card.NeedsInternalScroll=($total -gt $content)
            $card.Table.RowStyles[1].SizeType='Absolute';$card.Table.RowStyles[1].Height=$content
            $overhead=$card.Table.RowStyles[0].Height+$card.Table.RowStyles[2].Height+$card.Group.Padding.Vertical+$card.Group.Font.Height+12+$card.Group.Margin.Vertical
            $View.Body.RowStyles[$View.Body.GetRow($card.Group)].Height=$content+$overhead
        }
    } finally {$View.Body.ResumeLayout($true);$View.LayoutBusy=$false}
}
function Enable-DashboardWheelRouting($View,$Card) {
    $handler={param($sender,$event)
        if ($Card.NeedsInternalScroll -and $sender -eq $Card.Grid) {
            $first=$Card.Grid.FirstDisplayedScrollingRowIndex
            $visible=$Card.Grid.DisplayedRowCount($false)
            if (($event.Delta -gt 0 -and $first -gt 0) -or ($event.Delta -lt 0 -and $first+$visible -lt $Card.Grid.Rows.Count)) {return}
        }
        if ($event -is [Windows.Forms.HandledMouseEventArgs]) {$event.Handled=$true}
        $current=-$View.Scroll.AutoScrollPosition.Y
        $next=[math]::Max(0,$current-$event.Delta)
        $View.Scroll.AutoScrollPosition=New-Object Drawing.Point 0,$next
    }.GetNewClosure()
    foreach ($control in @($Card.Grid,$Card.Picture,$Card.NativePreview)) {$control.Add_MouseWheel($handler)}
}
# One scrollable review surface; no screenshot-specific approval dialogs.
function New-InspectionDashboardView($Record,[int]$Width=1100,[int]$Height=800) {
    $form=$null
    try {
    Update-InspectionProvenance $Record
    Add-Type -AssemblyName System.Windows.Forms,System.Drawing
    $form=New-Object Windows.Forms.Form;Set-InspectionTypography164 $form;$form.Text='Laptop Specs - v1.6.4 RC Unified Review'
    $form.AutoScaleMode='Dpi';$form.AutoScaleDimensions=New-Object Drawing.SizeF 96,96
    $form.ClientSize=New-Object Drawing.Size $Width,$Height;$form.MinimumSize=New-Object Drawing.Size 640,480;$form.StartPosition='CenterScreen'
    $layout=New-Object Windows.Forms.TableLayoutPanel;$layout.Dock='Fill';$layout.ColumnCount=1;$layout.RowCount=3
    $null=$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle 'Absolute',105));$null=$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle 'Percent',100));$null=$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle 'Absolute',95));$form.Controls.Add($layout)
    $header=New-Object Windows.Forms.TextBox;$header.Multiline=$true;$header.ReadOnly=$true;$header.ScrollBars='Vertical';$header.Dock='Fill';$layout.Controls.Add($header,0,0)
    $header.Font=New-Object Drawing.Font 'Segoe UI',12,([Drawing.FontStyle]::Bold)
    $scroll=New-Object Windows.Forms.Panel;$scroll.Dock='Fill';$scroll.AutoScroll=$true;$layout.Controls.Add($scroll,0,1)
    $body=New-Object Windows.Forms.TableLayoutPanel;$body.AutoSize=$true;$body.Dock='Top';$body.ColumnCount=1;$scroll.Controls.Add($body)
    $cards=@{}
    $categories=@((@(Get-Phase12Targets | ForEach-Object {$_.Category})+@('Battery','Security')) | Sort-Object {Get-EvidencePriority19 $_})
    foreach ($category in $categories) {
        $group=New-Object Windows.Forms.GroupBox;$group.Text=$category;$group.Dock='Fill';$group.Height=330;$group.Margin=New-Object Windows.Forms.Padding 8
        $row=New-Object Windows.Forms.TableLayoutPanel;$row.Dock='Fill';$row.ColumnCount=2;$row.RowCount=3
        $null=$row.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle 'Percent',40));$null=$row.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle 'Percent',60))
        $null=$row.RowStyles.Add((New-Object Windows.Forms.RowStyle 'Absolute',90));$null=$row.RowStyles.Add((New-Object Windows.Forms.RowStyle 'Percent',100));$null=$row.RowStyles.Add((New-Object Windows.Forms.RowStyle 'Absolute',60));$group.Controls.Add($row)
        $status=New-Object Windows.Forms.TextBox;$status.Multiline=$true;$status.ReadOnly=$true;$status.ScrollBars='Vertical';$status.Dock='Fill';$row.Controls.Add($status,0,0);$row.SetColumnSpan($status,2)
        $left=New-Object Windows.Forms.Panel;$left.Dock='Fill';$row.Controls.Add($left,0,1)
        $picture=New-Object Windows.Forms.PictureBox;$picture.Dock='Fill';$picture.SizeMode='Zoom';$picture.BorderStyle='FixedSingle';$left.Controls.Add($picture)
        $native=New-Object Windows.Forms.TextBox;$native.Multiline=$true;$native.ReadOnly=$true;$native.ScrollBars='Vertical';$native.Dock='Fill';$native.Visible=$false;$left.Controls.Add($native)
        $gpuChoice=$null
        if($category -eq 'GPU'){$gpuChoice=New-Object Windows.Forms.ComboBox;$gpuChoice.Dock='Top';$gpuChoice.DropDownStyle='DropDownList';$gpuChoice.DropDownWidth=650;$left.Controls.Add($gpuChoice);$gpuChoice.BringToFront()}
        $grid=New-Object Windows.Forms.DataGridView;$grid.ScrollBars='Both';$grid.Margin=New-Object Windows.Forms.Padding 0;$grid.Dock='Fill';$grid.AllowUserToAddRows=$false;$grid.RowHeadersVisible=$false;$grid.AutoSizeColumnsMode='Fill';$grid.AutoSizeRowsMode='None';$grid.DefaultCellStyle.WrapMode='True';$grid.Font=New-Object Drawing.Font 'Segoe UI',11;$grid.ColumnHeadersHeightSizeMode='AutoSize';$grid.RowTemplate.MinimumHeight=28;$grid.DefaultCellStyle.Padding=New-Object Windows.Forms.Padding 3,4,3,4
        if($Record.ReviewPolicyVersion -ge 18){$grid.ReadOnly=$true}
        $null=$grid.Columns.Add('Field','Specification');$grid.Columns[0].ReadOnly=$true;$null=$grid.Columns.Add('Value','Value')
        $states=New-Object Windows.Forms.DataGridViewComboBoxColumn;$states.Name='State';$states.HeaderText='State';foreach ($s in @('VERIFIED','REPORTED','UNKNOWN','REQUIRES VERIFICATION')) {$null=$states.Items.Add($s)};$null=$grid.Columns.Add($states)
        $null=$grid.Columns.Add('Note','Verification source / note')
        $weights=@(20,37,23,20);$minimums=@(70,110,145,80)
        for ($column=0;$column -lt 4;$column++) {$grid.Columns[$column].FillWeight=$weights[$column];$grid.Columns[$column].MinimumWidth=$minimums[$column]}
        $grid.Columns['State'].MinimumWidth=[math]::Max(145,[Windows.Forms.TextRenderer]::MeasureText('REQUIRES VERIFICATION',$grid.Font).Width+22)
        $grid.Columns['State'].DefaultCellStyle.Padding=New-Object Windows.Forms.Padding 2
        $row.Controls.Add($grid,1,1)
        foreach ($field in $Record.ReviewFields | Where-Object {$_.Category -eq $category -and !($_.Advanced -and $Record.SchemaVersion -ge 6)}) {
            $index=$grid.Rows.Add($field.Label,$field.Value,$field.Status,$field.VerificationNote);$grid.Rows[$index].Tag=$field.Key
            $grid.Rows[$index].Cells[1].Tag='Original: '+$field.ReportedValue+' | Source: '+$field.Source
            if ($field.AutomaticProvenanceNote) {$grid.Rows[$index].Cells[3].Tag=$field.AutomaticProvenanceNote}
            if ($field.Status -in @('UNKNOWN','REQUIRES VERIFICATION')) {$grid.Rows[$index].DefaultCellStyle.BackColor=[Drawing.Color]::LemonChiffon}
        }
        $actions=New-Object Windows.Forms.FlowLayoutPanel;$actions.Dock='Fill';$actions.AutoScroll=$true;$row.Controls.Add($actions,0,2);$row.SetColumnSpan($actions,2)
        $buttons=@{}
        foreach ($pair in @(@('Enlarge','Enlarge evidence'),@('Retry','Retry category'),@('Manual','Capture current utility'),@('Command','Command evidence'))) {
            $button=New-Object Windows.Forms.Button;$button.Text=$pair[1];$button.AutoSize=$true;$actions.Controls.Add($button);$buttons[$pair[0]]=$button
        }
        if ($category -in @('Battery','Security')) {$buttons.Manual.Enabled=$false};if($category -eq 'Security'){$group.Text='Security - structured results / screenshot optional'}
        $buttons.Command.Enabled=($category -in @('RemoteManagement','CPU','Memory','Storage','GPU','WindowsVersion','Activation'))
        if ($category -eq 'RemoteManagement') {$buttons.Retry.Enabled=$false;$buttons.Manual.Enabled=$false;$buttons.Manual.Text='Technician-Assisted Remote Management Capture';$group.Text='Remote Management / Device Registration'}
        $body.Controls.Add($group,0,$body.Controls.Count);$null=$body.RowStyles.Add((New-Object Windows.Forms.RowStyle 'Absolute',340))
        $hasEvidence=@($Record.Screenshots.Entries | Where-Object {$_.Category -eq $category -and $_.Captures.Count -gt 0}).Count -gt 0
        $cards[$category]=@{Table=$row;HasEvidence=$hasEvidence;ContentHeight=0;TotalTableHeight=0;NeedsInternalScroll=$false;Group=$group;Grid=$grid;Picture=$picture;NativePreview=$native;Status=$status;Enlarge=$buttons.Enlarge;Retry=$buttons.Retry;Manual=$buttons.Manual;Command=$buttons.Command}
        if($category -eq 'GPU'){$buttons.Manual.Text='Technician-Assisted GPU Capture'};$cards[$category].GpuChoice=$gpuChoice;$cards[$category].UpdatingChoices=$false
    }
    $footer=New-Object Windows.Forms.FlowLayoutPanel;$footer.Dock='Fill';$footer.AutoScroll=$true;$footer.WrapContents=$true;$layout.Controls.Add($footer,0,2)
    $consent=New-Object Windows.Forms.CheckBox;$consent.Text='I reviewed specifications, all retained images (including retries), and warnings. Approve this inspection once.';$consent.AutoSize=$true;$consent.MaximumSize=New-Object Drawing.Size 950,0;$footer.Controls.Add($consent)
    $privateConsent=New-Object Windows.Forms.CheckBox;$privateConsent.Text='I separately consent to retaining private original screenshots and full registration output internally.';$privateConsent.AutoSize=$true;$privateConsent.MaximumSize=New-Object Drawing.Size 950,0;$privateConsent.Visible=($Record.SchemaVersion -ge 5);$footer.Controls.Add($privateConsent)
    $retry=New-Object Windows.Forms.Button;$retry.Text='RETRY FAILED';$retry.AutoSize=$true;$footer.Controls.Add($retry)
    $edit=New-Object Windows.Forms.Button;$edit.Text='EDIT SPECIFICATIONS';$edit.AutoSize=$true;$footer.Controls.Add($edit)
    $save=New-Object Windows.Forms.Button;$save.Text='SAVE LAPTOP REPORT';$save.AutoSize=$true;$footer.Controls.Add($save)
    $view=@{Form=$form;Layout=$layout;Header=$header;Scroll=$scroll;Body=$body;Cards=$cards;Consent=$consent;Retry=$retry;Edit=$edit;Save=$save;Footer=$footer;LayoutBusy=$false;LayoutFailed=$false;LayoutDirty=$false;LayoutPasses=0;LayoutErrors=New-Object 'System.Collections.Generic.List[string]';LastLayoutError='';ErrorShown=$false}
    $view.PrivateConsent=$privateConsent
    if($Record.ReviewPolicyVersion -ge 18){
        $ack=New-Object Windows.Forms.CheckBox;$ack.AutoSize=$true;$ack.MaximumSize=New-Object Drawing.Size 950,0;$ack.Text='I accept the listed unresolved verification items and warnings with their statuses unchanged. Image privacy is reviewed separately.';$footer.Controls.Add($ack);$view.UnresolvedAck=$ack
        $issues=New-Object Windows.Forms.Button;$issues.Text='UNRESOLVED SUMMARY';$issues.AutoSize=$true;$footer.Controls.Add($issues);$view.UnresolvedSummary=$issues
    }
    if ($Record.SchemaVersion -ge 6) {
        $form.Text='Laptop Specs - Inspection Review - '+(Get-DashboardReleaseLabel16)
        $privateConsent.Text='Separately retain complete private registration command TEXT (not required for hardware images).'
        $layout.RowStyles[2].Height=155
        if($Record.ReviewPolicyVersion -ge 18){$layout.RowStyles[2].Height=190}
        foreach ($pair in @(@('Retention','Review save plan / redact'),@('Diagnostics','Advanced diagnostics'),@('Devices','Optional Device Manager sections'))) {
            $button=New-Object Windows.Forms.Button;$button.Text=$pair[1];$button.AutoSize=$true;$footer.Controls.Add($button);$view[$pair[0]]=$button
        }
        if($Record.ReviewPolicyVersion -ge 18){
            $categoryPicker=New-Object Windows.Forms.ComboBox
            $categoryPicker.DropDownStyle='DropDownList'
            $categoryPicker.Dock='Top'
            $categoryPicker.AccessibleName='Evidence category'
            $null=$categoryPicker.Items.Add('All evidence categories')
            foreach($category in $categories){$null=$categoryPicker.Items.Add($category)}
            $categoryPicker.SelectedIndex=0
            $scrollHost=New-Object Windows.Forms.Panel
            $scrollHost.Dock='Fill'
            $layout.Controls.Remove($scroll)
            $scrollHost.Controls.Add($scroll)
            $scrollHost.Controls.Add($categoryPicker)
            $layout.Controls.Add($scrollHost,0,1)
            $view.ScrollHost=$scrollHost
            $view.CategoryPicker=$categoryPicker
            $consent.Text='I approve this inspection for saving.'
            $privateConsent.Text='Separately retain complete private registration command text.'
            $ack.Text='I acknowledge the unresolved verification items and accept their current statuses.'
            foreach($item in @(@('SpecsReviewed','I reviewed the collected specifications and warnings.'),@('ImagesReviewed','I reviewed the retained images and exclusions.'))){
                $box=New-Object Windows.Forms.CheckBox;$box.Text=$item[1];$box.AutoSize=$true;$footer.Controls.Add($box);$view[$item[0]]=$box
            }
            $ordered=@($retry,$edit,$view.Diagnostics,$view.Devices,$view.SpecsReviewed,$view.Retention,$view.ImagesReviewed,$privateConsent,$view.UnresolvedSummary,$ack,$consent,$save)
            for($i=0;$i -lt $ordered.Count;$i++){$footer.Controls.SetChildIndex($ordered[$i],$i)}
            foreach($control in @($view.SpecsReviewed,$view.ImagesReviewed,$privateConsent,$ack,$consent)){
                $control.MinimumSize=New-Object Drawing.Size 0,24
                $footer.SetFlowBreak($control,$true)
            }
            foreach($control in @($view.Devices,$view.Retention,$view.UnresolvedSummary)){$footer.SetFlowBreak($control,$true)}
            $footer.SetFlowBreak($save,$true)
            $saveStatus=New-Object Windows.Forms.Label
            $saveStatus.AutoSize=$true
            $footer.Controls.Add($saveStatus)
            $view.SaveStatus=$saveStatus
            $layout.RowStyles[2].Height=270
            $fitReviewRows={
                $height=$form.ClientSize.Height
                if($height -le 0){return}
                $headerLimit=[math]::Floor($height*0.22)
                $footerLimit=[math]::Floor($height*0.47)
                if($layout.RowStyles[0].Height -gt $headerLimit){$layout.RowStyles[0].Height=$headerLimit}
                $dpi=if('InspectionDesktop164' -as [type]){[InspectionDesktop164]::EffectiveDpi($form)}else{96}
                $footerHeight=[math]::Min($footerLimit,[math]::Round(270*$dpi/96))
                if($layout.RowStyles[2].Height -ne $footerHeight){$layout.RowStyles[2].Height=$footerHeight}
            }.GetNewClosure()
            $form.Add_Layout($fitReviewRows)
            $fitApprovals={
                $width=[math]::Max(180,$footer.ClientSize.Width-40)
                foreach($control in @($view.SpecsReviewed,$view.ImagesReviewed,$privateConsent,$ack,$consent)){$control.MaximumSize=New-Object Drawing.Size $width,0}
                $saveStatus.MaximumSize=New-Object Drawing.Size $width,0
            }.GetNewClosure()
            $footer.Add_SizeChanged($fitApprovals)
        }
        $cards.Battery.Manual.Enabled=$true;$cards.RemoteManagement.Retry.Enabled=$true;$cards.RemoteManagement.Manual.Enabled=$true
    }
    $layoutTimer=New-Object Windows.Forms.Timer;$layoutTimer.Interval=75;$view.LayoutTimer=$layoutTimer
    $resize={Invoke-SafeDashboardLayout $view}.GetNewClosure();$view.Resize=$resize
    $queue={Request-DashboardLayout $view}.GetNewClosure()
    $tick={
        $layoutTimer.Stop()
        if ($view.LayoutDirty -and !$view.Form.IsDisposed -and !$view.LayoutFailed) {
            $view.LayoutDirty=$false;Invoke-SafeDashboardLayout $view
        }
    }.GetNewClosure()
    $layoutTimer.Add_Tick($tick)
    $scroll.Add_SizeChanged($queue)
    foreach ($card in $cards.Values) {
        Enable-DashboardWheelRouting $view $card
        $card.Grid.Add_CellValueChanged($queue)
        $card.Grid.Add_ColumnWidthChanged($queue)
    }
    $form.Add_Shown($queue)
    if ($view.CategoryPicker) {
        $view.CategoryPicker.Add_SelectedIndexChanged(({
            foreach ($key in $view.Cards.Keys) {
                $view.Cards[$key].Group.Visible=($view.CategoryPicker.SelectedIndex -eq 0 -or $key -eq [string]$view.CategoryPicker.SelectedItem)
            }
            $view.Scroll.AutoScrollPosition=New-Object Drawing.Point 0,0
            Invoke-SafeDashboardLayout $view
        }).GetNewClosure())
    }
    $threadError=[Threading.ThreadExceptionEventHandler]{param($sender,$event) Stop-DashboardLayout $view 'Windows Forms event' $event.Exception}.GetNewClosure()
    [Windows.Forms.Application]::add_ThreadException($threadError)
    $form.Add_Disposed(({
        $layoutTimer.Stop();$layoutTimer.Dispose()
        [Windows.Forms.Application]::remove_ThreadException($threadError)
    }).GetNewClosure())
    Update-InspectionDashboardLayout $view
    return $view
    } catch {
        $failure=$_
        if ($form -and !$form.IsDisposed) {$form.Dispose()}
        try {$path=Write-DashboardError 'Initialization' $failure} catch {$path='Diagnostic write failed: '+$_.Exception.Message}
        throw ('Dashboard initialization failed; partial window disposed. Diagnostic: '+$path+'; '+$failure.Exception.Message)
    }
}

function Connect-DashboardApprovals16($View,$Record,[scriptblock]$OnChange) {
    if ($View.UnresolvedAck) {
        $View.UnresolvedAck.Add_CheckedChanged(({
            Set-UnresolvedAcknowledgment18 $Record $View.UnresolvedAck.Checked
            & $OnChange
        }).GetNewClosure())
    }
    foreach ($approval in @($View.Consent,$View.SpecsReviewed,$View.ImagesReviewed) | Where-Object {$_}) {
        $approval.Add_CheckedChanged($OnChange)
    }
}
function Show-InspectionDashboard($Root,$Record,$Reports,$StageRelative,$PendingRegistration=$null) {
    $dashboardStarted=[Diagnostics.Stopwatch]::StartNew()
    if ($Record.SchemaVersion -ge 6) {$Record | Add-Member ReportDestination $Reports -Force}
    $working=[Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $view=New-InspectionDashboardView $Record ([math]::Min(1100,$working.Width-50)) ([math]::Min(820,$working.Height-50))
    $form=$view.Form;$state=@{Job=$null;Task=$null;Deadline=$null;Queue=New-Object 'System.Collections.Generic.Queue[object]';SavedPath=$null;Saving=$false;Error=''}
    $state.EditMode=$false
    $state.RetryStop=$null
    $state.CloseAfterRetry=$false
    $hardwareMap=@{SystemInformation='Identity';CPU='Cpu';Memory='Memory';Storage='Storage';GPU='Graphics';WindowsVersion='Windows';Activation='Windows';DeviceManager='Hardware';Display='Graphics';Battery='Battery';Security='Management'}
    $commit={param([switch]$SkipCheckpoint)
        if($Record.ReviewPolicyVersion -ge 18){Commit-ReviewGridEdits18 $Record $view;if (!$SkipCheckpoint) {Save-Checkpoint $Reports $StageRelative $Record};return}
        foreach ($card in $view.Cards.Values) {
            $null=$card.Grid.EndEdit()
            foreach ($row in $card.Grid.Rows) {Set-InspectionCorrection $Record $row.Tag ([string]$row.Cells[1].Value) ([string]$row.Cells[2].Value) ([string]$row.Cells[3].Value)}
        }
        if (!$SkipCheckpoint) {Save-Checkpoint $Reports $StageRelative $Record}
    }
    $updateSave={
        $busy=[bool]($state.Job -or $state.Queue.Count -or $state.Saving -or $state.SavedPath -or $state.EditMode)
        $blocker=Get-DashboardSaveBlocker16 $Record $view.Consent.Checked $busy
        if ($view.SpecsReviewed -and !$view.SpecsReviewed.Checked) {$blocker='Review the collected specifications and warnings.'}
        elseif ($view.ImagesReviewed -and !$view.ImagesReviewed.Checked -and $Record.RetentionPlanReviewed) {$blocker='Review the retained images and exclusions.'}
        $view.Save.Enabled=(!$view.LayoutFailed -and !$busy -and !$blocker)
        if ($view.SaveStatus) {$view.SaveStatus.Text=if($state.EditMode){'Finish editing specifications before saving.'}elseif($blocker){$blocker}else{'Ready to save'}}
    }
    $refresh={
        if ($view.LayoutFailed) {$view.Header.Text=$view.LastLayoutError;return}
        Update-InspectionProvenance $Record $Reports $StageRelative
        Update-DualEvidence $Record
        $summary=Get-InspectionSummary $Record
        $warnings=@($Record.CollectionResults | Where-Object {$_.Status -ne 'Complete'} | ForEach-Object {$_.Name+': '+$_.Error}) -join ' | '
        $view.Header.Text="COLLECTION FINISHED - INSPECTION NOT SAVED - FINAL REVIEW REQUIRED`r`nSpecifications collected: $($summary.SpecificationsCollected); PNGs: $($summary.PNGCount); missing screenshot categories: $($summary.MissingScreenshots); fields requiring verification: $($summary.RequiresVerification)`r`n$warnings`r`n$($state.Error)"
        if ($state.ApprovalNotice) {$view.Header.Text+="`r`n"+$state.ApprovalNotice}
        $view.Header.Text+="`r`n"+(Get-EvidenceRecoverySummary19 $Record)
        $view.Header.Text+=' | Utility/registration evidence missing: '+$Record.EvidenceSummary.UtilityCategoriesMissing+' | supplemental projections: '+$Record.EvidenceSummary.SupplementalImages+' | private originals awaiting consent: '+$Record.EvidenceSummary.PendingPrivateImages
        if ($Record.SchemaVersion -ge 6) {$view.Header.Text+="`r`n"+(Get-RetentionCaption15 (Get-SavePlan15 $Record));$Record | Add-Member DeviceCoverage @(Get-DeviceCoverage15 $Record) -Force}
        if($Record.ReviewPolicyVersion -ge 18){
            $issues=Get-UnresolvedReview18 $Record
            $view.Header.Text+="`r`n"+'Unresolved: '+$issues.UnresolvedFields+' fields, '+$issues.CollectionWarnings+' collection warnings, '+$issues.MissingEvidence+' missing evidence. Yellow fields may remain unchanged; no dropdown edits required.'
            $view.UnresolvedSummary.Text='UNRESOLVED SUMMARY ('+$issues.Count+')'
            if ($view.UnresolvedAck.Checked -and $Record.UnresolvedAcknowledgment.FactsFingerprint -ne $issues.FactsFingerprint) {
                Reset-DashboardApprovals164 $view $Record $false $false $true
                $view.Header.Text+="`r`n"+'Unresolved items changed. Review their summary and renew acknowledgment and final approval.'
            }
            $view.UnresolvedAck.Enabled=(!$state.Job -and $state.Queue.Count -eq 0 -and !$state.Saving -and !$state.SavedPath)
        }
        $previousLayoutBusy=$view.LayoutBusy;$view.LayoutBusy=$true
        try {
        foreach ($category in $view.Cards.Keys) {
            $card=$view.Cards[$category];$entry=$Record.Screenshots.Entries | Where-Object {$_.Category -eq $category}
            foreach ($newField in @($Record.ReviewFields | Where-Object {$_.Category -eq $category -and !($_.Advanced -and $Record.SchemaVersion -ge 6)})) {
                if (!(@($card.Grid.Rows | Where-Object {$_.Tag -eq $newField.Key}).Count)) {
                    $index=$card.Grid.Rows.Add($newField.Label,$newField.Value,$newField.Status,$newField.VerificationNote);$card.Grid.Rows[$index].Tag=$newField.Key
                }
            }
            $card.Grid.ReadOnly=($null -ne $state.Job -or $state.Queue.Count -gt 0 -or $state.Saving -or [bool]$state.SavedPath)
            if($Record.ReviewPolicyVersion -ge 18 -and !$state.EditMode){$card.Grid.ReadOnly=$true}
            $card.HasEvidence=($entry -and $entry.Captures.Count -gt 0)
            if ($card.Picture.Image) {$card.Picture.Image.Dispose();$card.Picture.Image=$null}
            $card.NativePreview.Visible=$false;$card.Picture.Visible=$true
            if ($entry) {
                $card.Status.Text=$entry.Status+' - '+$entry.Reason
                $dual=$Record.EvidenceCategories | Where-Object {$_.Category -eq $category}
                if ($dual) {$card.Status.Text='Data: '+$dual.StructuredStatus+' | utility: '+$dual.UtilityStatus+' | '+$dual.SupplementalStatus+' | '+$entry.Reason}
                $preview=Get-DashboardEvidencePreview15 $Record $category
                if ($preview.Capture) {
                    $capture=$preview.Capture;$path=Resolve-ReportPath $Reports ($StageRelative+'\'+$capture.File)
                    $image=[Drawing.Image]::FromFile($path);try {$card.Picture.Image=New-Object Drawing.Bitmap $image} finally {$image.Dispose()}
                    $card.Status.Text+=' | retained PNGs: '+$entry.Captures.Count
                    if ($capture.Command) {$card.Status.Text+=' | '+$capture.Command+' | '+$capture.WindowProvenance.Privilege.Level+' | '+$capture.WindowProvenance.CollectedAt}
                }
                if (!$entry.Captures.Count) {$card.Picture.Visible=$false;$card.NativePreview.Visible=$true;$card.NativePreview.Text='No screenshot captured. '+$entry.Reason+"`r`nStructured observations remain available at right."}
                if ($preview.Pending) {if ($card.Picture.Image) {$card.Picture.Image.Dispose()};$card.Picture.Image=Convert-PendingEvidenceImage $preview.Pending.Png;$card.Picture.Visible=$true;$card.NativePreview.Visible=$false;$card.HasEvidence=$true}
                $card.Status.Text+=' | Preview: '+$preview.Kind
                if($category -eq 'GPU' -and $card.GpuChoice){
                    $selectedChoice=Get-SelectedGpuChoice17 $card;$key=if($selectedChoice){$selectedChoice.Key}else{$null}
                    $choices=@(Get-GpuEvidenceChoices17 $Record);$card.UpdatingChoices=$true
                    try{$card.GpuChoice.Items.Clear();$card.GpuChoice.Tag=$choices;foreach($choice in $choices){$null=$card.GpuChoice.Items.Add($choice.Label)};$selected=@($choices|Where-Object Key -eq $key)|Select-Object -First 1;if(!$selected){$selected=$choices|Where-Object {$_.Pending -or $_.Capture}|Select-Object -First 1};if(!$selected -and $choices.Count){$selected=$choices[0]};if($selected){for($i=0;$i -lt $choices.Count;$i++){if($choices[$i].Key -eq $selected.Key){$card.GpuChoice.SelectedIndex=$i;break}};Show-GpuChoiceImage17 $card $selected $Reports $StageRelative}}finally{$card.UpdatingChoices=$false}
                    $card.Status.Text+=' | GPUs with genuine images: '+@($choices|Where-Object {$_.Pending -or $_.Capture}).Count+'/'+$choices.Count+'; select each GPU separately'
                }
            } elseif ($category -eq 'Battery') {$card.Status.Text='Native Windows battery HTML/XML evidence; reported capacities and calculated health. No screenshot required.'}
            else {$card.Status.Text='Local indicators only. UNKNOWN/REQUIRES VERIFICATION is not a hardware failure. Setup/enrollment checks remain manual.'}
            if ($category -eq 'Security' -or ($category -eq 'Battery' -and !$card.Picture.Image)) {
                $card.Picture.Visible=$false;$card.NativePreview.Visible=$true
                $card.NativePreview.Text="NATIVE OBSERVATIONS - NOT A SCREENSHOT`r`n"+(@($Record.ReviewFields | Where-Object {$_.Category -eq $category} | ForEach-Object {$_.Label+': '+$_.ReportedValue}) -join "`r`n")
            }
            if ($category -eq 'Memory' -and $Record.EffectiveSpecifications.RAMDiscrepancy -like 'Requires*') {$card.Status.Text+=' | CONFLICT: '+$Record.EffectiveSpecifications.RAMDiscrepancy;$card.Status.BackColor=[Drawing.Color]::MistyRose}
            foreach ($row in $card.Grid.Rows) {
                $field=$Record.ReviewFields | Where-Object {$_.Key -eq $row.Tag}
                $row.Cells[1].Tag='Original: '+$field.ReportedValue+' | Source: '+$field.Source
                if ($field.AutomaticProvenanceNote) {$row.Cells[3].Tag=$field.AutomaticProvenanceNote}
                $row.Cells[1].Value=$field.Value;$row.Cells[2].Value=$field.Status;$row.Cells[3].Value=$field.VerificationNote
                $row.DefaultCellStyle.BackColor=if ($field.Status -in @('UNKNOWN','REQUIRES VERIFICATION')) {[Drawing.Color]::LemonChiffon} else {[Drawing.Color]::White}
            }
        }
        } finally {$view.LayoutBusy=$previousLayoutBusy}
        Invoke-SafeDashboardLayout $view
        if ($form.Visible) {Set-DashboardEvidencePresentation $Record $view}
        & $updateSave
    }
    $enqueue={
        param($kind,$name,$mode='Automatic',$deviceId=$null)
        & $commit
        $view.Consent.Checked=$false
        if($Record.SchemaVersion -ge 6){
            $Record | Add-Member RetentionPlanReviewed $false -Force
            Add-DashboardRetryEvent15 $Record $Reports $StageRelative $name $mode $deviceId 'Queued' $kind
        }
        if($Record.ReviewPolicyVersion -ge 18){
            $view.UnresolvedAck.Checked=$false
            $view.UnresolvedAck.Enabled=$false
            $view.ImagesReviewed.Checked=$false
            if($kind -eq 'Hardware'){$view.SpecsReviewed.Checked=$false}
            Set-UnresolvedAcknowledgment18 $Record $false
            $state.ApprovalNotice='Retry queued. The save plan, evidence review, unresolved acknowledgment and final approval need review again.'
            if($kind -eq 'Hardware'){$state.ApprovalNotice+=' Specification review was reset because hardware is being recollected.'}
        }
        $state.Queue.Enqueue(@{Kind=$kind;Name=$name;Mode=$mode;DeviceId=$deviceId})
        & $updateSave
        foreach ($card in $view.Cards.Values) {$card.Grid.ReadOnly=$true}
    }
    if ($Record.SchemaVersion -ge 6) {
        $view.Retention.Add_Click({& $safe {
            if($state.Job -or $state.Queue.Count -or $state.SavedPath){throw 'Finish pending work before reviewing retention'}
            if (Show-RetentionPlan15 $Record $form $Reports $StageRelative) {
                if ($view.ImagesReviewed) {$view.ImagesReviewed.Checked=$false}
                $view.Consent.Checked=$false
                $state.Error='Evidence review and final approval were reset because a save plan was applied.'
                & $refresh
            }
        }})
        $view.Diagnostics.Add_Click({& $safe {Show-AdvancedDiagnostics15 $Record $form}})
        $view.Devices.Add_Click({& $safe {
            $before=@($Record.DeviceManagerSections | Sort-Object) -join '|'
            Show-DeviceManagerSelection15 $Record $form
            if ($before -ne (@($Record.DeviceManagerSections | Sort-Object) -join '|')) {
                $Record | Add-Member RetentionPlanReviewed $false -Force
                if ($view.ImagesReviewed) {$view.ImagesReviewed.Checked=$false}
                $view.Consent.Checked=$false
                $state.ApprovalNotice='Evidence review, save plan and final approval were reset because diagnostic selections changed.'
                & $refresh
            }
        }})
    }
    $safe={param([scriptblock]$action) if ($state.Saving) {return};try {& $action} catch {$state.Error=$_.Exception.Message;try{$path=Write-DashboardError 'Dashboard action' $_;$state.Error+=' | Diagnostic: '+$path}catch{};$view.Header.Text=$state.Error}}
    if($Record.ReviewPolicyVersion -ge 18){
        $view.UnresolvedSummary.Add_Click({& $safe {& $commit;Show-UnresolvedSummary18 $Record $form}})
    }
    Connect-DashboardApprovals16 $view $Record ({& $safe $updateSave}.GetNewClosure())
    if ($view.CategoryPicker) {
        $view.CategoryPicker.Add_SelectedIndexChanged({& $safe {Set-DashboardEvidencePresentation $Record $view;& $updateSave}})
    }
    $enlarge={param($category)
        if($category -eq 'GPU' -and $view.Cards.GPU.GpuChoice.SelectedIndex -ge 0){$choice=Get-SelectedGpuChoice17 $view.Cards.GPU;$item=if($choice.Pending){$choice.Pending}else{$choice.Capture};if(!$item){throw ('No genuine image for '+$choice.Device.Name+'; retry this GPU only')};Show-RetentionImage15 $item $form $Reports $StageRelative;return}
        $entry=$Record.Screenshots.Entries | Where-Object {$_.Category -eq $category}
        $pending=@(Get-PendingVisualEvidence $Record.InspectionId $category)
        if ($pending.Count) {Show-PendingEvidenceGallery $pending $form;return}
        if ($entry -and $entry.Captures.Count) {
            $gallery=New-Object Windows.Forms.Form;$gallery.Text='Retained evidence - review all images';$gallery.Size=New-Object Drawing.Size 1000,750
            $combo=New-Object Windows.Forms.ComboBox;$combo.Dock='Top';$combo.DropDownStyle='DropDownList'
            $pic=New-Object Windows.Forms.PictureBox;$pic.Dock='Fill';$pic.SizeMode='Zoom';$gallery.Controls.Add($pic);$gallery.Controls.Add($combo)
            $paths=@($entry.Captures | ForEach-Object {Resolve-ReportPath $Reports ($StageRelative+'\'+$_.File)})
            foreach ($capture in $entry.Captures) {$null=$combo.Items.Add($capture.File+' ['+$capture.Mode+']')}
            $combo.Add_SelectedIndexChanged(({if ($pic.Image) {$pic.Image.Dispose()};$image=[Drawing.Image]::FromFile($paths[$combo.SelectedIndex]);try {$pic.Image=New-Object Drawing.Bitmap $image} finally {$image.Dispose()}}).GetNewClosure())
            $combo.SelectedIndex=0
            try {$null=$gallery.ShowDialog($form)} finally {if ($pic.Image) {$pic.Image.Dispose()};$gallery.Dispose()}
        } elseif ($category -eq 'Battery') {
            $relative=if ($Record.BatteryEvidence) {$Record.BatteryEvidence.Html} else {'Battery Report.html'}
            $path=Resolve-ReportPath $Reports ($StageRelative+'\'+$relative)
            if (!(Test-Path -LiteralPath $path)) {throw 'Native battery HTML unavailable; see collection warnings'}
            $viewer=New-Object Windows.Forms.Form;$viewer.Text='Native Windows Battery Report';$viewer.Size=New-Object Drawing.Size 1000,750
            $browser=New-Object Windows.Forms.WebBrowser;$browser.Dock='Fill';$browser.ScriptErrorsSuppressed=$true;$browser.AllowWebBrowserDrop=$false;$browser.IsWebBrowserContextMenuEnabled=$false
            $uri=New-Object Uri $path;$allowed=$uri.AbsoluteUri
            $browser.Add_Navigating(({param($sender,$e) if ($e.Url.AbsoluteUri -ne $allowed -and $e.Url.AbsoluteUri -ne 'about:blank') {$e.Cancel=$true}}).GetNewClosure())
            $viewer.Controls.Add($browser);$browser.Navigate($uri);try {$null=$viewer.ShowDialog($form)} finally {$viewer.Dispose()}
        } else {throw 'No native image available for this category; structured observations remain visible'}
    }
    foreach ($category in $view.Cards.Keys) {
        $card=$view.Cards[$category]
        if($card.GpuChoice){$card.GpuChoice.Add_SelectedIndexChanged(({& $safe {if(!$card.UpdatingChoices -and $card.GpuChoice.SelectedIndex -ge 0){Show-GpuChoiceImage17 $card (Get-SelectedGpuChoice17 $card) $Reports $StageRelative;Invoke-SafeDashboardLayout $view}}}).GetNewClosure())}
        $card.Grid.Add_CellEndEdit(({param($sender,$e)
            & $safe {
                $row=$sender.Rows[$e.RowIndex]
                Set-InspectionCorrection $Record $row.Tag ([string]$row.Cells[1].Value) ([string]$row.Cells[2].Value) ([string]$row.Cells[3].Value)
                $view.Consent.Checked=$false;Save-Checkpoint $Reports $StageRelative $Record
            }
        }).GetNewClosure())
        $card.Enlarge.Add_Click(({& $safe {& $enlarge $category}}).GetNewClosure())
        $card.Command.Add_Click(({& $safe {
            & $enqueue 'Command' $category
        }}).GetNewClosure())
        $card.Retry.Add_Click(({& $safe {
            if ($category -eq 'Storage' -and $Record.SchemaVersion -ge 6 -and !@($Record.DeviceEvidence | Where-Object Category -eq Storage).Count) {
                & $enqueue 'Hardware' 'Storage'
                return
            }
            if ($Record.SchemaVersion -ge 6 -and $category -ne 'Security') {Invoke-DashboardCategoryCapture15 $Record $category $form $enqueue;return}
            & $enqueue 'Hardware' $hardwareMap[$category];if ($category -eq 'Security') {& $enqueue 'Hardware' 'Hardware'};if ($category -notin @('Battery','Security')) {& $enqueue 'Screenshot' $category}
        }}).GetNewClosure())
        $card.Manual.Add_Click(({& $safe {
            if ($Record.SchemaVersion -ge 6) {
                if($category -eq 'RemoteManagement'){
                    $answer=[Windows.Forms.MessageBox]::Show($form,'A dedicated PowerShell console will open. Maximize it, enter dsregcmd /status, and confirm its visible output belongs to this inspection. The capture remains private until you review the save plan.','Technician-Assisted Remote Management Capture','OKCancel','Information')
                    if($answer -eq 'OK'){& $enqueue 'Screenshot' $category 'ManualConfirmed'}
                    return
                }
                $gpuKey=if($category -eq 'GPU'){(Get-SelectedGpuChoice17 $card).Key}else{$null};Invoke-DashboardCategoryCapture15 $Record $category $form $enqueue $true $gpuKey;return
            }
            $expected=Get-EvidenceExpectation $category (New-EvidenceContext $Record)
            if ([Windows.Forms.MessageBox]::Show($form,('Have you selected the requested page? '+$expected),'Confirm page before capture','YesNo','Question') -ne 'Yes') {return}
            $choice=[Windows.Forms.MessageBox]::Show($form,'Allow verified visible-window region fallback if PrintWindow fails? Yes enables it for this attempt with mandatory pre-retention image review; No uses direct window capture only.','Manual utility capture','YesNoCancel','Question')
            if ($choice -eq 'Cancel') {return}
            $mode=if ($choice -eq 'Yes') {'ReviewedRegion'} else {'ManualConfirmed'}
            & $enqueue 'Screenshot' $category $mode
        }}).GetNewClosure())
    }
    $view.Retry.Add_Click({& $safe {
        if ($Record.SchemaVersion -ge 6) { $plan=@(Get-RetryPlan15 $Record);if(Show-RetryPlan15 $plan $form){foreach($task in $plan){& $enqueue $task.Kind $task.Category 'Automatic' $task.DeviceId}};return }
        foreach ($result in $Record.CollectionResults | Where-Object {$_.Status -ne 'Complete' -and (Get-CollectionDefinitions).Contains($_.Name)}) {& $enqueue 'Hardware' $result.Name}
        foreach ($entry in $Record.Screenshots.Entries | Where-Object {$_.Status -ne 'CAPTURED - UNREVIEWED'}) {& $enqueue 'Screenshot' $entry.Category}
    }})
    $view.Edit.Add_Click({& $safe {
        if ($Record.ReviewPolicyVersion -ge 18) {
            if ($state.EditMode) {
                $before=Get-ReviewFactsFingerprint18 $Record
                & $commit
                if ($before -ne (Get-ReviewFactsFingerprint18 $Record)) {
                    if ($view.SpecsReviewed) {$view.SpecsReviewed.Checked=$false}
                    $view.Consent.Checked=$false
                    $state.ApprovalNotice='Specification review and final approval were reset because a specification changed.'
                }
            }
            $state.EditMode=!$state.EditMode
            $view.Edit.Text=if($state.EditMode){'FINISH EDITING'}else{'EDIT SPECIFICATIONS'}
            & $refresh
        } else {$view.Cards.SystemInformation.Grid.Focus()|Out-Null}
        $view.Header.Text+=' | UNKNOWN and REQUIRES VERIFICATION are valid outcomes. VERIFIED requires a source note.'
    }})
    $view.Save.Add_Click({& $safe {
        if ($view.LayoutFailed) {throw 'Dashboard layout failed. See the diagnostic log.'}
        if ($state.Saving -or $state.SavedPath) {return}
        if ($state.Job -or $state.Queue.Count) {throw 'Wait for the active collection or retry to finish.'}
        & $commit -SkipCheckpoint
        if($view.SpecsReviewed -and !$view.SpecsReviewed.Checked){throw 'Review the collected specifications and warnings, then check the Specifications acknowledgment.'}
        if($view.ImagesReviewed -and !$view.ImagesReviewed.Checked -and $Record.RetentionPlanReviewed){throw 'Review the retained images and exclusions, then check the Evidence acknowledgment.'}
        $blocker=Get-DashboardSaveBlocker16 $Record $view.Consent.Checked $false
        if ($blocker) {throw $blocker}
        $privateConsent=[bool]$view.PrivateConsent.Checked
        if ($PendingRegistration.Text -and $Record.SchemaVersion -lt 5) {
            $answer=[Windows.Forms.MessageBox]::Show($form,'Retain the original private registration output?','Sensitive registration evidence consent','YesNoCancel','Warning')
            if ($answer -eq 'Cancel') {return}
            $privateConsent=($answer -eq 'Yes')
        }
        $request=[pscustomobject]@{
            Root=$Root;Record=$Record;Reports=$Reports;StageRelative=$StageRelative
            Approved=[bool]$view.Consent.Checked;PrivateConsent=$privateConsent
            Pending=@(Get-PendingVisualEvidence $Record.InspectionId);PendingRegistration=$PendingRegistration
            ConsoleOriginal=if ($script:ConsoleOriginalText15) {$script:ConsoleOriginalText15[$Record.InspectionId]} else {$null}
        }
        $state.Saving=$true
        $view.Scroll.Enabled=$false
        $view.Footer.Enabled=$false
        $view.Save.Enabled=$false
        try {
            $state.SaveWork=Start-DashboardSave16 $request
            $state.SaveStarted=[datetime]::UtcNow
            $state.SaveStage='Starting the background save'
            $view.Header.Text='Saving. '+$state.SaveStage
        } catch {
            $state.Saving=$false
            $view.Scroll.Enabled=$true
            $view.Footer.Enabled=$true
            & $updateSave
            throw
        }
    }})
    $timer=New-Object Windows.Forms.Timer;$timer.Interval=250
    $timer.Add_Tick({
        try {
            if ($state.SaveWork) {
                $work=$state.SaveWork
                $message=''
                while ($work.Progress.TryDequeue([ref]$message)) {$state.SaveStage=$message}
                if (!$work.Async.IsCompleted) {
                    $elapsed=[int]([datetime]::UtcNow-$state.SaveStarted).TotalSeconds
                    $prefix=if ($work.Cancel.IsCancellationRequested) {'Cancellation requested. '} else {'Saving. '}
                    $view.Header.Text="$prefix$($state.SaveStage) ($elapsed s)."
                    if ($elapsed -ge 120 -and !$work.Cancel.IsCancellationRequested) {
                        $view.Header.Text+=' Storage is taking longer than expected. Use the window close button to request cancellation.'
                    }
                    return
                }
                try {
                    $result=@($work.Worker.EndInvoke($work.Async)) | Select-Object -Last 1
                    if (!$result.Path) {throw 'Save worker returned no verified report path'}
                    $state.SavedPath=$result.Path
                } catch {
                    $state.Error=$_.Exception.Message
                    $view.Header.Text="Report not saved. $($state.Error) Original staging and review choices remain available. Resolve the problem and select Save Laptop Report again."
                } finally {
                    $state.SaveWork=$null
                    $state.Saving=$false
                    $work.Worker.Dispose()
                    $work.Cancel.Dispose()
                }
                if (!$state.SavedPath) {
                    $view.Scroll.Enabled=$true
                    $view.Footer.Enabled=$true
                    & $updateSave
                    return
                }
                Clear-PendingVisualEvidence $Record.InspectionId
                $timer.Stop()
                foreach ($control in @($view.Scroll,$view.Footer)) {$control.Visible=$false}
                $view.Header.Text="REPORT SAVED AND INTEGRITY VERIFIED`r`n$($result.Record.CompletionLabel)`r`n$($state.SavedPath)"
                if ($result.CleanupWarning) {$view.Header.Text+="`r`n"+$result.CleanupWarning}
                $success=New-SaveConfirmation13 $result.Record $state.SavedPath $Reports $form
                if ($view.ScrollHost) {$view.Layout.Controls.Remove($view.ScrollHost)}
                else {$view.Layout.Controls.Remove($view.Scroll)}
                $view.Layout.Controls.Add($success,0,1)
                return
            }
            if ($state.RetryStop) {
                if (!$state.RetryStop.Async.IsCompleted) {return}
                $stop=$state.RetryStop
                $state.RetryStop=$null
                try {$null=$stop.Worker.EndInvoke($stop.Async)}
                finally {$stop.Worker.Dispose()}
                if ($state.Job.State -notin @('Completed','Failed','Stopped')) {throw 'Retry is still active after cancellation'}
                Remove-Job -Job $state.Job -ErrorAction SilentlyContinue
                $state.Job=$null
                if ($state.CloseAfterRetry) {$form.Close();return}
                & $refresh
                return
            }
            if ($state.Job) {
                if ($state.Job.State -in @('Running','NotStarted') -and (Get-Date) -lt $state.Deadline) {
                    $progress=$state.Job.ChildJobs[0].Information | Where-Object {$_.Tags -contains 'LaptopSpecsCaptureStatus'} | Select-Object -Last 1
                    if ($progress) {$view.Header.Text=[string]$progress.MessageData}
                    return
                }
                if ($state.Job.State -ne 'Completed') {
                    if ($state.Job.State -in @('Running','NotStarted')) {throw "Retry exceeded the $($state.RetryBudget)-second dashboard deadline"}
                    throw "Retry worker ended in state $($state.Job.State): $($state.Job.ChildJobs[0].JobStateInfo.Reason.Message)"
                }
                $output=Receive-Job $state.Job -ErrorAction Stop
                if ($output.Kind -eq 'EvidenceBatch15') {
                    $Record.Screenshots=$output.Manifest
                    if($output.Attempt){if(!$Record.PSObject.Properties['CaptureAttempts']){$Record | Add-Member CaptureAttempts @()};if($output.Attempt.Id -notin @($Record.CaptureAttempts.Id)){$Record.CaptureAttempts+=@($output.Attempt)}}
                    if($output.DeviceEvidence){$Record | Add-Member DeviceEvidence $output.DeviceEvidence -Force}
                    if($output.ConsoleOriginal){if(!$script:ConsoleOriginalText15){$script:ConsoleOriginalText15=@{}};$script:ConsoleOriginalText15[$Record.InspectionId]=$output.ConsoleOriginal}
                    foreach($pending in $output.PendingBatch){Add-PendingVisualEvidence $Record $pending.Category $pending.Png $pending.Provenance $pending.Mode}
                    Add-DashboardRetryEvent15 $Record $Reports $StageRelative $state.Task.Name $state.Task.Mode $state.Task.DeviceId $(if($output.PendingBatch.Count){'Captured; final retention review pending'}else{'Capture failed'}) ([string]$output.Reason) $state.RetryTiming
                    if(!$output.PendingBatch.Count){$state.Error='Capture did not produce an image: '+$output.Reason;Set-EvidenceOutcome $Record.Screenshots $state.Task.Name 'CAPTURE FAILED' $state.Error}
                    else {$state.Error=$state.Task.Name+' capture succeeded. Review the image before retaining it.'}
                    $view.Consent.Checked=$false
                }
                elseif ($output.Kind -eq 'Command') {
                    $timer.Stop()
                    try {$result=Invoke-CommandEvidenceReview $output.Evidence $Record $Reports $StageRelative;$view.Consent.Checked=$false}
                    finally {$timer.Start()}
                }
                elseif ($output.Kind -eq 'PendingEvidence') {
                    $timer.Stop();$pendingImage=$null
                    try {
                        $Record.Screenshots=$output.Manifest
                        if (!$Record.PSObject.Properties['CaptureAttempts']) {$Record | Add-Member CaptureAttempts @()}
                        $Record.CaptureAttempts+=@($output.Attempt)
                        $pendingImage=Convert-PendingEvidenceImage $output.Pending.Png
                        $provenance=$output.Pending.Provenance
                        if ($Record.SchemaVersion -ge 5) {Add-PendingVisualEvidence $Record $output.Pending.Category $output.Pending.Png $provenance $output.Pending.Mode}
                        elseif (Show-TargetRegionRetentionReview $pendingImage $output.Pending.Category ([bool]$provenance.RegionReviewRequired) $provenance.ExpectedTargetDescription) {
                            Confirm-ProductionImageReview $provenance
                            $target=Get-Phase12Targets | Where-Object {$_.Category -eq $output.Pending.Category}
                            $capture=Register-ProductionScreenshot $Record $Reports $StageRelative $target $pendingImage 'Manual' (New-EvidenceContext $Record) $provenance
                            $output.Attempt.Status='PASS';$output.Attempt.Stage='Registered after technician page/privacy review';$output.Attempt.Capture=$capture
                            $receipt=[pscustomobject]@{AttemptId=$output.Attempt.Id;Status='PASS';ReviewedAt=$provenance.ReviewedAt;Capture=$capture}
                            $null=Write-ReportText $Reports ($StageRelative+'\Capture Diagnostics\Review-'+$output.Attempt.Id+'.json') ($receipt | ConvertTo-Json -Depth 15)
                        } else {$output.Attempt.Status='FAIL';$output.Attempt.Reason='Technician discarded pending image before retention';Set-EvidenceOutcome $Record.Screenshots $output.Pending.Category 'CAPTURE FAILED' $output.Attempt.Reason}
                        $view.Consent.Checked=$false
                    } finally {if ($pendingImage) {$pendingImage.Dispose()};$output.Pending.Png=$null;$timer.Start()}
                }
                elseif ($output.Kind -eq 'Hardware') {
                    Merge-InspectionRetry $Record $output.Name $output.Result
                    if ($output.Artifacts -and $output.Result.Data) {$Record.BatteryEvidence=$output.Artifacts;Register-NativeBatteryEvidence $Record $Reports $StageRelative}
                    if ($output.Name -eq 'Storage' -and $Record.SchemaVersion -ge 6) {
                        Initialize-DeviceEvidence15 $Record
                        $state.Error='Storage recollection '+$output.Result.Status+'. '+$output.Result.Error
                        if (@($Record.DeviceEvidence | Where-Object Category -eq Storage).Count) {$state.Error+=' Select Retry category to capture a verified internal disk.'}
                    }
                }
                else {$Record.Screenshots=$output.Manifest;if ($output.Attempt) {if (!$Record.PSObject.Properties['CaptureAttempts']) {$Record | Add-Member CaptureAttempts @()};$Record.CaptureAttempts+=@($output.Attempt)}}
                Save-ScreenshotManifest $Reports $StageRelative $Record.Screenshots;Save-Checkpoint $Reports $StageRelative $Record
                Remove-Job -Job $state.Job -ErrorAction SilentlyContinue
                $state.Job=$null
                & $refresh
                if ($state.Task.Mode -eq 'Automatic' -and $output.PendingBatch.Count -and $output.Attempt.UtilityOwned -and $state.ReturnFocusInputTick -ge 0) {
                    $window=$output.Attempt.Window
                    try {
                        if ([InspectionCapture]::LastInputTick() -eq $state.ReturnFocusInputTick -and
                            [InspectionCapture]::GetForegroundWindow() -eq [IntPtr]$window.Handle -and
                            [InspectionCapture]::ProcessCreation($window.ProcessId) -eq $output.Attempt.ExpectedProcessCreated) {
                            $form.Activate()
                        }
                    } catch {Write-Verbose 'Review focus was left with the current window.'}
                }
            } elseif ($state.Queue.Count) {
                $state.Task=$state.Queue.Dequeue();$task=$state.Task
                $state.Error=''
                $state.RetryTiming=@{StartedUtc=[datetime]::UtcNow;Stopwatch=[Diagnostics.Stopwatch]::StartNew();DeadlineSeconds=(Get-DashboardRetryBudget $Record.SchemaVersion $task.Kind)}
                $state.ReturnFocusInputTick=-1
                if ('InspectionCapture' -as [type] -and $task.Mode -eq 'Automatic' -and [InspectionCapture]::GetForegroundWindow() -eq $form.Handle) {
                    $state.ReturnFocusInputTick=[InspectionCapture]::LastInputTick()
                }
                $state.Job=Start-DashboardRetry $task.Kind $task.Name $Record $Reports $StageRelative $task.Mode $task.DeviceId
                $state.RetryBudget=$state.RetryTiming.DeadlineSeconds
                $state.Deadline=(Get-Date).AddSeconds($state.RetryBudget)
                $view.Header.Text="Retrying $($task.Name) with a $($state.RetryBudget)-second dashboard limit. Final save will be available after review."
            }
        } catch {
            $state.Error=$_.Exception.Message
            if ($state.Job) {
                if ($state.Job.State -in @('Completed','Failed','Stopped')) {
                    Remove-Job -Job $state.Job -ErrorAction SilentlyContinue
                    $state.Job=$null
                } else {
                    try {$state.RetryStop=Start-DashboardRetryStop $state.Job}
                    catch {$state.Error+='; cancellation request failed: '+$_.Exception.Message}
                }
            }
            $Record.CollectionHistory+=[pscustomobject]@{Name='Retry';Timestamp=(Get-Date).ToString('o');Error=$state.Error}
            try {
                if ($Record.SchemaVersion -ge 6 -and $state.Task) {
                    Add-DashboardRetryEvent15 $Record $Reports $StageRelative $state.Task.Name $state.Task.Mode $state.Task.DeviceId 'Worker failed' $state.Error $state.RetryTiming
                }
                Save-Checkpoint $Reports $StageRelative $Record
                & $refresh
            } catch {$view.Header.Text='Retry or diagnostic write failure: '+$_.Exception.Message}
        }
    })
    $form.Add_FormClosing({param($sender,$e)
        if ($state.SaveWork) {
            Request-DashboardSaveClose16 $state.SaveWork $e {
                [Windows.Forms.MessageBox]::Show($form,'Request cancellation and keep this inspection open until the save worker returns? A commit already in progress must finish verification.','Save in progress','YesNo') -eq 'Yes'
            }
            return
        }
        if (!$state.SavedPath) {
            try {& $commit} catch {$state.Error='Correct invalid review edits before closing: '+$_.Exception.Message;$view.Header.Text=$state.Error;$e.Cancel=$true;return}
            if ($state.Job -or $state.Queue.Count) {
                $e.Cancel=$true
                if ($state.CloseAfterRetry) {return}
                if ([Windows.Forms.MessageBox]::Show($form,'Cancel pending work and keep this inspection incomplete?','Pending retry','YesNo') -ne 'Yes') {return}
                $state.Queue.Clear()
                if (!$state.Job) {$e.Cancel=$false;return}
                try {
                    if (!$state.RetryStop) {$state.RetryStop=Start-DashboardRetryStop $state.Job}
                    $state.CloseAfterRetry=$true
                    $view.Header.Text='Closing after the active retry stops.'
                } catch {$view.Header.Text='Could not request retry cancellation: '+$_.Exception.Message}
            }
        }
    })
    $form.Add_Shown(({
        Set-DashboardEvidencePresentation $Record $view
        $graphics=$form.CreateGraphics()
        try {$dpi=$graphics.DpiX} finally {$graphics.Dispose()}
        $dpi=[math]::Max($dpi,[InspectionDesktop164]::EffectiveDpi($form))
        $screen=[Windows.Forms.Screen]::FromControl($form)
        $Record | Add-Member DashboardEnvironment ([pscustomobject]@{
            EffectiveDpi=$dpi;EffectiveScalePercent=[math]::Round($dpi/96*100,1)
            ScreenWidthInProcessCoordinates=$screen.Bounds.Width
            ScreenHeightInProcessCoordinates=$screen.Bounds.Height
            ClientWidth=$form.ClientSize.Width;ClientHeight=$form.ClientSize.Height
            InitializationSeconds=[math]::Round($dashboardStarted.Elapsed.TotalSeconds,3)
        }) -Force
    }).GetNewClosure())
    try {& $refresh;$timer.Start();[Windows.Forms.Application]::Run($form);return $state.SavedPath}
    finally {
        $timer.Stop();$timer.Dispose();if ($state.Job) {Stop-Job $state.Job -ErrorAction SilentlyContinue;Remove-Job $state.Job -Force -ErrorAction SilentlyContinue}
        foreach ($card in $view.Cards.Values) {if ($card.Picture.Image) {$card.Picture.Image.Dispose()}}
        $form.Dispose()
    }
}
function Get-DashboardReleaseLabel16 {
    $path=Join-Path (Split-Path $PSScriptRoot -Parent) 'Package Manifest.json'
    if(Test-Path -LiteralPath $path){
        $manifest=Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
        return ('v'+$manifest.Version+' (build '+$manifest.BuildId+')')
    }
    'v1.6.4 RC (development source)'
}
function New-SaveConfirmation13($Record,$SavedPath,$Reports,$Owner) {
    $panel=New-Object Windows.Forms.FlowLayoutPanel;$panel.Dock='Fill';$panel.FlowDirection='TopDown';$panel.AutoScroll=$true
    $panel.WrapContents=$false;$panel.Padding=New-Object Windows.Forms.Padding 16
    $label=New-Object Windows.Forms.Label;$label.AutoSize=$true
    $spec=$Record.EffectiveSpecifications
    $label.Text=@('INSPECTION SAVED SUCCESSFULLY',(Get-DashboardReleaseLabel16),('Outcome: '+$Record.CompletionLabel),'',
        ('Manufacturer: '+$spec.Manufacturer),('Model: '+$spec.Model),('Processor: '+$spec.Processor),('RAM: '+$spec.RAM),
        ('Internal storage: '+(Format-ReadableValue $spec.Storage)),'',
        'SHA-256 integrity verified. Original incomplete evidence retained.',
        ('Unresolved items: '+$Record.FinalReviewSummary.Count),
        ('Genuine evidence categories: '+$Record.EvidenceSummary.UtilityCategoriesCaptured),
        ('Missing evidence categories: '+$Record.EvidenceSummary.UtilityCategoriesMissing),
        ('Inspection ID: '+$Record.InspectionId),'','Report location') -join [Environment]::NewLine
    $pathBox=New-Object Windows.Forms.TextBox;$pathBox.ReadOnly=$true;$pathBox.Text=$SavedPath
    $panel.Controls.AddRange(@($label,$pathBox))
    $resize={
        $width=[math]::Max(160,[math]::Min(950,$panel.ClientSize.Width-65))
        $label.MaximumSize=New-Object Drawing.Size $width,0
        $pathBox.Width=$width
    }.GetNewClosure()
    $panel.Add_SizeChanged($resize)
    & $resize
    $copy=New-Object Windows.Forms.Button;$copy.Text='Copy Report Path';$copy.AutoSize=$true;$panel.Controls.Add($copy)
    $copy.Add_Click(({try{[Windows.Forms.Clipboard]::SetText($SavedPath)}catch{[Windows.Forms.MessageBox]::Show('Clipboard unavailable. Select and copy the report path from the field.','Copy report path') | Out-Null}}).GetNewClosure())
    if ($Record.SchemaVersion -ge 6) {
        $images=New-Object Windows.Forms.Button;$images.Text='Review optional hardware / redacted image export';$images.AutoSize=$true;$panel.Controls.Add($images)
        $images.Add_Click(({
            try {
                $items=@(Get-RetentionItems15 $Record | Where-Object {$_.PrivacyClass -eq 'Hardware' -and $_.PrivacyReviewed})
                $dialog=New-Object Windows.Forms.Form;Set-InspectionTypography164 $dialog;$dialog.Text='Explicit image export review - sensitive originals excluded';$dialog.Size=New-Object Drawing.Size 900,650
                $list=New-Object Windows.Forms.CheckedListBox;$list.Dock='Fill';foreach($item in $items){$null=$list.Items.Add($item.Category+' / '+$item.File,$false)}
                $bar=New-Object Windows.Forms.FlowLayoutPanel;$bar.Dock='Bottom';$bar.Height=120
                $preview=New-Object Windows.Forms.Button;$preview.Text='Preview selected';$preview.AutoSize=$true
                $check=New-Object Windows.Forms.CheckBox;$check.Text='I reviewed every selected image and any redactions for public sharing.';$check.AutoSize=$true
                $go=New-Object Windows.Forms.Button;$go.Text='Export selected images';$go.AutoSize=$true
                $preview.Add_Click(({if($list.SelectedIndex -ge 0){Show-RetentionImage15 $items[$list.SelectedIndex] $dialog (Split-Path $SavedPath) (Split-Path $SavedPath -Leaf)}}).GetNewClosure())
                $go.Add_Click(({try{$files=@($list.CheckedIndices | ForEach-Object {$items[$_].File});$path=Export-ReviewedImages15 $Record $SavedPath $Reports $files $check.Checked;[Windows.Forms.MessageBox]::Show($path,'Images exported locally') | Out-Null;$dialog.Close()}catch{[Windows.Forms.MessageBox]::Show($_.Exception.Message,'Export blocked') | Out-Null}}).GetNewClosure())
                $bar.Controls.AddRange(@($preview,$check,$go));$dialog.Controls.Add($list);$dialog.Controls.Add($bar);try{$null=$dialog.ShowDialog($Owner)}finally{$dialog.Dispose()}
            }catch{[Windows.Forms.MessageBox]::Show($_.Exception.Message,'Export blocked') | Out-Null}
        }).GetNewClosure())
    }
    $open=New-Object Windows.Forms.Button;$open.Text='Open Report Folder';$open.AutoSize=$true;$panel.Controls.Add($open)
    $open.Add_Click(({try {Assert-ReportIntegrity13 $SavedPath;$null=Start-Process -FilePath "$env:SystemRoot\explorer.exe" -ArgumentList ('"'+$SavedPath+'"')} catch {[Windows.Forms.MessageBox]::Show($_.Exception.Message,'Cannot open report') | Out-Null}}).GetNewClosure())
    $summary=New-Object Windows.Forms.Button;$summary.Text='View Inspection Summary';$summary.AutoSize=$true;$panel.Controls.Add($summary)
    $summary.Add_Click(({try{$null=Start-Process -FilePath (Resolve-ReportPath $SavedPath 'Inspection Summary.html')}catch{[Windows.Forms.MessageBox]::Show($_.Exception.Message,'Cannot open summary') | Out-Null}}).GetNewClosure())
    $export=New-Object Windows.Forms.Button;$export.Text='Review optional eBay summary';$export.AutoSize=$true;$panel.Controls.Add($export)
    $export.Add_Click(({
        try {
            $text=New-EbaySummary13 $Record
            $dialog=New-Object Windows.Forms.Form;Set-InspectionTypography164 $dialog;$dialog.Text='Review public specification summary';$dialog.Size=New-Object Drawing.Size 900,700
            $box=New-Object Windows.Forms.TextBox;$box.Multiline=$true;$box.ReadOnly=$true;$box.ScrollBars='Both';$box.Dock='Fill';$box.Text=$text
            $bar=New-Object Windows.Forms.FlowLayoutPanel;$bar.Dock='Bottom';$bar.Height=100
            $check=New-Object Windows.Forms.CheckBox;$check.AutoSize=$true;$check.Text='I reviewed every value and confirm no personal/account/registered-user information or private paths remain.'
            $button=New-Object Windows.Forms.Button;$button.AutoSize=$true;$button.Text='Export reviewed text';$button.Enabled=$false
            $check.Add_CheckedChanged(({$button.Enabled=$check.Checked}).GetNewClosure())
            $button.Add_Click(({
                try {$path=Export-EbaySummary13 $Reports $Record $box.Text $check.Checked;[Windows.Forms.MessageBox]::Show('Saved locally: '+$path,'Summary exported') | Out-Null;$dialog.Close()} catch {[Windows.Forms.MessageBox]::Show($_.Exception.Message,'Export blocked') | Out-Null}
            }).GetNewClosure())
            $bar.Controls.Add($check);$bar.Controls.Add($button);$dialog.Controls.Add($box);$dialog.Controls.Add($bar)
            try {$null=$dialog.ShowDialog($Owner)} finally {$dialog.Dispose()}
        } catch {[Windows.Forms.MessageBox]::Show($_.Exception.Message,'Export blocked') | Out-Null}
    }).GetNewClosure())
    $close=New-Object Windows.Forms.Button;$close.Text='Close Application';$close.AutoSize=$true;$panel.Controls.Add($close);$close.Add_Click(({$Owner.Close()}).GetNewClosure())
    return $panel
}
