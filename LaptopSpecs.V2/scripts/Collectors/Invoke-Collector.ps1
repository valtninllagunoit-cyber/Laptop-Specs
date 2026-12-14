param(
    [ValidateSet('Identity','Cpu','Memory','Storage','Windows','Graphics','Management','Battery','Hardware')][string]$Name,
    [Parameter(Mandatory=$true)][string]$Output,
    [Parameter(Mandatory=$true)][ValidatePattern('^[a-f0-9]{32}$')][string]$Nonce,
    [Parameter(Mandatory=$true)][string]$DeploymentRoot
)
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
[Console]::OutputEncoding=New-Object Text.UTF8Encoding $false
$started=[datetime]::UtcNow
$watch=[Diagnostics.Stopwatch]::StartNew()
$scripts=Join-Path $PSScriptRoot '..\Legacy\Scripts'
. (Join-Path $scripts 'Core.ps1')
. (Join-Path $scripts 'Collect.ps1')
. (Join-Path $scripts 'Battery.ps1')
$result=$null
try {
    $definitions=Get-CollectionDefinitions
    if(!$definitions.Contains($Name)){throw 'Unsupported collector'}
    $media=if($Name -eq 'Storage'){Get-PortableInspectionMedia $DeploymentRoot}else{$null}
    $context=@{InspectionMedia=$media;PrivacyPolicyExplicit=$true;AllowNativeReports=$false}
    $result=Invoke-CollectionTask $Name $definitions[$Name] @($context) 25
    if($Name -eq 'Storage' -and $result.Data){$result.Data.Inventory=@(Get-StorageInventory $result.Data)}
    $envelope=[ordered]@{SchemaVersion=1;Nonce=$Nonce;Collector=$Name;Status=$result.Status;StartedUtc=$started.ToString('o');CompletedUtc=[datetime]::UtcNow.ToString('o');DurationSeconds=$watch.Elapsed.TotalSeconds;TimedOut=($result.Error -match 'Timeout|deadline');Observations=$result.Data;Warnings=@($result.Error | Where-Object {$_});Errors=@();Provenance=@{Engine='Existing v1.6.4 collectors';PowerShell=$PSVersionTable.PSVersion.ToString();Privilege=$result.Privilege;Providers=$result.ProviderDiagnostics}}
} catch {
    $envelope=[ordered]@{SchemaVersion=1;Nonce=$Nonce;Collector=$Name;Status='Unavailable';StartedUtc=$started.ToString('o');CompletedUtc=[datetime]::UtcNow.ToString('o');DurationSeconds=$watch.Elapsed.TotalSeconds;TimedOut=$false;Observations=$null;Warnings=@();Errors=@('Collector failed before a complete result');Provenance=@{Engine='v1.6.4 adapter';PowerShell=$PSVersionTable.PSVersion.ToString()}}
}
$json=$envelope | ConvertTo-Json -Depth 35
$temp=$Output+'.pending'
[IO.File]::WriteAllText($temp,$json,(New-Object Text.UTF8Encoding $false))
[IO.File]::Move($temp,$Output)
