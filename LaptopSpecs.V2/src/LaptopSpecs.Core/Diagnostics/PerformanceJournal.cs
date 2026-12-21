using System.Diagnostics;
using System.Text.Json;
using LaptopSpecs.Core.Infrastructure;
using LaptopSpecs.Core.Reporting;

namespace LaptopSpecs.Core.Diagnostics;

public static class PerformanceJournal
{
    public static string Folder(string root,string id)=>SafePaths.Child(root,"DIAGNOSTICS/"+id);
    public static string Timeline(string root,string id)=>SafePaths.Child(Folder(root,id),"Inspection-Timeline.jsonl");
    public static string State(DiagnosticEvent e)
    {
        if(e.State.Contains("Timeout") || e.Reason.Contains("deadline",StringComparison.OrdinalIgnoreCase) || e.Reason.Contains("timeout",StringComparison.OrdinalIgnoreCase))return "Timed out";
        if(e.State!="Started")return e.State;
        if(e.Mode=="Retry")return "Retrying";
        if(e.Stage.Contains("verification",StringComparison.OrdinalIgnoreCase))return "Waiting for verification";
        return e.Stage switch {"Specification collection"=>"Waiting for hardware provider","Attempt"=>"Waiting for Windows utility","Foreground"=>"Waiting for foreground focus",_=>"Started"};
    }
    public static DiagnosticEvent[] Slowest(IEnumerable<DiagnosticEvent> events)=>events.Where(e=>e.Seconds>0 &&
        e.Stage is "Attempt" or "Specification collection" or "Package verification" or "Background save" or "Provider"
        or "Performance export" or "Recovery checkpoint write" or "Diagnostic timeline write")
        .OrderByDescending(e=>e.Seconds).Take(10).ToArray();

    public static void Export(string root,string id,string version,string screen,CollectorResult[] results,double elapsed,DiagnosticEvent[]? previews=null,
        TargetCoverage[]? targets=null,string[]? unresolved=null)
    {
        var folder=Folder(root,id);
        var events=new List<DiagnosticEvent>();
        // Alpha 5.0: read inside the journal's gate with read/write sharing; a concurrent append can no longer fail.
        foreach(string line in CaptureJournal.ReadTimelineLinesAsync(root,id).GetAwaiter().GetResult()){
            try{using var json=JsonDocument.Parse(line);
                if(json.RootElement.GetProperty("Event").Deserialize<DiagnosticEvent>() is {} e) events.Add(e);}
            catch(Exception ex)when(ex is JsonException or InvalidOperationException or KeyNotFoundException){ /* preserve interrupted tail */ }
        }
        if(previews!=null)events.AddRange(previews);
        var profile=new ComputerProfile(results);
        var slow=Slowest(events);
        var cpu=ComputerProfile.Rows(profile.Data("Cpu"),"Processors").FirstOrDefault();
        var win=ComputerProfile.Field(profile.Data("Windows"),"OS");
        var initial=events.FirstOrDefault(e=>e.Stage=="Automatic critical path");
        var facts=new {Version=version,CriticalPathSeconds=initial?.Seconds,CollectionState=initial?.State??"Pending or unavailable",Build=version.Contains('+')?version.Split('+')[^1]:"Unversioned",
            StartupSeconds=events.FirstOrDefault(e=>e.Stage=="Startup")?.Seconds,
            SaveThroughCheckpoint=events.LastOrDefault(e=>e.Stage=="Save through recovery checkpoint")?.Seconds,
            ReviewSeconds=events.Where(e=>e.Stage=="Review").Sum(e=>e.Seconds),
            PreviewCount=previews?.Length??0,InspectionId=id,Computer=profile.Type,Windows=ComputerProfile.Safe(ComputerProfile.Text(win,"Version")),
            CPU=ComputerProfile.SafeCpu(ComputerProfile.Text(cpu,"Name")),RAMBytes=ComputerProfile.Number(profile.Data("Memory"),"InstalledBytes"),Display=screen,
            Battery=profile.BatteryLabel,Storage=ComputerProfile.Rows(profile.Data("Storage"),"Inventory").Select(d=>new {
                Number=ComputerProfile.Number(d,"Number"),Classification=ComputerProfile.Text(d,"Classification"),Bus=ComputerProfile.Text(d,"Interface")}),
            SessionElapsedSeconds=elapsed,Retries=events.Count(e=>e.Mode=="Retry" && e.Stage=="Attempt" && e.State=="Started"),
            DiscoveryRetries=events.Count(e=>e.Mode=="Retry" && e.Stage=="Specification collection" && e.State=="Started"),
            InitialDiscovery=events.FirstOrDefault(e=>e.Stage=="Collection" && e.State=="Finished")?.Seconds,
            InitialCapture=events.FirstOrDefault(e=>e.Stage=="Automatic evidence batch" && e.State=="Finished")?.Seconds,
            Failures=events.Count(e=>e.State=="Failed"),TimeoutEvents=events.Count(e=>State(e)=="Timed out")};
        string[] notes=[version,profile.Type+"  |  Windows "+facts.Windows+"  |  "+screen,
            $"{facts.CPU}  |  {facts.RAMBytes/1073741824d:0.#} GB RAM",
            $"Elapsed {elapsed:0.00}s in current dashboard session including review. Parallel times overlap.",
            $"Automatic wall {facts.CriticalPathSeconds:0.00}s ({facts.CollectionState}) including orchestration. Save through checkpoint {facts.SaveThroughCheckpoint:0.00}s. Review {facts.ReviewSeconds:0.00}s.",
            $"First discovery {facts.InitialDiscovery:0.00}s  |  First capture batch {facts.InitialCapture:0.00}s",
            $"Battery {facts.Battery}  |  Capture retries {facts.Retries}  |  Discovery retries {facts.DiscoveryRetries}  |  Failure events {facts.Failures}  |  Timeout events {facts.TimeoutEvents}",
            ..events.Where(e=>e.Stage=="Attempt" && e.State is "Failed" or "Timeout").GroupBy(e=>e.Category).Select(g=>$"{g.Key}  |  {g.Count()} unsuccessful attempts. Failure class {FailureTaxonomy.Classify(g.Last().State,g.Last().Reason)}. Last checkpoint before failure was "+(FailureTaxonomy.LastCheckpoint(events,g.Last().OperationId)??"unavailable")+". Reason: "+CaptureJournal.Sanitize(g.Last().Reason)),
            "Slowest operations including nested and overlapping intervals",..slow.Select(e=>$"{e.Seconds:0.00}s  {e.Category}  {e.Stage}  {State(e)}"),
            "Evidence attempts and worker setup",..events.Where(e=>e.Stage is "Attempt" or "Worker runtime initialization" or "PowerShell start to verified connection" && e.State!="Started")
                .Select(e=>$"{e.Category}  {e.Mode}  {e.Stage}  {State(e)}  {e.Seconds:0.000}s")];
        // Alpha 5.0: each summary file is written on its own. A failure keeps the files already written (and the
        // previous copy of the failed file) and is reported with every failing file, never silently.
        var failures=new List<Exception>();
        void Write(string file,Func<string> value){
            string path=SafePaths.Child(folder,file),temp=SafePaths.Child(folder,file+"."+Guid.NewGuid().ToString("N")+".partial");
            try{File.WriteAllText(temp,value());File.Move(temp,path,true);}
            catch(Exception error) when (error is IOException or UnauthorizedAccessException){
                failures.Add(new IOException(file+": "+error.GetType().Name+" (HResult 0x"+error.HResult.ToString("X8")+")",error));
                try{if(File.Exists(temp))File.Delete(temp);}catch(Exception cleanup) when (cleanup is IOException or UnauthorizedAccessException){}
            }
        }
        var digest=PerformanceDigest.Render(id,version,profile,events,targets,unresolved);
        Write("PERFORMANCE-SUMMARY.md",()=>digest.Markdown);
        Write("PERFORMANCE-SUMMARY.json",()=>digest.Json);
        Write("AI-Diagnostics.txt",()=>string.Join(Environment.NewLine,notes));
        Write("Performance-Details.json",()=>JsonSerializer.Serialize(new{Facts=facts,Slowest=slow,Events=events},new JsonSerializerOptions{WriteIndented=true}));
        Write("Performance-Summary.txt",()=>string.Join(Environment.NewLine,notes.Concat(events.Select(e=>$"{e.Category}  {e.Stage}  {State(e)}  {e.Seconds:0.00}s"))));
        if(failures.Count>0)throw new AggregateException($"{failures.Count} of 5 performance summary files were not written",failures);
    }
}
