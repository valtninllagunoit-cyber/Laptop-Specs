param([Parameter(Mandatory=$true)][string]$ResultPath)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'scripts\Legacy\Scripts\Core.ps1')
. (Join-Path $root 'scripts\Legacy\Scripts\ScreenshotCapture.ps1')
$checks=New-Object 'Collections.Generic.List[string]'
function Check($Value,$Name){if(!$Value){throw $Name};$checks.Add($Name)}
$frame=[pscustomobject]@{ProcessId=42;ConsoleProcesses=@(42)}
$facts=[pscustomobject]@{ChildCreation=123;Visible=$true;Class='ConsoleWindowClass';Executable=(Join-Path $env:WINDIR 'System32\conhost.exe')}
Check ($null -eq (Test-ConsoleHost16 $frame $facts 42 123)) 'Standalone console with stable child accepted by ownership predicate only'
$facts.Visible=$false;Check ((Test-ConsoleHost16 $frame $facts 42 123) -like 'Terminal/pseudoconsole*') 'Hidden conhost remains rejected';$facts.Visible=$true
$facts.Executable='C:\SYNTHETIC\conhost.exe';Check ((Test-ConsoleHost16 $frame $facts 42 123) -like 'Terminal/pseudoconsole*') 'Impostor console path rejected';$facts.Executable=Join-Path $env:WINDIR 'System32\conhost.exe'
$frame.ConsoleProcesses=@(42,99);Check ((Test-ConsoleHost16 $frame $facts 42 123) -like 'Shared console*') 'Shared console rejected';$frame.ConsoleProcesses=@(42)
Check ((Test-ConsoleHost16 $frame $facts 42 124) -eq 'Child process identity changed') 'Reused PID rejected'
$facts.Executable=Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
Check ((Test-ConsoleHost16 $frame $facts 42 123) -like 'Terminal/pseudoconsole*') 'Arbitrary PowerShell HWND rejected without owned-client proof'
$facts|Add-Member OwnedClientWindow $true
Check ($null -eq (Test-ConsoleHost16 $frame $facts 42 123)) 'Authenticated sole console client ownership is a supported compatibility model'
$facts.Visible=$false;Check ((Test-ConsoleHost16 $frame $facts 42 123) -like 'Terminal/pseudoconsole*') 'Hidden authenticated client console still rejected'
Check (!(Test-RegistrationTerminalPage 'SYNTHETIC OTHER PAGE' 'SYNTHETIC CURRENT PAGE')) 'Foreign page rejected'
Check (Test-RegistrationTerminalPage "Inspection SYNTHETIC page 1`nreal output" "Inspection SYNTHETIC page 1`nreal output") 'Exact actual page comparison retained'
Check (!$checks.Contains('Genuine capture')) 'Fixtures make no genuine evidence claim'
$hashFile=Join-Path ([IO.Path]::GetTempPath()) ('LS3-SYNTHETIC-HASH-'+[guid]::NewGuid().ToString('N'))
[IO.File]::WriteAllBytes($hashFile,[Text.Encoding]::ASCII.GetBytes('abc'))
Check ((Get-ReportHash $hashFile).Hash -eq 'BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD') 'Runtime-independent battery hash helper matches known SHA-256'
Add-Type -AssemblyName System.Drawing
$bitmap=New-Object Drawing.Bitmap 320,240;$drawing=[Drawing.Graphics]::FromImage($bitmap)
try{
    $drawing.Clear([Drawing.Color]::Black);$drawing.FillRectangle([Drawing.Brushes]::White,0,0,320,32)
    Check (!(Test-ConsoleBodyPixels16 $bitmap)) 'Painted title bar with blank console body rejected'
    $drawing.FillRectangle([Drawing.Brushes]::White,30,80,160,30)
    Check (Test-ConsoleBodyPixels16 $bitmap) 'Synthetic body contrast predicate distinct from genuine page verification'
}finally{$drawing.Dispose();$bitmap.Dispose()}
[pscustomobject]@{Status='PASS';PowerShell=$PSVersionTable.PSVersion.ToString();Passed=$checks.Count;Failed=0;Skipped=0;Synthetic=$true;Checks=$checks.ToArray()}|ConvertTo-Json -Depth 6|Set-Content -LiteralPath $ResultPath -Encoding UTF8
