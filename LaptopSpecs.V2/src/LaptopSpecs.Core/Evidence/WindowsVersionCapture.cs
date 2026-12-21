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
        var owner = Convert.ToString(key?.GetValue("RegisteredOwner"));
        var organization = Convert.ToString(key?.GetValue("RegisteredOrganization"));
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
        stages.Add(new("Pixel capture", pixelsClock.Elapsed.TotalSeconds));
        var privacyClock = Stopwatch.StartNew();
        var rows = OwnerBlockRows(handle, expected, image.Height, owner, organization);
        using var kept = rows is int r ? image.Clone(new System.Drawing.Rectangle(0, 0, image.Width, r), image.PixelFormat) : null;
        stages.Add(new(rows is null ? "Registered owner block not shown" : "Registered owner block omitted", privacyClock.Elapsed.TotalSeconds));
        using var stream = new MemoryStream();
        (kept ?? image).Save(stream, ImageFormat.Png);
        var png = stream.ToArray();
        VerifyIdentity(process, handle, executable, created);
        VerifyPage(handle, expected);
        var validateClock = Stopwatch.StartNew();
        var facts = PngVerifier.Verify(png);
        stages.Add(new("PNG decoding and SHA-256", validateClock.Elapsed.TotalSeconds));
        // Leave the utility available for the technician. No unrelated window is closed.
        return new(Guid.NewGuid().ToString("N"), "Windows Version", "GenuineWindowsUtility", true, "Win32 PrintWindow; owned winver",
            DateTimeOffset.UtcNow, png, facts.Hash, $"Owned native winver PID {process.Id}, HWND {handle}, created {created:o}; exact local build {expected} verified before and after pixels" +
            (rows is int kept0 ? $"; registered owner and organization block omitted for privacy (genuine pixels rows 0-{kept0 - 1} kept)" : ""), stages.ToArray());
    }

    private static void VerifyIdentity(Process process, nint window, string executable, DateTime created)
    {
        GetWindowThreadProcessId(window, out var owner);
        if (process.HasExited || owner != process.Id || !InspectionCapture.IsWindowVisible(window) ||
            process.StartTime.ToUniversalTime() != created || !string.Equals(process.MainModule?.FileName, executable, StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("Identity verification: utility ownership changed");
    }

    // Alpha 5.4: HP 15 notebook (5a0000000001): winver showed "This product is licensed ... to:" followed by the registered
    // owner (an e-mail address) and organization. That block is registration data, not Windows version evidence, so the
    // image keeps only the genuine rows above it. Elements are matched by the license sentence or by the exact registry
    // RegisteredOwner/RegisteredOrganization values, using UI Automation bounds relative to the same window.
    public sealed record UiaBox(string Name, double Top, double Height);
    public static int? OwnerBlockRows(double rootTop, double rootHeight, int imageHeight, double versionBottom,
        IEnumerable<UiaBox> elements, string? owner, string? organization)
    {
        static bool Same(string name, string? value) => !string.IsNullOrWhiteSpace(value) && string.Equals(name.Trim(), value.Trim(), StringComparison.OrdinalIgnoreCase);
        var marks = elements.Where(e => e.Height > 0 && e.Height < rootHeight * 0.4 &&
            (System.Text.RegularExpressions.Regex.IsMatch(e.Name, @"(?i)\blicen[cs]ed\b") || Same(e.Name, owner) || Same(e.Name, organization))).ToArray();
        if (marks.Length == 0) return null;
        var top = marks.Min(e => e.Top);
        if (rootHeight <= 0 || top <= versionBottom) throw new InvalidOperationException("Privacy: the registered owner block could not be separated from the Windows version text");
        var rows = (int)Math.Floor((top - rootTop) / rootHeight * imageHeight) - 2;
        if (rows < 100 || rows >= imageHeight) throw new InvalidOperationException("Privacy: the registered owner block could not be separated from the Windows version text");
        return rows;
    }

    private static int? OwnerBlockRows(nint window, string build, int imageHeight, string? owner, string? organization)
    {
        var root = AutomationElement.FromHandle(window);
        var frame = root.Current.BoundingRectangle;
        var pattern = @"(?<!\d)" + System.Text.RegularExpressions.Regex.Escape(build) + @"(?!\d)";
        double versionBottom = double.NaN;
        var boxes = new List<UiaBox>();
        foreach (AutomationElement element in root.FindAll(TreeScope.Descendants, Condition.TrueCondition))
        {
            var current = element.Current;
            if (current.IsOffscreen || string.IsNullOrWhiteSpace(current.Name)) continue;
            var bounds = current.BoundingRectangle;
            if (bounds.IsEmpty) continue;
            boxes.Add(new(current.Name, bounds.Top, bounds.Height));
            if (System.Text.RegularExpressions.Regex.IsMatch(current.Name, pattern)) versionBottom = double.IsNaN(versionBottom) ? bounds.Bottom : Math.Max(versionBottom, bounds.Bottom);
        }
        if (double.IsNaN(versionBottom)) throw new InvalidOperationException("Page verification: the exact local Windows build is not readable in the owned window");
        return OwnerBlockRows(frame.Top, frame.Height, imageHeight, versionBottom, boxes, owner, organization);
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
