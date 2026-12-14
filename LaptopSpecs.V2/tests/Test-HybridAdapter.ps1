param([Parameter(Mandatory=$true)][string]$ResultPath)
$ErrorActionPreference='Stop'
$checks=New-Object 'Collections.Generic.List[string]'
function Check($Value,$Label){if(!$Value){throw $Label};$checks.Add($Label)}
function Reject([scriptblock]$Action,$Label){$rejected=$false;try{& $Action|Out-Null}catch{$rejected=$true};Check $rejected $Label}
$root=Split-Path $PSScriptRoot -Parent
$scripts=Join-Path $root 'scripts\Legacy\Scripts'
foreach($path in Get-ChildItem (Join-Path $root 'scripts') -Filter '*.ps1' -Recurse){
    $tokens=$null;$errors=$null;$null=[Management.Automation.Language.Parser]::ParseFile($path.FullName,[ref]$tokens,[ref]$errors)
    Check (@($errors).Count -eq 0) ('PowerShell syntax: '+$path.Name)
}
. (Join-Path $scripts 'Core.ps1')
. (Join-Path $scripts 'ScreenshotCapture.ps1')
$window=[pscustomobject]@{ProcessId=42;ProcessCreated=123;Handle=99}
$devices=@([pscustomobject]@{Category='GPU';DeviceId='gpu-a';Name='Fixture integrated graphics';TaskManagerIndex=$null;MatchStatus='';FailureReason=''},[pscustomobject]@{Category='GPU';DeviceId='gpu-b';Name='Fixture discrete graphics';TaskManagerIndex=$null;MatchStatus='';FailureReason=''})
$entries=@([pscustomobject]@{Kind='GPU';Index=0;Names=@('GPU 0','Fixture integrated graphics');Text='GPU 0 Fixture integrated graphics';NavigationVerified=$true},[pscustomobject]@{Kind='GPU';Index=1;Names=@('GPU 1','Fixture discrete graphics');Text='GPU 1 Fixture discrete graphics';NavigationVerified=$true})
Match-GpuEntries15 $devices $entries $window
Check ($devices[0].TaskManagerIndex -eq 0 -and $devices[1].TaskManagerIndex -eq 1) 'Independent GPU index/model mapping'
foreach($device in $devices){
    $context=@{DeviceId=$device.DeviceId;GPUNames=@($device.Name);GPUIndex=$device.TaskManagerIndex;GpuSidebarBinding=$device.GpuSidebarBinding;OtherDeviceNames=@($devices|Where-Object {$_.DeviceId -ne $device.DeviceId}|ForEach-Object {$_.Name});ExpectedProcessId=42;ExpectedCreated=123;GpuPhysicalModelCount=1}
    $sample=[pscustomobject]@{WindowIdentity=$window;SelectedNames=@();TaskManagerContent=@{Names=@($device.Name,'Shared GPU memory');Headings=@();Metrics=@('Shared GPU memory')}}
    Check ((Get-TaskManagerPageProof16 GPU $sample $context).Ready) ('Verified sidebar/detail match: '+$device.DeviceId)
    $boundary=Assert-TaskManagerCaptureBoundary16 GPU $sample $sample $context
    Check $boundary.StableAcrossCapture ('Boundary proof: '+$device.DeviceId)
    $wrong=[pscustomobject]@{WindowIdentity=$window;SelectedNames=@();TaskManagerContent=@{Names=@('UNRELATED GPU','Shared GPU memory');Headings=@();Metrics=@('Shared GPU memory')}}
    Reject {Assert-TaskManagerCaptureBoundary16 GPU $sample $wrong $context} ('Wrong model rejected: '+$device.DeviceId)
    $context.GpuSidebarBinding=$null
    Check (!(Get-TaskManagerPageProof16 GPU $sample $context).Ready) ('No automatic index guessing: '+$device.DeviceId)
    $context.TechnicianGpuIndexConfirmed=$true
    Check ((Get-TaskManagerPageProof16 GPU $sample $context).Ready) ('Explicit assisted index plus independent model/metrics: '+$device.DeviceId)
    $context.ExpectedCreated=456
    Check (!(Get-TaskManagerPageProof16 GPU $sample $context).Ready) ('Changed process creation rejected: '+$device.DeviceId)
}
$raw=[IO.File]::ReadAllText((Join-Path $root 'scripts\Collectors\Invoke-EvidenceWorker.ps1'))
Check ($raw -match 'ms-settings:display-advanced') 'Advanced Display deep link'
Check ($raw -notmatch 'Save-AutomaticCommandProjection|Register-ProductionScreenshot') 'No generated projection or pre-review PNG persistence'
Check ($raw -match 'Invoke-ConsoleRegistrationCapture15') 'Genuine console workflow reused'
Check ($raw -match 'Invoke-NativeBatteryCapture15') 'Native report window capture reused'
Check ($raw -match 'TechnicianConfirmed') 'Assisted confirmation is explicit'
$receipt=[pscustomobject]@{Status='PASS';PowerShell=$PSVersionTable.PSVersion.ToString();Passed=$checks.Count;Checks=$checks.ToArray();PhysicalInspectionStarted=$false}
$receipt|ConvertTo-Json -Depth 6|Set-Content -LiteralPath $ResultPath -Encoding UTF8
$receipt|Select-Object Status,PowerShell,Passed,PhysicalInspectionStarted
