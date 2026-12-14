using System.Diagnostics;
using System.Security.Principal;
using System.Windows;
using LaptopSpecs.Core.Evidence;
using LaptopSpecs.Core.Infrastructure;

namespace LaptopSpecs.App;

public static class Program
{
    [STAThread]
    public static int Main(string[] args)
    {
        var startup = Stopwatch.StartNew();
        try
        {
            if(args.Length==1 && args[0]=="--verify-package") { PackageVerifier.Verify(AppContext.BaseDirectory); return 0; }
            if(args.Length==2 && args[0]=="--verify-bridge")
            {
                PackageVerifier.Verify(AppContext.BaseDirectory);
                var result=new HybridEvidenceRunner(AppContext.BaseDirectory).CaptureAsync(new("read-only-bridge-preflight","CPU","No capture — bridge preflight",[]),"000000000000",Path.GetFullPath(args[1]),CancellationToken.None,preflightOnly:true).GetAwaiter().GetResult();
                Console.WriteLine(System.Text.Json.JsonSerializer.Serialize(new{Status=result.Outcome.Status,Reason=result.Outcome.Reason,Images=result.Images.Length,Artifacts=result.Artifacts.Length,InspectionStarted=false}));
                return result.Outcome.Status=="PreflightVerified" && result.Images.Length==0 && result.Artifacts.Length==0?0:3;
            }
            if (args.Length == 3 && args[0] == "--capture-worker")
                return CaptureBroker.RunWorkerAsync(args[1], args[2]).GetAwaiter().GetResult();
            var testSession=TestSessionOptions.Parse(args);
            if(File.Exists(Path.Combine(AppContext.BaseDirectory,"Package Manifest.json")))
                PackageVerifier.Verify(AppContext.BaseDirectory);
            var elevated = new WindowsPrincipal(WindowsIdentity.GetCurrent()).IsInRole(WindowsBuiltInRole.Administrator);
            if (args.Contains("--elevated") && !elevated) throw new InvalidOperationException("Administrator token was not granted. Startup stopped.");
            if (!elevated && !args.Contains("--development") && testSession is null)
            {
                var start = PortableStartup.Elevation(Environment.ProcessPath!,AppContext.BaseDirectory);
                try { using var child = Process.Start(start); return child is null ? 1 : 0; }
                catch (System.ComponentModel.Win32Exception error) when(PortableStartup.UacCancelled(error)) { MessageBox.Show("Administrator launch was cancelled. Nothing was inspected.", "Laptop Specs startup"); return 1223; }
            }
            // Isolated development dashboards must not terminate or displace a real inspection.
            using var single = new Mutex(true, testSession is null?"Local\\LaptopSpecsV2-Interactive":"Local\\"+testSession.Pipe, out var first);
            if (!first) { MessageBox.Show("A Laptop Specs v2 dashboard is already open in this Windows session.", "Laptop Specs"); return 1; }
            Directory.SetCurrentDirectory(AppContext.BaseDirectory);
            var app = new Application();
            var handlingFatalError = false;
            app.DispatcherUnhandledException += async (_, e) =>
            {
                e.Handled = true;
                if (handlingFatalError) return;
                handlingFatalError = true;
                var detail = "The dashboard could not continue safely. Working and existing Logs are preserved. No inspection was saved.\n\n" + e.Exception.Message;
                try
                {
                    var id = await ExceptionJournal.WriteAsync(AppContext.BaseDirectory, "Unhandled WPF dispatcher event", e.Exception);
                    detail += "\n\nPrivate diagnostic reference: " + id + ". See Logs/Private-Exception-" + id + ".json.";
                }
                catch { detail += "\n\nThe diagnostic log could not be written. Preserve the displayed error and check output access."; }
                MessageBox.Show(detail + "\n\nClose this failed prototype and use the corrected build. Any unretained memory-only images were not saved.", "Dashboard stopped", MessageBoxButton.OK, MessageBoxImage.Error);
                app.Shutdown(1);
            };
            return app.Run(new MainWindow(elevated, startup, args.Contains("--development") && args.Contains("--development-capture"),testSession,startupConsent:!args.Contains("--development")));
        }
        catch (Exception error)
        {
            if(args.Length==1 && args[0]=="--verify-package") return 2;
            if(args.Length>=1 && args[0]=="--verify-bridge"){Console.Error.WriteLine(error);return 3;}
            var reference = "Private diagnostic log could not be written";
            try { reference = ExceptionJournal.WriteAsync(AppContext.BaseDirectory, "Application startup", error).GetAwaiter().GetResult(); } catch { }
            MessageBox.Show("Laptop Specs could not start: " + error.Message + "\n\n" + reference + ". Preserve Working and Logs.", "Startup error"); return 1;
        }
    }
}
