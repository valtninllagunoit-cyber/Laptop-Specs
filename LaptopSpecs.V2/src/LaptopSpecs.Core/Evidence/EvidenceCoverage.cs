namespace LaptopSpecs.Core.Evidence;

public sealed record TargetEvidence(string Label, string Category, string State, string Detail);

/// <summary>Alpha 5.1: what a planned evidence target ended with. Primary and alternative coverage are reported separately.</summary>
public enum EvidenceState { Captured, AlternativeEvidence, Unavailable, NotApplicable, CaptureFailed, RequiresVerification }

/// <summary>
/// One classification shared by the gallery, review dialog, Retry Missing, HTML, JSON, AI summary, Copy Specs, journal,
/// performance summary and save confirmation, so no surface can disagree with another.
/// </summary>
public static class EvidenceCoverage
{
    /// <summary>Worker reason prefix for a page this Windows installation cannot show (a property of drivers or hardware,
    /// not a navigation fault). Never retried automatically.</summary>
    public const string UnavailablePrefix = "CAPABILITY UNAVAILABLE:";
    public const string AlternativeRole = "Alternative";
    public const string AlternativeFailureMarker = "Alternative evidence (";

    public static string Label(EvidenceState state) => state switch
    {
        EvidenceState.Captured => "Captured",
        EvidenceState.AlternativeEvidence => "Alternative Evidence",
        EvidenceState.Unavailable => "Unavailable",
        EvidenceState.NotApplicable => "Not Applicable",
        EvidenceState.CaptureFailed => "Capture Failed",
        _ => "Requires Verification"
    };

    /// <summary>True when the reason proves the primary page cannot exist here and no alternative remains worth retrying.</summary>
    public static bool IsCapabilityUnavailable(string? reason)
    {
        if (string.IsNullOrWhiteSpace(reason)) return false;
        // Alpha 5.0 wording for the generic-driver GPU case, kept so earlier reports classify the same way.
        bool primary = reason.StartsWith(UnavailablePrefix, StringComparison.Ordinal) ||
            reason.StartsWith("NOT SUPPORTED: Task Manager shows no GPU performance page", StringComparison.Ordinal);
        if (!primary) return false;
        int alternative = reason.IndexOf(AlternativeFailureMarker, StringComparison.Ordinal);
        // An alternative that failed for a transient reason stays retryable; one the system cannot offer does not.
        return alternative < 0 || reason.IndexOf("NOT SUPPORTED:", alternative, StringComparison.Ordinal) >= 0;
    }

    public static bool IsAlternative(EvidenceRecord record) => record.EvidenceRole == AlternativeRole;

    /// <summary>Alpha 5.2: the processor row an automatic System Information image shows, when it names the collected CPU.
    /// That image is then shared (not duplicated) as alternative processor-identification evidence for the CPU target.</summary>
    public static string? SharedProcessor(IEnumerable<EvidenceRecord> records, string? cpuName)
    {
        var want = Normalize(cpuName);
        if (want.Length < 6) return null;
        foreach (var r in records.Reverse())
        {
            if (r.Category != "System Information" || r.Kind != "GenuineWindowsUtility" || r.VerificationMode != "Automatic" || IsAlternative(r)) continue;
            try
            {
                using var doc = System.Text.Json.JsonDocument.Parse(r.IdentityProof);
                if (doc.RootElement.TryGetProperty("ProcessorShown", out var shown) && shown.ValueKind == System.Text.Json.JsonValueKind.String &&
                    Normalize(shown.GetString()) is { Length: > 0 } row && row.StartsWith(want, StringComparison.OrdinalIgnoreCase) && row.Length <= 200)
                    return shown.GetString()!.Trim();
            }
            catch (System.Text.Json.JsonException) { }
        }
        return null;
    }
    private static string Normalize(string? text) => System.Text.RegularExpressions.Regex.Replace(text ?? "", @"\s+", " ").Trim();

    /// <summary>Alpha 5.2: what the shared System Information image proves for the CPU target, and what it does not.</summary>
    public static string SharedProcessorExplanation(string processor, string? primaryReason) =>
        "Processor identification shown in the System Information image: " + processor + ". That image is shared with System Information; " +
        "it does not show CPU performance or prove the processor works. Task Manager CPU page was not captured" +
        (string.IsNullOrWhiteSpace(primaryReason) ? "." : ": " + ShortReason(primaryReason));

    public static string? CpuName(CaptureTarget target) =>
        target.Context.TryGetValue("CPUName", out var name) ? Convert.ToString(name) : null;

    /// <summary>Classifies one planned target from its matching records and latest attempt outcome.</summary>
    public static EvidenceState Classify(IEnumerable<EvidenceRecord> matching, CaptureOutcome? latest, bool notApplicable = false, string? sharedAlternative = null)
    {
        var records = matching.ToArray();
        if (records.Any(r => r.Kind == "GenuineWindowsUtility" && !IsAlternative(r) && r.VerificationMode == "Automatic")) return EvidenceState.Captured;
        if (records.Any(r => r.Kind == "GenuineWindowsUtility" && !IsAlternative(r))) return EvidenceState.RequiresVerification;
        if (records.Any(r => r.Kind == "GenuineWindowsUtility" && IsAlternative(r))) return EvidenceState.AlternativeEvidence;
        if (records.Length > 0) return EvidenceState.RequiresVerification; // imported or otherwise unverified pixels
        if (sharedAlternative is not null) return EvidenceState.AlternativeEvidence;
        if (notApplicable) return EvidenceState.NotApplicable;
        if (latest is not null && IsCapabilityUnavailable(latest.Reason)) return EvidenceState.Unavailable;
        return EvidenceState.CaptureFailed;
    }

    /// <summary>Primary and alternative coverage, never merged into one "captured" number.</summary>
    public static string Summary(IReadOnlyCollection<EvidenceState> states)
    {
        if (states.Count == 0) return "No planned evidence targets";
        int Count(EvidenceState s) => states.Count(x => x == s);
        var parts = new List<string> { $"Primary evidence {Count(EvidenceState.Captured)}/{states.Count}" };
        foreach (var state in new[] { EvidenceState.AlternativeEvidence, EvidenceState.RequiresVerification, EvidenceState.Unavailable,
                     EvidenceState.NotApplicable, EvidenceState.CaptureFailed })
            if (Count(state) > 0) parts.Add($"{Label(state)} {Count(state)}");
        return string.Join(" · ", parts);
    }

    /// <summary>Per-target report lines from retained evidence and attempt outcomes. A genuine image the technician chose
    /// not to retain is reported as excluded, never as a capture failure.</summary>
    public static TargetEvidence[] ForReport(IEnumerable<CaptureTarget> targets, IEnumerable<EvidenceRecord> evidence, IEnumerable<CaptureOutcome>? outcomes)
    {
        var all = evidence.ToArray(); var attempts = outcomes?.ToArray() ?? [];
        return targets.Select(t =>
        {
            bool Same(EvidenceRecord e) => e.DeviceId == t.Id && e.Category == t.Category;
            var kept = all.Where(e => e.Retain && Same(e)).ToArray();
            var latest = attempts.LastOrDefault(o => o.TargetId == t.Id);
            var shared = t.Category == "CPU" ? SharedProcessor(all.Where(e => e.Retain), CpuName(t)) : null;
            var state = Classify(kept, latest, sharedAlternative: shared);
            if (state == EvidenceState.CaptureFailed && all.Any(e => !e.Retain && Same(e) && e.Kind == "GenuineWindowsUtility"))
                return new TargetEvidence(t.Label, t.Category, "Excluded", "Genuine screenshot captured but not included in this report");
            var detail = state switch
            {
                EvidenceState.AlternativeEvidence => kept.FirstOrDefault(IsAlternative)?.Explanation ??
                    (shared is not null ? SharedProcessorExplanation(shared, latest?.Reason) : "Alternative utility screenshot"),
                EvidenceState.Captured => "Primary utility screenshot",
                EvidenceState.RequiresVerification => "Technician-assisted or imported image; review before relying on it",
                _ => latest is null ? "No capture attempt recorded" : ShortReason(latest.Reason)
            };
            return new TargetEvidence(t.Label, t.Category, Label(state), detail);
        }).ToArray();
    }

    public static string Summary(IEnumerable<TargetEvidence> rows)
    {
        var list = rows.ToArray();
        if (list.Length == 0) return "No planned evidence targets";
        var parts = new List<string> { $"Primary evidence {list.Count(r => r.State == "Captured")}/{list.Length}" };
        foreach (var state in new[] { "Alternative Evidence", "Requires Verification", "Excluded", "Unavailable", "Not Applicable", "Capture Failed" })
            if (list.Count(r => r.State == state) is > 0 and var n) parts.Add($"{state} {n}");
        return string.Join(" · ", parts);
    }

    /// <summary>A short reason for a card, without the machine prefix.</summary>
    public static string ShortReason(string? reason)
    {
        if (string.IsNullOrWhiteSpace(reason)) return "";
        var text = reason.StartsWith(UnavailablePrefix, StringComparison.Ordinal) ? reason[UnavailablePrefix.Length..].Trim() : reason.Trim();
        int stop = text.IndexOf(". ", StringComparison.Ordinal);
        return stop > 0 && stop < 160 ? text[..(stop + 1)] : text.Length > 160 ? text[..157] + "…" : text;
    }
}
