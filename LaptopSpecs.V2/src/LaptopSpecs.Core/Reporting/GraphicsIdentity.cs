using System.Text.Json;
using System.Text.RegularExpressions;

namespace LaptopSpecs.Core.Reporting;

// Alpha 5.0: separates what Windows reports for graphics into the installed driver, the hardware identity and the
// display connection, so a generic driver is never mistaken for the hardware model or for a built-in panel.
// Intel NUC7i7BNH, 2026-12-18: Windows 10 used "Microsoft Basic Display Adapter" (provider "(Standard display types)")
// for PCI\VEN_8086&DEV_5927, and that generic driver reported every output, including an external Dell monitor, as
// internal. The expected Intel model is never inferred from the processor; only the PCI vendor/device IDs are shown.
public static class GraphicsIdentity
{
    public static bool IsGenericDriver(string adapterName)=>
        Regex.IsMatch(adapterName.Trim(),@"^Microsoft Basic Display Adapter$",RegexOptions.IgnoreCase);
    public static bool GenericDriverPresent(JsonElement graphics)=>
        ComputerProfile.Rows(graphics,"Adapters").Concat(ComputerProfile.Rows(graphics,"PnpAdapters"))
            .Any(a=>IsGenericDriver(ComputerProfile.Text(a,"Name")));
    // Only the vendor and device IDs. The instance path after them can carry board-specific identifiers.
    public static (string Vendor,string Device)? PciIds(string pnpDeviceId)=>
        Regex.Match(pnpDeviceId??"",@"^PCI\\VEN_([0-9A-F]{4})&DEV_([0-9A-F]{4})",RegexOptions.IgnoreCase) is {Success:true} m
            ? (m.Groups[1].Value.ToUpperInvariant(),m.Groups[2].Value.ToUpperInvariant()) : null;
    public static string VendorName(string vendorId)=>vendorId.ToUpperInvariant() switch {
        "8086"=>"Intel","10DE"=>"NVIDIA","1002"=>"AMD","1414"=>"Microsoft","15AD"=>"VMware","80EE"=>"VirtualBox","1AB8"=>"Parallels",
        "5333"=>"S3","102B"=>"Matrox","1A03"=>"ASPEED",_=>"vendor not in local list"};
    // Report lines for one adapter row. Non-generic drivers keep the existing single "GPU | name" line.
    public static string[] Describe(JsonElement adapter)
    {
        var name=ComputerProfile.Safe(ComputerProfile.Text(adapter,"Name"));
        if(!IsGenericDriver(ComputerProfile.Text(adapter,"Name")))return ["GPU  |  "+name];
        var lines=new List<string>{"GPU  |  "+name+" (generic Windows driver; no vendor graphics driver installed)"};
        if(PciIds(ComputerProfile.Text(adapter,"PNPDeviceID")) is {} ids)
            lines.Add($"Graphics hardware ID  |  PCI vendor {ids.Vendor} ({VendorName(ids.Vendor)}), device {ids.Device} · model not verified by a vendor driver");
        else lines.Add("Graphics hardware ID  |  not reported · model not verified");
        var version=ComputerProfile.Safe(ComputerProfile.Text(adapter,"DriverVersion"));
        if(version!="Unknown")lines.Add("Installed display driver  |  Microsoft generic driver "+version);
        return lines.ToArray();
    }
    // Connection wording. A generic driver's "internal" output type and a desktop's built-in report stay unverified.
    public static string Connection(string videoOutputTechnology,bool genericDriver,string computerType)
    {
        bool builtIn=videoOutputTechnology is "2147483648" or "-2147483648" or "6" or "11" or "13";
        if(videoOutputTechnology is "" or "-1" or "4294967295")return "Display connection unknown";
        if(builtIn && genericDriver)return "Display connection type unknown (the generic display driver reports every output as built-in)";
        if(builtIn && computerType is "Desktop" or "Mini PC" or "Workstation")return "Built-in connection reported by Windows (unexpected for a "+computerType.ToLowerInvariant()+"; unverified)";
        return builtIn?"Built-in display connection reported":"External display connection, exclude from computer listing";
    }
    public static bool PanelClaimAllowed(JsonElement graphics,string computerType)=>
        !GenericDriverPresent(graphics) && computerType is not ("Desktop" or "Mini PC" or "Workstation");
}
