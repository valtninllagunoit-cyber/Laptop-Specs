using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using LaptopSpecs.Core.Diagnostics;
using LaptopSpecs.Core.Evidence;
using LaptopSpecs.Core.Reporting;
using LaptopSpecs.Core.Review;
using LaptopSpecs.Core.Infrastructure;
using Xunit;

namespace LaptopSpecs.UnitTests;

public sealed class HybridWorkflowTests
{
    private static CollectorResult Result(string collector,object data)=>new(1,"fixture",collector,"Complete",DateTimeOffset.UtcNow,DateTimeOffset.UtcNow,0,false,JsonSerializer.SerializeToElement(data),[],[],JsonSerializer.SerializeToElement(new{Fixture=true}));
    private static CollectorResult[] Hardware()=>[
        Result("Cpu",new{Processors=new[]{new{Name="SYNTHETIC CPU"}}}),
        Result("Storage",new{Inventory=new[]{new{Number=0,Model="SYNTHETIC INTERNAL A",Classification="Internal",CapacityBytes=512000000000L},new{Number=2,Model="SYNTHETIC INTERNAL B",Classification="Internal",CapacityBytes=1000000000000L},new{Number=3,Model="SYNTHETIC USB",Classification="External",CapacityBytes=32000000000L},new{Number=4,Model="UNKNOWN",Classification="Unknown",CapacityBytes=0L}}}),
        Result("Graphics",new{Adapters=new[]{new{Name="SYNTHETIC INTEGRATED",PNPDeviceID=@"PCI\VEN_1111&DEV_0001"},new{Name="SYNTHETIC DISCRETE",PNPDeviceID=@"PCI\VEN_2222&DEV_0002"},new{Name="USB DISPLAY ADAPTER",PNPDeviceID=@"USB\VID_3333"}},PnpAdapters=new[]{new{Name="SYNTHETIC INTEGRATED",PNPDeviceID=@"PCI\VEN_1111&DEV_0001",Present=true}}})];
    private static byte[] Png(){using var bitmap=new Bitmap(320,200);using var graphics=Graphics.FromImage(bitmap);graphics.Clear(Color.DarkBlue);using var stream=new MemoryStream();bitmap.Save(stream,ImageFormat.Png);return stream.ToArray();}
    private static byte[] Reply(CaptureTarget target,string device="",bool ready=true,bool confirmed=true,bool projection=false,bool invalidPng=false,string? error=null)
    {
        if(device=="")device=target.Id;
        var proof=new{Category=target.Category,PageVerified=!confirmed?false:true,ProcessId=1234,ProcessCreated=123456L,Handle=321L,DeviceId=device,CaptureMethod=projection?"PrintWindow: real collector projection":"PrintWindow(2)",TechnicianPageConfirmedBeforeCapture=confirmed,GPUIndex=0,PerformancePageProof=new{StableAcrossCapture=ready,Before=new{Ready=ready,DeviceId=device,ExpectedModel=target.Label,Index=0,TechnicianIndexAttestation=confirmed,ExactModel=true,ConflictingModel=false},After=new{Ready=ready,DeviceId=device,ExpectedModel=target.Label,Index=0,TechnicianIndexAttestation=confirmed,ExactModel=true,ConflictingModel=false}}};
        return JsonSerializer.SerializeToUtf8Bytes(new{SchemaVersion=1,Nonce="fixture",TargetId=target.Id,Category=target.Category,Error=error,Seconds=1.2,Pages=new[]{new{Png=Convert.ToBase64String(invalidPng?[1,2,3]:Png()),Provenance=proof}},Artifacts=Array.Empty<object>()});
    }
    [Fact]public void PlanIncludesAllTenCategoriesAndEveryInternalDrive(){var plan=InspectionEvidencePlan.Create(Hardware());Assert.Equal(10,plan.Select(t=>t.Category).Distinct().Count());Assert.Equal(2,plan.Count(t=>t.Category=="Storage"));Assert.DoesNotContain(plan,t=>t.Label.Contains("SYNTHETIC USB"));Assert.DoesNotContain(plan,t=>t.Label=="UNKNOWN");}
    [Fact]public void GpusAreIndependentDeduplicatedAndNotAssignedFromEnumerationOrder(){var gpus=InspectionEvidencePlan.Create(Hardware()).Where(t=>t.Category=="GPU").ToArray();Assert.Equal(2,gpus.Length);Assert.NotEqual(gpus[0].Id,gpus[1].Id);Assert.All(gpus,t=>Assert.False(t.Context.ContainsKey("GPUIndex")));}
    [Fact]public void IntegratedOnlyAndUnavailableHardwareRemainSupported(){var plan=InspectionEvidencePlan.Create([Result("Graphics",new{Adapters=new[]{new{Name="SYNTHETIC INTEGRATED",PNPDeviceID=@"PCI\VEN_ABCD"}}})]);Assert.Single(plan,t=>t.Category=="GPU");Assert.DoesNotContain(plan,t=>t.Category=="Storage");Assert.Equal(8,InspectionEvidencePlan.Create([]).Length);}
    [Fact]public void DeviceIdsAreStableAcrossCollectorOrdering(){var first=InspectionEvidencePlan.Create(Hardware()).Select(t=>t.Id).Order().ToArray();Assert.Equal(first,InspectionEvidencePlan.Create(Hardware().Reverse()).Select(t=>t.Id).Order().ToArray());}
    [Theory][InlineData(0)][InlineData(1)]public void BothGpuDevicesProduceIndependentUnreviewedRecords(int index){var target=InspectionEvidencePlan.Create(Hardware()).Where(t=>t.Category=="GPU").ElementAt(index);var result=HybridEvidenceRunner.Parse(Reply(target),target,"fixture",false);var image=Assert.Single(result.Images);Assert.Equal(target.Id,image.DeviceId);Assert.Equal("Automatic",image.VerificationMode);Assert.False(image.Retain);Assert.False(image.PrivacyReviewed);Assert.True(image.Sensitive);Assert.Equal(PngVerifier.Verify(image.Png).Hash,image.SHA256);}
    [Fact]public void AssistedGpuIsNeverLabelledAutomaticallyVerified(){var target=InspectionEvidencePlan.Create(Hardware()).First(t=>t.Category=="GPU");var image=Assert.Single(HybridEvidenceRunner.Parse(Reply(target),target,"fixture",true,0).Images);Assert.Equal("Technician-assisted",image.VerificationMode);Assert.False(image.PrivacyReviewed);}
    [Fact]public void IncorrectDeviceIsRejected(){var target=InspectionEvidencePlan.Create(Hardware()).First(t=>t.Category=="GPU");Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.Parse(Reply(target,"GPU-WRONG"),target,"fixture",false));}
    [Fact]public void MissingTechnicianConfirmationIsRejected(){var target=InspectionEvidencePlan.Create(Hardware()).First(t=>t.Category=="GPU");Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.Parse(Reply(target,confirmed:false),target,"fixture",true));}
    [Fact]public void UnstableBoundaryIsRejected(){var target=InspectionEvidencePlan.Create(Hardware()).First(t=>t.Category=="GPU");Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.Parse(Reply(target,ready:false),target,"fixture",false));}
    [Fact]public void GeneratedProjectionIsRejected(){var target=InspectionEvidencePlan.Create(Hardware()).First(t=>t.Category=="GPU");Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.Parse(Reply(target,projection:true),target,"fixture",false));}
    [Fact]public void InvalidPngIsRejected(){var target=InspectionEvidencePlan.Create(Hardware()).First(t=>t.Category=="GPU");Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.Parse(Reply(target,invalidPng:true),target,"fixture",false));}
    [Fact]public void FailedCaptureCannotPromotePartialPixels(){var target=InspectionEvidencePlan.Create(Hardware()).First(t=>t.Category=="GPU");var result=HybridEvidenceRunner.Parse(Reply(target,error:"Boundary verification failed"),target,"fixture",false);Assert.Empty(result.Images);Assert.Equal("Failed",result.Outcome.Status);Assert.Equal("Boundary verification failed",result.Outcome.Reason);}
    [Fact]public void WrongRequestNonceIsRejected(){var target=InspectionEvidencePlan.Create(Hardware()).First(t=>t.Category=="GPU");Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.Parse(Reply(target),target,"another-request",false));}
    [Fact]public void WrongAttestedIndexIsRejected(){var target=InspectionEvidencePlan.Create(Hardware()).First(t=>t.Category=="GPU");Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.Parse(Reply(target),target,"fixture",true,1));}
    [Fact]public void ProofForDifferentExpectedModelIsRejected(){var target=InspectionEvidencePlan.Create(Hardware()).First(t=>t.Category=="GPU");var text=Encoding.UTF8.GetString(Reply(target)).Replace(target.Label,"WRONG PHYSICAL ADAPTER");Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.Parse(Encoding.UTF8.GetBytes(text),target,"fixture",false));}
    [Fact]public async Task ActualPowerShellBridgeReturnsARequestBoundFailureWithoutLaunchingUtilities()
    {
        var root=AppContext.BaseDirectory;
        Assert.True(File.Exists(Path.Combine(root,"scripts","Collectors","Invoke-EvidenceWorker.ps1")));
        var workspace=Path.Combine(Path.GetTempPath(),"LaptopSpecs-Hybrid-IPC",Guid.NewGuid().ToString("N"));Directory.CreateDirectory(workspace);
        var target=new CaptureTarget("fixture-no-desktop","FixtureUnsupported","NO LIVE UTILITY",[]);
        var result=await new HybridEvidenceRunner(root).CaptureAsync(target,"abcdef123456",workspace,default);
        Assert.Empty(result.Images);Assert.Equal("Failed",result.Outcome.Status);Assert.Contains("Unsupported hybrid capture category",result.Outcome.Reason);
    }
    [Fact]public async Task ActualWorkerMustReachOutputGuardWithoutUtilitiesOrEvidence()
    {
        var workspace=Path.Combine(Path.GetTempPath(),"LaptopSpecs-Media-Guard",Guid.NewGuid().ToString("N"));Directory.CreateDirectory(workspace);
        var result=await new HybridEvidenceRunner(AppContext.BaseDirectory).CaptureAsync(new("guard-fixture","CPU","GUARD PREFLIGHT ONLY",[]),"abcdef123456",workspace,default,preflightOnly:true);
        Assert.True(result.Outcome.Status=="PreflightVerified",result.Outcome.Reason);
        Assert.Empty(result.Images);Assert.Empty(result.Artifacts);Assert.Empty(Directory.EnumerateFileSystemEntries(workspace));
    }
    [Fact]public async Task SelfContainedRuntimeFacadeCannotPoisonTheRealBridgePreflight()
    {
        var root=Path.Combine(Path.GetTempPath(),"LaptopSpecs-Facade-Regression",Guid.NewGuid().ToString("N"));Directory.CreateDirectory(root);
        var source=Path.Combine(AppContext.BaseDirectory,"scripts");
        foreach(var file in Directory.EnumerateFiles(source,"*",SearchOption.AllDirectories))
        {
            var target=Path.Combine(root,"scripts",Path.GetRelativePath(source,file));Directory.CreateDirectory(Path.GetDirectoryName(target)!);File.Copy(file,target);
        }
        File.Copy(Path.Combine(System.Runtime.InteropServices.RuntimeEnvironment.GetRuntimeDirectory(),"System.dll"),Path.Combine(root,"System.dll"));
        var workspace=Path.Combine(root,"Working","isolated-request");Directory.CreateDirectory(workspace);
        var result=await new HybridEvidenceRunner(root).CaptureAsync(new("facade-fixture","CPU","PREFLIGHT NO CAPTURE",[]),"abcdef123456",workspace,default,preflightOnly:true);
        Assert.True(result.Outcome.Status=="PreflightVerified",result.Outcome.Reason);Assert.Empty(result.Images);Assert.Empty(result.Artifacts);
        Assert.Empty(Directory.EnumerateFileSystemEntries(workspace));
    }
    [Fact]public void SelfContainedPackageValidationDetectsTamperingAndMissingRuntime()
    {
        var root=Path.Combine(Path.GetTempPath(),"LaptopSpecs-Package-Tests",Guid.NewGuid().ToString("N"));Directory.CreateDirectory(root);
        var names=new[]{"LaptopSpecs.exe","LaptopSpecs.dll","LaptopSpecs.Core.dll","LaptopSpecs.runtimeconfig.json","hostfxr.dll","coreclr.dll","PresentationFramework.dll","scripts/Collectors/Invoke-Collector.ps1","scripts/Collectors/Invoke-EvidenceWorker.ps1","scripts/Collectors/AdvancedDisplay3.ps1","scripts/Collectors/Providers41.ps1","scripts/Legacy/Scripts/ConsoleSessionNative.cs","scripts/Legacy/Scripts/LaptopSpecs.Capture.dll","START_LAPTOP_TEST.bat"};
        foreach(var name in names){var path=SafePaths.Child(root,name);Directory.CreateDirectory(Path.GetDirectoryName(path)!);File.WriteAllText(path,"SYNTHETIC PACKAGE FIXTURE");}
        var files=names.Select(name=>{var bytes=File.ReadAllBytes(SafePaths.Child(root,name));return new PackageFile(name,bytes.Length,Convert.ToHexString(SHA256.HashData(bytes)));}).ToArray();
        File.WriteAllText(Path.Combine(root,"Package Manifest.json"),JsonSerializer.Serialize(files));Assert.Equal(names.Length,PackageVerifier.Verify(root));
        File.WriteAllText(Path.Combine(root,"coreclr.dll"),"CHANGED FIXTURE");Assert.Throws<InvalidDataException>(()=>PackageVerifier.Verify(root));
        File.WriteAllText(Path.Combine(root,"Package Manifest.json"),JsonSerializer.Serialize(files.Where(f=>f.File!="coreclr.dll")));Assert.Throws<InvalidDataException>(()=>PackageVerifier.Verify(root));
    }
    [Fact]public async Task NativeFilesRequireReviewAndAreIncludedInVerifiedSnapshot()
    {
        var bytes=Encoding.UTF8.GetBytes("SYNTHETIC PRIVATE NATIVE FILE");
        var native=new NativeArtifact(Guid.NewGuid().ToString("N"),"Battery","Battery Report.xml",bytes,Convert.ToHexString(SHA256.HashData(bytes)),true,false);
        var approval=new ApprovalState{SpecificationsReviewed=true,UnresolvedAcknowledged=true,PrivacyPlanApproved=true,FinalAuthorized=true};
        approval.SpecificationOnlyAcknowledged=true;
        var snapshot=new InspectionSnapshot(Guid.NewGuid().ToString("N")[..12],DateTimeOffset.UtcNow,"SYNTHETIC TEST ONLY",Hardware(),[],approval,["UNKNOWN preserved"],NativeArtifacts:[native],CaptureOutcomes:[new("missing","GPU","SYNTHETIC GPU","Failed","Missing page",1)]);
        var path=Path.Combine(Path.GetTempPath(),"LaptopSpecs-Hybrid-Tests",Guid.NewGuid().ToString("N"));
        await Assert.ThrowsAsync<InvalidOperationException>(()=>ReportWriter.SaveAsync(path,snapshot,null,default));
        var saved=await ReportWriter.SaveAsync(path,snapshot with{NativeArtifacts=[native with{PrivacyReviewed=true}]},null,default);
        ReportWriter.Verify(saved.Folder);var metadata=File.ReadAllText(Path.Combine(saved.Folder,"Report Data/Inspection.json"));Assert.Contains("UNKNOWN preserved",metadata);Assert.Contains("Missing page",metadata);
        Assert.Single(Directory.GetFiles(Path.Combine(saved.Folder,"Report Data/Native Reports")));Assert.DoesNotContain("SYNTHETIC PRIVATE NATIVE FILE",metadata);
    }
    [Fact]public async Task TwoGpuRecordsRetainTheirDeviceAndVerificationModeInReport()
    {
        var targets=InspectionEvidencePlan.Create(Hardware()).Where(t=>t.Category=="GPU").ToArray();
        var images=targets.Select((t,i)=>HybridEvidenceRunner.Parse(Reply(t),t,"fixture",i==1,i==1?0:null).Images[0] with{Retain=true,PrivacyReviewed=true}).ToArray();
        var approval=new ApprovalState{SpecificationsReviewed=true,UnresolvedAcknowledged=true,PrivacyPlanApproved=true,FinalAuthorized=true};
        var path=Path.Combine(Path.GetTempPath(),"LaptopSpecs-Hybrid-Tests",Guid.NewGuid().ToString("N"));
        var result=await ReportWriter.SaveAsync(path,new(Guid.NewGuid().ToString("N")[..12],DateTimeOffset.UtcNow,"SYNTHETIC TWO GPU",Hardware(),images,approval,["REQUIRES VERIFICATION"]),null,default);
        ReportWriter.Verify(result.Folder);var json=File.ReadAllText(Path.Combine(result.Folder,"Report Data/Screenshot Manifest.json"));Assert.All(targets,t=>Assert.Contains(t.Id,json));Assert.Contains("Technician-assisted",json);Assert.Contains("Automatic",json);Assert.Equal(2,Directory.GetFiles(Path.Combine(result.Folder,"Images")).Length);
    }
}
