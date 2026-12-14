using System.Diagnostics;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Windows.Automation;
using Microsoft.Win32;

namespace LaptopSpecs.Core.Evidence;

public sealed class WindowsVersionCapture
{
    private static readonly SemaphoreSlim Gate = new(1);
    public async Task<EvidenceRecord> CaptureAsync(CancellationToken cancellation)
    {
        await Gate.WaitAsync(cancellation);
        try
        {
            // UI Automation and native printing stay outside the WPF dispatcher.
            return await Task.Run(() => Capture(cancellation), cancellation);
        }
        finally { Gate.Release(); }
    }

    private static EvidenceRecord Capture(CancellationToken cancellation)
    {
        var stages = new List<StageResult>();
        var clock = Stopwatch.StartNew();
        using var key = Registry.LocalMachine.OpenSubKey(@"SOFTWARE\Microsoft\Windows NT\CurrentVersion");
        var build = Convert.ToString(key?.GetValue("CurrentBuildNumber"));
        var revision = Convert.ToString(key?.GetValue("UBR"));
        if (string.IsNullOrWhiteSpace(build) || string.IsNullOrWhiteSpace(revision)) throw new InvalidOperationException("Consistent local Windows build is unavailable");
        var expected = build + "." + revision;
        var executable = Path.Combine(Environment.SystemDirectory, "winver.exe");
        using var process = Process.Start(new ProcessStartInfo(executable) { UseShellExecute = false }) ?? throw new IOException("winver launch failed");
        var created = process.StartTime.ToUniversalTime();
        stages.Add(new("Process startup", clock.Elapsed.TotalSeconds));
        nint handle = 0;
        var deadline = Stopwatch.StartNew();
        while (handle == 0 && deadline.Elapsed < TimeSpan.FromSeconds(12))
        {
            cancellation.ThrowIfCancellationRequested();
            if (process.HasExited) throw new InvalidOperationException("Owned winver process exited before capture");
            process.Refresh();
            handle = process.MainWindowHandle;
            if (handle == 0) Thread.Sleep(100);
        }
        if (handle == 0) throw new TimeoutException("Discovery: no owned About Windows window");
        stages.Add(new("Window discovery", deadline.Elapsed.TotalSeconds));
        VerifyIdentity(process, handle, executable, created);
        var proofClock = Stopwatch.StartNew();
        VerifyPage(handle, expected);
        stages.Add(new("Identity and page verification", proofClock.Elapsed.TotalSeconds));
        cancellation.ThrowIfCancellationRequested();
        var pixelsClock = Stopwatch.StartNew();
        using var image = InspectionCapture.Window(handle);
        using var stream = new MemoryStream();
        image.Save(stream, ImageFormat.Png);
        var png = stream.ToArray();
        stages.Add(new("Pixel capture", pixelsClock.Elapsed.TotalSeconds));
        VerifyIdentity(process, handle, executable, created);
        VerifyPage(handle, expected);
        var validateClock = Stopwatch.StartNew();
        var facts = PngVerifier.Verify(png);
        stages.Add(new("PNG decoding and SHA-256", validateClock.Elapsed.TotalSeconds));
        // Leave the utility available for the technician. No unrelated window is closed.
        return new(Guid.NewGuid().ToString("N"), "Windows Version", "GenuineWindowsUtility", true, "Win32 PrintWindow; owned winver",
            DateTimeOffset.UtcNow, png, facts.Hash, $"Owned native winver PID {process.Id}, HWND {handle}, created {created:o}; exact local build {expected} verified before and after pixels", stages.ToArray());
    }

    private static void VerifyIdentity(Process process, nint window, string executable, DateTime created)
    {
        GetWindowThreadProcessId(window, out var owner);
        if (process.HasExited || owner != process.Id || !InspectionCapture.IsWindowVisible(window) ||
            process.StartTime.ToUniversalTime() != created || !string.Equals(process.MainModule?.FileName, executable, StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("Identity verification: utility ownership changed");
    }

    private static void VerifyPage(nint window, string build)
    {
        var root = AutomationElement.FromHandle(window);
        var text = root.FindAll(TreeScope.Descendants, new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Text));
        var pattern = @"(?<!\d)" + System.Text.RegularExpressions.Regex.Escape(build) + @"(?!\d)";
        foreach (AutomationElement element in text)
            if (!element.Current.IsOffscreen && System.Text.RegularExpressions.Regex.IsMatch(element.Current.Name, pattern)) return;
        throw new InvalidOperationException("Page verification: the exact local Windows build is not readable in the owned window");
    }

    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(nint window, out uint process);
}
