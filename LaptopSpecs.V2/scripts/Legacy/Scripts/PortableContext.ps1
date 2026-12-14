function Get-PortableVolumeIdentity([string]$Root) {
    if (!('InspectionVolumeIdentity' -as [type])) {
        $nativeSource='using System; using System.Text; using System.Runtime.InteropServices; public static class InspectionVolumeIdentity { [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)] static extern bool GetVolumeNameForVolumeMountPoint(string path,StringBuilder name,int length); public static string Read(string root) {var s=new StringBuilder(1024); if(!GetVolumeNameForVolumeMountPoint(root,s,s.Capacity)) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error()); return s.ToString();} }'
        # Windows PowerShell's compiler otherwise resolves System.dll from the
        # process working directory, which may contain the self-contained .NET
        # application's incompatible facade. Pin its own loaded Framework DLL.
        if($PSVersionTable.PSVersion.Major -eq 5){Add-Type -TypeDefinition $nativeSource -ReferencedAssemblies ([ComponentModel.Win32Exception].Assembly.Location)}
        else{Add-Type -TypeDefinition $nativeSource}
    }
    [InspectionVolumeIdentity]::Read($Root)
}
function Register-PortableOutputAnchor([string]$Reports,[string]$VolumeId,[scriptblock]$Resolver) {
    $anchor=[IO.Path]::GetFullPath($Reports).TrimEnd('\')
    if (!$Resolver) {$Resolver={param($root) Get-PortableVolumeIdentity $root}}
    $root=[IO.Path]::GetPathRoot($anchor)
    if (!$VolumeId) {$VolumeId=& $Resolver $root}
    if (!$VolumeId) {throw 'Output volume identity unavailable; inspection was not started'}
    if (!$script:PortableOutputAnchors) {$script:PortableOutputAnchors=@{}}
    $script:PortableOutputAnchors[$anchor]=@{Root=$root;Id=$VolumeId;Resolver=$Resolver}
}
function Assert-PortableOutputAnchor([string]$Reports) {
    if (!$script:PortableOutputAnchors) {return}
    $anchor=[IO.Path]::GetFullPath($Reports).TrimEnd('\')
    if (!$script:PortableOutputAnchors.ContainsKey($anchor)) {return}
    $expected=$script:PortableOutputAnchors[$anchor]
    try {$current=& $expected.Resolver $expected.Root} catch {throw (New-Object IO.IOException ('Inspection output media identity could not be verified for '+$expected.Root+': '+$_.Exception.Message),$_.Exception)}
    if ($current -ne $expected.Id) {throw 'Inspection output volume changed. Refusing to write to a reused drive letter.'}
}
function Get-PortableInspectionMedia([string]$AppRoot,[scriptblock]$Query) {
    $root=[IO.Path]::GetPathRoot([IO.Path]::GetFullPath($AppRoot))
    if (!$Query) {
        $Query={param($root)
            if ($root -notmatch '^[a-zA-Z]:\\$') {throw 'Portable inspection requires a local volume with a drive letter'}
            $partition=Get-Partition -DriveLetter $root.Substring(0,1) -ErrorAction Stop | Select-Object -First 1
            $disk=Get-Disk -Number $partition.DiskNumber -ErrorAction Stop
            $wmi=Get-CimInstance Win32_DiskDrive -Filter ('Index='+$disk.Number) -ErrorAction Stop
            $chain=@();$current=$wmi.PNPDeviceID;$complete=$false
            try {for ($i=0;$current -and $i -lt 16;$i++) {$chain+=$current;if ($current -match '^USB') {$complete=$true;break};$current=(Get-PnpDeviceProperty -InstanceId $current -KeyName DEVPKEY_Device_Parent -ErrorAction Stop).Data;if ($current -eq 'HTREE\ROOT\0') {$complete=$true;break}}} catch {}
            [pscustomobject]@{DiskNumber=$disk.Number;UniqueId=$disk.UniqueId;BusType=[string]$disk.BusType;Ancestry=($chain -join ' > ');AncestryComplete=$complete;DriveType=([IO.DriveInfo]::new($root)).DriveType.ToString()}
        }
    }
    $source=& $Query $root
    $external=($source.BusType -in @('USB','SD','1394') -or $source.Ancestry -match '(?i)USB|1394|Thunderbolt|External' -or $source.DriveType -eq 'Removable')
    [pscustomobject]@{ApplicationRoot=[IO.Path]::GetFullPath($AppRoot);LaunchVolume=$root;DiskNumber=$source.DiskNumber;UniqueId=$source.UniqueId;BusType=$source.BusType;IsInspectionMedia=$external;Status=$(if ($external) {'External inspection media identified'} elseif ($source.AncestryComplete) {'Local development volume; not excluded merely because it hosts the app'} else {'Source connection requires verification'});ConnectionEvidence=$source.Ancestry}
}
