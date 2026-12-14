param(
    [Parameter(Mandatory=$true)][ValidatePattern('^[A-Za-z]$')][string]$DriveLetter,
    [Parameter(Mandatory=$true)][string]$ExpectedVolumeId,
    [Parameter(Mandatory=$true)][string]$ResultDirectory
)
$ErrorActionPreference='Stop'
$volume=Get-Volume -DriveLetter $DriveLetter
$disk=Get-Partition -DriveLetter $DriveLetter | Get-Disk
if($volume.UniqueId -ne $ExpectedVolumeId -or $volume.DriveType -ne 'Removable' -or $disk.BusType -ne 'USB' -or $disk.IsBoot -or $disk.IsSystem) {throw 'Synthetic save target identity is not the expected removable USB'}
$output=[IO.Path]::GetFullPath($ResultDirectory)
if(Test-Path -LiteralPath $output){throw 'Use a fresh local validation receipt directory'}
$null=New-Item -ItemType Directory -Path $output
$root=[IO.Path]::GetFullPath(($DriveLetter+':\LaptopSpecs-SyntheticSave164-'+[guid]::NewGuid().ToString('N')))
$receipt=Join-Path $output 'Synthetic-Usb-Save.json'
$log=Join-Path $output 'Synthetic-Usb-Save.log'
$clock=[Diagnostics.Stopwatch]::StartNew()
try {
    & "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -STA -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'Invoke-Consolidated18Tests.ps1') -BackgroundSave -ResultPath $receipt -FixtureRoot $root *> $log
    if($LASTEXITCODE -ne 0){throw ('Synthetic USB save regression failed. Preserve '+$root+' and inspect '+$log)}
    $result=Get-Content -LiteralPath $receipt -Raw | ConvertFrom-Json
    if($result.Status -ne 'PASS'){throw 'Synthetic USB save receipt did not pass'}
    Copy-Item -LiteralPath $root -Destination (Join-Path $output 'Archived-Synthetic-Workspace') -Recurse
    [pscustomobject]@{Status='PASS';VolumeId=$ExpectedVolumeId;DriveLetter=$DriveLetter;ElapsedSeconds=$clock.Elapsed.TotalSeconds;Checks=$result.Passed;FixtureOnly=$true;PhysicalInspectionStarted=$false;ArchivedLocally=$true} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $output 'USB-Test-Receipt.json') -Encoding UTF8
    # Only this invocation's newly created synthetic fixture may be removed.
    $expectedRoot=$DriveLetter+':\'
    if([IO.Path]::GetDirectoryName($root) -ine $expectedRoot -or [IO.Path]::GetFileName($root) -notmatch '^LaptopSpecs-SyntheticSave164-[a-f0-9]{32}$' -or (Get-Volume -DriveLetter $DriveLetter).UniqueId -ne $ExpectedVolumeId) {throw 'Synthetic workspace cleanup containment/identity check failed'}
    Remove-Item -LiteralPath $root -Recurse -Force
    Get-Content -LiteralPath (Join-Path $output 'USB-Test-Receipt.json')
} catch {Write-Error $_;exit 1}
