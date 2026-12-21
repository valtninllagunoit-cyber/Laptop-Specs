using System.Diagnostics;
using System.IO;
using System.Text.Json;
using LaptopSpecs.Core.Evidence;

namespace LaptopSpecs.App;

// Only trusted live bridge results enter this list. Never use messages from staging or recovered reports to close windows.
public sealed record UtilityLease(int Pid,long Created,long Handle,string PathName)
{
    public static UtilityLease? From(EvidenceRecord image)
    {
        try{
            using var doc=JsonDocument.Parse(image.IdentityProof);
            var proof=doc.RootElement;
            if(!proof.TryGetProperty("Owned41",out var owned)||owned.ValueKind!=JsonValueKind.True)return null;
            var exe=image.Category switch{
                "System Information"=>@"System32\msinfo32.exe",
                "CPU" or "Memory" or "Storage" or "GPU"=>@"System32\Taskmgr.exe",
                "Display" or "Windows Activation"=>@"ImmersiveControlPanel\SystemSettings.exe",
                _=>""};
            if(exe=="")return null;
            return new(proof.GetProperty("ProcessId").GetInt32(),proof.GetProperty("ProcessCreated").GetInt64(),
                proof.GetProperty("Handle").GetInt64(),Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows),exe));
        }catch(Exception){return null;}
    }
    public bool Matches(int pid,long created,long hwnd,string? path)=>Handle!=0 && Created>0 && Pid==pid && Created==created &&
        Handle==hwnd && string.Equals(path,PathName,StringComparison.OrdinalIgnoreCase);
    public bool RequestClose()
    {
        try{
            using var p=Process.GetProcessById(Pid);
            if(!Matches(p.Id,p.StartTime.ToUniversalTime().ToFileTimeUtc(),p.MainWindowHandle.ToInt64(),p.MainModule?.FileName))return false;
            p.Refresh();
            return !p.HasExited && p.MainWindowHandle.ToInt64()==Handle && p.CloseMainWindow();
        }catch(Exception){return false;}
    }
}
