using System.ComponentModel;
using System.IO;
using System.Text.Json;
using LaptopSpecs.Core.Diagnostics;
using LaptopSpecs.Core.Infrastructure;
using Xunit;

namespace LaptopSpecs.UnitTests;

public sealed class DeploymentReadinessTests
{
    [Theory][InlineData("E:\\LAPTOP SPEC ALPHA\\")][InlineData("R:\\Different folder with spaces\\")]
    public void DirectExecutableElevationIsPortableAndDoesNotRequireBat(string root)
    {
        var exe=Path.Combine(root,"LaptopSpecs.exe");var start=PortableStartup.Elevation(exe,root);
        Assert.Equal(Path.GetFullPath(exe),start.FileName);Assert.Equal(Path.GetFullPath(root),start.WorkingDirectory);
        Assert.True(start.UseShellExecute);Assert.Equal("runas",start.Verb);Assert.Equal(["--elevated"],start.ArgumentList.ToArray());
        Assert.DoesNotContain(".bat",start.FileName,StringComparison.OrdinalIgnoreCase);
    }
    [Fact]public void UacCancellationIsDistinguishedFromStartupFailure()
    {
        Assert.True(PortableStartup.UacCancelled(new Win32Exception(1223)));
        Assert.False(PortableStartup.UacCancelled(new Win32Exception(5)));
        Assert.False(PortableStartup.UacCancelled(new Win32Exception(2)));
    }
    [Fact]public async Task DurableDiagnosticsPreserveConcurrentAttemptsAndRedactIdentifiers()
    {
        var root=Path.Combine(Path.GetTempPath(),"LaptopSpecs-Trace-Fixtures",Guid.NewGuid().ToString("N"));
        var tasks=Enumerable.Range(0,12).Select(i=>CaptureJournal.WriteAsync(root,"abcdef123456",new("attempt-"+i,"GPU","opaque-device","Automatic","Window identification","Failed",i,"Fixture owner@example.test C:\\Users\\private\\secret.txt 12345678-1234-1234-1234-123456789012")));
        await Task.WhenAll(tasks);
        var file=Path.Combine(root,"Logs","abcdef123456-operations.jsonl");var lines=File.ReadAllLines(file);Assert.Equal(12,lines.Length);
        foreach(var line in lines){using var json=JsonDocument.Parse(line);Assert.Equal("abcdef123456",json.RootElement.GetProperty("InspectionId").GetString());Assert.DoesNotContain("owner@example.test",line);Assert.DoesNotContain("secret.txt",line);Assert.DoesNotContain("12345678-1234",line);}
        await CaptureJournal.WriteAsync(root,"abcdef123456",new("assisted","GPU","opaque-device","Technician-assisted","Attempt","Cancelled",4));
        Assert.Equal(13,File.ReadAllLines(file).Length);Assert.Contains("Technician-assisted",File.ReadAllText(file));
    }
    [Fact]public async Task DiagnosticMessagesAreBoundedAndCannotEscapeLogDirectory()
    {
        Assert.True(CaptureJournal.Sanitize(new string('a',5000)).Length<=768);
        Assert.DoesNotContain('\n',CaptureJournal.Sanitize("first\nsecond"));
        await Assert.ThrowsAsync<ArgumentException>(()=>CaptureJournal.WriteAsync(Path.GetTempPath(),"../escape",new("fixture","CPU","fixture","Automatic","Attempt","Started",0)));
    }
}
