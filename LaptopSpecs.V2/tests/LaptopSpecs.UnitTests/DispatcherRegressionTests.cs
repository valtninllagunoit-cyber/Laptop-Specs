using System.IO;
using System.Text.Json;
using System.Windows;
using System.Windows.Data;
using System.Windows.Documents;
using System.Windows.Threading;
using Xunit;
using LaptopSpecs.App;
using LaptopSpecs.Core.Evidence;
using LaptopSpecs.Core.Infrastructure;

namespace LaptopSpecs.UnitTests;

public sealed class DispatcherRegressionTests
{
    public sealed class ReadOnlyState { public string Version => "ALPHA FIXTURE"; }

    [Fact]
    public void ReproduceDefaultRunBindingFailureWithReadOnlyState()
    {
        Exception? captured = null; bool defaultTwoWay = false;
        var thread = new Thread(() =>
        {
            defaultTwoWay = ((FrameworkPropertyMetadata)Run.TextProperty.GetMetadata(typeof(Run))).BindsTwoWayByDefault;
            try { BindingOperations.SetBinding(new Run(), Run.TextProperty, new Binding(nameof(InspectionViewModel.Version)) { Source = new InspectionViewModel(false) }); }
            catch (Exception error) { captured = error; }
        });
        thread.SetApartmentState(ApartmentState.STA); thread.Start(); Assert.True(thread.Join(TimeSpan.FromSeconds(10)));
        var path = Environment.GetEnvironmentVariable("LAPTOP_TEST_DIAGNOSTICS");
        if(path is not null) File.WriteAllText(Path.Combine(path,"Run-Binding-Reproduction.json"), JsonSerializer.Serialize(new { DefaultTwoWay=defaultTwoWay, Message=captured?.Message, StackTrace=captured?.StackTrace, CompleteException=captured?.ToString(), InnerException=captured?.InnerException?.ToString() }, new JsonSerializerOptions { WriteIndented=true }));
        Assert.True(defaultTwoWay);
        Assert.IsType<InvalidOperationException>(captured);
        Assert.Contains("read-only", captured!.Message, StringComparison.OrdinalIgnoreCase);
    }

    [Fact]
    public void ActualWindowLoadsResizesAndPumpsWithoutBindingExceptions()
    {
        Exception? failure = null; bool visible = false; int heartbeat = 0; BindingMode? versionMode = null; BindingMode? idMode = null;
        var thread = new Thread(() =>
        {
            var dispatcher = Dispatcher.CurrentDispatcher;
            dispatcher.UnhandledException += (_, e) => { failure = e.Exception; e.Handled = true; };
            MainWindow? window = null;
            try
            {
                window = new MainWindow(false); window.Show();
                var model = (InspectionViewModel)window.DataContext;
                Assert.False(model.Collect.CanExecute(null));
                model.StagingConsent=true;Assert.True(model.Collect.CanExecute(null));
                model.StagingConsent=false;Assert.False(model.Collect.CanExecute(null));
                var frame = new DispatcherFrame();
                var timer = new DispatcherTimer(DispatcherPriority.Background) { Interval = TimeSpan.FromMilliseconds(40) };
                timer.Tick += (_, _) =>
                {
                    heartbeat++;
                    model.SelectedCategory = heartbeat % 2 == 0 ? "Windows Version" : "CPU";
                    if(heartbeat == 3) { timer.Stop(); frame.Continue = false; }
                };
                timer.Start(); Dispatcher.PushFrame(frame);
                visible = window.IsVisible;
                versionMode = BindingOperations.GetBindingExpression((Run)window.FindName("VersionText"), Run.TextProperty)?.ParentBinding.Mode;
                idMode = BindingOperations.GetBindingExpression((Run)window.FindName("InspectionIdText"), Run.TextProperty)?.ParentBinding.Mode;
                window.Width = 1000; window.Height = 650; window.UpdateLayout();
                Assert.Empty(model.Evidence); Assert.Empty(model.Results); Assert.False(model.Save.CanExecute(null));
            }
            catch(Exception error) { failure = error; }
            finally { window?.Close(); dispatcher.InvokeShutdown(); }
        });
        thread.SetApartmentState(ApartmentState.STA); thread.Start(); Assert.True(thread.Join(TimeSpan.FromSeconds(15)));
        Assert.Null(failure); Assert.True(visible); Assert.Equal(3, heartbeat);
        Assert.Equal(BindingMode.OneWay, versionMode); Assert.Equal(BindingMode.OneWay, idMode);
    }

    [Fact]
    public void BackgroundEvidenceMutationIsRejectedBeforeChangingUiState()
    {
        Exception? failure = null; bool rejected = false; int count = -1;
        var thread = new Thread(() =>
        {
            try
            {
                var model = new InspectionViewModel(false);
                var record = new EvidenceRecord("fixture", "CPU", "TechnicianProvided", true, "Fixture", DateTimeOffset.UtcNow, [], "", "", []);
                var worker = new Thread(() => { try { model.AddEvidence(record); } catch(InvalidOperationException) { rejected = true; } });
                worker.Start(); worker.Join(); count = model.Evidence.Count;
            }
            catch(Exception error) { failure = error; }
        });
        thread.SetApartmentState(ApartmentState.STA); thread.Start(); Assert.True(thread.Join(TimeSpan.FromSeconds(10)));
        Assert.Null(failure); Assert.True(rejected); Assert.Equal(0, count);
    }

    [Fact]
    public async Task PrivateExceptionJournalPreservesMessageStackAndInnerException()
    {
        var root = Path.Combine(Path.GetTempPath(), "LaptopSpecs-V2-Exceptions", Guid.NewGuid().ToString("N"));
        Exception captured;
        try { try { throw new IOException("Inner fixture failure"); } catch(Exception inner) { throw new InvalidOperationException("Outer fixture operation", inner); } }
        catch(Exception error) { captured = error; }
        var id = await ExceptionJournal.WriteAsync(root, "Synthetic test operation", captured);
        var text = File.ReadAllText(Path.Combine(root, "Logs", "Private-Exception-" + id + ".json"));
        using var document = JsonDocument.Parse(text);
        var details = document.RootElement.GetProperty("Exception");
        Assert.Equal("Outer fixture operation", details.GetProperty("Message").GetString());
        Assert.Contains(nameof(PrivateExceptionJournalPreservesMessageStackAndInnerException), details.GetProperty("StackTrace").GetString());
        Assert.Equal("Inner fixture failure", details.GetProperty("InnerExceptions")[0].GetProperty("Message").GetString());
    }
}
