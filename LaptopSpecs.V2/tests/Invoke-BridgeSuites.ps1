# Runs every PowerShell bridge/regression suite (LaptopSpecs.V2/tests/Test-*.ps1) on the current host.
# Run it once from Windows PowerShell 5.1 and once from PowerShell 7. Synthetic fixtures only: no suite starts an
# inspection, navigates a live utility or writes outside its own result path. Test-MediaGuard needs a built runtime
# (-RuntimeDirectory) and is run separately; see docs/public/DEVELOPMENT.md.
param([Parameter(Mandatory)][string]$ResultDirectory)
$ErrorActionPreference='Stop'
$null=New-Item -ItemType Directory -Force -Path $ResultDirectory
$hostTag=if($PSVersionTable.PSVersion.Major -ge 7){'pwsh'}else{'powershell'}
$hostExe=(Get-Process -Id $PID).Path
$suites=@(Get-ChildItem -LiteralPath $PSScriptRoot -Filter 'Test-*.ps1'|Where-Object Name -ne 'Test-MediaGuard.ps1'|Sort-Object Name)
$rows=foreach($suite in $suites){
    $name=$suite.BaseName.Substring(5)
    $json=Join-Path $ResultDirectory "$hostTag-$name.json"
    & $hostExe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $suite.FullName -ResultPath $json *> (Join-Path $ResultDirectory "$hostTag-$name.log")
    $exit=$LASTEXITCODE;$passed=$null
    try{$passed=(Get-Content -LiteralPath $json -Raw|ConvertFrom-Json).Passed}catch{}
    [pscustomobject]@{Host=$hostTag;Suite=$name;Exit=$exit;Passed=$passed}
}
$rows|Export-Csv -NoTypeInformation -LiteralPath (Join-Path $ResultDirectory "$hostTag-Suites.csv")
$rows|Format-Table -AutoSize|Out-String
$failed=@($rows|Where-Object {$_.Exit -ne 0})
'{0}: {1} suites, {2} checks passed, {3} failed suites' -f $hostTag,$rows.Count,(($rows|Measure-Object Passed -Sum).Sum),$failed.Count
if($failed.Count){exit 1}
