namespace LaptopSpecs.Core.Diagnostics;

// Stable failure classes for shareable diagnostics. Classification reads only the already-sanitized
// reason and terminal state, so older Alpha timelines can be replayed through it unchanged.
public static class FailureTaxonomy
{
    public static readonly string[] Classes=["target-not-detected","launch-failure","window-not-found","incorrect-window","incorrect-page",
        "element-unavailable","readiness-timeout","identity-mismatch","acquisition-failure","image-validation","privacy-rejection",
        "staging-failure","cancellation","deadline","unclassified"];

    public static string Classify(string state,string reason)
    {
        bool Has(params string[] terms)=>terms.Any(t=>reason.Contains(t,StringComparison.OrdinalIgnoreCase));
        if(state=="Cancelled" || Has("cancel")) return "cancellation";
        if(state=="Timeout") return "deadline";
        if(Has("privacy","sensitive","account")) return "privacy-rejection";
        if(Has("No unique display option","does not match the requested screen","display does not match","not the selected display",
            "adapter differs","desktop mode differs","selector does not show","No unique Settings display","mismatch","does not match the native")) return "identity-mismatch";
        if(Has("did not become stable","not ready","readiness","did not load")) return "readiness-timeout";
        if(Has("chooser is not unique","fields are unavailable","element","pattern","not available on this page")) return "element-unavailable";
        if(Has("wrong page","page verification","navigation","sidebar")) return "incorrect-page";
        if(Has("window changed","changed around capture","not owned","different process","ownership")) return "incorrect-window";
        if(Has("window not found","no window","window was not","not found within")) return "window-not-found";
        if(Has("launch","start process","could not start","Worker unavailable")) return "launch-failure";
        if(Has("not detected","no battery","not present","no supported")) return "target-not-detected";
        if(Has("PNG","image","blank","dimensions","pixels")) return "image-validation";
        if(Has("PrintWindow","capture failed","acquisition","bitmap")) return "acquisition-failure";
        if(Has("staging","volume","media","write","disk full","hash")) return "staging-failure";
        return "unclassified";
    }

    // Last worker checkpoint of an operation. "Session timing" shares the operation id but is a
    // supervisor summary written after the failure, not a worker checkpoint.
    public static string? LastCheckpoint(IEnumerable<DiagnosticEvent> events,string operationId)=>
        events.LastOrDefault(e=>e.OperationId==operationId && e.State=="Checkpoint" && e.Stage!="Session timing")?.Stage;
}
