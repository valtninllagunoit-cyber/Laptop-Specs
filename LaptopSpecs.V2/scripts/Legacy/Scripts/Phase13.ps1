# Phase 1.3 pure presentation and transactional report helpers. Import performs no queries.
function Format-ReadableValue($Value) {
    if ($null -eq $Value) {return 'Not Available'}
    if ($Value -is [string] -or $Value -is [ValueType]) {return [string]$Value}
    if ($Value -is [Collections.IDictionary]) {if (!$Value.Count) {return 'Not Available'};return (@($Value.Keys | Sort-Object | ForEach-Object {$_+': '+(Format-ReadableValue $Value[$_])}) -join '; ')}
    if ($Value -is [Collections.IEnumerable]) {if (!@($Value).Count) {return 'Not Available'};return (@($Value | ForEach-Object {Format-ReadableValue $_}) -join ' | ')}
    return (@($Value.PSObject.Properties | ForEach-Object {$_.Name+': '+(Format-ReadableValue $_.Value)}) -join '; ')
}
function Get-FolderName13($Specs,$Id,[int]$MaxLength=140) {
    if ($Id -notmatch '^[a-zA-Z0-9-]+$') {throw 'Invalid inspection identifier'}
    $brand=([string]$Specs.Manufacturer).Trim();$model=([string]$Specs.Model).Trim()
    $model=$model -replace ('(?i)^'+[regex]::Escape($brand)+'\s+'),''
    $serial=[string]$Specs.Serial -replace '[^a-zA-Z0-9]',''
    $suffix=if (!$serial -or $Specs.Serial -match 'Not Available|unknown|default|to be filled') {'ID '+$Id} else {'SN '+$serial.Substring([math]::Max(0,$serial.Length-6))}
    $storage=@($Specs.InternalDisks | ForEach-Object {'{0:0}GB {1}' -f $_.CapacityGB,$_.StorageType}) -join '+'
    if (!$storage) {$storage='Storage unknown'}
    $name=(@($brand,$model,(Get-CpuLabel $Specs.Processor),$Specs.RAM,$storage) -join ' ')+' - '+$suffix
    $name=($name -replace '[<>:"/\\|?*\x00-\x1f]',' ' -replace '\s+',' ').Trim().TrimEnd('.')
    if ($name.Length -gt $MaxLength) {throw 'Report path too long to preserve exact identification. Move the portable application to a shorter local path and retry; evidence retained.'}
    return $name
}
function Get-ContainedReportFiles13($Folder) {
    $pending=New-Object 'System.Collections.Generic.Queue[string]';$pending.Enqueue($Folder)
    while ($pending.Count) {
        $directory=$pending.Dequeue();Assert-NoRedirection $directory
        foreach ($item in Get-ChildItem -LiteralPath $directory -Force) {
            $relative=$item.FullName.Substring($Folder.Length+1)
            $null=Resolve-ReportPath $Folder $relative
            if ($item.PSIsContainer) {$pending.Enqueue($item.FullName)} else {$item}
        }
    }
}
function Get-ArtifactInventory13($Folder) {
    foreach ($file in Get-ContainedReportFiles13 $Folder) {
        $relative=$file.FullName.Substring($Folder.Length+1).Replace('\','/')
        if ($relative -eq 'Integrity Manifest.json') {continue}
        $null=Resolve-ReportPath $Folder $relative
        [pscustomobject]@{File=$relative;Length=$file.Length;SHA256=(Get-ReportHash -LiteralPath $file.FullName -Algorithm SHA256).Hash}
    }
}
function Assert-ReportIntegrity13($Folder) {
    $manifest=Get-Content -Raw -LiteralPath (Resolve-ReportPath $Folder 'Integrity Manifest.json') | ConvertFrom-Json
    $actual=@(Get-ArtifactInventory13 $Folder)
    if ($manifest.Algorithm -ne 'SHA-256' -or $actual.Count -ne @($manifest.Artifacts).Count) {throw 'Report integrity inventory mismatch'}
    foreach ($item in $actual) {
        $expected=@($manifest.Artifacts | Where-Object {$_.File -ceq $item.File})
        if ($expected.Count -ne 1 -or $expected[0].Length -ne $item.Length -or $expected[0].SHA256 -ne $item.SHA256) {throw ('Report integrity mismatch: '+$item.File)}
    }
    foreach ($required in @('Raw Data/Inspection.json','Laptop Specifications.txt','Inspection Summary.html','Screenshots/Manifest.json','OUTPUTS_VERIFIED.txt')) {
        if (!(Test-Path -LiteralPath (Resolve-ReportPath $Folder $required) -PathType Leaf)) {throw ('Required artifact missing: '+$required)}
    }
    $record=Get-Content -Raw -LiteralPath (Resolve-ReportPath $Folder 'Raw Data/Inspection.json') | ConvertFrom-Json
    if ($record.State -ne 'Completed' -or !$record.CompletedAt -or !$record.ReviewedAt) {throw 'Completion metadata inconsistent'}
    if($record.ReviewPolicyVersion -ge 18){Assert-UnresolvedAcknowledgment18 $record;$expected=if($record.FinalReviewSummary.Count){'CompletedWithUnresolvedVerificationItems'}else{'Completed'};if($record.CompletionDisposition -ne $expected){throw 'Unresolved completion disposition is inconsistent'}}
    foreach($artifact in @($record.NativeReportArtifacts | Where-Object {$_})+@($record.ConsoleRawEvidence,$record.RegistrationRawEvidence | Where-Object {$_.File})) {
        if ((Get-ReportHash (Resolve-ReportPath $Folder $artifact.File)).Hash -ne $artifact.SHA256) {throw 'Native/private evidence source hash mismatch'}
    }
    Assert-ScreenshotManifest (Split-Path $Folder) (Split-Path $Folder -Leaf) $record.Screenshots
}
function ConvertTo-InspectionHtml13($Record) {
    $encode={param($v) [Net.WebUtility]::HtmlEncode([string]$v)}
    $html='<!doctype html><html><head><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="default-src '+"'none'; img-src 'self'; style-src 'unsafe-inline'"+'"><title>Laptop inspection</title><style>body{font:16px Segoe UI;margin:2em;max-width:1200px}table{border-collapse:collapse;width:100%}td,th{border:1px solid #bbb;padding:.5em;text-align:left}img{max-width:100%}section{margin:2em 0}pre{white-space:pre-wrap}</style></head><body>'
    $html+='<h1>'+(& $encode ($Record.EffectiveSpecifications.Manufacturer+' '+$Record.EffectiveSpecifications.Model))+'</h1><p>Private inspection evidence: screenshots may contain registered-user information. Review before sharing.</p><p>Inspection '+(& $encode $Record.InspectionId)+' | '+(& $encode $Record.State)+' | Reviewed '+(& $encode $Record.ReviewedAt)+' | Completed '+(& $encode $Record.CompletedAt)+'</p><table><tr><th>Category / specification</th><th>Value</th><th>State</th><th>Verification note</th></tr>'
    $tableStart=$html.LastIndexOf('<table>')
    $spec=$Record.EffectiveSpecifications
    $overview='<h2>Resale overview</h2><p>Collected values for listing preparation. Review the verification states below before making listing claims. Functional condition is not established by this inspection.</p><dl>'
    foreach($property in @('Processor','RAM','Storage','GPU','WindowsEdition','WindowsActivation')){
        $overview+='<dt>'+(& $encode $property)+'</dt><dd>'+(& $encode (Format-ReadableValue $spec.$property))+'</dd>'
    }
    $html=$html.Insert($tableStart,$overview+'</dl><h2>Detailed specifications</h2>')
    foreach ($field in $Record.ReviewFields) {$html+='<tr><td>'+(& $encode ($field.Category+' / '+$field.Label))+'</td><td>'+(& $encode $field.Value)+'</td><td>'+(& $encode $field.Status)+'</td><td>'+(& $encode $field.VerificationNote)+'</td></tr>'}
    $html+='</table><h2>Collection warnings</h2><pre>'+(& $encode (Format-ReadableValue $Record.CollectionResults))+'</pre><h2>Technician corrections (original values preserved)</h2><pre>'+(& $encode (Format-ReadableValue $Record.Corrections))+'</pre><h2>Screenshot results</h2>'
    if($Record.ReviewPolicyVersion -ge 18){$html+='<h2>'+(& $encode $Record.CompletionLabel)+'</h2><p>Completion means the report was committed and integrity-checked. It does not verify uncertain hardware fields.</p><p>Technician acknowledgment: '+(& $encode $Record.UnresolvedAcknowledgment.AcknowledgedAt)+'</p><h2>Unresolved items and reasons</h2><table><tr><th>Item</th><th>State</th><th>Value</th><th>Reason / source / evidence</th></tr>';foreach($issue in $Record.FinalReviewSummary.Items){$html+='<tr><td>'+(& $encode ($issue.Kind+' / '+$issue.Category+' / '+$issue.Label))+'</td><td>'+(& $encode $issue.Status)+'</td><td>'+(& $encode $issue.Value)+'</td><td>'+(& $encode ($issue.Reason+' | '+$issue.Source+' | '+(@($issue.EvidenceReferences)-join '; ')))+'</td></tr>'};$html+='</table>'}
    if ($Record.SchemaVersion -ge 6) {$html+='<h2>Reviewed save plan</h2><pre>'+(& $encode (Format-ReadableValue $Record.FinalSavePreview))+'</pre><h2>Explicit exclusions</h2><pre>'+(& $encode (Format-ReadableValue $Record.Screenshots.ExcludedCaptures))+'</pre><h2>Physical device evidence coverage</h2><pre>'+(& $encode (Format-ReadableValue $Record.DeviceComparison))+'</pre><pre>'+(& $encode (Format-ReadableValue $Record.DeviceCoverage))+'</pre>'}
    if ($Record.EvidenceCategories) {$html+='<h2>Independent evidence status</h2><table><tr><th>Category</th><th>Structured</th><th>Windows utility evidence</th><th>Supplemental output</th></tr>';foreach ($row in $Record.EvidenceCategories) {$html+='<tr><td>'+(& $encode $row.Category)+'</td><td>'+(& $encode $row.StructuredStatus)+'</td><td>'+(& $encode $row.UtilityStatus)+'</td><td>'+(& $encode $row.SupplementalStatus)+'</td></tr>'};$html+='</table>'}
    foreach ($entry in $Record.Screenshots.Entries) {
        $html+='<section><h3>'+(& $encode $entry.Category)+'</h3><p>'+(& $encode ($entry.Status+' / '+$entry.ReviewState+' / '+$entry.Reason))+'</p>'
        foreach ($capture in $entry.Captures) {$imageLabel=$entry.Category;if($entry.Category -eq 'GPU' -and $capture.Source -eq 'Verified utility window'){$imageLabel='GPU '+$capture.WindowProvenance.GPUIndex+' - '+$capture.WindowProvenance.DeviceName;if($capture.WindowProvenance.EvidenceLabel){$imageLabel+=' | '+$capture.WindowProvenance.EvidenceLabel}};$html+='<img alt="'+(& $encode $imageLabel)+'" src="'+(& $encode ($capture.File.Replace('\','/')))+'"><p>'+(& $encode $imageLabel)+' | Source: '+(& $encode $capture.Source)+' | Kind: '+(& $encode $capture.EvidenceKind)+' | SHA-256 '+(& $encode $capture.SHA256)+'</p>'}
        $html+='</section>'
    }
    $html+='<h2>Native battery evidence</h2><p>See preserved Battery Report.html and native XML where collected. Missing native evidence is recorded in collection warnings.</p><p>Detection is not a functional test. Autopilot cloud registration is NOT VERIFIED.</p></body></html>'
    if ($Record.UntrackedPngExclusions.Count) {
        $note='<p>Technician approved leaving '+$Record.UntrackedPngExclusions.Count+' untracked PNG files in the original staging folder. The inspection report excludes those files.</p>'
        $html=$html.Insert($html.LastIndexOf('</body>'),$note)
    }
    return $html
}
function Write-FinalInspection13($Root,$Record,$Stage,[Threading.CancellationToken]$CancellationToken=[Threading.CancellationToken]::None,[scriptblock]$Progress) {
    $CancellationToken.ThrowIfCancellationRequested()
    $reports=Initialize-Reports $Root
    $anchor=[IO.Path]::GetFullPath($reports).TrimEnd('\')+'\';$stageFull=[IO.Path]::GetFullPath($Stage)
    if (!$stageFull.StartsWith($anchor,[StringComparison]::OrdinalIgnoreCase)) {throw 'Stage escapes report directory'}
    $stageRelative=$stageFull.Substring($anchor.Length);$null=Resolve-ReportPath $reports $stageRelative
    if ($stageRelative -notmatch '^INCOMPLETE-[a-zA-Z0-9-]+$') {throw 'Expected original incomplete inspection directory'}
    if (!$Record.Screenshots.FinalReviewApproved) {throw 'Final technician approval required'}
    if($Record.ReviewPolicyVersion -ge 18){Assert-UnresolvedAcknowledgment18 $Record;if(!$Record.RetentionPlanReviewed){throw 'Screenshot retention/privacy review remains mandatory'}}
    foreach ($dir in Get-ChildItem -LiteralPath $reports -Directory | Where-Object {$_.Name -notlike 'INCOMPLETE-*'}) {
        $json=Resolve-ReportPath $reports ($dir.Name+'\Raw Data\Inspection.json')
        if (Test-Path -LiteralPath $json) {
            $existing=Get-Content -Raw -LiteralPath $json | ConvertFrom-Json
            if ($existing.InspectionId -eq $Record.InspectionId) {Assert-ReportIntegrity13 $dir.FullName;return $dir.FullName}
        }
    }
    $lockPath=Resolve-ReportPath $reports ($stageRelative+'\.save.lock');$lock=$null
    try {
        $lock=[IO.File]::Open($lockPath,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
        if ($Progress) {& $Progress 'Validating the screenshot manifest'}
        Assert-ScreenshotManifest $reports $stageRelative $Record.Screenshots
        $budget=[math]::Min(140,200-$anchor.Length)
        $name=Get-FolderName13 $Record.EffectiveSpecifications $Record.InspectionId $budget
        $target=Resolve-ReportPath $reports $name
        if (Test-Path -LiteralPath $target) {$name+=' - '+$Record.InspectionId;$target=Resolve-ReportPath $reports $name}
        if ($target.Length -gt 200 -or (Test-Path -LiteralPath $target)) {throw 'Final report name collision or path too long; existing evidence preserved'}
        $attempt=$stageRelative+'\PREPARED-'+[guid]::NewGuid().ToString('N').Substring(0,8)
        $prepared=Resolve-ReportPath $reports $attempt;$null=New-Item -ItemType Directory -Path $prepared
        if ($Progress) {& $Progress 'Preparing the final report and copying evidence'}
        foreach ($file in Get-ContainedReportFiles13 $stageFull) {
            $CancellationToken.ThrowIfCancellationRequested()
            $rel=$file.FullName.Substring($stageFull.Length+1)
            if ($rel.Replace('\','/') -in @($Record.Screenshots.ExcludedCaptures.File)) {continue}
            if ($rel -match '\.pending-[a-zA-Z0-9]+$') {continue}
            if ($rel -match '^PREPARED-[^\\]+\\|^\.save.lock$|^State.txt$|^INSPECTION_STATE.txt$|^Raw Data\\Inspection.json$|^Screenshots\\Manifest.json$|^Laptop Specifications.txt$|^Inspection Summary.html$|^Integrity Manifest.json$|^OUTPUTS_VERIFIED.txt$') {continue}
            $null=Resolve-ReportPath $reports ($stageRelative+'\'+$rel)
            $dest=Resolve-ReportPath $reports ($attempt+'\'+$rel);$null=New-Item -ItemType Directory -Force -Path (Split-Path $dest)
            [IO.File]::Copy($file.FullName,$dest,$false)
        }
        if ($Progress) {& $Progress 'Writing report and screenshot manifest'}
        $final=$Record | ConvertTo-Json -Depth 40 | ConvertFrom-Json
        Update-DualEvidence $final
        $now=(Get-Date).ToUniversalTime().ToString('o')
        $final.State='Completed';$final | Add-Member ReviewedAt $(if ($Record.ReviewedAt) {$Record.ReviewedAt} else {$now}) -Force;$final | Add-Member CompletedAt $now -Force
        if($final.ReviewPolicyVersion -ge 18){Set-CompletionDisposition18 $final}
        foreach ($entry in $final.Screenshots.Entries) {
            $entry.ReviewState=if ($entry.Captures.Count) {'APPROVED'} else {'REVIEWED - MISSING'}
            $entry.Events+=@([pscustomobject]@{Timestamp=$now;Action='Final technician review';Status=$entry.Status})
        }
        $null=Write-ReportText $reports ($attempt+'\Raw Data\Inspection.json') ($final | ConvertTo-Json -Depth 40)
        $null=Write-ReportText $reports ($attempt+'\Screenshots\Manifest.json') ($final.Screenshots | ConvertTo-Json -Depth 20)
        $text=@('LAPTOP SPECS v1.6.4 RC INSPECTION','State: Completed','Inspection ID: '+$final.InspectionId,'Reviewed / completed: '+$now)
        if($final.ReviewPolicyVersion -ge 18){$text+=@('Outcome: '+$final.CompletionLabel,'Unresolved acknowledgment: '+$final.UnresolvedAcknowledgment.AcknowledgedAt,'Unresolved items (states preserved):');$text+=@($final.FinalReviewSummary.Items|ForEach-Object {$_.Kind+' / '+$_.Label+' ['+$_.Status+']: '+$_.Value+' | Reason: '+$_.Reason+' | Evidence: '+(@($_.EvidenceReferences)-join '; ')})}
        $text+=@($final.ReviewFields | ForEach-Object {$_.Category+' / '+$_.Label+': '+$_.Value+' ['+$_.Status+'] '+$_.VerificationNote})
        $text+=@('Collection results: '+(Format-ReadableValue $final.CollectionResults),'Corrections: '+(Format-ReadableValue $final.Corrections),'Screenshot results: '+(Format-ReadableValue $final.Screenshots.Entries),'Original structured observations: Raw Data/Inspection.json')
        $text+=@('Independent evidence status: '+(Format-ReadableValue $final.EvidenceCategories),'Native report artifacts: '+(Format-ReadableValue $final.NativeReportArtifacts))
        if ($final.SchemaVersion -ge 6) {$text+=@('Reviewed save plan: '+(Format-ReadableValue $final.FinalSavePreview),'Explicit exclusions: '+(Format-ReadableValue $final.Screenshots.ExcludedCaptures),'Physical device coverage: '+(Format-ReadableValue $final.DeviceCoverage),'Device comparison: '+(Format-ReadableValue $final.DeviceComparison))}
        $null=Write-ReportText $reports ($attempt+'\Laptop Specifications.txt') ($text -join "`r`n")
        $null=Write-ReportText $reports ($attempt+'\Inspection Summary.html') (ConvertTo-InspectionHtml13 $final)
        $null=Write-ReportText $reports ($attempt+'\INSPECTION_STATE.txt') ('COMPLETED. Inspection '+$final.InspectionId+'; reviewed '+$final.ReviewedAt+'; committed completion requires a verified final folder.')
        $null=Write-ReportText $reports ($attempt+'\OUTPUTS_VERIFIED.txt') ('Completed artifacts prepared at '+$now+'. Completion requires final directory commit and matching Integrity Manifest.json.')
        $null=Write-ReportText $reports ($attempt+'\Save Events.txt') ("Final technician approval recorded: $now`r`nPrepared artifacts validated before atomic directory commit. Original incomplete evidence retained.")
        if ($Progress) {& $Progress 'Computing artifact SHA-256 hashes'}
        $manifest=[pscustomobject]@{Algorithm='SHA-256';InspectionId=$final.InspectionId;Excluded='Integrity Manifest.json (self-reference)';Artifacts=@(Get-ArtifactInventory13 $prepared)}
        if ($Progress) {& $Progress 'Writing integrity manifest'}
        $null=Write-ReportText $reports ($attempt+'\Integrity Manifest.json') ($manifest | ConvertTo-Json -Depth 8)
        if ($Progress) {& $Progress 'Verifying prepared report'}
        Assert-ReportIntegrity13 $prepared
        $CancellationToken.ThrowIfCancellationRequested()
        if ($Progress) {& $Progress 'Committing the report'}
        $null=Resolve-ReportPath $reports $name;[IO.Directory]::Move($prepared,$target)
        try {
            if ($Progress) {& $Progress 'Verifying the committed report'}
            Assert-ReportIntegrity13 $target
            $null=Resolve-ReportPath $reports $name
        }
        catch {
            # Remove an unverified publication from the final report list if the volume is still available.
            try {
                $null=Resolve-ReportPath $reports $name
                $null=Resolve-ReportPath $reports $attempt
                [IO.Directory]::Move($target,$prepared)
            } catch {Write-Warning 'Could not return the unverified report to staging. The final folder requires integrity verification.'}
            throw
        }
        if($Record.ReviewPolicyVersion -ge 18){$Record.State='Completed';$Record|Add-Member CompletionLabel $final.CompletionLabel -Force;$Record|Add-Member CompletionDisposition $final.CompletionDisposition -Force;$Record|Add-Member FinalReviewSummary $final.FinalReviewSummary -Force}
        return $target
    } catch {
        try {$null=Write-ReportText $reports ($stageRelative+'\SaveFailure-'+[guid]::NewGuid().ToString('N').Substring(0,8)+'.txt') ((Get-Date).ToString('o')+' '+$_.Exception.Message)} catch {}
        throw
    } finally {if ($lock) {$lock.Dispose();[IO.File]::Delete($lockPath)}}
}
function New-EbaySummary13($Record) {
    $allowed=@('Manufacturer','Model','Processor','RAM','RAMType','RAMSpeed','RAMModules','RAMModuleCount','RAMUpgradeability','Storage','GPUModels','GPUClassification','WindowsEdition','WindowsVersion','WindowsBuild','DisplayResolution','InternalDisplay','BatteryHealth','BatteryCycles')
    if ($Record.SchemaVersion -ge 6) {$allowed=@('Manufacturer','Model','Processor','RAM','RAMUpgradeability','Storage','GPUModels','WindowsEdition','WindowsVersion','DisplayResolution','InternalDisplay','BatteryHealth','BatteryCycles')}
    $lines=@('HARDWARE SPECIFICATION SUMMARY - TECHNICIAN REVIEW REQUIRED','Reported values are not independently verified unless explicitly labeled VERIFIED.','No images or original evidence included.')
    foreach ($field in $Record.ReviewFields | Where-Object {$_.Key -in $allowed}) {
        $v=[string]$field.Value
        if ($Record.SchemaVersion -ge 6 -and $field.Key -eq 'Processor') {$v=($v -replace '\(R\)|\(TM\)','' -replace '\s+',' ').Trim()}
        if ($v -match '[\w.+-]+@[\w.-]+\.[a-zA-Z]{2,}|[a-zA-Z]:[\\/]|\\\\|https?://') {throw ('Potential private content in '+$field.Label+'; export blocked')}
        foreach ($serial in @($Record.EffectiveSpecifications.Serial)+@($Record.EffectiveSpecifications.InternalDisks | ForEach-Object {$_.SerialNumber})) {if ($serial -and $serial -ne 'Not Available' -and $v.Contains([string]$serial)) {throw 'Serial number detected in public summary; export blocked'}}
        $lines+=($field.Label+': '+$v+' ['+$field.Status+']')
    }
    return $lines -join "`r`n"
}
function Export-EbaySummary13($Reports,$Record,[string]$ReviewedText,[bool]$TechnicianApproved) {
    if (!$TechnicianApproved) {throw 'Explicit technician review required before export'}
    if ($ReviewedText -cne (New-EbaySummary13 $Record)) {throw 'Summary changed after review; review again'}
    $rel='Exports\'+$Record.InspectionId+'-'+[guid]::NewGuid().ToString('N').Substring(0,8)+'.txt'
    $path=Write-ReportText $Reports $rel $ReviewedText
    $null=Write-ReportText $Reports ($rel+'.sha256') (Get-ReportHash -LiteralPath $path -Algorithm SHA256).Hash
    return $path
}
