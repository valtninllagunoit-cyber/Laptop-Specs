using System.Text.Json;

namespace LaptopSpecs.Core.Diagnostics;

// Alpha 5.4: HP 15 notebook, Windows 10 19045 (5a0000000001). Storage attempt 2 returned Partial with both disks
// "Requires Verification" (the launch-disk providers timed out). The technician's Retry Storage (attempt 3) also returned
// Partial but resolved disk 0 as Internal and the USB as the inspection media. Equal status ranks kept attempt 2, so the
// report said "Internal storage discovery incomplete" and no Storage screenshot was planned. A retry with the same status
// now replaces the earlier observations only when it resolves strictly more storage devices and loses none.
public static class CollectorPreference
{
    public static int Rank(string status)=>status switch {"Complete"=>2,"Partial"=>1,_=>0};

    static readonly string[] Resolved=["Internal","External","Virtual"];

    public static (int Rows,int Resolved) StorageResolution(CollectorResult result)
    {
        if(result.Observations.ValueKind!=JsonValueKind.Object ||
           !result.Observations.TryGetProperty("Inventory",out var inventory) || inventory.ValueKind!=JsonValueKind.Array)return (0,0);
        int rows=0,resolved=0;
        foreach(var disk in inventory.EnumerateArray()){
            if(disk.ValueKind!=JsonValueKind.Object)continue;
            rows++;
            if(disk.TryGetProperty("Classification",out var c) && c.ValueKind==JsonValueKind.String && Resolved.Contains(c.GetString()))resolved++;
        }
        return (rows,resolved);
    }

    // True when the retry should replace the previous observations.
    public static bool RetryReplaces(CollectorResult retry,CollectorResult previous)
    {
        if(retry.Status=="Complete" || Rank(retry.Status)>Rank(previous.Status))return true;
        if(Rank(retry.Status)<Rank(previous.Status) || retry.Collector!="Storage" || previous.Collector!="Storage")return false;
        var now=StorageResolution(retry);var before=StorageResolution(previous);
        return now.Resolved>before.Resolved && now.Rows>=before.Rows;
    }
}
