using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Threading;
using LaptopSpecs.App;
using LaptopSpecs.Core.Diagnostics;
using LaptopSpecs.Core.Evidence;
using LaptopSpecs.Core.Reporting;
using LaptopSpecs.Core.Review;
using Xunit;

namespace LaptopSpecs.UnitTests;

// Alpha 5.1 regressions from the Alpha 5.0 workplace run 5a0000000004 (Intel NUC7i7BNH, Windows 10 Home 22H2 19045,
// Microsoft Basic Display Adapter): capability-aware evidence states, alternative GPU/Display evidence, rendered
// Activation proof and separately verified licensing facts. Synthetic fixtures only; no Windows UI is opened.
public sealed class Alpha51Tests
{
    private static CollectorResult Data(string name,object fields)=>new(1,"fixture",name,"Complete",DateTimeOffset.UtcNow,DateTimeOffset.UtcNow,0,false,
        JsonSerializer.SerializeToElement(fields),[],[],JsonSerializer.SerializeToElement(new{Synthetic=true}));
    private const string Basic="Microsoft Basic Display Adapter";
    private const string GenericReason="CAPABILITY UNAVAILABLE: Task Manager shows no GPU performance page while Windows uses the generic Microsoft Basic Display Adapter driver (no vendor graphics driver installed). The graphics hardware ID is listed in the report.";
    private const string CpuReason="Capture stage Navigation: Safe navigation unavailable. UIA: NOT SUPPORTED: unique accessible navigation item not available; MSAA: ambiguous. Task Manager view Unrecognized (Performance items 0, tabs 0, More details 0, Fewer details 1; Windows build 19045)";
    private static CollectorResult[] Nuc(object? oemQuery=null)=>[
        Data("Identity",new{System=new{Manufacturer="Intel Corporation",Model="NUC7i7BNH",PCSystemType=1},Enclosure=new{ChassisTypes=new[]{35}}}),
        Data("Cpu",new{Processors=new[]{new{Name="Intel(R) Core(TM) i7-7567U CPU @ 3.50GHz",NumberOfCores=2,NumberOfLogicalProcessors=4}}}),
        Data("Memory",new{InstalledBytes=17179869184L}),
        Data("Storage",new{Inventory=new[]{new{Number=0,Model="CT250P2SSD8",CapacityBytes=250059350016L,Classification="Internal"}}}),
        Data("Graphics",new{Adapters=new[]{new{Name=Basic,PNPDeviceID=@"PCI\VEN_8086&DEV_5927&SUBSYS_20688086&REV_06\3&11583659&0&10",CurrentHorizontalResolution=1920,CurrentVerticalResolution=1080}}}),
        Data("Windows",new{OS=new{Caption="Microsoft Windows 10 Home",BuildNumber="19045"},ReleaseInfo=new{EditionID="Core",DisplayVersion="22H2"},
            Activation=new[]{new{Selection="Installed edition",Edition="Core",LicenseStatus=5,Channel="Retail",RemainingMinutes=0}},
            EmbeddedOemKey="Not detected",EmbeddedOemKeyQuery=oemQuery??"Completed"})];
    private static byte[] Png(){using var b=new Bitmap(320,180);using var g=Graphics.FromImage(b);g.Clear(Color.White);g.FillRectangle(Brushes.Teal,0,0,90,90);
        using var ms=new MemoryStream();b.Save(ms,System.Drawing.Imaging.ImageFormat.Png);return ms.ToArray();}
    private static EvidenceRecord Record(CaptureTarget t,string role="Primary",string mode="Automatic",string kind="GenuineWindowsUtility",bool retain=true){
        var png=Png();
        return new(Guid.NewGuid().ToString("N"),t.Category,kind,true,"PrintWindow(2)",DateTimeOffset.UtcNow,png,PngVerifier.Verify(png).Hash,"{}",[],
            Retain:retain,DeviceId:t.Id,VerificationMode:mode,DeviceLabel:t.Label,EvidenceRole:role,Explanation:role=="Alternative"?"Captured using Display adapter properties: adapter "+Basic+". The physical GPU model remains unverified by this image.":null);
    }
    private static void Sta(Action body){
        Exception? failure=null;var thread=new Thread(()=>{try{body();}catch(Exception e){failure=e;}});
        thread.SetApartmentState(ApartmentState.STA);thread.Start();Assert.True(thread.Join(60000));if(failure!=null)throw new Exception("Alpha 5.1 STA",failure);
    }

    // ---- Capability classification ------------------------------------------------------------------------------
    [Fact] public void GenericDriverGpuIsUnavailableButCpuNavigationFailureStaysRetryable(){
        Assert.True(EvidenceCoverage.IsCapabilityUnavailable(GenericReason));
        Assert.True(EvidenceCoverage.IsCapabilityUnavailable("NOT SUPPORTED: Task Manager shows no GPU performance page while Windows uses the generic driver"));
        Assert.False(EvidenceCoverage.IsCapabilityUnavailable(CpuReason));
        Assert.False(EvidenceCoverage.IsCapabilityUnavailable("Advanced Display readiness failed: Advanced Display heading missing"));
        Assert.False(EvidenceCoverage.IsCapabilityUnavailable(null));
    }
    [Fact] public void FailedAlternativeStaysRetryableUnlessTheSystemCannotOfferIt(){
        Assert.False(EvidenceCoverage.IsCapabilityUnavailable(GenericReason+" Alternative evidence (Display adapter properties) failed: Display adapter properties window did not appear within 8 s"));
        Assert.True(EvidenceCoverage.IsCapabilityUnavailable(GenericReason+" Alternative evidence (Display adapter properties) failed: NOT SUPPORTED: Display adapter properties did not open on this Windows installation"));
    }
    [Fact] public void EveryStateHasItsTechnicianLabel(){
        Assert.Equal(["Captured","Alternative Evidence","Unavailable","Not Applicable","Capture Failed","Requires Verification"],
            Enum.GetValues<EvidenceState>().Select(EvidenceCoverage.Label).ToArray());
    }
    [Fact] public void ClassificationSeparatesPrimaryAlternativeAndAssisted(){
        var gpu=new CaptureTarget("gpu","GPU",Basic,[]);
        var failed=new CaptureOutcome("gpu","GPU",Basic,"Failed",GenericReason,1);
        Assert.Equal(EvidenceState.Captured,EvidenceCoverage.Classify([Record(gpu)],null));
        Assert.Equal(EvidenceState.AlternativeEvidence,EvidenceCoverage.Classify([Record(gpu,"Alternative")],null));
        Assert.Equal(EvidenceState.Captured,EvidenceCoverage.Classify([Record(gpu,"Alternative"),Record(gpu)],null));
        Assert.Equal(EvidenceState.RequiresVerification,EvidenceCoverage.Classify([Record(gpu,mode:"Technician-assisted")],null));
        Assert.Equal(EvidenceState.RequiresVerification,EvidenceCoverage.Classify([Record(gpu,kind:"TechnicianProvided")],null));
        Assert.Equal(EvidenceState.Unavailable,EvidenceCoverage.Classify([],failed));
        Assert.Equal(EvidenceState.CaptureFailed,EvidenceCoverage.Classify([],failed with{Reason=CpuReason}));
        Assert.Equal(EvidenceState.CaptureFailed,EvidenceCoverage.Classify([],null));
        Assert.Equal(EvidenceState.NotApplicable,EvidenceCoverage.Classify([],null,notApplicable:true));
    }

    // ---- Quick plan, Retry Missing and confirmation counts ------------------------------------------------------
    [Fact] public void UnavailableGpuIsNotMissingAndIsNeverRetried()=>Sta(()=>{
        var targets=InspectionEvidencePlan.Create(Nuc());
        var gpu=targets.Single(t=>t.Category=="GPU");var cpu=targets.Single(t=>t.Category=="CPU");
        var outcomes=new[]{new CaptureOutcome(cpu.Id,"CPU",cpu.Label,"Failed",CpuReason,5.5),new CaptureOutcome(gpu.Id,"GPU",gpu.Label,"Failed",GenericReason,1)};
        var plan=QuickPlan.Build(targets,[],outcomes:outcomes);
        Assert.Contains(plan.Missing,t=>t.Id==cpu.Id);
        Assert.DoesNotContain(plan.Missing,t=>t.Id==gpu.Id);
        Assert.Contains(plan.UnavailableTargets,t=>t.Id==gpu.Id);
        Assert.StartsWith("Unavailable · Task Manager shows no GPU performance page",plan.Cards.Single(c=>c.Category=="GPU").State);
        Assert.Contains("Unavailable on this system: "+Basic,plan.Warnings);
        // Without the outcome (5.0 behaviour) the GPU would have been counted missing and retried.
        Assert.Contains(QuickPlan.Build(targets,[]).Missing,t=>t.Id==gpu.Id);
    });
    [Fact] public void AlternativeEvidenceSatisfiesTheTargetAndIsLabelled()=>Sta(()=>{
        var targets=InspectionEvidencePlan.Create(Nuc());var gpu=targets.Single(t=>t.Category=="GPU");
        var card=QuickPlan.Build(targets,[new EvidenceItem(Record(gpu,"Alternative"),()=>{})]).Cards.Single(c=>c.Category=="GPU");
        Assert.Equal("Alternative Evidence",card.State);
        Assert.Contains("physical GPU model remains unverified",card.Detail);
        Assert.Contains(card.Detail,card.Hint);
        Assert.DoesNotContain(QuickPlan.Build(targets,[new EvidenceItem(Record(gpu,"Alternative"),()=>{})]).Missing,t=>t.Id==gpu.Id);
    });
    [Fact] public void RetryAndConfirmationSourcesUseCapabilityAwareState(){
        var model=File.ReadAllText(Path.Combine(Repo(),"src","LaptopSpecs.App","InspectionViewModel.cs"));
        Assert.Contains("Unavailable(t)?\"Capability unavailable on this system\"",model);
        var viewer=File.ReadAllText(Path.Combine(Repo(),"src","LaptopSpecs.App","QuickViewer.cs"));
        Assert.Contains("capture failed",viewer);Assert.Contains("alternative evidence",viewer);Assert.Contains("unavailable",viewer);
        Assert.Contains("ToolTip=\"{Binding Hint}\"",File.ReadAllText(Path.Combine(Repo(),"src","LaptopSpecs.App","QuickView.xaml")));
    }
    private static string Repo([System.Runtime.CompilerServices.CallerFilePath] string file="")=>Path.GetFullPath(Path.Combine(Path.GetDirectoryName(file)!,"..",".."));

    // ---- Alternative evidence protocol ---------------------------------------------------------------------------
    private static byte[] Alternative(CaptureTarget t,string tab,bool matched=true,string? expected=null,string source="Display adapter properties",string shown=Basic)=>
        JsonSerializer.SerializeToUtf8Bytes(new{SchemaVersion=1,Nonce="n",TargetId=t.Id,t.Category,Seconds=1.2,Error="",Artifacts=Array.Empty<object>(),
            Pages=new[]{new{Png=Convert.ToBase64String(Png()),Provenance=new{Category=t.Category,DeviceId=t.Id,EvidenceRole="Alternative",AlternativeSource=source,
                AlternativeProof=new{Tab=tab,AdapterMatched=matched,ExpectedAdapter=expected??t.Label,Facts=new{Tab=tab,AdapterType=shown,AdapterString=shown,MonitorType="Generic PnP Monitor"},PrimaryReason=GenericReason},
                Explanation="Captured using Display adapter properties: adapter "+shown+". The physical GPU model remains unverified by this image.",
                PageVerified=true,ProcessId=4242,ProcessCreated=133000000000000000L,Handle=77,CaptureMethod="PrintWindow(2)"}}}});
    [Fact] public void VerifiedAlternativeGpuIsAcceptedWithRoleAndExplanation(){
        var gpu=InspectionEvidencePlan.Create(Nuc()).Single(t=>t.Category=="GPU");
        var result=HybridEvidenceRunner.Parse(Alternative(gpu,"Adapter"),gpu,"n",false);
        var image=Assert.Single(result.Images);
        Assert.Equal("Alternative",image.EvidenceRole);Assert.Equal("GenuineWindowsUtility",image.Kind);
        Assert.Contains("physical GPU model remains unverified",image.Explanation);
        Assert.Equal("Captured",result.Outcome.Status);Assert.StartsWith("Alternative evidence: ",result.Outcome.Reason);
    }
    [Fact] public void AlternativeGpuNeverVerifiesAnotherAdapter(){
        var gpu=InspectionEvidencePlan.Create(Nuc()).Single(t=>t.Category=="GPU");
        Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.Parse(Alternative(gpu,"Adapter",matched:false),gpu,"n",false));
        Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.Parse(Alternative(gpu,"Adapter",expected:"Intel(R) Iris(R) Plus Graphics 650"),gpu,"n",false));
        Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.Parse(Alternative(gpu,"Adapter",shown:"Intel(R) Iris(R) Plus Graphics 650"),gpu,"n",false));
        Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.Parse(Alternative(gpu,"Monitor"),gpu,"n",false));
        Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.Parse(Alternative(gpu,"Adapter",source:"DxDiag"),gpu,"n",false));
    }
    [Fact] public void AlternativeDisplayRequiresExactlyOneActiveDisplay(){
        var single=new CaptureTarget("display","Display","Display",new(){["DisplaySelection"]="Single"});
        Assert.Equal("Alternative",HybridEvidenceRunner.Parse(Alternative(single,"Monitor"),single,"n",false).Images.Single().EvidenceRole);
        var labelled=new CaptureTarget("display","Display","Display — DELL",new(){["DisplaySelection"]="Label"});
        Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.Parse(Alternative(labelled,"Monitor"),labelled,"n",false));
        var cpu=new CaptureTarget("cpu","CPU","Task Manager — CPU",[]);
        Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.Parse(Alternative(cpu,"Adapter"),cpu,"n",false));
    }

    // ---- Activation pixels ----------------------------------------------------------------------------------------
    private static byte[] Activation(object? rendered)=>JsonSerializer.SerializeToUtf8Bytes(new{SchemaVersion=1,Nonce="n",TargetId="act",Category="Windows Activation",Seconds=1,Error="",Artifacts=Array.Empty<object>(),
        Pages=new[]{new{Png=Convert.ToBase64String(Png()),Provenance=new{Category="Activation",CaptureMethod="PrintWindow(2)",ActivationState="Not active",
            PrivacyCrop=new{ActivationState="Not active"},RenderedStatus=rendered,ProcessCreated=1,ProcessId=1,Handle=1,PageVerified=true}}}});
    [Fact] public void ActivationImageMustProveTheStatusWasPainted(){
        var target=new CaptureTarget("act","Windows Activation","Windows Activation",[]);
        Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.Parse(Activation(null),target,"n",false));
        Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.Parse(Activation(new{Rendered=false,MinimumInk=0}),target,"n",false));
        Assert.Equal("Captured",HybridEvidenceRunner.Parse(Activation(new{Rendered=true,MinimumInk=0.07,Attempts=2}),target,"n",false).Outcome.Status);
    }

    // ---- Licensing facts --------------------------------------------------------------------------------------------
    private static JsonElement Windows(CollectorResult[] data)=>data.Single(d=>d.Collector=="Windows").Observations;
    [Fact] public void NucLicensingIsReportedAsSeparateVerifiedFacts(){
        var review=ActivationReview.Read(Windows(Nuc()),"""{"ActivationState":"Not active","PrivacyCrop":{"ActivationState":"Not active","LicenseMethod":"Not shown"},"RenderedStatus":{"Rendered":true}}""");
        Assert.Equal("Not activated",review.Activation);
        Assert.Equal("Not applicable",review.Expiration);
        Assert.Equal("Not detected",review.EmbeddedOemKey);
        Assert.Equal("Completed successfully",review.FirmwareKeyQuery);
        Assert.Equal("Retail",review.Channel);
        Assert.Equal("Settings and licensing agree",review.Comparison);
        Assert.Contains("verified as painted",review.Evidence);
        Assert.StartsWith("Notification mode (not activated), Retail",review.Finding);
        var lines=review.Lines();
        // Alpha 5.2: led by the Windows Activation Status headline (licensing and screenshot results side by side) and the
        // licensing state; the 5.1 fact lines follow unchanged.
        Assert.Equal(["Windows Activation Status  |  Not activated — No screenshot recorded","Activation  |  Not activated",
            "Licensing State  |  Notification mode (not activated)","Activation Expiration  |  Not applicable","Embedded OEM Product Key  |  Not detected",
            "Firmware Key Query  |  Completed successfully","Licensing Channel  |  Retail"],lines.Take(7).ToArray());
    }
    [Theory]
    [InlineData("Failed","Query failed","Failed; presence unknown")]
    [InlineData("Timed out","Query failed","Timed out; presence unknown")]
    [InlineData("Property unavailable","Unknown","Completed; firmware key property not reported by Windows")]
    public void FailedOrMissingFirmwareQueryIsNeverConfirmedAbsence(string query,string key,string outcome){
        var data=Nuc(query);
        var windows=JsonSerializer.SerializeToElement(new{OS=new{Caption="Microsoft Windows 10 Home"},ReleaseInfo=new{EditionID="Core"},
            Activation=new[]{new{Edition="Core",LicenseStatus=5,Channel="Retail",RemainingMinutes=0}},EmbeddedOemKey="Unable to determine",EmbeddedOemKeyQuery=query});
        var review=ActivationReview.Read(windows,null);
        Assert.Equal(key,review.EmbeddedOemKey);Assert.Equal(outcome,review.FirmwareKeyQuery);Assert.NotEqual("Not detected",review.EmbeddedOemKey);
        Assert.Equal("No Activation screenshot",review.Evidence);
        Assert.NotNull(data);
    }
    [Fact] public void ReportsWrittenBefore51KeepTheirOemLabel(){
        var windows=JsonSerializer.SerializeToElement(new{Activation=new[]{new{LicenseStatus=1,Channel="OEM",RemainingMinutes=0}},EmbeddedOemKey="Unable to determine"});
        var review=ActivationReview.Read(windows,null);
        Assert.Equal("Unable to determine",review.EmbeddedOemKey);Assert.Equal("Not reported",review.FirmwareKeyQuery);
        Assert.Equal("Activated",review.Activation);Assert.Equal("None (permanent)",review.Expiration);
    }
    [Fact] public void ExpirationAndActivationMethodComeFromTheirOwnSources(){
        JsonElement W(int status,string channel,int minutes)=>JsonSerializer.SerializeToElement(new{Activation=new[]{new{LicenseStatus=status,Channel=channel,RemainingMinutes=minutes}},EmbeddedOemKey="Detected",EmbeddedOemKeyQuery="Completed"});
        Assert.Equal("Unverified",ActivationReview.Read(W(1,"KMS",0),null).Expiration);
        Assert.StartsWith("Expires (",ActivationReview.Read(W(1,"KMS",4000),null).Expiration);
        Assert.StartsWith("Grace period ends (",ActivationReview.Read(W(2,"Retail",900),null).Expiration);
        var digital=ActivationReview.Read(W(1,"Retail",0),"""{"ActivationState":"Active","PrivacyCrop":{"ActivationState":"Active","LicenseMethod":"Digital license"},"RenderedStatus":{"Rendered":true}}""");
        Assert.Equal("Digital license",digital.ActivationMethod);Assert.Equal("Detected",digital.EmbeddedOemKey);
        var invented=ActivationReview.Read(W(1,"Retail",0),"""{"ActivationState":"Active","PrivacyCrop":{"LicenseMethod":"linked to owner@example.test"}}""");
        Assert.Equal("Not shown",invented.ActivationMethod);
        Assert.Contains("screenshot content not verified",invented.Evidence);
        Assert.Contains("did not show the status",ActivationReview.Read(W(1,"Retail",0),"""{"ActivationState":"Active","RenderedStatus":{"Rendered":false}}""").Evidence);
    }

    // ---- Report surfaces ----------------------------------------------------------------------------------------------
    private static InspectionSnapshot Snapshot(out CaptureTarget[] targets){
        var data=Nuc();targets=InspectionEvidencePlan.Create(data);
        var records=targets.Where(t=>t.Category is not ("CPU" or "GPU" or "Display")).Select(t=>Record(t)).ToList();
        var gpu=targets.Single(t=>t.Category=="GPU");records.Add(Record(gpu,"Alternative"));
        var cpu=targets.Single(t=>t.Category=="CPU");var display=targets.Single(t=>t.Category=="Display");
        var outcomes=new[]{new CaptureOutcome(cpu.Id,"CPU",cpu.Label,"Failed",CpuReason,5.5),new CaptureOutcome(display.Id,"Display",display.Label,"Failed",@"Advanced Display readiness failed: C:\Users\owner\x owner@example.test",16.7)};
        return new InspectionSnapshot("5a0000000004",DateTimeOffset.UtcNow,"NUC7i7BNH",data,records.ToArray(),new ApprovalState(),[],CaptureOutcomes:outcomes);
    }
    [Fact] public void CoverageReportsPrimaryAndAlternativeSeparately(){
        var snapshot=Snapshot(out var targets);
        var rows=EvidenceCoverage.ForReport(targets,snapshot.Evidence,snapshot.CaptureOutcomes);
        Assert.Equal(targets.Length,rows.Length);
        Assert.Equal($"Primary evidence {targets.Length-3}/{targets.Length} · Alternative Evidence 1 · Capture Failed 2",EvidenceCoverage.Summary(rows));
        Assert.Equal("Alternative Evidence",rows.Single(r=>r.Category=="GPU").State);
    }
    [Fact] public void AlternativeImageFileNameSaysAlternative(){
        var gpu=InspectionEvidencePlan.Create(Nuc()).Single(t=>t.Category=="GPU");
        Assert.Equal("05-GPU-Microsoft-Basic-Display-Adapter-Alternative.png",ImageLayout.FileName(5,Record(gpu,"Alternative")));
        Assert.Equal("05-GPU-Microsoft-Basic-Display-Adapter.png",ImageLayout.FileName(5,Record(gpu)));
    }
    [Fact] public void ExcludedOriginalIsNotReportedAsCaptureFailure(){
        var targets=InspectionEvidencePlan.Create(Nuc());var memory=targets.Single(t=>t.Category=="Memory");
        var row=EvidenceCoverage.ForReport([memory],[Record(memory,retain:false)],null).Single();
        Assert.Equal("Excluded",row.State);
    }
    [Fact] public void ShareableSummaryCarriesStatesAndLicensingWithoutPrivateText(){
        var snapshot=Snapshot(out _);
        var summary=new ComputerProfile(snapshot.Collectors).Summary(snapshot);
        Assert.DoesNotContain("Missing or excluded original",summary);
        Assert.Contains("Evidence coverage  |  Primary evidence",summary);
        Assert.Contains(Basic+" — Alternative Evidence  |  Captured using Display adapter properties: adapter "+Basic,summary);
        Assert.Contains("Task Manager — CPU — Capture Failed",summary);
        Assert.Contains("Embedded OEM Product Key  |  Not detected",summary);
        Assert.Contains("Firmware Key Query  |  Completed successfully",summary);
        // Alpha 5.2: renamed to Windows Activation Status; the activation fact keeps its own line.
        Assert.Contains("Windows Activation Status  |  Not activated — ",summary);
        Assert.Contains("\nActivation  |  Not activated",summary.ReplaceLineEndings("\n"));
        foreach(var secret in new[]{"owner@example.test",@"C:\Users","Iris"})Assert.DoesNotContain(secret,summary);
    }
    [Fact] public void DetailSanitizerKeepsSentencesAndRemovesIdentifiers(){
        var clean=ComputerProfile.SafeDetail(@"Readiness failed: see C:\Users\owner\Working and \\server\share for owner@example.test, id 5a000000-0005-4a6b-9c1d-123456789abc, account testuser");
        Assert.StartsWith("Readiness failed: see [removed]",clean);
        foreach(var secret in new[]{"owner","server","5a000000","testuser"})Assert.DoesNotContain(secret,clean);
        Assert.True(ComputerProfile.SafeDetail(new string('a',400)).Length<=260);
    }
    [Fact] public void HtmlShowsCoverageAndExplanationBesideTheImage(){
        var json=JsonSerializer.Serialize(new{InspectionId="5a0000000004",Collectors=Array.Empty<object>(),
            EvidenceCoverage=new{Summary="Primary evidence 6/9 · Alternative Evidence 1 · Capture Failed 2",Targets=new[]{new{Label=Basic,Category="GPU",State="Alternative Evidence",Detail="Generic driver"}}},
            Evidence=new[]{new{File="Images/05-GPU.png",Category="GPU",Kind="GenuineWindowsUtility",DeviceLabel=Basic,VerificationMode="Automatic",EvidenceRole="Alternative",Explanation="The physical GPU model remains unverified by this image."}}});
        var html=InspectionSummary.Render(json);
        string H(string s)=>System.Net.WebUtility.HtmlEncode(s);
        Assert.Contains(H("Primary evidence 6/9 · Alternative Evidence 1"),html);
        Assert.Contains("Alternative evidence",html);
        Assert.Contains("<small class=\"why\">The physical GPU model remains unverified by this image.</small>",html);
        Assert.Contains(H("Microsoft Basic Display Adapter — Alternative Evidence"),html);
    }
    [Fact] public void PerformanceSummaryCountsAlternativeSeparately(){
        var root=Path.Combine(Path.GetTempPath(),"LS51",Guid.NewGuid().ToString("N"));const string id="5a0000000004";
        try{
            CaptureJournal.WriteAsync(root,id,new("a","Inspection","","Automatic","Package verification","Verified",0.1)).GetAwaiter().GetResult();
            PerformanceJournal.Export(root,id,"Laptop Specs v2.0.0 Alpha 5.1 Quick Inspection · 2.0.0-alpha.5.1-quick+00000000","",Nuc(),5,null,
                [new("cpu","CPU",false,"Capture Failed"),new("gpu","GPU",false,"Alternative Evidence"),new("mem","Memory",true,"Captured"),new("leg","Storage",true)],[]);
            var folder=PerformanceJournal.Folder(root,id);
            var md=File.ReadAllText(Path.Combine(folder,"PERFORMANCE-SUMMARY.md"));
            Assert.Contains("Primary evidence 2/4 planned targets · Alternative Evidence 1 · Capture Failed 1",md);
            Assert.Contains("GPU #1 · Alternative Evidence",md);
            using var doc=JsonDocument.Parse(File.ReadAllText(Path.Combine(folder,"PERFORMANCE-SUMMARY.json")));
            Assert.Equal(2,doc.RootElement.GetProperty("PrimaryCaptured").GetInt32());
            Assert.Equal(1,doc.RootElement.GetProperty("AlternativeEvidence").GetInt32());
            Assert.Equal(1,doc.RootElement.GetProperty("Missing").GetArrayLength());
        }finally{if(Directory.Exists(root))Directory.Delete(root,true);}
    }
}
