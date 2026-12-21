using System.IO;
using System.Reflection;
using System.Text;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;
using LaptopSpecs.App;
using LaptopSpecs.Core.Evidence;
using Xunit;

namespace LaptopSpecs.UnitTests;
public sealed class EvidencePresentationTests
{
    private static EvidenceRecord Image(int page,string role,string device="remote") => Alpha3WorkspaceTests.Image(device,"Remote Management") with { Kind="GenuineWindowsUtility",IdentityProof=JsonSerializer.Serialize(new{Page=page,PageCount=8,PageRole=role}),CapturedUtc=DateTimeOffset.UtcNow.AddSeconds(page) };
    private static byte[] Output(string text,int code=0,string context="Elevated application account")=>JsonSerializer.SerializeToUtf8Bytes(new{Text=text,ExitCode=code,Privilege=new{ExecutionContext=context}});
    private const string Text="| Device State |\n AzureAdJoined : NO\n EnterpriseJoined : NO\n DomainJoined : YES\n| User State |\n WorkplaceJoined : YES\n WorkAccountCount : 2\n NgcSet : YES\n WamDefaultAuthority : consumers\n| SSO State |\n AzureAdPrt : NO\n EnterprisePrt : NO\n| Work Account 1 |\n DomainJoined : NO\n TenantName : PRIVATE-TENANT";
    [Fact] public void PrimaryWinsRegardlessOfArrivalOrDiagnosticTimestamp()
    {var primary=Image(1,"PrimaryRegistration");var last=Image(8,"SupplementalDiagnostics");Assert.Equal(primary,EvidencePresentation.Preferred([last,primary]));Assert.Equal(new[]{1,2,8},EvidencePresentation.Order([last,Image(2,"AdditionalRegistration"),primary]).Select(r=>EvidencePresentation.Page(r).Number));}
    [Fact] public void NewPrimaryWinsRetriesAndLegacyPageOneRemainsFirst()
    {var old=Image(1,"PrimaryRegistration") with{CapturedUtc=DateTimeOffset.UtcNow.AddDays(-1)};var newer=Image(1,"PrimaryRegistration");Assert.Equal(newer,EvidencePresentation.Preferred([old,newer,Image(8,"SupplementalDiagnostics")]));var legacy=old with{IdentityProof="{\"Page\":1,\"PageCount\":8}"};Assert.Contains("legacy",EvidencePresentation.Page(legacy).Role);}
    [Theory][InlineData("{}")] [InlineData("not json")] [InlineData("{\"Page\":8,\"PageCount\":8,\"PageRole\":\"PrimaryRegistration\"}")]
    public void UntrustedMetadataCannotClaimPrimary(string proof)=>Assert.DoesNotContain("Primary",EvidencePresentation.Page(Image(1,"PrimaryRegistration") with{IdentityProof=proof}).Role);
    [Fact]public void ImportedImageDoesNotGainVerifiedPresentation()=>Assert.Equal("",EvidencePresentation.Page(Image(1,"PrimaryRegistration") with{Kind="TechnicianProvided"}).Role);
    [Fact]public void SummaryUsesActualSectionFieldsAndFlagsOrganizationWithoutClaimingMdm()
    {var facts=RegistrationSummary.Read(Output(Text),true);Assert.Equal("YES",facts.Single(f=>f.Field=="Domain joined").State);Assert.Contains("review required",facts.Single(f=>f.Field=="Domain joined").Value);Assert.Equal("NO",facts.Single(f=>f.Field=="Azure AD PRT (query token)").State);Assert.Equal("NOT VERIFIED",facts.Single(f=>f.Field=="Actual MDM enrollment").State);Assert.DoesNotContain(facts,f=>f.Value.Contains("PRIVATE-TENANT"));Assert.Equal("NOT VERIFIED",facts.Single(f=>f.Field=="Cloud Autopilot").State);}
    [Fact]public void MissingAndConflictingFieldsAreNotFalseNegatives()
    {var missing=RegistrationSummary.Read(Output("| User State |\n NgcSet : YES\n WamDefaultAuthority : consumers"),false);Assert.Equal("NOT AVAILABLE",missing.Single(f=>f.Field=="Microsoft Entra / Azure AD joined").State);Assert.Equal("NOT VERIFIED",missing.Single(f=>f.Field=="Genuine console evidence").State);var conflict=RegistrationSummary.Read(Output(Text+"\n| Device State |\n DomainJoined : NO"),false);Assert.Equal("NOT VERIFIED",conflict.Single(f=>f.Field=="Domain joined").State);}
    [Fact]public void CommandFailureNeverExposesSuccessfulJoinStates()
    {var facts=RegistrationSummary.Read(Output(Text,1),true);Assert.Equal("QUERY FAILED",facts.Single(f=>f.Field=="Domain joined").State);Assert.Equal("QUERY FAILED",facts.Single(f=>f.Field.StartsWith("Command execution")).State);}
    [Theory][InlineData("Elevated application account","Elevated application account")][InlineData("LocalSystem","LocalSystem token")][InlineData("UNKNOWN-CONTEXT","NOT VERIFIED")]
    public void ActualTokenAndOriginalInteractiveContextAreDistinct(string context,string label)
    {var facts=RegistrationSummary.Read(Output(Text,0,context),true);Assert.StartsWith(label,facts.Single(f=>f.Field=="Actual execution context").Value);Assert.Equal("NOT VERIFIED",facts.Single(f=>f.Field.StartsWith("Original interactive")).State);}
    [Fact]public void InvalidNativePayloadIsQueryFailure()=>Assert.Equal("QUERY FAILED",RegistrationSummary.Read(Encoding.UTF8.GetBytes("invalid"),false).First().State);
    private static void Sta(Action action){Exception? failure=null;var t=new Thread(()=>{try{action();}catch(Exception e){failure=e;}finally{Dispatcher.CurrentDispatcher.InvokeShutdown();}});t.SetApartmentState(ApartmentState.STA);t.Start();Assert.True(t.Join(TimeSpan.FromSeconds(20)));if(failure is not null)throw new Exception("STA presentation test",failure);}
    [Fact]public void ActualViewModelPreservesPrimaryAndExplicitSupplementalChoice()=>Sta(()=>{
        var model=new InspectionViewModel(false);var target=new CaptureTarget("remote","Remote Management","Fixture",[]);typeof(InspectionViewModel).GetField("targets",BindingFlags.Instance|BindingFlags.NonPublic)!.SetValue(model,new[]{target});model.SelectedCategory="Remote Management";
        var primary=Image(1,"PrimaryRegistration");model.AddEvidence(primary);model.AddEvidence(Image(8,"SupplementalDiagnostics"));Assert.Equal(primary.Id,model.SelectedEvidence?.Record.Id);
        model.SelectedEvidence=model.Evidence.Last();var manual=model.SelectedEvidence.Record.Id;model.AddEvidence(Image(2,"AdditionalRegistration"));Assert.Equal(manual,model.SelectedEvidence.Record.Id);
        model.SelectedCategory="CPU";Assert.Null(model.SelectedEvidence);model.SelectedCategory="Remote Management";Assert.Equal(manual,model.SelectedEvidence?.Record.Id);Assert.All(model.Evidence,e=>{Assert.False(e.Retain);Assert.False(e.Reviewed);Assert.True(e.Record.Sensitive);});
    });
    [Fact]public void PreviewFitsNewImageAndKeepsWideActivationAspectRatio()=>Sta(()=>{
        var model=new InspectionViewModel(false);model.SelectedCategory="Evidence Review";var image=Alpha3WorkspaceTests.Image("activation","Windows Activation");model.AddEvidence(image);var viewer=new EvidencePreviewWindow(model);viewer.Show();viewer.UpdateLayout();
        var state=JsonSerializer.SerializeToElement(viewer.InspectState());Assert.True(state.GetProperty("Fit").GetBoolean());Assert.True(state.GetProperty("SourceMatchesSelection").GetBoolean());var decoded=model.Preview!;Assert.Equal(decoded.PixelWidth/(double)decoded.PixelHeight,state.GetProperty("ImageWidth").GetDouble()/state.GetProperty("ImageHeight").GetDouble(),5);
        viewer.Close();
    });
}
