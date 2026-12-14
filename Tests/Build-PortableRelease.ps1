# Local release candidate only. Never reads or deploys physical inspection media.
param([string]$Version='1.5-rc')
$ErrorActionPreference='Stop'
$project=Split-Path $PSScriptRoot -Parent;$source=Join-Path $project 'Portable\LAPTOP SPEC'
. (Join-Path $source 'Scripts\Core.ps1')
if ($Version -notmatch '^[a-zA-Z0-9.-]+$') {throw 'Invalid package version'}
$id=[guid]::NewGuid().ToString('N').Substring(0,8);$build=Join-Path $project ('Build\Release-'+$id);$destination=Join-Path $build 'LAPTOP SPEC'
$null=New-Item -ItemType Directory -Path $destination
foreach ($folder in @('App','Scripts','Config','Templates')) {
    $null=New-Item -ItemType Directory -Path (Join-Path $destination $folder)
    foreach ($file in Get-ChildItem -LiteralPath (Join-Path $source $folder) -Recurse -File) {
        Assert-NoRedirection $file.FullName
        $relative=$file.FullName.Substring($source.Length+1)
        if ($file.Extension -notin @('.ps1','.psm1','.cs','.json','.txt','.html','.md')) {throw ('Unexpected runtime package file: '+$relative)}
        $target=Resolve-ReportPath $destination $relative;$null=New-Item -ItemType Directory -Force -Path (Split-Path $target -Parent);[IO.File]::Copy($file.FullName,$target,$false)
    }
}
foreach ($name in @('START_LAPTOP_TEST.bat','README.txt')) {[IO.File]::Copy((Join-Path $source $name),(Join-Path $destination $name),$false)}
foreach ($name in @('LAPTOP REPORTS','Logs','Docs')) {$null=New-Item -ItemType Directory -Path (Join-Path $destination $name)}
$guide=if($Version -like '1.5*'){'Version-1.5-Operation.md'}else{'Portable-Architecture-Implementation.md'}
if($Version -eq '1.6.4-rc'){$guide='v1.6.4-Operation.md'}
[IO.File]::Copy((Join-Path $project ('docs\'+$guide)),(Join-Path $destination 'Docs\Operation-and-Validation.md'),$false)
if ($Version -match '^(1\.6\.[1234])(?:-|$)') {
    [IO.File]::Copy((Join-Path $project ('docs\v'+$Matches[1]+'-Release-Notes.md')),(Join-Path $destination 'Docs\Release-Notes.md'),$false)
}
if ($Version -eq '1.6.4-rc') {
    [IO.File]::Copy((Join-Path $project 'docs\v1.6.4-Physical-Retest-Checklist.md'),(Join-Path $destination 'Docs\Physical-Retest-Checklist.md'),$false)
}
$inventory=@(Get-ChildItem -LiteralPath $destination -Recurse -File | ForEach-Object {[pscustomobject]@{File=$_.FullName.Substring($destination.Length+1).Replace('\','/');Length=$_.Length;SHA256=(Get-ReportHash $_.FullName).Hash}})
$manifest=[pscustomobject]@{Version=$Version;Algorithm='SHA-256';BuildId=$id;Runtime='Built-in Windows PowerShell 5.1 / .NET; no installation';Compatibility='Windows 10/11 target; physical multi-laptop and USB validation pending';Files=$inventory}
if($Version -eq '1.6.4-rc'){$manifest.Runtime='Built-in Windows PowerShell 5.1 / .NET Framework 4.7+; no development modules or installation'}
$sourceCommit=& git -C $project rev-parse HEAD 2>$null
if($LASTEXITCODE -eq 0 -and $sourceCommit -match '^[a-f0-9]{40}$') {$manifest | Add-Member SourceCommit $sourceCommit}
elseif($Version -eq '1.6.4-rc') {throw 'A local source commit is required before packaging'}
$null=Write-ReportText $destination 'Package Manifest.json' ($manifest | ConvertTo-Json -Depth 5)
$null=Assert-PortablePackageIntegrity $destination
$zip=Join-Path $build ('Laptop-Spec-'+$Version+'.zip')
Add-Type -AssemblyName System.IO.Compression,System.IO.Compression.FileSystem
$zipStream=[IO.File]::Open($zip,[IO.FileMode]::CreateNew,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
$created=New-Object IO.Compression.ZipArchive $zipStream,([IO.Compression.ZipArchiveMode]::Create),$false
try {
    foreach ($folder in @('Config','Templates','LAPTOP REPORTS','Logs')) {$null=$created.CreateEntry($folder+'/')}
    foreach ($file in Get-ChildItem -LiteralPath $destination -Recurse -File) {
        $relative=$file.FullName.Substring($destination.Length+1).Replace('\','/');$entry=$created.CreateEntry($relative,[IO.Compression.CompressionLevel]::Optimal)
        $input=[IO.File]::OpenRead($file.FullName);$output=$entry.Open()
        try {$input.CopyTo($output)} finally {$input.Dispose();$output.Dispose()}
    }
} finally {$created.Dispose();$zipStream.Dispose()}
$archive=[IO.Compression.ZipFile]::OpenRead($zip)
try {
    foreach ($file in Get-ChildItem -LiteralPath $destination -Recurse -File) {
        $relative=$file.FullName.Substring($destination.Length+1).Replace('\','/');$entry=$archive.GetEntry($relative)
        if (!$entry) {throw ('ZIP missing: '+$relative)}
        $stream=$entry.Open();$sha=[Security.Cryptography.SHA256]::Create()
        try {$hash=[BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','')} finally {$stream.Dispose();$sha.Dispose()}
        if ($hash -ne (Get-ReportHash $file.FullName).Hash) {throw 'ZIP hash mismatch'}
    }
} finally {$archive.Dispose()}
[pscustomobject]@{Folder=$destination;Zip=$zip;SHA256=(Get-ReportHash $zip).Hash;Files=$inventory.Count;PhysicalUsbDeployed=$false} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $build 'Build Verification.json') -Encoding UTF8
Get-Content -LiteralPath (Join-Path $build 'Build Verification.json')
