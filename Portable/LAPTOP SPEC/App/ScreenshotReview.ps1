# Screenshot-only panel. Modeless Application.Run keeps its message loop alive.
function New-ScreenshotReviewView([int]$Width=1050,[int]$Height=820) {
    $form=New-Object Windows.Forms.Form
    $form.Text='Phase 1.1 Screenshot Hotfix - capture, preview and approve'
    $form.AutoScaleMode='Dpi';$form.AutoScaleDimensions=New-Object Drawing.SizeF 96,96
    $form.ClientSize=New-Object Drawing.Size $Width,$Height
    $form.MinimumSize=New-Object Drawing.Size 640,480;$form.StartPosition='CenterScreen'
    $outer=New-Object Windows.Forms.TableLayoutPanel;$outer.Dock='Fill';$outer.ColumnCount=1;$outer.RowCount=2
    $null=$outer.RowStyles.Add((New-Object Windows.Forms.RowStyle 'Percent',100))
    $null=$outer.RowStyles.Add((New-Object Windows.Forms.RowStyle 'Absolute',54))
    $form.Controls.Add($outer)
    $scroll=New-Object Windows.Forms.Panel;$scroll.Dock='Fill';$scroll.AutoScroll=$true;$outer.Controls.Add($scroll,0,0)
    $body=New-Object Windows.Forms.TableLayoutPanel;$body.Dock='Top';$body.AutoSize=$true;$body.ColumnCount=1;$body.RowCount=8;$body.Padding=New-Object Windows.Forms.Padding 8
    $scroll.Controls.Add($body)
    $view=@{Form=$form;Outer=$outer;Body=$body;Scroll=$scroll}
    function Add-FlowRow($Name) {
        $flow=New-Object Windows.Forms.FlowLayoutPanel;$flow.Dock='Fill';$flow.AutoSize=$true;$flow.WrapContents=$true;$flow.Margin=New-Object Windows.Forms.Padding 0,3,0,3
        $null=$body.RowStyles.Add((New-Object Windows.Forms.RowStyle 'AutoSize'))
        $body.Controls.Add($flow,0,$body.Controls.Count);$view[$Name]=$flow;return $flow
    }
    $row=Add-FlowRow 'CategoryRow'
    $category=New-Object Windows.Forms.ComboBox;$category.Name='Category';$category.DropDownStyle='DropDownList';$category.Width=245;$row.Controls.Add($category);$view.Category=$category
    $notice=New-Object Windows.Forms.Label;$notice.AutoSize=$true;$notice.MaximumSize=New-Object Drawing.Size 650,0;$notice.Text='Window capture only by default. Close personal content and dismiss notifications. Every saved image requires preview approval. Nothing is uploaded.';$row.Controls.Add($notice);$view.Notice=$notice
    $row=Add-FlowRow 'InstructionRow';$instructions=New-Object Windows.Forms.Label;$instructions.AutoSize=$true;$instructions.MaximumSize=New-Object Drawing.Size 980,0;$row.Controls.Add($instructions);$view.Instructions=$instructions
    $row=Add-FlowRow 'TargetRow'
    $windows=New-Object Windows.Forms.ComboBox;$windows.DropDownStyle='DropDownList';$windows.Width=420;$row.Controls.Add($windows);$view.Windows=$windows
    $refresh=New-Object Windows.Forms.Button;$refresh.Text='Refresh utility windows';$refresh.AutoSize=$true;$row.Controls.Add($refresh);$view.Refresh=$refresh
    $row=Add-FlowRow 'OptionsRow'
    $disk=New-Object Windows.Forms.ComboBox;$disk.DropDownStyle='DropDownList';$disk.Width=350;$row.Controls.Add($disk);$view.Disk=$disk
    $desktop=New-Object Windows.Forms.CheckBox;$desktop.AutoSize=$true;$desktop.Text='Manual: ENTIRE PRIMARY DESKTOP (explicit consent)';$row.Controls.Add($desktop);$view.Desktop=$desktop
    $row=Add-FlowRow 'OpenRow'
    foreach ($pair in @(@('Open','Open utility'),@('Automatic','Automatic selected'),@('Manual','Manual capture'),@('Collect','Collect supported automatically'))) {
        $button=New-Object Windows.Forms.Button;$button.Name=$pair[0];$button.Text=$pair[1];$button.AutoSize=$true;$button.MinimumSize=New-Object Drawing.Size 130,36;$row.Controls.Add($button);$view[$pair[0]]=$button
    }
    $row=Add-FlowRow 'ApprovalRow'
    foreach ($pair in @(@('Approve','Approve screenshot'),@('Retake','Retake preview'),@('Discard','Discard preview'))) {
        $button=New-Object Windows.Forms.Button;$button.Name=$pair[0];$button.Text=$pair[1];$button.AutoSize=$true;$button.MinimumSize=New-Object Drawing.Size 130,36;$row.Controls.Add($button);$view[$pair[0]]=$button
    }
    $preview=New-Object Windows.Forms.PictureBox;$preview.Name='Preview';$preview.Dock='Fill';$preview.Height=310;$preview.MinimumSize=New-Object Drawing.Size 250,220;$preview.SizeMode='Zoom';$preview.BorderStyle='FixedSingle';$body.Controls.Add($preview,0,6);$null=$body.RowStyles.Add((New-Object Windows.Forms.RowStyle 'Absolute',310));$view.Picture=$preview
    $status=New-Object Windows.Forms.DataGridView;$status.Dock='Fill';$status.Height=170;$status.ReadOnly=$true;$status.AllowUserToAddRows=$false;$status.RowHeadersVisible=$false;$status.AutoSizeColumnsMode='Fill';$status.AutoSizeRowsMode='AllCells';$status.DefaultCellStyle.WrapMode='True';$status.ScrollBars='Both'
    $null=$status.Columns.Add('Category','Category');$null=$status.Columns.Add('State','State');$null=$status.Columns.Add('Reason','Explanation');$status.Columns[2].FillWeight=220
    $body.Controls.Add($status,0,7);$null=$body.RowStyles.Add((New-Object Windows.Forms.RowStyle 'Absolute',170));$view.Status=$status
    $footer=New-Object Windows.Forms.FlowLayoutPanel;$footer.Dock='Fill';$footer.FlowDirection='RightToLeft';$outer.Controls.Add($footer,0,1)
    $finish=New-Object Windows.Forms.Button;$finish.Text='Finish Screenshot Review';$finish.Name='Finish';$finish.AutoSize=$true;$finish.MinimumSize=New-Object Drawing.Size 215,38;$footer.Controls.Add($finish);$view.Finish=$finish
    $progress=New-Object Windows.Forms.Label;$progress.AutoSize=$true;$progress.Text='No capture in progress';$footer.Controls.Add($progress);$view.Progress=$progress
    $view.ResizeHandler={
        $body.Width=[math]::Max(400,$scroll.ClientSize.Width-24)
        foreach ($key in @('Notice','Instructions')) {$view[$key].MaximumSize=New-Object Drawing.Size ([math]::Max(250,$body.Width-32)),0}
        $view.Windows.Width=[math]::Max(220,[math]::Min(420,$body.Width-32));$view.Disk.Width=[math]::Max(220,[math]::Min(350,$body.Width-32))
        $body.PerformLayout()
    }.GetNewClosure()
    $scroll.Add_SizeChanged($view.ResizeHandler)
    & $view.ResizeHandler
    return $view
}
function Show-ScreenshotReview($Reports,$StageRelative,$Specifications) {
    . (Join-Path (Split-Path $PSScriptRoot -Parent) 'Scripts\ScreenshotCapture.ps1')
    Initialize-CaptureRuntime
    $working=[Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $view=New-ScreenshotReviewView ([math]::Min(1050,$working.Width-60)) ([math]::Min(820,$working.Height-60))
    $form=$view.Form;$targets=@(Get-ScreenshotTargets)
    $state=@{Manifest=New-ScreenshotManifest;Bitmap=$null;Category=$null;Mode=$null;Source=$null;DesktopConsent=$false;Job=$null;Deadline=$null;Busy=$false;BatteryWindow=$null;Queue=New-Object 'System.Collections.Generic.Queue[string]';WindowOptions=@();PendingCategory=$null;PendingMode=$null;Launched=@{}}
    foreach ($target in $targets) {$null=$view.Category.Items.Add($target.Label)};$view.Category.SelectedIndex=0
    $internal=@($Specifications.InternalDisks)
    foreach ($d in $internal) {$null=$view.Disk.Items.Add(('Internal disk {0}: {1}' -f $d.Number,$d.Model))};if ($internal.Count) {$view.Disk.SelectedIndex=0}
    $persist={
        Save-ScreenshotManifest $Reports $StageRelative $state.Manifest
        $view.Status.Rows.Clear()
        foreach ($entry in $state.Manifest.Entries) {
            $last=if ($entry.Events.Count) {$entry.Events[-1].Reason} else {$entry.Reason}
            $null=$view.Status.Rows.Add($entry.Category,$entry.ReviewState,$last)
        }
    }
    $restore={
        if (!$form.IsDisposed) {
            if (!$form.Visible) {$form.Show()}
            if ($form.WindowState -eq 'Minimized') {$form.WindowState='Normal'}
            $form.Activate()
        }
        $state.Busy=$false;$view.Progress.Text='Capture finished; review result/status'
    }
    $clear={if ($state.Bitmap) {$view.Picture.Image=$null;$state.Bitmap.Dispose();$state.Bitmap=$null}}
    $refresh={
        $target=$targets[$view.Category.SelectedIndex];$view.Instructions.Text=$target.Instructions
        $batteryHandle=if ($state.BatteryWindow -and !$state.BatteryWindow.IsDisposed) {$state.BatteryWindow.Handle} else {[IntPtr]::Zero}
        $state.WindowOptions=@(Get-UtilityWindows $target.Category $batteryHandle)
        $view.Windows.Items.Clear()
        foreach ($window in $state.WindowOptions) {$null=$view.Windows.Items.Add(('{0} (PID {1}, HWND {2})' -f $window.Title,$window.ProcessId,$window.Handle))}
        if ($state.WindowOptions.Count -eq 1) {$view.Windows.SelectedIndex=0}
        elseif ($state.Launched.ContainsKey($target.Category)) {
            for ($i=0;$i -lt $state.WindowOptions.Count;$i++) {if ($state.WindowOptions[$i].ProcessId -eq $state.Launched[$target.Category]) {$view.Windows.SelectedIndex=$i}}
        }
    }
    $fail={param($category,$reason)
        Add-ScreenshotResult $state.Manifest $category 'Failed' $reason
        & $persist
        $view.Progress.Text='Capture failed - see status. Interface remains available.'
    }
    $preview={param($bitmap)
        & $clear;$state.Bitmap=$bitmap;$state.Category=$state.PendingCategory;$state.Mode=$state.PendingMode
        $view.Picture.Image=$bitmap
        Set-ScreenshotReviewState $state.Manifest $state.Category 'PREVIEW READY' 'Inspect target, readability and privacy. No PNG saved until approval.'
        & $persist
    }
    $open={param($target)
        if ($target.Category -eq 'Battery') {
            $path=Resolve-ReportPath $Reports ($StageRelative+'\Battery Report.html')
            if (!(Test-Path -LiteralPath $path)) {throw 'Native battery HTML unavailable'}
            if ($state.BatteryWindow -and !$state.BatteryWindow.IsDisposed) {$state.BatteryWindow.Show();$state.BatteryWindow.Activate();return}
            $viewer=New-Object Windows.Forms.Form;$viewer.Text='Native Windows Battery Report - installed batteries';$viewer.Size=New-Object Drawing.Size 950,700
            $browser=New-Object Windows.Forms.WebBrowser;$browser.Dock='Fill';$browser.ScriptErrorsSuppressed=$true;$browser.AllowWebBrowserDrop=$false;$browser.IsWebBrowserContextMenuEnabled=$false
            $uri=New-Object Uri $path;$allowed=$uri.AbsoluteUri
            $browser.Add_Navigating(({param($sender,$e) if ($e.Url.AbsoluteUri -ne $allowed -and $e.Url.AbsoluteUri -ne 'about:blank') {$e.Cancel=$true}}).GetNewClosure())
            $viewer.Controls.Add($browser);$browser.Navigate($uri);$state.BatteryWindow=$viewer;$viewer.Show()
        } else {$launched=Open-ScreenshotUtility $target $Reports $StageRelative;if ($launched) {$state.Launched[$target.Category]=$launched.Id}}
        Set-ScreenshotReviewState $state.Manifest $target.Category 'UTILITY OPENED' 'Utility opened; no screenshot captured or approved'
        & $persist
    }
    $begin={param($mode)
        if ($state.Busy) {throw 'A capture is already running'}
        if ($state.Bitmap) {throw 'Approve or discard the current preview before another capture'}
        $target=$targets[$view.Category.SelectedIndex]
        if ($mode -eq 'Automatic' -and !$target.Automatic) {
            Add-ScreenshotResult $state.Manifest $target.Category 'Not Available' 'REQUIRES MANUAL CAPTURE: navigation is not reliable across Windows versions';& $persist;return
        }
        $state.PendingCategory=$target.Category;$state.PendingMode=$mode;$state.DesktopConsent=($mode -eq 'Manual' -and $view.Desktop.Checked)
        if ($state.DesktopConsent) {
            if ([Windows.Forms.MessageBox]::Show($form,'The ENTIRE PRIMARY DESKTOP, including notifications or unrelated windows, will be captured after 4 seconds. Close private content first. Continue?','Explicit desktop consent','YesNo') -ne 'Yes') {return}
            $state.Source='Primary desktop';$state.Busy=$true;$state.Deadline=(Get-Date).AddSeconds(4)
            # Minimize a modeless form, never Hide a modal ShowDialog form.
            $form.WindowState='Minimized';$view.Progress.Text='Desktop capture pending';return
        }
        $state.Source=if ($mode -eq 'Automatic') {'Verified utility window'} else {'Technician-selected utility window'}
        if ($view.Windows.SelectedIndex -lt 0) {& $refresh}
        $window=$null
        if ($view.Windows.SelectedIndex -ge 0) {$window=$state.WindowOptions[$view.Windows.SelectedIndex]}
        elseif ($mode -ne 'Automatic' -or $state.WindowOptions.Count -gt 1) {$window=Select-UtilityWindow $target.Category $state.WindowOptions}
        if ($window -and !(Test-UtilityWindowIdentity $target.Category $window)) {throw 'Selected window identity is incorrect'}
        $handle=if ($window) {[IntPtr]$window.Handle} else {[IntPtr]::Zero}
        $batteryHandle=if ($state.BatteryWindow) {$state.BatteryWindow.Handle} else {[IntPtr]::Zero}
        $expected=if ($target.Category -eq 'Battery') {(Get-Process -Id $PID).ProcessName} else {$target.Process}
        $state.Job=Start-WindowScreenshotJob $handle $target.Category $mode $expected 10 $batteryHandle
        $state.Deadline=(Get-Date).AddSeconds(25);$state.Busy=$true;$view.Progress.Text='Capturing asynchronously - interface remains responsive'
    }
    $guard={param([scriptblock]$action)
        try {& $action} catch {try {& $fail $targets[$view.Category.SelectedIndex].Category $_.Exception.Message} catch {$view.Progress.Text='Diagnostic write failed: '+$_.Exception.Message};& $restore}
    }
    $view.Category.Add_SelectedIndexChanged({& $guard {& $refresh}})
    $view.Refresh.Add_Click({& $guard {& $refresh}})
    $view.Open.Add_Click({& $guard {& $open $targets[$view.Category.SelectedIndex];& $refresh}})
    $view.Automatic.Add_Click({& $guard {& $begin 'Automatic'}})
    $view.Manual.Add_Click({& $guard {& $begin 'Manual'}})
    $view.Retake.Add_Click({& $guard {
        if ($state.Busy) {throw 'Wait for the capture to finish'}
        if ($state.Bitmap) {Add-ScreenshotResult $state.Manifest $state.Category 'Discarded' 'Unsaved preview discarded for retake';& $clear;& $persist}
        & $begin 'Manual'
    }})
    $view.Discard.Add_Click({& $guard {
        if ($state.Bitmap) {Add-ScreenshotResult $state.Manifest $state.Category 'Discarded' 'Technician discarded preview; no PNG saved';& $clear;& $persist}
    }})
    $view.Approve.Add_Click({& $guard {
        if (!$state.Bitmap) {throw 'No preview is ready'}
        $diskNumber=$null
        if ($state.Category -eq 'Storage') {if ($view.Disk.SelectedIndex -lt 0) {throw 'Select a confirmed internal disk'};$diskNumber=$internal[$view.Disk.SelectedIndex].Number}
        $message='Confirm correct utility/page, readable information and no unrelated personal content.'
        if ($state.Category -eq 'Storage') {$message+=' Confirm this image shows '+$view.Disk.SelectedItem+'.'}
        if ([Windows.Forms.MessageBox]::Show($form,$message,'Approve screenshot','YesNo') -ne 'Yes') {return}
        $entry=$state.Manifest.Entries | Where-Object {$_.Category -eq $state.Category}
        $capture=Save-ApprovedScreenshot $Reports $StageRelative $state.Category $state.Bitmap $state.Mode $true ($entry.Captures.Count+1) $state.Source $diskNumber $state.DesktopConsent
        Add-ScreenshotResult $state.Manifest $state.Category 'Saved' 'Technician previewed and approved' $capture
        & $persist;& $clear
    }})
    $view.Collect.Add_Click({& $guard {
        if ($state.Busy -or $state.Bitmap) {throw 'Finish current capture/preview first'}
        foreach ($target in $targets | Where-Object {$_.Automatic}) {$state.Queue.Enqueue($target.Category)}
        $view.Progress.Text='Automatic queue prepared; each image requires review'
    }})
    $timer=New-Object Windows.Forms.Timer;$timer.Interval=200
    $timer.Add_Tick({
        if ($state.Busy) {
            if ($state.Job -and $state.Job.State -in @('Running','NotStarted') -and (Get-Date) -lt $state.Deadline) {return}
            if (!$state.Job -and (Get-Date) -lt $state.Deadline) {return}
            try {
                $bitmap=Invoke-CaptureWithRestoration {
                    if ($state.Job) {
                        if ($state.Job.State -in @('Running','NotStarted')) {throw 'Capture timed out after 25 seconds. Manual fallback available.'}
                        Receive-WindowScreenshot $state.Job
                    } else {
                        $bounds=[Windows.Forms.Screen]::PrimaryScreen.Bounds;$image=New-Object Drawing.Bitmap $bounds.Width,$bounds.Height
                        $g=[Drawing.Graphics]::FromImage($image)
                        try {$g.CopyFromScreen($bounds.Location,[Drawing.Point]::Empty,$bounds.Size);$image} catch {$image.Dispose();throw} finally {$g.Dispose()}
                    }
                } $restore
                & $preview $bitmap
            } catch {try {& $fail $state.PendingCategory $_.Exception.Message} catch {$view.Progress.Text='Capture/diagnostic failure: '+$_.Exception.Message}}
            finally {
                if ($state.Job) {Stop-Job $state.Job -ErrorAction SilentlyContinue;Remove-Job $state.Job -Force -ErrorAction SilentlyContinue;$state.Job=$null}
                & $restore
            }
        } elseif (!$state.Bitmap -and $state.Queue.Count -gt 0) {
            & $guard {
                $next=$state.Queue.Dequeue();$index=0
                for ($i=0;$i -lt $targets.Count;$i++) {if ($targets[$i].Category -eq $next) {$index=$i}}
                $view.Category.SelectedIndex=$index
                & $open $targets[$index];& $refresh
                & $begin 'Automatic'
            }
        }
    })
    $view.Finish.Add_Click({$form.Close()})
    $form.Add_FormClosing({param($sender,$eventArgs)
        if ($state.Busy -or $state.Bitmap) {
            if ([Windows.Forms.MessageBox]::Show($form,'Cancel capture/discard unsaved preview and finish review?','Unfinished capture','YesNo') -ne 'Yes') {$eventArgs.Cancel=$true;return}
            if ($state.PendingCategory) {Add-ScreenshotResult $state.Manifest $state.PendingCategory 'Discarded' 'Capture or unsaved preview discarded on close'}
        }
    })
    try {
        & $persist
        $timer.Start()
        [Windows.Forms.Application]::Run($form)
        Save-ScreenshotManifest $Reports $StageRelative $state.Manifest -Final
        return $state.Manifest
    } finally {
        $timer.Stop();$timer.Dispose()
        if ($state.Job) {Stop-Job $state.Job -ErrorAction SilentlyContinue;Remove-Job $state.Job -Force -ErrorAction SilentlyContinue}
        & $clear;$form.Dispose();if ($state.BatteryWindow) {$state.BatteryWindow.Dispose()}
    }
}
