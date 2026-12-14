// Read-only DXCore properties. Interface order follows Microsoft's dxcore_interface.h.
using System;
using System.Text;
using System.Runtime.InteropServices;
[ComImport,Guid("78ee5945-c36e-4b13-a669-005dd11c0f06"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
public interface IInspectionDxFactory {
 [PreserveSig] int CreateAdapterList(uint count,[In,MarshalAs(UnmanagedType.LPArray,SizeParamIndex=0)] Guid[] attributes,ref Guid iid,[MarshalAs(UnmanagedType.Interface)] out IInspectionDxList list);
}
[ComImport,Guid("526c7776-40e9-459b-b711-f32ad76dfc28"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
public interface IInspectionDxList {
 [PreserveSig] int GetAdapter(uint index,ref Guid iid,[MarshalAs(UnmanagedType.Interface)] out IInspectionDxAdapter adapter);
 [PreserveSig] uint GetAdapterCount();
}
[ComImport,Guid("f0db4c7f-fe5a-42a2-bd62-f2a6cf6fc83e"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
public interface IInspectionDxAdapter {
 [PreserveSig] [return:MarshalAs(UnmanagedType.I1)] bool IsValid();
 [PreserveSig] [return:MarshalAs(UnmanagedType.I1)] bool IsAttributeSupported(ref Guid attribute);
 [PreserveSig] [return:MarshalAs(UnmanagedType.I1)] bool IsPropertySupported(uint property);
 [PreserveSig] int GetProperty(uint property,UIntPtr size,IntPtr data);
 [PreserveSig] int GetPropertySize(uint property,out UIntPtr size);
}
public static class InspectionGraphicsTopology {
 [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
 [DllImport("dxcore.dll")] static extern int DXCoreCreateAdapterFactory(ref Guid iid,[MarshalAs(UnmanagedType.Interface)] out IInspectionDxFactory factory);
 public class Adapter {
  public string Description;public uint VendorId,DeviceId,SubSystemId,Revision;
  public bool? IsHardware,IsIntegrated,IsDetachable;public string Error;
 }
 static byte[] Property(IInspectionDxAdapter adapter,uint property) {
  if(!adapter.IsPropertySupported(property))return null;
  UIntPtr size;Marshal.ThrowExceptionForHR(adapter.GetPropertySize(property,out size));ulong length=size.ToUInt64();
  if(length==0||length>65536)throw new InvalidOperationException("DXCore property size outside limit");
  IntPtr data=Marshal.AllocHGlobal((int)length);
  try {Marshal.ThrowExceptionForHR(adapter.GetProperty(property,size,data));byte[] bytes=new byte[(int)length];Marshal.Copy(data,bytes,0,bytes.Length);return bytes;}finally{Marshal.FreeHGlobal(data);}
 }
 static bool? Flag(IInspectionDxAdapter adapter,uint property) {byte[] bytes=Property(adapter,property);return bytes==null?(bool?)null:bytes[0]!=0;}
 public static Adapter[] Read() {
  IInspectionDxFactory factory=null;IInspectionDxList list=null;Adapter[] result=new Adapter[0];
  try {
   Guid factoryId=typeof(IInspectionDxFactory).GUID,listId=typeof(IInspectionDxList).GUID,adapterId=typeof(IInspectionDxAdapter).GUID;
   Marshal.ThrowExceptionForHR(DXCoreCreateAdapterFactory(ref factoryId,out factory));
   Guid graphics=new Guid("8c47866b-7583-450d-f0f0-6bada895af4b");
   Marshal.ThrowExceptionForHR(factory.CreateAdapterList(1,new Guid[]{graphics},ref listId,out list));
   uint count=list.GetAdapterCount();if(count>64)throw new InvalidOperationException("DXCore adapter count outside limit");
   for(uint i=0;i<count;i++) {
    IInspectionDxAdapter adapter=null;Adapter entry=new Adapter();
    try {
     Marshal.ThrowExceptionForHR(list.GetAdapter(i,ref adapterId,out adapter));if(!adapter.IsValid())throw new InvalidOperationException("DXCore adapter invalidated");
     byte[] description=Property(adapter,2);entry.Description=description==null?null:Encoding.UTF8.GetString(description).TrimEnd('\0');
     byte[] id=Property(adapter,3);if(id!=null&&id.Length>=16){entry.VendorId=BitConverter.ToUInt32(id,0);entry.DeviceId=BitConverter.ToUInt32(id,4);entry.SubSystemId=BitConverter.ToUInt32(id,8);entry.Revision=BitConverter.ToUInt32(id,12);}
     entry.IsHardware=Flag(adapter,11);entry.IsIntegrated=Flag(adapter,12);entry.IsDetachable=Flag(adapter,13);
    }catch(Exception error){entry.Error=error.Message;}finally{if(adapter!=null)Marshal.ReleaseComObject(adapter);}
    Array.Resize(ref result,result.Length+1);result[result.Length-1]=entry;
   }
   return result;
  }finally{if(list!=null)Marshal.ReleaseComObject(list);if(factory!=null)Marshal.ReleaseComObject(factory);}
 }
}
