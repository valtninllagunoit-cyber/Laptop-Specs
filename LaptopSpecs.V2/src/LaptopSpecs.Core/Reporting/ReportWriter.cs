﻿using System.Security.Cryptography;
using System.Text.Json;
using LaptopSpecs.Core.Diagnostics;
using LaptopSpecs.Core.Evidence;
using LaptopSpecs.Core.Infrastructure;
using LaptopSpecs.Core.Review;

namespace LaptopSpecs.Core.Reporting;

public sealed record InspectionSnapshot(string InspectionId, DateTimeOffset StartedUtc, string Laptop,
    CollectorResult[] Collectors, EvidenceRecord[] Evidence, ApprovalState Approval, string[] Unresolved,
    string? SourceWorkspace = null, UntrackedPng[]? ReviewedUntrackedExclusions = null, NativeArtifact[]? NativeArtifacts = null,
    CaptureOutcome[]? CaptureOutcomes = null, SpecificationCorrection[]? Corrections = null, bool RequireStagedMatch = false);
public sealed record IntegrityEntry(string File, long Length, string SHA256);
public sealed record SaveResult(string Folder, int FilesVerified, double Seconds, double BufferCopySeconds = 0)
{
    public StageResult[] Timings {get;init;}=[];
}

public static class ReportWriter
{
    private static readonly JsonSerializerOptions Json = new() { WriteIndented = true };
    // Alpha 4.8 (A4): a capture outcome recorded as "Awaiting privacy review" is resolved at save from the
    // technician's actual per-image decisions. Other outcomes, statuses and timings are unchanged.
    public const string AwaitingReview="Awaiting privacy review";
    public static CaptureOutcome[]? ReviewedOutcomes(IReadOnlyList<CaptureOutcome>? outcomes,IReadOnlyList<EvidenceRecord> evidence,bool privacyApproved)
    {
        if(outcomes is null)return null;
        return outcomes.Select(o=>{
            if(o.Status!="Captured" || o.Reason!=AwaitingReview || !privacyApproved)return o;
            var images=evidence.Where(e=>e.DeviceId==o.TargetId && e.Category==o.Category).ToArray();
            if(images.Length==0 || images.Any(e=>!e.PrivacyReviewed))return o;
            return o with {Reason=images.Any(e=>e.Retain)?"Privacy reviewed; included in report":"Privacy reviewed; excluded from report"};
        }).ToArray();
    }
    public static async Task<SaveResult> SaveAsync(string reportRoot, InspectionSnapshot input, IProgress<string>? progress, CancellationToken cancellation,VolumeAnchor? originalMedia=null)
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
            CaptureOutcomes = ReviewedOutcomes(input.CaptureOutcomes,input.Evidence,input.Approval.PrivacyPlanApproved),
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
            return Save(reportRoot,copied,progress,cancellation,originalMedia) with {BufferCopySeconds=copyClock.Elapsed.TotalSeconds};
        }, cancellation);
    }

    public const string Html="Inspection Report.html", Data="Report Data", Summary="AI-Summary.txt";
    public static string OutputRoot(string deployment)
    {
        string path=Path.TrimEndingDirectorySeparator(Path.GetFullPath(deployment));
        var drive=Path.GetPathRoot(path)!;
        return new DriveInfo(drive).DriveType==DriveType.Removable ||
            (Directory.GetParent(path)?.FullName==drive && Path.GetFileName(path).StartsWith("Laptop Specs Alpha ",StringComparison.OrdinalIgnoreCase))
            ? drive : path;
    }
    public static string Destination(string root, string model, string inspectionId,DateTimeOffset started)
    {
        var clean=new string(model.Where(c=>!Path.GetInvalidFileNameChars().Contains(c)&&!char.IsControl(c)).Take(75).ToArray()).Trim().TrimEnd('.');
        if(System.Text.RegularExpressions.Regex.IsMatch(clean,@"(?i)^(CON|PRN|AUX|NUL|COM\d|LPT\d)(\.|$)")) clean="_"+clean;
        string stamp=started.ToLocalTime().ToString("yyyy-MM-dd",System.Globalization.CultureInfo.InvariantCulture);
        var stem=clean.Length==0 || clean.StartsWith("Hardware has") ? $"Computer - {stamp} - {inspectionId}" : $"{clean} - {stamp}";
        for(int n=1;n<=9999;n++)
        {
            string path=SafePaths.Child(root,stem+(n==1?"":$" ({n})"));
            if(!Directory.Exists(path) && !File.Exists(path))return path;
        }
        throw new IOException("No unique computer folder available");
    }
    public static string VerifiedPath(string folder,string relative)
    {
        if(relative is not ("Images" or Html or Summary or ""))throw new ArgumentException();
        Verify(folder);
        if(relative=="")return folder;
        var path=SafePaths.Child(folder,relative);
        if(relative=="Images"?!Directory.Exists(path):!File.Exists(path))throw new IOException("Missing "+relative);
        return path;
    }

    public static string VerifiedSummary(string folder)
    {
        using var held=new FileStream(SafePaths.Child(folder,Summary),FileMode.Open,FileAccess.Read,FileShare.Read);
        Verify(folder);
        using var text=new StreamReader(held);
        return text.ReadToEnd();
    }

    public static string VerifiedImages(string folder)
    {
        Verify(folder);
        var images = SafePaths.Child(folder, "Images");
        if (!Directory.Exists(images)) throw new IOException("Images folder is missing");
        return images;
    }

    private static SaveResult Save(string root, InspectionSnapshot snapshot, IProgress<string>? progress, CancellationToken cancellation,VolumeAnchor? originalMedia=null)
    {
        var lap=System.Diagnostics.Stopwatch.StartNew();
        var timings=new List<StageResult>();
        void Mark(string stage){timings.Add(new(stage,lap.Elapsed.TotalSeconds));lap.Restart();}
        var blocker = snapshot.Approval.Blocker(false, snapshot.Collectors.Length > 0, snapshot.Evidence);
        if (blocker is not null) throw new InvalidOperationException(blocker);
        if((snapshot.NativeArtifacts??[]).Any(a=>a.Retain && !a.PrivacyReviewed)) throw new InvalidOperationException("Review retained sensitive native files before saving");
        UntrackedEvidence.VerifyExclusions(snapshot.SourceWorkspace, snapshot.ReviewedUntrackedExclusions ?? [], snapshot.Evidence, snapshot.RequireStagedMatch ? snapshot.InspectionId : null, snapshot.NativeArtifacts);
        if (!System.Text.RegularExpressions.Regex.IsMatch(snapshot.InspectionId, "^[a-f0-9]{12}$")) throw new IOException("Invalid inspection identity");
        var clock = System.Diagnostics.Stopwatch.StartNew();
        root = Path.GetFullPath(root);
        SafePaths.Child(root, "anchor-check");
        var anchor=originalMedia??new VolumeAnchor(root);
        anchor.Verify();
        if(anchor.Identity!=VolumeAnchor.Read(Path.GetPathRoot(root)!))throw new IOException("Report destination does not match original volume");
        Directory.CreateDirectory(root);
        // A per-inspection lock blocks concurrent duplicate commits across instances.
        using var saveLock = new FileStream(SafePaths.Child(root, ".save-" + snapshot.InspectionId), FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
        foreach (var folder in Directory.EnumerateDirectories(root).Where(p => !Path.GetFileName(p).StartsWith("INCOMPLETE-")))
        {
            cancellation.ThrowIfCancellationRequested();anchor.Verify();
            var file = SafePaths.Child(folder, "Report Data/Inspection.json");
            if(!File.Exists(file))file=SafePaths.Child(folder,"Inspection.json");
            if (File.Exists(file) && JsonDocument.Parse(File.ReadAllText(file)).RootElement.GetProperty("InspectionId").GetString() == snapshot.InspectionId)
                throw new IOException("This inspection already has a completed report");
        }
        var stage = SafePaths.Child(root, "INCOMPLETE-" + snapshot.InspectionId + "-" + Guid.NewGuid().ToString("N")[..8]);
        anchor.Verify(); Directory.CreateDirectory(stage);
        var expected=new List<IntegrityEntry>();
        void Write(string name, string text, bool list=true)
        {
            cancellation.ThrowIfCancellationRequested(); anchor.Verify();
            using var file = new FileStream(SafePaths.Child(stage, name), FileMode.CreateNew, FileAccess.Write, FileShare.None);
            var bytes = System.Text.Encoding.UTF8.GetBytes(text); file.Write(bytes); file.Flush(true);
            if(list)expected.Add(new(name,bytes.LongLength,Convert.ToHexString(SHA256.HashData(bytes))));
        }
        try
        {
            progress?.Report("Validating evidence and writing the approved snapshot");
            Directory.CreateDirectory(Path.Combine(stage, "Images"));
            Directory.CreateDirectory(Path.Combine(stage,Data));
            Mark("Approval, staging checks and destination setup");
            var retained = new List<object>();
            var paths = new Dictionary<string,string>(StringComparer.OrdinalIgnoreCase);
            var ordered = ImageLayout.Ordered(snapshot.Evidence.Where(e => e.Retain)).ToArray();
            foreach (var image in ordered)
            {
                cancellation.ThrowIfCancellationRequested(); anchor.Verify();
                if (!image.PrivacyReviewed || PngVerifier.Verify(image.Png).Hash != image.SHA256) throw new InvalidDataException("Evidence approval/hash validation failed");
                var relative = "Images/" + ImageLayout.FileName(retained.Count + 1, image);
                if (!paths.TryAdd(image.Id, relative)) throw new InvalidDataException("Duplicate evidence identity");
                if (!System.Text.RegularExpressions.Regex.IsMatch(image.Id, "^[a-f0-9]{32}$")) throw new InvalidDataException("Invalid evidence identity");
                using var file = new FileStream(SafePaths.Child(stage, relative), FileMode.CreateNew, FileAccess.Write, FileShare.None);
                for (var offset = 0; offset < image.Png.Length; offset += 65536)
                {
                    cancellation.ThrowIfCancellationRequested(); anchor.Verify();
                    file.Write(image.Png, offset, Math.Min(65536, image.Png.Length - offset));
                }
                file.Flush(true);
                expected.Add(new(relative,image.Png.LongLength,image.SHA256));
                retained.Add(new { image.Id, image.Category, image.Kind, image.DeviceId, image.DeviceLabel, image.VerificationMode, image.RecoveryStatus,image.PrivacyClassification, image.Sensitive, image.CaptureMethod, image.CapturedUtc, image.SHA256, image.IdentityProof, image.Stages, image.PrivacyReviewed, image.EvidenceRole, image.Explanation, File = relative });
            }
            var nativeFiles = new List<object>();
            foreach(var artifact in snapshot.NativeArtifacts??[])
            {
                if(!artifact.Retain) continue;
                cancellation.ThrowIfCancellationRequested(); anchor.Verify();
                if(!artifact.PrivacyReviewed || artifact.SHA256!=Convert.ToHexString(SHA256.HashData(artifact.Bytes))) throw new InvalidDataException("Native artifact review/hash validation failed");
                if(!System.Text.RegularExpressions.Regex.IsMatch(artifact.Id,"^[a-f0-9]{32}$") || artifact.Name!=Path.GetFileName(artifact.Name) || artifact.Name.IndexOfAny(Path.GetInvalidFileNameChars())>=0) throw new InvalidDataException("Invalid native artifact identity");
                Directory.CreateDirectory(Path.Combine(stage,"Report Data/Native Reports"));
                var relative="Report Data/Native Reports/"+artifact.Id+"-"+artifact.Name;
                using(var file=new FileStream(SafePaths.Child(stage,relative),FileMode.CreateNew,FileAccess.Write,FileShare.None))
                {
                    for(var offset=0;offset<artifact.Bytes.Length;offset+=65536){cancellation.ThrowIfCancellationRequested();anchor.Verify();file.Write(artifact.Bytes,offset,Math.Min(65536,artifact.Bytes.Length-offset));}
                    file.Flush(true);
                }
                expected.Add(new(relative,artifact.Bytes.LongLength,artifact.SHA256));
                nativeFiles.Add(new{artifact.Id,artifact.Category,artifact.Name,artifact.SHA256,artifact.PrivacyReviewed,File=relative});
            }
            Mark("Approved images and native file writes");
            var profile=new ComputerProfile(snapshot.Collectors);
            var activation=profile.Licensing(snapshot);
            // Alpha 5.1: the same per-target states the summary, HTML and dashboard use.
            var coverage=EvidenceCoverage.ForReport(InspectionEvidencePlan.Create(snapshot.Collectors),snapshot.Evidence,snapshot.CaptureOutcomes)
                .Select(r=>r with{Detail=ComputerProfile.SafeDetail(r.Detail)}).ToArray();
            var metadata = new { SchemaVersion = 6, ActivationReview=activation, Version = "2.0.0 Alpha 5.4 Quick Inspection", State = "CompletedWithUnresolvedItems", snapshot.InspectionId,
                EvidenceCoverage=new{Summary=EvidenceCoverage.Summary(coverage),Targets=coverage},
                snapshot.StartedUtc, CompletedUtc = DateTimeOffset.UtcNow, snapshot.Laptop, snapshot.Collectors, snapshot.Approval, snapshot.Unresolved, snapshot.Corrections,
                Evidence = retained, NativeFiles=nativeFiles, NativeExclusions=(snapshot.NativeArtifacts??[]).Where(a=>!a.Retain).Select(a=>new{a.Id,a.Category,a.Name,Reason="Not selected for retention"}), snapshot.CaptureOutcomes, Exclusions = snapshot.Evidence.Where(e => !e.Retain).Select(e => new { e.Id, e.Category, e.Kind, e.ExclusionReason }),
                UntrackedPngExclusions = snapshot.ReviewedUntrackedExclusions,
                AutopilotCloudRegistration = "NOT VERIFIED", Limitations = "Hybrid automatic evidence workflow. Capture success is hardware/provider dependent; failures and missing evidence remain unresolved. Legacy report import is unavailable." };
            var inspectionJson = JsonSerializer.Serialize(metadata, Json);
            Write("Report Data/Inspection.json", inspectionJson);
            Write("Report Data/Screenshot Manifest.json", JsonSerializer.Serialize(retained, Json));
            var text = "Laptop Specs v2.0.0 Alpha 5.4 Quick Inspection\n" + snapshot.Laptop + "\nInspection " + snapshot.InspectionId +
                "\nCompleted with unresolved items\n" + string.Join("\n", snapshot.Unresolved) + "\n\n" +
                string.Join("\n\n", snapshot.Collectors.Select(r => r.Collector + " [" + r.Status + "]\n" + r.Observations)) +
                "\n\nEVIDENCE COVERAGE\n"+EvidenceCoverage.Summary(coverage)+"\n"+string.Join("\n",coverage.Select(r=>r.Label+" — "+r.State+" | "+r.Detail))+
                "\n\nCAPTURE OUTCOMES\n"+string.Join("\n",(snapshot.CaptureOutcomes??[]).Select(o=>o.Label+" ["+o.Status+"] "+o.Reason))+"\n\nRETAINED EVIDENCE\n"+string.Join("\n",snapshot.Evidence.Where(e=>e.Retain).Select(e=>(e.DeviceLabel??e.Category)+" | "+e.DeviceId+" | "+e.VerificationMode+" | "+e.EvidenceRole+" | "+e.SHA256));
            text += "\n\nTECHNICIAN CORRECTIONS (raw observations unchanged)\n"+string.Join("\n",(snapshot.Corrections??[]).Select(c=>$"{c.Category} / {c.Field}: {c.OriginalValue} -> {c.CorrectedValue} | {c.Provenance} | {c.CorrectedUtc:o} | Technician verified={c.TechnicianVerified}"));
            text+="\n\nWINDOWS ACTIVATION STATUS\n"+activation.Finding+"\n"+string.Join("\n",activation.Lines());
            Write("Report Data/Laptop Specifications.txt", text);
            var summary=profile.Summary(snapshot);
            Write(Summary,summary);
            Write(Html, InspectionSummary.Render(inspectionJson,summary));
            progress?.Report("Hashing report artifacts");
            Mark("Report rendering and text writes");
            // Commit the intended bytes. Both independent reads below must agree with them.
            var entries = expected.ToArray();
            Write("Report Data/Integrity Manifest.json", JsonSerializer.Serialize(entries, Json),false);
            Mark("Integrity manifest serialization and flush");
            progress?.Report("Independently verifying staged report");
            Verify(stage, cancellation); anchor.Verify(); cancellation.ThrowIfCancellationRequested();
            Mark("Staged report read-back");
            var target = SafePaths.Child(root, Path.GetFileName(Destination(root, profile.Model, snapshot.InspectionId,snapshot.StartedUtc)));
            if (Directory.Exists(target) || File.Exists(target)) throw new IOException("Report destination already exists");
            Directory.Move(stage, target);
            try { Verify(target, cancellation); anchor.Verify(); }
            catch { anchor.Verify(); Directory.Move(target, stage); throw; }
            progress?.Report("SHA-256 verification completed");
            Mark("Commit and final report read-back");
            return new(target, entries.Length, clock.Elapsed.TotalSeconds){Timings=timings.ToArray()};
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
        var manifest=Directory.Exists(SafePaths.Child(folder,Data)) ? Data+"/Integrity Manifest.json":"Integrity Manifest.json";
        var manifestPath = SafePaths.Child(folder,manifest);
        if(!File.Exists(manifestPath))throw new InvalidDataException("Missing "+manifest);
        var entries = JsonSerializer.Deserialize<IntegrityEntry[]>(File.ReadAllText(manifestPath)) ?? throw new InvalidDataException("Missing integrity inventory");
        if (entries.Length == 0 || entries.Select(e => e.File).Distinct(StringComparer.OrdinalIgnoreCase).Count() != entries.Length) throw new InvalidDataException("Empty or duplicate integrity inventory");
        var actual = Directory.EnumerateFiles(folder, "*", SearchOption.AllDirectories).Select(p => Path.GetRelativePath(folder, p).Replace('\\', '/')).Where(p => p != manifest).ToHashSet(StringComparer.OrdinalIgnoreCase);
        var listed=entries.Select(e=>e.File).ToHashSet(StringComparer.OrdinalIgnoreCase);
        var differences=actual.Except(listed,StringComparer.OrdinalIgnoreCase).Select(p=>"Unexpected file — "+p)
            .Concat(listed.Except(actual,StringComparer.OrdinalIgnoreCase).Select(p=>"Missing file — "+p)).ToList();
        foreach (var entry in entries)
        {
            cancellation.ThrowIfCancellationRequested();
            if(!actual.Contains(entry.File))continue;
            using var stream = File.OpenRead(SafePaths.Child(folder, entry.File));
            if (stream.Length != entry.Length) {differences.Add("Modified file — "+entry.File);continue;}
            string hash;
            if (entry.File.EndsWith(".png", StringComparison.OrdinalIgnoreCase))
            {
                if(stream.Length>64L*1024*1024)throw new InvalidDataException("Oversized PNG — "+entry.File);
                var bytes=new byte[(int)stream.Length];
                stream.ReadExactly(bytes);
                try {hash=PngVerifier.Verify(bytes).Hash;}
                catch(Exception e) when(e is IOException or InvalidDataException or NotSupportedException or FormatException)
                {differences.Add("Modified file — "+entry.File);continue;}
            }
            else hash=Convert.ToHexString(SHA256.HashData(stream));
            if(hash!=entry.SHA256)differences.Add("Modified file — "+entry.File);
        }
        if(differences.Count>0)throw new InvalidDataException(string.Join(Environment.NewLine,differences));
    }
}
