param([Parameter(Mandatory)][ValidatePattern('^[a-f0-9]{8}$')][string]$Revision)
$ErrorActionPreference='Stop'
$release=(Resolve-Path (Join-Path $PSScriptRoot "..\Build\V2-Alpha54-Quick-$Revision")).Path
$receipt=Get-Content -LiteralPath "$release\Release-Verification.json" -Raw | ConvertFrom-Json
if ($receipt.Revision -ne $Revision -or $receipt.ZIPRoundTrip -ne 'PASS' -or
    (Get-FileHash -LiteralPath $receipt.ZIP).Hash -ne $receipt.SHA256) {throw 'Release verification failed'}
$dest=Join-Path $release 'START Laptop Specs 5.4.exe'
if(Test-Path -LiteralPath $dest){throw 'Launcher already exists'}
$app=Join-Path $release 'zip-verification'
$folder="Laptop Specs Alpha 5.4 - $Revision"
$manifest=(Get-FileHash -LiteralPath "$app\Package Manifest.json").Hash
$binary=(Get-FileHash -LiteralPath "$app\LaptopSpecs.exe").Hash
$main=(Get-FileHash -LiteralPath "$app\LaptopSpecs.dll").Hash
$core=(Get-FileHash -LiteralPath "$app\LaptopSpecs.Core.dll").Hash
$config=Join-Path $release 'Release.cs'
@"
using System.Reflection;
[assembly: AssemblyTitle("Laptop Specs")]
[assembly: AssemblyDescription("Launch Laptop Specs Alpha 5.4 - $Revision")]
[assembly: AssemblyVersion("2.0.0.54")]
internal static class Release {
    internal const string Folder = "$folder";
    internal const string ManifestHash = "$manifest";
    internal const string AppHash = "$binary";
    internal const string MainHash = "$main";
    internal const string CoreHash = "$core";
}
"@ | Set-Content -LiteralPath $config -Encoding ascii

# A single PNG-compressed Windows icon. No icon or configuration files travel separately.
Add-Type -AssemblyName System.Drawing
$bitmap=[Drawing.Bitmap]::new(128,128)
$g=[Drawing.Graphics]::FromImage($bitmap)
$pen=[Drawing.Pen]::new([Drawing.Color]::FromArgb(100,252,218),9)
$brush=[Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(17,53,71))
$png=[IO.MemoryStream]::new()
try {
    $g.SmoothingMode='AntiAlias'
    $g.FillRectangle($brush,9,15,110,83)
    $g.DrawRectangle([Drawing.Pens]::White,16,22,96,68)
    $g.DrawLines($pen,[Drawing.Point[]]@([Drawing.Point]::new(37,55),[Drawing.Point]::new(56,72),[Drawing.Point]::new(91,38)))
    $g.FillRectangle($brush,1,101,126,12)
    $bitmap.Save($png,[Drawing.Imaging.ImageFormat]::Png)
    $icon=Join-Path $release 'Laptop.ico'
    $writer=[IO.BinaryWriter]::new([IO.File]::Create($icon))
    try {
        $writer.Write([byte[]]@(0,0,1,0,1,0,128,128,0,0,1,0,32,0))
        $writer.Write([int]$png.Length)
        $writer.Write([int]22)
        $writer.Write($png.ToArray())
    } finally {$writer.Dispose()}
} finally {$png.Dispose();$brush.Dispose();$pen.Dispose();$g.Dispose();$bitmap.Dispose()}
& "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:winexe /platform:x64 /optimize+ /reference:System.Windows.Forms.dll /reference:System.Drawing.dll "/out:$dest" "/win32icon:$icon" "$PSScriptRoot\QuickUsbLauncher.cs" $config
if($LASTEXITCODE -ne 0){throw 'USB launcher compilation failed'}
Get-FileHash -LiteralPath $dest | Format-List Hash,Path
