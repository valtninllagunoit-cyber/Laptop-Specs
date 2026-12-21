using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using LaptopSpecs.Core.Diagnostics;
using LaptopSpecs.Core.Infrastructure;
using LaptopSpecs.Core.Review;

namespace LaptopSpecs.Core.Evidence;

public sealed record StagedImage(EvidenceRecord Metadata, string File, long Length);
public sealed record StagedNative(NativeArtifact Metadata, string File, long Length);
public sealed record WorkspaceManifest(int Schema, string InspectionId, DateTimeOffset StartedUtc, string Machine,
    string Volume, string State, string Laptop, StagedImage[] Images, StagedNative[] Native,
    CollectorResult[] Collectors, CaptureOutcome[] Outcomes, SpecificationCorrection[] Corrections, string? SavedReport = null);
public sealed record WorkspaceRecovery(WorkspaceManifest Manifest, EvidenceRecord[] Images, NativeArtifact[] Native,
    string[] Issues);

/// <summary>Authorized private plaintext staging, separate from approved report retention.</summary>
public sealed class EvidenceWorkspace
{
    private static readonly JsonSerializerOptions Json = new() { WriteIndented = true };
    private readonly string folder;
    private readonly VolumeAnchor anchor;
    private readonly SemaphoreSlim gate = new(1);
    private WorkspaceManifest manifest;
    private readonly Action<string,long>? beforeWrite;
    public string Folder => folder;
    public static string MachineIdentity => Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(Environment.MachineName)));

    private EvidenceWorkspace(string folder, WorkspaceManifest manifest,Action<string,long>? beforeWrite=null)
    { this.folder = Path.GetFullPath(folder); this.manifest = manifest; this.beforeWrite=beforeWrite; anchor = new(folder); VerifyIdentity(); }

    public static async Task<EvidenceWorkspace> CreateAsync(string folder, string inspectionId, DateTimeOffset started,
        bool authorized, CancellationToken token = default,Action<string,long>? beforeWrite=null)
    {
        if (!authorized) throw new InvalidOperationException("Explicit private staging authorization is required");
        if (!Regex.IsMatch(inspectionId, "^[a-f0-9]{12}$")) throw new InvalidDataException("Invalid staging inspection identity");
        if (File.Exists(Path.Combine(folder, "Evidence Workspace.json"))) throw new IOException("Workspace already exists; use validated recovery");
        var clock=System.Diagnostics.Stopwatch.StartNew();
        Directory.CreateDirectory(folder); SafePaths.Child(folder, "Evidence Workspace.json");
        var directory=clock.Elapsed.TotalSeconds;
        var workspace = new EvidenceWorkspace(folder, new(1, inspectionId, started, MachineIdentity,
            VolumeAnchor.Read(Path.GetPathRoot(Path.GetFullPath(folder))!), "Incomplete", "Unknown computer", [], [], [], [], []),beforeWrite);
        var identity=clock.Elapsed.TotalSeconds-directory;
        await workspace.CommitAsync(token);
        // Alpha 5.3: attributes the 8-16 s manifest creation seen on the NUC's FAT32 USB without another write.
        workspace.CreationDetail=$"folder {directory:0.000}s; volume identity {identity:0.000}s; {workspace.lastWrite}";
        return workspace;
    }
    public string CreationDetail {get;private set;}="";
    private string lastWrite="";

    private void VerifyIdentity()
    {
        anchor.Verify();
        if (anchor.Identity != manifest.Volume || manifest.Machine != MachineIdentity)
            throw new IOException("Workspace belongs to a different output volume or laptop; recovery stopped");
    }

    private async Task AtomicAsync(string relative, byte[] bytes, CancellationToken token)
    {
        VerifyIdentity(); token.ThrowIfCancellationRequested();
        beforeWrite?.Invoke(relative,bytes.LongLength);
        var path = SafePaths.Child(folder, relative);
        var pending = path + ".pending-" + Guid.NewGuid().ToString("N");
        var clock=System.Diagnostics.Stopwatch.StartNew();double written,flushed;
        await using (var stream = new FileStream(pending, FileMode.CreateNew, FileAccess.Write, FileShare.None, 65536, FileOptions.Asynchronous))
        { await stream.WriteAsync(bytes, token); await stream.FlushAsync(token); written=clock.Elapsed.TotalSeconds; stream.Flush(true); flushed=clock.Elapsed.TotalSeconds; }
        token.ThrowIfCancellationRequested(); VerifyIdentity();
        var verified=clock.Elapsed.TotalSeconds;
        File.Move(pending, path, overwrite: relative == "Evidence Workspace.json");
        lastWrite=$"create and write {written:0.000}s; durable flush {flushed-written:0.000}s; close and identity {verified-flushed:0.000}s; rename {clock.Elapsed.TotalSeconds-verified:0.000}s";
    }

    private Task CommitAsync(CancellationToken token) => AtomicAsync("Evidence Workspace.json", JsonSerializer.SerializeToUtf8Bytes(manifest, Json), token);

    public async Task StageImageAsync(EvidenceRecord record, CancellationToken token = default)
    {
        await gate.WaitAsync(token);
        try
        {
            VerifyIdentity();
            if(manifest.State=="Discarded")throw new InvalidOperationException("Workspace discarded");
            if (!Regex.IsMatch(record.Id, "^[a-f0-9]{32}$") || manifest.Images.Any(i => i.Metadata.Id == record.Id))
                throw new InvalidDataException("Duplicate or invalid evidence identifier");
            if (record.DeviceId is null) throw new InvalidDataException("Evidence requires an explicit target identity");
            if (PngVerifier.Verify(record.Png).Hash != record.SHA256) throw new InvalidDataException("Staging PNG hash mismatch");
            var name = record.Id + ".png";
            await AtomicAsync(name, record.Png, token);
            var previous = manifest;
            manifest = manifest with { Images = [.. manifest.Images, new(record with { Png = [], Retain = false, PrivacyReviewed = false }, name, record.Png.LongLength)] };
            try { await CommitAsync(token); } catch { manifest = previous; throw; }
        }
        finally { gate.Release(); }
    }

    public async Task StageNativeAsync(NativeArtifact record, CancellationToken token = default)
    {
        await gate.WaitAsync(token);
        try
        {
            VerifyIdentity();
            if(manifest.State=="Discarded")throw new InvalidOperationException("Workspace discarded");
            if (!Regex.IsMatch(record.Id, "^[a-f0-9]{32}$") || manifest.Native.Any(n => n.Metadata.Id == record.Id)
                || record.Bytes.Length == 0 || record.Bytes.Length > 32 * 1024 * 1024
                || Convert.ToHexString(SHA256.HashData(record.Bytes)) != record.SHA256)
                throw new InvalidDataException("Invalid or duplicate native artifact");
            var name = record.Id + ".native"; await AtomicAsync(name, record.Bytes, token);
            var previous = manifest;
            manifest = manifest with { Native = [.. manifest.Native, new(record with { Bytes = [], Retain = false, PrivacyReviewed = false }, name, record.Bytes.LongLength)] };
            try { await CommitAsync(token); } catch { manifest = previous; throw; }
        }
        finally { gate.Release(); }
    }

    public async Task CheckpointAsync(string laptop, CollectorResult[] collectors, CaptureOutcome[] outcomes,
        SpecificationCorrection[] corrections, string? savedReport = null, CancellationToken token = default)
    {
        await gate.WaitAsync(token);
        try
        {
            if(manifest.State=="Discarded")throw new InvalidOperationException("Workspace discarded");
            var previous = manifest;
            manifest = manifest with { Laptop = laptop, Collectors = collectors, Outcomes = outcomes, Corrections = corrections,
                SavedReport = savedReport ?? manifest.SavedReport, State = savedReport is null ? manifest.State : "SavedWithPrivateStaging" };
            try { await CommitAsync(token); } catch { manifest = previous; throw; }
        }
        finally { gate.Release(); }
    }

    public static WorkspaceRecovery Read(string folder)
    {
        var path = SafePaths.Child(folder, "Evidence Workspace.json");
        if (new FileInfo(path).Length > 32 * 1024 * 1024) throw new InvalidDataException("Workspace manifest exceeds limit");
        var m = JsonSerializer.Deserialize<WorkspaceManifest>(File.ReadAllBytes(path), Json) ?? throw new InvalidDataException("Empty workspace manifest");
        if (m.Schema != 1 || !Regex.IsMatch(m.InspectionId, "^[a-f0-9]{12}$") || m.Images is null || m.Native is null
            || m.Collectors is null || m.Outcomes is null || m.Corrections is null || m.Images.Length > 256 || m.Native.Length > 256
            || m.State is not ("Incomplete" or "SavedWithPrivateStaging")) throw new InvalidDataException("Unsupported or discarded workspace");
        var workspace = new EvidenceWorkspace(folder, m);
        if(m.Images.Any(i=>i is null || i.Metadata is null) || m.Native.Any(n=>n is null || n.Metadata is null))throw new InvalidDataException("Missing staging metadata");
        if(m.Images.Sum(i=>i.Length)+m.Native.Sum(n=>n.Length)>512L*1024*1024 || m.Images.Any(i=>i.Length<32) || m.Native.Any(n=>n.Length<1))throw new InvalidDataException("Workspace evidence byte budget exceeded or invalid lengths");
        var ids = m.Images.Select(i => i.Metadata.Id).Concat(m.Native.Select(n => n.Metadata.Id)).ToArray();
        if (ids.Distinct(StringComparer.OrdinalIgnoreCase).Count() != ids.Length) throw new InvalidDataException("Duplicate staging evidence identifiers");
        var images = new List<EvidenceRecord>(); var native = new List<NativeArtifact>(); var issues = new List<string>();
        foreach (var i in m.Images)
        {
            try
            {
                if (!Regex.IsMatch(i.Metadata.Id, "^[a-f0-9]{32}$") || i.File != i.Metadata.Id + ".png" || i.Metadata.DeviceId is null)
                    throw new InvalidDataException("Invalid staged image identity");
                var p = SafePaths.Child(folder, i.File);
                if (new FileInfo(p).Length != i.Length || i.Length > 64 * 1024 * 1024) throw new InvalidDataException("Staged PNG length mismatch");
                var bytes = File.ReadAllBytes(p);
                if (PngVerifier.Verify(bytes).Hash != i.Metadata.SHA256) throw new InvalidDataException("Staged PNG hash mismatch");
                images.Add(i.Metadata with { Png = bytes, Retain = false, PrivacyReviewed = false, RecoveryStatus = "Recovered — independently decoded and hashed; privacy review required" });
            }
            catch (Exception error) when (error is IOException or InvalidDataException or UnauthorizedAccessException or NotSupportedException or FormatException or ArgumentException)
            { issues.Add("Image " + i.Metadata.Id + ": " + error.Message); }
        }
        foreach (var n in m.Native)
        {
            try
            {
                if (!Regex.IsMatch(n.Metadata.Id, "^[a-f0-9]{32}$") || n.File != n.Metadata.Id + ".native") throw new InvalidDataException("Invalid native identity");
                var p = SafePaths.Child(folder, n.File);
                if (new FileInfo(p).Length != n.Length || n.Length > 32 * 1024 * 1024) throw new InvalidDataException("Native length mismatch");
                var bytes = File.ReadAllBytes(p);
                if (Convert.ToHexString(SHA256.HashData(bytes)) != n.Metadata.SHA256) throw new InvalidDataException("Native hash mismatch");
                native.Add(n.Metadata with { Bytes = bytes, Retain = false, PrivacyReviewed = false });
            }
            catch (Exception error) when (error is IOException or InvalidDataException or UnauthorizedAccessException) { issues.Add("Native " + n.Metadata.Id + ": " + error.Message); }
        }
        var expected = m.Images.Select(i => i.File).Concat(m.Native.Select(n => n.File)).ToHashSet(StringComparer.OrdinalIgnoreCase);
        foreach (var p in Directory.EnumerateFiles(folder).Where(p => Path.GetFileName(p).Contains(".pending-") || ((p.EndsWith(".png") || p.EndsWith(".native")) && !expected.Contains(Path.GetFileName(p)))))
            issues.Add("Uncommitted artifact: " + Path.GetFileName(p) + "; not imported or deleted");
        workspace.VerifyIdentity(); return new(m, images.ToArray(), native.ToArray(), issues.ToArray());
    }

    public static EvidenceWorkspace Resume(string folder, WorkspaceRecovery recovery)
    {
        // Re-read at use time; never trust an earlier recovery selection.
        var current = Read(folder);
        if (current.Manifest.InspectionId != recovery.Manifest.InspectionId) throw new InvalidDataException("Recovery inspection changed");
        return new(folder, current.Manifest);
    }

    public async Task DiscardAsync(CancellationToken token = default)
    {
        await gate.WaitAsync(token);
        try
        {
            VerifyIdentity(); var previous = manifest; manifest = manifest with { State = "Discarded" };
            // Persist logical discard; no automatic deletion or secure-erasure claim on FAT32.
            try { await CommitAsync(token); } catch { manifest = previous; throw; }
        }
        finally { gate.Release(); }
    }
}
