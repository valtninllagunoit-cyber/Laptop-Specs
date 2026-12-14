using System.IO;
using System.Drawing;
using System.Drawing.Imaging;
using System.Text.Json;
using LaptopSpecs.Core.Diagnostics;
using LaptopSpecs.Core.Evidence;
using LaptopSpecs.Core.Infrastructure;
using LaptopSpecs.Core.Reporting;
using LaptopSpecs.Core.Review;
using Xunit;

namespace LaptopSpecs.UnitTests;

public sealed class CoreTests
{
    private static CollectorResult Result(string nonce = "fixture") => new(1, nonce, "Cpu", "Partial", DateTimeOffset.UtcNow.AddSeconds(-1), DateTimeOffset.UtcNow,
        1, false, JsonSerializer.SerializeToElement(new { Model = "SYNTHETIC CPU", Unknown = (string?)null }), ["Synthetic warning"], [], JsonSerializer.SerializeToElement(new { Engine = "Fixture" }));
    private static ApprovalState Approved() => new() { SpecificationsReviewed = true, UnresolvedAcknowledged = true, PrivacyPlanApproved = true, FinalAuthorized = true };
    private static byte[] Png()
    {
        using var bitmap = new Bitmap(320, 180); using var graphics = Graphics.FromImage(bitmap);
        graphics.Clear(Color.White); graphics.FillRectangle(Brushes.Blue, 0, 0, 100, 100);
        using var stream = new MemoryStream(); bitmap.Save(stream, ImageFormat.Png); return stream.ToArray();
    }
    private static InspectionSnapshot Snapshot()
    {
        var bytes = Png(); var hash = PngVerifier.Verify(bytes).Hash;
        return new(Guid.NewGuid().ToString("N")[..12], DateTimeOffset.UtcNow, "SYNTHETIC FIXTURE", [Result()],
            [new(Guid.NewGuid().ToString("N"), "CPU", "TechnicianProvided", true, "Synthetic unit fixture", DateTimeOffset.UtcNow, bytes, hash,
                "NO LIVE WINDOW", [], true, true)], Approved(), ["UNKNOWN fixture preserved"]);
    }
    private static string Temp() => Path.Combine(Path.GetTempPath(), "LaptopSpecs-V2-Tests", Guid.NewGuid().ToString("N"));

    [Fact] public void VersionedCollectorContractPreservesPartialObservations()
    {
        var result = CollectorContract.Parse(JsonSerializer.Serialize(Result()), "Cpu", "fixture");
        Assert.Equal("Partial", result.Status); Assert.Equal("SYNTHETIC CPU", result.Observations.GetProperty("Model").GetString());
        Assert.Equal(JsonValueKind.Null, result.Observations.GetProperty("Unknown").ValueKind);
    }
    [Theory] [InlineData("{}")] [InlineData("not json")] [InlineData("[]")]
    public void MalformedContractsFail(string text) => Assert.ThrowsAny<Exception>(() => CollectorContract.Parse(text, "Cpu", "fixture"));
    [Fact] public void DifferentNonceAndSchemaFail()
    {
        Assert.Throws<InvalidDataException>(() => CollectorContract.Parse(JsonSerializer.Serialize(Result("other")), "Cpu", "fixture"));
        Assert.Throws<InvalidDataException>(() => CollectorContract.Parse(JsonSerializer.Serialize(Result() with { SchemaVersion = 2 }), "Cpu", "fixture"));
    }
    [Theory] [InlineData("../escape")] [InlineData("folder/../escape")] [InlineData("C:\\outside")]
    public void WorkspaceEscapeFails(string path) => Assert.Throws<IOException>(() => SafePaths.Child(Temp(), path));
    [Fact] public void RelativePathsSupportSpacesAndUnicode()
    {
        var root = Temp(); Assert.StartsWith(root, SafePaths.Child(root, "USB path 检/inspection.json"));
    }
    [Fact] public void ApprovalsWorkInBothOrdersAndHaveScopedInvalidation()
    {
        var state = new ApprovalState { FinalAuthorized = true }; state.UnresolvedAcknowledged = true;
        Assert.True(state.FinalAuthorized); Assert.True(state.UnresolvedAcknowledged);
        state.SpecificationsReviewed = true; state.PrivacyPlanApproved = true; state.EvidenceChanged();
        Assert.True(state.SpecificationsReviewed); Assert.True(state.UnresolvedAcknowledged); Assert.False(state.FinalAuthorized); Assert.False(state.PrivacyPlanApproved);
        state.PrivacyPlanApproved = true; state.FactsChanged(); Assert.True(state.PrivacyPlanApproved); Assert.False(state.SpecificationsReviewed);
    }
    [Fact] public void SensitiveRetentionNeedsImageReview()
    {
        var snapshot = Snapshot(); var image = snapshot.Evidence[0] with { PrivacyReviewed = false };
        Assert.Contains("Review each retained image", snapshot.Approval.Blocker(false, true, [image]));
        Assert.NotNull(snapshot.Approval.Blocker(true, true, snapshot.Evidence));
    }
    [Fact] public void PngDecodingAndHashAreIndependent()
    {
        var bytes = Png(); Assert.Equal(320, PngVerifier.Verify(bytes).Width);
        Assert.Throws<InvalidDataException>(() => PngVerifier.Verify([1, 2, 3]));
        Assert.Equal(64, PngVerifier.Verify(bytes).Hash.Length);
    }
    [Fact] public void ExplicitImportKeepsTechnicianProvenanceAndStartsExcluded()
    {
        var folder = Temp(); Directory.CreateDirectory(folder); var path = Path.Combine(folder, "chosen.png"); File.WriteAllBytes(path, Png());
        var evidence = PngVerifier.Import(path, "GPU"); Assert.Equal("TechnicianProvided", evidence.Kind); Assert.False(evidence.Retain); Assert.False(evidence.PrivacyReviewed); Assert.Contains("chosen.png", evidence.IdentityProof);
    }
    [Fact] public async Task SaveVerifiesThenDetectsTamperingAndUntrackedFiles()
    {
        var result = await ReportWriter.SaveAsync(Temp(), Snapshot(), null, default);
        ReportWriter.Verify(result.Folder);
        var json = File.ReadAllText(Path.Combine(result.Folder, "Inspection.json"));
        Assert.Contains("NOT VERIFIED", json); Assert.Contains("UNKNOWN fixture", json); Assert.Contains("TechnicianProvided", json);
        File.WriteAllText(Path.Combine(result.Folder, "untracked.txt"), "fixture"); Assert.Throws<InvalidDataException>(() => ReportWriter.Verify(result.Folder));
        File.Delete(Path.Combine(result.Folder, "untracked.txt")); File.AppendAllText(Path.Combine(result.Folder, "Laptop Specifications.txt"), "tampered");
        Assert.Throws<InvalidDataException>(() => ReportWriter.Verify(result.Folder));
    }
    [Fact] public async Task UnapprovedSaveAndDuplicateSaveAreRejected()
    {
        var snapshot = Snapshot(); var root = Temp(); snapshot.Approval.FinalAuthorized = false;
        await Assert.ThrowsAsync<InvalidOperationException>(() => ReportWriter.SaveAsync(root, snapshot, null, default));
        snapshot.Approval.FinalAuthorized = true; await ReportWriter.SaveAsync(root, snapshot, null, default);
        await Assert.ThrowsAsync<IOException>(() => ReportWriter.SaveAsync(root, snapshot, null, default));
        Assert.Single(Directory.GetDirectories(root), p => !Path.GetFileName(p).StartsWith("INCOMPLETE-"));
    }
    [Fact] public async Task CancellationPreservesIncompleteStageWithoutPublishing()
    {
        var root = Temp(); using var stop = new CancellationTokenSource();
        var progress = new InlineProgress(s => { if (s == "Hashing report artifacts") stop.Cancel(); });
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => ReportWriter.SaveAsync(root, Snapshot(), progress, stop.Token));
        Assert.All(Directory.GetDirectories(root), p => Assert.StartsWith("INCOMPLETE-", Path.GetFileName(p)));
        Assert.NotEmpty(Directory.GetFiles(root, "Inspection.json", SearchOption.AllDirectories));
    }
    [Fact] public async Task AChangedEvidenceHashCannotBeSaved()
    {
        var snapshot = Snapshot(); snapshot.Evidence[0].Png[20] ^= 1;
        await Assert.ThrowsAnyAsync<Exception>(() => ReportWriter.SaveAsync(Temp(), snapshot, null, default));
    }
    [Fact] public async Task ExistingFileIsNeverOverwrittenAsADestination()
    {
        var root = Temp(); Directory.CreateDirectory(root); var file = Path.Combine(root, "blocked"); File.WriteAllText(file, "preserve");
        await Assert.ThrowsAnyAsync<IOException>(() => ReportWriter.SaveAsync(file, Snapshot(), null, default));
        Assert.Equal("preserve", File.ReadAllText(file));
    }
    [Fact] public async Task UntrackedPngNeedsAnExplicitUnchangedExclusion()
    {
        var workspace = Temp(); Directory.CreateDirectory(workspace); var file = Path.Combine(workspace, "manually-chosen.png"); File.WriteAllBytes(file, Png());
        var snapshot = Snapshot() with { SourceWorkspace = workspace };
        await Assert.ThrowsAsync<InvalidDataException>(() => ReportWriter.SaveAsync(Temp(), snapshot, null, default));
        var exclusions = UntrackedEvidence.Inventory(workspace);
        var saved = await ReportWriter.SaveAsync(Temp(), snapshot with { ReviewedUntrackedExclusions = exclusions }, null, default);
        Assert.True(File.Exists(file)); Assert.Contains("manually-chosen.png", File.ReadAllText(Path.Combine(saved.Folder, "Inspection.json")));
        File.AppendAllText(file, "changed"); Assert.Throws<InvalidDataException>(() => UntrackedEvidence.VerifyExclusions(workspace, exclusions));
    }
    [Fact] public void ImportRequiresASpecificEvidenceCategory()
        => Assert.Throws<ArgumentException>(() => PngVerifier.Import("unused", "Final Report"));
    private sealed class InlineProgress(Action<string> callback) : IProgress<string> { public void Report(string value) => callback(value); }
}
