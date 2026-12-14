# Review acknowledges uncertainty; it never upgrades a specification or approves pixels.
function Get-ReviewFactsFingerprint18($Record) {
    # Length-prefixed UTF-8 avoids PS5/PS7 JSON escaping differences in signatures.
    $parts=New-Object 'Collections.Generic.List[string]';$parts.Add('ReviewFacts18')
    foreach($f in @($Record.ReviewFields|Sort-Object Key)){$parts.Add('Field');$parts.Add([string]$f.Key);$parts.Add([string]$f.Value);$parts.Add([string]$f.Status);$parts.Add($(if($f.Source -like 'Technician-entered*'){[string]$f.VerificationNote}else{''}))}
    foreach($c in @($Record.CollectionResults|Sort-Object Name)){$parts.Add('Collection');$parts.Add([string]$c.Name);$parts.Add([string]$c.Status);$parts.Add([string]$c.Error)}
    $memory=New-Object IO.MemoryStream;$sha=[Security.Cryptography.SHA256]::Create()
    try{foreach($part in $parts){$bytes=[Text.Encoding]::UTF8.GetBytes($part);$length=[BitConverter]::GetBytes([int]$bytes.Length);$memory.Write($length,0,4);$memory.Write($bytes,0,$bytes.Length)};[BitConverter]::ToString($sha.ComputeHash($memory.ToArray())).Replace('-','')}finally{$sha.Dispose();$memory.Dispose()}
}
function Get-UnresolvedReview18($Record) {
    $items=@()
    foreach($field in @($Record.ReviewFields|Where-Object {$_.Status -in @('UNKNOWN','REQUIRES VERIFICATION')})){
        $entry=$Record.Screenshots.Entries|Where-Object Category -eq $field.Category
        $references=@($field.EvidenceReferences|Where-Object {$_})+@($entry.Captures|ForEach-Object {$_.File+' | '+$_.SHA256})+@(Get-PendingVisualEvidence $Record.InspectionId $field.Category|ForEach-Object {'Pending image '+$_.Id+' | '+$_.SHA256})
        if($field.Category -eq 'Battery'){$references+=@($Record.NativeReportArtifacts|Where-Object {$_}|ForEach-Object {$_.File+' | '+$_.SHA256})}
        $reason=if($field.VerificationNote){[string]$field.VerificationNote}elseif($field.AutomaticProvenanceNote){[string]$field.AutomaticProvenanceNote}elseif($field.Status -eq 'UNKNOWN'){'Collector value is missing, unavailable or not tested; no independent verification recorded'}else{'Independent verification has not been recorded; collector state remains uncertain'}
        $items+=@([pscustomobject]@{Kind='Specification';Key=$field.Key;Category=$field.Category;Label=$field.Label;Status=$field.Status;Value=[string]$field.Value;OriginalCollectorValue=[string]$field.ReportedValue;Reason=$reason;Source=$field.Source;EvidenceReferences=$references})
    }
    foreach($warning in @($Record.CollectionResults|Where-Object {$_.Status -ne 'Complete'})){$items+=@([pscustomobject]@{Kind='Collection warning';Key=$warning.Name;Category=$warning.Name;Label=$warning.Name;Status=$warning.Status;Value='';Reason=$(if($warning.Error){$warning.Error}else{'Collection did not finish completely; inspect raw observations'});Source='Collection result';EvidenceReferences=@()})}
    foreach($task in @(Get-MissingEvidenceTasks15 $Record)){$items+=@([pscustomobject]@{Kind='Missing evidence';Key=($task.Category+'|'+$task.DeviceId);Category=$task.Category;Label=$task.Label;Status='MISSING';Value='';Reason=$(if($task.Reason){$task.Reason}else{'No verified native screenshot available for this target'});Source='Evidence coverage';EvidenceReferences=@()})}
    $excluded=@($Record.Screenshots.ExcludedCaptures|Where-Object {$_})
    foreach($item in @(Get-RetentionItems15 $Record|Where-Object {!$_.Retain})){$excluded+=@([pscustomobject]@{Category=$item.Category;File=$item.File;Reason=$item.ExclusionReason;Id=$item.Id})}
    foreach($item in $excluded){$items+=@([pscustomobject]@{Kind='Excluded image';Key=$(if($item.Id){$item.Id}else{$item.File});Category=$item.Category;Label=$item.Category;Status='EXCLUDED';Value='';Reason=$(if($item.Reason){$item.Reason}else{'Explicit exclusion in reviewed retention plan'});Source='Retention decision';EvidenceReferences=@($item.File|Where-Object {$_})})}
    [pscustomobject]@{Items=$items;Count=$items.Count;UnresolvedFields=@($items|Where-Object Kind -eq Specification).Count;CollectionWarnings=@($items|Where-Object Kind -eq 'Collection warning').Count;MissingEvidence=@($items|Where-Object Kind -eq 'Missing evidence').Count;ExcludedImages=@($items|Where-Object Kind -eq 'Excluded image').Count;FactsFingerprint=(Get-ReviewFactsFingerprint18 $Record)}
}
function Set-UnresolvedAcknowledgment18($Record,[bool]$Accepted) {
    if(!$Accepted){$Record|Add-Member UnresolvedAcknowledgment $null -Force;return}
    $summary=Get-UnresolvedReview18 $Record
    $Record|Add-Member UnresolvedAcknowledgment ([pscustomobject]@{Accepted=$true;AcknowledgedAt=(Get-Date).ToUniversalTime().ToString('o');FactsFingerprint=$summary.FactsFingerprint;ReviewedItems=$summary.Items;Statement='Technician accepts listed unresolved items/warnings without changing verification states. This does not verify specifications or approve screenshot privacy.'}) -Force
}
function Assert-UnresolvedAcknowledgment18($Record) {
    foreach($f in $Record.ReviewFields){if($f.Status -notin @('VERIFIED','REPORTED','UNKNOWN','REQUIRES VERIFICATION')){throw 'Invalid specification verification state'};if($f.Status -eq 'VERIFIED' -and [string]::IsNullOrWhiteSpace($f.VerificationNote)){throw ('VERIFIED still requires a verification source: '+$f.Label)}}
    $summary=Get-UnresolvedReview18 $Record
    if($summary.Count -and (!$Record.UnresolvedAcknowledgment.Accepted -or $Record.UnresolvedAcknowledgment.FactsFingerprint -ne $summary.FactsFingerprint)){throw 'Review the consolidated unresolved summary and acknowledge its items. No specification dropdown changes are required.'}
    $Record|Add-Member FinalReviewSummary $summary -Force
}
function Set-CompletionDisposition18($Record) {
    $summary=Get-UnresolvedReview18 $Record;$Record|Add-Member FinalReviewSummary $summary -Force
    $Record|Add-Member CompletionDisposition $(if($summary.Count){'CompletedWithUnresolvedVerificationItems'}else{'Completed'}) -Force
    $Record|Add-Member CompletionLabel $(if($summary.Count){'Inspection completed with unresolved verification items'}else{'Inspection completed'}) -Force
}
function Commit-ReviewGridEdits18($Record,$View) {
    foreach($card in $View.Cards.Values){$null=$card.Grid.EndEdit();foreach($row in $card.Grid.Rows){$field=$Record.ReviewFields|Where-Object Key -eq $row.Tag;if(!$field){throw 'Review field identity is missing'};$value=[string]$row.Cells[1].Value;$status=[string]$row.Cells[2].Value;$note=[string]$row.Cells[3].Value;if([string]$field.Value -cne $value -or $field.Status -cne $status -or [string]$field.VerificationNote -cne $note){Set-InspectionCorrection $Record $row.Tag $value $status $note}}}
}
function Show-UnresolvedSummary18($Record,$Owner) {
    $summary=Get-UnresolvedReview18 $Record;$form=New-Object Windows.Forms.Form;Set-InspectionTypography164 $form;$form.Text='Consolidated unresolved items - states stay unchanged';$form.Size=New-Object Drawing.Size 1150,750
    $text=New-Object Windows.Forms.TextBox;$text.Dock='Fill';$text.Multiline=$true;$text.ReadOnly=$true;$text.ScrollBars='Both';$text.WordWrap=$true
    $lines=@('No individual dropdown edits are required. Correct a field only when its specification/status is actually wrong.','Screenshot privacy/retention review remains mandatory.','')
    foreach($i in $summary.Items){$lines+=@(($i.Kind+' / '+$i.Category+' / '+$i.Label+' ['+$i.Status+']'),'Value: '+$i.Value,'Reason: '+$i.Reason,'Source: '+$i.Source,'Evidence: '+(@($i.EvidenceReferences)-join '; '),'')}
    $text.Text=$lines-join "`r`n";$form.Controls.Add($text);try{$null=$form.ShowDialog($Owner)}finally{$form.Dispose()}
}
