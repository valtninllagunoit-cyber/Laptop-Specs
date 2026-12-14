// Verified window pixels; explicit reviewed target-region fallback. No synthetic evidence.
using System;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Text;
public static class InspectionCapture {
    [StructLayout(LayoutKind.Sequential)] public struct Rect {public int Left,Top,Right,Bottom;}
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h,out Rect r);
    [DllImport("user32.dll")] static extern bool PrintWindow(IntPtr h,IntPtr dc,uint flags);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] static extern bool ShowWindowAsync(IntPtr h,int state);
    [DllImport("kernel32.dll",SetLastError=true)] static extern IntPtr OpenProcess(uint access,bool inherit,int pid);
    [DllImport("kernel32.dll",SetLastError=true,CharSet=CharSet.Unicode)] static extern bool QueryFullProcessImageName(IntPtr h,int flags,StringBuilder image,ref int size);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll")] static extern bool GetProcessTimes(IntPtr h,out long created,out long exited,out long kernel,out long user);
    public static long ProcessCreation(int pid) {
        IntPtr h=OpenProcess(0x1000,false,pid);if(h==IntPtr.Zero)throw new InvalidOperationException("Process creation query denied");
        try {long c,e,k,u;if(!GetProcessTimes(h,out c,out e,out k,out u))throw new InvalidOperationException("Process creation unavailable");return c;}finally{CloseHandle(h);}
    }
    public static string ProcessImage(int pid) {
        IntPtr h=OpenProcess(0x1000,false,pid);
        if(h==IntPtr.Zero) throw new InvalidOperationException("Limited process query failed; Win32 error "+Marshal.GetLastWin32Error());
        try {var path=new StringBuilder(32768);int size=path.Capacity;
            if(!QueryFullProcessImageName(h,0,path,ref size)) throw new InvalidOperationException("Executable image query failed; Win32 error "+Marshal.GetLastWin32Error());
            return path.ToString();
        } finally {CloseHandle(h);}
    }
    [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr value);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h,int attribute,out Rect rect,int size);
    [DllImport("dwmapi.dll",EntryPoint="DwmGetWindowAttribute")] static extern int DwmGetInt(IntPtr h,int attribute,out int value,int size);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] static extern int GetSystemMetrics(int index);
    [DllImport("advapi32.dll")] static extern bool OpenProcessToken(IntPtr h,uint access,out IntPtr token);
    [DllImport("advapi32.dll")] static extern bool GetTokenInformation(IntPtr token,int cls,IntPtr data,int length,out int needed);
    [DllImport("advapi32.dll")] static extern IntPtr GetSidSubAuthorityCount(IntPtr sid);
    [DllImport("advapi32.dll")] static extern IntPtr GetSidSubAuthority(IntPtr sid,uint index);
    public static int Integrity(int pid) {
        IntPtr h=OpenProcess(0x1000,false,pid),t=IntPtr.Zero,b=IntPtr.Zero;
        if(h==IntPtr.Zero)return -1;
        try {if(!OpenProcessToken(h,8,out t))return -1;int n;GetTokenInformation(t,25,IntPtr.Zero,0,out n);b=Marshal.AllocHGlobal(n);if(!GetTokenInformation(t,25,b,n,out n))return -1;IntPtr sid=Marshal.ReadIntPtr(b);byte count=Marshal.ReadByte(GetSidSubAuthorityCount(sid));return Marshal.ReadInt32(GetSidSubAuthority(sid,(uint)(count-1)));}
        finally {if(b!=IntPtr.Zero)Marshal.FreeHGlobal(b);if(t!=IntPtr.Zero)CloseHandle(t);CloseHandle(h);}
    }
    static IntPtr DpiEnter() {try {IntPtr old=SetThreadDpiAwarenessContext(new IntPtr(-4));if(old==IntPtr.Zero)old=SetThreadDpiAwarenessContext(new IntPtr(-3));if(old==IntPtr.Zero)throw new InvalidOperationException("Physical DPI capture context unavailable; refusing ambiguous bounds");return old;}catch(EntryPointNotFoundException){throw new InvalidOperationException("Physical DPI capture context unsupported on this Windows version");}}
    static void DpiExit(IntPtr old) {if(old!=IntPtr.Zero)SetThreadDpiAwarenessContext(old);}
    public static bool Cloaked(IntPtr h) {int value;return DwmGetInt(h,14,out value,4)==0 && value!=0;}
    public static Rect PhysicalBounds(IntPtr h) {IntPtr old=DpiEnter();try{return Bounds(h);}finally{DpiExit(old);}}
    public static Rect VisibleFrame(IntPtr h) {Rect rect;if(DwmGetWindowAttribute(h,9,out rect,16)!=0)return PhysicalBounds(h);return rect;}
    public static bool Foreground(IntPtr h) {Restore(h);return SetForegroundWindow(h);}
    public static string LastMethod="";
    static Rect CheckedRegion(IntPtr h) {
            if(!IsWindowVisible(h)||IsIconic(h)||Cloaked(h)||GetForegroundWindow()!=h)throw new InvalidOperationException("Region capture requires the verified restored foreground window");
            Rect rect=VisibleFrame(h);int width=rect.Right-rect.Left,height=rect.Bottom-rect.Top;
            if(width<100||height<100||(long)width*height>40000000)throw new InvalidOperationException("Invalid target region");
            int x=GetSystemMetrics(76),y=GetSystemMetrics(77),w=GetSystemMetrics(78),z=GetSystemMetrics(79);
            if(rect.Left<x||rect.Top<y||rect.Right>x+w||rect.Bottom>y+z)throw new InvalidOperationException("Target region is not fully on the interactive desktop");
            bool reached=false;
            foreach(IntPtr other in Windows()) {
                if(other==h){reached=true;break;}
                if(IsIconic(other)||Cloaked(other))continue;
                Rect a=VisibleFrame(other);
                if(a.Left<rect.Right&&a.Right>rect.Left&&a.Top<rect.Bottom&&a.Bottom>rect.Top)throw new InvalidOperationException("Another visible window overlaps target region; class="+Class(other)+"; hwnd="+other.ToInt64()+"; no pixels retained");
            }
            if(!reached)throw new InvalidOperationException("Target no longer in visible window order");
            return rect;
    }
    public static Bitmap Region(IntPtr h,bool explicitlyEnabled) {
        if(!explicitlyEnabled)throw new InvalidOperationException("Verified window-region fallback not explicitly enabled");
        IntPtr old=DpiEnter();
        try {
            Rect rect=CheckedRegion(h);int width=rect.Right-rect.Left,height=rect.Bottom-rect.Top;
            Bitmap bitmap=new Bitmap(width,height);
            try {using(Graphics g=Graphics.FromImage(bitmap)){g.CopyFromScreen(rect.Left,rect.Top,0,0,new Size(width,height),CopyPixelOperation.SourceCopy);}Rect after=CheckedRegion(h);if(after.Left!=rect.Left||after.Top!=rect.Top||after.Right!=rect.Right||after.Bottom!=rect.Bottom)throw new InvalidOperationException("Target region changed during capture");LastMethod="Verified target-region CopyFromScreen";return bitmap;}catch{bitmap.Dispose();throw;}
        }finally{DpiExit(old);}
    }
    public static Rect Bounds(IntPtr h) {Rect r;if(!GetWindowRect(h,out r)) throw new InvalidOperationException("Window bounds unavailable");return r;}
    public static void Maximize(IntPtr h) {ShowWindowAsync(h,3);}
    public static void Restore(IntPtr h) {if(IsIconic(h)) ShowWindowAsync(h,9);}
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [StructLayout(LayoutKind.Sequential)] struct LastInputInfo {public uint Size,Time;}
    [DllImport("user32.dll")] static extern bool GetLastInputInfo(ref LastInputInfo info);
    public static long LastInputTick() {
        var info=new LastInputInfo {Size=(uint)Marshal.SizeOf(typeof(LastInputInfo))};
        return GetLastInputInfo(ref info)?(long)info.Time:-1;
    }
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h,out uint pid);
    delegate bool EnumWindowCallback(IntPtr h,IntPtr value);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumWindowCallback callback,IntPtr value);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr h,StringBuilder text,int size);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h,StringBuilder text,int size);
    public static IntPtr[] Windows() {
        IntPtr[] handles=new IntPtr[0];
        EnumWindows(delegate(IntPtr h,IntPtr v){if(IsWindowVisible(h)) {Array.Resize(ref handles,handles.Length+1);handles[handles.Length-1]=h;}return true;},IntPtr.Zero);
        return handles;
    }
    public static string Title(IntPtr h) {var s=new StringBuilder(512);GetWindowText(h,s,s.Capacity);return s.ToString();}
    public static string Class(IntPtr h) {var s=new StringBuilder(256);GetClassName(h,s,s.Capacity);return s.ToString();}
    [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h,uint command);
    [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr h,uint flags);
    [DllImport("user32.dll")] static extern bool IsWindowEnabled(IntPtr h);
    [DllImport("user32.dll",EntryPoint="GetWindowLongW")] static extern int GetWindowLong(IntPtr h,int index);
    public static long Owner(IntPtr h) {return GetWindow(h,4).ToInt64();}
    public static long Root(IntPtr h) {return GetAncestor(h,2).ToInt64();}
    public static bool Enabled(IntPtr h) {return IsWindowEnabled(h);}
    public static bool Tool(IntPtr h) {return (GetWindowLong(h,-20)&0x80)!=0;}
    public static Bitmap Window(IntPtr h) {
        IntPtr old=DpiEnter();try{return WindowCore(h);}finally{DpiExit(old);}
    }
    static Bitmap WindowCore(IntPtr h) {
        Rect r;
        if(h==IntPtr.Zero || !IsWindowVisible(h) || IsIconic(h) || !GetWindowRect(h,out r))
            throw new InvalidOperationException("Select a visible, restored utility window.");
        int w=r.Right-r.Left, height=r.Bottom-r.Top;
        if(w<100 || height<100 || w>16384 || height>16384 || (long)w*height>40000000)
            throw new InvalidOperationException("Invalid window dimensions.");
        Bitmap b=new Bitmap(w,height);
        try {
            using(Graphics g=Graphics.FromImage(b)) {
                IntPtr dc=g.GetHdc(); bool ok;
                try {ok=PrintWindow(h,dc,2);LastMethod="PrintWindow(2)";if(!ok){ok=PrintWindow(h,dc,0);LastMethod="PrintWindow(0)";}} finally {g.ReleaseHdc(dc);}
                if(!ok) throw new InvalidOperationException("PrintWindow returned false for the verified HWND; explicit reviewed target-region fallback is required.");
            }
            bool varied=false; int first=b.GetPixel(0,0).ToArgb();
            for(int x=0;x<w;x+=Math.Max(1,w/20)) for(int y=0;y<height;y+=Math.Max(1,height/20))
                if(b.GetPixel(x,y).ToArgb()!=first) varied=true;
            if(!varied) throw new InvalidOperationException("PrintWindow returned a blank image; explicit reviewed target-region fallback required.");
            return b;
        } catch {b.Dispose();throw;}
    }
}
