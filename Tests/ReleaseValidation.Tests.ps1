param([string]$ResultDirectory)

Describe 'Portable Laptop Specs release validation' {
    BeforeAll {
        $runtime=(Get-Process -Id $PID).Path
        $project=Split-Path $PSScriptRoot -Parent
        Import-Module (Join-Path $project 'Portable\LAPTOP SPEC\Scripts\InspectionRuntime.psm1') -Global -DisableNameChecking
    }

    It '<Label>' -ForEach @(
        @{Label='Hardware independence, Windows build and retry cancellation';Suite='Reliability23';Options=@()}
        @{Label='Utility ownership, per-device proof and console matching';Suite='TaskManagerEngine';Options=@()}
        @{Label='Assisted GPU evidence and rejection of wrong identity';Suite='AssistedGpu21';Options=@()}
        @{Label='Missing evidence, privacy, cancellation and verified background save';Suite='Consolidated18';Options=@('-BackgroundSave')}
        @{Label='Technician corrections and unresolved-status workflow';Suite='Review18';Options=@()}
        @{Label='Screenshot recovery and retained evidence';Suite='CaptureRecovery15';Options=@()}
    ) {
        $fixture=Join-Path $PSScriptRoot ('Invoke-'+$Suite+'Tests.ps1')
        $receipt=Join-Path $ResultDirectory ($Suite+'.json')
        $output=& $runtime -NoProfile -STA -ExecutionPolicy Bypass -File $fixture -ResultPath $receipt @Options 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($output -join [Environment]::NewLine)
        $result=Get-Content -LiteralPath $receipt -Raw|ConvertFrom-Json
        $result.Status | Should -Be 'PASS'
        $result.Passed | Should -BeGreaterThan 0
    }

    It 'Keeps a USB display adapter out of physical GPU evidence targets' {
        $record=[pscustomobject]@{
            Raw=@{Graphics=@{Adapters=@(
                @{Name='Fixture integrated GPU';PNPDeviceID='PCI\VEN_1234&DEV_1000'}
                @{Name='Fixture discrete GPU';PNPDeviceID='PCI\VEN_1234&DEV_2000'}
                @{Name='DisplayLink USB Device';PNPDeviceID='USB\VID_1234&PID_1000'}
            )}}
            EffectiveSpecifications=@{InternalDisks=@()}
        }
        Initialize-DeviceEvidence15 $record
        @($record.DeviceEvidence).Count | Should -Be 2
        @($record.DeviceEvidence.Name) | Should -Not -Contain 'DisplayLink USB Device'
        @($record.DeviceEvidence.DeviceId | Select-Object -Unique).Count | Should -Be 2
    }

    It 'Distinguishes authenticated console declines from invalid frame identity' {
        $frame=@{State='ERROR';Nonce='fixture';ProcessId=123;Code='CONFIRMATION_DECLINED'}
        {Assert-RegistrationConsoleFrame16 $frame 'other' 123} | Should -Throw '*identity mismatch*'
        {Assert-RegistrationConsoleFrame16 $frame 'fixture' 124} | Should -Throw '*identity mismatch*'
        {Assert-RegistrationConsoleFrame16 $frame 'fixture' 123} | Should -Throw '*declined*'
        $frame.Code='COMMAND_DECLINED'
        {Assert-RegistrationConsoleFrame16 $frame 'fixture' 123} | Should -Throw '*cancelled*'
        $frame.State='READY'
        {Assert-RegistrationConsoleFrame16 $frame 'fixture' 123} | Should -Not -Throw
    }

    It 'Rejects a truncated console frame without interpreting partial output' {
        $stream=[IO.MemoryStream]::new()
        try{
            $prefix=[BitConverter]::GetBytes(25)
            $stream.Write($prefix,0,$prefix.Length)
            $stream.WriteByte(123)
            $stream.Position=0
            {Read-EvidencePipeFrame15 $stream 1000} | Should -Throw '*closed before frame completion*'
        }finally{$stream.Dispose()}
    }

    It 'Shows a listing overview without asserting functional condition or inserting unescaped values' {
        $record=[pscustomobject]@{EffectiveSpecifications=@{Manufacturer='Fixture';Model='Model';Processor='<fixture>';RAM='8 GB'}}
        $html=ConvertTo-InspectionHtml13 $record
        $html | Should -Match 'Resale overview'
        $html | Should -Match '&lt;fixture&gt;'
        $html | Should -Match 'Functional condition is not established'
    }

    It 'Exports only allowlisted diagnostic data after private values are present' {
        $record=[pscustomobject]@{
            InspectionId='94e73d6924b6'
            Raw=@{Registration='PRIVATE-MARKER'}
            RetryEvents=@(@{State='Queued';Detail='PRIVATE-MARKER'})
            CaptureAttempts=@(@{Category='RemoteManagement';StartedAt='2026-11-06T00:00:00Z';DurationSeconds=3;Status='FAIL';FailureCategory='PRIVATE-MARKER';Reason='PRIVATE-MARKER'})
        }
        $json=Get-SanitizedDiagnosticJson16 $record 'v1.6.2-rc (build 1234abcd)'
        $json | Should -Not -Match 'PRIVATE-MARKER'
        $data=$json|ConvertFrom-Json
        $data.QueuedRetries | Should -Be 1
        $data.CaptureAttempts[0].Category | Should -Be 'RemoteManagement'
        $data.CaptureAttempts[0].DurationSeconds | Should -Be 3
    }

    It 'Keeps a completed disk provider when another storage provider times out' {
        $queries=[ordered]@{
            PhysicalDisks={Start-Sleep -Seconds 30; 'late result'}
            WmiDisks={[pscustomobject]@{Index=0;Model='Synthetic fixed disk';Size=256000000000;InterfaceType='SCSI';PNPDeviceID='PCI\TEST'}}
        }
        $result=Invoke-StorageCollection @{} 12 $queries
        $result.Status | Should -Be 'Partial'
        ($result.ProviderDiagnostics | Where-Object Provider -eq 'PhysicalDisks').Status | Should -Be 'Timeout'
        $disks=@(Get-StorageInventory $result.Data)
        $disks[0].CapacityBytes | Should -Be 256000000000
        $disks[0].Classification | Should -Be 'Requires Verification'
    }

    It 'Classifies removable, USB and virtual disks separately from proven internal storage' {
        $data=@{Disks=@(
            @{Number=1;BusType='USB'}
            @{Number=2;BusType='SD'}
            @{Number=3;BusType='File Backed Virtual'}
        )}
        $disks=@(Get-StorageInventory $data)
        $disks.DeviceKind | Should -Contain 'External USB'
        $disks.DeviceKind | Should -Contain 'Removable media'
        $disks.DeviceKind | Should -Contain 'Virtual'
        $disks.Classification | Should -Not -Contain 'Internal'
    }

    It 'Stops waiting for a blocked capture worker at the deadline' {
        $job=Start-Job {Start-Sleep -Seconds 30}
        try {
            $clock=[Diagnostics.Stopwatch]::StartNew()
            $attempt=[pscustomobject]@{Category='GPU';Stage='Worker startup'}
            {Wait-ProductionCaptureWorker16 $job $attempt $clock 1} | Should -Throw '*bounded deadline*'
            $clock.Elapsed.TotalSeconds | Should -BeLessThan 15
        } finally {Remove-Job $job -Force}
    }

    It 'Maintains independent approval states across both click orders and repeated changes' {
        Add-Type -AssemblyName System.Windows.Forms
        $record=[pscustomobject]@{SchemaVersion=6;InspectionId='fixture-checkbox';Screenshots=@{Entries=@()};ReviewFields=@()}
        $view=@{Consent=[Windows.Forms.CheckBox]::new();UnresolvedAck=[Windows.Forms.CheckBox]::new()}
        try {
            $transitions=[Collections.Generic.List[string]]::new()
            Connect-DashboardApprovals16 $view $record ({$transitions.Add(('{0}/{1}' -f $view.Consent.Checked,$view.UnresolvedAck.Checked))}.GetNewClosure())
            $view.Consent.Checked=$true
            $view.UnresolvedAck.Checked=$true
            $transitions[-1] | Should -Be 'True/True'
            $view.Consent.Checked=$false
            $view.UnresolvedAck.Checked | Should -BeTrue
            $view.Consent.Checked=$true
            $view.UnresolvedAck.Checked=$false
            $view.Consent.Checked | Should -BeTrue
            $view.UnresolvedAck.Checked=$true
            $transitions[-1] | Should -Be 'True/True'
            $record.UnresolvedAcknowledgment.Accepted | Should -BeTrue
        } finally {
            $view.Consent.Dispose()
            $view.UnresolvedAck.Dispose()
        }
    }

    It 'Toggles retention across the selection cell and with Space at simulated scales' {
        Add-Type -AssemblyName System.Windows.Forms,System.Drawing
        $flags=[Reflection.BindingFlags]'Instance, NonPublic'
        $click=[Windows.Forms.DataGridView].GetMethod('OnCellClick',$flags)
        $key=[Windows.Forms.DataGridView].GetMethod('OnKeyDown',$flags)
        foreach ($scale in 1,1.25,1.5,2,3) {
            $grid=New-RetentionSelectionGrid16
            try {
                $grid.Width=900
                $null=$grid.Rows.Add($false,'Fixture','Hardware','','Synthetic source')
                $grid.Scale([Drawing.SizeF]::new($scale,$scale))
                $grid.Rows[0].Height | Should -BeGreaterOrEqual 32
                $grid.Columns['Keep'].Width | Should -BeGreaterOrEqual 32
                $grid.CurrentCell=$grid.Rows[0].Cells[0]
                $null=$click.Invoke($grid,@([Windows.Forms.DataGridViewCellEventArgs]::new(0,0)))
                $grid.CurrentCell.Value | Should -BeTrue
                $null=$key.Invoke($grid,@([Windows.Forms.KeyEventArgs]::new([Windows.Forms.Keys]::Space)))
                $grid.CurrentCell.Value | Should -BeFalse
            } finally {$grid.Dispose()}
        }
    }
}
