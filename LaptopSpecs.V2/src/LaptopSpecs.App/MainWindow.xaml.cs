using System.Diagnostics;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Shapes;
using System.Windows.Threading;
using LaptopSpecs.Core.Evidence;
using LaptopSpecs.Core.Reporting;

namespace LaptopSpecs.App;

public partial class MainWindow : Window
{
    private readonly InspectionViewModel model;
    private TestAutomationServer? automation;
    private EvidencePreviewWindow? evidenceViewer;
    private readonly DispatcherTimer timer = new() { Interval = TimeSpan.FromSeconds(1) };
    public MainWindow(bool administrator, Stopwatch? startup = null, bool captureForDevelopment = false,TestSessionOptions? testSession=null,bool startupConsent=false)
    {
        InitializeComponent(); model = new(administrator,testSession?.Root); DataContext = model;
        model.PreviewForAutomation=()=>{Preview_Click(this,new RoutedEventArgs());return evidenceViewer?.InspectState(ReferenceEquals(EvidenceThumbnail.Source,model.Preview))??new{Visible=false,HasPixels=false};};
        MaxHeight = SystemParameters.WorkArea.Height; MaxWidth = SystemParameters.WorkArea.Width;
        Height = Math.Min(Height, MaxHeight); Width = Math.Min(Width, MaxWidth); MinHeight = Math.Min(560, Height); MinWidth = Math.Min(960, Width);
        timer.Tick += (_, _) => model.Tick(); timer.Start();
        Loaded += async (_, _) =>
        {
            model.RecordStartup(startup?.Elapsed.TotalSeconds ?? 0);
            if(testSession is not null)
            {
                model.StagingConsent=true;
                automation=new(testSession,model,Dispatcher);
                return; // The authenticated controller starts this isolated session explicitly.
            }
            if (captureForDevelopment) { model.SelectedCategory = "Windows Version"; model.Capture.Execute(null); }
            if(!captureForDevelopment && model.RecoveryCandidates().Length>0)await OfferRecoveryAsync();
            if(startupConsent && !captureForDevelopment && model.Results.Count==0)
            {
                if(MessageBox.Show(this,"Start an automatic inspection? Specifications, genuine screenshots and native reports will be staged privately as plaintext on this media. You will review inclusion and authorize the final report separately.","Start private inspection",MessageBoxButton.YesNo,MessageBoxImage.Question)==MessageBoxResult.Yes)
                {model.StagingConsent=true;model.Collect.Execute(null);}
            }
        };
        Closing += (_, e) =>
        {
            if (model.Busy) { e.Cancel = true; MessageBox.Show(this, "Cancel the active operation and wait for its terminal status before closing.", "Operation still running"); }
            else if (testSession is null && (model.Evidence.Count > 0 || model.NativeArtifacts.Count>0 || model.Results.Count>0) && model.SavedFolder is null && MessageBox.Show(this, "Close this dashboard? Committed private staging remains recoverable on the original media; final report approval has not been completed.", "Private staging preserved", MessageBoxButton.YesNo) != MessageBoxResult.Yes) e.Cancel = true;
        };
        Closed += async (_, _) => {timer.Stop();evidenceViewer?.Close();if(automation is not null)await automation.DisposeAsync();};
    }

    private async void Import_Click(object sender, RoutedEventArgs e)
    {
        if (!model.Idle) return;
        var dialog = new Microsoft.Win32.OpenFileDialog { Filter = "PNG evidence|*.png", Multiselect = false };
        if (dialog.ShowDialog(this) != true) return;
        try { await model.AddEvidenceAsync(PngVerifier.Import(dialog.FileName, model.SelectedCategory) with{DeviceId=model.SelectedTarget?.Id,DeviceLabel=model.SelectedTarget?.Label}); }
        catch (Exception error) { MessageBox.Show(this, error.Message, "Image import rejected"); }
    }

    private async void Assisted_Click(object sender,RoutedEventArgs e)
    {
        if(!model.Idle || model.SelectedTarget is null) return;
        var target=model.SelectedTarget;int? index=null;
        if(target.Category=="GPU")
        {
            if(!int.TryParse(model.AssistedGpuIndex,out var number) || number<0 || number>63){MessageBox.Show(this,"Enter the GPU index visible in Task Manager for the selected physical adapter.","GPU index required");return;}
            index=number;
        }
        else if(target.Category!="Remote Management"){MessageBox.Show(this,"Assisted capture currently supports GPU and Remote Management. Use the independent automatic retry for this target.","Capture recovery");return;}
        var detail=target.Category=="GPU" ? $"Manually select Task Manager > Performance > GPU {index}. Confirm that the active detail pane shows {target.Label}. This attests only to the index; model, metrics and window identity still require independent verification." : "A dedicated console will open. Enter dsregcmd /status when prompted, then enter YES to confirm its current-inspection page. The bounded worker will capture after confirmation; no additional dashboard click is required.";
        if(MessageBox.Show(this,detail+"\n\nProceed with technician-assisted capture? Originals remain excluded until privacy review.","Confirm intended evidence",MessageBoxButton.YesNo,MessageBoxImage.Question)!=MessageBoxResult.Yes)return;
        await model.CaptureAssistedAsync(index);
    }

    private void NativePreview_Click(object sender,RoutedEventArgs e)
    {
        if(sender is not FrameworkElement {DataContext:NativeArtifactItem item})return;
        var text=System.Text.Encoding.UTF8.GetString(item.Record.Bytes);
        new Window{Owner=this,Title="Sensitive native artifact — "+item.Record.Name,Width=1000,Height=760,Content=new TextBox{Text=text,IsReadOnly=true,TextWrapping=TextWrapping.Wrap,VerticalScrollBarVisibility=ScrollBarVisibility.Auto,HorizontalScrollBarVisibility=ScrollBarVisibility.Auto}}.ShowDialog();
    }

    private void Preview_Click(object sender, RoutedEventArgs e)
    {
        if (model.SelectedEvidence is null) return;
        if(evidenceViewer is not null){evidenceViewer.Activate();return;}
        evidenceViewer=new EvidencePreviewWindow(model){Owner=this};evidenceViewer.Closed+=(_,_)=>evidenceViewer=null;evidenceViewer.Show();
    }

    private void Redact_Click(object sender, RoutedEventArgs e)
    {
        if (model.SelectedEvidence is null || !model.Idle) return;
        var original = model.SelectedEvidence.Record;
        var image = model.SelectedEvidence.Image;
        var canvas = new Canvas { Width = image.PixelWidth, Height = image.PixelHeight, Background = Brushes.White };
        canvas.Children.Add(new Image { Source = image, Width = image.PixelWidth, Height = image.PixelHeight });
        var rectangles = new List<Rect>(); Point start = default; Rectangle? drawing = null;
        canvas.MouseLeftButtonDown += (_, args) => { start = args.GetPosition(canvas); drawing = new Rectangle { Fill = Brushes.Black }; canvas.Children.Add(drawing); Canvas.SetLeft(drawing, start.X); Canvas.SetTop(drawing, start.Y); canvas.CaptureMouse(); };
        canvas.MouseMove += (_, args) => { if (drawing is null) return; var point = args.GetPosition(canvas); Canvas.SetLeft(drawing, Math.Min(start.X, point.X)); Canvas.SetTop(drawing, Math.Min(start.Y, point.Y)); drawing.Width = Math.Abs(point.X - start.X); drawing.Height = Math.Abs(point.Y - start.Y); };
        canvas.MouseLeftButtonUp += (_, _) => { if (drawing is not null) rectangles.Add(new(Canvas.GetLeft(drawing), Canvas.GetTop(drawing), drawing.Width, drawing.Height)); drawing = null; canvas.ReleaseMouseCapture(); };
        var window = new Window { Owner = this, Title = "Redact a copy — drag black rectangles over private content", Width = 1100, Height = 800, FontSize = 16 };
        var panel = new DockPanel(); var button = new Button { Content = "Create copy for another privacy review", Padding = new(12), MinHeight = 48 };
        DockPanel.SetDock(button, Dock.Bottom); panel.Children.Add(button); panel.Children.Add(new ScrollViewer { Content = canvas, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Auto }); window.Content = panel;
        button.Click += async (_, _) =>
        {
            if (rectangles.Count == 0) return;
            var visual = new DrawingVisual(); using (var context = visual.RenderOpen()) { context.DrawImage(image, new Rect(0, 0, image.PixelWidth, image.PixelHeight)); foreach (var rectangle in rectangles) context.DrawRectangle(Brushes.Black, null, rectangle); }
            var rendered = new RenderTargetBitmap(image.PixelWidth, image.PixelHeight, 96, 96, PixelFormats.Pbgra32); rendered.Render(visual);
            var encoder = new PngBitmapEncoder(); encoder.Frames.Add(BitmapFrame.Create(rendered)); using var stream = new MemoryStream(); encoder.Save(stream); var bytes = stream.ToArray();
            try{await model.AddEvidenceAsync(original with { Id = Guid.NewGuid().ToString("N"), Kind = "RedactedDerivative", CaptureMethod = "Redacted copy of " + original.Id, Png = bytes, SHA256 = PngVerifier.Verify(bytes).Hash, Retain = false, PrivacyReviewed = false });}
            catch(Exception error){MessageBox.Show(window,error.Message,"Redacted copy not staged");return;}
            window.Close();
        };
        window.ShowDialog();
    }

    private async void OpenReport_Click(object sender, RoutedEventArgs e)
    {
        if (model.SavedFolder is null) { MessageBox.Show(this, "No report has been saved and verified."); return; }
        try { await Task.Run(() => ReportWriter.Verify(model.SavedFolder)); Process.Start(new ProcessStartInfo("explorer.exe") { ArgumentList = { model.SavedFolder }, UseShellExecute = true }); }
        catch (Exception error) { MessageBox.Show(this, error.Message, "Report verification failed"); }
    }

    private async Task OfferRecoveryAsync()
    {
        var dialog=new Window{Owner=this,Title="Recover private inspection staging",Width=850,Height=440,FontSize=16};
        var panel=new DockPanel();var info=new TextBlock{Text="Private staging is plaintext on the original media, not an approved report. Recovery verifies hashes and resets image approvals. Select a workspace, or close to start fresh.",TextWrapping=TextWrapping.Wrap,Margin=new Thickness(10)};
        var list=new ListBox{ItemsSource=model.RecoveryCandidates(),Margin=new Thickness(10)};var button=new Button{Content="Validate and reopen selected",Margin=new Thickness(10)};
        DockPanel.SetDock(info,Dock.Top);DockPanel.SetDock(button,Dock.Bottom);panel.Children.Add(info);panel.Children.Add(button);panel.Children.Add(list);dialog.Content=panel;
        button.Click+=async(_,_)=>{if(list.SelectedItem is not string folder)return;button.IsEnabled=false;try{await model.RecoverAsync(folder);dialog.Close();}catch(Exception error){MessageBox.Show(dialog,error.Message,"Recovery rejected");}finally{button.IsEnabled=true;}};
        dialog.ShowDialog();await Task.CompletedTask;
    }
    private void OrdinaryAll_Click(object sender,RoutedEventArgs e)=>model.SelectOrdinary(true);
    private void OrdinaryNone_Click(object sender,RoutedEventArgs e)=>model.SelectOrdinary(false);
    private void AuthorizeReport_Click(object sender,RoutedEventArgs e)
    {
        if(!model.Idle)return;
        if(model.Evidence.Any(i=>i.Retain&&!i.Reviewed) || model.NativeArtifacts.Any(i=>i.Retain&&!i.Reviewed))
        {MessageBox.Show(this,"Inspect each included sensitive image and native file before approving the report.","Privacy review incomplete");return;}
        var detail=model.ContentsSummary+"\n\n"+model.Unresolved+"\n\n"+model.UntrackedSummary+"\n\nConfirm that you reviewed the specifications and listed unresolved items, approve these exact inclusion/exclusion choices, and authorize saving this private report. Untracked files will be excluded; originals stay in Working. This does not change any image or native-file decision.";
        if(MessageBox.Show(this,detail,"Review and authorize this report",MessageBoxButton.YesNo,MessageBoxImage.Question)!=MessageBoxResult.Yes)return;
        model.SpecsReviewed=true;model.UnresolvedAcknowledged=true;model.UntrackedAcknowledged=true;model.PrivacyApproved=true;model.FinalApproved=true;
    }
    private void InspectReviewImage_Click(object sender,RoutedEventArgs e)
    {if(sender is FrameworkElement{DataContext:EvidenceItem item}){model.SelectedEvidence=item;Preview_Click(sender,e);}}
    private async void Discard_Click(object sender,RoutedEventArgs e)
    {
        if(MessageBox.Show(this,"Mark this workspace discarded? It cannot be resumed. Plaintext staged files remain on the media until manually removed; this is not secure erasure.","Discard private staging",MessageBoxButton.YesNo)!=MessageBoxResult.Yes)return;
        try{await model.DiscardStagingAsync();}catch(Exception error){MessageBox.Show(this,error.Message,"Discard failed");}
    }
    private void CopySpecifications_Click(object sender,RoutedEventArgs e)
    {
        var text=model.ListingText;var dialog=new Window{Owner=this,Title="Public listing summary — review before copying",Width=850,Height=650};
        var panel=new DockPanel();var button=new Button{Content="Copy this summary",Padding=new Thickness(12)};DockPanel.SetDock(button,Dock.Bottom);panel.Children.Add(button);
        var export=new Button{Content="Export reviewed summary as TXT",Padding=new Thickness(12)};DockPanel.SetDock(export,Dock.Bottom);panel.Children.Add(export);
        panel.Children.Add(new TextBox{Text=text,IsReadOnly=true,TextWrapping=TextWrapping.Wrap,VerticalScrollBarVisibility=ScrollBarVisibility.Auto});dialog.Content=panel;
        button.Click+=(_,_)=>{Clipboard.SetText(text);dialog.Close();};
        export.Click+=async(_,_)=>{var save=new Microsoft.Win32.SaveFileDialog{Filter="Text summary|*.txt",FileName="Laptop listing.txt"};if(save.ShowDialog(dialog)==true){try{await File.WriteAllTextAsync(save.FileName,text);dialog.Close();}catch(Exception error){MessageBox.Show(dialog,error.Message,"Export failed");}}};dialog.ShowDialog();
    }
    private async void CorrectSpecification_Click(object sender,RoutedEventArgs e)
    {
        if(SpecificationGrid.SelectedItem is not SpecificationRow row || model.IsReview){MessageBox.Show(this,"Select a specification row in its hardware category first.");return;}
        var dialog=new Window{Owner=this,Title="Technician correction — raw observation preserved",Width=700,Height=360,FontSize=16};var panel=new StackPanel{Margin=new Thickness(16)};
        panel.Children.Add(new TextBlock{Text=row.Field+"\nOriginal: "+row.Value,TextWrapping=TextWrapping.Wrap});var value=new TextBox{Text=row.Value,Margin=new Thickness(0,10,0,10)};var source=new TextBox{ToolTip="Describe how you independently verified this correction",Margin=new Thickness(0,10,0,10)};var verified=new CheckBox{Content="I independently verified the corrected value"};var save=new Button{Content="Record correction"};
        panel.Children.Add(value);panel.Children.Add(new TextBlock{Text="Verification method / provenance"});panel.Children.Add(source);panel.Children.Add(verified);panel.Children.Add(save);dialog.Content=panel;
        save.Click+=async(_,_)=>{save.IsEnabled=false;try{await model.CorrectAsync(model.SelectedCategory,row.Field,row.Value,value.Text,source.Text,verified.IsChecked==true);dialog.Close();}catch(Exception error){MessageBox.Show(dialog,error.Message,"Correction rejected");}finally{save.IsEnabled=true;}};dialog.ShowDialog();await Task.CompletedTask;
    }

    private async void ExportDiagnostics_Click(object sender, RoutedEventArgs e)
    {
        var text = JsonSerializer.Serialize(new { Version = model.Version, Collectors = model.Results.Select(r => new { r.Collector, r.Status, r.DurationSeconds, r.TimedOut }), Evidence = model.Evidence.Select(i => new { i.Record.Category, i.Record.Kind, Stages = i.Record.Stages }), PhysicalValidationClaimed = false }, new JsonSerializerOptions { WriteIndented = true });
        var review = new Window { Owner = this, Title = "Review sanitized diagnostic export", Width = 850, Height = 650, FontSize = 16 };
        var panel = new DockPanel(); var button = new Button { Content = "Approve and save this diagnostic text", Padding = new(12) }; DockPanel.SetDock(button, Dock.Bottom); panel.Children.Add(button); panel.Children.Add(new TextBox { Text = text, IsReadOnly = true, TextWrapping = TextWrapping.Wrap, VerticalScrollBarVisibility = ScrollBarVisibility.Auto }); review.Content = panel;
        button.Click += async (_, _) => { var dialog = new Microsoft.Win32.SaveFileDialog { Filter = "JSON diagnostics|*.json", FileName = "LaptopSpecs-sanitized-diagnostics.json" }; if (dialog.ShowDialog(review) == true) { await File.WriteAllTextAsync(dialog.FileName, text); review.Close(); } };
        review.ShowDialog(); await Task.CompletedTask;
    }
}
