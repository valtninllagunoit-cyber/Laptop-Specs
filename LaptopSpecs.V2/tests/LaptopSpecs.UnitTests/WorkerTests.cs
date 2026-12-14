using System.IO;
using LaptopSpecs.Core.Diagnostics;
using Xunit;

namespace LaptopSpecs.UnitTests;

public sealed class WorkerTests
{
    private static (string Root, string Work) Fixture(string body)
    {
        var root = Path.Combine(Path.GetTempPath(), "LaptopSpecs-V2-Workers", Guid.NewGuid().ToString("N"));
        var scripts = Path.Combine(root, "scripts", "Collectors"); Directory.CreateDirectory(scripts);
        File.WriteAllText(Path.Combine(scripts, "Invoke-Collector.ps1"), "param($Name,$Output,$Nonce,$DeploymentRoot)\n" + body);
        return (root, Path.Combine(root, "Working"));
    }

    private const string Valid = "[Console]::WriteLine('arbitrary stdout is not JSON'); [Console]::Error.WriteLine('private error fixture'); $now=[datetime]::UtcNow.ToString('o'); $r=@{SchemaVersion=1;Nonce=$Nonce;Collector=$Name;Status='Partial';StartedUtc=$now;CompletedUtc=$now;DurationSeconds=0;TimedOut=$false;Observations=@{Model='SYNTHETIC ONLY'};Warnings=@('fixture');Errors=@();Provenance=@{Engine='Unit fixture'}};[IO.File]::WriteAllText($Output,($r|ConvertTo-Json -Depth 5))";

    [Fact] public async Task StdoutAndStderrCannotCorruptTheResultChannel()
    {
        var fixture = Fixture(Valid); var runner = new CollectorRunner(fixture.Root, fixture.Work);
        var result = await runner.RunAsync("Cpu", TimeSpan.FromSeconds(15), default);
        Assert.Equal("Partial", result.Status); Assert.Equal("SYNTHETIC ONLY", result.Observations.GetProperty("Model").GetString());
    }
    [Fact]public async Task CollectorRunsInItsRequestFolderRatherThanApplicationRuntime()
    {
        var fixture=Fixture(Valid.Replace("Model='SYNTHETIC ONLY'","Model='SYNTHETIC ONLY';WorkingDirectory=[Environment]::CurrentDirectory"));
        var result=await new CollectorRunner(fixture.Root,fixture.Work).RunAsync("Cpu",TimeSpan.FromSeconds(15),default);
        Assert.Equal(Path.Combine(fixture.Work,result.Nonce),result.Observations.GetProperty("WorkingDirectory").GetString());
    }
    [Fact] public async Task DeadlineTerminatesAnOwnedWorker()
    {
        var fixture = Fixture("Start-Sleep -Seconds 60"); var runner = new CollectorRunner(fixture.Root, fixture.Work);
        var result = await runner.RunAsync("Cpu", TimeSpan.FromSeconds(1), default);
        Assert.True(result.TimedOut); Assert.Equal("Unavailable", result.Status);
    }
    [Fact] public async Task BadExitDoesNotPreventAPeerFromCompleting()
    {
        var fixture = Fixture("if($Name -eq 'Cpu'){exit 7};" + Valid); var runner = new CollectorRunner(fixture.Root, fixture.Work);
        var results = await Task.WhenAll(runner.RunAsync("Cpu", TimeSpan.FromSeconds(15), default), runner.RunAsync("Memory", TimeSpan.FromSeconds(15), default));
        Assert.Equal("Unavailable", results[0].Status); Assert.Equal("Partial", results[1].Status);
    }
    [Fact] public async Task MalformedJsonIsUnavailable()
    {
        var fixture = Fixture("[IO.File]::WriteAllText($Output,'broken-json')");
        var result = await new CollectorRunner(fixture.Root, fixture.Work).RunAsync("Cpu", TimeSpan.FromSeconds(15), default);
        Assert.Equal("Unavailable", result.Status); Assert.Contains("validation", result.Errors[0]);
    }
    [Fact] public async Task ExplicitCancellationDoesNotBecomeASuccess()
    {
        var fixture = Fixture("Start-Sleep -Seconds 60"); using var cancel = new CancellationTokenSource(TimeSpan.FromMilliseconds(300));
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => new CollectorRunner(fixture.Root, fixture.Work).RunAsync("Cpu", TimeSpan.FromSeconds(15), cancel.Token));
    }
}
