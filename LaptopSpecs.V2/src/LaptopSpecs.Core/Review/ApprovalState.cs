using LaptopSpecs.Core.Evidence;

namespace LaptopSpecs.Core.Review;

public sealed class ApprovalState
{
    public bool SpecificationsReviewed { get; set; }
    public bool UnresolvedAcknowledged { get; set; }
    public bool PrivacyPlanApproved { get; set; }
    public bool FinalAuthorized { get; set; }
    public bool SpecificationOnlyAcknowledged { get; set; }
    public void FactsChanged() { SpecificationsReviewed = false; UnresolvedAcknowledged = false; FinalAuthorized = false; }
    public void EvidenceChanged() { PrivacyPlanApproved = false; FinalAuthorized = false; SpecificationOnlyAcknowledged = false; }
    public string? Blocker(bool busy, bool hasResults, IReadOnlyList<EvidenceRecord> evidence)
    {
        if (busy) return "Wait for or cancel the current operation.";
        if (!hasResults) return "Collect hardware before saving.";
        if (!SpecificationsReviewed) return "Review the collected specifications.";
        if (!UnresolvedAcknowledged) return "Acknowledge unresolved items and unavailable alpha features.";
        if (!evidence.Any(e => e.Retain) && !SpecificationOnlyAcknowledged) return "Zero screenshots selected. Select reviewed evidence or explicitly acknowledge a specification-only report.";
        if (evidence.Any(e => e.Retain && !e.PrivacyReviewed)) return "Review each retained image for private content.";
        if (!PrivacyPlanApproved) return "Approve the explicit evidence retention and exclusion decisions.";
        if (!FinalAuthorized) return "Authorize this inspection for saving.";
        return null;
    }
}
