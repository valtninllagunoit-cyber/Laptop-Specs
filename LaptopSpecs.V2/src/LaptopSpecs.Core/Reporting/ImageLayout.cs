using System.Text.RegularExpressions;
using LaptopSpecs.Core.Evidence;

namespace LaptopSpecs.Core.Reporting;

public static class ImageLayout
{
    public static readonly IReadOnlyList<string> Categories = Array.AsReadOnly(new[] {
        "System Information", "CPU", "Memory", "Storage", "GPU", "Display", "Battery",
        "Windows Version", "Windows Activation", "Remote Management" });

    public static int Rank(string category)
    {
        for (int i = 0; i < Categories.Count; i++)
            if (Categories[i] == category) return i;
        return Categories.Count;
    }

    public static IEnumerable<EvidenceRecord> Ordered(IEnumerable<EvidenceRecord> records) =>
        records.OrderBy(r => Rank(r.Category)).ThenBy(r => r.DeviceLabel, StringComparer.OrdinalIgnoreCase)
            .ThenBy(EvidencePresentation.Priority).ThenBy(r => EvidencePresentation.Page(r).Number)
            .ThenBy(r => r.CapturedUtc).ThenBy(r => r.Id, StringComparer.Ordinal);

    public static string FileName(int position, EvidenceRecord image)
    {
        // Alpha 5.2: user-facing name; the category id is unchanged.
        string title = image.Category == "Windows Activation" ? ActivationReview.DisplayName : image.Category;
        if (image.Category is "GPU" or "Display" or "Storage" && image.DeviceLabel != image.Category)
            title += "-" + image.DeviceLabel;
        if (EvidencePresentation.Page(image) is { Number: > 1 } page) title += "-Page-" + page.Number;
        var slug = Regex.Replace(title, @"[^\p{L}\p{Nd}]+", "-").Trim('-');
        if (slug.Length == 0) slug = "Image";
        if (slug.Length > 64) slug = slug[..64].TrimEnd('-');
        // Alpha 5.1: alternative evidence is named as such, so a saved file cannot be mistaken for the primary page.
        var suffix = image.Kind switch { "GenuineWindowsUtility" when image.EvidenceRole == "Alternative" => "-Alternative",
            "GenuineWindowsUtility" => "", "RedactedDerivative" => "-Redacted", _ => "-Imported" };
        return $"{position:D2}-{slug}{suffix}.png";
    }
}
