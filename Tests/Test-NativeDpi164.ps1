param([Parameter(Mandatory=$true)][string]$ResultPath)
$ErrorActionPreference='Stop'
$project=Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $project 'Portable\LAPTOP SPEC\Scripts\InspectionRuntime.psm1') -Global -DisableNameChecking
Initialize-InspectionUi164
$context=[InspectionDesktop164]::InitializeDpi()
$form=New-Object Windows.Forms.Form
Set-InspectionTypography164 $form
$form.Text='v1.6.4 disposable native DPI verification'
$form.ShowInTaskbar=$false
$form.ClientSize=New-Object Drawing.Size 900,350
$grid=New-RetentionSelectionGrid16
$form.Controls.Add($grid)
$null=$grid.Rows.Add($true,'Synthetic GPU device','Hardware','Synthetic development data','Genuine utility label test')
$bitmap=$null
try {
    $form.Show();[Windows.Forms.Application]::DoEvents()
    Set-RetentionMetrics164 $grid
    $dpi=[InspectionDesktop164]::EffectiveDpi($grid)
    $expected=[int][math]::Round(48*$dpi/96)
    if($grid.Font.SizeInPoints -ne 11 -or $grid.RowTemplate.MinimumHeight -ne $expected){throw 'Native DPI layout or point-size baseline is incorrect'}
    $layout=$form.InitialDpiLayout164
    if([math]::Abs($layout.LayoutCompensation-($dpi/[math]::Max(96,$form.DeviceDpi))) -gt 0.01){throw 'Managed/native DPI compensation is incorrect'}
    $width=$form.Width;$height=$form.Height
    Initialize-InspectionFormDpi164 $form
    if($form.Width -ne $width -or $form.Height -ne $height){throw 'DPI normalization was applied twice'}
    $bitmap=New-Object Drawing.Bitmap $form.Width,$form.Height
    $form.DrawToBitmap($bitmap,(New-Object Drawing.Rectangle 0,0,$form.Width,$form.Height))
    $bitmap.Save(($ResultPath+'.png'),[Drawing.Imaging.ImageFormat]::Png)
    [pscustomobject]@{Status='PASS';Runtime=$PSVersionTable.PSVersion.ToString();Context=$context;ManagedDpi=$grid.DeviceDpi;NativeDpi=$dpi;FontPoints=$grid.Font.SizeInPoints;GlyphPixels=[InspectionRetentionCell164]::IndicatorPixels($dpi);MinimumRowHeight=$grid.RowTemplate.MinimumHeight;LayoutCompensation=$layout.LayoutCompensation;RepeatedScalingPrevented=$true;PhysicalInspectionStarted=$false;WindowsSettingsChanged=$false} | ConvertTo-Json | Set-Content -LiteralPath $ResultPath -Encoding UTF8
    Get-Content -LiteralPath $ResultPath
} finally {if($bitmap){$bitmap.Dispose()};$form.Dispose()}
