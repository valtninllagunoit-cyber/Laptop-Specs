using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using LaptopSpecs.Core.Evidence;
using LaptopSpecs.Core.Reporting;

namespace LaptopSpecs.App;

public sealed class QuickViewer : Window
{
    private readonly GalleryCard[] pages;
    private readonly Image image=new(){Stretch=Stretch.Uniform};
    private readonly TextBlock caption=new(){FontWeight=FontWeights.SemiBold,Margin=new(8,6,8,6),TextTrimming=TextTrimming.CharacterEllipsis};
    private readonly ScrollViewer scroll=new(){HorizontalScrollBarVisibility=ScrollBarVisibility.Auto,VerticalScrollBarVisibility=ScrollBarVisibility.Auto};
    private readonly Button previous, next;
    private readonly Slider zoom=new(){Minimum=.15,Maximum=4,Width=90,Value=1,VerticalAlignment=VerticalAlignment.Center,ToolTip="Zoom"};
    public int Position {get;private set;}
    private bool fit=true;

    public QuickViewer(GalleryCard[] cards,int index)
    {
        pages=cards;
        Title="Quick Inspection   /   Private image review";
        Width=Math.Min(1280,SystemParameters.WorkArea.Width);
        Height=Math.Min(850,SystemParameters.WorkArea.Height);
        WindowStartupLocation=WindowStartupLocation.CenterOwner;
        Background=new SolidColorBrush(Color.FromRgb(24,39,55));
        Foreground=Brushes.White;
        FontSize=14;
        var panel=new DockPanel{Margin=new Thickness(8),Background=Background};
        var tools=new WrapPanel{HorizontalAlignment=HorizontalAlignment.Center};
        Button Tool(string label,Action action)
        {
            var b=new Button{Content=label,Padding=new Thickness(9,5,9,5),Margin=new Thickness(3)};
            b.Click+=(_,_)=>action();tools.Children.Add(b);return b;
        }
        previous=Tool("Previous",()=>ShowImage(Position-1));
        next=Tool("Next",()=>ShowImage(Position+1));
        Tool("Fit",()=>{fit=true;Scale();});
        Tool("100%",()=>{fit=false;zoom.Value=1;Scale();});
        tools.Children.Add(zoom);
        Tool("Close",Close);
        DockPanel.SetDock(tools,Dock.Bottom);
        DockPanel.SetDock(caption,Dock.Top);
        scroll.Content=image;
        panel.Children.Add(tools);panel.Children.Add(caption);panel.Children.Add(scroll);Content=panel;
        PreviewKeyDown+=(_,e)=>{
            if(e.Key==Key.Escape) Close();
            else if(e.Key==Key.Left) ShowImage(Position-1);
            else if(e.Key==Key.Right) ShowImage(Position+1);
            else return;
            e.Handled=true;
        };
        zoom.ValueChanged+=(_,_)=>{fit=false;Scale();};
        scroll.SizeChanged+=(_,_)=>Scale();
        DpiChanged+=(_,_)=>Dispatcher.InvokeAsync(Scale);
        ShowImage(index);
    }

    private void ShowImage(int index)
    {
        if(index<0 || index>=pages.Length)return;
        Position=index;
        previous.IsEnabled=index>0;
        next.IsEnabled=index+1<pages.Length;
        var card=pages[index];
        caption.Text=$"Image {index+1} of {pages.Length}    /    {card.Caption}    /    {card.Summary}"+(card.Detail.Length>0?"\n"+card.Detail:"");
        caption.ToolTip=caption.Text;
        image.Source=null;
        try { image.Source=card.Item!.Image; }
        catch(Exception) { caption.Text="Cannot decode this image. Return to Advanced to check evidence."; }
        fit=true;scroll.ScrollToHome();Scale();
    }
    private void Scale()
    {
        if(image.Source is not System.Windows.Media.Imaging.BitmapSource bitmap)return;
        var scale=fit ? Math.Min(Math.Max(1,scroll.ActualWidth-4)/bitmap.PixelWidth,Math.Max(1,scroll.ActualHeight-4)/bitmap.PixelHeight)
            : zoom.Value/VisualTreeHelper.GetDpi(this).DpiScaleX;
        image.Width=bitmap.PixelWidth*scale;
        image.Height=bitmap.PixelHeight*scale;
    }
}

public sealed class QuickConfirmation : Window
{
    public QuickConfirmation(InspectionViewModel model,QuickPlan plan)
    {
        Title="Save inspection?";
        Width=Math.Min(650,SystemParameters.WorkArea.Width);
        Height=Math.Min(420,SystemParameters.WorkArea.Height);
        FontSize=14;
        WindowStartupLocation=WindowStartupLocation.CenterOwner;
        var panel=new DockPanel{Margin=new Thickness(16)};
        var buttons=new StackPanel{Orientation=Orientation.Horizontal,HorizontalAlignment=HorizontalAlignment.Right};
        var cancel=new Button{Content="Cancel",IsCancel=true,Padding=new(14,9,14,9),Margin=new(0,0,10,0)};
        var save=new Button{Content="Confirm and Save",Padding=new(17,9,17,9),Background=new SolidColorBrush(Color.FromRgb(0,108,96)),Foreground=Brushes.White,FontWeight=FontWeights.SemiBold};
        cancel.Click+=(_,_)=>DialogResult=false;
        save.Click+=(_,_)=>DialogResult=true;
        buttons.Children.Add(cancel);buttons.Children.Add(save);
        DockPanel.SetDock(buttons,Dock.Bottom);panel.Children.Add(buttons);
        var body=new StackPanel();
        TextBlock Line(string text,int size=14,bool strong=false)=>new(){Text=text,TextWrapping=TextWrapping.Wrap,
            FontWeight=strong?FontWeights.SemiBold:FontWeights.Normal,FontSize=size,Margin=new Thickness(0,0,0,7)};
        var native=model.NativeArtifacts.Where(n=>n.Retain).ToArray();
        body.Children.Add(Line($"{plan.Included.Length} images ready to save",22,true));
        // Alpha 5.1: primary and alternative coverage are stated separately; unavailable pages are not "missing".
        var alternatives=plan.Cards.Count(c=>c.Item!=null && EvidenceCoverage.IsAlternative(c.Item.Record));
        body.Children.Add(Line($"{plan.Excluded} excluded   ·   {plan.Missing.Length} capture failed   ·   {alternatives} alternative evidence   ·   {plan.UnavailableTargets.Length} unavailable   ·   {native.Length} native files included"));
        if(plan.Warnings.Length>0)body.Children.Add(Line(plan.Warnings,14,true));
        if(plan.Extras>0)body.Children.Add(Line($"Additional Remote Management pages included · {plan.Extras}",14,true));
        if(native.Length>0)body.Children.Add(Line(string.Join(", ",native.Select(n=>n.Label))));
        body.Children.Add(Line("Destination",13,true));body.Children.Add(Line(model.Destination,13));
        var included=string.Join("\n",ImageLayout.Ordered(plan.Included.Select(c=>c.Item!.Record))
            .Select((r,i)=>ImageLayout.FileName(i+1,r)+(r.Sensitive?" (sensitive)":"")+" · "+r.SHA256[..8]));
        var excluded=string.Join("\n",plan.Cards.Where(c=>c.Item!=null && !c.Proposed)
            .Select(c=>"−  "+c.Caption+" · "+(c.Item!.ProposalOverride==false?"explicit exclusion":"separate privacy review required")));
        body.Children.Add(new Expander{Header="Exact contents and unresolved items",Margin=new(0,2,0,8),
            Content=Line(included+"\n"+excluded+"\n"+model.Unresolved+"\n"+model.UntrackedSummary,13)});
        var consent=plan.Sensitive>0 ?
            $"I reviewed and authorize all {plan.Sensitive} sensitive images, which may show account, device and registration details." :
            "I reviewed the selected images for private content.";
        var notice=Line(consent+" I approve these private contents and specifications, acknowledge unresolved items and exclude untracked PNGs. Originals stay in Working.",13,true);
        notice.Foreground=new SolidColorBrush(Color.FromRgb(105,65,12));
        DockPanel.SetDock(notice,Dock.Bottom);panel.Children.Add(notice);
        panel.Children.Add(new ScrollViewer{Content=body,VerticalScrollBarVisibility=ScrollBarVisibility.Auto,HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled});
        Content=panel;
    }
}
