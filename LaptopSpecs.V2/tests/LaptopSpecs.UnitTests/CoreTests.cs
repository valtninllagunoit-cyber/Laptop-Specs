using System.IO;
using System.Drawing;
using System.Drawing.Imaging;
using System.Text.Json;
using LaptopSpecs.Core.Diagnostics;
using LaptopSpecs.Core.Evidence;
using LaptopSpecs.Core.Infrastructure;
using LaptopSpecs.Core.Reporting;
using LaptopSpecs.Core.Review;
using Xunit;

namespace LaptopSpecs.UnitTests;

public sealed class CoreTests
{
    [Fact] public void InactiveSettingsProofStillRequiresVerifiedPageAndMatchingCrop(){
        // Synthetic protocol fixture only. No output is staged as inspection evidence.
        var target=new CaptureTarget("test","Windows Activation","Fixture",[]);
        byte[] Payload(string crop,bool verified)=>JsonSerializer.SerializeToUtf8Bytes(new{
            SchemaVersion=1,Nonce="test",TargetId=target.Id,target.Category,Seconds=0,Error="",Artifacts=Array.Empty<object>(),
            Pages=new[]{new {Png=Convert.ToBase64String(Png()),Provenance=new {Category="Activation",CaptureMethod="PrintWindow fixture",
                ActivationState="Not active",PrivacyCrop=new{ActivationState=crop},RenderedStatus=new{Rendered=true},ProcessCreated=1,ProcessId=1,Handle=1,PageVerified=verified}}}});
        Assert.Equal("Captured",HybridEvidenceRunner.Parse(Payload("Not active",true),target,"test",false).Outcome.Status);
        Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.Parse(Payload("Active",true),target,"test",false));
        Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.Parse(Payload("Not active",false),target,"test",false));
    }
    [Theory]
    [InlineData(0,0,"Not activated")]
    [InlineData(1,0,"Permanently activated")]
    [InlineData(1,150,"Activated with expiration")]
    [InlineData(2,0,"Initial grace")]
    [InlineData(3,0,"Additional grace")]
    [InlineData(4,0,"Non-genuine grace")]
    [InlineData(5,0,"Notification mode")]
    [InlineData(6,0,"Extended grace")]
    [InlineData(99,0,"Unknown")]
    public void InstalledLicensingClassification(int code,int remaining,string label){
        var windows=JsonSerializer.SerializeToElement(new{Activation=new[]{new{LicenseStatus=code,RemainingMinutes=remaining,Channel="Retail"}},
            EmbeddedOemKey="Not detected"});
        var review=ActivationReview.Read(windows,null);
        Assert.StartsWith(label,review.Finding);
        Assert.Equal("Not detected",review.EmbeddedOemKey);
    }
    [Fact] public void UncertainOrConflictingLicensingIsExplicit(){
        var windows=JsonSerializer.SerializeToElement(new{Activation=new[]{new{LicenseStatus=1,Channel="KMS",RemainingMinutes=0}},EmbeddedOemKey="Detected"});
        var review=ActivationReview.Read(windows,"""{"ActivationState":"Not active"}""");
        Assert.Contains("Conflict",review.Finding);
        Assert.Contains("unverified",review.Licensing);
        Assert.Equal("Detected",review.EmbeddedOemKey);
        Assert.Equal("Unable to determine",ActivationReview.Read(default,null).EmbeddedOemKey);
        Assert.StartsWith("Unknown",ActivationReview.Read(JsonSerializer.SerializeToElement(new{Activation=new[]{new{Edition="Core",LicenseStatus=1}},ReleaseInfo=new{EditionID="Professional"}}),null).Finding);
    }
    [Fact] public async Task InactiveWindowsDoesNotBlockPartialPortableReport(){
        var snapshot=Snapshot() with {Collectors=[Data("Windows",new{Activation=new[]{new{LicenseStatus=0}},EmbeddedOemKey="Not detected"})]};
        var saved=await ReportWriter.SaveAsync(Path.Combine(Temp(),"LAPTOP REPORTS"),snapshot,null,default);
        var html=File.ReadAllText(Directory.GetFiles(saved.Folder,"*.html").Single());
        Assert.Contains("Not activated",html);
        Assert.Contains("../../DIAGNOSTICS/"+snapshot.InspectionId+"/PERFORMANCE-SUMMARY.md",html);
        Assert.True(saved.FilesVerified>0);
    }
    [Fact] public async Task RecoverInterruptedJournalAndProducePrivateSafeDigest(){
        var root=Temp();const string id="1234aaaabbbb";
        await CaptureJournal.WriteAsync(root,id,new("a","Inspection","","Automatic","Package verification","Verified",0.1));
        File.AppendAllText(PerformanceJournal.Timeline(root,id),"{broken");
        var start=DateTimeOffset.UtcNow;
        await CaptureJournal.WriteBatchAsync(root,id,[
            new("b","GPU","private-id","Retry","Attempt","Started",0,"sidebar association"){AttemptNumber=2},
            new DiagnosticEvent("b","GPU","private-id","Retry","Attempt","Timeout",3,"password=private-value"){TimeoutSeconds=3}.Ended(start),
            new("c","Inspection","","Automatic","Automatic critical path","Cancelled",4),
            new("d","Inspection","","Manual","Background save","Started",0)]);
        PerformanceJournal.Export(root,id,"Laptop Specs v2.0.0 Alpha 4.9 Quick Inspection · 2.0.0-alpha.4.9-quick+00000000","",[
            Data("Identity",new{System=new{Manufacturer="Synthetic",Model="Fixture"}}),
            Data("Cpu",new{Processors=new[]{new{Name="private@example.test"}}})],5,null,
            [new("one","GPU",true),new("private-id","GPU",false)],["Storage"]);
        var folder=PerformanceJournal.Folder(root,id);
        var md=File.ReadAllText(Path.Combine(folder,"PERFORMANCE-SUMMARY.md"));
        var json=File.ReadAllText(Path.Combine(folder,"PERFORMANCE-SUMMARY.json"));
        Assert.Contains("GPU #2",md);Assert.Contains("1/2 planned",md);Assert.Contains("Cancelled",md);
        foreach(var marker in new[]{"private-id","private-value","private@example.test","password="})Assert.DoesNotContain(marker,md+json);
        Assert.DoesNotContain("private-value",File.ReadAllText(PerformanceJournal.Timeline(root,id)));
        using var doc=JsonDocument.Parse(json);
        foreach(var name in new[]{"Retries","TimeoutEvents","Missing","Unfinished","UnresolvedDiscovery"})Assert.Equal(1,doc.RootElement.GetProperty(name).GetArrayLength());
    }
    private static CollectorResult Result(string nonce = "fixture") => new(1, nonce, "Cpu", "Partial", DateTimeOffset.UtcNow.AddSeconds(-1), DateTimeOffset.UtcNow,
        1, false, JsonSerializer.SerializeToElement(new { Model = "SYNTHETIC CPU", Unknown = (string?)null }), ["Synthetic warning"], [], JsonSerializer.SerializeToElement(new { Engine = "Fixture" }));
    private static ApprovalState Approved() => new() { SpecificationsReviewed = true, UnresolvedAcknowledged = true, PrivacyPlanApproved = true, FinalAuthorized = true };
    private static byte[] Png()
    {
        using var bitmap = new Bitmap(320, 180); using var graphics = Graphics.FromImage(bitmap);
        graphics.Clear(Color.White); graphics.FillRectangle(Brushes.Blue, 0, 0, 100, 100);
        using var stream = new MemoryStream(); bitmap.Save(stream, ImageFormat.Png); return stream.ToArray();
    }
    private static InspectionSnapshot Snapshot()
    {
        var bytes = Png(); var hash = PngVerifier.Verify(bytes).Hash;
        return new(Guid.NewGuid().ToString("N")[..12], DateTimeOffset.UtcNow, "SYNTHETIC FIXTURE", [Result()],
            [new(Guid.NewGuid().ToString("N"), "CPU", "TechnicianProvided", true, "Synthetic unit fixture", DateTimeOffset.UtcNow, bytes, hash,
                "NO LIVE WINDOW", [], true, true)], Approved(), ["UNKNOWN fixture preserved"]);
    }
    private static string Temp() => Path.Combine(Path.GetTempPath(), "LaptopSpecs-V2-Tests", Guid.NewGuid().ToString("N"));

    [Theory] [InlineData(1,2)] [InlineData(2,2)] [InlineData(4,3)] [InlineData(64,3)]
    public void HostsRemainBoundedAndEachCollectorRunsOnce(int processors,int limit)
    {
        Assert.Equal(limit,CollectorRunner.Concurrency(processors));
        Assert.Equal(CollectorRunner.Supported.Order(),CollectorRunner.Scheduled().Order());
        Assert.Equal(new[]{"Storage","Graphics","Identity"},CollectorRunner.Scheduled().Take(3));
    }
    [Fact] public async Task IntendedBytesAndBothReadbacksAgree()
    {
        var snapshot=Snapshot();
        var saved=await ReportWriter.SaveAsync(Temp(),snapshot,null,default);
        Assert.Equal(6,saved.Timings.Length);
        Assert.All(saved.Timings,s=>Assert.True(s.Seconds>=0));
        Assert.Contains(saved.Timings,t=>t.Stage=="Staged report read-back");
        Assert.Contains(saved.Timings,t=>t.Stage=="Commit and final report read-back");
        var png=Directory.GetFiles(saved.Folder,"*.png",SearchOption.AllDirectories).Single();
        Assert.Equal(snapshot.Evidence[0].Png,File.ReadAllBytes(png));
        var bytes=File.ReadAllBytes(png);
        bytes[0]^=1;
        File.WriteAllBytes(png,bytes);
        Assert.Throws<InvalidDataException>(()=>ReportWriter.Verify(saved.Folder));
        File.Delete(png);
        Assert.Throws<InvalidDataException>(()=>ReportWriter.Verify(saved.Folder));
    }
    [Fact] public async Task TimelineRetainsNestedDurationsAndSeparatesReview()
    {
        var root=Temp();const string id="0123456789ab";
        var events=Enumerable.Range(1,12).Select(n=>new DiagnosticEvent("id","CPU","","Automatic","Attempt","Completed",n)).ToList();
        events.Add(new("id","Inspection","","Manual","Review","Completed",900));
        await CaptureJournal.WriteBatchAsync(root,id,events);
        PerformanceJournal.Export(root,id,"testing+abcd1234","synthetic",[Result()],940,
            [new("item","CPU","","Preview","Thumbnail including queue","Completed",0.03)]);
        using var json=JsonDocument.Parse(File.ReadAllText(Path.Combine(PerformanceJournal.Folder(root,id),"Performance-Details.json")));
        var facts=json.RootElement.GetProperty("Facts");
        Assert.Equal(900,facts.GetProperty("ReviewSeconds").GetDouble());
        Assert.Equal("abcd1234",facts.GetProperty("Build").GetString());
        Assert.Equal(1,facts.GetProperty("PreviewCount").GetInt32());
        Assert.Equal(10,json.RootElement.GetProperty("Slowest").GetArrayLength());
        Assert.Equal(12,json.RootElement.GetProperty("Slowest")[0].GetProperty("Seconds").GetDouble());
    }
    [Fact] public void VersionedCollectorContractPreservesPartialObservations()
    {
        var result = CollectorContract.Parse(JsonSerializer.Serialize(Result()), "Cpu", "fixture");
        Assert.Equal("Partial", result.Status); Assert.Equal("SYNTHETIC CPU", result.Observations.GetProperty("Model").GetString());
        Assert.Equal(JsonValueKind.Null, result.Observations.GetProperty("Unknown").ValueKind);
    }
    [Theory] [InlineData("{}")] [InlineData("not json")] [InlineData("[]")]
    public void MalformedContractsFail(string text) => Assert.ThrowsAny<Exception>(() => CollectorContract.Parse(text, "Cpu", "fixture"));
    [Fact] public void DifferentNonceAndSchemaFail()
    {
        Assert.Throws<InvalidDataException>(() => CollectorContract.Parse(JsonSerializer.Serialize(Result("other")), "Cpu", "fixture"));
        Assert.Throws<InvalidDataException>(() => CollectorContract.Parse(JsonSerializer.Serialize(Result() with { SchemaVersion = 2 }), "Cpu", "fixture"));
    }
    [Theory] [InlineData("../escape")] [InlineData("folder/../escape")] [InlineData("C:\\outside")]
    public void WorkspaceEscapeFails(string path) => Assert.Throws<IOException>(() => SafePaths.Child(Temp(), path));
    [Fact] public void RelativePathsSupportSpacesAndUnicode()
    {
        var root = Temp(); Assert.StartsWith(root, SafePaths.Child(root, "USB path 检/inspection.json"));
    }
    [Fact] public void ApprovalsWorkInBothOrdersAndHaveScopedInvalidation()
    {
        var state = new ApprovalState { FinalAuthorized = true }; state.UnresolvedAcknowledged = true;
        Assert.True(state.FinalAuthorized); Assert.True(state.UnresolvedAcknowledged);
        state.SpecificationsReviewed = true; state.PrivacyPlanApproved = true; state.EvidenceChanged();
        Assert.True(state.SpecificationsReviewed); Assert.True(state.UnresolvedAcknowledged); Assert.False(state.FinalAuthorized); Assert.False(state.PrivacyPlanApproved);
        state.PrivacyPlanApproved = true; state.FactsChanged(); Assert.True(state.PrivacyPlanApproved); Assert.False(state.SpecificationsReviewed);
    }
    [Fact] public void SensitiveRetentionNeedsImageReview()
    {
        var snapshot = Snapshot(); var image = snapshot.Evidence[0] with { PrivacyReviewed = false };
        Assert.Contains("Review each retained image", snapshot.Approval.Blocker(false, true, [image]));
        Assert.NotNull(snapshot.Approval.Blocker(true, true, snapshot.Evidence));
    }
    [Fact] public void PngDecodingAndHashAreIndependent()
    {
        var bytes = Png(); Assert.Equal(320, PngVerifier.Verify(bytes).Width);
        Assert.Throws<InvalidDataException>(() => PngVerifier.Verify([1, 2, 3]));
        Assert.Equal(64, PngVerifier.Verify(bytes).Hash.Length);
    }
    [Fact] public void ExplicitImportKeepsTechnicianProvenanceAndStartsExcluded()
    {
        var folder = Temp(); Directory.CreateDirectory(folder); var path = Path.Combine(folder, "chosen.png"); File.WriteAllBytes(path, Png());
        var evidence = PngVerifier.Import(path, "GPU"); Assert.Equal("TechnicianProvided", evidence.Kind); Assert.False(evidence.Retain); Assert.False(evidence.PrivacyReviewed); Assert.Contains("chosen.png", evidence.IdentityProof);
    }
    [Fact] public async Task SaveVerifiesThenDetectsTamperingAndUntrackedFiles()
    {
        var result = await ReportWriter.SaveAsync(Temp(), Snapshot(), null, default);
        ReportWriter.Verify(result.Folder);
        var json = File.ReadAllText(Path.Combine(result.Folder, "Report Data/Inspection.json"));
        Assert.Contains("NOT VERIFIED", json); Assert.Contains("UNKNOWN fixture", json); Assert.Contains("TechnicianProvided", json);
        File.WriteAllText(Path.Combine(result.Folder, "untracked.txt"), "fixture"); Assert.Throws<InvalidDataException>(() => ReportWriter.Verify(result.Folder));
        File.Delete(Path.Combine(result.Folder, "untracked.txt")); File.AppendAllText(Path.Combine(result.Folder, "Report Data/Laptop Specifications.txt"), "tampered");
        Assert.Throws<InvalidDataException>(() => ReportWriter.Verify(result.Folder));
    }
    [Fact] public async Task UnapprovedSaveAndDuplicateSaveAreRejected()
    {
        var snapshot = Snapshot(); var root = Temp(); snapshot.Approval.FinalAuthorized = false;
        await Assert.ThrowsAsync<InvalidOperationException>(() => ReportWriter.SaveAsync(root, snapshot, null, default));
        snapshot.Approval.FinalAuthorized = true; await ReportWriter.SaveAsync(root, snapshot, null, default);
        await Assert.ThrowsAsync<IOException>(() => ReportWriter.SaveAsync(root, snapshot, null, default));
        Assert.Single(Directory.GetDirectories(root), p => !Path.GetFileName(p).StartsWith("INCOMPLETE-"));
    }
    [Fact] public async Task CancellationPreservesIncompleteStageWithoutPublishing()
    {
        var root = Temp(); using var stop = new CancellationTokenSource();
        var progress = new InlineProgress(s => { if (s == "Hashing report artifacts") stop.Cancel(); });
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => ReportWriter.SaveAsync(root, Snapshot(), progress, stop.Token));
        Assert.All(Directory.GetDirectories(root), p => Assert.StartsWith("INCOMPLETE-", Path.GetFileName(p)));
        Assert.NotEmpty(Directory.GetFiles(root, "Inspection.json", SearchOption.AllDirectories));
    }
    [Fact] public async Task AChangedEvidenceHashCannotBeSaved()
    {
        var snapshot = Snapshot(); snapshot.Evidence[0].Png[20] ^= 1;
        await Assert.ThrowsAnyAsync<Exception>(() => ReportWriter.SaveAsync(Temp(), snapshot, null, default));
    }
    [Fact] public async Task ExistingFileIsNeverOverwrittenAsADestination()
    {
        var root = Temp(); Directory.CreateDirectory(root); var file = Path.Combine(root, "blocked"); File.WriteAllText(file, "preserve");
        await Assert.ThrowsAnyAsync<IOException>(() => ReportWriter.SaveAsync(file, Snapshot(), null, default));
        Assert.Equal("preserve", File.ReadAllText(file));
    }
    [Fact] public async Task UntrackedPngNeedsAnExplicitUnchangedExclusion()
    {
        var workspace = Temp(); Directory.CreateDirectory(workspace); var file = Path.Combine(workspace, "manually-chosen.png"); File.WriteAllBytes(file, Png());
        var snapshot = Snapshot() with { SourceWorkspace = workspace };
        await Assert.ThrowsAsync<InvalidDataException>(() => ReportWriter.SaveAsync(Temp(), snapshot, null, default));
        var exclusions = UntrackedEvidence.Inventory(workspace);
        var saved = await ReportWriter.SaveAsync(Temp(), snapshot with { ReviewedUntrackedExclusions = exclusions }, null, default);
        Assert.True(File.Exists(file)); Assert.Contains("manually-chosen.png", File.ReadAllText(Path.Combine(saved.Folder, "Report Data/Inspection.json")));
        File.AppendAllText(file, "changed"); Assert.Throws<InvalidDataException>(() => UntrackedEvidence.VerifyExclusions(workspace, exclusions));
    }
    [Fact] public void ImportRequiresASpecificEvidenceCategory()
        => Assert.Throws<ArgumentException>(() => PngVerifier.Import("unused", "Final Report"));
    private sealed class InlineProgress(Action<string> callback) : IProgress<string> { public void Report(string value) => callback(value); }

    private static CollectorResult Data(string name,object fields)=>GalleryFixture.Result(name) with{Observations=JsonSerializer.SerializeToElement(fields)};
    private static CollectorResult Machine(int pc,int chassis)=>Data("Identity",new{System=new{Manufacturer="HP",Model="HP Demo",PCSystemType=pc},Enclosure=new{ChassisTypes=new[]{chassis}}});
    [Theory]
    [InlineData(1,3,"Desktop","DESKTOP REPORTS")]
    [InlineData(1,35,"Mini PC","DESKTOP REPORTS")]
    [InlineData(3,6,"Workstation","DESKTOP REPORTS")]
    [InlineData(1,13,"All-in-one","DESKTOP REPORTS")]
    [InlineData(2,10,"Laptop","LAPTOP REPORTS")]
    [InlineData(1,10,"Unknown","OTHER PC REPORTS")]
    [InlineData(0,0,"Unknown","OTHER PC REPORTS")]
    public void ComputerClassification(int pc,int shape,string expected,string folder)
    {
        var p=new ComputerProfile([Machine(pc,shape)]);
        Assert.Equal(expected,p.Type);Assert.Equal(folder,p.DirectoryName);Assert.Equal("HP Demo",p.Model);
    }
    [Theory]
    [InlineData(1,"Absent",true,false)]
    [InlineData(1,"ExternalOnly",true,false)]
    [InlineData(1,"QueryFailed",false,true)]
    [InlineData(1,"Unknown",false,true)]
    [InlineData(2,"Present",false,false)]
    [InlineData(2,"Absent",false,true)]
    [InlineData(2,"QueryFailed",false,true)]
    [InlineData(2,"Unknown",false,true)]
    [InlineData(0,"Absent",false,true)]
    public void BatteryScheduling(int type,string presence,bool excluded,bool unresolved)
    {
        var data=new[]{Machine(type,0),Data("Battery",new{Presence=presence})};
        var p=new ComputerProfile(data);
        Assert.Equal(excluded,p.NoBattery);Assert.Equal(unresolved,p.BatteryDiscovery);
        Assert.Equal(!excluded&&(!unresolved||type==2),InspectionEvidencePlan.Create(data).Any(t=>t.Category=="Battery"));
    }
    [Theory]
    [InlineData(50000,48000,"96%")]
    [InlineData(50000,1000,"2%")]
    [InlineData(50000,1,"<0.1%")]
    [InlineData(50000,0,"Unavailable")]
    [InlineData(0,50000,"Unavailable")]
    [InlineData(50000,4294967295L,"Unavailable")]
    public void BatteryHealthNeedsBothValidMeasurements(long design,long full,string expected){
        var pack=new{DesignCapacityMWh=design,FullChargeCapacityMWh=full,ChargeRemaining=0};
        var p=new ComputerProfile([Machine(2,10),Data("Battery",new{NativeReport=new{Batteries=new[]{pack}}})]);
        Assert.Equal(expected,ComputerProfile.CapacityRatio(JsonSerializer.SerializeToElement(pack)));
        Assert.Equal("Battery detected · health "+(expected=="Unavailable"?"unavailable":"available"),p.BatteryLabel);
    }
    [Theory]
    [InlineData("InterfaceOnly","",false,"ACPI interface only · verify battery")]
    [InlineData("InterfaceOnly","NoInstalledBatteries",false,"Battery not detected by Windows")]
    [InlineData("Absent","InstalledBatteryTable",false,"Battery detected · health unavailable")]
    [InlineData("Absent","",true,"Battery provider timed out")]
    public void LaptopPowerSourceStates(string presence,string section,bool timedOut,string expected){
        var p=new ComputerProfile([Machine(2,10),Data("Battery",new{StructuredCollection=new{Presence=presence},
            NativeReport=new{VerifiedSection=section,ProviderTimedOut=timedOut}})]);
        Assert.Equal(expected,p.BatteryLabel);Assert.True(p.ProbeBattery);Assert.False(p.NoBattery);
    }
    [Theory]
    [InlineData(true,0,"Report generated · screenshot failed")]
    [InlineData(false,1,"Battery report generation failed")]
    [InlineData(false,-2,"Battery provider timed out")]
    public void ReportAndViewerFailuresAreDistinct(bool html,int exit,string expected){
        var p=new ComputerProfile([Machine(2,10),Data("Battery",new{NativeReport=new{HtmlAvailable=html,HtmlExitCode=exit}})]);
        Assert.Equal(expected,p.BatteryEvidenceStatus(new("battery","Battery","Battery","Failed","fixture",1)));
    }
    [Fact]public void InconsistentNativeReportsNeedManualVerification(){
        var p=new ComputerProfile([Machine(2,10),Data("Battery",new{NativeReport=new{VerifiedSection="InstalledBatteryTable",BatteryStatus="Not Detected"}})]);
        Assert.Equal("Conflicting",p.Battery);Assert.False(p.NoBattery);
    }
    [Fact] public void EmptyPowerReportDoesNotProveInstalledBattery()
    {
        var data=new[]{Machine(2,10),Data("Battery",new{StructuredCollection=new{Presence="Absent"},NativeReport=new{Status="Complete",Batteries=Array.Empty<object>()}})};
        var profile=new ComputerProfile(data);
        Assert.Equal("Unconfirmed",profile.BatteryLabel);
        Assert.True(profile.BatteryDiscovery);
        Assert.True(profile.ProbeBattery);
    }
    [Fact] public void CpuClockIsNotAnEmailAndPrivacyFilterStillApplies()
    {
        Assert.Equal("11th Gen Intel(R) Core(TM) i5-1135G7",ComputerProfile.SafeCpu("11th Gen Intel(R) Core(TM) i5-1135G7 @ 2.40GHz"));
        Assert.Equal("Unknown",ComputerProfile.SafeCpu("owner@example.test @ 2.40GHz"));
        Assert.Equal("Unknown",ComputerProfile.Safe("name@example.test"));
    }
    // Alpha 4.7: a GDI number (\\.\DISPLAY3) is kept for diagnostics but is never enforced as the
    // Settings "Display n" number. The Dell Latitude 5490 inspection exposed DISPLAY9 as Settings Display 1.
    [Fact] public void SingleScreenRetainsGdiNumberWithoutEnforcingSettingsNumber()
    {
        var target=InspectionEvidencePlan.Create([Data("Graphics",new{ActiveDisplayNumbers=new[]{3}})]).Single(t=>t.Category=="Display");
        Assert.Equal(3,target.Context["GdiDisplayNumber"]);
        Assert.Equal("Single",target.Context["DisplaySelection"]);
        Assert.False(target.Context.ContainsKey("DisplayNumber"));
    }
    [Fact]public void RootAndRecoveryFollowCurrentVolume()
    {
        var drive=Path.GetPathRoot(Temp())!;
        Assert.Equal(Path.Combine(drive,"DESKTOP REPORTS"),SafePaths.Child(drive,"DESKTOP REPORTS"));
        var path=LaptopSpecs.App.InspectionViewModel.ResolveRecoveredReport(Path.Combine(drive,"Laptop Specs Alpha 4.1 - test"),@"Y:\DESKTOP REPORTS\Demo");
        Assert.Equal(Path.Combine(drive,"DESKTOP REPORTS","Demo"),path);
    }
    [Fact]public void NoStatusOrReservedDeviceNameInFallback()
    {
        var name=ReportWriter.Destination(Temp(),"Hardware has not been collected","abcdef123456",DateTimeOffset.Now);
        Assert.Contains("abcdef123456",name);Assert.DoesNotContain("Hardware",name);
        Assert.StartsWith("_CON.",Path.GetFileName(ReportWriter.Destination(Temp(),"CON.txt","abcdef123456",DateTimeOffset.Now)));
    }
    [Fact]public async Task DuplicateModelsRemainSeparateAndPortable()
    {
        string root=Temp();
        var snapshot=Snapshot() with {Collectors=[Machine(1,3)]};
        var a=await ReportWriter.SaveAsync(root,snapshot,null,default);
        var b=await ReportWriter.SaveAsync(root,snapshot with {InspectionId="abcdef123456"},null,default);
        Assert.Equal(a.Folder+" (2)",b.Folder);
        Assert.StartsWith("HP Demo - ",Path.GetFileName(a.Folder));
        var moved=Path.Combine(root,"moved");Directory.Move(a.Folder,moved);
        for(int n=0;n<3;n++){
            Assert.Equal(moved,ReportWriter.VerifiedPath(moved,""));
            Assert.True(Directory.Exists(ReportWriter.VerifiedPath(moved,"Images")));
            var html=File.ReadAllText(ReportWriter.VerifiedPath(moved,ReportWriter.Html));
            Assert.Contains("Images/",html);Assert.Contains("Report Data/Inspection.json",html);Assert.DoesNotContain(root,html);
            Assert.Contains("HP Demo",ReportWriter.VerifiedSummary(moved));
        }
        await Assert.ThrowsAsync<IOException>(()=>ReportWriter.SaveAsync(root,snapshot,null,default));
    }
    [Fact]public async Task ReopenReportsEveryUnexpectedMissingAndModifiedFile()
    {
        var saved=await ReportWriter.SaveAsync(Temp(),Snapshot(),null,default);
        var gallery=ReportWriter.VerifiedImages(saved.Folder);var image=Directory.GetFiles(gallery).Single();
        File.AppendAllText(image,"test");
        File.Move(Path.Combine(saved.Folder,ReportWriter.Summary),Path.Combine(gallery,"extra.png"));
        var ex=Assert.Throws<InvalidDataException>(()=>ReportWriter.VerifiedImages(saved.Folder));
        Assert.Contains("Unexpected file — Images/extra.png",ex.Message);
        Assert.Contains("Missing file — AI-Summary.txt",ex.Message);
        Assert.Contains("Modified file — Images/",ex.Message);
        Assert.True(File.Exists(image));
    }
    [Fact]public void ListingExcludesIdentitySecretsAndExternalStorage()
    {
        var win=Data("Windows",new{Activation=new[]{new{LicenseStatus=1,Channel="KMS",RemainingMinutes=78,PartialProductKey="FAKE1"}}});
        var battery=Data("Battery",new{NativeReport=new{Batteries=new[]{new{FullChargeCapacityMWh=30000,DesignCapacityMWh=60000,CycleCount=0}}}});
        var snapshot=Snapshot() with {Collectors=[Machine(2,10),win,battery,GalleryFixture.Result("Graphics"),GalleryFixture.Result("Storage"),Data("Cpu",new{Processors=new[]{new{Name="owner@example.test",Serial="secret"}}})]};
        var profile=new ComputerProfile(snapshot.Collectors);var text=profile.Summary(snapshot);
        Assert.Contains("50%",text);Assert.Contains("Cycle count unavailable",text);
        Assert.Contains("KMS",text);Assert.Contains("78 minutes",text);Assert.Contains("NVIDIA",text);Assert.Contains("Intel",text);
        Assert.DoesNotContain("USB",text);Assert.DoesNotContain("secret",text);Assert.DoesNotContain("@",text);Assert.DoesNotContain("FAKE1",text);
        Assert.Contains("differ",profile.ActivationCheck("""{"ActivationState":"Not active"}"""));
        Assert.Contains("agree",profile.ActivationCheck("""{"ActivationState":"Active"}"""));
        Assert.Contains("not verified",profile.ActivationCheck(null));
    }
    [Fact]public void WindowLeaseRefusesHandoffReuseAndUnclaimedProof()
    {
        var lease=new LaptopSpecs.App.UtilityLease(1,2,3,"test.exe");
        Assert.False(lease.Matches(1,3,3,"test.exe"));Assert.False(lease.Matches(1,2,4,"test.exe"));
        Assert.False(lease.Matches(2,2,3,"test.exe"));Assert.False(lease.Matches(1,2,3,"impostor.exe"));
        Assert.True(lease.Matches(1,2,3,"test.exe"));Assert.Null(LaptopSpecs.App.UtilityLease.From(Snapshot().Evidence[0]));
    }
    [Fact]public void ForegroundFallbackOnlyOnRefusal()
    {
        int flash=0,sound=0;bool Flash(){flash++;return false;}
        Assert.Equal("Restored",LaptopSpecs.App.WindowReturn.Notify(true,Flash,()=>sound++));Assert.Equal(0,flash);
        LaptopSpecs.App.WindowReturn.Notify(false,Flash,()=>sound++);Assert.Equal(1,flash);Assert.Equal(1,sound);
    }
    [Fact]public async Task ParallelTimingsAreNotAddedToWallClock()
    {
        var root=Temp();var id="123456abcdef";
        await Task.WhenAll(new[]{"Cpu","Storage"}.Select((n,i)=>CaptureJournal.WriteAsync(root,id,new(n,n,"","Automatic","Specification collection","Complete",10+i))));
        PerformanceJournal.Export(root,id,"Demo","test",[],12);
        var path=PerformanceJournal.Folder(root,id);
        var facts=JsonDocument.Parse(File.ReadAllText(Path.Combine(path,"Performance-Details.json"))).RootElement;
        Assert.Equal(12,facts.GetProperty("Facts").GetProperty("SessionElapsedSeconds").GetDouble());
        Assert.Equal("Storage",facts.GetProperty("Slowest")[0].GetProperty("Category").GetString());
        Assert.Equal(2,File.ReadAllLines(PerformanceJournal.Timeline(root,id)).Length);
        Assert.True(File.Exists(Path.Combine(path,"AI-Diagnostics.txt")));
    }

    [Fact]public async Task MediaRemovalDuringSaveDoesNotCommit()
    {
        var root=Temp();int probes=0;
        var volume=new VolumeAnchor(root,drive=>++probes<5?VolumeAnchor.Read(drive):throw new IOException("Synthetic media removal"));
        var error=await Assert.ThrowsAsync<IOException>(()=>ReportWriter.SaveAsync(root,Snapshot(),null,default,volume));
        Assert.Contains("media removal",error.Message);
        Assert.All(Directory.GetDirectories(root),d=>Assert.StartsWith("INCOMPLETE-",Path.GetFileName(d)));
    }
}
