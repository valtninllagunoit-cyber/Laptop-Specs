using System.Security.Cryptography;
using System.Text.Json;

namespace LaptopSpecs.Core.Infrastructure;

public sealed record PackageFile(string File,long Length,string SHA256);
public static class PackageVerifier
{
    public static int Verify(string root)
    {
        var manifest=JsonSerializer.Deserialize<PackageFile[]>(File.ReadAllText(SafePaths.Child(root,"Package Manifest.json")))??throw new InvalidDataException("Package manifest is missing");
        if(manifest.Length==0 || manifest.Select(f=>f.File).Distinct(StringComparer.OrdinalIgnoreCase).Count()!=manifest.Length)throw new InvalidDataException("Empty or duplicate package manifest");
        foreach(var entry in manifest)
        {
            using var stream=File.OpenRead(SafePaths.Child(root,entry.File));
            if(stream.Length!=entry.Length || Convert.ToHexString(SHA256.HashData(stream))!=entry.SHA256)throw new InvalidDataException("Package integrity failed: "+entry.File);
        }
        foreach(var file in new[]{"LaptopSpecs.exe","LaptopSpecs.runtimeconfig.json","hostfxr.dll","coreclr.dll","PresentationFramework.dll","scripts/Collectors/Invoke-Collector.ps1","scripts/Collectors/Invoke-EvidenceWorker.ps1","scripts/Collectors/AdvancedDisplay3.ps1","scripts/Legacy/Scripts/ConsoleSessionNative.cs","START_LAPTOP_TEST.bat"})
            if(!manifest.Any(f=>string.Equals(f.File,file,StringComparison.OrdinalIgnoreCase)))throw new InvalidDataException("Required self-contained runtime file is absent: "+file);
        return manifest.Length;
    }
}
