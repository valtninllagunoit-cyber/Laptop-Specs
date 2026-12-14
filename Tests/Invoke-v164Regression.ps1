param([Parameter(Mandatory=$true)][string]$PesterManifest,[Parameter(Mandatory=$true)][string]$ResultDirectory)
$ErrorActionPreference='Stop'
$module=(Resolve-Path -LiteralPath $PesterManifest).Path
if(Test-Path -LiteralPath $ResultDirectory){throw 'Use a fresh regression result directory'}
$null=New-Item -ItemType Directory -Path $ResultDirectory
$results=(Resolve-Path -LiteralPath $ResultDirectory).Path
$hostPath=(Get-Process -Id $PID).Path
$runs=@(
    @{Name='Pester';File='Invoke-ReleaseValidation.ps1';Arguments=@('-PesterManifest',$module,'-ResultDirectory',(Join-Path $results 'Pester'))}
    @{Name='Legacy';File='Run-Tests.ps1';Arguments=@()}
    @{Name='Layout';File='Dashboard-Layout.Tests.ps1';Arguments=@()}
    @{Name='Visible';File='Dashboard-Exception.Tests.ps1';Arguments=@('-ResultPath',(Join-Path $results 'Visible.json'))}
    @{Name='NativeDpi';File='Test-NativeDpi164.ps1';Arguments=@('-ResultPath',(Join-Path $results 'NativeDpi.json'))}
    @{Name='GpuEvidence';File='Invoke-GpuEvidence17Tests.ps1';Arguments=@('-ResultPath',(Join-Path $results 'GpuEvidence.json'))}
    @{Name='GpuDispatch';File='Invoke-GpuDispatch22Tests.ps1';Arguments=@('-ResultPath',(Join-Path $results 'GpuDispatch.json'))}
    @{Name='GpuAudit';File='Invoke-GpuAudit20Tests.ps1';Arguments=@('-ResultPath',(Join-Path $results 'GpuAudit.json'))}
    @{Name='EvidencePriority';File='Invoke-EvidencePriority19Tests.ps1';Arguments=@('-ResultPath',(Join-Path $results 'EvidencePriority.json'))}
)
$timings=New-Object 'Collections.Generic.List[object]'
foreach($run in $runs) {
    $watch=[Diagnostics.Stopwatch]::StartNew()
    $arguments=@('-NoProfile','-STA','-ExecutionPolicy','Bypass','-File',(Join-Path $PSScriptRoot $run.File))+$run.Arguments
    & $hostPath @arguments *> (Join-Path $results ($run.Name+'.log'))
    $timings.Add([pscustomobject]@{Suite=$run.Name;ExitCode=$LASTEXITCODE;Seconds=[math]::Round($watch.Elapsed.TotalSeconds,3)})
    $timings | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $results 'Timings.json') -Encoding UTF8
    if($LASTEXITCODE -ne 0){throw ($run.Name+' failed; inspect its regression log. Deployment is blocked.')}
}
[pscustomobject]@{Status='PASS';Runtime=$PSVersionTable.PSVersion.ToString();Suites=$timings.Count;PhysicalInspectionStarted=$false} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $results 'Regression-Summary.json') -Encoding UTF8
Get-Content -LiteralPath (Join-Path $results 'Regression-Summary.json')
