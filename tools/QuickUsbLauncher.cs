// Compile as a Windows subsystem executable with the Windows .NET Framework compiler (C# 5).
// The release-specific constants are supplied by the packaging step.
//
// Alpha 4.7 startup: a small native window appears at once and reports only states the launcher
// actually observes. The launcher pins the manifest and the code that performs verification, then
// requests elevation directly. The elevated application verifies every package file before its
// dashboard opens. The 4.6 chain started an extra unelevated .NET process that hashed the whole
// package once more before UAC appeared.
using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Threading;
using System.Windows.Forms;

internal static class QuickUsbLauncher
{
    internal const int Waiting = 180;

    static void Check(string path, string expected)
    {
        using (var sha = SHA256.Create())
        using (var input = File.OpenRead(path))
        {
            if (BitConverter.ToString(sha.ComputeHash(input)).Replace("-", "") != expected)
                throw new InvalidDataException("The USB copy has changed. Verify the package before starting.");
        }
    }

    // Pins the manifest that lists every package hash, and the code that loads and runs the verifier.
    internal static void Pins(string folder, ref string stage)
    {
        stage = "Manifest pin";
        Check(Path.Combine(folder, "Package Manifest.json"), Release.ManifestHash);
        stage = "Application pin";
        Check(Path.Combine(folder, "LaptopSpecs.exe"), Release.AppHash);
        Check(Path.Combine(folder, "LaptopSpecs.dll"), Release.MainHash);
        Check(Path.Combine(folder, "LaptopSpecs.Core.dll"), Release.CoreHash);
    }

    [STAThread]
    static int Main(string[] args)
    {
        bool verify = args.Length == 1 && args[0] == "--verify-package";
        if (args.Length != 0 && !verify) return 2;
        var timer = Stopwatch.StartNew();
        string stage = "Launcher start";
        string folder = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, Release.Folder);
        if (verify)
        {
            try
            {
                Pins(folder, ref stage);
                stage = "Executable startup";
                var start = new ProcessStartInfo(Path.Combine(folder, "LaptopSpecs.exe"), "--verify-package") {
                    WorkingDirectory = folder, UseShellExecute = false, CreateNoWindow = true };
                using (var process = Process.Start(start))
                {
                    if (process == null) return 1;
                    return process.WaitForExit(120000) ? process.ExitCode : 3;
                }
            }
            catch (Exception) { return 1; }
        }
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        using (var splash = new StartupWindow())
        {
            splash.Shown += delegate { new Thread(delegate() { splash.ExitCode = Run(splash, folder, timer); splash.Finish(); }) { IsBackground = true }.Start(); };
            Application.Run(splash);
            return splash.ExitCode;
        }
    }

    static int Run(StartupWindow splash, string folder, Stopwatch timer)
    {
        string stage = "Launcher start";
        long shown = DateTime.UtcNow.Ticks; // Run starts from the status window's Shown event.
        long launched;
        int self;
        using (var current = Process.GetCurrentProcess()) { launched = current.StartTime.ToUniversalTime().Ticks; self = current.Id; }
        try
        {
            splash.Report("Checking the application files on this drive...");
            Pins(folder, ref stage);
            stage = "Elevation request";
            splash.Report("Waiting for administrator approval...");
            long requested = DateTime.UtcNow.Ticks;
            var start = new ProcessStartInfo(Path.Combine(folder, "LaptopSpecs.exe"),
                "--elevated --launch-trace " + launched + ":" + requested + ":" + shown + ":" + self) { WorkingDirectory = folder, UseShellExecute = true, Verb = "runas" };
            Process process;
            try { process = Process.Start(start); }
            catch (System.ComponentModel.Win32Exception error)
            {
                if (error.NativeErrorCode != 1223) throw;
                splash.Fail("Administrator approval was declined. Nothing was inspected.");
                return 1223;
            }
            if (process == null) throw new IOException("Windows could not start Laptop Specs.");
            stage = "Application startup";
            // The application verifies every package file before its dashboard opens.
            splash.Report("Starting Laptop Specs and verifying the portable package...");
            using (process)
            {
                var wait = Stopwatch.StartNew();
                while (wait.Elapsed.TotalSeconds < Waiting)
                {
                    if (WindowFor(process.Id)) return 0;
                    try { if (process.HasExited) return 0; } catch (Exception) { }
                    Thread.Sleep(100);
                }
            }
            splash.Report("Laptop Specs is still starting. This window will close; the application continues.");
            Thread.Sleep(4000);
            return 0;
        }
        catch (Exception e)
        {
            Record(stage, timer, e);
            splash.Fail("Keep START Laptop Specs 5.4.exe beside the folder " + Release.Folder + " on the USB drive.\n\n" + e.Message);
            return 1;
        }
    }

    static void Record(string stage, Stopwatch timer, Exception e)
    {
        try
        {
            string path = AppDomain.CurrentDomain.BaseDirectory;
            foreach (string part in new [] {"DIAGNOSTICS", "Alpha-5.4", "Logs"}) {
                path = Path.Combine(path, part);
                if ((Directory.CreateDirectory(path).Attributes & FileAttributes.ReparsePoint) != 0) throw new IOException();
            }
            using (var file = new FileStream(Path.Combine(path, "Launcher-" + Guid.NewGuid().ToString("N") + ".txt"), FileMode.CreateNew, FileAccess.Write))
            using (var log = new StreamWriter(file)) {
                log.WriteLine("{0:o} | {1} | {2} failed | {3} ms | {4}", DateTime.UtcNow, Release.Folder, stage, timer.ElapsedMilliseconds, e.GetType().Name);
                log.Flush(); file.Flush(true);
            }
        }
        catch { /* preserve original startup error */ }
    }

    delegate bool EnumProc(IntPtr window, IntPtr data);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc callback, IntPtr data);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll")] static extern int GetWindowTextLength(IntPtr window);

    // Any visible, titled window of the started process: the dashboard, or its own error dialog.
    internal static bool WindowFor(int processId)
    {
        bool found = false;
        EnumWindows(delegate(IntPtr window, IntPtr data) {
            uint owner;
            GetWindowThreadProcessId(window, out owner);
            if (owner == (uint)processId && IsWindowVisible(window) && GetWindowTextLength(window) > 0) { found = true; return false; }
            return true;
        }, IntPtr.Zero);
        return found;
    }
}

internal sealed class StartupWindow : Form
{
    private readonly Label status = new Label();
    private readonly ProgressBar progress = new ProgressBar();
    internal int ExitCode = 1;

    internal StartupWindow()
    {
        Text = "Laptop Specs";
        FormBorderStyle = FormBorderStyle.FixedSingle; MaximizeBox = false; MinimizeBox = true;
        StartPosition = FormStartPosition.CenterScreen; ShowInTaskbar = true;
        ClientSize = new Size(440, 132); BackColor = Color.FromArgb(17, 53, 71); ForeColor = Color.White;
        try { Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath); } catch (Exception) { }
        var title = new Label { Text = "Laptop Specs", Font = new Font("Segoe UI Semibold", 15f), AutoSize = true, Location = new Point(20, 14) };
        var version = new Label { Text = "Alpha 5.4 - " + Release.Folder.Substring(Release.Folder.Length - 8), Font = new Font("Segoe UI", 9f), AutoSize = true,
            ForeColor = Color.FromArgb(100, 252, 218), Location = new Point(22, 46) };
        status.Text = "Starting application..."; status.Font = new Font("Segoe UI", 9.5f); status.Location = new Point(22, 72); status.Size = new Size(400, 34);
        progress.Style = ProgressBarStyle.Marquee; progress.MarqueeAnimationSpeed = 30; progress.Location = new Point(22, 108); progress.Size = new Size(396, 8);
        Controls.Add(title); Controls.Add(version); Controls.Add(status); Controls.Add(progress);
    }

    internal void Report(string text)
    {
        if (IsDisposed) return;
        try { BeginInvoke(new MethodInvoker(delegate { status.Text = text; })); } catch (InvalidOperationException) { }
    }

    internal void Fail(string message)
    {
        try { Invoke(new MethodInvoker(delegate {
            progress.Visible = false;
            MessageBox.Show(this, message, "Laptop Specs", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        })); } catch (InvalidOperationException) { }
    }

    internal void Finish()
    {
        try { BeginInvoke(new MethodInvoker(Close)); } catch (InvalidOperationException) { }
    }
}
