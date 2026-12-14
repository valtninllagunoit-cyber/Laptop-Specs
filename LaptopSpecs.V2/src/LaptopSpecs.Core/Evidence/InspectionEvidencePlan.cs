using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using LaptopSpecs.Core.Diagnostics;

namespace LaptopSpecs.Core.Evidence;

public sealed record CaptureTarget(string Id, string Category, string Label, Dictionary<string, object?> Context);
public sealed record CaptureOutcome(string TargetId, string Category, string Label, string Status, string Reason, double Seconds);
public sealed record NativeArtifact(string Id, string Category, string Name, byte[] Bytes, string SHA256,
    bool Retain = false, bool PrivacyReviewed = false);

public static class InspectionEvidencePlan
{
    public static CaptureTarget[] Create(IEnumerable<CollectorResult> results)
    {
        var data = results.ToDictionary(r => r.Collector, r => r.Observations);
        JsonElement Get(string name) => data.GetValueOrDefault(name);
        var cpu = Items(Get("Cpu"), "Processors").FirstOrDefault();
        var targets = new List<CaptureTarget>();
        void Add(string category, string label, Dictionary<string, object?>? context = null, string? identity = null)
            => targets.Add(new(Id(category, identity ?? category), category, label, context ?? []));
        Add("CPU", "Task Manager — CPU", new() { ["CPUName"] = Text(cpu, "Name") });
        Add("Memory", "Task Manager — Memory");
        foreach (var disk in Items(Get("Storage"), "Inventory").Where(d => Text(d, "Classification") == "Internal"))
        {
            var index = Number(disk, "Number"); var model = Text(disk, "Model");
            if(index is null || string.IsNullOrWhiteSpace(model)) continue;
            var identity = Text(disk, "UniqueId") + "|" + Text(disk, "SerialNumber") + "|" + index + "|" + model;
            Add("Storage", $"Disk {index} — {model}", new() { ["WindowsDiskNumber"] = index, ["DiskModel"] = model,
                ["DiskCapacityBytes"] = Number(disk, "CapacityBytes"), ["DiskModelUnique"] = Items(Get("Storage"), "Inventory").Count(d => Text(d,"Model") == model) == 1 }, identity);
        }
        var adapters = Items(Get("Graphics"), "Adapters").Concat(Items(Get("Graphics"), "PnpAdapters"))
            .Where(d => !d.TryGetProperty("Present", out var present) || present.ValueKind != JsonValueKind.False)
            .Where(d => !System.Text.RegularExpressions.Regex.IsMatch(Text(d,"Name"),"virtual|remote|indirect|mirror|basic render|vmware|hyper-v|parallels|qxl|virtio",System.Text.RegularExpressions.RegexOptions.IgnoreCase))
            .Where(d => Text(d,"PNPDeviceID").StartsWith("PCI\\", StringComparison.OrdinalIgnoreCase) || Text(d,"PNPDeviceID").StartsWith("ACPI\\", StringComparison.OrdinalIgnoreCase))
            .GroupBy(d => Text(d,"PNPDeviceID"), StringComparer.OrdinalIgnoreCase).Select(g => g.First()).ToArray();
        var gpuDevices = adapters.Select(d => new { Category="GPU", DeviceId=Id("GPU", Text(d,"PNPDeviceID")), Name=Text(d,"Name"), TaskManagerIndex=(int?)null, MatchStatus="Unmatched", FailureReason="Mapping not yet attempted" }).ToArray();
        foreach(var device in gpuDevices)
            Add("GPU", device.Name, new() { ["GPUNames"] = new[] {device.Name}, ["GpuDevices"] = gpuDevices,
                ["OtherDeviceNames"] = gpuDevices.Where(d => d.DeviceId != device.DeviceId).Select(d => d.Name).ToArray(),
                ["GpuPhysicalModelCount"] = gpuDevices.Count(d => Normalize(d.Name) == Normalize(device.Name)) }, adapters.First(d => Id("GPU",Text(d,"PNPDeviceID")) == device.DeviceId).GetProperty("PNPDeviceID").GetString());
        foreach(var name in new[] {"System Information", "Windows Version", "Display", "Windows Activation", "Battery", "Remote Management"}) Add(name, name);
        foreach(var target in targets) { target.Context["DeviceId"] = target.Id; target.Context["DeviceName"] = target.Label; }
        return targets.ToArray();
    }
    public static string Id(string category, string identity) => category.Replace(" ", "") + "-" + Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(identity)))[..16];
    public static string Normalize(string name) => System.Text.RegularExpressions.Regex.Replace(name, @"(?i)\(R\)|\(TM\)|\s|®|™", "").ToUpperInvariant();
    private static string Text(JsonElement element, string field) => element.ValueKind == JsonValueKind.Object && element.TryGetProperty(field, out var value) ? value.ToString() : "";
    private static long? Number(JsonElement element, string field) => long.TryParse(Text(element, field), out var number) ? number : null;
    private static IEnumerable<JsonElement> Items(JsonElement element, string field)
    {
        if(element.ValueKind != JsonValueKind.Object || !element.TryGetProperty(field, out var value)) return [];
        return value.ValueKind == JsonValueKind.Array ? value.EnumerateArray().ToArray() : value.ValueKind == JsonValueKind.Object ? [value] : [];
    }
}
