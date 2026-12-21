using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.CompilerServices;
using System.Text.Json;
using System.Windows.Threading;
using LaptopSpecs.App;
using LaptopSpecs.Core.Diagnostics;
using LaptopSpecs.Core.Evidence;
using LaptopSpecs.Core.Reporting;
using Xunit;
using static LaptopSpecs.UnitTests.GalleryFixture;

namespace LaptopSpecs.UnitTests;

// Alpha 5.0 regressions from the Alpha 4.9 workplace runs 5a0000000006 and 5a0000000005
// (Intel NUC7i7BNH, Windows 10 Home 22H2 19045, Microsoft Basic Display Adapter, FAT32 USB).
// Unit and integration level only: no Windows 10 UI is available on the development machine.
public sealed class Alpha50Tests
{
    private static string Repo([CallerFilePath] string file="")=>Path.GetFullPath(Path.Combine(Path.GetDirectoryName(file)!,"..",".."));
    private static string Source(string relative)=>File.ReadAllText(Path.Combine(Repo(),relative));
    private static string Root()=>Path.Combine(Path.GetTempPath(),"LS50",Guid.NewGuid().ToString("N"));
    private static DiagnosticEvent Event(string stage,string state="Completed")=>new(Guid.NewGuid().ToString("N"),"CPU","t","Automatic",stage,state,0.1);
    private static string[] Stages(string root,string id)=>CaptureJournal.ReadTimelineLinesAsync(root,id).GetAwaiter().GetResult()
        .Select(l=>JsonDocument.Parse(l).RootElement.GetProperty("Event").GetProperty("Stage").GetString()!).ToArray();

    // D-P0 root cause: File.ReadLines (FileShare.Read) in the export made a concurrent append fail. Reproduced here
    // with the 4.9 share mode; the 5.0 reader shares read/write, so an append during the read succeeds.
    [Fact]public void AppendDuringTimelineReadSucceeds()
    {
        var root=Root();var id="a50000000001";
        CaptureJournal.WriteBatchAsync(root,id,[Event("Queue")]).GetAwaiter().GetResult();
        using(var reader=new FileStream(PerformanceJournal.Timeline(root,id),FileMode.Open,FileAccess.Read,FileShare.ReadWrite|FileShare.Delete))
        {
            var timing=CaptureJournal.WriteBatchAsync(root,id,[Event("Attempt","Started")]).GetAwaiter().GetResult();
            Assert.Equal(0,timing.SharingRetries);
        }
        Assert.Equal(["Queue","Attempt"],Stages(root,id));
    }

    [Fact]public void FourNineShareModeIsTheConfirmedConflict()
    {
        var root=Root();var id="a50000000002";
        CaptureJournal.WriteBatchAsync(root,id,[Event("Queue")]).GetAwaiter().GetResult();
        var clock=Stopwatch.StartNew();
        using(var reader=new FileStream(PerformanceJournal.Timeline(root,id),FileMode.Open,FileAccess.Read,FileShare.Read))
        {
            var error=Assert.ThrowsAny<IOException>(()=>CaptureJournal.WriteBatchAsync(root,id,[Event("Attempt","Started")]).GetAwaiter().GetResult());
            Assert.True(CaptureJournal.IsSharingViolation(error));
        }
        // Bounded: three short retries, then the error reaches the caller instead of blocking the chain.
        Assert.True(clock.Elapsed.TotalSeconds<3,"bounded sharing retry");
        Assert.Equal(["Queue"],Stages(root,id));
    }

    [Fact]public void TransientLockIsRetriedAndTheBatchIsWritten()
    {
        var root=Root();var id="a50000000003";
        CaptureJournal.WriteBatchAsync(root,id,[Event("Queue")]).GetAwaiter().GetResult();
        var reader=new FileStream(PerformanceJournal.Timeline(root,id),FileMode.Open,FileAccess.Read,FileShare.Read);
        _=Task.Delay(120).ContinueWith(_=>reader.Dispose());
        var timing=CaptureJournal.WriteBatchAsync(root,id,[Event("Attempt","Started")]).GetAwaiter().GetResult();
        Assert.InRange(timing.SharingRetries,1,3);
        Assert.Contains("sharing-violation retries",timing.Describe());
        Assert.Equal(["Queue","Attempt"],Stages(root,id));
    }

    // The export now reads inside the journal gate: appends racing the export never lose a line. Exports themselves
    // are serialized by the app's export chain, as here.
    [Fact]public void ExportsRacingAppendsLoseNoEvents()
    {
        var root=Root();var id="a50000000004";
        CaptureJournal.WriteBatchAsync(root,id,[Event("Queue")]).GetAwaiter().GetResult();
        var exports=Task.Run(()=>{for(int i=0;i<6;i++)PerformanceJournal.Export(root,id,"Laptop Specs v2.0.0 Alpha 5.0 Quick Inspection · test+00000000","",[],1);});
        var writes=Enumerable.Range(0,40).Select(i=>Task.Run(()=>CaptureJournal.WriteBatchAsync(root,id,[Event("Attempt "+i)]))).ToArray();
        Task.WaitAll([..writes,exports]);
        Assert.Equal(41,Stages(root,id).Length);
        Assert.True(File.Exists(Path.Combine(PerformanceJournal.Folder(root,id),"Performance-Details.json")));
    }

    [Fact]public void PerformanceJournalNoLongerUsesUnsharedReads()
    {
        var journal=Source("src/LaptopSpecs.Core/Diagnostics/PerformanceJournal.cs");
        Assert.DoesNotContain("File.ReadLines(",journal);
        Assert.Contains("CaptureJournal.ReadTimelineLinesAsync(root,id)",journal);
        Assert.Contains("FileShare.ReadWrite|FileShare.Delete",Source("src/LaptopSpecs.Core/Diagnostics/CaptureJournal.cs"));
    }

    // Original exception type, HResult and failing operation survive; the output path does not.
    [Fact]public void FailureDescriptionKeepsTypeAndOperationAndHidesThePath()
    {
        var root=@"D:\";var error=new IOException(@"The process cannot access the file 'D:\DIAGNOSTICS\5a0000000005\Inspection-Timeline.jsonl' because it is being used by another process.",unchecked((int)0x80070020));
        var text=CaptureJournal.DescribeFailure("Diagnostic timeline append",error,root);
        Assert.StartsWith("Diagnostic timeline append: System.IO.IOException (HResult 0x80070020)",text);
        Assert.Contains(@"<output>\DIAGNOSTICS\5a0000000005",text);
        Assert.DoesNotContain(@"D:\",text);
        Assert.True(CaptureJournal.IsSharingViolation(error));
        Assert.False(CaptureJournal.IsSharingViolation(new IOException("disk full",unchecked((int)0x80070070))));
    }

    // A failed summary file keeps the other four, and the failure names the file and exception type.
    [Fact]public void FailedSummaryFileKeepsTheOthersAndIsReported()
    {
        var root=Root();var id="a50000000005";
        CaptureJournal.WriteBatchAsync(root,id,[Event("Queue")]).GetAwaiter().GetResult();
        var folder=PerformanceJournal.Folder(root,id);
        Directory.CreateDirectory(Path.Combine(folder,"AI-Diagnostics.txt")); // a directory where the file must go
        var error=Assert.Throws<AggregateException>(()=>PerformanceJournal.Export(root,id,"v+00000000","",[],1));
        Assert.Single(error.InnerExceptions);
        Assert.StartsWith("AI-Diagnostics.txt: ",error.InnerExceptions[0].Message);
        foreach(var file in new[]{"PERFORMANCE-SUMMARY.md","PERFORMANCE-SUMMARY.json","Performance-Details.json","Performance-Summary.txt"})
            Assert.True(File.Exists(Path.Combine(folder,file)),file);
        Assert.Empty(Directory.GetFiles(folder,"*.partial"));
    }

    [Fact]public void MissingTimelineExportsAnEmptySummaryInsteadOfThrowing()
    {
        var root=Root();var id="a50000000006";Directory.CreateDirectory(PerformanceJournal.Folder(root,id));
        PerformanceJournal.Export(root,id,"v+00000000","",[],1);
        Assert.True(File.Exists(Path.Combine(PerformanceJournal.Folder(root,id),"PERFORMANCE-SUMMARY.json")));
    }

    private sealed class Healthy : IInspectionExecution
    {
        public async Task<CollectorResult> CollectAsync(string name,string workspace,CancellationToken token){await Task.Delay(2,token);return Result(name);}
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
        Assert.True(thread.Join(60000));if(failure!=null)throw new Exception("Alpha 5.0 STA",failure);
    }
    private static async Task Idle(InspectionViewModel model)
    {
        var clock=Stopwatch.StartNew();
        while(model.Busy){Assert.True(clock.Elapsed.TotalSeconds<25,"Dispatcher deadline");await Task.Delay(10);}
    }

    // Fault injection end to end: the diagnostics folder cannot be created (a file occupies its name). The inspection
    // still completes; events are retained, not dropped; the warning separates diagnostics from the report; closing
    // reports that diagnostics were not preserved. Once the obstruction is gone, the retained events are written in
    // order and the timeline records the recovery with the original exception type.
    [Fact]public void DirectoryCreationFailureRetainsEventsAndRecovers()=>Sta(async()=>{
        var root=Root();Directory.CreateDirectory(root);
        var blocker=Path.Combine(root,"DIAGNOSTICS");File.WriteAllText(blocker,"occupied");
        var model=new InspectionViewModel(false,root,new Healthy());
        model.StartAuthorizedInspection();await Idle(model);
        Assert.True(model.Results.All(r=>r.Status=="Complete"));
        Assert.False(await model.FlushDiagnosticsAsync(TimeSpan.FromSeconds(10)));
        Assert.True(model.UnwrittenDiagnosticEvents>0);
        Assert.True(model.DiagnosticsPending);
        Assert.StartsWith("Detailed diagnostics (separate from the inspection report)",model.DiagnosticWarning);
        Assert.Contains("System.IO.IOException",model.DiagnosticFailure);
        int retained=model.UnwrittenDiagnosticEvents;

        File.Delete(blocker);
        Assert.True(await model.FlushDiagnosticsAsync(TimeSpan.FromSeconds(10)));
        Assert.Equal(0,model.UnwrittenDiagnosticEvents);
        Assert.Null(model.DiagnosticFailure);
        await Task.Delay(200); // the warning is cleared through the dispatcher queue
        Assert.Equal("",model.DiagnosticWarning);
        var lines=CaptureJournal.ReadTimelineLinesAsync(root,model.InspectionId).GetAwaiter().GetResult();
        var events=lines.Select(l=>JsonDocument.Parse(l).RootElement.GetProperty("Event")).ToArray();
        Assert.True(events.Length>=retained);
        // The earliest retained events (collection start) come first: order is preserved across the failure.
        Assert.Equal("Collection",events.First(e=>e.GetProperty("Category").GetString()=="Inspection" && e.GetProperty("Stage").GetString()!="Output volume verification" && e.GetProperty("Stage").GetString()!="Startup" && e.GetProperty("Stage").GetString()!="Package verification").GetProperty("Stage").GetString());
        var recovered=events.Single(e=>e.GetProperty("State").GetString()=="Recovered");
        Assert.Contains("System.IO.IOException",recovered.GetProperty("Reason").GetString());
        var logPath=Path.Combine(root,"Logs",model.InspectionId+".jsonl");var wait=Stopwatch.StartNew();string log="";
        while(wait.Elapsed.TotalSeconds<5){
            try{log=File.Exists(logPath)?File.ReadAllText(logPath):"";}catch(IOException){}
            if(log.Contains("DiagnosticRecovered"))break;await Task.Delay(50);
        }
        Assert.Contains("DiagnosticFailure",log);Assert.Contains("DiagnosticRecovered",log);
        Assert.DoesNotContain(root,log); // the private log carries the redacted path only
    });

    [Fact]public void NormalShutdownFlushReportsPreservedDiagnostics()=>Sta(async()=>{
        var root=Root();var model=new InspectionViewModel(false,root,new Healthy());
        model.StartAuthorizedInspection();await Idle(model);
        Assert.True(await model.FlushDiagnosticsAsync(TimeSpan.FromSeconds(10)));
        Assert.False(model.DiagnosticsPending);Assert.Equal(0,model.UnwrittenDiagnosticEvents);
        Assert.Equal("",model.DiagnosticWarning);
        Assert.Contains("Collection",Stages(root,model.InspectionId));
    });

    [Fact]public void RetainedQueueIsBoundedAndWarningNeverDescribesTheReport()
    {
        Assert.Equal(4000,InspectionViewModel.RetainedJournalLimit);
        var text=InspectionViewModel.DiagnosticWarningText(12,3,"Diagnostic timeline append: System.IO.IOException (HResult 0x80070020)");
        Assert.Contains("separate from the inspection report",text);
        Assert.Contains("12 timeline events not yet written",text);
        Assert.Contains("3 events exceeded the bounded retry queue and were not preserved",text);
        Assert.DoesNotContain("saved",text,StringComparison.OrdinalIgnoreCase);
    }

    [Fact]public void JournalFailuresAreRetainedLoggedAndNeverSwallowed()
    {
        var model=Source("src/LaptopSpecs.App/InspectionViewModel.cs");
        Assert.DoesNotContain("catch(Exception){PostDiagnosticWarning(\"Detailed diagnostic logging failed",model);
        Assert.Contains("retainedJournal.Add((group.Id,entry))",model);
        Assert.Contains("Log(\"DiagnosticFailure\"",model);
        Assert.Contains("RecordJournalRecoveryAsync",model);
        var window=Source("src/LaptopSpecs.App/MainWindow.xaml.cs");
        Assert.Contains("\"Diagnostics incomplete\"",window);
        Assert.Contains("The saved inspection report and its integrity check are separate and unaffected",window);
    }

    // P1 generic graphics: Intel NUC values (PCI\VEN_8086&DEV_5927 with Microsoft Basic Display Adapter, Windows 10).
    private static JsonElement NucAdapter()=>JsonSerializer.SerializeToElement(new{Name="Microsoft Basic Display Adapter",
        PNPDeviceID=@"PCI\VEN_8086&DEV_5927&SUBSYS_20688086&REV_06\3&11583659&0&10",AdapterCompatibility="(Standard display types)",DriverVersion="10.0.19041.868",
        CurrentHorizontalResolution=1920,CurrentVerticalResolution=1080,CurrentRefreshRate=1});
    [Fact]public void GenericDriverReportsHardwareIdWithoutInferringTheModel()
    {
        var lines=GraphicsIdentity.Describe(NucAdapter());
        Assert.Equal("GPU  |  Microsoft Basic Display Adapter (generic Windows driver; no vendor graphics driver installed)",lines[0]);
        Assert.Contains("PCI vendor 8086 (Intel), device 5927 · model not verified by a vendor driver",lines[1]);
        Assert.Contains("10.0.19041.868",lines[2]);
        Assert.DoesNotContain(lines,l=>l.Contains("Iris",StringComparison.OrdinalIgnoreCase) || l.Contains("11583659"));
        var vendor=JsonSerializer.SerializeToElement(new{Name="Intel(R) Iris(R) Xe Graphics",PNPDeviceID=@"PCI\VEN_8086&DEV_9A49"});
        Assert.Equal(["GPU  |  Intel(R) Iris(R) Xe Graphics"],GraphicsIdentity.Describe(vendor));
    }

    [Fact]public void GenericDriverAndDesktopNeverClaimABuiltInPanel()
    {
        Assert.StartsWith("Display connection type unknown",GraphicsIdentity.Connection("2147483648",true,"Desktop"));
        Assert.StartsWith("Built-in connection reported by Windows (unexpected for a desktop",GraphicsIdentity.Connection("2147483648",false,"Desktop"));
        // Windows 11 laptop regression: the 4.8 wording is unchanged.
        Assert.Equal("Built-in display connection reported",GraphicsIdentity.Connection("2147483648",false,"Laptop"));
        Assert.Equal("External display connection, exclude from computer listing",GraphicsIdentity.Connection("10",false,"Laptop"));
        var graphics=JsonSerializer.SerializeToElement(new{Adapters=new[]{NucAdapter()}});
        Assert.True(GraphicsIdentity.GenericDriverPresent(graphics));
        Assert.False(GraphicsIdentity.PanelClaimAllowed(graphics,"Laptop"));
        Assert.False(GraphicsIdentity.PanelClaimAllowed(JsonSerializer.SerializeToElement(new{Adapters=Array.Empty<object>()}),"Desktop"));
        Assert.True(GraphicsIdentity.PanelClaimAllowed(JsonSerializer.SerializeToElement(new{Adapters=Array.Empty<object>()}),"Laptop"));
    }

    private static CollectorResult Observed(string name,object data)=>new(1,"fixture",name,"Complete",DateTimeOffset.UtcNow,DateTimeOffset.UtcNow,0,false,
        JsonSerializer.SerializeToElement(data),[],[],JsonSerializer.SerializeToElement(new{Fixture=true}));
    private static CollectorResult[] Nuc()=>[
        Observed("Identity",new{System=new{Manufacturer="Intel Corporation",Model="NUC7i7BNH",PCSystemType=1},Enclosure=new{ChassisTypes=new[]{3}}}),
        Observed("Battery",new{Current=Array.Empty<object>(),Presence="Absent",BatteryStatus="Absent"}),
        Observed("Graphics",new{Adapters=new[]{NucAdapter()},PnpAdapters=new[]{new{Name="Microsoft Basic Display Adapter",PNPDeviceID=@"PCI\VEN_8086&DEV_5927&SUBSYS_20688086&REV_06\3&11583659&0&10",Present=true}},
            Connections=new[]{new{VideoOutputTechnology=2147483648L}},ActiveDisplayNumbers=new[]{1},
            NativeDisplays=new[]{new{GdiNumber=1,FriendlyName="DELL P2217H",Internal=true,Adapter="Microsoft Basic Display Adapter",Width=1920,Height=1080,SettingsLabel="Internal Display"}}}),
        Observed("Storage",new{Inventory=new[]{new{Number=0,Model="CT250P2SSD8",CapacityBytes=250059350016L,Classification="Internal"}}})];

    [Fact]public void NucIsADesktopWithoutBatteryTargetAndSavesUnderDesktopReports()
    {
        var profile=new ComputerProfile(Nuc());
        Assert.Equal("Desktop",profile.Type);
        Assert.Equal("DESKTOP REPORTS",profile.DirectoryName);
        Assert.True(profile.NoBattery);Assert.False(profile.ProbeBattery);Assert.False(profile.BatteryDiscovery);
        var targets=InspectionEvidencePlan.Create(Nuc());
        Assert.DoesNotContain(targets,t=>t.Category=="Battery");
        var gpu=targets.Single(t=>t.Category=="GPU");
        Assert.Equal(true,gpu.Context["GenericDisplayDriver"]);
        Assert.Single(targets,t=>t.Category=="Display");
    }

    [Fact]public void VendorDriverGpuTargetIsNotMarkedGeneric()
    {
        var targets=InspectionEvidencePlan.Create([Observed("Graphics",new{Adapters=new[]{new{Name="Intel(R) Iris(R) Xe Graphics",PNPDeviceID=@"PCI\VEN_8086&DEV_9A49&SUBSYS_0A211028&REV_01\3&11583659&0&10"}}})]);
        Assert.Equal(false,targets.Single(t=>t.Category=="GPU").Context["GenericDisplayDriver"]);
    }

    // Two NUC inspections on the same day produced "Intel NUC7i7BNH - 2026-12-18" and "... (2)": never an overwrite.
    [Fact]public void SameDayInspectionsGetDistinctFolders()
    {
        var root=Root();var started=new DateTimeOffset(2026,12,18,19,39,0,TimeSpan.Zero);
        var first=ReportWriter.Destination(root,"Intel NUC7i7BNH","5a0000000006",started);Directory.CreateDirectory(first);
        var second=ReportWriter.Destination(root,"Intel NUC7i7BNH","5a0000000005",started);
        Assert.EndsWith(" (2)",second);Assert.NotEqual(first,second);
        Directory.CreateDirectory(second);
        Assert.EndsWith(" (3)",ReportWriter.Destination(root,"Intel NUC7i7BNH","0f0000000000",started));
    }
}
