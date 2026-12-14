# Allowlisted read-only command evidence. Import performs no collection or UI work.
function Test-CommandCaptureProvenance($Capture) {
    $p=$Capture.WindowProvenance
    if ($Capture.Source -eq 'Verified command output window') {
        return ($Capture.Mode -eq 'Automatic' -and $p.CaptureMethod -eq 'PrintWindow: real collector projection' -and $p.PageVerified -and $p.CollectionGroup -in @('Cpu','Memory','Storage','Graphics','Windows','RemoteManagement') -and $p.TextFile -match '^Raw Data/Command-[A-Za-z]+-[a-f0-9]{8}\.txt$' -and $p.TextSHA256 -match '^[A-Fa-f0-9]{64}$' -and $p.Page -ge 1 -and $p.Page -le $p.PageCount -and $p.Command)
    }
    return ($Capture.Source -eq 'Actual command output in reviewed read-only output view' -and $Capture.Mode -eq 'Manual' -and $p.CaptureMethod -eq 'PrintWindow: actual read-only command output view' -and $p.TechnicianPageReviewed -and $p.ReviewedAt -and $p.TextFile -match '^Raw Data/Command-[A-Za-z]+-[a-f0-9]{8}\.txt$' -and $p.TextSHA256 -match '^[A-Fa-f0-9]{64}$' -and $p.Page -ge 1 -and $p.Page -le $p.PageCount -and $p.Privilege.Level -in @('Standard user','Administrator'))
}
function Get-InspectionPrivilege {
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    try {
        $principal=New-Object Security.Principal.WindowsPrincipal $identity
        [pscustomobject]@{Level=$(if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {'Administrator'} else {'Standard user'});UserContext='Current process token; never substituted or elevated';CollectedAt=(Get-Date).ToUniversalTime().ToString('o')}
    } finally {$identity.Dispose()}
}
function Get-RegistrationIndicators([string]$Text) {
    $result=[ordered]@{}
    foreach ($key in @('AzureAdJoined','EnterpriseJoined','DomainJoined','WorkplaceJoined','MdmUrl','MdmTouUrl','MdmComplianceUrl')) {
        $match=[regex]::Match($Text,'(?m)^\s*'+[regex]::Escape($key)+'\s*:\s*([^\r\n]*)')
        $result[$key]=if (!$match.Success) {'Not reported'} elseif ($key -like 'Mdm*') {if ($match.Groups[1].Value.Trim()) {'Present (does not prove enrollment)'} else {'Empty (does not prove unmanaged)'}} else {$match.Groups[1].Value.Trim()}
    }
    $result['Interpretation']='Local device indicators and current-token user state. Autopilot cloud registration NOT VERIFIED. MDM URLs do not establish active enrollment.'
    [pscustomobject]$result
}
function Get-CommandEvidenceData {
    param([ValidateSet('RemoteManagement','CPU','Memory','Storage','GPU','WindowsVersion','Activation','Battery')][string]$Category,$Record)
    $privilege=Get-InspectionPrivilege;$started=(Get-Date).ToUniversalTime().ToString('o')
    if ($Category -eq 'RemoteManagement') {
        # Fixed executable/arguments only. CMD AutoRun is disabled. No join/leave or remediation switches.
        $info=New-Object Diagnostics.ProcessStartInfo
        $info.FileName=Join-Path $env:WINDIR 'System32\cmd.exe';$info.Arguments='/d /s /c ""'+(Join-Path $env:WINDIR 'System32\dsregcmd.exe')+'" /status"'
        $info.UseShellExecute=$false;$info.CreateNoWindow=$false;$info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true
        # dsregcmd is a native executable; its redirected output uses the OEM code page, not CMD /u's built-in encoding.
        $encoding=[Text.Encoding]::GetEncoding([Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage)
        $info.StandardOutputEncoding=$encoding;$info.StandardErrorEncoding=$encoding
        $process=New-Object Diagnostics.Process;$process.StartInfo=$info
        try {
            $null=$process.Start();$stdout=$process.StandardOutput.ReadToEndAsync();$stderr=$process.StandardError.ReadToEndAsync()
            if (!$process.WaitForExit(45000)) {try {$process.Kill()} catch {};throw 'dsregcmd /status timed out after 45 seconds; no evidence retained'}
            $text=$stdout.GetAwaiter().GetResult();$errorText=$stderr.GetAwaiter().GetResult()
            if ($process.ExitCode -ne 0 -or [string]::IsNullOrWhiteSpace($text)) {throw ('dsregcmd /status failed; exit '+$process.ExitCode+'; '+$errorText)}
            $command='cmd.exe /d /c dsregcmd.exe /status';$indicators=Get-RegistrationIndicators $text
        } finally {$process.Dispose()}
    } else {
        if (!$Record) {throw 'Hardware command evidence requires an existing collected record; it never invents or recollects inventory'}
        $group=switch ($Category) {CPU {'Cpu'} Memory {'Memory'} Storage {'Storage'} GPU {'Graphics'} WindowsVersion {'Windows'} Activation {'Windows'} Battery {'Battery'}}
        $source=$Record.CollectionResults | Where-Object {$_.Name -eq $group} | Select-Object -Last 1
        if (!$Record.Raw.$group) {throw ('No collected '+$group+' observations available')}
        $query=switch ($Category) {CPU {'Get-CimInstance Win32_Processor'} Memory {'GetPhysicallyInstalledSystemMemory + Get-CimInstance Win32_PhysicalMemory / Win32_PhysicalMemoryArray'} Storage {'Get-Disk + Win32_DiskDrive + verified PnP ancestry; internal inventory only'} GPU {'Win32_VideoController + DXCore hardware-ID matching'} WindowsVersion {'Win32_OperatingSystem + CurrentVersion release registry'} Activation {'SoftwareLicensingProduct (Windows application ID; LicenseStatus)'} Battery {'powercfg /batteryreport HTML/XML capacity extraction'}}
        $command=$query+' [existing collector snapshot; not an independent recollection]'
        $data=switch ($Category) {
            CPU {$Record.Raw.Cpu.Processors}
            Memory {
                [pscustomobject]@{InstalledBytes=$Record.Raw.Memory.InstalledBytes;InstalledGiB=([double]$Record.Raw.Memory.InstalledBytes/1GB);UsableBytes=$Record.Raw.Memory.UsableBytes;ModuleCount=@($Record.Raw.Memory.Modules).Count;Explanation='Usable can be lower due to hardware reservations; memory type is decoded from SMBIOS, never speed'}
                foreach ($module in $Record.Raw.Memory.Modules) {[pscustomobject]@{ModuleCapacityBytes=$module.Capacity;ModuleCapacityGiB=([double]$module.Capacity/1GB);MemoryType=(Get-RamType $module.SMBIOSMemoryType);SMBIOSMemoryType=$module.SMBIOSMemoryType;ConfiguredSpeedMHz=$module.ConfiguredClockSpeed;FormFactorCode=$module.FormFactor;Upgradeability='Requires manufacturer verification'}}
            }
            Storage {@($Record.EffectiveSpecifications.InternalDisks | Where-Object {$_.Classification -eq 'Internal'})}
            GPU {$Record.EffectiveSpecifications.GPU;$Record.EffectiveSpecifications.GraphicsRoles}
            WindowsVersion {$Record.Raw.Windows.OS;$Record.Raw.Windows.ReleaseInfo}
            Activation {$Record.Raw.Windows.Activation}
            Battery {$Record.Batteries}
        }
        if ($null -eq $data -or @($data).Count -eq 0) {throw ('No supported '+$Category+' evidence in existing snapshot')}
        $text=($data | Format-List * | Out-String -Width 110).TrimEnd()
        $indicators=$null
        $started=if ($source.CompletedAt) {$source.CompletedAt} else {'Not recorded; historical snapshot'}
    }
    [pscustomobject]@{Category=$Category;Command=$command;Text=$text;Privilege=$privilege;CollectedAt=$started;PresentedAt=(Get-Date).ToUniversalTime().ToString('o');Indicators=$indicators;Source='Actual command output in reviewed read-only output view';Private=$true;Verification='REQUIRES VERIFICATION'}
}
function Split-CommandEvidencePages([string]$Text,[int]$Columns=88,[int]$Rows=26) {
    if ($Columns -lt 20 -or $Rows -lt 5) {throw 'Output view too small for readable evidence'}
    $lines=New-Object 'Collections.Generic.List[string]'
    foreach ($line in ($Text -split '\r?\n')) {
        $line=$line.Replace("`t",'    ')
        if (!$line.Length) {$lines.Add('');continue}
        for ($offset=0;$offset -lt $line.Length;$offset+=$Columns) {$lines.Add($line.Substring($offset,[math]::Min($Columns,$line.Length-$offset)))}
    }
    for ($offset=0;$offset -lt $lines.Count;$offset+=$Rows) {($lines.GetRange($offset,[math]::Min($Rows,$lines.Count-$offset)).ToArray() -join "`r`n")}
}
function Invoke-CommandEvidenceReview {
    param($Evidence,$Record,[string]$Reports,[string]$StageRelative)
    Initialize-CaptureRuntime
    if ($StageRelative -notmatch '^INCOMPLETE-[a-zA-Z0-9-]+$') {throw 'Command evidence must be staged in an incomplete inspection'}
    $target=Get-Phase12Targets | Where-Object {$_.Category -eq $Evidence.Category}
    if (!$target) {throw 'Unknown command evidence category'}
    if (!($Record.Screenshots.Entries | Where-Object {$_.Category -eq $Evidence.Category})) {throw 'Manifest category missing; create a new inspection manifest'}
    $form=New-Object Windows.Forms.Form;Set-InspectionTypography164 $form;$form.Text='PRIVATE LOCAL COMMAND OUTPUT - '+$Evidence.Category
    $area=[Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $form.Size=New-Object Drawing.Size ([math]::Min(1080,$area.Width)),([math]::Min(820,$area.Height));$form.StartPosition='CenterScreen'
    $header=New-Object Windows.Forms.TextBox;$header.Multiline=$true;$header.ReadOnly=$true;$header.Dock='Top';$header.Height=105
    $header.Text=$Evidence.Command+"`r`nCollected: "+$Evidence.CollectedAt+' | '+$Evidence.Privilege.Level+"`r`nActual output view; not a Task Manager screenshot. Private; final specification verification still required."
    $body=New-Object Windows.Forms.TextBox;$body.Multiline=$true;$body.ReadOnly=$true;$body.WordWrap=$false;$body.ScrollBars='None';$body.Dock='Fill';$body.Font=New-Object Drawing.Font 'Consolas',11
    $bar=New-Object Windows.Forms.FlowLayoutPanel;$bar.Dock='Bottom';$bar.Height=75
    $label=New-Object Windows.Forms.Label;$label.AutoSize=$true
    $capture=New-Object Windows.Forms.Button;$capture.AutoSize=$true;$capture.Text='Capture page for privacy review'
    $next=New-Object Windows.Forms.Button;$next.Text='Next page';$next.AutoSize=$true
    $close=New-Object Windows.Forms.Button;$close.Text='Finish / close';$close.AutoSize=$true
    $bar.Controls.AddRange(@($label,$capture,$next,$close));$form.Controls.Add($body);$form.Controls.Add($header);$form.Controls.Add($bar)
    $state=@{Index=0;Pages=@();Captures=@();Errors=@();Reviewed=@{};TextSaved=$false;TextFile=$null;TextHash=$null;Events=@();Busy=$false}
    $trace={param([string]$Action)
        $event=[pscustomobject]@{Action=$Action;Page=($state.Index+1);Time=(Get-Date).ToUniversalTime().ToString('o')}
        $state.Events+=@($event)
        $null=Write-ReportText $Reports ($StageRelative+'/Command Diagnostics/Event-'+[guid]::NewGuid().ToString('N')+'.json') ($event | ConvertTo-Json)
    }.GetNewClosure()
    $refresh={ $body.Text=$state.Pages[$state.Index];$label.Text='Page '+($state.Index+1)+' / '+$state.Pages.Count;$next.Enabled=($state.Index+1 -lt $state.Pages.Count) }.GetNewClosure()
    $form.Add_Shown(({
        $size=[Windows.Forms.TextRenderer]::MeasureText('M',$body.Font,[Drawing.Size]::Empty,[Windows.Forms.TextFormatFlags]::NoPadding)
        $columns=[math]::Max(20,[math]::Floor(($body.ClientSize.Width-14)/$size.Width));$rows=[math]::Max(5,[math]::Floor(($body.ClientSize.Height-14)/$size.Height))
        $state.Pages=@(Split-CommandEvidencePages $Evidence.Text $columns $rows);& $refresh
        & $trace 'Output view opened'
    }).GetNewClosure())
    # Lock size while paginating so a captured page cannot hide lines after a resize.
    $form.FormBorderStyle='FixedDialog';$form.MaximizeBox=$false
    $next.Add_Click(({if (!$state.Busy -and $state.Index+1 -lt $state.Pages.Count) {$state.Index++;& $refresh;& $trace 'Next page selected'}}).GetNewClosure())
    $close.Add_Click(({$form.Close()}).GetNewClosure())
    $capture.Add_Click(({
        $image=$null
        if ($state.Busy) {return}
        $state.Busy=$true;$capture.Enabled=$false;$next.Enabled=$false;$close.Enabled=$false
        try {
            & $trace 'Capture requested'
            $form.Refresh();[Windows.Forms.Application]::DoEvents()
            $image=[InspectionCapture]::Window($form.Handle)
            & $trace 'Window bitmap captured in memory; awaiting image review'
            if (!(Show-TargetRegionRetentionReview $image $Evidence.Category $false ('Command output page '+($state.Index+1)+'; full raw output is PRIVATE and will be retained only with your consent'))) {& $trace 'Image retention not approved';return}
            & $trace 'Image retention approved by technician'
            if (!$state.TextSaved) {
                $decision=[Windows.Forms.MessageBox]::Show($form,'Retain the COMPLETE original command output as PRIVATE UTF-8 evidence? It may include device, tenant, domain and user identifiers not visible on this page. No redaction will be applied to the original.','Full text privacy approval','YesNo','Warning')
                if ($decision -ne 'Yes') {& $trace 'Full text retention not approved';return}
                & $trace 'Full text retention approved by technician'
                $relative='Raw Data/Command-'+$Evidence.Category+'-'+[guid]::NewGuid().ToString('N').Substring(0,8)+'.txt'
                $null=Write-ReportText $Reports ($StageRelative+'/'+$relative) $Evidence.Text
                $textPath=Resolve-ReportPath $Reports ($StageRelative+'/'+$relative)
                $state.TextFile=$relative;$state.TextHash=(Get-ReportHash $textPath).Hash;$state.TextSaved=$true
            }
            $provenance=[pscustomobject]@{CaptureMethod='PrintWindow: actual read-only command output view';RegionFallbackConsent=$false;RegionContentReviewed=$true;TechnicianPageReviewed=$true;ReviewedAt=(Get-Date).ToUniversalTime().ToString('o');Command=$Evidence.Command;Privilege=$Evidence.Privilege;CollectedAt=$Evidence.CollectedAt;Page=($state.Index+1);PageCount=$state.Pages.Count;TextFile=$state.TextFile;TextSHA256=$state.TextHash;Privacy='Private raw output; explicit full-text retention consent; no public export';Source=$Evidence.Source}
            $context=New-EvidenceContext $Record
            $saved=Register-ProductionScreenshot $Record $Reports $StageRelative $target $image 'Manual' $context $provenance
            $saved.Source=$Evidence.Source;$saved | Add-Member Command $Evidence.Command -Force
            $state.Captures+=@($saved);$state.Reviewed[$state.Index]=$true
            & $trace 'PNG decoded, hashed and registered'
            $label.Text='Retained page '+($state.Index+1)+'; '+$state.Reviewed.Count+'/'+$state.Pages.Count+' pages reviewed'
            Save-ScreenshotManifest $Reports $StageRelative $Record.Screenshots
        } catch {$state.Errors+=@($_.Exception.Message);try {& $trace 'Capture or retention failed; see result errors'} catch {};[Windows.Forms.MessageBox]::Show($form,$_.Exception.Message,'Command evidence error','OK','Error') | Out-Null}
        finally {if ($image) {$image.Dispose()};$state.Busy=$false;$capture.Enabled=$true;$next.Enabled=($state.Index+1 -lt $state.Pages.Count);$close.Enabled=$true}
    }).GetNewClosure())
    $form.Add_FormClosing(({param($sender,$event)
        if ($state.Busy) {$event.Cancel=$true;return}
        if ($state.Reviewed.Count -lt $state.Pages.Count) {
            $message='Only '+$state.Reviewed.Count+' of '+$state.Pages.Count+' pages were retained. Next page does not save evidence. Close this incomplete review?'
            if ([Windows.Forms.MessageBox]::Show($form,$message,'Evidence review incomplete','YesNo','Warning') -ne 'Yes') {$event.Cancel=$true;return}
        }
        & $trace 'Output view closed'
    }).GetNewClosure())
    try {$null=$form.ShowDialog()} finally {$form.Dispose()}
    $complete=($state.Pages.Count -gt 0 -and $state.Reviewed.Count -eq $state.Pages.Count)
    $entry=$Record.Screenshots.Entries | Where-Object {$_.Category -eq $Evidence.Category}
    $entry.Reason=if ($complete) {'All output pages retained after technician privacy review; specifications still require verification'} else {'Incomplete page review: '+$state.Reviewed.Count+'/'+$state.Pages.Count+' pages retained. Full text retained: '+$state.TextSaved}
    if ($state.TextSaved) {
        $summary=[pscustomobject]@{Category=$Evidence.Category;Command=$Evidence.Command;CollectedAt=$Evidence.CollectedAt;PresentationPrivilege=$Evidence.Privilege;TextFile=$state.TextFile;TextSHA256=$state.TextHash;Indicators=$Evidence.Indicators;ReviewedPages=$state.Reviewed.Count;TotalPages=$state.Pages.Count;Complete=$complete;Verification='REQUIRES VERIFICATION';Privacy='PRIVATE LOCAL ONLY; not for public export'}
        if (!$Record.PSObject.Properties['CommandEvidence']) {$Record | Add-Member CommandEvidence @()}
        $Record.CommandEvidence+=@($summary)
        if ($Evidence.Category -eq 'RemoteManagement') {
            $Record.CollectionResults=@($Record.CollectionResults | Where-Object {$_.Name -ne 'RemoteManagement'})+@([pscustomobject]@{Name='RemoteManagement';Status='Complete';StartedAt=$Evidence.CollectedAt;CompletedAt=$Evidence.PresentedAt;Error='Device-local and current-token user indicators only; cloud Autopilot and actual MDM enrollment are not established'})
            foreach ($property in $Evidence.Indicators.PSObject.Properties) {
                $key='Registration'+$property.Name
                if (!($Record.ReviewFields | Where-Object {$_.Key -eq $key})) {$Record.ReviewFields+=@([pscustomobject]@{Category='RemoteManagement';Key=$key;Label=$property.Name;ReportedValue=[string]$property.Value;Value=[string]$property.Value;Status='REQUIRES VERIFICATION';Source=$Evidence.Command;VerificationNote=('Current token: '+$Evidence.Privilege.Level+'; '+$Evidence.CollectedAt+'; '+$entry.Reason)})}
            }
        }
    }
    Save-ScreenshotManifest $Reports $StageRelative $Record.Screenshots
    [pscustomobject]@{Category=$Evidence.Category;Complete=$complete;Pages=$state.Pages.Count;RetainedPages=$state.Reviewed.Count;Captures=$state.Captures;TextFile=$state.TextFile;TextSHA256=$state.TextHash;Errors=$state.Errors;Events=$state.Events;Privilege=$Evidence.Privilege;Indicators=$Evidence.Indicators}
}
