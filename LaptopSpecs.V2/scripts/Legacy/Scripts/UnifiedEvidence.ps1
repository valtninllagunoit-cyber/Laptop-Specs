# Real collector projections, never synthetic hardware. Original registration text stays outside checkpoints until consent.
function Get-SafeCommandProjection($Record,$Category) {
    switch ($Category) {
        CPU {$Record.Raw.Cpu.Processors | Select-Object Name,NumberOfCores,NumberOfLogicalProcessors,MaxClockSpeed}
        Memory {
            [pscustomobject]@{InstalledBytes=$Record.EffectiveSpecifications.InstalledRAMBytes;InstalledGiB=([double]$Record.EffectiveSpecifications.InstalledRAMBytes/1GB);ModuleCount=@($Record.Raw.Memory.Modules).Count;UsableBytes=$Record.EffectiveSpecifications.UsableRAMBytes;Note='Usable below installed is not automatically a defect. Upgradeability requires manufacturer verification.'}
            $Record.Raw.Memory.Modules | Select-Object Capacity,SMBIOSMemoryType,@{Name='MemoryType';Expression={Get-RamType $_.SMBIOSMemoryType}},ConfiguredClockSpeed
        }
        Storage {$Record.EffectiveSpecifications.InternalDisks | Select-Object Number,Model,CapacityGB,Interface,StorageType,Classification,WindowsSystemDisk}
        GPU {$Record.EffectiveSpecifications.GraphicsRoles | Where-Object {$_.Name -notmatch 'Virtual|Remote|Indirect|Mirror'} | Select-Object Name,Role,Method,Status}
        WindowsVersion {$Record.Raw.Windows.OS | Select-Object Caption,Version,BuildNumber,OSArchitecture;$Record.Raw.Windows.ReleaseInfo | Select-Object DisplayVersion,CurrentBuildNumber,UBR}
        Activation {$Record.Raw.Windows.Activation | Select-Object Name,LicenseStatus}
        RemoteManagement {
            if (!$Record.Raw.RemoteManagement.Indicators) {throw 'Registration query unavailable; no replacement values generated'}
            $Record.Raw.RemoteManagement.Indicators
            [pscustomobject]@{DeviceFlags='AzureAdJoined, EnterpriseJoined and DomainJoined are device-local results';UserFlag='WorkplaceJoined applies only to the token running dsregcmd';QueryPrivilege=$Record.Raw.RemoteManagement.Privilege.Level;UserContext='Elevated results are not substituted for normal-user workplace account state';AutopilotCloud='NOT VERIFIED'}
        }
        default {throw 'No safe automatic command projection for this category'}
    }
}
function Save-AutomaticCommandProjection($Record,$Category,$Reports,$StageRelative) {
    $data=@(Get-SafeCommandProjection $Record $Category)
    if (!$data.Count) {throw 'No collected observations available for automatic command evidence'}
    $text=($data | Format-List * | Out-String -Width 100).TrimEnd()
    if (!$text.Trim()) {throw 'Empty command projection; no screenshot generated'}
    $target=Get-Phase12Targets | Where-Object {$_.Category -eq $Category}
    if (!$target) {throw 'Unknown automatic command evidence category'}
    $group=switch ($Category) {CPU {'Cpu'} Memory {'Memory'} Storage {'Storage'} GPU {'Graphics'} RemoteManagement {'RemoteManagement'} default {'Windows'}}
    $query=switch ($Category) {CPU {'Get-CimInstance Win32_Processor'} Memory {'GetPhysicallyInstalledSystemMemory + Win32_PhysicalMemory'} Storage {'Get-Disk + Win32_DiskDrive + internal PnP classification'} GPU {'Win32_VideoController + DXCore matching'} RemoteManagement {'dsregcmd.exe /status (selected output indicators)'} WindowsVersion {'Win32_OperatingSystem + CurrentVersion release registry'} Activation {'SoftwareLicensingProduct LicenseStatus (Windows application ID)'}}
    $collection=$Record.CollectionResults | Where-Object {$_.Name -eq $group} | Select-Object -Last 1
    $collected=if ($collection.CompletedAt) {$collection.CompletedAt} else {'Collection time not recorded'}
    $relative='Raw Data/Command-'+$Category+'-'+[guid]::NewGuid().ToString('N').Substring(0,8)+'.txt'
    $null=Write-ReportText $Reports ($StageRelative+'/'+$relative) $text
    $textHash=(Get-ReportHash (Resolve-ReportPath $Reports ($StageRelative+'/'+$relative))).Hash
    Initialize-CaptureRuntime
    $form=New-Object Windows.Forms.Form;Set-InspectionTypography164 $form;$form.Text='REAL COMMAND EVIDENCE - '+$Category
    $area=[Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $form.Size=New-Object Drawing.Size ([math]::Min(1050,$area.Width)),([math]::Min(780,$area.Height));$form.StartPosition='CenterScreen';$form.FormBorderStyle='FixedDialog';$form.MaximizeBox=$false
    $header=New-Object Windows.Forms.TextBox;$header.Dock='Top';$header.Height=115;$header.Multiline=$true;$header.ReadOnly=$true
    $header.Text=$query+"`r`nActual collected output projection; not a Task Manager screenshot. UTC: "+$collected+"`r`nPrivilege: "+$Record.ApplicationPrivilege.Level+". Final technician review required. Sensitive original registration text is excluded."
    $body=New-Object Windows.Forms.TextBox;$body.Dock='Fill';$body.Multiline=$true;$body.ReadOnly=$true;$body.WordWrap=$false;$body.Font=New-Object Drawing.Font 'Consolas',11
    $form.Controls.Add($body);$form.Controls.Add($header)
    $captures=@()
    try {
        $form.Show();$form.Refresh();[Windows.Forms.Application]::DoEvents()
        $unit=[Windows.Forms.TextRenderer]::MeasureText('M',$body.Font,[Drawing.Size]::Empty,[Windows.Forms.TextFormatFlags]::NoPadding)
        $columns=[int][math]::Floor(($body.ClientSize.Width-16)/$unit.Width);$rows=[int][math]::Floor(($body.ClientSize.Height-16)/$unit.Height)
        $pages=@(Split-CommandEvidencePages $text $columns $rows)
        if ($pages.Count -gt 20) {throw 'Command projection exceeds safe automatic page limit; full projection text preserved'}
        for ($index=0;$index -lt $pages.Count;$index++) {
            $body.Text=$pages[$index];$form.Text='REAL COMMAND EVIDENCE - '+$Category+' - '+($index+1)+'/'+$pages.Count
            $form.Refresh();[Windows.Forms.Application]::DoEvents()
            [uint32]$owner=0;$null=[InspectionCapture]::GetWindowThreadProcessId($form.Handle,[ref]$owner)
            if ($owner -ne $PID) {throw 'Command evidence window process identity changed'}
            $image=[InspectionCapture]::Window($form.Handle)
            try {
                $p=[pscustomobject]@{Source='Verified command output window';CaptureMethod='PrintWindow: real collector projection';PageVerified=$true;TechnicianPageReviewed=$false;RegionFallbackConsent=$false;RegionContentReviewed=$false;Command=$query;CollectionGroup=$group;CollectedAt=$collected;Privilege=$Record.ApplicationPrivilege;Page=($index+1);PageCount=$pages.Count;TextFile=$relative;TextSHA256=$textHash;Privacy='Allowlisted fields only; sensitive raw registration output not included';ProcessId=$PID;Category=$Category}
                $capture=Register-ProductionScreenshot $Record $Reports $StageRelative $target $image Automatic (New-EvidenceContext $Record) $p
                $capture | Add-Member Command $query -Force
                $captures+=@($capture)
            } finally {$image.Dispose()}
        }
        Save-ScreenshotManifest $Reports $StageRelative $Record.Screenshots
        return $captures
    } finally {$form.Close();$form.Dispose()}
}
function Add-RegistrationReviewFields($Record) {
    $registration=$Record.Raw.RemoteManagement
    if (!$registration.Indicators) {return}
    foreach ($property in $registration.Indicators.PSObject.Properties) {
        $key='Registration'+$property.Name
        if ($Record.ReviewFields | Where-Object {$_.Key -eq $key}) {continue}
        $label=if ($property.Name -eq 'WorkplaceJoined') {'WorkplaceJoined (query account only)'} else {$property.Name}
        $Record.ReviewFields+=@([pscustomobject]@{Category='RemoteManagement';Key=$key;Label=$label;ReportedValue=[string]$property.Value;Value=[string]$property.Value;Status='REQUIRES VERIFICATION';Source='dsregcmd.exe /status';VerificationNote=('Query token: '+$registration.Privilege.Level+'. WorkplaceJoined describes this user context only; not device enrollment or Autopilot certification.')})
    }
    if (!($Record.ReviewFields | Where-Object {$_.Key -eq 'RegistrationNormalUserState'})) {
        $normal=if ($registration.Privilege.Level -eq 'Administrator') {'NOT QUERIED independently: elevated results do not establish normal-user workplace state'} else {'Current standard-user context: '+$registration.Indicators.WorkplaceJoined}
        $Record.ReviewFields+=@([pscustomobject]@{Category='RemoteManagement';Key='RegistrationNormalUserState';Label='Normal-user workplace context';ReportedValue=$normal;Value=$normal;Status='REQUIRES VERIFICATION';Source='Actual dsregcmd query token';VerificationNote='No impersonation or silent substitution of account contexts'})
    }
}
function Invoke-RegistrationEvidence {
    $job=$null
    try {
        $job=Start-Job -ArgumentList $PSScriptRoot -ScriptBlock {param($Scripts) $ErrorActionPreference='Stop';. (Join-Path $Scripts 'Core.ps1');Get-CommandEvidenceData RemoteManagement}
        if (!(Wait-Job $job -Timeout 55)) {throw 'Registration collection exceeded 55-second deadline'}
        if ($job.State -ne 'Completed') {throw 'Registration collector failed; inspect collection warnings'}
        Receive-Job $job -ErrorAction Stop
    } finally {if ($job) {Stop-Job $job -ErrorAction SilentlyContinue;Remove-Job $job -Force -ErrorAction SilentlyContinue}}
}
