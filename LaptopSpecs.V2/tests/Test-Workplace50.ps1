param([Parameter(Mandatory)][string]$ResultPath)
# Alpha 5.0 synthetic replay of the 4.9 Windows 10 workplace failures (Intel NUC7i7BNH, 19045; runs 5a0000000006,
# 5a0000000005). Pure decision functions only: no Task Manager, Settings or console window is opened, and no
# Windows 10 user interface is available on the development machine. Physical Windows 10 validation remains open.
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
. "$root\scripts\Legacy\Scripts\Core.ps1"
. "$root\scripts\Collectors\AdvancedDisplay3.ps1"
$checks=New-Object 'Collections.Generic.List[string]'
function Check($value,$label){if(!$value){throw $label};$checks.Add($label)}
function Control($name,$type){[pscustomobject]@{Name=$name;Type=$type}}

# Task Manager view detection.
$win10Compact=@((Control 'More details' 'Button'),(Control 'Microsoft Edge' 'ListItem'),(Control 'End task' 'Button'))
$win10Expanded=@((Control 'Processes' 'TabItem'),(Control 'Performance' 'TabItem'),(Control 'App history' 'TabItem'),(Control 'Fewer details' 'Button'))
$win11=@((Control 'Processes' 'ListItem'),(Control 'Performance' 'ListItem'),(Control 'App history' 'ListItem'))
$s=Get-TaskManagerViewState50 $win10Compact
Check ($s.View -eq 'Compact' -and $s.MoreDetails -eq 1 -and $s.PerformanceItems -eq 0) 'Windows 10 compact Task Manager is recognized (More details, no Performance item)'
$s=Get-TaskManagerViewState50 $win10Expanded
Check ($s.View -eq 'Expanded' -and $s.TabItems -eq 3 -and $s.FewerDetails -eq 1) 'Windows 10 expanded Task Manager is recognized by its Performance tab'
$s=Get-TaskManagerViewState50 $win11
Check ($s.View -eq 'Expanded' -and $s.MoreDetails -eq 0) 'Windows 11 navigation-pane Task Manager stays Expanded (no expansion attempted)'
Check ((Get-TaskManagerViewState50 @((Control 'More details' 'Text'))).View -eq 'Unrecognized') 'A non-invokable More details label is not treated as the expansion control'
Check ((Get-TaskManagerViewState50 @((Control 'More details' 'Button'),(Control 'More details' 'Button'))).View -eq 'Unrecognized') 'Two More details controls are ambiguous and never invoked'
Check ((Get-TaskManagerViewState50 @()).View -eq 'Unrecognized') 'Empty tree is Unrecognized'
$summary=Get-TaskManagerViewSummary50 (Get-TaskManagerViewState50 $win10Compact)
Check ($summary -match '^Task Manager view Compact \(Performance items 0, tabs 0, More details 1, Fewer details 0; Windows build \d+\)$' -and $summary -notmatch 'Edge') 'Failure summary carries counts and build only, never process names'
$nav=Get-Content -Raw -LiteralPath "$root\scripts\Legacy\Scripts\TaskManagerNavigation164.ps1"
Check ($nav -match 'InvokePattern' -and $nav -notmatch 'Stop-Process|\.Kill\(|SendKeys|mouse_event|SetCursorPos') 'Expansion uses UI Automation Invoke only: no process kill, keystrokes or mouse'
foreach($file in 'ScreenshotCapture.ps1','Workflow15.ps1'){
    $text=Get-Content -Raw -LiteralPath "$root\scripts\Legacy\Scripts\$file"
    Check ($text -match 'Select-TaskManagerPerformance50' -and $text -notmatch "Select-SemanticNavigation13 \`$root '\^Performance\`$'") "$file selects Performance through the compact-aware path"
}

# Dedicated console host arguments: the Windows 11 default-terminal switch is not passed on Windows 10.
Check ((Get-ConsoleHostPrefix50 19045) -eq '') 'Windows 10 22H2 (19045) conhost gets no -ForceNoHandoff switch'
Check ((Get-ConsoleHostPrefix50 19041) -eq '') 'Windows 10 2004 (19041) conhost gets no -ForceNoHandoff switch'
Check ((Get-ConsoleHostPrefix50 22000) -eq '-ForceNoHandoff -- ') 'Windows 11 21H2 keeps the 4.9 switch'
Check ((Get-ConsoleHostPrefix50 26300) -eq '-ForceNoHandoff -- ') 'Windows 11 development build keeps the 4.9 switch'
$console=Get-Content -Raw -LiteralPath "$root\scripts\Legacy\Scripts\ConsoleEvidence15.ps1"
Check ($console -match 'Dedicated console host exited' -and $console -match 'Get-ConsoleHostPrefix50') 'Console capture fails fast with the exit code when conhost exits early'
$worker=Get-Content -Raw -LiteralPath "$root\scripts\Collectors\Invoke-EvidenceWorker.ps1"
Check ($worker -match '\$raw=if\(\$script:ConsoleOriginalText15\)') 'Remote Management no longer masks console failures with "Cannot index into a null array"'
$table=$null;$raw=if($table){$table['x']}else{$null}
Check ($null -eq $raw) 'Null-safe console text lookup evaluates to null without throwing'

# Settings content heading: Windows 10 shows the category name in the navigation list and as the page heading.
function Label($height,$nav){[pscustomobject]@{Element="h$height-$nav";Height=$height;InNavigation=$nav}}
Check ((Select-SettingsHeading50 @((Label 40 $true))).Element -eq 'h40-True') 'Single label (Windows 11, heading inside breadcrumb) is accepted unchanged'
Check ((Select-SettingsHeading50 @((Label 20 $true),(Label 40 $false))).Element -eq 'h40-False') 'Windows 10 navigation item plus page heading selects the heading'
Check ((Select-SettingsHeading50 @((Label 20 $false),(Label 40 $false))).Element -eq 'h40-False') 'Distinctly taller content heading is selected'
$threw=$false;try{Select-SettingsHeading50 @((Label 30 $false),(Label 32 $false))|Out-Null}catch{$threw=$_.Exception.Message -match '^Privacy crop: unique Settings content heading not verified \(2 labels, 0 in navigation'}
Check $threw 'Two similar content headings stay ambiguous and fail with counts'
$threw=$false;try{Select-SettingsHeading50 @((Label 30 $true),(Label 30 $true))|Out-Null}catch{$threw=$true}
Check $threw 'Navigation-only labels never become the privacy crop'
$threw=$false;try{Select-SettingsHeading50 @()|Out-Null}catch{$threw=$true}
Check $threw 'No heading fails as before'

# Advanced Display readiness facts: a fixed whitelist, no device names.
$facts=Get-DisplayPageFactsFromNames50 @('Display','Night light','Scale and layout','DELL P2217H','Multiple displays') 0 0
Check ($facts -match '^visible Settings labels: Display, Scale and layout, Multiple displays, Night light; Advanced display links 0 \(0 invokable\); Windows build \d+$') 'Display readiness failure reports which known Settings labels were visible'
Check ($facts -notmatch 'DELL') 'Monitor names never enter the readiness facts'
Check ((Get-DisplayPageFactsFromNames50 @() 1 1) -match 'none of the known labels; Advanced display links 1 \(1 invokable\)') 'Empty page is reported explicitly'
Check ($worker -match 'Get-DisplayPageFacts50' -and $worker -match "Task Manager shows no GPU performance page while Windows uses the generic Microsoft Basic Display Adapter driver") 'Worker reports display facts and the generic-driver GPU reason'

[pscustomobject]@{Passed=$checks.Count;Checks=$checks.ToArray();PowerShell=$PSVersionTable.PSVersion.ToString();Synthetic=$true;Replay='Alpha 4.9 Intel NUC7i7BNH Windows 10 failures (decision logic only)'}|ConvertTo-Json|Set-Content -LiteralPath $ResultPath -Encoding UTF8
