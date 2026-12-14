# Ordered live screenshot test: exactly one category per explicit invocation.
param([Parameter(Mandatory=$true)][ValidateSet('WindowsVersion','SystemInformation','CPU','Memory','Storage','GPU','Activation','DeviceManager','Display')][string]$Category,[Parameter(Mandatory=$true)][string]$RunDirectory,[switch]$AllowTargetRegionFallback,[ValidateSet('Automatic','Manual')][string]$Mode='Automatic',[switch]$TechnicianPageConfirmed)
$ErrorActionPreference='Stop'
$project=Split-Path $PSScriptRoot -Parent
. (Join-Path $project 'Portable\LAPTOP SPEC\Scripts\Core.ps1')
. (Join-Path $project 'Portable\LAPTOP SPEC\Scripts\ScreenshotCapture.ps1')
$started=(Get-Date).ToUniversalTime().ToString('o')
$os=Get-CimInstance Win32_OperatingSystem | Select-Object Caption,BuildNumber,TotalVisibleMemorySize
$raw=@{Windows=@{OS=$os}}
$spec=[pscustomobject]@{Processor=$null;WindowsSystemDisk=@();GPU=@();WindowsEdition=$os.Caption;Model='Not collected: isolated screenshot validation'}
if ($Category -in @('CPU','Memory','Storage','GPU')) {
    $raw.Cpu=@{Processors=@(Get-CimInstance Win32_Processor | Select-Object Name)};$spec.Processor=@($raw.Cpu.Processors.Name) -join ' + '
}
if ($Category -eq 'Memory') {. (Join-Path $project 'Portable\LAPTOP SPEC\Scripts\Collect.ps1');$raw.Memory=@{InstalledBytes=Get-InstalledMemoryBytes;UsableBytes=([double]$os.TotalVisibleMemorySize*1024);Modules=@(Get-CimInstance Win32_PhysicalMemory | Select-Object Capacity,SMBIOSMemoryType,ConfiguredClockSpeed)}}
if ($Category -eq 'Storage') {
    $part=Get-Partition -DriveLetter $env:SystemDrive.TrimEnd(':') | Select-Object -First 1
    $disk=Get-Disk -Number $part.DiskNumber
    $wmi=Get-CimInstance Win32_DiskDrive -Filter ("Index="+$disk.Number) | Select-Object Index,Model,PNPDeviceID,InterfaceType,MediaType,Size
    $ancestry=@();$current=$wmi.PNPDeviceID;$status='Complete'
    try {
        for ($depth=0;$current -and $depth -lt 16;$depth++) {
            $ancestry+=$current
            if ($current -match '(?i)^USB') {break}
            $current=(Get-PnpDeviceProperty -InstanceId $current -KeyName 'DEVPKEY_Device_Parent' -ErrorAction Stop).Data
            if ($current -eq 'HTREE\ROOT\0') {$ancestry+=$current;$current=$null}
        }
        if ($current) {$status='Partial'}
    } catch {$status='Partial'}
    $raw.Storage=@{Disks=@($disk | Select-Object Number,FriendlyName,Size,BusType,Location);WmiDisks=@($wmi);PnpConnections=@([pscustomobject]@{DiskNumber=$disk.Number;Ancestors=($ancestry -join ' > ');Status=$status});Partitions=@($part);WindowsDrive=$env:SystemDrive}
    $spec.WindowsSystemDisk=@(Get-StorageInventory $raw.Storage | Where-Object {$_.WindowsSystemDisk})

}
if ($Category -eq 'GPU') {$raw.Graphics=@{Adapters=@(Get-CimInstance Win32_VideoController | Select-Object Name,PNPDeviceID);Topology=Get-GraphicsTopology}}
$spec=Convert-Hardware $raw ''
$id=[guid]::NewGuid().ToString('N').Substring(0,12)
$record=[pscustomobject]@{SchemaVersion=4;InspectionId=$id;InspectionDate=$started;DataOrigin='Actual independent Windows utility test; not a full inspection';Raw=$raw;EffectiveSpecifications=$spec;Batteries=@();ReviewFields=@();CollectionResults=@([pscustomobject]@{Name='Windows';Status='Complete';StartedAt=$started;CompletedAt=(Get-Date).ToUniversalTime().ToString('o')});Corrections=@();Screenshots=New-Phase12Manifest;CaptureAttempts=@()}
$record.CollectionResults=@(foreach ($group in $raw.Keys) {[pscustomobject]@{Name=$group;Status='Complete';StartedAt=$started;CompletedAt=(Get-Date).ToUniversalTime().ToString('o')}})
$record.ReviewFields=@(New-InspectionFields $record)
$reports=Initialize-Reports $RunDirectory;$stage='INCOMPLETE-'+$id;$null=New-Item -ItemType Directory -Path (Resolve-ReportPath $reports $stage)
$target=Get-Phase12Targets | Where-Object {$_.Category -eq $Category}
$result=Invoke-ProductionScreenshot $target $record $reports $stage 35 $Mode -AllowTargetRegionFallback:$AllowTargetRegionFallback -CloseOwnedUtility -TechnicianPageConfirmed:$TechnicianPageConfirmed
$null=Write-ReportText $reports ($stage+'\Independent Test.json') ($record | ConvertTo-Json -Depth 35)
Save-ScreenshotManifest $reports $stage $record.Screenshots
$result | Add-Member OutputDirectory (Resolve-ReportPath $reports $stage) -Force
$result | ConvertTo-Json -Depth 25 | Set-Content (Join-Path $RunDirectory 'Result.json') -Encoding UTF8
if ($result.Status -ne 'PASS') {Write-Output ($result | ConvertTo-Json -Depth 5);exit 2}
$file=Resolve-ReportPath $reports ($stage+'\'+$result.Capture.File)
$facts=Get-FinalizedPngFacts $file
if ($facts.SHA256 -ne $result.Capture.SHA256) {throw 'Independent post-registration checksum mismatch'}
[pscustomobject]@{Category=$Category;Status=$result.Status;CaptureMethod=$result.Capture.CaptureMethod;Width=$facts.Width;Height=$facts.Height;SHA256=$facts.SHA256;DurationSeconds=$result.DurationSeconds;OutputDirectory=$result.OutputDirectory} | ConvertTo-Json

