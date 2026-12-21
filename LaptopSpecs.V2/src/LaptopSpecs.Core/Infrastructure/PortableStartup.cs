using System.ComponentModel;
using System.Diagnostics;

namespace LaptopSpecs.Core.Infrastructure;

public static class PortableStartup
{
    public static ProcessStartInfo Elevation(string executable,string applicationDirectory,DateTimeOffset? launched=null,DateTimeOffset? requested=null)
    {
        var start=new ProcessStartInfo(Path.GetFullPath(executable)){UseShellExecute=true,Verb="runas",WorkingDirectory=Path.GetFullPath(applicationDirectory)};
        start.ArgumentList.Add("--elevated");
        // Timing hints for the startup timeline (UTC ticks). Never identifiers or paths.
        if(launched is {} l && requested is {} r){start.ArgumentList.Add("--launch-trace");start.ArgumentList.Add(l.UtcTicks+":"+r.UtcTicks);}
        return start;
    }
    public static bool UacCancelled(Win32Exception error)=>error.NativeErrorCode==1223;
}
