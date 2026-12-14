using System.Diagnostics;
using LaptopSpecs.Core.Diagnostics;
using LaptopSpecs.Core.Evidence;

namespace LaptopSpecs.App;

/// <summary>Execution seam for workflow tests; production always uses the verified existing workers.</summary>
public interface IInspectionExecution
{
    Task<CollectorResult> CollectAsync(string name,string workspace,CancellationToken token);
    Task<HybridCaptureResult> CaptureAsync(CaptureTarget target,string inspection,string workspace,CancellationToken token,bool assisted,int? index);
}
public sealed class InspectionExecution(string root):IInspectionExecution
{
    public string RuntimeRoot=>Path.GetFullPath(root);
    public Task<CollectorResult> CollectAsync(string name,string workspace,CancellationToken token)=>new CollectorRunner(root,workspace).RunAsync(name,TimeSpan.FromSeconds(40),token);
    public async Task<HybridCaptureResult> CaptureAsync(CaptureTarget target,string inspection,string workspace,CancellationToken token,bool assisted,int? index)
    {
        if(target.Category!="Windows Version")return await new HybridEvidenceRunner(root).CaptureAsync(target,inspection,workspace,token,assisted,index);
        var clock=Stopwatch.StartNew();var image=await CaptureBroker.CaptureAsync(Environment.ProcessPath!,token);
        return new([image with{DeviceId=target.Id,DeviceLabel=target.Label}],[],new(target.Id,target.Category,target.Label,"Captured","Awaiting privacy review",clock.Elapsed.TotalSeconds));
    }
}
