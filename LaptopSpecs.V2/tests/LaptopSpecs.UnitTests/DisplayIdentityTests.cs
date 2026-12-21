using System.IO;
using System.Text.Json;
using LaptopSpecs.Core.Diagnostics;
using LaptopSpecs.Core.Evidence;
using Xunit;

namespace LaptopSpecs.UnitTests;

// Alpha 4.6 Display repair. Replay values come from the Alpha 4.5 Dell Latitude 5490 inspection
// (5a0000000007): GDI \\.\DISPLAY9, Settings "Display 1: Internal Display", Intel(R) UHD Graphics 620.
public sealed class DisplayIdentityTests
{
    private const string DellProof="1920 \u00D7 1080, 60.01 Hz|60.01 Hz|Active signal mode|Desktop mode|Display 1: Connected to Intel(R) UHD Graphics 620|Display 1: Internal Display|Internal Display";
    private static object Panel(int gdi,bool internalPanel=true,string name="",string adapter="Intel(R) UHD Graphics 620",int width=1920,int height=1080)
        =>new{GdiNumber=gdi,FriendlyName=name,Internal=internalPanel,Adapter=adapter,Width=width,Height=height,RefreshHz=60.01,Primary=gdi==9};
    private static CaptureTarget[] Plan(object graphics)=>InspectionEvidencePlan.Create([GalleryFixture.Result("Graphics") with{Observations=JsonSerializer.SerializeToElement(graphics)}]);
    private static JsonElement Proof(string text,int number)=>JsonSerializer.SerializeToElement(new{DisplayProof=text,DisplayNumber=number});

    [Fact] public void DellReplayNoLongerRequestsGdiNumberAsSettingsNumber()
    {
        var target=Plan(new{ActiveDisplayNumbers=new[]{9},NativeDisplays=new[]{Panel(9)}}).Single(t=>t.Category=="Display");
        Assert.Equal("Display",target.Label);
        Assert.Equal("Single",target.Context["DisplaySelection"]);
        Assert.Equal(9L,target.Context["GdiDisplayNumber"]);
        Assert.False(target.Context.ContainsKey("DisplayNumber"));
        Assert.Equal("Intel(R) UHD Graphics 620",target.Context["ExpectedAdapter"]);
        HybridEvidenceRunner.VerifyDisplayIdentity(Proof(DellProof,1),target);
    }

    [Fact] public void DellReplayWithoutNativeDataStillUsesSingleMode()
    {
        var target=Plan(new{ActiveDisplayNumbers=new[]{9}}).Single(t=>t.Category=="Display");
        Assert.Equal("Single",target.Context["DisplaySelection"]);
        HybridEvidenceRunner.VerifyDisplayIdentity(Proof(DellProof,1),target);
    }

    [Fact] public void TargetIdentityIsUnchangedForSingleDisplay()
    {
        var legacy=Plan(new{ActiveDisplayNumbers=new[]{1}}).Single(t=>t.Category=="Display");
        var native=Plan(new{ActiveDisplayNumbers=new[]{9},NativeDisplays=new[]{Panel(9)}}).Single(t=>t.Category=="Display");
        Assert.Equal(InspectionEvidencePlan.Id("Display","Display"),legacy.Id);
        Assert.Equal(legacy.Id,native.Id);
    }

    [Fact] public void SingleModeRejectsWrongAdapterResolutionOrSeveralDisplays()
    {
        var target=Plan(new{NativeDisplays=new[]{Panel(9)}}).Single(t=>t.Category=="Display");
        Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.VerifyDisplayIdentity(Proof(DellProof.Replace("UHD Graphics 620","Iris(R) Xe Graphics"),1),target));
        Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.VerifyDisplayIdentity(Proof(DellProof.Replace("1920 \u00D7 1080","1366 \u00D7 768"),1),target));
        Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.VerifyDisplayIdentity(Proof(DellProof+"|Display 2: Connected to Intel(R) UHD Graphics 620",1),target));
        Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.VerifyDisplayIdentity(Proof(DellProof,2),target));
        Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.VerifyDisplayIdentity(Proof("",1),target));
    }

    [Fact] public void ExternalAndInternalDisplaysPlanOneLabelTargetEach()
    {
        var targets=Plan(new{ActiveDisplayNumbers=new[]{1,5},NativeDisplays=new[]{Panel(1),Panel(5,false,"DELL P2419H",width:1920,height:1080)}})
            .Where(t=>t.Category=="Display").ToArray();
        Assert.Equal(["Display \u2014 Internal Display","Display \u2014 DELL P2419H"],targets.Select(t=>t.Label));
        Assert.All(targets,t=>Assert.Equal("Label",t.Context["DisplaySelection"]));
        Assert.All(targets,t=>Assert.True((bool)t.Context["LabelUnique"]!));
        var external=targets[1];
        HybridEvidenceRunner.VerifyDisplayIdentity(Proof("1920 \u00D7 1080|Display 2: Connected to Intel(R) UHD Graphics 620|Display 2: DELL P2419H",2),external);
        Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.VerifyDisplayIdentity(Proof("1920 \u00D7 1080|Display 1: Connected to Intel(R) UHD Graphics 620|Display 1: Internal Display",1),external));
    }

    [Fact] public void IdenticalExternalMonitorsAreDistinctTargetsButNotLabelUnique()
    {
        var targets=Plan(new{NativeDisplays=new[]{Panel(2,false,"HP E24"),Panel(3,false,"HP E24")}}).Where(t=>t.Category=="Display").ToArray();
        Assert.Equal(2,targets.Select(t=>t.Id).Distinct().Count());
        Assert.All(targets,t=>Assert.False((bool)t.Context["LabelUnique"]!));
        Assert.Contains("device 2 of 2",targets[1].Label);
    }

    [Fact] public void MultipleDisplaysWithoutNativeDataKeepLegacyNumbers()
    {
        var targets=Plan(new{ActiveDisplayNumbers=new[]{1,2}}).Where(t=>t.Category=="Display").ToArray();
        Assert.Equal(["Display 1","Display 2"],targets.Select(t=>t.Label));
        Assert.All(targets,t=>Assert.Equal("LegacyNumber",t.Context["DisplaySelection"]));
    }

    [Fact] public void NativeHelpersParseGdiNamesAndRejectUnsafeNames()
    {
        Assert.Equal(9,NativeDisplayInventory.GdiNumber(@"\\.\DISPLAY9"));
        Assert.Equal(0,NativeDisplayInventory.GdiNumber(@"\\.\DISPLAY0"));
        Assert.Equal(0,NativeDisplayInventory.GdiNumber("DISPLAY9"));
        Assert.True(NativeDisplayInventory.IsInternal(0x80000000));
        Assert.False(NativeDisplayInventory.IsInternal(10));
        Assert.Equal("DELL P2419H",NativeDisplayInventory.CleanName("  DELL   P2419H "));
        Assert.Equal("",NativeDisplayInventory.CleanName(@"C:\Users\someone"));
        Assert.Equal("",NativeDisplayInventory.CleanName("name@example.test"));
    }

    [Fact] public void AttachAddsNativeDisplaysWithoutLosingCollectorFields()
    {
        var original=JsonSerializer.SerializeToElement(new{ActiveDisplayNumbers=new[]{9},Adapters=new[]{new{Name="Intel(R) UHD Graphics 620"}}});
        var merged=NativeDisplayInventory.Attach(original,[new(9,"",false,0x80000000,true,"Intel(R) UHD Graphics 620",1920,1080,60.01,true)]);
        Assert.Equal(9,merged.GetProperty("ActiveDisplayNumbers")[0].GetInt32());
        Assert.Equal("Intel(R) UHD Graphics 620",merged.GetProperty("Adapters")[0].GetProperty("Name").GetString());
        var display=merged.GetProperty("NativeDisplays")[0];
        Assert.Equal("Internal Display",display.GetProperty("SettingsLabel").GetString());
        Assert.True(display.GetProperty("Internal").GetBoolean());
    }
}

public sealed class FailureTaxonomyTests
{
    [Theory]
    [InlineData("Failed","No unique display option. Select the requested screen manually and retry.","identity-mismatch")]
    [InlineData("Failed","Requested display did not become stable: Settings adapter differs from native adapter X","identity-mismatch")]
    [InlineData("Failed","Requested display did not become stable: Settings display identity unavailable.","readiness-timeout")]
    [InlineData("Failed","Display chooser is not unique (2 found).","element-unavailable")]
    [InlineData("Timeout","Evidence worker exceeded its bounded deadline","deadline")]
    [InlineData("Cancelled","","cancellation")]
    [InlineData("Failed","Advanced Display window, hosted Settings process or active display changed around capture","incorrect-window")]
    [InlineData("Failed","Something new","unclassified")]
    public void ClassifiesKnownReasons(string state,string reason,string expected)=>Assert.Equal(expected,FailureTaxonomy.Classify(state,reason));

    // Alpha 4.5 Dell replay: the AI summary named "Session timing" as the last checkpoint before failure.
    [Fact] public void LastCheckpointIgnoresSupervisorSessionTiming()
    {
        var events=new[]{
            new DiagnosticEvent("op","Display","t","Automatic","Advanced Display launch and discovery","Checkpoint",1.061),
            new DiagnosticEvent("op","Display","t","Automatic","Advanced Display navigation and signal identity verification","Checkpoint",2.988),
            new DiagnosticEvent("op","Display","t","Automatic","Attempt","Failed",5.95,"No unique display option."),
            new DiagnosticEvent("op","Display","t","Automatic","Session timing","Checkpoint",5.95),
            new DiagnosticEvent("other","CPU","c","Automatic","Late","Checkpoint",1)};
        Assert.Equal("Advanced Display navigation and signal identity verification",FailureTaxonomy.LastCheckpoint(events,"op"));
        Assert.Null(FailureTaxonomy.LastCheckpoint(events,"missing"));
    }
}

public sealed class NativeDisplaySupplementTests
{
    [Fact] public async Task SupplementAddsDisplaysAndProviderTiming()
    {
        var graphics=GalleryFixture.Result("Graphics");
        var merged=await NativeDisplayInventory.SupplementAsync(graphics,()=>Task.FromResult(new NativeDisplay[]{new(9,"",false,0x80000000,true,"Intel(R) UHD Graphics 620",1920,1080,60.01,true)}));
        Assert.Equal(9,merged.Observations.GetProperty("NativeDisplays")[0].GetProperty("GdiNumber").GetInt32());
        var provider=merged.Provenance.GetProperty("Providers").EnumerateArray().Last();
        Assert.Equal("Native display identity",provider.GetProperty("Provider").GetString());
        Assert.Equal("Complete",provider.GetProperty("Status").GetString());
    }

    [Fact] public async Task FailedNativeReadPreservesCollectorObservations()
    {
        var graphics=GalleryFixture.Result("Graphics");
        var merged=await NativeDisplayInventory.SupplementAsync(graphics,()=>Task.FromException<NativeDisplay[]>(new TimeoutException()));
        Assert.Equal(graphics.Observations.GetRawText(),merged.Observations.GetRawText());
        Assert.Equal("Timeout",merged.Provenance.GetProperty("Providers").EnumerateArray().Last().GetProperty("Status").GetString());
        await Assert.ThrowsAnyAsync<OperationCanceledException>(()=>NativeDisplayInventory.SupplementAsync(graphics,()=>Task.FromCanceled<NativeDisplay[]>(new CancellationToken(true))));
    }
}
