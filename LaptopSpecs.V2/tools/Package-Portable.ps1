param([Parameter(Mandatory)][ValidatePattern('^[a-f0-9]{8}$')][string]$Revision)
$ErrorActionPreference='Stop'
$repo=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$release=(Resolve-Path -LiteralPath (Join-Path $repo "Build\V2-Alpha54-Quick-$Revision")).Path
if(Test-Path -LiteralPath "$release\Portable"){throw 'Portable package already exists'}
& "$repo\tools\Build-QuickUsbLauncher.ps1" -Revision $Revision
$folder="Laptop Specs Alpha 5.4 - $Revision"
$stage=New-Item -ItemType Directory -Path "$release\Portable"
Copy-Item -LiteralPath "$release\START Laptop Specs 5.4.exe" -Destination $stage.FullName
Copy-Item -LiteralPath "$release\zip-verification" -Destination "$stage\$folder" -Recurse
$inventory=@(Get-ChildItem $stage.FullName -Recurse -File -Force|Sort-Object FullName|ForEach-Object {
    [pscustomobject]@{File=[IO.Path]::GetRelativePath($stage.FullName,$_.FullName);Length=$_.Length;SHA256=(Get-FileHash -LiteralPath $_.FullName).Hash}
})
$inventory|ConvertTo-Json|Set-Content -LiteralPath "$release\Portable-Manifest.json" -Encoding utf8
$zip="$release\Laptop-Specs-Alpha-5.4-$Revision-Portable-win-x64.zip"
[IO.Compression.ZipFile]::CreateFromDirectory($stage.FullName,$zip)
$out="$release\Portable-Verified"
if(Test-Path -LiteralPath $out){throw 'Verification path already exists'}
[IO.Compression.ZipFile]::ExtractToDirectory($zip,$out)
if(@(Get-ChildItem -LiteralPath $out -Recurse -Force -File).Count -ne $inventory.Count){throw 'Extra portable files'}
foreach($row in $inventory){
    $file=Get-Item -LiteralPath (Join-Path $out $row.File)
    if($file.Length -ne $row.Length -or (Get-FileHash -LiteralPath $file.FullName).Hash -ne $row.SHA256){throw 'Portable file mismatch'}
}
$p=Start-Process -FilePath "$out\START Laptop Specs 5.4.exe" -ArgumentList '--verify-package' -WorkingDirectory $release -WindowStyle Hidden -PassThru
if(!$p.WaitForExit(130000) -or $p.ExitCode -ne 0){throw 'Root launcher verification failed'}
$hash=(Get-FileHash -LiteralPath $zip).Hash
"$hash  $([IO.Path]::GetFileName($zip))"|Set-Content -LiteralPath "$zip.sha256" -Encoding ascii
$receipt=[pscustomobject]@{Revision=$Revision;ZIP=$zip;Length=(Get-Item -LiteralPath $zip).Length;SHA256=$hash;Verified=$inventory.Count;Launcher='PASS';USBModified=$false;InspectionStarted=$false}
$receipt|ConvertTo-Json|Set-Content -LiteralPath "$release\Portable-Verification.json"
$receipt|ConvertTo-Json
