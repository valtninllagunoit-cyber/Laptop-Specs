using System.Security.Cryptography;
using LaptopSpecs.Core.Infrastructure;

namespace LaptopSpecs.Core.Evidence;

public sealed record UntrackedPng(string File, long Length, string SHA256);
public static class UntrackedEvidence
{
    public static UntrackedPng[] Inventory(string? workspace)
    {
        if (workspace is null || !Directory.Exists(workspace)) return [];
        var owned = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        if(File.Exists(Path.Combine(workspace,"Evidence Workspace.json")))
        {
            var recovered=EvidenceWorkspace.Read(workspace);
            if(recovered.Issues.Any(i=>!i.StartsWith("Uncommitted artifact:")))throw new InvalidDataException("Staged evidence needs recovery attention before saving");
            foreach(var image in recovered.Manifest.Images)owned.Add(image.File);
        }
        return Directory.EnumerateFiles(workspace, "*.png", SearchOption.AllDirectories).Select(path =>
        {
            var relative = Path.GetRelativePath(workspace, path).Replace('\\', '/');
            var safe = SafePaths.Child(workspace, relative);
            using var input = File.OpenRead(safe);
            return new UntrackedPng(relative, input.Length, Convert.ToHexString(SHA256.HashData(input)));
        }).Where(p=>!owned.Contains(p.File)).OrderBy(p => p.File, StringComparer.Ordinal).ToArray();
    }
    public static void VerifyExclusions(string? workspace, UntrackedPng[] reviewed)
    {
        if (!Inventory(workspace).SequenceEqual(reviewed.OrderBy(p => p.File, StringComparer.Ordinal)))
            throw new InvalidDataException("Untracked PNGs changed or need review. Review staging files and explicitly exclude them before saving.");
    }
}
