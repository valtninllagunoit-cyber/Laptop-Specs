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
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern IntPtr FindWindowEx(IntPtr parent,IntPtr after,string cls,string title);
    [DllImport("user32.dll")] static extern IntPtr SendMessageTimeout(IntPtr hwnd,uint msg,IntPtr w,IntPtr l,uint flags,uint ms,out IntPtr result);
    public static void FitValueColumn(IntPtr window) {
        IntPtr list=FindWindowEx(window,IntPtr.Zero,"SysListView32",null),result;
        if(list==IntPtr.Zero || FindWindowEx(window,list,"SysListView32",null)!=IntPtr.Zero)return;
        uint owner,child;
        GetWindowThreadProcessId(window,out owner);GetWindowThreadProcessId(list,out child);
        if(owner==child && owner!=0)SendMessageTimeout(list,0x101e,new IntPtr(1),new IntPtr(-1),2,350,out result);
    }
    // Alpha 5.4: HP 15 notebook (5a0000000001): the value column was fitted once, before System Summary had loaded on a
    // slow HDD-bound machine, and the image showed every value cut to one letter. After content readiness the column is
    // fitted again and its width is read back. Returns -1 when the single owned list view is not identified, 0 while it
    // has no rows, otherwise the value column width in pixels. Messages carry no pointers (safe across processes).
    public static int ValueColumnWidth(IntPtr window) {
        IntPtr list=FindWindowEx(window,IntPtr.Zero,"SysListView32",null),result;
        if(list==IntPtr.Zero || FindWindowEx(window,list,"SysListView32",null)!=IntPtr.Zero)return -1;
        uint owner,child;
        GetWindowThreadProcessId(window,out owner);GetWindowThreadProcessId(list,out child);
        if(owner!=child || owner==0)return -1;
        if(SendMessageTimeout(list,0x1004,IntPtr.Zero,IntPtr.Zero,2,1000,out result)==IntPtr.Zero)return -1;
        if(result.ToInt64()<1)return 0;
        SendMessageTimeout(list,0x101e,new IntPtr(1),new IntPtr(-1),2,1000,out result);
        if(SendMessageTimeout(list,0x101d,new IntPtr(1),IntPtr.Zero,2,1000,out result)==IntPtr.Zero)return -1;
        return (int)result.ToInt64();
    }
    // Alpha 5.1: alternative evidence uses the classic Display adapter properties sheet. Page selection goes through the
    // documented property-sheet message (PSM_SETCURSEL, by index), never coordinates. Closing posts WM_CLOSE, which a
    // property sheet treats as Cancel: no setting is applied. Both act only on a window of the expected process.
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr hwnd,uint msg,IntPtr w,IntPtr l);
    static bool OwnedBy(IntPtr h,int pid) {uint owner;GetWindowThreadProcessId(h,out owner);return pid>0 && owner==(uint)pid;}
    public static bool SelectPropertySheetPage(IntPtr sheet,int pid,int index) {
        if(!OwnedBy(sheet,pid) || index<0 || index>8) return false;
        IntPtr result;
        return SendMessageTimeout(sheet,0x400+101,new IntPtr(index),IntPtr.Zero,2,1000,out result)!=IntPtr.Zero && result!=IntPtr.Zero;
    }
    public static bool CloseOwnedDialog(IntPtr h,int pid) {return OwnedBy(h,pid) && PostMessage(h,0x0010,IntPtr.Zero,IntPtr.Zero);}
    [DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr h);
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
            Bitmap cropped=CropVirtualizedCanvas(h,b);
            if(!ReferenceEquals(cropped,b)){b.Dispose();LastMethod+="; DPI-virtualized unpainted canvas removed";}
            return cropped;
        } catch {b.Dispose();throw;}
    }
    // Alpha 4.9 (A3): a DPI-unaware window (the PowerShell battery viewer) is sized here in physical pixels, but PrintWindow
    // paints it at its logical size. At 150 % a third of the canvas was never painted (the blank band in 07-Battery.png).
    // Crop only when the window DPI is below the monitor DPI and every pixel outside the logical area is still exactly
    // ARGB 0, i.e. untouched by PrintWindow. Painted pixels are never removed; DPI-aware utilities are unaffected.
    [DllImport("user32.dll")] static extern uint GetDpiForWindow(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr MonitorFromWindow(IntPtr h,uint flags);
    [DllImport("shcore.dll")] static extern int GetDpiForMonitor(IntPtr monitor,int type,out uint x,out uint y);
    static Bitmap CropVirtualizedCanvas(IntPtr h,Bitmap b) {
        uint windowDpi,monitorDpi,unused;
        try {
            windowDpi=GetDpiForWindow(h);
            if(GetDpiForMonitor(MonitorFromWindow(h,2),0,out monitorDpi,out unused)!=0)return b;
        } catch(EntryPointNotFoundException) {return b;} catch(DllNotFoundException) {return b;}
        return CropUnpainted(b,windowDpi,monitorDpi);
    }
    public static Bitmap CropUnpainted(Bitmap b,uint windowDpi,uint monitorDpi) {
        if(windowDpi==0 || monitorDpi<=windowDpi)return b;
        int w=(int)Math.Round(b.Width*(double)windowDpi/monitorDpi),height=(int)Math.Round(b.Height*(double)windowDpi/monitorDpi);
        if(w<100 || height<100 || (w>=b.Width && height>=b.Height))return b;
        var all=new Rectangle(0,0,b.Width,b.Height);
        var data=b.LockBits(all,System.Drawing.Imaging.ImageLockMode.ReadOnly,System.Drawing.Imaging.PixelFormat.Format32bppArgb);
        try {
            var row=new int[b.Width];
            for(int y=0;y<b.Height;y++) {
                Marshal.Copy(IntPtr.Add(data.Scan0,y*data.Stride),row,0,b.Width);
                for(int x=(y<height?w:0);x<b.Width;x++) if(row[x]!=0) return b;
            }
        } finally {b.UnlockBits(data);}
        return b.Clone(new Rectangle(0,0,w,height),System.Drawing.Imaging.PixelFormat.Format32bppArgb);
    }
    // Alpha 5.1: fraction of pixels in a region that differ clearly from its most common colour. Rendered text
    // gives a few percent; a region whose controls exist in UI Automation but are not yet painted gives ~0.
    // Measures only; never alters pixels. Out-of-bitmap regions are clipped; an empty region returns 0.
    public static double InkFraction(Bitmap b,int x,int y,int w,int h) {
        int left=Math.Max(0,x),top=Math.Max(0,y),right=Math.Min(b.Width,x+w),bottom=Math.Min(b.Height,y+h);
        if(right<=left || bottom<=top) return 0;
        var area=new Rectangle(left,top,right-left,bottom-top);
        var data=b.LockBits(area,System.Drawing.Imaging.ImageLockMode.ReadOnly,System.Drawing.Imaging.PixelFormat.Format32bppArgb);
        try {
            var row=new int[area.Width];var pixels=new int[area.Width*area.Height];
            for(int r=0;r<area.Height;r++){
                Marshal.Copy(IntPtr.Add(data.Scan0,r*data.Stride),row,0,area.Width);
                Array.Copy(row,0,pixels,r*area.Width,area.Width);
            }
            // Most common colour by sorting a copy (no collection types: this file also compiles in PowerShell 7).
            var sorted=new int[pixels.Length];
            for(int i=0;i<pixels.Length;i++) sorted[i]=pixels[i]&0xFFFFFF;
            Array.Sort(sorted);
            int background=sorted[0],best=0,run=0;
            for(int i=0;i<sorted.Length;i++){run=(i>0 && sorted[i]==sorted[i-1])?run+1:1;if(run>best){best=run;background=sorted[i];}}
            int br=(background>>16)&255,bg=(background>>8)&255,bb=background&255,ink=0;
            foreach(int p in pixels){
                int d=Math.Abs(((p>>16)&255)-br)+Math.Abs(((p>>8)&255)-bg)+Math.Abs((p&255)-bb);
                if(d>=96) ink++;
            }
            return (double)ink/pixels.Length;
        } finally {b.UnlockBits(data);}
    }
}
