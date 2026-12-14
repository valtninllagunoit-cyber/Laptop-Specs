param([string]$OutputDirectory)
$ErrorActionPreference='Stop';$root=Join-Path (Split-Path $PSScriptRoot -Parent) 'Portable\LAPTOP SPEC\Scripts';. (Join-Path $root 'Core.ps1');. (Join-Path $root 'ScreenshotCapture.ps1');Initialize-CaptureRuntime
$p=Open-ScreenshotUtility (Get-Phase12Targets | Where-Object {$_.Category -eq 'SystemInformation'}) '' ''
$context=@{ExpectedProcessId=$p.Id;ExpectedCreated=[InspectionCapture]::ProcessCreation($p.Id)}
try {
 $w=Wait-OwnedUtility 'SystemInformation' $context 10;$w=Restore-VerifiedUtility 'SystemInformation' $w
 Select-UtilityEvidencePage ([IntPtr]$w.Handle) 'SystemInformation' @{}
 Start-Sleep -Milliseconds 700
 $s=Get-AutomaticReadiness ([IntPtr]$w.Handle)
 Initialize-Accessibility13
 $nodes=@([InspectionAccessibility]::Nodes([IntPtr]$w.Handle) | Where-Object {$_.Name -match 'System Summary|System Manufacturer|System Model|Processor|BIOS|Installed Physical Memory'} | Select-Object Name,Role,State)
 [pscustomobject]@{Window=$w;TargetIntegrity=[InspectionCapture]::Integrity($p.Id);SelfIntegrity=[InspectionCapture]::Integrity($PID);SelectedNames=$s.SelectedNames;SummarySelected=$s.SummarySelected;HasDataControl=$s.HasDataControl;FullLegacyReady=(Test-AutomaticScreenshotContent 'SystemInformation' $s.Text $null);MSAANodes=$nodes;Text=$s.Text} | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $OutputDirectory 'SystemInfoReadiness.json') -Encoding UTF8
} finally {$null=$p.CloseMainWindow()}
