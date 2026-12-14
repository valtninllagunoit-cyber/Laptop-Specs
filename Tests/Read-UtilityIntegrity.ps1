param([int]$TargetProcessId,[string]$OutputFile)
$ErrorActionPreference='Stop';. (Join-Path (Split-Path $PSScriptRoot -Parent) 'Portable\LAPTOP SPEC\Scripts\ScreenshotCapture.ps1');Initialize-CaptureRuntime
[pscustomobject]@{ProcessId=$TargetProcessId;Executable=[InspectionCapture]::ProcessImage($TargetProcessId);TargetIntegrity=[InspectionCapture]::Integrity($TargetProcessId);CollectorIntegrity=[InspectionCapture]::Integrity($PID)} | ConvertTo-Json | Set-Content -LiteralPath $OutputFile -Encoding UTF8
