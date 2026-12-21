using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.CompilerServices;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Windows.Threading;
using LaptopSpecs.App;
using LaptopSpecs.Core.Diagnostics;
using LaptopSpecs.Core.Evidence;
using Xunit;
using static LaptopSpecs.UnitTests.GalleryFixture;

namespace LaptopSpecs.UnitTests;

// Alpha 4.9 regressions from the 4.8 workplace runs 5a0000000008 and 5a0000000009 (Dell Latitude 7420, FAT32 USB).
public sealed class Alpha49Tests
{
    private static string Repo([CallerFilePath] string file="")=>Path.GetFullPath(Path.Combine(Path.GetDirectoryName(file)!,"..",".."));
    private static string Source(string relative)=>File.ReadAllText(Path.Combine(Repo(),relative));
    private static string Method(string source,string signature)
    {
        int start=source.IndexOf(signature,StringComparison.Ordinal);Assert.True(start>=0,signature);
        int open=source.IndexOf('{',start),depth=0;
        for(int i=open;i<source.Length;i++){if(source[i]=='{')depth++;else if(source[i]=='}' && --depth==0)return source[start..(i+1)];}
        throw new InvalidOperationException(signature);
    }
    private static string Root()=>Path.Combine(Path.GetTempPath(),"LS49",Guid.NewGuid().ToString("N"));

    // H1: after every capture the 4.8 loop awaited a 4.0 s removable-media append before the next target.
    [Fact]public void CaptureLoopDoesNotWaitForTheTimelineAppend()
    {
        var core=Method(Source("src/LaptopSpecs.App/InspectionViewModel.cs"),"private async Task CaptureTargetCoreAsync(");
        Assert.Contains("_=TraceBatchAsync(batch);",core);
        Assert.DoesNotContain("await TraceBatchAsync(batch);",core);
        Assert.DoesNotContain("await TraceAsync(",Method(Source("src/LaptopSpecs.App/InspectionViewModel.cs"),"private async Task CaptureAllAsync("));
    }

    [Fact]public void SaveDoesNotWaitForItsStartMarkerButFailuresStillAwaitTheirRecord()
    {
        var save=Method(Source("src/LaptopSpecs.App/InspectionViewModel.cs"),"private async Task SaveAsync(");
        Assert.Contains("_=TraceBatchAsync([intent]);",save);
        Assert.Contains("await TraceBatchAsync([(intent with {State=error is OperationCanceledException?\"Cancelled\":\"Failed\"",save);
    }

    // H2: GetVolumeNameForVolumeMountPoint waited behind USB flushes on the dispatcher and held every continuation.
    [Fact]public void VolumeChecksNeverRunOnTheDispatcher()
    {
        var model=Source("src/LaptopSpecs.App/InspectionViewModel.cs");
        foreach(var name in new[]{"private async Task CollectAsync(","private async Task CaptureTargetCoreAsync(","private async Task SaveAsync(","private async Task RunAsync("})
            Assert.DoesNotContain("media.Verify();",Method(model,name));
        Assert.Contains("Task.Run(media.Verify,token)",model);
        // The journal link itself starts on the thread pool even when the previous link has already finished.
        Assert.Contains("journalTail=Task.Run(()=>AppendJournalAsync(previous))",model);
    }

    [Fact]public void JournalReportsStepTimingsAndKeepsDurableFlushPolicy()
    {
        var root=Root();var id="a1b2c3d4e5f6";
        var routine=new DiagnosticEvent("op","CPU","t","Automatic","Queue","Included",0);
        var attempt=new DiagnosticEvent("op","CPU","t","Automatic","Attempt","Captured",1.2);
        var first=CaptureJournal.WriteBatchAsync(root,id,[routine]).GetAwaiter().GetResult();
        var second=CaptureJournal.WriteBatchAsync(root,id,[routine with {Stage="Discovery"},attempt]).GetAwaiter().GetResult();
        Assert.False(first.Durable);Assert.Equal(0,first.DurableFlushSeconds);Assert.Equal(1,first.Events);
        Assert.True(second.Durable);Assert.Equal(2,second.Events);
        Assert.Matches(@"^2 events; open \d+\.\d{3}s(?: \(folder \d+\.\d{3}s\))?; append \d+\.\d{3}s; durable flush \d+\.\d{3}s$",second.Describe());
        var stages=File.ReadAllLines(PerformanceJournal.Timeline(root,id)).Select(l=>JsonDocument.Parse(l).RootElement.GetProperty("Event").GetProperty("Stage").GetString()!).ToArray();
        Assert.Equal(["Queue","Discovery","Attempt"],stages);
        foreach(var state in new[]{"Started","Failed","Cancelled","Timeout"})Assert.True(CaptureJournal.RequiresDurableFlush([routine with {State=state}]),state);
    }

    // H4: cold WMI left Storage Partial ("Requires Verification", no disk health) on 5a0000000009.
    [Fact]public void OnlyTimedOutPartialOrUnavailableCollectorsAreRetried()
    {
        var complete=Result("Storage");
        var picked=InspectionViewModel.TimedOutCollectors([
            complete with {Status="Partial",TimedOut=true},Result("Cpu") with {TimedOut=true},
            Result("Memory") with {Status="Partial"},Result("Battery") with {Status="Unavailable",TimedOut=true}]);
        Assert.Equal(["Storage","Battery"],picked);
        Assert.True(InspectionViewModel.CollectorRank("Complete")>InspectionViewModel.CollectorRank("Partial"));
        Assert.True(InspectionViewModel.CollectorRank("Partial")>InspectionViewModel.CollectorRank("Unavailable"));
    }

    private sealed class ColdStorage(bool recovers) : IInspectionExecution
    {
        public int StorageCalls;
        public async Task<CollectorResult> CollectAsync(string name,string workspace,CancellationToken token)
        {
            await Task.Delay(4,token);
            if(name!="Storage")return Result(name);
            return ++StorageCalls==1 || !recovers ? Result(name) with {Status="Partial",TimedOut=true,Warnings=["Disks Timeout"]} : Result(name);
        }
        public Task<HybridCaptureResult> CaptureAsync(CaptureTarget target,string inspection,string workspace,CancellationToken token,bool assisted,int? index)=>
            Task.FromResult(new HybridCaptureResult([Image(target)],[],new(target.Id,target.Category,target.Label,"Captured","SYNTHETIC",.1)));
    }
    private static void Sta(Func<Task> action)
    {
        Exception? failure=null;
        var thread=new Thread(()=>{
            var dispatcher=Dispatcher.CurrentDispatcher;
            SynchronizationContext.SetSynchronizationContext(new DispatcherSynchronizationContext(dispatcher));
            dispatcher.BeginInvoke(async()=>{try{await action();}catch(Exception ex){failure=ex;}finally{dispatcher.InvokeShutdown();}});
            Dispatcher.Run();
        });
        thread.SetApartmentState(ApartmentState.STA);thread.Start();
        Assert.True(thread.Join(40000));if(failure!=null)throw new Exception("Alpha 4.9 STA",failure);
    }
    private static async Task Idle(InspectionViewModel model)
    {
        var clock=Stopwatch.StartNew();
        while(model.Busy){Assert.True(clock.Elapsed.TotalSeconds<20,"Dispatcher deadline");await Task.Delay(10);}
    }

    [Fact]public void TimedOutStorageIsRetriedOnceAutomaticallyAndRecovers()=>Sta(async()=>{
        var fixture=new ColdStorage(recovers:true);var model=new InspectionViewModel(false,Root(),fixture);
        model.StartAuthorizedInspection();await Idle(model);
        Assert.Equal(2,fixture.StorageCalls);
        Assert.Equal("Complete",model.Results.Single(r=>r.Collector=="Storage").Status);
        await model.FlushDiagnosticsAsync(TimeSpan.FromSeconds(10));
        Assert.False(model.DiagnosticsPending);
    });

    [Fact]public void PersistentTimeoutRetriesOnlyOnceAndKeepsFirstObservations()=>Sta(async()=>{
        var fixture=new ColdStorage(recovers:false);var model=new InspectionViewModel(false,Root(),fixture);
        model.StartAuthorizedInspection();await Idle(model);
        Assert.Equal(2,fixture.StorageCalls);
        var storage=model.Results.Single(r=>r.Collector=="Storage");
        Assert.Equal("Partial",storage.Status);
        Assert.Contains("Retry did not improve the result. Previous observations retained.",storage.Warnings);
    });

    // D1: the 4.8 launcher had exited before the dashboard looked it up.
    [Fact]public void LauncherHandleIsHeldFromMainBeforeVerification()
    {
        var program=Source("src/LaptopSpecs.App/Program.cs");
        int watch=program.IndexOf("Bootstrap.WatchLauncher(launch.ProcessId,launch.Launcher);",StringComparison.Ordinal);
        Assert.True(watch>0 && watch<program.IndexOf("PackageVerifier.Verify(",StringComparison.Ordinal));
        Assert.Contains("if(lead<-1 || lead>60){process.Dispose();return;}",program);
        Assert.Contains("Bootstrap.Launcher is not {} launcher",Source("src/LaptopSpecs.App/InspectionViewModel.cs"));
    }

    [Fact]public void ClosingWaitsBoundedForQueuedDiagnostics()
    {
        var window=Source("src/LaptopSpecs.App/MainWindow.xaml.cs");
        Assert.Contains("model.DiagnosticsPending",window);
        Assert.Contains("FlushDiagnosticsAsync(TimeSpan.FromSeconds(15))",window);
        Assert.Contains("QueuePerformanceExport();",Method(Source("src/LaptopSpecs.App/InspectionViewModel.cs"),"private async Task RunAsync("));
    }

    [Fact]public void MissingEvidenceHeaderUsesWarningColour()
    {
        Assert.Contains("<DataTrigger Binding=\"{Binding QuickAttention}\" Value=\"True\"><Setter Property=\"Foreground\" Value=\"#9A4D00\"/>",Source("src/LaptopSpecs.App/QuickView.xaml"));
        Sta(()=>{Assert.False(new InspectionViewModel(false,Root(),new ColdStorage(true)).QuickAttention);return Task.CompletedTask;});
    }

    // Version pin, updated for each release (Alpha 5.2 replaced the 5.1 values).
    [Fact]public void VersionIsCurrentRelease()
    {
        Assert.Contains("<Version>2.0.0-alpha.5.4</Version>",Source("Directory.Build.props"));
        Assert.Contains("\"DIAGNOSTICS/Alpha-5.4\"",Source("src/LaptopSpecs.App/Program.cs"));
        Assert.Contains("\"DIAGNOSTICS/Alpha-5.4\"",Source("src/LaptopSpecs.App/InspectionViewModel.cs"));
        Assert.DoesNotMatch(new Regex("Alpha 4\\.[89] Quick Inspection"),Source("src/LaptopSpecs.Core/Reporting/ReportWriter.cs"));
    }
}
