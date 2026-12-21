namespace LaptopSpecs.Core.Diagnostics;

/// <summary>
/// Alpha 5.3: orders the start of automatic discovery on slow removable media. On the Intel NUC (Windows 10, FAT32 USB)
/// the first collector hosts did not start their scripts until the recovery manifest and the first timeline append had
/// finished, 16.7 s later (5 of 5 runs: 5a0000000002, 5a0000000003, 5a0000000004, 5a0000000005, 5a0000000006).
/// These two writes now wait until every first-wave host has read its scripts or finished, bounded. Nothing is skipped:
/// the manifest and the events are written exactly as before, only later.
/// </summary>
public sealed class MediaWriteGate
{
    public static readonly TimeSpan Bound=TimeSpan.FromSeconds(5);
    private readonly TaskCompletionSource ready=new(TaskCreationOptions.RunContinuationsAsynchronously);
    private int signaled;
    public MediaWriteGate(int expected)
    {
        Expected=Math.Max(0,expected);
        if(Expected==0)ready.TrySetResult();
    }
    public int Expected {get;}
    public int Signaled=>Volatile.Read(ref signaled);
    /// <summary>Each collector calls the returned action when its libraries load and again when it ends; it counts once.</summary>
    public Action Participant()
    {
        int done=0;
        return ()=>{ if(Interlocked.Exchange(ref done,1)==0 && Interlocked.Increment(ref signaled)>=Expected)ready.TrySetResult(); };
    }
    /// <summary>True when every expected host signaled; false when the bound was reached first.</summary>
    public async Task<bool> WaitAsync(TimeSpan bound)
    {
        var winner=await Task.WhenAny(ready.Task,Task.Delay(bound)).ConfigureAwait(false);
        return winner==ready.Task;
    }
    public string Describe(bool opened,double seconds)=>opened
        ?$"{Signaled}/{Expected} first-wave collector hosts had read their scripts or finished after {seconds:0.00}s"
        :$"bound {Bound.TotalSeconds:0} s reached with {Signaled}/{Expected} first-wave collector hosts ready";
}
