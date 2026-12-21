using System.Text.Json;
using LaptopSpecs.Core.Diagnostics;

namespace LaptopSpecs.Core.Infrastructure;

// Complete exception details are private local diagnostics. Sanitized export
// never consumes these files or exception messages.
public sealed record ExceptionDetail(string Type, string Message, string? StackTrace, int HResult,
    string CompleteException, ExceptionDetail[] InnerExceptions)
{
    public static ExceptionDetail Capture(Exception error) => new(error.GetType().FullName ?? error.GetType().Name,
        CaptureJournal.RedactSecrets(error.Message), error.StackTrace, error.HResult, CaptureJournal.RedactSecrets(error.ToString()),
        error is AggregateException aggregate ? aggregate.InnerExceptions.Select(Capture).ToArray() :
        error.InnerException is null ? [] : [Capture(error.InnerException)]);
}

public static class ExceptionJournal
{
    public static async Task<string> WriteAsync(string root, string operation, Exception error)
    {
        var details = ExceptionDetail.Capture(error);
        var id = Guid.NewGuid().ToString("N");
        await Task.Run(async () =>
        {
            var logs = SafePaths.Child(root, "Logs"); Directory.CreateDirectory(logs);
            var path = SafePaths.Child(logs, "Private-Exception-" + id + ".json");
            await using var file = new FileStream(path, FileMode.CreateNew, FileAccess.Write, FileShare.Read, 4096, true);
            await JsonSerializer.SerializeAsync(file, new { SchemaVersion = 1, Id = id, Time = DateTimeOffset.UtcNow,
                Operation = operation, ProcessId = Environment.ProcessId, Runtime = System.Runtime.InteropServices.RuntimeInformation.FrameworkDescription,
                Exception = details, Privacy = "Private local exception diagnostics; excluded from sanitized export" }, new JsonSerializerOptions { WriteIndented = true });
            await file.FlushAsync();
        }).ConfigureAwait(false);
        return id;
    }
}
