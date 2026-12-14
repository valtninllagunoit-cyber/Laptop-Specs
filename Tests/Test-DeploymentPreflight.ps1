param(
    [Parameter(Mandatory=$true)][string]$Zip,
    [Parameter(Mandatory=$true)][ValidatePattern('^[0-9a-fA-F]{64}$')][string]$ExpectedSha256,
    [ValidatePattern('^[A-Za-z]$')][string]$DriveLetter
)
$ErrorActionPreference='Stop'
$path=(Resolve-Path -LiteralPath $Zip).Path
$hash=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
if ($hash -ne $ExpectedSha256) {throw 'Candidate ZIP SHA-256 mismatch'}
Add-Type -AssemblyName System.IO.Compression,System.IO.Compression.FileSystem
$archive=[IO.Compression.ZipFile]::OpenRead($path)
try {
    $entries=@{}
    foreach ($entry in $archive.Entries) {
        $name=$entry.FullName
        if ($name -notmatch '^[A-Za-z0-9 ._/-]+$' -or $name.StartsWith('/') -or $name -match '(^|/)\.{1,2}(/|$)|//') {throw "Unsafe ZIP path: $name"}
        if ($entries.ContainsKey($name)) {throw "Duplicate ZIP path: $name"}
        $entries[$name]=$entry
    }
    function Read-Entry($Name) {
        if (!$entries.ContainsKey($Name)) {throw "Missing package entry: $Name"}
        $reader=[IO.StreamReader]::new($entries[$Name].Open())
        try {$reader.ReadToEnd()} finally {$reader.Dispose()}
    }
    $manifest=Read-Entry 'Package Manifest.json'|ConvertFrom-Json
    if ($manifest.Algorithm -ne 'SHA-256' -or $manifest.BuildId -notmatch '^[a-f0-9]{8}$' -or $manifest.Version -notmatch '^\d+\.\d+(?:\.\d+)?(?:-rc)?$' -or !@($manifest.Files).Count) {throw 'Invalid package manifest'}
    $listed=@{}
    foreach ($file in $manifest.Files) {
        if ($listed.ContainsKey($file.File)) {throw "Duplicate manifest file: $($file.File)"}
        $listed[$file.File]=$true
        $entry=$entries[$file.File]
        if (!$entry -or $entry.Length -ne $file.Length) {throw "Missing or wrong length: $($file.File)"}
        $stream=$entry.Open()
        try {
            if ((Get-FileHash -InputStream $stream -Algorithm SHA256).Hash -ne $file.SHA256) {throw "Hash mismatch: $($file.File)"}
        } finally {$stream.Dispose()}
    }
    foreach ($name in $entries.Keys) {
        if (!$name.EndsWith('/') -and $name -ne 'Package Manifest.json' -and !$listed.ContainsKey($name)) {throw "Unlisted ZIP file: $name"}
        if ($name -match '(?i)(^|/)(Tests|Pester|\.git)(/|\.|$)|^(Logs|LAPTOP REPORTS)/.+') {throw "Development or inspection material in ZIP: $name"}
    }
    foreach ($required in @('START_LAPTOP_TEST.bat','App/Launch-Inspection.ps1','App/Start-Inspection.ps1','Scripts/InspectionRuntime.psm1','Scripts/BackgroundSave16.ps1','Docs/Release-Notes.md')) {
        if (!$listed.ContainsKey($required)) {throw "Missing runtime file: $required"}
    }
    $launcher=Read-Entry 'START_LAPTOP_TEST.bat'
    if ($launcher -notmatch 'WindowsPowerShell\\v1\.0\\powershell\.exe' -or $launcher -notmatch '%~dp0App\\Launch-Inspection\.ps1') {throw 'Launcher does not resolve the bundled PowerShell entry point'}
    foreach ($name in $listed.Keys | Where-Object {$_ -match '\.ps(m)?1$'}) {
        $source=Read-Entry $name
        if ($source -match '(?i)OneDrive|C:\\Users\\|(?:Import-Module|#requires[^\r\n]+)\s+Pester\b') {throw "Development dependency: $name"}
        $tokens=$null;$errors=$null
        $null=[Management.Automation.Language.Parser]::ParseInput($source,[ref]$tokens,[ref]$errors)
        if ($errors.Count) {throw "Runtime script parse error: $name"}
    }
    $expandedBytes=($archive.Entries | Measure-Object Length -Sum).Sum
} finally {$archive.Dispose()}

$reserve=[long]$expandedBytes+1GB
$volumes=@(foreach ($disk in Get-Disk | Where-Object BusType -eq USB) {
    foreach ($partition in Get-Partition -DiskNumber $disk.Number | Where-Object DriveLetter) {
        if ($DriveLetter -and $partition.DriveLetter -ine $DriveLetter) {continue}
        $volume=Get-Volume -DriveLetter $partition.DriveLetter
        $root=[string]$partition.DriveLetter+':\'
        $destination=Join-Path $root ('LAPTOP SPEC v'+($manifest.Version -replace '-rc$','')+' - '+$manifest.BuildId)
        [pscustomobject]@{
            Drive=$root;FileSystem=$volume.FileSystem;FreeBytes=$volume.SizeRemaining;RequiredBytes=$reserve
            ProposedDestination=$destination;HasSpace=($volume.SizeRemaining -ge $reserve)
            DestinationAvailable=!(Test-Path -LiteralPath $destination)
        }
    }
})
if ($DriveLetter -and !$volumes.Count) {throw 'Requested volume was not identified as a mounted USB disk'}
[pscustomobject]@{Build=$manifest.BuildId;Version=$manifest.Version;SHA256=$hash;ManifestFiles=$listed.Count;PackageVerified=$true;UsbVolumes=$volumes;UsbWritten=$false}
