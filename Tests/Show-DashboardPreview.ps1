# UI-only preview. Imports the production view builder, never its inspection workflow.
param([Parameter(Mandatory=$true)][string]$PreviewDirectory)
$ErrorActionPreference='Stop'
$project=Split-Path $PSScriptRoot -Parent
. (Join-Path $project 'Portable\LAPTOP SPEC\Scripts\Core.ps1')
. (Join-Path $project 'Portable\LAPTOP SPEC\App\InspectionDashboard.ps1')
# Reuse the existing synthetic fixture function without running the test suite.
$tokens=$null;$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'Dashboard-Layout.Tests.ps1'),[ref]$tokens,[ref]$errors)
$definition=$ast.Find({param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'New-LayoutRecord'},$true)
if (!$definition -or $errors.Count) {throw 'Synthetic layout fixture unavailable'}
. ([scriptblock]::Create($definition.Extent.Text))
$record=New-LayoutRecord
$values=@{
    SystemInformation=@(@('Manufacturer','HP - synthetic example'),@('Exact model','HP Pavilion Laptop 15-cs2xxx - synthetic example'),@('Product number','Not provided in layout preview'),@('BIOS version','Example firmware (not collected)'),@('Inspection origin','SYNTHETIC UI FIXTURE'),@('Functional tests','Not performed'))
    CPU=@(@('Exact processor','Intel(R) Core(TM) i7-8565U CPU @ 1.80GHz'),@('Manufacturer','GenuineIntel (example)'),@('Physical cores','4 (synthetic example)'),@('Logical processors','8 (synthetic example)'),@('Clock interpretation','Reported example; no live query'),@('Verification','Not independently verified; layout fixture'))
    Memory=@(@('Installed RAM','16 GiB - synthetic example'),@('RAM type','DDR4 - synthetic example'),@('Configured speed','2400 MHz per module'),@('Module capacities','8 GiB + 8 GiB'),@('Module count','2'),@('Usable RAM','15.89 GiB example; hardware reservations are not a defect'),@('Firmware slot data','Not collected in this preview'),@('Upgradeability','REQUIRES MANUFACTURER VERIFICATION'))
    Storage=@(@('Internal SSD','Samsung SSD 860 EVO 500GB'),@('Exact byte capacity','500107862016 bytes - synthetic example'),@('Decimal / binary capacity','500.11 GB / 465.76 GiB'),@('Media / interface','SSD / SATA (example only)'),@('Windows installation disk','Disk 0; C: - synthetic mapping'),@('External-device handling','Not tested; no devices queried'))
    GPU=@(@('Physical adapter 1','Intel(R) UHD Graphics 620'),@('Physical adapter 2','NVIDIA GeForce MX250'),@('Integrated / dedicated','REQUIRES VERIFICATION; not guessed from model names'),@('Virtual / remote displays','Virtual Desktop Monitor - synthetic example'),@('Driver status','Not collected'),@('Evidence status','Placeholder only; no captured graphics screenshot'))
    Battery=@(@('Manufacturer','Example battery vendor'),@('Design capacity','35199 mWh - synthetic example'),@('Full-charge capacity','35199 mWh - synthetic example'),@('Calculated capacity health','100% example; not a runtime test'),@('Reported cycle count','0 - requires independent verification'),@('Native evidence','Not generated or opened by preview'))
}
foreach ($category in $values.Keys) {
    $fields=@($record.ReviewFields | Where-Object {$_.Category -eq $category})
    for ($i=0;$i -lt [math]::Min($fields.Count,$values[$category].Count);$i++) {
        $fields[$i].Label=$values[$category][$i][0];$fields[$i].Value=$values[$category][$i][1];$fields[$i].ReportedValue=$fields[$i].Value
        $fields[$i].VerificationNote='Synthetic UI example; not a hardware observation'
    }
}
$null=New-Item -ItemType Directory -Force -Path $PreviewDirectory
$record | ConvertTo-Json -Depth 15 | Set-Content -LiteralPath (Join-Path $PreviewDirectory 'SyntheticRecord.json') -Encoding UTF8
# Deliberately plain layout artwork. It does not impersonate a Windows utility.
Add-Type -AssemblyName System.Drawing,System.Windows.Forms
$placeholder=New-Object Drawing.Bitmap 1000,600;$graphics=[Drawing.Graphics]::FromImage($placeholder);$font=New-Object Drawing.Font 'Segoe UI',25
try {
    $graphics.Clear([Drawing.Color]::AliceBlue)
    $graphics.DrawString("SYNTHETIC IMAGE PREVIEW`r`nSYNTHETIC TEST DATA`r`n`r`nNOT A WINDOWS SCREENSHOT",$font,[Drawing.Brushes]::Navy,45,90)
    $placeholder.Save((Join-Path $PreviewDirectory 'LayoutPlaceholder.png'),[Drawing.Imaging.ImageFormat]::Png)
} finally {$graphics.Dispose();$font.Dispose()}
$working=[Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$view=New-InspectionDashboardView $record ([math]::Min(1320,$working.Width-50)) ([math]::Min(950,$working.Height-70))
$form=$view.Form;$form.Text='CORRECTED DASHBOARD - SYNTHETIC IMAGE PREVIEW - Phase 1.3'
$view.Header.Text="SYNTHETIC IMAGE PREVIEW - NOT A LIVE INSPECTION`r`nUpdated adaptive panel heights, 40/60 columns, wrapped values and fixed approval footer.`r`nImages are labeled layout placeholders. Hardware collection, capture, approval and saving are disabled. Resize and scroll freely."
foreach ($category in $view.Cards.Keys) {
    $card=$view.Cards[$category];$card.Retry.Enabled=$false;$card.Manual.Enabled=$false
    $card.HasEvidence=$category -in @('CPU','Storage','GPU')
    if ($card.HasEvidence) {
        $card.Picture.Image=New-Object Drawing.Bitmap $placeholder;$card.NativePreview.Visible=$false
        $card.Status.Text='SYNTHETIC IMAGE PREVIEW - not a captured screenshot'
        $card.Enlarge.Add_Click(({
            $gallery=New-Object Windows.Forms.Form;$gallery.Text='Synthetic layout placeholder - enlargement preview';$gallery.Size=New-Object Drawing.Size 1000,700
            $picture=New-Object Windows.Forms.PictureBox;$picture.Dock='Fill';$picture.SizeMode='Zoom';$picture.Image=New-Object Drawing.Bitmap $placeholder;$gallery.Controls.Add($picture)
            try {$null=$gallery.ShowDialog($form)} finally {$picture.Image.Dispose();$gallery.Dispose()}
        }).GetNewClosure())
    } else {
        $card.Picture.Visible=$false;$card.NativePreview.Visible=$true;$card.NativePreview.Text='No screenshot in this synthetic category. This tests the compact evidence layout.'
        $card.Status.Text='SYNTHETIC / NO SCREENSHOT - no utility or hardware queried';$card.Enlarge.Enabled=$false
    }
}
$view.Consent.Enabled=$false;$view.Save.Enabled=$false;$view.Retry.Enabled=$false
$view.Edit.Add_Click({$view.Cards.SystemInformation.Grid.Focus() | Out-Null})
$form.Add_Shown({& $view.Resize})
# Render only our synthetic form for local visual QA; this is not desktop capture.
$renderTimer=New-Object Windows.Forms.Timer;$renderTimer.Interval=600
$renderTimer.Add_Tick({
    $renderTimer.Stop()
    try {
        if ($view.LayoutDirty -or $view.LayoutBusy) {$renderTimer.Start();return}
        $view.Scroll.AutoScrollPosition=New-Object Drawing.Point 0,([math]::Max(0,$view.Cards.CPU.Group.Top-8))
        $bitmap=New-Object Drawing.Bitmap $form.Width,$form.Height
        try {$form.DrawToBitmap($bitmap,(New-Object Drawing.Rectangle 0,0,$bitmap.Width,$bitmap.Height));$bitmap.Save((Join-Path $PreviewDirectory 'SyntheticPreview.render.png'),[Drawing.Imaging.ImageFormat]::Png)} finally {$bitmap.Dispose()}
        [pscustomobject]@{Visible=$form.Visible;ClientWidth=$form.ClientSize.Width;ClientHeight=$form.ClientSize.Height;LayoutFailed=$view.LayoutFailed;Errors=@($view.LayoutErrors.ToArray());ImageKind='SYNTHETIC IMAGE PREVIEW';RenderedOwnFormOnly=$true} | ConvertTo-Json | Set-Content (Join-Path $PreviewDirectory 'VisiblePreview.json') -Encoding UTF8
    } catch {Stop-DashboardLayout $view 'Preview render' $_}
})
$form.Add_Shown({$renderTimer.Start()})
try {
    & $view.Resize
    $sourceStream=[IO.File]::OpenRead((Join-Path $project 'Portable\LAPTOP SPEC\App\InspectionDashboard.ps1'));$sha=[Security.Cryptography.SHA256]::Create()
    try {$sourceHash=[BitConverter]::ToString($sha.ComputeHash($sourceStream)).Replace('-','')} finally {$sourceStream.Dispose();$sha.Dispose()}
    [pscustomobject]@{PreviewOnly=$true;SourceSHA256=$sourceHash;Runtime=$PSVersionTable.PSVersion.ToString();CreatedAt=(Get-Date).ToString('o')} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $PreviewDirectory 'PreviewInfo.json') -Encoding UTF8
    [Windows.Forms.Application]::Run($form)
} finally {
    foreach ($card in $view.Cards.Values) {if ($card.Picture.Image) {$card.Picture.Image.Dispose()}}
    $renderTimer.Dispose();$placeholder.Dispose();$form.Dispose()
}
