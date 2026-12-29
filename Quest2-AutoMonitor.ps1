<#
Quest 2 / Virtual Desktop: automatically select the Linux FHD (LNX0000) monitor.
Modes: -Install (default), -Worker, -Status, -Uninstall.
No network calls, third-party tools, driver changes, or persistent display settings.
The task runs in the logged-in user's interactive session, at limited privileges.
Version 5: event-driven WMI, windowless launcher, two-stage resolution selection.
#>
[CmdletBinding()]
param(
    [ValidateSet('Install','Worker','Status','Uninstall')]
    [string]$Mode = 'Install',
    [switch]$CloseSessionApps
)
$ErrorActionPreference = 'Stop'
$taskName = 'Quest2-VirtualDesktop-AutoMonitor'
$folder = Join-Path $env:LOCALAPPDATA $taskName
$installed = Join-Path $folder 'Quest2-AutoMonitor.ps1'
$launcher = Join-Path $folder 'Quest2-AutoMonitor-Launcher.exe'
$logFile = Join-Path $folder 'monitor.log'
$eventSource = 'Quest2-VirtualDesktop-MonitorChange'
$coalesceMilliseconds = 1000
$closeFlag = Join-Path $folder 'close-session-apps.enabled'

function Write-Log([string]$Message) {
    if ((Test-Path -LiteralPath $logFile) -and (Get-Item -LiteralPath $logFile).Length -gt 524288) {
        Move-Item -LiteralPath $logFile -Destination ($logFile + '.old') -Force
    }
    Add-Content -LiteralPath $logFile -Value ('{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $Message)
}

if ($Mode -eq 'Status') {
    Get-ScheduledTask -TaskName $taskName -TaskPath '\' -ErrorAction SilentlyContinue |
        Select-Object -Property @('TaskName','State')
    if (Test-Path -LiteralPath $logFile) { Get-Content -LiteralPath $logFile -Tail 30 }
    return
}

if ($Mode -in @('Install','Uninstall')) {
    $existing = Get-ScheduledTask -TaskName $taskName -TaskPath '\' -ErrorAction SilentlyContinue
    if ($existing) {
        if (-not ($existing.Actions.Arguments -like "*$installed*")) {
            throw "A task named $taskName already exists with a different action; nothing changed."
        }
        if ($existing.State -eq 'Running') {
            Stop-ScheduledTask -TaskName $taskName -TaskPath '\'
            for ($i = 0; $i -lt 20; $i++) {
                if ((Get-ScheduledTask -TaskName $taskName -TaskPath '\').State -ne 'Running') { break }
                Start-Sleep -Milliseconds 250
            }
            if ((Get-ScheduledTask -TaskName $taskName -TaskPath '\').State -eq 'Running') {
                throw 'Previous worker has not stopped; refusing to overwrite the running task.'
            }
        }
    }
    # A launcher may outlive its child or vice versa after task cancellation.
    # Stop ONLY workers belonging to this install and this interactive session.
    $sessionId = (Get-Process -Id $PID).SessionId
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
        Where-Object {
            ($_.SessionId -eq $sessionId -and $_.CommandLine -and
             $_.CommandLine.IndexOf($installed, [StringComparison]::OrdinalIgnoreCase) -ge 0 -and
             $_.CommandLine -match '(?i)-Mode\s+Worker(?:\s|$)')
        } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    if ($Mode -eq 'Uninstall') {
        if ($existing) { Unregister-ScheduledTask -TaskName $taskName -TaskPath '\' -Confirm:$false }
        # Remove only our known files, not unrelated contents of this folder.
        foreach ($file in @($installed,$launcher,$closeFlag,$logFile,($logFile + '.old'))) {
            if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file -Force }
        }
        if ((Test-Path -LiteralPath $folder) -and -not (Get-ChildItem -LiteralPath $folder -Force)) {
            Remove-Item -LiteralPath $folder
        }
        Write-Host 'Uninstalled. Disconnect Virtual Desktop to restore your usual display configuration.'
        return
    }
    New-Item -ItemType Directory -Path $folder -Force | Out-Null
    if ($PSCommandPath -ne $installed) { Copy-Item -LiteralPath $PSCommandPath -Destination $installed -Force }
    $user = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
    if ($CloseSessionApps) {
        New-Item -Path $closeFlag -ItemType File -Force | Out-Null
    } elseif (Test-Path -LiteralPath $closeFlag) {
        Remove-Item -LiteralPath $closeFlag
    }
    # Compile a tiny GUI-subsystem launcher locally using the Windows PowerShell
    # compiler. CreateNoWindow prevents Windows Terminal from opening a console.
    # The launcher waits for the worker so the scheduled task reflects its lifetime.
    $launcherSource = @'
using System;
using System.Diagnostics;
using System.IO;
public static class QuestAutoMonitorLauncher {
    [STAThread]
    public static int Main(string[] args) {
        if (args.Length != 1) return 2;
        string script = Path.GetFullPath(args[0]);
        try {
            if (!File.Exists(script)) throw new FileNotFoundException("Worker script missing",script);
            string shell = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), @"WindowsPowerShell\v1.0\powershell.exe");
            ProcessStartInfo psi = new ProcessStartInfo();
            psi.FileName = shell;
            psi.Arguments = "-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File \"" + script + "\" -Mode Worker";
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.WindowStyle = ProcessWindowStyle.Hidden;
            using (Process worker = Process.Start(psi)) {
                if (worker == null) throw new InvalidOperationException("Worker failed to start");
                worker.WaitForExit();
                return worker.ExitCode;
            }
        } catch (Exception e) {
            try { File.AppendAllText(Path.Combine(Path.GetDirectoryName(script),"monitor.log"),
                DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + " Launcher failed: " + e.Message + Environment.NewLine); }
            catch { }
            return 1;
        }
    }
}
'@
    if (Test-Path -LiteralPath $launcher) { Remove-Item -LiteralPath $launcher -Force }
    Add-Type -TypeDefinition $launcherSource -Language CSharp -OutputAssembly $launcher -OutputType WindowsApplication
    if (-not (Test-Path -LiteralPath $launcher)) { throw 'Windowless launcher compilation failed.' }
    $arg = '"{0}"' -f $installed
    $action = New-ScheduledTaskAction -Execute $launcher -Argument $arg
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $user
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -StartWhenAvailable
    Register-ScheduledTask -TaskName $taskName -TaskPath '\' -Action $action -Trigger $trigger `
        -Principal $principal -Settings $settings -Description 'Switch to Quest 2 Virtual Desktop monitor on connection.' -Force | Out-Null
    Start-ScheduledTask -TaskName $taskName -TaskPath '\'
    Write-Host 'Version 5 (event-driven, windowless) installed and start requested. Check the log after connecting Virtual Desktop.'
    Write-Host "Log: $logFile"
    return
}

# Native Windows Connecting and Configuring Displays API.
# The type definitions use the layout documented in wingdi.h.
$native = @'
using System;
using System.Runtime.InteropServices;
using System.ComponentModel;
using System.Threading;

public static class QuestAutoMonitor {
    private const uint QdcActiveVirtualAware = 0x12;
    private const uint SdcValidate = 0x8060; // virtual-aware, supplied config, validate
    private const uint SdcApply = 0x80A0;    // virtual-aware, supplied config, apply, NOT save
    private const uint AllowChanges = 0x400;
    private const uint InvalidIndex = 0xffffffff;
    private const uint VirtualMode = 8;

    [StructLayout(LayoutKind.Sequential)]
    private struct Luid { public uint low; public int high; }
    [StructLayout(LayoutKind.Sequential)]
    private struct Source { public Luid adapter; public uint id, modeIndex, status; }
    [StructLayout(LayoutKind.Sequential)]
    private struct Target {
        public Luid adapter;
        public uint id, modeIndex, technology, rotation, scaling;
        public uint numerator, denominator, scanline, available, status;
    }
    [StructLayout(LayoutKind.Sequential)]
    private struct Path { public Source source; public Target target; public uint flags; }

    // DISPLAYCONFIG_MODE_INFO is 64 bytes. All members of its 48-byte union
    // are preserved, including target video timing, when saving/restoring.
    [StructLayout(LayoutKind.Explicit, Size=64)]
    private struct Mode {
        [FieldOffset(0)] public uint type;
        [FieldOffset(4)] public uint id;
        [FieldOffset(8)] public Luid adapter;
        [FieldOffset(16)] public uint width;
        [FieldOffset(20)] public uint height;
        [FieldOffset(24)] public uint pixelFormat;
        [FieldOffset(28)] public int x;
        [FieldOffset(32)] public int y;
        [FieldOffset(16)] public ulong raw0;
        [FieldOffset(24)] public ulong raw1;
        [FieldOffset(32)] public ulong raw2;
        [FieldOffset(40)] public ulong raw3;
        [FieldOffset(48)] public ulong raw4;
        [FieldOffset(56)] public ulong raw5;
    }
    [StructLayout(LayoutKind.Sequential)]
    private struct Header { public uint type, size; public Luid adapter; public uint id; }
    [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
    private struct Name {
        public Header header;
        public uint flags, technology;
        public ushort manufacturer, product;
        public uint connector;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst=64)] public string friendly;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst=128)] public string devicePath;
    }
    [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
    private struct SourceName {
        public Header header;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst=32)] public string deviceName;
    }
    // DEVMODEW layout. The union at offset 76 is the display-oriented branch.
    [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
    private struct DevMode {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst=32)] public string deviceName;
        public ushort specVersion, driverVersion, size, driverExtra;
        public uint fields;
        public int positionX, positionY;
        public uint orientation, fixedOutput;
        public short color, duplex, yResolution, ttOption, collate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst=32)] public string formName;
        public ushort logPixels;
        public uint bitsPerPel, width, height, flags, frequency;
        public uint icmMethod, icmIntent, mediaType, ditherType, reserved1, reserved2, panningWidth, panningHeight;
    }
    [DllImport("user32.dll", EntryPoint="DisplayConfigGetDeviceInfo", ExactSpelling=true, CharSet=CharSet.Unicode)]
    private static extern int GetSourceName(ref SourceName name);
    [DllImport("user32.dll", EntryPoint="EnumDisplaySettingsW", ExactSpelling=true, CharSet=CharSet.Unicode)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool EnumDisplaySettings(string device, int mode, ref DevMode data);
    [DllImport("user32.dll", EntryPoint="ChangeDisplaySettingsExW", ExactSpelling=true, CharSet=CharSet.Unicode)]
    private static extern int ChangeDisplaySettingsEx(string device, ref DevMode data, IntPtr hwnd, uint flags, IntPtr param);
    [DllImport("user32.dll")]
    private static extern int GetDisplayConfigBufferSizes(uint flags, out uint paths, out uint modes);
    [DllImport("user32.dll")]
    private static extern int QueryDisplayConfig(uint flags, ref uint pathCount, [Out] Path[] paths,
        ref uint modeCount, [Out] Mode[] modes, IntPtr topology);
    [DllImport("user32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
    private static extern int DisplayConfigGetDeviceInfo(ref Name name);
    [DllImport("user32.dll")]
    private static extern int SetDisplayConfig(uint pathCount, [In] Path[] paths,
        uint modeCount, [In] Mode[] modes, uint flags);

    private class Snapshot { public Path[] paths; public Mode[] modes; }
    private static void Check(int code, string operation) {
        if (code != 0) throw new InvalidOperationException(operation + ": " + code + " (" + new Win32Exception(code).Message + ")");
    }
    private static Snapshot Read() {
        if (Marshal.SizeOf(typeof(Path)) != 72 || Marshal.SizeOf(typeof(Mode)) != 64 || Marshal.SizeOf(typeof(Name)) != 420)
            throw new InvalidOperationException("Unexpected Windows API structure sizes.");
        for (int attempt=0; attempt<4; attempt++) {
            uint pc, mc;
            Check(GetDisplayConfigBufferSizes(QdcActiveVirtualAware, out pc, out mc), "GetDisplayConfigBufferSizes");
            Path[] p = new Path[pc]; Mode[] m = new Mode[mc];
            int code = QueryDisplayConfig(QdcActiveVirtualAware, ref pc, p, ref mc, m, IntPtr.Zero);
            if (code == 122) { Thread.Sleep(100); continue; }
            Check(code,"QueryDisplayConfig");
            Array.Resize(ref p,(int)pc); Array.Resize(ref m,(int)mc);
            return new Snapshot { paths=p, modes=m };
        }
        throw new InvalidOperationException("Display topology is changing; retry after a notification.");
    }
    private static bool IsVirtual(Path p) {
        if ((p.flags & 1)==0 || p.target.available==0) return false;
        Name n = new Name();
        n.header.type=2; n.header.size=(uint)Marshal.SizeOf(typeof(Name));
        n.header.adapter=p.target.adapter; n.header.id=p.target.id;
        n.friendly=""; n.devicePath="";
        Check(DisplayConfigGetDeviceInfo(ref n),"DisplayConfigGetDeviceInfo");
        return (n.devicePath ?? "").IndexOf("DISPLAY#LNX0000#",StringComparison.OrdinalIgnoreCase)>=0
            && (n.friendly ?? "").Equals("Linux FHD",StringComparison.OrdinalIgnoreCase);
    }
    private static int Find(Snapshot s) {
        int found=-1;
        for (int i=0; i<s.paths.Length; i++) {
            if (!IsVirtual(s.paths[i])) continue;
            if (found>=0) throw new InvalidOperationException("More than one Linux FHD display is active; refusing to choose.");
            found=i;
        }
        return found;
    }
    private delegate bool WindowVisitor(IntPtr hwnd, IntPtr data);
    [DllImport("user32.dll", SetLastError=true)]
    private static extern bool EnumWindows(WindowVisitor visitor, IntPtr data);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")] private static extern IntPtr GetWindow(IntPtr hwnd, uint command);
    [DllImport("user32.dll", EntryPoint="GetWindowLongW", ExactSpelling=true)]
    private static extern int WindowStyle(IntPtr hwnd, int index);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint id);
    [DllImport("user32.dll", EntryPoint="PostMessageW", ExactSpelling=true)]
    private static extern bool PostClose(IntPtr hwnd, uint msg, IntPtr command, IntPtr data);

    private static bool Eligible(string name, DateTime born, DateTime start, DateTime end) {
        if (born < start || born >= end) return false;
        switch (name.ToLowerInvariant()) {
            case "explorer": case "shellexperiencehost": case "startmenuexperiencehost":
            case "searchhost": case "textinputhost": case "systemsettingsbroker":
            case "lockapp": case "dwm": case "sihost": case "applicationframehost":
            case "virtualdesktop.streamer": case "virtualdesktop.service":
            case "quest2-automonitor-launcher": return false;
        }
        return true;
    }

    public static string CloseSessionWindows(DateTime start, DateTime end) {
        int sent=0, failed=0;
        using (var self=System.Diagnostics.Process.GetCurrentProcess()) {
            int session=self.SessionId, worker=self.Id;
            // Windows enumerates in Z order. Queue requests asynchronously so a
            // hung game or save prompt cannot block the next application.
            bool ok=EnumWindows(delegate(IntPtr h, IntPtr unused) {
                try {
                    const int toolWindow=0x80, appWindow=0x40000;
                    int style=WindowStyle(h,-20);
                    if (!IsWindowVisible(h) || (style & toolWindow)!=0 ||
                        (GetWindow(h,4)!=IntPtr.Zero && (style & appWindow)==0)) return true;
                    uint id, current;
                    if (GetWindowThreadProcessId(h,out id)==0 || id==worker) return true;
                    using (var p=System.Diagnostics.Process.GetProcessById((int)id)) {
                        if (p.SessionId!=session || !Eligible(p.ProcessName,p.StartTime.ToUniversalTime(),start,end))
                            return true;
                        if (p.HasExited || GetWindowThreadProcessId(h,out current)==0 || current!=id)
                            return true;
                        // WM_SYSCOMMAND / SC_CLOSE, equivalent to the window close command.
                        if (PostClose(h,0x0112,new IntPtr(0xF060),IntPtr.Zero)) sent++;
                        else failed++;
                    }
                } catch (Exception) { failed++; }
                return true;
            },IntPtr.Zero);
            if (!ok) throw new Win32Exception(Marshal.GetLastWin32Error());
        }
        return "Session close requests queued="+sent+", unavailable or failed="+failed;
    }

    public static bool Present() {
        Snapshot snapshot=Read();
        if (snapshot.paths.Length==0) throw new InvalidOperationException("No active display yet.");
        return Find(snapshot)>=0;
    }

    private static uint SourceIndex(Path p) {
        return (p.flags & VirtualMode)!=0 ? p.source.modeIndex >> 16 : p.source.modeIndex;
    }
    private static string Describe(Snapshot s, int index) {
        Path p=s.paths[index]; uint mi=SourceIndex(p);
        string dimensions=mi < s.modes.Length && s.modes[mi].type==1
            ? s.modes[mi].width + "x" + s.modes[mi].height : "unknown resolution";
        double hz=p.target.denominator==0 ? 0 : (double)p.target.numerator/p.target.denominator;
        return dimensions + " @ " + hz.ToString("0.##",System.Globalization.CultureInfo.InvariantCulture) + " Hz; active paths=" + s.paths.Length;
    }
    private static bool Desired(Snapshot s,int index) {
        if (index<0 || s.paths.Length!=1) return false;
        Path p=s.paths[index]; uint mi=SourceIndex(p);
        if (mi>=s.modes.Length || s.modes[mi].type!=1) return false;
        double hz=p.target.denominator==0 ? 0 : (double)p.target.numerator/p.target.denominator;
        return s.modes[mi].width==2560 && s.modes[mi].height==1440 && Math.Abs(hz-120)<0.6;
    }
    private static void RequestMode(Path p, bool exact) {
        Mode[] modes = null;
        uint count = 0;
        if (exact) {
            Mode source=new Mode(); source.type=1; source.adapter=p.source.adapter; source.id=p.source.id;
            source.width=2560; source.height=1440; source.pixelFormat=4; source.x=0; source.y=0;
            p.source.modeIndex=(p.flags & VirtualMode)!=0 ? 0xffffu : 0u;
            p.target.numerator=120; p.target.denominator=1; p.target.scanline=1;
            p.target.rotation=1; p.target.scaling=1;
            modes=new Mode[] { source }; count=1;
        } else {
            // Topology-only fallback. Let Windows choose a supported source and target mode.
            p.source.modeIndex=InvalidIndex;
            p.target.numerator=0; p.target.denominator=0; p.target.scanline=0;
        }
        p.target.modeIndex=InvalidIndex;
        Path[] paths=new Path[] { p };
        uint extra=0;
        int validation=SetDisplayConfig(1,paths,count,modes,SdcValidate);
        if (validation!=0) { extra=AllowChanges; validation=SetDisplayConfig(1,paths,count,modes,SdcValidate|extra); }
        Check(validation,exact ? "Validate 1440p/120 mode" : "Validate virtual-only topology");
        Check(SetDisplayConfig(1,paths,count,modes,SdcApply|extra),"Apply virtual-only configuration");
    }
    private static string GdiSource(Path p) {
        if (Marshal.SizeOf(typeof(SourceName))!=84 || Marshal.SizeOf(typeof(DevMode))!=220)
            throw new InvalidOperationException("Unexpected GDI structure sizes");
        SourceName n=new SourceName();
        n.header.type=1; n.header.size=(uint)Marshal.SizeOf(typeof(SourceName));
        n.header.adapter=p.source.adapter; n.header.id=p.source.id; n.deviceName="";
        Check(GetSourceName(ref n),"Get virtual display source name");
        if (String.IsNullOrEmpty(n.deviceName)) throw new InvalidOperationException("Missing GDI device name");
        return n.deviceName;
    }
    private static void SetGdi1440(Snapshot s, int index) {
        if (index<0 || s.paths.Length!=1) throw new InvalidOperationException("GDI fallback requires a single virtual monitor");
        string device=GdiSource(s.paths[index]);
        // Select an exact, enumerated progressive 32-bit mode on this virtual source.
        for (int i=0;i<2048;i++) {
            DevMode m=new DevMode(); m.size=(ushort)Marshal.SizeOf(typeof(DevMode));
            m.deviceName=""; m.formName="";
            if (!EnumDisplaySettings(device,i,ref m)) break;
            if (m.width!=2560 || m.height!=1440 || m.frequency!=120 || m.bitsPerPel!=32 || (m.flags & 2)!=0) continue;
            m.driverExtra=0;
            m.fields=0x005c0000; // DM_BITSPERPEL | DM_PELSWIDTH | DM_PELSHEIGHT | DM_DISPLAYFREQUENCY
            int test=ChangeDisplaySettingsEx(device,ref m,IntPtr.Zero,2,IntPtr.Zero); // CDS_TEST
            if (test!=0) continue;
            Snapshot now=Read(); int current=Find(now);
            if (current<0 || now.paths.Length!=1 || !String.Equals(device,GdiSource(now.paths[current]),StringComparison.OrdinalIgnoreCase))
                throw new InvalidOperationException("Display topology changed before GDI mode change; skipped");
            // Apply dynamically only. Never pass CDS_UPDATEREGISTRY.
            int rc=ChangeDisplaySettingsEx(device,ref m,IntPtr.Zero,0,IntPtr.Zero);
            if (rc!=0) throw new InvalidOperationException("GDI mode apply returned " + rc);
            return;
        }
        throw new InvalidOperationException("No enumerated 2560x1440 @ 120 Hz GDI mode accepted by the virtual display driver");
    }
    public static string Activate() {
        Snapshot before=Read(); int index=Find(before);
        if (index<0) return "Virtual monitor disappeared before activation; skipped.";
        if (Desired(before,index)) return "Already configured: " + Describe(before,index);

        // Stage 1: the only active target must be Linux FHD. Initial mode may be
        // constrained by the mirrored laptop source at session startup.
        try {
            try { RequestMode(before.paths[index],true); }
            catch (Exception) {
                Snapshot current=Read(); int i=Find(current);
                if (i<0) return "Virtual monitor disconnected during activation; left restore to Virtual Desktop.";
                RequestMode(current.paths[i],false);
            }
            Thread.Sleep(1500);
            Snapshot after=Read(); int actual=Find(after);
            if (actual<0) return "Virtual monitor disconnected during activation; left restore to Virtual Desktop.";
            if (after.paths.Length!=1) throw new InvalidOperationException("Virtual-only topology failed: " + Describe(after,actual));
            if (Desired(after,actual)) return "Applied: " + Describe(after,actual);

            // Stage 2: give the indirect display a short time to settle, then retry
            // the resolution using the now-independent virtual source.
            string detail="Initial mode: " + Describe(after,actual);
            Thread.Sleep(1200);
            after=Read(); actual=Find(after);
            if (actual<0) return "Virtual monitor disconnected during activation; left restore to Virtual Desktop.";
            if (after.paths.Length!=1) throw new InvalidOperationException("Virtual-only topology changed unexpectedly");
            if (Desired(after,actual)) return "Applied after settling: " + Describe(after,actual);
            try { RequestMode(after.paths[actual],true); }
            catch (Exception e) { detail += "; CCD retry: " + e.Message; }
            Thread.Sleep(1200);
            after=Read(); actual=Find(after);
            if (actual<0) return "Virtual monitor disconnected during activation; left restore to Virtual Desktop.";
            if (after.paths.Length!=1) throw new InvalidOperationException("Virtual-only topology changed during mode retry");
            if (Desired(after,actual)) return "Applied after mode retry: " + Describe(after,actual);
            try { SetGdi1440(after,actual); }
            catch (Exception e) { detail += "; GDI fallback: " + e.Message; }
            Thread.Sleep(1000);
            after=Read(); actual=Find(after);
            if (actual<0) return "Virtual monitor disconnected during activation; left restore to Virtual Desktop.";
            if (after.paths.Length!=1) throw new InvalidOperationException("Virtual-only topology changed during GDI fallback");
            if (Desired(after,actual)) return "Applied after GDI mode selection: " + Describe(after,actual);
            // A working sole virtual monitor is preferred to reverting to mirroring.
            return "WARNING: virtual-only active, requested resolution not available yet: " + Describe(after,actual) + "; " + detail;
        } catch (Exception failure) {
            // Only restore when topology itself failed, not merely a mode mismatch.
            try {
                Snapshot now=Read(); int current=Find(now);
                if (current>=0 && now.paths.Length==1) {
                    return "WARNING: virtual-only active: " + Describe(now,current) + "; " + failure.Message;
                }
                if (current>=0) {
                    int rc=SetDisplayConfig((uint)before.paths.Length,before.paths,(uint)before.modes.Length,before.modes,SdcApply);
                    if (rc!=0) rc=SetDisplayConfig((uint)before.paths.Length,before.paths,(uint)before.modes.Length,before.modes,SdcApply|AllowChanges);
                    Check(rc,"Restore previous display configuration");
                }
            } catch (Exception restore) {
                throw new InvalidOperationException(failure.Message + "; restore also failed: " + restore.Message + ". Disconnect Quest and use Win+P if needed.");
            }
            throw new InvalidOperationException(failure.Message + "; previous configuration restored if the virtual monitor was present.");
        }
    }
}
'@

# This reads the exact PnP state observed during the user's notification test.
# We do NOT check it on a timer: only at startup or after a device notification.
function Test-VirtualMonitorDevice {
    return [bool](Get-PnpDevice -Class Monitor -PresentOnly |
        Where-Object { $_.InstanceId -like 'DISPLAY\LNX0000\*' })
}

function Watch-AppSession([DateTime]$Started) {
    $reported = $false
    while ($true) {
        try {
            $activeNow = [QuestAutoMonitor]::Present()
            $reported = $false
        } catch {
            # A failed display query is not evidence of a disconnection.
            if (!$reported) { Write-Log 'Display query failed. Retrying.' }
            $reported = $true
            Start-Sleep -Milliseconds 100
            continue
        }
        if (!$activeNow) {
            $ended = [DateTime]::UtcNow
            Write-Log ([QuestAutoMonitor]::CloseSessionWindows($Started,$ended))
            return
        }
        Start-Sleep -Milliseconds 100
    }
}

try {
    Add-Type -TypeDefinition $native -Language CSharp
    Register-WmiEvent -Class Win32_DeviceChangeEvent -SourceIdentifier $eventSource | Out-Null
    $watchApps = Test-Path -LiteralPath $closeFlag
    Write-Log "Close session apps on disconnect: $watchApps"
    Write-Log 'Worker v5 started: event-driven WMI notifications, no idle polling; staged mode selection.'
} catch {
    Write-Log ("Worker initialization failed: " + $_.Exception.GetBaseException().Message)
    throw
}

$handled = $false
$initialCheck = $true
$lastError = $null
try {
    while ($true) {
        if (-not $initialCheck) {
            # Block indefinitely. A real Windows device-change event wakes this worker.
            $null = Wait-Event -SourceIdentifier $eventSource
            # Absorb short bursts (arrival, topology change, and related USB events).
            Start-Sleep -Milliseconds $coalesceMilliseconds
        }
        $initialCheck = $false
        # Drain only events already queued BEFORE checking the actual state. Any events
        # arriving during the check remain queued and trigger the next pass.
        Get-Event -SourceIdentifier $eventSource -ErrorAction SilentlyContinue |
            Remove-Event -ErrorAction SilentlyContinue

        try {
            $devicePresent = Test-VirtualMonitorDevice
            if (-not $devicePresent) {
                if ($handled) {
                    # Confirm removal once, rather than rearming on a brief topology change.
                    Start-Sleep -Milliseconds 750
                    if (-not (Test-VirtualMonitorDevice)) {
                        $handled = $false
                        Write-Log 'Virtual monitor disconnected. Restore left to Virtual Desktop; ready for next session.'
                    }
                }
                $lastError = $null
                continue
            }
            if ($handled) {
                if ($watchApps) {
                    # A manual switch can leave the PnP device present.
                    while ((Test-VirtualMonitorDevice) -and ![QuestAutoMonitor]::Present()) {
                        Start-Sleep -Seconds 2
                    }
                    if ([QuestAutoMonitor]::Present()) { Watch-AppSession -Started ([DateTime]::UtcNow) }
                    $initialCheck = $true
                }
                $lastError = $null
                continue
            }

            # The monitor may appear in PnP before Virtual Desktop activates its display path.
            # Retry only in this short connection window, never while waiting idle.
            $active = $false
            for ($attempt = 0; $attempt -lt 6; $attempt++) {
                try { $active = [QuestAutoMonitor]::Present() }
                catch {
                    if ($attempt -eq 5) { throw }
                }
                if ($active) { break }
                if ($attempt -lt 5) { Start-Sleep -Milliseconds 800 }
            }
            if (-not $active) {
                # A subsequent device notification may indicate path activation.
                continue
            }
            # Do not keep changing the user's settings in an existing session.
            # One activation attempt per observed PnP connection.
            $startedUtc = [DateTime]::UtcNow
            $handled = $true
            $lastError = $null
            try { Write-Log ([QuestAutoMonitor]::Activate()) }
            catch { Write-Log ("Switch failed: " + $_.Exception.GetBaseException().Message) }
            if ($watchApps) {
                Watch-AppSession -Started $startedUtc
                $initialCheck = $true
            }
        } catch {
            if ($watchApps -and $handled) {
                Start-Sleep -Seconds 2
                $initialCheck = $true
            }
            $message = $_.Exception.GetBaseException().Message
            if ($message -ne $lastError) { Write-Log ("Detection failed: " + $message) }
            $lastError = $message
        }
    }
} finally {
    Unregister-Event -SourceIdentifier $eventSource -ErrorAction SilentlyContinue
    Get-Event -SourceIdentifier $eventSource -ErrorAction SilentlyContinue |
        Remove-Event -ErrorAction SilentlyContinue
}
