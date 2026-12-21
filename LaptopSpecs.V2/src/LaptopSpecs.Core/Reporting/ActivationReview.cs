using System.Text.Json;
using static LaptopSpecs.Core.Reporting.ComputerProfile;

namespace LaptopSpecs.Core.Reporting;

/// <summary>
/// Alpha 5.1: licensing is reported as separate verified facts. Activation, expiration, embedded OEM key presence,
/// firmware key query outcome, channel and activation method come from different sources and are never inferred from
/// one another. Only presence of an OEM key is ever known here; no key value reaches this type.
/// </summary>
public sealed record ActivationReview(string Edition,string Licensing,string EmbeddedOemKey,string Settings,string Comparison,
    string Activation="Unknown",string Expiration="Unverified",string FirmwareKeyQuery="Not reported",string Channel="channel unknown",
    string ActivationMethod="Not shown",string Evidence="No Activation screenshot",string ScreenshotState="Not recorded")
{
    /// <summary>Alpha 5.2: user-facing name of the category (internal id stays "Windows Activation").</summary>
    public const string DisplayName="Windows Activation Status";

    /// <summary>Alpha 5.2: the licensing result and the screenshot result side by side, never merged. A screenshot failure
    /// does not make a verified licensing result unknown, and a licensing result never stands in for a screenshot.</summary>
    public string Status
    {
        get
        {
            var shot=ScreenshotState switch {
                "Captured"=>"Primary evidence captured",
                "Alternative Evidence"=>"Alternative evidence captured",
                "Capture Failed"=>"Screenshot capture failed",
                "Excluded"=>"Screenshot excluded from this report",
                "Requires Verification"=>"Screenshot requires verification",
                "Capturing"=>"Screenshot in progress",
                _=>"No screenshot recorded"};
            if(Activation is "Activated" or "Not activated")return Activation+" — "+shot;
            if(Activation.Contains("licensing service unverified"))return Activation+" — "+shot+" · Requires verification";
            return ScreenshotState is "Captured" or "Alternative Evidence"
                ? "Activation status unknown from the licensing query — "+shot+" · Requires verification"
                : "Activation status unknown — Requires verification";
        }
    }

    /// <summary>One labelled line per fact, in the order a listing reviewer reads them.</summary>
    public string[] Lines()=>[
        DisplayName+"  |  "+Status,
        "Activation  |  "+Activation,
        "Licensing State  |  "+(Licensing.EndsWith(", "+Channel)?Licensing[..^(Channel.Length+2)]:Licensing),
        "Activation Expiration  |  "+Expiration,
        "Embedded OEM Product Key  |  "+EmbeddedOemKey,
        "Firmware Key Query  |  "+FirmwareKeyQuery,
        "Licensing Channel  |  "+Channel,
        "Activation Method (Settings)  |  "+ActivationMethod,
        "Screenshot Evidence  |  "+Evidence,
        "Licensing Comparison  |  "+Comparison];

    /// <summary>Combines the collector's presence value with its query outcome. A failed query is never "Not detected".</summary>
    public static (string Key,string Query) OemState(string presence,string query)=>(presence,query) switch {
        ("Detected",_)=>("Detected","Completed successfully"),
        ("Not detected",_)=>("Not detected","Completed successfully"),
        (_,"Failed")=>("Query failed","Failed; presence unknown"),
        (_,"Timed out")=>("Query failed","Timed out; presence unknown"),
        (_,"Property unavailable")=>("Unknown","Completed; firmware key property not reported by Windows"),
        _=>("Unknown","Not reported")};

    public string Finding=>Comparison.Contains("differ") ? "Conflict — review required" :
        Licensing.StartsWith("Unknown") && Settings=="Not active" ? "Not activated in Settings. Licensing unverified" :
        Licensing.StartsWith("Unknown") && Settings=="Active" ? "Active in Settings. Licensing unverified" : Licensing;

    public static ActivationReview Read(JsonElement windows,string? proof)
    {
        var edition=Safe(Text(Field(windows,"OS"),"Caption"));
        var rows=Rows(windows,"Activation");
        var item=rows.Length==1?rows[0]:default;
        var status=Text(item,"LicenseStatus");
        var family=Text(item,"Edition");
        if(family.Length>0 && !family.Equals(Text(Field(windows,"ReleaseInfo"),"EditionID"),StringComparison.OrdinalIgnoreCase))
            status="";
        var channel=Text(item,"Channel") switch {
            "KMS"=>"Volume (KMS)", "MAK"=>"Volume (MAK)", "Volume"=>"Volume", "Retail"=>"Retail","OEM"=>"OEM",_=>"channel unknown"};
        var timed=uint.TryParse(Text(item,"RemainingMinutes"),out var minutes);
        var label=status switch {
            "0"=>"Not activated (unlicensed)",
            "1" when timed && minutes>0=>$"Activated with expiration ({minutes} minutes remaining at query)",
            "1" when timed && minutes==0 && Text(item,"Channel")!="KMS"=>"Permanently activated",
            "1"=>"Activated (expiration unverified)",
            "2"=>"Initial grace period", "3"=>"Additional grace period (out of tolerance)",
            "4"=>"Non-genuine grace period", "5"=>"Notification mode (not activated)", "6"=>"Extended grace period",
            _ when rows.Length>1 || Text(item,"Selection")=="Ambiguous"=>"Unknown (multiple matching products)",
            _=>"Unknown (licensing unavailable or no unique installed edition)"};
        var presence=Text(windows,"EmbeddedOemKey");
        // Before 5.1 the collector reported no query outcome: keep its historical label for those reports.
        var queryReported=Field(windows,"EmbeddedOemKeyQuery").ValueKind==JsonValueKind.String;
        var (oem,oemQuery)=OemState(presence,Text(windows,"EmbeddedOemKeyQuery"));
        if(!queryReported && oem=="Unknown")oem="Unable to determine";
        var state="Unverified";var method="Not shown";var rendered=(bool?)null;
        LicensingDialog.Reading? dialog=null;
        try {
            using var doc=JsonDocument.Parse(proof??"{}");
            // Alpha 5.2: alternative evidence from the read-only slmgr /xpr dialog.
            if(Text(doc.RootElement,"AlternativeSource")==LaptopSpecs.Core.Evidence.HybridEvidenceRunner.LicensingDialogSource)
                dialog=LicensingDialog.Classify(Text(Field(doc.RootElement,"AlternativeProof"),"Message"));
            var visible=Text(doc.RootElement,"ActivationState");
            if(visible is "Active" or "Not active")state=visible;
            var crop=Field(doc.RootElement,"PrivacyCrop");
            if(Text(crop,"LicenseMethod") is "Digital license" or "Product key" or "Organization activation service")method=Text(crop,"LicenseMethod");
            var paint=Field(Field(doc.RootElement,"RenderedStatus"),"Rendered");
            if(paint.ValueKind is JsonValueKind.True or JsonValueKind.False)rendered=paint.GetBoolean();
        } catch(JsonException){}
        var activation=status switch {
            "1"=>"Activated",
            "0" or "2" or "3" or "4" or "5" or "6"=>"Not activated",
            _=>"Unknown"};
        if(label.StartsWith("Unknown") && state!="Unverified")activation=state=="Active"?"Active in Settings; licensing service unverified":"Not active in Settings; licensing service unverified";
        if(label.StartsWith("Unknown") && dialog is not null)activation=dialog.Activation+" in the licensing dialog; licensing service unverified";
        var expiration=status switch {
            "1" when timed && minutes>0=>$"Expires ({minutes} minutes remaining at query)",
            "1" when timed && minutes==0 && Text(item,"Channel")!="KMS"=>"None (permanent)",
            "1"=>"Unverified",
            "2" or "3" or "4" or "6" when timed && minutes>0=>$"Grace period ends ({minutes} minutes remaining at query)",
            "0" or "2" or "3" or "4" or "5" or "6"=>"Not applicable",
            _=>"Unverified"};
        var evidence=proof is null?"No Activation screenshot":
            dialog is not null?"Alternative evidence — Windows licensing dialog (slmgr /xpr): "+dialog.Status:
            rendered==true?"Settings Activation screenshot; status rows verified as painted":
            rendered==false?"Settings Activation screenshot did not show the status; not usable as evidence":
            "Settings Activation page read through UI Automation; screenshot content not verified";
        var comparison=dialog is not null ? (label.StartsWith("Unknown") ? "Comparison not verified" :
                dialog.LicenseStatus==-1 ? (status is "2" or "3" or "4" or "6" ? "Licensing dialog and licensing service agree" : "Licensing dialog and licensing service differ — review required") :
                dialog.LicenseStatus.ToString()==status ? "Licensing dialog and licensing service agree" : "Licensing dialog and licensing service differ — review required") :
            state=="Unverified" || label.StartsWith("Unknown") ? "Comparison not verified" :
            (state=="Active")==(status=="1") ? "Settings and licensing agree" : "Settings and licensing differ — review required";
        return new(edition,label+", "+channel,oem,state,comparison,activation,expiration,oemQuery,channel,method,evidence);
    }
}

/// <summary>Alpha 5.2: the Windows Script Host message of slmgr.vbs /xpr (its en-US resource strings). Mirrors
/// Get-LicensingDialogFacts52 in the worker; anything else is not accepted as evidence.</summary>
public static class LicensingDialog
{
    public sealed record Reading(string Message,string Status,string Activation,int LicenseStatus);
    private static readonly (string Pattern,string Status,string Activation,int Code)[] Known=[
        (@"^The machine is permanently activated\.$","Permanently activated","Activated",1),
        (@"^(?:Volume|Timebased|Automatic VM) activation will expire .{4,40}$","Activated with expiration","Activated",1),
        (@"^Windows is in Notification mode$","Not activated (notification mode)","Not activated",5),
        (@"^(?:Initial|Additional|Non-genuine|Extended) grace period ends .{4,40}$","Not activated (grace period)","Not activated",-1),
        (@"^Unlicensed$","Not activated (unlicensed)","Not activated",0)];
    public static bool IsPrivate(string? text)=>System.Text.RegularExpressions.Regex.IsMatch(text??"",
        @"(?i)(?:[A-Z0-9]{5}-){4}[A-Z0-9]{5}|\b[A-Z0-9]{25}\b|\b\d{5}-\d{5}-\d{5}-[A-Z0-9]{5}\b|partial product key|installation id|product key channel|[\w.+-]+@[\w.-]+\.[a-zA-Z]{2,}");
    public static Reading? Classify(string? message)
    {
        var text=System.Text.RegularExpressions.Regex.Replace(message??"",@"\s+"," ").Trim();
        if(text.Length==0 || IsPrivate(text))return null;
        foreach(var k in Known)
            if(System.Text.RegularExpressions.Regex.IsMatch(text,k.Pattern))return new(text,k.Status,k.Activation,k.Code);
        return null;
    }
}
