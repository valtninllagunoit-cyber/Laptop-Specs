using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class DiskConnection164
{
    [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)]
    static extern uint CM_Locate_DevNodeW(out uint node, string id, uint flags);
    [DllImport("cfgmgr32.dll")]
    static extern uint CM_Get_Parent(out uint parent, uint child, uint flags);
    [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)]
    static extern uint CM_Get_Device_IDW(uint node, StringBuilder buffer, uint length, uint flags);

    // Configuration Manager reports topology without loading the Storage module
    // or invoking a PowerShell PnP cmdlet separately for every ancestor.
    public static string[] Ancestors(string id)
    {
        uint node;
        if (String.IsNullOrWhiteSpace(id) || CM_Locate_DevNodeW(out node, id, 0) != 0)
            throw new InvalidOperationException("PnP device node unavailable");
        List<string> path = new List<string>();
        for (int depth = 0; depth < 16; depth++)
        {
            StringBuilder name = new StringBuilder(4096);
            if (CM_Get_Device_IDW(node, name, 4096, 0) != 0)
                throw new InvalidOperationException("PnP ancestor identity unavailable");
            path.Add(name.ToString());
            if (String.Equals(name.ToString(), "HTREE\\ROOT\\0", StringComparison.OrdinalIgnoreCase))
                return path.ToArray();
            uint parent;
            if (CM_Get_Parent(out parent, node, 0) != 0)
                throw new InvalidOperationException("PnP ancestry did not reach root");
            node = parent;
        }
        throw new InvalidOperationException("PnP ancestry exceeds bounded depth");
    }
}
