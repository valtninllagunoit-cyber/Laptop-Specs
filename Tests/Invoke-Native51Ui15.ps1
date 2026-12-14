param([Parameter(Mandatory=$true)][string]$ResultPath)
$env:PSModulePath="$env:WINDIR\System32\WindowsPowerShell\v1.0\Modules;${env:ProgramFiles}\WindowsPowerShell\Modules"
$ErrorActionPreference='Stop'
& (Join-Path $PSScriptRoot 'Architecture-UiSmoke.ps1') -Version15 -ResultPath $ResultPath
