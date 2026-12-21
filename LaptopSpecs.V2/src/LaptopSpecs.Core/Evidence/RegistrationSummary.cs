using System.Text.Json;
using System.Text.RegularExpressions;

namespace LaptopSpecs.Core.Evidence;

public sealed record RegistrationFact(string Field,string Value,string State);
public static class RegistrationSummary
{
    public static RegistrationFact[] Read(byte[]? native,bool verifiedImage)
    {
        string text="",context="NOT VERIFIED: no verified command execution context",execution="NOT AVAILABLE";
        var ok=false;
        if(native is not null) try {
            using var doc=JsonDocument.Parse(native);var p=doc.RootElement;
            text=p.TryGetProperty("Text",out var t)&&t.ValueKind==JsonValueKind.String?t.GetString()??"":"";
            if(p.TryGetProperty("ExitCode",out var e)&&e.TryGetInt32(out var code)) {ok=code==0&&!string.IsNullOrWhiteSpace(text);execution=ok?"YES":"QUERY FAILED";}
            if(p.TryGetProperty("Privilege",out var privilege)&&privilege.ValueKind==JsonValueKind.Object&&privilege.TryGetProperty("ExecutionContext",out var c))
                context=c.GetString() switch {"LocalSystem"=>"LocalSystem token", "Elevated user" or "Elevated application account"=>"Elevated application account", "Interactive user token" or "Application user token"=>"Application user token",_=>"NOT VERIFIED: unrecognized execution context"};
        } catch(Exception e) when(e is JsonException or InvalidOperationException) {execution="QUERY FAILED";}
        var values=new Dictionary<(string Section,string Key),List<string>>();string section="";
        if(ok) foreach(var line in text.Replace("\r","").Split('\n')) {
            var heading=Regex.Match(line,@"^\s*\|\s*(.+?)\s*\|\s*$");
            if(heading.Success){section=heading.Groups[1].Value;continue;}
            var field=Regex.Match(line,@"^\s*([A-Za-z][A-Za-z0-9 ]*)\s*:\s*(.*?)\s*$");
            if(!field.Success)continue;
            var key=(section,field.Groups[1].Value.Trim());if(!values.TryGetValue(key,out var list))values[key]=list=[];list.Add(field.Groups[2].Value.Trim());
        }
        var facts=new List<RegistrationFact>();
        void Add(string label,string s,string key,bool count=false,bool organizational=false) {
            var state=ok?"NOT AVAILABLE":execution=="QUERY FAILED"?"QUERY FAILED":"NOT AVAILABLE";string value=state;
            if(ok&&values.TryGetValue((s,key),out var list)) {
                var distinct=list.Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
                if(distinct.Length!=1){state=value="NOT VERIFIED";}
                else if(count&&int.TryParse(distinct[0],out var n)&&n>=0){value=n.ToString();state="YES";if(n>0) value+=" — organizational registration indicator; technician review required";}
                else if(!count&&distinct[0] is "YES" or "NO"){state=value=distinct[0];if(state=="YES"&&organizational)value+=" — registration indicator; review required; not MDM enrollment proof";}
                else if(distinct[0].Length>0){state=value="NOT VERIFIED";}
            }
            facts.Add(new(label,value,state));
        }
        Add("Microsoft Entra / Azure AD joined","Device State","AzureAdJoined",organizational:true);
        Add("Enterprise joined","Device State","EnterpriseJoined",organizational:true);
        Add("Domain joined","Device State","DomainJoined",organizational:true);
        Add("Workplace joined (query token)","User State","WorkplaceJoined",organizational:true);
        Add("Work account count (query token)","User State","WorkAccountCount",count:true);
        Add("Azure AD PRT (query token)","SSO State","AzureAdPrt",organizational:true);
        Add("Enterprise PRT (query token)","SSO State","EnterprisePrt",organizational:true);
        facts.Add(new("Command execution: dsregcmd /status",execution,execution));
        facts.Add(new("Actual execution context",context,context.StartsWith("NOT VERIFIED")?"NOT VERIFIED":"REPORTED"));
        facts.Add(new("Original interactive user / unelevated SSO","NOT VERIFIED — inherited token; no authorized user-context verification performed","NOT VERIFIED"));
        facts.Add(new("Genuine console evidence",verifiedImage?"YES — window/page and PNG integrity verified; visual quality requires review":"NOT VERIFIED — no accepted console screenshot",""+(verifiedImage?"YES":"NOT VERIFIED")));
        facts.Add(new("Actual MDM enrollment","NOT VERIFIED — registration indicators alone do not establish enrollment","NOT VERIFIED"));
        facts.Add(new("Cloud Autopilot","NOT VERIFIED — independent authorized check required","NOT VERIFIED"));
        facts.Add(new("Interpretation","Windows Hello and personal Microsoft account configuration are not proof of organizational management","REPORTED"));
        return facts.ToArray();
    }
}
