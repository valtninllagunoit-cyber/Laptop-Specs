using System.Text.Json;
using System.Text.RegularExpressions;
using LaptopSpecs.Core.Diagnostics;

namespace LaptopSpecs.Core.Review;

public sealed record SpecificationCorrection(string Category, string Field, string OriginalValue, string CorrectedValue,
    DateTimeOffset CorrectedUtc, string Provenance, bool TechnicianVerified);

public static class ListingSpecifications
{
    public static string Create(IEnumerable<CollectorResult> collectors, IEnumerable<SpecificationCorrection> corrections)
    {
        var data = collectors.ToDictionary(c => c.Collector, c => c.Observations);
        JsonElement Find(string name, params string[] path)
        {
            var e = data.GetValueOrDefault(name);
            foreach (var part in path)
            {
                if (e.ValueKind == JsonValueKind.Array) e = e.EnumerateArray().FirstOrDefault();
                if (e.ValueKind != JsonValueKind.Object || !e.TryGetProperty(part, out e)) return default;
            }
            return e;
        }
        var lines = new List<string> { "Laptop specifications — reported values unless explicitly technician verified" };
        void Add(string label, JsonElement value, Func<JsonElement, string>? format = null,string? category=null,string? field=null)
        {
            var text = value.ValueKind is JsonValueKind.Undefined or JsonValueKind.Null ? "UNKNOWN" : format?.Invoke(value) ?? value.ToString();
            var key=label switch {
                "Manufacturer"=>("System Information","System / Manufacturer"),"Model"=>("System Information","System / Model"),
                "Processor"=>("CPU","Processors [1] / Name"),"Installed RAM"=>("Memory","InstalledBytes"),
                "RAM speed"=>("Memory","Modules [1] / ConfiguredClockSpeed"),"Windows edition"=>("Windows Version","OS / Caption"),
                _=>("","")};
            if(category is not null && field is not null)key=(category,field);
            var correction=corrections.LastOrDefault(c=>key.Item1.Length>0 && c.Category==key.Item1 && c.Field==key.Item2);
            if(correction is not null)text=correction.CorrectedValue+(correction.TechnicianVerified?" [technician verified]":" [corrected, REQUIRES VERIFICATION]");
            // Public export is a strict allowlist, never raw registration/BIOS/user records.
            if (Regex.IsMatch(text, @"[\w.+-]+@[\w.-]+|(?i)https?://|[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}")) text = "REQUIRES VERIFICATION — private value excluded";
            lines.Add(label + ": " + text);
        }
        Add("Manufacturer", Find("Identity", "System", "Manufacturer")); Add("Model", Find("Identity", "System", "Model"));
        Add("Processor", Find("Cpu", "Processors", "Name"));
        Add("Installed RAM", Find("Memory", "InstalledBytes"), e => e.TryGetDouble(out var n) ? (n / 1073741824).ToString("0.##") + " GiB" : "UNKNOWN");
        Add("RAM speed", Find("Memory", "Modules", "ConfiguredClockSpeed"));
        if (data.TryGetValue("Storage", out var storage) && storage.TryGetProperty("Inventory", out var inventory) && inventory.ValueKind==JsonValueKind.Array)
            foreach (var indexed in inventory.EnumerateArray().Select((disk,index)=>(disk,index)).Where(pair => pair.disk.TryGetProperty("Classification", out var c) && c.GetString() == "Internal"))
            {
                var disk=indexed.disk;var path="Inventory ["+(indexed.index+1)+"] / ";
                Add("Internal storage model", disk.TryGetProperty("Model", out var model) ? model : default,category:"Storage",field:path+"Model");
                Add("Internal storage capacity", disk.TryGetProperty("CapacityBytes", out var capacity) ? capacity : default, e => e.TryGetDouble(out var n) ? (n / 1e9).ToString("0.##") + " GB" : "UNKNOWN", "Storage",path+"CapacityBytes");
                Add("Storage interface", disk.TryGetProperty("BusType", out var bus) ? bus : default,category:"Storage",field:path+"BusType");
                Add("Storage type",disk.TryGetProperty("MediaType",out var type)?type:default,category:"Storage",field:path+"MediaType");
            }
        if (data.TryGetValue("Graphics", out var graphics) && graphics.TryGetProperty("Adapters", out var adapters) && adapters.ValueKind==JsonValueKind.Array)
            foreach (var indexed in adapters.EnumerateArray().Select((gpu,index)=>(gpu,index))) if (indexed.gpu.TryGetProperty("PNPDeviceID", out var pnp) && (pnp.ToString().StartsWith("PCI\\", StringComparison.OrdinalIgnoreCase)||pnp.ToString().StartsWith("ACPI\\", StringComparison.OrdinalIgnoreCase))) Add("Graphics", indexed.gpu.GetProperty("Name"),category:"GPU",field:"Adapters ["+(indexed.index+1)+"] / Name");
        Add("Display horizontal pixels", Find("Graphics", "Adapters", "CurrentHorizontalResolution"),category:"Display",field:"Adapters [1] / CurrentHorizontalResolution");
        Add("Display vertical pixels", Find("Graphics", "Adapters", "CurrentVerticalResolution"),category:"Display",field:"Adapters [1] / CurrentVerticalResolution");
        Add("Refresh rate (Hz)", Find("Graphics", "Adapters", "CurrentRefreshRate"),category:"Display",field:"Adapters [1] / CurrentRefreshRate");
        Add("Windows edition", Find("Windows", "OS", "Caption"));
        Add("Activation license status (reported code)", Find("Windows", "Activation", "LicenseStatus"),category:"Windows Activation",field:"Activation [1] / LicenseStatus");
        var health=Find("Battery","NativeReport","Batteries","HealthPercent");if(health.ValueKind==JsonValueKind.Undefined)health=Find("Battery","Batteries","HealthPercent");
        Add("Battery calculated health (%)", health,category:"Battery",field:"NativeReport / Batteries [1] / HealthPercent");
        lines.Add("Battery capacity ratio is calculated, not a functional battery test. Missing or unresolved specifications require verification.");
        // Corrections remain visible in private review/report. No arbitrary correction text is copied to a public listing.
        if (corrections.Any()) lines.Add("Only allowlisted public-field corrections are applied here. Review other corrections in the private report before publishing.");
        return string.Join(Environment.NewLine, lines);
    }
}
