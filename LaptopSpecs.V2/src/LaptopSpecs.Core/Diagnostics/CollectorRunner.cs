using System.Diagnostics;
using System.Text;
using System.Text.Json;

namespace LaptopSpecs.Core.Diagnostics;

public sealed record CollectorResult(int SchemaVersion, string Nonce, string Collector, string Status,
    DateTimeOffset StartedUtc, DateTimeOffset CompletedUtc, double DurationSeconds, bool TimedOut,
    JsonElement Observations, string[] Warnings, string[] Errors, JsonElement Provenance)
{
    [System.Text.Json.Serialization.JsonIgnore] public double? HostOverheadSeconds {get;init;}
    // D3 (Alpha 4.8): process creation to the script's first line, measured against the request time.
    [System.Text.Json.Serialization.JsonIgnore] public double? HostStartSeconds {get;init;}
}

public static class CollectorContract
{
    public static readonly JsonSerializerOptions Json = new() { PropertyNameCaseInsensitive = true, WriteIndented = true };
    public static CollectorResult Parse(string json, string name, string nonce)
    {
        if (Encoding.UTF8.GetByteCount(json) > 16 * 1024 * 1024) throw new InvalidDataException("Collector result exceeds limit");
        var result = JsonSerializer.Deserialize<CollectorResult>(json, Json) ?? throw new InvalidDataException("Empty result");
        if (result.SchemaVersion != 1 || result.Collector != name || result.Nonce != nonce ||
            result.Status is not ("Complete" or "Partial" or "Unavailable") || result.DurationSeconds < 0 ||
            !double.IsFinite(result.DurationSeconds) || result.CompletedUtc < result.StartedUtc ||
            result.Warnings is null || result.Errors is null)
            throw new InvalidDataException("Collector contract or request identity mismatch");
        return result;
    }
}

public sealed class CollectorRunner(string deploymentRoot, string workspace)
{
    public static int Concurrency(int processors)=>processors>=4?3:2;
    public static bool HostWarmUpEnabled {get;set;}=true;
    private static int warmed;
    // Alpha 4.8: starts Windows PowerShell once, with no script, no profile and no access to the inspection media, so
    // its runtime files are in the Windows file cache before the first collectors start. Collects nothing; bounded.
    public static async Task<double?> WarmUpHostAsync(TimeSpan limit)
    {
        if(!HostWarmUpEnabled || Interlocked.Exchange(ref warmed,1)==1)return null;
        var clock=Stopwatch.StartNew();
        var start=new ProcessStartInfo(Path.Combine(Environment.SystemDirectory,"WindowsPowerShell","v1.0","powershell.exe"))
            {UseShellExecute=false,CreateNoWindow=true,WorkingDirectory=Environment.SystemDirectory};
        foreach(var argument in new[]{"-NoLogo","-NoProfile","-NonInteractive","-Command","exit 0"})start.ArgumentList.Add(argument);
        using var process=new Process{StartInfo=start};
        try{if(!process.Start())return null;}catch(Exception e)when(e is System.ComponentModel.Win32Exception or InvalidOperationException){return null;}
        using var deadline=new CancellationTokenSource(limit);
        try{await process.WaitForExitAsync(deadline.Token).ConfigureAwait(false);}
        catch(OperationCanceledException){try{process.Kill(entireProcessTree:true);}catch(InvalidOperationException){}return null;}
        return clock.Elapsed.TotalSeconds;
    }
    public static IEnumerable<string> Scheduled()=>Supported.OrderBy(n=>n switch {"Storage"=>0,"Graphics"=>1,"Identity"=>2,_=>3});
    public static readonly string[] Supported = ["Identity", "Cpu", "Memory", "Storage", "Windows", "Graphics", "Management", "Battery", "Hardware"];
    public Task<CollectorResult> RunAsync(string name, TimeSpan timeout, CancellationToken cancellation)=>RunAsync(name,timeout,cancellation,null);
    // Alpha 5.3: librariesLoaded runs once when the host reports that it has read its scripts from the media.
    public async Task<CollectorResult> RunAsync(string name, TimeSpan timeout, CancellationToken cancellation, Action? librariesLoaded)
    {
        if (!Supported.Contains(name)) throw new ArgumentException("Unsupported collector", nameof(name));
        var nonce = Guid.NewGuid().ToString("N");
        var started = DateTimeOffset.UtcNow;
        var clock = Stopwatch.StartNew();
        var folder = Infrastructure.SafePaths.Child(workspace, nonce);
        Directory.CreateDirectory(folder);
        var resultPath = Path.Combine(folder, "result.json");
        var script = Path.Combine(deploymentRoot, "scripts", "Collectors", "Invoke-Collector.ps1");
        var start = new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, "WindowsPowerShell", "v1.0", "powershell.exe"))
        {
            UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true, RedirectStandardError = true,
            StandardOutputEncoding = Encoding.UTF8, StandardErrorEncoding = Encoding.UTF8, WorkingDirectory = folder
        };
        foreach (var argument in new[] { "-NoLogo", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", script,
            "-Name", name, "-Output", resultPath, "-Nonce", nonce, "-DeploymentRoot", deploymentRoot }) start.ArgumentList.Add(argument);
        using var process = new Process { StartInfo = start };
        if (!process.Start()) throw new IOException("Collector process could not start");
        // Drain both channels even after the capture limit. Neither is the JSON transport.
        var stdout = DrainAsync(process.StandardOutput, librariesLoaded);
        var stderr = DrainAsync(process.StandardError);
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellation);
        deadline.CancelAfter(timeout);
        try
        {
            await process.WaitForExitAsync(deadline.Token).ConfigureAwait(false);
            await Task.WhenAll(stdout, stderr).ConfigureAwait(false);
            if (process.ExitCode != 0 || !File.Exists(resultPath)) throw new InvalidDataException("Collector exited without its result contract");
            if (new FileInfo(resultPath).Length > 16 * 1024 * 1024) throw new InvalidDataException("Oversized result");
            var result=CollectorContract.Parse(await File.ReadAllTextAsync(resultPath, cancellation).ConfigureAwait(false), name, nonce);
            return result with {HostOverheadSeconds=Math.Max(0,clock.Elapsed.TotalSeconds-result.DurationSeconds),
                HostStartSeconds=Math.Clamp((result.StartedUtc-started).TotalSeconds,0,clock.Elapsed.TotalSeconds)};
        }
        catch (OperationCanceledException)
        {
            if (!process.HasExited) process.Kill(entireProcessTree: true);
            await process.WaitForExitAsync(CancellationToken.None);
            await Task.WhenAll(stdout, stderr);
            if (cancellation.IsCancellationRequested) throw;
            foreach (var path in Directory.EnumerateFiles(folder, "result.json.partial.*")
                         .Where(p => long.TryParse(Path.GetExtension(p).TrimStart('.'),out _))
                         .OrderByDescending(p=>long.Parse(Path.GetExtension(p).TrimStart('.'))))
            {
                try
                {
                    if (new FileInfo(path).Length > 16 * 1024 * 1024) continue;
                    var partial = CollectorContract.Parse(await File.ReadAllTextAsync(path,cancellation),name,nonce);
                    return partial with { Status="Partial", TimedOut=true, DurationSeconds=clock.Elapsed.TotalSeconds,
                        Warnings=["Worker deadline exceeded. Recovered partial observations."] };
                }
                catch(Exception e) when(e is JsonException or InvalidDataException or IOException) { }
            }
            return Failure("Worker deadline exceeded", true);
        }
        catch (Exception error) when (error is InvalidDataException or JsonException or IOException)
        {
            return Failure("Worker communication or result validation failed", false);
        }

        CollectorResult Failure(string error, bool timedOut) => new(1, nonce, name, "Unavailable", started, DateTimeOffset.UtcNow,
            clock.Elapsed.TotalSeconds, timedOut, JsonSerializer.SerializeToElement<object?>(null), [], [error],
            JsonSerializer.SerializeToElement(new { Engine = "C# process supervisor", ExitCode = process.HasExited ? process.ExitCode : (int?)null }));
    }

    public const string LibrariesLoadedMarker="LAPTOPSPECS-LIBRARIES-LOADED";
    // Output is discarded. Only the first 4,096 characters are searched for the exact marker line.
    private static async Task DrainAsync(StreamReader reader, Action? marker = null)
    {
        var buffer = new char[4096];
        var head = marker is null ? null : new StringBuilder();
        int read;
        while ((read = await reader.ReadAsync(buffer)) != 0)
        {
            if (head is null) continue;
            head.Append(buffer, 0, Math.Min(read, 4096 - head.Length));
            if (ContainsMarkerLine(head.ToString())) { head = null; marker!(); }
            else if (head.Length >= 4096) head = null;
        }
    }
    public static bool ContainsMarkerLine(string text)=>
        text.Replace("\r","").Split('\n').SkipLast(1).Any(line=>line==LibrariesLoadedMarker);
}
