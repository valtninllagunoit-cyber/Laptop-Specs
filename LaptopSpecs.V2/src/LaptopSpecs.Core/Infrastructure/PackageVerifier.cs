using System.Collections.Concurrent;
using System.Security.Cryptography;
using System.Text.Json;

namespace LaptopSpecs.Core.Infrastructure;

public sealed record PackageFile(string File,long Length,string SHA256);
public static class PackageVerifier
{
    public static readonly string[] Required=["LaptopSpecs.exe","LaptopSpecs.dll","LaptopSpecs.Core.dll","LaptopSpecs.runtimeconfig.json","hostfxr.dll","coreclr.dll","PresentationFramework.dll",
        "scripts/Collectors/Invoke-Collector.ps1","scripts/Collectors/Invoke-EvidenceWorker.ps1","scripts/Collectors/AdvancedDisplay3.ps1","scripts/Collectors/Providers41.ps1",
        "scripts/Legacy/Scripts/ConsoleSessionNative.cs","scripts/Legacy/Scripts/LaptopSpecs.Capture.dll","START_LAPTOP_TEST.bat"];

    // Every listed file is read in full and compared by length and SHA-256 on each launch; no cached receipt is trusted.
    // Alpha 4.7: required entries are checked before any hashing, and up to four files hash concurrently. On cold
    // removable media the device throughput dominates; concurrency removes CPU time when files are already cached.
    public static int Verify(string root,int parallelism=4)
    {
        var manifest=JsonSerializer.Deserialize<PackageFile[]>(File.ReadAllText(SafePaths.Child(root,"Package Manifest.json")))??throw new InvalidDataException("Package manifest is missing");
        if(manifest.Length==0 || manifest.Select(f=>f.File).Distinct(StringComparer.OrdinalIgnoreCase).Count()!=manifest.Length)throw new InvalidDataException("Empty or duplicate package manifest");
        foreach(var file in Required)
            if(!manifest.Any(f=>string.Equals(f.File,file,StringComparison.OrdinalIgnoreCase)))throw new InvalidDataException("Required self-contained runtime file is absent: "+file);
        var failed=new ConcurrentDictionary<int,Exception>();
        Parallel.For(0,manifest.Length,new ParallelOptions{MaxDegreeOfParallelism=Math.Clamp(parallelism,1,Environment.ProcessorCount)},(index,state)=>
        {
            var entry=manifest[index];
            try
            {
                using var stream=new FileStream(SafePaths.Child(root,entry.File),FileMode.Open,FileAccess.Read,FileShare.Read,65536,FileOptions.SequentialScan);
                if(stream.Length!=entry.Length || Convert.ToHexString(SHA256.HashData(stream))!=entry.SHA256)
                    throw new InvalidDataException("Package integrity failed: "+entry.File);
            }
            catch(Exception error){failed[index]=error;state.Stop();}
        });
        // Report the first failing manifest entry, whichever thread observed it.
        if(!failed.IsEmpty){var first=failed[failed.Keys.Min()];
            throw first as InvalidDataException ?? new InvalidDataException("Package integrity failed: "+manifest[failed.Keys.Min()].File,first);}
        return manifest.Length;
    }
}
