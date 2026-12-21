using System.Collections.Concurrent;
using System.Text.Json;
using System.Text.RegularExpressions;
using LaptopSpecs.Core.Infrastructure;

namespace LaptopSpecs.Core.Diagnostics;

public sealed record DiagnosticEvent(string OperationId,string Category,string TargetId,string Mode,string Stage,string State,double Seconds,string Reason="")
{
    public DateTimeOffset? StartUtc {get;init;}
    public DateTimeOffset? FinishUtc {get;init;}
    public int? AttemptNumber {get;init;}
    public double? TimeoutSeconds {get;init;}
    public bool? UsedFallback {get;init;}
    public bool? CriticalPath {get;init;}
    public string? Provider {get;init;}
    public DiagnosticEvent Ended(DateTimeOffset start) => this with {StartUtc=start,FinishUtc=start.AddSeconds(Seconds)};
}
public static class CaptureJournal
{
    private static readonly ConcurrentDictionary<string,SemaphoreSlim> Gates=new(StringComparer.OrdinalIgnoreCase);
    public static string RedactSecrets(string value)
    {
        var text=Regex.Replace(value,@"(?i)\b(?:[a-z0-9]{5}[- ]){4}[a-z0-9]{5}\b|\b[a-z0-9]{25}\b","[redacted]");
        return Regex.Replace(text,@"(?i)\b(password|credential|secret|token|authorization|productkey|OA3xOriginalProductKey)\s*[:=]\s*[^\r\n]*","[redacted]");
    }
    public static string Sanitize(string reason)
    {
        reason=Regex.Replace(RedactSecrets(reason),@"[\w.+-]+@[\w.-]+\.[a-zA-Z]{2,}","[email]");
        reason=Regex.Replace(reason,@"(?i)[a-z]:\\Users\\[^\s;]+","[user-path]");
        reason=Regex.Replace(reason,@"(?i)\b[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\b","[identifier]");
        // Never accept raw multiline command output into the diagnostic channel.
        return reason.Replace('\r',' ').Replace('\n',' ')[..Math.Min(reason.Length,768)];
    }
    public static Task WriteAsync(string root,string inspectionId,DiagnosticEvent entry)=>WriteBatchAsync(root,inspectionId,[entry]);
    // Alpha 4.9: durable states are flushed exactly as before. The step timings attribute slow removable-media
    // appends (4.0 s per append on the 4.8 workplace USB, 0.01 s on other hosts) without another write.
    public sealed record WriteTiming(int Events,double OpenSeconds,double AppendSeconds,double DurableFlushSeconds,bool Durable)
    {
        public int SharingRetries {get;init;}
        // Alpha 5.3: folder creation is part of OpenSeconds and is also reported alone (7-9.7 s opens on the NUC USB).
        public double? FolderSeconds {get;init;}
        public string Describe()=>$"{Events} events; open {OpenSeconds:0.000}s"+(FolderSeconds is double f?$" (folder {f:0.000}s)":"")+$"; append {AppendSeconds:0.000}s; "+
            (Durable?$"durable flush {DurableFlushSeconds:0.000}s":"no durable flush required")+
            (SharingRetries>0?$"; {SharingRetries} sharing-violation retries":"");
    }
    public static bool RequiresDurableFlush(IReadOnlyList<DiagnosticEvent> entries)=>
        entries.Any(entry=>entry.State is "Started" or "Failed" or "Cancelled" or "Timeout" || entry.Stage is "Attempt" or "Background save" or "Automatic critical path");
    // Alpha 5.0: a sharing violation is transient (another reader or a scanner holds the file briefly). Retry a few
    // times inside the same gate; every other error, and a violation that persists, is returned to the caller.
    public static readonly TimeSpan[] SharingRetryDelays=[TimeSpan.FromMilliseconds(60),TimeSpan.FromMilliseconds(150),TimeSpan.FromMilliseconds(350)];
    public static bool IsSharingViolation(Exception error)=>error is IOException && (error.HResult & 0xFFFF) is 32 or 33;
    public static async Task<WriteTiming> WriteBatchAsync(string root,string inspectionId,IReadOnlyList<DiagnosticEvent> entries)
    {
        if(!Regex.IsMatch(inspectionId,"^[a-f0-9]{12}$"))throw new ArgumentException("Invalid diagnostic inspection identity");
        var now=DateTimeOffset.UtcNow;
        var stamped=entries.Select(e=>e with {Reason=Sanitize(e.Reason),StartUtc=e.StartUtc??(e.State=="Started"?now:null),
            FinishUtc=e.FinishUtc??(e.State!="Started" && e.Stage is "Attempt" or "Specification collection"?now:null)}).ToArray();
        var folder=PerformanceJournal.Folder(root,inspectionId);
        var path=PerformanceJournal.Timeline(root,inspectionId);
        var gate=Gate(path);
        await gate.WaitAsync().ConfigureAwait(false);
        try
        {
            return await Task.Run(async()=>
            {
                var clock=System.Diagnostics.Stopwatch.StartNew();
                Directory.CreateDirectory(folder);
                var folderSeconds=clock.Elapsed.TotalSeconds;
                var text=string.Concat(stamped.Select(entry=>JsonSerializer.Serialize(new{MonotonicTicks=System.Diagnostics.Stopwatch.GetTimestamp(),Frequency=System.Diagnostics.Stopwatch.Frequency,TimeUtc=DateTimeOffset.UtcNow,InspectionId=inspectionId,Event=entry})+Environment.NewLine));
                for(int attempt=0;;attempt++)
                {
                    try{
                        await using var stream=new FileStream(path,FileMode.OpenOrCreate,FileAccess.ReadWrite,FileShare.Read,4096,FileOptions.Asynchronous);
                        if(stream.Length>0){
                            stream.Seek(-1,SeekOrigin.End);
                            if(stream.ReadByte()!='\n')text=Environment.NewLine+text;
                        }
                        var opened=clock.Elapsed.TotalSeconds;
                        var bytes=System.Text.Encoding.UTF8.GetBytes(text);await stream.WriteAsync(bytes);await stream.FlushAsync();
                        var appended=clock.Elapsed.TotalSeconds;
                        bool durable=RequiresDurableFlush(entries);
                        if(durable)stream.Flush(true);
                        return new WriteTiming(entries.Count,opened,appended-opened,durable?clock.Elapsed.TotalSeconds-appended:0,durable){SharingRetries=attempt,FolderSeconds=folderSeconds};
                    }
                    catch(IOException error) when (IsSharingViolation(error) && attempt<SharingRetryDelays.Length)
                    { await Task.Delay(SharingRetryDelays[attempt]).ConfigureAwait(false); }
                }
            }).ConfigureAwait(false);
        }
        finally{gate.Release();}
    }
    private static SemaphoreSlim Gate(string path)=>Gates.GetOrAdd(Path.GetFullPath(path),_=>new(1));
    // Alpha 5.0: the performance export reads the timeline inside the writer's gate, and shares the file for
    // read and write. The 4.9 export used File.ReadLines (FileShare.Read only), and a background append that
    // started during that read failed with a sharing violation and dropped its batch (Intel NUC, 2026-12-18).
    public static async Task<string[]> ReadTimelineLinesAsync(string root,string inspectionId)
    {
        var path=PerformanceJournal.Timeline(root,inspectionId);
        var gate=Gate(path);
        await gate.WaitAsync().ConfigureAwait(false);
        try{
            return await Task.Run(()=>{
                if(!File.Exists(path))return Array.Empty<string>();
                using var stream=new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.ReadWrite|FileShare.Delete);
                using var reader=new StreamReader(stream,System.Text.Encoding.UTF8);
                var lines=new List<string>();
                while(reader.ReadLine() is {} line)lines.Add(line);
                return lines.ToArray();
            }).ConfigureAwait(false);
        }
        finally{gate.Release();}
    }
    // The original exception type, HResult and operation survive; the path is reduced to its output-relative form.
    public static string DescribeFailure(string operation,Exception error,string outputRoot)
    {
        var root=outputRoot.TrimEnd('\\','/');
        var message=error.Message;
        if(root.Length>0)message=message.Replace(root,"<output>",StringComparison.OrdinalIgnoreCase);
        return Sanitize($"{operation}: {error.GetType().FullName} (HResult 0x{error.HResult:X8}): {message}");
    }
}
