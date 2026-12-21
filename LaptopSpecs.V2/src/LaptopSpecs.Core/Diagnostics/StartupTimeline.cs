using System.Diagnostics;
using System.Globalization;

namespace LaptopSpecs.Core.Diagnostics;

// Alpha 4.7 startup timeline. Monotonic inside this process; wall-clock only for the launcher hand-off and
// process creation, which happen in other processes. Holds timings only: no paths, names or identifiers.
public sealed class StartupTimeline
{
    public sealed record Stage(string Name,string State,DateTimeOffset StartUtc,double Seconds,bool UserWait=false,string Reason="");
    private readonly object gate=new();
    private readonly List<Stage> stages=[];
    private readonly long origin;
    private readonly DateTimeOffset originUtc;
    public DateTimeOffset? LauncherStartUtc {get;}
    public DateTimeOffset? ElevationRequestUtc {get;}
    public DateTimeOffset? ProcessStartUtc {get;}
    public DateTimeOffset? LauncherShownUtc {get;}
    // Launcher process id, used only to time when its status window closes (validated against its start time).
    public int? LauncherProcessId {get;init;}

    public StartupTimeline(DateTimeOffset? processStart,DateTimeOffset? launcherStart=null,DateTimeOffset? elevationRequest=null,long? originTimestamp=null,DateTimeOffset? originUtc=null,DateTimeOffset? launcherShown=null)
    {
        origin=originTimestamp??Stopwatch.GetTimestamp();this.originUtc=originUtc??DateTimeOffset.UtcNow;
        ProcessStartUtc=processStart;LauncherStartUtc=launcherStart;ElevationRequestUtc=elevationRequest;
        // Cross-process stages: only plausible, ordered values are recorded.
        if(launcherStart is {} ls && launcherShown is {} shown && shown>=ls && (elevationRequest is null || shown<=elevationRequest) && shown-ls<TimeSpan.FromMinutes(5))
        {
            LauncherShownUtc=shown;
            Add(new("Launcher start to status window shown","Completed",ls,(shown-ls).TotalSeconds));
        }
        if(launcherStart is {} l && elevationRequest is {} e && e>=l && e-l<TimeSpan.FromMinutes(5))
            Add(new("Launcher start to elevation request","Completed",l,(e-l).TotalSeconds));
        if(elevationRequest is {} r && processStart is {} p && p>=r && p-r<TimeSpan.FromMinutes(30))
            Add(new("Elevation request to elevated process (UAC prompt and approval)","Completed",r,(p-r).TotalSeconds,UserWait:true));
        if(processStart is {} s && this.originUtc>=s && this.originUtc-s<TimeSpan.FromMinutes(5))
            Add(new("Process creation to Main (runtime initialization)","Completed",s,(this.originUtc-s).TotalSeconds));
    }

    // Launcher hand-off: "--launch-trace <launcherStartTicks>:<elevationRequestTicks>[:<statusShownTicks>:<launcherPid>]"
    // (UTC ticks). Timing hints only: they never affect verification or elevation.
    public sealed record LaunchTrace(DateTimeOffset? Launcher,DateTimeOffset? Elevation,DateTimeOffset? Shown=null,int? ProcessId=null);
    public static (DateTimeOffset? Launcher,DateTimeOffset? Elevation) ParseLaunchTrace(string[] args,DateTimeOffset now)
    { var d=ParseLaunchDetails(args,now); return (d.Launcher,d.Elevation); }
    public static LaunchTrace ParseLaunchDetails(string[] args,DateTimeOffset now)
    {
        var none=new LaunchTrace(null,null);
        var i=Array.IndexOf(args,"--launch-trace");
        if(i<0 || i+1>=args.Length) return none;
        var parts=args[i+1].Split(':');
        if(parts.Length is not (2 or 4))return none;
        var values=new long[parts.Length];
        for(int n=0;n<parts.Length;n++)if(parts[n].Length>19 || !long.TryParse(parts[n],NumberStyles.None,CultureInfo.InvariantCulture,out values[n]))return none;
        DateTimeOffset? Valid(long ticks)=>ticks>DateTimeOffset.MinValue.UtcTicks && ticks<DateTimeOffset.MaxValue.UtcTicks
            && Math.Abs((now-new DateTimeOffset(ticks,TimeSpan.Zero)).TotalHours)<1?new DateTimeOffset(ticks,TimeSpan.Zero):null;
        if(parts.Length==2)return new(Valid(values[0]),Valid(values[1]));
        return new(Valid(values[0]),Valid(values[1]),Valid(values[2]),values[3] is > 0 and <= int.MaxValue?(int)values[3]:null);
    }
    // D7: what the runtime spent before Main. CPU versus waiting (mostly reads from the USB) and the page faults taken.
    public void DescribePreMain(double cpuSeconds,long pageFaults,long readBytes)
    {
        lock(gate)
        {
            var i=stages.FindIndex(s=>s.Name=="Process creation to Main (runtime initialization)");
            if(i<0)return;
            var wait=Math.Max(0,stages[i].Seconds-cpuSeconds);
            stages[i]=stages[i] with {Reason=string.Create(CultureInfo.InvariantCulture,
                $"CPU {cpuSeconds:F3}s; waiting {wait:F3}s (file reads, image page-ins, scheduling); {pageFaults} page faults; {readBytes/1048576.0:F1} MB read by file I/O")};
        }
    }
    public static string[] WithoutLaunchTrace(string[] args)
    {
        var i=Array.IndexOf(args,"--launch-trace");
        return i<0?args:args.Where((_,index)=>index!=i && index!=i+1).ToArray();
    }

    public double Elapsed=>Stopwatch.GetElapsedTime(origin).TotalSeconds;
    public DateTimeOffset Now=>originUtc+Stopwatch.GetElapsedTime(origin);
    public void Add(Stage stage){lock(gate)stages.Add(stage);}
    public Measurement Begin(string name,bool userWait=false)=>new(this,name,userWait);
    public Stage[] Stages {get{lock(gate)return stages.ToArray();}}
    public string Summary()=>string.Join("; ",Stages.Select(s=>$"{s.Name} {s.State} {s.Seconds:F3}s"));

    public DiagnosticEvent[] Events(string mode="Automatic")
    {
        var operation=Guid.NewGuid().ToString("N");
        return Stages.Select(s=>new DiagnosticEvent(operation,"Startup","",mode,s.Name,s.State,s.Seconds,s.UserWait?"Technician or UAC response time, not application processing":s.Reason)
            {StartUtc=s.StartUtc,FinishUtc=s.StartUtc.AddSeconds(s.Seconds),CriticalPath=!s.UserWait}).ToArray();
    }

    public sealed class Measurement:IDisposable
    {
        private readonly StartupTimeline owner;private readonly string name;private readonly bool user;
        private readonly long start=Stopwatch.GetTimestamp();private readonly DateTimeOffset startUtc;private bool done;
        internal Measurement(StartupTimeline owner,string name,bool user){this.owner=owner;this.name=name;this.user=user;startUtc=owner.Now;}
        public void Complete(string state="Completed",string reason=""){
            if(done)return;done=true;
            owner.Add(new(name,state,startUtc,Stopwatch.GetElapsedTime(start).TotalSeconds,user,reason));
        }
        public void Dispose()=>Complete();
    }
}
