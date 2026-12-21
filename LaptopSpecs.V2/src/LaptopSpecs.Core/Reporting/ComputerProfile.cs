using System.Text.Json;
using System.Text.RegularExpressions;
using LaptopSpecs.Core.Diagnostics;
using LaptopSpecs.Core.Evidence;

namespace LaptopSpecs.Core.Reporting;

public sealed class ComputerProfile(IEnumerable<CollectorResult> observations)
{
    public JsonElement Data(string name) => observations.FirstOrDefault(o=>o.Collector==name)?.Observations ?? default;
    public static JsonElement Field(JsonElement value,string key) =>
        value.ValueKind==JsonValueKind.Object && value.TryGetProperty(key,out var prop) ? prop : default;
    public static string Text(JsonElement value,string key) => Field(value,key).ToString().Trim();
    public static long Number(JsonElement value,string key) => long.TryParse(Text(value,key),out var n)?n:0;
    public static JsonElement[] Rows(JsonElement value,string key) => Field(value,key) switch {
        {ValueKind:JsonValueKind.Array} a=>a.EnumerateArray().ToArray(),
        {ValueKind:JsonValueKind.Object or JsonValueKind.Number} o=>[o], _=>[] };
    private JsonElement SystemInfo=>Field(Data("Identity"),"System");
    public string Model
    {
        get
        {
            string Part(string key){
                var s=Text(SystemInfo,key);
                return Regex.IsMatch(s,@"(?i)^(unknown|not available|default string|system product name|system manufacturer|to be filled by|hardware has not)")?"":s;
            }
            string brand=Part("Manufacturer"),model=Part("Model");
            if(model.Length==0)return "";
            brand=Regex.Replace(brand,@"(?i)\s+(Inc\.?|Corporation|Corp\.?)$","");
            return model.StartsWith(brand+" ",StringComparison.OrdinalIgnoreCase) ? model : (brand+" "+model).Trim();
        }
    }
    public string Type
    {
        get
        {
            var chassis=Rows(Data("Identity"),"Enclosure").SelectMany(e=>Rows(e,"ChassisTypes"))
                .Select(c=>c.ToString() switch {
                    "8" or "9" or "10" or "14" or "30" or "31" or "32"=>"Laptop",
                    "3" or "4" or "5" or "6" or "7" or "15"=>"Desktop", "13"=>"All-in-one",
                    "35"=>"Mini PC", _=>"" }).Where(s=>s!="").Distinct().ToArray();
            long pc=Number(SystemInfo,"PCSystemType");
            if(chassis.Length>1)return "Unknown";
            var shape=chassis.FirstOrDefault();
            if(shape=="Laptop" && pc is 1 or 3 || shape!=null && shape!="Laptop" && pc==2)return "Unknown";
            return pc==3 ? "Workstation" : shape ?? (pc switch {1=>"Desktop",2=>"Laptop",_=>"Unknown"});
        }
    }
    public string DirectoryName=>Type switch {"Laptop"=>"LAPTOP REPORTS","Unknown"=>"OTHER PC REPORTS",_=>"DESKTOP REPORTS"};
    public string Battery
    {
        get
        {
            var b=Data("Battery");
            var native=Field(b,"NativeReport");
            var packs=Rows(native,"Batteries");
            var section=Text(native,"VerifiedSection");
            bool empty=Text(native,"BatteryStatus").StartsWith("Not Detected",StringComparison.Ordinal);
            if((empty && section=="InstalledBatteryTable") || (packs.Length>0 && section=="NoInstalledBatteries"))return "Conflicting";
            if(empty || section=="NoInstalledBatteries")return "NotDetected";
            if(packs.Length>0 || section=="InstalledBatteryTable")return "Present";
            if(Field(b,"StructuredCollection").ValueKind==JsonValueKind.Object)b=Field(b,"StructuredCollection");
            var presence=Text(b,"Presence");
            if(presence=="" && observations.Any(r=>r.Collector=="Battery" && r.Status=="Unavailable"))return "QueryFailed";
            return presence;
        }
    }
    public bool NoBattery=>Battery is "ExternalOnly" or "Absent" && Type is not ("Laptop" or "Unknown");
    public bool BatteryDiscovery=>!NoBattery && Battery is "QueryFailed" or "Unknown" or "Absent" or "ExternalOnly" or "InterfaceOnly" or "Conflicting";
    // On a laptop, powercfg is also an independent discovery source. An empty CIM
    // query alone should never prevent the native report from being attempted.
    public bool ProbeBattery=>!NoBattery && (!BatteryDiscovery || Type=="Laptop" || Battery is "InterfaceOnly" or "Conflicting");
    public const string PowerObservation="Battery power observation";
    public const string PowerLost="Unable to run on battery when AC was disconnected";
    public string BatteryLabel {
        get {
            if(NoBattery)return "Not applicable";
            var native=Field(Data("Battery"),"NativeReport");
            if(Battery=="Conflicting")return "Battery reports disagree. Verify manually";
            if(Battery=="NotDetected")return "Battery not detected by Windows";
            if(Battery=="Present"){
                var packs=Rows(native,"Batteries");
                return packs.Length>0 && packs.All(ValidCapacity)
                    ? "Battery detected · health available" : "Battery detected · health unavailable";
            }
            if(Text(native,"ProviderTimedOut")=="True" || observations.Any(o=>o.Collector=="Battery" && o.TimedOut))return "Battery provider timed out";
            if(Battery=="InterfaceOnly")return "ACPI interface only · verify battery";
            return "Unconfirmed";
        }
    }
    public static bool ValidCapacity(JsonElement pack)=> Number(pack,"DesignCapacityMWh") is >0 and <4294967295 &&
        Number(pack,"FullChargeCapacityMWh") is >0 and <4294967295;
    public static string CapacityRatio(JsonElement pack){
        if(!ValidCapacity(pack))return "Unavailable";
        var percent=100d*Number(pack,"FullChargeCapacityMWh")/Number(pack,"DesignCapacityMWh");
        return percent<0.1?"<0.1%":$"{percent:0.#}%";
    }
    // Alpha 5.4: HP 15 (5a0000000001): a pack dated 2015 reported full charge equal to design (22,755 mWh, "100%"), and
    // its own capacity history showed full charge at or above a design value that itself changed (22,511-23,066 mWh).
    // The ratio is still reported as calculated, with this caveat, never as proof of an unworn battery.
    public const string GaugeCaveatText="Full charge reported at or above design capacity; this battery gauge may not measure wear. Verify runtime before advertising battery health.";
    public static string? GaugeCaveat(JsonElement pack)=>ValidCapacity(pack) &&
        Number(pack,"FullChargeCapacityMWh")>=Number(pack,"DesignCapacityMWh")?GaugeCaveatText:null;
    public string BatteryEvidenceStatus(CaptureOutcome? attempt){
        if(NoBattery)return "Not applicable";
        var native=Field(Data("Battery"),"NativeReport");
        if(attempt is { Status:"Timeout" } || Text(native,"HtmlExitCode")=="-2")
            return "Battery provider timed out";
        if(attempt is { Status:"Failed" }){
            if(Text(native,"HtmlAvailable")=="True")return "Report generated · screenshot failed";
            if(attempt.Reason.Contains("timed out",StringComparison.OrdinalIgnoreCase))return "Battery provider timed out";
            if(Text(native,"HtmlAvailable")=="False" || attempt.Reason.Contains("generation failed",StringComparison.OrdinalIgnoreCase))
                return "Battery report generation failed";
            return "Battery capture failed · verify manually";
        }
        return BatteryLabel=="Unconfirmed"?"Battery needs manual verification":BatteryLabel;
    }
    public string Status=>!observations.Any(o=>o.Status!="Unavailable" && o.Observations.ValueKind==JsonValueKind.Object)
        ? "Hardware discovery failed" : observations.Any(o=>o.Status!="Complete") || Model=="" || BatteryDiscovery || !Rows(Data("Storage"),"Inventory").Any(d=>Text(d,"Classification")=="Internal")
        ? "Hardware collection partially complete" : "Hardware collection complete";
    public string Activation() => ActivationReview.Read(Data("Windows"),null).Licensing;
    public string ActivationCheck(string? proof) => ActivationReview.Read(Data("Windows"),proof).Comparison;
    /// <summary>Alpha 5.2: licensing facts for one Activation image proof and a screenshot state label (dashboard card).</summary>
    public ActivationReview ActivationFor(string? proof,string screenshotState) =>
        ActivationReview.Read(Data("Windows"),proof) with{ScreenshotState=screenshotState};
    /// <summary>Alpha 5.2: licensing facts plus the screenshot state of the Windows Activation Status target (shared coverage).</summary>
    public ActivationReview Licensing(InspectionSnapshot report)
    {
        var review=ActivationReview.Read(Data("Windows"),
            report.Evidence.LastOrDefault(e=>e.Retain && e.Category=="Windows Activation" && e.Kind=="GenuineWindowsUtility")?.IdentityProof);
        var target=InspectionEvidencePlan.Create(observations).FirstOrDefault(t=>t.Category=="Windows Activation");
        return target is null ? review : review with{ScreenshotState=EvidenceCoverage.ForReport([target],report.Evidence,report.CaptureOutcomes)[0].State};
    }
    public static string Safe(string value)
    {
        var clean=Regex.Replace(value.Trim(),@"\s+"," ");
        return clean.Length is 0 or >140 || Regex.IsMatch(clean,@"(?i)[@\\/:=<>]|[0-9a-f]{16,}|\b(?:[a-z0-9]{5}-){4}[a-z0-9]{5}\b|[a-f0-9]{8}-[a-f0-9]{4}-|\b(serial|uuid|tenant|account|product key|password)\b")?"Unknown":clean;
    }
    /// <summary>Alpha 5.1: app-composed evidence explanations and failure reasons for shareable text. Paths, e-mail
    /// addresses, GUIDs, long hex runs, product-key shapes and identity words are removed token by token; the rest
    /// (including ":" in a sentence) is kept, then the text is bounded.</summary>
    public static string SafeDetail(string value)
    {
        var clean=Regex.Replace(value.Trim(),@"\s+"," ");
        clean=Regex.Replace(clean,@"(?i)[a-z]:\\\S*|\\\\\S+|\S+@\S+|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b[0-9a-f]{16,}\b|\b(?:[a-z0-9]{5}-){4}[a-z0-9]{5}\b","[removed]");
        clean=Regex.Replace(clean,@"(?i)\b(serial|uuid|tenant|account|product key|password)\b\s*\S*","[removed]");
        return clean.Length==0?"Unknown":clean.Length>260?Shorten(clean,257):clean;
    }
    // Alpha 5.3: a long explanation ends at its last whole sentence (or word) instead of mid-word.
    private static string Shorten(string text,int limit)
    {
        var head=text[..limit];
        var sentence=head.LastIndexOf(". ",StringComparison.Ordinal);
        if(sentence>=limit/2)return head[..(sentence+1)]+" …";
        var word=head.LastIndexOf(' ');
        return (word>=limit/2?head[..word]:head)+"…";
    }
    public static string SafeCpu(string name)=>Safe(Regex.Replace(name,@"(?i)\s+@\s*\d+(?:[.,]\d+)?\s*(?:GHz|MHz)\s*$",""));
    // Alpha 4.8 (A2): Windows reports exactly one active display, it is the built-in panel, and its native adapter
    // and desktop mode match this adapter's current mode. Anything else stays "unverified".
    public static bool PanelAssociated(JsonElement graphics,JsonElement adapter)
    {
        var native=Rows(graphics,"NativeDisplays").Where(d=>Number(d,"GdiNumber")>0).ToArray();
        var active=Rows(graphics,"Adapters").Count(a=>Number(a,"CurrentHorizontalResolution")>0 && Number(a,"CurrentVerticalResolution")>0);
        if(native.Length!=1 || active!=1 || !string.Equals(Text(native[0],"Internal"),"True",StringComparison.OrdinalIgnoreCase))return false;
        var d=native[0];
        return Number(d,"Width")==Number(adapter,"CurrentHorizontalResolution") && Number(d,"Height")==Number(adapter,"CurrentVerticalResolution") &&
            Text(d,"Adapter").Length>0 && Evidence.InspectionEvidencePlan.Normalize(Text(d,"Adapter"))==Evidence.InspectionEvidencePlan.Normalize(Text(adapter,"Name"));
    }

    // Alpha 4.8 (A1): SMBIOS reports one Type 17 entry per memory device, and soldered (memory-down) designs often
    // report one entry per package or channel. Removable modules are counted only for DIMM/SO-DIMM form factors.
    public sealed record MemoryLayoutInfo(int Entries,int Removable,int Onboard,int Unverified,string Headline,string[] Lines);
    public static MemoryLayoutInfo MemoryLayout(JsonElement[] modules)
    {
        static string Kind(long type)=>type switch {24=>"DDR3",26=>"DDR4",27=>"LPDDR",28=>"LPDDR2",29=>"LPDDR3",30=>"LPDDR4",34=>"DDR5",35=>"LPDDR5",_=>"type unknown"};
        static long Speed(JsonElement m){var s=Number(m,"ConfiguredClockSpeed");return s>0?s:Number(m,"Speed");}
        static string Class(JsonElement m)
        {
            var form=Number(m,"FormFactor");var type=Number(m,"SMBIOSMemoryType");
            bool lowPower=type is 27 or 28 or 29 or 30 or 35;
            bool boardLocator=System.Text.RegularExpressions.Regex.IsMatch(Text(m,"DeviceLocator"),@"(?i)mother ?board|on-?board|system ?board|soldered|planar|memory ?down");
            if(form is 8 or 12 && !lowPower)return "Removable";
            if(form==11 || lowPower || boardLocator)return "Onboard";
            return "Unverified";
        }
        static string Size(long bytes)=>bytes>0?$"{bytes/1073741824d:0.##} GB":"Capacity unknown";
        var classes=modules.Select(m=>(Module:m,Class:Class(m))).ToArray();
        int removable=classes.Count(c=>c.Class=="Removable"),onboard=classes.Count(c=>c.Class=="Onboard"),unverified=classes.Count(c=>c.Class=="Unverified");
        var lines=new List<string>();
        // Alpha 5.4: the speed is the value Windows reports (Win32_PhysicalMemory, in MHz; Task Manager shows the same number
        // as "Speed: N MHz"). Older firmware reports the memory clock (HP 15, DDR3: 800), newer firmware the transfer rate,
        // so the report never relabels it as MT/s.
        static string SpeedText(long s)=>s>0?$"{s} MHz (as reported by Windows)":"speed unknown";
        // Onboard memory is one soldered bank per type and speed, never a list of sticks.
        foreach(var bank in classes.Where(c=>c.Class=="Onboard").GroupBy(c=>(Kind(Number(c.Module,"SMBIOSMemoryType")),Speed(c.Module))))
        {
            var bytes=bank.Sum(c=>Number(c.Module,"Capacity"));
            lines.Add($"  {Size(bytes)} {bank.Key.Item1} {SpeedText(bank.Key.Item2)} onboard (soldered, {bank.Count()} SMBIOS {(bank.Count()==1?"entry":"entries")})");
        }
        foreach(var c in classes.Where(c=>c.Class!="Onboard"))
        {
            var speed=Speed(c.Module);
            lines.Add($"  {Size(Number(c.Module,"Capacity"))} {Kind(Number(c.Module,"SMBIOSMemoryType"))} {SpeedText(speed)}"+
                (c.Class=="Removable"?(Number(c.Module,"FormFactor")==12?" SO-DIMM":" DIMM"):" (form factor not reported)"));
        }
        string Plural(int n,string one)=>n==1?$"1 {one}":$"{n} {one}s";
        var headline=modules.Length==0?"memory layout not reported":
            onboard>0 && removable==0 && unverified==0?"onboard (soldered) memory, no removable modules reported":
            removable>0 && onboard==0 && unverified==0?Plural(removable,"removable module"):
            removable>0 && onboard>0 && unverified==0?Plural(removable,"removable module")+" plus onboard memory":
            $"{modules.Length} SMBIOS memory {(modules.Length==1?"entry":"entries")}, removable modules unverified";
        return new(modules.Length,removable,onboard,unverified,headline,lines.ToArray());
    }

    public string Summary(InspectionSnapshot report)
    {
        List<string> lines=["COMPUTER INSPECTION  |  Reported values for listing review",Safe(Model),Type,Status];
        foreach(var cpu in Rows(Data("Cpu"),"Processors"))
            lines.Add($"{SafeCpu(Text(cpu,"Name"))}  |  {Safe(Text(cpu,"NumberOfCores"))} cores, {Safe(Text(cpu,"NumberOfLogicalProcessors"))} threads");
        var ram=Data("Memory");
        var total=Number(ram,"InstalledBytes");
        var layout=MemoryLayout(Rows(ram,"Modules"));
        lines.Add((total>0?$"{total/1073741824d:0.##} GB RAM":"RAM capacity unavailable")+"  |  "+layout.Headline);
        lines.AddRange(layout.Lines);
        var inventory=Rows(Data("Storage"),"Inventory").Where(d=>Text(d,"Classification")=="Internal").ToArray();
        if(inventory.Length==0)lines.Add("Internal storage discovery incomplete");
        foreach(var disk in inventory)
            lines.Add($"Internal drive  |  {Safe(Text(disk,"Model"))}  {Safe(Text(disk,"Interface"))}  {Safe(Text(disk,"StorageType"))}  "+(Number(disk,"CapacityBytes")>0?$"{Number(disk,"CapacityBytes")/1e9:0.#} GB":"capacity unknown"));
        var targets=InspectionEvidencePlan.Create(report.Collectors);
        var g=Data("Graphics");
        var adapterRows=Rows(g,"Adapters").Concat(Rows(g,"PnpAdapters")).ToArray();
        foreach(var gpu in targets.Where(t=>t.Category=="GPU")){
            // Alpha 5.0: a generic driver adds its hardware ID and driver lines; vendor drivers keep one line.
            var row=adapterRows.FirstOrDefault(a=>Text(a,"Name")==gpu.Label && Text(a,"PNPDeviceID").Length>0);
            lines.AddRange(row.ValueKind==JsonValueKind.Object?GraphicsIdentity.Describe(row):["GPU  |  "+Safe(gpu.Label)]);
        }
        bool generic=GraphicsIdentity.GenericDriverPresent(g);
        foreach(var display in Rows(g,"Connections"))
            lines.Add(GraphicsIdentity.Connection(Text(display,"VideoOutputTechnology"),generic,Type));
        foreach(var adapter in Rows(g,"Adapters").Where(a=>Number(a,"CurrentHorizontalResolution")>0 && Number(a,"CurrentVerticalResolution")>0)){
            var hz=Number(adapter,"CurrentRefreshRate");
            var association=!GraphicsIdentity.PanelClaimAllowed(g,Type)?" (connected display; built-in panel not claimed for this driver or computer type)":
                PanelAssociated(g,adapter)?" (built-in panel, native display identity matched)":" (panel association unverified)";
            lines.Add($"Observed desktop mode  |  {Number(adapter,"CurrentHorizontalResolution")} x {Number(adapter,"CurrentVerticalResolution")}"+
                (hz is >1 and <10000?$" at {hz} Hz":"")+association);
        }
        lines.Add("Battery  |  "+BatteryLabel);
        var batteryAttempt=report.CaptureOutcomes?.LastOrDefault(o=>o.Category=="Battery");
        if(batteryAttempt is {Status:"Failed" or "Timeout"})lines.Add(BatteryEvidenceStatus(batteryAttempt));
        if(report.Corrections?.LastOrDefault(c=>c.Category=="Battery" && c.Field==PowerObservation)?.CorrectedValue==PowerLost)
            lines.Add("Technician observed  |  "+PowerLost);
        foreach(var battery in Rows(Field(Data("Battery"),"NativeReport"),"Batteries")){
            var design=Number(battery,"DesignCapacityMWh");var full=Number(battery,"FullChargeCapacityMWh");var cycles=Number(battery,"CycleCount");
            if(ValidCapacity(battery) && Battery!="Conflicting"){
                lines.Add($"Design {design} mWh, full {full} mWh, calculated health {CapacityRatio(battery)}");
                if(GaugeCaveat(battery) is string caveat)lines.Add("Battery note  |  "+caveat);
            }
            lines.Add(cycles is >0 and <4294967295?$"{cycles} cycles":"Cycle count unavailable");
        }
        var win=Data("Windows"); var os=Field(win,"OS");var release=Field(win,"ReleaseInfo");
        lines.Add($"{Safe(Text(os,"Caption"))} {Safe(Text(release,"DisplayVersion"))} build {Safe(Text(os,"BuildNumber"))}."+Safe(Text(release,"UBR")));
        var review=Licensing(report);
        // Alpha 5.1/5.2: one line per separately verified licensing fact, led by the Windows Activation Status headline
        // (licensing result and screenshot result side by side). Replaces the three overlapping 5.1 summary lines.
        lines.AddRange(review.Lines());
        lines.Add("License note  |  Key presence alone does not establish activation, ownership or transferability.");
        var native=report.NativeArtifacts?.LastOrDefault(a=>a.Category=="Remote Management" && a.Name=="dsregcmd-status.txt");
        var facts=RegistrationSummary.Read(native?.Bytes,false);
        foreach(var fact in facts.Where(f=>f.State is "YES" or "NO" && !f.Field.StartsWith("Command") && !f.Field.StartsWith("Genuine")))
            lines.Add(fact.Field+"  |  "+fact.State+(fact.State=="YES"?" — review registration":""));
        lines.Add("Query context  |  "+facts.First(f=>f.Field=="Actual execution context").Value);
        lines.Add("Original interactive user, cloud Autopilot and actual MDM enrollment NOT VERIFIED.");
        var kept=report.Evidence.Where(e=>e.Retain).ToArray();
        lines.Add($"{kept.Length} images included. {targets.Length} planned targets.");
        // Alpha 5.1: one shared state per target; primary and alternative coverage stay separate.
        var coverage=EvidenceCoverage.ForReport(targets,report.Evidence,report.CaptureOutcomes);
        lines.Add("Evidence coverage  |  "+EvidenceCoverage.Summary(coverage));
        foreach(var row in coverage.Where(r=>r.State!="Captured"))
            lines.Add(Safe(row.Label)+" — "+row.State+"  |  "+SafeDetail(row.Detail));
        foreach(var result in report.Collectors.Where(r=>r.Status!="Complete"))lines.Add(Safe(result.Collector)+"  |  "+Safe(result.Status));
        if(!Rows(Data("Cpu"),"Processors").Any())lines.Add("Processor unavailable");
        if(!Rows(g,"Connections").Any())lines.Add("Built-in versus external display unverified");
        if(!targets.Any(t=>t.Category=="GPU"))lines.Add("GPU coverage unverified");
        lines.Add("Review corrections, missing details and screenshots before listing. Functional condition untested.");
        return string.Join(Environment.NewLine,lines);
    }
}
