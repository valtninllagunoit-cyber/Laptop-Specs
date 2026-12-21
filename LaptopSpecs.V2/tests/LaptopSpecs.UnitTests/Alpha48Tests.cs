using System;
using System.IO;
using System.Linq;
using System.Runtime.CompilerServices;
using System.Text.Json;
using LaptopSpecs.Core.Diagnostics;
using LaptopSpecs.Core.Evidence;
using LaptopSpecs.Core.Reporting;
using Xunit;

namespace LaptopSpecs.UnitTests;

public sealed class Alpha48Tests
{
    private static string Repo([CallerFilePath] string file="")=>Path.GetFullPath(Path.Combine(Path.GetDirectoryName(file)!,"..",".."));
    private static JsonElement[] Rows(string json)=>JsonSerializer.Deserialize<JsonElement[]>(json)!;

    // A1: the 4.7 workplace Dell Latitude 7420 (16 GB LPDDR4, eight SMBIOS entries on the motherboard).
    [Fact]public void SolderedLpddrIsOneOnboardBankNotEightModules()
    {
        var entry="{\"Capacity\":2147483648,\"SMBIOSMemoryType\":30,\"Speed\":3733,\"ConfiguredClockSpeed\":3733,\"DeviceLocator\":\"Motherboard\",\"FormFactor\":0}";
        var layout=ComputerProfile.MemoryLayout(Rows("["+string.Join(",",Enumerable.Repeat(entry,8))+"]"));
        Assert.Equal((8,0,8,0),(layout.Entries,layout.Removable,layout.Onboard,layout.Unverified));
        Assert.Equal("onboard (soldered) memory, no removable modules reported",layout.Headline);
        Assert.Equal(["  16 GB LPDDR4 3733 MHz (as reported by Windows) onboard (soldered, 8 SMBIOS entries)"],layout.Lines);
        Assert.DoesNotContain("modules reported",string.Join("\n",layout.Lines)+layout.Headline.Replace("no removable modules reported",""));
    }

    [Fact]public void SodimmsAreCountedAsRemovableModules()
    {
        var layout=ComputerProfile.MemoryLayout(Rows("[{\"Capacity\":8589934592,\"SMBIOSMemoryType\":26,\"ConfiguredClockSpeed\":3200,\"DeviceLocator\":\"DIMM A\",\"FormFactor\":12},"+
            "{\"Capacity\":8589934592,\"SMBIOSMemoryType\":26,\"ConfiguredClockSpeed\":3200,\"DeviceLocator\":\"DIMM B\",\"FormFactor\":12}]"));
        Assert.Equal("2 removable modules",layout.Headline);
        Assert.All(layout.Lines,l=>Assert.Equal("  8 GB DDR4 3200 MHz (as reported by Windows) SO-DIMM",l));
    }

    [Fact]public void MixedOnboardAndSodimmAndUnknownFormFactor()
    {
        var mixed=ComputerProfile.MemoryLayout(Rows("[{\"Capacity\":8589934592,\"SMBIOSMemoryType\":26,\"Speed\":3200,\"DeviceLocator\":\"Onboard\",\"FormFactor\":11},"+
            "{\"Capacity\":8589934592,\"SMBIOSMemoryType\":26,\"Speed\":3200,\"DeviceLocator\":\"DIMM 1\",\"FormFactor\":12}]"));
        Assert.Equal("1 removable module plus onboard memory",mixed.Headline);
        var unknown=ComputerProfile.MemoryLayout(Rows("[{\"Capacity\":4294967296,\"SMBIOSMemoryType\":26,\"Speed\":2666,\"DeviceLocator\":\"ChannelA\",\"FormFactor\":0}]"));
        Assert.Equal("1 SMBIOS memory entry, removable modules unverified",unknown.Headline);
        Assert.Contains("form factor not reported",unknown.Lines[0]);
    }

    // A2
    private static JsonElement Graphics(string native,string adapters)=>JsonSerializer.Deserialize<JsonElement>("{\"NativeDisplays\":"+native+",\"Adapters\":"+adapters+"}");
    private const string Adapter="{\"Name\":\"Intel(R) Iris(R) Xe Graphics\",\"CurrentHorizontalResolution\":1920,\"CurrentVerticalResolution\":1080,\"CurrentRefreshRate\":60}";
    [Fact]public void SingleBuiltInPanelWithMatchingModeIsAssociated()
    {
        var g=Graphics("[{\"GdiNumber\":1,\"Internal\":true,\"Adapter\":\"Intel Iris Xe Graphics\",\"Width\":1920,\"Height\":1080}]","["+Adapter+"]");
        Assert.True(ComputerProfile.PanelAssociated(g,ComputerProfile.Rows(g,"Adapters")[0]));
    }
    [Theory]
    [InlineData("[{\"GdiNumber\":1,\"Internal\":false,\"Adapter\":\"Intel Iris Xe Graphics\",\"Width\":1920,\"Height\":1080}]")]
    [InlineData("[{\"GdiNumber\":1,\"Internal\":true,\"Adapter\":\"Intel Iris Xe Graphics\",\"Width\":2560,\"Height\":1440}]")]
    [InlineData("[{\"GdiNumber\":1,\"Internal\":true,\"Adapter\":\"NVIDIA T500\",\"Width\":1920,\"Height\":1080}]")]
    [InlineData("[{\"GdiNumber\":1,\"Internal\":true,\"Adapter\":\"Intel Iris Xe Graphics\",\"Width\":1920,\"Height\":1080},{\"GdiNumber\":2,\"Internal\":false,\"Adapter\":\"Intel Iris Xe Graphics\",\"Width\":1920,\"Height\":1080}]")]
    [InlineData("[]")]
    public void PanelAssociationStaysUnverifiedWithoutAnExactSingleMatch(string native)
    {
        var g=Graphics(native,"["+Adapter+"]");
        Assert.False(ComputerProfile.PanelAssociated(g,ComputerProfile.Rows(g,"Adapters")[0]));
    }

    // A4
    private static EvidenceRecord Image(string device,bool reviewed,bool retain)=>
        new("id"+device+reviewed+retain,"CPU","GenuineWindowsUtility",true,"PrintWindow",DateTimeOffset.UtcNow,[],"","",[],Retain:retain,PrivacyReviewed:reviewed,DeviceId:device);
    [Fact]public void SavedOutcomesReflectThePrivacyReview()
    {
        CaptureOutcome[] outcomes=[new("a","CPU","CPU","Captured",ReportWriter.AwaitingReview,3),new("b","CPU","CPU","Captured",ReportWriter.AwaitingReview,3),
            new("c","CPU","CPU","Captured",ReportWriter.AwaitingReview,3),new("d","CPU","CPU","Failed","No genuine PNG returned",3)];
        EvidenceRecord[] images=[Image("a",true,true),Image("b",true,false),Image("c",false,false)];
        var saved=ReportWriter.ReviewedOutcomes(outcomes,images,privacyApproved:true)!;
        Assert.Equal(["Privacy reviewed; included in report","Privacy reviewed; excluded from report",ReportWriter.AwaitingReview,"No genuine PNG returned"],saved.Select(o=>o.Reason));
        Assert.Equal(outcomes.Select(o=>(o.Status,o.Seconds)),saved.Select(o=>(o.Status,o.Seconds)));
        Assert.All(ReportWriter.ReviewedOutcomes(outcomes,images,privacyApproved:false)!,o=>Assert.Contains(o,outcomes));
    }

    // D1 and D7
    [Fact]public void LaunchDetailsCarryStatusWindowAndLauncherProcess()
    {
        var now=DateTimeOffset.UtcNow;
        var parsed=StartupTimeline.ParseLaunchDetails(["--launch-trace",$"{now.AddSeconds(-5).UtcTicks}:{now.AddSeconds(-3).UtcTicks}:{now.AddSeconds(-4.8).UtcTicks}:4242"],now);
        Assert.Equal(4242,parsed.ProcessId);
        var timeline=new StartupTimeline(now.AddSeconds(-1),parsed.Launcher,parsed.Elevation,launcherShown:parsed.Shown);
        var shown=Assert.Single(timeline.Stages,s=>s.Name=="Launcher start to status window shown");
        Assert.InRange(shown.Seconds,0.19,0.21);
        Assert.Null(StartupTimeline.ParseLaunchDetails(["--launch-trace",$"{now.UtcTicks}:{now.UtcTicks}:{now.UtcTicks}:0"],now).ProcessId);
        Assert.Null(StartupTimeline.ParseLaunchDetails(["--launch-trace","1:2:3:4:5"],now).Launcher);
    }
    [Fact]public void PreMainStageIsDecomposedIntoCpuAndWaiting()
    {
        var origin=DateTimeOffset.UtcNow;
        var timeline=new StartupTimeline(origin.AddSeconds(-2),originUtc:origin);
        timeline.DescribePreMain(0.5,12000,3*1048576);
        var stage=Assert.Single(timeline.Stages,s=>s.Name=="Process creation to Main (runtime initialization)");
        Assert.Equal("CPU 0.500s; waiting 1.500s (file reads, image page-ins, scheduling); 12000 page faults; 3.0 MB read by file I/O",stage.Reason);
    }

    // P1 and P5 switches
    [Fact]public async System.Threading.Tasks.Task DisabledWarmUpAndPrestartStartNothing()
    {
        var warm=CollectorRunner.HostWarmUpEnabled;var pre=HybridEvidenceRunner.PrestartEnabled;
        try{
            CollectorRunner.HostWarmUpEnabled=false;HybridEvidenceRunner.PrestartEnabled=false;
            Assert.Null(await CollectorRunner.WarmUpHostAsync(TimeSpan.FromSeconds(1)));
            Assert.Null(await new HybridEvidenceRunner(Path.GetTempPath()).PrepareAsync(Path.GetTempPath(),default));
        }finally{CollectorRunner.HostWarmUpEnabled=warm;HybridEvidenceRunner.PrestartEnabled=pre;}
    }

    [Fact]public void StandbyWorkerPreparesBeforeReadingAndActsOnlyAfterTheRequest()
    {
        var worker=File.ReadAllText(Path.Combine(Repo(),"scripts","Collectors","Invoke-EvidenceWorker.ps1"));
        int connect=worker.IndexOf("$pipe.Connect(10000)",StringComparison.Ordinal),prep=worker.IndexOf("Initialize-CaptureRuntime",StringComparison.Ordinal),
            read=worker.IndexOf("$request=Read-EvidencePipeFrame15 $pipe ($StandbySeconds*1000)",StringComparison.Ordinal),
            launch=worker.IndexOf("Open-ScreenshotUtility",StringComparison.Ordinal);
        Assert.True(connect>0 && connect<prep && prep<read && read<launch);
        Assert.Contains("[ValidateRange(10,180)][int]$StandbySeconds=10",worker);
        Assert.Single(System.Text.RegularExpressions.Regex.Matches(worker,"__FRAMEWORK_CAPTURE_SHA256__"));
        Assert.True(HybridEvidenceRunner.StandbySeconds<=180);
        var model=File.ReadAllText(Path.Combine(Repo(),"src","LaptopSpecs.App","InspectionViewModel.cs"));
        // Requests stay sequential: the capture is awaited before the next standby worker is claimed.
        Assert.Contains("await CaptureTargetAsync(target,cancellation,standby:mine);",model);
        Assert.Contains("DiscardStandbyAsync",model);
    }

    [Fact]public void PackageExcludesWinForms()
    {
        foreach(var project in new[]{"LaptopSpecs.Core","LaptopSpecs.App"})
            Assert.DoesNotContain("<UseWindowsForms>true",File.ReadAllText(Path.Combine(Repo(),"src",project,project+".csproj")));
        Assert.Contains("Unexpected WinForms runtime files in the package",File.ReadAllText(Path.Combine(Repo(),"Build-Release.ps1")));
    }

    [Fact]public void CollectionStartDoesNotWaitForDiagnosticWritesOrInterimExport()
    {
        var model=File.ReadAllText(Path.Combine(Repo(),"src","LaptopSpecs.App","InspectionViewModel.cs"));
        var collect=model[model.IndexOf("private async Task CollectAsync",StringComparison.Ordinal)..model.IndexOf("private async Task CaptureAllAsync",StringComparison.Ordinal)];
        var opening=collect[..collect.IndexOf("CollectorRunner.Concurrency",StringComparison.Ordinal)];
        Assert.DoesNotContain("await TraceBatchAsync",opening);
        Assert.DoesNotContain("await TraceAsync",opening);
        Assert.DoesNotContain("await EnsureWorkspaceAsync",opening);
        Assert.DoesNotContain("QueuePerformanceExport",opening);
        Assert.Contains("await ensure;",collect); // every checkpoint still waits for the recovery manifest
        Assert.Contains("await DrainJournalAsync();",File.ReadAllText(Path.Combine(Repo(),"src","LaptopSpecs.App","QuickInspection.cs")));
    }
}
