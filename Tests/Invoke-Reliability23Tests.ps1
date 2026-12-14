param([Parameter(Mandatory=$true)][string]$ResultPath)
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSVersion.Major -eq 5) {
    $env:PSModulePath = "$env:WINDIR\System32\WindowsPowerShell\v1.0\Modules;${env:ProgramFiles}\WindowsPowerShell\Modules"
}
$root = Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $root 'Portable\LAPTOP SPEC\Scripts\InspectionRuntime.psm1') -Global -DisableNameChecking
$checks = New-Object 'Collections.Generic.List[string]'
function Check($Condition,$Label) {
    if (!$Condition) {throw $Label}
    $checks.Add($Label)
}

$environment = Get-InspectionEnvironment
Check ($environment.PowerShellVersion -eq $PSVersionTable.PSVersion.ToString()) 'Actual PowerShell version is captured'
Check ($environment.ObservedAt -and $environment.WindowsSource) 'Windows context records time and availability'
$record = @{SchemaVersion=6;Raw=@{};InspectionEnvironment=@{WindowsBuild='24680'};EffectiveSpecifications=@{}}
$context = New-EvidenceContext $record
Check ($context.WindowsBuild -eq '24680') 'A Windows query timeout can use the independent local build'
Check (Test-Phase12Readiness WindowsVersion @{Text='About Windows OS Build 24680.123'} $context) 'Exact build permits verification with a revision'
Check (!(Test-Phase12Readiness WindowsVersion @{Text='About Windows OS Build 124680.123'} $context)) 'A build substring cannot verify a different build'
$record.Raw.Windows = @{OS=@{BuildNumber='13579'}}
Check (!(Get-InspectionWindowsBuild $record)) 'Conflicting Windows observations fail closed'
$record.Raw.Windows = $null
$record.InspectionEnvironment = $null
$message = ''
try {Invoke-DeviceCapture15 $record WindowsVersion $null $null $null Automatic}
catch {$message = $_.Exception.Message}
Check ($message -like 'No consistent local Windows build*') 'Missing build fails before any utility launch'
Check ((Get-DashboardRetryBudget 6 Screenshot) -eq 150) 'Modern dashboard budget is explicit'
Check ((Get-DashboardRetryBudget 5 Command) -eq 60 -and (Get-DashboardRetryBudget 5 Screenshot) -eq 35) 'Older retry budgets are preserved'

$inventory = [pscustomobject]@{
    Raw=@{Graphics=@{Adapters=@([pscustomobject]@{Name='Fixture Integrated';PNPDeviceID='PCI\INTEGRATED'})}}
    EffectiveSpecifications=@{InternalDisks=@()}
    Batteries=@()
}
Initialize-DeviceEvidence15 $inventory
Check (@($inventory.DeviceEvidence).Count -eq 1) 'Integrated-only inventory needs exactly one GPU target'
$integratedId = $inventory.DeviceEvidence[0].DeviceId
$inventory.Raw.Graphics.Adapters += [pscustomobject]@{Name='Fixture Discrete';PNPDeviceID='PCI\DISCRETE'}
$inventory.EffectiveSpecifications.InternalDisks = @(
    @{Classification='Internal';Number=0;Model='Same model';CapacityBytes=500000000000}
    @{Classification='Internal';Number=2;Model='Same model';CapacityBytes=500000000000}
    @{Classification='External';Number=3;Model='Fixture inspection media';CapacityBytes=8000000000}
)
Initialize-DeviceEvidence15 $inventory
Check (@($inventory.DeviceEvidence | Where-Object Category -eq GPU).Count -eq 2 -and $integratedId -in $inventory.DeviceEvidence.DeviceId) 'Multi-GPU inventory keeps the original device identity'
Check (@($inventory.DeviceEvidence | Where-Object Category -eq Storage | Select-Object -ExpandProperty DeviceId -Unique).Count -eq 2) 'Identical disk models have independent targets and external storage is excluded'
$inventory.Raw.Graphics = $null
$inventory.EffectiveSpecifications.InternalDisks = @()
Initialize-DeviceEvidence15 $inventory
Check (@($inventory.DeviceEvidence).Count -eq 0) 'Unavailable graphics and storage create no fictitious targets'

$memory = @{InstalledBytes=24GB;Modules=@(
    @{Capacity=8GB;SMBIOSMemoryType=34;ConfiguredClockSpeed=5200}
    @{Capacity=16GB;SMBIOSMemoryType=34;ConfiguredClockSpeed=5200}
)}
$spec = Convert-Hardware @{Memory=$memory} ''
Check ($spec.InstalledRAMBytes -eq 24GB -and $spec.ModuleReportedRAMBytes -eq 24GB -and @($spec.MemoryModules).Count -eq 2) 'Unequal memory modules are reported from observed capacity'
$spec = Convert-Hardware @{} ''
Check ($spec.RAM -eq 'RAM Unknown' -and $spec.Storage -eq 'Storage Requires Verification') 'Unavailable memory and disk data preserve uncertainty'

$job = Start-Job {Start-Sleep -Seconds 60}
$stop = $null
try {
    $stop = Start-DashboardRetryStop $job
    Check ($stop.Async.AsyncWaitHandle.WaitOne(15000)) 'Cancellation of a stalled synthetic worker completes'
    $null = $stop.Worker.EndInvoke($stop.Async)
    Check ($job.State -eq 'Stopped') 'Only the supplied retry worker reaches Stopped'
} finally {
    if ($stop) {$stop.Worker.Dispose()}
    Remove-Job -Job $job -Force
}

[pscustomobject]@{Status='PASS';Runtime=$PSVersionTable.PSVersion.ToString();Passed=$checks.Count;Checks=$checks;LiveInspectionStarted=$false} |
    ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $ResultPath -Encoding UTF8
Write-Output "$($checks.Count) reliability checks passed"
