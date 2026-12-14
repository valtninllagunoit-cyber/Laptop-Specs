using System.Diagnostics;
using System.IO;
using System.Text.Json;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Threading;
using Xunit;

namespace LaptopSpecs.UnitTests;

public sealed class OffscreenGpuNavigationTests
{
    [Fact]public void ActualUiaOffscreenGpuIsMappedAndInvokedWithoutAssumedIndex()
    {
        Exception? failure=null;var thread=new Thread(()=>
        {
            var dispatcher=Dispatcher.CurrentDispatcher;SynchronizationContext.SetSynchronizationContext(new DispatcherSynchronizationContext(dispatcher));
            dispatcher.BeginInvoke(async()=>
            {
                Window? window=null;
                try
                {
                    var content=new StackPanel();var selected=false;
                    Button Gpu(int index,string name){var labels=new StackPanel();labels.Children.Add(new TextBlock{Text="GPU "+index});labels.Children.Add(new TextBlock{Text=name});var b=new Button{Content=labels,Width=150,Height=70,HorizontalAlignment=HorizontalAlignment.Left};AutomationProperties.SetName(b,"GPU "+index);return b;}
                    content.Children.Add(Gpu(2,"SYNTHETIC INTEGRATED"));content.Children.Add(new Border{Height=500});var offscreen=Gpu(7,"SYNTHETIC DISCRETE");offscreen.Click+=(_,_)=>selected=true;content.Children.Add(offscreen);
                    window=new Window{Title="SYNTHETIC GPU NAVIGATION FIXTURE",Width=900,Height=400,Content=new ScrollViewer{Height=180,VerticalAlignment=VerticalAlignment.Top,Content=content}};window.Show();window.UpdateLayout();
                    var root=Path.Combine(Path.GetTempPath(),"LS-GPU-SYNTHETIC-"+Guid.NewGuid().ToString("N"));Directory.CreateDirectory(root);var script=Path.Combine(root,"probe.ps1");
                    await File.WriteAllTextAsync(script,"param([long]$Handle,[string]$Scripts)\n$ErrorActionPreference='Stop'\n. (Join-Path $Scripts 'Core.ps1')\n. (Join-Path $Scripts 'ScreenshotCapture.ps1')\nAdd-Type -AssemblyName UIAutomationClient,UIAutomationTypes\n$root=[Windows.Automation.AutomationElement]::FromHandle([IntPtr]$Handle)\n$entries=@(Get-PerformanceEntries15 ([IntPtr]$Handle))\nSelect-PerformanceGpu164 $root 7\n$entries|ConvertTo-Json -Depth 5 -Compress\n");
                    var start=new ProcessStartInfo(Path.Combine(Environment.SystemDirectory,"WindowsPowerShell","v1.0","powershell.exe")){UseShellExecute=false,CreateNoWindow=true,WorkingDirectory=root,RedirectStandardOutput=true,RedirectStandardError=true};
                    foreach(var arg in new[]{"-NoProfile","-STA","-ExecutionPolicy","Bypass","-File",script,"-Handle",new WindowInteropHelper(window).Handle.ToInt64().ToString(),"-Scripts",Path.Combine(AppContext.BaseDirectory,"scripts","Legacy","Scripts")})start.ArgumentList.Add(arg);
                    using var process=Process.Start(start)!;var output=process.StandardOutput.ReadToEndAsync();var errors=process.StandardError.ReadToEndAsync();using var deadline=new CancellationTokenSource(TimeSpan.FromSeconds(20));await process.WaitForExitAsync(deadline.Token);Assert.Equal(0,process.ExitCode);
                    var entries=JsonSerializer.Deserialize<JsonElement>(await output).EnumerateArray().ToArray();Assert.Contains(entries,e=>e.GetProperty("Index").GetInt32()==7 && e.GetProperty("NavigationVerified").GetBoolean() && e.GetProperty("Names").ToString().Contains("SYNTHETIC DISCRETE"));
                    await Task.Delay(50);Assert.True(selected,"The actual offscreen provider's InvokePattern must reach its matching button");Assert.True(string.IsNullOrWhiteSpace(await errors));
                }
                catch(Exception e){failure=e;}
                finally{window?.Close();dispatcher.InvokeShutdown();}
            });Dispatcher.Run();
        });thread.SetApartmentState(ApartmentState.STA);thread.Start();Assert.True(thread.Join(TimeSpan.FromSeconds(30)));if(failure is not null)throw new Exception("Actual UIA fixture failed",failure);
    }
}
