using System.Diagnostics;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text.Json;
using Microsoft.Win32.SafeHandles;

namespace LaptopSpecs.Core.Evidence;

public sealed record HybridCaptureResult(EvidenceRecord[] Images, NativeArtifact[] Artifacts, CaptureOutcome Outcome, JsonElement NativeObservations = default)
{
    public StageResult[] Timings {get;init;}=[];
}

public sealed class HybridEvidenceRunner(string deploymentRoot)
{
    public static int TimeoutSeconds(string category,bool assisted) => category=="Windows Version"?35:assisted?240:
        category is "CPU" or "Memory" or "GPU" or "Storage" or "System Information" or "Windows Activation"?56:100;
    // Alpha 4.8 worker pre-start (P5). At most one standby worker exists. It starts PowerShell, loads its libraries and the
    // hash-verified capture helper, connects to its own current-user pipe (peer process verified) and then waits for a
    // request. It launches, navigates or captures nothing until CaptureAsync sends that request, and requests are only
    // sent after the previous capture has finished, so Windows interfaces are still controlled one worker at a time.
    public static bool PrestartEnabled {get;set;}=true;
    public const int StandbySeconds=150;
    public sealed class StandbyWorker:IAsyncDisposable
    {
        internal StandbyWorker(Process process,NamedPipeServerStream pipe,string nonce,string workspace,Task output,Task errors,StageResult[] timings)
        {Process=process;Pipe=pipe;Nonce=nonce;Workspace=workspace;Output=output;Errors=errors;Timings=timings;Ready=Stopwatch.StartNew();}
        internal Process Process {get;}
        internal NamedPipeServerStream Pipe {get;}
        internal string Nonce {get;}
        internal Task Output {get;}
        internal Task Errors {get;}
        internal StageResult[] Timings {get;}
        internal Stopwatch Ready {get;}
        internal bool Claimed {get;set;}
        public string Workspace {get;}
        // Unclaimed standby workers are stopped; a claimed worker belongs to its capture attempt.
        public async ValueTask DisposeAsync()
        {
            if(Claimed)return;
            try{if(!Process.HasExited){Process.Kill(true);await Process.WaitForExitAsync(CancellationToken.None).ConfigureAwait(false);}}catch(InvalidOperationException){}
            Pipe.Dispose();
            try{await Task.WhenAll(Output,Errors).ConfigureAwait(false);}catch(Exception e)when(e is IOException or ObjectDisposedException){}
            Process.Dispose();
        }
    }

    private (Process Process,NamedPipeServerStream Pipe,string Nonce,Task Output,Task Errors) Launch(string workspace,int standbySeconds)
    {
        if(!File.Exists(Path.Combine(deploymentRoot,"scripts","Collectors","Invoke-EvidenceWorker.ps1")))
            throw new FileNotFoundException("PowerShell evidence bridge is missing from the application runtime. Preserve Working; verify or replace the application package before retrying.");
        var nonce = Guid.NewGuid().ToString("N");
        var name = "LaptopSpecsHybrid-" + Guid.NewGuid().ToString("N");
        var pipe = new NamedPipeServerStream(name, PipeDirection.InOut, 1, PipeTransmissionMode.Byte, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
        var start = new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, "WindowsPowerShell", "v1.0", "powershell.exe"))
            { UseShellExecute=false, CreateNoWindow=true, RedirectStandardOutput=true, RedirectStandardError=true, WorkingDirectory=Path.GetFullPath(workspace) };
        foreach(var arg in new[] {"-NoLogo","-NoProfile","-NonInteractive","-STA","-ExecutionPolicy","Bypass","-File",Path.Combine(deploymentRoot,"scripts","Collectors","Invoke-EvidenceWorker.ps1"),"-PipeName",name,"-Nonce",nonce,"-StandbySeconds",standbySeconds.ToString(System.Globalization.CultureInfo.InvariantCulture)}) start.ArgumentList.Add(arg);
        Process process;
        try{process = Process.Start(start) ?? throw new IOException("Evidence worker could not start");}
        catch{pipe.Dispose();throw;}
        return (process,pipe,nonce,Drain(process.StandardOutput),Drain(process.StandardError));
    }

    private static async Task ConnectAsync(Process process,NamedPipeServerStream pipe,CancellationToken token)
    {
        var connected=pipe.WaitForConnectionAsync(token);
        var exited=process.WaitForExitAsync(token);
        if(await Task.WhenAny(connected,exited).ConfigureAwait(false)==exited && !connected.IsCompletedSuccessfully)
        {
            // The exit wait can itself be cancelled while the child is alive.
            // Propagate cancellation before reading ExitCode or mislabelling it as a worker crash.
            await exited.ConfigureAwait(false);
            if(!pipe.IsConnected)throw new IOException("PowerShell evidence worker exited before connecting (exit "+process.ExitCode+"). Verify the bridge scripts, PowerShell 5.1 access and isolated worker directory; inspect private diagnostics.");
        }
        await connected.ConfigureAwait(false);
        if(!GetNamedPipeClientProcessId(pipe.SafePipeHandle,out var peer) || peer != process.Id) throw new InvalidDataException("Evidence pipe peer identity mismatch");
    }

    // Starts a standby worker for a later capture in the given new attempt folder. Returns null when pre-start is
    // disabled or the worker could not be prepared; the capture then starts its own worker exactly as before.
    public async Task<StandbyWorker?> PrepareAsync(string workspace,CancellationToken cancellation)
    {
        if(!PrestartEnabled)return null;
        var clock=Stopwatch.StartNew();
        (Process Process,NamedPipeServerStream Pipe,string Nonce,Task Output,Task Errors) w;
        try{new LaptopSpecs.Core.Infrastructure.VolumeAnchor(workspace).Verify();w=Launch(workspace,StandbySeconds);}
        catch(Exception e)when(e is IOException or System.ComponentModel.Win32Exception or InvalidOperationException){return null;}
        using var deadline=CancellationTokenSource.CreateLinkedTokenSource(cancellation);
        deadline.CancelAfter(TimeSpan.FromSeconds(30));
        var standby=new StandbyWorker(w.Process,w.Pipe,w.Nonce,Path.GetFullPath(workspace),w.Output,w.Errors,[]);
        try
        {
            await ConnectAsync(w.Process,w.Pipe,deadline.Token).ConfigureAwait(false);
            return new StandbyWorker(w.Process,w.Pipe,w.Nonce,Path.GetFullPath(workspace),w.Output,w.Errors,[new("Standby worker start to verified connection (overlapped with previous capture)",clock.Elapsed.TotalSeconds)]);
        }
        catch(Exception e)when(e is OperationCanceledException or IOException or InvalidDataException or InvalidOperationException)
        {
            await standby.DisposeAsync().ConfigureAwait(false);
            if(cancellation.IsCancellationRequested)throw;
            return null;
        }
    }

    public async Task<HybridCaptureResult> CaptureAsync(CaptureTarget target, string inspectionId, string workspace,
        CancellationToken cancellation, bool technicianConfirmed = false, int? assistedIndex = null,bool preflightOnly=false,StandbyWorker? standby=null)
    {
        if(target.Category == "GPU" && technicianConfirmed && (assistedIndex is null || assistedIndex < 0))
            throw new InvalidOperationException("Explicit GPU index confirmation is required");
        var interval=Stopwatch.StartNew();
        var timings=new List<StageResult>();
        void Mark(string stage){timings.Add(new(stage,interval.Elapsed.TotalSeconds));interval.Restart();}
        var anchor=new LaptopSpecs.Core.Infrastructure.VolumeAnchor(workspace);anchor.Verify();
        // A standby worker is used only for its own folder, while still alive and connected, and only once.
        bool usable=standby is not null && !standby.Claimed && standby.Workspace==Path.GetFullPath(workspace) &&
            standby.Ready.Elapsed.TotalSeconds<StandbySeconds-15 && !standby.Process.HasExited && standby.Pipe.IsConnected;
        Process process;NamedPipeServerStream pipe;string nonce;Task output,errors;
        if(usable){
            standby!.Claimed=true;
            process=standby.Process;pipe=standby.Pipe;nonce=standby.Nonce;output=standby.Output;errors=standby.Errors;
            timings.AddRange(standby.Timings);
            Mark("Output volume check and standby worker hand-off");
        }else{
            if(!File.Exists(Path.Combine(deploymentRoot,"scripts","Collectors","Invoke-EvidenceWorker.ps1")))
                throw new FileNotFoundException("PowerShell evidence bridge is missing from the application runtime. Preserve Working; verify or replace the application package before retrying.");
            Mark("Output volume check and pipe creation");
            (process,pipe,nonce,output,errors)=Launch(workspace,10);
        }
        using var ownedPipe=pipe;
        using var ownedProcess=process;
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellation);
        deadline.CancelAfter(TimeSpan.FromSeconds(TimeoutSeconds(target.Category,technicianConfirmed)));
        var clock = Stopwatch.StartNew();
        try
        {
            if(!usable){
                await ConnectAsync(process,pipe,deadline.Token).ConfigureAwait(false);
                Mark("PowerShell start to verified connection");
            }
            var request = JsonSerializer.SerializeToUtf8Bytes(new { SchemaVersion=1, Nonce=nonce, Target=target, InspectionId=inspectionId, Workspace=workspace, OutputVolumeIdentity=anchor.Identity, Mode=technicianConfirmed?"Manual":"Automatic", TechnicianConfirmed=technicianConfirmed, AssistedIndex=assistedIndex,PreflightOnly=preflightOnly });
            await WriteFrame(pipe,request,deadline.Token).ConfigureAwait(false);
            var payload = await ReadFrame(pipe,deadline.Token).ConfigureAwait(false);
            Mark("Worker request through response including capture");
            await process.WaitForExitAsync(deadline.Token).ConfigureAwait(false);
            await Task.WhenAll(output,errors).ConfigureAwait(false);
            if(process.ExitCode != 0) throw new IOException("Evidence worker exited unsuccessfully");
            anchor.Verify();
            Mark("Worker shutdown and media check");
            var result=Parse(payload,target,nonce,technicianConfirmed,assistedIndex,preflightOnly);
            Mark("Response validation including PNGs");
            if(Preparation(payload) is double prepared)
                timings.Add(new(usable?"Worker preparation before request (overlapped)":"Worker preparation before request",prepared));
            return result with {Timings=timings.ToArray()};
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
        HybridCaptureResult Failed(string reason,string state) => new([],[],new(target.Id,target.Category,target.Label,state,reason,clock.Elapsed.TotalSeconds)){Timings=timings.ToArray()};
    }
    private static double? Preparation(byte[] payload)
    {
        try{
            using var document=JsonDocument.Parse(payload);
            return document.RootElement.TryGetProperty("PreparationSeconds",out var value) && value.ValueKind==JsonValueKind.Number && value.GetDouble() is >=0 and <600?value.GetDouble():null;
        }catch(JsonException){return null;}
    }

    // Settings must show exactly one connected display, the number the worker reports, and the
    // natively expected adapter and desktop size when Windows supplied them.
    /// <summary>Alpha 5.1: proof for alternative evidence from the Display adapter properties sheet. GPU requires the sheet's
    /// own Adapter Type/String to match the planned adapter; Display is accepted only when one display is active, because
    /// the sheet then cannot describe another screen.</summary>
    public const string LicensingDialogSource="Windows licensing dialog (slmgr /xpr)";
    public static void VerifyAlternative(JsonElement proof,CaptureTarget target)
    {
        var source=proof.GetProperty("AlternativeSource").GetString();
        if(!proof.TryGetProperty("DeviceId",out var device) || device.GetString()!=target.Id) throw new InvalidDataException("Alternative evidence belongs to another target");
        if(string.IsNullOrWhiteSpace(proof.TryGetProperty("Explanation",out var why)?why.GetString():null)) throw new InvalidDataException("Alternative evidence explanation missing");
        // Alpha 5.2: Windows Activation Status. The read-only slmgr /xpr message box, accepted only with one known status
        // sentence, painted in the pixels, and free of key or identifier text.
        if(target.Category=="Windows Activation")
        {
            if(source!=LicensingDialogSource) throw new InvalidDataException("Unrecognized alternative evidence source");
            var dialog=proof.GetProperty("AlternativeProof");
            var message=dialog.TryGetProperty("Message",out var m)?m.GetString()??"":"";
            var status=dialog.TryGetProperty("DialogStatus",out var s)?s.GetString():null;
            if(LaptopSpecs.Core.Reporting.LicensingDialog.Classify(message) is not { } known || known.Status!=status)
                throw new InvalidDataException("Licensing dialog does not show a recognized activation status");
            if(LaptopSpecs.Core.Reporting.LicensingDialog.IsPrivate(message)) throw new InvalidDataException("Licensing dialog text contains key or identifier text");
            if(!dialog.TryGetProperty("RenderedStatus",out var painted) || !painted.TryGetProperty("Rendered",out var ok) || ok.ValueKind!=JsonValueKind.True)
                throw new InvalidDataException("Licensing dialog status was not verified as rendered in the captured pixels");
            return;
        }
        if(source!="Display adapter properties") throw new InvalidDataException("Unrecognized alternative evidence source");
        var sheet=proof.GetProperty("AlternativeProof");
        var tab=sheet.GetProperty("Tab").GetString();
        if(target.Category=="GPU")
        {
            if(tab!="Adapter" || !sheet.GetProperty("AdapterMatched").GetBoolean() ||
               InspectionEvidencePlan.Normalize(sheet.GetProperty("ExpectedAdapter").GetString()??"")!=InspectionEvidencePlan.Normalize(target.Label))
                throw new InvalidDataException("Alternative GPU evidence does not show the planned adapter");
            var facts=sheet.GetProperty("Facts");
            var shown=new[]{facts.GetProperty("AdapterType").GetString(),facts.GetProperty("AdapterString").GetString()}.Select(s=>InspectionEvidencePlan.Normalize(s??""));
            if(!shown.Contains(InspectionEvidencePlan.Normalize(target.Label))) throw new InvalidDataException("Alternative GPU evidence facts do not name the planned adapter");
        }
        else if(target.Category=="Display")
        {
            if(tab!="Monitor" || !target.Context.TryGetValue("DisplaySelection",out var selection) || Convert.ToString(selection)!="Single")
                throw new InvalidDataException("Alternative display evidence requires exactly one active display");
        }
        else throw new InvalidDataException("No alternative evidence is defined for "+target.Category);
    }
    public static void VerifyDisplayIdentity(JsonElement proof,CaptureTarget target)
    {
        var text=proof.TryGetProperty("DisplayProof",out var shown)?shown.GetString()??"":"";
        var connected=System.Text.RegularExpressions.Regex.Matches(text,@"(?i)(?:^|\|)Display (\d+):\s*Connected to ([^|]+)");
        var numbers=System.Text.RegularExpressions.Regex.Matches(text,@"(?i)(?:^|\|)Display (\d+):").Select(m=>m.Groups[1].Value).Distinct().ToArray();
        int number=proof.TryGetProperty("DisplayNumber",out var n) && n.ValueKind==JsonValueKind.Number?n.GetInt32():0;
        if(number<=0 || connected.Count>1 || numbers.Length!=1 || numbers[0]!=number.ToString())
            throw new InvalidDataException("Advanced Display does not show exactly one verified display");
        string Expected(string key)=>target.Context.TryGetValue(key,out var value)?Convert.ToString(value)??"":"";
        var adapter=Expected("ExpectedAdapter");
        if(adapter.Length>0 && connected.Count==1 && InspectionEvidencePlan.Normalize(connected[0].Groups[2].Value)!=InspectionEvidencePlan.Normalize(adapter))
            throw new InvalidDataException("Advanced Display adapter does not match the native display identity");
        if(Expected("ExpectedWidth") is {Length:>0} width && Expected("ExpectedHeight") is {Length:>0} height &&
            !System.Text.RegularExpressions.Regex.IsMatch(text,@"(?:^|\|)"+width+@"\s*[x×]\s*"+height+@"\b"))
            throw new InvalidDataException("Advanced Display desktop mode does not match the native display identity");
        if(Expected("DisplaySelection")=="Label" && !text.Split('|').Contains($"Display {number}: {Expected("ExpectedLabel")}"))
            throw new InvalidDataException("Advanced Display selector does not show the requested display label");
    }

    public static HybridCaptureResult Parse(byte[] payload,CaptureTarget target,string nonce,bool assisted,int? assistedIndex=null,bool preflightOnly=false)
    {
        using var document=JsonDocument.Parse(payload); var root=document.RootElement;
        if(root.GetProperty("SchemaVersion").GetInt32()!=1 || root.GetProperty("Nonce").GetString()!=nonce || root.GetProperty("TargetId").GetString()!=target.Id || root.GetProperty("Category").GetString()!=target.Category) throw new InvalidDataException("Capture response request/device mismatch");
        var images=new List<EvidenceRecord>(); var artifacts=new List<NativeArtifact>();
        var reason=root.GetProperty("Error").GetString() ?? "";
        string? alternativeNote=null;
        foreach(var item in root.GetProperty("Pages").EnumerateArray())
        {
            if(reason.Length != 0) break; // Never accept partial/failed page verification as success.
            var proof=item.GetProperty("Provenance");
            var expectedCategory=target.Category switch{"System Information"=>"SystemInformation","Windows Activation"=>"Activation","Remote Management"=>"RemoteManagement",_=>target.Category};
            if(proof.GetProperty("Category").GetString()!=expectedCategory) throw new InvalidDataException("Capture category provenance mismatch");
            var method=proof.GetProperty("CaptureMethod").GetString()??"";
            if(method.Contains("projection",StringComparison.OrdinalIgnoreCase) || !(method.StartsWith("PrintWindow",StringComparison.OrdinalIgnoreCase) || method.StartsWith("Verified target-region CopyFromScreen",StringComparison.OrdinalIgnoreCase))) throw new InvalidDataException("Synthetic or unrecognized image source rejected");
            // Alpha 5.2: alternative evidence carries its own proof (checked below); Settings-page proofs apply to the primary page.
            bool alternative=proof.TryGetProperty("EvidenceRole",out var role) && role.GetString()==EvidenceCoverage.AlternativeRole;
            if(target.Category=="Windows Activation" && !alternative &&
               (!proof.TryGetProperty("PrivacyCrop",out var crop) || crop.ValueKind!=JsonValueKind.Object ||
                !proof.TryGetProperty("ActivationState",out var state) || state.GetString() is not ("Active" or "Not active" or "Unknown") ||
                !crop.TryGetProperty("ActivationState",out var cropState) || cropState.GetString()!=state.GetString()))
                throw new InvalidDataException("Activation privacy crop or status proof missing");
            // Alpha 5.1: UI Automation text alone is not proof the status is visible (Intel NUC, Windows 10: blank page body).
            if(target.Category=="Windows Activation" && !alternative &&
               (!proof.TryGetProperty("RenderedStatus",out var rendered) || rendered.ValueKind!=JsonValueKind.Object ||
                !rendered.TryGetProperty("Rendered",out var painted) || painted.ValueKind!=JsonValueKind.True))
                throw new InvalidDataException("Activation status was not verified as rendered in the captured pixels");
            if(target.Category=="Remote Management" && (proof.GetProperty("Command").GetString()!="dsregcmd /status" || !proof.GetProperty("ConsoleVerified").GetBoolean() || proof.GetProperty("ExitCode").GetInt32()!=0 || !proof.TryGetProperty("Privilege",out _))) throw new InvalidDataException("Actual console command/context verification failed");
            if(target.Category=="Battery" && (!proof.GetProperty("NativeContentVerified").GetBoolean() || proof.GetProperty("NativeReportSHA256").GetString()?.Length!=64)) throw new InvalidDataException("Native battery source verification failed");
            if(!proof.TryGetProperty("PageVerified",out var verified) || !verified.GetBoolean())
            {
                if(!assisted || !proof.TryGetProperty("TechnicianPageConfirmedBeforeCapture",out var confirmed) || !confirmed.GetBoolean()) throw new InvalidDataException("Page verification or technician confirmation missing");
            }
            if(!proof.TryGetProperty("ProcessId",out var processId) || processId.GetInt32()<=0 || !proof.TryGetProperty("ProcessCreated",out var created) || created.GetInt64()<=0 || !proof.TryGetProperty("Handle",out var handle) || handle.GetInt64()==0) throw new InvalidDataException("Capture window identity missing");
            // Alpha 5.1: alternative evidence (Display adapter properties) has its own proof and never claims the primary page.
            if(alternative) VerifyAlternative(proof,target);
            else if(target.Category=="Display" && target.Context.TryGetValue("DisplaySelection",out var selection) && Convert.ToString(selection) is "Single" or "Label")
                VerifyDisplayIdentity(proof,target);
            else if(target.Category=="Display" && target.Context.TryGetValue("DisplayNumber",out var requested))
            {
                int number=Convert.ToInt32(requested);
                var matches=System.Text.RegularExpressions.Regex.Matches(proof.GetProperty("DisplayProof").GetString()??"",
                    @"(?i)(?:^|\|)Display (\d+):\s*Connected to\b");
                if(number<=0 || proof.GetProperty("DisplayNumber").GetInt32()!=number || matches.Count==0 ||
                    matches.Any(m=>m.Groups[1].Value!=number.ToString()))
                    throw new InvalidDataException("Selected Advanced Display does not match the requested screen");
            }
            if(!alternative && target.Category is "GPU" or "Storage")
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
            var decode=Stopwatch.StartNew();
            var bytes=Convert.FromBase64String(item.GetProperty("Png").GetString()!);var facts=PngVerifier.Verify(bytes);
            images.Add(new(Guid.NewGuid().ToString("N"),target.Category,"GenuineWindowsUtility",true,proof.GetProperty("CaptureMethod").GetString()!,DateTimeOffset.UtcNow,bytes,facts.Hash,proof.GetRawText(),[new("Base64 and PNG decode plus SHA-256",decode.Elapsed.TotalSeconds)],DeviceId:target.Id,VerificationMode:assisted?"Technician-assisted":"Automatic",DeviceLabel:target.Label,
                EvidenceRole:alternative?EvidenceCoverage.AlternativeRole:"Primary",Explanation:alternative?proof.GetProperty("Explanation").GetString():null));
            if(alternative) alternativeNote="Alternative evidence: "+proof.GetProperty("Explanation").GetString();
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
        return new(images.ToArray(),artifacts.ToArray(),new(target.Id,target.Category,target.Label,preflight?"PreflightVerified":images.Count>0?"Captured":"Failed",reason.Length>0?reason:preflight?"Read-only output identity preflight passed":images.Count==0?"No genuine PNG returned":alternativeNote??"Awaiting privacy review",root.GetProperty("Seconds").GetDouble()),root.TryGetProperty("NativeObservations",out var observations)?observations.Clone():default);
    }
    private static async Task Drain(StreamReader reader){var buffer=new char[4096];while(await reader.ReadAsync(buffer).ConfigureAwait(false)!=0){} }
    private static async Task WriteFrame(Stream pipe,byte[] bytes,CancellationToken token){await pipe.WriteAsync(BitConverter.GetBytes(bytes.Length),token).ConfigureAwait(false);await pipe.WriteAsync(bytes,token).ConfigureAwait(false);await pipe.FlushAsync(token).ConfigureAwait(false);}
    private static async Task<byte[]> ReadFrame(Stream pipe,CancellationToken token){var header=new byte[4];await pipe.ReadExactlyAsync(header,token).ConfigureAwait(false);var count=BitConverter.ToInt32(header);if(count<=0 || count>96*1024*1024)throw new InvalidDataException("Invalid evidence frame size");var bytes=new byte[count];await pipe.ReadExactlyAsync(bytes,token).ConfigureAwait(false);return bytes;}
    [DllImport("kernel32.dll",SetLastError=true)]private static extern bool GetNamedPipeClientProcessId(SafePipeHandle pipe,out uint pid);
}
