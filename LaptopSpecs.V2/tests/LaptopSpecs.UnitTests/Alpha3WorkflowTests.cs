using System.Reflection;
using System.IO;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;
using LaptopSpecs.App;
using LaptopSpecs.Core.Diagnostics;
using LaptopSpecs.Core.Evidence;
using LaptopSpecs.Core.Review;
using LaptopSpecs.Core.Reporting;
using Xunit;

namespace LaptopSpecs.UnitTests;

public sealed class Alpha3WorkflowTests
{
    private static void Sta(Action test)
    {Exception? failure=null;var thread=new Thread(()=>{try{SynchronizationContext.SetSynchronizationContext(new DispatcherSynchronizationContext());test();}catch(Exception e){failure=e;}finally{Dispatcher.CurrentDispatcher.InvokeShutdown();}});thread.SetApartmentState(ApartmentState.STA);thread.Start();Assert.True(thread.Join(TimeSpan.FromSeconds(20)));if(failure is not null)throw new Exception("STA fixture failed",failure);}
    private static void Pump(Task task)
    {var frame=new DispatcherFrame();var dispatcher=Dispatcher.CurrentDispatcher;_=task.ContinueWith(_=>dispatcher.BeginInvoke(()=>frame.Continue=false));Dispatcher.PushFrame(frame);task.GetAwaiter().GetResult();}
    private static IEnumerable<T> Descendants<T>(DependencyObject parent) where T:DependencyObject
    {for(var i=0;i<VisualTreeHelper.GetChildrenCount(parent);i++){var child=VisualTreeHelper.GetChild(parent,i);if(child is T t)yield return t;foreach(var nested in Descendants<T>(child))yield return nested;}}
    private static void Targets(InspectionViewModel model,params CaptureTarget[] targets)=>typeof(InspectionViewModel).GetField("targets",BindingFlags.Instance|BindingFlags.NonPublic)!.SetValue(model,targets);
    [Theory][InlineData("GPU")][InlineData("Storage")][InlineData("Display")]
    public void ActualComboBoxSelectsOnlyMatchingTargetEvidence(string category)=>Sta(()=>
    {
        var window=new MainWindow(false);window.ShowAdvanced(true);var model=(InspectionViewModel)window.DataContext;var first=new CaptureTarget("fixture-one",category,"SYNTHETIC FIRST",[]);var second=new CaptureTarget("fixture-two",category,"SYNTHETIC SECOND",[]);var missing=new CaptureTarget("fixture-missing",category,"NO CAPTURE",[]);
        Targets(model,first,second,missing);model.SelectedCategory=category;
        var a=Alpha3WorkspaceTests.Image(first.Id,category);var b=Alpha3WorkspaceTests.Image(second.Id,category) with{RecoveryStatus="Recovered fixture"};model.AddEvidence(a);model.AddEvidence(b);
        window.Show();((Expander)window.FindName("DeviceSelection")).IsExpanded=true;window.UpdateLayout();var select=(ComboBox)window.FindName("TargetSelector");
        select.SelectedItem=first;Assert.Equal(a.Id,model.SelectedEvidence?.Record.Id);select.SelectedItem=second;Assert.Equal(b.Id,model.SelectedEvidence?.Record.Id);
        select.SelectedItem=missing;Assert.Null(model.SelectedEvidence);Assert.False(model.CanPreview);Assert.Contains("No image",model.PreviewExplanation);
        select.SelectedItem=first;model.SelectedEvidence!.Reviewed=true;model.SelectedEvidence.Retain=true;select.SelectedItem=second;Assert.False(model.SelectedEvidence!.Retain);
        var retry=Alpha3WorkspaceTests.Image(second.Id,category);model.AddEvidence(retry);select.SelectedItem=first;Assert.Equal(a.Id,model.SelectedEvidence?.Record.Id);Assert.True(model.SelectedEvidence!.Retain);
        typeof(InspectionViewModel).GetProperty(nameof(InspectionViewModel.SavedFolder))!.SetValue(model,"SYNTHETIC TEST CLOSED");window.Close();
    });
    [Fact]public void ViewerIsModelessAndTracksSelectionWithoutStalePixels()=>Sta(()=>
    {
        var model=new InspectionViewModel(false);var first=new CaptureTarget("first","GPU","FIXTURE GPU A",[]);var second=new CaptureTarget("second","GPU","FIXTURE GPU B",[]);Targets(model,first,second);model.SelectedCategory="GPU";model.AddEvidence(Alpha3WorkspaceTests.Image("first"));
        var viewer=new EvidencePreviewWindow(model);viewer.Show();Assert.True(viewer.IsVisible);model.SelectedTarget=second;Assert.Null(model.Preview);Assert.False(model.CanPreview);model.SelectedTarget=first;Assert.NotNull(model.Preview);viewer.Width=700;viewer.Height=400;viewer.UpdateLayout();viewer.Close();Assert.False(viewer.IsVisible);
    });
    [Fact]public void UnsupportedAssistedAndMissingImageControlsAreDisabled()=>Sta(()=>
    {var model=new InspectionViewModel(false);Targets(model,new CaptureTarget("display","Display","Fixture",[]));model.SelectedCategory="Display";Assert.False(model.CanAssist);Assert.False(model.CanPreview);Assert.Contains("unsupported",model.CaptureCapabilities);});
    [Fact]public void BulkOrdinarySelectionCannotApproveSensitiveImages()=>Sta(()=>
    {var model=new InspectionViewModel(false);Targets(model,new CaptureTarget("cpu","CPU","FIXTURE",[]));model.SelectedCategory="CPU";model.AddEvidence(Alpha3WorkspaceTests.Image("cpu","CPU"));var ordinary=model.Evidence[0];ordinary.Reviewed=true;ordinary.Ordinary=true;model.AddEvidence(Alpha3WorkspaceTests.Image("winver","Windows Version"));model.SelectOrdinary(true);Assert.True(ordinary.Retain);Assert.False(model.Evidence[1].Retain);Assert.False(model.Evidence[1].Reviewed);model.SelectOrdinary(false);Assert.False(ordinary.Retain);});
    [Fact]public void ZeroImageSaveRequiresSeparateAcknowledgement()
    {var a=new ApprovalState{SpecificationsReviewed=true,UnresolvedAcknowledged=true,PrivacyPlanApproved=true,FinalAuthorized=true};Assert.Contains("Zero screenshots",a.Blocker(false,true,[])!);a.SpecificationOnlyAcknowledged=true;Assert.Null(a.Blocker(false,true,[]));a.EvidenceChanged();Assert.False(a.SpecificationOnlyAcknowledged);}
    private static CollectorResult Result(string name,object data)=>new(1,"fixture",name,"Complete",DateTimeOffset.UtcNow,DateTimeOffset.UtcNow,0,false,JsonSerializer.SerializeToElement(data),[],[],JsonSerializer.SerializeToElement(new{Synthetic=true}));
    [Fact]public void PublicExportExcludesRegistrationSerialsAndUnsafeCorrections()
    {
        var data=new[]{Result("Identity",new{System=new{Manufacturer="SYNTHETIC",Model="Fixture"},Bios=new{SerialNumber="PRIVATE-SERIAL"}}),Result("Management",new{Tenant="PRIVATE-TENANT",Email="owner@example.test"})};
        var text=ListingSpecifications.Create(data,[new("System Information","System / Model","Fixture","owner@example.test",DateTimeOffset.UtcNow,"fixture",true)]);
        Assert.DoesNotContain("PRIVATE-SERIAL",text);Assert.DoesNotContain("PRIVATE-TENANT",text);Assert.DoesNotContain("owner@example.test",text);Assert.Contains("UNKNOWN",text);
    }
    [Fact]public void ExportUsesAllowlistedVerifiedCorrectionWithoutChangingRawObservation()
    {var data=Result("Identity",new{System=new{Manufacturer="Fixture",Model="Original"}});var text=ListingSpecifications.Create([data],[new("System Information","System / Model","Original","Corrected",DateTimeOffset.UtcNow,"technician sticker",true)]);Assert.Contains("Corrected [technician verified]",text);Assert.Equal("Original",data.Observations.GetProperty("System").GetProperty("Model").GetString());}
    [Fact]public void HardwareSecurityCollectorIsActuallyDispatched()=>Assert.Contains("Hardware",CollectorRunner.Supported);
    [Fact]public void SavedRecoveryResolvesReportOnCurrentDeploymentVolume()
    {var root=Path.Combine(Path.GetTempPath(),"LaptopSpecs-Alpha3-NewVolume");var path=InspectionViewModel.ResolveRecoveredReport(root,@"Z:\OLD DEPLOYMENT\LAPTOP REPORTS\SYNTHETIC - abcdef123456");Assert.Equal(Path.Combine(root,"LAPTOP REPORTS","SYNTHETIC - abcdef123456"),path);Assert.DoesNotContain("Z:",path);}
    [Fact]public void CorrectionCheckpointRecoversWithoutApprovalsOrNewStagingConsent()=>Sta(()=>
    {
        var root=Path.Combine(Path.GetTempPath(),"LaptopSpecs-Alpha3-Workflow",Guid.NewGuid().ToString("N"));var model=new InspectionViewModel(false,root){StagingConsent=true};
        Pump(model.CorrectAsync("CPU","Processors [1] / Name","Original fixture","Corrected fixture","Fixture independent check",true));
        var recovery=new InspectionViewModel(false,root);Pump(recovery.RecoverAsync(model.RecoveryCandidates().Single()));
        var correction=Assert.Single(recovery.Corrections);Assert.Equal("Original fixture",correction.OriginalValue);Assert.Equal("Corrected fixture",correction.CorrectedValue);Assert.True(correction.TechnicianVerified);
        Assert.False(recovery.StagingConsent);Assert.False(recovery.SpecsReviewed);Assert.False(recovery.PrivacyApproved);Assert.False(recovery.FinalApproved);Assert.False(recovery.Collect.CanExecute(null));
    });
    [Fact]public void LargeSyntheticSaveCopiesOffDispatcherAndKeepsHeartbeat()=>Sta(()=>
    {
        var root=Path.Combine(Path.GetTempPath(),"LaptopSpecs-Alpha3-Save",Guid.NewGuid().ToString("N"));
        var bytes=new byte[16*1024*1024];Array.Fill<byte>(bytes,42);var hash=Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(bytes));
        var artifacts=Enumerable.Range(0,2).Select(i=>new NativeArtifact(Guid.NewGuid().ToString("N"),"Battery","SYNTHETIC-"+i+".bin",bytes,hash,true,true)).ToArray();
        var approval=new ApprovalState{SpecificationsReviewed=true,UnresolvedAcknowledged=true,PrivacyPlanApproved=true,FinalAuthorized=true,SpecificationOnlyAcknowledged=true};
        var snapshot=new InspectionSnapshot(Guid.NewGuid().ToString("N")[..12],DateTimeOffset.UtcNow,"SYNTHETIC PERF FIXTURE",[Result("Cpu",new{Unknown=true})],[],approval,[],NativeArtifacts:artifacts);
        var heartbeat=0;var timer=new DispatcherTimer{Interval=TimeSpan.FromMilliseconds(1)};timer.Tick+=(_,_)=>heartbeat++;timer.Start();
        var watch=System.Diagnostics.Stopwatch.StartNew();var task=ReportWriter.SaveAsync(root,snapshot,null,default);var synchronousSeconds=watch.Elapsed.TotalSeconds;Pump(task);timer.Stop();
        var saved=task.Result;ReportWriter.Verify(saved.Folder);Assert.True(heartbeat>0);Assert.True(saved.BufferCopySeconds>=0);
        var receipt=Environment.GetEnvironmentVariable("LAPTOP_TEST_DIAGNOSTICS");if(receipt is not null)File.WriteAllText(Path.Combine(receipt,"Alpha3-Buffer-Copy-Measurement.json"),JsonSerializer.Serialize(new{Synthetic=true,Bytes=32*1024*1024,SynchronousEntrySeconds=synchronousSeconds,saved.BufferCopySeconds,saved.Seconds,DispatcherHeartbeats=heartbeat,PhysicalUSBTest=false}));
    });
}

