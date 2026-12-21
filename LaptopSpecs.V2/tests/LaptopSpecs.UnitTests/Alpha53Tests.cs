using System;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using LaptopSpecs.Core.Diagnostics;
using LaptopSpecs.Core.Evidence;
using LaptopSpecs.Core.Reporting;
using Xunit;

namespace LaptopSpecs.UnitTests;

// Alpha 5.3 regressions from the Alpha 5.2 workplace run 5a0000000002 (Intel NUC7i7BNH, Windows 10 Home 22H2 19045, FAT32 USB):
// the first collector hosts waited 16.7 s for the recovery manifest and the first timeline append, the Activation explanation
// lost "product key or" to the sanitizer, and long explanations were cut mid-word. Synthetic only; nothing here is physical.
public sealed class Alpha53Tests
{
    private static string Repo([System.Runtime.CompilerServices.CallerFilePath] string file="")=>Path.GetFullPath(Path.Combine(Path.GetDirectoryName(file)!,"..",".."));
    private static string Source(params string[] parts)=>File.ReadAllText(Path.Combine([Repo(),..parts]));

    [Fact] public async Task WriteGateOpensWhenEveryFirstWaveHostSignals()
    {
        var gate=new MediaWriteGate(3);
        var a=gate.Participant();var b=gate.Participant();var c=gate.Participant();
        var wait=gate.WaitAsync(TimeSpan.FromSeconds(10));
        a();a();a();b();
        Assert.False(wait.IsCompleted);
        Assert.Equal(2,gate.Signaled);
        c();
        Assert.True(await wait);
        Assert.Contains("3/3 first-wave collector hosts",gate.Describe(true,0.5));
    }
    [Fact] public async Task WriteGateIsBoundedAndNeverFaults()
    {
        var gate=new MediaWriteGate(2);gate.Participant()();
        Assert.False(await gate.WaitAsync(TimeSpan.FromMilliseconds(50)));
        Assert.Contains("bound 5 s reached with 1/2",gate.Describe(false,5));
        Assert.True(MediaWriteGate.Bound<=TimeSpan.FromSeconds(5));
    }
    [Fact] public async Task NoFirstWaveMeansNoWait()
    {
        Assert.True(await new MediaWriteGate(0).WaitAsync(TimeSpan.FromMilliseconds(1)));
    }
    [Fact] public void LibrariesMarkerMustBeAWholeLine()
    {
        Assert.True(CollectorRunner.ContainsMarkerLine("noise\r\nLAPTOPSPECS-LIBRARIES-LOADED\r\n"));
        Assert.False(CollectorRunner.ContainsMarkerLine("LAPTOPSPECS-LIBRARIES-LOADED"));
        Assert.False(CollectorRunner.ContainsMarkerLine("x LAPTOPSPECS-LIBRARIES-LOADED\n"));
        Assert.False(CollectorRunner.ContainsMarkerLine("LAPTOPSPECS-LIBRARIES-LOADED-NOT\n"));
    }
    [Fact] public async Task RunnerReportsLibrariesLoadedOnceAndKeepsTheResultChannel()
    {
        var root=Path.Combine(Path.GetTempPath(),"LS53",Guid.NewGuid().ToString("N"));
        var scripts=Path.Combine(root,"scripts","Collectors");Directory.CreateDirectory(scripts);
        File.WriteAllText(Path.Combine(scripts,"Invoke-Collector.ps1"),"param($Name,$Output,$Nonce,$DeploymentRoot)\n"+
            "[Console]::Out.WriteLine('LAPTOPSPECS-LIBRARIES-LOADED');[Console]::Out.WriteLine('LAPTOPSPECS-LIBRARIES-LOADED');[Console]::Out.Flush()\n"+
            "$now=[datetime]::UtcNow.ToString('o');$r=@{SchemaVersion=1;Nonce=$Nonce;Collector=$Name;Status='Complete';StartedUtc=$now;CompletedUtc=$now;DurationSeconds=0;TimedOut=$false;Observations=@{Model='SYNTHETIC ONLY'};Warnings=@();Errors=@();Provenance=@{}};"+
            "[IO.File]::WriteAllText($Output,($r|ConvertTo-Json -Depth 4))");
        int calls=0;
        var result=await new CollectorRunner(root,Path.Combine(root,"Working")).RunAsync("Cpu",TimeSpan.FromSeconds(20),default,()=>System.Threading.Interlocked.Increment(ref calls));
        Assert.Equal("Complete",result.Status);
        Assert.Equal(1,calls);
    }
    [Fact] public void CollectorAnnouncesLibrariesAfterLoadingThem()
    {
        var script=Source("scripts","Collectors","Invoke-Collector.ps1");
        var libraries=script.IndexOf("$librariesSeconds=$watch.Elapsed.TotalSeconds",StringComparison.Ordinal);
        var marker=script.IndexOf("[Console]::Out.WriteLine('LAPTOPSPECS-LIBRARIES-LOADED')",StringComparison.Ordinal);
        Assert.True(libraries>0 && marker>libraries);
        Assert.True(script.IndexOf("Licensing45.ps1",StringComparison.Ordinal)<marker);
    }
    [Fact] public void DiscoveryHoldsOnlyTheManifestAndTimelineBehindTheGate()
    {
        var vm=Source("src","LaptopSpecs.App","InspectionViewModel.cs");
        Assert.Contains("journalTail=HoldJournalAsync(journalTail,quiet);",vm);
        Assert.Contains("async Task GatedWorkspaceAsync(){await quiet;await EnsureWorkspaceTimedAsync(cancellation);}",vm);
        Assert.Contains("new MediaWriteGate(evidenceWorkspace is null?",vm);
        Assert.Contains("execution.CollectAsync(name,workspace,cancellation,participant)",vm);
        Assert.Contains("finally { participant(); slots.Release(); }",vm);
        Assert.Contains("\"Collector scripts loaded before discovery media writes\"",vm);
        // Started events keep their own time when the journal writes them later.
        Assert.Contains("state==\"Started\"?DateTimeOffset.UtcNow:null",vm);
    }
    [Fact] public void LicensingDialogExplanationSurvivesTheSanitizer()
    {
        const string text="Captured using the Windows licensing dialog (slmgr /xpr, read-only): \"Windows is in Notification mode\" (Not activated (notification mode)). This dialog shows only the activation state, not the licensing channel, any key or the Settings page.";
        Assert.Equal(text,ComputerProfile.SafeDetail(text));
        Assert.Contains("shows only the activation state, not the licensing channel, any key or the Settings page.",Source("scripts","Collectors","AdvancedDisplay3.ps1"));
        Assert.DoesNotContain("does not show the licensing channel, product key",Source("scripts","Collectors","AdvancedDisplay3.ps1"));
        // Privacy is unchanged: labelled identifiers are still removed.
        Assert.DoesNotContain("ABCDE",ComputerProfile.SafeDetail("product key ABCDE"));
        Assert.DoesNotContain("12345",ComputerProfile.SafeDetail("serial 12345"));
    }
    [Fact] public void LongExplanationsEndAtAWholeSentence()
    {
        var text="Captured using Display adapter properties (Monitor tab): monitor type Generic PnP Monitor (a generic Windows name that does not identify the monitor model). Resolution and whether this is a built-in panel are not shown by this image. Advanced Display was not captured: Advanced Display readiness failed.";
        var shortened=ComputerProfile.SafeDetail(text);
        Assert.True(shortened.Length<=260);
        Assert.EndsWith("are not shown by this image. …",shortened);
        var words=ComputerProfile.SafeDetail(string.Join(' ',Enumerable.Repeat("word",80)));
        Assert.EndsWith("word…",words);
        Assert.True(words.Length<=260);
    }
    [Fact] public async Task WorkspaceCreationReportsItsStages()
    {
        var folder=Path.Combine(Path.GetTempPath(),"LS53",Guid.NewGuid().ToString("N"),"Working","0123456789ab");
        var workspace=await EvidenceWorkspace.CreateAsync(folder,"0123456789ab",DateTimeOffset.UtcNow,true);
        foreach(var part in new[]{"folder ","volume identity ","create and write ","durable flush ","close and identity ","rename "})
            Assert.Contains(part,workspace.CreationDetail);
        Assert.DoesNotContain(Path.GetTempPath(),workspace.CreationDetail);
        Assert.Contains("evidenceWorkspace?.CreationDetail",Source("src","LaptopSpecs.App","InspectionViewModel.cs"));
    }
    [Fact] public void TimelineWriteReportsFolderCreationSeparately()
    {
        var timing=new CaptureJournal.WriteTiming(19,9.723,0.006,2.652,true){FolderSeconds=8.5};
        Assert.Equal("19 events; open 9.723s (folder 8.500s); append 0.006s; durable flush 2.652s",timing.Describe());
        Assert.Equal("3 events; open 0.002s; append 0.001s; durable flush 0.004s",new CaptureJournal.WriteTiming(3,0.002,0.001,0.004,true).Describe());
    }
    [Fact] public void MonitorRefreshRateIsReadFromTheSelectedListItem()
    {
        var display=Source("scripts","Collectors","AdvancedDisplay3.ps1");
        Assert.Contains("[Windows.Automation.SelectionPattern]::Pattern",display);
        Assert.Contains("$selection.Current.GetSelection()",display);
    }
}
