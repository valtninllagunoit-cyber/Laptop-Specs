$env:PSModulePath="$env:WINDIR\System32\WindowsPowerShell\v1.0\Modules;${env:ProgramFiles}\WindowsPowerShell\Modules"
$ErrorActionPreference='Stop'
try {& (Join-Path $PSScriptRoot 'Run-Tests.ps1');Write-Output 'SUITE_RETURNED'} catch {Write-Output $_.Exception.ToString();Write-Output $_.ScriptStackTrace;exit 1}
