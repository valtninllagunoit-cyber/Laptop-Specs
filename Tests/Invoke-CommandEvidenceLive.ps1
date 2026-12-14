param([ValidateSet('RemoteManagement','CPU','Memory','Storage')][string]$Category='RemoteManagement',[Parameter(Mandatory=$true)][string]$RunDirectory)
$ErrorActionPreference='Stop'
Write-Output 'Starting isolated command evidence test'
$project=Split-Path $PSScriptRoot -Parent
. (Join-Path $project 'Portable\LAPTOP SPEC\Scripts\Core.ps1')
. (Join-Path $project 'Portable\LAPTOP SPEC\Scripts\ScreenshotCapture.ps1')
. (Join-Path $project 'Portable\LAPTOP SPEC\Scripts\Collect.ps1')
Write-Output 'Modules loaded; preparing disposable incomplete report'
$id=[guid]::NewGuid().ToString('N').Substring(0,12)
$record=[pscustomobject]@{SchemaVersion=4;InspectionId=$id;InspectionDate=(Get-Date).ToUniversalTime().ToString('o');Raw=@{};EffectiveSpecifications=@{};ReviewFields=@();CollectionResults=@();Corrections=@();Screenshots=New-Phase12Manifest;Batteries=@()}
if ($Category -in @('CPU','Memory')) {
    $group=if ($Category -eq 'CPU') {'Cpu'} else {'Memory'}
    $result=Invoke-CollectionTask $group ((Get-CollectionDefinitions)[$group])
    $record.Raw[$group]=$result.Data;$record.CollectionResults=@($result)
    $record.EffectiveSpecifications=Convert-Hardware $record.Raw ''
}
if ($Category -eq 'Storage') {
    # Scope to the Windows installation disk. Never enumerate other disks or volumes.
    $partition=Get-Partition -DriveLetter $env:SystemDrive.TrimEnd(':') | Select-Object -First 1
    $disk=Get-Disk -Number $partition.DiskNumber
    $wmi=Get-CimInstance Win32_DiskDrive -Filter ('Index='+$disk.Number)
    $ancestry=@();$current=$wmi.PNPDeviceID;$status='Complete'
    try {for ($n=0;$current -and $n -lt 16;$n++) {$ancestry+=$current;if ($current -match '^USB') {break};$current=(Get-PnpDeviceProperty -InstanceId $current -KeyName DEVPKEY_Device_Parent -ErrorAction Stop).Data;if ($current -eq 'HTREE\ROOT\0') {$ancestry+=$current;$current=$null}};if ($current) {$status='Partial'}} catch {$status='Partial'}
    $record.Raw.Storage=@{Disks=@($disk);WmiDisks=@($wmi);PnpConnections=@([pscustomobject]@{DiskNumber=$disk.Number;Ancestors=($ancestry -join ' > ');Status=$status});Partitions=@($partition);WindowsDrive=$env:SystemDrive}
    $record.CollectionResults=@([pscustomobject]@{Name='Storage';CompletedAt=(Get-Date).ToUniversalTime().ToString('o');Status='Reported';Error=''})
    $record.EffectiveSpecifications=Convert-Hardware $record.Raw ''
}
$reports=Initialize-Reports $RunDirectory;$stage='INCOMPLETE-'+$id
$null=New-Item -ItemType Directory -Path (Resolve-ReportPath $reports $stage)
try {
    Write-Output 'Collecting allowlisted command output'
    $evidence=Get-CommandEvidenceData $Category $record
    Write-Output 'Command completed; opening real output review'
    $result=Invoke-CommandEvidenceReview $evidence $record $reports $stage
    $result | Add-Member OutputDirectory (Resolve-ReportPath $reports $stage)
    $null=Write-ReportText $reports ($stage+'/Command Evidence Result.json') ($result | ConvertTo-Json -Depth 30)
    $null=Write-ReportText $reports ($stage+'/Inspection.json') ($record | ConvertTo-Json -Depth 40)
    $result | ConvertTo-Json -Depth 30 | Set-Content -LiteralPath (Join-Path $RunDirectory 'Result.json') -Encoding UTF8
} catch {$_ | Out-String | Set-Content -LiteralPath (Join-Path $RunDirectory 'Failure.txt');throw}
