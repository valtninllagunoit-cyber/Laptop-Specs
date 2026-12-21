using System.Diagnostics;
using LaptopSpecs.Core.Infrastructure;
using LaptopSpecs.Core.Diagnostics;
using System.Text.Json;
using System.Windows.Media.Imaging;
using LaptopSpecs.Core.Evidence;
using LaptopSpecs.Core.Reporting;

namespace LaptopSpecs.App;

public sealed partial class EvidenceItem
{
    // A proposal is not authorization. Only the final manual action commits it.
    public bool? ProposalOverride { get; private set; }
    public BitmapImage? Thumbnail { get; private set; }
    public bool ThumbnailFailed { get; private set; }
    private static readonly SemaphoreSlim Decoders = new(2);
    // Release capacity independently of the owning window. Its dispatcher may
    // already have stopped when a worker finishes decoding a private thumbnail.
    private static async Task<BitmapImage> DecodeAsync(byte[] bytes)
    {
        await Decoders.WaitAsync().ConfigureAwait(false);
        try
        {
            return await Task.Run(() => {
                using var stream = new MemoryStream(bytes, false);
                var image = new BitmapImage();
                image.BeginInit();
                image.CacheOption = BitmapCacheOption.OnLoad;
                image.StreamSource = stream;
                // The PNG signature, dimensions and hash were checked on admission.
                int width = System.Buffers.Binary.BinaryPrimitives.ReadInt32BigEndian(bytes.AsSpan(16));
                int height = System.Buffers.Binary.BinaryPrimitives.ReadInt32BigEndian(bytes.AsSpan(20));
                if (width > 720 || height > 720)
                {
                    if (width >= height) image.DecodePixelWidth = 720;
                    else image.DecodePixelHeight = 720;
                }
                image.EndInit();
                image.Freeze();
                return image;
            }).ConfigureAwait(false);
        }
        finally { Decoders.Release(); }
    }

    internal double? ThumbnailSeconds {get;private set;}
    internal async Task LoadThumbnailAsync()
    {
        var clock=Stopwatch.StartNew();
        try
        {
            Thumbnail = await DecodeAsync(Record.Png);
            PropertyChanged?.Invoke(this,new(nameof(Thumbnail)));
        }
        catch (Exception)
        {
            ThumbnailFailed = true;
            PropertyChanged?.Invoke(this,new(nameof(ThumbnailFailed)));
        }
        finally {ThumbnailSeconds=clock.Elapsed.TotalSeconds;}
    }

    public void Propose(bool include)
    {
        ProposalOverride = include;
        Record = Record with { Retain = false, ExclusionReason = include ? "Awaiting confirmation" : "Technician excluded" };
        Changed();
    }
}

public sealed record GalleryCard(string Category, string Title, EvidenceItem? Item, string State,
    bool Proposed, bool CanToggle, bool Secondary = false, string? Note = null, string? Status = null)
{
    public string Action => Proposed ? "Exclude" : "Include";
    /// <summary>Alpha 5.2: user-facing category name ("Windows Activation Status"); the category id is unchanged.</summary>
    public string DisplayCategory => QuickPlan.DisplayName(Category);
    public string Caption => Title == Category || Title == DisplayCategory ? DisplayCategory : DisplayCategory + "  ·  " + Title;
    /// <summary>Alpha 5.2: Status is the structured licensing result, kept apart from the screenshot State.</summary>
    public string Summary => (Status is { Length: > 0 } ? Status + "  ·  " : "") +
        (Item == null ? State : Proposed ? State + "  ·  Proposed" : State + "  ·  Excluded");
    /// <summary>Text for a card without an image: the licensing status (when known) above the screenshot state.</summary>
    public string Placeholder => Status is { Length: > 0 } ? Status + "\n" + State : State;
    /// <summary>Alpha 5.1: why alternative evidence was used and what it does not prove. Shown beside the image, never on it.
    /// Alpha 5.2: Note carries the same for shared evidence that has no image of its own on this card.</summary>
    public string Detail => Item?.Record.Explanation ?? Note ?? "";
    public string Hint => Detail.Length > 0 ? Summary + "\n" + Detail : Summary;
}

// Alpha 5.1: Missing holds only retryable targets. Targets whose primary page this Windows installation cannot show (and
// with no alternative left to try) are Unavailable: shown, explained, counted separately and never retried automatically.
public sealed record QuickPlan(GalleryCard[] Cards, CaptureTarget[] Missing, CaptureTarget[] Omitted, string[] Undetermined,
    CaptureTarget[]? Unavailable = null)
{
    public CaptureTarget[] UnavailableTargets => Unavailable ?? [];
    public GalleryCard[] Included => Cards.Where(c=>c.Proposed).ToArray();
    public int Sensitive => Included.Count(c=>c.Item!.Record.Sensitive);
    public int Excluded => Cards.Count(c=>c.Item != null && !c.Proposed);
    public int Extras => Included.Count(c=>c.Secondary);
    public string Warnings => string.Join("\n", new [] {
        Missing.Length == 0 ? "" : "Missing: " + string.Join(", ",Missing.Select(t=>t.Label)),
        UnavailableTargets.Length == 0 ? "" : "Unavailable on this system: " + string.Join(", ",UnavailableTargets.Select(t=>t.Label)),
        Omitted.Length == 0 ? "" : "Captured but excluded: " + string.Join(", ",Omitted.Select(t=>t.Label)),
        Undetermined.Length == 0 ? "" : "No verified target: " + string.Join(", ",Undetermined)
    }.Where(s=>s.Length>0));

    public static string DisplayName(string category) => category == "Windows Activation" ? ActivationReview.DisplayName : category;

    public static bool Matches(EvidenceRecord r, CaptureTarget t) =>
        r.DeviceId == t.Id && r.Category == t.Category && r.Kind == "GenuineWindowsUtility" &&
        (r.Category != "Remote Management" || EvidencePresentation.Priority(r)==0);

    /// <summary>Alpha 5.1: one evidence state per planned target, shared by every surface.</summary>
    public static EvidenceState State(CaptureTarget target, IEnumerable<EvidenceRecord> records, IEnumerable<CaptureOutcome>? outcomes)
    {
        var all = records.ToArray();
        return EvidenceCoverage.Classify(all.Where(r=>Matches(r,target)), outcomes?.LastOrDefault(o=>o.TargetId==target.Id),
            sharedAlternative: target.Category=="CPU" ? EvidenceCoverage.SharedProcessor(all, EvidenceCoverage.CpuName(target)) : null);
    }

    /// <param name="activationStatus">Alpha 5.2: the licensing status line for a screenshot state label, shown on the
    /// Windows Activation Status card even when the screenshot failed.</param>
    public static QuickPlan Build(CaptureTarget[] targets, IEnumerable<EvidenceItem> source,
        CaptureTarget? active = null, bool collecting = false, IEnumerable<CaptureOutcome>? outcomes = null,
        Func<string,string?>? activationStatus = null)
    {
        var attempts = outcomes?.ToArray() ?? [];
        var unavailable = new List<CaptureTarget>();
        var items = source.ToArray();
        var cards = new List<GalleryCard>();
        var missing = new List<CaptureTarget>();
        var omitted = new List<CaptureTarget>();
        var redacted = items.Where(i=>i.Record.Kind=="RedactedDerivative")
            .Select(i=>i.Record.CaptureMethod).ToHashSet();
        foreach (var item in items)
        {
            var r = item.Record;
            var target = targets.FirstOrDefault(t=>t.Id==r.DeviceId && t.Category==r.Category);
            var secondary = r.Category=="Remote Management" && r.Kind=="GenuineWindowsUtility" && EvidencePresentation.Priority(r)!=0;
            bool original = target != null && r.Kind=="GenuineWindowsUtility";
            bool eligible = original && r.RecoveryStatus=="Original" && !redacted.Contains("Redacted copy of "+r.Id);
            bool explicitChoice = item.Reviewed && item.Retain;
            var proposed = explicitChoice || (eligible && item.ProposalOverride != false);
            var title = r.DeviceLabel ?? r.Category;
            if (r.Category=="Remote Management" && original) title = EvidencePresentation.Page(r).Caption;
            if (r.Category is "CPU" or "Memory") title = r.Category;
            if (target!=null && targets.Count(t=>t.Category==target.Category && t.Label==target.Label)>1)
            {
                var peers=targets.Where(t=>t.Category==target.Category && t.Label==target.Label).ToArray();
                title += $" · Device {Array.IndexOf(peers,target)+1} of {peers.Length}";
            }
            var state = r.Kind switch {
                "RedactedDerivative" => "Redacted copy",
                "TechnicianProvided" => "Imported",
                _ when !original => "Unmatched",
                _ when r.RecoveryStatus!="Original" => "Recovered",
                _ when !eligible => "Original with redaction",
                _ when EvidenceCoverage.IsAlternative(r) => EvidenceCoverage.Label(EvidenceState.AlternativeEvidence),
                _ => r.VerificationMode=="Automatic" ? "Captured" : "Assisted"
            };
            cards.Add(new(r.Category,title,item,state,proposed,eligible || explicitChoice,secondary));
        }
        foreach (var target in targets)
        {
            var matches = cards.Where(c=>c.Item!=null && Matches(c.Item.Record,target)).ToArray();
            var latest = attempts.LastOrDefault(o=>o.TargetId==target.Id);
            // Alpha 5.2: the System Information image proposed for this report names the collected processor. It is shared, not
            // copied: CPU becomes Alternative Evidence (identification only), keeps its primary failure and is not retried.
            var shared = target.Category=="CPU" && matches.Length==0 && active?.Id != target.Id && (latest is not null || !collecting)
                ? EvidenceCoverage.SharedProcessor(cards.Where(c=>c.Proposed && c.Item!=null).Select(c=>c.Item!.Record), EvidenceCoverage.CpuName(target)) : null;
            if (shared is not null)
                cards.Add(new(target.Category,target.Label,null,EvidenceCoverage.Label(EvidenceState.AlternativeEvidence)+" · Processor shown in the System Information image",
                    false,false,Note:EvidenceCoverage.SharedProcessorExplanation(shared,latest?.Reason)));
            else if (matches.Length == 0 && active?.Id != target.Id && latest is not null && EvidenceCoverage.IsCapabilityUnavailable(latest.Reason))
            {
                unavailable.Add(target);
                cards.Add(new(target.Category,target.Label,null,EvidenceCoverage.Label(EvidenceState.Unavailable)+" · "+EvidenceCoverage.ShortReason(latest.Reason),false,false));
            }
            else if (matches.Length == 0)
            {
                missing.Add(target);
                cards.Add(new(target.Category,target.Label,null,active?.Id==target.Id ? "Capturing" :
                    collecting ? "Waiting" : "Missing",false,false));
            }
            else if (!matches.Any(c=>c.Proposed)) omitted.Add(target);
        }
        if (activationStatus is not null)
            for (int i = 0; i < cards.Count; i++)
                if (cards[i].Category == "Windows Activation" && !cards[i].Secondary)
                {
                    var target = targets.FirstOrDefault(t=>t.Category=="Windows Activation");
                    var shot = target is null ? "Not recorded" : cards[i].State=="Capturing" ? "Capturing" :
                        EvidenceCoverage.Label(State(target, items.Where(x=>x.Record.Kind=="GenuineWindowsUtility").Select(x=>x.Record), attempts));
                    cards[i] = cards[i] with { Status = activationStatus(shot) };
                }
        var unresolved = targets.Length==0 ? [] : new[]{"GPU","Storage"}.Where(c=>!targets.Any(t=>t.Category==c)).ToArray();
        return new(cards.OrderBy(c=>ImageLayout.Rank(c.Category)).ThenBy(c=>c.Secondary)
            .ThenBy(c=>c.Title,StringComparer.OrdinalIgnoreCase).ToArray(),missing.ToArray(),omitted.ToArray(),unresolved,unavailable.ToArray());
    }
}

public sealed partial class InspectionViewModel
{
    private CaptureTarget? activeTarget;
    private bool saving, batchEditing;
    public bool SaveFailed {get; private set;}
    public bool QuickComplete { get; private set; }
    public int VerifiedImageCount { get; private set; }
    public QuickPlan Plan { get; private set; } = QuickPlan.Build([],[]);
    private ComputerProfile Profile=>new(results);
    private string ReportRoot=>SafePaths.Child(outputRoot,Profile.DirectoryName);
    public string Destination => SavedFolder ?? ReportWriter.Destination(ReportRoot,Profile.Model,InspectionId,StartedUtc);
    private readonly string? usbRoot;
    private string outputRoot=>usbRoot??root;
    private readonly VolumeAnchor media;
    private readonly Stopwatch sessionClock=Stopwatch.StartNew(),stepClock=new(),reviewClock=new(),batchClock=new();
    private string? retryScope;
    private bool retrying,finishingBatch;
    private readonly Dictionary<string,Stopwatch> pending=[];
    private double startupSeconds,verifySeconds;
    private string screen="DPI unavailable";
    public Action? PresentGallery {get;set;}
    public Func<string>? ReturnToApp {get;set;}
    public string HardwareStatus=>pending.Count>0?"Collecting computer information":results.Count==0?"Ready":Profile.Status;
    public string IntegrityProblem {get;private set;}="";
    public void VerifyMedia()=>media.Verify();
    public async Task ReportCheckAsync(string problem)
    {
        IntegrityProblem=problem;
        if(problem!="")Status="Report verification failed. "+problem;
        RefreshQuick();
        await TraceAsync("Report","","Manual","Open verification",problem==""?"Verified":"Failed",0,problem);
    }
    private IEnumerable<string> Discovery()
    {
        if(!results.Any())yield break;
        if(!targets.Any(t=>t.Category=="Storage") || ComputerProfile.Rows(Profile.Data("Storage"),"Inventory").Any(d=>
            ComputerProfile.Text(d,"Classification") is "Requires Verification" or "Unknown" ||
            ComputerProfile.Text(d,"Classification")=="Internal" && !targets.Any(t=>t.Category=="Storage" && t.Context["WindowsDiskNumber"]?.ToString()==ComputerProfile.Text(d,"Number"))))
            yield return "Storage";
        if(!targets.Any(t=>t.Category=="GPU"))yield return "Graphics";
        if(Profile.BatteryDiscovery && !Profile.ProbeBattery)yield return "Battery";
    }
    public bool CanRetryStorage=>CanRetryMissing && Plan.Missing.Any(t=>t.Category=="Storage");
    private async Task RetryAsync(CancellationToken token)
    {
        retrying=true;
        var queries=Discovery().Concat(Profile.Model.Length==0 && results.Any(r=>r.Collector=="Identity" && r.Status!="Complete")?["Identity"]:Array.Empty<string>()).Where(n=>retryScope is null || n==retryScope).ToArray();
        foreach(string name in queries)await TraceAsync(name,"","Retry","Queue","Included",0,"Unresolved hardware discovery");
        if(queries.Length>0)await CollectAsync(token,queries);
        await CaptureAllAsync(token);
    }
    public Task RetryStorageAsync()=>CanRetryStorage ? RunAsync(async token=>{retryScope="Storage";await RetryAsync(token);}) : Task.CompletedTask;
    public string EmptyReason(string? filter)=>filter switch {
        "Battery" when Profile.NoBattery=>"No system battery detected — Not Applicable",
        "Storage"=>"Internal storage discovery incomplete · Retry Storage",
        "GPU"=>"Graphics discovery incomplete · Retry Missing",
        _=>"Evidence unavailable · See Advanced"};
    private Task exportChain=Task.CompletedTask;
    // Captures the dispatcher-owned state now and writes in the background, after any earlier export.
    private void QueuePerformanceExport()=>exportChain=ExportPerformanceAsync();
    // Orchestration timings ride with the next batch by design and are pushed once by the close flush; they never
    // keep the dashboard "pending" on their own. Retained (failed) timeline events do.
    public bool DiagnosticsPending=>!journalTail.IsCompleted || !exportChain.IsCompleted || UnwrittenDiagnosticEvents>0;
    // Bounded: a missing or stalled volume cannot hold the closing dashboard indefinitely.
    // Alpha 5.0: retained and orchestration events are pushed through the chain first. Returns false when the bound
    // expired or events remain unwritten, so the caller can say so instead of implying diagnostics were preserved.
    public async Task<bool> FlushDiagnosticsAsync(TimeSpan limit)
    {
        var journal=FlushJournalAsync();
        var all=Task.WhenAll(journal.ContinueWith(_=>{},TaskScheduler.Default),exportChain.ContinueWith(_=>{},TaskScheduler.Default));
        bool finished=await Task.WhenAny(all,Task.Delay(limit))==all;
        return finished && UnwrittenDiagnosticEvents==0;
    }
    private async Task ExportPerformanceAsync()
    {
        if(!StagingConsent && workspace==null)return;
        var previous=exportChain;
        var copy=results.ToArray();var version=Version;var id=InspectionId;
        var thumbnails=Evidence.Where(i=>i.ThumbnailSeconds.HasValue).Select(i=>new DiagnosticEvent(i.Record.Id,i.Record.Category,
            i.Record.DeviceId??"","Preview","Thumbnail including queue",i.ThumbnailFailed?"Failed":"Completed",i.ThumbnailSeconds!.Value)).ToArray();
        try{
            var records=Evidence.Select(i=>i.Record).ToArray();var attempts=outcomes.ToArray();
            var coverage=targets.Select(t=>{var state=QuickPlan.State(t,records,attempts);
                return new TargetCoverage(t.Id,t.Category,state==EvidenceState.Captured,EvidenceCoverage.Label(state));}).ToArray();
            var unresolved=Discovery().ToArray();
            var elapsed=sessionClock.Elapsed.TotalSeconds;
            try{await previous;}catch{}
            // The summary is derived from the timeline: include every event queued before this export.
            await DrainJournalAsync();
            var start=DateTimeOffset.UtcNow;var clock=Stopwatch.StartNew();
            await Task.Run(()=>{media.Verify();PerformanceJournal.Export(outputRoot,id,version,screen,copy,elapsed,thumbnails,coverage,unresolved);});
            Orchestration("Performance export",start,clock.Elapsed.TotalSeconds);
        }
        catch(Exception error){
            // Alpha 5.0: keep the failing operation and exception type; files already written stay in place.
            var detail=CaptureJournal.DescribeFailure("Performance summary export",error is AggregateException {InnerExceptions.Count:>0} a?a.InnerExceptions[0]:error,outputRoot);
            Log("DiagnosticFailure",detail+" · inspection "+id+" · "+version,0);
            DiagnosticWarning="Detailed diagnostics (separate from the inspection report): performance summary incomplete. "+detail;Changed(nameof(DiagnosticWarning));
        }
    }
    public bool CanQuickSave => CanReviewSave && Plan.Included.Length>0 &&
        !NativeArtifacts.Any(a=>a.Retain&&!a.Reviewed);
    public bool CanRetryMissing => Idle && StagingConsent && !RecoveryBlocked && Plan.Missing.Length>0;
    public string HardwareLine
    {
        get
        {
            JsonElement Value(string name,string key)
            {
                var data = results.FirstOrDefault(r=>r.Collector==name)?.Observations ?? default;
                return data.ValueKind==JsonValueKind.Object && data.TryGetProperty(key,out var property) ? property : default;
            }
            var cpu=Value("Cpu","Processors");
            if(cpu.ValueKind==JsonValueKind.Array)cpu=cpu.EnumerateArray().FirstOrDefault();
            var processor=cpu.ValueKind==JsonValueKind.Object && cpu.TryGetProperty("Name",out var name) ? name.ToString().Trim() : "CPU pending";
            var memory=Value("Memory","InstalledBytes");
            var ram=long.TryParse(memory.ToString(),out var n)&&n>0 ? $"{n/1073741824d:0.#} GB RAM" : "RAM unknown";
            var disks=targets.Where(t=>t.Category=="Storage").Select(t=>t.Context.GetValueOrDefault("DiskCapacityBytes"))
                .Select(v=>v is long b && b>0 ? $"{b/1e9:0} GB" : "unknown").ToArray();
            return $"{processor}   ·   {ram}   ·   {(disks.Length>0 ? string.Join(" + ",disks) : "Unknown")} internal";
        }
    }
    private string Activity=>activeTarget!=null ? $"{activeTarget.Category} {stepClock.Elapsed.TotalSeconds:0}s · {targets.Count(HasCapture)}/{targets.Length} captured" :
        pending.Count>0 ? $"{pending.First().Key} {pending.First().Value.Elapsed.TotalSeconds:0}s · {results.Count}/9 returned" : "Collecting computer information";
    // Alpha 4.9: "N missing", failures and timeouts use the warning colour instead of the success green.
    public bool QuickAttention => !Busy && !saving && (IntegrityProblem!="" || SaveFailed || Status.StartsWith("Operation failed") ||
        (SavedFolder==null && results.Count>0 && Plan.Missing.Length>0));
    public string QuickProgress => saving ? "Saving and verifying…" :
        Busy ? (retrying?"Retry · ":"") + Activity+$" · {batchClock.Elapsed.TotalSeconds:0}s total" :
        IntegrityProblem!=""?"Verification failed":
        SaveFailed ? "Save failed · Check Advanced" :
        Status.StartsWith("Operation failed") ? "Operation failed · See Advanced" :
        Status.StartsWith("Operation cancelled") ? "Cancelled · Staging preserved" :
        SavedFolder!=null ? "Session closed" :
        results.Count==0 ? "Ready" : Plan.Missing.Length==0 ? "Review images" : $"{Plan.Missing.Length} missing"+(results.Any(r=>r.TimedOut) || outcomes.Any(o=>o.Status=="Timeout")?" · Timeout recorded":"");
    private bool HasCapture(CaptureTarget target) => Evidence.Any(i=>QuickPlan.Matches(i.Record,target));
    public bool PowerLossObserved=>Corrections.LastOrDefault(c=>c.Category=="Battery" && c.Field==ComputerProfile.PowerObservation)?.CorrectedValue==ComputerProfile.PowerLost;
    public Task RecordPowerObservationAsync()=>CorrectAsync("Battery",ComputerProfile.PowerObservation,"Not assessed",
        PowerLossObserved?"Observation withdrawn":ComputerProfile.PowerLost,"Technician observation",true);
    public string BatteryMessage=>Profile.BatteryEvidenceStatus(outcomes.LastOrDefault(o=>o.Category=="Battery"));
    public void StartAuthorizedInspection()
    {
        if(!Idle || Results.Count!=0 || Evidence.Count!=0 || RecoveryBlocked)return;
        StagingConsent=true;
        Collect.Execute(null);
    }
    public Task RetryMissingAsync() => CanRetryMissing ? RunAsync(RetryAsync) : Task.CompletedTask;
    private void RefreshQuick()
    {
        var activationProof=Evidence.LastOrDefault(e=>e.Record.Category=="Windows Activation" && e.Record.Kind=="GenuineWindowsUtility")?.Record.IdentityProof;
        Plan=QuickPlan.Build(targets,Evidence,activeTarget,Busy&&!saving,outcomes,
            shot=>Results.Count==0?null:Profile.ActivationFor(activationProof,shot).Status);
        if(targets.Length>0){
            var tickets=Discovery().Select(n=>new CaptureTarget("discovery-"+n,n=="Graphics"?"GPU":n,n+" discovery",[])).ToArray();
            var cards=Plan.Cards.Select(c=>c.Item==null && c.State=="Missing" ? c with {
                State=outcomes.LastOrDefault(o=>o.Category==c.Category && o.Label==c.Title)?.Reason.Contains("deadline",StringComparison.OrdinalIgnoreCase)==true
                    ? "Timed out · Retry available" : EvidenceCoverage.Label(EvidenceState.CaptureFailed)+" · Retry available"}:c).ToArray();
            Plan=Plan with{Missing=[..tickets,..Plan.Missing],Cards=[..cards,..tickets.Select(t=>new GalleryCard(t.Category,t.Label,null,
                t.Category=="Storage"?"Internal storage discovery incomplete · Retry Storage":"Discovery incomplete · Retry available",false,false))]};
            Plan=Plan with{Cards=Plan.Cards.Select(c=>c.Category=="Battery" &&
                (c.Item==null && !Busy || c.State=="Captured") ? c with{State=BatteryMessage}:c).ToArray()};
        }
        var graphics=results.FirstOrDefault(r=>r.Collector=="Graphics")?.Observations ?? default;
        if(graphics.ValueKind==JsonValueKind.Object && graphics.TryGetProperty("DisplayEnumerationWarning",out _))
            Plan=Plan with { Undetermined=[..Plan.Undetermined,"additional displays"] };
        foreach(var name in new[]{nameof(Plan),nameof(HardwareStatus),nameof(HardwareLine),nameof(QuickProgress),nameof(QuickAttention),nameof(CanQuickSave),
            nameof(CanRetryMissing),nameof(QuickComplete),nameof(VerifiedImageCount),nameof(SavedFolder)})Changed(name);
    }

    // Only after the technician accepts the exact displayed proposal. No automation command exposes this.
    internal void ConfirmQuickSave(QuickPlan displayed)
    {
        if(!CanQuickSave || !ReferenceEquals(displayed,Plan))throw new InvalidOperationException("Selections changed. Review the current contents.");
        batchEditing=true;
        try
        {
            foreach(var card in displayed.Cards.Where(c=>c.Item!=null))
            {
                if(card.Proposed)card.Item!.ReviewedAndIncluded=true;
                else if(card.Item!.Retain)card.Item.Retain=false;
            }
            SpecsReviewed=true;
            UnresolvedAcknowledged=true;
            UntrackedAcknowledged=true;
            PrivacyApproved=true;
            FinalApproved=true;
        }
        finally { batchEditing=false; Refresh(); }
        if(!Save.CanExecute(null))throw new InvalidOperationException(SaveBlocker);
        Save.Execute(null);
    }
}

/// <summary>Alpha 5.2: shows a category by its user-facing name (category navigation); bound values stay category ids.</summary>
public sealed class CategoryDisplayConverter : System.Windows.Data.IValueConverter
{
    public static readonly CategoryDisplayConverter Instance = new();
    public object Convert(object value, Type targetType, object parameter, System.Globalization.CultureInfo culture) =>
        value is string category ? QuickPlan.DisplayName(category) : value;
    public object ConvertBack(object value, Type targetType, object parameter, System.Globalization.CultureInfo culture) =>
        throw new NotSupportedException();
}
