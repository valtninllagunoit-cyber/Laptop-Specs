﻿using System;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text.Json;
using System.Xml.Linq;
using LaptopSpecs.Core.Diagnostics;
using LaptopSpecs.Core.Infrastructure;
using Xunit;

namespace LaptopSpecs.UnitTests;

// Alpha 4.7 startup: timeline, launch hand-off, verifier equivalence, launcher pins and publish configuration.
public sealed class StartupTimelineTests
{
    private static readonly DateTimeOffset Now=new(2026,12,17,12,0,0,TimeSpan.Zero);

    [Fact]public void LaunchTraceIsParsedAndRemovedFromArguments()
    {
        var launched=Now.AddSeconds(-5);var requested=Now.AddSeconds(-4);
        var args=new[]{"--elevated","--launch-trace",launched.UtcTicks+":"+requested.UtcTicks};
        var parsed=StartupTimeline.ParseLaunchTrace(args,Now);
        Assert.Equal(launched,parsed.Launcher);Assert.Equal(requested,parsed.Elevation);
        Assert.Equal(["--elevated"],StartupTimeline.WithoutLaunchTrace(args));
        Assert.Equal(["--elevated"],StartupTimeline.WithoutLaunchTrace(["--elevated"]));
    }

    [Theory]
    [InlineData("--launch-trace")]
    [InlineData("--launch-trace","abc:def")]
    [InlineData("--launch-trace","-5:10")]
    [InlineData("--launch-trace","1:2:3")]
    [InlineData("--launch-trace","1:2")]
    public void MalformedOrImplausibleLaunchTraceIsIgnored(params string[] args)
    {
        var parsed=StartupTimeline.ParseLaunchTrace(args,Now);
        Assert.Null(parsed.Launcher);Assert.Null(parsed.Elevation);
    }

    [Fact]public void UacWaitIsSeparatedFromProcessingAndOrderIsChecked()
    {
        var timeline=new StartupTimeline(Now.AddSeconds(-1),Now.AddSeconds(-9),Now.AddSeconds(-8.5),originUtc:Now);
        var stages=timeline.Stages;
        var uac=Assert.Single(stages,s=>s.Name.StartsWith("Elevation request to elevated process"));
        Assert.True(uac.UserWait);Assert.Equal(7.5,uac.Seconds,3);
        Assert.Equal(0.5,Assert.Single(stages,s=>s.Name=="Launcher start to elevation request").Seconds,3);
        Assert.Equal(1,Assert.Single(stages,s=>s.Name.StartsWith("Process creation to Main")).Seconds,3);
        var events=timeline.Events();
        Assert.All(events,e=>Assert.Equal("Startup",e.Category));
        Assert.False(Assert.Single(events,e=>e.Stage.StartsWith("Elevation request")).CriticalPath);
        // Clock reversal or stale values never produce negative or huge stages.
        var reversed=new StartupTimeline(Now.AddSeconds(-30),Now,Now.AddSeconds(-20),originUtc:Now);
        Assert.Equal(["Process creation to Main (runtime initialization)"],reversed.Stages.Select(s=>s.Name));
        Assert.Empty(new StartupTimeline(Now.AddHours(-2),null,null,originUtc:Now).Stages);
    }

    [Fact]public void MeasurementsRecordOnceIncludingFailures()
    {
        var timeline=new StartupTimeline(null);
        var verify=timeline.Begin("Package verification");
        verify.Complete("Failed","integrity");verify.Complete();verify.Dispose();
        using(timeline.Begin("Consent",userWait:true)){}
        var stages=timeline.Stages;
        Assert.Equal(2,stages.Length);
        Assert.Equal("Failed",stages[0].State);Assert.True(stages[0].Seconds>=0);
        Assert.True(stages[1].UserWait);
        Assert.Contains("Package verification Failed",timeline.Summary());
    }

    [Fact]public void StartupTimelineAppearsInPrivateSafeSummaryWithUserWaitsLabelled()
    {
        var root=Path.Combine(Path.GetTempPath(),"LaptopSpecs-Startup-Tests",Guid.NewGuid().ToString("N"));const string id="4747aaaabbbb";
        var timeline=new StartupTimeline(Now.AddSeconds(-1),Now.AddSeconds(-9),Now.AddSeconds(-8.5),originUtc:Now);
        timeline.Begin("Package verification (every file, SHA-256)").Complete("Verified","300 files");
        CaptureJournal.WriteBatchAsync(root,id,[..timeline.Events()]).GetAwaiter().GetResult();
        PerformanceJournal.Export(root,id,"Laptop Specs v2.0.0 Alpha 4.9 Quick Inspection · test","",[],0,null,[],[]);
        var folder=PerformanceJournal.Folder(root,id);
        var md=File.ReadAllText(Path.Combine(folder,"PERFORMANCE-SUMMARY.md"));
        Assert.Contains("## Startup timeline",md);
        Assert.Contains("Elevation request to elevated process (UAC prompt and approval) · Completed · 7.500 s · user wait",md);
        Assert.Contains("Package verification (every file, SHA-256) · Verified",md);
        using var doc=JsonDocument.Parse(File.ReadAllText(Path.Combine(folder,"PERFORMANCE-SUMMARY.json")));
        Assert.Equal(4,doc.RootElement.GetProperty("StartupTimeline").GetArrayLength());
    }
}

public sealed class PackageVerifierStartupTests
{
    private static (string Root,PackageFile[] Files) Fixture(int extra=40)
    {
        var root=Path.Combine(Path.GetTempPath(),"LaptopSpecs-Verifier-Tests",Guid.NewGuid().ToString("N"));
        var names=PackageVerifier.Required.Concat(Enumerable.Range(0,extra).Select(i=>$"runtimes/extra-{i:000}.dll")).ToArray();
        foreach(var name in names){var path=SafePaths.Child(root,name);Directory.CreateDirectory(Path.GetDirectoryName(path)!);File.WriteAllBytes(path,RandomNumberGenerator.GetBytes(4096+name.Length));}
        var files=names.Select(n=>{var bytes=File.ReadAllBytes(SafePaths.Child(root,n));return new PackageFile(n,bytes.Length,Convert.ToHexString(SHA256.HashData(bytes)));}).ToArray();
        File.WriteAllText(Path.Combine(root,"Package Manifest.json"),JsonSerializer.Serialize(files));
        return (root,files);
    }

    [Theory][InlineData(1)][InlineData(4)][InlineData(64)]
    public void ParallelVerificationMatchesSequentialAndChecksEveryFile(int parallelism)
    {
        var (root,files)=Fixture();
        Assert.Equal(files.Length,PackageVerifier.Verify(root,parallelism));
        // Same-length tampering of the last listed file is detected regardless of concurrency.
        var last=SafePaths.Child(root,files[^1].File);var bytes=File.ReadAllBytes(last);bytes[0]^=0xFF;File.WriteAllBytes(last,bytes);
        var error=Assert.Throws<InvalidDataException>(()=>PackageVerifier.Verify(root,parallelism));
        Assert.Contains(files[^1].File,error.Message);
    }

    [Fact]public void MissingListedFileAndRequiredEntryFailClearly()
    {
        var (root,files)=Fixture(4);
        File.Delete(SafePaths.Child(root,files[^1].File));
        Assert.Throws<InvalidDataException>(()=>PackageVerifier.Verify(root));
        File.WriteAllText(Path.Combine(root,"Package Manifest.json"),JsonSerializer.Serialize(files.Where(f=>f.File!="LaptopSpecs.Core.dll")));
        Assert.Contains("LaptopSpecs.Core.dll",Assert.Throws<InvalidDataException>(()=>PackageVerifier.Verify(root)).Message);
    }

    [Fact]public void HashComparisonIsExactUppercaseHex()
    {
        var (root,files)=Fixture(1);
        File.WriteAllText(Path.Combine(root,"Package Manifest.json"),JsonSerializer.Serialize(files.Select(f=>f with {SHA256=f.SHA256.ToLowerInvariant()})));
        Assert.Throws<InvalidDataException>(()=>PackageVerifier.Verify(root));
    }

    [Fact]public void ElevationCarriesOnlyTimingHints()
    {
        var root=Path.GetTempPath();var launched=DateTimeOffset.UtcNow.AddSeconds(-1);var requested=DateTimeOffset.UtcNow;
        var start=PortableStartup.Elevation(Path.Combine(root,"LaptopSpecs.exe"),root,launched,requested);
        Assert.Equal(["--elevated","--launch-trace",launched.UtcTicks+":"+requested.UtcTicks],start.ArgumentList.ToArray());
        Assert.Equal("runas",start.Verb);
        var parsed=StartupTimeline.ParseLaunchTrace([..start.ArgumentList],DateTimeOffset.UtcNow);
        Assert.Equal(launched.UtcTicks,parsed.Launcher!.Value.UtcTicks);
    }
}

public sealed class LauncherAndPublishConfigurationTests
{
    private static string Repo([System.Runtime.CompilerServices.CallerFilePath]string file="")=>Path.GetFullPath(Path.Combine(Path.GetDirectoryName(file)!,"..","..",".."));

    [Fact]public void LauncherPinsVerifierCodeAndElevatesDirectlyWithoutDriveLetters()
    {
        var source=File.ReadAllText(Path.Combine(Repo(),"tools","QuickUsbLauncher.cs"));
        foreach(var pin in new[]{"Release.ManifestHash","Release.AppHash","Release.MainHash","Release.CoreHash"})Assert.Contains(pin,source);
        Assert.Contains("Verb = \"runas\"",source);Assert.Contains("--elevated --launch-trace",source);
        Assert.Contains("NativeErrorCode != 1223",source);
        Assert.Contains("AppDomain.CurrentDomain.BaseDirectory",source);
        Assert.DoesNotMatch(@"[""'][A-Za-z]:\\",source);
        // Status lines never claim the package was verified by the launcher.
        Assert.DoesNotContain("verified",source.Split('\n').Where(l=>l.Contains("Report(")).Aggregate("",(a,b)=>a+b),StringComparison.OrdinalIgnoreCase);
        var build=File.ReadAllText(Path.Combine(Repo(),"tools","Build-QuickUsbLauncher.ps1"));
        Assert.Contains("LaptopSpecs.Core.dll",build);Assert.Contains("MainHash",build);Assert.Contains("CoreHash",build);
        Assert.Contains("START Laptop Specs 5.4.exe",build);
    }

    [Fact]public void PublishConfigurationKeepsEnglishResourcesAndMultiFileLayout()
    {
        var props=XDocument.Load(Path.Combine(Repo(),"LaptopSpecs.V2","Directory.Build.props"));
        Assert.Equal("en",props.Descendants("SatelliteResourceLanguages").Single().Value);
        var release=File.ReadAllText(Path.Combine(Repo(),"LaptopSpecs.V2","Build-Release.ps1"));
        Assert.Contains("PublishSingleFile=false",release);Assert.Contains("PublishTrimmed=false",release);
        Assert.DoesNotContain("PublishAot",release);
    }

    [Fact]public void ProgramElevatesBeforeVerifyingAndVerifiesBeforeWpf()
    {
        var program=File.ReadAllText(Path.Combine(Repo(),"LaptopSpecs.V2","src","LaptopSpecs.App","Program.cs"));
        int elevate=program.IndexOf("PortableStartup.Elevation(",StringComparison.Ordinal),mutex=program.IndexOf("new Mutex(",StringComparison.Ordinal),
            verify=program.IndexOf("PackageVerifier.Verify(AppContext.BaseDirectory)",program.IndexOf("Package verification (every file",StringComparison.Ordinal),StringComparison.Ordinal),
            dashboard=program.IndexOf("Dashboard.Run(",StringComparison.Ordinal),
            wpf=program.IndexOf("new System.Windows.Application()",StringComparison.Ordinal);
        Assert.True(elevate>0 && elevate<mutex && mutex<verify && verify<dashboard && dashboard<wpf,"Startup order must be elevate → single instance → full verification → WPF");
        // Alpha 4.8: WPF lives only in the never-inlined Dashboard, so the JIT cannot load it while compiling Main.
        Assert.True(program.IndexOf("class Dashboard",StringComparison.Ordinal)<wpf);
    }
}
