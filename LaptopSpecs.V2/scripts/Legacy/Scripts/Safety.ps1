. (Join-Path $PSScriptRoot 'EvidenceFiles.ps1')
# All application report writes use relative paths under this validated anchor.
. (Join-Path $PSScriptRoot 'PortableContext.ps1')
. (Join-Path $PSScriptRoot 'PackageIntegrity.ps1')
function Get-ReparseTag([string]$Path) {
    if (!('ReportPathNative' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
public static class ReportPathNative {
    [StructLayout(LayoutKind.Sequential)] public struct TagInfo { public uint Attributes; public uint Tag; }
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern SafeFileHandle CreateFile(string path, uint access, uint share, IntPtr security, uint creation, uint flags, IntPtr template);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool GetFileInformationByHandleEx(SafeFileHandle handle, int infoClass, out TagInfo info, uint size);
    public static uint ReadTag(string path) {
        using (var handle = CreateFile(path, 0, 7, IntPtr.Zero, 3, 0x02200000, IntPtr.Zero)) {
            TagInfo info;
            if (handle.IsInvalid || !GetFileInformationByHandleEx(handle, 9, out info, 8))
                throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
            return info.Tag;
        }
    }
}
'@
    }
    return [ReportPathNative]::ReadTag($Path)
}
function Assert-NoRedirection([string]$Path) {
    $cursor=[IO.Path]::GetFullPath($Path)
    while ($cursor) {
        if (Test-Path -LiteralPath $cursor) {
            $item=Get-Item -LiteralPath $cursor -Force -ErrorAction Stop
            if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
                $tag=Get-ReparseTag $cursor
                # CLOUD/CLOUD_1..F tags are placeholders, not directory redirection.
                $isCloud=(([uint64]$tag -band 4294905855) -eq 2415919130)
                if (!$isCloud) { throw "Path redirection rejected: $cursor" }
            }
        }
        $parent=Split-Path -Path $cursor -Parent
        if ($parent -eq $cursor) { break }; $cursor=$parent
    }
}
function Resolve-ReportPath([string]$Reports, [string]$Relative) {
    Assert-PortableOutputAnchor $Reports
    if (!$Relative -or [IO.Path]::IsPathRooted($Relative) -or $Relative -match '(^|[\\/])\.\.?([\\/]|$)|:') { throw 'Only contained relative report paths are allowed.' }
    $anchor=[IO.Path]::GetFullPath($Reports).TrimEnd('\','/')
    $path=[IO.Path]::GetFullPath((Join-Path $anchor $Relative))
    if (!$path.StartsWith($anchor+'\',[StringComparison]::OrdinalIgnoreCase)) { throw 'Report destination escapes configured directory.' }
    Assert-NoRedirection $path
    if ($path.Length -gt 245) { throw 'Report path exceeds conservative Windows path limit; use a shorter application directory.' }
    return $path
}
function Initialize-Reports([string]$Root) {
    $reports=[IO.Path]::GetFullPath((Join-Path $Root 'LAPTOP REPORTS'))
    Assert-NoRedirection $reports
    $null=New-Item -ItemType Directory -Force -Path $reports -ErrorAction Stop
    $probe=Resolve-ReportPath $reports ('.write-probe-'+[guid]::NewGuid().ToString('N'))
    $stream=[IO.File]::Open($probe,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    $stream.Dispose()
    Assert-NoRedirection $probe
    [IO.File]::Delete($probe)
    return $reports
}
function Assert-ReportSpace([string]$Reports, [long]$RequiredBytes) {
    $drive=New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($Reports))
    if ($drive.AvailableFreeSpace -lt ($RequiredBytes+1MB)) { throw 'Insufficient storage: required output plus 1 MiB reserve is unavailable.' }
}
function Write-ReportText([string]$Reports,[string]$Relative,[string]$Text) {
    $path=Resolve-ReportPath $Reports $Relative
    $encoding=New-Object Text.UTF8Encoding($true)
    $bytes=$encoding.GetPreamble()+$encoding.GetBytes($Text)
    Assert-ReportSpace $Reports $bytes.Length
    $parent=Split-Path $path -Parent
    $null=New-Item -ItemType Directory -Force -Path $parent -ErrorAction Stop
    $tempRelative=$Relative+'.pending-'+[guid]::NewGuid().ToString('N').Substring(0,8)
    $temp=Resolve-ReportPath $Reports $tempRelative
    $stream=[IO.File]::Open($temp,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try { $stream.Write($bytes,0,$bytes.Length); $stream.Flush($true) } finally { $stream.Dispose() }
    $null=Resolve-ReportPath $Reports $Relative
    # Never replace an existing artifact; interrupted .pending files remain diagnostic evidence.
    [IO.File]::Move($temp,$path)
    return $path
}
function Save-Checkpoint($Reports,$StageRelative,$Snapshot) {
    $name=$StageRelative+'\Raw Data\Checkpoint-'+[guid]::NewGuid().ToString('N').Substring(0,8)+'.json'
    $null=Write-ReportText $Reports $name ($Snapshot | ConvertTo-Json -Depth 40)
}
