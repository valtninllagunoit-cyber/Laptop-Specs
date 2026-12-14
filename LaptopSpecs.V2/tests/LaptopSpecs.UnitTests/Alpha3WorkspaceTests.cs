using System.Diagnostics;
using System.IO;
using System.Drawing;
using System.Drawing.Imaging;
using System.Text.Json;
using LaptopSpecs.Core.Evidence;
using Xunit;

namespace LaptopSpecs.UnitTests;

public sealed class Alpha3WorkspaceTests
{
    private static string Temp()=>Path.Combine(Path.GetTempPath(),"LaptopSpecs-Alpha3-SYNTHETIC",Guid.NewGuid().ToString("N"));
    internal static EvidenceRecord Image(string target="fixture-gpu",string category="GPU")
    {
        using var bitmap=new Bitmap(320,180);using var g=Graphics.FromImage(bitmap);g.Clear(Color.Blue);
        using var stream=new MemoryStream();bitmap.Save(stream,ImageFormat.Png);var bytes=stream.ToArray();
        return new(Guid.NewGuid().ToString("N"),category,"TechnicianProvided",true,"SYNTHETIC TEST FIXTURE",DateTimeOffset.UtcNow,bytes,PngVerifier.Verify(bytes).Hash,"NO LIVE HARDWARE",[],DeviceId:target,DeviceLabel:target);
    }
    [Fact]public async Task ConsentIsRequiredBeforeCreatingWorkspace()
    {var path=Temp();await Assert.ThrowsAsync<InvalidOperationException>(()=>EvidenceWorkspace.CreateAsync(path,"abcdef123456",DateTimeOffset.UtcNow,false));Assert.False(Directory.Exists(path));}
    [Fact]public async Task StagedPngSurvivesNewReaderAndResetsPrivacy()
    {var path=Temp();var w=await EvidenceWorkspace.CreateAsync(path,"abcdef123456",DateTimeOffset.UtcNow,true);var image=Image() with{Retain=true,PrivacyReviewed=true};await w.StageImageAsync(image);var r=EvidenceWorkspace.Read(path);Assert.Empty(r.Issues);var recovered=Assert.Single(r.Images);Assert.Equal(image.Png,recovered.Png);Assert.False(recovered.Retain);Assert.False(recovered.PrivacyReviewed);Assert.Equal(image.DeviceId,recovered.DeviceId);Assert.Contains("Recovered",recovered.RecoveryStatus);}
    [Fact]public async Task DuplicateEvidenceIdIsRejectedWithoutReplacingPixels()
    {var path=Temp();var w=await EvidenceWorkspace.CreateAsync(path,"abcdef123456",DateTimeOffset.UtcNow,true);var image=Image();await w.StageImageAsync(image);await Assert.ThrowsAsync<InvalidDataException>(()=>w.StageImageAsync(image));Assert.Single(EvidenceWorkspace.Read(path).Images);}
    [Fact]public async Task CorruptedPngIsNotRecoveredButOriginalManifestPreserved()
    {var path=Temp();var w=await EvidenceWorkspace.CreateAsync(path,"abcdef123456",DateTimeOffset.UtcNow,true);var image=Image();await w.StageImageAsync(image);File.WriteAllBytes(Path.Combine(path,image.Id+".png"),[1,2,3]);var r=EvidenceWorkspace.Read(path);Assert.Empty(r.Images);Assert.Single(r.Issues);Assert.Single(r.Manifest.Images);}
    [Fact]public async Task HashMismatchWithSameLengthIsRejected()
    {var path=Temp();var w=await EvidenceWorkspace.CreateAsync(path,"abcdef123456",DateTimeOffset.UtcNow,true);var image=Image();await w.StageImageAsync(image);var bytes=(byte[])image.Png.Clone();bytes[^1]^=1;File.WriteAllBytes(Path.Combine(path,image.Id+".png"),bytes);Assert.Empty(EvidenceWorkspace.Read(path).Images);}
    [Fact]public async Task ChangedMediaIdentityPreventsRecovery()
    {var path=Temp();await EvidenceWorkspace.CreateAsync(path,"abcdef123456",DateTimeOffset.UtcNow,true);var file=Path.Combine(path,"Evidence Workspace.json");var m=EvidenceWorkspace.Read(path).Manifest;File.WriteAllText(file,JsonSerializer.Serialize(m with{Volume="DIFFERENT VOLUME"}));Assert.Throws<IOException>(()=>EvidenceWorkspace.Read(path));}
    [Fact]public async Task OtherLaptopCannotResumeOldHardwareContext()
    {var path=Temp();await EvidenceWorkspace.CreateAsync(path,"abcdef123456",DateTimeOffset.UtcNow,true);var file=Path.Combine(path,"Evidence Workspace.json");var m=EvidenceWorkspace.Read(path).Manifest;File.WriteAllText(file,JsonSerializer.Serialize(m with{Machine="OTHER LAPTOP"}));Assert.Throws<IOException>(()=>EvidenceWorkspace.Read(path));}
    [Fact]public async Task DuplicateManifestEntriesRejectRecovery()
    {var path=Temp();var w=await EvidenceWorkspace.CreateAsync(path,"abcdef123456",DateTimeOffset.UtcNow,true);await w.StageImageAsync(Image());var m=EvidenceWorkspace.Read(path).Manifest;File.WriteAllText(Path.Combine(path,"Evidence Workspace.json"),JsonSerializer.Serialize(m with{Images=[m.Images[0],m.Images[0]]}));Assert.Throws<InvalidDataException>(()=>EvidenceWorkspace.Read(path));}
    [Fact]public async Task CancelledWriteDoesNotPublishManifestEntry()
    {var path=Temp();var w=await EvidenceWorkspace.CreateAsync(path,"abcdef123456",DateTimeOffset.UtcNow,true);using var cancel=new CancellationTokenSource();cancel.Cancel();await Assert.ThrowsAnyAsync<OperationCanceledException>(()=>w.StageImageAsync(Image(),cancel.Token));Assert.Empty(EvidenceWorkspace.Read(path).Images);}
    [Theory][InlineData(false)][InlineData(true)]public async Task InjectedDiskFullAndDeniedPreserveCommittedEvidence(bool denied)
    {var path=Temp();bool fail=false;var w=await EvidenceWorkspace.CreateAsync(path,"abcdef123456",DateTimeOffset.UtcNow,true,beforeWrite:(file,_)=>{if(fail && file.EndsWith(".png")){if(denied)throw new UnauthorizedAccessException("SYNTHETIC denied");throw new IOException("SYNTHETIC insufficient space",unchecked((int)0x80070070));}});await w.StageImageAsync(Image("first"));fail=true;await Assert.ThrowsAnyAsync<Exception>(()=>w.StageImageAsync(Image("second")));Assert.Single(EvidenceWorkspace.Read(path).Images);}
    [Fact]public async Task NativeArtifactsAreDurableAndExcludedOnRecovery()
    {var path=Temp();var w=await EvidenceWorkspace.CreateAsync(path,"abcdef123456",DateTimeOffset.UtcNow,true);byte[] bytes=[1,2,3];await w.StageNativeAsync(new(Guid.NewGuid().ToString("N"),"Battery","fixture.xml",bytes,Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(bytes)),true,true));var native=Assert.Single(EvidenceWorkspace.Read(path).Native);Assert.Equal(bytes,native.Bytes);Assert.False(native.Retain);Assert.False(native.PrivacyReviewed);}
    [Fact]public async Task DiscardIsExplicitLogicalStateAndDoesNotEraseFiles()
    {var path=Temp();var w=await EvidenceWorkspace.CreateAsync(path,"abcdef123456",DateTimeOffset.UtcNow,true);var image=Image();await w.StageImageAsync(image);await w.DiscardAsync();Assert.Throws<InvalidDataException>(()=>EvidenceWorkspace.Read(path));Assert.True(File.Exists(Path.Combine(path,image.Id+".png")));await Assert.ThrowsAsync<InvalidOperationException>(()=>w.StageImageAsync(Image()));}
    [Fact]public async Task KilledWriterLeavesDetectableUncommittedArtifact()
    {
        var path=Temp();await EvidenceWorkspace.CreateAsync(path,"abcdef123456",DateTimeOffset.UtcNow,true);
        var pending=Path.Combine(path,"fixture.png.pending-terminated");var ready=Path.Combine(path,"ready");
        var script=Path.Combine(path,"synthetic-writer.ps1");File.WriteAllText(script,"[IO.File]::WriteAllBytes('"+pending+"',[byte[]](1,2,3));[IO.File]::WriteAllText('"+ready+"','ready');Start-Sleep -Seconds 30");
        var start=new ProcessStartInfo(Path.Combine(Environment.SystemDirectory,"WindowsPowerShell","v1.0","powershell.exe")){UseShellExecute=false,CreateNoWindow=true};foreach(var s in new[]{"-NoProfile","-File",script})start.ArgumentList.Add(s);
        using var child=Process.Start(start)!;var deadline=Stopwatch.StartNew();while(!File.Exists(ready)&&deadline.Elapsed<TimeSpan.FromSeconds(8))await Task.Delay(50);
        try{Assert.True(File.Exists(ready));}finally{if(!child.HasExited)child.Kill(true);await child.WaitForExitAsync();}
        var recovery=EvidenceWorkspace.Read(path);Assert.Empty(recovery.Images);Assert.Contains(recovery.Issues,i=>i.StartsWith("Uncommitted artifact:"));
    }
}
