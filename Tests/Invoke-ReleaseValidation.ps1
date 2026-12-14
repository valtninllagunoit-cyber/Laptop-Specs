param(
    [Parameter(Mandatory=$true)][string]$PesterManifest,
    [Parameter(Mandatory=$true)][string]$ResultDirectory
)
$ErrorActionPreference='Stop'
$PesterManifest=(Resolve-Path -LiteralPath $PesterManifest).Path
$manifest=Import-PowerShellDataFile -LiteralPath $PesterManifest
if ([version]$manifest.ModuleVersion -ne [version]'6.2.0') {throw 'Use the pinned Pester 6.2.0 manifest'}
Import-Module $PesterManifest -Force
$null=New-Item -ItemType Directory -Path $ResultDirectory -Force
$results=(Resolve-Path -LiteralPath $ResultDirectory).Path
$config=New-PesterConfiguration
$config.Run.Container=@(
    New-PesterContainer -Path (Join-Path $PSScriptRoot 'ReleaseValidation.Tests.ps1') -Data @{ResultDirectory=$results}
    New-PesterContainer -Path (Join-Path $PSScriptRoot 'Usability164.Tests.ps1') -Data @{ResultDirectory=$results}
)
$config.Run.PassThru=$true
$config.Output.Verbosity='Detailed'
$config.TestResult.Enabled=$true
$config.TestResult.OutputPath=Join-Path $results 'Pester-NUnit.xml'
$result=Invoke-Pester -Configuration $config
[pscustomobject]@{
    PowerShell=$PSVersionTable.PSVersion.ToString();Pester=(Get-Module Pester).Version.ToString()
    Passed=$result.PassedCount;Failed=$result.FailedCount;Skipped=$result.SkippedCount
    NotRun=$result.NotRunCount;Result=$result.Result
} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $results 'Summary.json') -Encoding UTF8
if ($result.Result -ne 'Passed' -or $result.FailedCount -or $result.NotRunCount) {exit 1}
