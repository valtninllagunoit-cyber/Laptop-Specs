using System.IO;
using System.Text.Json;
using LaptopSpecs.Core.Reporting;
using Xunit;

namespace LaptopSpecs.UnitTests;

public class InspectionSummaryTests
{
    [Fact]
    public void OverviewEscapesContentAndOmitsRawPrivateFields()
    {
        var html = InspectionSummary.Render("""
            {"Laptop":"<script>","Collectors":[
            {"Collector":"Identity","Observations":{"System":{"Manufacturer":"HP","Model":"HP Studio & Co","UserName":"private-id"}}},
            {"Collector":"Storage","Observations":{"Inventory":[{"Model":"internal model","Classification":"Internal"},{"Model":"usb model","Classification":"External"}]}},
            {"Collector":"Memory","Observations":{"InstalledBytes":17179869184}}],
            "Unresolved":["<script>"],"Corrections":[{"CorrectedValue":"<new>"}]}
            """);
        Assert.Contains("HP Studio &amp; Co",html);
        Assert.DoesNotContain("HP HP",html);
        Assert.Contains("16 GB",html);
        Assert.Contains("internal model",html);
        Assert.DoesNotContain("usb model",html);
        Assert.DoesNotContain("private-id",html);
        Assert.DoesNotContain("<script>",html);
        Assert.Contains("&lt;new&gt;",html);
        Assert.Contains("No screenshots",html);
    }

    [Fact]
    public void OnlySavedEvidenceIsLinkedAndEachPageHasItsOwnImage()
    {
        var files=new[]{"01-GPU-A","02-GPU-B","03-Remote-Management","04-Remote-Management-Page-2"};
        var json=JsonSerializer.Serialize(new{
            Evidence=files.Select(name=>new{File="Images/"+name+".png",DeviceLabel=name,Kind="GenuineWindowsUtility"}),
            Exclusions=new[]{new{File="unapproved.png"}}
        });
        var html=InspectionSummary.Render(json);
        foreach(var file in files)
        {
            Assert.Contains($"href=\"Images/{file}.png\"",html);
            Assert.Contains($"src=\"Images/{file}.png\"",html);
        }
        Assert.DoesNotContain("unapproved.png",html);
        Assert.Contains("4 screenshots",html);
    }

    [Theory]
    [InlineData("Images/../unapproved.png")]
    [InlineData("https://example.invalid/image.png")]
    [InlineData("Images/a.png\" onerror=\"anything")]
    public void RejectsUnexpectedImageSources(string file) =>
        Assert.Throws<InvalidDataException>(()=>InspectionSummary.Render(JsonSerializer.Serialize(new{Evidence=new[]{new{File=file}}})));

    [Fact]
    public void LaterBatteryCompletionIsSeparateFromNativeRetention()
    {
        var html=InspectionSummary.Render("""
            {"Collectors":[{"Collector":"Battery","Observations":{"NativeReport":{"Status":"Complete"}}}],
            "Unresolved":["Battery: Partial; Native HTML/XML generation not authorized"]}
            """);
        Assert.Contains("later native report completed",html);
        Assert.Contains("0 native files included",html);
        Assert.DoesNotContain("not authorized",html);
    }
}
