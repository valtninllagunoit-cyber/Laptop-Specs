using System.Diagnostics;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Windows.Threading;
using Microsoft.Win32.SafeHandles;

namespace LaptopSpecs.App;

public sealed record TestAutomationRequest(string Token, string Command, string? Id=null);

/// <summary>Opt-in same-user, exact-controller local pipe. No shell, arbitrary path, save or approval commands.</summary>
public sealed class TestAutomationServer : IAsyncDisposable
{
    private readonly TestSessionOptions options;
    private readonly InspectionViewModel model;
    private readonly Dispatcher dispatcher;
    private readonly CancellationTokenSource stop=new();
    private readonly long controllerCreated;
    private readonly Task loop;
    public TestAutomationServer(TestSessionOptions options, InspectionViewModel model, Dispatcher dispatcher)
    {
        this.options=options;this.model=model;this.dispatcher=dispatcher;
        using var controller=Process.GetProcessById(options.ControllerPid);controllerCreated=controller.StartTime.ToUniversalTime().Ticks;
        loop=Task.Run(ListenAsync);
    }
    private async Task ListenAsync()
    {
        while(!stop.IsCancellationRequested)
        {
            try
            {
                using var pipe=new NamedPipeServerStream(options.Pipe,PipeDirection.InOut,1,PipeTransmissionMode.Byte,PipeOptions.Asynchronous|PipeOptions.CurrentUserOnly);
                await pipe.WaitForConnectionAsync(stop.Token);
                using var deadline=CancellationTokenSource.CreateLinkedTokenSource(stop.Token);deadline.CancelAfter(TimeSpan.FromSeconds(20));
                if(!GetNamedPipeClientProcessId(pipe.SafePipeHandle,out var peer) || peer!=options.ControllerPid)continue;
                using var controller=Process.GetProcessById(options.ControllerPid);
                if(controller.StartTime.ToUniversalTime().Ticks!=controllerCreated)continue;
                var header=new byte[4];await pipe.ReadExactlyAsync(header,deadline.Token);var length=BitConverter.ToInt32(header);
                if(length<=0 || length>16384)continue;
                var bytes=new byte[length];await pipe.ReadExactlyAsync(bytes,deadline.Token);
                var request=JsonSerializer.Deserialize<TestAutomationRequest>(bytes);
                object response;
                if(request is null || !CryptographicOperations.FixedTimeEquals(Encoding.UTF8.GetBytes(request.Token??""),Encoding.UTF8.GetBytes(options.Token)))
                    response=new{Ok=false,Error="Authentication failed"};
                else
                {
                    try
                    {
                        // Both reads and mutations of the actual view model are marshalled to its owning dispatcher.
                        var operation=await dispatcher.InvokeAsync(()=>model.AutomateAsync(request.Command,request.Id));
                        response=new{Ok=true,Result=await operation};
                    }
                    catch(Exception e){response=new{Ok=false,Error=e.Message,Type=e.GetType().Name};}
                }
                var output=JsonSerializer.SerializeToUtf8Bytes(response);
                if(output.Length>2*1024*1024)throw new InvalidDataException("Automation result limit exceeded");
                await pipe.WriteAsync(BitConverter.GetBytes(output.Length),deadline.Token);await pipe.WriteAsync(output,deadline.Token);await pipe.FlushAsync(deadline.Token);
            }
            catch(OperationCanceledException)when(stop.IsCancellationRequested){break;}
            catch(Exception e)when(e is IOException or OperationCanceledException or JsonException or ArgumentException or InvalidOperationException){/* Reject connection; next bounded client can retry. */}
        }
    }
    public async ValueTask DisposeAsync(){stop.Cancel();await loop;stop.Dispose();}
    [DllImport("kernel32.dll",SetLastError=true)]private static extern bool GetNamedPipeClientProcessId(SafePipeHandle pipe,out uint pid);
}
