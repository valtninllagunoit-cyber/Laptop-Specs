using System.ComponentModel;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace LaptopSpecs.App;

/// <summary>One modeless viewer per dashboard; follows the selected evidence, never a stale buffer.</summary>
public sealed class EvidencePreviewWindow : Window
{
    private readonly InspectionViewModel model;
    private readonly Image image = new() { Stretch = Stretch.Uniform };
    private readonly TextBlock label = new() { TextWrapping = TextWrapping.Wrap, Margin = new Thickness(8) };
    private readonly ScrollViewer scroll = new() { HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    private readonly Slider zoom = new() { Minimum = 0.1, Maximum = 4, Value = 1, Width = 180, Margin = new Thickness(8) };
    private bool fit = true;
    private string? displayedId;
    public object InspectState(bool? thumbnailMatchesSelection=null)
    {
        Dispatcher.VerifyAccess();
        return new{Visible=IsVisible,EvidenceId=model.SelectedEvidence?.Record.Id,DeviceId=model.SelectedEvidence?.Record.DeviceId,SHA256=model.SelectedEvidence?.Record.SHA256,HasPixels=image.Source is not null,Fit=fit,ImageWidth=image.Width,ImageHeight=image.Height,HorizontalOffset=scroll.HorizontalOffset,VerticalOffset=scroll.VerticalOffset,SourceMatchesSelection=ReferenceEquals(image.Source,model.Preview),ThumbnailMatchesSelection=thumbnailMatchesSelection};
    }
    public EvidencePreviewWindow(InspectionViewModel model)
    {
        this.model=model;Title="Evidence viewer — modeless";MaxWidth=SystemParameters.WorkArea.Width;MaxHeight=SystemParameters.WorkArea.Height;Width=Math.Min(1100,MaxWidth);Height=Math.Min(760,MaxHeight);FontSize=16;
        var panel=new DockPanel();var tools=new WrapPanel{Orientation=Orientation.Horizontal};
        var fitButton=new Button{Content="Fit to window",Margin=new Thickness(8)};fitButton.Click+=(_,_)=>{fit=true;UpdateImage();};
        var actual=new Button{Content="100% / full resolution",Margin=new Thickness(8)};actual.Click+=(_,_)=>{fit=false;zoom.Value=1;UpdateImage();};
        var close=new Button{Content="Close viewer",Margin=new Thickness(8)};close.Click+=(_,_)=>Close();
        tools.Children.Add(fitButton);tools.Children.Add(actual);tools.Children.Add(new TextBlock{Text="Zoom",VerticalAlignment=VerticalAlignment.Center});tools.Children.Add(zoom);tools.Children.Add(close);
        DockPanel.SetDock(tools,Dock.Top);DockPanel.SetDock(label,Dock.Top);panel.Children.Add(tools);panel.Children.Add(label);panel.Children.Add(scroll);Content=panel;scroll.Content=image;
        zoom.ValueChanged+=(_,_)=>{fit=false;UpdateImage();};SizeChanged+=(_,_)=>UpdateImage();scroll.SizeChanged+=(_,_)=>UpdateImage();Loaded+=(_,_)=>UpdateImage();
        model.PropertyChanged+=Changed;Closed+=(_,_)=>model.PropertyChanged-=Changed;UpdateImage();
    }
    private void Changed(object? sender,PropertyChangedEventArgs e){if(e.PropertyName is nameof(InspectionViewModel.SelectedEvidence) or nameof(InspectionViewModel.PreviewExplanation))UpdateImage();}
    private void UpdateImage()
    {
        if(displayedId!=model.SelectedEvidence?.Record.Id){displayedId=model.SelectedEvidence?.Record.Id;fit=true;scroll.ScrollToHorizontalOffset(0);scroll.ScrollToVerticalOffset(0);}
        image.Source=model.Preview;label.Text=model.PreviewExplanation+(model.SelectedEvidence is null?"":"\n"+model.SelectedEvidence.Record.Kind+" / "+model.SelectedEvidence.Record.CaptureMethod);
        if(model.Preview is not { } source){image.Width=0;image.Height=0;return;}
        var scale=fit?Math.Min(Math.Max(1,scroll.ActualWidth-20)/source.PixelWidth,Math.Max(1,scroll.ActualHeight-20)/source.PixelHeight):zoom.Value/VisualTreeHelper.GetDpi(this).DpiScaleX;
        image.Width=source.PixelWidth*scale;image.Height=source.PixelHeight*scale;
    }
}
