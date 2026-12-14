param([Parameter(Mandatory=$true)][string]$BuildVerification)
$ErrorActionPreference='Stop';$project=Split-Path $PSScriptRoot -Parent
. (Join-Path $project 'Portable\LAPTOP SPEC\Scripts\Core.ps1')
$build=Get-Content -LiteralPath $BuildVerification -Raw | ConvertFrom-Json
if ((Get-ReportHash $build.Zip).Hash -ne $build.SHA256) {throw 'Candidate ZIP changed before relocation validation'}
$root=Join-Path $project ('Samples\Portable path '+[char]0x68c0+'-'+[guid]::NewGuid().ToString('N').Substring(0,8))
$destination=Join-Path $root 'LAPTOP SPEC'
Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::ExtractToDirectory($build.Zip,$destination)
$version=Assert-PortablePackageIntegrity $destination
if (@(Get-ChildItem -LiteralPath (Join-Path $destination 'LAPTOP REPORTS') -Recurse -File).Count -or @(Get-ChildItem -LiteralPath (Join-Path $destination 'Logs') -Recurse -File).Count) {throw 'Release candidate contains private evidence or logs'}
if (Test-Path -LiteralPath (Join-Path $destination 'Tests')) {throw 'Development probes must not ship'}
$validation=Join-Path $destination 'Logs\Launcher limited validation'
& "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -STA -ExecutionPolicy Bypass -File (Join-Path $destination 'App\Launch-Inspection.ps1') -Limited -ValidateOnly -ValidationDirectory $validation
if ($LASTEXITCODE -ne 0) {throw 'Relocated packaged launcher failed in validation-only limited mode'}
$token=Get-Content -LiteralPath (Join-Path $validation 'Launcher Validation.json') -Raw | ConvertFrom-Json
if ($token.HardwareCollectionStarted -or !$token.PowerShell.StartsWith('5.1')) {throw 'Launcher validation started collection or selected the wrong runtime'}
$result=[pscustomobject]@{Status='PASS';PackageVersion=$version;RelocatedFolder=$destination;SpacesAndUnicode=$true;PackageFilesVerified=$true;PrivateReportFilesShipped=0;DevelopmentProbesShipped=$false;LauncherRuntime=$token.PowerShell;ParentPrivilege=$token.Privilege.Level;WorkerPrivilege=$token.WorkerPrivilege.Level;FullInspectionRun=$false;PhysicalUsbTest=$false;ElevationInteraction=$false}
$result | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path (Split-Path $BuildVerification -Parent) 'Relocation Verification.json') -Encoding UTF8
$result | ConvertTo-Json -Depth 4
