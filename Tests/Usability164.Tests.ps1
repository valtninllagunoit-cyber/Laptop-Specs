param([string]$ResultDirectory)

Describe 'v1.6.4 typography, review and provider reliability' {
    BeforeAll {
        $project=Split-Path $PSScriptRoot -Parent
        Import-Module (Join-Path $project 'Portable\LAPTOP SPEC\Scripts\InspectionRuntime.psm1') -Global -DisableNameChecking
        Initialize-InspectionUi164
    }

    It 'Paints a custom accessible checkbox and toggles once per mouse or Space event at <Scale> percent' -ForEach @(
        @{Scale=100},@{Scale=125},@{Scale=150},@{Scale=175},@{Scale=200},@{Scale=250},@{Scale=300}
    ) {
        $grid=New-RetentionSelectionGrid16
        $form=New-Object Windows.Forms.Form
        $form.Text='v1.6.4 disposable retention interaction test'
        $form.ShowInTaskbar=$false
        Set-InspectionTypography164 $form
        $form.Controls.Add($grid)
        $form.ClientSize=New-Object Drawing.Size 1100,500
        $bitmap=$null
        try {
            $null=$grid.Rows.Add($false,'GPU 0 - Fixture integrated graphics','Hardware','Review the original image before retention','Genuine Task Manager utility')
            $form.Scale((New-Object Drawing.SizeF ($Scale/100),($Scale/100)))
            $form.Show()
            [Windows.Forms.Application]::DoEvents()
            $form.PerformLayout()
            $grid.CurrentCell=$grid.Rows[0].Cells['Keep']
            $grid.Font.SizeInPoints | Should -BeGreaterOrEqual 11
            $grid.Columns['Keep'].CellTemplate.GetType().Name | Should -Be 'InspectionRetentionCell164'
            [InspectionRetentionCell164]::IndicatorPixels([int](96*$Scale/100)) | Should -Be ([int][math]::Round(24*$Scale/100))
            $grid.Rows[0].Height | Should -BeGreaterOrEqual 48
            $grid.Columns['Keep'].Width | Should -BeGreaterOrEqual 80
            $flags=[Reflection.BindingFlags]'Instance,NonPublic'
            $click=[Windows.Forms.DataGridView].GetMethod('OnCellClick',$flags)
            $key=[Windows.Forms.DataGridView].GetMethod('OnKeyDown',$flags)
            $clickEvent=[Windows.Forms.DataGridViewCellEventArgs]::new(0,0)
            $null=$click.Invoke($grid,@($clickEvent))
            $grid.CurrentCell.Value | Should -BeTrue
            $event=[Windows.Forms.KeyEventArgs]::new([Windows.Forms.Keys]::Space)
            $null=$key.Invoke($grid,@($event))
            $grid.CurrentCell.Value | Should -BeFalse
            $event.SuppressKeyPress | Should -BeTrue
            $event.Handled | Should -BeTrue
            $grid.CurrentCell.Value=$true
            $bitmap=New-Object Drawing.Bitmap $form.Width,$form.Height
            $form.DrawToBitmap($bitmap,(New-Object Drawing.Rectangle 0,0,$form.Width,$form.Height))
            if($Scale -in @(100,300) -and $ResultDirectory) {
                $bitmap.Save((Join-Path $ResultDirectory ('Retention-'+$Scale+'.png')),[Drawing.Imaging.ImageFormat]::Png)
            }
            $grid.ColumnHeadersHeight | Should -BeGreaterThan 30
        } finally {if($bitmap){$bitmap.Dispose()};$form.Dispose()}
    }

    It 'Preserves a streamed disk after its provider hangs and records a peer failure independently' {
        $queries=[ordered]@{
            WmiDisks={ [pscustomobject]@{Index=7;Model='Fixture NVMe';Size=1024000000000;InterfaceType='SCSI'};Start-Sleep -Seconds 30 }
            Disks={throw 'Synthetic unavailable provider'}
        }
        $result=Invoke-StorageCollection @{} 8 $queries
        $result.Status | Should -Be 'Partial'
        @($result.Data.WmiDisks).Count | Should -Be 1
        ($result.ProviderDiagnostics | Where-Object Provider -eq WmiDisks).Status | Should -Be 'Timeout'
        ($result.ProviderDiagnostics | Where-Object Provider -eq Disks).Status | Should -Be 'Failed'
        ($result.ProviderDiagnostics | Where-Object Provider -eq WmiDisks).ObservationCount | Should -Be 1
        $disk=@(Get-StorageInventory $result.Data)[0]
        $disk.Number | Should -Be 7
        $disk.CapacityBytes | Should -Be 1024000000000
        $disk.Classification | Should -Be 'Requires Verification'
    }

    It 'Enriches missing fields, preserves raw input and excludes multiple USB disks independently of disk numbering' {
        $data=@{WindowsDrive='C:';InspectionMedia=@{IsInspectionMedia=$true;DiskNumber=0};Disks=@(
            @{Number=0;BusType='USB';FriendlyName='Inspection media'}
            @{Number=3;BusType='USB';FriendlyName='Other USB'}
            @{Number=7;BusType='NVMe';FriendlyName='';Size=0;SerialNumber='fixture'}
        );WmiDisks=@(@{Index=7;Model='Fixture NVMe';Size=1024000000000;PNPDeviceID='SCSI\FIXTURE';MediaType='Fixed hard disk media'})
        PhysicalDisks=@(@{SerialNumber='fixture';MediaType='SSD'})
        Partitions=@(@{DiskNumber=7;DriveLetter='C'})
        PnpConnections=@(@{DiskNumber=7;Status='Complete';Ancestors='SCSI\FIXTURE > PCI\FIXTURE > HTREE\ROOT\0'})}
        $items=@(Get-StorageInventory $data)
        @($items | Where-Object Classification -eq Internal).Count | Should -Be 1
        @($items | Where-Object Classification -eq External).Count | Should -Be 2
        $disk=$items | Where-Object Classification -eq Internal
        $disk.Number | Should -Be 7
        $disk.Model | Should -Be 'Fixture NVMe'
        $disk.StorageType | Should -Be 'SSD'
        $disk.WindowsSystemDisk | Should -BeTrue
        $data.Disks[2].Size | Should -Be 0
    }

    It 'Resets only approvals affected by material changes' {
        $record=[pscustomobject]@{RetentionPlanReviewed=$true}
        $view=@{}
        foreach($name in 'Consent','SpecsReviewed','ImagesReviewed','UnresolvedAck') {$view[$name]=New-Object Windows.Forms.CheckBox;$view[$name].Checked=$true}
        try {
            Reset-DashboardApprovals164 $view $record $false $false $false
            $view.Consent.Checked | Should -BeTrue
            Reset-DashboardApprovals164 $view $record $false $false $true
            $view.Consent.Checked | Should -BeFalse
            $view.UnresolvedAck.Checked | Should -BeFalse
            $view.SpecsReviewed.Checked | Should -BeTrue
            $view.ImagesReviewed.Checked | Should -BeTrue
            $record.RetentionPlanReviewed | Should -BeTrue
            Reset-DashboardApprovals164 $view $record $false $true $false
            $view.ImagesReviewed.Checked | Should -BeFalse
            $view.SpecsReviewed.Checked | Should -BeTrue
            $record.RetentionPlanReviewed | Should -BeFalse
        } finally {foreach($box in $view.Values){$box.Dispose()}}
    }

    It 'Collapses equivalent Terminal text providers but rejects split panes and conflicting output' {
        $pane=@{Visible=$true;Left=10;Top=10;Width=800;Height=600;Text='Inspection fixture PS> dsregcmd /status End fixture'}
        (Select-RegistrationViewport164 @($pane,$pane) 'Inspection fixture').Text | Should -Be $pane.Text
        $other=$pane.Clone();$other.Left=820
        (Select-RegistrationViewport164 @($pane,$other) 'Inspection fixture') | Should -BeNullOrEmpty
        $other=$pane.Clone();$other.Text='Different session'
        (Select-RegistrationViewport164 @($pane,$other) 'Inspection fixture') | Should -BeNullOrEmpty
        (Select-RegistrationViewport164 @($pane) 'Different nonce') | Should -BeNullOrEmpty
    }

    It 'Labels native reports, utility images and supplemental output explicitly' {
        (Get-RetentionSourceLabel164 @{NativeContentVerified=$true;CaptureMethod='PrintWindow'}) | Should -BeLike 'Native Windows report*'
        (Get-RetentionSourceLabel164 @{Source='Verified utility window';CaptureMethod='PrintWindow(2)'}) | Should -BeLike 'Genuine Windows utility*'
        (Get-RetentionSourceLabel164 @{CaptureMethod='PrintWindow: real collector projection'}) | Should -BeLike 'Supplemental command projection*'
        (Get-RetentionSourceLabel164 @{Source='Verified PowerShell console';ConsoleVerified=$false}) | Should -BeLike 'Evidence source requires review*'
    }
}
