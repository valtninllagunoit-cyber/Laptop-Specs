using System.Net;
using System.Security.Cryptography;
using System.Text.Json;
using LaptopSpecs.Core.Diagnostics;
using LaptopSpecs.Core.Evidence;
using LaptopSpecs.Core.Infrastructure;
using LaptopSpecs.Core.Review;

namespace LaptopSpecs.Core.Reporting;

public sealed record InspectionSnapshot(string InspectionId, DateTimeOffset StartedUtc, string Laptop,
    CollectorResult[] Collectors, EvidenceRecord[] Evidence, ApprovalState Approval, string[] Unresolved,
    string? SourceWorkspace = null, UntrackedPng[]? ReviewedUntrackedExclusions = null, NativeArtifact[]? NativeArtifacts = null,
    CaptureOutcome[]? CaptureOutcomes = null, SpecificationCorrection[]? Corrections = null);
public sealed record IntegrityEntry(string File, long Length, string SHA256);
public sealed record SaveResult(string Folder, int FilesVerified, double Seconds, double BufferCopySeconds = 0);

public static class ReportWriter
{
    private static readonly JsonSerializerOptions Json = new() { WriteIndented = true };
    public static async Task<SaveResult> SaveAsync(string reportRoot, InspectionSnapshot input, IProgress<string>? progress, CancellationToken cancellation)
    {
        // Copy mutable arrays and approvals without base64-serializing image buffers
        // on the dispatcher. No controls or view models enter the save worker.
        var snapshot = input with
        {
            Collectors = input.Collectors.ToArray(),
            Evidence = input.Evidence.ToArray(),
            Unresolved = input.Unresolved.ToArray(),
            ReviewedUntrackedExclusions = input.ReviewedUntrackedExclusions?.ToArray(),
            NativeArtifacts = input.NativeArtifacts?.ToArray(),
            CaptureOutcomes = input.CaptureOutcomes?.ToArray(),
            Corrections = input.Corrections?.ToArray(),
            Approval = new ApprovalState { SpecificationsReviewed = input.Approval.SpecificationsReviewed,
                UnresolvedAcknowledged = input.Approval.UnresolvedAcknowledged, PrivacyPlanApproved = input.Approval.PrivacyPlanApproved,
                FinalAuthorized = input.Approval.FinalAuthorized, SpecificationOnlyAcknowledged=input.Approval.SpecificationOnlyAcknowledged }
        };
        // Accepted buffers are app-owned and never mutated; edits stay disabled during save.
        // Defensive byte copies run on the worker instead of blocking the dispatcher.
        return await Task.Run(() => {
            var copyClock=System.Diagnostics.Stopwatch.StartNew();
            var copied=snapshot with {
            Evidence=snapshot.Evidence.Select(e=>e with{Png=(byte[])e.Png.Clone(),Stages=e.Stages.ToArray()}).ToArray(),
            NativeArtifacts=snapshot.NativeArtifacts?.Select(a=>a with{Bytes=(byte[])a.Bytes.Clone()}).ToArray()
            };
            copyClock.Stop();
            return Save(reportRoot,copied,progress,cancellation) with {BufferCopySeconds=copyClock.Elapsed.TotalSeconds};
        }, cancellation);
    }

    private static SaveResult Save(string root, InspectionSnapshot snapshot, IProgress<string>? progress, CancellationToken cancellation)
    {
        var blocker = snapshot.Approval.Blocker(false, snapshot.Collectors.Length > 0, snapshot.Evidence);
        if (blocker is not null) throw new InvalidOperationException(blocker);
        if((snapshot.NativeArtifacts??[]).Any(a=>a.Retain && !a.PrivacyReviewed)) throw new InvalidOperationException("Review retained sensitive native files before saving");
        UntrackedEvidence.VerifyExclusions(snapshot.SourceWorkspace, snapshot.ReviewedUntrackedExclusions ?? []);
        if (!System.Text.RegularExpressions.Regex.IsMatch(snapshot.InspectionId, "^[a-f0-9]{12}$")) throw new IOException("Invalid inspection identity");
        var clock = System.Diagnostics.Stopwatch.StartNew();
        root = Path.GetFullPath(root);
        SafePaths.Child(root, "anchor-check");
        Directory.CreateDirectory(root);
        var anchor = new VolumeAnchor(root);
        // A per-inspection lock blocks concurrent duplicate commits across instances.
        using var saveLock = new FileStream(SafePaths.Child(root, ".save-" + snapshot.InspectionId), FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
        foreach (var folder in Directory.EnumerateDirectories(root).Where(p => !Path.GetFileName(p).StartsWith("INCOMPLETE-")))
        {
            var file = Path.Combine(folder, "Inspection.json");
            if (File.Exists(file) && JsonDocument.Parse(File.ReadAllText(file)).RootElement.GetProperty("InspectionId").GetString() == snapshot.InspectionId)
                throw new IOException("This inspection already has a completed report");
        }
        var stage = SafePaths.Child(root, "INCOMPLETE-" + snapshot.InspectionId + "-" + Guid.NewGuid().ToString("N")[..8]);
        Directory.CreateDirectory(stage);
        void Write(string name, string text)
        {
            cancellation.ThrowIfCancellationRequested(); anchor.Verify();
            using var file = new FileStream(SafePaths.Child(stage, name), FileMode.CreateNew, FileAccess.Write, FileShare.None);
            var bytes = System.Text.Encoding.UTF8.GetBytes(text); file.Write(bytes); file.Flush(true);
        }
        try
        {
            progress?.Report("Validating evidence and writing the approved snapshot");
            Directory.CreateDirectory(Path.Combine(stage, "Screenshots"));
            var retained = new List<object>();
            foreach (var image in snapshot.Evidence.Where(e => e.Retain))
            {
                cancellation.ThrowIfCancellationRequested(); anchor.Verify();
                if (!image.PrivacyReviewed || PngVerifier.Verify(image.Png).Hash != image.SHA256) throw new InvalidDataException("Evidence approval/hash validation failed");
                var relative = "Screenshots/" + image.Id + ".png";
                if (!System.Text.RegularExpressions.Regex.IsMatch(image.Id, "^[a-f0-9]{32}$")) throw new InvalidDataException("Invalid evidence identity");
                using var file = new FileStream(SafePaths.Child(stage, relative), FileMode.CreateNew, FileAccess.Write, FileShare.None);
                for (var offset = 0; offset < image.Png.Length; offset += 65536)
                {
                    cancellation.ThrowIfCancellationRequested(); anchor.Verify();
                    file.Write(image.Png, offset, Math.Min(65536, image.Png.Length - offset));
                }
                file.Flush(true);
                retained.Add(new { image.Id, image.Category, image.Kind, image.DeviceId, image.DeviceLabel, image.VerificationMode, image.RecoveryStatus,image.PrivacyClassification, image.Sensitive, image.CaptureMethod, image.CapturedUtc, image.SHA256, image.IdentityProof, image.Stages, image.PrivacyReviewed, File = relative });
            }
            var nativeFiles = new List<object>();
            foreach(var artifact in snapshot.NativeArtifacts??[])
            {
                if(!artifact.Retain) continue;
                cancellation.ThrowIfCancellationRequested(); anchor.Verify();
                if(!artifact.PrivacyReviewed || artifact.SHA256!=Convert.ToHexString(SHA256.HashData(artifact.Bytes))) throw new InvalidDataException("Native artifact review/hash validation failed");
                if(!System.Text.RegularExpressions.Regex.IsMatch(artifact.Id,"^[a-f0-9]{32}$") || artifact.Name!=Path.GetFileName(artifact.Name) || artifact.Name.IndexOfAny(Path.GetInvalidFileNameChars())>=0) throw new InvalidDataException("Invalid native artifact identity");
                Directory.CreateDirectory(Path.Combine(stage,"Native Reports"));
                var relative="Native Reports/"+artifact.Id+"-"+artifact.Name;
                using(var file=new FileStream(SafePaths.Child(stage,relative),FileMode.CreateNew,FileAccess.Write,FileShare.None))
                {
                    for(var offset=0;offset<artifact.Bytes.Length;offset+=65536){cancellation.ThrowIfCancellationRequested();anchor.Verify();file.Write(artifact.Bytes,offset,Math.Min(65536,artifact.Bytes.Length-offset));}
                    file.Flush(true);
                }
                nativeFiles.Add(new{artifact.Id,artifact.Category,artifact.Name,artifact.SHA256,artifact.PrivacyReviewed,File=relative});
            }
            var metadata = new { SchemaVersion = 3, Version = "2.0.0 Alpha 3 Hybrid", State = "CompletedWithUnresolvedItems", snapshot.InspectionId,
                snapshot.StartedUtc, CompletedUtc = DateTimeOffset.UtcNow, snapshot.Laptop, snapshot.Collectors, snapshot.Approval, snapshot.Unresolved, snapshot.Corrections,
                Evidence = retained, NativeFiles=nativeFiles, NativeExclusions=(snapshot.NativeArtifacts??[]).Where(a=>!a.Retain).Select(a=>new{a.Id,a.Category,a.Name,Reason="Not selected for retention"}), snapshot.CaptureOutcomes, Exclusions = snapshot.Evidence.Where(e => !e.Retain).Select(e => new { e.Id, e.Category, e.Kind, e.ExclusionReason }),
                UntrackedPngExclusions = snapshot.ReviewedUntrackedExclusions,
                AutopilotCloudRegistration = "NOT VERIFIED", Limitations = "Hybrid automatic evidence workflow. Capture success is hardware/provider dependent; failures and missing evidence remain unresolved. Legacy report import is unavailable." };
            Write("Inspection.json", JsonSerializer.Serialize(metadata, Json));
            Write("Screenshot Manifest.json", JsonSerializer.Serialize(retained, Json));
            var text = "Laptop Specs v2.0.0 Alpha 3 Hybrid\n" + snapshot.Laptop + "\nInspection " + snapshot.InspectionId +
                "\nCompleted with unresolved items\n" + string.Join("\n", snapshot.Unresolved) + "\n\n" +
                string.Join("\n\n", snapshot.Collectors.Select(r => r.Collector + " [" + r.Status + "]\n" + r.Observations)) +
                "\n\nCAPTURE OUTCOMES\n"+string.Join("\n",(snapshot.CaptureOutcomes??[]).Select(o=>o.Label+" ["+o.Status+"] "+o.Reason))+"\n\nRETAINED EVIDENCE\n"+string.Join("\n",snapshot.Evidence.Where(e=>e.Retain).Select(e=>(e.DeviceLabel??e.Category)+" | "+e.DeviceId+" | "+e.VerificationMode+" | "+e.SHA256));
            text += "\n\nTECHNICIAN CORRECTIONS (raw observations unchanged)\n"+string.Join("\n",(snapshot.Corrections??[]).Select(c=>$"{c.Category} / {c.Field}: {c.OriginalValue} -> {c.CorrectedValue} | {c.Provenance} | {c.CorrectedUtc:o} | Technician verified={c.TechnicianVerified}"));
            Write("Laptop Specifications.txt", text);
            var images = string.Join("", snapshot.Evidence.Where(e => e.Retain).Select(e => $"<figure><img style=\"max-width:100%\" src=\"Screenshots/{e.Id}.png\"><figcaption>{WebUtility.HtmlEncode((e.DeviceLabel??e.Category) + " — " + e.Kind+" — "+e.VerificationMode)}</figcaption></figure>"));
            Write("Inspection Summary.html", "<!doctype html><html><meta charset=\"utf-8\"><title>Laptop Specs inspection</title><style>body{font:18px Segoe UI;margin:32px;max-width:1100px}pre{white-space:pre-wrap}</style><h1>Inspection completed with unresolved items</h1><pre>" + WebUtility.HtmlEncode(text) + "</pre>" + images + "</html>");
            progress?.Report("Hashing report artifacts");
            var entries = Inventory(stage, cancellation);
            Write("Integrity Manifest.json", JsonSerializer.Serialize(entries, Json));
            progress?.Report("Independently verifying staged report");
            Verify(stage, cancellation); anchor.Verify(); cancellation.ThrowIfCancellationRequested();
            var safeName = new string(snapshot.Laptop.Where(c => !Path.GetInvalidFileNameChars().Contains(c) && !char.IsControl(c)).Take(90).ToArray()).Trim().TrimEnd('.');
            if (safeName.Length == 0) safeName = "Laptop";
            var target = SafePaths.Child(root, safeName + " - " + snapshot.InspectionId);
            if (Directory.Exists(target) || File.Exists(target)) throw new IOException("Report destination already exists");
            Directory.Move(stage, target);
            try { Verify(target, cancellation); anchor.Verify(); }
            catch { Directory.Move(target, stage); throw; }
            progress?.Report("SHA-256 verification completed");
            return new(target, entries.Length, clock.Elapsed.TotalSeconds);
        }
        catch
        {
            // Source staging and any partial output remain available. No fallback drive.
            progress?.Report("Save failed or cancelled; incomplete workspace preserved");
            throw;
        }
    }

    public static IntegrityEntry[] Inventory(string folder, CancellationToken cancellation)
    {
        var entries = new List<IntegrityEntry>();
        foreach (var path in Directory.EnumerateFiles(folder, "*", SearchOption.AllDirectories))
        {
            cancellation.ThrowIfCancellationRequested();
            var relative = Path.GetRelativePath(folder, path).Replace('\\', '/');
            using var stream = File.OpenRead(SafePaths.Child(folder, relative));
            entries.Add(new(relative, stream.Length, Convert.ToHexString(SHA256.HashData(stream))));
        }
        return entries.ToArray();
    }

    public static void Verify(string folder, CancellationToken cancellation = default)
    {
        var manifestPath = SafePaths.Child(folder, "Integrity Manifest.json");
        var entries = JsonSerializer.Deserialize<IntegrityEntry[]>(File.ReadAllText(manifestPath)) ?? throw new InvalidDataException("Missing integrity inventory");
        if (entries.Length == 0 || entries.Select(e => e.File).Distinct(StringComparer.OrdinalIgnoreCase).Count() != entries.Length) throw new InvalidDataException("Empty or duplicate integrity inventory");
        var actual = Directory.EnumerateFiles(folder, "*", SearchOption.AllDirectories).Select(p => Path.GetRelativePath(folder, p).Replace('\\', '/')).Where(p => p != "Integrity Manifest.json").ToHashSet(StringComparer.OrdinalIgnoreCase);
        if (!actual.SetEquals(entries.Select(e => e.File))) throw new InvalidDataException("Untracked or missing report files");
        foreach (var entry in entries)
        {
            cancellation.ThrowIfCancellationRequested();
            using var stream = File.OpenRead(SafePaths.Child(folder, entry.File));
            if (stream.Length != entry.Length || Convert.ToHexString(SHA256.HashData(stream)) != entry.SHA256) throw new InvalidDataException("Report integrity mismatch");
            if (entry.File.EndsWith(".png", StringComparison.OrdinalIgnoreCase)) PngVerifier.Verify(File.ReadAllBytes(SafePaths.Child(folder, entry.File)));
        }
    }
}
