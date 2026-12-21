param([Parameter(Mandatory)][string]$ResultPath)
# Alpha 4.9 replay of the 4.8 workplace battery evidence (5a0000000008, 5a0000000009; Dell Latitude 7420 at 150 %).
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
foreach($file in 'Core','Battery','EvidenceViews15','ScreenshotCapture'){. "$root\scripts\Legacy\Scripts\$file.ps1"}
Initialize-CaptureRuntime
$checks=New-Object 'Collections.Generic.List[string]'
function Check($value,$label){if(!$value){throw $label};$checks.Add($label)}

# Viewer narrowing is kept only when the table and the document fit the visible viewport.
Check (!(Test-BatteryViewportFit15 654 654 623)) '4.8 regression replay: table 31 px wider than the narrowed viewport is rejected'
Check (Test-BatteryViewportFit15 460 623 623) 'Narrowed viewer kept when table and document fit'
Check (!(Test-BatteryViewportFit15 460 700 623)) 'Document overflow rejects narrowing'
Check (!(Test-BatteryViewportFit15 460 460 0)) 'Unknown viewport rejects narrowing'
# The original width yields one horizontal tile for a one-battery table; the 4.8 narrowed width produced two.
Check (@(Get-BatteryTiles15 654 300 623 330 0 | Select-Object -ExpandProperty X -Unique).Count -eq 2) 'Replay: narrowed 4.8 viewport needed two horizontal tiles'
Check (@(Get-BatteryTiles15 460 300 1263 330 0 | Select-Object -ExpandProperty X -Unique).Count -eq 1) 'Original width captures the table in one tile'

# DPI-virtualized canvas: only never-painted (ARGB 0) pixels are removed.
function New-Canvas([int]$Width,[int]$Height,[int]$PaintedWidth,[int]$PaintedHeight){
    $b=New-Object Drawing.Bitmap $Width,$Height,([Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g=[Drawing.Graphics]::FromImage($b);$g.FillRectangle([Drawing.Brushes]::Black,0,0,$PaintedWidth,$PaintedHeight);$g.FillRectangle([Drawing.Brushes]::Teal,20,20,40,10);$g.Dispose();$b
}
$b=New-Canvas 984 555 656 370
$c=[InspectionCapture]::CropUnpainted($b,96,144)
Check ($c.Width -eq 656 -and $c.Height -eq 370) 'Replay 984x555 battery canvas crops to the 656x370 window'
Check ($c.GetPixel(25,25).ToArgb() -eq [Drawing.Color]::Teal.ToArgb() -and $c.GetPixel(655,369).ToArgb() -eq [Drawing.Color]::Black.ToArgb()) 'Painted pixels preserved exactly'
$b.SetPixel(900,100,[Drawing.Color]::White)
Check ([object]::ReferenceEquals([InspectionCapture]::CropUnpainted($b,96,144),$b)) 'Any painted pixel outside the logical area prevents cropping'
$d=New-Canvas 984 555 984 555
Check ([object]::ReferenceEquals([InspectionCapture]::CropUnpainted($d,144,144),$d)) 'DPI-aware window (equal DPI) is never cropped'
Check ([object]::ReferenceEquals([InspectionCapture]::CropUnpainted($d,96,144),$d)) 'Fully painted canvas is never cropped'
$small=New-Canvas 120 120 80 80
Check ([object]::ReferenceEquals([InspectionCapture]::CropUnpainted($small,96,144),$small)) 'Crop never produces an image below the 100 px capture minimum'
foreach($x in $b,$c,$d,$small){$x.Dispose()}
[pscustomobject]@{Passed=$checks.Count;Checks=$checks.ToArray();PowerShell=$PSVersionTable.PSVersion.ToString();Synthetic=$true;Replay='Alpha 4.8 5a0000000008 battery evidence geometry'}|ConvertTo-Json|Set-Content -LiteralPath $ResultPath -Encoding UTF8

