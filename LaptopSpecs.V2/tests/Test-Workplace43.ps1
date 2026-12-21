param([Parameter(Mandatory)][string]$ResultPath)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
foreach($file in 'Core','Battery','EvidenceViews15'){. "$root\scripts\Legacy\Scripts\$file.ps1"}
$checks=New-Object 'Collections.Generic.List[string]'
function Check($value,$label){if(!$value){throw $label};$checks.Add($label)}
$html='<html>Battery report<h2>Installed batteries</h2><div>No batteries are currently installed</div></html>'
$empty='<BatteryReport xmlns="urn:test"><Batteries/></BatteryReport>'
$r=Read-BatteryArtifacts $html $empty 0 0
Check ($r.HtmlAvailable -and $r.BatteryStatus -like 'Not Detected*' -and $r.Batteries.Count -eq 0) 'Empty native inventory is evidence'
foreach($xml in '<Wrong/>','<BatteryReport/>','<BatteryReport><Batteries><Unknown/></Batteries></BatteryReport>','<bad'){
    $r=Read-BatteryArtifacts $html $xml 0 0
    Check ($r.HtmlAvailable -and $r.BatteryStatus -eq 'Not Available') "Unknown XML never proves absence $xml"
}
function Node($tag,$body,$sibling){[pscustomobject]@{TagName=$tag;InnerText=$body;NextSibling=$sibling}}
$notice=Node DIV ' No batteries  are currently installed ' $null
$heading=Node H2 'Installed batteries' (Node P 'Information' $notice)
Check ((Find-InstalledBatterySection43 $heading).Kind -eq 'NoInstalledBatteries') 'Notice without a table'
foreach($body in 'Battery 1 NAME CHEMISTRY LION','Battery 1 DESIGN CAPACITY - FULL CHARGE CAPACITY -','Battery 1 MANUFACTURER example CYCLE COUNT -'){
    $heading.NextSibling=Node TABLE $body $null
    Check ((Find-InstalledBatterySection43 $heading).Kind -eq 'InstalledBatteryTable') "Partial table $body"
}
foreach($node in (Node H2 'Recent usage' $notice),(Node TABLE 'Recent usage 0%' $null),(Node DIV 'No data' $null)){
    $heading.NextSibling=$node
    $rejected=$false
    try{$null=Find-InstalledBatterySection43 $heading}catch{$rejected=$_.Exception.Message -like 'Installed batteries*'}
    Check $rejected "Reject unrelated content $($node.InnerText)"
}
$table='<html>Battery report<h2>Installed batteries</h2><table><tr><td>Battery 1</td></tr></table></html>'
$sample='<BatteryReport><Batteries><Battery><DesignCapacity>50000</DesignCapacity><FullChargeCapacity>{0}</FullChargeCapacity><ChargeRemaining>0</ChargeRemaining></Battery></Batteries></BatteryReport>'
foreach($full in '50000','500','1','0','-','','4294967295'){
    $r=Read-BatteryArtifacts $table ($sample -f $full) 0 0
    $ratio=$r.Batteries[0].HealthPercent
    Check ($r.HtmlAvailable -and $r.BatteryStatus -eq 'Detected' -and $(if($full -in '50000','500','1'){$ratio -eq (100.0*[double]$full/50000)}else{$null -eq $ratio})) "Zero charge, full capacity '$full'"
}
$r=Read-BatteryArtifacts $table $null 0 -2
Check ($r.HtmlAvailable -and $r.ProviderTimedOut -and $r.BatteryStatus -eq 'Not Available') 'XML timeout keeps HTML'
$r=Read-BatteryArtifacts '' ($sample -f 40000) -2 0
Check (!$r.HtmlAvailable -and $r.ProviderTimedOut -and $r.Batteries[0].HealthPercent -eq 80) 'HTML timeout keeps XML'
$r=Read-BatteryArtifacts '' '' 1 1
Check (!$r.HtmlAvailable -and !$r.ProviderTimedOut -and $r.Status -eq 'Unavailable') 'Command failure is distinct from timeout'
[pscustomobject]@{Passed=$checks.Count;Checks=$checks.ToArray();PowerShell=$PSVersionTable.PSVersion.ToString();Synthetic=$true}|ConvertTo-Json|Set-Content -LiteralPath $ResultPath -Encoding UTF8
