using System.Globalization;
using System.IO;
using System.Net;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace LaptopSpecs.Core.Reporting;

/// <summary>Offline reader for the approved snapshot. Never enumerate or embed staged files.</summary>
public static class InspectionSummary
{
    private static JsonElement Field(JsonElement item, string name) =>
        item.ValueKind == JsonValueKind.Object && item.TryGetProperty(name, out var value) ? value : default;

    private static string Text(JsonElement item, string name)
    {
        var value = Field(item, name);
        return value.ValueKind is JsonValueKind.String or JsonValueKind.Number ? value.ToString().Trim() : "";
    }

    private static JsonElement[] Rows(JsonElement item, string name)
    {
        var value = Field(item, name);
        return value.ValueKind switch
        {
            JsonValueKind.Array => value.EnumerateArray().ToArray(),
            JsonValueKind.Object => [value],
            _ => []
        };
    }

    private static string H(string value) => WebUtility.HtmlEncode(value);
    private static string Join(IEnumerable<string> values, string separator = " · ") =>
        string.Join(separator, values.Where(v => !string.IsNullOrWhiteSpace(v)));

    public static string Render(string inspectionJson,string summary="")
    {
        using var document = JsonDocument.Parse(inspectionJson);
        var report = document.RootElement;
        var collectors = Rows(report, "Collectors");
        var images = Rows(report, "Evidence");
        var outcomes = Rows(report, "CaptureOutcomes");
        var corrections = Rows(report, "Corrections");
        JsonElement Data(string name) => Field(collectors.FirstOrDefault(c =>
            Text(c,"Collector").Equals(name,StringComparison.OrdinalIgnoreCase)), "Observations");

        var system = Field(Data("Identity"), "System");
        var model = Text(system, "Model");
        var make = Text(system, "Manufacturer");
        var title = model.Length == 0 ? Text(report,"Laptop") :
            model.StartsWith(make, StringComparison.OrdinalIgnoreCase) ? model : Join([make, model]," ");
        var date = Field(report,"CompletedUtc");
        var stamp = date.ValueKind == JsonValueKind.String && date.TryGetDateTimeOffset(out var time)
            ? time.UtcDateTime.ToString("dd MMM yyyy · HH:mm 'UTC'", CultureInfo.InvariantCulture) : "";
        var overview = new StringBuilder();
        void Fact(string label, string value, string detail = "")
        {
            overview.Append($"<div><dt>{label}</dt><dd>{H(value.Length == 0 ? "Unavailable" : value)}</dd>");
            if (detail.Length > 0) overview.Append($"<dd class=\"sub\">{H(detail)}</dd>");
            overview.Append("</div>");
        }

        var cpus = Rows(Data("Cpu"),"Processors");
        var cpu = cpus.FirstOrDefault();
        var cores = Text(cpu,"NumberOfCores");
        var threads = Text(cpu,"NumberOfLogicalProcessors");
        Fact("Processor", Join(cpus.Select(c => Text(c,"Name"))), cpus.Length == 1 && cores != "" && threads != "" ?
            $"{cores} cores · {threads} logical processors" : "");
        var memory = Data("Memory");
        var modules = Rows(memory,"Modules");
        Fact("Installed memory", long.TryParse(Text(memory,"InstalledBytes"), out var bytes) && bytes > 0
            ? FormattableString.Invariant($"{bytes / 1073741824d:0.##} GB") : "",
            modules.Length == 0 ? "" : ComputerProfile.MemoryLayout(modules).Headline);
        var disks = Rows(Data("Storage"),"Inventory").Where(d => Text(d,"Classification") == "Internal");
        Fact("Internal storage", Join(disks.Select(d => {
            var name = Text(d,"Model");
            var type = Text(d,"StorageType");
            var capacity = Text(d,"CapacityGB");
            return Join([name, name.Contains(type,StringComparison.OrdinalIgnoreCase) ? "" : type,
                capacity == "" ? "" : $"{capacity} GB"]);
        })));
        var graphics = Data("Graphics");
        var adapters = Rows(graphics,"Adapters");
        Fact("Display adapters", Join(adapters.Select(a => Text(a,"Name"))), GraphicsIdentity.GenericDriverPresent(graphics)
            ? "Generic Windows driver; no vendor graphics driver installed. Hardware ID: "+Join(adapters.Select(a=>GraphicsIdentity.PciIds(Text(a,"PNPDeviceID")) is {} ids?$"PCI vendor {ids.Vendor} ({GraphicsIdentity.VendorName(ids.Vendor)}) device {ids.Device}":"").Where(s=>s.Length>0))+"; model not verified"
            : "Includes virtual adapters when reported");
        Fact("Desktop mode (connected display, inclusion unverified)", Join(adapters.Select(a => (Width:Text(a,"CurrentHorizontalResolution"),Height:Text(a,"CurrentVerticalResolution"),Hz:ComputerProfile.Number(a,"CurrentRefreshRate")))
            .Where(r => r.Width.Length > 0 && r.Height.Length > 0).Select(r => $"{r.Width} × {r.Height}"+(r.Hz is >1 and <10000?$" at {r.Hz} Hz":"")).Distinct()));
        var windows = Data("Windows");
        var os = Field(windows,"OS");
        var release = Field(windows,"ReleaseInfo");
        var build = Text(os,"BuildNumber");
        Fact("Operating system", Join([Text(os,"Caption"),Text(release,"DisplayVersion")]),
            build.Length > 0 ? "Build " + Join([build,Text(release,"UBR")],".") : "");

        var check=Field(report,"ActivationReview");
        if(check.ValueKind==JsonValueKind.Object){
            Fact("Licensing finding",Text(check,"Finding"),"Settings · "+Text(check,"Settings")+" / Licensing · "+Text(check,"Licensing")+" / "+Text(check,"Comparison"));
            Fact("Embedded OEM key",Text(check,"EmbeddedOemKey"),"Presence alone cannot establish activation or license rights.");
            // Alpha 5.1: separately verified licensing facts; older reports without them keep the two cards above.
            if(Text(check,"Activation").Length>0){
                // Alpha 5.2: Windows Activation Status keeps the licensing result and the screenshot result apart.
                Fact(ActivationReview.DisplayName,Text(check,"Status").Length>0?Text(check,"Status"):Text(check,"Activation"),"Expiration · "+Text(check,"Expiration"));
                Fact("Licensing channel",Text(check,"Channel"),"Activation method (Settings) · "+Text(check,"ActivationMethod"));
                Fact("Firmware key query",Text(check,"FirmwareKeyQuery"),"Evidence · "+Text(check,"Evidence"));
            }
        }
        // Alpha 5.1: primary and alternative coverage, from the same projection as the summary and JSON.
        var coverage = Field(report,"EvidenceCoverage");
        if (coverage.ValueKind == JsonValueKind.Object)
            Fact("Evidence coverage", Text(coverage,"Summary"), "Alternative evidence comes from another genuine Windows utility when the primary page is unavailable.");
        var nativeBattery = Field(Data("Battery"),"NativeReport");
        const string prefix="Battery  |  ";
        var batteryLine=summary.Split('\n').FirstOrDefault(x=>x.StartsWith(prefix,StringComparison.Ordinal));
        if(batteryLine!=null)Fact("Battery",batteryLine[prefix.Length..].Trim());
        if(corrections.LastOrDefault(c=>Text(c,"Category")=="Battery" && Text(c,"Field")==ComputerProfile.PowerObservation) is var note
            && Text(note,"CorrectedValue")==ComputerProfile.PowerLost)Fact("Technician observed",ComputerProfile.PowerLost);
        foreach (var battery in Rows(nativeBattery,"Batteries"))
        {
            var design = Text(battery,"DesignCapacityMWh");
            var full = Text(battery,"FullChargeCapacityMWh");
            if(ComputerProfile.ValidCapacity(battery) && Text(nativeBattery,"VerifiedSection")!="NoInstalledBatteries"){
                Fact("Battery capacity", $"{full} mWh at full charge", $"{design} mWh design capacity");
                Fact("Battery health",ComputerProfile.CapacityRatio(battery),ComputerProfile.GaugeCaveat(battery) ?? "Calculated capacity ratio, not a runtime test");
            }
            var cycles=ComputerProfile.Number(battery,"CycleCount");
            Fact("Cycle count",cycles is >0 and <4294967295?cycles.ToString():"Unavailable");
        }

        var notes = new StringBuilder();
        void Note(string value) => notes.Append($"<li>{H(value)}</li>");
        foreach (var change in corrections)
            Note($"Technician correction · {Text(change,"Category")} / {Text(change,"Field")} — {Text(change,"OriginalValue")} → {Text(change,"CorrectedValue")} ({Text(change,"Provenance")})");
        foreach (var row in Rows(coverage,"Targets").Where(r => Text(r,"State") != "Captured"))
            Note(Text(row,"Label") + " — " + Text(row,"State") + " · " + Text(row,"Detail"));
        foreach (var result in outcomes.Where(o => Text(o,"Status") != "Captured"))
            Note(Join([Text(result,"Label"),Text(result,"Status"),Text(result,"Reason")]));
        foreach (var row in Rows(report,"Unresolved"))
        {
            var issue = row.ToString();
            if (issue.StartsWith("Battery: Partial; Native HTML/XML generation not authorized", StringComparison.Ordinal)
                && Text(nativeBattery,"Status") == "Complete")
                Note("Battery collection was initially partial. The later native report completed. Its original files have separate retention settings.");
            else Note(issue);
        }

        var gallery = new StringBuilder();
        for (int index = 0; index < images.Length; index++)
        {
            var item = images[index];
            var file = Text(item,"File");
            if (!Regex.IsMatch(file, @"\AImages/[\p{L}\p{Nd}-]+\.png\z"))
                throw new InvalidDataException("Unexpected report image path.");
            var category = Text(item,"Category");
            var device = Text(item,"DeviceLabel");
            var label = device.Length > 0 && device != category ? device : category;
            bool alternative = Text(item,"EvidenceRole") == "Alternative";
            var explanation = Text(item,"Explanation");
            var kind = Text(item,"Kind") switch
            {
                "GenuineWindowsUtility" when alternative => "Alternative evidence",
                "GenuineWindowsUtility" => Text(item,"VerificationMode"),
                "RedactedDerivative" => "Redacted copy",
                _ => "Imported image"
            };
            gallery.Append($"""
                <figure><figcaption><span class="num">{index+1:00}</span><div><strong>{H(label)}</strong>
                <small>{H(Join([category == label ? "" : category,kind]))}</small>{(explanation.Length > 0 ? $"<small class=\"why\">{H(explanation)}</small>" : "")}</div></figcaption>
                <a href="{H(file)}" target="_blank" rel="noopener noreferrer" aria-label="Open {H(label)} at full size">
                <img src="{H(file)}" alt="{H(label)}"></a></figure>
                """);
        }
        var excluded = Rows(report,"Exclusions").Length;
        var native = Rows(report,"NativeFiles").Length;
        var count = images.Length == 1 ? "1 screenshot" : $"{images.Length} screenshots";
        return $$"""
            <!doctype html>
            <html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src 'self' file:; style-src 'unsafe-inline'; base-uri 'none'">
            <title>{{H(title)}} | Laptop Specs</title><style>{{Styles}}</style></head>
            <body id="top"><header><div class="wrap">
            <div class="brand"><span>Laptop Specs</span><span class="tag">Private inspection</span></div>
            <h1>{{H(title)}}</h1><div class="meta">{{H(Join([stamp,"Inspection " + Text(report,"InspectionId")]))}}</div>
            <nav><a href="#evidence">{{count}} ↓</a><a href="#review">Review notes</a><a href="Report Data/Laptop Specifications.txt">Technical details ↗</a></nav>
            </div></header><main class="wrap">
            <h2>Hardware overview</h2><p>Reported by Windows. {{(corrections.Length > 0 ? "See technician corrections in the review notes." : "Hardware condition requires a separate check.")}}</p>
            <dl>{{overview}}</dl>
            <section id="review"><h2>Review notes</h2>
            <p>{{excluded}} images excluded · {{native}} native files included. Screenshots may contain personal information.</p>
            {{(notes.Length > 0 ? $"<details><summary>Limitations and items to review</summary><ul>{notes}</ul></details>" : "")}}</section>
            <section id="evidence"><h2>Saved evidence <span>{{images.Length}}</span></h2>
            <p>{{(images.Length == 0 ? "No screenshots were included in this report." : "Select a screenshot to open it at full size in a new tab.")}}</p>
            <div class="gallery">{{gallery}}</div></section>
            <details class="wrap"><summary>Computer details and listing notes</summary><pre style="white-space:pre-wrap">{{H(summary)}}</pre></details>
            <footer>{{(System.Text.RegularExpressions.Regex.IsMatch(Text(report,"InspectionId"),"^[0-9a-f]{12}$") ? $"<a href=\"../../DIAGNOSTICS/{Text(report,"InspectionId")}/PERFORMANCE-SUMMARY.md\">Performance summary (original media)</a> · " : "")}}<a href="#top">Back to top ↑</a> · <a href="Report Data/Inspection.json">Inspection data</a> · <a href="Report Data/Integrity Manifest.json">File hashes</a></footer>
            </main></body></html>
            """;
    }

    private const string Styles = """
        *{box-sizing:border-box}body{margin:0;background:#f4f7f8;color:#132f40;font:16px/1.5 "Segoe UI",sans-serif;overflow-wrap:anywhere}
        .wrap{width:min(1100px,92%);margin:auto}header{background:#113547;color:white;padding:24px 0 28px;border-top:5px solid #36cfb7}
        .brand,nav,figcaption{display:flex;gap:12px;align-items:center;flex-wrap:wrap}.brand{justify-content:space-between;font-weight:650}
        .tag,dt{font-size:12px;font-weight:700;letter-spacing:.09em;text-transform:uppercase;color:#14695f}
        .tag{color:#a7f4e6;border:1px solid #547684;border-radius:6px;padding:4px 9px}
        h1{font-size:clamp(26px,4vw,42px);margin:22px 0 4px;line-height:1.2;letter-spacing:-.03em}.meta{color:#c9dee4}
        a{color:#00685f;text-underline-offset:4px}nav{margin-top:20px}nav a{color:white;border:1px solid #658590;padding:7px 14px;border-radius:7px;text-decoration:none;font-weight:600;font-size:14px}
        nav a:first-child,nav a:hover{background:#a7f4e6;color:#123747;border-color:transparent}
        h2{font-size:23px;letter-spacing:-.02em;margin:28px 0 3px}p,small,.sub{color:#506573;margin:0;font-size:14px}
        dl,.gallery{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,285px),1fr));gap:14px;margin:16px 0}
        dl>div,figure,details{background:white;border:1px solid #d8e3e7;border-radius:12px;margin:0;padding:17px}
        dd{margin:6px 0 0;font-weight:600;line-height:1.4}.sub{font-weight:400;margin-top:4px}
        details{padding:12px 16px;margin:12px 0;border-left:4px solid #c8862a;font-size:14px}summary{cursor:pointer;font-weight:650}li+li{margin-top:5px}
        .gallery{grid-template-columns:repeat(auto-fit,minmax(min(100%,410px),1fr));gap:20px}figure{padding:0;overflow:hidden}
        figcaption{padding:14px 16px;flex-wrap:nowrap}small{display:block}.why{margin-top:4px;color:#7a4b12}.num,h2 span{color:#096959;background:#def5f0;border-radius:6px;padding:5px 9px;font-size:14px;font-weight:700}
        figure a{display:block;background:#e8eef1;cursor:zoom-in;padding:8px}figure a:hover,figure a:focus{background:#52cabb}
        img{display:block;width:100%;aspect-ratio:16/10;object-fit:contain}footer{padding:22px 0 34px;font-size:14px}
        @media print{body,header{color:#111;background:white}header{padding:6px 0}.tag,.meta,dt{color:#222}nav,footer{display:none}
        figure,dl>div{break-inside:avoid}img{aspect-ratio:auto;max-height:72vh}dl{grid-template-columns:1fr 1fr}.gallery{display:block}figure{margin-bottom:18px}}
        """;
}
