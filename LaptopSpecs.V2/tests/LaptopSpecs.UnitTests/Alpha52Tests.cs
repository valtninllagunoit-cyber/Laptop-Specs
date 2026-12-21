using System;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Net;
using System.Text.Json;
using LaptopSpecs.App;
using LaptopSpecs.Core.Diagnostics;
using LaptopSpecs.Core.Evidence;
using LaptopSpecs.Core.Reporting;
using LaptopSpecs.Core.Review;
using Xunit;

namespace LaptopSpecs.UnitTests;

// Alpha 5.2 regressions from the Alpha 5.1 workplace run 5a0000000003 (Intel NUC7i7BNH, Windows 10 Home 22H2 19045,
// Microsoft Basic Display Adapter, external Dell monitor): CPU failed at Task Manager navigation after compact expansion and
// Windows Activation failed at the privacy crop. Synthetic fixtures only; no Windows UI is opened and nothing here is a
// physical result.
public sealed class Alpha52Tests
{
    private static CollectorResult Data(string name,object fields)=>new(1,"fixture",name,"Complete",DateTimeOffset.UtcNow,DateTimeOffset.UtcNow,0,false,
        JsonSerializer.SerializeToElement(fields),[],[],JsonSerializer.SerializeToElement(new{Synthetic=true}));
    private const string Cpu="Intel(R) Core(TM) i7-7567U CPU @ 3.50GHz";
    private const string Row=Cpu+", 3504 Mhz, 2 Core(s), 4 Logical Processor(s)";
    private const string CpuReason="Capture stage Navigation: Safe navigation unavailable. UIA: NOT SUPPORTED: unique accessible navigation item not available; MSAA: ambiguous. Compact view was expanded. Steps Expand>Relaunch. Task Manager view Unrecognized (Performance items 0, tabs 0, More details 0, Fewer details 1; Windows build 19045) (after one Task Manager relaunch; first attempt: x)";
    private const string ActivationReason="Capture stage Privacy crop: Private licensing control overlaps evidence (key or ID label). Collapse product details and retry.";
    private static CollectorResult[] Nuc(int status=5,string channel="Retail",long minutes=0,string? cpu=Cpu)=>[
        Data("Identity",new{System=new{Manufacturer="Intel Corporation",Model="NUC7i7BNH",PCSystemType=1},Enclosure=new{ChassisTypes=new[]{35}}}),
        Data("Cpu",cpu is null?new{Processors=Array.Empty<object>()}:new{Processors=new object[]{new{Name=cpu,NumberOfCores=2,NumberOfLogicalProcessors=4}}}),
        Data("Memory",new{InstalledBytes=17179869184L}),
        Data("Storage",new{Inventory=new[]{new{Number=0,Model="CT250P2SSD8",CapacityBytes=250059350016L,Classification="Internal"}}}),
        Data("Graphics",new{Adapters=new[]{new{Name="Microsoft Basic Display Adapter",PNPDeviceID=@"PCI\VEN_8086&DEV_5927&SUBSYS_20688086&REV_06\3&11583659&0&10",CurrentHorizontalResolution=1920,CurrentVerticalResolution=1080}}}),
        Data("Windows",new{OS=new{Caption="Microsoft Windows 10 Home",BuildNumber="19045"},ReleaseInfo=new{EditionID="Core",DisplayVersion="22H2"},
            Activation=status<0?Array.Empty<object>():new object[]{new{Selection="Installed edition",Edition="Core",LicenseStatus=status,Channel=channel,RemainingMinutes=minutes}},
            EmbeddedOemKey="Not detected",EmbeddedOemKeyQuery="Completed"})];
    private static byte[] Png(){using var b=new Bitmap(320,180);using var g=Graphics.FromImage(b);g.Clear(Color.White);g.FillRectangle(Brushes.Teal,0,0,90,90);
        using var ms=new MemoryStream();b.Save(ms,System.Drawing.Imaging.ImageFormat.Png);return ms.ToArray();}
    private static EvidenceRecord Record(CaptureTarget t,object? proof=null,string mode="Automatic",bool retain=true,string role="Primary",string? explanation=null){
        var png=Png();
        return new(Guid.NewGuid().ToString("N"),t.Category,"GenuineWindowsUtility",true,"PrintWindow(2)",DateTimeOffset.UtcNow,png,PngVerifier.Verify(png).Hash,
            proof is null?"{}":JsonSerializer.Serialize(proof),[],Retain:retain,DeviceId:t.Id,VerificationMode:mode,DeviceLabel:t.Label,EvidenceRole:role,Explanation:explanation);
    }
    private static CaptureTarget T(CaptureTarget[] targets,string category)=>targets.Single(t=>t.Category==category);
    private static string Repo([System.Runtime.CompilerServices.CallerFilePath] string file="")=>Path.GetFullPath(Path.Combine(Path.GetDirectoryName(file)!,"..",".."));

    // ---- CPU: processor identification shared from System Information -------------------------------------------------
    [Fact] public void SystemInformationTargetCarriesTheCollectedCpuName(){
        Assert.Equal(Cpu,Convert.ToString(T(InspectionEvidencePlan.Create(Nuc()),"System Information").Context["CPUName"]));
    }
    [Fact] public void FailedCpuBecomesAlternativeWhenSystemInformationShowsTheSameProcessor(){
        var targets=InspectionEvidencePlan.Create(Nuc());var cpu=T(targets,"CPU");var info=T(targets,"System Information");
        var outcomes=new[]{new CaptureOutcome(cpu.Id,"CPU",cpu.Label,"Failed",CpuReason,3.3)};
        var row=EvidenceCoverage.ForReport([cpu],[Record(info,new{ProcessorShown=Row})],outcomes).Single();
        Assert.Equal("Alternative Evidence",row.State);
        Assert.Contains("Processor identification shown in the System Information image: "+Row,row.Detail);
        Assert.Contains("does not show CPU performance or prove the processor works",row.Detail);
        Assert.Contains("Task Manager CPU page was not captured",row.Detail);
    }
    [Fact] public void ProcessorSharingNeedsTheExactCollectedProcessor(){
        var targets=InspectionEvidencePlan.Create(Nuc());var cpu=T(targets,"CPU");var info=T(targets,"System Information");
        Assert.Null(EvidenceCoverage.SharedProcessor([Record(info,new{ProcessorShown="Intel(R) Core(TM) i5-7260U CPU @ 2.20GHz, 2208 Mhz"})],Cpu));
        Assert.Null(EvidenceCoverage.SharedProcessor([Record(info)],Cpu));                                            // no row proven
        Assert.Null(EvidenceCoverage.SharedProcessor([Record(info,new{ProcessorShown=Row},mode:"Technician-assisted")],Cpu));
        Assert.Null(EvidenceCoverage.SharedProcessor([Record(info,new{ProcessorShown=Row},role:"Alternative")],Cpu));
        Assert.Null(EvidenceCoverage.SharedProcessor([Record(cpu,new{ProcessorShown=Row})],Cpu));                    // only System Information
        Assert.Null(EvidenceCoverage.SharedProcessor([Record(info,new{ProcessorShown=Row})],""));                    // CPU name unknown
        Assert.Null(EvidenceCoverage.SharedProcessor([Record(info,new{ProcessorShown=Row+new string('x',220)})],Cpu));
        Assert.Equal(Row,EvidenceCoverage.SharedProcessor([Record(info,new{ProcessorShown=Row})],Cpu));
    }
    [Fact] public void ExcludedSystemInformationImageIsNotSharedInTheReport(){
        var targets=InspectionEvidencePlan.Create(Nuc());var cpu=T(targets,"CPU");var info=T(targets,"System Information");
        var row=EvidenceCoverage.ForReport([cpu],[Record(info,new{ProcessorShown=Row},retain:false)],[new CaptureOutcome(cpu.Id,"CPU",cpu.Label,"Failed",CpuReason,3.3)]).Single();
        Assert.Equal("Capture Failed",row.State);
    }
    [Fact] public void PrimaryCpuImageStaysPrimaryEvenWhenProcessorIsShared(){
        var targets=InspectionEvidencePlan.Create(Nuc());var cpu=T(targets,"CPU");var info=T(targets,"System Information");
        Assert.Equal("Captured",EvidenceCoverage.ForReport([cpu],[Record(cpu),Record(info,new{ProcessorShown=Row})],null).Single().State);
    }
    [Fact] public void DashboardShowsSharedCpuCardWithoutRetryOrDuplicateImage(){
        var targets=InspectionEvidencePlan.Create(Nuc());var cpu=T(targets,"CPU");var info=T(targets,"System Information");
        var outcomes=new[]{new CaptureOutcome(cpu.Id,"CPU",cpu.Label,"Failed",CpuReason,3.3)};
        var plan=QuickPlan.Build(targets,[new EvidenceItem(Record(info,new{ProcessorShown=Row}),()=>{})],outcomes:outcomes);
        var card=plan.Cards.Single(c=>c.Category=="CPU");
        Assert.Null(card.Item);Assert.StartsWith("Alternative Evidence",card.State);
        Assert.Contains("does not show CPU performance",card.Detail);
        Assert.DoesNotContain(plan.Missing,t=>t.Id==cpu.Id);
        Assert.Single(plan.Cards,c=>c.Item!=null);                                  // the one System Information image, not a copy
        Assert.Equal(EvidenceState.AlternativeEvidence,QuickPlan.State(cpu,[Record(info,new{ProcessorShown=Row})],outcomes));
    }
    [Fact] public void ExcludingSystemInformationReturnsCpuToRetryableFailure(){
        var targets=InspectionEvidencePlan.Create(Nuc());var cpu=T(targets,"CPU");var info=T(targets,"System Information");
        var item=new EvidenceItem(Record(info,new{ProcessorShown=Row},retain:false),()=>{});item.Propose(false);
        var plan=QuickPlan.Build(targets,[item],outcomes:[new CaptureOutcome(cpu.Id,"CPU",cpu.Label,"Failed",CpuReason,3.3)]);
        Assert.Contains(plan.Missing,t=>t.Id==cpu.Id);
    }
    [Fact] public void CpuRelaunchFailureRemainsRetryableNotUnavailable(){
        Assert.False(EvidenceCoverage.IsCapabilityUnavailable(CpuReason));
    }

    // ---- Windows licensing dialog (slmgr /xpr) ---------------------------------------------------------------------
    [Theory]
    [InlineData("The machine is permanently activated.","Permanently activated","Activated",1)]
    [InlineData("Volume activation will expire 6/14/2027 9:21:04 AM","Activated with expiration","Activated",1)]
    [InlineData("Timebased activation will expire 6/14/2027 9:21:04 AM","Activated with expiration","Activated",1)]
    [InlineData("Windows is in Notification mode","Not activated (notification mode)","Not activated",5)]
    [InlineData("Initial grace period ends 6/14/2027 9:21:04 AM","Not activated (grace period)","Not activated",-1)]
    [InlineData("Unlicensed","Not activated (unlicensed)","Not activated",0)]
    public void LicensingDialogMessagesAreClassified(string message,string status,string activation,int code){
        var reading=LicensingDialog.Classify("  "+message+"\r\n")!;
        Assert.Equal(status,reading.Status);Assert.Equal(activation,reading.Activation);Assert.Equal(code,reading.LicenseStatus);
    }
    [Theory]
    [InlineData("")]
    [InlineData("Error: 0xC004F074 The Software Licensing Service reported that the computer could not be activated.")]
    [InlineData("The machine is permanently activated. Partial Product Key: 3V66T")]
    [InlineData("Product Key: ABCDE-FGHIJ-KLMNO-PQRST-UVWXY")]
    [InlineData("Installation ID: 123456")]
    [InlineData("Windows is in Notification mode owner@example.test")]
    public void LicensingDialogRejectsUnknownOrPrivateText(string message)=>Assert.Null(LicensingDialog.Classify(message));

    private static byte[] Dialog(CaptureTarget t,string message="Windows is in Notification mode",string? status=null,bool rendered=true,
        string source=HybridEvidenceRunner.LicensingDialogSource,string? device=null,string explanation="Captured using the Windows licensing dialog (slmgr /xpr, read-only).")=>
        JsonSerializer.SerializeToUtf8Bytes(new{SchemaVersion=1,Nonce="n",TargetId=t.Id,t.Category,Seconds=1.1,Error="",Artifacts=Array.Empty<object>(),
            Pages=new[]{new{Png=Convert.ToBase64String(Png()),Provenance=new{Category="Activation",DeviceId=device??t.Id,EvidenceRole="Alternative",AlternativeSource=source,
                AlternativeProof=new{Message=message,Product="Windows(R), Core edition",DialogStatus=status??LicensingDialog.Classify(message)?.Status??"x",
                    RenderedStatus=new{Rendered=rendered,Regions=1,MinimumInk=0.14},PrimaryReason=ActivationReason},
                Explanation=explanation,PageVerified=true,ProcessId=4242,ProcessCreated=133000000000000000L,Handle=77,CaptureMethod="PrintWindow(2)"}}}});
    [Fact] public void LicensingDialogIsAcceptedAsAlternativeActivationEvidence(){
        var target=T(InspectionEvidencePlan.Create(Nuc()),"Windows Activation");
        var result=HybridEvidenceRunner.Parse(Dialog(target),target,"n",false);
        var image=Assert.Single(result.Images);
        Assert.Equal("Alternative",image.EvidenceRole);Assert.Equal("Windows Activation",image.Category);
        Assert.Equal("Captured",result.Outcome.Status);Assert.StartsWith("Alternative evidence: ",result.Outcome.Reason);
    }
    [Fact] public void LicensingDialogProofIsNotWeakened(){
        var target=T(InspectionEvidencePlan.Create(Nuc()),"Windows Activation");
        Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.Parse(Dialog(target,rendered:false),target,"n",false));
        Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.Parse(Dialog(target,status:"Permanently activated"),target,"n",false));
        Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.Parse(Dialog(target,message:"Something else"),target,"n",false));
        Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.Parse(Dialog(target,message:"Product Key: ABCDE-FGHIJ-KLMNO-PQRST-UVWXY",status:"x"),target,"n",false));
        Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.Parse(Dialog(target,source:"slmgr /dli"),target,"n",false));
        Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.Parse(Dialog(target,device:"another"),target,"n",false));
        Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.Parse(Dialog(target,explanation:" "),target,"n",false));
        // A licensing dialog never stands in for another target.
        var memory=T(InspectionEvidencePlan.Create(Nuc()),"Memory");
        Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.Parse(Dialog(memory),memory,"n",false));
    }
    [Fact] public void PrimaryActivationPageStillRequiresCropAndPaintedStatus(){
        var target=T(InspectionEvidencePlan.Create(Nuc()),"Windows Activation");
        var payload=JsonSerializer.SerializeToUtf8Bytes(new{SchemaVersion=1,Nonce="n",TargetId=target.Id,target.Category,Seconds=1,Error="",Artifacts=Array.Empty<object>(),
            Pages=new[]{new{Png=Convert.ToBase64String(Png()),Provenance=new{Category="Activation",CaptureMethod="PrintWindow(2)",ActivationState="Not active",
                PrivacyCrop=new{ActivationState="Not active"},ProcessCreated=1,ProcessId=1,Handle=1,PageVerified=true}}}});
        Assert.Throws<InvalidDataException>(()=>HybridEvidenceRunner.Parse(payload,target,"n",false));
    }

    // ---- Windows Activation Status: names and scenarios A–D -----------------------------------------------------------
    [Fact] public void ActivationIsShownAsWindowsActivationStatusWithStableInternalId(){
        var target=T(InspectionEvidencePlan.Create(Nuc()),"Windows Activation");
        Assert.Equal("Windows Activation Status",target.Label);
        Assert.Equal("Windows Activation",target.Category);
        Assert.Equal("09-Windows-Activation-Status.png",ImageLayout.FileName(9,Record(target)));
        Assert.Equal("09-Windows-Activation-Status-Alternative.png",ImageLayout.FileName(9,Record(target,role:"Alternative")));
        Assert.Equal("Windows Activation Status",QuickPlan.DisplayName("Windows Activation"));
        Assert.Equal("Windows Activation Status",CategoryDisplayConverter.Instance.Convert("Windows Activation",typeof(string),null!,null!));
        Assert.Equal("CPU",CategoryDisplayConverter.Instance.Convert("CPU",typeof(string),null!,null!));
        Assert.Equal("Windows Activation Status",new GalleryCard("Windows Activation","Windows Activation Status",null,"Missing",false,false).Caption);
        Assert.Contains("\"Activation Status\"",File.ReadAllText(Path.Combine(Repo(),"src","LaptopSpecs.App","QuickView.xaml.cs")));
        Assert.Contains("CategoryDisplayConverter.Instance",File.ReadAllText(Path.Combine(Repo(),"src","LaptopSpecs.App","MainWindow.xaml")));
        Assert.Contains("{Binding Placeholder}",File.ReadAllText(Path.Combine(Repo(),"src","LaptopSpecs.App","QuickView.xaml")));
    }
    private static ActivationReview Review(int status,string shot,string? proof=null)=>
        ActivationReview.Read(Nuc(status).Single(d=>d.Collector=="Windows").Observations,proof) with{ScreenshotState=shot};
    [Fact] public void ScenarioA_NotActivatedWithPrimaryEvidence()=>
        Assert.Equal("Not activated — Primary evidence captured",Review(5,"Captured").Status);
    [Fact] public void ScenarioB_NotActivatedWithAlternativeEvidence()=>
        Assert.Equal("Not activated — Alternative evidence captured",Review(5,"Alternative Evidence").Status);
    [Fact] public void ScenarioC_NotActivatedAndScreenshotFailed()=>
        Assert.Equal("Not activated — Screenshot capture failed",Review(5,"Capture Failed").Status);
    [Fact] public void ScenarioD_UnknownRequiresVerification(){
        Assert.Equal("Activation status unknown — Requires verification",Review(-1,"Capture Failed").Status);
        Assert.Contains("Requires verification",Review(-1,"Captured").Status);
    }
    [Fact] public void ActivatedStatusIsNotHardcoded(){
        Assert.Equal("Activated — Screenshot capture failed",Review(1,"Capture Failed").Status);
        Assert.Equal("Activated",Review(1,"Captured").Activation);
    }
    [Fact] public void ScreenshotFailureDoesNotChangeTheLicensingFacts(){
        var failed=Review(5,"Capture Failed");var captured=Review(5,"Captured");
        Assert.Equal(captured.Activation,failed.Activation);Assert.Equal(captured.Expiration,failed.Expiration);
        Assert.Equal(captured.EmbeddedOemKey,failed.EmbeddedOemKey);Assert.Equal(captured.Channel,failed.Channel);
        Assert.Equal(captured.FirmwareKeyQuery,failed.FirmwareKeyQuery);Assert.Equal(captured.ActivationMethod,failed.ActivationMethod);
    }
    [Fact] public void LicensingDialogEvidenceIsComparedWithTheLicensingService(){
        var proof=JsonSerializer.Serialize(new{AlternativeSource=HybridEvidenceRunner.LicensingDialogSource,AlternativeProof=new{Message="Windows is in Notification mode"}});
        var review=Review(5,"Alternative Evidence",proof);
        Assert.Equal("Licensing dialog and licensing service agree",review.Comparison);
        Assert.Equal("Alternative evidence — Windows licensing dialog (slmgr /xpr): Not activated (notification mode)",review.Evidence);
        Assert.Equal("Not shown",review.ActivationMethod);                                         // the dialog shows no method
        Assert.Contains("differ",Review(1,"Alternative Evidence",proof).Comparison);
        var grace=JsonSerializer.Serialize(new{AlternativeSource=HybridEvidenceRunner.LicensingDialogSource,AlternativeProof=new{Message="Initial grace period ends 1/2/2027"}});
        Assert.Equal("Licensing dialog and licensing service agree",Review(2,"Alternative Evidence",grace).Comparison);
        Assert.Equal("Not activated in the licensing dialog; licensing service unverified",Review(-1,"Alternative Evidence",proof).Activation);
    }
    [Fact] public void ActivationLinesKeepFactsSeparate(){
        var lines=Review(5,"Capture Failed").Lines();
        Assert.Equal("Windows Activation Status  |  Not activated — Screenshot capture failed",lines[0]);
        Assert.Contains("Activation Expiration  |  Not applicable",lines);
        Assert.Contains("Embedded OEM Product Key  |  Not detected",lines);
        Assert.Contains("Firmware Key Query  |  Completed successfully",lines);
        Assert.Contains("Licensing Channel  |  Retail",lines);
        Assert.Contains("Screenshot Evidence  |  No Activation screenshot",lines);
        Assert.DoesNotContain(lines,l=>l.StartsWith("Activation Evidence"));
        Assert.Single(lines,l=>l.StartsWith("Windows Activation Status"));
    }
    [Fact] public void FailedOemQueryIsNeverConfirmedAbsence(){
        Assert.Equal(("Query failed","Failed; presence unknown"),ActivationReview.OemState("","Failed"));
        Assert.Equal(("Query failed","Timed out; presence unknown"),ActivationReview.OemState("","Timed out"));
    }

    // ---- Dashboard card and shareable report -------------------------------------------------------------------------
    [Fact] public void CardShowsActivationStatusEvenWhenTheScreenshotFailed(){
        var targets=InspectionEvidencePlan.Create(Nuc());var act=T(targets,"Windows Activation");
        var outcomes=new[]{new CaptureOutcome(act.Id,act.Category,act.Label,"Failed",ActivationReason,3.3)};
        var plan=QuickPlan.Build(targets,[],outcomes:outcomes,activationStatus:shot=>Review(5,shot).Status);
        var card=plan.Cards.Single(c=>c.Category=="Windows Activation");
        Assert.Equal("Not activated — Screenshot capture failed",card.Status);
        Assert.StartsWith("Not activated — Screenshot capture failed\n",card.Placeholder);
        Assert.StartsWith("Not activated — Screenshot capture failed  ·  ",card.Summary);
        Assert.Contains(plan.Missing,t=>t.Id==act.Id);                                            // still retryable
        Assert.Null(QuickPlan.Build(targets,[],outcomes:outcomes).Cards.Single(c=>c.Category=="Windows Activation").Status);
    }
    [Fact] public void CardStatusFollowsAlternativeScreenshot(){
        var targets=InspectionEvidencePlan.Create(Nuc());var act=T(targets,"Windows Activation");
        var plan=QuickPlan.Build(targets,[new EvidenceItem(Record(act,role:"Alternative",explanation:"Captured using the Windows licensing dialog"),()=>{})],activationStatus:shot=>Review(5,shot).Status);
        Assert.Equal("Not activated — Alternative evidence captured",plan.Cards.Single(c=>c.Category=="Windows Activation").Status);
        Assert.DoesNotContain(plan.Missing,t=>t.Id==act.Id);
    }
    private static InspectionSnapshot Snapshot(bool shareCpu){
        var data=Nuc();var targets=InspectionEvidencePlan.Create(data);
        var records=targets.Where(t=>t.Category is not ("CPU" or "Windows Activation" or "System Information")).Select(t=>Record(t)).ToList();
        records.Add(Record(T(targets,"System Information"),shareCpu?new{ProcessorShown=Row}:null));
        var cpu=T(targets,"CPU");var act=T(targets,"Windows Activation");
        var outcomes=new[]{new CaptureOutcome(cpu.Id,"CPU",cpu.Label,"Failed",CpuReason,3.3),new CaptureOutcome(act.Id,act.Category,act.Label,"Failed",ActivationReason,3.3)};
        return new InspectionSnapshot("5a0000000003",DateTimeOffset.UtcNow,"NUC7i7BNH",data,records.ToArray(),new ApprovalState(),[],CaptureOutcomes:outcomes);
    }
    [Fact] public void ShareableSummaryCarriesActivationStatusAndSharedCpu(){
        var snapshot=Snapshot(true);
        var summary=new ComputerProfile(snapshot.Collectors).Summary(snapshot);
        Assert.Contains("Windows Activation Status  |  Not activated — Screenshot capture failed",summary);
        Assert.Contains("Windows Activation Status — Capture Failed  |  ",summary);
        Assert.Contains("Task Manager — CPU — Alternative Evidence  |  Processor identification shown in the System Information image",summary);
        Assert.Contains("Alternative Evidence 1 · Capture Failed 1",summary);
        Assert.DoesNotContain("Windows activation  |",summary);                                     // 5.1 duplicate lines removed
        Assert.DoesNotContain("Activation Settings  |",summary);
        Assert.DoesNotContain("Windows licensing service  |",summary);
        Assert.Equal(1,summary.Split('\n').Count(l=>l.StartsWith("Windows Activation Status  |")));
    }
    [Fact] public void LicensingUsesTheSameScreenshotStateAsCoverage(){
        var snapshot=Snapshot(false);var review=new ComputerProfile(snapshot.Collectors).Licensing(snapshot);
        Assert.Equal("Capture Failed",review.ScreenshotState);
        var row=EvidenceCoverage.ForReport(InspectionEvidencePlan.Create(snapshot.Collectors),snapshot.Evidence,snapshot.CaptureOutcomes).Single(r=>r.Category=="Windows Activation");
        Assert.Equal(row.State,review.ScreenshotState);
    }
    [Fact] public void HtmlShowsWindowsActivationStatusCard(){
        var snapshot=Snapshot(true);var review=new ComputerProfile(snapshot.Collectors).Licensing(snapshot);
        var json=JsonSerializer.Serialize(new{ActivationReview=review,snapshot.Collectors,snapshot.Laptop});
        Assert.Contains("\"Status\":\"Not activated \\u2014 Screenshot capture failed\"",json);
        var html=InspectionSummary.Render(json,"summary");
        Assert.Contains(">Windows Activation Status<",html);
        Assert.Contains(WebUtility.HtmlEncode("Not activated — Screenshot capture failed"),html);
        Assert.Contains("Licensing finding",html);
    }
    [Fact] public void ReportTextNamesWindowsActivationStatus(){
        var source=File.ReadAllText(Path.Combine(Repo(),"src","LaptopSpecs.Core","Reporting","ReportWriter.cs"));
        Assert.Contains("WINDOWS ACTIVATION STATUS",source);
    }

    // ---- Worker scripts: read-only licensing only ----------------------------------------------------------------------
    [Fact] public void WorkerScriptsNeverModifyLicensing(){
        foreach(var file in Directory.EnumerateFiles(Path.Combine(Repo(),"scripts"),"*.ps1",SearchOption.AllDirectories)){
            var text=File.ReadAllText(file);
            foreach(var forbidden in new[]{"/ato","/ipk","/upk","/rearm","/cpky","/skms","/dli","/dlv"})
                Assert.False(System.Text.RegularExpressions.Regex.IsMatch(text,@"slmgr[^\r\n]{0,120}"+System.Text.RegularExpressions.Regex.Escape(forbidden)+@"\b",System.Text.RegularExpressions.RegexOptions.IgnoreCase),
                    Path.GetFileName(file)+" uses slmgr "+forbidden);
        }
        var display=File.ReadAllText(Path.Combine(Repo(),"scripts","Collectors","AdvancedDisplay3.ps1"));
        Assert.Contains("/xpr",display);
    }
}
