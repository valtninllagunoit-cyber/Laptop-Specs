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
    private readonly LaptopSpecs.Core.Diagnostics.StartupTimeline? timeline;
    private LaptopSpecs.Core.Diagnostics.StartupTimeline.Measurement? firstFrame;
    private bool startPending;
    public MainWindow(bool administrator, Stopwatch? startup = null, bool captureForDevelopment = false,TestSessionOptions? testSession=null,bool startupConsent=false,double packageSeconds=0, DateTimeOffset? packageStart=null,LaptopSpecs.Core.Diagnostics.StartupTimeline? timeline=null)
    {
        this.timeline=timeline;
        InitializeComponent(); model = new(administrator,testSession?.Root); DataContext = model; model.Startup=timeline;
        model.PreviewForAutomation=()=>{Preview_Click(this,new RoutedEventArgs());return evidenceViewer?.InspectState(EvidenceThumbnail.Source is not null && ReferenceEquals(EvidenceThumbnail.Source,model.SelectedEvidence?.Thumbnail))??new{Visible=false,HasPixels=false};};
        MaxHeight = SystemParameters.WorkArea.Height; MaxWidth = SystemParameters.WorkArea.Width;
        Height = Math.Min(Height, MaxHeight); Width = Math.Min(Width, MaxWidth); MinHeight = Math.Min(305, Height); MinWidth = Math.Min(515, Width);
        WindowStartupLocation=WindowStartupLocation.CenterScreen;
        AdvancedScroll.SizeChanged+=(_,_)=>AdvancedGrid.Height=Math.Max(550,AdvancedScroll.ActualHeight-24);
        timer.Tick += (_, _) => model.Tick(); timer.Start();
        firstFrame=timeline?.Begin("Main window constructed to first rendered frame");
        ContentRendered+=(_,_)=>{
            firstFrame?.Complete();
            // D5 (Alpha 4.8): responsive once the dispatcher drains everything queued ahead of input after the first
            // frame. The consent prompt now opens after this point, so the modal dialog no longer ends the measurement.
            var idle=timeline?.Begin("First rendered frame to responsive dashboard (before consent prompt)");
            Dispatcher.BeginInvoke(DispatcherPriority.ApplicationIdle,()=>{
                idle?.Complete();
                if(timeline is not null)model.ObserveLauncherClose();
                if(!startPending)return;
                startPending=false;
                // Collects nothing and reads nothing from the USB: only warms the Windows PowerShell host files
                // while the technician reads the consent prompt.
                model.WarmCollectorHost();
                RequestStart();
            });
        };
        Loaded += (_, _) =>
        {
            var dpi=VisualTreeHelper.GetDpi(this);
            model.RecordStartup(startup?.Elapsed.TotalSeconds ?? 0,packageSeconds,
                $"{SystemParameters.PrimaryScreenWidth*dpi.DpiScaleX:0} x {SystemParameters.PrimaryScreenHeight*dpi.DpiScaleY:0} at {dpi.DpiScaleX:P0}",packageStart);
            if(startup!=null && testSession==null){
                model.PresentGallery=()=>{ShowAdvanced(false);Quick.ShowAll();};
                model.ReturnToApp=()=>WindowReturn.Restore(this);
            }
            if(testSession is not null)
            {
                model.StagingConsent=true;
                automation=new(testSession,model,Dispatcher);
                return; // The authenticated controller starts this isolated session explicitly.
            }
            if (captureForDevelopment) { model.SelectedCategory = "Windows Version"; model.Capture.Execute(null); }
            // The prompt opens once the dashboard has rendered and is idle (see ContentRendered).
            if(startupConsent && !captureForDevelopment)startPending=true;
        };
        Closing += (_, e) =>
        {
            if (model.Busy) { e.Cancel = true; MessageBox.Show(this, "Cancel the active operation and wait for its terminal status before closing.", "Operation still running"); }
            else if (!closeConfirmed && testSession is null && (model.Evidence.Count > 0 || model.NativeArtifacts.Count>0 || model.Results.Count>0) && model.SavedFolder is null && MessageBox.Show(this, "Close this dashboard? Committed private staging remains recoverable on the original media; final report approval has not been completed.", "Private staging preserved", MessageBoxButton.YesNo) != MessageBoxResult.Yes) e.Cancel = true;
            // Alpha 4.9: timeline appends and the performance export finish in the background. Closing waits for them,
            // bounded at 15 s, so the final diagnostics reach the USB before the process exits.
            else if (!drainAttempted && model.DiagnosticsPending) { closeConfirmed = true; drainAttempted = true; e.Cancel = true; _ = DrainThenCloseAsync(); }
        };
        Closed += async (_, _) => {timer.Stop();evidenceViewer?.Close();if(automation is not null)await automation.DisposeAsync();};
    }

    private bool closeConfirmed, drainAttempted;
    private async Task DrainThenCloseAsync()
    {
        IsEnabled=false;
        bool preserved=false;
        try{preserved=await model.FlushDiagnosticsAsync(TimeSpan.FromSeconds(15));}
        finally{IsEnabled=true;}
        // Alpha 5.0: never imply diagnostics survived when they did not. The saved report is unaffected either way.
        if(!preserved)MessageBox.Show(this,
            (model.UnwrittenDiagnosticEvents>0?$"{model.UnwrittenDiagnosticEvents} detailed diagnostic events could not be written to the USB."
                :"Detailed diagnostics were still being written when the 15-second limit ended.")+
            "\n\nThe saved inspection report and its integrity check are separate and unaffected. Keep the USB connected and note this for the engineering review."+
            (model.DiagnosticFailure is {} cause?"\n\nCause: "+cause:""),
            "Diagnostics incomplete",MessageBoxButton.OK,MessageBoxImage.Warning);
        Close();
    }

    internal void RequestStart()
    {
        // Technician response time; recorded separately from application processing.
        var consent=timeline?.Begin("Automatic inspection consent prompt",userWait:true);
        var answer=MessageBox.Show(this,"Start automatic inspection? Specifications, screenshots and native reports will be stored unencrypted in private Working on this drive. You choose what to save later. Choose No for recovery under Advanced.",
            "Start Quick Inspection",MessageBoxButton.YesNo,MessageBoxImage.Question,MessageBoxResult.No);
        consent?.Complete(answer==MessageBoxResult.Yes?"Accepted":"Declined");
        model.LogStartupTimeline();
        if(answer==MessageBoxResult.Yes)
        {
            timeline?.Add(new("Consent to automatic collection request","Started",timeline.Now,0));
            model.StartAuthorizedInspection();
        }
    }

    public void ShowAdvanced(bool open)
    {
        Quick.Visibility=open?Visibility.Collapsed:Visibility.Visible;
        Advanced.Visibility=open?Visibility.Visible:Visibility.Collapsed;
    }
    private void Quick_Click(object sender,RoutedEventArgs e)=>ShowAdvanced(false);
    private async void Recover_Click(object sender,RoutedEventArgs e)
    {
        if(!model.Idle || model.Evidence.Count>0 || model.Results.Count>0)
        { MessageBox.Show(this,"Reopen the application and decline startup collection to recover a different inspection."); return; }
        try { await OfferRecoveryAsync(); }
        catch(Exception error){MessageBox.Show(this,error.Message,"Recovery unavailable");}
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
        else if(target.Category=="Storage"){if(MessageBox.Show(this,"Open Task Manager, select Performance and "+target.Label+". Retry this exact device with automatic model and disk verification?","Storage recovery",MessageBoxButton.YesNo)==MessageBoxResult.Yes)model.Capture.Execute(null);return;}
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
        var sourceItem = model.SelectedEvidence;
        var original = sourceItem.Record;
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
            try{await model.AddEvidenceAsync(original with { Id = Guid.NewGuid().ToString("N"), Kind = "RedactedDerivative", Sensitive = true, PrivacyClassification = "Sensitive — review redacted copy", CaptureMethod = "Redacted copy of " + original.Id, Png = bytes, SHA256 = PngVerifier.Verify(bytes).Hash, Retain = false, PrivacyReviewed = false });}
            catch(Exception error){MessageBox.Show(window,error.Message,"Redacted copy not staged");return;}
            sourceItem.Propose(false);
            window.Close();
        };
        window.ShowDialog();
    }

    private async void OpenReport_Click(object sender, RoutedEventArgs e)=>await OpenVerifiedAsync("");
    internal async Task OpenVerifiedAsync(string action)
    {
        if(model.SavedFolder is not string folder)return;
        string path;
        try{
            path=await Task.Run(()=>{model.VerifyMedia();return ReportWriter.VerifiedPath(folder,action);});
            model.VerifyMedia();
        }
        catch(Exception error){
            await model.ReportCheckAsync(error.Message);
            if(MessageBox.Show(this,error.Message+"\n\nOpen existing images for manual recovery? These files are UNVERIFIED.",
                "Report verification failed",MessageBoxButton.YesNo,MessageBoxImage.Warning,MessageBoxResult.No)==MessageBoxResult.Yes)
            {
                try{model.VerifyMedia();var images=Core.Infrastructure.SafePaths.Child(folder,"Images");
                    if(!System.IO.Directory.Exists(images))throw new System.IO.IOException("Images folder missing");
                    Process.Start(new ProcessStartInfo("explorer.exe"){ArgumentList={images},UseShellExecute=true});}
                catch(Exception e){MessageBox.Show(this,e.Message,"Recovery unavailable");}
            }
            return;
        }
        await model.ReportCheckAsync("");
        try{
            model.VerifyMedia();
            if(action==ReportWriter.Summary){
                Clipboard.SetText(await Task.Run(()=>ReportWriter.VerifiedSummary(folder)));
                MessageBox.Show(this,"Sanitized specifications copied. Review before sharing.","Copy Specs for AI");
            }else if(action==ReportWriter.Html)Process.Start(new ProcessStartInfo(path){UseShellExecute=true});
            else Process.Start(new ProcessStartInfo("explorer.exe"){ArgumentList={path},UseShellExecute=true});
        }catch(Exception error){MessageBox.Show(this,error.Message,"Could not open or copy");}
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
    private void ReviewImages_Click(object sender,RoutedEventArgs e)=>model.SelectedCategory="Evidence Review";
    private void Coverage_Click(object sender,RoutedEventArgs e)
    {
        if(sender is not FrameworkElement{DataContext:TargetReviewRow row})return;
        model.SelectedCategory=row.Target.Category;model.SelectedTarget=row.Target;
    }
    private void IncludeReviewed_Click(object sender,RoutedEventArgs e)
    {
        if(!model.CanIncludeReviewed)return;
        var reviewed=model.Evidence.Where(i=>i.Reviewed).ToArray();
        var text=$"Include {reviewed.Length} already-reviewed images, including {reviewed.Count(i=>i.Record.Sensitive)} sensitive images, in this PRIVATE report?\n\n"+
            "Unreviewed images stay excluded. Native-file choices and final save approval do not change.\n\n"+string.Join("\n",reviewed.Select(i=>i.Label));
        if(ConfirmScrollable("Include already-reviewed images",text,"Include reviewed images"))model.SelectReviewedImages(true);
    }
    private void ExcludeImages_Click(object sender,RoutedEventArgs e){if(model.Idle)model.SelectReviewedImages(false);}
    private bool ConfirmScrollable(string title,string text,string accept)
    {
        var dialog=new Window{Owner=this,Title=title,Width=Math.Min(850,SystemParameters.WorkArea.Width),Height=Math.Min(650,SystemParameters.WorkArea.Height),WindowStartupLocation=WindowStartupLocation.CenterOwner,FontSize=16};
        var panel=new DockPanel{Margin=new Thickness(14)};
        var buttons=new StackPanel{Orientation=Orientation.Horizontal,HorizontalAlignment=HorizontalAlignment.Right};
        var back=new Button{Content="Back",Padding=new Thickness(16,10,16,10),Margin=new Thickness(4),IsCancel=true};
        var approve=new Button{Content=accept,Padding=new Thickness(16,10,16,10),Margin=new Thickness(4)};
        approve.Click+=(_,_)=>dialog.DialogResult=true;back.Click+=(_,_)=>dialog.DialogResult=false;
        buttons.Children.Add(back);buttons.Children.Add(approve);DockPanel.SetDock(buttons,Dock.Bottom);panel.Children.Add(buttons);
        panel.Children.Add(new TextBox{Text=text,IsReadOnly=true,TextWrapping=TextWrapping.Wrap,VerticalScrollBarVisibility=ScrollBarVisibility.Auto,Margin=new Thickness(0,0,0,12)});dialog.Content=panel;
        return dialog.ShowDialog()==true;
    }
    private void AuthorizeAndSave_Click(object sender,RoutedEventArgs e)
    {
        if(!model.CanReviewSave)return;
        if(model.Evidence.Any(i=>i.Retain&&!i.Reviewed) || model.NativeArtifacts.Any(i=>i.Retain&&!i.Reviewed))
        {MessageBox.Show(this,"Review each included image and native file before saving.","Privacy review incomplete");return;}
        if(!model.Evidence.Any(i=>i.Retain) && !model.SpecificationOnlyAcknowledged)
        {model.SelectedCategory="Evidence Review";MessageBox.Show(this,"No images are included. Select reviewed images, or explicitly choose a ZERO-image report in Advanced report options.","Choose report images");return;}
        var details=model.ContentsSummary+"\n\n"+model.RetentionPlanDetails+"\n\nUNRESOLVED ITEMS:\n"+model.Unresolved+"\n\n"+model.UntrackedSummary+
            "\n\nApprove and save confirms you reviewed the specifications and unresolved items and approve these exact PRIVATE report contents. Excluded originals remain in Working. Saving begins immediately after your confirmation.";
        if(!ConfirmScrollable("Review exact contents and save",details,"Approve and save"))return;
        model.SpecsReviewed=true;model.UnresolvedAcknowledged=true;model.UntrackedAcknowledged=true;model.PrivacyApproved=true;model.FinalApproved=true;
        if(model.Save.CanExecute(null))model.Save.Execute(null);
        else MessageBox.Show(this,model.SaveBlocker,"Saving requires attention");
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
