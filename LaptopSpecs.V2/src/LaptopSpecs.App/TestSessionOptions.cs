using System.Text.RegularExpressions;

namespace LaptopSpecs.App;

/// <summary>Explicit, local development consent. Never inferred from a saved report or workplace startup.</summary>
public sealed record TestSessionOptions(string Root, string Pipe, string Token, int ControllerPid)
{
    public static TestSessionOptions? Parse(string[] args)
    {
        if (!args.Contains("--test-session"))
        {
            if (args.Any(a=>a is "--authorize-private-staging" or "--automation-pipe" or "--automation-token" or "--session-root" or "--automation-controller"))
                throw new ArgumentException("Automation options require an explicit --test-session.");
            return null;
        }
        if (!args.Contains("--authorize-private-staging")) throw new ArgumentException("Test sessions require explicit private staging and local evidence review authorization.");
        string Value(string flag) { var i=Array.IndexOf(args,flag); if(i<0 || i+1>=args.Length || args[i+1].StartsWith("--"))throw new ArgumentException("Missing "+flag); return args[i+1]; }
        var pipe=Value("--automation-pipe"); var token=Value("--automation-token");
        if(!Regex.IsMatch(pipe,"^LaptopSpecsTest-[a-f0-9]{32}$") || !Regex.IsMatch(token,"^[a-f0-9]{64}$"))throw new ArgumentException("Use random test pipe and 256-bit token.");
        var root=Path.GetFullPath(Value("--session-root"));
        // A new root prevents recovery or alteration of an existing real inspection.
        if(Directory.Exists(root) || File.Exists(root))throw new IOException("Test session directory must be new.");
        if(!int.TryParse(Value("--automation-controller"),out var pid) || pid<=0)throw new ArgumentException("A live controller PID is required.");
        return new(root,pipe,token,pid);
    }
}
