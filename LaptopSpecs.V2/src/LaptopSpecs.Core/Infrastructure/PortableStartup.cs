using System.ComponentModel;
using System.Diagnostics;

namespace LaptopSpecs.Core.Infrastructure;

public static class PortableStartup
{
    public static ProcessStartInfo Elevation(string executable,string applicationDirectory)
    {
        var start=new ProcessStartInfo(Path.GetFullPath(executable)){UseShellExecute=true,Verb="runas",WorkingDirectory=Path.GetFullPath(applicationDirectory)};
        start.ArgumentList.Add("--elevated");return start;
    }
    public static bool UacCancelled(Win32Exception error)=>error.NativeErrorCode==1223;
}
