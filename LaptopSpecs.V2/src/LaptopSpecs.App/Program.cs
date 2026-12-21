using System.Diagnostics;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Security.Principal;
using LaptopSpecs.Core.Evidence;
using LaptopSpecs.Core.Diagnostics;
using LaptopSpecs.Core.Infrastructure;

namespace LaptopSpecs.App;

// Alpha 4.8 bootstrap. Main must not reference WPF (or any other unpinned UI) types: the JIT resolves every type a
// method references when it compiles that method, so a WPF reference here maps PresentationFramework, PresentationCore,
// WindowsBase and System.Xaml before PackageVerifier runs (confirmed on 4.7). Everything after verification lives in
// Dashboard.Run, which is never inlined. Before verification only the runtime, the launcher-pinned LaptopSpecs and
// LaptopSpecs.Core assemblies, and the framework libraries the verifier itself needs are loaded.
public static class Program
{
    internal static string ErrorRoot()=>SafePaths.Child(LaptopSpecs.Core.Reporting.ReportWriter.OutputRoot(AppContext.BaseDirectory),"DIAGNOSTICS/Alpha-5.4");
    [STAThread]
    public static int Main(string[] args)
    {
        var startup = Stopwatch.StartNew();
        var package= new Stopwatch();
        var launch=StartupTimeline.ParseLaunchDetails(args,DateTimeOffset.UtcNow);
        args=StartupTimeline.WithoutLaunchTrace(args);
        DateTimeOffset? created=null;double cpu=-1;
        try{using var self=Process.GetCurrentProcess();created=self.StartTime.ToUniversalTime();cpu=self.TotalProcessorTime.TotalSeconds;}catch(Exception){}
        var timeline=new StartupTimeline(created,launch.Launcher,launch.Elevation,launcherShown:launch.Shown){LauncherProcessId=launch.ProcessId};
        if(cpu>=0)timeline.DescribePreMain(cpu,Bootstrap.PageFaults(),Bootstrap.ReadBytes());
        // D1 (Alpha 4.9): hold the launcher's process handle from the start. In 4.8 the launcher had usually exited before
        // the dashboard looked it up, so "launcher status window closed" was never recorded on the workplace runs.
        Bootstrap.WatchLauncher(launch.ProcessId,launch.Launcher);
        try
        {
            if(args.Length>=1 && args[0]=="--verify-package" && args.Length<=2)
            {
                PackageVerifier.Verify(AppContext.BaseDirectory);
                // Read-only evidence for the build gate: the assemblies loaded once verification has finished.
                if(args.Length==2 && args[1]=="--list-assemblies")foreach(var name in Bootstrap.LoadedAssemblies())Console.WriteLine(name);
                return args.Length==1 || args[1]=="--list-assemblies"?0:2;
            }
            if(args.Length==2 && args[0]=="--verify-bridge") return Bootstrap.VerifyBridge(args[1]);
            if (args.Length == 3 && args[0] == "--capture-worker") return Bootstrap.CaptureWorker(args[1], args[2]);
            var testSession=TestSessionOptions.Parse(args);
            var elevated = new WindowsPrincipal(WindowsIdentity.GetCurrent()).IsInRole(WindowsBuiltInRole.Administrator);
            if (args.Contains("--elevated") && !elevated) throw new InvalidOperationException("Administrator token was not granted. Startup stopped.");
            if (!elevated && !args.Contains("--development") && testSession is null)
            {
                // Elevate first. The elevated instance verifies every package file before any dashboard assembly loads.
                var start = PortableStartup.Elevation(Environment.ProcessPath!,AppContext.BaseDirectory,created??DateTimeOffset.UtcNow,DateTimeOffset.UtcNow);
                try { using var child = Process.Start(start); return child is null ? 1 : 0; }
                catch (System.ComponentModel.Win32Exception error) when(PortableStartup.UacCancelled(error)) { NativeDialog.Show("Administrator launch was cancelled. Nothing was inspected.", "Laptop Specs startup"); return 1223; }
            }
            // Isolated development dashboards must not terminate or displace a real inspection.
            using var single = new Mutex(true, testSession is null?"Local\\LaptopSpecsV2-Interactive":"Local\\"+testSession.Pipe, out var first);
            if (!first) { NativeDialog.Show("A Laptop Specs v2 dashboard is already open in this Windows session.", "Laptop Specs"); return 1; }
            var packageStart=DateTimeOffset.UtcNow;
            package.Start();
            using(var verification=timeline.Begin("Package verification (every file, SHA-256)"))
            {
#if !PORTABLE_RELEASE
                if(File.Exists(Path.Combine(AppContext.BaseDirectory,"Package Manifest.json")))
#endif
                    verification.Complete("Verified",PackageVerifier.Verify(AppContext.BaseDirectory)+" files; "+Bootstrap.LoadedAssemblies().Length+" assemblies loaded before UI");
            }
            package.Stop();
            Directory.SetCurrentDirectory(AppContext.BaseDirectory);
            return Dashboard.Run(new(elevated,startup,args,testSession,package.Elapsed.TotalSeconds,packageStart,timeline));
        }
        catch (Exception error)
        {
            if(args.Length>=1 && args[0]=="--verify-package") return 2;
            if(args.Length>=1 && args[0]=="--verify-bridge"){Console.Error.WriteLine(error);return 3;}
            var reference = "Private diagnostic log could not be written";
            try {
                var version=FileVersionInfo.GetVersionInfo(typeof(Program).Assembly.Location).ProductVersion;
                var stage=package.IsRunning?"Package verification":"Application startup";
                reference = ExceptionJournal.WriteAsync(ErrorRoot(), $"{stage} failed · {version} · startup {startup.Elapsed.TotalSeconds:F3}s · verification {package.Elapsed.TotalSeconds:F3}s · timeline {timeline.Summary()}", error).GetAwaiter().GetResult();
            } catch { }
            NativeDialog.Show("Laptop Specs could not start: " + error.Message + "\n\n" + reference + ". Preserve Working and Logs.", "Startup error"); return 1;
        }
    }
}

internal static class Bootstrap
{
    internal static Process? Launcher {get;private set;}
    // Accepts only a process that started at most 60 s before the launcher reported its own start, so a reused PID
    // from an unrelated program is never observed. Timings only; nothing is sent to the launcher.
    internal static void WatchLauncher(int? processId,DateTimeOffset? launched)
    {
        if(processId is not int id || launched is not DateTimeOffset at)return;
        try{
            var process=Process.GetProcessById(id);
            var lead=(at.UtcDateTime-process.StartTime.ToUniversalTime()).TotalSeconds;
            if(lead<-1 || lead>60){process.Dispose();return;}
            Launcher=process;
        }catch(Exception e)when(e is ArgumentException or InvalidOperationException or System.ComponentModel.Win32Exception){}
    }
    [StructLayout(LayoutKind.Sequential)] private struct IoCounters{public ulong Reads,Writes,Other,ReadBytes,WriteBytes,OtherBytes;}
    [StructLayout(LayoutKind.Sequential)] private struct MemoryCounters{public uint Size,PageFaults;public nuint Peak,WorkingSet,PeakPaged,Paged,PeakNonPaged,NonPaged,Pagefile,PeakPagefile;}
    [DllImport("kernel32.dll")] private static extern IntPtr GetCurrentProcess();
    [DllImport("kernel32.dll")] private static extern bool GetProcessIoCounters(IntPtr process,out IoCounters counters);
    [DllImport("kernel32.dll",EntryPoint="K32GetProcessMemoryInfo")] private static extern bool GetProcessMemoryInfo(IntPtr process,ref MemoryCounters counters,uint size);
    internal static long ReadBytes(){try{return GetProcessIoCounters(GetCurrentProcess(),out var c)?(long)c.ReadBytes:-1;}catch(Exception){return -1;}}
    internal static long PageFaults(){try{var c=new MemoryCounters{Size=(uint)Marshal.SizeOf<MemoryCounters>()};return GetProcessMemoryInfo(GetCurrentProcess(),ref c,c.Size)?c.PageFaults:-1;}catch(Exception){return -1;}}
    // Simple names only: no paths or identifiers.
    internal static string[] LoadedAssemblies()=>AppDomain.CurrentDomain.GetAssemblies().Select(a=>a.GetName().Name??"").Where(n=>n.Length>0).Order(StringComparer.Ordinal).ToArray();
    internal static readonly string[] UiAssemblies=["PresentationFramework","PresentationCore","WindowsBase","System.Xaml","System.Windows.Forms","System.Drawing.Common","System.Windows.Forms.Primitives"];

    [MethodImpl(MethodImplOptions.NoInlining)]
    internal static int VerifyBridge(string workspace)
    {
        PackageVerifier.Verify(AppContext.BaseDirectory);
        var result=new HybridEvidenceRunner(AppContext.BaseDirectory).CaptureAsync(new("read-only-bridge-preflight","CPU","No capture — bridge preflight",[]),"000000000000",Path.GetFullPath(workspace),CancellationToken.None,preflightOnly:true).GetAwaiter().GetResult();
        Console.WriteLine(System.Text.Json.JsonSerializer.Serialize(new{Status=result.Outcome.Status,Reason=result.Outcome.Reason,Images=result.Images.Length,Artifacts=result.Artifacts.Length,InspectionStarted=false}));
        return result.Outcome.Status=="PreflightVerified" && result.Images.Length==0 && result.Artifacts.Length==0?0:3;
    }
    [MethodImpl(MethodImplOptions.NoInlining)]
    internal static int CaptureWorker(string pipe,string token)=>CaptureBroker.RunWorkerAsync(pipe,token).GetAwaiter().GetResult();
}

// Native message box for bootstrap errors, so reporting a failure does not load WPF before (or instead of) verification.
internal static class NativeDialog
{
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] private static extern int MessageBoxW(IntPtr owner,string text,string caption,uint type);
    internal static void Show(string text,string caption){try{MessageBoxW(IntPtr.Zero,text,caption,0x00000040|0x00010000);}catch(Exception){}}
}

internal sealed record DashboardStart(bool Elevated,Stopwatch Startup,string[] Args,TestSessionOptions? TestSession,double PackageSeconds,DateTimeOffset PackageStart,StartupTimeline Timeline);

// Everything that needs WPF. Only reached after full package verification.
internal static class Dashboard
{
    [MethodImpl(MethodImplOptions.NoInlining)]
    internal static int Run(DashboardStart s)
    {
        // Fallback switch for the Alpha 4.8 collector host warm-up.
        LaptopSpecs.Core.Diagnostics.CollectorRunner.HostWarmUpEnabled=!s.Args.Contains("--no-host-warmup");
        // Fallback switch for the Alpha 4.8 capture worker pre-start (one standby worker, sequential requests).
        HybridEvidenceRunner.PrestartEnabled=!s.Args.Contains("--no-worker-prestart");
        var construction=s.Timeline.Begin("WPF application and main window construction");
        var app = new System.Windows.Application();
        var handlingFatalError = false;
        app.DispatcherUnhandledException += async (_, e) =>
        {
            e.Handled = true;
            if (handlingFatalError) return;
            handlingFatalError = true;
            var detail = "The dashboard could not continue safely. Working and existing Logs are preserved. No inspection was saved.\n\n" + e.Exception.Message;
            try
            {
                var id = await ExceptionJournal.WriteAsync(Program.ErrorRoot(), "Unhandled WPF dispatcher event", e.Exception);
                detail += "\n\nPrivate diagnostic reference: " + id + ". See Logs/Private-Exception-" + id + ".json.";
            }
            catch { detail += "\n\nThe diagnostic log could not be written. Preserve the displayed error and check output access."; }
            System.Windows.MessageBox.Show(detail + "\n\nClose this failed prototype and use the corrected build. Any unretained memory-only images were not saved.", "Dashboard stopped", System.Windows.MessageBoxButton.OK, System.Windows.MessageBoxImage.Error);
            app.Shutdown(1);
        };
        var window=new MainWindow(s.Elevated, s.Startup, s.Args.Contains("--development") && s.Args.Contains("--development-capture"),s.TestSession,
            startupConsent:!s.Args.Contains("--development"),packageSeconds:s.PackageSeconds,packageStart:s.PackageStart,timeline:s.Timeline);
        construction.Complete();
        return app.Run(window);
    }
}
