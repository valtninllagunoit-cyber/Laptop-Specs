using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.CompilerServices;
using System.Text.Json;
using System.Windows.Input;
using System.Windows.Media.Imaging;
using LaptopSpecs.Core.Diagnostics;
using LaptopSpecs.Core.Evidence;
using LaptopSpecs.Core.Reporting;
using LaptopSpecs.Core.Review;
using LaptopSpecs.Core.Infrastructure;
using System.Windows.Threading;

namespace LaptopSpecs.App;

public sealed record SpecificationRow(string Field, string Value, string State);

public sealed class NativeArtifactItem(NativeArtifact record, Action changed) : INotifyPropertyChanged
{
    public NativeArtifact Record {get;private set;}=record;
    public string Label=>Record.Category+" — "+Record.Name+" (sensitive)";
    public bool Reviewed {get=>Record.PrivacyReviewed;set{Record=Record with{PrivacyReviewed=value};PropertyChanged?.Invoke(this,new(null));changed();}}
    public bool Retain {get=>Record.Retain;set{Record=Record with{Retain=value};PropertyChanged?.Invoke(this,new(null));changed();}}
    public event PropertyChangedEventHandler? PropertyChanged;
}

public sealed class EvidenceItem(EvidenceRecord record, Action changed) : INotifyPropertyChanged
{
    private BitmapImage? preview;
    public EvidenceRecord Record { get; private set; } = record;
    public string Label => (Record.DeviceLabel??Record.Category) + " — " + Record.VerificationMode + " — " + Record.SHA256[..8];
    public string Details => Record.CaptureMethod + " | " + Record.SHA256 + "\n" + Record.IdentityProof;
    public bool Retain { get => Record.Retain; set { Record = Record with { Retain = value, ExclusionReason = value ? "" : "Technician excluded" }; Changed(); } }
    public bool Reviewed { get => Record.PrivacyReviewed; set { Record = Record with { PrivacyReviewed = value }; Changed(); } }
    public bool CanClassifyOrdinary => Reviewed && Record.Category is "CPU" or "Memory" or "Storage" or "GPU";
    public bool Ordinary { get => !Record.Sensitive; set { if (value && !CanClassifyOrdinary) throw new InvalidOperationException("Review actual contents first; this category cannot be bulk-classified ordinary"); Record = Record with { Sensitive = !value, PrivacyClassification = value ? "Ordinary — technician inspected contents" : "Sensitive — explicit review required" }; Changed(); } }
    public BitmapImage Image
    {
        get
        {
            if (preview is not null) return preview;
            var image = new BitmapImage(); using var stream = new MemoryStream(Record.Png, false);
            image.BeginInit(); image.CacheOption = BitmapCacheOption.OnLoad; image.StreamSource = stream; image.EndInit(); image.Freeze(); preview = image; return image;
        }
    }
    public event PropertyChangedEventHandler? PropertyChanged;
    private void Changed() { PropertyChanged?.Invoke(this, new(null)); changed(); }
}

public sealed class InspectionViewModel : INotifyPropertyChanged
{
    public Func<object>? PreviewForAutomation {get;set;}
    private readonly Dispatcher dispatcher = Dispatcher.CurrentDispatcher;
    public string Version => "Laptop Specs v2.0.0 Alpha 3 Automation RC · "+typeof(InspectionViewModel).Assembly.GetCustomAttributes(typeof(System.Reflection.AssemblyInformationalVersionAttribute),false).Cast<System.Reflection.AssemblyInformationalVersionAttribute>().FirstOrDefault()?.InformationalVersion;
    public string InspectionId { get; private set; } = Guid.NewGuid().ToString("N")[..12];
    public DateTimeOffset StartedUtc { get; private set; } = DateTimeOffset.UtcNow;
    public string Privilege { get; }
    public string Laptop { get; private set; } = "Hardware has not been collected";
    public ObservableCollection<string> Categories { get; } = new(["System Information", "CPU", "Memory", "Storage", "GPU", "Display", "Battery", "Windows Version", "Windows Activation", "Remote Management", "Hardware Security", "Evidence Review", "Final Report"]);
    public ObservableCollection<SpecificationRow> Rows { get; } = [];
    public ObservableCollection<EvidenceItem> Evidence { get; } = [];
    public ObservableCollection<NativeArtifactItem> NativeArtifacts {get;}=[];
    public bool IsReview => SelectedCategory is "Evidence Review" or "Final Report";
    public IEnumerable<EvidenceItem> CategoryEvidence=>Evidence.Where(e=>IsReview || (e.Record.Category==SelectedCategory && e.Record.DeviceId==SelectedTarget?.Id));
    private CaptureTarget[] targets=[];
    private readonly List<CaptureOutcome> outcomes=[];
    public IEnumerable<CaptureTarget> CategoryTargets=>targets.Where(t=>t.Category==SelectedCategory);
    private CaptureTarget? selectedTarget;
    private readonly Dictionary<string,string> selectedImageIds = new();
    public CaptureTarget? SelectedTarget {get=>selectedTarget;set{selectedTarget=value;Changed(); Changed(nameof(CategoryEvidence)); SelectedEvidence=CategoryEvidence.FirstOrDefault(e=>value is not null && selectedImageIds.GetValueOrDefault(value.Id)==e.Record.Id)??CategoryEvidence.LastOrDefault(); Refresh();}}
    public string AssistedGpuIndex {get;set;}="";
    public string CategoryCaptureStatus=>string.Join("\n",outcomes.Where(o=>o.Category==SelectedCategory).Select(o=>o.Label+": "+o.Status+" — "+o.Reason+" ("+o.Seconds.ToString("0.00")+"s)"));
    public IReadOnlyList<CollectorResult> Results => results;
    private readonly List<CollectorResult> results = [];
    private readonly ApprovalState approval = new();
    private readonly string root;
    private readonly IInspectionExecution execution;
    private EvidenceWorkspace? evidenceWorkspace;
    public ObservableCollection<SpecificationCorrection> Corrections { get; } = [];
    public ObservableCollection<string> RecoveryIssues { get; } = [];
    public bool RecoveryBlocked => RecoveryIssues.Any(i=>!i.StartsWith("Uncommitted artifact:"));
    private readonly SemaphoreSlim logGate = new(1);
    private string? workspace;
    private CancellationTokenSource? operation;
    private string category = "System Information";
    private bool busy;
    private double automaticSeconds;
    private double assistedSeconds;
    private double collectionSeconds;
    private string status = "Ready for automatic inspection. Allow private Working data and native battery report staging before starting.";
    private EvidenceItem? selectedEvidence;
    private UntrackedPng[] untracked = [];
    private bool untrackedAcknowledged;
    public string? SavedFolder { get; private set; }
    public int CaptureAttempts { get; private set; }
    public string CaptureSummary { get; private set; } = "No capture attempted";
    public string DiagnosticWarning { get; private set; } = "";
    public string UntrackedSummary => untracked.Length == 0 ? "No reviewed untracked PNGs" : string.Join("\n", untracked.Select(p => p.File + " | " + p.SHA256));
    public bool UntrackedAcknowledged { get => untrackedAcknowledged; set { untrackedAcknowledged = value; approval.EvidenceChanged(); Refresh(); } }
    public bool Busy { get => busy; private set { busy = value; Changed(); Changed(nameof(Idle)); Refresh(); } }
    public bool Idle => !Busy && SavedFolder is null;
    public string Status { get => status; private set { status = value; Changed(); } }
    public string Elapsed => (DateTimeOffset.UtcNow - StartedUtc).ToString(@"hh\:mm\:ss");
    public string ProgressSummary => results.Count + " / 9 collectors returned · " + Evidence.Count + " staged images · " + Evidence.Count(e => e.Retain) + " selected for retention";
    public string ContentsSummary => $"WILL SAVE: {Evidence.Count(e=>e.Retain)} screenshots; {NativeArtifacts.Count(a=>a.Retain)} native files. Exclude: {Evidence.Count(e=>!e.Retain)} images. Private staging remains separate from the report.";
    public string PreviewExplanation => SelectedEvidence is null ? "No image exists for this target. Inspect its failure and retry; another device's image will never be substituted." : SelectedEvidence.Label+" — "+SelectedEvidence.Record.RecoveryStatus;
    public bool CanPreview => SelectedEvidence is not null;
    public bool CanRedact => Idle && CanPreview;
    public bool CanAssist => Idle && SelectedTarget?.Category is "GPU" or "Remote Management";
    public bool CanCapture => Idle && SelectedTarget is not null && !RecoveryBlocked;
    public string CaptureCapabilities => SelectedTarget is null ? "No capture target: review specifications and missing applicability." : $"Automatic/retry: supported. Assisted: {(SelectedTarget.Category is "GPU" or "Remote Management" ? "supported" : "unsupported")}. PNG import: supported, technician-provided. Native report: {(SelectedTarget.Category is "Battery" or "Remote Management" ? "supported" : "not applicable")}. Synthetic projections: never accepted as genuine evidence.";
    public bool SpecificationOnlyAcknowledged {get=>approval.SpecificationOnlyAcknowledged;set{approval.SpecificationOnlyAcknowledged=value;Refresh();}}
    private bool stagingConsent;
    public bool StagingConsent { get=>stagingConsent; set{stagingConsent=value;Changed();if(value && !Busy && results.Count==0)Status="Private staging authorized for this session. Ready for automatic inspection; final retention and saving remain unapproved.";Refresh();} }
    public string SelectedCategory { get => category; set { category = value; Changed(); UpdateRows(); SelectedTarget=CategoryTargets.FirstOrDefault(); Changed(nameof(CategoryTargets));Changed(nameof(CategoryEvidence));Changed(nameof(CategoryCaptureStatus));Changed(nameof(IsReview));Refresh(); } }
    public EvidenceItem? SelectedEvidence { get => selectedEvidence; set { if(value is not null && !CategoryEvidence.Contains(value)) value=null; selectedEvidence = value; if(value?.Record.DeviceId is string id) selectedImageIds[id]=value.Record.Id; Changed(); Changed(nameof(Preview));Changed(nameof(CanPreview));Changed(nameof(CanRedact));Changed(nameof(PreviewExplanation)); } }
    public BitmapImage? Preview => SelectedEvidence?.Image;
    public string Capability => SelectedCategory switch
    {
        "Windows Version" => "Genuine About Windows capture is implemented. Exact build and owned window are checked before and after capture.",
        "Evidence Review" => "Review each image, choose retention or exclusion, then approve the privacy plan. Imported images remain technician-provided.",
        "Final Report" => "Alpha reports preserve observations, unresolved items and approved evidence. Saving verifies SHA-256 before success.",
        _ => "Start automatic inspection collects specifications and attempts all applicable genuine utility evidence. Retry targets independently; failures preserve successful captures. All originals require privacy review."
    };
    public bool SpecsReviewed { get => approval.SpecificationsReviewed; set { approval.SpecificationsReviewed = value; Refresh(); } }
    public bool UnresolvedAcknowledged { get => approval.UnresolvedAcknowledged; set { approval.UnresolvedAcknowledged = value; Refresh(); } }
    public bool PrivacyApproved { get => approval.PrivacyPlanApproved; set { approval.PrivacyPlanApproved = value; Refresh(); } }
    public bool FinalApproved { get => approval.FinalAuthorized; set { approval.FinalAuthorized = value; Refresh(); } }
    public string SaveBlocker => SavedFolder is not null ? "Saved and independently verified. Open the report folder." : NativeArtifacts.Any(a=>a.Retain && !a.Reviewed) ? "Review each retained sensitive native report before saving." : untracked.Length > 0 && !untrackedAcknowledged ? "Explicitly exclude the listed untracked PNGs or import chosen files for review." : approval.Blocker(Busy, results.Count > 0, Evidence.Select(e => e.Record).ToArray()) ?? "Ready to save";
    public string Unresolved => string.Join("\n", UnresolvedItems());
    public AsyncCommand Collect { get; }
    public AsyncCommand Capture { get; }
    public AsyncCommand Save { get; }
    public AsyncCommand ReviewStaging { get; }
    public ICommand Cancel { get; }
    public event PropertyChangedEventHandler? PropertyChanged;

    public InspectionViewModel(bool administrator, string? deploymentRoot = null,IInspectionExecution? execution=null)
    {
        root=deploymentRoot??AppContext.BaseDirectory;
        // Data placement is independent of the executable's immutable runtime/bridge location.
        this.execution=execution??new InspectionExecution(AppContext.BaseDirectory);
        Privilege = administrator ? "Administrator" : "Development limited mode — standard user";
        Collect = new(() => RunAsync(async token=>{await CollectAsync(token);await CaptureAllAsync(token);}), () => Idle && StagingConsent && !RecoveryBlocked);
        Capture = new(() => RunAsync(CaptureAsync), () => CanCapture);
        Save = new(() => RunAsync(SaveAsync), () => Idle && !RecoveryBlocked && !NativeArtifacts.Any(a=>a.Retain&&!a.Reviewed) && (untracked.Length == 0 || untrackedAcknowledged) && approval.Blocker(false, results.Count > 0, Evidence.Select(e => e.Record).ToArray()) is null);
        ReviewStaging = new(() => RunAsync(async token =>
        {
            untracked = await Task.Run(() => UntrackedEvidence.Inventory(workspace), token);
            untrackedAcknowledged = false; approval.EvidenceChanged(); Changed(nameof(UntrackedAcknowledged)); Changed(nameof(UntrackedSummary));
            Status = "Staging PNG inventory refreshed. Originals will remain in Working. Import selected files explicitly or acknowledge exclusion.";
        }), () => Idle);
        Cancel = new ActionCommand(() => operation?.Cancel());
        UpdateRows();
    }

    private async Task RunAsync(Func<CancellationToken, Task> action)
    {
        dispatcher.VerifyAccess();
        if (Busy) return;
        operation = new CancellationTokenSource(); Busy = true;
        try { await action(operation.Token); }
        catch (OperationCanceledException) { Status = "Operation cancelled. Existing observations and evidence remain available.";await TraceAsync(SelectedCategory,"","Technician-controlled","Dashboard operation","Cancelled",0); }
        catch (Exception error)
        {
            var reference = "Diagnostic write unavailable";
            try { reference = await ExceptionJournal.WriteAsync(root, "Dashboard command / " + SelectedCategory, error); }
            catch { DiagnosticWarning = "Private exception logging failed. Check output access and preserve the displayed error."; Changed(nameof(DiagnosticWarning)); }
            Status = "Operation failed: " + error.Message + "\nPrivate diagnostic reference: " + reference + ". Existing staging and pending evidence remain available.";
            Log("OperationFailed", error.GetType().Name, 0);
            await TraceAsync(SelectedCategory,"","Technician-controlled","Dashboard operation","Failed",0,error.Message);
        }
        finally { operation.Dispose(); operation = null; Busy = false; }
    }

    private async Task CollectAsync(CancellationToken cancellation)
    {
        if (!StagingConsent) throw new InvalidOperationException("Allow private structured hardware staging before collection.");
        workspace ??= Path.Combine(root, "Working", InspectionId);
        Directory.CreateDirectory(workspace);
        await EnsureWorkspaceAsync(cancellation);
        await TraceAsync("Inspection","","Automatic","Collection","Started",0);
        var collectionClock=Stopwatch.StartNew();
        approval.FactsChanged(); Refresh();
        using var slots = new SemaphoreSlim(2);
        var tasks = CollectorRunner.Supported.Where(name=>!results.Any(r=>r.Collector==name)).Select(async name =>
        {
            await slots.WaitAsync(cancellation);
            try
            {
                Status = "Collecting " + name;
                var result = await execution.CollectAsync(name,workspace,cancellation);
                results.Add(result); Log("Collector", result.Collector + "/" + result.Status, result.DurationSeconds);
                await PersistCheckpointAsync(cancellation);
                await TraceAsync(name,"","Automatic","Specification collection",result.Status,result.DurationSeconds,string.Join("; ",result.Errors.Concat(result.Warnings)));
                var identity = results.FirstOrDefault(r => r.Collector == "Identity");
                if (identity is not null && identity.Observations.ValueKind == JsonValueKind.Object && identity.Observations.TryGetProperty("System", out var system))
                    Laptop = StringValue(system, "Manufacturer") + " " + StringValue(system, "Model");
                Changed(nameof(Laptop)); Changed(nameof(Unresolved)); UpdateRows();
            }
            finally { slots.Release(); }
        }).ToArray();
        await Task.WhenAll(tasks);
        collectionSeconds+=collectionClock.Elapsed.TotalSeconds;
        await TraceAsync("Inspection","","Automatic","Collection","Finished",collectionClock.Elapsed.TotalSeconds);
        targets=await Task.Run(()=>InspectionEvidencePlan.Create(results.ToArray()),cancellation);
        SelectedTarget=CategoryTargets.FirstOrDefault();Changed(nameof(CategoryTargets));
        Status = $"Specification collection finished: {results.Count(r=>r.Status=="Complete")} complete, {results.Count(r=>r.Status!="Complete")} incomplete/unavailable. Beginning genuine utility evidence attempts.";
    }

    private async Task CaptureAllAsync(CancellationToken cancellation)
    {
        var clock=Stopwatch.StartNew();
        await TraceAsync("Inspection","","Automatic","Automatic evidence batch","Started",0);
        try{
        foreach(var target in targets)
        {
            cancellation.ThrowIfCancellationRequested();
            if(Evidence.Any(e=>e.Record.DeviceId==target.Id))continue;
            await CaptureTargetAsync(target,cancellation);
            if(target.Category=="GPU" && outcomes.LastOrDefault(o=>o.TargetId==target.Id) is {Status:"Failed"} failure
                && failure.Reason.Contains("sidebar",StringComparison.OrdinalIgnoreCase))
            {
                // One delayed re-enumeration, not a guessed GPU index or unbounded retry.
                await TraceAsync(target.Category,target.Id,"Automatic","Recovery mapping retry","Started",0,"Initial sidebar association unavailable; re-enumerate once");
                await Task.Delay(750,cancellation);await CaptureTargetAsync(target,cancellation);
            }
        }
        Status="Automatic inspection finished. Open Evidence Review for all staged images and the exact report contents before approving save.";
        Refresh();
        }finally{await TraceAsync("Inspection","","Automatic","Automatic evidence batch",cancellation.IsCancellationRequested?"Cancelled":"Finished",clock.Elapsed.TotalSeconds);}
    }

    private async Task CaptureTargetAsync(CaptureTarget target,CancellationToken cancellation,bool assisted=false,int? index=null)
    {
        workspace??=Path.Combine(root,"Working",InspectionId);
        var attemptFolder=SafePaths.Child(workspace,"Evidence-"+Guid.NewGuid().ToString("N"));Directory.CreateDirectory(attemptFolder);
        await EnsureWorkspaceAsync(cancellation);
        Status="Capturing "+target.Label+". Accepted pixels will be privately staged before preview; final retention remains your decision.";
        var clock=Stopwatch.StartNew();CaptureAttempts++;
        var operationId=Guid.NewGuid().ToString("N");var mode=assisted?"Technician-assisted":"Automatic";var terminal="Failed";var reason="Capture did not finish";
        await TraceAsync(target.Category,target.Id,mode,"Attempt","Started",0,"",operationId);
        try
        {
            var result=await execution.CaptureAsync(target,InspectionId,attemptFolder,cancellation,assisted,index);
            foreach(var image in result.Images) await AddEvidenceAsync(image,cancellation);
            foreach(var artifact in result.Artifacts)
            {
                if(PendingBytes()+artifact.Bytes.Length>512L*1024*1024) throw new InvalidOperationException("Pending private evidence memory budget reached; review existing evidence before further retries");
                await Task.Run(()=>evidenceWorkspace!.StageNativeAsync(artifact,cancellation),cancellation);
                NativeArtifacts.Add(new(artifact,()=>{approval.EvidenceChanged();Refresh();}));
            }
            if(target.Category=="Battery" && result.NativeObservations.ValueKind==JsonValueKind.Object)
            {
                var existing=results.FindIndex(r=>r.Collector=="Battery");
                if(existing>=0){var original=results[existing];results[existing]=original with{Observations=JsonSerializer.SerializeToElement(new{StructuredCollection=original.Observations,NativeReport=result.NativeObservations})};approval.FactsChanged();UpdateRows();}
            }
            outcomes.Add(result.Outcome);Log("Capture",target.Category+"/"+result.Outcome.Status,result.Outcome.Seconds);
            terminal=result.Outcome.Status;reason=result.Outcome.Reason;
            foreach(var image in result.Images)
            {
                foreach(var stage in image.Stages)await TraceAsync(target.Category,target.Id,mode,stage.Stage,"Completed",stage.Seconds,"",operationId);
                await TraceAsync(target.Category,target.Id,mode,"C# PNG decode and SHA-256","Verified",clock.Elapsed.TotalSeconds,"Content identity is separately verified by window/page/device proof",operationId);
            }
            Status=target.Label+": "+result.Outcome.Status+" — "+result.Outcome.Reason;
        }
        catch(OperationCanceledException){terminal="Cancelled";reason="Technician cancelled capture; prior evidence preserved";outcomes.Add(new(target.Id,target.Category,target.Label,terminal,reason,clock.Elapsed.TotalSeconds));throw;}
        catch(Exception error) when(error is not OperationCanceledException)
        {
            terminal="Failed";reason=error.Message;
            outcomes.Add(new(target.Id,target.Category,target.Label,"Failed",error.Message,clock.Elapsed.TotalSeconds));
            Status=target.Label+": capture failed — "+error.Message+". Existing evidence preserved.";
            await ExceptionJournal.WriteAsync(root,"Capture / "+target.Category,error);
        }
        finally{
            if(assisted)assistedSeconds+=clock.Elapsed.TotalSeconds;else automaticSeconds+=clock.Elapsed.TotalSeconds;
            await TraceAsync(target.Category,target.Id,mode,"Attempt",terminal,clock.Elapsed.TotalSeconds,reason,operationId);
            await TraceAsync("Inspection","","Summary","Session timing","Checkpoint",(DateTimeOffset.UtcNow-StartedUtc).TotalSeconds,$"Automatic evidence seconds={automaticSeconds:F3}; automatic collection wall seconds={collectionSeconds:F3}; assisted workflow seconds including technician waits={assistedSeconds:F3}; remaining wall time includes review, navigation outside the application, idle and orchestration overhead");
            CaptureSummary=CaptureAttempts+" attempts; latest "+clock.Elapsed.TotalSeconds.ToString("0.00")+" seconds";Changed(nameof(CaptureSummary));Changed(nameof(CategoryCaptureStatus));Refresh();
            await PersistCheckpointAsync(CancellationToken.None);
        }
    }

    public Task CaptureAssistedAsync(int? gpuIndex) => RunAsync(async token=>
    {
        var target=SelectedTarget??throw new InvalidOperationException("Select a specific evidence target first");
        if(target.Category is not ("GPU" or "Remote Management")) throw new InvalidOperationException("Assisted workflow is available for GPU and Remote Management");
        await CaptureTargetAsync(target,token,true,gpuIndex);
    });

    private async Task CaptureAsync(CancellationToken cancellation)
    {
        if(SelectedTarget is not null){await CaptureTargetAsync(SelectedTarget,cancellation);return;}
        Status = "Capturing owned About Windows window. Image stays in memory pending your privacy decision.";
        CaptureAttempts++; var watch = Stopwatch.StartNew();
        try
        {
            var record = await CaptureBroker.CaptureAsync(Environment.ProcessPath!, cancellation);
            await AddEvidenceAsync(record,cancellation);
            Status = "Genuine Windows Version PNG decoded and SHA-256 verified. Review the preview before retention.";
            foreach (var stage in record.Stages) Log("CaptureStage", stage.Stage, stage.Seconds);
        }
        finally { CaptureSummary = CaptureAttempts + " attempt(s), last duration " + watch.Elapsed.TotalSeconds.ToString("0.00") + " seconds"; Changed(nameof(CaptureSummary)); }
    }

    public void AddEvidence(EvidenceRecord record)
    {
        dispatcher.VerifyAccess();
        var facts = PngVerifier.Verify(record.Png);
        if (facts.Hash != record.SHA256) throw new InvalidDataException("Image hash mismatch");
        if(PendingBytes()+record.Png.Length>512L*1024*1024) throw new InvalidOperationException("Pending private evidence memory budget reached; existing screenshots preserved");
        var item = new EvidenceItem(record, () => { approval.EvidenceChanged(); Refresh(); });
        Evidence.Add(item); if(IsReview || record.DeviceId==SelectedTarget?.Id) SelectedEvidence = item; approval.EvidenceChanged(); Refresh();
        Changed(nameof(CategoryEvidence));
    }
    public async Task AddEvidenceAsync(EvidenceRecord record,CancellationToken cancellation=default)
    {
        dispatcher.VerifyAccess();
        await EnsureWorkspaceAsync(cancellation);
        if(record.DeviceId is null) record=record with{DeviceId=SelectedTarget?.Id??InspectionEvidencePlan.Id(record.Category,record.Category)};
        await Task.Run(()=>evidenceWorkspace!.StageImageAsync(record,cancellation),cancellation);
        AddEvidence(record);
    }
    private async Task EnsureWorkspaceAsync(CancellationToken token)
    {
        if(!StagingConsent) throw new InvalidOperationException("Authorize private plaintext staging before collecting or importing evidence");
        workspace??=Path.Combine(root,"Working",InspectionId);
        if(evidenceWorkspace is null) evidenceWorkspace=await Task.Run(()=>EvidenceWorkspace.CreateAsync(workspace,InspectionId,StartedUtc,true,token),token);
    }
    private async Task PersistCheckpointAsync(CancellationToken token)
    {
        if(evidenceWorkspace is null)return;
        var laptop=Laptop;var collected=results.ToArray();var captured=outcomes.ToArray();var corrected=Corrections.ToArray();
        await Task.Run(()=>evidenceWorkspace.CheckpointAsync(laptop,collected,captured,corrected,token:token),token);
    }
    public async Task RecoverAsync(string folder)
    {
        if(Busy || Evidence.Count>0 || results.Count>0)throw new InvalidOperationException("Recovery requires an empty dashboard");
        Busy=true;
        try
        {
            var recovered=await Task.Run(()=>EvidenceWorkspace.Read(folder));
            var store=EvidenceWorkspace.Resume(folder,recovered);
            InspectionId=recovered.Manifest.InspectionId; StartedUtc=recovered.Manifest.StartedUtc; Laptop=recovered.Manifest.Laptop;
            workspace=folder;evidenceWorkspace=store;stagingConsent=false;
            results.AddRange(recovered.Manifest.Collectors);outcomes.AddRange(recovered.Manifest.Outcomes);
            foreach(var correction in recovered.Manifest.Corrections)Corrections.Add(correction);
            targets=InspectionEvidencePlan.Create(results);
            foreach(var e in recovered.Images)AddEvidence(e);
            foreach(var a in recovered.Native)NativeArtifacts.Add(new(a,()=>{approval.EvidenceChanged();Refresh();}));
            foreach(var issue in recovered.Issues)RecoveryIssues.Add(issue);
            // A volume identity survives drive-letter changes; an old absolute path does not.
            SavedFolder=recovered.Manifest.SavedReport is null?null:ResolveRecoveredReport(root,recovered.Manifest.SavedReport);
            SelectedCategory="Evidence Review";
            foreach(var name in new[]{nameof(InspectionId),nameof(StartedUtc),nameof(Laptop),nameof(StagingConsent),nameof(RecoveryBlocked),nameof(CategoryTargets)})Changed(name);
            Status=SavedFolder is null ? "Recovered validated evidence. All privacy and retention approvals reset. Authorize new private staging before continuing collection." : "Recovered private staging for an already-saved inspection. Existing report is unchanged; original staged files remain available.";
        }
        finally{Busy=false;}
    }
    public string[] RecoveryCandidates()=>Directory.Exists(Path.Combine(root,"Working")) ? Directory.GetDirectories(Path.Combine(root,"Working")).Where(f=>File.Exists(Path.Combine(f,"Evidence Workspace.json"))).ToArray():[];
    public static string ResolveRecoveredReport(string deploymentRoot,string previousPath)
    {
        var name=Path.GetFileName(Path.TrimEndingDirectorySeparator(previousPath));
        if(string.IsNullOrWhiteSpace(name))throw new InvalidDataException("Recovered report has no relative report name");
        return SafePaths.Child(Path.Combine(deploymentRoot,"LAPTOP REPORTS"),name);
    }
    public async Task DiscardStagingAsync()
    {
        if(Busy || evidenceWorkspace is null)throw new InvalidOperationException("No idle staging workspace to discard");
        await evidenceWorkspace.DiscardAsync();
        Status="Workspace marked discarded. Plaintext files remain on the original media; no secure erasure claimed. Close the dashboard; do not continue this inspection.";
        SavedFolder??="Discarded private workspace";Refresh();
    }
    public void SelectOrdinary(bool retain)
    { foreach(var image in Evidence.Where(e=>!e.Record.Sensitive && (!retain || e.Reviewed)))image.Retain=retain;Refresh(); }
    public async Task CorrectAsync(string category,string field,string original,string corrected,string provenance,bool verified)
    {
        if(!Idle || string.IsNullOrWhiteSpace(corrected) || string.IsNullOrWhiteSpace(provenance) || corrected.Length>2000 || provenance.Length>1000)throw new InvalidOperationException("Correction needs an editable inspection, bounded value and provenance");
        await EnsureWorkspaceAsync(CancellationToken.None);
        original=Corrections.LastOrDefault(c=>c.Category==category && c.Field==field)?.OriginalValue??original;
        var correction=new SpecificationCorrection(category,field,original,corrected,DateTimeOffset.UtcNow,provenance,verified);
        Corrections.Add(correction);approval.FactsChanged();approval.EvidenceChanged();
        try{await PersistCheckpointAsync(CancellationToken.None);}catch{Corrections.Remove(correction);throw;}
        UpdateRows();Refresh();
    }
    public string ListingText=>ListingSpecifications.Create(results,Corrections);
    private long PendingBytes()=>Evidence.Sum(e=>(long)e.Record.Png.Length)+NativeArtifacts.Sum(a=>(long)a.Record.Bytes.Length);

    private async Task SaveAsync(CancellationToken cancellation)
    {
        await TraceAsync("Inspection","","Technician-authorized","Background save","Started",0);
        var snapshot = new InspectionSnapshot(InspectionId, StartedUtc, Laptop, results.ToArray(), Evidence.Select(e => e.Record).ToArray(), approval, UnresolvedItems(), workspace, untrackedAcknowledged ? untracked : [],NativeArtifacts.Select(a=>a.Record).ToArray(),outcomes.ToArray(),Corrections.ToArray());
        var result = await ReportWriter.SaveAsync(Path.Combine(root, "LAPTOP REPORTS"), snapshot, new Progress<string>(s => Status = s), cancellation);
        SavedFolder = result.Folder;
        if(evidenceWorkspace is not null)await evidenceWorkspace.CheckpointAsync(Laptop,results.ToArray(),outcomes.ToArray(),Corrections.ToArray(),SavedFolder);
        Status = "SAVED — SHA-256 integrity verified. " + result.FilesVerified + " files. Completed with unresolved alpha items.\n" + result.Folder;
        Log("SaveVerified", "CompletedWithUnresolvedItems", result.Seconds); Refresh();
        await TraceAsync("Inspection","","Technician-authorized","Background save integrity","Verified",result.Seconds);
        await TraceAsync("Inspection","","Technician-authorized","Background evidence buffer copy","Completed",result.BufferCopySeconds,"Byte copies ran off the dispatcher");
    }

    private string[] UnresolvedItems() => new[]
    {
        "Automatic evidence remains subject to genuine process/page/device verification. Missing evidence is unresolved, never replaced by a command projection.",
        "Collector observations remain reported unless independently established. Technician corrections preserve their own provenance. Historical report import remains unavailable.",
        "Cloud Autopilot registration and actual MDM enrollment are NOT VERIFIED. User workplace results apply only to the query token.",
        "Public listing export excludes identifiers and labels reported values. Native originals require separate review and selection."
    }.Concat(targets.Length>0&&!targets.Any(t=>t.Category=="GPU")?["GPU evidence applicability unresolved: no physical adapter target established; inspect Graphics observations and provider warnings."]:Array.Empty<string>())
    .Concat(RecoveryIssues.Select(issue=>"Private staging recovery: "+issue))
    .Concat(targets.Length>0&&!targets.Any(t=>t.Category=="Storage")?["Storage evidence applicability unresolved: no verified internal drive target established; external and unknown drives are not substituted."]:Array.Empty<string>())
    .Concat(targets.Where(t=>!Evidence.Any(e=>e.Record.DeviceId==t.Id)).Select(t=>"Missing evidence: "+t.Label+"; "+(outcomes.LastOrDefault(o=>o.TargetId==t.Id)?.Reason??"Not attempted")))
    .Concat(results.Where(r => r.Status != "Complete").Select(r => r.Collector + ": " + r.Status + "; " + string.Join(" ", r.Errors.Concat(r.Warnings)))).ToArray();

    private void UpdateRows()
    {
        dispatcher.VerifyAccess();
        Rows.Clear();
        var name = SelectedCategory switch { "System Information" => "Identity", "CPU" => "Cpu", "GPU" or "Display" => "Graphics", "Windows Version" or "Windows Activation" => "Windows", "Remote Management" => "Management", "Hardware Security"=>"Hardware", _ => SelectedCategory };
        if(IsReview){foreach(var entry in results){name=entry.Collector;Flatten(entry.Observations,name,0);}return;}
        var result = results.FirstOrDefault(r => r.Collector == name);
        if (result is null) { Rows.Add(new("Collection", "Not collected or unavailable in this alpha", "UNKNOWN")); return; }
        Flatten(result.Observations, "", 0);
        void Flatten(JsonElement element, string path, int depth)
        {
            if (depth > 8 || Rows.Count >= 400) return;
            if (element.ValueKind == JsonValueKind.Object)
                foreach (var field in element.EnumerateObject()) Flatten(field.Value, path.Length == 0 ? field.Name : path + " / " + field.Name, depth + 1);
            else if (element.ValueKind == JsonValueKind.Array)
            {
                var index = 0; foreach (var child in element.EnumerateArray().Take(32)) Flatten(child, path + " [" + (++index) + "]", depth + 1);
            }
            else
            {
                var value = element.ValueKind is JsonValueKind.Null or JsonValueKind.Undefined ? "Unavailable" : element.ToString();
                if (element.ValueKind == JsonValueKind.Number && (path.EndsWith("Bytes") || path.EndsWith("Capacity") || path.EndsWith("Size")) && element.TryGetDouble(out var bytes) && bytes > 1024 * 1024)
                    value += " bytes (" + (bytes / 1073741824).ToString("0.##") + " GiB)";
                var correction=Corrections.LastOrDefault(c=>c.Category==SelectedCategory && c.Field==path);
                Rows.Add(new(path,correction is null?value:correction.CorrectedValue+" (original: "+correction.OriginalValue+")",correction is null?value=="Unavailable"?"UNKNOWN":"REPORTED":correction.TechnicianVerified?"TECHNICIAN VERIFIED":"CORRECTED — UNVERIFIED"));
            }
        }
    }

    private static string StringValue(JsonElement value, string name) => value.ValueKind == JsonValueKind.Object && value.TryGetProperty(name, out var child) ? child.ToString() : "Unknown";
    private async Task TraceAsync(string category,string target,string mode,string stage,string state,double seconds,string reason="",string? operationId=null)
    {
        try{await CaptureJournal.WriteAsync(root,InspectionId,new(operationId??Guid.NewGuid().ToString("N"),category,target,mode,stage,state,seconds,reason));}
        catch(Exception error)when(error is IOException or UnauthorizedAccessException){DiagnosticWarning="Detailed diagnostic logging failed; preserve Working and check output storage before continuing.";Changed(nameof(DiagnosticWarning));}
    }
    private void Log(string operationName, string classification, double seconds)
    {
        // Fixed event fields only. No raw output, account identifiers, paths or images.
        var text = JsonSerializer.Serialize(new { Time = DateTimeOffset.UtcNow, Operation = operationName, Classification = classification, Seconds = seconds }) + Environment.NewLine;
        _ = Task.Run(async () =>
        {
            await logGate.WaitAsync();
            try
            {
                var folder = Path.Combine(root, "Logs"); Directory.CreateDirectory(folder);
                await File.AppendAllTextAsync(Path.Combine(folder, InspectionId + ".jsonl"), text);
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException)
            {
                var dispatcher = System.Windows.Application.Current?.Dispatcher;
                if (dispatcher is not null && !dispatcher.HasShutdownStarted) _ = dispatcher.BeginInvoke(() =>
                { DiagnosticWarning = "Diagnostic logging is unavailable. Preserve the active workspace and check output access."; Changed(nameof(DiagnosticWarning)); });
            }
            finally { logGate.Release(); }
        });
    }
    private void Refresh()
    {
        foreach (var name in new[] { nameof(SaveBlocker), nameof(Capability), nameof(Unresolved), nameof(SpecsReviewed), nameof(UnresolvedAcknowledged), nameof(PrivacyApproved), nameof(FinalApproved), nameof(Idle), nameof(ProgressSummary),nameof(ContentsSummary),nameof(CanAssist),nameof(CanCapture),nameof(CanPreview),nameof(CanRedact),nameof(CaptureCapabilities),nameof(SpecificationOnlyAcknowledged),nameof(PreviewExplanation) }) Changed(name);
        CommandManager.InvalidateRequerySuggested();
    }
    public void Tick() => Changed(nameof(Elapsed));
    public void RecordStartup(double seconds) => Log("Startup", "WPF window shown; UAC excluded", seconds);
    public async Task<object> AutomateAsync(string command,string? id=null)
    {
        dispatcher.VerifyAccess();
        if(id?.Length>128)throw new ArgumentException("Invalid target identity");
        switch(command)
        {
            case "status":
                return new{Version,InspectionId,Busy,Status,ProgressSummary,SelectedCategory,SelectedTarget=SelectedTarget?.Id,SelectedEvidence=SelectedEvidence?.Record.Id,StagingConsent,SaveAllowed=Save.CanExecute(null),FinalApproved,PrivacyApproved};
            case "targets":return targets.Select(t=>new{t.Id,t.Category,t.Label,Images=Evidence.Count(e=>e.Record.DeviceId==t.Id)}).ToArray();
            case "evidence":return Evidence.Select(e=>new{e.Record.Id,e.Record.DeviceId,e.Record.Category,e.Record.DeviceLabel,e.Record.Kind,e.Record.VerificationMode,e.Record.SHA256,e.Record.Stages,e.Record.RecoveryStatus,Bytes=e.Record.Png.Length,e.Reviewed,e.Retain}).ToArray();
            case "failures":return outcomes.ToArray();
            case "preview":return PreviewForAutomation?.Invoke()??throw new InvalidOperationException("No dashboard preview host available");
            case "stages":
                var stageRoot=workspace;
                if(stageRoot is null)return Array.Empty<object>();
                return await Task.Run(()=>Directory.EnumerateFiles(stageRoot,"capture-trace.jsonl",SearchOption.AllDirectories).Take(128)
                    .Where(f=>new FileInfo(f).Length<=1024*1024)
                    .SelectMany(f=>File.ReadLines(f).Take(200)).Take(2000).Where(line=>line.Length<8192)
                    .Select(line=>{using var d=JsonDocument.Parse(line);var e=d.RootElement;return new{Category=e.GetProperty("Category").GetString(),TargetId=e.GetProperty("TargetId").GetString(),Stage=e.GetProperty("Stage").GetString(),State=e.GetProperty("State").GetString(),ElapsedSeconds=e.GetProperty("ElapsedSeconds").GetDouble()};}).ToArray());
            case "select-target":
                var target=targets.SingleOrDefault(t=>t.Id==id)??throw new ArgumentException("Unknown target");
                if(Busy)throw new InvalidOperationException("Wait for the active operation before selecting a target");
                SelectedCategory=target.Category;SelectedTarget=target;return new{Target=target.Id,Evidence=SelectedEvidence?.Record.Id};
            case "select-evidence":
                var image=Evidence.SingleOrDefault(e=>e.Record.Id==id)??throw new ArgumentException("Unknown evidence");
                if(Busy)throw new InvalidOperationException("Wait for the active operation before selecting evidence");
                var matching=targets.SingleOrDefault(t=>t.Id==image.Record.DeviceId);
                if(matching is null)SelectedCategory="Evidence Review";else{SelectedCategory=matching.Category;SelectedTarget=matching;}
                SelectedEvidence=image;return new{Evidence=SelectedEvidence?.Record.Id};
            case "start":
            case "collect-specifications":
                if(!Collect.CanExecute(null))throw new InvalidOperationException("Collection requires session consent and an idle, recoverable inspection");
                if(results.Count>0)throw new InvalidOperationException("Already collected; use a bounded target retry");
                if(command=="start")Collect.Execute(null);else _=RunAsync(CollectAsync);
                return new{Accepted=true};
            case "retry-target":
                if(Busy)throw new InvalidOperationException("An operation is already active");
                var retry=targets.SingleOrDefault(t=>t.Id==id)??throw new ArgumentException("Unknown target");
                if(outcomes.Count(o=>o.TargetId==id)>=5)throw new InvalidOperationException("Target retry limit reached; inspect diagnostics before continuing");
                SelectedCategory=retry.Category;SelectedTarget=retry;
                if(!Capture.CanExecute(null))throw new InvalidOperationException("Target capture is unavailable");
                Capture.Execute(null);return new{Accepted=true,Target=id};
            case "cancel":Cancel.Execute(null);return new{CancellationRequested=true};
            case "verify-staging":
                if(Busy || workspace is null)throw new InvalidOperationException("Wait for committed staging");
                var folder=workspace;var verified=await Task.Run(()=>EvidenceWorkspace.Read(folder));
                return new{Images=verified.Images.Length,Native=verified.Native.Length,Issues=verified.Issues,Verified=verified.Issues.Length==0};
            case "summary":
                // Fixed allowlist: no registration text, models, identifiers, arbitrary paths or PNG bytes.
                return new{Version,Collectors=results.Select(r=>new{r.Collector,r.Status,r.DurationSeconds,r.TimedOut}).ToArray(),Captures=outcomes.Select(o=>new{o.Category,o.Status,o.Seconds}).ToArray(),Images=Evidence.Count,Native=NativeArtifacts.Count,PhysicalValidationClaimed=false,FinalReportSaved=SavedFolder is not null};
            default:throw new ArgumentException("Unsupported automation command. Privacy approval, retention and real report saving are manual only.");
        }
    }
    private void Changed([CallerMemberName] string? name = null) { dispatcher.VerifyAccess(); PropertyChanged?.Invoke(this, new(name)); }
}

public sealed class AsyncCommand(Func<Task> execute, Func<bool> enabled) : ICommand
{
    public bool CanExecute(object? parameter) => enabled();
    public async void Execute(object? parameter) { if(enabled()) await execute(); }
    public event EventHandler? CanExecuteChanged { add => CommandManager.RequerySuggested += value; remove => CommandManager.RequerySuggested -= value; }
}
public sealed class ActionCommand(Action action) : ICommand
{
    public bool CanExecute(object? parameter) => true;
    public void Execute(object? parameter) => action();
    public event EventHandler? CanExecuteChanged { add { } remove { } }
}
