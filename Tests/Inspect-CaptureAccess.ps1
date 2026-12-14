param([string]$OutputDirectory)
$ErrorActionPreference='Stop'
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'Portable\LAPTOP SPEC\Scripts\ScreenshotCapture.ps1')
Initialize-CaptureRuntime
$probe=[ordered]@{Runtime=$PSVersionTable.PSVersion.ToString();UtilityBefore=@(Get-Module Microsoft.PowerShell.Utility | Select-Object Name,Version,Path,ModuleBase);HashAvailable=[bool](Get-Command Get-FileHash -ErrorAction SilentlyContinue)}
Add-Type -TypeDefinition @"
using System;using System.Runtime.InteropServices;
public static class CaptureAccessProbe {
 [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint access,bool inherit,int pid);
 [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
 [DllImport("advapi32.dll")] static extern bool OpenProcessToken(IntPtr process,uint access,out IntPtr token);
 [DllImport("advapi32.dll")] static extern bool GetTokenInformation(IntPtr token,int cls,IntPtr data,int length,out int needed);
 [DllImport("advapi32.dll")] static extern IntPtr GetSidSubAuthorityCount(IntPtr sid);
 [DllImport("advapi32.dll")] static extern IntPtr GetSidSubAuthority(IntPtr sid,uint index);
 public static int Integrity(int pid) {
  IntPtr h=OpenProcess(0x1000,false,pid),t=IntPtr.Zero,b=IntPtr.Zero;
  if(h==IntPtr.Zero)throw new InvalidOperationException("Limited process query denied");
  try {if(!OpenProcessToken(h,8,out t))throw new InvalidOperationException("Token read denied");int n;GetTokenInformation(t,25,IntPtr.Zero,0,out n);b=Marshal.AllocHGlobal(n);if(!GetTokenInformation(t,25,b,n,out n))throw new InvalidOperationException("Integrity query denied");IntPtr sid=Marshal.ReadIntPtr(b);byte count=Marshal.ReadByte(GetSidSubAuthorityCount(sid));return Marshal.ReadInt32(GetSidSubAuthority(sid,(uint)(count-1)));}
  finally {if(b!=IntPtr.Zero)Marshal.FreeHGlobal(b);if(t!=IntPtr.Zero)CloseHandle(t);CloseHandle(h);}
 }
}
"@
$probe.SelfIntegrity=[CaptureAccessProbe]::Integrity($PID)
$probe.TaskManagers=@(Get-UtilityWindows CPU | ForEach-Object {[pscustomobject]@{ProcessId=$_.ProcessId;Handle=$_.Handle;Integrity=[CaptureAccessProbe]::Integrity($_.ProcessId)}})
$probe | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $OutputDirectory 'AccessAndModule.json') -Encoding UTF8
