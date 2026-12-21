param([Parameter(Mandatory)][string]$ResultPath)
# Alpha 5.3 synthetic replay of the 5.2 Windows 10 workplace run (Intel NUC7i7BNH, 19045, inspection 5a0000000002).
# Decision functions and source contracts only: no Settings, display properties or Windows Script Host window is opened.
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
$base=Join-Path $root 'scripts'
. "$base\Collectors\AdvancedDisplay3.ps1"
$checks=New-Object 'Collections.Generic.List[string]'
function Check($value,$label){if(!$value){throw $label};$checks.Add($label)}

# --- Display: Monitor tab refresh rate (the NUC image showed "64 Hertz"; the 5.2 explanation had none) -------------------
$monitor=@(
    [pscustomobject]@{AutomationId='';Name='Monitor Type';ClassName='Button';Type='Group';Value=''},
    [pscustomobject]@{AutomationId='202';Name='Generic PnP Monitor';ClassName='Static';Type='Text';Value=''},
    [pscustomobject]@{AutomationId='';Name='Monitor Settings';ClassName='Button';Type='Group';Value=''},
    [pscustomobject]@{AutomationId='1003';Name='Screen refresh rate:';ClassName='ComboBox';Type='ComboBox';Value='64 Hertz'})
$facts=Get-AdapterSheetFacts51 $monitor
Check ($facts.Tab -eq 'Monitor' -and $facts.RefreshRate -eq '64 Hertz') 'Selected refresh-rate item is a Monitor tab fact'
$text=Get-AlternativeExplanation51 'Display' $facts 'Advanced Display readiness failed: No verified Settings window'
Check ($text -match 'screen refresh rate setting 64 Hertz' -and $text -match 'generic Windows name') 'Display explanation names the refresh rate the image shows'
$label=$monitor[0..2]+[pscustomobject]@{AutomationId='1003';Name='Screen refresh rate:';ClassName='ComboBox';Type='ComboBox';Value='Screen refresh rate:'}
Check ((Get-AdapterSheetFacts51 $label).RefreshRate -eq '') 'A combo box label is never reported as a refresh rate'
$display=Get-Content -Raw -LiteralPath "$base\Collectors\AdvancedDisplay3.ps1"
$controls=($display -split 'function Get-AdapterSheetControls51')[1] -split 'function ' | Select-Object -First 1
Check ($controls -match 'SelectionPattern' -and $controls -match 'GetSelection\(\)' -and $controls -match 'catch\{\}') 'Drop-down selection is read through SelectionPattern and fails closed'
Check ($controls -notmatch 'Select\(\)|AddToSelection|Expand\(\)|SetValue') 'Reading the selection never changes the display setting'

# --- Activation: the licensing dialog explanation no longer trips the report sanitizer -------------------------------
$licensing=Get-LicensingDialogExplanation52 ([pscustomobject]@{Message='Windows is in Notification mode';Status='Not activated (notification mode)'}) 'Verified utility not found within bounded discovery time'
Check ($licensing -match 'shows only the activation state, not the licensing channel, any key or the Settings page') 'Explanation says what the dialog does not show'
Check ($licensing -notmatch '(?i)\b(serial|uuid|tenant|account|product key|password)\b') 'Explanation contains no word the report sanitizer removes'

# --- Collector host: libraries-loaded marker -------------------------------------------------------------------------
$collector=Get-Content -Raw -LiteralPath "$base\Collectors\Invoke-Collector.ps1"
$marker=$collector.IndexOf("[Console]::Out.WriteLine('LAPTOPSPECS-LIBRARIES-LOADED')")
Check ($marker -gt $collector.IndexOf('$librariesSeconds=$watch.Elapsed.TotalSeconds') -and $marker -gt 0) 'Marker follows library loading'
Check (([regex]::Matches($collector,'LAPTOPSPECS-LIBRARIES-LOADED')).Count -eq 1) 'Marker is printed once per host'

[pscustomobject]@{Suite='Workplace53';Passed=$checks.Count;Checks=$checks}|ConvertTo-Json -Depth 3|Set-Content -LiteralPath $ResultPath -Encoding utf8
"Workplace53: $($checks.Count) checks passed"
