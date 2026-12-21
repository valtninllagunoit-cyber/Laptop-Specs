using System.Text.Json;
using System.Text.RegularExpressions;
using LaptopSpecs.Core.Reporting;
using static LaptopSpecs.Core.Reporting.ComputerProfile;

namespace LaptopSpecs.Core.Diagnostics;

// Alpha 5.1: State carries the shared evidence state label (Captured, Alternative Evidence, Unavailable, …). Older callers
// that pass only Captured keep their meaning: true is Captured, false is Capture Failed.
public record TargetCoverage(string Id,string Category,bool Captured,string? State=null);

// Export an allowlisted view. Never copy raw commands, paths, device IDs or error text.
internal static class PerformanceDigest
{
    private static string Category(string s)=>s switch{
        "Identity" or "Cpu" or "CPU" or "Graphics" or "Display" or "GPU" or "Battery" or "Management" or "Windows" or
        "Storage" or "Memory" or "System Information" or "Remote Management" or "Windows Activation" or "Windows Version" or
        "Hardware" or "Inspection" or "Report"=>s,_=>"Other"};
    private static string Clean(string s)=>Regex.IsMatch(s,@"(?i)\b(?:credential|secret|token|authorization|login|user|key|email|domain|sid)\b|[^\p{L}\p{N} .()®™+,_-]|\w{25,}")?"Unknown":Safe(s);
    private static string Stage(DiagnosticEvent e)=>e.Stage switch {
        "Provider" when e.Provider is "Embedded OEM presence" or "Windows activation"=>e.Provider,
        "Provider" or "Attempt" or "Specification collection" or "Collection" or "Automatic critical path" or "Automatic evidence batch"
        or "Output volume verification" or "Package verification" or "Startup" or "Window cleanup" or "Foreground" or "Background save"
        or "Save through recovery checkpoint" or "Report rendering and text writes" or "Commit and final report read-back"
        or "Staged report read-back" or "Dashboard operation" or "Thumbnail including queue" or "License comparison"
        or "PowerShell start to verified connection" or "Worker runtime initialization"=>e.Stage,_=>"Substep"};
    private static string Outcome(DiagnosticEvent e)=>PerformanceJournal.State(e) switch{
        "Failed" or "Partial" or "Unavailable" or "Cancelled" or "Empty" or "Verified" or "Finished" or "Completed" or "Captured" or "Complete"=>e.State,
        "Timed out"=>"Timed out",_=>"Other"};
    private static string Reason(DiagnosticEvent e){
        bool Has(string term)=>e.Reason.Contains(term,StringComparison.OrdinalIgnoreCase);
        if(Outcome(e)=="Timed out")return "deadline";
        if(e.State=="Cancelled")return "cancelled";
        if(Has("sidebar")||Has("identity"))return "identity check";
        if(Has("privacy"))return "privacy check";
        if(Has("navigation")||Has("page"))return "navigation";
        if(Has("media")||Has("volume"))return "output media";
        if(Has("cancel"))return "cancelled";
        var failure=FailureTaxonomy.Classify(e.State,e.Reason);
        return failure=="unclassified"?"see private timeline":failure;
    }

    public static (string Markdown,string Json) Render(string id,string version,ComputerProfile profile,List<DiagnosticEvent> events,
        TargetCoverage[]? targets,string[]? unresolved)
    {
        var build=Regex.Match(version,@"(?i)\+([0-9a-f]{8})(?:\b|$)").Groups[1].Value;
        var release=Regex.Match(version,@"(?i)\b(?:v)?[0-9]+\.[0-9]+\.[0-9]+(?: Alpha [0-9.]+)?").Value;
        var cpu=Rows(profile.Data("Cpu"),"Processors").FirstOrDefault();
        var os=Field(profile.Data("Windows"),"OS");
        var ram=Number(profile.Data("Memory"),"InstalledBytes");
        var hardware=new {Computer=Clean(profile.Model),CPU=Clean(SafeCpu(Text(cpu,"Name"))),RamBytes=ram>0?(long?)ram:null,
            Windows=Clean(Text(os,"Caption")),Version=Clean(Text(os,"Version")),Build=Clean(Text(os,"BuildNumber"))};
        var plan=(targets??[]).GroupBy(t=>t.Category).SelectMany(g=>g.Select((t,index)=>new {t.Id,Label=Category(t.Category)+" #"+(index+1),t.Captured,
            State=t.State is "Captured" or "Alternative Evidence" or "Unavailable" or "Not Applicable" or "Capture Failed" or "Requires Verification"?t.State:t.Captured?"Captured":"Capture Failed"})).ToArray();
        var unknown=(unresolved??[]).Select(Category).Distinct().ToArray();
        var missing=plan.Where(t=>t.State=="Capture Failed").Select(t=>t.Label).ToArray();
        var states=plan.Select(t=>t.Label+" · "+t.State).ToArray();
        var terminal=events.Where(e=>e.State!="Started").ToArray();
        DiagnosticEvent? Last(string name)=>events.LastOrDefault(e=>e.Stage==name);
        double? Time(string name)=>Last(name) is {State:not "Started"} e?e.Seconds:null;
        string Status(string name)=>Last(name) is {} e ? e.State=="Started"?"Pending":Outcome(e):"Unavailable";
        var measurements=new Dictionary<string,double?>{
            ["Automatic collection"]=Time("Automatic critical path"),["Startup"]=Time("Startup"),["Package verification"]=Time("Package verification"),
            ["Last output volume check"]=Time("Output volume verification"),["Initial discovery"]=terminal.FirstOrDefault(e=>e.Stage=="Collection" && e.Mode=="Automatic")?.Seconds,
            ["Initial screenshots"]=terminal.FirstOrDefault(e=>e.Stage=="Automatic evidence batch" && e.Mode=="Automatic")?.Seconds,
            ["Window cleanup"]=Time("Window cleanup"),["Foreground request"]=Time("Foreground"),
            ["Report generation"]=Time("Report rendering and text writes"),["Report saving"]=Time("Background save")};
        // Alpha 4.7: launcher-to-dashboard stages. User waits (UAC, consent) are labelled, never counted as processing.
        var startup=terminal.Where(e=>e.Category=="Startup").Select(e=>$"{e.Stage} · {e.State} · {e.Seconds:0.000} s"+(e.CriticalPath==false?" · user wait":"")).ToArray();
        string Describe(DiagnosticEvent e){
            string name=plan.FirstOrDefault(p=>p.Id==e.TargetId)?.Label??Category(e.Category);
            return $"{name} · {Stage(e)} · attempt {e.AttemptNumber?.ToString()??"–"} · {Outcome(e)} · {e.Seconds:0.000} s";
        }
        var slow=PerformanceJournal.Slowest(terminal).Select(Describe).ToArray();
        var operationData=terminal.Where(e=>e.Stage is "Attempt" or "Specification collection" or "Provider" or "Background save" or "Automatic critical path")
            .Select(e=>new {Operation=Stage(e),Category=Category(e.Category),Target=plan.FirstOrDefault(p=>p.Id==e.TargetId)?.Label,
                e.StartUtc,e.FinishUtc,e.Seconds,e.AttemptNumber,e.TimeoutSeconds,e.UsedFallback,e.CriticalPath,State=Outcome(e),
                Cause=Outcome(e) is "Failed" or "Partial" or "Cancelled" or "Unavailable" or "Timed out"?Reason(e):null});
        var failures=terminal.Where(e=>Outcome(e) is "Failed" or "Unavailable" or "Partial" or "Cancelled" or "Timed out").Select(e=>Describe(e)+" · "+Reason(e)).ToArray();
        var retries=events.Where(e=>e.Stage is "Attempt" or "Specification collection" && e.State=="Started" && (e.Mode=="Retry"||e.AttemptNumber>1))
            .Select(e=>Category(e.Category)+" · "+Stage(e)+" · "+Reason(e)).ToArray();
        var deadlines=terminal.Where(e=>Outcome(e)=="Timed out").Select(e=>Describe(e)+(e.TimeoutSeconds is double timeout?$" · budget {timeout} s":"")).ToArray();
        var pending=events.Where(e=>e.State=="Started" && e.Stage is "Attempt" or "Specification collection" or "Background save" &&
            !terminal.Any(t=>t.OperationId==e.OperationId && t.Stage==e.Stage)).Select(e=>Category(e.Category)+" · "+Stage(e)).ToArray();
        // Primary and alternative coverage are reported separately; an alternative image never counts as the primary page.
        string Others(){var parts=new[]{"Alternative Evidence","Requires Verification","Unavailable","Not Applicable","Capture Failed"}
            .Select(s=>(s,n:plan.Count(t=>t.State==s))).Where(x=>x.n>0).Select(x=>$"{x.s} {x.n}");return string.Concat(parts.Select(p=>" · "+p));}
        var primary=plan.Count(t=>t.State=="Captured");
        var coverage=plan.Length==0?"Plan unavailable":$"Primary evidence {primary}/{plan.Length} planned targets"+Others();
        var integrity=$"Package {Status("Package verification")} · volume {Status("Output volume verification")} · report {Status("Background save")}";
        var limitations="Nested and parallel intervals overlap. Startup excludes UAC; the startup timeline lists UAC and consent as user waits. Missing times are unavailable. Target coverage excludes unknown devices and precedes retention. Interrupted work can lack a terminal event.";
        var possible=slow.Length==0?"Insufficient measurements.":"Investigate "+slow[0]+". Elapsed time alone cannot establish the cause.";
        var json=JsonSerializer.Serialize(new {Application=release,Build=build,InspectionId=id,Hardware=hardware,Seconds=measurements,
            AutomaticState=Status("Automatic critical path"),Slowest=slow,Failures=failures,Retries=retries,TimeoutEvents=deadlines,Unfinished=pending,
            Coverage=coverage,PrimaryCaptured=plan.Count(t=>t.State=="Captured"),AlternativeEvidence=plan.Count(t=>t.State=="Alternative Evidence"),
            Targets=plan.Select(t=>new{t.Label,t.Captured,t.State}),Missing=missing,UnresolvedDiscovery=unknown,
            StartupTimeline=startup,Integrity=integrity,PotentialBottleneck=possible,Limitations=limitations,Operations=operationData},new JsonSerializerOptions{WriteIndented=true});
        var lines=new List<string>{"# Laptop Specs "+release+" · "+(build.Length>0?build:"unversioned"),"",
            $"Inspection {id} · {hardware.Computer} · {hardware.CPU} · "+(ram>0?$"{ram/1073741824d:0.#} GiB RAM":"RAM unavailable"),
            $"{hardware.Windows} · {hardware.Version} · build {hardware.Build}","",integrity,"",coverage,
            "","## Measured time · "+Status("Automatic critical path"),""};
        lines.AddRange(measurements.Select(m=>"- "+m.Key+" · "+(m.Value is double seconds?$"{seconds:0.000} s":"unavailable")));
        void Section(string title,string[] items){lines.AddRange(["","## "+title,""]);if(items.Length==0)lines.Add("None recorded.");else lines.AddRange(items.Select(i=>"- "+i));}
        Section("Startup timeline",startup); Section("Slowest operations",slow); Section("Failures and partial results",failures);Section("Retries",retries);
        Section("Timeout events",deadlines);Section("Unfinished operations",pending);Section("Evidence states",states);Section("Missing screenshots",missing);Section("Unresolved discovery",unknown);
        lines.AddRange(["","## Potential bottleneck","",possible,"",limitations]);
        return (string.Join(Environment.NewLine,lines),json);
    }
}
