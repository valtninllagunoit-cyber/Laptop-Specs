using System.Diagnostics;
using System.IO;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;
using LaptopSpecs.App;
using LaptopSpecs.Core.Diagnostics;
using LaptopSpecs.Core.Evidence;
using LaptopSpecs.Core.Reporting;
using Xunit;
using static LaptopSpecs.UnitTests.GalleryFixture;

namespace LaptopSpecs.UnitTests;

public class QuickInspectionTests
{
    private static string Root()=>Path.Combine(Path.GetTempPath(),"LS4-DEMO",Guid.NewGuid().ToString("N"));
    private static void Sta(Func<Task> action)
    {
        Exception? failure=null;
        var thread=new Thread(()=>{
            var dispatcher=Dispatcher.CurrentDispatcher;
            SynchronizationContext.SetSynchronizationContext(new DispatcherSynchronizationContext(dispatcher));
            dispatcher.UnhandledException+=(_,e)=>{failure=e.Exception;e.Handled=true;dispatcher.InvokeShutdown();};
            dispatcher.BeginInvoke(async()=>{try{await action();}catch(Exception ex){failure=ex;}finally{dispatcher.InvokeShutdown();}});
            Dispatcher.Run();
        });
        thread.SetApartmentState(ApartmentState.STA);thread.Start();
        Assert.True(thread.Join(40000));if(failure!=null)throw new Exception("Quick Inspection STA",failure);
    }
    private static async Task Wait(Func<bool> predicate)
    {
        var clock=Stopwatch.StartNew();
        while(!predicate()){Assert.True(clock.Elapsed.TotalSeconds<20,"Dispatcher deadline");await Task.Delay(10);}
    }
    private static IEnumerable<T> Walk<T>(DependencyObject parent) where T:DependencyObject
    {
        for(int i=0;i<VisualTreeHelper.GetChildrenCount(parent);i++)
        {
            var child=VisualTreeHelper.GetChild(parent,i);
            if(child is T match)yield return match;
            foreach(var nested in Walk<T>(child))yield return nested;
        }
    }
    private static void Click(Button button)=>button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
    private static Button Find(DependencyObject parent,string text)=>Walk<Button>(parent).First(b=>Equals(b.Content,text)&&b.IsVisible);
    private static string? Output=>Environment.GetEnvironmentVariable("LAPTOP_TEST_DIAGNOSTICS");
    private static void Shot(Window window,string name){if(Output!=null) Render(window,Path.Combine(Output,name+".png"));}

    private sealed class Fixture : IInspectionExecution
    {
        public List<string> Calls {get;}=[];
        public List<string> Attempts {get;}=[];
        public async Task<CollectorResult> CollectAsync(string name,string workspace,CancellationToken token)
        {
            Calls.Add(name);await Task.Delay(4,token);return Result(name);
        }
        public Task<HybridCaptureResult> CaptureAsync(CaptureTarget target,string inspection,string workspace,CancellationToken token,bool assisted,int? index)
        {
            bool reject=target.Category=="CPU"&&!Attempts.Contains(target.Id);
            Attempts.Add(target.Id);
            return Task.FromResult(new HybridCaptureResult(reject?[]:[Image(target)],[],
                new(target.Id,target.Category,target.Label,reject?"Failed":"Captured","SYNTHETIC",.1)));
        }
    }

    [Fact]public void AuthorizedStartRunsOnceContinuesAfterFailureAndRetriesOnlyMissing()=>Sta(async()=>{
        var fixture=new Fixture();var root=Root();var model=new InspectionViewModel(false,root,fixture);
        Assert.False(model.CanQuickSave);Assert.False(model.StagingConsent);Assert.Empty(fixture.Calls);
        model.StartAuthorizedInspection();model.StartAuthorizedInspection();
        await Wait(()=>!model.Busy);
        Assert.Equal(9,fixture.Calls.Count);Assert.Equal("Storage",fixture.Calls.First());
        var checkpoint=EvidenceWorkspace.Read(Path.Combine(root,"Working",model.InspectionId));
        Assert.Equal(fixture.Calls.OrderBy(name=>name), checkpoint.Manifest.Collectors.Select(result=>result.Collector).OrderBy(name=>name));
        var missing=Assert.Single(model.Plan.Missing);Assert.Equal("CPU",missing.Category);
        Assert.Contains("Missing",model.Plan.Warnings);Assert.True(model.CanRetryMissing);
        Assert.Contains(model.Evidence,i=>i.Record.Category=="Remote Management");
        var before=fixture.Attempts.Count;
        await model.RetryMissingAsync();
        Assert.Empty(model.Plan.Missing);Assert.Equal(before+1,fixture.Attempts.Count);
        Assert.Equal(missing.Id,fixture.Attempts.Last());Assert.False(model.CanRetryMissing);
        Assert.False(model.FinalApproved);Assert.False(model.PrivacyApproved);
        Assert.Equal(model.Evidence.Count,EvidenceWorkspace.Read(Path.Combine(root,"Working",model.InspectionId)).Images.Length);
        Assert.False(Directory.Exists(Path.Combine(root,"OTHER PC REPORTS")));
    });

    [Theory][InlineData("GPU")][InlineData("Storage")][InlineData("Display")]
    public void EveryDeviceProposedWithoutNavigationAndExclusionHasSpecificWarning(string category)=>Sta(()=>{
        var model=new InspectionViewModel(false,Root());var targets=Populate(model,Root());
        Assert.DoesNotContain(targets,t=>t.Label.Contains("USB"));
        var cards=model.Plan.Included.Where(c=>c.Category==category).ToArray();
        Assert.Equal(2,cards.Length);Assert.NotEqual(cards[0].Item!.Record.DeviceId,cards[1].Item!.Record.DeviceId);
        Assert.All(model.Evidence,i=>{Assert.False(i.Reviewed);Assert.False(i.Retain);});
        cards[0].Item!.Propose(false);
        Assert.Contains(cards[0].Title,model.Plan.Warnings);Assert.Empty(model.Plan.Missing);
        Assert.Single(model.Plan.Included,c=>c.Category==category);
        cards[0].Item!.Propose(true);Assert.Empty(model.Plan.Omitted);
        Assert.False(model.PrivacyApproved);return Task.CompletedTask;
    });

    [Fact]public void UnverifiedFilesAndOriginalWithRedactionDoNotEnterDefaultSet()=>Sta(()=>{
        var target=new CaptureTarget("CPU","CPU","Demo",[]);
        var original=Image(target);
        var records=new[]{original,original with{Kind="RedactedDerivative",CaptureMethod="Redacted copy of "+original.Id},
            original with{Kind="TechnicianProvided"},original with{RecoveryStatus="Recovered"},original with{DeviceId="Unknown"}};
        var plan=QuickPlan.Build([target],records.Select(r=>new EvidenceItem(r,()=>{})));
        Assert.Empty(plan.Included);Assert.Equal(5,plan.Excluded);Assert.Single(plan.Omitted);
        Assert.Single(QuickPlan.Build([target],[new EvidenceItem(records[2],()=>{})]).Missing);
        return Task.CompletedTask;
    });

    [Fact]public void StagedButUnlistedImageBlocksSave()=>Sta(async()=>{
        var root=Root();var ws=await EvidenceWorkspace.CreateAsync(root,"123456abcdef",DateTimeOffset.UtcNow,true);
        await ws.StageImageAsync(Alpha3WorkspaceTests.Image());
        Assert.Throws<InvalidDataException>(()=>UntrackedEvidence.Inventory(root,[],"123456abcdef",[]));
    });

    [Fact]public void DeviceFilenamesArePortableOrderedAndUnique()=>Sta(()=>{
        var image=Image(new("disk","Storage",@"Disk 0 — A/B: \test*?",[]));
        var first=ImageLayout.FileName(4,image);
        Assert.Equal("04-Storage-Disk-0-A-B-test.png",first);
        Assert.NotEqual(first,ImageLayout.FileName(5,image));Assert.True(ImageLayout.Rank("System Information")<ImageLayout.Rank("CPU"));
        return Task.CompletedTask;
    });

    [Theory][InlineData(1366,768,1)][InlineData(1366,768,1.25)][InlineData(1366,768,1.5)][InlineData(1366,768,2)]
    [InlineData(1920,1080,1)][InlineData(1920,1080,1.25)][InlineData(1920,1080,1.5)][InlineData(1920,1080,2)][InlineData(1920,1080,2.5)]
    public void LogicalViewportKeepsGalleryAndSaveAccessible(int width,int height,double scale)=>Sta(async()=>{
        var window=new MainWindow(false){MaxWidth=width/scale,MaxHeight=height/scale,Width=width/scale,Height=height/scale-40,ShowInTaskbar=false};

        var m=(InspectionViewModel)window.DataContext;
        Populate(m,Root(),2);
        window.Show();await Dispatcher.Yield(DispatcherPriority.ApplicationIdle);window.UpdateLayout();
        var view=(QuickView)window.FindName("Quick");
        var save=(Button)view.FindName("QuickSave");
        var scroll=(ScrollViewer)view.FindName("GalleryScroll");
        Assert.True(view.IsVisible);Assert.True(save.IsVisible&&save.IsEnabled);
        Assert.Equal("All Images",((ComboBox)view.FindName("Compact")).SelectedItem);
        Assert.True(save.TranslatePoint(new Point(save.ActualWidth,save.ActualHeight),view).Y<=view.ActualHeight+1);
        Assert.True(save.ActualWidth>145);Assert.True(scroll.ActualHeight>=130,$"Gallery height {scroll.ActualHeight}");
        Assert.Equal(0,scroll.ScrollableWidth);Assert.DoesNotContain(Walk<CheckBox>(view),b=>b.IsVisible);
        Assert.Contains(Walk<Button>(view),b=>b.IsVisible && b.DataContext is GalleryCard && b.ActualWidth>150);
        if(scale==2&&width==1366)Shot(window,"Small-200");
        var confirm=new QuickConfirmation(m,m.Plan){Owner=window,Height=Math.Min(445,height/scale-40)};
        confirm.Show();confirm.UpdateLayout();
        var confirmSave=Find(confirm,"Confirm and Save");
        Assert.True(confirmSave.TranslatePoint(new Point(0,confirmSave.ActualHeight),confirm).Y<=confirm.ActualHeight);
        Assert.True(Walk<ScrollViewer>(confirm).First().ActualHeight>=90);
        confirm.Close();
        if(Output!=null)File.WriteAllText(Path.Combine(Output,$"layout-{width}-{scale}.json"),
            JsonSerializer.Serialize(new{width,height,scale,view.ActualHeight,view.ActualWidth,Gallery=scroll.ActualHeight,Save=save.ActualWidth,scroll.ScrollableWidth}));
        Click(Find(view,"Advanced"));Assert.True(((FrameworkElement)window.FindName("Advanced")).IsVisible);
        Click(Find(window,"← Quick Inspection"));Assert.True(view.IsVisible);
        Set(m,"SavedFolder","DEMO");window.Close();
    });

    [Fact]public void FullHdLogicalAreaIsNotLimitedByTestHostMonitor()=>Sta(async()=>{
        var view=new QuickView();
        var model=new InspectionViewModel(false,Root());Populate(model,Root(),3);
        view.DataContext=model;
        var size=new Size(1920,1080);
        view.Measure(size);view.Arrange(new Rect(size));view.UpdateLayout();
        await Dispatcher.Yield(DispatcherPriority.ApplicationIdle);
        view.Measure(size);view.Arrange(new Rect(size));view.UpdateLayout();
        Assert.Equal(1920,view.ActualWidth);Assert.Equal(1080,view.ActualHeight);
        var button=(Button)view.FindName("QuickSave");
        Assert.True(button.ActualWidth>145 && button.TranslatePoint(new Point(0,button.ActualHeight),view).Y<=1080);
        Assert.True(((ScrollViewer)view.FindName("GalleryScroll")).ActualHeight>900);
    });

    [Fact]public void MultipleScreensRequireExactSelectedPanelProof()=>Sta(()=>{
        var target=InspectionEvidencePlan.Create([Result("Graphics")]).Single(t=>t.Label=="Display 2");
        byte[] Payload(string proof)=>JsonSerializer.SerializeToUtf8Bytes(new{SchemaVersion=1,Nonce="demo",
            TargetId=target.Id,Category="Display",Error="",Seconds=1,Artifacts=Array.Empty<object>(),
            Pages=new[]{new{Png=Convert.ToBase64String(Image(target).Png),Provenance=new{Category="Display",
                PageVerified=true,ProcessId=123,ProcessCreated=456,Handle=5,CaptureMethod="PrintWindow (demo)",
                DisplayNumber=2,DisplayProof=proof}}}});
        Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.Parse(Payload("Display 1: Connected to demo"),target,"demo",false));
        var reply=HybridEvidenceRunner.Parse(Payload("Display 2: Connected to demo"),target,"demo",false);
        Assert.Equal(target.Id,Assert.Single(reply.Images).DeviceId);
        return Task.CompletedTask;
    });

    [Fact]public void RealStagingGateBlocksChangedBytesAndPreservesPendingSave()=>Sta(async()=>{
        var root=Root();var m=new InspectionViewModel(false,root,new Fixture());
        m.StartAuthorizedInspection();await Wait(()=>!m.Busy);
        var folder=Path.Combine(root,"Working",m.InspectionId);
        var path=Path.Combine(folder,m.Evidence.First().Record.Id+".png");
        File.AppendAllText(path,"SYNTHETIC DAMAGE");
        foreach(var item in m.Evidence)item.ReviewedAndIncluded=true;
        m.SpecsReviewed=m.UnresolvedAcknowledged=m.PrivacyApproved=m.FinalApproved=true;
        m.Save.Execute(null);await Wait(()=>!m.Busy);
        Assert.True(m.SaveFailed);Assert.Null(m.SavedFolder);Assert.False(m.QuickComplete);Assert.True(File.Exists(path));
        Assert.False(Directory.Exists(Path.Combine(root,"OTHER PC REPORTS")));
    });

    [Fact]public void QuickSaveCommitsStagedFixtureAndRespectsExplicitExclusion()=>Sta(async()=>{
        var root=Root();var window=new MainWindow(false){ShowInTaskbar=false};
        var m=(InspectionViewModel)window.DataContext;Set(m,"root",root);Set(m,"execution",new Fixture());window.Show();
        m.StartAuthorizedInspection();await Wait(()=>!m.Busy);
        var item=m.Evidence.First(i=>i.Record.Category=="GPU");item.Propose(false);
        Assert.Single(m.Plan.Omitted);
        var button=(Button)((QuickView)window.FindName("Quick")).FindName("QuickSave");
        _=Dispatcher.CurrentDispatcher.BeginInvoke(DispatcherPriority.ApplicationIdle,()=>{
            var prompt=Assert.Single(window.OwnedWindows.Cast<Window>().OfType<QuickConfirmation>());
            Click(Find(prompt,"Confirm and Save"));
        });
        Click(button);await Wait(()=>!m.Busy);
        Assert.True(m.QuickComplete,m.Status);Assert.False(item.Retain);Assert.False(item.Reviewed);
        Assert.Equal(m.Evidence.Count-1,Directory.GetFiles(ReportWriter.VerifiedImages(m.SavedFolder!)).Length);
        var staged=EvidenceWorkspace.Read(Path.Combine(root,"Working",m.InspectionId));
        Assert.Equal("SavedWithPrivateStaging",staged.Manifest.State);Assert.Equal(m.Evidence.Count,staged.Images.Length);
        window.Close();
    });

    [Fact]public void ThumbnailSlotsSurviveDispatcherShutdown()
    {
        for(int i=0;i<3;i++)Sta(()=>{
            var closed=new InspectionViewModel(false,Root());
            closed.AddEvidence(Alpha3WorkspaceTests.Image());
            closed.AddEvidence(Alpha3WorkspaceTests.Image());
            return Task.CompletedTask;
        });
        Sta(async()=>{
            var live=new InspectionViewModel(false,Root());
            live.AddEvidence(Alpha3WorkspaceTests.Image());
            await Wait(()=>live.Evidence.Single().Thumbnail!=null);
            Assert.True(live.Evidence.Single().Thumbnail!.IsFrozen);
        });
    }

    [Fact]public void GalleryViewerAndExactSensitiveConfirmationProduceOneVerifiedReport()=>Sta(async()=>{
        var root=Root();var window=new MainWindow(false){Width=1230,Height=810,ShowInTaskbar=false};
        var m=(InspectionViewModel)window.DataContext;
        var targets=Populate(m,root,5);
        Set(m,"stagingConsent",true);
        Set(m,"activeTarget",targets[5]);Set(m,"Busy",true);
        window.Show();await Wait(()=>m.Evidence.All(e=>e.Thumbnail!=null));window.UpdateLayout();
        Shot(window,"01-Collect");
        Set(m,"activeTarget",null);
        foreach(var target in targets.Skip(5))m.AddEvidence(Image(target));
        m.AddEvidence(Image(targets.Single(t=>t.Category=="Remote Management"),2));
        Set(m,"Status","Demo collection complete. Private retention pending.");Set(m,"Busy",false);await Wait(()=>m.Evidence.All(e=>e.Thumbnail!=null));window.UpdateLayout();
        var view=(QuickView)window.FindName("Quick");
        var gallery=(ItemsControl)view.FindName("Gallery");
        var cards=gallery.Items.Cast<GalleryCard>().ToArray();
        Assert.Single(cards,c=>c.Category=="Remote Management");Assert.Equal(1,m.Plan.Extras);
        Assert.All(cards,c=>Assert.True(c.Proposed));Assert.Equal(m.Evidence.Count,m.Plan.Sensitive);
        Shot(window,"02-Gallery");
        Click(Find(view,"+ 1 remote page"));Assert.Equal(cards.Length+1,gallery.Items.Count);Click(Find(view,"Hide extra pages"));
        var clock=Stopwatch.StartNew();
        var viewer=new QuickViewer(cards,0){Owner=window};viewer.Show();viewer.UpdateLayout();
        for(int i=1;i<cards.Length;i++){Click(Find(viewer,"Next"));Assert.Equal(i,viewer.Position);}
        var walk=clock.Elapsed.TotalMilliseconds;
        Click(Find(viewer,"Previous"));Assert.Equal(cards.Length-2,viewer.Position);
        Click(Find(viewer,"100%"));Click(Find(viewer,"Fit"));Shot(viewer,"03-Viewer");viewer.Close();
        window.ShowAdvanced(true);m.SelectedCategory="GPU";window.UpdateLayout();Shot(window,"06-Advanced");
        window.ShowAdvanced(false);window.UpdateLayout();
        var action=(Button)view.FindName("QuickSave");
        int dialogs=0;
        void Decision(bool accept)
        {
            _=Dispatcher.CurrentDispatcher.BeginInvoke(DispatcherPriority.ApplicationIdle,()=>{
                var dialog=Assert.Single(window.OwnedWindows.Cast<Window>().OfType<QuickConfirmation>());
                dialogs++;dialog.UpdateLayout();
                Assert.Contains(Walk<TextBlock>(dialog),t=>t.Text.Contains("sensitive images") && t.IsVisible);
                if(!accept)
                {
                    foreach(var line in Walk<TextBlock>(dialog).Where(b=>b.Text==m.Destination))line.Text=@"DEMO:\LAPTOP REPORTS\Studio 14";
                    Shot(dialog,"04-Confirmation");
                }
                Click(Find(dialog,accept?"Confirm and Save":"Cancel"));
            });
            Click(action);
        }
        Decision(false);Assert.False(m.FinalApproved);Assert.All(m.Evidence,i=>Assert.False(i.Reviewed||i.Retain));
        Assert.False(Directory.Exists(Path.Combine(root,"OTHER PC REPORTS")));
        clock.Restart();Decision(true);var initiation=clock.Elapsed.TotalMilliseconds;
        Assert.Equal(2,dialogs);await Wait(()=>!m.Busy);
        Assert.True(m.QuickComplete,m.Status);Assert.NotNull(m.SavedFolder);
        Assert.Equal(m.Destination,m.SavedFolder);
        window.UpdateLayout();
        // Never render a real user profile or path in a demonstration.
        var real=m.SavedFolder;
        foreach(var line in Walk<TextBlock>(view).Where(b=>b.Text==real))line.Text=@"DEMO:\LAPTOP REPORTS\Studio 14";
        Shot(window,"05-Complete");
        Assert.True(Find(view,"Open Images Folder").IsEnabled);
        clock.Restart();var images=ReportWriter.VerifiedImages(real);
        var access=clock.Elapsed.TotalMilliseconds;
        var paths=Directory.GetFiles(images);
        Assert.Equal(m.Evidence.Count,paths.Length);Assert.All(paths,p=>Assert.EndsWith(".png",p));
        var html=File.ReadAllText(Path.Combine(real,"Inspection Report.html"));
        foreach(var path in paths)Assert.Contains("Images/"+Path.GetFileName(path),html);
        var manifest=JsonSerializer.Deserialize<JsonElement[]>(File.ReadAllText(Path.Combine(real,"Report Data/Screenshot Manifest.json")))!;
        foreach(var item in m.Evidence)
        {
            var entry=manifest.Single(r=>r.GetProperty("Id").GetString()==item.Record.Id);
            Assert.Equal(item.Record.Png,File.ReadAllBytes(Path.Combine(real,entry.GetProperty("File").GetString()!)));
        }
        if(Output!=null)File.WriteAllText(Path.Combine(Output,"UI-timings.json"),JsonSerializer.Serialize(new{Synthetic=true,Images=cards.Length,ViewerStepLoopMs=walk,ClickToSaveDispatchMs=initiation,ReverifyImagesMs=access}));
        Click(action);Assert.Single(Directory.GetDirectories(Path.Combine(root,"OTHER PC REPORTS")));
        File.AppendAllText(paths[0],"tamper");Assert.Throws<InvalidDataException>(()=>ReportWriter.VerifiedImages(real));
        window.Close();
    });

    private sealed class LaptopRetryFixture:IInspectionExecution
    {
        public List<string> Calls=[];
        public Task<CollectorResult> CollectAsync(string name,string folder,CancellationToken token){
            Calls.Add("Query "+name);
            var row=Result(name);
            if(name=="Identity")row=row with{Observations=JsonSerializer.SerializeToElement(new{System=new{PCSystemType=2,Model="Demo"}})};
            if(name=="Battery")row=row with{Observations=JsonSerializer.SerializeToElement(new{Presence="Absent"})};
            return Task.FromResult(row);
        }
        public Task<HybridCaptureResult> CaptureAsync(CaptureTarget t,string id,string workspace,CancellationToken token,bool assisted,int? index){
            Calls.Add(t.Label);
            if(t.Category is "Display" or "Battery" or "Windows Activation" && Calls.Count(x=>x==t.Label)==1)
                return Task.FromResult(new HybridCaptureResult([],[],new(t.Id,t.Category,t.Label,"Failed","fixture",.1)));
            var native=t.Category=="Battery"?JsonSerializer.SerializeToElement(new{Status="Complete",Batteries=new[]{new{DesignCapacityMWh=50000,FullChargeCapacityMWh=40000,HealthPercent=80,CycleCount=71}}}):default;
            return Task.FromResult(new HybridCaptureResult([Image(t)],[],new(t.Id,t.Category,t.Label,"Captured","fixture",.1),native));
        }
    }
    [Fact]public void LaptopEmptyCimRetriesOnlyMissingNativeAndSettingsTargets()=>Sta(async()=>{
        var fixture=new LaptopRetryFixture();var m=new InspectionViewModel(false,Root(),fixture);
        m.StartAuthorizedInspection();await Wait(()=>m.Idle);
        Assert.Equal(4,m.Plan.Missing.Length);
        Assert.Contains("partially complete",m.HardwareStatus);
        var prior=m.Evidence.Select(e=>e.Record.Id).ToArray();
        int n=fixture.Calls.Count;
        await m.RetryMissingAsync();
        // Alpha 5.2: the Activation target is labelled "Windows Activation Status" (category id unchanged).
        Assert.Equal(new[]{"Display 1","Display 2","Windows Activation Status","Battery"},fixture.Calls.Skip(n));
        Assert.Empty(m.Plan.Missing);Assert.All(prior,id=>Assert.Contains(m.Evidence,e=>e.Record.Id==id));
        Assert.Equal("Hardware collection complete",m.HardwareStatus);
        Assert.False(m.FinalApproved);
    });
    private sealed class EmptyPackFixture:IInspectionExecution
    {
        public List<string> Calls=[];
        public Task<CollectorResult> CollectAsync(string name,string folder,CancellationToken token){
            Calls.Add("Query "+name);
            var row=Result(name);
            if(name=="Identity")row=row with{Observations=JsonSerializer.SerializeToElement(new{System=new{PCSystemType=2,Model="Demo"}})};
            if(name=="Battery")row=row with{Observations=JsonSerializer.SerializeToElement(new{Presence="InterfaceOnly"})};
            return Task.FromResult(row);
        }
        public Task<HybridCaptureResult> CaptureAsync(CaptureTarget t,string id,string workspace,CancellationToken token,bool assisted,int? index){
            Calls.Add(t.Label);
            bool first=t.Category=="Battery" && Calls.Count(c=>c=="Battery")==1;
            var native=t.Category=="Battery"?JsonSerializer.SerializeToElement(new{Status="Complete",HtmlAvailable=true,
                BatteryStatus="Not Detected (native report contains no installed batteries)",Batteries=Array.Empty<object>(),
                VerifiedSection=first?"":"NoInstalledBatteries"}):default;
            return Task.FromResult(new HybridCaptureResult(first?[]:[Image(t)],[],
                new(t.Id,t.Category,t.Label,first?"Failed":"Captured","fixture",.1),native));
        }
    }
    [Fact]public void RetryViewerOnlyForMissingBatteryPreservesOtherImagesAndAllowsPartialSave()=>Sta(async()=>{
        var fixture=new EmptyPackFixture();var m=new InspectionViewModel(false,Root(),fixture);
        m.StartAuthorizedInspection();await Wait(()=>m.Idle);
        Assert.Equal("Battery",Assert.Single(m.Plan.Missing).Category);
        Assert.Contains("screenshot failed",m.BatteryMessage);
        Assert.True(m.CanQuickSave);Assert.False(m.PowerLossObserved);
        int n=fixture.Calls.Count;
        var prior=m.Evidence.Select(e=>e.Record.Id).ToArray();
        await m.RetryMissingAsync();
        Assert.Equal(new[]{"Battery"},fixture.Calls.Skip(n));Assert.Empty(m.Plan.Missing);
        Assert.All(prior,id=>Assert.Contains(m.Evidence,e=>e.Record.Id==id));
        Assert.Equal("Battery not detected by Windows",m.BatteryMessage);
        Assert.Contains("partially complete",m.HardwareStatus);
        await m.RecordPowerObservationAsync();Assert.True(m.PowerLossObserved);
        await m.RecordPowerObservationAsync();Assert.False(m.PowerLossObserved);
        await m.RecordPowerObservationAsync();Assert.False(m.FinalApproved);
        foreach(var item in m.Evidence)item.ReviewedAndIncluded=true;
        m.SpecsReviewed=m.UnresolvedAcknowledged=m.PrivacyApproved=m.FinalApproved=true;
        m.Save.Execute(null);await Wait(()=>!m.Busy);
        Assert.True(m.SavedFolder!=null,m.Status);
        Assert.Equal(m.Evidence.Count,Directory.GetFiles(ReportWriter.VerifiedImages(m.SavedFolder!)).Length);
        foreach(var file in new[]{ReportWriter.Summary,ReportWriter.Html}){
            var text=File.ReadAllText(Path.Combine(m.SavedFolder!,file));
            Assert.Contains(m.BatteryMessage,text);Assert.Contains(ComputerProfile.PowerLost,text);
            Assert.DoesNotContain("calculated health",text);
        }
    });
    private sealed class DesktopFixture:IInspectionExecution
    {
        public List<string> Calls=[];
        public Task<CollectorResult> CollectAsync(string name,string folder,CancellationToken token){
            Calls.Add("Query "+name);
            var row=Result(name);
            // Alpha 4.9: the first query and the single automatic timeout retry both fail; the manual retry recovers.
            if(name=="Storage" && Calls.Count(c=>c=="Query Storage")<=2)row=row with{Status="Unavailable",TimedOut=true,Observations=JsonSerializer.SerializeToElement<object?>(null)};
            if(name=="Identity")row=row with{Observations=JsonSerializer.SerializeToElement(new{System=new{PCSystemType=1}})};
            if(name=="Battery")row=row with{Observations=JsonSerializer.SerializeToElement(new{Presence="Absent"})};
            return Task.FromResult(row);
        }
        public Task<HybridCaptureResult> CaptureAsync(CaptureTarget t,string id,string workspace,CancellationToken token,bool assisted,int? index){
            Calls.Add(t.Category);
            return Task.FromResult(new HybridCaptureResult([Image(t)],[],new(t.Id,t.Category,t.Label,"Captured","fixture",.1)));
        }
    }
    [Fact]public void DesktopDiscoveryRetryPreservesSuccessfulEvidence()=>Sta(async()=>{
        var fixture=new DesktopFixture();var m=new InspectionViewModel(false,Root(),fixture);
        var labels=new List<string>();m.PropertyChanged+=(_,e)=>{if(e.PropertyName=="QuickProgress")labels.Add(m.QuickProgress);};
        m.StartAuthorizedInspection();await Wait(()=>m.Idle);
        Assert.Equal("Storage",Assert.Single(m.Plan.Missing).Category);
        Assert.Equal(2,fixture.Calls.Count(c=>c=="Query Storage"));
        Assert.DoesNotContain("Battery",fixture.Calls);Assert.Contains("partially complete",m.Laptop);
        Assert.Contains("Not Applicable",m.EmptyReason("Battery"));
        int n=fixture.Calls.Count,before=m.Evidence.Count;
        await m.RetryMissingAsync();
        Assert.Equal(new[]{"Query Storage","Storage","Storage"},fixture.Calls.Skip(n));
        Assert.Contains(labels,l=>l.Contains("Retry")&&l.Contains("Storage"));
        Assert.Empty(m.Plan.Missing);Assert.Equal(before+2,m.Evidence.Count);Assert.False(m.FinalApproved);
    });
}
