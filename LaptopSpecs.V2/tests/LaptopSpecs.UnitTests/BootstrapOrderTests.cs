using System;
using System.Collections.Generic;
using System.Linq;
using System.Reflection;
using System.Reflection.Emit;
using Xunit;

namespace LaptopSpecs.UnitTests;

// Alpha 4.8: package verification must run before any UI assembly is loaded. The JIT resolves every type a method
// references when it compiles that method, so Program.Main (and anything it can inline) must not reference WPF or WinForms.
public sealed class BootstrapOrderTests
{
    private static readonly string[] Ui=["PresentationFramework","PresentationCore","WindowsBase","System.Xaml","System.Windows.Forms","System.Windows.Forms.Primitives","System.Drawing.Common","System.Drawing"];
    private static readonly Dictionary<short,OpCode> Codes=typeof(OpCodes).GetFields(BindingFlags.Public|BindingFlags.Static)
        .Select(f=>(OpCode)f.GetValue(null)!).ToDictionary(o=>o.Value);

    internal static IEnumerable<string> ReferencedAssemblies(MethodBase method)
    {
        var body=method.GetMethodBody()!;var il=body.GetILAsByteArray()!;var module=method.Module;
        foreach(var local in body.LocalVariables)yield return local.LocalType.Assembly.GetName().Name!;
        foreach(var clause in body.ExceptionHandlingClauses)
            if(clause.Flags==ExceptionHandlingClauseOptions.Clause)yield return clause.CatchType!.Assembly.GetName().Name!;
        var generics=method.DeclaringType!.GetGenericArguments();
        for(int i=0;i<il.Length;)
        {
            short value=il[i]==0xFE?(short)(0xFE00|il[i+1]):il[i];
            var op=Codes[value];i+=op.Size;
            int size=op.OperandType switch{
                OperandType.InlineNone=>0,OperandType.ShortInlineBrTarget or OperandType.ShortInlineI or OperandType.ShortInlineVar=>1,
                OperandType.InlineVar=>2,OperandType.InlineI8 or OperandType.InlineR=>8,
                OperandType.InlineSwitch=>4+4*BitConverter.ToInt32(il,i),_=>4};
            if(op.OperandType is OperandType.InlineMethod or OperandType.InlineType or OperandType.InlineField or OperandType.InlineTok)
            {
                var member=module.ResolveMember(BitConverter.ToInt32(il,i),generics,null)!;
                if(member is Type t)yield return t.Assembly.GetName().Name!;
                else{
                    yield return member.DeclaringType!.Assembly.GetName().Name!;
                    if(member is MethodInfo m){yield return m.ReturnType.Assembly.GetName().Name!;foreach(var p in m.GetParameters())yield return p.ParameterType.Assembly.GetName().Name!;}
                    if(member is ConstructorInfo c)foreach(var p in c.GetParameters())yield return p.ParameterType.Assembly.GetName().Name!;
                    if(member is FieldInfo f)yield return f.FieldType.Assembly.GetName().Name!;
                }
            }
            i+=size;
        }
    }

    [Fact]public void MainReferencesNoUiAssembly()
    {
        var main=typeof(LaptopSpecs.App.Program).GetMethod("Main")!;
        var used=ReferencedAssemblies(main).Distinct().ToArray();
        Assert.Empty(used.Intersect(Ui));
        Assert.Contains("LaptopSpecs.Core",used);
    }

    [Fact]public void PostVerificationEntryPointsAreNotInlinedAndDashboardUsesWpf()
    {
        var app=typeof(LaptopSpecs.App.Program).Assembly;
        foreach(var (type,name) in new[]{("LaptopSpecs.App.Dashboard","Run"),("LaptopSpecs.App.Bootstrap","VerifyBridge"),("LaptopSpecs.App.Bootstrap","CaptureWorker")})
        {
            var method=app.GetType(type,true)!.GetMethod(name,BindingFlags.Static|BindingFlags.NonPublic)!;
            Assert.True(method.MethodImplementationFlags.HasFlag(MethodImplAttributes.NoInlining),type+"."+name);
        }
        var run=app.GetType("LaptopSpecs.App.Dashboard",true)!.GetMethod("Run",BindingFlags.Static|BindingFlags.NonPublic)!;
        Assert.Contains("PresentationFramework",ReferencedAssemblies(run));
        // The record passed across the boundary carries no UI types.
        var record=app.GetType("LaptopSpecs.App.DashboardStart",true)!;
        Assert.Empty(record.GetProperties().Select(p=>p.PropertyType.Assembly.GetName().Name!).Intersect(Ui));
    }

    [Fact]public void BootstrapReportsUiAssembliesForBuildGate()
    {
        var names=(string[])typeof(LaptopSpecs.App.Program).Assembly.GetType("LaptopSpecs.App.Bootstrap",true)!
            .GetField("UiAssemblies",BindingFlags.Static|BindingFlags.NonPublic)!.GetValue(null)!;
        Assert.Contains("PresentationFramework",names);Assert.Contains("System.Windows.Forms",names);
    }
}
