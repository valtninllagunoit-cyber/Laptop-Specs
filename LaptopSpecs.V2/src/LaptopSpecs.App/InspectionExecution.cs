using System.Diagnostics;
using LaptopSpecs.Core.Diagnostics;
using LaptopSpecs.Core.Evidence;

namespace LaptopSpecs.App;

/// <summary>Execution seam for workflow tests; production always uses the verified existing workers.</summary>
public interface IInspectionExecution
{
    Task<CollectorResult> CollectAsync(string name,string workspace,CancellationToken token);
    // Alpha 5.3: librariesLoaded runs once when the collector host has read its scripts. Fixtures need not call it:
    // the discovery write gate also opens when the collector ends.
    Task<CollectorResult> CollectAsync(string name,string workspace,CancellationToken token,Action? librariesLoaded)=>CollectAsync(name,workspace,token);
    Task<HybridCaptureResult> CaptureAsync(CaptureTarget target,string inspection,string workspace,CancellationToken token,bool assisted,int? index);
    // Alpha 4.8 worker pre-start. Fixtures keep the default: no standby, so every capture starts its own worker.
    Task<HybridEvidenceRunner.StandbyWorker?> PrepareAsync(CaptureTarget next,string workspace,CancellationToken token)=>Task.FromResult<HybridEvidenceRunner.StandbyWorker?>(null);
    Task<HybridCaptureResult> CaptureAsync(CaptureTarget target,string inspection,string workspace,CancellationToken token,bool assisted,int? index,HybridEvidenceRunner.StandbyWorker? standby)
        =>CaptureAsync(target,inspection,workspace,token,assisted,index);
}
public sealed class InspectionExecution(string root):IInspectionExecution
{
    public string RuntimeRoot=>Path.GetFullPath(root);
    public Task<CollectorResult> CollectAsync(string name,string workspace,CancellationToken token)=>CollectAsync(name,workspace,token,null);
    public async Task<CollectorResult> CollectAsync(string name,string workspace,CancellationToken token,Action? librariesLoaded)
    {
        var result=await new CollectorRunner(root,workspace).RunAsync(name,TimeSpan.FromSeconds(40),token,librariesLoaded);
        // Native CCD identity tells the Display worker which Settings display to expect (Alpha 4.6).
        return name=="Graphics" && result.Status!="Unavailable"
            ?await NativeDisplayInventory.SupplementAsync(result,()=>NativeDisplayInventory.ReadAsync(TimeSpan.FromSeconds(3),token)):result;
    }
    public Task<HybridCaptureResult> CaptureAsync(CaptureTarget target,string inspection,string workspace,CancellationToken token,bool assisted,int? index)
        =>CaptureAsync(target,inspection,workspace,token,assisted,index,null);
    public Task<HybridEvidenceRunner.StandbyWorker?> PrepareAsync(CaptureTarget next,string workspace,CancellationToken token)=>
        next.Category=="Windows Version"?Task.FromResult<HybridEvidenceRunner.StandbyWorker?>(null):new HybridEvidenceRunner(root).PrepareAsync(workspace,token);
    public async Task<HybridCaptureResult> CaptureAsync(CaptureTarget target,string inspection,string workspace,CancellationToken token,bool assisted,int? index,HybridEvidenceRunner.StandbyWorker? standby)
    {
        if(target.Category!="Windows Version")return await new HybridEvidenceRunner(root).CaptureAsync(target,inspection,workspace,token,assisted,index,standby:standby);
        var clock=Stopwatch.StartNew();var image=await CaptureBroker.CaptureAsync(Environment.ProcessPath!,token);
        return new([image with{DeviceId=target.Id,DeviceLabel=target.Label}],[],new(target.Id,target.Category,target.Label,"Captured","Awaiting privacy review",clock.Elapsed.TotalSeconds));
    }
}
