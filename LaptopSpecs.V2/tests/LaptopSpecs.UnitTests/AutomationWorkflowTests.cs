using System.Diagnostics;
using System.IO;
using System.IO.Pipes;
using System.Text.Json;
using System.Windows.Threading;
using System.Windows;
using System.Windows.Automation;
using LaptopSpecs.App;
using LaptopSpecs.Core.Diagnostics;
using LaptopSpecs.Core.Evidence;
using Xunit;

namespace LaptopSpecs.UnitTests;

public sealed class AutomationWorkflowTests
{
    private static string Root()=>Path.Combine(Path.GetTempPath(),"LaptopSpecs-Autonomy-SYNTHETIC",Guid.NewGuid().ToString("N"));
    private static TestSessionOptions Options(string root)=>new(root,"LaptopSpecsTest-"+Guid.NewGuid().ToString("N"),new string('a',64),Environment.ProcessId);
    private static void Sta(Func<Task> test)
    {
        Exception? error=null;var thread=new Thread(()=>{var dispatcher=Dispatcher.CurrentDispatcher;SynchronizationContext.SetSynchronizationContext(new DispatcherSynchronizationContext(dispatcher));
            dispatcher.BeginInvoke(async()=>{try{await test();}catch(Exception e){error=e;}finally{dispatcher.InvokeShutdown();}});Dispatcher.Run();});
        thread.SetApartmentState(ApartmentState.STA);thread.Start();Assert.True(thread.Join(TimeSpan.FromSeconds(40)));if(error is not null)throw new Exception("Actual dispatcher workflow failed",error);
    }
    private static async Task<JsonElement> Request(TestSessionOptions options,string command,string? id=null,string? token=null)
    {
        using var deadline=new CancellationTokenSource(TimeSpan.FromSeconds(8));
        using var client=new NamedPipeClientStream(".",options.Pipe,PipeDirection.InOut,PipeOptions.Asynchronous);await client.ConnectAsync(deadline.Token);
        var bytes=JsonSerializer.SerializeToUtf8Bytes(new TestAutomationRequest(token??options.Token,command,id));
        await client.WriteAsync(BitConverter.GetBytes(bytes.Length),deadline.Token);await client.WriteAsync(bytes,deadline.Token);await client.FlushAsync(deadline.Token);
        var header=new byte[4];await client.ReadExactlyAsync(header,deadline.Token);var reply=new byte[BitConverter.ToInt32(header)];await client.ReadExactlyAsync(reply,deadline.Token);
        return JsonSerializer.Deserialize<JsonElement>(reply);
    }
    private static async Task Idle(InspectionViewModel model){var clock=Stopwatch.StartNew();while(model.Busy){Assert.True(clock.Elapsed.TotalSeconds<20);await Task.Delay(10);}}
    private sealed class FixtureExecution(bool wait=false):IInspectionExecution
    {
        public int Captures;
        public async Task<CollectorResult> CollectAsync(string name,string workspace,CancellationToken token)
        {
            if(wait)await Task.Delay(Timeout.Infinite,token);else await Task.Delay(5,token);
            object data=name switch
            {
                "Graphics"=>new{Adapters=new[]{new{Name="SYNTHETIC integrated",PNPDeviceID=@"PCI\FIXTURE-A"},new{Name="SYNTHETIC discrete",PNPDeviceID=@"PCI\FIXTURE-B"}}},
                "Cpu"=>new{Processors=new[]{new{Name="SYNTHETIC CPU"}}},
                "Identity"=>new{System=new{Manufacturer="SYNTHETIC",Model="AUTOMATION FIXTURE"}},
                _=>new{Unknown=true}
            };
            return new(1,"fixture",name,"Complete",DateTimeOffset.UtcNow,DateTimeOffset.UtcNow,0,false,JsonSerializer.SerializeToElement(data),[],[],JsonSerializer.SerializeToElement(new{Synthetic=true}));
        }
        public Task<HybridCaptureResult> CaptureAsync(CaptureTarget target,string inspection,string workspace,CancellationToken token,bool assisted,int? index)
        {
            Captures++;return Task.FromResult(new HybridCaptureResult([Alpha3WorkspaceTests.Image(target.Id,target.Category)],[],new(target.Id,target.Category,target.Label,"SyntheticFixture","NO GENUINE HARDWARE CAPTURE",0)));
        }
    }
    [Fact]public void SessionConsentCannotBeSilentlyApplied()
    {
        Assert.Null(TestSessionOptions.Parse([]));
        Assert.Throws<ArgumentException>(()=>TestSessionOptions.Parse(["--authorize-private-staging"]));
        Assert.Throws<ArgumentException>(()=>TestSessionOptions.Parse(["--test-session"]));
    }
    [Fact]public void SessionRootMustNotReuseRealInspection()
    {
        var root=Root();Directory.CreateDirectory(root);var o=Options(root);
        Assert.Throws<IOException>(()=>TestSessionOptions.Parse(["--test-session","--authorize-private-staging","--session-root",root,"--automation-pipe",o.Pipe,"--automation-token",o.Token,"--automation-controller",o.ControllerPid.ToString()]));
    }
    [Fact]public void AuthenticatedPipeExercisesActualCollectionStagingSelectionAndRetry()=>Sta(async()=>
    {
        var o=Options(Root());var runner=new FixtureExecution();var model=new InspectionViewModel(false,o.Root,runner){StagingConsent=true};await using var server=new TestAutomationServer(o,model,Dispatcher.CurrentDispatcher);
        var denied=await Request(o,"start",token:new string('b',64));Assert.False(denied.GetProperty("Ok").GetBoolean());Assert.Empty(model.Results);
        Assert.True((await Request(o,"start")).GetProperty("Ok").GetBoolean());Assert.True(model.Busy);
        Assert.False((await Request(o,"start")).GetProperty("Ok").GetBoolean());
        var heartbeats=0;var timer=new DispatcherTimer{Interval=TimeSpan.FromMilliseconds(1)};timer.Tick+=(_,_)=>heartbeats++;timer.Start();await Idle(model);timer.Stop();
        Assert.Equal(9,model.Results.Count);Assert.True(heartbeats>0);Assert.True(runner.Captures>=10);
        var targets=(await Request(o,"targets")).GetProperty("Result").EnumerateArray().Where(t=>t.GetProperty("Category").GetString()=="GPU").ToArray();Assert.Equal(2,targets.Length);
        var first=targets[0].GetProperty("Id").GetString()!;var second=targets[1].GetProperty("Id").GetString()!;
        await Request(o,"select-target",first);var firstImage=model.SelectedEvidence!.Record.Id;
        await Request(o,"select-target",second);Assert.NotEqual(firstImage,model.SelectedEvidence!.Record.Id);
        await Request(o,"retry-target",second);await Idle(model);Assert.Equal(2,model.Evidence.Count(e=>e.Record.DeviceId==second));
        await Request(o,"select-target",first);Assert.Equal(firstImage,model.SelectedEvidence!.Record.Id);
        var verified=(await Request(o,"verify-staging")).GetProperty("Result");Assert.True(verified.GetProperty("Verified").GetBoolean());Assert.Equal(model.Evidence.Count,verified.GetProperty("Images").GetInt32());
        Assert.All(model.Evidence,e=>{Assert.False(e.Reviewed);Assert.False(e.Retain);});
        foreach(var command in new[]{"save","approve","retain","execute","discard","recover"})Assert.False((await Request(o,command)).GetProperty("Ok").GetBoolean());
        Assert.False(model.PrivacyApproved);Assert.False(model.FinalApproved);Assert.Null(model.SavedFolder);
        var summary=(await Request(o,"summary")).GetProperty("Result").GetRawText();Assert.DoesNotContain("PCI",summary);Assert.Contains("PhysicalValidationClaimed\":false",summary);
        var recovered=new InspectionViewModel(false,o.Root);await recovered.RecoverAsync(model.RecoveryCandidates().Single());Assert.Equal(model.Evidence.Count,recovered.Evidence.Count);Assert.False(recovered.StagingConsent);
    });
    [Fact]public void AutomationCancellationRestoresActualDashboardWithoutApproval()=>Sta(async()=>
    {
        var o=Options(Root());var model=new InspectionViewModel(false,o.Root,new FixtureExecution(true)){StagingConsent=true};await using var server=new TestAutomationServer(o,model,Dispatcher.CurrentDispatcher);
        await Request(o,"start");Assert.True(model.Busy);Assert.True((await Request(o,"status")).GetProperty("Result").GetProperty("Busy").GetBoolean());await Request(o,"cancel");await Idle(model);
        Assert.True(model.Idle);Assert.Contains("cancelled",model.Status);Assert.False(model.FinalApproved);Assert.Null(model.SavedFolder);
    });
    [Fact]public void BackgroundAccessToModelIsRejected()=>Sta(async()=>
    {var model=new InspectionViewModel(false,Root());await Assert.ThrowsAsync<InvalidOperationException>(()=>Task.Run(()=>model.AutomateAsync("status")));});
    [Fact]public void StagingRootNeverBecomesPowerShellRuntimeRoot()=>Sta(async()=>
    {
        var model=new InspectionViewModel(false,Root());
        var field=typeof(InspectionViewModel).GetField("execution",System.Reflection.BindingFlags.Instance|System.Reflection.BindingFlags.NonPublic)!;
        Assert.Equal(Path.GetFullPath(AppContext.BaseDirectory),Assert.IsType<InspectionExecution>(field.GetValue(model)).RuntimeRoot);
        Assert.False(model.StagingConsent);await Task.CompletedTask;
    });
    [Fact]public async Task MissingBridgeFailsBeforeLaunchingOrWaitingForWorker()
    {
        var root=Root();Directory.CreateDirectory(root);var clock=Stopwatch.StartNew();
        var e=await Assert.ThrowsAsync<FileNotFoundException>(()=>new HybridEvidenceRunner(root).CaptureAsync(new("fixture","CPU","SYNTHETIC",[]),"abcdef123456",root,CancellationToken.None));
        Assert.Contains("runtime",e.Message);Assert.True(clock.Elapsed.TotalSeconds<3);
    }
    [Fact]public void CategoryInvestigationUsesActualCollectionWithoutUnrequestedCaptures()=>Sta(async()=>
    {
        var o=Options(Root());var runner=new FixtureExecution();var model=new InspectionViewModel(false,o.Root,runner){StagingConsent=true};await using var server=new TestAutomationServer(o,model,Dispatcher.CurrentDispatcher);
        await Request(o,"collect-specifications");await Idle(model);Assert.Equal(9,model.Results.Count);Assert.Equal(0,runner.Captures);
        var folder=Path.Combine(o.Root,"Working",model.InspectionId,"Evidence-SYNTHETIC");Directory.CreateDirectory(folder);
        await File.WriteAllTextAsync(Path.Combine(folder,"capture-trace.jsonl"),JsonSerializer.Serialize(new{Category="GPU",TargetId="fixture",Stage="Mapping",State="Failed",ElapsedSeconds=1.5,PrivateText="owner@example.test",PrivatePath=@"C:\Users\PRIVATE"})+Environment.NewLine);
        var stages=(await Request(o,"stages")).GetProperty("Result").GetRawText();Assert.Contains("Mapping",stages);Assert.DoesNotContain("example.test",stages);Assert.DoesNotContain("PRIVATE",stages);
        Assert.False(model.FinalApproved);Assert.Empty(model.Evidence);
    });
    [Fact]public void ActualDashboardExposesStableAutomationIds()=>Sta(async()=>
    {
        var window=new MainWindow(false);
        IEnumerable<DependencyObject> Walk(DependencyObject parent){yield return parent;foreach(var child in LogicalTreeHelper.GetChildren(parent).OfType<DependencyObject>())foreach(var nested in Walk(child))yield return nested;}
        var ids=Walk(window).Select(AutomationProperties.GetAutomationId).Where(id=>!string.IsNullOrEmpty(id)).ToHashSet();
        foreach(var id in new[]{"CategoryNavigation","StartInspection","RetryTarget","TargetSelector","EvidenceSelector","EnlargeEvidence","CancelOperation","ReviewReportApproval","SaveReport"})Assert.Contains(id,ids);
        Assert.False(((InspectionViewModel)window.DataContext).StagingConsent);window.Close();await Task.CompletedTask;
    });
    [Fact]public async Task ActualOwnedPowerShellWorkerCancelsBeforePipeConnection()
    {
        var root=Root();var scripts=Path.Combine(root,"scripts","Collectors");Directory.CreateDirectory(scripts);
        await File.WriteAllTextAsync(Path.Combine(scripts,"Invoke-EvidenceWorker.ps1"),"# SYNTHETIC nonconnecting worker; no hardware or utilities\nStart-Sleep -Seconds 10\n");
        using var cancel=new CancellationTokenSource(TimeSpan.FromMilliseconds(150));var clock=Stopwatch.StartNew();
        await Assert.ThrowsAnyAsync<OperationCanceledException>(()=>new HybridEvidenceRunner(root).CaptureAsync(new("fixture","CPU","SYNTHETIC",[]),"abcdef123456",root,cancel.Token));
        Assert.True(clock.Elapsed.TotalSeconds<8);
    }
    [Fact]public void AuthenticatedPreviewTracksActualViewerWithoutRetentionApproval()=>Sta(async()=>
    {
        var o=Options(Root());var model=new InspectionViewModel(false,o.Root,new FixtureExecution()){StagingConsent=true};EvidencePreviewWindow? viewer=null;
        model.PreviewForAutomation=()=>{if(viewer is null){viewer=new(model);viewer.Show();}return viewer.InspectState();};
        await using var server=new TestAutomationServer(o,model,Dispatcher.CurrentDispatcher);
        try
        {
            await Request(o,"start");await Idle(model);var gpu=(await Request(o,"targets")).GetProperty("Result").EnumerateArray().Where(t=>t.GetProperty("Category").GetString()=="GPU").ToArray();
            foreach(var target in gpu){await Request(o,"select-target",target.GetProperty("Id").GetString());var state=(await Request(o,"preview")).GetProperty("Result");Assert.True(state.GetProperty("Visible").GetBoolean());Assert.True(state.GetProperty("SourceMatchesSelection").GetBoolean());Assert.Equal(model.SelectedEvidence!.Record.SHA256,state.GetProperty("SHA256").GetString());}
            var field=typeof(InspectionViewModel).GetField("targets",System.Reflection.BindingFlags.Instance|System.Reflection.BindingFlags.NonPublic)!;field.SetValue(model,((CaptureTarget[])field.GetValue(model)!).Append(new("missing","GPU","SYNTHETIC MISSING",[])).ToArray());
            await Request(o,"select-target","missing");Assert.False((await Request(o,"preview")).GetProperty("Result").GetProperty("HasPixels").GetBoolean());
            Assert.All(model.Evidence,e=>{Assert.False(e.Reviewed);Assert.False(e.Retain);});Assert.False(model.FinalApproved);
        }
        finally{viewer?.Close();}
    });
}
