using System.Diagnostics;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text.Json;
using Microsoft.Win32.SafeHandles;

namespace LaptopSpecs.Core.Evidence;

public sealed record HybridCaptureResult(EvidenceRecord[] Images, NativeArtifact[] Artifacts, CaptureOutcome Outcome, JsonElement NativeObservations = default);

public sealed class HybridEvidenceRunner(string deploymentRoot)
{
    public async Task<HybridCaptureResult> CaptureAsync(CaptureTarget target, string inspectionId, string workspace,
        CancellationToken cancellation, bool technicianConfirmed = false, int? assistedIndex = null,bool preflightOnly=false)
    {
        if(target.Category == "GPU" && technicianConfirmed && (assistedIndex is null || assistedIndex < 0))
            throw new InvalidOperationException("Explicit GPU index confirmation is required");
        if(!File.Exists(Path.Combine(deploymentRoot,"scripts","Collectors","Invoke-EvidenceWorker.ps1")))
            throw new FileNotFoundException("PowerShell evidence bridge is missing from the application runtime. Preserve Working; verify or replace the application package before retrying.");
        var nonce = Guid.NewGuid().ToString("N");
        var anchor=new LaptopSpecs.Core.Infrastructure.VolumeAnchor(workspace);anchor.Verify();
        var name = "LaptopSpecsHybrid-" + Guid.NewGuid().ToString("N");
        using var pipe = new NamedPipeServerStream(name, PipeDirection.InOut, 1, PipeTransmissionMode.Byte, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
        var start = new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, "WindowsPowerShell", "v1.0", "powershell.exe"))
            { UseShellExecute=false, CreateNoWindow=true, RedirectStandardOutput=true, RedirectStandardError=true, WorkingDirectory=Path.GetFullPath(workspace) };
        foreach(var arg in new[] {"-NoLogo","-NoProfile","-NonInteractive","-STA","-ExecutionPolicy","Bypass","-File",Path.Combine(deploymentRoot,"scripts","Collectors","Invoke-EvidenceWorker.ps1"),"-PipeName",name,"-Nonce",nonce}) start.ArgumentList.Add(arg);
        using var process = Process.Start(start) ?? throw new IOException("Evidence worker could not start");
        var output = Drain(process.StandardOutput); var errors = Drain(process.StandardError);
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellation);
        deadline.CancelAfter(technicianConfirmed ? TimeSpan.FromMinutes(4) : TimeSpan.FromSeconds(100));
        var clock = Stopwatch.StartNew();
        try
        {
            var connected=pipe.WaitForConnectionAsync(deadline.Token);
            var exited=process.WaitForExitAsync(deadline.Token);
            if(await Task.WhenAny(connected,exited).ConfigureAwait(false)==exited && !connected.IsCompletedSuccessfully)
            {
                // The exit wait can itself be cancelled while the child is alive.
                // Propagate cancellation before reading ExitCode or mislabelling it as a worker crash.
                await exited.ConfigureAwait(false);
                if(!pipe.IsConnected)throw new IOException("PowerShell evidence worker exited before connecting (exit "+process.ExitCode+"). Verify the bridge scripts, PowerShell 5.1 access and isolated worker directory; inspect private diagnostics.");
            }
            await connected.ConfigureAwait(false);
            if(!GetNamedPipeClientProcessId(pipe.SafePipeHandle,out var peer) || peer != process.Id) throw new InvalidDataException("Evidence pipe peer identity mismatch");
            var request = JsonSerializer.SerializeToUtf8Bytes(new { SchemaVersion=1, Nonce=nonce, Target=target, InspectionId=inspectionId, Workspace=workspace, OutputVolumeIdentity=anchor.Identity, Mode=technicianConfirmed?"Manual":"Automatic", TechnicianConfirmed=technicianConfirmed, AssistedIndex=assistedIndex,PreflightOnly=preflightOnly });
            await WriteFrame(pipe,request,deadline.Token).ConfigureAwait(false);
            var payload = await ReadFrame(pipe,deadline.Token).ConfigureAwait(false);
            await process.WaitForExitAsync(deadline.Token).ConfigureAwait(false);
            await Task.WhenAll(output,errors).ConfigureAwait(false);
            if(process.ExitCode != 0) throw new IOException("Evidence worker exited unsuccessfully");
            anchor.Verify();
            return Parse(payload,target,nonce,technicianConfirmed,assistedIndex,preflightOnly);
        }
        catch(OperationCanceledException) when(!cancellation.IsCancellationRequested)
        { return Failed("Evidence worker exceeded its bounded deadline", "Timeout"); }
        catch(Exception error) when(error is IOException or InvalidDataException or JsonException or InvalidOperationException)
        { return Failed(error.Message,"Failed"); }
        finally
        {
            if(!process.HasExited) { process.Kill(true); await process.WaitForExitAsync(CancellationToken.None).ConfigureAwait(false); }
            await Task.WhenAll(output,errors).ConfigureAwait(false);
        }
        HybridCaptureResult Failed(string reason,string state) => new([],[],new(target.Id,target.Category,target.Label,state,reason,clock.Elapsed.TotalSeconds));
    }

    public static HybridCaptureResult Parse(byte[] payload,CaptureTarget target,string nonce,bool assisted,int? assistedIndex=null,bool preflightOnly=false)
    {
        using var document=JsonDocument.Parse(payload); var root=document.RootElement;
        if(root.GetProperty("SchemaVersion").GetInt32()!=1 || root.GetProperty("Nonce").GetString()!=nonce || root.GetProperty("TargetId").GetString()!=target.Id || root.GetProperty("Category").GetString()!=target.Category) throw new InvalidDataException("Capture response request/device mismatch");
        var images=new List<EvidenceRecord>(); var artifacts=new List<NativeArtifact>();
        var reason=root.GetProperty("Error").GetString() ?? "";
        foreach(var item in root.GetProperty("Pages").EnumerateArray())
        {
            if(reason.Length != 0) break; // Never accept partial/failed page verification as success.
            var proof=item.GetProperty("Provenance");
            var expectedCategory=target.Category switch{"System Information"=>"SystemInformation","Windows Activation"=>"Activation","Remote Management"=>"RemoteManagement",_=>target.Category};
            if(proof.GetProperty("Category").GetString()!=expectedCategory) throw new InvalidDataException("Capture category provenance mismatch");
            var method=proof.GetProperty("CaptureMethod").GetString()??"";
            if(method.Contains("projection",StringComparison.OrdinalIgnoreCase) || !(method.StartsWith("PrintWindow",StringComparison.OrdinalIgnoreCase) || method.StartsWith("Verified target-region CopyFromScreen",StringComparison.OrdinalIgnoreCase))) throw new InvalidDataException("Synthetic or unrecognized image source rejected");
            if(target.Category=="Remote Management" && (proof.GetProperty("Command").GetString()!="dsregcmd /status" || !proof.GetProperty("ConsoleVerified").GetBoolean() || proof.GetProperty("ExitCode").GetInt32()!=0 || !proof.TryGetProperty("Privilege",out _))) throw new InvalidDataException("Actual console command/context verification failed");
            if(target.Category=="Battery" && (!proof.GetProperty("NativeContentVerified").GetBoolean() || proof.GetProperty("NativeReportSHA256").GetString()?.Length!=64)) throw new InvalidDataException("Native battery source verification failed");
            if(!proof.TryGetProperty("PageVerified",out var verified) || !verified.GetBoolean())
            {
                if(!assisted || !proof.TryGetProperty("TechnicianPageConfirmedBeforeCapture",out var confirmed) || !confirmed.GetBoolean()) throw new InvalidDataException("Page verification or technician confirmation missing");
            }
            if(!proof.TryGetProperty("ProcessId",out var processId) || processId.GetInt32()<=0 || !proof.TryGetProperty("ProcessCreated",out var created) || created.GetInt64()<=0 || !proof.TryGetProperty("Handle",out var handle) || handle.GetInt64()==0) throw new InvalidDataException("Capture window identity missing");
            if(target.Category is "GPU" or "Storage")
            {
                if(!proof.TryGetProperty("DeviceId",out var device) || device.GetString()!=target.Id) throw new InvalidDataException("Screenshot belongs to another device");
                var boundary=proof.GetProperty("PerformancePageProof");
                if(!boundary.GetProperty("StableAcrossCapture").GetBoolean()) throw new InvalidDataException("Device page was not stable across capture");
                foreach(var side in new[]{"Before","After"})
                {
                    var sample=boundary.GetProperty(side);
                    if(!sample.GetProperty("Ready").GetBoolean() || sample.GetProperty("DeviceId").GetString()!=target.Id || !sample.GetProperty("ExactModel").GetBoolean() || sample.GetProperty("ConflictingModel").GetBoolean()) throw new InvalidDataException("Device identity/model verification failed");
                    var model=target.Category=="GPU"?target.Label:Convert.ToString(target.Context["DiskModel"])??"";
                    if(InspectionEvidencePlan.Normalize(sample.GetProperty("ExpectedModel").GetString()??"")!=InspectionEvidencePlan.Normalize(model))throw new InvalidDataException("Device page proof expected a different hardware model");
                    var index=sample.GetProperty("Index").GetInt32();
                    if(target.Category=="Storage" && index!=Convert.ToInt32(target.Context["WindowsDiskNumber"]))throw new InvalidDataException("Storage page proof belongs to another disk index");
                    if(target.Category=="GPU" && index!=proof.GetProperty("GPUIndex").GetInt32())throw new InvalidDataException("GPU page proof index is inconsistent");
                    if(target.Category=="GPU" && assisted && (assistedIndex is null || index!=assistedIndex || !sample.GetProperty("TechnicianIndexAttestation").GetBoolean()))throw new InvalidDataException("Explicit GPU index attestation does not match the captured page");
                }
            }
            var bytes=Convert.FromBase64String(item.GetProperty("Png").GetString()!);var facts=PngVerifier.Verify(bytes);
            images.Add(new(Guid.NewGuid().ToString("N"),target.Category,"GenuineWindowsUtility",true,proof.GetProperty("CaptureMethod").GetString()!,DateTimeOffset.UtcNow,bytes,facts.Hash,proof.GetRawText(),[],DeviceId:target.Id,VerificationMode:assisted?"Technician-assisted":"Automatic",DeviceLabel:target.Label));
        }
        if(images.Count>0 && target.Category is "Remote Management" or "Battery")
        {
            var pages=root.GetProperty("Pages").EnumerateArray().Select(p=>p.GetProperty("Provenance")).ToArray();
            if(pages.Any(p=>p.GetProperty("PageCount").GetInt32()!=pages.Length) || !pages.Select(p=>p.GetProperty("Page").GetInt32()).Order().SequenceEqual(Enumerable.Range(1,pages.Length))) throw new InvalidDataException("Native evidence page set is incomplete or duplicated");
        }
        foreach(var artifact in root.GetProperty("Artifacts").EnumerateArray())
        {
            var file=artifact.GetProperty("Name").GetString()!;
            if(file!=Path.GetFileName(file) || file.IndexOfAny(Path.GetInvalidFileNameChars())>=0) throw new InvalidDataException("Unsafe native artifact name");
            var bytes=Convert.FromBase64String(artifact.GetProperty("Bytes").GetString()!);
            if(bytes.Length==0 || bytes.Length>32*1024*1024) throw new InvalidDataException("Invalid native artifact size");
            artifacts.Add(new(Guid.NewGuid().ToString("N"),target.Category,file,bytes,Convert.ToHexString(SHA256.HashData(bytes))));
        }
        if(target.Category=="Battery" && images.Count>0)
            foreach(var page in root.GetProperty("Pages").EnumerateArray())
                if(!artifacts.Any(a=>a.Name=="Battery Report.html" && a.SHA256==page.GetProperty("Provenance").GetProperty("NativeReportSHA256").GetString())) throw new InvalidDataException("Battery screenshot source hash does not match native HTML");
        var preflight=reason.Length==0 && root.TryGetProperty("PreflightVerified",out var preflightFlag) && preflightFlag.GetBoolean();
        if(preflight && !preflightOnly)throw new InvalidDataException("Unexpected read-only preflight response to a capture request");
        if(preflight && (images.Count>0 || artifacts.Count>0))throw new InvalidDataException("Read-only preflight must not produce evidence");
        return new(images.ToArray(),artifacts.ToArray(),new(target.Id,target.Category,target.Label,preflight?"PreflightVerified":images.Count>0?"Captured":"Failed",reason.Length>0?reason:preflight?"Read-only output identity preflight passed":images.Count==0?"No genuine PNG returned":"Awaiting privacy review",root.GetProperty("Seconds").GetDouble()),root.TryGetProperty("NativeObservations",out var observations)?observations.Clone():default);
    }
    private static async Task Drain(StreamReader reader){var buffer=new char[4096];while(await reader.ReadAsync(buffer).ConfigureAwait(false)!=0){} }
    private static async Task WriteFrame(Stream pipe,byte[] bytes,CancellationToken token){await pipe.WriteAsync(BitConverter.GetBytes(bytes.Length),token).ConfigureAwait(false);await pipe.WriteAsync(bytes,token).ConfigureAwait(false);await pipe.FlushAsync(token).ConfigureAwait(false);}
    private static async Task<byte[]> ReadFrame(Stream pipe,CancellationToken token){var header=new byte[4];await pipe.ReadExactlyAsync(header,token).ConfigureAwait(false);var count=BitConverter.ToInt32(header);if(count<=0 || count>96*1024*1024)throw new InvalidDataException("Invalid evidence frame size");var bytes=new byte[count];await pipe.ReadExactlyAsync(bytes,token).ConfigureAwait(false);return bytes;}
    [DllImport("kernel32.dll",SetLastError=true)]private static extern bool GetNamedPipeClientProcessId(SafePipeHandle pipe,out uint pid);
}
