# Presentation only: every value and section body comes from the actual native output.
# The untouched native text remains a separately reviewed artifact. No pixels are synthesized here.
function Split-RegistrationEvidencePages([string]$Text,[int]$Columns=116,[int]$Rows=42) {
    if($Columns -lt 30 -or $Columns -gt 200 -or $Rows -lt 5 -or $Rows -gt 120){throw 'Registration viewport outside readable bounds'}
    $lines=@(($Text -replace "`r",'') -split "`n")
    $sections=New-Object Collections.ArrayList
    $start=0;$name='Unclassified native output'
    for($i=0;$i -lt $lines.Count-2;$i++){
        if($lines[$i] -match '^\s*\+[-]+\+\s*$' -and $lines[$i+1] -match '^\s*\|\s*(.+?)\s*\|\s*$' -and $lines[$i+2] -match '^\s*\+[-]+\+\s*$'){
            # The final match above is the border, so extract the heading explicitly.
            $null=$lines[$i+1] -match '^\s*\|\s*(.+?)\s*\|\s*$';$nextName=$Matches[1].Trim()
            if($i -gt $start){$null=$sections.Add([pscustomobject]@{Name=$name;Lines=@($lines[$start..($i-1)])})}
            $start=$i;$name=$nextName;$i+=2
        }
    }
    if($start -lt $lines.Count){$null=$sections.Add([pscustomobject]@{Name=$name;Lines=@($lines[$start..($lines.Count-1)])})}
    $primaryNames=@('Device State','User State','SSO State')
    $primary=@($sections | Where-Object {$_.Name -in $primaryNames})
    $rest=@($sections | Where-Object {$_.Name -notin $primaryNames})
    $lastRole='SupplementalDiagnostics'
    $pages=New-Object Collections.ArrayList
    $pending=New-Object Collections.Generic.List[string];$names=New-Object Collections.Generic.List[string]
    $flush={param($role) if($pending.Count){$null=$pages.Add([pscustomobject]@{Text=($pending -join "`n");Role=$role;Sections=@($names.ToArray())});$pending.Clear();$names.Clear()}}
    foreach($group in @(@{Items=$primary;Role='PrimaryRegistration'},@{Items=$rest;Role='AdditionalRegistration'})){
        foreach($section in $group.Items){
            $wrapped=New-Object Collections.Generic.List[string]
            # Empty margins consume no useful registration space. Keep actual non-empty lines unchanged.
            foreach($line in $section.Lines){if([string]::IsNullOrWhiteSpace($line)){continue};for($p=0;$p -lt $line.Length;$p+=$Columns){$wrapped.Add($line.Substring($p,[math]::Min($Columns,$line.Length-$p)))}}
            if(!$wrapped.Count){continue}
            $role=$group.Role
            if($role -ne 'PrimaryRegistration' -and $section.Name -notmatch '^(Device Details|Tenant Details|Work Account \d+|Device State|User State|SSO State)$'){$role='SupplementalDiagnostics'}
            if($pending.Count -and (($pending.Count+$wrapped.Count -gt $Rows) -or $role -ne $lastRole)){& $flush $lastRole}
            $lastRole=$role
            if(!$names.Contains($section.Name)){$names.Add($section.Name)}
            foreach($line in $wrapped){
                if($pending.Count -eq $Rows){& $flush $role;$names.Add($section.Name)}
                $pending.Add($line)
            }
        }
        & $flush $lastRole
    }
    # Only the first registration page is the primary. Continuations remain accessible and labeled.
    $seen=$false
    foreach($page in $pages){if($page.Role -eq 'PrimaryRegistration'){if($seen){$page.Role='AdditionalRegistration'};$seen=$true};$page}
}
