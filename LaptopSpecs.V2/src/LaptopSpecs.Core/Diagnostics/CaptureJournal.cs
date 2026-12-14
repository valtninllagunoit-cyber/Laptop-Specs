using System.Collections.Concurrent;
using System.Text.Json;
using System.Text.RegularExpressions;
using LaptopSpecs.Core.Infrastructure;

namespace LaptopSpecs.Core.Diagnostics;

public sealed record DiagnosticEvent(string OperationId,string Category,string TargetId,string Mode,string Stage,string State,double Seconds,string Reason="");
public static class CaptureJournal
{
    private static readonly ConcurrentDictionary<string,SemaphoreSlim> Gates=new(StringComparer.OrdinalIgnoreCase);
    public static string Sanitize(string reason)
    {
        reason=Regex.Replace(reason,@"[\w.+-]+@[\w.-]+\.[a-zA-Z]{2,}","[email]");
        reason=Regex.Replace(reason,@"(?i)[a-z]:\\Users\\[^\s;]+","[user-path]");
        reason=Regex.Replace(reason,@"(?i)\b[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\b","[identifier]");
        // Never accept raw multiline command output into the diagnostic channel.
        return reason.Replace('\r',' ').Replace('\n',' ')[..Math.Min(reason.Length,768)];
    }
    public static async Task WriteAsync(string root,string inspectionId,DiagnosticEvent entry)
    {
        if(!Regex.IsMatch(inspectionId,"^[a-f0-9]{12}$"))throw new ArgumentException("Invalid diagnostic inspection identity");
        var folder=SafePaths.Child(root,"Logs");
        var path=SafePaths.Child(root,"Logs/"+inspectionId+"-operations.jsonl");
        var gate=Gates.GetOrAdd(path,_=>new(1));
        await gate.WaitAsync().ConfigureAwait(false);
        try
        {
            await Task.Run(async()=>
            {
                Directory.CreateDirectory(folder);
                var text=JsonSerializer.Serialize(new{TimeUtc=DateTimeOffset.UtcNow,InspectionId=inspectionId,Event=entry with{Reason=Sanitize(entry.Reason)}})+Environment.NewLine;
                await using var stream=new FileStream(path,FileMode.Append,FileAccess.Write,FileShare.Read,4096,FileOptions.Asynchronous);
                var bytes=System.Text.Encoding.UTF8.GetBytes(text);await stream.WriteAsync(bytes);await stream.FlushAsync();stream.Flush(true);
            }).ConfigureAwait(false);
        }
        finally{gate.Release();}
    }
}
