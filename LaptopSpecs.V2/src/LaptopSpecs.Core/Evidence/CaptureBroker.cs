using System.Diagnostics;
using System.IO.Pipes;
using System.Text.Json;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace LaptopSpecs.Core.Evidence;

public sealed record CaptureReply(string Nonce, EvidenceRecord? Evidence, string? Error);

public static class CaptureBroker
{
    public static async Task<EvidenceRecord> CaptureAsync(string executable, CancellationToken cancellation)
    {
        var nonce = Guid.NewGuid().ToString("N");
        var pipeName = "LaptopSpecsV2-" + Guid.NewGuid().ToString("N");
        using var pipe = new NamedPipeServerStream(pipeName, PipeDirection.InOut, 1, PipeTransmissionMode.Byte,
            PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
        var start = new ProcessStartInfo(executable) { UseShellExecute = false, CreateNoWindow = true };
        foreach (var value in new[] { "--capture-worker", pipeName, nonce }) start.ArgumentList.Add(value);
        using var process = Process.Start(start) ?? throw new IOException("Capture worker startup failed");
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellation);
        deadline.CancelAfter(TimeSpan.FromSeconds(35));
        try
        {
            await pipe.WaitForConnectionAsync(deadline.Token).ConfigureAwait(false);
            if (!GetNamedPipeClientProcessId(pipe.SafePipeHandle, out var client) || client != process.Id)
                throw new InvalidDataException("Capture worker peer identity mismatch");
            var length = new byte[4];
            await pipe.ReadExactlyAsync(length, deadline.Token).ConfigureAwait(false);
            var count = BitConverter.ToInt32(length);
            if (count <= 0 || count > 96 * 1024 * 1024) throw new InvalidDataException("Invalid capture frame length");
            var payload = new byte[count];
            await pipe.ReadExactlyAsync(payload, deadline.Token).ConfigureAwait(false);
            var reply = JsonSerializer.Deserialize<CaptureReply>(payload) ?? throw new InvalidDataException("Empty capture frame");
            if (reply.Nonce != nonce) throw new InvalidDataException("Capture request identity mismatch");
            if (reply.Evidence is null) throw new InvalidOperationException(reply.Error ?? "Capture failed");
            var facts = PngVerifier.Verify(reply.Evidence.Png);
            if (facts.Hash != reply.Evidence.SHA256 || reply.Evidence.Kind != "GenuineWindowsUtility")
                throw new InvalidDataException("Capture worker image/hash mismatch");
            await process.WaitForExitAsync(deadline.Token).ConfigureAwait(false);
            if (process.ExitCode != 0) throw new IOException("Capture worker failed after transfer");
            return reply.Evidence;
        }
        catch (OperationCanceledException) when (!cancellation.IsCancellationRequested)
        { throw new TimeoutException("Capture worker deadline exceeded; utility/page verification did not complete"); }
        finally
        {
            if (!process.HasExited) { process.Kill(entireProcessTree: true); await process.WaitForExitAsync(); }
        }
    }

    public static async Task<int> RunWorkerAsync(string pipeName, string nonce)
    {
        if (!System.Text.RegularExpressions.Regex.IsMatch(pipeName, "^LaptopSpecsV2-[a-f0-9]{32}$") ||
            !System.Text.RegularExpressions.Regex.IsMatch(nonce, "^[a-f0-9]{32}$")) return 2;
        using var pipe = new NamedPipeClientStream(".", pipeName, PipeDirection.InOut, PipeOptions.Asynchronous);
        using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(30));
        await pipe.ConnectAsync(deadline.Token);
        CaptureReply reply;
        try { reply = new(nonce, await new WindowsVersionCapture().CaptureAsync(deadline.Token), null); }
        catch (Exception error)
        {
            var specific = error.Message.StartsWith("Identity verification:") || error.Message.StartsWith("Page verification:") || error.Message.StartsWith("Discovery:");
            reply = new(nonce, null, specific ? error.Message : error is TimeoutException ? "Window discovery deadline exceeded" : "Pixel capture or image validation failed: " + error.GetType().Name);
        }
        var payload = JsonSerializer.SerializeToUtf8Bytes(reply);
        await pipe.WriteAsync(BitConverter.GetBytes(payload.Length), deadline.Token);
        await pipe.WriteAsync(payload, deadline.Token);
        await pipe.FlushAsync(deadline.Token);
        return 0;
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GetNamedPipeClientProcessId(SafePipeHandle pipe, out uint process);
}
