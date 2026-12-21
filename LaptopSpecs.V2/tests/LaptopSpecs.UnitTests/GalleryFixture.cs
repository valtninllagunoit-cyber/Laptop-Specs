using System.IO;
using System.Reflection;
using System.Text.Json;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using LaptopSpecs.App;
using LaptopSpecs.Core.Diagnostics;
using LaptopSpecs.Core.Evidence;

namespace LaptopSpecs.UnitTests;

// Test-only graphics. No device, application window, network or real inspection is read.
internal static class GalleryFixture
{
    internal static CollectorResult Result(string name)
    {
        object fields=name switch {
            "Identity"=>new{System=new{Manufacturer="DEMO",Model="Studio 14"}},
            "Cpu"=>new{Processors=new[]{new{Name="Example 8-core processor"}}},
            "Memory"=>new{InstalledBytes=17179869184L},
            "Storage"=>new{Inventory=new[]{
                new{Number=0,Model="Demo NVMe",CapacityBytes=512000000000L,Classification="Internal"},
                new{Number=1,Model="Demo SSD",CapacityBytes=256000000000L,Classification="Internal"},
                new{Number=2,Model="USB",CapacityBytes=32000000000L,Classification="External"}}},
            "Graphics"=>new {Adapters=new[]{new{Name="Intel · Demo",PNPDeviceID=@"PCI\DEMO1"},new{Name="NVIDIA · Demo",PNPDeviceID=@"PCI\DEMO2"}},ActiveDisplayNumbers=new[]{1,2}},
            _=>new{Demo=true}
        };
        return new(1,"fixture",name,"Complete",DateTimeOffset.UtcNow,DateTimeOffset.UtcNow,0,false,
            JsonSerializer.SerializeToElement(fields),[],[],JsonSerializer.SerializeToElement(new{Demo=true}));
    }
    internal static EvidenceRecord Image(CaptureTarget target,int page=1)
    {
        var label=target.Label;
        var visual=new DrawingVisual();
        using(var g=visual.RenderOpen())
        {
            var colors=new[]{"#206B9B","#088675","#915BB0","#C26832"};
            var ink=(SolidColorBrush)new BrushConverter().ConvertFromString(colors[label.Length%4])!;
            g.DrawRectangle(Brushes.WhiteSmoke,null,new Rect(0,0,800,450));
            void Text(string text,double size,int x,int y,Brush brush)=>g.DrawText(new FormattedText(text,
                System.Globalization.CultureInfo.InvariantCulture,FlowDirection.LeftToRight,new Typeface("Segoe UI Semibold"),size,brush,1),new Point(x,y));
            Text("DEMO    /    SYNTHETIC PREVIEW",24,36,25,ink);
            Text(label,38,36,72,Brushes.MidnightBlue);
            for(int i=0;i<30;i++)
            {
                var h=100+80*Math.Sin((label.Length+i)*.5)+i*2;
                g.DrawRoundedRectangle(ink,null,new Rect(40+i*24,395-h,16,h),3,3);
            }
        }
        var bitmap=new RenderTargetBitmap(800,450,96,96,PixelFormats.Pbgra32);bitmap.Render(visual);
        var encoder=new PngBitmapEncoder();encoder.Frames.Add(BitmapFrame.Create(bitmap));
        using var ms=new MemoryStream();encoder.Save(ms);var bytes=ms.ToArray();
        var proof=JsonSerializer.Serialize(new{Demo=true,Page=page,PageCount=2,PageRole=page==1?"PrimaryRegistration":"SupplementalDiagnostics"});
        return new(Guid.NewGuid().ToString("N"),target.Category,"GenuineWindowsUtility",true,
            "SYNTHETIC FIXTURE ONLY",DateTimeOffset.UtcNow,bytes,PngVerifier.Verify(bytes).Hash,proof,[],DeviceId:target.Id,DeviceLabel:target.Label);
    }

    internal static void Set(object model,string key,object? value)
    {
        var type=model.GetType();
        if(type.GetField(key,BindingFlags.Instance|BindingFlags.NonPublic) is {} member)member.SetValue(model,value);
        else type.GetProperty(key)!.SetValue(model,value);
    }

    internal static CaptureTarget[] Populate(InspectionViewModel model,string root,int count=99)
    {
        Set(model,"root",root);Set(model,"Laptop","DEMO Studio 14");
        var results=(List<CollectorResult>)model.Results;
        results.AddRange(CollectorRunner.Supported.Select(Result));
        var targets=InspectionEvidencePlan.Create(results);
        Set(model,"targets",targets);
        foreach(var target in targets.Take(count))model.AddEvidence(Image(target));
        if(count>=targets.Length)model.AddEvidence(Image(targets.Single(t=>t.Category=="Remote Management"),2));
        return targets;
    }
    internal static void Render(Window window,string path)
    {
        window.UpdateLayout();
        var content=(FrameworkElement)window.Content;
        var bitmap=new RenderTargetBitmap((int)content.ActualWidth,(int)content.ActualHeight,96,96,PixelFormats.Pbgra32);
        var visual=new DrawingVisual();
        using(var g=visual.RenderOpen())
        {
            g.DrawRectangle(window.Background??Brushes.White,null,new Rect(0,0,bitmap.PixelWidth,bitmap.PixelHeight));
            g.DrawRectangle(new VisualBrush(content),null,new Rect(0,0,bitmap.PixelWidth,bitmap.PixelHeight));
        }
        bitmap.Render(visual);
        var encoder=new PngBitmapEncoder();encoder.Frames.Add(BitmapFrame.Create(bitmap));
        using var stream=File.Create(path);encoder.Save(stream);
    }
}
