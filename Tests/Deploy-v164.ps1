param(
    [Parameter(Mandatory=$true)][string]$BuildVerification,
    [Parameter(Mandatory=$true)][string]$ExpectedVolumeId,
    [Parameter(Mandatory=$true)][string]$BaselineInventory,
    [Parameter(Mandatory=$true)][string]$ReceiptPath
)
$ErrorActionPreference='Stop'
$project=Split-Path $PSScriptRoot -Parent
. (Join-Path $project 'Portable\LAPTOP SPEC\Scripts\Core.ps1')
$build=Get-Content -LiteralPath $BuildVerification -Raw | ConvertFrom-Json
if((Get-FileHash -LiteralPath $build.Zip -Algorithm SHA256).Hash -ne $build.SHA256){throw 'ZIP hash mismatch'}
$manifest=Get-Content -LiteralPath (Join-Path $build.Folder 'Package Manifest.json') -Raw | ConvertFrom-Json
if($manifest.Version -ne '1.6.4-rc' -or $manifest.BuildId -notmatch '^[a-f0-9]{8}$'){throw 'Wrong release version or build'}
$null=Assert-PortablePackageIntegrity $build.Folder
$volumes=@(Get-Volume | Where-Object {$_.UniqueId -eq $ExpectedVolumeId -and $_.DriveLetter})
if($volumes.Count -ne 1){throw 'Expected USB volume is missing or ambiguous'}
$volume=$volumes[0]
$disks=@(Get-Partition -DriveLetter $volume.DriveLetter | Get-Disk)
if($disks.Count -ne 1 -or $disks[0].BusType -ne 'USB' -or $disks[0].IsBoot -or $disks[0].IsSystem -or $volume.DriveType -ne 'Removable'){throw 'Target is not the expected removable non-system USB'}
$usbRoot=[string]$volume.DriveLetter+':\'
$destination=Join-Path $usbRoot ('LAPTOP SPEC v1.6.4 - '+$manifest.BuildId)
if(Test-Path -LiteralPath $destination){throw 'Destination already exists; no files were overwritten'}
$expanded=($manifest.Files | Measure-Object Length -Sum).Sum
if($volume.SizeRemaining -lt (1GB+$expanded)){throw 'Insufficient free capacity including report reserve'}
$baseline=Get-Content -LiteralPath $BaselineInventory -Raw | ConvertFrom-Json
function Assert-BaselinePreserved {
    foreach($entry in $baseline.Inventory) {
        $path=Join-Path $usbRoot $entry.Path
        $current=Get-Item -LiteralPath $path -Force
        if($current.PSIsContainer -ne $entry.Directory){throw 'A baseline entry changed type'}
        if(!$entry.Directory -and ($current.Length -ne $entry.Length -or (Get-FileHash -LiteralPath $path).Hash -ne $entry.SHA256 -or $current.LastWriteTimeUtc -ne ([datetime]$entry.LastWriteTimeUtc).ToUniversalTime())){throw 'A pre-existing USB file changed; inspect preservation evidence'}
    }
}
Assert-BaselinePreserved
Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::ExtractToDirectory($build.Zip,$destination)
$null=Assert-PortablePackageIntegrity $destination
$copied=@(Get-ChildItem -LiteralPath $destination -Recurse -File)
if($copied.Count -ne ($manifest.Files.Count+1)){throw 'Unexpected deployment file count'}
foreach($file in $manifest.Files) {
    $target=Join-Path $destination $file.File
    if((Get-FileHash -LiteralPath $target).Hash -ne $file.SHA256){throw 'Deployed manifest hash mismatch'}
}
$launcher=Join-Path $destination 'START_LAPTOP_TEST.bat'
if((Get-Content -LiteralPath $launcher -Raw) -notmatch '%~dp0App\\Launch-Inspection\.ps1'){throw 'Portable launcher path check failed'}
foreach($folder in @('LAPTOP REPORTS','Logs','Config','Templates')) {if(!(Test-Path -LiteralPath (Join-Path $destination $folder) -PathType Container)){throw ('Missing runtime directory '+$folder)}}
Assert-BaselinePreserved
if((Get-Volume -DriveLetter $volume.DriveLetter).UniqueId -ne $ExpectedVolumeId){throw 'USB identity changed during deployment'}
$remaining=(Get-Volume -DriveLetter $volume.DriveLetter).SizeRemaining
[pscustomobject]@{Status='PASS';Version=$manifest.Version;BuildId=$manifest.BuildId;SourceCommit=$manifest.SourceCommit;DriveLetter=[string]$volume.DriveLetter;Label=$volume.FileSystemLabel;VolumeId=$ExpectedVolumeId;FileSystem=$volume.FileSystem;CapacityBytes=$volume.Size;RemainingBytes=$remaining;Destination=$destination;Launcher=$launcher;Zip=$build.Zip;SHA256=$build.SHA256;ManifestFilesVerified=$manifest.Files.Count;TotalFilesCopied=$copied.Count;OriginalEntriesPreserved=$baseline.Inventory.Count;ApplicationLaunched=$false;InspectionStarted=$false} | ConvertTo-Json | Set-Content -LiteralPath $ReceiptPath -Encoding UTF8
Get-Content -LiteralPath $ReceiptPath
