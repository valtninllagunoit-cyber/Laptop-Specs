using System.Security.Cryptography;
using LaptopSpecs.Core.Infrastructure;

namespace LaptopSpecs.Core.Evidence;

public sealed record UntrackedPng(string File, long Length, string SHA256);
public static class UntrackedEvidence
{
    public static UntrackedPng[] Inventory(string? workspace, IReadOnlyList<EvidenceRecord>? expected = null, string? inspection = null, IReadOnlyList<NativeArtifact>? native = null)
    {
        if (workspace is null && inspection == null) return [];
        if (workspace is null) throw new InvalidDataException("Missing private workspace");
        if (inspection != null && !File.Exists(Path.Combine(workspace, "Evidence Workspace.json")))
            throw new InvalidDataException("Private staging unavailable. Reconnect the original media.");
        if (!Directory.Exists(workspace)) return [];
        var owned = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        if(File.Exists(Path.Combine(workspace,"Evidence Workspace.json")))
        {
            var recovered=EvidenceWorkspace.Read(workspace);
            if(recovered.Issues.Any(i=>!i.StartsWith("Uncommitted artifact:")))throw new InvalidDataException("Staged evidence needs recovery attention before saving");
            if (inspection != null && (recovered.Manifest.InspectionId != inspection ||
                recovered.Manifest.State != "Incomplete" ||
                !recovered.Images.Select(i => (i.Id,i.SHA256,i.DeviceId,i.Category,i.Kind,i.DeviceLabel))
                    .SequenceEqual((expected ?? []).Select(i => (i.Id,i.SHA256,i.DeviceId,i.Category,i.Kind,i.DeviceLabel))) ||
                !recovered.Native.Select(n => (n.Id,n.SHA256,n.Name,n.Category))
                    .SequenceEqual((native ?? []).Select(n => (n.Id,n.SHA256,n.Name,n.Category)))))
                throw new InvalidDataException("Staged evidence differs from the dashboard. Review or recover Working before saving.");
            foreach(var image in recovered.Manifest.Images)owned.Add(image.File);
        }
        return Directory.EnumerateFiles(workspace, "*.png", SearchOption.AllDirectories).Where(path => !owned.Contains(Path.GetRelativePath(workspace,path).Replace('\\','/'))).Select(path =>
        {
            var relative = Path.GetRelativePath(workspace, path).Replace('\\', '/');
            var safe = SafePaths.Child(workspace, relative);
            using var input = File.OpenRead(safe);
            return new UntrackedPng(relative, input.Length, Convert.ToHexString(SHA256.HashData(input)));
        }).OrderBy(p => p.File, StringComparer.Ordinal).ToArray();
    }
    public static void VerifyExclusions(string? workspace, UntrackedPng[] reviewed, IReadOnlyList<EvidenceRecord>? expected = null, string? inspection = null, IReadOnlyList<NativeArtifact>? native = null)
    {
        if (!Inventory(workspace,expected,inspection,native).SequenceEqual(reviewed.OrderBy(p => p.File, StringComparer.Ordinal)))
            throw new InvalidDataException("Untracked PNGs changed or need review. Review staging files and explicitly exclude them before saving.");
    }
}
