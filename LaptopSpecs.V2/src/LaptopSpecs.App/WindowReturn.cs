using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;

namespace LaptopSpecs.App;
public static class WindowReturn
{
    [DllImport("user32.dll")] private static extern bool FlashWindowEx(ref Flash info);
    [StructLayout(LayoutKind.Sequential)]
    private struct Flash { public uint Size; public IntPtr Handle; public uint Flags,Count,Timeout; }
    public static string Notify(bool active,Func<bool> flash,Action chime)
    {
        if(active)return "Restored";
        try { flash();chime();return "Taskbar and completion sound requested"; }
        catch(Exception){return "Notification unavailable";}
    }
    public static string Restore(Window window)
    {
        if(window.WindowState==WindowState.Minimized)window.WindowState=WindowState.Normal;
        return Notify(window.Activate() && window.IsActive,()=>{
            var info=new Flash{Size=(uint)Marshal.SizeOf<Flash>(),Handle=new WindowInteropHelper(window).Handle,Flags=2,Count=5};
            return FlashWindowEx(ref info);
        },()=>System.Media.SystemSounds.Asterisk.Play());
    }
}
