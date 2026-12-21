using System.Text.Json;

namespace LaptopSpecs.Core.Evidence;

/// <summary>Presentation metadata never promotes capture verification or privacy approval.</summary>
public sealed record EvidencePage(int Number, int Count, string Role)
{
    public string Caption => Role + (Number > 0 ? $" — page {Number}/{Count}" : "");
}

public static class EvidencePresentation
{
    public static EvidencePage Page(EvidenceRecord record)
    {
        if (record.Category != "Remote Management" || record.Kind != "GenuineWindowsUtility") return new(0,0,"");
        try
        {
            using var doc=JsonDocument.Parse(record.IdentityProof);var p=doc.RootElement;
            if (!p.TryGetProperty("Page",out var number) || !number.TryGetInt32(out var n) ||
                !p.TryGetProperty("PageCount",out var count) || !count.TryGetInt32(out var total) || n<1 || n>total || total>64)
                return new(0,0,"Unclassified console evidence");
            var role=p.TryGetProperty("PageRole",out var r)?r.GetString():null;
            return new(n,total,role switch {
                "PrimaryRegistration" when n==1 => "Primary registration",
                "AdditionalRegistration" => "Additional registration",
                "SupplementalDiagnostics" => "Supplemental diagnostics",
                // Historical images are not rewritten or claimed to have the new combined layout.
                null when n==1 => "Registration start (legacy layout)",
                null => "Additional console output (legacy layout)",
                _ => "Unclassified console evidence" });
        }
        catch (Exception e) when(e is JsonException or InvalidOperationException) {return new(0,0,"Unclassified console evidence");}
    }
    public static int Priority(EvidenceRecord record) => Page(record).Role switch {
        "Primary registration" or "Registration start (legacy layout)" => 0,
        "Additional registration" => 1,"Supplemental diagnostics" => 3,_=>2};
    public static IEnumerable<EvidenceRecord> Order(IEnumerable<EvidenceRecord> records) => records
        .OrderBy(Priority).ThenBy(r=>Page(r).Number).ThenByDescending(r=>r.CapturedUtc).ThenBy(r=>r.Id,StringComparer.Ordinal);
    public static EvidenceRecord? Preferred(IEnumerable<EvidenceRecord> records) => Order(records).FirstOrDefault();
}
