using System.Diagnostics;
using System.Text;
using System.Text.Json;

namespace LaptopSpecs.Core.Diagnostics;

public sealed record CollectorResult(int SchemaVersion, string Nonce, string Collector, string Status,
    DateTimeOffset StartedUtc, DateTimeOffset CompletedUtc, double DurationSeconds, bool TimedOut,
    JsonElement Observations, string[] Warnings, string[] Errors, JsonElement Provenance);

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
    public static readonly string[] Supported = ["Identity", "Cpu", "Memory", "Storage", "Windows", "Graphics", "Management", "Battery", "Hardware"];
    public async Task<CollectorResult> RunAsync(string name, TimeSpan timeout, CancellationToken cancellation)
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
        var stdout = DrainAsync(process.StandardOutput);
        var stderr = DrainAsync(process.StandardError);
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellation);
        deadline.CancelAfter(timeout);
        try
        {
            await process.WaitForExitAsync(deadline.Token).ConfigureAwait(false);
            await Task.WhenAll(stdout, stderr).ConfigureAwait(false);
            if (process.ExitCode != 0 || !File.Exists(resultPath)) throw new InvalidDataException("Collector exited without its result contract");
            if (new FileInfo(resultPath).Length > 16 * 1024 * 1024) throw new InvalidDataException("Oversized result");
            return CollectorContract.Parse(await File.ReadAllTextAsync(resultPath, cancellation).ConfigureAwait(false), name, nonce);
        }
        catch (OperationCanceledException)
        {
            if (!process.HasExited) process.Kill(entireProcessTree: true);
            await process.WaitForExitAsync(CancellationToken.None);
            await Task.WhenAll(stdout, stderr);
            if (cancellation.IsCancellationRequested) throw;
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

    private static async Task DrainAsync(StreamReader reader)
    {
        var buffer = new char[4096];
        while (await reader.ReadAsync(buffer) != 0) { /* Discard arbitrary/private stdout and stderr. */ }
    }
}
