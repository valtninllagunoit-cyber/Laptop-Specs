using System;

using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using Accessibility;
public static class InspectionAccessibility {
    [DllImport("oleacc.dll")] static extern int AccessibleObjectFromWindow(IntPtr h, uint id, ref Guid iid, [MarshalAs(UnmanagedType.Interface)] out object result);
    [DllImport("oleacc.dll")] static extern int AccessibleChildren(IAccessible parent, int start, int count, [Out, MarshalAs(UnmanagedType.LPArray, SizeParamIndex=2)] object[] children, out int obtained);
    delegate bool EnumProc(IntPtr h, IntPtr p);
    [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr h, EnumProc callback, IntPtr p);
    public static IntPtr[] Children(IntPtr h) {IntPtr[] list=new IntPtr[0];EnumChildWindows(h,(c,p)=>{if(list.Length<600){Array.Resize(ref list,list.Length+1);list[list.Length-1]=c;}return list.Length<600;},IntPtr.Zero);return list;}
    public class Node {public string Name; public int Role; public int State; public IAccessible Owner; public object Child;}
    static void Walk(IAccessible obj, object child, ref Node[] nodes, int depth, ref int visited) {
        if(visited++>=600 || nodes.Length>=600 || depth>12)return;
        try {
            int state=Convert.ToInt32(obj.get_accState(child));
            if((state & 0x18000)==0) {Array.Resize(ref nodes,nodes.Length+1);nodes[nodes.Length-1]=new Node{Name=obj.get_accName(child)??"",Role=Convert.ToInt32(obj.get_accRole(child)),State=state,Owner=obj,Child=child};}
            if(!Equals(child,0)) return;
            int count=Math.Min(obj.accChildCount,600-nodes.Length);if(count<=0)return;
            object[] children=new object[count];int got;
            if(AccessibleChildren(obj,0,count,children,out got)<0)return;
            for(int i=0;i<got && nodes.Length<600 && visited<600;i++) {
                var accessible=children[i] as IAccessible;
                if(accessible!=null)Walk(accessible,0,ref nodes,depth+1,ref visited);
                else if(children[i] is int)Walk(obj,children[i],ref nodes,depth+1,ref visited);
            }
        } catch(COMException) {} catch(InvalidCastException) {}
    }
    public static Node[] Nodes(IntPtr h) {
        Guid iid=new Guid("618736e0-3c3d-11cf-810c-00aa00389b71");object root;
        if(AccessibleObjectFromWindow(h,0xFFFFFFFC,ref iid,out root)<0)throw new InvalidOperationException("MSAA provider unavailable");
        Node[] nodes=new Node[0];var accessible=root as IAccessible;
        int visited=0;if(accessible!=null)Walk(accessible,0,ref nodes,0,ref visited);return nodes;
    }
    public static void Select(IntPtr h,string pattern) {
        Node[] candidates=new Node[0];
        foreach(var node in Nodes(h)) if(Regex.IsMatch(node.Name,pattern,RegexOptions.IgnoreCase) && (node.Role==0x22 || node.Role==0x24 || node.Role==0x25 || node.Role==0x2B)) {Array.Resize(ref candidates,candidates.Length+1);candidates[candidates.Length-1]=node;}
        if(candidates.Length!=1)throw new InvalidOperationException("NOT SUPPORTED: MSAA navigation target unavailable or ambiguous");
        var n=candidates[0];if((n.State & 2)!=0)return;
        try {n.Owner.accSelect(3,n.Child);} catch(COMException) {n.Owner.accDoDefaultAction(n.Child);}
    }
}
