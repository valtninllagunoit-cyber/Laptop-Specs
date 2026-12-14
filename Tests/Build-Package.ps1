# Build a clean portable tree; never package private inspections or test fixtures.
param([switch]$ScreenshotHotfix,[switch]$Phase12,[switch]$Phase13)
$ErrorActionPreference='Stop'
$project=Split-Path $PSScriptRoot -Parent
$source=Join-Path $project 'Portable\LAPTOP SPEC'
$prefix=if ($Phase13) {'Phase13'} elseif ($Phase12) {'Phase12'} else {'Phase11'}
$build=Join-Path $project ('Build\'+$prefix+'-'+[guid]::NewGuid().ToString('N').Substring(0,8))
$destination=Join-Path $build 'LAPTOP SPEC'
$null=New-Item -ItemType Directory -Path $destination -Force
foreach ($directory in @('App','Scripts','Config','Templates')) {
    Copy-Item -LiteralPath (Join-Path $source $directory) -Destination (Join-Path $destination $directory) -Recurse
}
foreach ($directory in @('LAPTOP REPORTS','Logs')) {$null=New-Item -ItemType Directory -Path (Join-Path $destination $directory)}
foreach ($file in @('START_LAPTOP_TEST.bat','README.txt')) {Copy-Item -LiteralPath (Join-Path $source $file) -Destination (Join-Path $destination $file)}
$packageName=if ($Phase13) {'Laptop-Spec-Phase1.3.zip'} elseif ($Phase12) {'Laptop-Spec-Phase1.2.zip'} elseif ($ScreenshotHotfix) {'Laptop-Spec-Phase1.1-Screenshot-Hotfix.zip'} else {'Laptop-Spec-Phase1.1.zip'}
if ($Phase13) {
    $documentation=Join-Path $destination 'Docs';$null=New-Item -ItemType Directory -Path $documentation
    foreach ($document in @('Phase13-Development.md','Phase13-Live-Validation.md')) {Copy-Item -LiteralPath (Join-Path $project ('docs\'+$document)) -Destination (Join-Path $documentation $document)}
}
$zipPath=Join-Path $project $packageName
if (Test-Path -LiteralPath $zipPath) {throw 'Package already exists; refusing to overwrite a previous release.'}
Add-Type -AssemblyName System.IO.Compression,System.IO.Compression.FileSystem
$archiveStream=[IO.File]::Open($zipPath,[IO.FileMode]::CreateNew,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
$created=New-Object IO.Compression.ZipArchive($archiveStream,[IO.Compression.ZipArchiveMode]::Create,$false)
try {
    foreach ($directory in @('Config','Templates','LAPTOP REPORTS','Logs')) {$null=$created.CreateEntry('LAPTOP SPEC/'+$directory+'/')}
    foreach ($file in Get-ChildItem -LiteralPath $destination -Recurse -File) {
        $relative='LAPTOP SPEC/'+$file.FullName.Substring($destination.Length+1).Replace('\','/')
        $entry=$created.CreateEntry($relative,[IO.Compression.CompressionLevel]::Optimal)
        $output=$entry.Open();$input=[IO.File]::OpenRead($file.FullName)
        try {$input.CopyTo($output)} finally {$input.Dispose();$output.Dispose()}
    }
} finally {$created.Dispose();$archiveStream.Dispose()}
$zip=[IO.Compression.ZipFile]::OpenRead($zipPath)
try {
    $expected=@(Get-ChildItem -LiteralPath $destination -Recurse -File)
    $files=@($zip.Entries | Where-Object {!$_.FullName.EndsWith('/')})
    if ($files.Count -ne $expected.Count) {throw 'ZIP file count mismatch'}
    foreach ($file in $expected) {
        $relative='LAPTOP SPEC/'+$file.FullName.Substring($destination.Length+1).Replace('\','/')
        $entry=$zip.GetEntry($relative)
        if (!$entry) {throw "ZIP missing file: $relative"}
        if ($relative -match '/LAPTOP REPORTS/|/Logs/') {throw 'Private inspection or diagnostic files must not be deployed'}
        $stream=$entry.Open();$sha=[Security.Cryptography.SHA256]::Create()
        try {$hash=[BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','')} finally {$stream.Dispose();$sha.Dispose()}
        if ($hash -ne (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash) {throw "ZIP content mismatch: $relative"}
    }
    $packageVersion=if ($Phase13) {'1.3'} elseif ($Phase12) {'1.2'} else {'1.1'}
    $manifest=@("Phase $packageVersion package verified by SHA-256", "ZIP: $zipPath",("Application files: "+$files.Count),'Report and log directories empty. No live inspection, synthetic fixture, or test data included.')+@($zip.Entries | ForEach-Object {$_.FullName})
    $manifestName=if ($Phase13) {'Package-Verification-Phase13.txt'} elseif ($Phase12) {'Package-Verification-Phase12.txt'} elseif ($ScreenshotHotfix) {'Package-Verification-ScreenshotHotfix.txt'} else {'Package-Verification-Phase11.txt'}
    $manifest+=@($expected | ForEach-Object {(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash+' '+$_.FullName.Substring($destination.Length+1)})
    $manifest+=('ZIP SHA-256: '+(Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash)
    $manifest | Set-Content -LiteralPath (Join-Path $project ('docs\'+$manifestName)) -Encoding UTF8
    $manifest
} finally {$zip.Dispose()}
