using System.Runtime.InteropServices;
using System.Text;

namespace LaptopSpecs.Core.Infrastructure;

public static class SafePaths
{
    public static string Child(string root, string relative)
    {
        root = Path.GetFullPath(root);
        if (Path.IsPathRooted(relative) || relative.Split(new[] { Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar }).Any(p => p is ".." or "."))
            throw new IOException("Relative path required");
        var path = Path.GetFullPath(Path.Combine(root, relative));
        if (!path.StartsWith(root.TrimEnd(Path.DirectorySeparatorChar,Path.AltDirectorySeparatorChar) + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase))
            throw new IOException("Path escapes workspace");
        for (var current = new DirectoryInfo(Path.GetDirectoryName(path)!); current is not null; current = current.Parent)
            if (current.Exists && (current.Attributes & FileAttributes.ReparsePoint) != 0) throw new IOException("Redirected directory rejected");
        if ((File.Exists(path) || Directory.Exists(path)) && (File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0)
            throw new IOException("Redirected output rejected");
        return path;
    }
}

public sealed class VolumeAnchor
{
    private readonly string root;
    private readonly string identity;
    public string Identity => identity;
    private readonly Func<string,string> resolver;
    public VolumeAnchor(string path,Func<string,string>? probe=null) { root = Path.GetPathRoot(Path.GetFullPath(path))!; resolver=probe??Read; identity = resolver(root); }
    public void Verify() { if (resolver(root) != identity) throw new IOException("Original output volume is unavailable or has changed"); }
    public static string Read(string root)
    {
        var text = new StringBuilder(1024);
        if (!GetVolumeNameForVolumeMountPoint(root, text, text.Capacity)) throw new IOException("Output volume identity unavailable");
        return text.ToString();
    }
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool GetVolumeNameForVolumeMountPoint(string mount, StringBuilder name, int length);
}
