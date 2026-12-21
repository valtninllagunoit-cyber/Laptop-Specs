using System.IO;
using System.Reflection;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;
using LaptopSpecs.App;
using LaptopSpecs.Core.Diagnostics;
using LaptopSpecs.Core.Evidence;
using Xunit;
namespace LaptopSpecs.UnitTests;
public sealed class ReviewUsabilityTests
{
 private static void Sta(Action test){Exception? failure=null;var thread=new Thread(()=>{try{SynchronizationContext.SetSynchronizationContext(new DispatcherSynchronizationContext());test();}catch(Exception e){failure=e;}finally{Dispatcher.CurrentDispatcher.InvokeShutdown();}});thread.SetApartmentState(ApartmentState.STA);thread.Start();Assert.True(thread.Join(TimeSpan.FromSeconds(25)));if(failure is not null)throw new Exception("STA review fixture",failure);}
 private static void Targets(InspectionViewModel m,params CaptureTarget[] targets)=>typeof(InspectionViewModel).GetField("targets",BindingFlags.Instance|BindingFlags.NonPublic)!.SetValue(m,targets);
 private static IEnumerable<T> Descendants<T>(DependencyObject d)where T:DependencyObject {for(int i=0;i<VisualTreeHelper.GetChildrenCount(d);i++){var c=VisualTreeHelper.GetChild(d,i);if(c is T t)yield return t;foreach(var a in Descendants<T>(c))yield return a;}}
 [Fact]public void ExplicitCombinedChoiceReviewsAndIncludesOnlyThatImage()=>Sta(()=>{
  var m=new InspectionViewModel(false);m.SelectedCategory="Evidence Review";m.AddEvidence(Alpha3WorkspaceTests.Image("intel"));m.AddEvidence(Alpha3WorkspaceTests.Image("nvidia"));var first=m.Evidence[0];first.ReviewedAndIncluded=true;
  Assert.True(first.Reviewed);Assert.True(first.Retain);Assert.True(first.Record.Sensitive);Assert.False(m.Evidence[1].Reviewed);Assert.False(m.Evidence[1].Retain);Assert.False(m.PrivacyApproved);Assert.False(m.FinalApproved);
  first.ReviewedAndIncluded=false;Assert.False(first.Retain);Assert.True(first.Reviewed);
 });
 [Fact]public void BulkIncludesOnlyReviewedAndNeverNativeOrFinalApprovals()=>Sta(()=>{
  var m=new InspectionViewModel(false);m.SelectedCategory="Evidence Review";m.AddEvidence(Alpha3WorkspaceTests.Image("reviewed"));m.AddEvidence(Alpha3WorkspaceTests.Image("unreviewed"));m.Evidence[0].Reviewed=true;
  m.NativeArtifacts.Add(new(new NativeArtifact("fixture-native","Remote Management","SYNTHETIC.txt",[1,2,3],"FIXTURE"),()=>{}));
  m.SelectReviewedImages(true);Assert.True(m.Evidence[0].Retain);Assert.False(m.Evidence[1].Retain);Assert.False(m.Evidence[1].Reviewed);Assert.True(m.Evidence[0].Record.Sensitive);Assert.False(m.PrivacyApproved);Assert.False(m.FinalApproved);Assert.False(m.NativeArtifacts.Single().Retain);Assert.False(m.NativeArtifacts.Single().Reviewed);
  m.SelectReviewedImages(false);Assert.All(m.Evidence,e=>Assert.False(e.Retain));
 });
 [Fact]public void CoverageExposesExcludedIntelInsteadOfHidingItBehindNvidia()=>Sta(()=>{
  var m=new InspectionViewModel(false);Targets(m,new("intel","GPU","FIXTURE Intel",[]),new("nvidia","GPU","FIXTURE NVIDIA",[]));m.SelectedCategory="Evidence Review";m.AddEvidence(Alpha3WorkspaceTests.Image("intel"));m.AddEvidence(Alpha3WorkspaceTests.Image("nvidia"));m.Evidence[1].ReviewedAndIncluded=true;
  var intel=m.ReviewCoverage.Single(r=>r.Target.Id=="intel");Assert.Equal(1,intel.Captured);Assert.Equal(0,intel.Included);Assert.Contains("NOT IN REPORT",intel.Summary);Assert.Equal(1,m.ReviewCoverage.Single(r=>r.Target.Id=="nvidia").Included);Assert.Contains("FIXTURE Intel: 1 captured",m.RetentionPlanDetails);
 });
 [Fact]public void LaterSelectionInvalidatesPreviouslyAuthorizedContents()=>Sta(()=>{
  var m=new InspectionViewModel(false);m.SelectedCategory="Evidence Review";m.AddEvidence(Alpha3WorkspaceTests.Image());m.Evidence[0].ReviewedAndIncluded=true;m.PrivacyApproved=true;m.FinalApproved=true;
  m.SelectReviewedImages(false);Assert.False(m.PrivacyApproved);Assert.False(m.FinalApproved);Assert.False(m.SpecificationOnlyAcknowledged);
 });
 [Theory][InlineData(960,640)][InlineData(1280,800)]public void DeviceSelectorVisibleWithoutExpanderAndCheckboxTextWraps(double width,double height)=>Sta(()=>{
  var window=new MainWindow(false){Width=width,Height=height};window.ShowAdvanced(true);var m=(InspectionViewModel)window.DataContext;Targets(m,new("intel","GPU","FIXTURE Intel",[]),new("nvidia","GPU","FIXTURE NVIDIA",[]));m.SelectedCategory="GPU";m.AddEvidence(Alpha3WorkspaceTests.Image("intel"));window.Show();window.UpdateLayout();
  var expander=(Expander)window.FindName("DeviceSelection");Assert.False(expander.IsExpanded);var selector=(ComboBox)window.FindName("TargetSelector");Assert.True(selector.IsVisible);Assert.True(selector.ActualWidth>200);Assert.DoesNotContain(selector,Descendants<ComboBox>(expander));
  selector.SelectedItem=m.CategoryTargets.Last();Assert.Null(m.SelectedEvidence);selector.SelectedItem=m.CategoryTargets.First();Assert.NotNull(m.SelectedEvidence);
  var nav=(ColumnDefinition)window.FindName("NavigationColumn");Assert.Equal(165,nav.Width.Value);
  m.SelectedCategory="Evidence Review";window.Dispatcher.Invoke(()=>{},DispatcherPriority.ApplicationIdle);window.UpdateLayout();var check=Descendants<CheckBox>(window).First(c=>Equals(c.Content,"Reviewed for privacy — include image")&&c.IsVisible);Assert.True(check.ActualHeight>=40);Assert.True(check.ActualWidth>250,"Combined review control must provide a broad label click target");var text=Descendants<TextBlock>(check).Single(t=>t.Text=="Reviewed for privacy — include image");Assert.Equal(TextWrapping.Wrap,text.TextWrapping);Assert.True(text.ActualWidth<=check.ActualWidth-36,"Label must fit inside the checkbox content column");
  typeof(InspectionViewModel).GetProperty(nameof(InspectionViewModel.SavedFolder))!.SetValue(m,"SYNTHETIC UI CLOSED");window.Close();
 });
 [Fact]public void SaveControlClearlyNamesBothReviewAndSave()=>Sta(()=>{
  var window=new MainWindow(false);window.ShowAdvanced(true);var button=(Button)window.FindName("ReviewSaveButton");Assert.Equal("Review contents and save…",button.Content);Assert.False(((InspectionViewModel)window.DataContext).CanReviewSave);window.Show();window.Dispatcher.Invoke(()=>{},DispatcherPriority.ApplicationIdle);window.UpdateLayout();Assert.False(button.IsEnabled);window.Close();
 });
 [Fact]public void ExplicitFinalConfirmationStartsExactlyOneSyntheticBackgroundSave()=>Sta(()=>{
  var root=Path.Combine(Path.GetTempPath(),"LaptopSpecs-ReviewSave-SYNTHETIC",Guid.NewGuid().ToString("N"));var window=new MainWindow(false);window.ShowAdvanced(true);var m=(InspectionViewModel)window.DataContext;
  typeof(InspectionViewModel).GetField("root",BindingFlags.Instance|BindingFlags.NonPublic)!.SetValue(m,root);
  var results=(List<CollectorResult>)typeof(InspectionViewModel).GetField("results",BindingFlags.Instance|BindingFlags.NonPublic)!.GetValue(m)!;
  results.Add(new(1,"fixture","Identity","Complete",DateTimeOffset.UtcNow,DateTimeOffset.UtcNow,0,false,JsonSerializer.SerializeToElement(new{System=new{Manufacturer="SYNTHETIC",Model="FIXTURE"}}),[],[],JsonSerializer.SerializeToElement(new{Synthetic=true})));
  m.SelectedCategory="Evidence Review";m.AddEvidence(Alpha3WorkspaceTests.Image("synthetic-cpu","CPU"));m.Evidence.Single().ReviewedAndIncluded=true;window.Show();window.UpdateLayout();
  var button=(Button)window.FindName("ReviewSaveButton");Assert.True(button.IsEnabled);bool confirmed=false;
  Dispatcher.CurrentDispatcher.BeginInvoke(()=>{var dialog=window.OwnedWindows.Cast<Window>().Single(w=>w.Title=="Review exact contents and save");var approve=Descendants<Button>(dialog).Single(b=>Equals(b.Content,"Approve and save"));confirmed=true;approve.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));});
  button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));Assert.True(confirmed);
  var frame=new DispatcherFrame();var clock=System.Diagnostics.Stopwatch.StartNew();var timer=new DispatcherTimer{Interval=TimeSpan.FromMilliseconds(20)};timer.Tick+=(_,_)=>{if((m.SavedFolder is not null&&!m.Busy)||clock.Elapsed.TotalSeconds>20)frame.Continue=false;};timer.Start();Dispatcher.PushFrame(frame);timer.Stop();
  Assert.NotNull(m.SavedFolder);Assert.True(File.Exists(Path.Combine(m.SavedFolder!,"Report Data/Integrity Manifest.json")));Assert.Single(Directory.GetDirectories(Path.Combine(root,"OTHER PC REPORTS")));Assert.Single(Directory.GetFiles(Path.Combine(m.SavedFolder!,"Images"),"*.png"));
  button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));Assert.Single(Directory.GetDirectories(Path.Combine(root,"OTHER PC REPORTS")));window.Close();
 });

}
