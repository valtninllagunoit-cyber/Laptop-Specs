using System.Runtime.InteropServices;
using System.Text.RegularExpressions;

namespace LaptopSpecs.Core.Evidence;

// One active display path as Windows Connecting and Configuring Displays (CCD) reports it.
// GDI numbers (\\.\DISPLAYn) are not Settings "Display n" numbers. The Dell Latitude 5490
// Alpha 4.5 inspection exposed \\.\DISPLAY9 while Settings labelled the same panel Display 1.
public sealed record NativeDisplay(int GdiNumber,string FriendlyName,bool FriendlyFromEdid,uint OutputTechnology,bool Internal,
    string Adapter,int Width,int Height,double RefreshHz,bool Primary)
{
    // Settings labels an embedded panel "Internal Display" and an external monitor by its friendly name.
    public string SettingsLabel=>Internal?"Internal Display":FriendlyName;
}

// Read-only CCD and GDI queries. Never changes resolution, refresh rate, topology or any monitor setting.
public static class NativeDisplayInventory
{
    private const uint OnlyActivePaths=0x2;
    private const int InsufficientBuffer=122;
    public const uint OutputInternal=0x80000000, OutputDisplayPortEmbedded=11, OutputUdiEmbedded=13;

    public static bool IsInternal(uint technology)=>technology is OutputInternal or OutputDisplayPortEmbedded or OutputUdiEmbedded;
    public static int GdiNumber(string name)=>Regex.Match(name??"",@"^\\\\\.\\DISPLAY([1-9]\d{0,2})$") is {Success:true} m?int.Parse(m.Groups[1].Value):0;
    // Friendly names are monitor model strings. Reject anything that could carry an account or path.
    public static string CleanName(string value)
    {
        var text=Regex.Replace(value??"",@"\s+"," ").Trim();
        return text.Length is >0 and <=64 && Regex.IsMatch(text,@"^[\p{L}\p{N} .,()®™+/_#&'-]+$") ? text : "";
    }

    // Adds NativeDisplays to the Graphics observations. Existing fields stay byte-for-byte meaningful.
    public static System.Text.Json.JsonElement Attach(System.Text.Json.JsonElement observations,IReadOnlyList<NativeDisplay> displays)
    {
        var node=observations.ValueKind==System.Text.Json.JsonValueKind.Object
            ?System.Text.Json.Nodes.JsonNode.Parse(observations.GetRawText())!.AsObject():new System.Text.Json.Nodes.JsonObject();
        node["NativeDisplays"]=System.Text.Json.JsonSerializer.SerializeToNode(displays.Select(d=>new{d.GdiNumber,d.FriendlyName,d.FriendlyFromEdid,
            d.OutputTechnology,d.Internal,d.Adapter,d.Width,d.Height,d.RefreshHz,d.Primary,d.SettingsLabel}).ToArray());
        return System.Text.Json.JsonSerializer.SerializeToElement(node);
    }

    // Adds NativeDisplays and a provider timing row. A failure leaves the collector observations untouched.
    public static async Task<LaptopSpecs.Core.Diagnostics.CollectorResult> SupplementAsync(LaptopSpecs.Core.Diagnostics.CollectorResult result,Func<Task<NativeDisplay[]>> read)
    {
        var started=DateTimeOffset.UtcNow;var clock=System.Diagnostics.Stopwatch.StartNew();
        string status;var observations=result.Observations;
        try{var displays=await read().ConfigureAwait(false);observations=Attach(observations,displays);status="Complete";}
        catch(Exception error) when (error is not OperationCanceledException){status=error is TimeoutException?"Timeout":"Unavailable";}
        var provenance=result.Provenance.ValueKind==System.Text.Json.JsonValueKind.Object
            ?System.Text.Json.Nodes.JsonNode.Parse(result.Provenance.GetRawText())!.AsObject():new System.Text.Json.Nodes.JsonObject();
        var providers=provenance["Providers"] as System.Text.Json.Nodes.JsonArray??[];
        providers.Add(new System.Text.Json.Nodes.JsonObject{["Provider"]="Native display identity",["Status"]=status,
            ["DurationSeconds"]=Math.Round(clock.Elapsed.TotalSeconds,3),["OffsetSeconds"]=Math.Round((started-result.StartedUtc).TotalSeconds,3)});
        provenance["Providers"]=providers;
        return result with {Observations=observations,Provenance=System.Text.Json.JsonSerializer.SerializeToElement(provenance)};
    }

    // Bounded: the caller keeps collecting if the display stack is slow or unavailable.
    public static async Task<NativeDisplay[]> ReadAsync(TimeSpan timeout,CancellationToken cancellation)
    {
        var work=Task.Run(Read,cancellation);
        if(await Task.WhenAny(work,Task.Delay(timeout,cancellation))!=work) throw new TimeoutException("Native display identity exceeded "+timeout.TotalSeconds+" s");
        return await work;
    }

    public static NativeDisplay[] Read()
    {
        for(int attempt=0;attempt<3;attempt++)
        {
            int status=GetDisplayConfigBufferSizes(OnlyActivePaths,out var pathCount,out var modeCount);
            if(status!=0) throw new InvalidOperationException("Display configuration sizes unavailable ("+status+")");
            var paths=new PathInfo[pathCount];var modes=new ModeInfo[modeCount];
            status=QueryDisplayConfig(OnlyActivePaths,ref pathCount,paths,ref modeCount,modes,IntPtr.Zero);
            if(status==InsufficientBuffer) continue; // Topology changed between the two calls.
            if(status!=0) throw new InvalidOperationException("Display configuration unavailable ("+status+")");
            var adapters=Adapters();
            var displays=new List<NativeDisplay>();
            foreach(var path in paths.Take((int)pathCount))
            {
                var source=new SourceName{Header=new(){Type=1,Size=(uint)Marshal.SizeOf<SourceName>(),AdapterId=path.SourceAdapter,Id=path.SourceId}};
                if(DisplayConfigGetDeviceInfo(ref source)!=0) continue;
                var target=new TargetName{Header=new(){Type=2,Size=(uint)Marshal.SizeOf<TargetName>(),AdapterId=path.TargetAdapter,Id=path.TargetId}};
                bool named=DisplayConfigGetDeviceInfo(ref target)==0;
                int width=0,height=0,x=int.MinValue,y=int.MinValue;
                if(path.SourceModeIndex<modeCount && modes[path.SourceModeIndex].InfoType==1)
                {
                    var mode=modes[path.SourceModeIndex];width=(int)mode.Width;height=(int)mode.Height;x=mode.PositionX;y=mode.PositionY;
                }
                double refresh=path.RefreshDenominator==0?0:Math.Round((double)path.RefreshNumerator/path.RefreshDenominator,2);
                uint technology=named?target.OutputTechnology:path.OutputTechnology;
                displays.Add(new(GdiNumber(source.GdiName),named?CleanName(target.FriendlyName):"",named && (target.Flags&1)!=0,technology,IsInternal(technology),
                    CleanName(adapters.GetValueOrDefault(source.GdiName,"")),width,height,refresh,x==0 && y==0));
            }
            return displays.Where(d=>d.GdiNumber>0).GroupBy(d=>d.GdiNumber).Select(g=>g.First()).OrderBy(d=>d.GdiNumber).ToArray();
        }
        throw new InvalidOperationException("Display configuration kept changing during enumeration");
    }

    private static Dictionary<string,string> Adapters()
    {
        var map=new Dictionary<string,string>(StringComparer.OrdinalIgnoreCase);
        for(uint index=0;index<64;index++)
        {
            var device=new DisplayDevice{Size=Marshal.SizeOf<DisplayDevice>()};
            if(!EnumDisplayDevices(null,index,ref device,0)) break;
            if(device.Name.Length>0) map[device.Name]=device.Description;
        }
        return map;
    }

    [StructLayout(LayoutKind.Sequential)] private struct Luid { public uint Low; public int High; }
    [StructLayout(LayoutKind.Sequential)] private struct PathInfo
    {
        public Luid SourceAdapter; public uint SourceId; public uint SourceModeIndex; public uint SourceStatus;
        public Luid TargetAdapter; public uint TargetId; public uint TargetModeIndex; public uint OutputTechnology; public uint Rotation; public uint Scaling;
        public uint RefreshNumerator; public uint RefreshDenominator; public uint ScanLineOrdering; public int TargetAvailable; public uint TargetStatus;
        public uint Flags;
    }
    [StructLayout(LayoutKind.Explicit,Size=64)] private struct ModeInfo
    {
        [FieldOffset(0)] public uint InfoType; [FieldOffset(4)] public uint Id; [FieldOffset(8)] public Luid Adapter;
        [FieldOffset(16)] public uint Width; [FieldOffset(20)] public uint Height; [FieldOffset(24)] public uint PixelFormat;
        [FieldOffset(28)] public int PositionX; [FieldOffset(32)] public int PositionY;
    }
    [StructLayout(LayoutKind.Sequential)] private struct Header { public uint Type; public uint Size; public Luid AdapterId; public uint Id; }
    [StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)] private struct SourceName
    {
        public Header Header; [MarshalAs(UnmanagedType.ByValTStr,SizeConst=32)] public string GdiName;
    }
    [StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)] private struct TargetName
    {
        public Header Header; public uint Flags; public uint OutputTechnology; public ushort EdidManufacturer; public ushort EdidProduct; public uint ConnectorInstance;
        [MarshalAs(UnmanagedType.ByValTStr,SizeConst=64)] public string FriendlyName;
        [MarshalAs(UnmanagedType.ByValTStr,SizeConst=128)] public string DevicePath;
    }
    [StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)] private struct DisplayDevice
    {
        public int Size; [MarshalAs(UnmanagedType.ByValTStr,SizeConst=32)] public string Name;
        [MarshalAs(UnmanagedType.ByValTStr,SizeConst=128)] public string Description; public uint State;
        [MarshalAs(UnmanagedType.ByValTStr,SizeConst=128)] public string Id; [MarshalAs(UnmanagedType.ByValTStr,SizeConst=128)] public string Key;
    }
    [DllImport("user32.dll")] private static extern int GetDisplayConfigBufferSizes(uint flags,out uint paths,out uint modes);
    [DllImport("user32.dll")] private static extern int QueryDisplayConfig(uint flags,ref uint pathCount,[Out] PathInfo[] paths,ref uint modeCount,[Out] ModeInfo[] modes,IntPtr topology);
    [DllImport("user32.dll")] private static extern int DisplayConfigGetDeviceInfo(ref SourceName request);
    [DllImport("user32.dll")] private static extern int DisplayConfigGetDeviceInfo(ref TargetName request);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] private static extern bool EnumDisplayDevices(string? device,uint index,ref DisplayDevice info,uint flags);
}
