using System;
using System.Runtime.InteropServices;
// Read-only named-pipe peer check, compiled inside the isolated Framework worker.
public static class InspectionConsoleSession {
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool GetNamedPipeClientProcessId(IntPtr pipe, out uint pid);
    public static uint Peer(IntPtr pipe) {uint pid;if(!GetNamedPipeClientProcessId(pipe,out pid))throw new InvalidOperationException("Console pipe peer identity unavailable");return pid;}
}
