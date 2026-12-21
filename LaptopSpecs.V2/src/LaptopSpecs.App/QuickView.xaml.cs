using System.ComponentModel;
using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using LaptopSpecs.Core.Reporting;

namespace LaptopSpecs.App;

public partial class QuickView : UserControl
{
    private static readonly string[] Filters = ["All Images", ..ImageLayout.Categories];
    private InspectionViewModel Model => (InspectionViewModel)DataContext;
    private MainWindow Host => (MainWindow)Window.GetWindow(this);
    private bool supplemental;
    private GalleryCard[] visible = [];
    private static DependencyProperty Dimension(string name) =>
        DependencyProperty.Register(name,typeof(double),typeof(QuickView),new PropertyMetadata(300d));
    public static readonly DependencyProperty CardWidthProperty=Dimension(nameof(CardWidth));
    public static readonly DependencyProperty CardHeightProperty=Dimension(nameof(CardHeight));
    public double CardWidth { get=>(double)GetValue(CardWidthProperty); private set=>SetValue(CardWidthProperty,value); }
    public double CardHeight { get=>(double)GetValue(CardHeightProperty); private set=>SetValue(CardHeightProperty,value); }

    public QuickView()
    {
        InitializeComponent();
        Compact.ItemsSource=Filters;
        foreach (var filter in Filters)
        {
            var tab = new Button { Content=filter switch { "System Information"=>"System", "Windows Version"=>"Windows",
                "Windows Activation"=>"Activation Status", _=>filter }, Tag=filter, FontSize=13,
                Padding=new Thickness(9,5,9,5), BorderThickness=new Thickness(0), Margin=new Thickness(0,0,2,0) };
            tab.Click+=(_,_)=>Compact.SelectedItem=filter;
            Tabs.Children.Add(tab);
        }
        Compact.SelectedIndex=0;
        DataContextChanged+=(_,e)=>{
            if(e.OldValue is InspectionViewModel old)old.PropertyChanged-=Changed;
            if(e.NewValue is InspectionViewModel model){model.PropertyChanged+=Changed; Render();}
        };
        SizeChanged+=(_,_)=>ResizeCards();
        IsVisibleChanged+=(_,_)=>{if(IsVisible)Render();};
    }

    private void Changed(object? sender,PropertyChangedEventArgs args)
    {
        if(args.PropertyName==nameof(Model.Plan))Render();
    }

    private void MeasureCards(object sender,SizeChangedEventArgs e)=>ResizeCards();
    private void ResizeCards()
    {
        Progress.MaxWidth=Math.Max(160,ActualWidth*.38);
        var compact=ActualWidth<1150;
        Tabs.Visibility=compact?Visibility.Collapsed:Visibility.Visible;
        Compact.Visibility=compact?Visibility.Visible:Visibility.Collapsed;
        var available=Math.Max(200,GalleryScroll.ActualWidth-42);
        int columns=Math.Max(1,(int)(available/(GalleryScroll.ActualHeight<260?250:315)));
        CardWidth=Math.Floor(available/columns);
        CardHeight=Math.Max(132,Math.Min(330,Math.Min(CardWidth*.59+69,GalleryScroll.ActualHeight-12)));
    }
    private void Filter_Changed(object sender,SelectionChangedEventArgs e)
    {
        foreach(Button button in Tabs.Children)
        {
            bool current=Equals(button.Tag,Compact.SelectedItem);
            button.Background=current ? new SolidColorBrush(Color.FromRgb(221,244,239)) : Brushes.White;
            button.Foreground=current ? new SolidColorBrush(Color.FromRgb(0,102,88)) : Brushes.SlateGray;
        }
        GalleryScroll.ScrollToTop();
        Render();
    }
    private void Render()
    {
        if(DataContext is not InspectionViewModel m)return;
        var plan=m.Plan;
        var filter=Compact.SelectedItem as string;
        var scoped=plan.Cards.Where(c=>filter==Filters[0] || filter==c.Category).ToArray();
        var extras=scoped.Count(c=>c.Secondary);
        More.Visibility=extras>0 ? Visibility.Visible : Visibility.Collapsed;
        More.Content=supplemental ? "Hide extra pages" : $"+ {extras} remote page"+(extras==1?"":"s");
        visible=scoped.Where(c=>!c.Secondary || supplemental).ToArray();
        Gallery.ItemsSource=visible;
        Count.Text=$"{m.Evidence.Count} images  ·  {plan.Included.Length} proposed";
        Empty.Visibility=visible.Length==0?Visibility.Visible:Visibility.Collapsed;
        Start.Visibility=m.Idle && m.Results.Count==0 && m.Evidence.Count==0 ? Visibility.Visible : Visibility.Collapsed;
        EmptyText.Text=m.Busy ? "Collecting computer information…" : m.Results.Count==0 ? "Quick Inspection" :
            extras>0 ? "Expand remote pages to review" : m.EmptyReason(filter);
        RetryDrive.Visibility=filter=="Storage" && m.CanRetryStorage ? Visibility.Visible:Visibility.Collapsed;
        PowerNote.Visibility=filter=="Battery" && m.Idle && m.StagingConsent && m.SavedFolder==null &&
            !m.RecoveryBlocked && scoped.Length>0 ? Visibility.Visible:Visibility.Collapsed;
        PowerNote.Content=m.PowerLossObserved?"Undo power loss note":"Record observed power loss";
        var warning=m.Status.StartsWith("Operation failed") || m.RecoveryBlocked || m.SaveFailed;
        Hint.Text=m.NativeArtifacts.Any(a=>a.Retain&&!a.Reviewed)?"Review native files in Advanced":warning?"Check Advanced before saving" : m.Busy ? "" :
            plan.Omitted.Length>0 ? $"{plan.Omitted.Length} captured targets excluded" :
            plan.Undetermined.Length>0 ? "Check device coverage" :
            m.Evidence.Count>0 ? m.HardwareStatus : "";
        Hint.ToolTip=warning?m.Status:plan.Warnings;
        if(filter=="Battery" && !m.Busy && !warning && scoped.Length>0 && !m.NativeArtifacts.Any(a=>a.Retain&&!a.Reviewed))
            Hint.Text=m.BatteryMessage;
        Hint.Foreground=warning || plan.Omitted.Length>0 ? Brushes.SaddleBrown : Brushes.SlateGray;
        Done.Visibility=m.QuickComplete?Visibility.Visible:Visibility.Collapsed;
        Review.Visibility=m.QuickComplete?Visibility.Collapsed:Visibility.Visible;
        var intact=m.IntegrityProblem=="";
        VerifiedMark.Text=intact?"✓":"!";
        Completion.Text=intact?"Inspection Saved Successfully":"Report verification failed";
        SavedCount.Foreground=intact?Brushes.Teal:Brushes.Firebrick;
        SavedCount.Text=!intact?"Check original media. Images require manual verification.":$"{m.VerifiedImageCount} images saved  ·  Integrity verified";
    }

    private async void PowerNote_Click(object sender,RoutedEventArgs e)
    {
        if(!Model.Idle || Model.SavedFolder!=null || !Model.StagingConsent || Model.RecoveryBlocked)return;
        if(!Model.PowerLossObserved && MessageBox.Show(Host,
            "Did you already observe this computer shutting off when AC was disconnected? Keep AC connected during inspection.",
            "Record technician observation",MessageBoxButton.YesNo,MessageBoxImage.Question,MessageBoxResult.No)!=MessageBoxResult.Yes)return;
        PowerNote.IsEnabled=false;
        try{await Model.RecordPowerObservationAsync();Render();}
        catch(Exception){MessageBox.Show(Host,"Observation could not be staged. Check the original media.");}
        finally{PowerNote.IsEnabled=true;}
    }
    private void More_Click(object sender,RoutedEventArgs e){supplemental=!supplemental;Render();}
    public void ShowAll(){Compact.SelectedIndex=0;GalleryScroll.ScrollToTop();}
    private async void RetryDrive_Click(object sender,RoutedEventArgs e)=>await Model.RetryStorageAsync();
    private void Start_Click(object sender,RoutedEventArgs e)=>Host.RequestStart();
    private void Advanced_Click(object sender,RoutedEventArgs e)=>Host.ShowAdvanced(true);
    private async void Retry_Click(object sender,RoutedEventArgs e)=>await Model.RetryMissingAsync();
    private void Toggle_Click(object sender,RoutedEventArgs e)
    {
        if(Model.Idle && sender is Button {DataContext:GalleryCard {Item:not null,CanToggle:true} card})
            card.Item.Propose(!card.Proposed);
    }
    private void Enlarge_Click(object sender,RoutedEventArgs e)
    {
        if(sender is not Button {DataContext:GalleryCard {Item:not null} card}) return;
        // Keep a stable review sequence even if another capture arrives.
        // Supplemental pages follow the primary, including when their gallery cards are collapsed.
        var pages=Model.Plan.Cards.Where(c=>c.Item!=null &&
            (Compact.SelectedIndex==0 || c.Category==Compact.SelectedItem as string)).ToArray();
        var index=Array.IndexOf(pages,card);
        if(index>=0)new QuickViewer(pages,index){Owner=Host}.ShowDialog();
    }
    private void Save_Click(object sender,RoutedEventArgs e)
    {
        var m=Model;
        if(!m.CanQuickSave)return;
        var plan=m.Plan;
        var dialog=new QuickConfirmation(m,plan){Owner=Host};
        if(dialog.ShowDialog()!=true)return;
        try { m.ConfirmQuickSave(plan); }
        catch(Exception error){MessageBox.Show(Host,error.Message,"Save blocked");}
    }
    private async void Images_Click(object sender,RoutedEventArgs e)=>await Host.OpenVerifiedAsync("Images");
    private async void Report_Click(object sender,RoutedEventArgs e)=>await Host.OpenVerifiedAsync("");
    private async void Html_Click(object sender,RoutedEventArgs e)=>await Host.OpenVerifiedAsync(ReportWriter.Html);
    private async void Copy_Click(object sender,RoutedEventArgs e)=>await Host.OpenVerifiedAsync(ReportWriter.Summary);
    private void Finish_Click(object sender,RoutedEventArgs e)=>Host.Close();
}
