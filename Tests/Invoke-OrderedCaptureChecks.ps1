param([string]$RootDirectory)
$ErrorActionPreference='Stop'
$project=Split-Path $PSScriptRoot -Parent
$null=New-Item -ItemType Directory -Force -Path $RootDirectory
$results=@()
foreach ($category in @('CPU','Memory','Storage','GPU','Activation','DeviceManager','Display')) {
    $run=Join-Path $RootDirectory $category;$null=New-Item -ItemType Directory -Path $run
    $p=Start-Process "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList @('-NoLogo','-NoProfile','-STA','-ExecutionPolicy','Bypass','-File',('"'+(Join-Path $PSScriptRoot 'Invoke-IndependentCapture.ps1')+'"'),'-Category',$category,'-RunDirectory',('"'+$run+'"')) -WindowStyle Normal -PassThru -RedirectStandardOutput (Join-Path $run 'stdout.log') -RedirectStandardError (Join-Path $run 'stderr.log')
    if (!$p.WaitForExit(65000)) {throw ('Independent test process exceeded 65 seconds: '+$category)}
    $file=Join-Path $run 'Result.json'
    if (Test-Path $file) {$r=Get-Content -Raw $file | ConvertFrom-Json;$results+=$r;Write-Output ($category+': '+$r.Status+'; '+$r.Stage+'; '+$r.Reason)}
    else {$results+=[pscustomobject]@{Category=$category;Status='FAIL';Stage='Harness initialization';Reason=(Get-Content -Raw (Join-Path $run 'stderr.log'))};Write-Output ($category+': harness failed')}
    $results | ConvertTo-Json -Depth 30 | Set-Content (Join-Path $RootDirectory 'OrderedResults.json') -Encoding UTF8
}
