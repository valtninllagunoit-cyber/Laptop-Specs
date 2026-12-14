# Explicit technician launcher for the approved CPU-only test. Never elevates itself.
$ErrorActionPreference='Stop'
$identity=[Security.Principal.WindowsIdentity]::GetCurrent()
try {$principal=New-Object Security.Principal.WindowsPrincipal $identity;$admin=$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)} finally {$identity.Dispose()}
if (!$admin) {Write-Host 'CPU probe NOT started. Close this window, right-click RUN_APPROVED_CPU_PROBE.cmd and choose Run as administrator.' -ForegroundColor Yellow;exit 1}
$project=Split-Path $PSScriptRoot -Parent
$run=Join-Path $project ('Samples\TaskManagerCPUElevated-'+[guid]::NewGuid().ToString('N').Substring(0,8))
$null=New-Item -ItemType Directory -Path $run
Write-Host ('CPU-only test output: '+$run)
Write-Host 'Keep Task Manager open. This test does not run a full inspection. Image retention requires your review.'
try {
    & (Join-Path $PSScriptRoot 'Invoke-TaskManagerCpuProbe.ps1') -RunDirectory $run
    $result=Get-Content -LiteralPath (Join-Path $run 'Result.json') -Raw | ConvertFrom-Json
    Write-Host ('CPU probe result: '+$result.Status)
    if ($result.Reason) {Write-Host $result.Reason -ForegroundColor Yellow}
} catch {Write-Host ('CPU probe failed: '+$_.Exception.Message) -ForegroundColor Red}
