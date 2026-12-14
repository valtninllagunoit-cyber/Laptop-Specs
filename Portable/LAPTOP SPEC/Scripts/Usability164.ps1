function Initialize-InspectionUi164 {
    Add-Type -AssemblyName System.Windows.Forms,System.Drawing
    if (!('InspectionRetentionCell164' -as [type])) {
        $references=@([Windows.Forms.DataGridView].Assembly.Location,[Drawing.Graphics].Assembly.Location)
        if($PSVersionTable.PSVersion.Major -ge 6) {
            $references+=@([Drawing.Rectangle].Assembly.Location,[System.ComponentModel.Component].Assembly.Location)
            $references+=@(Join-Path $PSHOME 'System.Runtime.dll')
        }
        Add-Type -Path (Join-Path $PSScriptRoot 'InspectionUi164.cs') -ReferencedAssemblies ($references | Select-Object -Unique) -ErrorAction Stop
    }
}

function Set-InspectionTypography164($Control) {
    $Control.Font=New-Object Drawing.Font 'Segoe UI',11,([Drawing.FontStyle]::Regular),([Drawing.GraphicsUnit]::Point)
    if($Control -is [Windows.Forms.Form] -and !$Control.PSObject.Properties['DpiHandler164']) {
        $Control | Add-Member DpiHandler164 $true
        $form=$Control
        $form.Add_Shown(({Initialize-InspectionFormDpi164 $form}).GetNewClosure())
    }
}

function Initialize-InspectionFormDpi164($Form) {
    Initialize-InspectionUi164
    $dpi=[InspectionDesktop164]::EffectiveDpi($Form)
    $managed=[math]::Max(96,$Form.DeviceDpi)
    $ratio=$dpi/$managed
    # PowerShell's Framework host may retain the legacy managed 96-DPI value
    # even after native per-monitor opt-in. Compensate once without changing
    # the host executable configuration or multiplying the point-size font.
    if(!$Form.PSObject.Properties['InitialDpiLayout164']) {
        $Form | Add-Member InitialDpiLayout164 ([pscustomobject]@{NativeDpi=$dpi;ManagedDpi=$managed;LayoutCompensation=$ratio})
        if([math]::Abs($ratio-1) -gt 0.01) {
            $Form.SuspendLayout()
            try {
                $Form.Scale((New-Object Drawing.SizeF $ratio,$ratio))
                $area=[Windows.Forms.Screen]::FromControl($Form).WorkingArea
                $Form.MinimumSize=New-Object Drawing.Size ([math]::Min($Form.MinimumSize.Width,$area.Width)),([math]::Min($Form.MinimumSize.Height,$area.Height))
                $Form.Size=New-Object Drawing.Size ([math]::Min($Form.Width,$area.Width)),([math]::Min($Form.Height,$area.Height))
                $Form.Left=[math]::Max($area.Left,[math]::Min($Form.Left,$area.Right-$Form.Width))
                $Form.Top=[math]::Max($area.Top,[math]::Min($Form.Top,$area.Bottom-$Form.Height))
            } finally {$Form.ResumeLayout($true)}
        }
    }
}

function Set-RetentionMetrics164($Grid) {
    $scale=[InspectionDesktop164]::EffectiveDpi($Grid)/96.0
    $minimum=[int][math]::Round(48*$scale)
    $Grid.RowTemplate.MinimumHeight=$minimum
    foreach($row in $Grid.Rows){$row.MinimumHeight=$minimum}
    $Grid.Columns['Keep'].Width=[int][math]::Round(96*$scale)
    $Grid.DefaultCellStyle.Padding=New-Object Windows.Forms.Padding ([int](4*$scale)),([int](6*$scale)),([int](4*$scale)),([int](6*$scale))
    $Grid.ColumnHeadersDefaultCellStyle.Padding=New-Object Windows.Forms.Padding ([int](4*$scale)),([int](8*$scale)),([int](4*$scale)),([int](8*$scale))
    $Grid.Invalidate()
}

function Get-RetentionSourceLabel164($Provenance) {
    $kind=if($Provenance.NativeContentVerified){'Native Windows report'}
        elseif($Provenance.Source -eq 'Verified PowerShell console' -and $Provenance.ConsoleVerified){'Genuine Windows console'}
        elseif($Provenance.CaptureMethod -like '*collector projection*' -or $Provenance.Source -in @('Verified command output window','Actual command output in reviewed read-only output view')){'Supplemental command projection'}
        elseif($Provenance.Source -eq 'Verified utility window'){'Genuine Windows utility'}
        else{'Evidence source requires review'}
    $kind+' | '+$Provenance.CaptureMethod
}

function Reset-DashboardApprovals164($View,$Record,[bool]$SpecificationsChanged,[bool]$EvidenceChanged,[bool]$IssuesChanged) {
    if ($SpecificationsChanged -and $View.SpecsReviewed) {$View.SpecsReviewed.Checked=$false}
    if ($EvidenceChanged) {
        $Record | Add-Member RetentionPlanReviewed $false -Force
        if ($View.ImagesReviewed) {$View.ImagesReviewed.Checked=$false}
    }
    if ($IssuesChanged -and $View.UnresolvedAck) {$View.UnresolvedAck.Checked=$false}
    if ($SpecificationsChanged -or $EvidenceChanged -or $IssuesChanged) {$View.Consent.Checked=$false}
}
