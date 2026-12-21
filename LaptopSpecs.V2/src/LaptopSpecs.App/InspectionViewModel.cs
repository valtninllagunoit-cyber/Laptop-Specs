﻿using System.Collections.ObjectModel;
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
public sealed record TargetReviewRow(CaptureTarget Target,int Captured,int Included)
{
    public string Label=>Target.Label;
    public string Summary=>$"{Captured} captured · {Included} included"+(Included==0?" — NOT IN REPORT":"");
}

public sealed class NativeArtifactItem(NativeArtifact record, Action changed) : INotifyPropertyChanged
{
    public NativeArtifact Record {get;private set;}=record;
    public string Label=>Record.Category+" — "+Record.Name+" (sensitive)";
    public bool Reviewed {get=>Record.PrivacyReviewed;set{Record=Record with{PrivacyReviewed=value};PropertyChanged?.Invoke(this,new(null));changed();}}
    public bool Retain {get=>Record.Retain;set{Record=Record with{Retain=value};PropertyChanged?.Invoke(this,new(null));changed();}}
    public event PropertyChangedEventHandler? PropertyChanged;
}

public sealed partial class EvidenceItem(EvidenceRecord record, Action changed) : INotifyPropertyChanged
{
    private WeakReference<BitmapImage>? preview;
    public EvidenceRecord Record { get; private set; } = record;
    public string Label => (Record.DeviceLabel??Record.Category) + " — " + (Record.Category=="Remote Management" ? EvidencePresentation.Page(Record).Caption+" — " : "") + Record.VerificationMode + " — " + Record.SHA256[..8];
    public string Details => Record.CaptureMethod + " | " + Record.SHA256 + "\n" + Record.IdentityProof;
    public bool Retain { get => Record.Retain; set { ProposalOverride=value; Record = Record with { Retain = value, ExclusionReason = value ? "" : "Technician excluded" }; Changed(); } }
    public bool Reviewed { get => Record.PrivacyReviewed; set { if(!value) ProposalOverride=false; Record = Record with { PrivacyReviewed = value, Retain=value && Record.Retain, ExclusionReason=value?Record.ExclusionReason:"Privacy review withdrawn" }; Changed(); } }
    public bool ReviewedAndIncluded
    {
        get=>Reviewed && Retain;
        set { ProposalOverride=value; Record=Record with {PrivacyReviewed=value || Record.PrivacyReviewed,Retain=value,ExclusionReason=value?"":"Technician excluded"};Changed(); }
    }
    public bool CanClassifyOrdinary => Reviewed && Record.Category is "CPU" or "Memory" or "Storage" or "GPU";
    public bool Ordinary { get => !Record.Sensitive; set { if (value && !CanClassifyOrdinary) throw new InvalidOperationException("Review actual contents first; this category cannot be bulk-classified ordinary"); Record = Record with { Sensitive = !value, PrivacyClassification = value ? "Ordinary — technician inspected contents" : "Sensitive — explicit review required" }; Changed(); } }
    public BitmapImage Image
    {
        get
        {
            if (preview is not null && preview.TryGetTarget(out var cached)) return cached;
            var image = new BitmapImage(); using var stream = new MemoryStream(Record.Png, false);
            image.BeginInit(); image.CacheOption = BitmapCacheOption.OnLoad; image.StreamSource = stream; image.EndInit(); image.Freeze(); preview = new(image); return image;
        }
    }
    public event PropertyChangedEventHandler? PropertyChanged;
    private void Changed() { PropertyChanged?.Invoke(this, new(null)); changed(); }
}

public sealed partial class InspectionViewModel : INotifyPropertyChanged
{
    public Func<object>? PreviewForAutomation {get;set;}
    private readonly Dispatcher dispatcher = Dispatcher.CurrentDispatcher;
    public string Version => "Laptop Specs v2.0.0 Alpha 5.4 Quick Inspection · "+typeof(InspectionViewModel).Assembly.GetCustomAttributes(typeof(System.Reflection.AssemblyInformationalVersionAttribute),false).Cast<System.Reflection.AssemblyInformationalVersionAttribute>().FirstOrDefault()?.InformationalVersion;
    public string InspectionId { get; private set; } = Guid.NewGuid().ToString("N")[..12];
    public DateTimeOffset StartedUtc { get; private set; } = DateTimeOffset.UtcNow;
    public string Privilege { get; }
    public string Laptop { get; private set; } = "Ready for computer inspection";
    public ObservableCollection<string> Categories { get; } = new(["System Information", "CPU", "Memory", "Storage", "GPU", "Display", "Battery", "Windows Version", "Windows Activation", "Remote Management", "Hardware Security", "Evidence Review", "Final Report"]);
    public ObservableCollection<SpecificationRow> Rows { get; } = [];
    public ObservableCollection<EvidenceItem> Evidence { get; } = [];
    public ObservableCollection<NativeArtifactItem> NativeArtifacts {get;}=[];
    public bool IsReview => SelectedCategory is "Evidence Review" or "Final Report";
    public int ReviewedImageCount=>Evidence.Count(e=>e.Reviewed);
    public string ReviewSelectionSummary=>$"{Evidence.Count(e=>e.Retain)} of {Evidence.Count} images included · {NativeArtifacts.Count(a=>a.Retain)} native files · {ReviewedImageCount} reviewed · {Evidence.Count(e=>!e.Retain)} excluded";
    public string IncludeReviewedCaption=>$"Include all reviewed images ({ReviewedImageCount})";
    public string CoverageSummary=>$"Device coverage: {ReviewCoverage.Count(r=>r.Included>0)} of {targets.Length} included · {ReviewCoverage.Count(r=>r.Target.Category=="GPU" && r.Included==0)} GPU(s) not in report";
    public bool CanIncludeReviewed=>Idle && ReviewedImageCount>0;
    public bool CanReviewSave=>Idle && results.Count>0 && !RecoveryBlocked;
    public IEnumerable<TargetReviewRow> ReviewCoverage=>targets.Select(t=>new TargetReviewRow(t,Evidence.Count(e=>e.Record.DeviceId==t.Id),Evidence.Count(e=>e.Record.DeviceId==t.Id && e.Retain)));
    public string RetentionPlanDetails=>string.Join("\n",ReviewCoverage.Select(t=>t.Label+": "+t.Summary))+
        "\n\nINCLUDED IMAGES:\n"+string.Join("\n",Evidence.Where(e=>e.Retain).Select(e=>e.Label))+
        "\n\nINCLUDED NATIVE FILES:\n"+string.Join("\n",NativeArtifacts.Where(a=>a.Retain).Select(a=>a.Label));
    public IEnumerable<EvidenceItem> OrderedReviewEvidence => Evidence.OrderBy(e=>e.Record.Category).ThenBy(e=>EvidencePresentation.Priority(e.Record)).ThenBy(e=>EvidencePresentation.Page(e.Record).Number).ThenByDescending(e=>e.Record.CapturedUtc);
    public IEnumerable<EvidenceItem> CategoryEvidence=>OrderedReviewEvidence.Where(e=>IsReview || (e.Record.Category==SelectedCategory && e.Record.DeviceId==SelectedTarget?.Id));
    private CaptureTarget[] targets=[];
    private readonly List<CaptureOutcome> outcomes=[];
    public IEnumerable<CaptureTarget> CategoryTargets=>targets.Where(t=>t.Category==SelectedCategory);
    private CaptureTarget? selectedTarget;
    private readonly Dictionary<string,string> selectedImageIds = new();
    private bool selectingDefault;
    private void SelectPreferredEvidence()
    {
        var candidates=CategoryEvidence.ToArray();
        var preferred=candidates.FirstOrDefault(e=>e.Record.DeviceId is string id && selectedImageIds.GetValueOrDefault(id)==e.Record.Id);
        preferred??=candidates.FirstOrDefault(e=>e.Record.Id==EvidencePresentation.Preferred(candidates.Select(e=>e.Record))?.Id);
        selectingDefault=true;try{SelectedEvidence=preferred;}finally{selectingDefault=false;}
    }
    public CaptureTarget? SelectedTarget {get=>selectedTarget;set{selectedTarget=value;Changed(); Changed(nameof(CategoryEvidence)); SelectPreferredEvidence(); UpdateRows(); Refresh();}}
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
    private readonly HashSet<UtilityLease> leases=[];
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
    public bool CanAssist => Idle && SelectedTarget?.Category is "GPU" or "Storage" or "Remote Management";
    public bool CanCapture => Idle && SelectedTarget is not null && !RecoveryBlocked;
    public string CaptureCapabilities => SelectedTarget is null ? "No capture target: review specifications and missing applicability." : $"Automatic/retry: supported. Assisted: {(SelectedTarget.Category is "GPU" or "Storage" or "Remote Management" ? "supported" : "unsupported")}. PNG import: supported, technician-provided. Native report: {(SelectedTarget.Category is "Battery" or "Remote Management" ? "supported" : "not applicable")}. Synthetic projections: never accepted as genuine evidence.";
    public bool SpecificationOnlyAcknowledged {get=>approval.SpecificationOnlyAcknowledged;set{approval.SpecificationOnlyAcknowledged=value;Refresh();}}
    private bool stagingConsent;
    public bool StagingConsent { get=>stagingConsent; set{stagingConsent=value;Changed();if(value && !Busy && results.Count==0)Status="Private staging authorized for this session. Ready for automatic inspection; final retention and saving remain unapproved.";Refresh();} }
    public string SelectedCategory { get => category; set { category = value; Changed(); UpdateRows(); SelectedTarget=CategoryTargets.FirstOrDefault(); Changed(nameof(CategoryTargets));Changed(nameof(CategoryEvidence));Changed(nameof(CategoryCaptureStatus));Changed(nameof(IsReview));Refresh(); } }
    public EvidenceItem? SelectedEvidence { get => selectedEvidence; set { if(value is not null && !CategoryEvidence.Contains(value)) value=null; selectedEvidence = value; if(!selectingDefault && value?.Record.DeviceId is string id) selectedImageIds[id]=value.Record.Id; Changed(); Changed(nameof(Preview));Changed(nameof(CanPreview));Changed(nameof(CanRedact));Changed(nameof(PreviewExplanation)); } }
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
        if(deploymentRoot==null && Path.TrimEndingDirectorySeparator(ReportWriter.OutputRoot(root))!=Path.TrimEndingDirectorySeparator(root)){
            usbRoot=ReportWriter.OutputRoot(root);
            root=SafePaths.Child(usbRoot,"DIAGNOSTICS/Alpha-5.4");
        }
        media=new VolumeAnchor(outputRoot);
        // Data placement is independent of the executable's immutable runtime/bridge location.
        this.execution=execution??new InspectionExecution(AppContext.BaseDirectory);
        Privilege = administrator ? "Administrator" : "Development limited mode — standard user";
        Collect = new(() => RunAsync(async token=>{
            var wall=Stopwatch.StartNew();
            var state="Failed";
            try {await CollectAsync(token);await RetryTimedOutCollectorsAsync(token);await CaptureAllAsync(token);state="Finished";}
            catch(OperationCanceledException){state="Cancelled";throw;}
            finally {_=TraceAsync("Inspection","","Automatic","Automatic critical path",state,wall.Elapsed.TotalSeconds);}
        }), () => Idle && StagingConsent && !RecoveryBlocked);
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
        try {
            var check=Stopwatch.StartNew();
            await VerifyMediaAsync();
            // Alpha 4.8: rides with the collection-start batch instead of a separate first write to the new diagnostics folder.
            if(StagingConsent)orchestration.Enqueue(NewEvent("Inspection","","Automatic","Output volume verification","Verified",check.Elapsed.TotalSeconds));
            batchClock.Restart(); await action(operation.Token); }
        catch (OperationCanceledException) { Status = "Operation cancelled. Existing observations and evidence remain available.";await TraceAsync(SelectedCategory,"","Technician-controlled","Dashboard operation","Cancelled",0); }
        catch (Exception error)
        {
            SaveFailed=saving;
            var reference = "Diagnostic write unavailable";
            try { reference = await ExceptionJournal.WriteAsync(root, "Dashboard command / " + SelectedCategory, error); }
            catch { DiagnosticWarning = "Private exception logging failed. Check output access and preserve the displayed error."; Changed(nameof(DiagnosticWarning)); }
            Status = "Operation failed: " + error.Message + "\nPrivate diagnostic reference: " + reference + ". Existing staging and pending evidence remain available.";
            Log("OperationFailed", error.GetType().Name, 0);
            await TraceAsync(SelectedCategory,"","Technician-controlled","Dashboard operation","Failed",0,error.Message);
        }
        finally {
            if(finishingBatch || leases.Count>0){
                var cleanup=Stopwatch.StartNew();
                var claims=leases.ToArray(); leases.Clear();
                int requested=await Task.Run(()=>claims.Count(lease=>lease.RequestClose()));
                _=TraceAsync("Inspection","","Automatic","Window cleanup","Completed",cleanup.Elapsed.TotalSeconds,
                    $"{requested} close requests from {claims.Length} verified launches. Unproven ownership preserved.");
            }
            if(finishingBatch){
                finishingBatch=false;PresentGallery?.Invoke();
                _=TraceAsync("Inspection","","Automatic","Foreground","Started",0);
                var focus=Stopwatch.StartNew();
                var returned=ReturnToApp?.Invoke()??"No interactive host";
                _=TraceAsync("Inspection","","Automatic","Foreground",returned,focus.Elapsed.TotalSeconds);
                reviewClock.Restart();
            }
            // Alpha 4.9: the dashboard becomes usable at once; the export waits for the ordered journal in the background.
            QueuePerformanceExport();
            operation.Dispose(); operation=null; saving=false; activeTarget=null;retryScope=null;retrying=false;pending.Clear();Busy=false;
        }
    }

    private async Task CollectAsync(CancellationToken cancellation,string[]? rediscover=null)
    {
        if (!StagingConsent) throw new InvalidOperationException("Allow private structured hardware staging before collection.");
        finishingBatch=true;
        workspace ??= SafePaths.Child(root, "Working/"+InspectionId);
        var folder=workspace;
        await Task.Run(()=>Directory.CreateDirectory(folder),cancellation);
        // Alpha 4.8: the recovery manifest (a flushed, atomic write) is created alongside the first collectors instead of
        // ahead of them. Collectors only write their nonce result folders; every checkpoint still waits for the manifest.
        // Alpha 5.3: on the first discovery the manifest and the first timeline append wait (bounded, MediaWriteGate)
        // until the first-wave hosts have read their scripts: on the NUC's FAT32 USB those hosts waited 16.7 s for them.
        var names=CollectorRunner.Scheduled().Where(name=>rediscover?.Contains(name)??!results.Any(r=>r.Collector==name)).ToArray();
        var writeGate=new MediaWriteGate(evidenceWorkspace is null?Math.Min(names.Length,CollectorRunner.Concurrency(Environment.ProcessorCount)):0);
        var gateClock=Stopwatch.StartNew();var gateStart=DateTimeOffset.UtcNow;
        var quiet=OpenWriteGateAsync();
        async Task OpenWriteGateAsync()
        {
            if(writeGate.Expected==0)return;
            var opened=await writeGate.WaitAsync(MediaWriteGate.Bound);
            Orchestration("Collector scripts loaded before discovery media writes",gateStart,gateClock.Elapsed.TotalSeconds,writeGate.Describe(opened,gateClock.Elapsed.TotalSeconds));
        }
        journalTail=HoldJournalAsync(journalTail,quiet);
        var ensure=GatedWorkspaceAsync();
        async Task GatedWorkspaceAsync(){await quiet;await EnsureWorkspaceTimedAsync(cancellation);}
        var opening=new List<DiagnosticEvent>();
        if(results.Count==0){
            Laptop="Collecting computer information";Changed(nameof(Laptop));
            // Ends at Collection Started (Alpha 4.7 ended this stage at the startup-event write, 2.7 s early).
            if(Startup?.Stages.LastOrDefault(s=>s.Name=="Consent to automatic collection request") is {} accepted)
                Startup.Add(new("Consent accepted to automatic collection start","Completed",accepted.StartUtc,(Startup.Now-accepted.StartUtc).TotalSeconds));
            opening.AddRange([
                new DiagnosticEvent(Guid.NewGuid().ToString("N"),"Inspection","","Automatic","Startup","Completed",startupSeconds)
                    {StartUtc=loadedAt?.AddSeconds(-startupSeconds),FinishUtc=loadedAt},
                new DiagnosticEvent(Guid.NewGuid().ToString("N"),"Inspection","","Automatic","Package verification","Verified",verifySeconds)
                    {StartUtc=packageAt,FinishUtc=packageAt?.AddSeconds(verifySeconds)},
                ..Startup?.Events()??[]]);
        }
        var collectionMode=retrying?"Retry":"Automatic";
        opening.Add(NewEvent("Inspection","",collectionMode,"Collection","Started",0));
        // One ordered append for verification, startup and Collection Started; collectors do not wait for it.
        // The interim performance summary is no longer exported here: it contended with the first collectors for the USB.
        _=TraceBatchAsync(opening);
        var collectionClock=Stopwatch.StartNew();
        approval.FactsChanged(); Refresh();
        // Storage also has bounded internal fan-out. Cap concurrent hosts even on large desktops.
        using var slots = new SemaphoreSlim(CollectorRunner.Concurrency(Environment.ProcessorCount));
        Task checkpointQueue = Task.CompletedTask;
        var tasks = names.Select(async name =>
        {
            var participant=writeGate.Participant();
            try{await slots.WaitAsync(cancellation);}catch{participant();throw;}
            try
            {
                Status = "Collecting " + name;
                var began=DateTimeOffset.UtcNow;
                pending[name]=Stopwatch.StartNew();
                var op=Guid.NewGuid().ToString("N");
                var mode=retrying?"Retry":"Automatic";
                int number=collectorAttempts[name]=collectorAttempts.GetValueOrDefault(name)+1;
                var request=new DiagnosticEvent(op,name,"",mode,"Specification collection","Started",0){StartUtc=began,TimeoutSeconds=40,AttemptNumber=number};
                _=TraceBatchAsync([request]);
                // Alpha 4.9: the volume check never runs on the dispatcher. On the 4.8 workplace USB it waited behind
                // flushes and held every collector continuation (next launch, UI) for 4-8 s.
                await VerifyMediaAsync(cancellation);
                CollectorResult result;
                try { result = await execution.CollectAsync(name,workspace,cancellation,participant); }
                catch(OperationCanceledException){
                    await TraceBatchAsync([(request with {State="Cancelled",Seconds=pending[name].Elapsed.TotalSeconds}).Ended(began)]);
                    throw;
                }
                catch(Exception error) when (error is IOException or System.ComponentModel.Win32Exception or UnauthorizedAccessException)
                {
                    result=new(1,"",name,"Unavailable",DateTimeOffset.UtcNow,DateTimeOffset.UtcNow,0,false,
                        JsonSerializer.SerializeToElement<object?>(null),[],["Worker unavailable: "+error.GetType().Name],
                        JsonSerializer.SerializeToElement(new{Engine="C# supervisor"}));
                }
                var elapsed=pending[name].Elapsed.TotalSeconds;pending.Remove(name);
                var attemptResult=result;
                var previous=results.FirstOrDefault(r=>r.Collector==name);
                if(previous!=null)results.Remove(previous);
                if(previous!=null && result.Status=="Unavailable" && previous.Status!="Unavailable")
                    result=previous with {Status="Partial",Warnings=[..previous.Warnings,"Retry failed. Previous observations retained."]};
                // A retry replaces earlier observations only when it is strictly better; an equal partial result keeps the first,
                // except (Alpha 5.4) a Storage retry that resolves strictly more disks without losing any.
                else if(previous!=null && !CollectorPreference.RetryReplaces(result,previous))
                    result=previous with {Warnings=[..previous.Warnings,"Retry did not improve the result. Previous observations retained."]};
                results.Add(result); Log("Collector", result.Collector + "/" + result.Status, result.DurationSeconds);
                var batch=new List<DiagnosticEvent>{(request with {State=attemptResult.TimedOut && attemptResult.Status=="Unavailable"?"Timeout":attemptResult.Status,
                    Seconds=elapsed,Reason=string.Join("; ",attemptResult.Errors.Concat(attemptResult.Warnings)),UsedFallback=previous!=null && result!=attemptResult}).Ended(began)};
                if(attemptResult.HostOverheadSeconds is double host && !attemptResult.TimedOut)
                {
                    batch.Add(new(op,name,"",mode,"Host and transport outside collector timer","Completed",host));
                    // D3: split the opaque host phase. Process start to script start, then script start to libraries loaded.
                    if(attemptResult.HostStartSeconds is double hostStart)
                        batch.Add(new DiagnosticEvent(op,name,"",mode,"Host process start to script start","Completed",hostStart).Ended(began.AddSeconds(hostStart)));
                    var libraries=ComputerProfile.Field(attemptResult.Provenance,"LibrariesSeconds");
                    if(libraries.ValueKind==JsonValueKind.Number && libraries.GetDouble()>=0 && libraries.GetDouble()<60)
                        batch.Add(new DiagnosticEvent(op,name,"",mode,"Script start to libraries loaded","Completed",libraries.GetDouble())
                            .Ended(attemptResult.StartedUtc.AddSeconds(libraries.GetDouble())));
                }
                foreach(var provider in ComputerProfile.Rows(attemptResult.Provenance,"Providers")){
                    var duration=ComputerProfile.Field(provider,"DurationSeconds");
                    var label=ComputerProfile.Text(provider,"Provider");
                    var offset=ComputerProfile.Field(provider,"OffsetSeconds");
                    var entry=new DiagnosticEvent(op,name,"",mode,"Provider",ComputerProfile.Text(provider,"Status"),duration.ValueKind==JsonValueKind.Number?duration.GetDouble():0,label)
                        {AttemptNumber=number,Provider=label,TimeoutSeconds=label switch {"Windows activation"=>7,"Embedded OEM presence"=>5,_=>null}};
                    batch.Add(name!="Storage" && offset.ValueKind==JsonValueKind.Number && offset.GetDouble()>=0 && offset.GetDouble()<60
                        ?entry.Ended(attemptResult.StartedUtc.AddSeconds(offset.GetDouble())):entry);
                }
                _=TraceBatchAsync(batch);
            }
            finally { participant(); slots.Release(); }
            // Recovery writes can wait on the USB. They must not occupy a collector slot.
            // The batch still awaits all checkpoints before starting evidence capture.
            await ensure;
            // Queue in dispatcher order so an older snapshot cannot overwrite a newer one.
            var checkpoint = PersistAfterAsync(checkpointQueue);
            checkpointQueue = checkpoint;
            await checkpoint;
            Laptop=Profile.Model.Length>0 ? Profile.Model:Profile.Status;
            Changed(nameof(Laptop)); Changed(nameof(HardwareLine)); Changed(nameof(Unresolved)); UpdateRows();
        }).ToArray();
        async Task PersistAfterAsync(Task previous)
        {
            await previous;
            await PersistCheckpointAsync(cancellation);
        }
        try {await Task.WhenAll([..tasks,ensure]);}
        catch {await TraceAsync("Inspection","",collectionMode,"Collection",cancellation.IsCancellationRequested?"Cancelled":"Failed",collectionClock.Elapsed.TotalSeconds);throw;}
        collectionSeconds+=collectionClock.Elapsed.TotalSeconds;
        _=TraceAsync("Inspection","",collectionMode,"Collection","Finished",collectionClock.Elapsed.TotalSeconds);
        var collected = results.ToArray();
        var discovered=await Task.Run(()=>InspectionEvidencePlan.Create(collected),cancellation);
        targets=[..discovered,..targets.Where(t=>HasCapture(t) && discovered.All(d=>t.Id!=d.Id))];
        RefreshQuick();
        _=TraceAsync("Battery","","Automatic","Applicability",Profile.NoBattery?"Excluded":"Evaluated",0,Profile.Battery+" / "+Profile.Type);
        // Serialized behind the timeline; the evidence batch starts without waiting for the summary files.
        QueuePerformanceExport();
        SelectedTarget=CategoryTargets.FirstOrDefault();Changed(nameof(CategoryTargets));
        Status = $"Specification collection finished: {results.Count(r=>r.Status=="Complete")} complete, {results.Count(r=>r.Status!="Complete")} incomplete/unavailable. Beginning genuine utility evidence attempts.";
    }

    // Alpha 4.9: one bounded automatic retry for collectors whose providers ran out of time. Cold WMI on the 4.8 workplace
    // run (5a0000000009) left Storage Partial: the drive type said "Requires Verification" and disk health was missing,
    // although the same queries answer in about 1 s once warm. The retry is recorded as Retry, earlier observations are
    // kept when it fails, and it never repeats.
    public static int CollectorRank(string status)=>status switch {"Complete"=>2,"Partial"=>1,_=>0};
    public static string[] TimedOutCollectors(IEnumerable<CollectorResult> collected)=>
        collected.Where(r=>r.TimedOut && r.Status is "Partial" or "Unavailable").Select(r=>r.Collector).Distinct().ToArray();
    private async Task RetryTimedOutCollectorsAsync(CancellationToken cancellation)
    {
        var names=TimedOutCollectors(results);
        if(names.Length==0)return;
        foreach(var name in names)_=TraceAsync(name,"","Retry","Queue","Included",0,"Automatic retry after provider timeout");
        retrying=true;
        try{await CollectAsync(cancellation,names);}
        finally{retrying=false;}
    }
    private async Task CaptureAllAsync(CancellationToken cancellation)
    {
        var clock=Stopwatch.StartNew();
        bool completed=false;
        finishingBatch=true;
        _=TraceAsync("Inspection","",retrying?"Retry":"Automatic","Automatic evidence batch","Started",0);
        var queueMode=retrying?"Retry":"Automatic";
        if(Profile.NoBattery)_=TraceAsync("Battery","",queueMode,"Queue","Excluded",0,"No applicable battery");
        foreach(var n in Discovery())_=TraceAsync(n,"",queueMode,"Discovery","Unresolved",0,"No reliable target for all devices");
        // Alpha 4.8 (P5): while one capture runs, the next included target's worker starts and waits in standby.
        // It receives its request only after the current capture has finished. Disabled with --no-worker-prestart.
        HybridEvidenceRunner.StandbyWorker? standby=null;string? standbyFor=null;
        Task<HybridEvidenceRunner.StandbyWorker?>? preparing=null;string? preparingFor=null;
        var order=targets.ToArray();
        // Alpha 5.1: a page this system cannot show (with no alternative left) is not retried; its reason stays on the card.
        bool Unavailable(CaptureTarget t)=>outcomes.LastOrDefault(o=>o.TargetId==t.Id) is {} last && EvidenceCoverage.IsCapabilityUnavailable(last.Reason);
        string Skip(CaptureTarget t)=>HasCapture(t)?"Already captured":Unavailable(t)?"Capability unavailable on this system":retryScope!=null && t.Category!=retryScope?"Outside requested category":"";
        try{
        for(int position=0;position<order.Length;position++)
        {
            var target=order[position];
            cancellation.ThrowIfCancellationRequested();
            var skip=Skip(target);
            _=TraceAsync(target.Category,target.Id,queueMode,"Queue",skip==""?"Included":"Excluded",0,skip==""?"Missing genuine evidence":skip);
            if(preparing is not null){standby=await preparing;standbyFor=preparingFor;preparing=null;}
            if(standby is not null && (skip!="" || standbyFor!=target.Id)){await DiscardStandbyAsync(standby);standby=null;}
            if(skip!="")continue;
            var next=order.Skip(position+1).FirstOrDefault(t=>Skip(t)=="");
            if(next is not null && workspace is not null){
                var folder=SafePaths.Child(workspace,"Evidence-"+Guid.NewGuid().ToString("N"));
                await Task.Run(()=>Directory.CreateDirectory(folder),cancellation);
                preparing=PrepareStandbyAsync(next,folder,cancellation);preparingFor=next.Id;
            }
            var mine=standby;standby=null;
            await CaptureTargetAsync(target,cancellation,standby:mine);
            if(target.Category=="GPU" && outcomes.LastOrDefault(o=>o.TargetId==target.Id) is {Status:"Failed"} failure
                && failure.Reason.Contains("sidebar",StringComparison.OrdinalIgnoreCase))
            {
                // One delayed re-enumeration, not a guessed GPU index or unbounded retry.
                _=TraceAsync(target.Category,target.Id,"Automatic","Recovery mapping retry","Started",0,"Initial sidebar association unavailable; re-enumerate once");
                await Task.Delay(750,cancellation);await CaptureTargetAsync(target,cancellation);
            }
        }
        Status="Automatic inspection finished. Open Evidence Review for all staged images and the exact report contents before approving save.";
        Refresh();
            completed=true;
        }finally{
            // An unused standby worker is stopped and its empty attempt folder removed on every exit path.
            if(standby is not null)await DiscardStandbyAsync(standby);
            if(preparing is not null){
                HybridEvidenceRunner.StandbyWorker? late=null;
                try{late=await preparing;}catch(Exception e)when(e is OperationCanceledException or IOException or InvalidOperationException){}
                if(late is not null)await DiscardStandbyAsync(late);
            }
            _=TraceAsync("Inspection","",queueMode,"Automatic evidence batch",cancellation.IsCancellationRequested?"Cancelled":completed?"Finished":"Failed",clock.Elapsed.TotalSeconds);}
    }

    private async Task<HybridEvidenceRunner.StandbyWorker?> PrepareStandbyAsync(CaptureTarget next,string folder,CancellationToken cancellation)
    {
        var start=DateTimeOffset.UtcNow;var clock=Stopwatch.StartNew();
        HybridEvidenceRunner.StandbyWorker? worker=null;
        try{worker=await execution.PrepareAsync(next,folder,cancellation);}
        catch(Exception e)when(e is IOException or InvalidOperationException or UnauthorizedAccessException){}
        finally{Orchestration("Standby worker preparation",start,clock.Elapsed.TotalSeconds,worker is null?"Not prepared; the capture starts its own worker":"Ready for "+next.Category);}
        if(worker is null)RemoveEmptyFolder(folder);
        return worker;
    }
    private static async Task DiscardStandbyAsync(HybridEvidenceRunner.StandbyWorker worker)
    {
        await worker.DisposeAsync();
        RemoveEmptyFolder(worker.Workspace);
    }
    // Only the empty attempt folder this session created for an unused standby worker.
    private static void RemoveEmptyFolder(string folder)
    {
        try{if(Directory.Exists(folder) && !Directory.EnumerateFileSystemEntries(folder).Any())Directory.Delete(folder,false);}
        catch(Exception e)when(e is IOException or UnauthorizedAccessException){}
    }
    private async Task CaptureTargetAsync(CaptureTarget target,CancellationToken cancellation,bool assisted=false,int? index=null,HybridEvidenceRunner.StandbyWorker? standby=null)
    {
        try{await CaptureTargetCoreAsync(target,cancellation,assisted,index,standby);}
        finally{if(standby is not null)await standby.DisposeAsync();} // No-op once the runner has claimed it.
    }
    private async Task CaptureTargetCoreAsync(CaptureTarget target,CancellationToken cancellation,bool assisted,int? index,HybridEvidenceRunner.StandbyWorker? standby)
    {
        workspace??=SafePaths.Child(root,"Working/"+InspectionId);
        var attemptFolder=standby?.Workspace??SafePaths.Child(workspace,"Evidence-"+Guid.NewGuid().ToString("N"));
        await Task.Run(()=>Directory.CreateDirectory(attemptFolder),cancellation);
        await EnsureWorkspaceAsync(cancellation);
        await VerifyMediaAsync(cancellation);stepClock.Restart();activeTarget=target;
        RefreshQuick();
        Status="Capturing "+target.Label+". Accepted pixels will be privately staged before preview; final retention remains your decision.";
        var began=DateTimeOffset.UtcNow;
        var clock=Stopwatch.StartNew();CaptureAttempts++;
        var number=outcomes.Count(o=>o.TargetId==target.Id)+1;
        var operationId=Guid.NewGuid().ToString("N");var mode=assisted?"Technician-assisted":retrying||number>1?"Retry":"Automatic";var terminal="Failed";var reason="Capture did not finish";
        var request=new DiagnosticEvent(operationId,target.Category,target.Id,mode,"Attempt","Started",0,
            number>1?outcomes.Last(o=>o.TargetId==target.Id).Reason:""){
            AttemptNumber=number,StartUtc=began,TimeoutSeconds=HybridEvidenceRunner.TimeoutSeconds(target.Category,assisted),CriticalPath=finishingBatch&&!retrying};
        // Ordered append; the worker starts without waiting for the USB write (Alpha 4.8, D6).
        _=TraceBatchAsync([request]);
        bool? fallback=null;
        var batch=new List<DiagnosticEvent>();
        void Record(string stage,string state,double duration,string note="") =>
            batch.Add(new(operationId,target.Category,target.Id,mode,stage,state,duration,note));
        try
        {
            var result=await execution.CaptureAsync(target,InspectionId,attemptFolder,cancellation,assisted,index,standby);
            if(result.Images.Length>0)fallback=result.Images.Any(i=>i.CaptureMethod.Contains("CopyFromScreen"));
            foreach(var part in result.Timings)Record(part.Stage,"Completed",part.Seconds);
            await VerifyMediaAsync(cancellation);
            if(execution is InspectionExecution)
                foreach(var image in result.Images)if(UtilityLease.From(image) is {} claim)leases.Add(claim);
            var staging=Stopwatch.StartNew();
            foreach(var image in result.Images) await AddEvidenceAsync(image,cancellation);
            if(result.Images.Length>0)Record("Image staging","Completed",staging.Elapsed.TotalSeconds);
            var nativeStaging=Stopwatch.StartNew();
            foreach(var artifact in result.Artifacts)
            {
                if(PendingBytes()+artifact.Bytes.Length>512L*1024*1024) throw new InvalidOperationException("Pending private evidence memory budget reached; review existing evidence before further retries");
                await Task.Run(()=>evidenceWorkspace!.StageNativeAsync(artifact,cancellation),cancellation);
                NativeArtifacts.Add(new(artifact,()=>{approval.EvidenceChanged();Refresh();}));
            }
            // D6: native artifact staging was inside the attempt but untimed.
            if(result.Artifacts.Length>0)Record("Native artifact staging","Completed",nativeStaging.Elapsed.TotalSeconds,result.Artifacts.Length+" artifacts");
            if(target.Category=="Battery" && result.NativeObservations.ValueKind==JsonValueKind.Object)
            {
                var existing=results.FindIndex(r=>r.Collector=="Battery");
                if(existing>=0){
                    var original=results[existing];
                    var structured=ComputerProfile.Field(original.Observations,"StructuredCollection");
                    if(structured.ValueKind==JsonValueKind.Undefined)structured=original.Observations;
                    var native=result.NativeObservations;
                    var prior=ComputerProfile.Field(original.Observations,"NativeReport");
                    var packs=ComputerProfile.Rows(native,"Batteries");
                    bool complete=packs.Length>0 && packs.All(ComputerProfile.ValidCapacity) && ComputerProfile.Text(native,"Status")=="Complete"
                        && ComputerProfile.Text(native,"VerifiedSection")!="NoInstalledBatteries";
                    bool timedOut=ComputerProfile.Text(native,"ProviderTimedOut")=="True";
                    var priorPacks=ComputerProfile.Rows(prior,"Batteries");
                    if(priorPacks.Length==0)priorPacks=ComputerProfile.Rows(original.Observations,"EarlierBatteries");
                    var updated=original with{Status=complete?"Complete":"Partial",TimedOut=timedOut,
                        Observations=JsonSerializer.SerializeToElement(new{StructuredCollection=structured,NativeReport=native,EarlierBatteries=priorPacks})};
                    results[existing]=updated;
                    var label=Profile.BatteryEvidenceStatus(result.Outcome);
                    results[existing]=updated with{Warnings=complete?[]:[label]};
                    Record("Native report assessment",timedOut?"Timeout":updated.Status,0,label);
                    approval.FactsChanged();UpdateRows();
                }
            }
            UpdateRows();
            outcomes.Add(result.Outcome);Log("Capture",target.Category+"/"+result.Outcome.Status,result.Outcome.Seconds);
            terminal=result.Outcome.Status;reason=result.Outcome.Reason;
            foreach(var image in result.Images)
            {
                foreach(var stage in image.Stages)Record(stage.Stage,"Completed",stage.Seconds);
            }
            if(target.Category=="Windows Activation" && result.Images.Length!=0)
                Record("License comparison",Profile.ActivationCheck(result.Images[0].IdentityProof),0);
            Status=target.Label+": "+result.Outcome.Status+" — "+result.Outcome.Reason;
        }
        catch(OperationCanceledException){terminal="Cancelled";reason="Technician cancelled capture; prior evidence preserved";outcomes.Add(new(target.Id,target.Category,target.Label,terminal,reason,clock.Elapsed.TotalSeconds));throw;}
        catch(Exception error) when(error is not OperationCanceledException)
        {
            terminal="Failed";reason=error.Message;
            outcomes.Add(new(target.Id,target.Category,target.Label,"Failed",error.Message,clock.Elapsed.TotalSeconds));
            Status=target.Label+": capture failed — "+error.Message+". Existing evidence preserved.";
            try { await ExceptionJournal.WriteAsync(root,"Capture / "+target.Category,error); }
            catch (Exception journalError) when (journalError is IOException or UnauthorizedAccessException) { DiagnosticWarning="Capture logging unavailable. Check storage."; }
        }
        finally{
            activeTarget=null;
            try{
                await VerifyMediaAsync();
                var trace=SafePaths.Child(attemptFolder,"capture-trace.jsonl");
                if(File.Exists(trace)){
                    var records=await File.ReadAllLinesAsync(trace);
                    double offset=0;
                    string last="Worker runtime initialization";
                    var checkpoints=new List<DiagnosticEvent>();
                    foreach(var record in records){
                        using var json=JsonDocument.Parse(record);var row=json.RootElement;
                        var end=row.GetProperty("ElapsedSeconds").GetDouble();
                        if(end>=offset){
                            var stamp=row.GetProperty("TimeUtc").GetDateTimeOffset();
                            checkpoints.Add(new DiagnosticEvent(operationId,target.Category,target.Id,mode,last,"Checkpoint",end-offset,"Interval to next worker checkpoint"){
                                StartUtc=stamp.AddSeconds(offset-end),FinishUtc=stamp,AttemptNumber=number});
                        }
                        offset=end;last=ComputerProfile.Text(row,"Stage");
                        if(last=="Worker runtime initialization")last="Worker setup after initialization";
                    }
                    await VerifyMediaAsync();
                    batch.AddRange(checkpoints);
                }
            }catch(Exception){DiagnosticWarning="Partial worker timing. Preserve original traces.";}
            if(assisted)assistedSeconds+=clock.Elapsed.TotalSeconds;else automaticSeconds+=clock.Elapsed.TotalSeconds;
            batch.Add((request with {State=terminal,Seconds=clock.Elapsed.TotalSeconds,Reason=reason,UsedFallback=fallback}).Ended(began));
            batch.Add(new(operationId,"Inspection","","Summary","Session timing","Checkpoint",sessionClock.Elapsed.TotalSeconds,$"Automatic evidence seconds={automaticSeconds:F3}; automatic collection wall seconds={collectionSeconds:F3}; assisted workflow seconds including technician waits={assistedSeconds:F3}; remaining wall time includes review, navigation outside the application, idle and orchestration overhead"));
            // Alpha 4.9: ordered, not awaited. On the 4.8 workplace USB this append took 4.0 s after every target
            // (about 40 s per batch) before the next capture could begin. Failures are still flushed durably.
            _=TraceBatchAsync(batch);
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
        AddValidated(record);
    }
    private void AddValidated(EvidenceRecord record)
    {
        var item = new EvidenceItem(record, () => { approval.EvidenceChanged(); if(!batchEditing) Refresh(); });
        _ = item.LoadThumbnailAsync();
        Evidence.Add(item); if(IsReview || record.DeviceId==SelectedTarget?.Id) SelectPreferredEvidence(); approval.EvidenceChanged(); Refresh();
        Changed(nameof(OrderedReviewEvidence));
        Changed(nameof(CategoryEvidence));
    }
    public async Task AddEvidenceAsync(EvidenceRecord record,CancellationToken cancellation=default)
    {
        dispatcher.VerifyAccess();
        await EnsureWorkspaceAsync(cancellation);
        if(record.DeviceId is null) record=record with{DeviceId=SelectedTarget?.Id??InspectionEvidencePlan.Id(record.Category,record.Category)};
        if(PendingBytes()+record.Png.Length>512L*1024*1024) throw new InvalidOperationException("Private evidence budget reached");
        // StageImageAsync already decodes and verifies the exact buffer before committing it.
        await Task.Run(()=>evidenceWorkspace!.StageImageAsync(record,cancellation),cancellation);
        AddValidated(record);
    }
    private async Task EnsureWorkspaceAsync(CancellationToken token)
    {
        if(!StagingConsent) throw new InvalidOperationException("Authorize private plaintext staging before collecting or importing evidence");
        workspace??=SafePaths.Child(root,"Working/"+InspectionId);
        if(evidenceWorkspace is null) evidenceWorkspace=await Task.Run(()=>EvidenceWorkspace.CreateAsync(workspace,InspectionId,StartedUtc,true,token),token);
    }
    public void WarmCollectorHost()
    {
        var start=DateTimeOffset.UtcNow;
        _=Task.Run(async()=>{
            var seconds=await CollectorRunner.WarmUpHostAsync(TimeSpan.FromSeconds(15));
            if(seconds is double s)Orchestration("Collector host warm-up (no script, no media access)",start,s);
        });
    }
    // D1: when the launcher's status window closed, measured from this process. The id is used only if that process
    // started at the time the launcher reported, so a reused process id is never timed.
    public void ObserveLauncherClose()
    {
        if(Startup is not {} timeline || Bootstrap.Launcher is not {} launcher)return;
        var visible=timeline.Now;
        _=Task.Run(()=>{
            try{
                if(!launcher.WaitForExit(15000))return;
                var closed=new DateTimeOffset(launcher.ExitTime.ToUniversalTime());
                var stage=new StartupTimeline.Stage("Dashboard rendered to launcher status window closed","Completed",visible,Math.Max(0,(closed-visible).TotalSeconds));
                timeline.Add(stage);Log("Startup timeline",stage.Name+" · "+stage.State,stage.Seconds);
            }catch(Exception e)when(e is ArgumentException or InvalidOperationException or System.ComponentModel.Win32Exception){}
        });
    }
    private async Task EnsureWorkspaceTimedAsync(CancellationToken token)
    {
        if(evidenceWorkspace is not null)return;
        var start=DateTimeOffset.UtcNow;var clock=Stopwatch.StartNew();
        await EnsureWorkspaceAsync(token);
        // D2: previously untimed (5.45 s on the 4.7 workplace run).
        Orchestration("Workspace creation",start,clock.Elapsed.TotalSeconds,"Recovery manifest, volume identity and flushed atomic write"+
            (evidenceWorkspace?.CreationDetail is {Length:>0} detail?"; "+detail:""));
    }
    private async Task PersistCheckpointAsync(CancellationToken token)
    {
        if(evidenceWorkspace is null)return;
        var laptop=Laptop;var collected=results.ToArray();var captured=outcomes.ToArray();var corrected=Corrections.ToArray();
        var start=DateTimeOffset.UtcNow;var clock=Stopwatch.StartNew();
        try{await Task.Run(()=>evidenceWorkspace.CheckpointAsync(laptop,collected,captured,corrected,token:token),token);}
        finally{Orchestration("Recovery checkpoint write",start,clock.Elapsed.TotalSeconds);}
    }
    public async Task RecoverAsync(string folder)
    {
        if(Busy || Evidence.Count>0 || results.Count>0)throw new InvalidOperationException("Recovery requires an empty dashboard");
        Busy=true;
        try
        {
            var recovered=await Task.Run(()=>EvidenceWorkspace.Read(folder));
            var store=await Task.Run(()=>EvidenceWorkspace.Resume(folder,recovered));
            InspectionId=recovered.Manifest.InspectionId; StartedUtc=recovered.Manifest.StartedUtc; Laptop=recovered.Manifest.Laptop;
            workspace=folder;evidenceWorkspace=store;stagingConsent=false;
            results.AddRange(recovered.Manifest.Collectors);outcomes.AddRange(recovered.Manifest.Outcomes);
            foreach(var correction in recovered.Manifest.Corrections)Corrections.Add(correction);
            targets=InspectionEvidencePlan.Create(results);
            foreach(var e in recovered.Images)AddValidated(e);
            foreach(var a in recovered.Native)NativeArtifacts.Add(new(a,()=>{approval.EvidenceChanged();Refresh();}));
            foreach(var issue in recovered.Issues)RecoveryIssues.Add(issue);
            // A volume identity survives drive-letter changes; an old absolute path does not.
            SavedFolder=recovered.Manifest.SavedReport is null?null:ResolveRecoveredReport(outputRoot,recovered.Manifest.SavedReport);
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
        var kind=Path.GetFileName(Path.GetDirectoryName(Path.TrimEndingDirectorySeparator(previousPath)));
        if(kind is not ("LAPTOP REPORTS" or "DESKTOP REPORTS" or "OTHER PC REPORTS"))throw new InvalidDataException("Invalid report category");
        return SafePaths.Child(Path.Combine(ReportWriter.OutputRoot(deploymentRoot),kind),name);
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
    // Called only after a technician confirms the exact bulk inclusion scope in the UI.
    // Does not review anything, classify ordinary, include native files or approve a report.
    public void SelectReviewedImages(bool include)
    {
        dispatcher.VerifyAccess();if(!Idle)throw new InvalidOperationException("Finish the current operation before changing image selections.");
        foreach(var image in Evidence.Where(e=>!include || e.Reviewed))image.Retain=include;
        Refresh();
    }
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
        SaveFailed=false; saving=true; RefreshQuick();
        if(reviewClock.IsRunning){reviewClock.Stop();_=TraceAsync("Inspection","","Manual","Review","Completed",reviewClock.Elapsed.TotalSeconds);}
        var op=Guid.NewGuid().ToString("N");
        var start=DateTimeOffset.UtcNow;
        var saveWall=Stopwatch.StartNew();
        var intent=new DiagnosticEvent(op,"Inspection","","Technician-authorized","Background save","Started",0){StartUtc=start,AttemptNumber=++saveAttempts};
        // Queued first in the ordered journal and flushed durably, but the report writer no longer waits for it.
        _=TraceBatchAsync([intent]);
        try {
        var snapshot = new InspectionSnapshot(InspectionId, StartedUtc, Laptop, results.ToArray(), Evidence.Select(e => e.Record).ToArray(), approval, UnresolvedItems(), workspace, untrackedAcknowledged ? untracked : [],NativeArtifacts.Select(a=>a.Record).ToArray(),outcomes.ToArray(),Corrections.ToArray(),RequireStagedMatch:evidenceWorkspace is not null);
        await VerifyMediaAsync(cancellation);
        var savingAt=DateTimeOffset.UtcNow;
        var savingClock=Stopwatch.StartNew();
        var result = await ReportWriter.SaveAsync(ReportRoot, snapshot, new Progress<string>(s => Status = s), cancellation,media);
        savingClock.Stop();
        SavedFolder = result.Folder;
        bool checkpointFailed=false;
        if(evidenceWorkspace is not null)
        {
            try { await Task.Run(()=>evidenceWorkspace.CheckpointAsync(snapshot.Laptop,snapshot.Collectors,snapshot.CaptureOutcomes!,snapshot.Corrections!,result.Folder)); }
            catch(Exception ex) { checkpointFailed=true; DiagnosticWarning="Report verified. Private recovery checkpoint failed. Preserve Working. "+ex.Message; }
        }
        VerifiedImageCount=snapshot.Evidence.Count(i=>i.Retain);
        QuickComplete=VerifiedImageCount>0;
        Status = "SAVED — SHA-256 integrity verified. " + result.FilesVerified + " files. Completed with unresolved alpha items.\n" + result.Folder;
        Log("SaveVerified", "CompletedWithUnresolvedItems", result.Seconds); Refresh();
        var batch=result.Timings.Select(s=>new DiagnosticEvent(op,"Inspection","","Technician-authorized",s.Stage,"Completed",s.Seconds)).ToList();
        batch.Add((intent with {State="Verified",Seconds=savingClock.Elapsed.TotalSeconds}).Ended(savingAt));
        batch.Add(new(op,"Inspection","","Technician-authorized","Background evidence buffer copy","Completed",result.BufferCopySeconds));
        batch.Add((intent with {Stage="Save through recovery checkpoint",State=checkpointFailed?"Failed":"Verified",Seconds=saveWall.Elapsed.TotalSeconds}).Ended(start));
        _=TraceBatchAsync(batch);
        }catch(Exception error){
            await TraceBatchAsync([(intent with {State=error is OperationCanceledException?"Cancelled":"Failed",Seconds=saveWall.Elapsed.TotalSeconds,Reason=error.Message}).Ended(start)]);
            throw;
        }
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
    .Concat(Evidence.Where(e=>e.Record.Category=="Windows Activation" && e.Record.Kind=="GenuineWindowsUtility")
        .Select(e=>Profile.ActivationCheck(e.Record.IdentityProof)).Where(s=>!s.EndsWith("agree")))
    .Concat(Profile.BatteryDiscovery?["Battery discovery incomplete. Check the native report."]:Array.Empty<string>())
    .Concat(Discovery().Where(n=>n=="Storage" && targets.Any(t=>t.Category=="Storage")).Select(n=>n+" discovery incomplete. Retry available."))
    .Concat(results.Where(r => r.Status != "Complete").Select(r => r.Collector + ": " + r.Status + "; " + string.Join(" ", r.Errors.Concat(r.Warnings)))).ToArray();

    private void UpdateRows()
    {
        dispatcher.VerifyAccess();
        Rows.Clear();
        if(SelectedCategory=="Remote Management")
        {
            var native=NativeArtifacts.LastOrDefault(a=>a.Record.Category=="Remote Management" && a.Record.Name=="dsregcmd-status.txt")?.Record.Bytes;
            var verified=CategoryEvidence.Any(e=>e.Record.Kind=="GenuineWindowsUtility");
            foreach(var fact in RegistrationSummary.Read(native,verified)) Rows.Add(new(fact.Field,fact.Value,fact.State));
            return;
        }
        var name = SelectedCategory switch { "System Information" => "Identity", "CPU" => "Cpu", "GPU" or "Display" => "Graphics", "Windows Version" or "Windows Activation" => "Windows", "Remote Management" => "Management", "Hardware Security"=>"Hardware", _ => SelectedCategory };
        if(IsReview){foreach(var entry in results){name=entry.Collector;Flatten(entry.Observations,name,0);}return;}
        var result = results.FirstOrDefault(r => r.Collector == name);
        if (result is null) { Rows.Add(new("Collection", "Not collected or unavailable in this alpha", "UNKNOWN")); return; }
        if(SelectedCategory=="Windows Activation" && result.Observations.TryGetProperty("Activation",out var activation)) { Flatten(activation,"Activation",0);return; }
        if(SelectedCategory=="Windows Version") {
            foreach(var key in new[]{"ReleaseInfo","OS"})if(result.Observations.TryGetProperty(key,out var value))Flatten(value,key,0);
            return;
        }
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
    private readonly Dictionary<string,int> collectorAttempts=[];
    private int saveAttempts;
    private Task TraceAsync(string category,string target,string mode,string stage,string state,double seconds,string reason="",string? operationId=null) =>
        TraceBatchAsync([NewEvent(category,target,mode,stage,state,seconds,reason,operationId)]);
    private static DiagnosticEvent NewEvent(string category,string target,string mode,string stage,string state,double seconds,string reason="",string? operationId=null) =>
        new DiagnosticEvent(operationId??Guid.NewGuid().ToString("N"),category,target,mode,stage,state,seconds,reason){
            // Alpha 5.3: a Started event carries its own time; the journal may write it later (discovery write gate).
            StartUtc=seconds>0 && stage is not ("Startup" or "Package verification" or "Review")?DateTimeOffset.UtcNow.AddSeconds(-seconds):state=="Started"?DateTimeOffset.UtcNow:null,
            FinishUtc=seconds>0 && stage is not ("Startup" or "Package verification")?DateTimeOffset.UtcNow:null,
            CriticalPath=stage is "Automatic critical path" or "Collection" or "Automatic evidence batch" && mode=="Automatic"?true:null};
    // Orchestration timings wait in memory and ride with the next timeline batch: attributing a gap
    // must not add another write to slow removable media.
    private readonly System.Collections.Concurrent.ConcurrentQueue<DiagnosticEvent> orchestration=new();
    private void Orchestration(string stage,DateTimeOffset start,double seconds,string reason="")=>
        orchestration.Enqueue(new DiagnosticEvent("orchestration","Inspection","",retrying?"Retry":"Automatic",stage,"Completed",seconds,reason).Ended(start));
    // Alpha 4.8: timeline appends form one ordered chain. Alpha 4.9: the chain coalesces. Events wait in one FIFO queue;
    // each link writes everything queued when it runs, so a slow removable-media append (4.0 s on the 4.8 workplace
    // USB) absorbs the events that arrived meanwhile instead of adding one more append per batch. The volume check and
    // the write never run on the dispatcher. Durable states are flushed as before; the chain is drained before every
    // performance export, and failure and cancellation paths still await their own record.
    private Task journalTail=Task.CompletedTask;
    private readonly System.Collections.Concurrent.ConcurrentQueue<(string Id,DiagnosticEvent Event)> journalQueue=new();
    // Alpha 5.3: the next journal link waits for the discovery write gate. Queued events stay in order and are coalesced.
    private static async Task HoldJournalAsync(Task previous,Task gate)
    {
        try{await previous.ConfigureAwait(false);}catch{}
        await gate.ConfigureAwait(false);
    }
    private Task TraceBatchAsync(IReadOnlyList<DiagnosticEvent> batch)
    {
        var id=InspectionId;
        while(orchestration.TryDequeue(out var item))journalQueue.Enqueue((id,item));
        foreach(var entry in batch)journalQueue.Enqueue((id,entry));
        var previous=journalTail;
        // Task.Run: even when the previous link has finished, the volume check and append start on the thread pool.
        return journalTail=Task.Run(()=>AppendJournalAsync(previous));
    }
    // Alpha 5.0: a failed append no longer drops its events. They wait here (only the serialized chain touches this
    // list), ahead of newer events, and are retried by the next link and by a bounded timer. The original exception
    // type, HResult, operation, inspection, build and last successful write are logged privately and, once the
    // timeline accepts writes again, recorded in the timeline itself. Nothing is written to the inspected computer.
    public const int RetainedJournalLimit=4000;
    private readonly List<(string Id,DiagnosticEvent Event)> retainedJournal=[];
    private int unwrittenJournalEvents,droppedJournalEvents,journalRetryTimers;
    private string? journalFailure;private int journalFailureEvents;
    private DateTimeOffset? lastJournalSuccess;private string lastJournalStage="none";
    public int UnwrittenDiagnosticEvents=>Volatile.Read(ref unwrittenJournalEvents)+Volatile.Read(ref droppedJournalEvents);
    public string? DiagnosticFailure=>journalFailure;
    private async Task AppendJournalAsync(Task previous)
    {
        try{await previous.ConfigureAwait(false);}catch{}
        var pending=new List<(string Id,DiagnosticEvent Event)>(retainedJournal);retainedJournal.Clear();
        while(journalQueue.TryDequeue(out var item))pending.Add(item);
        foreach(var group in Consecutive(pending))
        {
            var start=DateTimeOffset.UtcNow;var clock=Stopwatch.StartNew();
            CaptureJournal.WriteTiming? timing=null;
            try{
                media.Verify();timing=await CaptureJournal.WriteBatchAsync(outputRoot,group.Id,group.Events).ConfigureAwait(false);
                lastJournalSuccess=DateTimeOffset.UtcNow;lastJournalStage=group.Events[^1].Category+" / "+group.Events[^1].Stage;
                if(journalFailure is not null && retainedJournal.Count==0)await RecordJournalRecoveryAsync(group.Id).ConfigureAwait(false);
            }
            catch(Exception error){
                var description=CaptureJournal.DescribeFailure("Diagnostic timeline append",error,outputRoot);
                bool first=journalFailure is null;
                journalFailure=description;journalFailureEvents+=group.Events.Length;
                foreach(var entry in group.Events){
                    if(retainedJournal.Count<RetainedJournalLimit)retainedJournal.Add((group.Id,entry));
                    else Interlocked.Increment(ref droppedJournalEvents);
                }
                if(first)Log("DiagnosticFailure",description+$" · inspection {group.Id} · {Version} · last successful timeline write "+
                    (lastJournalSuccess?.ToString("o")??"none")+" ("+lastJournalStage+")",clock.Elapsed.TotalSeconds);
            }
            // Only slow writes are recorded, so normal operation adds no timeline volume.
            if(clock.Elapsed.TotalSeconds>=0.25)Orchestration("Diagnostic timeline write",start,clock.Elapsed.TotalSeconds,
                "Volume check and append on output media"+(timing is null?"; failed, events retained for retry":"; "+timing.Describe()));
        }
        Volatile.Write(ref unwrittenJournalEvents,retainedJournal.Count);
        if(retainedJournal.Count>0 || droppedJournalEvents>0){
            PostDiagnosticWarning(DiagnosticWarningText(retainedJournal.Count,droppedJournalEvents,journalFailure));
            ScheduleJournalRetry();
        }
    }
    // The saved report is verified independently; this text only ever describes the diagnostic timeline.
    public static string DiagnosticWarningText(int retained,int dropped,string? failure)=>
        "Detailed diagnostics (separate from the inspection report): "+
        (retained>0?$"{retained} timeline events not yet written; retrying automatically while the USB stays connected. ":"")+
        (dropped>0?$"{dropped} events exceeded the bounded retry queue and were not preserved. ":"")+
        "Cause: "+(failure??"unknown");
    private async Task RecordJournalRecoveryAsync(string id)
    {
        var note=new DiagnosticEvent("journal-recovery","Inspection","","Automatic","Diagnostic timeline write","Recovered",0,
            $"{journalFailureEvents} events were delayed and then written after: {journalFailure}"+(droppedJournalEvents>0?$"; {droppedJournalEvents} events exceeded the retry queue":"")){FinishUtc=DateTimeOffset.UtcNow};
        try{
            await CaptureJournal.WriteBatchAsync(outputRoot,id,[note]).ConfigureAwait(false);
            Log("DiagnosticRecovered",$"{journalFailureEvents} delayed events written · inspection {id}",0);
            journalFailure=null;journalFailureEvents=0;Interlocked.Exchange(ref journalRetryTimers,0);
            if(droppedJournalEvents==0)PostDiagnosticWarning("",onlyIfDiagnostic:true);
        }catch(Exception){ /* The next link retries the timeline; the failure stays reported. */ }
    }
    // Bounded: at most five timer-driven retries per failure episode, 2 s apart, always through the ordered chain.
    private void ScheduleJournalRetry()
    {
        if(Interlocked.Increment(ref journalRetryTimers)>5)return;
        _=Task.Delay(2000).ContinueWith(_=>{
            if(!dispatcher.HasShutdownStarted)dispatcher.BeginInvoke(new Action(()=>{_=TraceBatchAsync([]);}));
        },TaskScheduler.Default);
    }
    // Pushes retained and orchestration events through the chain (used before close and before exports).
    public Task FlushJournalAsync(){dispatcher.VerifyAccess();Interlocked.Exchange(ref journalRetryTimers,0);return TraceBatchAsync([]);}
    private static IEnumerable<(string Id,DiagnosticEvent[] Events)> Consecutive(List<(string Id,DiagnosticEvent Event)> items)
    {
        for(int i=0;i<items.Count;)
        {
            int j=i;while(j<items.Count && items[j].Id==items[i].Id)j++;
            yield return (items[i].Id,items.Skip(i).Take(j-i).Select(x=>x.Event).ToArray());
            i=j;
        }
    }
    private void PostDiagnosticWarning(string text,bool onlyIfDiagnostic=false)
    {
        void Apply(){
            // Recovery clears only the timeline warning, never an unrelated save or checkpoint warning.
            if(onlyIfDiagnostic && !DiagnosticWarning.StartsWith("Detailed diagnostics",StringComparison.Ordinal))return;
            DiagnosticWarning=text;Changed(nameof(DiagnosticWarning));
        }
        if(dispatcher.CheckAccess()){Apply();return;}
        if(!dispatcher.HasShutdownStarted)_=dispatcher.BeginInvoke(Apply);
    }
    // GetVolumeNameForVolumeMountPoint can wait behind a removable-media flush; keep it off the WPF dispatcher.
    private Task VerifyMediaAsync(CancellationToken token=default)=>Task.Run(media.Verify,token);
    private async Task DrainJournalAsync(){try{await journalTail;}catch{}}
    // Private Logs keep the startup timeline even when the technician declines collection. Timings only.
    public void LogStartupTimeline()
    {
        foreach(var stage in Startup?.Stages??[])Log("Startup timeline",stage.Name+" · "+stage.State+(stage.UserWait?" · user wait":""),stage.Seconds);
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
                media.Verify();var folder = SafePaths.Child(root, "Logs"); Directory.CreateDirectory(folder);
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
        if(batchEditing)return;
        foreach(var name in new[]{nameof(IncludeReviewedCaption),nameof(CoverageSummary),nameof(ReviewedImageCount),nameof(ReviewSelectionSummary),nameof(CanIncludeReviewed),nameof(CanReviewSave),nameof(ReviewCoverage),nameof(RetentionPlanDetails)})Changed(name);
        foreach (var name in new[] { nameof(SaveBlocker), nameof(Capability), nameof(Unresolved), nameof(SpecsReviewed), nameof(UnresolvedAcknowledged), nameof(PrivacyApproved), nameof(FinalApproved), nameof(Idle), nameof(ProgressSummary),nameof(ContentsSummary),nameof(CanAssist),nameof(CanCapture),nameof(CanPreview),nameof(CanRedact),nameof(CaptureCapabilities),nameof(SpecificationOnlyAcknowledged),nameof(PreviewExplanation) }) Changed(name);
        RefreshQuick();
        CommandManager.InvalidateRequerySuggested();
    }
    public void Tick() {Changed(nameof(Elapsed));if(Busy)Changed(nameof(QuickProgress));}
    private DateTimeOffset? loadedAt,packageAt;
    public StartupTimeline? Startup {get;set;}
    public void RecordStartup(double seconds,double verification=0,string display="Unknown",DateTimeOffset? packageStart=null) {
        loadedAt=DateTimeOffset.UtcNow; packageAt=packageStart;
        startupSeconds=seconds;verifySeconds=verification;screen=display; Log("Startup", "WPF window shown; UAC excluded", seconds);}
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
                if(command=="start")Collect.Execute(null);else _=RunAsync(token=>CollectAsync(token));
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
