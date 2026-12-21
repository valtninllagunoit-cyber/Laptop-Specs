using System.Security.Cryptography;
using System.Windows.Media.Imaging;

namespace LaptopSpecs.Core.Evidence;

public sealed record StageResult(string Stage, double Seconds);
public sealed record EvidenceRecord(string Id, string Category, string Kind, bool Sensitive, string CaptureMethod,
    DateTimeOffset CapturedUtc, byte[] Png, string SHA256, string IdentityProof, StageResult[] Stages,
    bool Retain = false, bool PrivacyReviewed = false, string ExclusionReason = "Awaiting technician retention decision",
    string? DeviceId = null, string VerificationMode = "Automatic", string? DeviceLabel = null,
    string RecoveryStatus = "Original", string PrivacyClassification = "Sensitive — unreviewed",
    // Alpha 5.1: "Alternative" marks genuine evidence from a fallback utility when the primary page was unavailable or
    // failed; Explanation is shown beside the image (never drawn on it).
    string EvidenceRole = "Primary", string? Explanation = null);

public static class PngVerifier
{
    public static (string Hash, int Width, int Height) Verify(byte[] bytes)
    {
        ReadOnlySpan<byte> signature = [137, 80, 78, 71, 13, 10, 26, 10];
        if (bytes.Length < 32 || bytes.Length > 64 * 1024 * 1024 || !bytes.AsSpan(0, 8).SequenceEqual(signature))
            throw new InvalidDataException("Invalid PNG signature or size");
        using var stream = new MemoryStream(bytes, false);
        var decoder = new PngBitmapDecoder(stream, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad);
        var image = decoder.Frames[0];
        if (image.PixelWidth < 100 || image.PixelHeight < 80 || (long)image.PixelWidth * image.PixelHeight > 30_000_000)
            throw new InvalidDataException("PNG dimensions outside evidence limits");
        return (Convert.ToHexString(SHA256.HashData(bytes)), image.PixelWidth, image.PixelHeight);
    }

    public static EvidenceRecord Import(string path, string category)
    {
        if (!new[] { "System Information", "CPU", "Memory", "Storage", "GPU", "Display", "Battery", "Windows Version", "Windows Activation", "Remote Management" }.Contains(category))
            throw new ArgumentException("Select a specific hardware or utility evidence category before import");
        var info = new FileInfo(path);
        if (info.Length > 64 * 1024 * 1024) throw new InvalidDataException("Import exceeds evidence size limit");
        var bytes = File.ReadAllBytes(path);
        var facts = Verify(bytes);
        return new(Guid.NewGuid().ToString("N"), category, "TechnicianProvided", true, "Explicit PNG import", DateTimeOffset.UtcNow,
            bytes, facts.Hash, "Unverified utility/page identity; original filename: " + info.Name, []);
    }
}
