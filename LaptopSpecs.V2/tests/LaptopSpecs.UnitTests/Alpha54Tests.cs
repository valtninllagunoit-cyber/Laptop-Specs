using System;
using System.IO;
using System.Linq;
using System.Runtime.CompilerServices;
using System.Text.Json;
using LaptopSpecs.Core.Diagnostics;
using LaptopSpecs.Core.Evidence;
using LaptopSpecs.Core.Reporting;
using Xunit;

namespace LaptopSpecs.UnitTests;

// Alpha 5.4 regressions from the Alpha 5.3 workplace run 5a0000000001 (HP 15 notebook, AMD A8-6410, Windows 10 Home 22H2
// 19045, HDD at 100% active time, generic USB 2.0 FAT32 drive). Synthetic fixtures and source contracts only; nothing here
// is a physical result.
public sealed class Alpha54Tests
{
    private static string Repo([CallerFilePath] string file="")=>Path.GetFullPath(Path.Combine(Path.GetDirectoryName(file)!,"..",".."));
    private static string Source(params string[] parts)=>File.ReadAllText(Path.Combine([Repo(),..parts]));
    private static JsonElement Json(string json)=>JsonSerializer.Deserialize<JsonElement>(json);
    private static CollectorResult Storage(string status,params string[] classes)=>new(1,"n","Storage",status,DateTimeOffset.UtcNow,DateTimeOffset.UtcNow,1,true,
        Json("{\"Inventory\":["+string.Join(",",classes.Select((c,i)=>$"{{\"Number\":{i},\"Classification\":\"{c}\"}}"))+"]}"),[],[],Json("{}"));

    // Storage attempt 2 (both disks unresolved) versus the technician's Retry Storage (disk 0 Internal, USB External).
    [Fact]public void StorageRetryThatResolvesMoreDisksReplacesEqualPartial()
    {
        var first=Storage("Partial","Requires Verification","Requires Verification");
        var retry=Storage("Partial","Internal","External");
        Assert.True(CollectorPreference.RetryReplaces(retry,first));
        Assert.False(CollectorPreference.RetryReplaces(first,retry));
        Assert.Equal((2,2),CollectorPreference.StorageResolution(retry));
    }
    [Fact]public void StorageRetryNeverReplacesWithFewerDisksOrLowerStatus()
    {
        var first=Storage("Partial","Internal","Requires Verification");
        Assert.False(CollectorPreference.RetryReplaces(Storage("Partial","Internal"),first));
        Assert.False(CollectorPreference.RetryReplaces(Storage("Partial","Internal","Requires Verification"),first));
        Assert.False(CollectorPreference.RetryReplaces(Storage("Unavailable","Internal","External"),first));
        Assert.True(CollectorPreference.RetryReplaces(Storage("Complete"),first));
    }
    [Fact]public void EqualPartialRetryOfOtherCollectorsStillKeepsTheFirst()
    {
        var a=new CollectorResult(1,"a","Graphics","Partial",DateTimeOffset.UtcNow,DateTimeOffset.UtcNow,1,false,Json("{}"),[],[],Json("{}"));
        Assert.False(CollectorPreference.RetryReplaces(a with {Nonce="b"},a));
        Assert.Contains("CollectorPreference.RetryReplaces(result,previous)",Source("src","LaptopSpecs.App","InspectionViewModel.cs"));
    }

    // Win11 dev-PC winver geometry (UIA, same coordinate space as the window): root top 40, height 529; build line bottom 242;
    // license sentence top 402; owner 442; organization 462. The kept image ends above the license sentence.
    [Fact]public void WinverOwnerBlockIsOmittedAboveTheLicenseSentence()
    {
        var boxes=new WindowsVersionCapture.UiaBox[]{new("Version 26H2 (OS Build 26300.10251)",222,20),
            new("This product is licensed under the <A>Microsoft Software License Terms</A> to:",402,40),
            new("owner@example.com",442,20),new("Org",462,20),new("OK",520,28)};
        var rows=WindowsVersionCapture.OwnerBlockRows(40,529,529,242,boxes,"owner@example.com","Org");
        Assert.Equal(360,rows);
    }
    [Fact]public void WinverOwnerMatchedByRegistryValueWhenTheSentenceIsLocalized()
    {
        var boxes=new WindowsVersionCapture.UiaBox[]{new("Version 22H2 (Build 19045.6466)",120,20),new("Dieses Produkt ist lizenziert für:",300,40),new("Owner Name",340,20)};
        Assert.Equal(338,WindowsVersionCapture.OwnerBlockRows(0,430,430,140,boxes,"Owner Name",""));
        Assert.Null(WindowsVersionCapture.OwnerBlockRows(0,430,430,140,[new("Version 22H2",120,20)],"",null));
    }
    [Fact]public void WinverCropFailsClosedWhenTheOwnerOverlapsTheVersion()
    {
        Assert.Throws<InvalidOperationException>(()=>WindowsVersionCapture.OwnerBlockRows(0,430,430,140,[new("Owner Name",100,20)],"Owner Name",null));
        var source=Source("src","LaptopSpecs.Core","Evidence","WindowsVersionCapture.cs");
        Assert.Contains("RegisteredOwner",source);Assert.Contains("registered owner and organization block omitted for privacy",source);
    }

    // HP 15: Task Manager shows "Speed: 800 MHz" for DDR3; the report said "800 MT/s".
    [Fact]public void MemorySpeedIsLabelledAsWindowsReportsIt()
    {
        var layout=ComputerProfile.MemoryLayout(JsonSerializer.Deserialize<JsonElement[]>("[{\"Capacity\":8589934592,\"SMBIOSMemoryType\":24,\"Speed\":800,\"DeviceLocator\":\"Bottom-Slot 1(left)\",\"FormFactor\":12}]")!);
        Assert.Equal(["  8 GB DDR3 800 MHz (as reported by Windows) SO-DIMM"],layout.Lines);
        Assert.DoesNotContain("MT/s",Source("src","LaptopSpecs.Core","Reporting","ComputerProfile.cs").Replace("as MT/s",""));
    }

    // HP 15: design 22,755 mWh and full 22,755 mWh ("100%") on a 2015 pack whose history drifted.
    [Fact]public void BatteryAtOrAboveDesignCarriesGaugeCaveat()
    {
        Assert.Equal(ComputerProfile.GaugeCaveatText,ComputerProfile.GaugeCaveat(Json("{\"DesignCapacityMWh\":22755,\"FullChargeCapacityMWh\":22755}")));
        Assert.NotNull(ComputerProfile.GaugeCaveat(Json("{\"DesignCapacityMWh\":22511,\"FullChargeCapacityMWh\":23033}")));
        Assert.Null(ComputerProfile.GaugeCaveat(Json("{\"DesignCapacityMWh\":50000,\"FullChargeCapacityMWh\":41000}")));
        Assert.Null(ComputerProfile.GaugeCaveat(Json("{\"DesignCapacityMWh\":0,\"FullChargeCapacityMWh\":41000}")));
        Assert.DoesNotContain("[removed]",ComputerProfile.Safe(ComputerProfile.GaugeCaveatText));
        Assert.Contains("GaugeCaveat(battery)",Source("src","LaptopSpecs.Core","Reporting","InspectionSummary.cs"));
    }

    // HP 15: the System Information value column was fitted before System Summary loaded and every value showed one letter.
    [Fact]public void SystemInformationValueColumnMustBeReadableBeforeCapture()
    {
        var native=Source("scripts","Legacy","Scripts","ScreenshotNative.cs");
        Assert.Contains("public static int ValueColumnWidth(IntPtr window)",native);
        Assert.Contains("0x101d",native);Assert.Contains("0x1004",native);
        var capture=Source("scripts","Legacy","Scripts","ScreenshotCapture.ps1");
        Assert.Contains("[InspectionCapture]::ValueColumnWidth([IntPtr]$Hwnd)",capture);
        Assert.Contains("$valueWidth -lt 100){$ready=$false",capture);
    }

    // HP 15: Get-Disk, Get-PhysicalDisk and Get-Partition timed out at 15-16 s while CIM queries finished in 2-5 s.
    [Fact]public void StorageHasCimFallbacksForDriveTypeAndPartitions()
    {
        var providers=Source("scripts","Collectors","Providers41.ps1");
        Assert.Contains("$queries['MsftPhysicalDisks']",providers);Assert.Contains("ClassName MSFT_PhysicalDisk",providers);
        Assert.Contains("$queries['MsftPartitions']",providers);Assert.Contains("ClassName MSFT_Partition",providers);
        Assert.Contains("if(!@($copy.PhysicalDisks|Where-Object {$_}).Count",providers);
        Assert.DoesNotContain("Invoke-CimMethod",providers);
    }

    // HP 15: CPU navigation took 33 s with no record of the steps taken.
    [Fact]public void TaskManagerNavigationStepsAreTraced()
    {
        var capture=Source("scripts","Legacy","Scripts","ScreenshotCapture.ps1");
        Assert.Contains("Write-WorkerStage ('Task Manager navigation: '+$script:TaskManagerNavigation54) 'Completed'",capture);
        Assert.Contains("Performance tab {1:N2}s (steps {2})",capture);
    }
}
